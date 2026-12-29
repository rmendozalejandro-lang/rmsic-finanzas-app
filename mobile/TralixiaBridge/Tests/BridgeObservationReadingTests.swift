import XCTest
import Foundation
@testable import TralixiaBridge

final class BridgeObservationReadingTests: XCTestCase {
    private let user = UUID(), company = UUID(), order = UUID(), technicalCase = UUID()

    private func event(_ raw: String, cleaned: String? = nil, type: String = "observacion", id: UUID = UUID()) throws -> BridgeVivaEvent {
        var value: [String: Any] = ["id": id.uuidString, "tipo_evento": type, "texto_original": raw, "ocurrido_at": "2026-01-01T00:00:00Z"]
        if let cleaned { value["texto_depurado"] = cleaned }
        return try JSONDecoder().decode(BridgeVivaEvent.self, from: JSONSerialization.data(withJSONObject: value))
    }

    private func reader(_ events: [BridgeVivaEvent]) -> BridgeObservationReader {
        BridgeObservationReader(user: user, company: company, order: order, technicalCase: technicalCase, events: events)
    }

    func testTerminalControlRemovedWithoutAlterationOfOriginal() {
        let original = "La presión es -2,5 bar. Finalizar observación"
        XCTAssertTrue(BridgeObservationText.endsDictation(original))
        XCTAssertEqual(BridgeObservationText.cleaned(original), "La presión es -2,5 bar.")
        XCTAssertEqual(original, "La presión es -2,5 bar. Finalizar observación")
        XCTAssertEqual(BridgeObservationText.cleaned("Motor estable. Tralixia, finaliza la observación, por favor."), "Motor estable.")
        XCTAssertEqual(BridgeObservationText.cleaned("Motor estable. Finalizar observación. Confirmar observación."), "Motor estable.")
        XCTAssertEqual(BridgeObservationText.cleaned("Finalizar observación"), "")
    }

    func testPreservesTechnicalPhrasesAndPunctuation() {
        for text in ["No finalizar observación", "Se debe finalizar observación", "Esperar antes de finalizar observación",
                     "El comando dice finalizar observación", "Finalizar observación de la pieza antes de medir.",
                     "Se lee «finalizar observación»", "La lectura es -0,25 bar.", "PT-100: 25,5 °C"] {
            XCTAssertEqual(BridgeObservationText.cleaned(text), text)
            XCTAssertFalse(BridgeObservationText.endsDictation(text))
        }
        XCTAssertFalse(BridgeObservationText.endsDictation("Motor estable. Confirmar observación"))
    }

    func testListOnlyReadsOneObservationAndPrefersCleaned() throws {
        let first = try event("Motor estable. Finalizar observación", cleaned: "Motor estable.")
        let second = try event("Válvula inspeccionada. Finalizar observación")
        let other = try event("Sesión iniciada", type: "inicio")
        var reading = reader([first, other, second, first])
        let initial = try XCTUnwrap(reading.read(.list, fresh: [first, other, second]))
        XCTAssertTrue(initial.contains("Observación 1 de 2"))
        XCTAssertTrue(initial.contains("Motor estable."))
        XCTAssertFalse(initial.contains("Válvula"))
        XCTAssertFalse(initial.contains("Finalizar observación"))
        let next = try XCTUnwrap(reading.read(.next, fresh: [first, second]))
        XCTAssertTrue(next.contains("Observación 2 de 2"))
        XCTAssertTrue(next.contains("Válvula inspeccionada"))
        XCTAssertFalse(next.contains("Finalizar observación"))
        XCTAssertEqual(reading.read(.repeatCurrent, fresh: [first, second]), next)
        XCTAssertTrue(try XCTUnwrap(reading.read(.next, fresh: [first, second])).contains("No hay más"))
        XCTAssertTrue(try XCTUnwrap(reading.read(.previous, fresh: [first, second])).contains("Observación 1 de 2"))
    }

    func testLatestAndStableIDsWhenNewObservationsArrive() throws {
        let first = try event("Primera"), second = try event("Segunda"), new = try event("Nueva")
        var reading = reader([first, second])
        XCTAssertTrue(try XCTUnwrap(reading.read(.latest, fresh: [first, second])).contains("Última observación"))
        XCTAssertTrue(try XCTUnwrap(reading.read(.next, fresh: [new, first, second])).contains("Segunda"))
        XCTAssertNil(reading.read(.repeatCurrent, fresh: [new, first]))
    }

    func testScopeAndEmptyList() throws {
        var reading = reader([try event("Inicio", type: "inicio")])
        XCTAssertTrue(reading.matches(user: user, company: company, order: order, technicalCase: technicalCase))
        XCTAssertFalse(reading.matches(user: UUID(), company: company, order: order, technicalCase: technicalCase))
        XCTAssertFalse(reading.matches(user: user, company: UUID(), order: order, technicalCase: technicalCase))
        XCTAssertFalse(reading.matches(user: user, company: company, order: UUID(), technicalCase: technicalCase))
        XCTAssertFalse(reading.matches(user: user, company: company, order: order, technicalCase: UUID()))
        XCTAssertEqual(reading.read(.list, fresh: []), "No hay observaciones recientes disponibles.")
    }

    func testCommands() {
        XCTAssertEqual(BridgeReadingAction.navigation("siguiente observacion"), .next)
        XCTAssertEqual(BridgeReadingAction.navigation("anterior"), .previous)
        XCTAssertEqual(BridgeReadingAction.navigation("repetir"), .repeatCurrent)
        XCTAssertEqual(BridgeReadingAction.navigation("detener lectura"), .stop)
        XCTAssertEqual(BridgeReadingAction.query("cuales son las ultimas observaciones de la ot"), .list)
        XCTAssertEqual(BridgeReadingAction.query("indica la ultima observacion"), .latest)
        XCTAssertNil(BridgeReadingAction.navigation("iniciar otra observacion"))
    }
}
