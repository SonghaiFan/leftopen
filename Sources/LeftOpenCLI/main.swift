import AppKit
import Foundation
import LeftOpenCore
import LeftOpenControl

let isTTY = isatty(STDOUT_FILENO) != 0 && !CommandLine.arguments.contains("--no-color") && ProcessInfo.processInfo.environment["NO_COLOR"] == nil

func paint(_ code: Int, _ text: String) -> String {
    isTTY ? "\u{001B}[\(code)m\(text)\u{001B}[0m" : text
}
func bold(_ text: String) -> String { paint(1, text) }
func dim(_ text: String) -> String { paint(2, text) }
func green(_ text: String) -> String { paint(32, text) }
func yellow(_ text: String) -> String { paint(33, text) }
func cyan(_ text: String) -> String { paint(36, text) }
func red(_ text: String) -> String { paint(31, text) }

func pad(_ value: Any, _ width: Int) -> String {
    let s = String(describing: value)
    if s.count >= width { return s }
    return s + String(repeating: " ", count: width - s.count)
}

func scopeLabel(_ scope: ListenerScope) -> String {
    scope == .local ? green("LOCAL") : yellow("LAN")
}

func printSection(_ title: String, hint: String? = nil, activities: [Activity]) {
    guard !activities.isEmpty else { return }
    print("\n\(bold(title)) \(dim("(\(activities.count))"))")
    if let hint { print(dim(hint)) }
    if activities.allSatisfy({ $0.agentSession != nil }) {
        printAgentRows(activities)
        return
    }
    print(dim("\(pad("PORT", 8))\(pad("PID", 9))\(pad("OWNER", 24))\(pad("PROCESS", 16))\(pad("AGE", 8))\(pad("RAM", 9))SCOPE"))
    for activity in activities {
        let portStr = pad(activity.listener.port, 8)
        let pidStr = pad(activity.process.pid, 9)
        let ownerStr = pad(String(activity.inference.label.prefix(22)), 24)
        let procStr = pad(String(activity.process.command.prefix(14)), 16)
        let ageStr = pad(activity.process.compactUptime ?? "—", 8)
        let ramStr = pad(activity.process.memoryUsage ?? "—", 9)
        let scopeStr = scopeLabel(activity.scope)
        print("\(portStr)\(pidStr)\(ownerStr)\(procStr)\(ageStr)\(ramStr)\(scopeStr)")
        if let marker = activity.projectMarker {
            print(dim("         ↳ \(compactPath(marker.root))"))
        }
    }
}

/// AI sessions: the tool, whether it's working, and what it holds, instead of a version number.
func printAgentRows(_ activities: [Activity]) {
    print(dim("\(pad("PORT", 8))\(pad("PID", 9))\(pad("OWNER", 24))\(pad("TOOL", 13))\(pad("STATUS", 9))\(pad("AGE", 8))\(pad("RAM", 9))\(pad("SCOPE", 7))USING"))
    for activity in activities {
        let session = activity.agentSession!
        let title = session.title(cwd: activity.process.cwd)
        let status = session.statusLabel ?? "—"
        let row = pad(activity.listener.port, 8) + pad(activity.process.pid, 9) + pad(String(title.prefix(22)), 24)
            + pad(session.tool.displayName, 13)
            + (session.isWorking == true ? green(pad(status, 9)) : pad(status, 9))
            + pad(activity.process.compactUptime ?? "—", 8) + pad(activity.process.memoryUsage ?? "—", 9)
        // scopeLabel is coloured, so pad the plain text first.
        let scope = activity.scope == .local ? green(pad("LOCAL", 7)) : yellow(pad("LAN", 7))
        print(row + scope + (session.usingSummary.map(cyan) ?? ""))
    }
}

func printOverview(activities: [Activity]) {
    let portCount = Set(activities.map(\.listener.port)).count
    let processCount = Set(activities.map(\.process.pid)).count
    let projectCount = Set(activities.compactMap { $0.projectMarker?.root }).count
    let lanCount = Set(activities.filter { $0.scope == .lan }.map(\.listener.port)).count

    print(bold("\nLEFT OPEN"))
    print("\(cyan(String(portCount))) listening ports · \(processCount) processes · \(projectCount) projects · \(yellow(String(lanCount))) LAN-visible")

    let categories = PortCategory.byActivity(activities)
    for category in PortCategory.allCases {
        printSection(category.title.uppercased(), hint: category.hint, activities: activities.filter { categories[$0.id] == category })
    }
    print(dim("\nLOCAL = this Mac only · LAN = may be reachable from your local network\n"))
}

