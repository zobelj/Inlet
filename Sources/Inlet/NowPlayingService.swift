import AppKit

enum Player: String, CaseIterable {
    case music = "com.apple.Music"
    case spotify = "com.spotify.client"

    var isRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: rawValue).isEmpty
    }

    /// Distributed notification the player broadcasts on play, pause and track change.
    var changeNotification: Notification.Name {
        switch self {
        case .music: Notification.Name("com.apple.Music.playerInfo")
        case .spotify: Notification.Name("com.spotify.client.PlaybackStateChanged")
        }
    }
}

/// Whether Inlet may send Apple Events to a player, learned from real script
/// results. (AEDeterminePermissionToAutomateTarget would be the textbook way to
/// check, but it never returns for Spotify, so Inlet doesn't use it.)
enum AutomationStatus: Equatable { case granted, denied, notDetermined }

/// Which transport buttons make sense for the current source.
enum TrackControls: Equatable {
    case tracks          // previous / next track
    case interval(Int)   // skip back / forward N seconds (e.g. web video)
    case none
}

struct Track: Equatable {
    /// Set for the Music/Spotify scripting fallback; nil for other sources.
    var player: Player?
    /// The app playing (for a browser tab, the browser itself).
    var sourceBundleID: String
    var id: String
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var position: Double
    var isPlaying: Bool
    var artworkURL: URL?
    var controls: TrackControls = .tracks
    var canSeek = false
    /// MRCommand IDs the source accepts (system backend only).
    var commands: Set<Int> = []
}

/// Now Playing, fully event-driven, from one of two backends:
///
/// - **System** (preferred): the bundled mediaremote-adapter streams whatever
///   macOS considers "now playing", from any app: browser tabs, Podcasts,
///   Spotify, Music, video players. See MediaRemoteAdapter.
/// - **Scripting** (fallback, if the adapter's self-test fails on some future
///   macOS): Music and Spotify only, described below.
///
/// Both players broadcast a distributed notification whenever playback
/// changes; Inlet listens for those instead of polling. Each notification
/// triggers one AppleScript read of that player (for exact position and
/// artwork). Between events, progress is extrapolated locally, and it is
/// re-synced once whenever the panel opens, since that is the only place the
/// progress bar is visible. macOS 15.4+ blocks third-party apps from the
/// private MediaRemote framework, so scripting the players is the reliable
/// public route. Only running players are queried, so Inlet never launches them.
@MainActor
final class NowPlayingService: ObservableObject {
    @Published private(set) var track: Track?
    @Published private(set) var artwork: NSImage?
    /// When `track.position` was last sampled, for smooth local interpolation.
    @Published private(set) var sampledAt = Date()
    /// Last known Automation permission per player, from actual script results.
    @Published private(set) var automation: [Player: AutomationStatus] = [:]

    enum Backend { case undecided, system, scripting }
    @Published private(set) var backend: Backend = .undecided
    /// Icon of the app that's playing, shown when there's no artwork.
    @Published private(set) var sourceIcon: NSImage?

    private let adapter = MediaRemoteAdapter.bundled()
    /// Result of the adapter's self-test, run once at launch. nil while pending.
    @Published private(set) var adapterFunctional: Bool?

    /// Whether Music/Spotify need Automation permission, i.e. Inlet is (or will
    /// be) on the scripting fallback. False while the self-test is pending.
    var needsAutomation: Bool { adapter == nil || adapterFunctional == false }

    init() {
        guard let adapter else { return }
        adapter.checkFunctional { [weak self] ok in
            guard let self else { return }
            self.adapterFunctional = ok
            if !ok { NSLog("Inlet: mediaremote-adapter self-test failed; using Music/Spotify scripting") }
            if self.isEnabled && self.backend == .undecided { self.chooseBackend() }
        }
    }

    private struct Snapshot { var track: Track; var sampledAt: Date }

    private let runner = ScriptRunner()
    private var snapshots: [Player: Snapshot] = [:]
    private var inFlight: Set<Player> = []
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var artworkTrackID: String?
    private(set) var isEnabled = false

