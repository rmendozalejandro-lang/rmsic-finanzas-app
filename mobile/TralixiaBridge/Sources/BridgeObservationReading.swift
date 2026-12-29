import Foundation

// The spoken controls are recognized only at the end of a dictation.
// Leave embedded technical phrases and common grammatical references intact.
enum BridgeObservationText {
    private static let ending = #"\b(?:(?:tralixia)[\s,.:;]+)?(?:finalizar|finaliza|finalice|terminar|termina|termine|detener|det[eé]n|detenga|cerrar|cierra|cierre|confirmar|confirmo|confirma|guardar|guarda|descartar|descarta)[\s,.:;]+(?:la\s+)?observaci[oó]n(?:\s+t[eé]cnica)?(?:[\s,]+por\s+favor)?(?:[\s,.:;]+observa(?:ci[oó]n)?)?[\s.!?,;:]*$"#
    private static let stop = #"\b(?:finalizar|finaliza|finalice|terminar|termina|termine|detener|det[eé]n|detenga|cerrar|cierra|cierre)\b"#

    static func words(_ text: String) -> [String] {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es-CL"))
            .lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    private static func terminalRange(_ raw: String) -> Range<String.Index>? {
        guard let range = raw.range(of: ending, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let prefix = String(raw[..<range.lowerBound])
        let suffix = String(raw[range])
        if words(suffix).first == "tralixia" { return range }
        if prefix.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return range }
        // A command mentioned as part of an instruction or quotation is not a control.
        if prefix.trimmingCharacters(in: .whitespacesAndNewlines).last.map({ "\"“‘«'".contains($0) }) == true { return nil }
        let protected = ["no", "nunca", "sin", "para", "de", "al", "debe", "deben", "deber", "debera", "deberia", "puede", "pueden", "poder", "requiere", "necesita", "evitar", "impide", "antes", "despues", "evaluar", "indica", "indico", "instruccion", "comando", "dice", "dijo", "pendiente", "decidimos", "decidio", "intentar", "permite", "quiere", "quieren", "solicita", "solicito"]
        if let last = words(prefix).last, protected.contains(last) { return nil }
        return range
    }

    static func endsDictation(_ raw: String) -> Bool {
        guard let range = terminalRange(raw) else { return false }
        return raw[range].range(of: stop, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func cleaned(_ raw: String) -> String {
        var result = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while let range = terminalRange(result) {
            result.removeSubrange(range)
            result = result.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // Keep technical punctuation, decimals, units, quoted text and embedded phrases.
        return result
    }
}

enum BridgeReadingAction: Equatable {
    case list, latest, next, previous, repeatCurrent, stop

    static func navigation(_ command: String) -> Self? {
        let phrase = command.hasSuffix(" por favor") ? String(command.dropLast(10)) : command
        switch phrase {
        case "siguiente", "siguiente observacion", "la siguiente", "proxima observacion", "sigue": return .next
        case "anterior", "observacion anterior", "la anterior", "retroceder": return .previous
        case "repetir", "repite", "repetir observacion", "repite observacion", "repite la observacion", "repetir ultima observacion": return .repeatCurrent
        case "detener lectura", "detener la lectura", "deten lectura", "deten la lectura", "finalizar lectura", "terminar lectura", "para la lectura", "cancelar lectura": return .stop
        default: return nil
        }
    }

    static func query(_ command: String) -> Self? {
        let words = BridgeObservationText.words(command)
        guard words.contains("observacion") || words.contains("observaciones") else { return nil }
        if words.contains("ultima") || words.contains("ultimo") || command.contains("mas reciente") {
            return .latest
        }
        if words.contains("observaciones") { return .list }
        return nil
    }
}

// Only UUIDs are kept between turns; every navigation receives fresh authorised events.
struct BridgeObservationReader {
    let user: UUID
    let company: UUID
    let order: UUID
    let technicalCase: UUID
    private(set) var ids: [UUID]
    private(set) var index = 0

    init(user: UUID, company: UUID, order: UUID, technicalCase: UUID, events: [BridgeVivaEvent]) {
        self.user = user
        self.company = company
        self.order = order
        self.technicalCase = technicalCase
        var seen = Set<UUID>()
        ids = Self.observations(in: events).filter { seen.insert($0.id).inserted }.map(\.id)
    }

    static func permits(context: BridgeCompanyContext, user: UUID, company: UUID, order: UUID) -> Bool {
        context.usuario == user && context.empresas.contains { $0.id == company } &&
        context.ordenes.contains { $0.id == order } && context.viva?.caso != nil
    }

    static func observations(in events: [BridgeVivaEvent]) -> [BridgeVivaEvent] {
        events.filter { $0.tipo_evento == "observacion" }
    }

    func matches(user: UUID, company: UUID, order: UUID, technicalCase: UUID) -> Bool {
        self.user == user && self.company == company && self.order == order && self.technicalCase == technicalCase
    }

    mutating func read(_ action: BridgeReadingAction, fresh: [BridgeVivaEvent]) -> String? {
        guard !ids.isEmpty else { return "No hay observaciones recientes disponibles." }
        switch action {
        case .next:
            guard index + 1 < ids.count else { return "No hay más observaciones en esta lectura. Di anterior, repetir o detener lectura." }
            index += 1
        case .previous:
            guard index > 0 else { return "Estás en la primera observación. Di siguiente o repetir." }
            index -= 1
        case .list, .latest: index = 0
        case .repeatCurrent: break
        case .stop: return "Lectura detenida."
        }
        guard let item = Self.observations(in: fresh).first(where: { $0.id == ids[index] }) else { return nil }
        let stored = item.texto_depurado?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // Old records may include trailing spoken commands even in the cleaned field.
        let cleaned = BridgeObservationText.cleaned(stored.isEmpty ? item.texto_original : stored)
        let body = cleaned.isEmpty ? "Sin contenido técnico legible." : cleaned
        let intro = action == .list ? "Hay \(ids.count) observaciones recientes disponibles. " : ""
        let label = action == .latest ? "Última observación. " : "Observación \(index + 1) de \(ids.count). "
        let ending = index + 1 < ids.count ? " Di siguiente, repetir o detener lectura." : " Fin de las observaciones disponibles. Di anterior, repetir o detener lectura."
        let separator = body.last.map { ".!?".contains($0) } == true ? "" : "."
        return intro + label + body + separator + ending
    }
}
