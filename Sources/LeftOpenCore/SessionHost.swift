import Darwin
import Foundation

/// A terminal app LeftOpen knows how to bring a session up in. Anything else that hosts a
/// session (a GUI app running `claude -p`, an unknown terminal) is `.other` and is activated.
public enum TerminalFamily: String, Sendable, Equatable {
    case rex
    case terminal
    case iterm
    case ghostty
    case warp
    case wezterm
    case kitty
    case cmux
    case vscode
    case cursor
    case other

    public static func classify(bundleID: String?) -> TerminalFamily {
        switch bundleID {
        case "com.superlogical.rex", "com.superlogical.rex.server": .rex
        case "com.apple.Terminal": .terminal
        case "com.googlecode.iterm2": .iterm
        case "com.mitchellh.ghostty": .ghostty
        case "dev.warp.Warp-Stable", "dev.warp.Warp": .warp
        case "com.github.wez.wezterm": .wezterm
        case "net.kovidgoyal.kitty": .kitty
        case "com.cmuxterm.app": .cmux
        case "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders": .vscode
        case "com.todesktop.230313mzl4w4u92": .cursor
        default: .other
        }
    }

    /// Terminals whose AppleScript dictionary can select the tab holding a tty.
    public var selectsTabByTTY: Bool { self == .terminal || self == .iterm }
}

/// The app a session is shown in.
public struct HostApp: Sendable, Equatable {
    public let name: String
    public let bundleID: String?
    /// The app process found on the way up, when there was one (Rex's app is not an ancestor).
    public let pid: Int32?
    public var family: TerminalFamily { .classify(bundleID: bundleID) }

    public init(name: String, bundleID: String?, pid: Int32?) {
        self.name = name
        self.bundleID = bundleID
        self.pid = pid
    }
}

/// One place inside the host that can be selected before the app is brought forward.
public enum SessionPane: Sendable, Equatable {
    /// A Rex block, reached through the server's own executable and socket.
    case rex(block: String, executable: String, listen: String?)
    /// A herdr pane, focused with `herdr agent focus`.
    case herdr(pane: String, executable: String, socket: String?)
    /// A tmux pane (`%N`) on a server socket.
    case tmux(pane: String, executable: String, socket: String)
    /// A Terminal.app or iTerm2 tab, found by the tty it shows.
    case tab(tty: String)

    public var multiplexerName: String? {
        switch self {
        case .herdr: "herdr"
        case .tmux: "tmux"
        case .rex, .tab: nil
        }
    }
}

/// Where a session lives: the panes to select, outermost first, and the app to bring forward.
public struct SessionHost: Sendable, Equatable {
    public let app: HostApp?
    public let panes: [SessionPane]
    public let tty: String?

    public init(app: HostApp?, panes: [SessionPane], tty: String?) {
        self.app = app
        self.panes = panes
        self.tty = tty
    }

    /// The innermost multiplexer that is not the app itself (herdr, tmux).
    public var multiplexerName: String? { panes.last?.multiplexerName }

    /// "Rex", "herdr in cmux", "tmux", "Agent Desk".
    public var displayName: String? {
        switch (multiplexerName, app?.name) {
        case let (mux?, app?): "\(mux) in \(app)"
        case let (mux?, nil): mux
        case let (nil, app?): app
        case (nil, nil): nil
        }
    }

    /// What the button opens: the multiplexer when there is one, else the app.
    public var buttonName: String? { multiplexerName ?? app?.name }

    /// Whether a click can select the session's own pane or tab, not only raise the app.
    public var canSelectPane: Bool { !panes.isEmpty }
}

/// Reads about processes, so the walk can be tested without real ones.
public struct SessionHostProbe {
    public var parent: (Int32) -> Int32?
    public var executablePath: (Int32) -> String?
    public var arguments: (Int32) -> [String]
    public var environment: (Int32) -> [String: String]
    public var tty: (Int32) -> String?
    public var allPIDs: () -> [Int32]
    /// The bundle identifier and display name of an `.app` directory.
    public var bundleInfo: (String) -> (id: String?, name: String)?

    public init(parent: @escaping (Int32) -> Int32?, executablePath: @escaping (Int32) -> String?,
                arguments: @escaping (Int32) -> [String], environment: @escaping (Int32) -> [String: String],
                tty: @escaping (Int32) -> String?, allPIDs: @escaping () -> [Int32],
                bundleInfo: @escaping (String) -> (id: String?, name: String)?) {
        self.parent = parent
        self.executablePath = executablePath
        self.arguments = arguments
        self.environment = environment
        self.tty = tty
        self.allPIDs = allPIDs
        self.bundleInfo = bundleInfo
    }
}

public enum SessionHostResolver {
    static let maxSteps = 24
    /// A multiplexer client can itself run inside another multiplexer (herdr in a Rex block).
    static let maxDepth = 3

