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

private final class AssistantContractMock: URLProtocol, @unchecked Sendable {
    static let order = UUID(uuidString: "00000000-0000-4000-8000-000000000001")!
    static let company = UUID(uuidString: "00000000-0000-4000-8000-000000000002")!
    static let vivaCase = UUID(uuidString: "00000000-0000-4000-8000-000000000003")!
    static let event = UUID(uuidString: "00000000-0000-4000-8000-000000000004")!

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url,
              url.host == "mock.invalid",
              url.path == "/api/ot/\(Self.order.uuidString.lowercased())/viva/asistente",
              request.httpMethod == "POST",
              request.value(forHTTPHeaderField: "Content-Type") == "application/json"
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let token = request.value(forHTTPHeaderField: "Authorization")
        var status = 200
        var body: [String: String] = [
            "respuesta": "Respuesta ficticia del asistente central.",
            "eventoId": Self.event.uuidString,
            "empresaId": Self.company.uuidString,
            "casoId": Self.vivaCase.uuidString
        ]
        switch token {
        case "Bearer mock-valid": break
        case "Bearer mock-other-company": body["empresaId"] = Self.order.uuidString
        case "Bearer mock-other-case": body["casoId"] = Self.order.uuidString
        case "Bearer mock-invalid-event": body["eventoId"] = "no-verificado"
        case "Bearer mock-forbidden": status = 403; body = ["error": "No autorizado"]
        case "Bearer mock-unavailable": status = 503; body = ["error": "Asistente no habilitado"]
        default: status = 401; body = ["error": "Sesión no válida"]
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: body))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

extension BridgeAssistantClientTests {
    private func simulatedClient() throws -> BridgeAssistantClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AssistantContractMock.self]
        return try BridgeAssistantClient(baseURL: URL(string: "https://mock.invalid")!, session: URLSession(configuration: configuration))
    }

    func testExistingAssistantContractWithAuthorizedScope() async throws {
        let client = try simulatedClient()
        let reply = try await client.askAuthorized(orderID: AssistantContractMock.order, companyID: AssistantContractMock.company, caseID: AssistantContractMock.vivaCase, question: "Consulta ficticia", accessToken: "mock-valid")
        XCTAssertEqual(reply.respuesta, "Respuesta ficticia del asistente central.")
    }

    func testRejectsWrongCompanyCaseOrEvent() async throws {
        let client = try simulatedClient()
        for token in ["mock-other-company", "mock-other-case", "mock-invalid-event"] {
            do {
                _ = try await client.askAuthorized(orderID: AssistantContractMock.order, companyID: AssistantContractMock.company, caseID: AssistantContractMock.vivaCase, question: "Consulta ficticia", accessToken: token)
                XCTFail("Una respuesta de contexto incorrecto no debe reproducirse.")
            } catch let failure as BridgeClientError {
                XCTAssertEqual(failure, .contextMismatch)
            }
        }
    }

    func testServerRejectsUnauthorizedOrUnavailableWithoutFallback() async throws {
        let client = try simulatedClient()
        for (token, expected) in [
            ("mock-expired", BridgeClientError.unauthorized),
            ("mock-forbidden", BridgeClientError.forbidden),
            ("mock-unavailable", BridgeClientError.server(status: 503, message: "Asistente no habilitado"))
        ] {
            do {
                _ = try await client.askAuthorized(orderID: AssistantContractMock.order, companyID: AssistantContractMock.company, caseID: AssistantContractMock.vivaCase, question: "Consulta ficticia", accessToken: token)
                XCTFail("No debe simular una respuesta válida ante error del servidor.")
            } catch let failure as BridgeClientError {
                XCTAssertEqual(failure, expected)
            }
        }
    }
}
