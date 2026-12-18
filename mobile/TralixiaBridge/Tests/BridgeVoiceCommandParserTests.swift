import XCTest
@testable import TralixiaBridge

final class BridgeVoiceCommandParserTests: XCTestCase {
    private let parser = BridgeVoiceCommandParser()

    func testStopCommands() {
        XCTAssertEqual(parser.parse("Tralixia, detente"), .stopPlayback)
        XCTAssertEqual(parser.parse("Hey Tralixia, silencio"), .stopPlayback)
    }

    func testAssistantQuestion() {
        XCTAssertEqual(parser.parse("Tralixia, consulta sobre temperatura PT100"),
                       .askAssistant(question: "sobre temperatura pt100"))
    }

    func testDraftNotSaved() {
        XCTAssertEqual(parser.parse("Tralixia, registra fuga en conexión neumática"),
                       .draftTechnicalEvent(description: "fuga en conexion neumatica"))
    }

    func testIncompleteCommandDoesNotExecute() {
        XCTAssertEqual(parser.parse("Tralixia, registra"), .unrecognized)
        XCTAssertEqual(parser.parse("Tralixia, consulta"), .unrecognized)
    }

    func testNoAccidentalInvocation() {
        XCTAssertEqual(parser.parse("el técnico dijo Tralixia detente"), .unrecognized)
        XCTAssertEqual(parser.parse("Hay una fuga en la mordaza"), .unrecognized)
    }
}
