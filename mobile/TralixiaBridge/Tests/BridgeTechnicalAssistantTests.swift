import XCTest
import Foundation
@testable import TralixiaBridge

final class BridgeTechnicalAssistantTests: XCTestCase {
    private func event(_ type: String, _ text: String, certainty: String = "observado",
                       author: String = "persona", validation: String = "no_requiere", id: UUID = UUID()) -> [String: Any] {
        ["id": id.uuidString, "tipo_evento": type, "texto_original": text, "ocurrido_at": "2026-12-01T12:00:00Z",
         "nivel_certeza": certainty, "autor_tipo": author, "estado_validacion": validation]
    }

    private func decision(_ id: UUID, _ status: String, _ time: String, actor: String = "tecnico") -> [String: Any] {
        ["id": UUID().uuidString, "evento_id": id.uuidString, "decision": status,
         "actor_tipo": actor, "motivo": "Fundamento registrado", "decidido_at": time]
    }

    private func evidence(_ events: [[String: Any]], _ decisions: [[String: Any]]? = [], complete: Bool = true) throws -> BridgeTechnicalEvidence {
        let raw: [String: Any] = ["eventos": events, "decisiones": decisions.map { $0 as Any } ?? NSNull(),
                                   "decisiones_completas": complete, "limite_eventos": 30]
        return try JSONDecoder().decode(BridgeTechnicalEvidence.self, from: JSONSerialization.data(withJSONObject: raw))
    }

    func testNaturalQueriesDoNotInterceptMutations() {
        XCTAssertEqual(BridgeTechnicalIntent.parse("Tralixia, ¿qué sabemos hasta ahora de esta falla?"), .summary)
        XCTAssertEqual(BridgeTechnicalIntent.parse("Consultar mediciones, por favor"), .measurements)
        XCTAssertEqual(BridgeTechnicalIntent.parse("¿Cuál es la causa?"), .hypotheses)
        XCTAssertEqual(BridgeTechnicalIntent.parse("Qué verificaciones faltan"), .pending)
        for phrase in ["confirmar observación", "iniciar observación", "descartar observación", "leer observaciones", "siguiente", "seleccionar OT 2", "confirmar hipótesis"] {
            XCTAssertNil(BridgeTechnicalIntent.parse(phrase))
        }
    }

    func testNaturalWorksiteVocabularyWithoutMemorizedCommands() {
        let groups: [(BridgeTechnicalIntent, [String])] = [
            (.measurements, ["Tralixia, ¿cuánto voltaje medimos?", "¿Qué tensión nos dio?", "Dime cuánto dio la corriente",
                             "¿Qué se midió en el motor?", "Oye Tralixia, dime los valores", "¿Qué mediciones verificamos?", "¿Qué mediciones tengo en esta OT?"]),
            (.hypotheses, ["¿Cuál podría ser el origen de la falla?", "¿Se ha confirmado alguna causa?",
                           "Tralixia, ¿qué le pasa al motor?", "¿Por qué se para el equipo?", "¿Qué causa confirmamos?"]),
            (.facts, ["¿Qué hallazgos encontramos hoy?", "Tralixia, cuéntame qué pillamos", "¿Qué encontramos en el equipo?"]),
            (.decisions, ["¿Qué decisiones se han registrado?", "Tralixia, ¿qué descartamos?", "¿Qué acuerdos tomó el técnico?"]),
            (.pending, ["¿Qué nos queda por chequear en el equipo?", "¿Qué pruebas faltan?", "Tralixia, ¿por dónde seguimos?",
                        "¿Qué prueba hacemos ahora?", "Tralixia, ¿qué revisamos primero?"]),
            (.summary, ["¿Cómo va la intervención?", "Tralixia, ¿qué está pasando?", "Cuéntame el estado de la falla"])
        ]
        for (intent, examples) in groups {
            for phrase in examples {
                XCTAssertEqual(BridgeTechnicalIntent.parse(phrase), intent, phrase)
            }
        }
    }

