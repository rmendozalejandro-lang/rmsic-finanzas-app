import Foundation

/// Intenciones que Tralixia Bridge acepta de una transcripción confirmada.
/// Este componente no inicia grabaciones ni modifica órdenes de trabajo.
public enum BridgeIntent: Equatable, Sendable {
    case stopPlayback
    case askAssistant(question: String)
    case draftTechnicalEvent(description: String)
    case unrecognized
}

/// Parser local de órdenes habladas en español. No hace llamadas a la red.
/// Las órdenes de registro producen un borrador: otro componente debe
/// mostrarlo/reproducirlo y obtener confirmación explícita antes de guardarlo.
public struct BridgeVoiceCommandParser: Sendable {
    public init() {}

    public func parse(_ transcription: String) -> BridgeIntent {
        let normalized = transcription
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es_CL"))
            .lowercased()
            .replacingOccurrences(of: #"[^a-z0-9ñ\s]"#, with: " ", options: .regularExpression)
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")

        let tokens = normalized.split(separator: " ").map(String.init)
        guard !tokens.isEmpty else { return .unrecognized }

        // No permitir que una frase transcrita incidentalmente como parte de una
        // respuesta técnica ejecute acciones. Debe comenzar con la invocación.
        let command: [String]
        if tokens.starts(with: ["hey", "tralixia"]) {
            command = Array(tokens.dropFirst(2))
        } else if tokens.first == "tralixia" {
            command = Array(tokens.dropFirst())
        } else {
            return .unrecognized
        }

        guard let verb = command.first else { return .unrecognized }
        if ["detente", "para", "alto", "silencio", "callate"].contains(verb) {
            return .stopPlayback
        }
        if ["consulta", "pregunta", "dime"].contains(verb) {
            let question = command.dropFirst().joined(separator: " ")
            return question.isEmpty ? .unrecognized : .askAssistant(question: question)
        }
        if ["registra", "anota"].contains(verb) {
            let detail = command.dropFirst().joined(separator: " ")
            return detail.isEmpty ? .unrecognized : .draftTechnicalEvent(description: detail)
        }
        return .unrecognized
    }
}
