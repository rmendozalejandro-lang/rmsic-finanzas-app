import Foundation

public struct BridgeTechnicalDecision: Decodable, Sendable {
    public let id: UUID
    public let evento_id: UUID?
    public let actor_tipo: String?
    public let decision: String?
    public let motivo: String?
    public let decidido_at: String?
}

public struct BridgeTechnicalEvidence: Decodable, Sendable {
    public let eventos: [BridgeVivaEvent]
    public let decisiones: [BridgeTechnicalDecision]?
    public let decisiones_completas: Bool
    public let limite_eventos: Int
}

enum BridgeTechnicalIntent: Equatable {
    case summary, facts, measurements, hypotheses, decisions, pending

    private static func words(_ raw: String) -> [String] {
        var tokens = BridgeObservationText.words(raw)
        if tokens.starts(with: ["hey", "tralixia"]) || tokens.starts(with: ["oye", "tralixia"]) {
            tokens.removeFirst(2)
        } else if tokens.first == "tralixia" {
            tokens.removeFirst()
        }
        if tokens.starts(with: ["por", "favor"]) { tokens.removeFirst(2) }
        if tokens.suffix(2).elementsEqual(["por", "favor"]) { tokens.removeLast(2) }
        return tokens
    }

    static func isVerification(_ raw: String) -> Bool {
        let command = words(raw).joined(separator: " ")
        return ["verificar asistente", "comprobar asistente", "verifica el asistente", "comprueba el asistente",
                "verifica asistente", "comprueba asistente", "verificar el asistente", "comprobar el asistente",
                "puedes verificar el asistente", "puedes comprobar el asistente",
                "verifica si funciona el asistente", "comprueba si funciona el asistente"].contains(command)
    }

