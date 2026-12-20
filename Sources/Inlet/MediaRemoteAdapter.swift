import AppKit

/// What MediaRemote reports as playing, from any app.
struct SystemNowPlaying {
    var sourceBundleID: String
    var id: String
    var title: String
    var artist: String
    var album: String
    var duration: Double
    var elapsed: Double
    var sampledAt: Date
    var isPlaying: Bool
    var commands: Set<Int>
}

/// Runs the bundled mediaremote-adapter (Vendor/) and turns its output into
/// Now Playing updates.
///
/// Since macOS 15.4, apps can't read MediaRemote directly, but Apple's own
/// /usr/bin/perl still can, so the adapter framework is loaded into perl.
/// `stream` keeps one process running that prints a JSON line only when
/// something changes, so this is fully event-driven. Commands are one-off runs.
final class MediaRemoteAdapter: @unchecked Sendable {
    /// MRCommand IDs used by `send`.
    enum Command: Int {
        case play = 0, pause = 1, togglePlayPause = 2, nextTrack = 4, previousTrack = 5
        case skipForward = 17, skipBackward = 18, seek = 24
    }

    /// Called on the main queue with the latest state (nil when nothing is playing)
    /// and, when it changed, the artwork (`.some(nil)` means artwork was removed).
    var onUpdate: ((SystemNowPlaying?, NSImage??) -> Void)?

    private let perl = URL(fileURLWithPath: "/usr/bin/perl")
    private let script: URL
    private let framework: URL
    private let queue = DispatchQueue(label: "inlet.mediaremote")

    // Touched only on `queue`.
    private var process: Process?
    /// Write end held for the stream's lifetime; see `watchdog`.
    private var lifeline: Pipe?
    private var buffer = Data()
    private var state: [String: Any] = [:]
    private var wanted = false
    private var restartDelay: TimeInterval = 1

    /// The adapter bundled in Inlet.app, if present (it isn't under `swift run`).
    static func bundled() -> MediaRemoteAdapter? {
        guard let script = Bundle.main.url(forResource: "mediaremote-adapter", withExtension: "pl"),
              let frameworks = Bundle.main.privateFrameworksURL else { return nil }
        let framework = frameworks.appendingPathComponent("MediaRemoteAdapter.framework")
        guard FileManager.default.fileExists(atPath: framework.path) else { return nil }
        return MediaRemoteAdapter(script: script, framework: framework)
    }

    private init(script: URL, framework: URL) {
        self.script = script
        self.framework = framework
    }

    // MARK: Lifecycle

    /// Runs the adapter's self-test; a non-zero exit means MediaRemote is off limits
    /// (e.g. a future macOS closed the perl route). Calls back on the main queue.
    func checkFunctional(_ completion: @escaping (Bool) -> Void) {
        queue.async { [self] in
            let p = makeProcess(["test"])
            p.standardOutput = FileHandle.nullDevice
            p.standardError = FileHandle.nullDevice
            let done = DispatchSemaphore(value: 0)
            p.terminationHandler = { _ in done.signal() }
            var ok = false
            if (try? p.run()) != nil {
                if done.wait(timeout: .now() + 5) == .timedOut { p.terminate() } else { ok = p.terminationStatus == 0 }
            }
            DispatchQueue.main.async { completion(ok) }
        }
    }

    func start() {
        queue.async { [self] in
            wanted = true
            launchStream()
        }
    }

    func stop() {
        queue.async { [self] in
            wanted = false
            process?.terminate()
            process = nil
            lifeline = nil
            state = [:]
        }
    }

    // MARK: Commands

    func send(_ command: Command) {
        runOnce(["send", String(command.rawValue)])
    }

    func seek(to seconds: Double) {
        runOnce(["seek", String(Int64(max(seconds, 0) * 1_000_000))])
    }

