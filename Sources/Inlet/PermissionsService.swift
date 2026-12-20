import AppKit
import ApplicationServices
import Carbon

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
    @Published private(set) var automation: [Player: Automation] = [:]

    /// Players installed on this Mac, in display order.
    let installedPlayers: [Player] = Player.allCases.filter {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0.rawValue) != nil
    }

    private var tokens: [(NotificationCenter, NSObjectProtocol)] = []

    init() {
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
        refresh()
    }

    deinit {
        tokens.forEach { center, token in center.removeObserver(token) }
    }

    func refresh() {
        accessibility = AXIsProcessTrusted()
        for player in installedPlayers {
            let id = player.rawValue
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let status = Self.automationStatus(bundleID: id, ask: false)
                DispatchQueue.main.async {
                    if self?.automation[player] != status { self?.automation[player] = status }
                }
            }
        }
    }

    // MARK: Requests

    static func promptForAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
    }

    func requestAutomation(for player: Player) {
        let id = player.rawValue
        // Shows the system consent dialog; blocks until answered, so off the main thread.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let status = Self.automationStatus(bundleID: id, ask: true)
            DispatchQueue.main.async { self?.automation[player] = status }
        }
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

    // MARK: Automation status

    /// Uses AEDeterminePermissionToAutomateTarget, which can check consent
    /// without prompting (ask: false). The target app must be running.
    nonisolated private static func automationStatus(bundleID: String, ask: Bool) -> Automation {
        let target = NSAppleEventDescriptor(bundleIdentifier: bundleID)
        guard let desc = target.aeDesc else { return .notDetermined }
        let status = AEDeterminePermissionToAutomateTarget(desc, AEEventClass(typeWildCard), AEEventID(typeWildCard), ask)
        switch Int(status) {
        case Int(noErr): return .granted
        case -1743: return .denied          // errAEEventNotPermitted
        case -1744: return .notDetermined   // errAEEventWouldRequireUserConsent
        case -600: return .notRunning       // procNotFound
        default: return .notDetermined
        }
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
