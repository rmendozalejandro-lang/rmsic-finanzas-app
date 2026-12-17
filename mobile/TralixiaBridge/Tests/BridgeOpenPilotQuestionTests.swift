import XCTest
import Foundation
@testable import TralixiaBridge

final class BridgeOpenPilotQuestionTests: XCTestCase {
    private let c = BridgeOpenPilotQuestion.company
    private let o = BridgeOpenPilotQuestion.order

    func testOpenQuestionsDoNotRequireTechnicalVocabularyAndPreserveOriginal() {
        for phrase in ["Tralixia, ¿qué otra cosa mirarías si nos dio 24 Vdc?",
                       "Oye Tralixia, explícame eso como si recién llegara a la máquina.",
                       "Hey Tralixia, ¿qué piensas de lo que reportó el operador?",
                       "Tralixia, si se para a ratos, ¿por dónde parto?",
                       "Tralixia, ¿qué conclusión sacas de las observaciones?"] {
            XCTAssertEqual(BridgeOpenPilotQuestion.candidate(phrase, enabled: true, dictating: false,
                companyID: c, orderID: o), phrase, phrase)
        }
    }

    func testConsentAndScopeAndInvocationAreMandatory() {
        let phrase = "Tralixia, ¿qué harías?"
        XCTAssertNil(BridgeOpenPilotQuestion.candidate(phrase, enabled: false, dictating: false, companyID: c, orderID: o))
        XCTAssertNil(BridgeOpenPilotQuestion.candidate(phrase, enabled: true, dictating: true, companyID: c, orderID: o))
        XCTAssertNil(BridgeOpenPilotQuestion.candidate(phrase, enabled: true, dictating: false, companyID: UUID(), orderID: o))
        XCTAssertNil(BridgeOpenPilotQuestion.candidate(phrase, enabled: true, dictating: false, companyID: c, orderID: UUID()))
        XCTAssertNil(BridgeOpenPilotQuestion.candidate("Qué harías", enabled: true, dictating: false, companyID: c, orderID: o))
        XCTAssertNil(BridgeOpenPilotQuestion.candidate("Tralixia", enabled: true, dictating: false, companyID: c, orderID: o))
    }

    func testControlsRemainLocalAndDryRunNeverInvokesProvider() {
        for phrase in ["Tralixia, confirmar observación", "Tralixia, iniciar observación",
                       "Oye Tralixia, registra el voltaje", "Tralixia, siguiente", "Tralixia, lee observaciones",
                       "Tralixia, qué observaciones tenemos", "Tralixia, verificar asistente",
                       "Tralixia, selecciona OT 2", "Tralixia, toma una foto", "Tralixia, finalizar conversación"] {
            XCTAssertNil(BridgeOpenPilotQuestion.candidate(phrase, enabled: true, dictating: false,
                companyID: c, orderID: o), phrase)
        }
    }

    func testOpenQuestionKeepsPatientPacing() {
        XCTAssertEqual(BridgeVoicePacing.endpointMilliseconds(text: "Tralixia, qué mediciones tenemos", dictating: false,
            adaptive: true, manual: 1800, openQuestions: true), 3500)
        XCTAssertEqual(BridgeVoicePacing.endpointMilliseconds(text: "Tralixia, verificar asistente", dictating: false,
            adaptive: true, manual: 3500, openQuestions: true), 1800)
        XCTAssertEqual(BridgeVoicePacing.endpointMilliseconds(text: "Tralixia, siguiente", dictating: false,
            adaptive: true, manual: 3500, openQuestions: true), 1200)
    }
}
