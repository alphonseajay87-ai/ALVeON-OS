import XCTest
@testable import ALVeONOS

private extension Data {
    mutating func appendLE<T: FixedWidthInteger>(_ value: T) {
        var le = value.littleEndian
        Swift.withUnsafeBytes(of: &le) { append(contentsOf: $0) }
    }
    mutating func appendGGUFString(_ s: String) {
        appendLE(UInt64(s.utf8.count))
        append(Data(s.utf8))
    }
}

final class GGUFReaderTests: XCTestCase {
    private func sampleHeader(version: UInt32 = 3) -> Data {
        var d = Data("GGUF".utf8)
        d.appendLE(version)
        d.appendLE(UInt64(0))   // tensors
        d.appendLE(UInt64(3))   // kv count

        d.appendGGUFString("general.architecture"); d.appendLE(UInt32(8)); d.appendGGUFString("qwen2")
        d.appendGGUFString("general.name");         d.appendLE(UInt32(8)); d.appendGGUFString("Qwen2.5 Coder 3B")
        d.appendGGUFString("qwen2.context_length"); d.appendLE(UInt32(4)); d.appendLE(UInt32(32768))
        return d
    }

    func testParsesMetadata() throws {
        let meta = try GGUFReader.parse(sampleHeader())
        XCTAssertEqual(meta.architecture, "qwen2")
        XCTAssertEqual(meta.name, "Qwen2.5 Coder 3B")
        XCTAssertEqual(meta.contextLength, 32768)
        XCTAssertEqual(meta.version, 3)
    }

    func testRejectsNonGGUF() {
        XCTAssertThrowsError(try GGUFReader.parse(Data("PK\u{3}\u{4}....".utf8))) {
            XCTAssertEqual($0 as? GGUFError, .notGGUF)
        }
        XCTAssertThrowsError(try GGUFReader.parse(Data())) {
            XCTAssertEqual($0 as? GGUFError, .notGGUF)
        }
    }

    func testRejectsUnsupportedVersion() {
        XCTAssertThrowsError(try GGUFReader.parse(sampleHeader(version: 1))) {
            XCTAssertEqual($0 as? GGUFError, .unsupportedVersion(1))
        }
    }

    func testTruncatedAfterArchitectureStillReturnsWhatItHas() throws {
        let full = sampleHeader()
        let cut = full.prefix(full.count - 20)
        let meta = try GGUFReader.parse(Data(cut))
        XCTAssertEqual(meta.architecture, "qwen2")
    }

    func testReadsFromFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("t-\(UUID().uuidString).gguf")
        try sampleHeader().write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertEqual(try GGUFReader.read(url: url).name, "Qwen2.5 Coder 3B")
    }
}