    func testAmbiguityAndIncidentalSpeechDoNotTriggerAI() {
        for phrase in ["El técnico midió 24 voltios", "Por el voltaje se detuvo", "Qué hago ahora",
                       "No me digas el voltaje", "Mañana revisamos la falla", "Qué mediciones y causas tenemos",
                       "Tralixia, registra el voltaje", "Tralixia, confirma la causa", "¿Qué observaciones tenemos?",
                       "¿Qué mediciones tengo que guardar?", "¿Cómo modificar la decisión?", "¿Qué empresas tengo?"] {
            XCTAssertNil(BridgeTechnicalIntent.parse(phrase), phrase)
        }
        XCTAssertTrue(BridgeTechnicalIntent.needsClarification("Qué mediciones y causas tenemos"))
        XCTAssertFalse(BridgeTechnicalIntent.needsClarification("El técnico midió 24 voltios"))
        XCTAssertFalse(BridgeTechnicalIntent.needsClarification("Guardar mediciones"))
        XCTAssertTrue(BridgeTechnicalIntent.isVerification("Oye Tralixia, comprueba el asistente por favor"))
        XCTAssertFalse(BridgeTechnicalIntent.isVerification("¿Qué mediciones tenemos?"))
    }

    func testConditionalTechnicalFollowupsRecognizePendingChecksWithoutWakeWord() {
        for phrase in [
            "Si realizamos las mediciones y el voltaje se encuentra OK los 24 vol que otro parámetro podría revisar",
            "Qué otro parámetro podría revisar si los 24 V están correcto",
            "Tralixia, qué otro parámetro podría revisar",
            "Si medimos 24 VDC, qué otro parámetro deberíamos revisar",
            "Qué otra prueba podría realizar en el motor",
            "Si el motor se detiene, qué otra verificación podría hacer"
        ] {
            XCTAssertEqual(BridgeTechnicalIntent.parse(phrase), .pending, phrase)
        }
        for phrase in [
            "Si el voltaje está correcto, mañana revisamos el motor",
            "Qué otro parámetro podría revisar en la receta",
            "Si el motor se detiene, qué otro parámetro podría revisar para guardar observación",
            "Si el motor funciona, qué otro parámetro podría revisar para modificar la decisión",
            "El técnico dijo que otro parámetro podría revisar",
            "Qué mediciones y causas tenemos"
        ] {
            XCTAssertNil(BridgeTechnicalIntent.parse(phrase), phrase)
        }
    }

    func testFactsAreTypedHumanRecordsNotFreeTextOrAI() throws {
        let rows = [event("hallazgo", "Hallazgo A"), event("resultado", "Resultado B", certainty: "confirmado"),
                    event("observacion", "Se confirma falla C"), event("hallazgo", "Inventado IA", author: "asistente"),
                    event("hallazgo", "No validado", validation: "pendiente"), event("respuesta_ia", "Propuesta D")]
        let answer = BridgeTechnicalAssistant.answer(.facts, evidence: try evidence(rows))
        XCTAssertTrue(answer.contains("Hallazgo A"))
        XCTAssertTrue(answer.contains("Resultado B"))
        XCTAssertFalse(answer.contains("falla C"))
        XCTAssertFalse(answer.contains("Inventado IA"))
        XCTAssertFalse(answer.contains("No validado"))
        XCTAssertFalse(answer.contains("Propuesta D"))
        XCTAssertTrue(answer.contains("no constituyen comprobación independiente"))
    }

    func testMeasurementsPreserveValuesAndUnitsWithoutInference() throws {
        let rows = [event("medicion", "Presión -2,5 bar y 25,4 °C", certainty: "medido"),
                    event("observacion", "Corriente 12 A"), event("medicion", "Falsa 99 A", certainty: "hipotesis")]
        let answer = BridgeTechnicalAssistant.answer(.measurements, evidence: try evidence(rows))
        XCTAssertTrue(answer.contains("Presión -2,5 bar y 25,4 °C"))
        XCTAssertFalse(answer.contains("12 A"))
        XCTAssertFalse(answer.contains("99 A"))
    }