func printDetail(port: Int, activities: [Activity]) {
    let matches = activities.filter { $0.listener.port == port }
    guard !matches.isEmpty else {
        print("\n\(green("FREE")) Nothing is listening on port \(port).\n")
        return
    }
    print("\n\(bold("PORT \(port)")) · \(matches.count) listener\(matches.count == 1 ? "" : "s")")
    for (idx, activity) in matches.enumerated() {
        if idx > 0 { print(dim(String(repeating: "─", count: 56))) }
        // An AI session's port is the agent's own (IDE bridge, MCP), not a page to open.
        if let session = activity.agentSession {
            print("Session:    \(session.title(cwd: activity.process.cwd))")
            print("Tool:       \(session.toolDescription(command: activity.process.command))")
            if let status = session.statusLabel { print("Status:     \(status)") }
            if let id = session.sessionID { print("Session ID: \(id)") }
        } else {
            print("URL:        http://localhost:\(activity.listener.port)")
        }
        print("Owner:      \(activity.inference.label)")
        print("Type:       \(activity.inference.category.rawValue)")
        if let uptime = activity.process.uptime {
            let rawStr = activity.process.rawElapsedTime.map { " (\($0))" } ?? ""
            print("Uptime:     \(uptime)\(rawStr)")
        }
        if let memory = activity.process.memoryUsage {
            print("Memory:     \(memory)")
        }
        print("Confidence: \(activity.inference.confidence)")
        print("Process:    \(activity.process.command)")
        print("PID:        \(activity.process.pid)")
        print("PPID:       \(activity.process.ppid.map(String.init) ?? "unknown")")
        print("User:       \(activity.process.user ?? activity.process.uid.map(String.init) ?? "unknown")")
        print("Scope:      \(scopeLabel(activity.scope))")
        print("Addresses:  \(activity.listener.addresses.joined(separator: ", "))")
        print("Executable: \(compactPath(activity.process.executablePath))")
        print("CWD:        \(compactPath(activity.process.cwd))")
        if let marker = activity.projectMarker {
            print("Marker:     \(compactPath(marker.markerPath))")
        }
        if let bundle = activity.applicationBundle {
            print("App bundle: \(compactPath(bundle.path))")
        }
        if let hold = activity.agentSession?.computerUse {
            print("Computer use: \(hold.summary())")
        }
        if let browser = activity.agentSession?.browserUse {
            print("Browser use: \(browser.summary())")
        }
        if activity.agentSession != nil,
           let host = SessionHostResolver.resolve(pid: activity.process.pid, probe: .live)?.displayName {
            print("Terminal:   \(host)")
        }
        if !activity.parentChain.isEmpty {
            let chain = activity.parentChain.map { "\($0.command) (\($0.pid))" }.joined(separator: " → ")
            print("Parents:    \(chain)")
        }
        print("Reason:     \(activity.inference.reason)")
        if let protection = CloseService.protectionReason(for: activity) {
            print("Protection: \(yellow(protection))")
        }
        let commands = AgentSessionCommands.list(for: activity)
        for (i, command) in commands.enumerated() {
            print("\(i == 0 ? "Actions:    " : "            ")\(cyan(command))")
        }
    }
    print()
}

