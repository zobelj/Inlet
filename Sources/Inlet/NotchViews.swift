import SwiftUI
import AppKit

/// Shape animations.
///
/// The bouncy spring overshoots its target. That's lovely when growing, and
/// invisible when collapsing to idle (the undershoot hides behind the physical
/// notch). But collapsing onto a *visible* resting state (the live activity or a
/// peek) would dip below its height and spring back, so those settle smoothly.
enum NotchAnimation {
    static let bouncy = Animation.spring(response: 0.38, dampingFraction: 0.78)
    static let settle = Animation.smooth(duration: 0.30)
}

extension NotchViewModel {
    /// Animation for whatever transition leads into the current state.
    var transitionAnimation: Animation {
        isExpanded || mode == .idle ? NotchAnimation.bouncy : NotchAnimation.settle
    }

    /// Animation for expanding/collapsing, decided before the state changes.
    func animation(expanding: Bool) -> Animation {
        expanding || (peek == nil && !isMusicPlaying) ? NotchAnimation.bouncy : NotchAnimation.settle
    }
}

struct NotchRootView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var media: NowPlayingService
    @ObservedObject var battery: BatteryMonitor
    @ObservedObject var calendar: CalendarService
    @ObservedObject var camera: CameraMirror
    @ObservedObject var settings: AppSettings
    @ObservedObject var servers: LocalServersService
    let updater: UpdaterService

    var body: some View {
        let size = vm.containerSize
        let shape = NotchShape(topRadius: vm.topRadius, bottomRadius: vm.bottomRadius)

        ZStack(alignment: .top) {
            shape.fill(.black)
            content
                .padding(.horizontal, vm.topRadius)
                .transition(.opacity.combined(with: .scale(scale: 0.92, anchor: .top)))
                .id(contentID)
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .shadow(color: .black.opacity(vm.mode == .expanded ? 0.45 : 0), radius: 14, y: 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(vm.transitionAnimation, value: vm.mode)
        .animation(NotchAnimation.bouncy, value: vm.panel)
        .animation(vm.transitionAnimation, value: vm.wingWidth)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }

    /// Changing identity triggers the cross-fade between layouts.
    private var contentID: String {
        switch vm.mode {
        case .expanded: return "expanded-\(vm.panel)"
        case .peek:
            switch vm.peek {
            case .level(let l): return "peek-level-\(l.kind)"
            case .meeting(let m): return "peek-meeting-\(m.item.id)-\(m.phase)"
            case .update(let v): return "peek-update-\(v)"
            default: return "peek-power"
            }
        default: return "\(vm.mode)"
        }
    }

    @ViewBuilder private var content: some View {
        switch vm.mode {
        case .idle:
            Color.clear
        case .live:
            WingsView(vm: vm) {
                ArtworkView(image: media.artwork, fallbackIcon: media.sourceIcon, cornerRadius: 5)
                    .frame(width: vm.notchSize.height - 10, height: vm.notchSize.height - 10)
            } trailing: {
                EqualizerView(isPlaying: media.track?.isPlaying ?? false)
                    .frame(width: 18, height: 12)
            }
        case .peek:
            switch vm.peek {
            case .charging(let level):
                WingsView(vm: vm) {
                    Image(systemName: "bolt.fill").foregroundStyle(.green)
                } trailing: {
                    Text("\(level)%").font(.system(size: 12, weight: .semibold)).foregroundStyle(.green)
                }
            case .unplugged(let level):
                WingsView(vm: vm) {
                    Image(systemName: "powerplug")
                } trailing: {
                    Text("\(level)%").font(.system(size: 12, weight: .semibold))
                }
            case .level(let l):
                LevelHUDView(vm: vm, kind: l.kind, value: l.value, muted: l.muted)
            case .meeting(let m):
                MeetingAlertView(vm: vm, alert: m, calendar: calendar)
            case .update(let version):
                UpdateAlertView(vm: vm, version: version, install: updater.checkForUpdates)
            case nil:
                Color.clear
            }
        case .expanded:
            switch vm.panel {
            case .home:
                ExpandedView(vm: vm, media: media, battery: battery, calendar: calendar, servers: servers)
            case .mirror:
                MirrorView(vm: vm, battery: battery, camera: camera)
            case .servers:
                ServersPanelView(vm: vm, battery: battery, servers: servers)
            }
        }
    }
}

/// Places one view on each side of the hardware notch.
struct WingsView<Leading: View, Trailing: View>: View {
    @ObservedObject var vm: NotchViewModel
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 0) {
            leading.frame(width: vm.wingWidth)
            Spacer(minLength: vm.notchSize.width)
            trailing.frame(width: vm.wingWidth)
        }
        .frame(height: vm.notchSize.height)
    }
}

