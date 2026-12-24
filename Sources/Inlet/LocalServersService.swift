import AppKit
import Combine
import Darwin

/// A TCP port that a process on this Mac is listening on.
struct LocalServer: Identifiable, Equatable {
    let pid: pid_t
    let port: UInt16
    /// What's running, from its command line: "next dev", "vite", "uvicorn".
    let name: String
    /// The tool alone, for tight spaces: "next", "vite".
    let shortName: String
    /// The folder it was started from, if that's a project folder.
    let directory: URL?
    let started: Date?
    /// False for databases and other ports a browser can't open.
    let isHTTP: Bool
    /// macOS services and app helpers: listed only when asked for, never stopped.
    let isHidden: Bool
    /// Apps such as Docker own their ports; stopping the process would quit the app.
    let canStop: Bool

    var id: String { "\(pid):\(port)" }
    var project: String? { directory?.lastPathComponent }
    var address: String { isHTTP ? "http://localhost:\(port)" : "localhost:\(port)" }
    var url: URL? { isHTTP ? URL(string: address) : nil }
}

/// Lists local servers, but only while someone is looking: each open notch
/// registers as a watcher, and with none the service does nothing at all.
@MainActor
final class LocalServersService: ObservableObject {
    @Published private(set) var all: [LocalServer] = []
    /// Also list macOS services and app helpers in the full list. The home panel's chips ignore it.
    @Published var showsHidden = false
    /// Processes that were asked to stop but are still running, so the UI can offer Force Quit.
    @Published private(set) var stubborn: Set<pid_t> = []

    /// Dev servers only: what the home panel's chips show.
    var visible: [LocalServer] { all.filter { !$0.isHidden } }
    /// The full list in the servers panel, with background ports too after "Show all".
    var listed: [LocalServer] { showsHidden ? all : visible }
    var hiddenCount: Int { all.filter(\.isHidden).count }

    private var enabled = false
    private var watchers = Set<ObjectIdentifier>()
    private var timer: Timer?
    private var scanning = false
    private let queue = DispatchQueue(label: "Inlet.LocalServers", qos: .utility)

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        if on { refresh() } else { all = []; stubborn = [] }
        updateTimer()
    }

    /// Called as a notch opens and closes. Refreshes right away on open.
    func setWatching(_ watcher: AnyObject, _ watching: Bool) {
        let id = ObjectIdentifier(watcher)
        if watching { watchers.insert(id) } else { watchers.remove(id) }
        if watching { refresh() }
        updateTimer()
    }

    private func updateTimer() {
        let needed = enabled && !watchers.isEmpty
        if needed, timer == nil {
            // Nothing announces a new listening socket, so look every couple of
            // seconds, and only while the notch is open. A scan takes ~3 ms.
            let t = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            t.tolerance = 0.5
            RunLoop.main.add(t, forMode: .common)
            timer = t
        } else if !needed {
            timer?.invalidate()
            timer = nil
        }
    }

    func refresh() {
        guard enabled, !scanning else { return }
        scanning = true
        queue.async { [weak self] in
            let found = PortScanner.scan()
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.scanning = false
                    guard self.enabled else { return }
                    if found != self.all { self.all = found }
                    let alive = Set(found.map(\.pid))
                    if !self.stubborn.isSubset(of: alive) { self.stubborn.formIntersection(alive) }
                }
            }
        }
    }

    // MARK: Actions

    func open(_ server: LocalServer) {
        guard let url = server.url else { return copy(server) }
        NSWorkspace.shared.open(url)
    }

    func copy(_ server: LocalServer) { copyText(server.address) }

    func copyText(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func reveal(_ server: LocalServer) {
        guard let dir = server.directory else { return }
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    /// Asks the process to quit (SIGTERM). If it's still around after a few
    /// seconds, it's marked stubborn and the UI offers Force Quit.
    func stop(_ server: LocalServer) {
        guard server.canStop, isSameProcess(server) else { return refresh() }
        kill(server.pid, SIGTERM)
        after(0.4) { $0.refresh() }
        after(3) { service in
            if kill(server.pid, 0) == 0, service.isSameProcess(server) {
                service.stubborn.insert(server.pid)
            }
            service.refresh()
        }
    }

    func forceQuit(_ server: LocalServer) {
        guard server.canStop, isSameProcess(server) else { return refresh() }
        kill(server.pid, SIGKILL)
        stubborn.remove(server.pid)
        after(0.3) { $0.refresh() }
    }

    /// Guards against the PID having been reused since the last scan.
    private func isSameProcess(_ server: LocalServer) -> Bool {
        PortScanner.startDate(of: server.pid) == server.started
    }

    private func after(_ seconds: TimeInterval, _ work: @escaping (LocalServersService) -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
            MainActor.assumeIsolated { if let self { work(self) } }
        }
    }
}

// MARK: - Scanning