func runClose(port: Int, targetPID: Int32?, dryRun: Bool, autoConfirm: Bool, activities: [Activity]) {
    let matches = activities.filter { $0.listener.port == port }
    guard !matches.isEmpty else {
        print("\(yellow("NOT LISTENING")) Port \(port) is already free.")
        return
    }

    let activity: Activity
    if let targetPID = targetPID {
        guard let found = matches.first(where: { $0.process.pid == targetPID }) else {
            print("\(red("ERROR")) PID \(targetPID) is not listening on port \(port).")
            exit(1)
        }
        activity = found
    } else if matches.count == 1 {
        activity = matches[0]
    } else {
        print("\(yellow("MULTIPLE LISTENERS")) Multiple processes share port \(port):")
        for m in matches {
            print("  PID \(m.process.pid): \(m.process.command) (\(m.inference.label))")
        }
        print("Specify the PID to close with --pid <pid>.")
        exit(1)
    }

    if let protection = CloseService.protectionReason(for: activity) {
        print("\(red("REFUSED")) Cannot close \(activity.inference.label): \(protection)")
        exit(1)
    }

    do {
        let plan = try CloseService.prepare(port: port, pid: activity.process.pid)
        print("\n\(bold("CLOSE PLAN"))")
        print("Target:     \(plan.activity.process.command) (PID \(plan.pid))")
        print("Executable: \(compactPath(plan.executablePath))")
        print("Started:    \(plan.startTime)")
        if !plan.otherPorts.isEmpty {
            print(yellow("Warning:    This PID also listens on \(plan.otherPorts.map(String.init).joined(separator: ", ")); those ports may close too."))
        }
        if !plan.peerPIDs.isEmpty {
            print(yellow("Notice:     Other PIDs share this port: \(plan.peerPIDs.map(String.init).joined(separator: ", ")); only PID \(plan.pid) will be signalled."))
        }

        if dryRun {
            print(dim("\nDry run mode: no signal sent.\n"))
            return
        }

        if !autoConfirm {
            if isatty(STDIN_FILENO) == 0 {
                print("An interactive terminal is required; use --yes to confirm non-interactively.")
                exit(1)
            }
            print("\nClose PID \(plan.pid) listening on port \(port)? [y/N] ", terminator: "")
            fflush(stdout)
            guard let line = readLine(), ["y", "yes"].contains(line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) else {
                print("Cancelled.")
                return
            }
        }

        print("Sending SIGTERM to PID \(plan.pid)…")
        let result = try CloseService.execute(plan)
        if result.portFree {
            print("\(green("SUCCESS")) Port \(port) is free.")
        } else if result.targetStoppedListening {
            print("\(yellow("PARTIAL")) PID \(plan.pid) stopped listening; port \(port) is still held by \(result.remainingPIDs.map(String.init).joined(separator: ", ")).")
        } else {
            print("\(yellow("WARNING")) SIGTERM was sent, but PID \(plan.pid) is still listening. No force-kill was attempted.")
        }
    } catch {
        print("\(red("ERROR")) \(error.localizedDescription)")
        exit(1)
    }
}

/// The AI session listening on `port`, or exits with a clear message.
func agentActivity(port: Int, activities: [Activity]) -> Activity {
    let matches = activities.filter { $0.listener.port == port }
    guard !matches.isEmpty else {
        print("\(yellow("NOT LISTENING")) Nothing is listening on port \(port).")
        exit(1)
    }
    guard let activity = matches.first(where: { $0.agentSession != nil }) else {
        print("\(red("ERROR")) Port \(port) doesn't belong to an AI session.")
        exit(1)
    }
    return activity
}

func confirmed(_ question: String, autoConfirm: Bool) -> Bool {
    if autoConfirm { return true }
    if isatty(STDIN_FILENO) == 0 {
        print("An interactive terminal is required; use --yes to confirm non-interactively.")
        exit(1)
    }
    print("\n\(question) [y/N] ", terminator: "")
    fflush(stdout)
    guard let line = readLine(), ["y", "yes"].contains(line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) else {
        print("Cancelled.")
        return false
    }
    return true
}