    // Exact commands retain their previously validated adaptive pacing.
    static func parseExact(_ raw: String) -> Self? {
        if isVerification(raw) { return .summary }
        let command = words(raw).joined(separator: " ")
        switch command {
        case "verificar asistente", "comprobar asistente", "asistencia tecnica", "asistente tecnico", "resumen tecnico", "dame un resumen tecnico", "resumen tecnico de la ot",
             "que sabemos", "que sabemos hasta ahora", "que sabemos de la falla", "que sabemos hasta ahora de esta falla",
             "que sabemos de esta falla", "que sabemos hasta ahora de la falla", "analisis tecnico":
            return .summary
        case "hechos", "hallazgos", "consultar hechos", "consultar hallazgos", "que hechos tenemos", "que hallazgos tenemos",
             "cuales son los hallazgos", "que hallazgos se han registrado", "hechos registrados":
            return .facts
        case "mediciones", "consultar mediciones", "que mediciones tenemos", "cuales son las mediciones", "que mediciones hemos realizado", "mediciones registradas":
            return .measurements
        case "hipotesis", "consultar hipotesis", "que hipotesis tenemos", "cuales son las hipotesis", "cual es la causa",
             "cual es la causa de la falla", "hay una causa confirmada", "hipotesis registradas":
            return .hypotheses
        case "decisiones", "consultar decisiones", "que decisiones humanas hay", "que decisiones tenemos", "cuales son las decisiones",
             "decisiones humanas", "que decisiones se han tomado":
            return .decisions
        case "pendientes", "consultar pendientes", "que verificaciones faltan", "que falta verificar", "que falta revisar",
             "que debemos verificar", "que me recomiendas revisar", "verificaciones pendientes":
            return .pending
        default: return nil
        }
    }
    // Recognize requests by question structure and technical vocabulary, not by
    // a single memorized sentence. No raw transcript is forwarded to the provider.
    static func parse(_ raw: String) -> Self? {
        if let exact = parseExact(raw) { return exact }
        let tokens = words(raw)
        guard tokens.count <= 32, !hasControl(tokens) else { return nil }
        let set = Set(tokens)
        let phrase = tokens.joined(separator: " ")
        func any(_ values: [String]) -> Bool { !set.isDisjoint(with: values) }
        // Reject observation/navigation language even when phrased as a question.
        if any(["observacion", "observaciones", "dictado", "dictar", "fotografia", "foto", "empresas", "ordenes", "sesion"]) { return nil }

        // A spoken troubleshooting question can start with its premise ("si ...")
        // or use an abbreviated electrical unit ("24 V"). Match only an explicit
        // read-only request for another check, not arbitrary conditional speech.
        // The normal listening path still sends only the predefined pending intent.
        func nextCheckStarts(at index: Int) -> Bool {
            guard index + 4 < tokens.count else { return false }
            return tokens[index] == "que" && ["otro", "otra", "otros", "otras"].contains(tokens[index + 1]) &&
                ["parametro", "parametros", "verificacion", "verificaciones", "prueba", "pruebas"].contains(tokens[index + 2]) &&
                ["podria", "podrias", "podriamos", "puedo", "podemos", "deberia", "deberiamos"].contains(tokens[index + 3]) &&
                ["revisar", "verificar", "comprobar", "hacer", "realizar", "medir", "chequear"].contains(tokens[index + 4])
        }
        let hasVoltageUnit = zip(tokens, tokens.dropFirst()).contains { pair in
            Double(pair.0) != nil && ["v", "vdc", "vac", "vol", "volt", "volts", "voltios"].contains(pair.1)
        }
        let hasTechnicalPremise = any(["medicion", "mediciones", "voltaje", "tension", "corriente", "motor",
                                      "equipo", "falla", "temperatura", "presion", "resistencia", "voltios", "vdc", "vac"]) || hasVoltageUnit
        let explicitNextCheck = nextCheckStarts(at: 0) ||
            (tokens.first == "si" && tokens.indices.dropFirst().contains(where: { nextCheckStarts(at: $0) }))
        if explicitNextCheck && (isDirected(raw) || hasTechnicalPremise) { return .pending }
        guard isQuestion(tokens) else { return nil }

        let pending = any(["pendiente", "pendientes", "faltan", "falta", "faltaria", "faltarian",
                           "recomiendas", "recomendarias", "sugieres", "sugerencias", "deberiamos", "deberia", "queda", "quedan", "toca"])
        let checks = any(["revisar", "revisemos", "verificar", "verifiquemos", "comprobar", "comprobaciones",
                          "prueba", "pruebas", "verificacion", "verificaciones", "medir", "inspeccionar", "hacer", "pasos", "chequear", "chequeo", "chequeamos", "revisamos", "probamos", "vemos"])
        let measurement = any(["medicion", "mediciones", "medida", "medidas", "medimos", "midieron", "midio", "medido",
                               "valor", "valores", "voltaje", "voltage", "voltios", "tension", "corriente", "amperaje", "amperios",
                               "presion", "temperatura", "resistencia", "lectura", "lecturas", "magnitud", "magnitudes", "volt", "volts", "amperes", "bar", "vdc"])
        let hypothesis = any(["causa", "causas", "hipotesis", "origen", "diagnostico", "motivo", "motivos", "provoca", "provoco", "causando", "provocando", "generando"])
        let decision = any(["decision", "decisiones", "acuerdo", "acuerdos"])
        let fact = any(["hecho", "hechos", "hallazgo", "hallazgos"])
        let summary = any(["resumen", "analisis", "situacion", "estado", "panorama", "antecedentes", "avance", "sabemos"])
        let directed = isDirected(raw)
        let domain = any(["falla", "fallas", "equipo", "motor", "maquina", "intervencion", "ot", "tecnico", "tecnica",
                          "medicion", "mediciones", "medimos", "midio", "voltaje", "voltios", "tension", "corriente", "amperaje",
                          "presion", "temperatura", "resistencia", "magnitud", "causa", "causas", "hipotesis", "diagnostico",
                          "hallazgo", "hallazgos", "hechos", "decision", "decisiones", "verificacion", "verificaciones", "prueba", "pruebas"])
        guard directed || domain else { return nil }

        if (pending && checks) || (pending && any(["pendiente", "pendientes"])) ||
            phrase.contains("que sigue") || phrase.contains("que hago ahora") ||
            phrase.contains("que puedo revisar") || phrase.contains("que puedo verificar") ||
            phrase.contains("que podemos revisar") || phrase.contains("que se debe revisar") ||
            phrase.contains("por donde empezamos") || phrase.contains("por donde seguimos") ||
            phrase.contains("que revisamos primero") || phrase.contains("que prueba hacemos") || phrase.contains("que pruebas puedo hacer") ||
            phrase.contains("que podemos probar") || phrase.contains("que prueba podemos hacer") ||
            phrase.contains("que nos queda") { return .pending }

        // If two distinct topics occur in one request, do not choose arbitrarily.
        let candidates: [Self?] = [measurement ? .measurements : nil, hypothesis ? .hypotheses : nil,
                                   decision ? .decisions : nil, fact ? .facts : nil]
        let topics = candidates.compactMap { $0 }
        if topics.count == 1 { return topics.first }
        if topics.count > 1 { return nil }
        if any(["decidimos", "decidio", "descartamos", "confirmamos", "aprobamos"]) { return .decisions }
        if any(["encontramos", "encontraron", "detectamos", "detectaron", "comprobamos", "comprobaron", "verificamos", "verificaron", "pillamos", "pillo", "vimos", "observamos"]) { return .facts }
        if summary || phrase.contains("que ha pasado") || phrase.contains("que esta pasando") ||
            phrase.contains("que hemos hecho") || phrase.contains("como va la intervencion") { return .summary }
        if phrase.contains("por que falla") || phrase.contains("por que se detiene") ||
            phrase.contains("a que se debe la falla") || phrase.contains("que puede estar causando") ||
            phrase.contains("que le pasa al") || phrase.contains("que esta malo") ||
            phrase.contains("que falla tiene") || phrase.contains("que problema tiene") ||
            phrase.contains("por que se para") || phrase.contains("por que se apaga") { return .hypotheses }
        return nil
    }

