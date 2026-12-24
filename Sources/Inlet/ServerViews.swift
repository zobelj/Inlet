import SwiftUI

// MARK: - Chips on the home panel

/// A row of port chips under music and calendar. Clicking a chip opens it;
/// hovering grows it to show Open, Copy and Stop. "All N" expands into the list.
struct ServerChipsRow: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var servers: LocalServersService
    let maxChips: Int

    var body: some View {
        let list = servers.visible
        HStack(spacing: 8) {
            Image(systemName: "server.rack")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .help("Local servers")
            ForEach(list.prefix(maxChips)) { server in
                ServerChip(vm: vm, servers: servers, server: server)
            }
            Spacer(minLength: 0)
            Button { vm.panel = .servers } label: {
                HStack(spacing: 5) {
                    Text("All \(list.count)")
                    Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 9, weight: .semibold))
                }
                .font(.system(size: 11.5, weight: .medium))
                .padding(.horizontal, 8)
                .frame(height: 28)
                .contentShape(Capsule())
            }
            .buttonStyle(PressScaleStyle())
            .foregroundStyle(.secondary)
            .help("Show all servers")
        }
        .frame(height: 28)
    }
}

struct ServerChip: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var servers: LocalServersService
    let server: LocalServer

    var body: some View {
        let hovered = vm.hoveredServer == server.id
        let confirming = vm.confirmingStop == server.id
        let copied = vm.copiedServer == server.id

        HStack(spacing: 0) {
            Button { server.isHTTP ? servers.open(server) : vm.copyServer(server) } label: {
                HStack(spacing: 6) {
                    Circle().fill(.green).frame(width: 6, height: 6)
                    Text(verbatim: ":\(server.port)")
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    Text(copied ? "Copied" : server.project ?? server.shortName)
                        .font(.system(size: 11.5))
                        .foregroundStyle(copied ? AnyShapeStyle(.green) : AnyShapeStyle(.secondary))
                        .lineLimit(1)
                        .frame(maxWidth: 96, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .padding(.leading, 11)
                .padding(.trailing, hovered || confirming ? 6 : 11)
                .frame(height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(server.isHTTP ? "Open \(server.address)" : "Copy \(server.address)")

            if confirming {
                Button {
                    servers.stop(server)
                    vm.confirmingStop = nil
                } label: {
                    Text("Stop")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 9)
                        .frame(height: 22)
                        .background(Capsule().fill(Color.red.opacity(0.85)))
                }
                .buttonStyle(PressScaleStyle())
                .padding(.trailing, 3)
            } else if hovered {
                HStack(spacing: 0) {
                    if server.isHTTP {
                        MiniButton(symbol: "arrow.up.right", help: "Open in browser") { servers.open(server) }
                    }
                    MiniButton(symbol: "doc.on.doc", help: "Copy \(server.address)") { vm.copyServer(server) }
                    if server.canStop {
                        MiniButton(symbol: "stop.fill", help: "Stop \(server.shortName)", tint: Color(red: 1, green: 0.54, blue: 0.5)) {
                            vm.confirmingStop = server.id
                        }
                    }
                }
                .padding(.trailing, 3)
                .transition(.opacity)
            }
        }
        .background(Capsule().fill(.white.opacity(hovered || confirming ? 0.18 : 0.09)))
        .fixedSize()
        .onHover { inside in
            if inside {
                vm.hoveredServer = server.id
            } else if vm.hoveredServer == server.id {
                vm.hoveredServer = nil
                if confirming { vm.confirmingStop = nil }
            }
        }
        .contextMenu { ServerMenu(vm: vm, servers: servers, server: server) }
        .animation(.easeOut(duration: 0.15), value: hovered)
        .animation(.easeOut(duration: 0.15), value: confirming)
    }
}

private struct MiniButton: View {
    let symbol: String
    let help: String
    var tint: Color = .white.opacity(0.75)
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .bold))
                .frame(width: 22, height: 22)
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleStyle())
        .foregroundStyle(tint)
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Full list

struct ServersPanelView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var battery: BatteryMonitor
    @ObservedObject var servers: LocalServersService

    var body: some View {
        let list = servers.listed
        VStack(spacing: 0) {
            HeaderRow(vm: vm, battery: battery, showCameraButton: false) {
                Button { vm.panel = .home } label: {
                    Label("Back", systemImage: "chevron.left")
                        .font(.system(size: 12, weight: .medium))
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressScaleStyle())
                .foregroundStyle(.secondary)
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Local servers").font(.system(size: 13, weight: .semibold))
                Text(list.isEmpty ? "None running" : "\(list.count) listening")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .frame(height: 36)

            ScrollView(.vertical, showsIndicators: list.count > NotchViewModel.maxVisibleServerRows) {
                VStack(spacing: NotchViewModel.serverRowSpacing) {
                    if list.isEmpty {
                        Text("Start a dev server and it shows up here.")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: NotchViewModel.serverRowHeight)
                    }
                    ForEach(list) { server in
                        ServerRow(vm: vm, servers: servers, server: server)
                    }
                }
            }
            .frame(height: vm.serversListHeight)

            if vm.showsServersFooter {
                HStack {
                    Text(servers.showsHidden
                         ? "Including \(servers.hiddenCount) macOS & app ports"
                         : "\(servers.hiddenCount) macOS & app ports hidden")
                    Spacer()
                    Button(servers.showsHidden ? "Hide" : "Show all") { servers.showsHidden.toggle() }
                        .buttonStyle(PressScaleStyle())
                        .foregroundStyle(Color(red: 0.62, green: 0.8, blue: 1))
                        .fontWeight(.medium)
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
                .frame(height: 30)
            }
        }
        .padding(.horizontal, 18)
        .padding(.bottom, 16)
    }
}

