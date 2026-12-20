import AppKit
import ApplicationServices
import Combine

extension Notification.Name {
    /// Posted (on this process's default center) when Accessibility trust may have changed.
    static let accessibilityMayHaveChanged = Notification.Name("InletAccessibilityMayHaveChanged")
}

/// macOS has no API to observe Accessibility trust, but System Settings
/// broadcasts `com.apple.accessibility.api` whenever any app's Accessibility
/// switch changes. Trust can take a moment to settle after that broadcast,
/// so it's relayed a couple of times shortly after.
enum AccessibilityWatcher {
    @MainActor static func start() {
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { _ in
            for delay in [0.3, 1.2] {
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                    NotificationCenter.default.post(name: .accessibilityMayHaveChanged, object: nil)
                }
            }
        }
    }
}

/// Live status of the permissions Inlet can use, for the welcome guide.
@MainActor
final class PermissionsService: ObservableObject {
    enum Automation: Equatable { case granted, denied, notDetermined, notRunning }

    @Published private(set) var accessibility = AXIsProcessTrusted()
    @Published private(set) var running: Set<Player> = []

    /// Players installed on this Mac, in display order.
    let installedPlayers: [Player] = Player.allCases.filter {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.rawValue) != nil
    }

    private let media: NowPlayingService
    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []
    private var mediaToken: Any?

    init(media: NowPlayingService) {
        self.media = media
        let onChange: (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        let center = NotificationCenter.default
        tokens.append((center, center.addObserver(forName: .accessibilityMayHaveChanged, object: nil, queue: .main, using: onChange)))
        // Coming back from System Settings is when anything else is likely to have changed.
        tokens.append((center, center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main, using: onChange)))
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            tokens.append((workspace, workspace.addObserver(forName: name, object: nil, queue: .main, using: onChange)))
        }
        // Automation status comes from the media service's real script results.
        mediaToken = media.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        refresh()
    }

    deinit {
        tokens.forEach { center, token in center.removeObserver(token) }
    }

    func refresh() {
        accessibility = AXIsProcessTrusted()
        let nowRunning = Set(installedPlayers.filter(\.isRunning))
        if nowRunning != running { running = nowRunning }
    }

    var needsAutomation: Bool { media.needsAutomation }

    func automation(for player: Player) -> Automation {
        switch media.automation[player] {
        case .granted: return .granted
        case .denied: return .denied
        case .notDetermined, nil:
            // macOS can only ask while the app is running.
            return running.contains(player) ? .notDetermined : .notRunning
        }
    }

    // MARK: Requests

    static func promptForAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    func requestAutomation(for player: Player) {
        media.requestAutomation(for: player)
    }

    func launch(_ player: Player) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.rawValue) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.openApplication(at: url, configuration: config)
    }

    static func openSettings(_ pane: String) {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")!)
    }
}

extension Player {
    var displayName: String {
        switch self {
        case .music: "Music"
        case .spotify: "Spotify"
        }
    }
}
