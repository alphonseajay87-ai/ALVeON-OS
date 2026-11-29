import XCTest
@testable import ALVeONOS

final class ToolCallParserTests: XCTestCase {
    func testParsesStandardToolCall() {
        let text = "Je regarde.\n<tool_call>\n{\"name\": \"read_file\", \"arguments\": {\"path\": \"main.swift\"}}\n</tool_call>"
        let parsed = ToolCallParser.parse(text)
        XCTAssertEqual(parsed.calls.count, 1)
        XCTAssertEqual(parsed.calls[0].name, "read_file")
        XCTAssertEqual(parsed.calls[0].string("path"), "main.swift")
        XCTAssertEqual(parsed.visibleText, "Je regarde.")
    }

    func testToleratesMissingClosingTag() {
        let text = "<tool_call>{\"name\": \"list_files\", \"arguments\": {\"path\": \".\"}}"
        let parsed = ToolCallParser.parse(text)
        XCTAssertEqual(parsed.calls.first?.name, "list_files")
    }

    func testToleratesJSONFences() {
        let text = "<tool_call>\n```json\n{\"name\": \"make_dir\", \"arguments\": {\"path\": \"src\"}}\n```\n</tool_call>"
        XCTAssertEqual(ToolCallParser.parse(text).calls.first?.name, "make_dir")
    }

    func testParsesFunctionWrapperAndStringArguments() {
        let a = "<tool_call>{\"function\": {\"name\": \"read_file\", \"arguments\": {\"path\": \"a\"}}}</tool_call>"
        XCTAssertEqual(ToolCallParser.parse(a).calls.first?.string("path"), "a")

        let b = "<tool_call>{\"name\": \"read_file\", \"arguments\": \"{\\\"path\\\": \\\"b\\\"}\"}</tool_call>"
        XCTAssertEqual(ToolCallParser.parse(b).calls.first?.string("path"), "b")
    }

    func testNoToolCallMeansFinalAnswer() {
        let parsed = ToolCallParser.parse("Voici la réponse.")
        XCTAssertTrue(parsed.calls.isEmpty)
        XCTAssertEqual(parsed.visibleText, "Voici la réponse.")
    }

    func testGarbageIsIgnored() {
        XCTAssertTrue(ToolCallParser.parse("<tool_call>pas du json</tool_call>").calls.isEmpty)
    }

    func testThinkingIsStripped() {
        XCTAssertEqual(PromptTemplates.stripThinking("<think>je réfléchis</think>Bonjour"), "Bonjour")
        XCTAssertEqual(PromptTemplates.stripThinking("Début<think>encore ouvert"), "Début")
    }

    func testPromptPreparation() {
        let messages = [
            ChatMessage(role: .system, content: "A"),
            ChatMessage(role: .user, content: "salut"),
            ChatMessage(role: .system, content: "B"),
            ChatMessage(role: .tool, content: "résultat"),
        ]
        let out = PromptTemplates.prepare(messages: messages, disableThinking: true, modelName: "Qwen3-4B")
        XCTAssertEqual(out.first?.role, .system)
        XCTAssertTrue(out[0].content.contains("A") && out[0].content.contains("B"))
        XCTAssertTrue(out[0].content.hasSuffix("/no_think"))
        XCTAssertEqual(out.last?.role, .user)
        XCTAssertTrue(out.last?.content.contains("<tool_response>") == true)

        let other = PromptTemplates.prepare(messages: messages, disableThinking: true, modelName: "Qwen2.5-Coder")
        XCTAssertFalse(other[0].content.contains("/no_think"))
    }

    func testChatMLEndsWithAssistantTurn() {
        let s = PromptTemplates.chatML([ChatMessage(role: .user, content: "x")])
        XCTAssertTrue(s.hasSuffix("<|im_start|>assistant\n"))
    }
}
