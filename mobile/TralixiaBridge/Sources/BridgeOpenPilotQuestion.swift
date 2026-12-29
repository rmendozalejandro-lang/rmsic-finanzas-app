import Foundation

/// Explicit test-only consent and scope. Never classify the technical content
/// into a fixed intent; retain the original punctuation, units and wording.
enum BridgeOpenPilotQuestion {
    static let company = UUID(uuidString: "10000000-0000-4000-8000-000000000001")!
    static let order = UUID(uuidString: "71000000-0000-4000-8000-000000000001")!
    static let vivaCase = UUID(uuidString: "71000000-0000-4000-8000-000000000002")!

    static func matchesScope(companyID: UUID?, orderID: UUID?) -> Bool {
        companyID == company && orderID == order
    }

    static func invoked(_ raw: String) -> Bool {
        let words = BridgeObservationText.words(raw)
        return words.first == "tralixia" || words.starts(with: ["hey", "tralixia"]) ||
            words.starts(with: ["oye", "tralixia"])
    }

    static func commandWords(_ raw: String) -> [String] {
        var words = BridgeObservationText.words(raw)
        if words.starts(with: ["hey", "tralixia"]) || words.starts(with: ["oye", "tralixia"]) {
            words.removeFirst(2)
        } else if words.first == "tralixia" {
            words.removeFirst()
        }
        if words.starts(with: ["por", "favor"]) { words.removeFirst(2) }
        return words
    }

    private static func isDirectReading(_ command: String) -> Bool {
        guard BridgeReadingAction.query(command) != nil else { return false }
        return ["ultima observacion", "ultimas observaciones", "cuales son las observaciones",
                "que observaciones tenemos", "cuales son las ultimas observaciones",
                "cuales son las ultimas observaciones de la ot"].contains(command) ||
            command.hasPrefix("leer ") || command.hasPrefix("lee ") || command.hasPrefix("lista ")
    }

    static func candidate(_ raw: String, enabled: Bool, dictating: Bool,
                          companyID: UUID?, orderID: UUID?) -> String? {
        guard enabled, !dictating, matchesScope(companyID: companyID, orderID: orderID),
              invoked(raw), !BridgeTechnicalIntent.isVerification(raw) else { return nil }
        let words = commandWords(raw)
        guard let first = words.first else { return nil }
        let command = words.joined(separator: " ")
        // Known local controls never become model prompts. The caller also gives
        // existing reading, company/OT selection and dictation handlers priority.
        let control: Set<String> = ["inicia", "iniciar", "comienza", "comenzar", "registra", "registrar", "anota", "anotar",
            "guarda", "guardar", "confirmar", "confirma", "confirmo", "descarta", "descartar", "borra", "borrar",
            "elimina", "eliminar", "modifica", "modificar", "actualiza", "actualizar", "finalizar", "finaliza",
            "termina", "terminar", "cierra", "cerrar", "detener", "deten", "detente", "para", "alto", "silencio",
            "selecciona", "seleccionar", "elige", "abre", "abrir", "cambia", "cambiar", "activa", "activar",
            "desactiva", "desactivar", "toma", "tomar", "captura", "capturar", "lee", "leer", "lista", "listar"]
        if control.contains(first) || BridgeReadingAction.navigation(command) != nil ||
            BridgeObservationIntent.startsDictation(command) || BridgeObservationText.endsDictation(raw) ||
            command == "me escuchas" || command == "escuchas" ||
            command == "que ot tengo" || command == "que orden tengo" ||
            command == "que ordenes tengo" || command == "ot disponibles" ||
            command == "que ot tengo disponibles" || command == "que empresas tengo" || isDirectReading(command) {
            return nil
        }
        // Retain the original. Do not silently truncate or rewrite technical quantities.
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
