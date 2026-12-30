import SwiftUI
import Combine

@MainActor
final class NotchViewModel: ObservableObject {
    enum Mode: Equatable { case idle, live, peek, expanded }
    enum Panel: Equatable { case home, mirror, servers }

    struct Level: Equatable {
        let kind: SystemHUDService.Kind
        let value: Float
        let muted: Bool
    }

    enum Alert: Equatable {
        case charging(Int)
        case unplugged(Int)
        case meeting(MeetingAlert)
        case update(String)
    }

    /// What the collapsed notch is currently showing, in priority order.
    enum Peek: Equatable {
        case meeting(MeetingAlert)
        case update(String)
        case level(Level)
        case charging(Int)
        case unplugged(Int)
    }

    @Published var notchSize: CGSize
    @Published var isExpanded = false {
        didSet {
            if !isExpanded && panel != .home { panel = .home }
            if isExpanded != oldValue {
                if !isExpanded { hoveredServer = nil; confirmingStop = nil }
                servers.setWatching(self, isExpanded && settings.showLocalServers)
            }
            // The progress bar is only visible when open: re-sync position then.
            if isExpanded && !oldValue { media?.resync() }
        }
    }
    @Published var panel: Panel = .home {
        didSet {
            guard panel != oldValue else { return }
            panel == .mirror ? camera.start() : camera.stop()
        }
    }
    @Published private(set) var alert: Alert?
    @Published private(set) var level: Level?
    @Published private(set) var isMusicPlaying = false
    /// This display is showing a full-screen app: the Now Playing wings stay hidden.
    @Published var isFullScreen = false

    /// Whether the collapsed notch shows the Now Playing wings.
    var showsLive: Bool { isMusicPlaying && !isFullScreen }

    // Local servers UI state (kept here: SwiftUI's @State needs macros the CLT lack).
    @Published var hoveredServer: LocalServer.ID?
    @Published var confirmingStop: LocalServer.ID?
    @Published private(set) var copiedServer: LocalServer.ID?
    private var copiedWork: DispatchWorkItem?

    let camera: CameraMirror
    let settings: AppSettings
    let servers: LocalServersService
    private weak var media: NowPlayingService?
    private var alertWork: DispatchWorkItem?
    private var levelWork: DispatchWorkItem?
    private var alertHeld = false
    private var cancellables = Set<AnyCancellable>()

