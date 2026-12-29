import XCTest
import Foundation
@testable import TralixiaBridge

final class BridgeVoicePacingTests: XCTestCase {
    private func delay(_ phrase: String, dictating: Bool = false, adaptive: Bool = true, manual: Int = 3500) -> Int {
        BridgeVoicePacing.endpointMilliseconds(text: phrase, dictating: dictating, adaptive: adaptive, manual: manual)
    }

    func testFastOnlyForCompleteReadOnlyCommands() {
        for phrase in ["Siguiente", "Tralixia, anterior, por favor", "REPETIR", "detener lectura", "Última observación", "leer observaciones"] {
            XCTAssertEqual(delay(phrase), 1200, phrase)
        }
        XCTAssertEqual(delay("¿En qué OT estoy?"), 1800)
        XCTAssertEqual(delay("cuáles son las últimas observaciones de la OT"), 1800)
    }

    func testFlexibleQuestionsKeepPatientPause() {
        XCTAssertEqual(delay("Tralixia, qué mediciones tenemos"), 1800)
        XCTAssertEqual(delay("Tralixia, qué voltaje medimos"), 3500)
        XCTAssertEqual(delay("Tralixia, qué voltaje medimos", manual: 6000), 6000)
        XCTAssertEqual(delay("Tralixia, qué voltaje medimos", dictating: true, manual: 1800), 3500)
    }

    func testMutationsAndIncompletePhrasesRetainBasePause() {
        for phrase in ["confirmar observación", "guardar observación", "descartar observación", "seleccionar OT 2", "Tralixia toma una foto", "iniciar observación", "siguiente observación que se debe registrar"] {
            XCTAssertEqual(delay(phrase), 3500, phrase)
        }
        XCTAssertEqual(delay("siguiente observación que se debe registrar", manual: 6000), 6000)
        XCTAssertEqual(delay("siguiente observación que se debe registrar", manual: 1800), 1800)
        XCTAssertEqual(delay("siguiente observación", adaptive: false, manual: 6000), 6000)
        XCTAssertEqual(delay("confirmar observación", adaptive: false, manual: 1800), 1800)
        XCTAssertEqual(delay("siguien"), 3500)
        XCTAssertEqual(delay("Tralixia"), 3500)
    }

    func testDictationAlwaysPatientIncludingControlWords() {
        for phrase in ["siguiente", "motor se detuvo", "finalizar observación", "confirmar observación"] {
            XCTAssertEqual(delay(phrase, dictating: true, manual: 1800), 3500)
            XCTAssertEqual(delay(phrase, dictating: true, adaptive: false, manual: 1800), 3500)
            XCTAssertEqual(delay(phrase, dictating: true, manual: 6000), 6000)
        }
        XCTAssertEqual(delay("texto", manual: 0), 1800)
        XCTAssertEqual(delay("texto", manual: 99999), 6000)
    }

    func testSingleReadResponseMustAuthorizeUserCompanyOrderAndCase() throws {
        let user = UUID(), company = UUID(), order = UUID(), technicalCase = UUID()
        func response(hasCase: Bool) throws -> BridgeCompanyContext {
            let viva: [String: Any] = ["caso": hasCase ? ["id": technicalCase.uuidString, "titulo": "Piloto", "estado": "activo"] as Any : NSNull(),
                                       "sesion": NSNull(), "eventos": []]
            let data: [String: Any] = ["usuario": user.uuidString,
                                       "empresas": [["id": company.uuidString, "nombre": "Piloto", "rol": "tecnico_ot"]],
                                       "ordenes": [["id": order.uuidString, "folio": "2"]], "viva": viva]
            return try JSONDecoder().decode(BridgeCompanyContext.self, from: JSONSerialization.data(withJSONObject: data))
        }
        let ok = try response(hasCase: true)
        XCTAssertTrue(BridgeObservationReader.permits(context: ok, user: user, company: company, order: order))
        XCTAssertFalse(BridgeObservationReader.permits(context: ok, user: UUID(), company: company, order: order))
        XCTAssertFalse(BridgeObservationReader.permits(context: ok, user: user, company: UUID(), order: order))
        XCTAssertFalse(BridgeObservationReader.permits(context: ok, user: user, company: company, order: UUID()))
        XCTAssertFalse(BridgeObservationReader.permits(context: try response(hasCase: false), user: user, company: company, order: order))
    }

    func testClockMetricsMeasureSeparatePhases() {
        let base = ContinuousClock.now
        var trace = BridgeVoiceLatencyTrace(listeningAt: base)
        trace.textChanged(at: base.advanced(by: .milliseconds(700)))
        trace.textChanged(at: base.advanced(by: .milliseconds(900)))
        trace.endpointAt = base.advanced(by: .milliseconds(2100))
        trace.processingAt = base.advanced(by: .milliseconds(2110))
        trace.processedAt = base.advanced(by: .milliseconds(2710))
        trace.requestedAt = base.advanced(by: .milliseconds(2720))
        trace.startedAt = base.advanced(by: .milliseconds(2820))
        let measure = trace.snapshot
        XCTAssertEqual(measure.firstTextMs, 700)
        XCTAssertEqual(measure.endpointMs, 1200)
        XCTAssertEqual(measure.processingMs, 600)
        XCTAssertEqual(measure.synthesisMs, 100)
        XCTAssertEqual(measure.responseMs, 1920)
    }

    func testV85MeasuresConfirmationAndTransitionSeparately() {
        let base = ContinuousClock.now
        var trace = BridgeVoiceLatencyTrace(listeningAt: base)
        trace.textChanged(at: base.advanced(by: .milliseconds(1000)))
        trace.endpointAt = base.advanced(by: .milliseconds(3400))
        trace.confirmationStartedAt = trace.endpointAt
        trace.processingAt = base.advanced(by: .milliseconds(9400))
        trace.processedAt = base.advanced(by: .milliseconds(12400))
        trace.requestedAt = base.advanced(by: .milliseconds(12400))
        trace.startedAt = base.advanced(by: .milliseconds(12420))
        XCTAssertEqual(trace.snapshot.endpointMs, 2400)
        XCTAssertEqual(trace.snapshot.confirmationMs, 6000)
        XCTAssertEqual(trace.snapshot.processingMs, 3000)
        XCTAssertEqual(trace.snapshot.synthesisMs, 20)
        XCTAssertEqual(trace.snapshot.responseMs, 11420)
        trace.confirmationStartedAt = nil
        XCTAssertNil(trace.snapshot.confirmationMs)
    }

    func testUnavailableOrOutOfOrderTimesDoNotInventMeasurements() {
        let base = ContinuousClock.now
        var trace = BridgeVoiceLatencyTrace(listeningAt: base)
        XCTAssertNil(trace.snapshot.firstTextMs)
        XCTAssertNil(trace.snapshot.responseMs)
        trace.textChanged(at: base.advanced(by: .milliseconds(100)))
        trace.endpointAt = base
        XCTAssertNil(trace.snapshot.endpointMs)
        XCTAssertNil(trace.snapshot.processingMs)
        XCTAssertNil(trace.snapshot.synthesisMs)
    }
}
