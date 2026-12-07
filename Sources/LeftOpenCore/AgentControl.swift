import Darwin
import Foundation

/// Ends what an AI session holds: the browser its browser tool launched, or the whole session when it
/// holds computer use (screen control lasts until the session ends). Every target is re-verified
/// right before each signal, so a process that changed or a reused PID is never signalled.

/// Reads and signals processes, so the checks can be tested without real ones.
public struct AgentControlProbe {
    public var parent: (Int32) -> Int32?
    public var executablePath: (Int32) -> String?
    public var arguments: (Int32) -> [String]
    public var uid: (Int32) -> UInt32?
    /// Microseconds since 1970; two processes that share a PID never share a start time.
    public var startTime: (Int32) -> UInt64?
    /// Running and not a zombie.
    public var isAlive: (Int32) -> Bool
    public var send: (Int32, Int32) -> Int32
    public var sleep: (TimeInterval) -> Void
    public var readFile: (String) -> Data?
    public var currentUID: UInt32
    public var currentPID: Int32

    public init(parent: @escaping (Int32) -> Int32?, executablePath: @escaping (Int32) -> String?,
                arguments: @escaping (Int32) -> [String], uid: @escaping (Int32) -> UInt32?,
                startTime: @escaping (Int32) -> UInt64?, isAlive: @escaping (Int32) -> Bool,
                send: @escaping (Int32, Int32) -> Int32, sleep: @escaping (TimeInterval) -> Void,
                readFile: @escaping (String) -> Data?, currentUID: UInt32, currentPID: Int32) {
        self.parent = parent
        self.executablePath = executablePath
        self.arguments = arguments
        self.uid = uid
        self.startTime = startTime
        self.isAlive = isAlive
        self.send = send
        self.sleep = sleep
        self.readFile = readFile
        self.currentUID = currentUID
        self.currentPID = currentPID
    }
}

/// A verified browser to close: the one a session's Playwright or Chrome DevTools tool launched.
public struct BrowserClosePlan: Sendable, Equatable, Identifiable {
    public let sessionPID: Int32
    public let browserPID: Int32
    public let startTime: UInt64
    public let executablePath: String
    public let tool: BrowserUse.Tool
    public var id: String { "browser:\(browserPID):\(startTime)" }
}

/// A verified session to end so it lets go of computer use.
public struct ComputerUseReleasePlan: Sendable, Equatable, Identifiable {
    public let sessionPID: Int32
    public let sessionID: String
    public let sessionName: String?
    public let startTime: UInt64
    public let executablePath: String
    public var id: String { "release:\(sessionPID):\(startTime)" }
}

public enum AgentControlOutcome: Sendable, Equatable {
    /// Ended after the gentle signal(s).
    case ended
    /// Needed the stronger follow-up (SIGKILL for a browser, SIGTERM for a session).
    case endedAfterEscalation
    /// Still running after every signal.
    case stillRunning
    /// The process went away or changed identity before a later signal; nothing more was sent.
    case gone
}

public enum AgentControl {
    static let maxSteps = 24
    /// Arguments that mark a browser started for automation, never one the user opened.
    static let automationFlags = ["--user-data-dir", "--remote-debugging-port", "--remote-debugging-pipe",
                                  "--enable-automation", "--headless"]
    static let protectedPrefixes = ["/System/", "/usr/bin/", "/usr/sbin/", "/usr/libexec/", "/bin/", "/sbin/"]

    // MARK: Close a launched browser

    public static func planCloseBrowser(sessionPID: Int32, browserPID: Int32,
                                        probe: AgentControlProbe) throws -> BrowserClosePlan {
        let (path, tool) = try checkBrowser(sessionPID: sessionPID, browserPID: browserPID, probe: probe)
        guard let start = probe.startTime(browserPID) else {
            throw CloseError(L("PID \(browserPID) has no verified start time; refusing to close it.",
                               "无法确认 PID \(browserPID) 的启动时间，拒绝关闭。"))
        }
        return BrowserClosePlan(sessionPID: sessionPID, browserPID: browserPID, startTime: start,
                                executablePath: path, tool: tool)
    }