func runCloseBrowser(port: Int, dryRun: Bool, autoConfirm: Bool, activities: [Activity]) {
    let activity = agentActivity(port: port, activities: activities)
    let session = activity.agentSession!
    let title = session.title(cwd: activity.process.cwd)
    guard let use = session.browserUse else {
        print("\(yellow("NO BROWSER")) \(title) isn't using a browser.")
        exit(1)
    }
    guard let browserPID = use.browserPID else {
        print(use.tool == .chromeExtension
              ? "\(yellow("NOT CLOSABLE")) \(title) uses the Chrome extension in your own Chrome; LeftOpen won't close your browser."
              : "\(yellow("NO BROWSER OPEN")) \(title) has no browser of its own open.")
        exit(1)
    }
    do {
        let plan = try AgentControl.planCloseBrowser(sessionPID: activity.process.pid, browserPID: browserPID, probe: .live)
        print("\n\(bold("CLOSE BROWSER"))")
        print("Session:    \(title) (PID \(plan.sessionPID))")
        print("Browser:    \(plan.tool.displayName) · PID \(plan.browserPID)")
        print("Executable: \(compactPath(plan.executablePath))")
        print(dim("The session keeps running and can open a new browser."))
        if dryRun {
            print(dim("\nDry run mode: no signal sent.\n"))
            return
        }
        guard confirmed("Close the browser \(title) opened?", autoConfirm: autoConfirm) else { return }
        print("Sending SIGTERM to PID \(plan.browserPID)…")
        switch try AgentControl.closeBrowser(plan, probe: .live) {
        case .ended, .gone: print("\(green("SUCCESS")) The browser closed.")
        case .endedAfterEscalation: print("\(green("SUCCESS")) The browser closed after SIGKILL.")
        case .stillRunning: print("\(yellow("WARNING")) PID \(plan.browserPID) is still running.")
        }
    } catch {
        print("\(red("REFUSED")) \(error.localizedDescription)")
        exit(1)
    }
}

func runReleaseComputerUse(port: Int, dryRun: Bool, autoConfirm: Bool, activities: [Activity]) {
    let activity = agentActivity(port: port, activities: activities)
    let session = activity.agentSession!
    let title = session.title(cwd: activity.process.cwd)
    guard session.computerUse != nil else {
        print("\(yellow("NOT HOLDING")) \(title) doesn't hold computer use.")
        exit(1)
    }
    do {
        let plan = try AgentControl.planReleaseComputerUse(sessionPID: activity.process.pid, probe: .live)
        print("\n\(bold("RELEASE COMPUTER USE"))")
        print("Session:    \(plan.sessionName ?? title) (PID \(plan.sessionPID))")
        print("Session ID: \(plan.sessionID)")
        print(yellow("This ends the session (like pressing Ctrl-C twice). Its conversation is saved and can be resumed."))
        if dryRun {
            print(dim("\nDry run mode: no signal sent.\n"))
            return
        }
        guard confirmed("End \(plan.sessionName ?? title) to release computer use?", autoConfirm: autoConfirm) else { return }
        print("Sending SIGINT to PID \(plan.sessionPID)…")
        switch try AgentControl.releaseComputerUse(plan, probe: .live) {
        case .ended, .gone: print("\(green("SUCCESS")) The session ended and computer use is free.")
        case .endedAfterEscalation: print("\(green("SUCCESS")) The session ended after SIGTERM; computer use is free.")
        case .stillRunning: print("\(yellow("WARNING")) PID \(plan.sessionPID) is still running.")
        }
    } catch {
        print("\(red("REFUSED")) \(error.localizedDescription)")
        exit(1)
    }
}

func runFocus(port: Int, dryRun: Bool, activities: [Activity]) async {
    let activity = agentActivity(port: port, activities: activities)
    let title = activity.agentSession!.title(cwd: activity.process.cwd)
    guard let host = SessionHostResolver.resolve(pid: activity.process.pid, probe: .live), host.app != nil || !host.panes.isEmpty else {
        print("\(yellow("NOT FOUND")) Couldn't find the terminal or app \(title) runs in.")
        exit(1)
    }
    let place = host.displayName ?? host.app?.name ?? "terminal"
    if dryRun {
        print("\n\(bold("FOCUS SESSION"))")
        print("Session:    \(title) (PID \(activity.process.pid))")
        print("Terminal:   \(place)\(host.tty.map { " · \($0.replacingOccurrences(of: "/dev/", with: ""))" } ?? "")")
        for pane in host.panes { print("Select:     \(pane.planDescription)") }
        if let app = host.app { print("Activate:   \(app.name)\(app.pid.map { " (PID \($0))" } ?? "")") }
        print(dim("\nDry run mode: nothing was focused.\n"))
        return
    }
    switch await SessionFocuser.open(host) {
    case .selected:
        print("\(green("FOCUSED")) \(place) \(host.panes.last?.noun ?? "pane") for \(title).")
    case let .appOnly(hint):
        print("\(yellow("APP ONLY")) Brought \(host.app?.name ?? place) forward; couldn't select \(title)'s own \(host.panes.last?.noun ?? "pane").")
        if let hint { print(dim(hint)) }
    case let .failed(message):
        print("\(red("ERROR")) \(message)")
        exit(1)
    }
}

