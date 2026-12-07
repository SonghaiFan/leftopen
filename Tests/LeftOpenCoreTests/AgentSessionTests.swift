import Darwin
import SQLite3
import XCTest
@testable import LeftOpenCore

final class AgentSessionTests: XCTestCase {
    private var home: String!

    override func setUpWithError() throws {
        home = NSTemporaryDirectory() + "leftopen-agents-\(UUID().uuidString)"
        try FileManager.default.createDirectory(atPath: home + "/.claude/sessions", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: home + "/.codex", withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: home + "/.gemini/antigravity-cli", withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(atPath: home)
    }

    private func process(pid: Int32, command: String, path: String?, args: String?, cwd: String? = "/work/site") -> ProcessFact {
        ProcessFact(pid: pid, ppid: 500, command: command, executablePath: path, uid: Int32(getuid()),
                    user: nil, cwd: cwd, arguments: args)
    }

    private func write(_ text: String, to path: String) throws {
        try text.write(toFile: home + path, atomically: true, encoding: .utf8)
    }

    func testClaudeSessionUsesItsNameAndStatus() throws {
        try write(#"{"pid":4242,"sessionId":"3b1f0c52-7d1e-4a8e-9c4f-2a6d5e8b9c10","name":"Fix login redirect","status":"busy"}"#,
                  to: "/.claude/sessions/4242.json")
        let detector = AgentSessionDetector(home: home, openFiles: { _ in [] })
        // Claude Code's binary is named after its version, so the session file is the evidence.
        let session = detector.detect(process(pid: 4242, command: "2.1.336",
            path: "/Users/x/.local/share/claude/versions/2.1.336", args: "claude -r"))
        XCTAssertEqual(session?.tool, .claude)
        XCTAssertEqual(session?.name, "Fix login redirect")
        XCTAssertEqual(session?.sessionID, "3b1f0c52-7d1e-4a8e-9c4f-2a6d5e8b9c10")
        XCTAssertEqual(session?.isWorking, true)
        XCTAssertEqual(session?.title(cwd: "/work/site"), "Fix login redirect")
    }

    func testUnnamedSessionFallsBackToToolAndFolder() {
        let detector = AgentSessionDetector(home: home, openFiles: { _ in [] })
        let session = detector.detect(process(pid: 77, command: "claude", path: "/opt/bin/claude", args: "claude"))
        XCTAssertEqual(session?.tool, .claude)
        XCTAssertNil(session?.name)
        XCTAssertEqual(session?.title(cwd: "/work/site"), "Claude Code · site")
        XCTAssertEqual(session?.title(cwd: NSHomeDirectory()), "Claude Code")
    }

    func testCodexNameComesFromTheIndexViaArgumentsOrTheRolloutFile() throws {
        let id = "019e4efd-0b98-71c2-9f0c-f1cb6ff47dd8"
        try write("""
        {"id":"\(id)","thread_name":"Old name","updated_at":"2026-05-22T09:21:07Z"}
        {"id":"\(id)","thread_name":"Connect dashboard","updated_at":"2026-05-23T09:21:07Z"}
        """, to: "/.codex/session_index.jsonl")
        let byArgs = AgentSessionDetector(home: home, openFiles: { _ in [] })
            .detect(process(pid: 9, command: "codex", path: "/opt/homebrew/bin/codex", args: "codex resume \(id)"))
        XCTAssertEqual(byArgs?.tool, .codex)
        XCTAssertEqual(byArgs?.name, "Connect dashboard", "the newest rename wins")

        let rollout = home + "/.codex/sessions/2026/05/23/rollout-2026-05-23T09-21-07-\(id).jsonl"
        let byFile = AgentSessionDetector(home: home, openFiles: { _ in [rollout] })
            .detect(process(pid: 9, command: "codex", path: "/opt/homebrew/bin/codex", args: "codex"))
        XCTAssertEqual(byFile?.name, "Connect dashboard")
    }

    func testAntigravityTitleIsReadFromItsDatabase() throws {
        let path = home + "/.gemini/antigravity-cli/conversation_summaries.db"
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(path, &db), SQLITE_OK)
        sqlite3_exec(db, "CREATE TABLE conversation_summaries (conversation_id text, title text NOT NULL DEFAULT '');" +
                         "INSERT INTO conversation_summaries VALUES ('a2d939fc-a9dd-46e3-89aa-28b7767a4163', 'Ad platform proposal');",
                     nil, nil, nil)
        sqlite3_close(db)

        let session = AgentSessionDetector(home: home, openFiles: { _ in [] })
            .detect(process(pid: 5, command: "agy", path: "/Users/x/.local/bin/agy",
                            args: "agy --conversation=a2d939fc-a9dd-46e3-89aa-28b7767a4163"))
        XCTAssertEqual(session?.tool, .antigravity)
        XCTAssertEqual(session?.name, "Ad platform proposal")
    }