/// Reads listening TCP sockets straight from the kernel with libproc. Only the
/// user's own processes are visible to it, which is exactly the set Inlet can stop.
enum PortScanner {
    static func scan() -> [LocalServer] {
        var seen = Set<String>()
        var result: [LocalServer] = []
        for pid in allPIDs() {
            let ports = listeningPorts(of: pid)
            guard !ports.isEmpty else { continue }
            let info = ListeningProcess(pid: pid)
            for port in ports.sorted() where seen.insert("\(pid):\(port)").inserted {
                result.append(info.server(port: port))
            }
        }
        return result.sorted { ($0.isHidden ? 1 : 0, $0.port) < ($1.isHidden ? 1 : 0, $1.port) }
    }

    static func startDate(of pid: pid_t) -> Date? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(info.pbi_start_tvsec))
    }

    private static func allPIDs() -> [pid_t] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(Int(max(count, 0))).filter { $0 > 0 }
    }

    /// IPv4 and IPv6 sockets on the same port come back as one entry.
    private static func listeningPorts(of pid: pid_t) -> Set<UInt16> {
        let bufferSize = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bufferSize > 0 else { return [] }
        let stride = MemoryLayout<proc_fdinfo>.stride
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(bufferSize) / stride)
        let filled = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, bufferSize)
        guard filled > 0 else { return [] }

        var ports = Set<UInt16>()
        let infoSize = Int32(MemoryLayout<socket_fdinfo>.size)
        for fd in fds.prefix(Int(filled) / stride) where fd.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            var socket = socket_fdinfo()
            guard proc_pidfdinfo(pid, fd.proc_fd, PROC_PIDFDSOCKETINFO, &socket, infoSize) == infoSize,
                  socket.psi.soi_kind == Int32(SOCKINFO_TCP) else { continue }
            let tcp = socket.psi.soi_proto.pri_tcp
            guard tcp.tcpsi_state == Int32(TSI_S_LISTEN) else { continue }
            ports.insert(UInt16(bigEndian: UInt16(truncatingIfNeeded: tcp.tcpsi_ini.insi_lport)))
        }
        return ports
    }
}

/// What a listening process is, gathered once per process per scan.
private struct ListeningProcess {
    let pid: pid_t
    let executable: String
    let arguments: [String]
    let workingDirectory: String
    let started: Date?

