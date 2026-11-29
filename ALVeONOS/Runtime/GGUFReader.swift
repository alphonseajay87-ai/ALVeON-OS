import Foundation

struct GGUFMetadata: Equatable {
    var version: UInt32
    var tensorCount: UInt64
    var name: String?
    var architecture: String?
    var contextLength: Int?
}

enum GGUFError: LocalizedError, Equatable {
    case notGGUF
    case truncated
    case unsupportedVersion(UInt32)

    var errorDescription: String? {
        switch self {
        case .notGGUF: return "Ce fichier n'est pas un modèle GGUF valide."
        case .truncated: return "En-tête GGUF tronqué ou corrompu."
        case .unsupportedVersion(let v): return "Version GGUF non supportée (\(v))."
        }
    }
}

/// Lecture minimale de l'en-tête GGUF pour valider un fichier avant import/chargement.
enum GGUFReader {
    static func read(url: URL) throws -> GGUFMetadata {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        // Les clés general.* et <arch>.context_length sont au début du fichier : 1 Mo suffit.
        let head = try handle.read(upToCount: 1_048_576) ?? Data()
        return try parse(head)
    }

    static func parse(_ data: Data) throws -> GGUFMetadata {
        var c = Cursor(data: data)
        guard let magic = try? c.take(4), magic == Data("GGUF".utf8) else { throw GGUFError.notGGUF }

        let version = try c.u32()
        guard (2...3).contains(version) else { throw GGUFError.unsupportedVersion(version) }
        let tensorCount = try c.u64()
        let kvCount = try c.u64()

        var meta = GGUFMetadata(version: version, tensorCount: tensorCount)

        var index: UInt64 = 0
        while index < kvCount {
            index += 1
            do {
                let key = try c.string()
                let type = try c.u32()

                if key.hasPrefix("tokenizer.") { break }   // le reste est volumineux et inutile ici

                switch (key, type) {
                case ("general.name", 8):
                    meta.name = try c.string()
                case ("general.architecture", 8):
                    meta.architecture = try c.string()
                default:
                    if let arch = meta.architecture, key == "\(arch).context_length" {
                        meta.contextLength = try c.integer(type: type)
                    } else {
                        try c.skip(type: type)
                    }
                }
            } catch GGUFError.truncated {
                break
            }
        }
        return meta
    }

    private struct Cursor {
        let data: Data
        var pos = 0

        mutating func take(_ n: Int) throws -> Data {
            guard n >= 0, pos + n <= data.count else { throw GGUFError.truncated }
            let start = data.startIndex + pos
            let d = data.subdata(in: start..<start + n)
            pos += n
            return d
        }

        mutating func u32() throws -> UInt32 {
            let d = try take(4)
            return d.withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(as: UInt32.self)) }
        }

        mutating func u64() throws -> UInt64 {
            let d = try take(8)
            return d.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self)) }
        }

        mutating func string() throws -> String {
            let len = try u64()
            guard len < 1_000_000 else { throw GGUFError.truncated }
            let d = try take(Int(len))
            return String(decoding: d, as: UTF8.self)
        }

        mutating func integer(type: UInt32) throws -> Int {
            switch type {
            case 0, 1, 7:
                let d = try take(1)
                return Int(d[d.startIndex])
            case 2, 3:
                let d = try take(2)
                return Int(d.withUnsafeBytes { UInt16(littleEndian: $0.loadUnaligned(as: UInt16.self)) })
            case 4, 5: return Int(try u32())
            case 10, 11: return Int(clamping: try u64())
            default:
                try skip(type: type)
                return 0
            }
        }

        mutating func skip(type: UInt32) throws {
            switch type {
            case 0, 1, 7: _ = try take(1)
            case 2, 3: _ = try take(2)
            case 4, 5, 6: _ = try take(4)
            case 10, 11, 12: _ = try take(8)
            case 8: _ = try string()
            case 9:
                let elementType = try u32()
                let count = try u64()
                guard count < 10_000_000 else { throw GGUFError.truncated }
                for _ in 0..<count { try skip(type: elementType) }
            default:
                throw GGUFError.truncated
            }
        }
    }
}
