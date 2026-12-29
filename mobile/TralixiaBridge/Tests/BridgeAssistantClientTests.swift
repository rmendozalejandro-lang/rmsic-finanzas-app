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

private final class AssistantValidationMock: URLProtocol, @unchecked Sendable {
    static let user = UUID(uuidString: "00000000-0000-4000-8000-000000000005")!
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, url.host == "mock.invalid", url.path == "/api/bridge/context",
              request.httpMethod == "GET", request.httpBody == nil,
              let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              query.count == 3,
              query.contains(URLQueryItem(name: "empresa", value: AssistantContractMock.company.uuidString.lowercased())),
              query.contains(URLQueryItem(name: "ot", value: AssistantContractMock.order.uuidString.lowercased())),
              query.contains(URLQueryItem(name: "validar_asistente", value: "1"))
        else { client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return }
        var body: [String: Any] = [
            "usuario": Self.user.uuidString, "empresaId": AssistantContractMock.company.uuidString,
            "otId": AssistantContractMock.order.uuidString, "casoId": AssistantContractMock.vivaCase.uuidString,
            "estado": "contexto_validado", "iaInvocada": false,
            "eventos": 18, "decisiones": 0, "relaciones": 0, "limite_eventos": 30
        ]
        var status = 200
        switch request.value(forHTTPHeaderField: "Authorization") {
        case "Bearer validate-ok": break
        case "Bearer validate-company": body["empresaId"] = AssistantContractMock.order.uuidString
        case "Bearer validate-order": body["otId"] = AssistantContractMock.company.uuidString
        case "Bearer validate-user": body["usuario"] = AssistantContractMock.order.uuidString
        case "Bearer validate-ai": body["iaInvocada"] = true
        case "Bearer validate-count": body["eventos"] = 31
        case "Bearer validate-unavailable": status = 503; body = ["error": "Contexto no disponible"]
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
    private func validationClient() throws -> BridgeAssistantClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AssistantValidationMock.self]
        return try BridgeAssistantClient(baseURL: URL(string: "https://mock.invalid")!, session: URLSession(configuration: configuration))
    }

    func testPilotValidationUsesReadOnlyScopedEndpoint() async throws {
        let result = try await validationClient().validatePilotContext(orderID: AssistantContractMock.order, companyID: AssistantContractMock.company, userID: AssistantValidationMock.user, accessToken: "validate-ok")
        XCTAssertEqual(result.eventos, 18)
        XCTAssertFalse(result.iaInvocada)
    }

    func testPilotValidationRejectsChangedScopeAndUnexpectedProviderOrCount() async throws {
        let client = try validationClient()
        for (token, expected) in [
            ("validate-company", BridgeClientError.contextMismatch),
            ("validate-order", BridgeClientError.contextMismatch),
            ("validate-user", BridgeClientError.contextMismatch),
            ("validate-ai", BridgeClientError.invalidResponse),
            ("validate-count", BridgeClientError.invalidResponse),
            ("validate-unavailable", BridgeClientError.server(status: 503, message: "Contexto no disponible")),
            ("validate-expired", BridgeClientError.unauthorized)
        ] {
            do {
                _ = try await client.validatePilotContext(orderID: AssistantContractMock.order, companyID: AssistantContractMock.company, userID: AssistantValidationMock.user, accessToken: token)
                XCTFail("No se puede anunciar validación ante un alcance distinto o fallo.")
            } catch let failure as BridgeClientError {
                XCTAssertEqual(failure, expected)
            }
        }
    }
}

