import AppKit
import SwiftUI

// MARK: - Model

/// Drives the welcome guide. (An ObservableObject rather than @State, because
/// SwiftUI's macros aren't available with the Command Line Tools alone.)
@MainActor
final class OnboardingModel: ObservableObject {
    enum Page: Int, CaseIterable { case welcome, tour, permissions, done }

    struct TourStep: Identifiable {
        let id: Int
        let icon: String
        let title: String
        let detail: String
        let demo: DemoState
    }

    @Published var page: Page = .welcome { didSet { pageChanged() } }
    @Published private(set) var demo: DemoState = .idle
    @Published private(set) var tourIndex = 0

    let tour: [TourStep] = [
        .init(id: 0, icon: "cursorarrow.motionlines", title: "Hover to open",
              detail: "Move your pointer onto the notch to open Inlet. Move away and it tucks back in.", demo: .expanded),
        .init(id: 1, icon: "music.note", title: "Now Playing",
              detail: "Music, podcasts, videos in your browser: whatever's playing shows beside the notch.", demo: .live),
        .init(id: 2, icon: "speaker.wave.2.fill", title: "Volume & brightness",
              detail: "The keys show a sleek level in the notch instead of the macOS pop-up.", demo: .volume),
        .init(id: 3, icon: "calendar", title: "Meetings",
              detail: "See what's next, and get an alert before each meeting. Click it to join.", demo: .meeting),
        .init(id: 4, icon: "web.camera", title: "Camera mirror",
              detail: "Check your camera angle before a call: click the camera icon in the open notch.", demo: .mirror),
    ]

    private var timer: Timer?
    private var welcomeCycle: [DemoState] = [.idle, .live, .expanded, .meeting]
    private var welcomeIndex = 0

    func start() { pageChanged() }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func next() { if let p = Page(rawValue: page.rawValue + 1) { page = p } }
    func back() { if let p = Page(rawValue: page.rawValue - 1) { page = p } }

    func selectTour(_ index: Int) {
        tourIndex = index
        demo = tour[index].demo
        restartTimer() // give the reader time before auto-advancing again
    }

    private func pageChanged() {
        switch page {
        case .welcome:
            welcomeIndex = 0
            demo = welcomeCycle[0]
        case .tour:
            demo = tour[tourIndex].demo
        case .permissions:
            demo = .volume
        case .done:
            demo = .expanded
        }
        restartTimer()
    }

    /// The demo only animates while the guide is open, and only on pages that cycle.
    private func restartTimer() {
        timer?.invalidate()
        timer = nil
        guard page == .welcome || page == .tour else { return }
        timer = Timer.scheduledTimer(withTimeInterval: page == .welcome ? 2.2 : 3.6, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.advance() }
        }
    }

    private func advance() {
        switch page {
        case .welcome:
            welcomeIndex = (welcomeIndex + 1) % welcomeCycle.count
            demo = welcomeCycle[welcomeIndex]
        case .tour:
            tourIndex = (tourIndex + 1) % tour.count
            demo = tour[tourIndex].demo
        default:
            break
        }
    }
}

// MARK: - Demo notch

enum DemoState: Hashable { case idle, live, volume, expanded, meeting, mirror }

/// A miniature, self-contained replica of the notch for the guide's hero area.
struct DemoNotch: View {
    let state: DemoState
    private let notch = CGSize(width: 104, height: 20)

