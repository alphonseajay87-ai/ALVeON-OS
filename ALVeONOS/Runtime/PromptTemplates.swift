import Foundation

/// Préparation des messages avant application du gabarit de chat. Pur Swift, testable.
enum PromptTemplates {
    /// - Fusionne les messages `system` multiples en un seul, en tête.
    /// - Convertit les résultats d'outils (`tool`) en messages `user` encadrés par <tool_response>,
    ///   ce qui marche avec Qwen, Llama et Gemma sans dépendre d'un rôle `tool` exotique.
    /// - Qwen3 : ajoute /no_think au message système pour couper le raisonnement long.
    static func prepare(messages: [ChatMessage], disableThinking: Bool, modelName: String) -> [ChatMessage] {
        var systemParts: [String] = []
        var rest: [ChatMessage] = []

        for m in messages {
            switch m.role {
            case .system:
                systemParts.append(m.content)
            case .tool:
                rest.append(ChatMessage(role: .user, content: "<tool_response>\n\(m.content)\n</tool_response>"))
            default:
                rest.append(m)
            }
        }

        var system = systemParts.joined(separator: "\n\n")
        if disableThinking && modelName.lowercased().contains("qwen3") {
            system += "\n/no_think"
        }

        var out: [ChatMessage] = []
        if !system.isEmpty { out.append(ChatMessage(role: .system, content: system)) }
        out.append(contentsOf: rest)
        return out
    }

    static func chatML(_ messages: [ChatMessage]) -> String {
        var s = ""
        for m in messages {
            s += "<|im_start|>\(m.role.rawValue)\n\(m.content)<|im_end|>\n"
        }
        s += "<|im_start|>assistant\n"
        return s
    }

    /// Retire les blocs de raisonnement <think>…</think> (Qwen3) pour l'affichage.
    static func stripThinking(_ text: String) -> String {
        var result = text
        while let start = result.range(of: "<think>") {
            if let end = result.range(of: "</think>", range: start.upperBound..<result.endIndex) {
                result.removeSubrange(start.lowerBound..<end.upperBound)
            } else {
                // bloc encore ouvert pendant le streaming
                result.removeSubrange(start.lowerBound..<result.endIndex)
                break
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
