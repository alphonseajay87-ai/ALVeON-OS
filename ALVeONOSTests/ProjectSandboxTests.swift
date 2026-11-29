import XCTest
@testable import ALVeONOS

final class ProjectSandboxTests: XCTestCase {
    private var base: URL!
    private var root: URL!
    private var sandbox: ProjectSandbox!

    override func setUpWithError() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("alveon-test-\(UUID().uuidString)")
        root = base.appendingPathComponent("project")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        sandbox = ProjectSandbox(root: root)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: base)
    }

    func testRejectsEscapes() {
        XCTAssertThrowsError(try sandbox.resolve("../secret"))
        XCTAssertThrowsError(try sandbox.resolve("a/../../secret"))
        XCTAssertThrowsError(try sandbox.resolve("/etc/passwd"))
        XCTAssertThrowsError(try sandbox.resolve("~/Documents"))
    }

    func testRejectsSymlinkEscape() throws {
        let outside = base.appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try "secret".write(to: outside.appendingPathComponent("s.txt"), atomically: true, encoding: .utf8)
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: outside)

        XCTAssertThrowsError(try sandbox.readText("link/s.txt"))
        XCTAssertThrowsError(try sandbox.write("link/new.txt", content: "x"))
    }

    func testWriteReadListSearch() throws {
        try sandbox.write("src/main.swift", content: "let a = 1\nlet b = 2\n")
        XCTAssertEqual(try sandbox.readText("src/main.swift"), "let a = 1\nlet b = 2\n")

        let rootEntries = try sandbox.list(".")
        XCTAssertEqual(rootEntries.map(\.name), ["src"])
        XCTAssertTrue(rootEntries[0].isDirectory)

        let hits = try sandbox.search(query: "LET B")
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits[0].path, "src/main.swift")
        XCTAssertEqual(hits[0].line, 2)
    }

    func testReplaceRequiresUniqueMatch() throws {
        try sandbox.write("a.txt", content: "x x y")
        XCTAssertThrowsError(try sandbox.replace("a.txt", old: "x", new: "z"))   // 2 occurrences
        XCTAssertThrowsError(try sandbox.replace("a.txt", old: "nope", new: "z")) // 0 occurrences
        try sandbox.replace("a.txt", old: "y", new: "z")
        XCTAssertEqual(try sandbox.readText("a.txt"), "x x z")
    }

    func testDeleteAndRootProtection() throws {
        try sandbox.write("a.txt", content: "1")
        try sandbox.delete("a.txt")
        XCTAssertFalse(sandbox.exists("a.txt"))
        XCTAssertThrowsError(try sandbox.delete("."))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path))
    }

    func testNonTextFileIsRefused() throws {
        try Data([0xFF, 0xFE, 0x00, 0x80]).write(to: root.appendingPathComponent("bin.dat"))
        XCTAssertThrowsError(try sandbox.readText("bin.dat"))
    }
}