    init(notchSize: CGSize, media: NowPlayingService, camera: CameraMirror, settings: AppSettings,
         servers: LocalServersService) {
        self.notchSize = notchSize
        self.servers = servers
        self.camera = camera
        self.settings = settings
        self.media = media
        media.$track
            .map { $0?.isPlaying ?? false }
            .combineLatest(settings.$showNowPlaying)
            .map { $0 && $1 }
            .removeDuplicates()
            .sink { [weak self] in self?.isMusicPlaying = $0 }
            .store(in: &cancellables)
        // Re-render when settings that affect layout change.
        settings.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)
        // The home panel grows a row while servers are running.
        servers.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)
        settings.$showLocalServers
            .dropFirst().removeDuplicates()
            .sink { [weak self] on in
                guard let self else { return }
                self.servers.setWatching(self, on && self.isExpanded)
                if !on && self.panel == .servers { self.panel = .home }
            }
            .store(in: &cancellables)
    }

    /// Brief "Copied" feedback on the row or chip that was copied.
    func copyServer(_ server: LocalServer) {
        servers.copy(server)
        copiedWork?.cancel()
        copiedServer = server.id
        let work = DispatchWorkItem { [weak self] in self?.copiedServer = nil }
        copiedWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: work)
    }

    var peek: Peek? {
        if case .meeting(let m) = alert { return .meeting(m) }
        if case .update(let v) = alert { return .update(v) }
        if let level { return .level(level) }
        switch alert {
        case .charging(let l): return .charging(l)
        case .unplugged(let l): return .unplugged(l)
        default: return nil
        }
    }

    var meetingAlert: MeetingAlert? {
        if case .meeting(let m) = alert { return m }
        return nil
    }

    /// Meeting and update alerts are cards you can click, not passive peeks.
    var isCardAlert: Bool {
        switch alert {
        case .meeting, .update: return true
        default: return false
        }
    }

    var mode: Mode {
        if isExpanded { return .expanded }
        if peek != nil { return .peek }
        if showsLive { return .live }
        return .idle
    }

    var topRadius: CGFloat { mode == .expanded || isCardAlert && mode == .peek ? 14 : 6 }
    var bottomRadius: CGFloat { mode == .expanded || isCardAlert && mode == .peek ? 24 : 10 }

    /// How far the resting shape is pulled in from the reported notch bounds.
    let idleInset = CGSize(width: 8, height: 6)

    /// Area that responds to hover. In idle it covers the whole reported notch,
    /// even though the drawn shape is tucked inside it.
    var hitSize: CGSize {
        mode == .idle ? CGSize(width: notchSize.width, height: notchSize.height) : containerSize
    }

    /// Width of each "wing" shown beside the hardware notch in live/peek modes.
    var wingWidth: CGFloat {
        if case .level = peek, mode == .peek { return 92 }
        return notchSize.height + 16
    }

    var showsMediaColumn: Bool { settings.showNowPlaying }
    var showsCalendarColumn: Bool { settings.showCalendar }
    var showsServersRow: Bool { settings.showLocalServers && !servers.visible.isEmpty }

    /// Rows the servers panel shows before it scrolls.
    static let maxVisibleServerRows = 5
    static let serverRowHeight: CGFloat = 52
    static let serverRowSpacing: CGFloat = 4

    /// Height of the rows themselves, up to the most shown before scrolling.
    private var serverRowsHeight: CGFloat {
        let rows = CGFloat(min(max(servers.listed.count, 1), Self.maxVisibleServerRows))
        return rows * Self.serverRowHeight + (rows - 1) * Self.serverRowSpacing
    }

    /// Everything in the servers panel besides the list: title, footer, bottom padding.
    private var serversChromeHeight: CGFloat { notchSize.height + 36 + (showsServersFooter ? 30 : 0) + 16 }

    /// The list's height: its rows, or more to fill a panel kept as large as the home panel.
    var serversListHeight: CGFloat {
        max(serverRowsHeight, homeSize(withServersRow: true).height - serversChromeHeight)
    }

    var showsServersFooter: Bool { servers.hiddenCount > 0 }

    /// Full size of the black shape, including the top ears.
    var containerSize: CGSize {
        switch mode {
        case .idle:
            // macOS reports the notch as the full menu-bar-height gap between the
            // auxiliary areas, which is slightly larger than the physical cutout.
            // Tuck the resting shape inside it so no edge ever peeks out.
            return CGSize(width: notchSize.width - 2 * idleInset.width + 2 * topRadius,
                          height: notchSize.height - idleInset.height)
        case .live:
            return CGSize(width: notchSize.width + 2 * topRadius + 2 * wingWidth, height: notchSize.height)
        case .peek:
            if meetingAlert != nil {
                return CGSize(width: max(480, notchSize.width + 260), height: notchSize.height + 64)
            }
            if case .update = alert {
                return CGSize(width: max(440, notchSize.width + 220), height: notchSize.height + 56)
            }
            return CGSize(width: notchSize.width + 2 * topRadius + 2 * wingWidth, height: notchSize.height)
        case .expanded:
            switch panel {
            case .home:
                return homeSize(withServersRow: showsServersRow)
            case .mirror:
                return CGSize(width: max(540, notchSize.width + 300), height: notchSize.height + 326)
            case .servers:
                // Opened from the home panel, so never smaller than it: a shape that
                // shrank under the cursor would leave it outside and close the notch.
                return CGSize(width: max(560, notchSize.width + 320, homeSize(withServersRow: true).width),
                              height: serversChromeHeight + serversListHeight)
            }
        }
    }

    /// The home panel's size. The servers panel uses it, chip row included, as
    /// its minimum, so stopping the last server doesn't shrink it either.
    func homeSize(withServersRow: Bool) -> CGSize {
        let columns = (showsMediaColumn ? 1 : 0) + (showsCalendarColumn ? 1 : 0)
        let width: CGFloat = columns == 2 ? 660 : 460
        var height: CGFloat = columns == 0 ? 0 : 116
        if withServersRow {
            // Spacing, divider and the 28 pt chip row (plus bottom padding if alone).
            height += columns == 0 ? 6 + 28 + 14 : 6 + 6 + 1 + 10 + 28
        }
        return CGSize(width: max(width, notchSize.width + (columns == 2 ? 420 : 240)),
                      height: notchSize.height + height)
    }

    // MARK: Alerts & levels

    func showLevel(_ l: Level) {
        levelWork?.cancel()
        level = l
        let work = DispatchWorkItem { [weak self] in self?.level = nil }
        levelWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: work)
    }

    func showAlert(_ a: Alert, for seconds: TimeInterval) {
        // Don't let a charging blip knock a card (meeting/update) off screen,
        // and never let an update reminder replace a meeting alert.
        if isCardAlert {
            switch a {
            case .meeting: break
            case .update: if meetingAlert != nil { return }
            default: return
            }
        }
        alertHeld = false
        alert = a
        scheduleAlertDismiss(after: seconds)
    }

    func dismissAlert() {
        alertWork?.cancel()
        alertHeld = false
        alert = nil
    }

    /// Hovering an alert keeps it open; leaving gives a short grace period.
    func holdAlert(_ held: Bool) {
        guard alert != nil, held != alertHeld else { return }
        alertHeld = held
        if held { alertWork?.cancel() } else { scheduleAlertDismiss(after: 3) }
    }

    private func scheduleAlertDismiss(after seconds: TimeInterval) {
        alertWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.alert = nil }
        alertWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }
}
