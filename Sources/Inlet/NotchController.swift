import AppKit
import SwiftUI
import Combine

/// Borderless, non-activating panel that floats above the menu bar on every Space.
final class NotchPanel: NSPanel {
    init() {
        super.init(contentRect: .zero,
                   styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isMovable = false
        acceptsMouseMovedEvents = true
        ignoresMouseEvents = true
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // Don't let AppKit push the window below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Lets the first click land on buttons without activating the app.
final class FirstMouseHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class NotchController {
    private(set) var screen: NSScreen
    let vm: NotchViewModel
    private let panel = NotchPanel()
    private var monitors: [Any] = []
    private var cancellables = Set<AnyCancellable>()

    /// Hit area at the previous hover check, to notice the shape shrinking.
    private var lastHitRect: NSRect = .zero
    /// Set when the shape shrinks out from under the cursor (Hide, a stopped server,
    /// Back): the closest the cursor has come to the shape since. The notch stays
    /// open while the cursor heads back toward it, and closes once it moves away.
    private var graceDistance: CGFloat?
    /// How far the cursor may drift back out before the grace ends.
    private let graceSlack: CGFloat = 6

    /// The panel is a fixed canvas big enough for the expanded state; the
    /// visible shape is drawn at its top centre and hit-tested manually.
    private let canvas = CGSize(width: 820, height: 420)

    init(screen: NSScreen, media: NowPlayingService, battery: BatteryMonitor,
         calendar: CalendarService, camera: CameraMirror, settings: AppSettings, updater: UpdaterService,
         servers: LocalServersService, fullScreen: FullScreenMonitor) {
        self.screen = screen
        self.vm = NotchViewModel(notchSize: screen.notchSize, media: media, camera: camera, settings: settings,
                                 servers: servers)

        let root = NotchRootView(vm: vm, media: media, battery: battery, calendar: calendar,
                                 camera: camera, settings: settings, servers: servers, updater: updater)
        panel.contentView = FirstMouseHostingView(rootView: root)
        layout()
        panel.orderFrontRegardless()

        let handler: (NSEvent) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.updateHover() }
        }
        let mask: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let g = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: handler) { monitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { handler($0); return $0 }) { monitors.append(l) }

        fullScreen.$fullScreenDisplays
            .map { [weak self] ids in self?.screen.displayID.map(ids.contains) ?? false }
            .removeDuplicates()
            .sink { [weak self] in self?.vm.isFullScreen = $0 }
            .store(in: &cancellables)

        // Mode can change without the mouse moving (music starts, peek ends).
        vm.objectWillChange
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.updateHover() }
            .store(in: &cancellables)
    }

    func update(screen: NSScreen) {
        self.screen = screen
        layout()
    }

    func layout() {
        let f = screen.frame
        panel.setFrame(NSRect(x: f.midX - canvas.width / 2, y: f.maxY - canvas.height,
                              width: canvas.width, height: canvas.height), display: true)
        vm.notchSize = screen.notchSize
    }

    func tearDown() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        vm.panel = .home
        vm.servers.setWatching(vm, false)
        panel.orderOut(nil)
    }

    private static func distance(from point: NSPoint, to rect: NSRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
        let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return hypot(dx, dy)
    }

    private func shapeRect() -> NSRect {
        let size = vm.hitSize
        let f = screen.frame
        return NSRect(x: f.midX - size.width / 2, y: f.maxY - size.height,
                      width: size.width, height: size.height)
    }

    private func updateHover() {
        let mouse = NSEvent.mouseLocation
        // Generous margin when expanded so it doesn't snap shut at the edge.
        let margin: CGFloat = vm.isExpanded ? 12 : 2
        let hitRect = shapeRect().insetBy(dx: -margin, dy: -margin)
        let overShape = hitRect.contains(mouse)
        // Only the shape takes clicks, even while grace keeps the notch open.
        panel.ignoresMouseEvents = !overShape

        var inside = overShape
        if vm.isExpanded && !overShape {
            let distance = Self.distance(from: mouse, to: hitRect)
            let shrank = hitRect.width < lastHitRect.width || hitRect.height < lastHitRect.height
            if graceDistance == nil, shrank, lastHitRect.contains(mouse) {
                graceDistance = distance
            }
            if let closest = graceDistance {
                if distance <= closest + graceSlack {
                    graceDistance = min(closest, distance)
                    inside = true
                } else {
                    graceDistance = nil
                }
            }
        } else {
            graceDistance = nil
        }
        lastHitRect = hitRect

        // A card alert is a click target: hovering holds it open rather
        // than expanding the notch out from under the cursor.
        if vm.isCardAlert && !vm.isExpanded {
            vm.holdAlert(inside)
            return
        }

        if inside != vm.isExpanded {
            withAnimation(vm.animation(expanding: inside)) {
                vm.isExpanded = inside
            }
        }
    }
}