    // Only directed technical questions get clarification; ordinary ambient speech
    // remains silent and cannot consume a provider call.
    static func needsClarification(_ raw: String) -> Bool {
        let tokens = words(raw)
        guard isQuestion(tokens), !hasControl(tokens), parse(raw) == nil else { return false }
        let hints: Set<String> = ["medicion", "mediciones", "voltaje", "tension", "corriente", "presion", "temperatura",
            "causa", "causas", "hipotesis", "diagnostico", "falla", "fallas", "hallazgos", "hechos",
            "decision", "decisiones", "verificaciones", "pendientes", "asistente", "tecnico", "tecnica"]
        return !Set(tokens).isDisjoint(with: hints)
    }

    private static func isDirected(_ raw: String) -> Bool {
        let tokens = BridgeObservationText.words(raw)
        return tokens.first == "tralixia" || tokens.starts(with: ["hey", "tralixia"]) || tokens.starts(with: ["oye", "tralixia"])
    }

    private static func isQuestion(_ tokens: [String]) -> Bool {
        guard let first = tokens.first else { return false }
        if ["que", "cual", "cuales", "cuanto", "cuanta", "cuantos", "cuantas", "como", "dime", "indicame",
            "informame", "cuentame", "explicame", "muestrame", "resumeme", "consulta", "consultar", "pregunta"].contains(first) { return true }
        return [["me", "puedes"], ["me", "podrias"], ["puedes", "decirme"], ["puedes", "indicarme"],
                ["podrias", "decirme"], ["podrias", "indicarme"], ["quiero", "saber"], ["quisiera", "saber"],
                ["necesito", "saber"], ["hay", "alguna"], ["hay", "algun"], ["tenemos", "alguna"], ["tenemos", "algun"], ["existe", "alguna"], ["se", "ha", "confirmado"], ["esta", "confirmada"], ["se", "sabe"], ["por", "que"], ["por", "donde"], ["a", "que"]].contains { tokens.starts(with: $0) }
    }