    func testLatestHumanDecisionWinsAndFreeTextCannotConfirm() throws {
        let id = UUID(), other = UUID()
        let rows = [event("hipotesis", "Hipótesis A", certainty: "hipotesis", id: id),
                    event("hipotesis", "Se confirma hipótesis B según operador", certainty: "hipotesis", id: other)]
        let decisions = [decision(id, "confirmada", "2026-12-01T12:00:00Z"), decision(id, "descartada", "2026-12-02T12:00:00Z")]
        let ev = try evidence(rows, decisions)
        let answer = BridgeTechnicalAssistant.answer(.hypotheses, evidence: ev)
        XCTAssertTrue(answer.contains("descartada por técnico"))
        XCTAssertFalse(answer.contains("confirmada por técnico"))
        XCTAssertTrue(answer.contains("Sin decisión humana verificable"))
        XCTAssertTrue(BridgeTechnicalAssistant.answer(.decisions, evidence: ev).contains("Fundamento registrado"))
    }

    func testAmbiguousOrUnavailableDecisionsFailClosed() throws {
        let id = UUID()
        let rows = [event("hipotesis", "Hipótesis A", certainty: "hipotesis", id: id)]
        let tied = [decision(id, "confirmada", "2026-12-01T12:00:00Z"), decision(id, "descartada", "2026-12-01T12:00:00Z")]
        XCTAssertFalse(BridgeTechnicalAssistant.answer(.hypotheses, evidence: try evidence(rows, tied)).contains("confirmada por técnico"))
        let ai = [decision(id, "confirmada", "2026-12-01T12:00:00Z", actor: "asistente")]
        XCTAssertFalse(BridgeTechnicalAssistant.answer(.hypotheses, evidence: try evidence(rows, ai)).contains("confirmada por técnico"))
        let missing = try evidence(rows, nil, complete: false)
        XCTAssertTrue(BridgeTechnicalAssistant.answer(.decisions, evidence: missing).contains("No se pudo consultar"))
        XCTAssertTrue(BridgeTechnicalAssistant.answer(.summary, evidence: missing).contains("Decisiones humanas no disponibles"))
    }

    func testPendingRequiresExplicitDeclarationAndDoesNotInventCurrentState() throws {
        let rows = [event("prueba", "Se revisó el accionamiento"),
                    event("observacion", "Pendiente: revisión documental"),
                    event("hipotesis", "Pendiente: causa posible", certainty: "hipotesis"),
                    event("observacion", "Pendiente: propuesta IA", author: "asistente")]
        let answer = BridgeTechnicalAssistant.answer(.pending, evidence: try evidence(rows))
        XCTAssertTrue(answer.contains("revisión documental"))
        XCTAssertFalse(answer.contains("accionamiento"))
        XCTAssertFalse(answer.contains("causa posible"))
        XCTAssertFalse(answer.contains("propuesta IA"))
        XCTAssertTrue(answer.contains("sin confirmación de que sigan abiertos"))
        XCTAssertTrue(BridgeTechnicalAssistant.answer(.pending, evidence: try evidence([rows[0]])).contains("No puedo determinar"))
    }

    func testEmptyContextAndLongTextDoNotInventEvidence() throws {
        let empty = try evidence([])
        XCTAssertTrue(BridgeTechnicalAssistant.answer(.hypotheses, evidence: empty).contains("No puedo determinar una causa"))
        XCTAssertTrue(BridgeTechnicalAssistant.answer(.summary, evidence: empty).contains("Hallazgos, pruebas, acciones o resultados registrados: 0"))
        let long = event("medicion", String(repeating: "1", count: 430) + " bar", certainty: "medido")
        XCTAssertTrue(BridgeTechnicalAssistant.answer(.measurements, evidence: try evidence([long])).contains("Registro extenso"))
    }
}
