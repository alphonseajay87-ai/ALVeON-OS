import XCTest
@testable import ALVeONOS

@MainActor
final class MemoryStoreTests: XCTestCase {
    private func tempURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("mem-\(UUID().uuidString).json")
    }

    func testAddSearchAndAccents() {
        let store = MemoryStore(fileURL: tempURL())
        store.add(text: "L'utilisateur préfère Swift et les réponses courtes")
        store.add(text: "Le projet utilise SwiftUI pour la mémoire des vues")

        XCTAssertEqual(store.search(query: "preference swift", project: nil).count, 1)
        XCTAssertEqual(store.search(query: "memoire", project: nil).count, 1)
        XCTAssertTrue(store.search(query: "kotlin", project: nil).isEmpty)
    }

    func testProjectScopingAndDedup() {
        let store = MemoryStore(fileURL: tempURL())
        store.add(text: "secret du projet alpha", project: "Alpha")
        store.add(text: "fait global alpha", project: nil)
        store.add(text: "fait global alpha", project: nil)   // doublon

        XCTAssertEqual(store.items.count, 2)
        XCTAssertEqual(store.search(query: "alpha", project: "Beta").count, 1)
        XCTAssertEqual(store.search(query: "alpha", project: "Alpha").count, 2)
    }

    func testPersistence() {
        let url = tempURL()
        let a = MemoryStore(fileURL: url)
        let id = a.add(text: "à retenir", tags: ["x"])?.id
        let b = MemoryStore(fileURL: url)
        XCTAssertEqual(b.items.first?.id, id)
        b.remove(id: id!)
        XCTAssertTrue(MemoryStore(fileURL: url).items.isEmpty)
    }
}

final class ContextBudgetTests: XCTestCase {
    private let estimate: (String) -> Int = { max(1, $0.utf8.count / 3) }

    func testKeepsSystemAndLatestAndStartsWithUser() {
        let system = ChatMessage(role: .system, content: String(repeating: "s", count: 300))
        var history: [ChatMessage] = []
        for i in 0..<20 {
            history.append(ChatMessage(role: .user, content: "question \(i) " + String(repeating: "q", count: 300)))
            history.append(ChatMessage(role: .assistant, content: "réponse \(i) " + String(repeating: "r", count: 300)))
        }
        let out = ContextBudget.trim(system: system, history: history, maxTokens: 800, estimate: estimate)

        XCTAssertEqual(out.first?.role, .system)
        XCTAssertLessThan(out.count, history.count + 1)
        XCTAssertEqual(out[1].role, .user)
        XCTAssertEqual(out.last?.content, history.last?.content)
    }

    func testOversizedLatestMessageIsTruncatedNotDropped() {
        let system = ChatMessage(role: .system, content: "sys")
        let huge = ChatMessage(role: .user, content: String(repeating: "x", count: 50_000))
        let out = ContextBudget.trim(system: system, history: [huge], maxTokens: 500, estimate: estimate)
        XCTAssertEqual(out.count, 2)
        XCTAssertTrue(out[1].content.hasSuffix("[… tronqué]"))
        XCTAssertLessThan(out[1].content.count, 5_000)
    }
}