private final class PilotReplyMock: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, url.host == "mock.invalid", url.path == "/api/bridge/asistente",
              request.httpMethod == "POST", request.value(forHTTPHeaderField: "Content-Type") == "application/json" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return
        }
        var values: [String: Any] = [
            "usuario": AssistantValidationMock.user.uuidString,
            "empresaId": AssistantContractMock.company.uuidString,
            "otId": AssistantContractMock.order.uuidString,
            "casoId": AssistantContractMock.vivaCase.uuidString,
            "respuesta": "Respuesta de prueba", "iaInvocada": true
        ]
        var status = 200
        switch request.value(forHTTPHeaderField: "Authorization") {
        case "Bearer valid": break
        case "Bearer wrong-user": values["usuario"] = AssistantContractMock.order.uuidString
        case "Bearer wrong-company": values["empresaId"] = AssistantContractMock.order.uuidString
        case "Bearer wrong-case": values["casoId"] = AssistantContractMock.order.uuidString
        case "Bearer wrong-order": values["otId"] = AssistantContractMock.company.uuidString
        case "Bearer dry-run": values["iaInvocada"] = false
        case "Bearer quota": status = 429; values = ["error": "Límite"]
        case "Bearer forbidden": status = 403; values = ["error": "No autorizado"]
        case "Bearer unavailable": status = 503; values = ["error": "No disponible"]
        default: status = 401; values = ["error": "Sesión vencida"]
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: values))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

extension BridgeAssistantClientTests {
    func testPilotAIReplyChecksAllScopeAndFailures() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PilotReplyMock.self]
        let client = try BridgeAssistantClient(baseURL: URL(string: "https://mock.invalid")!, session: URLSession(configuration: configuration))
        func ask(_ token: String) async throws -> BridgePilotReply {
            try await client.askPilot(orderID: AssistantContractMock.order, companyID: AssistantContractMock.company,
                caseID: AssistantContractMock.vivaCase, userID: AssistantValidationMock.user, intent: .measurements,
                accessToken: token)
        }
        let result = try await ask("valid")
        XCTAssertEqual(result.respuesta, "Respuesta de prueba")
        for (token, expected) in [
            ("wrong-user", BridgeClientError.contextMismatch), ("wrong-company", .contextMismatch),
            ("wrong-case", .contextMismatch), ("wrong-order", .contextMismatch),
            ("dry-run", .invalidResponse), ("quota", .server(status: 429, message: "Límite")),
            ("forbidden", .forbidden), ("unavailable", .server(status: 503, message: "No disponible")),
            ("expired", .unauthorized)
        ] {
            do { _ = try await ask(token); XCTFail("Debe rechazar la respuesta") }
            catch let error as BridgeClientError { XCTAssertEqual(error, expected) }
        }
    }
}

private final class OpenPilotReplyMock: URLProtocol, @unchecked Sendable {
    static let question = "Tralixia, ¿qué otra cosa mirarías si nos dio 24 Vdc?"
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, url.host == "mock.invalid", url.path == "/api/bridge/asistente",
              request.httpMethod == "POST", ["Bearer open-ok", "Bearer text-ok"].contains(request.value(forHTTPHeaderField: "Authorization") ?? ""),
              request.value(forHTTPHeaderField: "Content-Type") == "application/json" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return
        }
        // URLProtocol may omit body on some platforms. Inspect it when present.
        if let data = request.httpBody {
            let body = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer text-ok" {
                XCTAssertEqual(body["pregunta"] as? String, "¿Deberíamos realizar otro tipo de medición?")
                XCTAssertEqual(body["texto_consentido"] as? Bool, true)
                XCTAssertNil(body["audio"])
                XCTAssertNil(body["turno_anterior"])
            } else {
                XCTAssertEqual(body["pregunta"] as? String, Self.question)
            }
            XCTAssertEqual(body["consulta_ficticia"] as? Bool, true)
            XCTAssertNil(body["intencion"])
        }
        let body: [String: Any] = [
            "usuario": AssistantValidationMock.user.uuidString,
            "empresaId": BridgeOpenPilotQuestion.company.uuidString,
            "otId": BridgeOpenPilotQuestion.order.uuidString,
            "casoId": BridgeOpenPilotQuestion.vivaCase.uuidString,
            "respuesta": "Respuesta de ejercicio", "iaInvocada": true
        ]
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: body))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