    func setEnabled(_ enabled: Bool) {
        guard enabled != isEnabled else { return }
        isEnabled = enabled
        if enabled {
            chooseBackend()
        } else {
            adapter?.stop()
            backend = .undecided
            observers.forEach { center, token in center.removeObserver(token) }
            observers.removeAll()
            snapshots.removeAll()
            if backend == .system { applySystem(nil, artwork: .some(nil)) } else { publish() }
        }
    }

    /// Prefers the system-wide adapter; falls back to scripting if it's missing
    /// (e.g. `swift run`) or fails its self-test (e.g. a future macOS closes it).
    private func chooseBackend() {
        guard let adapter else { return useScripting() }
        // Still testing: init's callback calls back in here when it's done.
        guard let ok = adapterFunctional else { return }
        ok ? useSystem(adapter) : useScripting()
    }

    private func useSystem(_ adapter: MediaRemoteAdapter) {
        backend = .system
        adapter.onUpdate = { [weak self] info, artwork in
            MainActor.assumeIsolated { self?.applySystem(info, artwork: artwork) }
        }
        adapter.start()
    }

    private func useScripting() {
        backend = .scripting
        subscribe()
    }

    private func applySystem(_ info: SystemNowPlaying?, artwork change: NSImage??) {
        guard let info else {
            if track != nil { track = nil }
            artwork = nil
            updateSourceIcon(nil)
            return
        }
        let controls: TrackControls =
            info.commands.contains(MediaRemoteAdapter.Command.nextTrack.rawValue)
                || info.commands.contains(MediaRemoteAdapter.Command.previousTrack.rawValue) ? .tracks
            : info.commands.contains(MediaRemoteAdapter.Command.skipForward.rawValue) ? .interval(15)
            : .none
        let new = Track(player: Player(rawValue: info.sourceBundleID), sourceBundleID: info.sourceBundleID,
                        id: info.id, title: info.title, artist: info.artist, album: info.album,
                        duration: info.duration, position: info.elapsed, isPlaying: info.isPlaying,
                        artworkURL: nil, controls: controls,
                        canSeek: info.commands.contains(MediaRemoteAdapter.Command.seek.rawValue),
                        commands: info.commands)
        if new != track { track = new }
        if info.sampledAt != sampledAt { sampledAt = info.sampledAt }
        if case .some(let image) = change { artwork = image }
        updateSourceIcon(info.sourceBundleID)
    }

    private var sourceIconBundleID: String?
    private func updateSourceIcon(_ bundleID: String?) {
        guard bundleID != sourceIconBundleID else { return }
        sourceIconBundleID = bundleID
        sourceIcon = bundleID
            .flatMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
    }

    /// Re-reads every running player. Called when the panel opens.
    func resync() {
        // The system stream is always current; only the scripting fallback re-reads.
        guard isEnabled, backend == .scripting else { return }
        Player.allCases.filter(\.isRunning).forEach(fetch)
    }

    func currentPosition(at date: Date) -> Double {
        guard let track else { return 0 }
        let pos = track.isPlaying ? track.position + date.timeIntervalSince(sampledAt) : track.position
        return min(max(pos, 0), track.duration)
    }

    // MARK: Controls

    func playPause() {
        guard var current = track else { return }
        // Optimistic update; the next event confirms it.
        current.position = currentPosition(at: Date())
        current.isPlaying.toggle()
        if backend == .system {
            track = current
            sampledAt = Date()
            // Many sources (most web players) accept only separate Play and Pause.
            if current.commands.contains(MediaRemoteAdapter.Command.togglePlayPause.rawValue) {
                adapter?.send(.togglePlayPause)
            } else {
                adapter?.send(current.isPlaying ? .play : .pause)
            }
        } else if let player = current.player {
            snapshots[player] = Snapshot(track: current, sampledAt: Date())
            publish()
            send("playpause")
        }
    }

    func next() {
        guard backend == .system else { return send("next track") }
        if case .interval(let n) = track?.controls { skip(by: Double(n), fallback: .skipForward) } else { adapter?.send(.nextTrack) }
    }