// MARK: - Volume / brightness HUD

struct LevelHUDView: View {
    @ObservedObject var vm: NotchViewModel
    let kind: SystemHUDService.Kind
    let value: Float
    let muted: Bool

    var body: some View {
        WingsView(vm: vm) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 22)
        } trailing: {
            HStack(spacing: 6) {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.2))
                        Capsule().fill(muted ? .white.opacity(0.35) : .white)
                            .frame(width: geo.size.width * CGFloat(muted ? 0 : value))
                    }
                }
                .frame(height: 5)
                .animation(.easeOut(duration: 0.15), value: value)
                .animation(.easeOut(duration: 0.15), value: muted)
            }
            .padding(.trailing, 14)
            .padding(.leading, 4)
        }
    }

    private var symbol: String { Self.symbol(kind: kind, value: value, muted: muted) }

    static func symbol(kind: SystemHUDService.Kind, value: Float, muted: Bool) -> String {
        switch kind {
        case .brightness:
            return value < 0.5 ? "sun.min.fill" : "sun.max.fill"
        case .volume:
            if muted || value == 0 { return "speaker.slash.fill" }
            if value < 0.34 { return "speaker.wave.1.fill" }
            if value < 0.67 { return "speaker.wave.2.fill" }
            return "speaker.wave.3.fill"
        }
    }
}

// MARK: - Expanded home panel

struct HeaderRow<Leading: View>: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var battery: BatteryMonitor
    var showCameraButton: Bool
    @ViewBuilder var leading: Leading

    var body: some View {
        HStack(spacing: 12) {
            ZStack(alignment: .leading) {
                leading.opacity(levelPeek == nil ? 1 : 0)
                if let p = levelPeek {
                    InlineLevelView(kind: p.kind, value: p.value, muted: p.muted)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.15), value: levelPeek == nil)
            Spacer(minLength: vm.notchSize.width + 16)
            if showCameraButton && vm.settings.showMirrorButton {
                Button { vm.panel = .mirror } label: {
                    Image(systemName: "web.camera")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 24, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .foregroundStyle(.secondary)
                .help("Camera mirror")
            }
            if battery.hasBattery { BatteryBadge(battery: battery) }
        }
        .frame(height: vm.notchSize.height)
    }
}

private extension HeaderRow {
    /// The volume/brightness change to show while the panel is open, if any.
    var levelPeek: NotchViewModel.Level? { vm.level }
}

/// Volume/brightness indicator that fits in the expanded panel's header row.
struct InlineLevelView: View {
    let kind: SystemHUDService.Kind
    let value: Float
    let muted: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: LevelHUDView.symbol(kind: kind, value: value, muted: muted))
                .font(.system(size: 12, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 20)
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.2))
                Capsule().fill(.white)
                    .frame(width: 120 * CGFloat(muted ? 0 : value))
            }
            .frame(width: 120, height: 5)
            .animation(.easeOut(duration: 0.15), value: value)
            .animation(.easeOut(duration: 0.15), value: muted)
        }
    }
}

