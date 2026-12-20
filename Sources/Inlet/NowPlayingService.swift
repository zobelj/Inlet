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

struct Track: Equatable {
    var player: Player
    var id: String
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var position: Double
    var isPlaying: Bool
    var artworkURL: URL?
}

/// Now-playing info for Apple Music and Spotify, fully event-driven.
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
            subscribe()
        } else {
            observers.forEach { center, token in center.removeObserver(token) }
            observers.removeAll()
            snapshots.removeAll()
            publish()
        }
    }

    /// Re-reads every running player. Called when the panel opens.
    func resync() {
        guard isEnabled else { return }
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
        // Optimistic update; the player's notification confirms it.
        current.position = currentPosition(at: Date())
        current.isPlaying.toggle()
        snapshots[current.player] = Snapshot(track: current, sampledAt: Date())
        publish()
        send("playpause")
    }
    func next() { send("next track") }
    func previous() { send("previous track") }

    func openPlayer() {
        guard let player = track?.player,
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: player.rawValue) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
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
        return (Track(player: player, id: f[6], title: f[1], artist: f[2], album: f[3],
                      duration: num(f[4]), position: num(f[5]),
                      isPlaying: f[0] == "playing", artworkURL: URL(string: f[7])), .granted)
    }
}