    func previous() {
        guard backend == .system else { return send("previous track") }
        if case .interval(let n) = track?.controls { skip(by: -Double(n), fallback: .skipBackward) } else { adapter?.send(.previousTrack) }
    }

    /// Relative skips go through seek where the source allows it: web players
    /// handle "seek to" far more often than the skip commands.
    private func skip(by seconds: Double, fallback: MediaRemoteAdapter.Command) {
        if track?.canSeek == true { seek(to: currentPosition(at: Date()) + seconds) } else { adapter?.send(fallback) }
    }

    func seek(to seconds: Double) {
        guard backend == .system, var current = track, current.canSeek else { return }
        current.position = min(max(seconds, 0), current.duration)
        track = current
        sampledAt = Date()
        adapter?.seek(to: current.position)
    }

    /// Brings the playing app (for a browser tab, the browser) to the front.
    func openPlayer() {
        guard let bundleID = track?.sourceBundleID else { return }
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first {
            app.activate()
        } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())
        }
    }

    private func send(_ command: String) {
        guard let player = track?.player else { return }
        let runner = runner
        runner.queue.async {
            _ = runner.run("tell application id \"\(player.rawValue)\" to \(command)")
        }
    }

    // MARK: Events

    private func subscribe() {
        let distributed = DistributedNotificationCenter.default()
        for player in Player.allCases {
            let token = distributed.addObserver(forName: player.changeNotification, object: nil, queue: .main) { [weak self] note in
                let stopped = (note.userInfo?["Player State"] as? String) == "Stopped"
                MainActor.assumeIsolated { self?.playerDidChange(player, stopped: stopped) }
            }
            observers.append((distributed, token))
        }
        let workspace = NSWorkspace.shared.notificationCenter
        let token = workspace.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let player = app.bundleIdentifier.flatMap(Player.init(rawValue:)) else { return }
            MainActor.assumeIsolated { self?.remove(player) }
        }
        observers.append((workspace, token))
        resync()
    }

    private func playerDidChange(_ player: Player, stopped: Bool) {
        stopped ? remove(player) : fetch(player)
    }

    private func remove(_ player: Player) {
        snapshots[player] = nil
        publish()
    }

    /// One AppleScript read; overlapping requests for the same player coalesce.
    private func fetch(_ player: Player) {
        guard !inFlight.contains(player) else { return }
        inFlight.insert(player)
        let runner = runner
        runner.queue.async { [weak self] in
            let result = runner.fetch(player)
            let sampled = Date()
            DispatchQueue.main.async {
                guard let self else { return }
                self.inFlight.remove(player)
                self.record(result.status, for: player)
                guard self.isEnabled else { return }
                self.snapshots[player] = result.track.map { Snapshot(track: $0, sampledAt: sampled) }
                self.publish()
            }
        }
    }

    /// Sends one harmless command so macOS shows its consent prompt (or, if
    /// already decided, simply tells us the answer).
    func requestAutomation(for player: Player) {
        let runner = runner
        runner.queue.async { [weak self] in
            let status = runner.probe(player)
            DispatchQueue.main.async {
                guard let self else { return }
                self.record(status, for: player)
                if status == .granted && self.isEnabled { self.fetch(player) }
            }
        }
    }

    private func record(_ status: AutomationStatus?, for player: Player) {
        guard let status, automation[player] != status else { return }
        automation[player] = status
    }

    /// Shows the playing player, or else the most recently updated one.
    private func publish() {
        let all = snapshots.values
        let best = all.filter(\.track.isPlaying).max { $0.sampledAt < $1.sampledAt }
            ?? all.max { $0.sampledAt < $1.sampledAt }
        if best?.track != track { track = best?.track }
        if let best, best.sampledAt != sampledAt { sampledAt = best.sampledAt }
        updateSourceIcon(best?.track.sourceBundleID)

        guard let current = best?.track else {
            artwork = nil; artworkTrackID = nil
            return
        }
        guard current.id != artworkTrackID else { return }
        artworkTrackID = current.id
        artwork = nil
        loadArtwork(for: current)
    }

    private func loadArtwork(for t: Track) {
        if let url = t.artworkURL {
            URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
                let image = data.flatMap(NSImage.init(data:))
                DispatchQueue.main.async {
                    if self?.artworkTrackID == t.id { self?.artwork = image }
                }
            }.resume()
        } else if t.player == .music {
            let runner = runner
            runner.queue.async { [weak self] in
                let data = runner.run("tell application id \"com.apple.Music\" to get data of artwork 1 of current track")?.data
                let image = data.flatMap(NSImage.init(data:))
                DispatchQueue.main.async {
                    if self?.artworkTrackID == t.id { self?.artwork = image }
                }
            }
        }
    }
}