    public static func verify(_ plan: BrowserClosePlan, probe: AgentControlProbe) throws {
        guard probe.startTime(plan.browserPID) == plan.startTime else {
            throw CloseError(L("The browser closed or changed since you confirmed; nothing was signalled.",
                               "浏览器在确认后已关闭或发生变化，未发送任何信号。"))
        }
        let (path, tool) = try checkBrowser(sessionPID: plan.sessionPID, browserPID: plan.browserPID, probe: probe)
        guard path == plan.executablePath, tool == plan.tool else {
            throw CloseError(L("The browser changed since you confirmed; nothing was signalled.",
                               "浏览器在确认后发生变化，未发送任何信号。"))
        }
    }

    /// SIGTERM to the browser's main process (it closes its own helpers), then SIGKILL after ~3s
    /// only if that same process is still running.
    public static func closeBrowser(_ plan: BrowserClosePlan, probe: AgentControlProbe) throws -> AgentControlOutcome {
        try verify(plan, probe: probe)
        try signal(plan.browserPID, SIGTERM, probe: probe)
        if waitForExit(plan.browserPID, start: plan.startTime, seconds: 3, probe: probe) { return .ended }
        guard same(plan.browserPID, plan.startTime, probe: probe) else { return .gone }
        try signal(plan.browserPID, SIGKILL, probe: probe, alreadySignalled: true)
        return waitForExit(plan.browserPID, start: plan.startTime, seconds: 2, probe: probe) ? .endedAfterEscalation : .stillRunning
    }

    /// The browser's path and tool, if it is a browser main process the session's own browser tool launched.
    static func checkBrowser(sessionPID: Int32, browserPID: Int32,
                             probe: AgentControlProbe) throws -> (String, BrowserUse.Tool) {
        try checkOwnProcess(browserPID, probe: probe)
        guard browserPID != sessionPID else { throw CloseError(L("That is the session itself, not its browser.", "这是会话本身，不是它的浏览器。")) }
        guard let path = probe.executablePath(browserPID), LaunchedBrowser.isBrowserMain(path) else {
            throw CloseError(L("PID \(browserPID) is not a browser; nothing was signalled.", "PID \(browserPID) 不是浏览器，未发送任何信号。"))
        }
        guard let parent = probe.parent(browserPID), parent > 1 else {
            throw CloseError(L("This is your own browser (started by macOS), not one the session launched; LeftOpen won't close it.",
                               "这是你自己打开的浏览器（由 macOS 启动），不是会话启动的，LeftOpen 不会关闭它。"))
        }
        let args = probe.arguments(browserPID)
        guard args.contains(where: { arg in automationFlags.contains { arg.hasPrefix($0) } }) else {
            throw CloseError(L("PID \(browserPID) doesn't look like an automation browser; nothing was signalled.",
                               "PID \(browserPID) 看起来不是自动化浏览器，未发送任何信号。"))
        }
        // Walk up: the session's own browser tool (Playwright / Chrome DevTools) must come first, then the session.
        var tool: BrowserUse.Tool?
        var current: Int32? = parent
        for _ in 0..<maxSteps {
            guard let pid = current, pid > 1 else { break }
            if pid == sessionPID {
                guard let tool else { break }
                return (path, tool)
            }
            if tool == nil { tool = LaunchedBrowser.tool(forArguments: probe.arguments(pid)) }
            current = probe.parent(pid)
        }
        throw CloseError(L("This browser no longer belongs to the session's browser tool; nothing was signalled.",
                           "这个浏览器已不属于该会话的浏览器工具，未发送任何信号。"))
    }

    // MARK: Release computer use (ends the session)

    public static func sessionsDirectory(home: String = NSHomeDirectory(),
                                         environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let path = environment["LEFTOPEN_AGENT_SESSIONS_DIR"], !path.isEmpty { return path }
        return "\(home)/.claude/sessions"
    }