    public static func resolve(pid: Int32, probe: SessionHostProbe) -> SessionHost? {
        resolve(pid: pid, probe: probe, depth: 0)
    }

    private static func resolve(pid: Int32, probe: SessionHostProbe, depth: Int) -> SessionHost? {
        guard depth < maxDepth else { return nil }
        let environment = probe.environment(pid)
        let tty = probe.tty(pid)
        var current = pid
        for _ in 0..<maxSteps {
            guard let up = probe.parent(current), up > 1, up != current else { return nil }
            let path = probe.executablePath(up) ?? ""
            let arguments = probe.arguments(up)
            let name = (path as NSString).lastPathComponent

            if name == "rex", Array(arguments.dropFirst().prefix(2)) == ["server", "run"] {
                let rexApp = HostApp(name: "Rex", bundleID: "com.superlogical.rex", pid: nil)
                guard let block = environment["REX_BLOCK"], isRexID(block, kind: "block") else {
                    return SessionHost(app: rexApp, panes: [], tty: tty)
                }
                return SessionHost(app: rexApp, panes: [.rex(block: block, executable: path,
                                                             listen: unixListenAddress(arguments))], tty: tty)
            }
            if name == "herdr", arguments.dropFirst().first == "server" {
                let pane = environment["HERDR_PANE_ID"].flatMap { isPlainID($0) ? $0 : nil }
                let socket = environment["HERDR_SOCKET_PATH"].flatMap { $0.hasPrefix("/") ? $0 : nil }
                let outer = client(named: "herdr", server: up, probe: probe, depth: depth)
                let inner = pane.map { [SessionPane.herdr(pane: $0, executable: path, socket: socket)] } ?? []
                return SessionHost(app: outer?.app, panes: (outer?.panes ?? []) + inner, tty: tty)
            }
            if name == "tmux", probe.tty(up) == nil {
                let pane = environment["TMUX_PANE"].flatMap { isTmuxPane($0) ? $0 : nil }
                let socket = environment["TMUX"].flatMap(tmuxSocket)
                let outer = client(named: "tmux", server: up, probe: probe, depth: depth)
                var inner: [SessionPane] = []
                if let pane, let socket { inner = [.tmux(pane: pane, executable: path, socket: socket)] }
                return SessionHost(app: outer?.app, panes: (outer?.panes ?? []) + inner, tty: tty)
            }
            if let bundlePath = iTermHelperApp(path) ?? outermostApp(in: path),
               let info = probe.bundleInfo(bundlePath) {
                let app = HostApp(name: info.name, bundleID: info.id, pid: up)
                var panes: [SessionPane] = []
                if app.family.selectsTabByTTY, let tty { panes = [.tab(tty: tty)] }
                return SessionHost(app: app, panes: panes, tty: tty)
            }
            current = up
        }
        return nil
    }

    /// A multiplexer's server is detached; the window someone looks at belongs to one of its
    /// clients. Clients have a terminal, the server has none. The newest client with a host wins.
    private static func client(named name: String, server: Int32, probe: SessionHostProbe,
                               depth: Int) -> SessionHost? {
        let serverPath = probe.executablePath(server)
        let candidates = probe.allPIDs().filter { pid in
            guard pid != server, let path = probe.executablePath(pid),
                  (path as NSString).lastPathComponent == name, probe.tty(pid) != nil else { return false }
            // Same installation as the server, and not a one-shot command such as `herdr agent focus`.
            return (serverPath == nil || path == serverPath) && isClientInvocation(probe.arguments(pid))
        }
        for candidate in candidates.sorted(by: >) {
            if let host = resolve(pid: candidate, probe: probe, depth: depth + 1), host.app != nil {
                return host
            }
        }
        return nil
    }

    static func isClientInvocation(_ arguments: [String]) -> Bool {
        guard let first = arguments.dropFirst().first else { return true }
        return first.hasPrefix("-") || ["attach", "attach-session", "a", "new", "new-session", "session"].contains(first)
    }

    // MARK: - Parsing

    /// `<kind>:` then a 36-character UUID: only such ids are passed on to Rex.
    public static func isRexID(_ value: String, kind: String) -> Bool {
        guard value.hasPrefix(kind + ":") else { return false }
        let rest = value.dropFirst(kind.count + 1)
        return rest.count == 36 && rest.allSatisfy { $0.isHexDigit || $0 == "-" }
    }