/// Owns compiled AppleScripts; only touched from `queue`.
final class ScriptRunner: @unchecked Sendable {
    let queue = DispatchQueue(label: "inlet.applescript", qos: .userInitiated)
    private var cache: [String: NSAppleScript] = [:]
    private static let sep = "~|~"

    func run(_ source: String) -> NSAppleEventDescriptor? { runChecked(source).result }

    /// Runs a script, returning its result or the AppleScript error number.
    func runChecked(_ source: String) -> (result: NSAppleEventDescriptor?, error: Int?) {
        let script: NSAppleScript
        if let cached = cache[source] {
            script = cached
        } else {
            guard let s = NSAppleScript(source: source) else { return (nil, nil) }
            cache[source] = s
            script = s
        }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        if let error { return (nil, error[NSAppleScript.errorNumber] as? Int ?? -1) }
        return (result, nil)
    }

    /// Maps an Apple Event error to what it says about permission.
    /// Any other outcome means the event reached the app, so access is granted.
    static func status(forError error: Int?) -> AutomationStatus? {
        switch error {
        case -1743: return .denied            // errAEEventNotPermitted
        case -1744: return .notDetermined     // errAEEventWouldRequireUserConsent
        case -600, -609: return nil           // not running / connection invalid: unknown
        default: return .granted
        }
    }

    func probe(_ player: Player) -> AutomationStatus? {
        Self.status(forError: runChecked("tell application id \"\(player.rawValue)\" to get player state").error)
    }

    func fetch(_ player: Player) -> (track: Track?, status: AutomationStatus?) {
        let d = "\"\(Self.sep)\""
        let source: String
        switch player {
        case .music:
            source = """
            tell application id "com.apple.Music"
                try
                    if player state is stopped then return ""
                    set t to current track
                    return (player state as string) & \(d) & (name of t) & \(d) & (artist of t) & \(d) & (album of t) & \(d) & ((duration of t) as string) & \(d) & ((player position) as string) & \(d) & ((database ID of t) as string) & \(d) & ""
                on error number errNum
                    return "~ERR~" & errNum
                end try
            end tell
            """
        case .spotify:
            source = """
            tell application id "com.spotify.client"
                try
                    if player state is stopped then return ""
                    set t to current track
                    return (player state as string) & \(d) & (name of t) & \(d) & (artist of t) & \(d) & (album of t) & \(d) & (((duration of t) / 1000) as string) & \(d) & ((player position) as string) & \(d) & (id of t) & \(d) & (artwork url of t)
                on error number errNum
                    return "~ERR~" & errNum
                end try
            end tell
            """
        }
        let (result, error) = runChecked(source)
        if let error { return (nil, Self.status(forError: error)) }
        guard let out = result?.stringValue, !out.isEmpty else { return (nil, .granted) }
        if out.hasPrefix("~ERR~") {
            return (nil, Self.status(forError: Int(out.dropFirst(5))))
        }
        let f = out.components(separatedBy: Self.sep)
        guard f.count >= 8 else { return (nil, .granted) }
        // AppleScript formats numbers with the user's locale decimal separator.
        func num(_ s: String) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? 0 }
        return (Track(player: player, sourceBundleID: player.rawValue, id: f[6], title: f[1], artist: f[2], album: f[3],
                      duration: num(f[4]), position: num(f[5]),
                      isPlaying: f[0] == "playing", artworkURL: URL(string: f[7])), .granted)
    }
}