    var body: some View {
        let size = self.size
        let shape = NotchShape(topRadius: isCard ? 9 : 4, bottomRadius: isCard ? 16 : 7)
        ZStack(alignment: .top) {
            shape.fill(.black)
            content
                .padding(.horizontal, isCard ? 9 : 4)
                .id(state)
                .transition(.opacity.combined(with: .scale(scale: 0.94, anchor: .top)))
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .shadow(color: .black.opacity(isCard ? 0.35 : 0), radius: 10, y: 4)
        .animation(.spring(response: 0.42, dampingFraction: 0.8), value: state)
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }

    private var isCard: Bool { [.expanded, .meeting, .mirror].contains(state) }

    private var size: CGSize {
        switch state {
        case .idle: return CGSize(width: notch.width + 8, height: notch.height)
        case .live: return CGSize(width: notch.width + 8 + 2 * 30, height: notch.height)
        case .volume: return CGSize(width: notch.width + 8 + 2 * 54, height: notch.height)
        case .expanded: return CGSize(width: 330, height: notch.height + 62)
        case .meeting: return CGSize(width: 290, height: notch.height + 44)
        case .mirror: return CGSize(width: 270, height: notch.height + 136)
        }
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .idle:
            Color.clear
        case .live:
            HStack(spacing: 0) {
                AlbumArt().frame(width: 13, height: 13)
                    .frame(width: 30)
                Spacer(minLength: notch.width)
                EqualizerView(isPlaying: true).frame(width: 15, height: 9)
                    .frame(width: 30)
            }
            .frame(height: notch.height)
        case .volume:
            HStack(spacing: 0) {
                Image(systemName: "speaker.wave.2.fill").font(.system(size: 9, weight: .semibold))
                    .frame(width: 54)
                Spacer(minLength: notch.width)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.2))
                    Capsule().fill(.white).frame(width: 22)
                }
                .frame(width: 36, height: 3)
                .frame(width: 54)
            }
            .frame(height: notch.height)
        case .expanded:
            VStack(spacing: 4) {
                header(leading: Text("Friday, December 19").font(.system(size: 7, weight: .medium)).foregroundStyle(.secondary),
                       trailing: Image(systemName: "battery.75percent").font(.system(size: 8)).foregroundStyle(.secondary))
                HStack(spacing: 8) {
                    AlbumArt().frame(width: 44, height: 44)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Midnight City").font(.system(size: 9, weight: .semibold))
                        Text("M83").font(.system(size: 7.5)).foregroundStyle(.secondary)
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.2))
                            Capsule().fill(.white).frame(width: 36)
                        }
                        .frame(width: 90, height: 2.5).padding(.top, 2)
                        HStack(spacing: 14) {
                            Image(systemName: "backward.fill")
                            Image(systemName: "pause.fill").font(.system(size: 10))
                            Image(systemName: "forward.fill")
                        }
                        .font(.system(size: 7))
                        .frame(width: 90).padding(.top, 2)
                    }
                    Rectangle().fill(.white.opacity(0.12)).frame(width: 0.5, height: 40)
                    VStack(alignment: .leading, spacing: 5) {
                        eventLine(color: .purple, title: "Design review", detail: "In 10 min")
                        eventLine(color: .orange, title: "1:1 with Sam", detail: "3:00 – 3:30 PM")
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(.horizontal, 6)
        case .meeting:
            VStack(spacing: 3) {
                header(leading: Label("Up next", systemImage: "calendar").font(.system(size: 7, weight: .semibold)).foregroundStyle(.secondary),
                       trailing: Image(systemName: "xmark.circle.fill").font(.system(size: 9)).foregroundStyle(.secondary))
                HStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 1).fill(.purple).frame(width: 2, height: 22)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Design review").font(.system(size: 9, weight: .semibold))
                        Text("Starts in 10 min · 2:00 PM").font(.system(size: 7)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Label("Join", systemImage: "video.fill")
                        .font(.system(size: 7.5, weight: .semibold))
                        .padding(.horizontal, 7).padding(.vertical, 3.5)
                        .background(Capsule().fill(.green))
                }
            }
            .padding(.horizontal, 6)
        case .mirror:
            VStack(spacing: 4) {
                header(leading: Label("Back", systemImage: "chevron.left").font(.system(size: 7, weight: .medium)).foregroundStyle(.secondary),
                       trailing: Image(systemName: "battery.75percent").font(.system(size: 8)).foregroundStyle(.secondary))
                ZStack {
                    LinearGradient(colors: [Color(red: 0.35, green: 0.3, blue: 0.28), Color(red: 0.18, green: 0.16, blue: 0.2)],
                                   startPoint: .top, endPoint: .bottom)
                    Image(systemName: "person.fill")
                        .font(.system(size: 62))
                        .foregroundStyle(.white.opacity(0.35))
                        .offset(y: 18)
                }
                .clipShape(RoundedRectangle(cornerRadius: 9))
            }
            .padding(.horizontal, 4)
            .padding(.bottom, 8)
        }
    }

    private func header<L: View, T: View>(leading: L, trailing: T) -> some View {
        HStack {
            leading
            Spacer(minLength: notch.width + 8)
            trailing
        }
        .frame(height: notch.height)
    }

    private func eventLine(color: Color, title: String, detail: String) -> some View {
        HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 1).fill(color).frame(width: 2, height: 16)
            VStack(alignment: .leading, spacing: 0) {
                Text(title).font(.system(size: 7.5, weight: .semibold))
                Text(detail).font(.system(size: 6.5)).foregroundStyle(.secondary)
            }
        }
    }
}