struct ExpandedView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var media: NowPlayingService
    @ObservedObject var battery: BatteryMonitor
    @ObservedObject var calendar: CalendarService
    @ObservedObject var servers: LocalServersService

    private var hasColumns: Bool { vm.showsMediaColumn || vm.showsCalendarColumn }

    var body: some View {
        VStack(spacing: 6) {
            HeaderRow(vm: vm, battery: battery, showCameraButton: true) {
                Text(Date.now, format: .dateTime.weekday(.wide).month().day())
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
            }

            if vm.showsMediaColumn || vm.showsCalendarColumn {
            HStack(alignment: .center, spacing: 16) {
                if vm.showsMediaColumn {
                Group {
                    if media.track != nil {
                        NowPlayingCard(media: media)
                    } else {
                        HStack(spacing: 10) {
                            Image(systemName: "music.note").font(.title2).foregroundStyle(.secondary)
                            Text("Nothing playing").foregroundStyle(.secondary)
                            Spacer()
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                if vm.showsMediaColumn && vm.showsCalendarColumn {
                    Rectangle().fill(.white.opacity(0.1)).frame(width: 1).padding(.vertical, 6)
                }

                if vm.showsCalendarColumn {
                    CalendarColumn(calendar: calendar)
                        .frame(maxWidth: vm.showsMediaColumn ? 230 : .infinity)
                        .frame(maxHeight: .infinity)
                }
            }
            }

            if vm.showsServersRow {
                VStack(spacing: 10) {
                    if hasColumns {
                        Rectangle().fill(.white.opacity(0.1)).frame(height: 1)
                    }
                    ServerChipsRow(vm: vm, servers: servers, maxChips: vm.showsMediaColumn && vm.showsCalendarColumn ? 3 : 2)
                }
                .padding(.top, hasColumns ? 6 : 0)
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, hasColumns || vm.showsServersRow ? 14 : 0)
    }
}

// MARK: - Calendar

struct CalendarColumn: View {
    @ObservedObject var calendar: CalendarService

    var body: some View {
        switch calendar.access {
        case .unknown:
            prompt(icon: "calendar", text: "See your upcoming events", button: "Connect Calendar",
                   action: calendar.requestAccess)
        case .denied:
            prompt(icon: "calendar.badge.exclamationmark", text: "Calendar access is off", button: "Open Settings",
                   action: calendar.openPrivacySettings)
        case .granted:
            if calendar.events.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "calendar").font(.title3).foregroundStyle(.secondary)
                    Text("Nothing scheduled today or tomorrow")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture(perform: calendar.openCalendarApp)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(calendar.events.prefix(2)) { item in
                        EventRow(item: item, open: calendar.openCalendarApp)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
    }

    private func prompt(icon: String, text: String, button: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.title3).foregroundStyle(.secondary)
            Text(text).font(.system(size: 11)).foregroundStyle(.secondary)
            Button(button, action: action)
                .buttonStyle(PressScaleStyle())
                .font(.system(size: 11, weight: .semibold))
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule().fill(.white.opacity(0.15)))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct EventRow: View {
    let item: CalendarItem
    let open: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let now = context.date
            let isNow = !item.isAllDay && item.start <= now
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color(nsColor: item.color))
                    .frame(width: 3, height: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Text(subtitle(now: now))
                        .font(.system(size: 10.5))
                        .foregroundStyle(isNow ? Color(nsColor: item.color) : .secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if let url = item.meetingURL {
                    Button { NSWorkspace.shared.open(url) } label: {
                        Label("Join", systemImage: "video.fill")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 8).padding(.vertical, 4)
                            .background(Capsule().fill(Color.green.opacity(isNow ? 0.9 : 0.35)))
                    }
                    .buttonStyle(PressScaleStyle())
                    .help(url.host ?? "Join meeting")
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: open)
        }
    }

    private func subtitle(now: Date) -> String {
        let cal = Calendar.current
        let time = { (d: Date) in d.formatted(date: .omitted, time: .shortened) }
        let dayPrefix = cal.isDateInToday(item.start) ? "" : (cal.isDateInTomorrow(item.start) ? "Tomorrow · " : "")
        if item.isAllDay { return dayPrefix + "All day" }
        if item.start <= now { return "Now · until \(time(item.end))" }
        let minutes = Int(item.start.timeIntervalSince(now) / 60)
        if minutes < 60 { return "In \(max(minutes, 1)) min · \(time(item.start))" }
        return dayPrefix + "\(time(item.start)) – \(time(item.end))"
    }
}

// MARK: - Camera mirror

struct MirrorView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var battery: BatteryMonitor
    @ObservedObject var camera: CameraMirror

    var body: some View {
        VStack(spacing: 8) {
            HeaderRow(vm: vm, battery: battery, showCameraButton: false) {
                Button { vm.panel = .home } label: {
                    Label("Back", systemImage: "chevron.left")
                        .font(.system(size: 12, weight: .medium))
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .foregroundStyle(.secondary)
            }

            ZStack {
                RoundedRectangle(cornerRadius: 16).fill(.white.opacity(0.06))
                switch camera.access {
                case .granted, .unknown:
                    CameraPreview(camera: camera)
                case .denied:
                    VStack(spacing: 8) {
                        Image(systemName: "video.slash").font(.title2).foregroundStyle(.secondary)
                        Text("Camera access is off").foregroundStyle(.secondary)
                        Button("Open Settings", action: camera.openPrivacySettings)
                            .buttonStyle(PressScaleStyle())
                            .font(.system(size: 12, weight: .semibold))
                            .padding(.horizontal, 12).padding(.vertical, 5)
                            .background(Capsule().fill(.white.opacity(0.15)))
                    }
                case .noCamera:
                    Text("No camera found").foregroundStyle(.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 16))
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 16)
    }
}

struct NowPlayingCard: View {
    @ObservedObject var media: NowPlayingService

    var body: some View {
        HStack(spacing: 14) {
            Button(action: media.openPlayer) {
                ArtworkView(image: media.artwork, fallbackIcon: media.sourceIcon,
                            badge: media.sourceIcon, cornerRadius: 12)
                    .frame(width: 76, height: 76)
            }
            .buttonStyle(.plain)
            .help(sourceName.map { "Open \($0)" } ?? "Open player")

            VStack(alignment: .leading, spacing: 4) {
                Text(media.track?.title ?? "")
                    .font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(media.track?.artist ?? "")
                    .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)

                ProgressRow(media: media).padding(.top, 2)

                HStack(spacing: 26) {
                    if let back = skipSymbols?.back {
                        ControlButton(symbol: back, size: 14, action: media.previous)
                    }
                    ControlButton(symbol: media.track?.isPlaying == true ? "pause.fill" : "play.fill",
                                  size: 20, action: media.playPause)
                    if let forward = skipSymbols?.forward {
                        ControlButton(symbol: forward, size: 14, action: media.next)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    /// Track skipping for music; ±N seconds for web video and podcasts.
    private var skipSymbols: (back: String, forward: String)? {
        switch media.track?.controls ?? .tracks {
        case .tracks: return ("backward.fill", "forward.fill")
        case .interval(let n): return ("gobackward.\(n)", "goforward.\(n)")
        case .none: return nil
        }
    }

    private var sourceName: String? {
        guard let id = media.track?.sourceBundleID,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }
}

struct ProgressRow: View {
    @ObservedObject var media: NowPlayingService

    var body: some View {
        if (media.track?.duration ?? 0) <= 0 {
            // Live streams have no duration: no bar to show.
            HStack(spacing: 5) {
                Circle().fill(.red).frame(width: 6, height: 6)
                Text("LIVE").font(.system(size: 9.5, weight: .bold))
            }
            .foregroundStyle(.secondary)
            .frame(height: 14)
        } else {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                let pos = media.currentPosition(at: context.date)
                let dur = max(media.track?.duration ?? 0, 0.001)
                HStack(spacing: 8) {
                    Text(format(pos)).monospacedDigit()
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(.white.opacity(0.2))
                            Capsule().fill(.white).frame(width: geo.size.width * min(pos / dur, 1))
                        }
                        .frame(height: 4)
                        .frame(maxHeight: .infinity)
                        // Click anywhere on the bar to jump there, when the source allows it.
                        .contentShape(Rectangle())
                        .onTapGesture { location in
                            guard media.track?.canSeek == true, geo.size.width > 0 else { return }
                            media.seek(to: dur * Double(min(max(location.x / geo.size.width, 0), 1)))
                        }
                    }
                    .frame(height: 12)
                    Text(format(dur)).monospacedDigit()
                }
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            }
        }
    }

    private func format(_ s: Double) -> String {
        let total = Int(s.rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, sec = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, sec) : String(format: "%d:%02d", m, sec)
    }
}

struct ControlButton: View {
    let symbol: String
    let size: CGFloat
    let action: () -> Void

    // Avoids @State: Command Line Tools ship without the SwiftUI macro plugin.
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size))
                .frame(width: 30, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
    }
}

struct PressScaleStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.85 : 1)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

/// Artwork if the source provides it; otherwise the playing app's icon
/// (e.g. the browser for a web video), then a generic note.
struct ArtworkView: View {
    let image: NSImage?
    var fallbackIcon: NSImage? = nil
    /// Small app icon in the corner over real artwork, to show where it's playing.
    var badge: NSImage? = nil
    let cornerRadius: CGFloat

    var body: some View {
        GeometryReader { geo in
            let side = min(geo.size.width, geo.size.height)
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius).fill(.white.opacity(0.12))
                if let image {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                        .frame(width: geo.size.width, height: geo.size.height)
                } else if let fallbackIcon {
                    Image(nsImage: fallbackIcon).resizable().aspectRatio(contentMode: .fit)
                        .padding(side * 0.12)
                } else {
                    Image(systemName: "music.note").foregroundStyle(.secondary)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius))
            .overlay(alignment: .bottomTrailing) {
                if image != nil, let badge {
                    Image(nsImage: badge).resizable().aspectRatio(contentMode: .fit)
                        .frame(width: side * 0.36, height: side * 0.36)
                        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
                        .offset(x: side * 0.08, y: side * 0.08)
                }
            }
        }
    }
}