    init(pid: pid_t) {
        self.pid = pid
        var path = [CChar](repeating: 0, count: Int(4 * MAXPATHLEN))
        executable = proc_pidpath(pid, &path, UInt32(path.count)) > 0 ? String(cString: path) : ""
        arguments = Self.arguments(of: pid)

        var vnode = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        if proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &vnode, size) == size {
            workingDirectory = withUnsafeBytes(of: vnode.pvi_cdir.vip_path) {
                String(cString: $0.bindMemory(to: CChar.self).baseAddress!)
            }
        } else {
            workingDirectory = ""
        }
        started = PortScanner.startDate(of: pid)
    }

    func server(port: UInt16) -> LocalServer {
        let tool = Self.label(executable: executable, arguments: arguments)
        let app = devApp
        let hidden = app == nil && isBackgroundProcess(tool: tool.short)
        let name = app ?? tool.full
        let short = app ?? tool.short
        return LocalServer(
            pid: pid, port: port, name: name, shortName: short,
            directory: projectDirectory, started: started,
            isHTTP: !(Self.nonHTTPPorts.contains(port) || Self.nonHTTPTools.contains(short.lowercased())),
            isHidden: hidden,
            canStop: app == nil && !hidden)
    }

    // MARK: Classification

    /// Developer apps whose ports are worth listing, though they live in an app bundle.
    private static let devApps = ["Docker", "OrbStack", "Postgres", "Ollama", "LM Studio", "DBngin", "Herd", "MAMP"]

    /// Servers that are commonly run as background services (with "/" as their folder).
    private static let serviceTools: Set<String> = [
        "postgres", "mysqld", "mariadbd", "redis-server", "mongod", "memcached", "nginx", "httpd",
        "caddy", "ollama", "rabbitmq-server", "beam.smp", "elasticsearch", "minio", "dnsmasq",
    ]

    /// Tools that listen for their own purposes, not as a server you'd open.
    private static let noiseTools: Set<String> = ["claude"]

    private static let nonHTTPPorts: Set<UInt16> = [
        1433, 1521, 2181, 3306, 4222, 5432, 5672, 6379, 9042, 9092, 11211, 27017,
    ]
    private static let nonHTTPTools: Set<String> = [
        "postgres", "mysqld", "mariadbd", "redis-server", "mongod", "memcached", "beam.smp",
    ]

    /// The app bundle the executable is in. Interpreters inside a framework
    /// (Homebrew's Python runs from Python.framework/…/Python.app) don't count.
    private var bundleName: String? {
        guard !executable.contains(".framework/"), let range = executable.range(of: ".app/") else { return nil }
        return URL(fileURLWithPath: String(executable[..<range.lowerBound])).lastPathComponent
    }

    private var devApp: String? {
        guard let bundle = bundleName else { return nil }
        return Self.devApps.first { bundle.hasPrefix($0) }
    }

    private func isBackgroundProcess(tool: String) -> Bool {
        if Self.noiseTools.contains(tool.lowercased()) { return true }
        if bundleName != nil { return true }
        let systemPrefixes = ["/System/", "/usr/libexec/", "/usr/sbin/", "/sbin/"]
        if systemPrefixes.contains(where: executable.hasPrefix) { return true }
        // Launched by launchd rather than from a terminal in a project.
        if projectDirectory == nil && !Self.serviceTools.contains(tool.lowercased()) { return true }
        return false
    }

    private var projectDirectory: URL? {
        let home = NSHomeDirectory()
        guard !workingDirectory.isEmpty, workingDirectory != "/", workingDirectory != home else { return nil }
        return URL(fileURLWithPath: workingDirectory, isDirectory: true)
    }

    // MARK: Naming

    private static let interpreters: Set<String> = ["node", "bun", "deno", "ruby", "php", "perl", "java"]
    private static let subcommands: Set<String> = [
        "dev", "serve", "server", "start", "preview", "s", "runserver", "watch", "develop", "up",
    ]

    /// Turns a command line into a readable name: `node …/node_modules/.bin/vite` → "vite",
    /// `python -m uvicorn main:app` → "uvicorn", `ruby bin/rails server` → "rails server".
    static func label(executable: String, arguments: [String]) -> (full: String, short: String) {
        let arguments = arguments.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let exeName = clean(arguments.first.map(basename) ?? basename(executable))
        let fallback = basename(executable).isEmpty ? (exeName.isEmpty ? "process" : exeName)
                                                    : clean(basename(executable))
        let interpreter = fallback.lowercased()
        let isPython = interpreter.hasPrefix("python")
        guard interpreters.contains(interpreter) || isPython else {
            // Some tools retitle themselves (Next sets "next-server (v15.0.0)").
            return withSubcommand(exeName.isEmpty ? fallback : exeName, rest: Array(arguments.dropFirst()))
        }

        var rest = Array(arguments.dropFirst())
        if isPython, let m = rest.firstIndex(of: "-m"), m + 1 < rest.count {
            return withSubcommand(rest[m + 1], rest: Array(rest[(m + 2)...]))
        }
        // Skip flags and the interpreters' own subcommands ("bun run", "deno run -A").
        while let first = rest.first, first.hasPrefix("-") || ["run", "x", "exec", "-jar"].contains(first) {
            rest.removeFirst()
        }
        // No script left: the process may have retitled itself ("next-server (v15.0.0)").
        guard let script = rest.first else {
            let title = exeName.lowercased() == interpreter || exeName.isEmpty ? fallback : exeName
            return (title, title)
        }
        return withSubcommand(scriptName(script), rest: Array(rest.dropFirst()))
    }

    private static func withSubcommand(_ tool: String, rest: [String]) -> (full: String, short: String) {
        let tool = clean(tool)
        if let next = rest.first(where: { !$0.hasPrefix("-") }), subcommands.contains(next) {
            return ("\(tool) \(next)", tool)
        }
        return (tool, tool)
    }

    /// `…/node_modules/.bin/vite` → vite, `…/node_modules/@scope/pkg/dist/cli.js` → pkg.
    private static func scriptName(_ path: String) -> String {
        if let range = path.range(of: "node_modules/", options: .backwards) {
            var parts = path[range.upperBound...].split(separator: "/").map(String.init)
            if parts.first == ".bin", parts.count > 1 { return parts[1] }
            if parts.first?.hasPrefix("@") == true { parts.removeFirst() }
            if let pkg = parts.first { return pkg }
        }
        let name = basename(path)
        for ext in [".js", ".mjs", ".cjs", ".ts", ".mts", ".py", ".rb", ".jar"] where name.hasSuffix(ext) {
            return String(name.dropLast(ext.count))
        }
        return name
    }

    private static func basename(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    /// Drops a version suffix such as " (v15.0.0)".
    private static func clean(_ name: String) -> String {
        guard let paren = name.firstIndex(of: "(") else { return name.trimmingCharacters(in: .whitespaces) }
        return name[..<paren].trimmingCharacters(in: .whitespaces)
    }

    /// The process's argv, from sysctl KERN_PROCARGS2: argc, the executable
    /// path, padding, then the arguments, all NUL-separated.
    private static func arguments(of pid: pid_t) -> [String] {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return [] }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return [] }

        let argc = buffer.withUnsafeBytes { $0.load(as: Int32.self) }
        var index = MemoryLayout<Int32>.size
        while index < size, buffer[index] != 0 { index += 1 } // executable path
        while index < size, buffer[index] == 0 { index += 1 } // padding

        var args: [String] = []
        while args.count < argc, index < size {
            let start = index
            while index < size, buffer[index] != 0 { index += 1 }
            args.append(String(decoding: buffer[start..<index], as: UTF8.self))
            index += 1
        }
        return args
    }
}