private struct AlbumArt: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(LinearGradient(colors: [.pink, .purple, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay(Image(systemName: "music.note").font(.system(size: 9)).foregroundStyle(.white.opacity(0.7)))
    }
}

/// A desktop-and-menu-bar backdrop for the demo notch.
private struct HeroView: View {
    let state: DemoState

    var body: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [Color(red: 0.36, green: 0.42, blue: 0.95),
                                    Color(red: 0.62, green: 0.38, blue: 0.86),
                                    Color(red: 0.96, green: 0.55, blue: 0.55)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            // Mock menu bar.
            HStack(spacing: 12) {
                Image(systemName: "apple.logo").font(.system(size: 9))
                Text("Finder").font(.system(size: 8, weight: .bold))
                Text("File").font(.system(size: 8))
                Text("Edit").font(.system(size: 8))
                Spacer()
                Image(systemName: "wifi").font(.system(size: 8))
                Image(systemName: "rectangle.tophalf.inset.filled").font(.system(size: 8))
                Text("Fri 9:41").font(.system(size: 8, weight: .medium))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(height: 20)
            .background(.white.opacity(0.14))
            DemoNotch(state: state)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - Pages

struct OnboardingView: View {
    @ObservedObject var model: OnboardingModel
    @ObservedObject var permissions: PermissionsService
    @ObservedObject var calendar: CalendarService
    @ObservedObject var camera: CameraMirror
    @ObservedObject var settings: AppSettings
    let finish: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HeroView(state: model.demo)
                .frame(height: 176)
                .padding([.horizontal, .top], 20)
                .padding(.top, 18)

            ZStack {
                page
                    .id(model.page)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .offset(x: 24)),
                                            removal: .opacity.combined(with: .offset(x: -24))))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity,
                   alignment: model.page == .welcome || model.page == .done ? .center : .top)
            .padding(.horizontal, 32)
            .padding(.top, 20)
            .animation(.smooth(duration: 0.3), value: model.page)

            footer
        }
        .frame(width: 620, height: 660)
    }

    @ViewBuilder private var page: some View {
        switch model.page {
        case .welcome: welcome
        case .tour: tour
        case .permissions: permissionsPage
        case .done: done
        }
    }

    private var welcome: some View {
        VStack(spacing: 10) {
            Text("Welcome to Inlet").font(.system(size: 28, weight: .bold))
            Text("Your MacBook's notch, put to work: music, meetings, volume and more, right where your eyes already are.")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
            Text("Free and open source.")
                .font(.system(size: 12))
                .foregroundStyle(.tertiary)
                .padding(.top, 4)
        }
        .padding(.bottom, 12)
    }

    private var tour: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("How it works").font(.system(size: 20, weight: .bold)).padding(.bottom, 6)
            ForEach(model.tour) { step in
                let selected = step.id == model.tourIndex
                Button { model.selectTour(step.id) } label: {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: step.icon)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(selected ? Color.white : Color.accentColor)
                            .frame(width: 28, height: 28)
                            .background(RoundedRectangle(cornerRadius: 7).fill(selected ? Color.accentColor : Color.accentColor.opacity(0.12)))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(step.title).font(.system(size: 13, weight: .semibold))
                            if selected {
                                Text(step.detail)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 10).fill(selected ? Color.primary.opacity(0.06) : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .animation(.smooth(duration: 0.25), value: model.tourIndex)
    }

    private var permissionsPage: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Permissions").font(.system(size: 20, weight: .bold))
                Text("All optional: allow what you'll use. You can change these any time in System Settings.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            VStack(spacing: 8) {
                    PermissionRow(icon: "keyboard", color: .gray, title: "Accessibility",
                                  detail: "Hides the macOS volume and brightness pop-ups so Inlet's can take over.",
                                  state: permissions.accessibility ? .granted : .action("Allow…") {
                                      PermissionsService.promptForAccessibility()
                                  })
                    PermissionRow(icon: "calendar", color: .red, title: "Calendars",
                                  detail: "Shows upcoming events and alerts you before meetings.",
                                  state: calendarState)
                    PermissionRow(icon: "web.camera", color: .green, title: "Camera",
                                  detail: "Powers the camera mirror. It's only on while the mirror is open.",
                                  state: cameraState)
                    // Only needed on the scripting fallback; the system-wide
                    // Now Playing source needs no permission at all.
                    ForEach(permissions.needsAutomation ? permissions.installedPlayers : [], id: \.self) { player in
                        PermissionRow(icon: player == .spotify ? "music.note.list" : "music.note",
                                      color: player == .spotify ? .green : .pink,
                                      title: "Control \(player.displayName)",
                                      detail: "Shows what's playing in \(player.displayName) and adds playback controls.",
                                      state: automationState(player))
                    }
            }
        }
    }

    private var done: some View {
        VStack(spacing: 14) {
            VStack(spacing: 6) {
                Text("You're all set").font(.system(size: 24, weight: .bold))
                Text("Hover the notch any time to try it.")
                    .font(.system(size: 14)).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 9) {
                tip("rectangle.tophalf.inset.filled", "Open **Settings** from Inlet's menu bar icon, or open Inlet again from **Applications** or **Spotlight**.")
                tip("slider.horizontal.3", "Turn features on or off, pick calendars and set alert times in Settings.")
                tip("sparkles", "Updates arrive quietly as a card in the notch.")
            }
            .frame(maxWidth: 420, alignment: .leading)
            Toggle("Launch Inlet when you log in", isOn: Binding(
                get: { settings.launchAtLogin },
                set: { settings.setLaunchAtLogin($0) }))
                .toggleStyle(.switch)
                .padding(.top, 4)
        }
        .padding(.bottom, 12)
    }

    private var footer: some View {
        HStack {
            Button("Back", action: model.back)
                .opacity(model.page == .welcome ? 0 : 1)
                .disabled(model.page == .welcome)
            Spacer()
            HStack(spacing: 7) {
                ForEach(OnboardingModel.Page.allCases, id: \.self) { p in
                    Circle()
                        .fill(p == model.page ? Color.primary : Color.primary.opacity(0.2))
                        .frame(width: 6, height: 6)
                }
            }
            Spacer()
            Button(primaryTitle) {
                model.page == .done ? finish() : model.next()
            }
            .keyboardShortcut(.defaultAction)
            .buttonStyle(.borderedProminent)
        }
        .controlSize(.large)
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
    }

    private var primaryTitle: String {
        switch model.page {
        case .welcome: "Get Started"
        case .done: "Start Using Inlet"
        default: "Continue"
        }
    }

    private func tip(_ icon: String, _ text: LocalizedStringKey) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: icon).foregroundStyle(Color.accentColor).frame(width: 18)
            Text(text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Permission states

    private var calendarState: PermissionRow.State {
        switch calendar.access {
        case .granted: .granted
        case .unknown: .action("Allow…", calendar.requestAccess)
        case .denied: .action("Open Settings…") { PermissionsService.openSettings("Privacy_Calendars") }
        }
    }

    private var cameraState: PermissionRow.State {
        switch camera.access {
        case .granted: .granted
        case .unknown: .action("Allow…", camera.requestAccess)
        case .denied: .action("Open Settings…") { PermissionsService.openSettings("Privacy_Camera") }
        case .noCamera: .note("No camera found")
        }
    }

    private func automationState(_ player: Player) -> PermissionRow.State {
        switch permissions.automation(for: player) {
        case .granted: .granted
        case .notDetermined: .action("Allow…") { permissions.requestAutomation(for: player) }
        case .denied: .action("Open Settings…") { PermissionsService.openSettings("Privacy_Automation") }
        case .notRunning: .action("Open \(player.displayName)…") { permissions.launch(player) }
        }
    }
}