/// Animated "now playing" bars, driven entirely by Core Animation.
///
/// A SwiftUI TimelineView would re-evaluate the view body every frame (60–120
/// times a second) for as long as music plays. Keyframe animations on CALayers
/// are handed to the render server once and run there, costing the app nothing.
struct EqualizerView: NSViewRepresentable {
    let isPlaying: Bool

    func makeNSView(context: Context) -> EqualizerLayerView { EqualizerLayerView() }
    func updateNSView(_ view: EqualizerLayerView, context: Context) { view.setPlaying(isPlaying) }

    final class EqualizerLayerView: NSView {
        private let bars: [CALayer] = (0..<4).map { _ in CALayer() }
        private var playing: Bool?

        // Distinct, non-repeating-looking rhythms per bar.
        private let patterns: [[CGFloat]] = [
            [0.35, 0.9, 0.5, 1.0, 0.4],
            [0.8, 0.4, 1.0, 0.55, 0.75],
            [0.5, 1.0, 0.35, 0.8, 0.6],
            [0.9, 0.55, 0.7, 0.35, 1.0],
        ]
        private let durations: [CFTimeInterval] = [1.1, 0.9, 1.25, 1.0]

        override init(frame: NSRect) {
            super.init(frame: frame)
            wantsLayer = true
            for bar in bars {
                bar.backgroundColor = NSColor.white.cgColor
                bar.cornerRadius = 1.5
                bar.transform = CATransform3DMakeScale(1, 0.3, 1)
                layer?.addSublayer(bar)
            }
        }