    public static func planReleaseComputerUse(sessionPID: Int32, lockPath: String = ComputerUseLock.lockPath(),
                                              sessionsDirectory: String = AgentControl.sessionsDirectory(),
                                              probe: AgentControlProbe) throws -> ComputerUseReleasePlan {
        let (sessionID, name, path) = try checkRelease(sessionPID: sessionPID, lockPath: lockPath,
                                                       sessionsDirectory: sessionsDirectory, probe: probe)
        guard let start = probe.startTime(sessionPID) else {
            throw CloseError(L("PID \(sessionPID) has no verified start time; refusing to end it.", "无法确认 PID \(sessionPID) 的启动时间，拒绝结束。"))
        }
        return ComputerUseReleasePlan(sessionPID: sessionPID, sessionID: sessionID, sessionName: name,
                                      startTime: start, executablePath: path)
    }

    public static func verify(_ plan: ComputerUseReleasePlan, lockPath: String = ComputerUseLock.lockPath(),
                              sessionsDirectory: String = AgentControl.sessionsDirectory(),
                              probe: AgentControlProbe) throws {
        guard probe.startTime(plan.sessionPID) == plan.startTime else {
            throw CloseError(L("The session ended or changed since you confirmed; nothing was signalled.", "会话在确认后已结束或发生变化，未发送任何信号。"))
        }
        let (sessionID, _, path) = try checkRelease(sessionPID: plan.sessionPID, lockPath: lockPath,
                                                    sessionsDirectory: sessionsDirectory, probe: probe)
        guard sessionID == plan.sessionID, path == plan.executablePath else {
            throw CloseError(L("The session changed since you confirmed; nothing was signalled.", "会话在确认后发生变化，未发送任何信号。"))
        }
    }

    /// Ends the session the way Ctrl-C twice does, so it saves its conversation: SIGINT, a second
    /// SIGINT after a second, up to 15s to exit, then SIGTERM. The lock file is never touched; the
    /// session removes it as it exits.
    public static func releaseComputerUse(_ plan: ComputerUseReleasePlan, lockPath: String = ComputerUseLock.lockPath(),
                                          sessionsDirectory: String = AgentControl.sessionsDirectory(),
                                          probe: AgentControlProbe) throws -> AgentControlOutcome {
        try verify(plan, lockPath: lockPath, sessionsDirectory: sessionsDirectory, probe: probe)
        try signal(plan.sessionPID, SIGINT, probe: probe)
        if waitForExit(plan.sessionPID, start: plan.startTime, seconds: 1, probe: probe) { return .ended }
        guard same(plan.sessionPID, plan.startTime, probe: probe) else { return .gone }
        try signal(plan.sessionPID, SIGINT, probe: probe, alreadySignalled: true)
        if waitForExit(plan.sessionPID, start: plan.startTime, seconds: 15, probe: probe) { return .ended }
        guard same(plan.sessionPID, plan.startTime, probe: probe) else { return .gone }
        try signal(plan.sessionPID, SIGTERM, probe: probe, alreadySignalled: true)
        return waitForExit(plan.sessionPID, start: plan.startTime, seconds: 3, probe: probe) ? .endedAfterEscalation : .stillRunning
    }