    /// herdr ids look like `w7:pX`.
    static func isPlainID(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 64
            && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ":_-".contains($0)) }
    }

    static func isTmuxPane(_ value: String) -> Bool {
        value.count > 1 && value.hasPrefix("%") && value.dropFirst().allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// `TMUX` is `<socket>,<server pid>,<session>`.
    static func tmuxSocket(_ value: String) -> String? {
        guard let socket = value.split(separator: ",", omittingEmptySubsequences: false).first,
              socket.hasPrefix("/") else { return nil }
        return String(socket)
    }

    /// The server's `--listen unix:///…` address; a network address is never used.
    public static func unixListenAddress(_ arguments: [String]) -> String? {
        for (index, word) in arguments.enumerated() {
            let value: String?
            if word == "--listen", index + 1 < arguments.count { value = arguments[index + 1] }
            else if word.hasPrefix("--listen=") { value = String(word.dropFirst("--listen=".count)) }
            else { value = nil }
            if let value, value.hasPrefix("unix:///") { return value }
        }
        return nil
    }

    /// The outermost `.app` in a path: `Code.app/Contents/Frameworks/Code Helper.app/…` is `Code.app`.
    public static func outermostApp(in path: String) -> String? {
        let components = (path as NSString).pathComponents
        guard let index = components.firstIndex(where: { $0.count > 4 && $0.hasSuffix(".app") }) else { return nil }
        return NSString.path(withComponents: Array(components[...index]))
    }

    /// iTerm2 keeps its sessions in `~/Library/Application Support/iTerm2/iTermServer-*`, outside its bundle.
    static func iTermHelperApp(_ path: String) -> String? {
        let tail = (path as NSString).pathComponents.suffix(4)
        guard tail.count == 4, Array(tail.prefix(3)) == ["Library", "Application Support", "iTerm2"],
              tail.last?.hasPrefix("iTermServer") == true else { return nil }
        return "/Applications/iTerm.app"
    }

    /// `devname()` gives `ttys010`; a process without a terminal has none, or `??` from `ps`.
    public static func ttyPath(deviceName: String?) -> String? {
        guard let name = deviceName?.trimmingCharacters(in: .whitespaces), !name.isEmpty,
              name != "??", name != "?", !name.contains("/") || name.hasPrefix("/dev/") else { return nil }
        return name.hasPrefix("/dev/") ? name : "/dev/" + name
    }

    /// `KERN_PROCARGS2`: an `argc`, the executable path, NUL padding, the arguments, then the
    /// environment up to an empty string.
    public static func splitProcArgs(_ buffer: [UInt8]) -> (arguments: [String], environment: [String: String]) {
        let head = MemoryLayout<Int32>.size
        guard buffer.count > head else { return ([], [:]) }
        let argc = buffer[0..<head].enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
        var index = buffer[head...].firstIndex(of: 0) ?? buffer.endIndex
        while index < buffer.endIndex, buffer[index] == 0 { index += 1 }
        var arguments: [String] = []
        var environment: [String: String] = [:]
        while index < buffer.endIndex {
            let end = buffer[index...].firstIndex(of: 0) ?? buffer.endIndex
            let string = String(decoding: buffer[index..<end], as: UTF8.self)
            if arguments.count < argc {
                arguments.append(string)
            } else if end == index {
                break
            } else if let equals = string.firstIndex(of: "=") {
                let key = String(string[..<equals])
                if environment[key] == nil { environment[key] = String(string[string.index(after: equals)...]) }
            }
            index = end + 1
        }
        return (arguments, environment)
    }
}

// MARK: - The real process reads

extension SessionHostProbe {
    /// Reads the current user's processes; none of these need a permission.
    public static var live: SessionHostProbe {
        SessionHostProbe(
            parent: { kinfo($0).map { $0.kp_eproc.e_ppid } },
            executablePath: { pid in
                var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
                guard pid > 0, proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
                return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
            },
            arguments: { procArgs($0).map { SessionHostResolver.splitProcArgs($0).arguments } ?? [] },
            environment: { procArgs($0).map { SessionHostResolver.splitProcArgs($0).environment } ?? [:] },
            tty: { pid in
                guard let info = kinfo(pid), info.kp_eproc.e_tdev != -1,
                      let name = devname(info.kp_eproc.e_tdev, S_IFCHR) else { return nil }
                return SessionHostResolver.ttyPath(deviceName: String(cString: name))
            },
            allPIDs: {
                let count = proc_listallpids(nil, 0)
                guard count > 0 else { return [] }
                var pids = [Int32](repeating: 0, count: Int(count) + 64)
                let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<Int32>.size))
                return filled > 0 ? pids.prefix(Int(filled)).filter { $0 > 0 } : []
            },
            bundleInfo: { path in
                guard let bundle = Bundle(path: path) else { return nil }
                let info = bundle.infoDictionary ?? [:]
                let name = (info["CFBundleDisplayName"] as? String) ?? (info["CFBundleName"] as? String)
                    ?? ((path as NSString).lastPathComponent as NSString).deletingPathExtension
                return (bundle.bundleIdentifier, name)
            })
    }

    /// `KERN_PROC_PID` answers for every process, `login` (root) included; `proc_pidinfo` does not.
    private static func kinfo(_ pid: Int32) -> kinfo_proc? {
        guard pid > 0 else { return nil }
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info
    }

    private static func procArgs(_ pid: Int32) -> [UInt8]? {
        guard pid > 0 else { return nil }
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return Array(buffer[..<size])
    }
}