        required init?(coder: NSCoder) { fatalError() }

        override func layout() {
            super.layout()
            let width: CGFloat = 3, spacing: CGFloat = 2
            let total = CGFloat(bars.count) * width + CGFloat(bars.count - 1) * spacing
            var x = (bounds.width - total) / 2
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for bar in bars {
                bar.bounds = CGRect(x: 0, y: 0, width: width, height: bounds.height)
                bar.position = CGPoint(x: x + width / 2, y: bounds.midY)
                x += width + spacing
            }
            CATransaction.commit()
        }

        func setPlaying(_ isPlaying: Bool) {
            guard isPlaying != playing else { return }
            playing = isPlaying
            for (i, bar) in bars.enumerated() {
                if isPlaying {
                    let anim = CAKeyframeAnimation(keyPath: "transform.scale.y")
                    anim.values = patterns[i]
                    anim.duration = durations[i]
                    anim.autoreverses = true
                    anim.repeatCount = .infinity
                    anim.calculationMode = .cubic
                    anim.isRemovedOnCompletion = false
                    bar.add(anim, forKey: "eq")
                } else {
                    bar.removeAnimation(forKey: "eq")
                }
            }
        }
    }
}

struct BatteryBadge: View {
    @ObservedObject var battery: BatteryMonitor