extension BridgeAssistantClientTests {
    func testOpenPilotTransportChecksConsentScopeAndInvocation() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OpenPilotReplyMock.self]
        let client = try BridgeAssistantClient(baseURL: URL(string: "https://mock.invalid")!, session: URLSession(configuration: config))
        let company = BridgeOpenPilotQuestion.company, order = BridgeOpenPilotQuestion.order, viva = BridgeOpenPilotQuestion.vivaCase
        let user = AssistantValidationMock.user, q = OpenPilotReplyMock.question
        let answer = try await client.askPilotOpen(orderID: order, companyID: company, caseID: viva, userID: user,
            question: q, consent: true, accessToken: "open-ok")
        XCTAssertEqual(answer.respuesta, "Respuesta de ejercicio")
        for (c, o, v, question, consent) in [
            (company, order, viva, q, false), (UUID(), order, viva, q, true),
            (company, UUID(), viva, q, true), (company, order, UUID(), q, true),
            (company, order, viva, "Qué harías", true), (company, order, viva, "Tralixia, guardar observación", true)
        ] {
            do {
                _ = try await client.askPilotOpen(orderID: o, companyID: c, caseID: v, userID: user,
                    question: question, consent: consent, accessToken: "must-not-send")
                XCTFail("No debe realizar una solicitud")
            } catch let error as BridgeClientError { XCTAssertEqual(error, .forbidden) }
        }
    }
}

extension BridgeAssistantClientTests {
    func testV79PriorTurnBoundsAndExplicitConsent() async throws {
        XCTAssertNil(BridgePilotPriorTurn(question: "", answer: "Respuesta"))
        XCTAssertNil(BridgePilotPriorTurn(question: String(repeating: "a", count: 991), answer: "Respuesta"))
        XCTAssertNil(BridgePilotPriorTurn(question: "Pregunta", answer: String(repeating: "a", count: 2001)))
        let prior = try XCTUnwrap(BridgePilotPriorTurn(question: " ¿Qué medimos? ", answer: " 24 Vdc "))
        XCTAssertEqual(prior.pregunta, "¿Qué medimos?")
        XCTAssertEqual(prior.respuesta, "24 Vdc")
        let client = try BridgeAssistantClient(baseURL: URL(string: "https://mock.invalid")!)
        do {
            _ = try await client.askPilotAudio(orderID: BridgeOpenPilotQuestion.order, companyID: BridgeOpenPilotQuestion.company,
                caseID: BridgeOpenPilotQuestion.vivaCase, userID: AssistantValidationMock.user,
                wav: Data("RIFF".utf8) + Data(repeating: 0, count: 44), consent: true, accessToken: "mock", priorTurn: prior, contextConsent: false)
            XCTFail("No debe enviar contexto previo sin autorización.")
        } catch let error as BridgeClientError {
            XCTAssertEqual(error, .forbidden)
        }
    }
}

extension BridgeAssistantClientTests {
    func testV84ConfirmedNaturalTextAndExplicitConsent() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [OpenPilotReplyMock.self]
        let client = try BridgeAssistantClient(baseURL: URL(string: "https://mock.invalid")!, session: URLSession(configuration: config))
        let company = BridgeOpenPilotQuestion.company, order = BridgeOpenPilotQuestion.order, viva = BridgeOpenPilotQuestion.vivaCase
        let user = AssistantValidationMock.user, q = "¿Deberíamos realizar otro tipo de medición?"
        let answer = try await client.askPilotConfirmedText(orderID: order, companyID: company, caseID: viva, userID: user,
            question: q, consent: true, accessToken: "text-ok")
        XCTAssertEqual(answer.respuesta, "Respuesta de ejercicio")
        let prior = BridgePilotPriorTurn(question: "¿Qué medimos?", answer: "24 Vdc")
        for (c, o, v, question, consent, context) in [
            (company, order, viva, q, false, false), (UUID(), order, viva, q, true, false),
            (company, UUID(), viva, q, true, false), (company, order, UUID(), q, true, false),
            (company, order, viva, "Enviar consulta", true, false),
            (company, order, viva, "Tralixia, guardar observación", true, false),
            (company, order, viva, q, true, true)
        ] {
            do {
                _ = try await client.askPilotConfirmedText(orderID: o, companyID: c, caseID: v, userID: user,
                    question: question, consent: consent, accessToken: "must-not-send", priorTurn: context ? prior : nil, contextConsent: false)
                XCTFail("No debe realizar una solicitud")
            } catch let error as BridgeClientError { XCTAssertEqual(error, .forbidden) }
        }
    }
}
