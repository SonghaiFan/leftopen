import AppKit
import Foundation
import LeftOpenCore

/// Brings an AI session's terminal forward: selects its pane or tab where the host can be asked
/// (Rex, herdr, tmux, Terminal.app, iTerm2), then activates the app. Nothing is typed into the
/// session and nothing is closed.
public enum SessionFocuser {
    public enum Outcome: Equatable, Sendable {
        /// The session's own pane or tab was selected and the app brought forward.
        case selected
        /// Only the app was brought forward; `hint` says why when there is something to do.
        case appOnly(hint: String?)
        case failed(String)
    }

    public static func open(_ host: SessionHost) async -> Outcome {
        let selection = await Task.detached(priority: .userInitiated) { () -> (Bool, String?) in
            var selected = !host.panes.isEmpty
            var hint: String?
            for pane in host.panes {
                switch select(pane) {
                case .done: continue
                case .notAuthorized:
                    selected = false
                    hint = L("Allow LeftOpen to control \(host.app?.name ?? "the terminal") in System Settings › Privacy & Security › Automation to jump to the exact tab.",
                             "在“系统设置 › 隐私与安全性 › 自动化”中允许 LeftOpen 控制 \(host.app?.name ?? "终端")，即可直接跳到对应标签页。")
                case .failed:
                    selected = false
                }
            }
            return (selected, hint)
        }.value
        let activated = await MainActor.run { activate(host) }
        guard activated else {
            return .failed(L("\(host.app?.name ?? "The terminal") isn't running.", "\(host.app?.name ?? "终端") 未在运行。"))
        }
        return selection.0 ? .selected : .appOnly(hint: selection.1)
    }

    // MARK: - Apps

    @MainActor
    private static func activate(_ host: SessionHost) -> Bool {
        guard let app = host.app else { return false }
        let running = app.pid.flatMap { NSRunningApplication(processIdentifier: $0) }
            ?? app.bundleID.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first }
        guard let running, !running.isTerminated else { return false }
        return running.activate(options: [.activateAllWindows])
    }

    // MARK: - Panes

    private enum Selection { case done, notAuthorized, failed }

    private static func select(_ pane: SessionPane) -> Selection {
        switch pane {
        case let .rex(block, executable, listen):
            return RexControl(executable: executable, listen: listen).focus(block: block) ? .done : .failed
        case let .herdr(id, executable, socket):
            var environment = ["HOME": NSHomeDirectory()]
            if let socket { environment["HERDR_SOCKET_PATH"] = socket }
            return Subprocess.run(executable, ["agent", "focus", id], environment: environment)?.status == 0 ? .done : .failed
        case let .tmux(id, executable, socket):
            let environment = ["HOME": NSHomeDirectory()]
            let window = Subprocess.run(executable, ["-S", socket, "select-window", "-t", id], environment: environment)
            let paneResult = Subprocess.run(executable, ["-S", socket, "select-pane", "-t", id], environment: environment)
            return window?.status == 0 && paneResult?.status == 0 ? .done : .failed
        case let .tab(tty):
            return selectTab(tty: tty)
        }
    }

    /// The tty is passed as an argument, never spliced into the script.
    private static let terminalScript = """
        on run argv
          set wanted to item 1 of argv
          tell application id "com.apple.Terminal"
            repeat with w in windows
              repeat with t in tabs of w
                if tty of t is wanted then
                  set selected of t to true
                  set index of w to 1
                  return "selected"
                end if
              end repeat
            end repeat
          end tell
          return "missing"
        end run
        """

    private static let iTermScript = """
        on run argv
          set wanted to item 1 of argv
          tell application id "com.googlecode.iterm2"
            repeat with w in windows
              repeat with t in tabs of w
                repeat with s in sessions of t
                  if tty of s is wanted then
                    select w
                    tell t to select
                    tell s to select
                    return "selected"
                  end if
                end repeat
              end repeat
            end repeat
          end tell
          return "missing"
        end run
        """

    /// Runs `osascript` as LeftOpen's child, so macOS asks once for Automation of that terminal.
    private static func selectTab(tty: String) -> Selection {
        // Terminal.app and iTerm2 both answer for a tty only if they own it; try the running one.
        let scripts: [(String, String)] = [("com.apple.Terminal", terminalScript), ("com.googlecode.iterm2", iTermScript)]
        for (bundleID, script) in scripts where !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty {
            guard let result = Subprocess.run("/usr/bin/osascript", ["-e", script, tty],
                                              environment: ["HOME": NSHomeDirectory()], timeout: 60) else { continue }
            if result.output.trimmingCharacters(in: .whitespacesAndNewlines) == "selected" { return .done }
            if result.error.contains("-1743") || result.error.localizedCaseInsensitiveContains("not authori") {
                return .notAuthorized
            }
        }
        return .failed
    }
}