    /// The session id, name and executable, if the lock and the session's own record both name this PID.
    static func checkRelease(sessionPID: Int32, lockPath: String, sessionsDirectory: String,
                             probe: AgentControlProbe) throws -> (String, String?, String) {
        try checkOwnProcess(sessionPID, probe: probe)
        guard let lock = probe.readFile(lockPath).flatMap(ComputerUseLock.parse), lock.pid == sessionPID else {
            throw CloseError(L("This session no longer holds computer use; nothing was signalled.", "该会话已不再占用电脑操控，未发送任何信号。"))
        }
        guard let data = probe.readFile("\(sessionsDirectory)/\(sessionPID).json"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = json["sessionId"] as? String, id == lock.sessionID,
              (json["pid"] as? NSNumber).map({ $0.int32Value == sessionPID }) ?? true
        else {
            throw CloseError(L("The computer-use lock and the session's record don't match; nothing was signalled.",
                               "电脑操控锁与会话记录不一致，未发送任何信号。"))
        }
        guard let path = probe.executablePath(sessionPID) else {
            throw CloseError(L("PID \(sessionPID) has no verified executable path.", "无法确认 PID \(sessionPID) 的可执行文件路径。"))
        }
        guard !protectedPrefixes.contains(where: { path.hasPrefix($0) }) else {
            throw CloseError(L("PID \(sessionPID) uses an operating-system executable; refusing to end it.", "PID \(sessionPID) 是系统程序，拒绝结束。"))
        }
        let name = (json["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (id, name?.isEmpty == false ? name : nil, path)
    }

    // MARK: Shared

    static func checkOwnProcess(_ pid: Int32, probe: AgentControlProbe) throws {
        guard probe.currentUID != 0 else { throw CloseError(L("Running as root is not supported.", "不支持以 root 身份运行。")) }
        guard pid > 1, pid != probe.currentPID else { throw CloseError(L("PID \(pid) is protected.", "PID \(pid) 受保护。")) }
        guard probe.isAlive(pid) else { throw CloseError(L("PID \(pid) is no longer running.", "PID \(pid) 已不在运行。")) }
        guard let uid = probe.uid(pid), uid == probe.currentUID else {
            throw CloseError(L("PID \(pid) belongs to another user.", "PID \(pid) 属于其他用户。"))
        }
    }

    static func same(_ pid: Int32, _ start: UInt64, probe: AgentControlProbe) -> Bool {
        probe.isAlive(pid) && probe.startTime(pid) == start
    }

    static func waitForExit(_ pid: Int32, start: UInt64, seconds: TimeInterval, probe: AgentControlProbe) -> Bool {
        let step = 0.25
        var waited: TimeInterval = 0
        while waited < seconds {
            probe.sleep(step)
            waited += step
            if !same(pid, start, probe: probe) { return true }
        }
        return !same(pid, start, probe: probe)
    }

    static func signal(_ pid: Int32, _ sig: Int32, probe: AgentControlProbe, alreadySignalled: Bool = false) throws {
        guard probe.send(pid, sig) == 0 else {
            let name = sig == SIGKILL ? "SIGKILL" : sig == SIGINT ? "SIGINT" : "SIGTERM"
            throw CloseError(L("\(name) could not be sent to PID \(pid): \(String(cString: strerror(errno))).",
                               "无法向 PID \(pid) 发送 \(name)：\(String(cString: strerror(errno)))。"),
                             signalSent: alreadySignalled)
        }
    }
}

// MARK: - The real process reads

extension AgentControlProbe {
    public static var live: AgentControlProbe {
        let host = SessionHostProbe.live
        return AgentControlProbe(
            parent: host.parent,
            executablePath: host.executablePath,
            arguments: host.arguments,
            uid: { kinfo($0).map { $0.kp_eproc.e_ucred.cr_uid } },
            startTime: { pid in
                kinfo(pid).map { UInt64($0.kp_proc.p_starttime.tv_sec) * 1_000_000 + UInt64($0.kp_proc.p_starttime.tv_usec) }
            },
            isAlive: { pid in
                guard let info = kinfo(pid) else { return false }
                return Int32(info.kp_proc.p_stat) != SZOMB
            },
            send: { kill($0, $1) },
            sleep: { Thread.sleep(forTimeInterval: $0) },
            readFile: { FileManager.default.contents(atPath: $0) },
            currentUID: getuid(),
            currentPID: getpid())
    }

    private static func kinfo(_ pid: Int32) -> kinfo_proc? {
        guard pid > 0 else { return nil }
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0, size > 0, info.kp_proc.p_pid == pid else { return nil }
        return info
    }
}
