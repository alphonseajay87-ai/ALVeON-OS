import XCTest
@testable import ALVeONOS

@MainActor
final class AgentRunnerTests: XCTestCase {
    private var store: ProjectStore!
    private var project: Project!
    private var memory: MemoryStore!
    private var runner: AgentRunner!

    override func setUp() async throws {
        store = ProjectStore()
        project = store.create(name: "T-\(UUID().uuidString.prefix(6))")
        memory = MemoryStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("m-\(UUID().uuidString).json"))

        let engine = MockEngine()
        try await engine.load(modelURL: URL(fileURLWithPath: "/tmp/mock.gguf"), config: EngineConfig())
        runner = AgentRunner(project: project, engine: engine, memory: memory, projectStore: store)
    }

    override func tearDown() async throws {
        store.delete(project)
    }

    private func wait(timeout: TimeInterval = 5, _ condition: () -> Bool) async throws {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end { XCTFail("Délai dépassé"); return }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    func testReadOnlyToolRunsWithoutApproval() async throws {
        runner.send("liste les fichiers")
        try await wait { self.runner.conversation.messages.count >= 4 && !self.runner.isRunning }

        let roles = runner.conversation.messages.map(\.role)
        XCTAssertEqual(roles, [.user, .assistant, .tool, .assistant])
        XCTAssertNil(runner.pendingApproval)
        XCTAssertTrue(runner.conversation.messages[2].content.contains("PROJECT.md"))
    }

    func testWriteRequiresApprovalAndHonorsApproval() async throws {
        runner.send("crée un fichier")
        try await wait { self.runner.pendingApproval != nil }
        XCTAssertFalse(project.sandbox.exists("hello.txt"), "rien ne doit être écrit avant l'accord")

        runner.resolveApproval(true)
        try await wait { self.runner.conversation.messages.count >= 4 && !self.runner.isRunning }
        XCTAssertEqual(try project.sandbox.readText("hello.txt"), "Bonjour depuis ALVéON OS")
    }

    func testWriteDeniedLeavesDiskUntouched() async throws {
        runner.send("crée un fichier")
        try await wait { self.runner.pendingApproval != nil }

        runner.resolveApproval(false)
        try await wait { self.runner.conversation.messages.count >= 4 && !self.runner.isRunning }
        XCTAssertFalse(project.sandbox.exists("hello.txt"))
        XCTAssertTrue(runner.conversation.messages.contains { $0.role == .tool && $0.isError })
    }

    func testConversationIsPersisted() async throws {
        runner.send("bonjour")
        try await wait { self.runner.conversation.messages.count >= 2 && !self.runner.isRunning }
        let reloaded = ChatStore.load(project: project.name)
        XCTAssertEqual(reloaded.messages.count, runner.conversation.messages.count)
    }
}

@MainActor
final class ToolExecutorTests: XCTestCase {
    private var root: URL!
    private var executor: ToolExecutor!

    override func setUp() async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("ex-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let memory = MemoryStore(fileURL: root.appendingPathComponent("mem.json"))
        executor = ToolExecutor(sandbox: ProjectSandbox(root: root), memory: memory, projectName: "P")
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: root)
    }

    func testApprovalPolicy() {
        func call(_ name: String, _ args: [String: Any] = [:]) -> ToolCall { ToolCall(name: name, arguments: args) }

        XCTAssertNil(executor.approvalRequest(for: call("read_file", ["path": "a"])))
        XCTAssertNil(executor.approvalRequest(for: call("list_files")))
        XCTAssertNotNil(executor.approvalRequest(for: call("write_file", ["path": "a", "content": "x"])))
        XCTAssertNotNil(executor.approvalRequest(for: call("edit_file", ["path": "a", "old": "x", "new": "y"])))
        XCTAssertNotNil(executor.approvalRequest(for: call("delete_file", ["path": "a"])))
        XCTAssertNotNil(executor.approvalRequest(for: call("memory_forget", ["id": "abc"])))
    }

    func testPathEscapeIsReportedAsError() {
        let r = executor.run(ToolCall(name: "read_file", arguments: ["path": "../../etc/passwd"]))
        XCTAssertTrue(r.isError)
    }

    func testUnknownToolListsAvailableOnes() {
        let r = executor.run(ToolCall(name: "rm_rf", arguments: [:]))
        XCTAssertTrue(r.isError)
        XCTAssertTrue(r.output.contains("read_file"))
    }

    func testReadFileNumbersLinesAndPaginates() throws {
        let text = (1...300).map { "ligne \($0)" }.joined(separator: "\n")
        try ProjectSandbox(root: root).write("big.txt", content: text)

        let r = executor.run(ToolCall(name: "read_file", arguments: ["path": "big.txt"]))
        XCTAssertFalse(r.isError)
        XCTAssertTrue(r.output.contains("   1 | ligne 1"))
        XCTAssertTrue(r.output.contains("start_line=251"))
    }

    func testPlanAndMemoryTools() {
        var received: [PlanStep] = []
        executor.onPlanUpdate = { received = $0 }

        let plan = executor.run(ToolCall(name: "update_plan", arguments: [
            "steps": [["title": "A", "status": "done"], ["title": "B", "status": "in-progress"], "C"]
        ]))
        XCTAssertFalse(plan.isError)
        XCTAssertEqual(received.map(\.status), [.done, .in_progress, .pending])

        let saved = executor.run(ToolCall(name: "memory_save", arguments: ["text": "aime le café", "scope": "global"]))
        XCTAssertFalse(saved.isError)
        let found = executor.run(ToolCall(name: "memory_search", arguments: ["query": "café"]))
        XCTAssertTrue(found.output.contains("aime le café"))
    }
}