struct PermissionRow: View {
    enum State {
        case granted
        case action(String, () -> Void)
        case note(String)
    }

    let icon: String
    let color: Color
    let title: String
    let detail: String
    let state: State

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(RoundedRectangle(cornerRadius: 7).fill(color.gradient))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            switch state {
            case .granted:
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.green)
                    .transition(.scale.combined(with: .opacity))
            case .action(let title, let action):
                Button(title, action: action).controlSize(.regular)
            case .note(let text):
                Text(text).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
        .animation(.spring(response: 0.35, dampingFraction: 0.75), value: isGranted)
    }

    private var isGranted: Bool {
        if case .granted = state { return true }
        return false
    }
}

// MARK: - Window

@MainActor
final class OnboardingController: NSObject, NSWindowDelegate {
    static let completedKey = "hasCompletedOnboarding"

    static var hasCompleted: Bool { UserDefaults.standard.bool(forKey: completedKey) }

    private let model = OnboardingModel()
    private let permissions: PermissionsService
    private var window: NSWindow?
    /// Called once the guide closes (finished or dismissed).
    var onClose: (() -> Void)?
    private let makeView: (OnboardingModel, PermissionsService, @escaping () -> Void) -> OnboardingView

    private var activeObserver: NSObjectProtocol?

    init(calendar: CalendarService, camera: CameraMirror, settings: AppSettings, media: NowPlayingService) {
        permissions = PermissionsService(media: media)
        // Returning from System Settings is when permissions change; re-read them then.
        activeObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated {
                camera.refreshAccess()
                calendar.start()
            }
        }
        makeView = { model, permissions, finish in
            OnboardingView(model: model, permissions: permissions, calendar: calendar,
                           camera: camera, settings: settings, finish: finish)
        }
    }

    func show() {
        if window == nil {
            let view = makeView(model, permissions) { [weak self] in self?.window?.close() }
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 660),
                                  styleMask: [.titled, .closable, .fullSizeContentView],
                                  backing: .buffered, defer: false)
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: view)
            window.delegate = self
            window.center()
            self.window = window
        }
        // Development aid: `open Inlet.app --args -InletOnboardingPage 2` opens on a given page.
        let startPage = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)["InletOnboardingPage"]
            .flatMap { ($0 as? String).flatMap(Int.init) ?? $0 as? Int }
            .flatMap(OnboardingModel.Page.init(rawValue:))
        model.page = startPage ?? .welcome
        model.start()
        permissions.refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        model.stop()
        // Closing early counts as done: the guide is always available from the menu.
        UserDefaults.standard.set(true, forKey: Self.completedKey)
        onClose?()
    }
}