/// Same decision as clicking the browser badge in the app, made from the live process and its windows.
@MainActor
func runShowBrowser(port: Int, dryRun: Bool, activities: [Activity]) {
    let activity = agentActivity(port: port, activities: activities)
    let session = activity.agentSession!
    let title = session.title(cwd: activity.process.cwd)
    guard let use = session.browserUse else {
        print("\(yellow("NO BROWSER")) \(title) isn't using a browser.")
        exit(1)
    }
    let outcome = dryRun ? BrowserFocuser.outcome(for: use) : BrowserFocuser.show(use)
    let browser = use.tool == .chromeExtension ? "Chrome" : "\(use.tool.displayName) browser"
    switch outcome {
    case let .focus(pid):
        let windows = BrowserWindows.liveCount(pid: pid)
        if dryRun {
            print("\n\(bold("SHOW BROWSER"))")
            print("Session:    \(title) (PID \(activity.process.pid))")
            print("Browser:    \(browser) · PID \(pid) · \(windows) window\(windows == 1 ? "" : "s")")
            print(dim("\nDry run mode: nothing was brought forward.\n"))
        } else {
            print("\(green("SHOWN")) Brought \(title)'s \(browser) forward (PID \(pid)).")
        }
    case let .noWindows(pid, canClose):
        print("\(yellow("NO WINDOW")) \(use.tool == .chromeExtension ? "Chrome is" : "This browser is") running with no windows open (PID \(pid)).")
        if canClose { print("To close it: \(cyan("leftopen close-browser \(port)"))") }
        exit(1)
    case .closed:
        print("\(yellow("CLOSED")) \(title)'s browser has closed.")
        exit(1)
    case .unavailable:
        print("\(yellow("NO BROWSER OPEN")) \(title) has no browser to show.")
        exit(1)
    }
}

func runOpen(port: Int, activities: [Activity]) {
    let urlString = "http://localhost:\(port)"
    let listeners = activities.filter { $0.listener.port == port }
    if let agent = listeners.first(where: { $0.agentSession != nil }), listeners.allSatisfy({ $0.agentSession != nil }) {
        let title = agent.agentSession!.title(cwd: agent.process.cwd)
        print("\(yellow("AI SESSION")) Port \(port) belongs to \(title), not a web page.")
        print("To jump to its terminal: \(cyan("leftopen focus \(port)"))")
        exit(1)
    }
    let isListening = !listeners.isEmpty
    if !isListening {
        print(yellow("Notice: Nothing was detected listening on port \(port)."))
    }
    print("Opening \(cyan(urlString)) in default browser…")
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    process.arguments = [urlString]
    try? process.run()
    process.waitUntilExit()
}

