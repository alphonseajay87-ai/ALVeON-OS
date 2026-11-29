import Foundation

struct ToolCall {
    var name: String
    var arguments: [String: Any]

    func string(_ keys: String...) -> String? {
        for k in keys {
            if let s = arguments[k] as? String { return s }
            if let n = arguments[k] as? NSNumber { return n.stringValue }
        }
        return nil
    }

    func int(_ keys: String...) -> Int? {
        for k in keys {
            if let i = arguments[k] as? Int { return i }
            if let s = arguments[k] as? String, let i = Int(s) { return i }
            if let d = arguments[k] as? Double { return Int(d) }
        }
        return nil
    }

    /// Résumé court pour l'affichage : `write_file(path: "a.txt")`.
    var summary: String {
        let parts = arguments.keys.sorted().prefix(3).map { key -> String in
            let value = "\(arguments[key] ?? "")".replacingOccurrences(of: "\n", with: " ")
            return "\(key): \(value.prefix(40))"
        }
        return "\(name)(\(parts.joined(separator: ", ")))"
    }
}

/// Extrait les appels d'outils du texte généré par le modèle (format <tool_call>{json}</tool_call>, celui de Qwen/Hermes).
/// Tolérant aux petites erreurs courantes des petits modèles : balise fermante absente, bloc ```json, texte autour.
enum ToolCallParser {
    struct Parsed {
        /// Texte à afficher : sans blocs d'appel d'outil ni raisonnement <think>.
        var visibleText: String
        var calls: [ToolCall]
    }

    static func parse(_ text: String) -> Parsed {
        let open = "<tool_call>"
        let close = "</tool_call>"
        var calls: [ToolCall] = []
        var visible = ""
        var rest = Substring(text)

        while let o = rest.range(of: open) {
            visible += rest[rest.startIndex..<o.lowerBound]
            let after = rest[o.upperBound...]
            let body: Substring
            if let c = after.range(of: close) {
                body = after[..<c.lowerBound]
                rest = after[c.upperBound...]
            } else {
                body = after
                rest = ""
            }
            if let call = decode(String(body)) { calls.append(call) }
        }
        visible += rest
        return Parsed(visibleText: PromptTemplates.stripThinking(visible), calls: calls)
    }

    static func decode(_ raw: String) -> ToolCall? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        s = s.replacingOccurrences(of: "```json", with: "").replacingOccurrences(of: "```", with: "")
        guard let first = s.firstIndex(of: "{"), let last = s.lastIndex(of: "}"), first < last else { return nil }
        let json = String(s[first...last])

        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }

        var name = obj["name"] as? String
        var args = (obj["arguments"] ?? obj["parameters"] ?? obj["args"]) as? [String: Any]

        if name == nil, let fn = obj["function"] as? [String: Any] {
            name = fn["name"] as? String
            args = (fn["arguments"] ?? fn["parameters"]) as? [String: Any]
        }
        // Certains modèles mettent les arguments dans une chaîne JSON.
        if args == nil, let str = obj["arguments"] as? String,
           let d = str.data(using: .utf8), let parsed = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            args = parsed
        }
        guard let n = name, !n.isEmpty else { return nil }
        return ToolCall(name: n, arguments: args ?? [:])
    }
}
