import SwiftUI
import AppKit

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var calendar: CalendarService
    let hud: SystemHUDService
    @ObservedObject var updater: UpdaterService
    let showWelcome: () -> Void

    var body: some View {
        Form {
            Section("General") {
                Toggle("Launch at login", isOn: Binding(
                    get: { settings.launchAtLogin },
                    set: { settings.setLaunchAtLogin($0) }))
                Toggle(isOn: $settings.showInMenuBar) {
                    Text("Show in menu bar")
                    Text("Either way, open Inlet again from Applications or Spotlight to get back here.")
                }
                Toggle(isOn: $settings.showOnDisplaysWithoutNotch) {
                    Text("Show on displays without a notch")
                    Text("Draws a notch at the top of external monitors and notch-less Macs.")
                }
                LabeledContent("Permissions and a quick tour") {
                    Button("Show Welcome Guide…", action: showWelcome)
                }
            }

            Section("Notch") {
                Toggle(isOn: $settings.showNowPlaying) {
                    Text("Now Playing")
                    Text("Music, podcasts and videos from any app, including browser tabs.")
                }
                Toggle("Upcoming events", isOn: $settings.showCalendar)
                Toggle("Camera mirror button", isOn: $settings.showMirrorButton)
                Toggle("Charging alerts", isOn: $settings.chargingAlerts)
                Toggle(isOn: $settings.showLocalServers) {
                    Text("Local servers")
                    Text("Dev servers running on this Mac, to open, copy or stop. Only checked while the notch is open.")
                }
                Toggle(isOn: $settings.replaceSystemHUD) {
                    Text("Replace volume & brightness pop-ups")
                    if settings.replaceSystemHUD && !hud.hasAccessibility {
                        Text("Needs Accessibility permission to hide the macOS pop-up.")
                            .foregroundStyle(.orange)
                    }
                }
                if settings.replaceSystemHUD && !hud.hasAccessibility {
                    Button("Allow Accessibility…") { PermissionsService.promptForAccessibility() }
                }
            }

            Section("Meeting alerts") {
                Toggle("Alert before meetings", isOn: $settings.meetingAlerts)
                Picker("Alert time", selection: $settings.meetingLeadMinutes) {
                    ForEach([1, 2, 5, 10, 15, 30], id: \.self) { Text("\($0) min before").tag($0) }
                }
                .disabled(!settings.meetingAlerts)
                Toggle("Also alert when it starts", isOn: $settings.alertAtStart)
                    .disabled(!settings.meetingAlerts)
                Toggle(isOn: $settings.alertsOnlyWithLink) {
                    Text("Only events with a video call link")
                    Text("Zoom, Google Meet, Teams, Webex, FaceTime and Whereby.")
                }
                .disabled(!settings.meetingAlerts)
            }

            Section("Calendars") {
                switch calendar.access {
                case .unknown:
                    Button("Connect Calendar…", action: calendar.requestAccess)
                case .denied:
                    Text("Calendar access is off.").foregroundStyle(.secondary)
                    Button("Open Privacy Settings…", action: calendar.openPrivacySettings)
                case .granted:
                    let sources = Dictionary(grouping: calendar.calendars, by: \.source)
                    ForEach(sources.keys.sorted(), id: \.self) { source in
                        Text(source).font(.caption).foregroundStyle(.secondary)
                        ForEach(sources[source] ?? []) { cal in
                            Toggle(isOn: visibility(cal.id)) {
                                HStack(spacing: 6) {
                                    Circle().fill(Color(nsColor: cal.color)).frame(width: 9, height: 9)
                                    Text(cal.title)
                                }
                            }
                        }
                    }
                }
            }

            Section("Updates") {
                Toggle("Check for updates automatically", isOn: $updater.automaticallyChecks)
                Toggle("Download and install updates automatically", isOn: $updater.automaticallyDownloads)
                    .disabled(!updater.automaticallyChecks)
                LabeledContent("Version \(updater.currentVersion)") {
                    if let version = updater.availableVersion {
                        Button("Install \(version)…", action: updater.checkForUpdates)
                            .disabled(!updater.canCheck)
                    } else {
                        Button("Check Now", action: updater.checkForUpdates)
                            .disabled(!updater.canCheck)
                    }
                }
            }

            Section {
                LabeledContent("Stops the notch until you open Inlet again") {
                    Button("Quit Inlet") { NSApp.terminate(nil) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 480, height: 620)
    }

    private func visibility(_ id: String) -> Binding<Bool> {
        Binding(
            get: { !settings.hiddenCalendarIDs.contains(id) },
            set: { visible in
                if visible { settings.hiddenCalendarIDs.remove(id) } else { settings.hiddenCalendarIDs.insert(id) }
            })
    }
}