func printJSON(snapshot: ScanSnapshot) {
    let addresses = FixedAddressCatalog.read()?.verified(in: snapshot.activities) ?? []
    var list: [[String: Any]] = []
    for a in snapshot.activities {
        var item: [String: Any] = [
            "port": a.listener.port,
            "url": "http://localhost:\(a.listener.port)",
            "addresses": a.listener.addresses,
            "scope": a.scope.rawValue,
            "pid": a.process.pid,
            "command": a.process.command,
            "uptime": a.process.uptime as Any,
            "rawElapsedTime": a.process.rawElapsedTime as Any,
            "rssKB": a.process.rssKB as Any,
            "memory": a.process.memoryUsage as Any,
            "cwd": a.process.cwd as Any,
            "executable": a.process.executablePath as Any,
            "user": a.process.user as Any,
            "owner": [
                "label": a.inference.label,
                "category": a.inference.category.rawValue,
                "confidence": a.inference.confidence,
                "reason": a.inference.reason
            ]
        ]
        if let address = addresses.first(where: { $0.pid == a.process.pid && $0.port == a.listener.port }) {
            item["fixedURL"] = address.url.absoluteString
        }
        if let m = a.projectMarker {
            item["project"] = ["name": m.name, "root": m.root, "source": m.source]
        }
        if let agent = a.agentSession {
            let host = SessionHostResolver.resolve(pid: a.process.pid, probe: .live)
            item["agentSession"] = ["tool": agent.tool.rawValue, "toolName": agent.tool.displayName,
                                    "toolLabel": agent.toolDescription(command: a.process.command),
                                    "title": agent.title(cwd: a.process.cwd),
                                    "name": agent.name as Any, "sessionId": agent.sessionID as Any,
                                    "status": agent.status as Any, "statusLabel": agent.statusLabel as Any,
                                    "terminalApp": host?.app?.name as Any, "tty": host?.tty as Any,
                                    "commands": AgentSessionCommands.list(for: a),
                                    "computerUse": agent.computerUse.map { hold -> [String: Any] in
                                        ["state": hold.state.rawValue,
                                         "acquiredAt": ISO8601DateFormatter().string(from: hold.acquiredAt),
                                         "lastUsedAt": ISO8601DateFormatter().string(from: hold.lastUsedAt)] } as Any,
                                    "browserUse": agent.browserUse.map { use -> [String: Any] in
                                        ["state": use.state.rawValue, "tool": use.tool.rawValue,
                                         "lastUsedAt": use.lastUsedAt.map { ISO8601DateFormatter().string(from: $0) } as Any,
                                         "browserPID": use.browserPID as Any,
                                         "windows": use.windows as Any] } as Any,
                                    "terminal": host?.displayName as Any]
        }
        list.append(item)
    }
    let dict: [String: Any] = [
        "portCount": snapshot.portCount,
        "lanPortCount": snapshot.lanPortCount,
        "activities": list,
        "limitations": snapshot.limitations
    ]
    if let data = try? JSONSerialization.data(withJSONObject: dict, options: [.prettyPrinted, .sortedKeys]),
       let str = String(data: data, encoding: .utf8) {
        print(str)
    }
}

func runBatchCloseProjects(dryRun: Bool, autoConfirm: Bool, activities: [Activity]) {
    guard !activities.isEmpty else {
        print("\(yellow("NO PROJECTS")) No running dev project servers found.")
        return
    }
    do {
        let plans = try CloseService.prepareBatch(activities: activities)
        guard !plans.isEmpty else {
            print("\(yellow("NO CLOSABLE TARGETS")) No closable dev project servers found.")
            return
        }
        print("\n\(bold("BATCH CLOSE PLAN")) (\(plans.count) project server\(plans.count == 1 ? "" : "s"))")
        for plan in plans {
            let ramStr = plan.activity.process.memoryUsage.map { " (\($0))" } ?? ""
            print("  • Port \(plan.port): \(plan.activity.inference.label) — PID \(plan.pid)\(ramStr)")
        }
        if dryRun {
            print(dim("\nDry run mode: no signal sent.\n"))
            return
        }
        if !autoConfirm {
            if isatty(STDIN_FILENO) == 0 {
                print("An interactive terminal is required; use --yes to confirm non-interactively.")
                exit(1)
            }
            print("\nClose all \(plans.count) dev project servers? [y/N] ", terminator: "")
            fflush(stdout)
            guard let line = readLine(), ["y", "yes"].contains(line.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) else {
                print("Cancelled.")
                return
            }
        }
        print("Sending SIGTERM to \(plans.count) processes…")
        let result = try CloseService.executeBatch(plans)
        if result.isAllSuccessful {
            print("\(green("SUCCESS")) Closed \(result.successfulPlans.count) project server\(result.successfulPlans.count == 1 ? "" : "s").")
        } else {
            print("\(yellow("PARTIAL")) Closed \(result.successfulPlans.count) of \(result.totalCount) servers.")
            for failure in result.failedPlans {
                print("  \(red("FAILED")) PID \(failure.plan.pid) (Port \(failure.plan.port)): \(failure.error)")
            }
        }
    } catch {
        print("\(red("ERROR")) \(error.localizedDescription)")
        exit(1)
    }
}