    /// Runs a one-off command, logging the adapter's error if it fails (e.g. the
    /// source doesn't support that command).
    private func runOnce(_ arguments: [String]) {
        queue.async { [self] in
            let p = makeProcess(arguments)
            let errors = Pipe()
            p.standardOutput = FileHandle.nullDevice
            p.standardError = errors
            p.terminationHandler = { proc in
                guard proc.terminationStatus != 0 else { return }
                let message = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                NSLog("Inlet: mediaremote-adapter %@ failed: %@", arguments.joined(separator: " "),
                      message.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            do { try p.run() } catch { NSLog("Inlet: couldn't run mediaremote-adapter: %@", "\(error)") }
        }
    }

    // MARK: Stream

    private func makeProcess(_ arguments: [String]) -> Process {
        let p = Process()
        p.executableURL = perl
        p.arguments = [script.path, framework.path] + arguments
        return p
    }

    /// Runs the stream as a child of a tiny perl watchdog that blocks reading
    /// stdin. Inlet holds the other end of that pipe, so when Inlet exits for any
    /// reason (even a crash or force-quit, where no cleanup code runs) the OS
    /// closes it, the read returns, and the watchdog stops the adapter. It also
    /// exits when the adapter does, so the restart logic still sees it end.
    private static let watchdog = #"""
    my $pid = fork();
    die "fork failed" unless defined $pid;
    if ($pid == 0) { exec('/usr/bin/perl', @ARGV) or exit 1; }
    $SIG{CHLD} = sub { exit 0 };
    $SIG{TERM} = sub { kill 'TERM', $pid; exit 0 };
    1 while sysread(STDIN, my $buf, 512);
    kill 'TERM', $pid;
    """#

    private func launchStream() {
        guard wanted, process == nil else { return }
        // Diffs keep updates tiny (artwork is only resent when it changes);
        // a short debounce coalesces bursts like track changes.
        let p = Process()
        p.executableURL = perl
        p.arguments = ["-e", Self.watchdog, "--", script.path, framework.path, "stream", "--debounce=50"]
        let lifeline = Pipe()
        p.standardInput = lifeline
        self.lifeline = lifeline
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self else { return }
            if data.isEmpty { handle.readabilityHandler = nil; return }
            self.queue.async { self.consume(data) }
        }
        p.terminationHandler = { [weak self] proc in
            guard let self else { return }
            self.queue.async { self.streamEnded(proc) }
        }
        buffer.removeAll()
        state = [:]
        do {
            try p.run()
            process = p
        } catch {
            scheduleRestart()
        }
    }

    private func streamEnded(_ proc: Process) {
        guard proc === process else { return }
        process = nil
        lifeline = nil
        scheduleRestart()
    }

    /// Restarts a crashed stream with exponential backoff (1 s … 60 s).
    private func scheduleRestart() {
        guard wanted else { return }
        let delay = restartDelay
        restartDelay = min(restartDelay * 2, 60)
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in self?.launchStream() }
    }

    private func consume(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: UInt8(ascii: "\n")) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            handleLine(Data(line))
        }
    }

    private func handleLine(_ line: Data) {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              object["type"] as? String == "data",
              let payload = object["payload"] as? [String: Any] else { return }
        restartDelay = 1 // healthy

        var artworkChange: NSImage?? = .none
        if object["diff"] as? Bool == true {
            for (key, value) in payload {
                if value is NSNull { state.removeValue(forKey: key) } else { state[key] = value }
            }
            if payload.keys.contains("artworkData") { artworkChange = .some(Self.decodeArtwork(state["artworkData"])) }
        } else {
            state = payload
            artworkChange = .some(Self.decodeArtwork(state["artworkData"]))
        }

        let info = Self.parse(state)
        DispatchQueue.main.async { [weak self] in self?.onUpdate?(info, artworkChange) }
    }

    // MARK: Parsing

    private static let isoFormatters: [ISO8601DateFormatter] = {
        let plain = ISO8601DateFormatter()
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return [fractional, plain]
    }()

    private static func decodeArtwork(_ value: Any?) -> NSImage? {
        guard let base64 = value as? String, let data = Data(base64Encoded: base64) else { return nil }
        return NSImage(data: data)
    }

    private static func parse(_ s: [String: Any]) -> SystemNowPlaying? {
        guard let title = s["title"] as? String, !title.isEmpty,
              let bundle = (s["parentApplicationBundleIdentifier"] as? String) ?? (s["bundleIdentifier"] as? String)
        else { return nil }
        let timestamp = (s["timestamp"] as? String).flatMap { str in isoFormatters.lazy.compactMap { $0.date(from: str) }.first }
        let commands = (s["supportedCommands"] as? [[String: Any]] ?? [])
            .filter { $0["enabled"] as? Bool ?? true }
            .compactMap { $0["id"] as? Int }
        let id = (s["contentItemIdentifier"] as? String)
            ?? (s["uniqueIdentifier"]).map { "\($0)" }
            ?? "\(bundle)|\(title)"
        return SystemNowPlaying(
            sourceBundleID: bundle, id: id, title: title,
            artist: s["artist"] as? String ?? "", album: s["album"] as? String ?? "",
            duration: s["duration"] as? Double ?? 0,
            elapsed: s["elapsedTime"] as? Double ?? 0,
            sampledAt: timestamp ?? Date(),
            isPlaying: s["playing"] as? Bool ?? ((s["playbackRate"] as? Double ?? 0) > 0),
            commands: Set(commands))
    }
}
