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
    private let servers = LocalServersService()
    private let fullScreen = FullScreenMonitor()

    /// One notch per display, keyed by display ID.
    private var controllers: [CGDirectDisplayID: NotchController] = [:]
    private var statusItem: NSStatusItem?
    private var statusItemCancellable: AnyCancellable?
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
        servers.setEnabled(settings.showLocalServers)
        fullScreen.start()
        rebuildControllers()
        hud.start()
        updater.start()
        setupMainMenu()
        setStatusItemVisible(settings.showInMenuBar)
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

    /// Opening Inlet while it's already running (Finder, Spotlight, Launchpad)
    /// brings up Settings: with no menu bar icon, that's the way back in.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return false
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
                                           updater: updater, servers: servers, fullScreen: fullScreen)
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
        settings.$showLocalServers
            .dropFirst().removeDuplicates()
            .sink { [weak self] on in self?.servers.setEnabled(on) }
            .store(in: &cancellables)
        settings.$replaceSystemHUD
            .dropFirst().removeDuplicates()
            .sink { [weak self] on in self?.hud.replaceSystemHUD = on }
            .store(in: &cancellables)
        settings.$showInMenuBar
            .dropFirst().removeDuplicates()
            .sink { [weak self] on in self?.setStatusItemVisible(on) }
            .store(in: &cancellables)
    }

    // MARK: - Main menu

    /// Never shown (Inlet has no menu bar of its own), but it gives the
    /// Settings window the standard ⌘W and ⌘Q shortcuts.
    private func setupMainMenu() {
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: ",").target = self
        appMenu.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        appMenu.addItem(withTitle: "Quit Inlet", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let appItem = NSMenuItem()
        appItem.submenu = appMenu
        let main = NSMenu()
        main.addItem(appItem)
        NSApp.mainMenu = main
    }

    // MARK: - Menu bar item

    private func setStatusItemVisible(_ visible: Bool) {
        if visible, statusItem == nil {
            setupStatusItem()
        } else if !visible, let item = statusItem {
            NSStatusBar.system.removeStatusItem(item)
            statusItem = nil
            statusItemCancellable = nil
        }
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = StatusIcon.make()
        let menu = NSMenu()
        // Every item gets an icon: macOS adds a gear to "Settings…" by itself,
        // and items without one would sit out of line with it.
        func add(_ title: String, _ symbol: String, _ action: Selector, key: String = "") -> NSMenuItem {
            let menuItem = NSMenuItem(title: title, action: action, keyEquivalent: key)
            menuItem.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            menuItem.target = self
            menu.addItem(menuItem)
            return menuItem
        }
        _ = add("Settings…", "gearshape", #selector(openSettings), key: ",")
        // Hold Option to reveal: shows a sample meeting alert on every notch.
        let preview = add("Preview Meeting Alert", "calendar.badge.clock", #selector(previewMeetingAlert), key: ",")
        preview.keyEquivalentModifierMask = [.command, .option]
        preview.isAlternate = true
        _ = add("Welcome Guide…", "hand.wave", #selector(showWelcome))
        let updateItem = add("Check for Updates…", "arrow.triangle.2.circlepath", #selector(checkForUpdates))
        // Advertise a found update right in the menu, even after the notch card is dismissed.
        statusItemCancellable = updater.$availableVersion
            .receive(on: RunLoop.main)
            .sink { version in
                updateItem.title = version.map { "Install Update (\($0))…" } ?? "Check for Updates…"
                updateItem.image = NSImage(systemSymbolName: version == nil ? "arrow.triangle.2.circlepath"
                                                                             : "arrow.down.circle",
                                           accessibilityDescription: nil)
            }
        menu.addItem(.separator())
        let quit = add("Quit Inlet", "power", #selector(NSApplication.terminate(_:)), key: "q")
        quit.target = nil // goes to NSApp through the responder chain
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