func printHelp() {
    print("""
\(bold("LeftOpen")) — See what your tools left running on localhost.

Usage:
  leftopen [list]                       Show all listening activity
  leftopen <port>                       Explain who owns a port
  leftopen open <port>                  Open http://localhost:<port> in default browser
  leftopen close <port>                 Gracefully close the process listening on a port
  leftopen close --all-projects         Gracefully close all dev project servers
  leftopen url [name|port|path]         Get verified project addresses (also supports --json)
  leftopen --json                       Print machine-readable output

AI sessions (Claude Code, Codex, Antigravity, Gemini CLI):
  leftopen focus <port>                 Bring up the session's terminal pane or tab (alias: open-session)
  leftopen show-browser <port>          Bring forward the browser the session is using
  leftopen close-browser <port>         Close the browser the session's Playwright/DevTools tool opened
  leftopen release-computer-use <port>  End the session holding computer use (conversation is saved)

Options:
  --projects             Show dev project ports only
  --ai                   Show AI sessions only
  --computer-use         Show AI sessions holding computer use
  --browser              Show AI sessions using a browser (with --computer-use: either)
  --no-ai                Hide AI sessions
  --pid <pid>            Select a PID when multiple processes share a port
  --dry-run              Preview an action without doing it
  --yes, -y              Confirm a close without an interactive prompt
  --no-color             Disable terminal colours
  -h, --help             Show this help
  -v, --version          Show the version
""")
}

/// The version of the app bundle this CLI ships in. `leftopen` is usually a symlink into
/// LeftOpen.app, so resolve it before looking for Info.plist. Builds from source carry
/// LeftOpenSourceBuild (git describe), which is newer than the plist's version.
func cliVersion() -> String {
    // argv[0] is just "leftopen" when run from PATH, so ask the loader for the real path.
    let executable = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
    let plist = executable.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Info.plist")
    let info = NSDictionary(contentsOf: plist) as? [String: Any]
    if let build = info?["LeftOpenSourceBuild"] as? String { return "LeftOpen \(build) (source build)" }
    if let version = info?["CFBundleShortVersionString"] as? String { return "LeftOpen \(version)" }
    return "LeftOpen (development build)"
}

// Main execution
let args = Array(CommandLine.arguments.dropFirst())

if args.contains("-h") || args.contains("--help") {
    printHelp()
    exit(0)
}

if args.contains("-v") || args.contains("--version") {
    print(cliVersion())
    exit(0)
}

let snapshot: ScanSnapshot
do {
    let scanned = try Scanner.scan()
    // --no-ai hides coding-agent sessions (Claude Code, Codex…) everywhere, closing included;
    // --ai, --computer-use and --browser keep only (those) sessions.
    let filter = AgentSessionFilter(arguments: args)
    let hideAI = args.contains("--no-ai")
    snapshot = hideAI || filter.isActive
        ? ScanSnapshot(activities: scanned.activities.filter { (!hideAI || $0.agentSession == nil) && filter.keeps($0) },
                       limitations: scanned.limitations)
        : scanned
} catch {
    print("\(red("ERROR")) Scan failed: \(error.localizedDescription)")
    exit(1)
}

if args.first == "url" {
    let selectors = args.dropFirst().filter { !$0.hasPrefix("--") }
    guard selectors.count <= 1 else { fputs("Usage: leftopen url [name|port|path] [--json]\n", stderr); exit(1) }
    let entries = (FixedAddressCatalog.read()?.verified(in: snapshot.activities) ?? []).filter { entry in
        guard let selector = selectors.first else { return true }
        return entry.binding.name == selector || String(entry.port) == selector || entry.binding.projectRoot == selector
    }
    if args.contains("--json") {
        let rows = entries.map { ["name": $0.binding.name, "url": $0.url.absoluteString,
                                "project": $0.binding.projectRoot, "port": $0.port, "pid": $0.pid] as [String: Any] }
        let data = try JSONSerialization.data(withJSONObject: rows, options: [.prettyPrinted, .sortedKeys])
        print(String(decoding: data, as: UTF8.self))
    } else {
        for entry in entries { print(entry.url.absoluteString) }
    }
    exit(entries.isEmpty ? 1 : 0)
}

