import AppKit
import Combine
import SwiftUI

@main
enum InletMain {
    @MainActor static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let settings = AppSettings()
    private let media = NowPlayingService()
    private let battery = BatteryMonitor()
    private lazy var calendar = CalendarService(settings: settings)
    private let camera = CameraMirror()
    private let hud = SystemHUDService()
    private let updater = UpdaterService()

    /// One notch per display, keyed by display ID.
    private var controllers: [CGDirectDisplayID: NotchController] = [:]
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?
    private lazy var onboarding = OnboardingController(calendar: calendar, camera: camera, settings: settings, media: media)
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        AccessibilityWatcher.start()
        // On first launch, Now Playing waits until the welcome guide is done,
        // so the Music/Spotify consent prompts come from the guide, with context.
        media.setEnabled(settings.showNowPlaying && OnboardingController.hasCompleted)
        battery.start()
        calendar.start()
        rebuildControllers()
        hud.start()
        updater.start()
        setupStatusItem()
        wireEvents()
        onboarding.onClose = { [weak self] in
            guard let self else { return }
            self.media.setEnabled(self.settings.showNowPlaying)
        }
        if !OnboardingController.hasCompleted { onboarding.show() }

        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.rebuildControllers() }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        media.setEnabled(false) // stops the Now Playing adapter process
    }

    // MARK: - Displays

    private func targetScreens() -> [NSScreen] {
        settings.showOnDisplaysWithoutNotch ? NSScreen.screens : NSScreen.screens.filter(\.hasNotch)
    }

    private func rebuildControllers() {
        var next: [CGDirectDisplayID: NotchController] = [:]
        for screen in targetScreens() {
            guard let id = screen.displayID else { continue }
            if let existing = controllers.removeValue(forKey: id) {
                existing.update(screen: screen)
                next[id] = existing
            } else {
                next[id] = NotchController(screen: screen, media: media, battery: battery,
                                           calendar: calendar, camera: camera, settings: settings,
                                           updater: updater)
            }
        }
        controllers.values.forEach { $0.tearDown() }
        controllers = next
    }

    // MARK: - Events → every notch

    private func wireEvents() {
        hud.onChange = { [weak self] kind, value, muted in
            self?.controllers.values.forEach { $0.vm.showLevel(.init(kind: kind, value: value, muted: muted)) }
        }
        battery.onPowerSourceChange = { [weak self] onAC, level in
            guard let self, self.settings.chargingAlerts else { return }
            self.controllers.values.forEach { $0.vm.showAlert(onAC ? .charging(level) : .unplugged(level), for: 2.5) }
        }
        calendar.onMeetingAlert = { [weak self] alert in
            self?.controllers.values.forEach { $0.vm.showAlert(.meeting(alert), for: 12) }
        }
        updater.onUpdateAvailable = { [weak self] version in
            self?.controllers.values.forEach { $0.vm.showAlert(.update(version), for: 15) }
        }

        settings.$showOnDisplaysWithoutNotch
            .dropFirst().removeDuplicates()
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.rebuildControllers() }
            .store(in: &cancellables)
        settings.$showNowPlaying
            .dropFirst().removeDuplicates()
            .sink { [weak self] on in self?.media.setEnabled(on) }
            .store(in: &cancellables)
        settings.$replaceSystemHUD
            .dropFirst().removeDuplicates()
            .sink { [weak self] on in self?.hud.replaceSystemHUD = on }
            .store(in: &cancellables)
    }

    // MARK: - Menu bar item

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.tophalf.inset.filled",
                                     accessibilityDescription: "Inlet")
        let menu = NSMenu()
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        // Hold Option to reveal: shows a sample meeting alert on every notch.
        let preview = NSMenuItem(title: "Preview Meeting Alert", action: #selector(previewMeetingAlert), keyEquivalent: ",")
        preview.keyEquivalentModifierMask = [.command, .option]
        preview.isAlternate = true
        preview.target = self
        menu.addItem(preview)
        let welcomeItem = NSMenuItem(title: "Welcome Guide…", action: #selector(showWelcome), keyEquivalent: "")
        welcomeItem.target = self
        menu.addItem(welcomeItem)
        let updateItem = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)
        // Advertise a found update right in the menu, even after the notch card is dismissed.
        updater.$availableVersion
            .receive(on: RunLoop.main)
            .sink { version in
                updateItem.title = version.map { "Install Update (\($0))…" } ?? "Check for Updates…"
            }
            .store(in: &cancellables)
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit Inlet", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        item.menu = menu
        statusItem = item
    }

    @objc private func checkForUpdates() { updater.checkForUpdates() }
    @objc private func showWelcome() { onboarding.show() }

    @objc private func previewMeetingAlert() {
        let item = CalendarItem(id: "preview", title: "Design review", start: Date().addingTimeInterval(10 * 60),
                                end: Date().addingTimeInterval(40 * 60), isAllDay: false, color: .systemPurple,
                                meetingURL: URL(string: "https://zoom.us/test"))
        controllers.values.forEach { $0.vm.showAlert(.meeting(MeetingAlert(item: item, phase: .soon)), for: 12) }
    }

    @objc func openSettings() {
        if settingsWindow == nil {
            let view = SettingsView(settings: settings, calendar: calendar, hud: hud, updater: updater,
                                    showWelcome: { [weak self] in self?.onboarding.show() })
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 620),
                                  styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: false)
            window.title = "Inlet Settings"
            window.contentView = NSHostingView(rootView: view)
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }
}

extension NSScreen {
    var displayID: CGDirectDisplayID? {
        deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
    }
}