    private static func hasControl(_ tokens: [String]) -> Bool {
        let controls: Set<String> = ["iniciar", "inicia", "comenzar", "comienza", "guardar", "guarda", "anotar", "anota",
            "registrar", "registra", "descartar", "descarta", "borrar", "borra", "eliminar", "elimina", "modificar", "modifica",
            "actualizar", "actualiza", "cerrar", "cierra", "finalizar", "finaliza", "seleccionar", "selecciona", "elige",
            "abrir", "abre", "cambiar", "cambia", "confirma", "confirmar", "detener", "detente", "siguiente", "anterior",
            "repetir", "activar", "activa", "desactivar", "desactiva"]
        return !Set(tokens).isDisjoint(with: controls)
    }

}

// Deterministic evidence presentation; no model calls, inference of causality,
// production writes, or promotion of free-text claims to verified facts.
enum BridgeTechnicalAssistant {
    private static func human(_ event: BridgeVivaEvent) -> Bool {
        ["persona", "tecnico"].contains(event.autor_tipo ?? "")
    }

    private static func accepted(_ event: BridgeVivaEvent) -> Bool {
        ["no_requiere", "validado", "validada"].contains(event.estado_validacion ?? "")
    }

    private static func text(_ event: BridgeVivaEvent) -> String {
        let value = BridgeObservationText.cleaned(preferredText(event))
        return speakable(value)
    }