/// Rex's server API through its own executable: `target.resolve` finds the block's session and
/// window, `session.focus_block` focuses it, and the Rex app client is asked to show that session.
struct RexControl {
    let executable: String
    let listen: String?

    func focus(block: String) -> Bool {
        guard let resolved = call("target.resolve", ["queries": [block], "kinds": ["block"]]),
              let first = (resolved["results"] as? [[String: Any]])?.first,
              first["status"] as? String == "resolved",
              let target = first["target"] as? [String: Any],
              let session = target["session_id"] as? String,
              SessionHostResolver.isRexID(session, kind: "session") else { return false }
        let window = (target["window_id"] as? String).flatMap { SessionHostResolver.isRexID($0, kind: "window") ? $0 : nil }
        let focused = call("session.focus_block", ["session_id": session, "block_id": block]) != nil
        if let client = appClient(showing: session) {
            var args: [String: Any] = ["session_id": session]
            if let window { args["window_id"] = window }
            _ = call("client.perform", ["client_id": client, "action": "session.select", "args": args, "timeout_ms": 400])
        }
        return focused
    }

    /// The newest connected app client attached to the session, else any app client.
    private func appClient(showing session: String) -> String? {
        let clients = (call("client.list", [:])?["clients"] as? [[String: Any]]) ?? []
        let apps = clients.compactMap { client -> (id: String, at: String, attached: Bool)? in
            guard let id = client["client_id"] as? String, SessionHostResolver.isRexID(id, kind: "client"),
                  (client["info"] as? [String: Any])?["kind"] as? String == "app",
                  (client["connection_state"] as? String ?? "connected") == "connected" else { return nil }
            let sessions = client["session_ids"] as? [String] ?? []
            return (id, client["connected_at"] as? String ?? "", sessions.contains(session))
        }
        return apps.sorted { ($0.attached ? 1 : 0, $0.at) > ($1.attached ? 1 : 0, $1.at) }.first?.id
    }

    private func call(_ method: String, _ params: [String: Any]) -> [String: Any]? {
        guard let data = try? JSONSerialization.data(withJSONObject: params, options: [.sortedKeys]) else { return nil }
        // `--autostart=false`: asking never starts a server.
        let arguments = ["--autostart=false"] + (listen.map { ["-S", $0] } ?? [])
            + ["--timeout", "1s", "api", "call", method, String(decoding: data, as: UTF8.self)]
        guard let result = Subprocess.run(executable, arguments, environment: ["HOME": NSHomeDirectory()]),
              result.status == 0 else { return nil }
        return (try? JSONSerialization.jsonObject(with: Data(result.output.utf8))) as? [String: Any]
    }
}

/// A short command with a deadline. Output is read while it runs: Rex's CLI (1.0.1) does not exit
/// until its stdout pipe is drained.
enum Subprocess {
    struct Result {
        let status: Int32
        let output: String
        let error: String
    }

    static func run(_ executable: String, _ arguments: [String], environment: [String: String],
                    timeout: TimeInterval = 2) -> Result? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = stdout
        process.standardError = stderr
        let group = DispatchGroup()
        let collected = Collected()
        group.enter()
        group.enter()
        group.enter()
        process.terminationHandler = { _ in group.leave() }
        do { try process.run() } catch { return nil }
        DispatchQueue.global(qos: .userInitiated).async {
            collected.set(output: stdout.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        DispatchQueue.global(qos: .userInitiated).async {
            collected.set(error: stderr.fileHandleForReading.readDataToEndOfFile())
            group.leave()
        }
        guard group.wait(timeout: .now() + timeout) == .success else {
            process.terminate()
            return nil
        }
        let (output, error) = collected.values
        return Result(status: process.terminationStatus, output: String(decoding: output, as: UTF8.self),
                      error: String(decoding: error, as: UTF8.self))
    }
}

/// The two pipes' bytes, written by their reader threads.
private final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var output = Data()
    private var error = Data()

    func set(output data: Data) { lock.withLock { output = data } }
    func set(error data: Data) { lock.withLock { error = data } }
    var values: (Data, Data) { lock.withLock { (output, error) } }
}
