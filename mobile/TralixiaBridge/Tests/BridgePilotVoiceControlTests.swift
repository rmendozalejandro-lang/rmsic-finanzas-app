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

    func testExplicitNaturalConsentRequiresFinalAndConfirmationPhase() {
        for command in ["Sí, autorizo", "Si autorizo", "Sí, envía la consulta", "Sí envía la consulta"] {
            XCTAssertEqual(BridgePilotVoiceControl.decide(command, phase: .confirming, finalized: true), .send)
            XCTAssertEqual(BridgePilotVoiceControl.decide(command, phase: .confirming, finalized: false), .ignore)
            XCTAssertEqual(BridgePilotVoiceControl.decide(command, phase: .waiting, finalized: true), .ignore)
        }
        for command in ["sí", "sí, no autorizo", "no, sí autorizo", "sí autorizo no", "dije sí autorizo"] {
            XCTAssertEqual(BridgePilotVoiceControl.decide(command, phase: .confirming, finalized: true), .ignore)
        }
        XCTAssertEqual(BridgePilotVoiceControl.decide("No autorizo", phase: .confirming, finalized: true), .discard)
        XCTAssertEqual(BridgePilotVoiceControl.decide("Cancelar consulta", phase: .confirming, finalized: true), .discard)
    }

    func testResumeDeadlineIsBoundedAndDoesNotExtendExistingAuthorization() {
        let now = Date(timeIntervalSince1970: 10000)
        XCTAssertEqual(BridgePilotVoiceControl.resumeDeadline(now: now, authorizationExpiry: now.addingTimeInterval(1000), lastActivity: now), now.addingTimeInterval(120))
        XCTAssertEqual(BridgePilotVoiceControl.resumeDeadline(now: now, authorizationExpiry: now.addingTimeInterval(10), lastActivity: now), now.addingTimeInterval(10))
        XCTAssertEqual(BridgePilotVoiceControl.resumeDeadline(now: now, authorizationExpiry: now.addingTimeInterval(1000), lastActivity: now.addingTimeInterval(-1790)), now.addingTimeInterval(10))
        XCTAssertNil(BridgePilotVoiceControl.resumeDeadline(now: now, authorizationExpiry: now, lastActivity: now))
        XCTAssertNil(BridgePilotVoiceControl.resumeDeadline(now: now, authorizationExpiry: now.addingTimeInterval(1000), lastActivity: now.addingTimeInterval(-1800)))
    }

    func testManualStartDoesNotInterruptConfirmationOrProcessing() {
        XCTAssertTrue(BridgePilotVoiceControl.canManuallyStart(pilotVoiceMode: true, phase: .waiting, listening: true, endingControl: false))
        for phase in [BridgePilotVoiceControl.Phase.question, .confirming, .processing] {
            XCTAssertFalse(BridgePilotVoiceControl.canManuallyStart(pilotVoiceMode: true, phase: phase, listening: true, endingControl: false))
        }
        XCTAssertFalse(BridgePilotVoiceControl.canManuallyStart(pilotVoiceMode: false, phase: .waiting, listening: true, endingControl: false))
        XCTAssertFalse(BridgePilotVoiceControl.canManuallyStart(pilotVoiceMode: true, phase: .waiting, listening: false, endingControl: false))
        XCTAssertFalse(BridgePilotVoiceControl.canManuallyStart(pilotVoiceMode: true, phase: .waiting, listening: true, endingControl: true))
    }

    func testManualFallbackIsOnlyAvailableForAnUnexpiredPendingQuestion() {
        XCTAssertTrue(BridgePilotVoiceControl.canManuallyConfirm(pilotVoiceMode: true, phase: .confirming, pending: true, listening: true, endingControl: false, unexpired: true))
        XCTAssertTrue(BridgePilotVoiceControl.canManuallyConfirm(pilotVoiceMode: false, phase: .question, pending: true, listening: false, endingControl: false, unexpired: true))
        for phase in [BridgePilotVoiceControl.Phase.waiting, .question, .processing] {
            XCTAssertFalse(BridgePilotVoiceControl.canManuallyConfirm(pilotVoiceMode: true, phase: phase, pending: true, listening: true, endingControl: false, unexpired: true))
        }
        XCTAssertFalse(BridgePilotVoiceControl.canManuallyConfirm(pilotVoiceMode: true, phase: .confirming, pending: false, listening: true, endingControl: false, unexpired: true))
        XCTAssertFalse(BridgePilotVoiceControl.canManuallyConfirm(pilotVoiceMode: true, phase: .confirming, pending: true, listening: true, endingControl: false, unexpired: false))
        XCTAssertFalse(BridgePilotVoiceControl.canManuallyConfirm(pilotVoiceMode: true, phase: .confirming, pending: true, listening: false, endingControl: false, unexpired: true))
        XCTAssertFalse(BridgePilotVoiceControl.canManuallyConfirm(pilotVoiceMode: true, phase: .confirming, pending: true, listening: true, endingControl: true, unexpired: true))
        XCTAssertEqual(BridgePilotVoiceControl.responseBudgetSeconds, 35)
    }

    func testV85TextPacingIsLocalAndRequiresFinalConsent() {
        XCTAssertEqual(BridgePilotVoiceControl.textEndpointMilliseconds(text: "Nueva consulta", phase: .waiting, manual: 3500), 1200)
        XCTAssertEqual(BridgePilotVoiceControl.textEndpointMilliseconds(text: "Sí, autorizo", phase: .confirming, manual: 3500), 1800)
        XCTAssertEqual(BridgePilotVoiceControl.textEndpointMilliseconds(text: "Enviar consulta", phase: .confirming, manual: 3500), 1800)
        XCTAssertEqual(BridgePilotVoiceControl.textEndpointMilliseconds(text: "Enviar consulta", phase: .waiting, manual: 3500), 3500)
        XCTAssertEqual(BridgePilotVoiceControl.textEndpointMilliseconds(text: "No enviar consulta", phase: .confirming, manual: 3500), 3500)
        XCTAssertEqual(BridgePilotVoiceControl.textEndpointMilliseconds(text: "Sí", phase: .confirming, manual: 3500), 3500)
        XCTAssertEqual(BridgePilotVoiceControl.textEndpointMilliseconds(text: "¿Qué otra medición?", phase: .question, manual: 3500), 2400)
        XCTAssertEqual(BridgePilotVoiceControl.textEndpointMilliseconds(text: "¿Qué otra medición?", phase: .question, manual: 6000), 6000)
        XCTAssertEqual(BridgePilotVoiceControl.decide("Enviar consulta", phase: .confirming, finalized: false), .ignore)
        XCTAssertEqual(BridgePilotVoiceControl.decide("Enviar consulta", phase: .confirming, finalized: true), .send)
    }

    func testV85ConfirmationReadsExactQuestionAndDisclosesPriorContext() {
        let question = "¿Qué otra medición realizarías si los 24 Vdc están correctos?"
        let withContext = BridgePilotVoiceControl.textConfirmationPrompt(question: question, includeContext: true)
        XCTAssertTrue(withContext.contains(question))
        XCTAssertTrue(withContext.contains("intercambio anterior"))
        XCTAssertTrue(withContext.contains("enviar consulta"))
        XCTAssertTrue(withContext.contains("descartar consulta"))
        let withoutContext = BridgePilotVoiceControl.textConfirmationPrompt(question: question, includeContext: false)
        XCTAssertTrue(withoutContext.contains(question))
        XCTAssertFalse(withoutContext.contains("intercambio anterior"))
    }

    func testDiscardAndStopDoNotAuthorizeUpload() {
        XCTAssertEqual(BridgePilotVoiceControl.decide("Descartar consulta.", phase: .confirming, finalized: true), .discard)
        XCTAssertEqual(BridgePilotVoiceControl.decide("Finalizar conversación", phase: .confirming, finalized: true), .stop)
        XCTAssertEqual(BridgePilotVoiceControl.decide("Finalizar conversación", phase: .waiting, finalized: true), .stop)
        XCTAssertEqual(BridgePilotVoiceControl.decide("Descartar consulta", phase: .waiting, finalized: true), .ignore)
        XCTAssertEqual(BridgePilotVoiceControl.decide("Finalizar conversación", phase: .confirming, finalized: false), .ignore)
    }
}
