import AppKit
import Combine

/// Which displays are showing a full-screen Space (a video, a game, any app in
/// full screen), so the notch can stay out of the way there.
///
/// Window sizes can't tell: a full-screen window on a notched display sits below
/// the notch, exactly where a maximized window does. The window server knows the
/// Space type, through private calls looked up at runtime; if they ever go away,
/// no display counts as full screen and the notch behaves as before.
@MainActor
final class FullScreenMonitor: ObservableObject {
    @Published private(set) var fullScreenDisplays: Set<CGDirectDisplayID> = []

    private typealias ConnectionFn = @convention(c) () -> Int32
    private typealias CopySpacesFn = @convention(c) (Int32) -> Unmanaged<CFArray>?
    private static let api: (ConnectionFn, CopySpacesFn)? = {
        guard let handle = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_LAZY),
              let conn = dlsym(handle, "CGSMainConnectionID"),
              let copy = dlsym(handle, "CGSCopyManagedDisplaySpaces") else { return nil }
        return (unsafeBitCast(conn, to: ConnectionFn.self), unsafeBitCast(copy, to: CopySpacesFn.self))
    }()
    /// The window server's Space type for a full-screen app.
    private static let fullScreenSpaceType = 4

    private var observers: [NSObjectProtocol] = []

    func start() {
        guard observers.isEmpty, Self.api != nil else { return }
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshSoon() }
            })
        }
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })
        refresh()
    }

    /// The Space can still be mid-transition when the notification lands: check
    /// now, and again once the swipe animation has settled.
    private func refreshSoon() {
        refresh()
        for delay in [0.4, 1.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.refresh() }
        }
    }

    func refresh() {
        guard let (connection, copySpaces) = Self.api,
              let displays = copySpaces(connection())?.takeRetainedValue() as? [[String: Any]] else { return }

        var fullScreenIDs: Set<String> = []
        for display in displays {
            guard let id = display["Display Identifier"] as? String,
                  let current = display["Current Space"] as? [String: Any],
                  current["type"] as? Int == Self.fullScreenSpaceType else { continue }
            fullScreenIDs.insert(id)
        }

        var next: Set<CGDirectDisplayID> = []
        for screen in NSScreen.screens {
            guard let displayID = screen.displayID else { continue }
            // With "Displays have separate Spaces" off, one entry named "Main" covers every display.
            let uuid = CFUUIDCreateString(nil, CGDisplayCreateUUIDFromDisplayID(displayID).takeRetainedValue()) as String?
            if fullScreenIDs.contains("Main") || uuid.map(fullScreenIDs.contains) == true {
                next.insert(displayID)
            }
        }
        if next != fullScreenDisplays { fullScreenDisplays = next }
    }
}
