import Foundation
import ServiceManagement

/// User preferences, persisted in UserDefaults.
@MainActor
final class AppSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    // General
    @Published var showOnDisplaysWithoutNotch: Bool { didSet { save(showOnDisplaysWithoutNotch, "showOnDisplaysWithoutNotch") } }
    @Published private(set) var launchAtLogin = SMAppService.mainApp.status == .enabled
    /// When off, opening Inlet again (from Applications or Spotlight) is the way back to Settings.
    @Published var showInMenuBar: Bool { didSet { save(showInMenuBar, "showInMenuBar") } }

    // Features
    @Published var showNowPlaying: Bool { didSet { save(showNowPlaying, "showNowPlaying") } }
    @Published var showCalendar: Bool { didSet { save(showCalendar, "showCalendar") } }
    @Published var showMirrorButton: Bool { didSet { save(showMirrorButton, "showMirrorButton") } }
    @Published var chargingAlerts: Bool { didSet { save(chargingAlerts, "chargingAlerts") } }
    @Published var showLocalServers: Bool { didSet { save(showLocalServers, "showLocalServers") } }
    /// Same key SystemHUDService reads; AppDelegate applies changes to it.
    @Published var replaceSystemHUD: Bool { didSet { save(replaceSystemHUD, SystemHUDService.replaceKey) } }

    // Meetings
    @Published var meetingAlerts: Bool { didSet { save(meetingAlerts, "meetingAlerts") } }
    @Published var meetingLeadMinutes: Int { didSet { save(meetingLeadMinutes, "meetingLeadMinutes") } }
    @Published var alertAtStart: Bool { didSet { save(alertAtStart, "alertAtStart") } }
    @Published var alertsOnlyWithLink: Bool { didSet { save(alertsOnlyWithLink, "alertsOnlyWithLink") } }
    @Published var hiddenCalendarIDs: Set<String> { didSet { save(Array(hiddenCalendarIDs), "hiddenCalendarIDs") } }

    init() {
        let d = UserDefaults.standard
        func bool(_ key: String, _ fallback: Bool) -> Bool { d.object(forKey: key) as? Bool ?? fallback }
        showOnDisplaysWithoutNotch = bool("showOnDisplaysWithoutNotch", false)
        showInMenuBar = bool("showInMenuBar", true)
        showNowPlaying = bool("showNowPlaying", true)
        showCalendar = bool("showCalendar", true)
        showMirrorButton = bool("showMirrorButton", true)
        chargingAlerts = bool("chargingAlerts", true)
        showLocalServers = bool("showLocalServers", false)
        replaceSystemHUD = bool(SystemHUDService.replaceKey, true)
        meetingAlerts = bool("meetingAlerts", true)
        meetingLeadMinutes = d.object(forKey: "meetingLeadMinutes") as? Int ?? 10
        alertAtStart = bool("alertAtStart", true)
        alertsOnlyWithLink = bool("alertsOnlyWithLink", false)
        hiddenCalendarIDs = Set(d.stringArray(forKey: "hiddenCalendarIDs") ?? [])
    }

    func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("Inlet: launch-at-login change failed: \(error)")
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func save(_ value: Any, _ key: String) { defaults.set(value, forKey: key) }
}