if args.contains("--json") {
    printJSON(snapshot: snapshot)
    exit(0)
}

let nonFlagArgs = args.filter { !$0.hasPrefix("-") }
let isProjectsOnly = args.contains("--projects")
let effectiveActivities = isProjectsOnly ? snapshot.activities.filter { $0.inference.category == .project } : snapshot.activities

if nonFlagArgs.isEmpty || nonFlagArgs == ["list"] || nonFlagArgs == ["ls"] {
    printOverview(activities: effectiveActivities)
    exit(0)
}

if nonFlagArgs[0] == "open" {
    guard nonFlagArgs.count >= 2, let port = Int(nonFlagArgs[1]), port >= 1, port <= 65535 else {
        print("\(red("ERROR")) Invalid or missing port. Usage: leftopen open <port>")
        exit(1)
    }
    runOpen(port: port, activities: snapshot.activities)
    exit(0)
}

if nonFlagArgs[0] == "close" {
    let dryRun = args.contains("--dry-run")
    let autoConfirm = args.contains("--yes") || args.contains("-y")
    if args.contains("--all-projects") || args.contains("--all") || (nonFlagArgs.count >= 2 && (nonFlagArgs[1] == "all" || nonFlagArgs[1] == "projects")) {
        runBatchCloseProjects(dryRun: dryRun, autoConfirm: autoConfirm, activities: snapshot.closableProjectActivities)
        exit(0)
    }
    guard nonFlagArgs.count >= 2, let port = Int(nonFlagArgs[1]), port >= 1, port <= 65535 else {
        print("\(red("ERROR")) Invalid or missing port. Usage: leftopen close <port> or leftopen close --all-projects")
        exit(1)
    }
    var targetPID: Int32? = nil
    if let pidIdx = args.firstIndex(of: "--pid"), pidIdx + 1 < args.count {
        targetPID = Int32(args[pidIdx + 1])
    }
    runClose(port: port, targetPID: targetPID, dryRun: dryRun, autoConfirm: autoConfirm, activities: snapshot.activities)
    exit(0)
}

if nonFlagArgs[0] == "close-browser" || nonFlagArgs[0] == "release-computer-use" {
    guard nonFlagArgs.count >= 2, let port = Int(nonFlagArgs[1]), port >= 1, port <= 65535 else {
        print("\(red("ERROR")) Invalid or missing port. Usage: leftopen \(nonFlagArgs[0]) <port> [--dry-run] [--yes]")
        exit(1)
    }
    let dryRun = args.contains("--dry-run")
    let autoConfirm = args.contains("--yes") || args.contains("-y")
    if nonFlagArgs[0] == "close-browser" {
        runCloseBrowser(port: port, dryRun: dryRun, autoConfirm: autoConfirm, activities: snapshot.activities)
    } else {
        runReleaseComputerUse(port: port, dryRun: dryRun, autoConfirm: autoConfirm, activities: snapshot.activities)
    }
    exit(0)
}

if ["focus", "open-session", "show-browser"].contains(nonFlagArgs[0]) {
    guard nonFlagArgs.count >= 2, let port = Int(nonFlagArgs[1]), port >= 1, port <= 65535 else {
        print("\(red("ERROR")) Invalid or missing port. Usage: leftopen \(nonFlagArgs[0]) <port> [--dry-run]")
        exit(1)
    }
    let dryRun = args.contains("--dry-run")
    if nonFlagArgs[0] == "show-browser" {
        runShowBrowser(port: port, dryRun: dryRun, activities: snapshot.activities)
    } else {
        await runFocus(port: port, dryRun: dryRun, activities: snapshot.activities)
    }
    exit(0)
}

if let port = Int(nonFlagArgs[0]), port >= 1, port <= 65535 {
    printDetail(port: port, activities: snapshot.activities)
    exit(0)
}

if nonFlagArgs[0] == "info" || nonFlagArgs[0] == "get", nonFlagArgs.count >= 2, let port = Int(nonFlagArgs[1]) {
    printDetail(port: port, activities: snapshot.activities)
    exit(0)
}

printHelp()
exit(1)
