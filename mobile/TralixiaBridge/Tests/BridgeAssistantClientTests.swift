import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import TralixiaBridge

final class BridgeAssistantClientTests: XCTestCase {
    func testRejectsEmptyQuestionBeforeRequest() async throws {
        let client = try BridgeAssistantClient(baseURL: URL(string: "https://app.tralixia.cl")!)
        let id = UUID()
        do {
            _ = try await client.ask(orderID: id, question: " ", accessToken: "test-token")
            XCTFail("La consulta vacía no debe ejecutarse.")
        } catch let error as BridgeClientError {
            XCTAssertEqual(error, .emptyQuestion)
        }
    }

    func testRejectsInvalidConfiguration() {
        XCTAssertThrowsError(try BridgeAssistantClient(baseURL: URL(string: "http://app.tralixia.cl")!))
    }

    func testRejectsEmptySpeechBeforeRequest() async throws {
        let client = try BridgeAssistantClient(baseURL: URL(string: "https://app.tralixia.cl")!)
        do {
            _ = try await client.speech(orderID: UUID(), text: " ", accessToken: "test-token")
            XCTFail("No debería solicitar audio sin texto.")
        } catch let error as BridgeClientError {
            XCTAssertEqual(error, .emptySpeech)
        }
    }

    func testRejectsOverlongQuestionBeforeRequest() async throws {
        let client = try BridgeAssistantClient(baseURL: URL(string: "https://app.tralixia.cl")!)
        do {
            _ = try await client.ask(orderID: UUID(), question: String(repeating: "a", count: 4001), accessToken: "test-token")
            XCTFail("No debería enviar preguntas fuera de límite.")
        } catch let error as BridgeClientError {
            XCTAssertEqual(error, .questionTooLong)
        }
    }
}