struct ServerRow: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var servers: LocalServersService
    let server: LocalServer

    var body: some View {
        let hovered = vm.hoveredServer == server.id
        let confirming = vm.confirmingStop == server.id
        let stubborn = servers.stubborn.contains(server.pid)

        HStack(spacing: 12) {
            Circle()
                .fill(server.isHidden ? Color.white.opacity(0.35) : (stubborn ? .orange : .green))
                .frame(width: 7, height: 7)
            Text(verbatim: ":\(server.port)")
                .font(.system(size: 15, weight: .semibold, design: .monospaced))
                .frame(width: 66, alignment: .leading)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            VStack(alignment: .leading, spacing: 2) {
                Text(server.name)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                TimelineView(.periodic(from: .now, by: 30)) { context in
                    Text(subtitle(now: context.date))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            trailing(hovered: hovered, confirming: confirming, stubborn: stubborn)
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .frame(height: NotchViewModel.serverRowHeight)
        .background(RoundedRectangle(cornerRadius: 12).fill(.white.opacity(hovered || confirming ? 0.08 : 0)))
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onHover { inside in
            if inside {
                vm.hoveredServer = server.id
            } else if vm.hoveredServer == server.id {
                vm.hoveredServer = nil
            }
        }
        .contextMenu { ServerMenu(vm: vm, servers: servers, server: server) }
        .animation(.easeOut(duration: 0.12), value: hovered)
    }

    @ViewBuilder
    private func trailing(hovered: Bool, confirming: Bool, stubborn: Bool) -> some View {
        if stubborn {
            HStack(spacing: 6) {
                Text("Still running").font(.system(size: 11.5)).foregroundStyle(.secondary)
                Pill("Force Quit", fill: .red.opacity(0.85)) { servers.forceQuit(server) }
            }
        } else if confirming {
            HStack(spacing: 6) {
                Text("Stop \(server.shortName)?")
                    .font(.system(size: 11.5)).foregroundStyle(.white.opacity(0.7))
                    .lineLimit(1)
                    .padding(.trailing, 2)
                Pill("Cancel", fill: .white.opacity(0.14)) { vm.confirmingStop = nil }
                Pill("Stop", fill: .red.opacity(0.85)) {
                    servers.stop(server)
                    vm.confirmingStop = nil
                }
            }
        } else {
            HStack(spacing: 2) {
                if vm.copiedServer == server.id {
                    Text("Copied").font(.system(size: 11)).foregroundStyle(.green).padding(.trailing, 6)
                }
                if server.isHTTP {
                    Button { servers.open(server) } label: {
                        HStack(spacing: 4) {
                            Text("Open")
                            Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .bold))
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(Capsule().fill(Color.blue))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(PressScaleStyle())
                    .padding(.trailing, 4)
                    .help("Open \(server.address)")
                } else {
                    Text("TCP")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .overlay(RoundedRectangle(cornerRadius: 5).stroke(.white.opacity(0.2)))
                        .padding(.trailing, 6)
                        .help("Not a web server: Copy gives \(server.address)")
                }
                IconButton(symbol: "doc.on.doc", help: "Copy \(server.address)") { vm.copyServer(server) }
                if server.canStop {
                    IconButton(symbol: "stop.circle", help: "Stop \(server.shortName)") { vm.confirmingStop = server.id }
                }
            }
            .opacity(hovered ? 1 : 0)
        }
    }

    private func subtitle(now: Date) -> String {
        var parts: [String] = []
        if server.isHidden {
            parts.append("background")
        } else if let project = server.project {
            parts.append(project)
        } else {
            parts.append("PID \(server.pid)")
        }
        if let started = server.started { parts.append("up \(Self.uptime(now.timeIntervalSince(started)))") }
        return parts.joined(separator: " · ")
    }

    static func uptime(_ seconds: TimeInterval) -> String {
        let minutes = max(Int(seconds / 60), 0)
        if minutes < 1 { return "just now" }
        if minutes < 60 { return "\(minutes)m" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h \(String(format: "%02d", minutes % 60))m" }
        return "\(hours / 24)d"
    }
}

private struct Pill: View {
    let title: String
    let fill: Color
    let action: () -> Void

    init(_ title: String, fill: Color, action: @escaping () -> Void) {
        self.title = title
        self.fill = fill
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .padding(.horizontal, 12).padding(.vertical, 5)
                .background(Capsule().fill(fill))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleStyle())
    }
}

private struct IconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleStyle())
        .foregroundStyle(.secondary)
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Right-click menu

/// Everything you can do with a server, including what doesn't fit on screen.
struct ServerMenu: View {
    @ObservedObject var vm: NotchViewModel
    let servers: LocalServersService
    let server: LocalServer

    var body: some View {
        if server.isHTTP {
            Button("Open in Browser") { servers.open(server) }
        }
        Button(server.isHTTP ? "Copy URL" : "Copy Address") { vm.copyServer(server) }
        Button("Copy Port") { servers.copyText("\(server.port)") }
        Button("Copy PID (\(server.pid))") { servers.copyText("\(server.pid)") }
        if server.directory != nil {
            Button("Reveal Folder in Finder") { servers.reveal(server) }
        }
        if server.canStop {
            Divider()
            Button("Stop \(server.shortName)") { servers.stop(server) }
            Button("Force Quit \(server.shortName)") { servers.forceQuit(server) }
        }
    }
}
