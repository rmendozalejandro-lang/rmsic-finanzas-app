import XCTest
@testable import TralixiaBridge

final class BridgePilotVoiceControlTests: XCTestCase {
    func testOnlyFinalExactConfirmationInConfirmationPhaseCanSend() {
        XCTAssertEqual(BridgePilotVoiceControl.decide("Enviar consulta.", phase: .confirming, finalized: true), .send)
        for phase in [BridgePilotVoiceControl.Phase.waiting, .question, .processing] {
            XCTAssertEqual(BridgePilotVoiceControl.decide("Enviar consulta", phase: phase, finalized: true), .ignore)
        }
        XCTAssertEqual(BridgePilotVoiceControl.decide("Enviar consulta", phase: .confirming, finalized: false), .ignore)
        for text in ["sí", "enviar", "no enviar consulta", "enviar consulta no", "enviar otra consulta",
                     "dije enviar consulta", "enviar consulta de la OT", "Galaxia", "Licia", "", "enviar consulta por favor"] {
            XCTAssertEqual(BridgePilotVoiceControl.decide(text, phase: .confirming, finalized: true), .ignore, text)
        }
    }

    func testReadyPhaseRequiresNewQuestionAndNoWakeWord() {
        XCTAssertEqual(BridgePilotVoiceControl.decide("¡Nueva consulta!", phase: .waiting, finalized: true), .start)
        XCTAssertEqual(BridgePilotVoiceControl.decide("nueva consulta", phase: .waiting, finalized: false), .ignore)
        XCTAssertEqual(BridgePilotVoiceControl.decide("nueva consulta", phase: .confirming, finalized: true), .ignore)
        XCTAssertEqual(BridgePilotVoiceControl.decide("Galaxia, qué medimos", phase: .waiting, finalized: true), .ignore)
    }

    func testDiscardAndStopDoNotAuthorizeUpload() {
        XCTAssertEqual(BridgePilotVoiceControl.decide("Descartar consulta.", phase: .confirming, finalized: true), .discard)
        XCTAssertEqual(BridgePilotVoiceControl.decide("Finalizar conversación", phase: .confirming, finalized: true), .stop)
        XCTAssertEqual(BridgePilotVoiceControl.decide("Finalizar conversación", phase: .waiting, finalized: true), .stop)
        XCTAssertEqual(BridgePilotVoiceControl.decide("Descartar consulta", phase: .waiting, finalized: true), .ignore)
        XCTAssertEqual(BridgePilotVoiceControl.decide("Finalizar conversación", phase: .confirming, finalized: false), .ignore)
    }
}