    var body: some View {
        HStack(spacing: 4) {
            Text("\(battery.level)%").font(.system(size: 11, weight: .medium)).monospacedDigit()
            Image(systemName: symbol)
                .symbolRenderingMode(.palette)
                .foregroundStyle(battery.level <= 20 && !battery.onAC ? .red : .white, .white.opacity(0.4))
            if battery.isCharging {
                Image(systemName: "bolt.fill").font(.system(size: 9)).foregroundStyle(.green)
            }
        }
        .foregroundStyle(.secondary)
    }

    private var symbol: String {
        switch battery.level {
        case ..<13: "battery.0percent"
        case ..<38: "battery.25percent"
        case ..<63: "battery.50percent"
        case ..<88: "battery.75percent"
        default: "battery.100percent"
        }
    }
}

// MARK: - Meeting alert

/// Shown 'N' minutes before and when a meeting starts. The whole card is a
/// click target that opens the meeting link (or Calendar if there's none).
struct MeetingAlertView: View {
    @ObservedObject var vm: NotchViewModel
    let alert: MeetingAlert
    @ObservedObject var calendar: CalendarService

    var body: some View {
        let item = alert.item
        VStack(spacing: 6) {
            HStack(spacing: 12) {
                ZStack(alignment: .leading) {
                    Label(alert.phase == .now ? "Starting now" : "Up next",
                          systemImage: alert.phase == .now ? "bell.badge.fill" : "calendar")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(alert.phase == .now ? Color(nsColor: item.color) : .secondary)
                        .opacity(vm.level == nil ? 1 : 0)
                    if let l = vm.level {
                        InlineLevelView(kind: l.kind, value: l.value, muted: l.muted)
                    }
                }
                Spacer(minLength: vm.notchSize.width + 16)
                Button(action: vm.dismissAlert) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(.white.opacity(0.12)))
                        .contentShape(Circle())
                }
                .buttonStyle(PressScaleStyle())
                .foregroundStyle(.secondary)
                .help("Dismiss")
            }
            .frame(height: vm.notchSize.height)

            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color(nsColor: item.color))
                    .frame(width: 3, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    TimelineView(.periodic(from: .now, by: 15)) { ctx in
                        Text(subtitle(now: ctx.date))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 8)
                Label(item.meetingURL != nil ? "Join" : "Open", systemImage: item.meetingURL != nil ? "video.fill" : "calendar")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(item.meetingURL != nil ? Color.green : .white.opacity(0.18)))
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 12)
        .contentShape(Rectangle())
        .onTapGesture {
            calendar.open(item)
            vm.dismissAlert()
        }
        .help(item.meetingURL?.host.map { "Join on \($0)" } ?? "Open in Calendar")
    }

    private func subtitle(now: Date) -> String {
        let time = alert.item.start.formatted(date: .omitted, time: .shortened)
        let minutes = Int((alert.item.start.timeIntervalSince(now) / 60).rounded(.up))
        if minutes <= 0 { return "Started at \(time)" }
        return "Starts in \(minutes) min · \(time)"
    }
}

// MARK: - Update alert

/// Gentle reminder that a new version is available; click to see what's new and install.
struct UpdateAlertView: View {
    @ObservedObject var vm: NotchViewModel
    let version: String
    let install: () -> Void

    var body: some View {
        VStack(spacing: 6) {
            HStack {
                Label("Update available", systemImage: "sparkles")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: vm.notchSize.width + 16)
                Button(action: vm.dismissAlert) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .bold))
                        .frame(width: 20, height: 20)
                        .background(Circle().fill(.white.opacity(0.12)))
                        .contentShape(Circle())
                }
                .buttonStyle(PressScaleStyle())
                .foregroundStyle(.secondary)
                .help("Later")
            }
            .frame(height: vm.notchSize.height)

            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 26))
                    .foregroundStyle(.white, .blue)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Inlet \(version)").font(.system(size: 14, weight: .semibold))
                    Text("See what's new and install").font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Text("Update")
                    .font(.system(size: 12, weight: .semibold))
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .background(Capsule().fill(Color.blue))
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 12)
        .contentShape(Rectangle())
        .onTapGesture {
            vm.dismissAlert()
            install()
        }
    }
}