    private static func preferredText(_ event: BridgeVivaEvent) -> String {
        if let cleaned = event.texto_depurado, !cleaned.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return cleaned }
        return event.texto_original
    }

    // Do not truncate a measurement or qualification halfway through.
    private static func speakable(_ raw: String) -> String {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty { return "Sin texto registrado." }
        if value.count > 420 { return "Registro extenso. Consulta el texto íntegro en OT Viva." }
        return value
    }

    private static func date(_ source: String?) -> Date? {
        guard let source else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let value = f.date(from: source) { return value }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: source)
    }

    private static func decision(for event: BridgeVivaEvent, evidence: BridgeTechnicalEvidence) -> BridgeTechnicalDecision? {
        guard let decisions = evidence.decisiones else { return nil }
        let related = decisions.filter { $0.evento_id == event.id }
        let dated = related.compactMap { item -> (BridgeTechnicalDecision, Date)? in
            guard let time = date(item.decidido_at) else { return nil }
            return (item, time)
        }.sorted { $0.1 > $1.1 }
        // Unknown times or simultaneous contradictory records cannot establish a latest decision.
        guard dated.count == related.count, let latest = dated.first,
              dated.dropFirst().first.map({ $0.1 != latest.1 }) ?? true,
              latest.0.actor_tipo == "tecnico",
              ["confirmada", "descartada"].contains(latest.0.decision ?? "") else { return nil }
        return latest.0
    }

    private static func decisionLabel(_ event: BridgeVivaEvent, _ evidence: BridgeTechnicalEvidence) -> String {
        guard evidence.decisiones != nil else { return "No se pudo consultar la decisión humana." }
        guard let decision = decision(for: event, evidence: evidence) else { return "Sin decisión humana verificable en la muestra." }
        let qualify = evidence.decisiones_completas ? "Decisión humana registrada" : "Decisión humana visible en muestra limitada"
        return qualify + ": " + (decision.decision == "confirmada" ? "confirmada" : "descartada") + " por técnico."
    }

    private static func declaredPending(_ event: BridgeVivaEvent) -> Bool {
        guard human(event), event.tipo_evento != "hipotesis" else { return false }
        let source = preferredText(event)
        let folded = source.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es-CL"))
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return ["pendiente:", "verificacion pendiente:", "pendiente de verificacion:", "pendiente verificar:"].contains { folded.hasPrefix($0) }
    }

    static func answer(_ intent: BridgeTechnicalIntent, evidence: BridgeTechnicalEvidence) -> String {
        // The endpoint selects active non-AI events. Defense in depth excludes
        // assistant-authored entries here too, rather than trusting their wording.
        let events = evidence.eventos.filter { $0.tipo_evento != "respuesta_ia" && human($0) }
        let facts = events.filter { ["hallazgo", "prueba", "accion", "resultado"].contains($0.tipo_evento) &&
            ["observado", "confirmado"].contains($0.nivel_certeza ?? "") && accepted($0) && !declaredPending($0) }
        let measurements = events.filter { $0.tipo_evento == "medicion" && $0.nivel_certeza == "medido" && accepted($0) }
        let hypotheses = events.filter { $0.tipo_evento == "hipotesis" }
        let pending = events.filter { declaredPending($0) }
        let observations = events.filter { $0.tipo_evento == "observacion" && !declaredPending($0) }
        let intro = "Según hasta " + String(evidence.limite_eventos) + " eventos recientes autorizados del caso vinculado. "
        func list(_ items: [BridgeVivaEvent], describe: ((BridgeVivaEvent) -> String)? = nil) -> String {
            items.prefix(3).enumerated().map { index, event in "Registro " + String(index + 1) + ". " + (describe?(event) ?? text(event)) }.joined(separator: " ")
        }
        func extra(_ count: Int) -> String { count > 3 ? " Hay " + String(count) + " registros en la muestra; leí tres." : "" }
        switch intent {
        case .summary:
            var result = intro + "Hallazgos, pruebas, acciones o resultados registrados: " + String(facts.count) +
                ". Mediciones clasificadas: " + String(measurements.count) + ". Hipótesis: " + String(hypotheses.count) +
                ". Pendientes declarados en texto: " + String(pending.count) + ". "
            if evidence.decisiones == nil { result += "Decisiones humanas no disponibles. " }
            else {
                let confirmed = hypotheses.filter { decision(for: $0, evidence: evidence)?.decision == "confirmada" }.count
                let rejected = hypotheses.filter { decision(for: $0, evidence: evidence)?.decision == "descartada" }.count
                result += "Decisiones humanas visibles: " + String(confirmed) + " confirmadas y " + String(rejected) + " descartadas. "
                if !evidence.decisiones_completas { result += "Muestra de decisiones limitada. " }
            }
            if !observations.isEmpty {
                result += "Hay " + String(observations.count) + " observaciones sin clasificación técnica adicional. Última observación registrada: " + text(observations[0]) + ". "
            }
            return result + "No deduzco causas a partir de un texto libre. Di consultar hechos, mediciones, hipótesis, decisiones o pendientes."
        case .facts:
            return intro + (facts.isEmpty ? "No hay hallazgos o resultados con clasificación técnica suficiente en la muestra. Hay " + String(observations.count) + " observaciones sin clasificación adicional; di leer observaciones." : "Hechos registrados por personas; no constituyen comprobación independiente. " + list(facts) + extra(facts.count))
        case .measurements:
            return intro + (measurements.isEmpty ? "No hay mediciones con clasificación estructurada visible. No convertiré observaciones libres en mediciones." : "Mediciones registradas, sin reinterpretar valores ni unidades. " + list(measurements) + extra(measurements.count))
        case .hypotheses:
            return intro + (hypotheses.isEmpty ? "No hay hipótesis estructuradas en la muestra. No puedo determinar una causa." : "Hipótesis registradas, no conclusiones propias. " + list(hypotheses) { text($0) + ". " + decisionLabel($0, evidence) } + extra(hypotheses.count))
        case .decisions:
            guard evidence.decisiones != nil else { return intro + "No se pudo consultar decisiones humanas. No asumiré que no existen." }
            let decided = hypotheses.filter { decision(for: $0, evidence: evidence) != nil }
            return intro + (decided.isEmpty ? "No hay decisiones humanas verificables en la muestra." : list(decided) { event in
                let reason = decision(for: event, evidence: evidence)?.motivo ?? ""
                return text(event) + ". " + decisionLabel(event, evidence) + " Fundamento: " + speakable(reason)
            } + extra(decided.count)) + (evidence.decisiones_completas ? "" : " La muestra de decisiones es limitada.")
        case .pending:
            return intro + (pending.isEmpty ? "No hay pendientes declarados explícitamente en la muestra. No puedo determinar qué falta verificar." : "Pendientes declarados por personas en texto, sin confirmación de que sigan abiertos. " + list(pending) + extra(pending.count)) + " Revisa con el responsable técnico qué verificaciones siguen pendientes. No recomiendo maniobras ni doy por confirmada una causa."
        }
    }
}