    func testPlainAgyFindsItsConversationFromOpenFiles() throws {
        let store = home + "/.gemini/antigravity-cli"
        let main = "129e3e82-445a-4b44-917d-395ce04a3ef6", sub = "ec9f1073-7b22-4305-9a3f-fd86c8b15971"
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(store + "/conversation_summaries.db", &db), SQLITE_OK)
        // agy keeps the store in WAL mode; closing it removes the -wal/-shm files a read-only open needs.
        sqlite3_exec(db, "PRAGMA journal_mode=WAL;", nil, nil, nil)
        sqlite3_exec(db, "CREATE TABLE conversation_summaries (conversation_id text, title text NOT NULL DEFAULT '', " +
                         "parent_conversation_id text NOT NULL DEFAULT '');" +
                         "INSERT INTO conversation_summaries VALUES ('\(main)', 'Portfolio', '');" +
                         "INSERT INTO conversation_summaries VALUES ('\(sub)', '', '\(main)');",
                     nil, nil, nil)
        sqlite3_exec(db, "PRAGMA wal_checkpoint(TRUNCATE);", nil, nil, nil)
        sqlite3_close(db)
        // macOS's SQLite keeps them; agy's doesn't.
        for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: store + "/conversation_summaries.db" + suffix) }
        let agy = process(pid: 5, command: "agy", path: "/Users/x/.local/bin/agy", args: "agy")

        // The open conversation database names it.
        let byDatabase = AgentSessionDetector(home: home, openFiles: { _ in
            [store + "/brain/\(sub)/scratch", store + "/conversations/\(main).db-wal"] }).detect(agy)
        XCTAssertEqual(byDatabase?.name, "Portfolio")
        XCTAssertEqual(byDatabase?.sessionID, main)

        // Only a subagent's folder is open: it resolves to the conversation that started it.
        let bySubagent = AgentSessionDetector(home: home, openFiles: { _ in [store + "/brain/\(sub)/scratch"] }).detect(agy)
        XCTAssertEqual(bySubagent?.name, "Portfolio")

        let unknown = AgentSessionDetector(home: home, openFiles: { _ in [store + "/history.jsonl"] }).detect(agy)
        XCTAssertNil(unknown?.name)
        XCTAssertEqual(unknown?.title(cwd: "/work/site"), "Antigravity · site")
    }

    func testGeminiCLIAndOrdinaryProcesses() {
        let detector = AgentSessionDetector(home: home, openFiles: { _ in [] })
        XCTAssertEqual(detector.detect(process(pid: 3, command: "node", path: "/opt/homebrew/bin/node",
            args: "node /opt/homebrew/lib/node_modules/@google/gemini-cli/dist/index.js"))?.tool, .gemini)
        XCTAssertNil(detector.detect(process(pid: 4, command: "node", path: "/opt/homebrew/bin/node", args: "node server.js")))
        XCTAssertNil(detector.detect(process(pid: 6, command: "bun", path: "/Users/x/.bun/bin/bun", args: "bun run dev")))
    }

    func testAgentSessionsGetTheirOwnSectionAndStayOutOfCloseAllProjects() {
        let listener = Listener(pid: 42, command: "2.1.336", uid: Int32(getuid()), user: nil, port: 55959, addresses: ["127.0.0.1"])
        let process = ProcessFact(pid: 42, ppid: 500, command: "2.1.336",
            executablePath: "/Users/x/.local/share/claude/versions/2.1.336", uid: Int32(getuid()), user: nil, cwd: "/p")
        let shell = ProcessFact(pid: 500, ppid: nil, command: "-zsh", executablePath: nil, uid: Int32(getuid()), user: nil, cwd: nil)
        // Scanner labels agent sessions as services, never projects, even inside a git repo.
        var activity = Activity(listener: listener, process: process, parentChain: [shell],
            projectMarker: ProjectMarker(name: "site", root: "/p", source: ".git", markerPath: "/p/.git"),
            applicationBundle: nil, scope: .local,
            inference: OwnerInference(label: "Fix login redirect", category: .service, confidence: "high", reason: "agent"))
        XCTAssertEqual(PortCategory.classify([activity]), .devServer, "without the session it looks like a dev server")
        activity.agentSession = AgentSession(tool: .claude, name: "Fix login redirect", sessionID: nil, status: "idle")
        XCTAssertEqual(PortCategory.classify([activity]), .aiSession)

        let snapshot = ScanSnapshot(activities: [activity], limitations: [])
        XCTAssertTrue(snapshot.closableProjectActivities.isEmpty)
        XCTAssertEqual(PortCategory.allCases.firstIndex(of: .aiSession), 1, "listed right after Dev Servers")
    }
}
