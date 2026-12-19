import AppKit
import Combine
import Sparkle

/// Wraps Sparkle's updater.
///
/// Inlet is a menu bar app with no Dock icon, so a scheduled update check that
/// finds something shouldn't throw a window in front of whatever you're doing.
/// Instead it uses Sparkle's "gentle reminders": Inlet shows a small card in
/// the notch, and the full update window only opens when you ask for it.
@MainActor
final class UpdaterService: NSObject, ObservableObject {
    @Published var automaticallyChecks = false {
        didSet { if updater.automaticallyChecksForUpdates != automaticallyChecks { updater.automaticallyChecksForUpdates = automaticallyChecks } }
    }
    @Published var automaticallyDownloads = false {
        didSet { if updater.automaticallyDownloadsUpdates != automaticallyDownloads { updater.automaticallyDownloadsUpdates = automaticallyDownloads } }
    }
    @Published private(set) var canCheck = false
    /// Version string of an update that's been found but not yet acted on.
    @Published private(set) var availableVersion: String?

    /// Called when a scheduled check finds an update the user hasn't seen.
    var onUpdateAvailable: ((String) -> Void)?

    private var controller: SPUStandardUpdaterController!
    private var updater: SPUUpdater { controller.updater }
    private var cancellables = Set<AnyCancellable>()

    var currentVersion: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(short) (\(build))"
    }

    override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: self)
    }

    func start() {
        // Sparkle refuses to run outside an app bundle (e.g. `swift run`).
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        controller.startUpdater()
        automaticallyChecks = updater.automaticallyChecksForUpdates
        automaticallyDownloads = updater.automaticallyDownloadsUpdates
        updater.publisher(for: \.canCheckForUpdates)
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.canCheck = $0 }
            .store(in: &cancellables)
    }

    /// Opens Sparkle's update window (release notes, install button).
    func checkForUpdates() {
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }
}

extension UpdaterService: SPUStandardUserDriverDelegate {
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    /// Let Sparkle show its window only when Inlet is already in focus;
    /// otherwise we show our own, quieter reminder.
    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem,
                                                                          andInImmediateFocus immediateFocus: Bool) -> Bool {
        immediateFocus
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool,
                                                               forUpdate update: SUAppcastItem,
                                                               state: SPUUserUpdateState) {
        let version = update.displayVersionString
        MainActor.assumeIsolated {
            availableVersion = version
            if !handleShowingUpdate && !state.userInitiated { onUpdateAvailable?(version) }
        }
    }

    nonisolated func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        MainActor.assumeIsolated { availableVersion = nil }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        MainActor.assumeIsolated { availableVersion = nil }
    }
}
