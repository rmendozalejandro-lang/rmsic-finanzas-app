import XCTest
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import TralixiaBridge

final class BridgePilotWavTests: XCTestCase {
    func testMonoPCMLayout() throws {
        let wav = try XCTUnwrap(BridgePilotWav.encode(samples: [0, 1, -1, 32767, -32768], sampleRate: 16000))
        XCTAssertEqual(wav.count, 54)
        XCTAssertEqual(String(decoding: wav.prefix(4), as: UTF8.self), "RIFF")
        XCTAssertEqual(Array(wav[4..<8]), [46, 0, 0, 0])
        XCTAssertEqual(String(decoding: wav[8..<12], as: UTF8.self), "WAVE")
        XCTAssertEqual(Array(wav[24..<28]), [128, 62, 0, 0])
        XCTAssertEqual(Array(wav[40..<44]), [10, 0, 0, 0])
        XCTAssertEqual(Array(wav[44...]), [0, 0, 1, 0, 255, 255, 255, 127, 0, 128])
    }

    func testRejectsEmptyUnsupportedAndLongAudio() {
        XCTAssertNil(BridgePilotWav.encode(samples: [], sampleRate: 16000))
        XCTAssertNil(BridgePilotWav.encode(samples: [1], sampleRate: 96000))
        XCTAssertNil(BridgePilotWav.encode(samples: Array(repeating: 0, count: 160001), sampleRate: 8000))
    }

    func testAudioRequiresExplicitConsentAndFixture() async throws {
        let client = try BridgeAssistantClient(baseURL: URL(string: "https://mock.invalid")!)
        let wav = try XCTUnwrap(BridgePilotWav.encode(samples: [1], sampleRate: 16000))
        for (consent, company) in [(false, BridgeOpenPilotQuestion.company), (true, UUID())] {
            do {
                _ = try await client.askPilotAudio(orderID: BridgeOpenPilotQuestion.order, companyID: company,
                    caseID: BridgeOpenPilotQuestion.vivaCase, userID: UUID(), wav: wav, consent: consent, accessToken: "no-network")
                XCTFail("Audio outside explicitly authorized scope should not be sent")
            } catch let err as BridgeClientError {
                XCTAssertEqual(err, .forbidden)
            }
        }
    }
}

private final class PilotAudioMock: URLProtocol, @unchecked Sendable {
    static let user = UUID(uuidString: "00000000-0000-4000-8000-000000000009")!
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        guard let url = request.url, url.host == "mock.invalid", url.path == "/api/bridge/asistente",
              request.httpMethod == "POST",
              let type = request.value(forHTTPHeaderField: "Content-Type"), type.hasPrefix("multipart/form-data; boundary="),
              request.value(forHTTPHeaderField: "Cache-Control") == "no-store" else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL)); return
        }
        if let bytes = request.httpBody {
            let body = String(decoding: bytes, as: UTF8.self)
            XCTAssertTrue(body.contains("name=\"audio_consentido\"\r\n\r\ntrue"))
            XCTAssertTrue(body.contains("name=\"consulta_ficticia\"\r\n\r\ntrue"))
            XCTAssertTrue(body.contains("Content-Type: audio/wav\r\n\r\nRIFF"))
            XCTAssertTrue(body.contains(BridgeOpenPilotQuestion.order.uuidString.lowercased()))
        }
        var data: [String: Any] = [
            "usuario": Self.user.uuidString,
            "empresaId": BridgeOpenPilotQuestion.company.uuidString,
            "otId": BridgeOpenPilotQuestion.order.uuidString,
            "casoId": BridgeOpenPilotQuestion.vivaCase.uuidString,
            "transcripcion": "Tralixia, ¿qué mediciones tenemos?",
            "respuesta": "Se registraron 24 Vdc.", "iaInvocada": true
        ]
        var status = 200
        switch request.value(forHTTPHeaderField: "Authorization") {
        case "Bearer valid": break
        case "Bearer wrong-case": data["casoId"] = BridgeOpenPilotQuestion.order.uuidString
        case "Bearer missing-transcript": data.removeValue(forKey: "transcripcion")
        case "Bearer quota": status = 429; data = ["error": "Límite"]
        default: status = 401; data = ["error": "Sesión vencida"]
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: try! JSONSerialization.data(withJSONObject: data))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
extension BridgePilotWavTests {
    func testMultipartAudioTransportAndScopedResponse() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PilotAudioMock.self]
        let client = try BridgeAssistantClient(baseURL: URL(string: "https://mock.invalid")!, session: URLSession(configuration: config))
        let wav = try XCTUnwrap(BridgePilotWav.encode(samples: [1, -1], sampleRate: 16000))
        func ask(_ token: String) async throws -> BridgePilotAudioReply {
            try await client.askPilotAudio(orderID: BridgeOpenPilotQuestion.order, companyID: BridgeOpenPilotQuestion.company,
               caseID: BridgeOpenPilotQuestion.vivaCase, userID: PilotAudioMock.user, wav: wav, consent: true, accessToken: token)
        }
        let reply = try await ask("valid")
        XCTAssertEqual(reply.transcripcion, "Tralixia, ¿qué mediciones tenemos?")
        XCTAssertEqual(reply.respuesta, "Se registraron 24 Vdc.")
        for (token, expected) in [
            ("wrong-case", BridgeClientError.contextMismatch), ("missing-transcript", .invalidResponse),
            ("quota", .server(status: 429, message: "Límite")), ("expired", .unauthorized)
        ] {
            do { _ = try await ask(token); XCTFail("Should reject the response") }
            catch let error as BridgeClientError { XCTAssertEqual(error, expected) }
        }
    }
}
