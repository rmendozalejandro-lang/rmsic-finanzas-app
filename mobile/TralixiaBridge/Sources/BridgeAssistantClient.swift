import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Cliente de red limitado a consultar el asistente y obtener audio.
/// No envía eventos técnicos ni acciones a la maquinaria.
public struct BridgeAssistantReply: Decodable, Sendable {
    public let respuesta: String
    public let eventoId: String
    public let empresaId: String
    public let casoId: String
}

public enum BridgeClientError: Error, LocalizedError, Equatable {
    case invalidConfiguration
    case emptyToken
    case invalidOrderID
    case emptyQuestion
    case questionTooLong
    case emptySpeech
    case speechTooLong
    case unauthorized
    case forbidden
    case server(status: Int, message: String)
    case invalidResponse
    case contextMismatch

    public var errorDescription: String? {
        switch self {
        case .invalidConfiguration: return "La dirección del servidor no es válida o no utiliza HTTPS."
        case .emptyToken: return "Inicia sesión antes de usar OT Viva."
        case .invalidOrderID: return "Selecciona una OT válida."
        case .emptyQuestion: return "Dicta una consulta antes de enviarla."
        case .questionTooLong: return "La consulta supera los 4.000 caracteres."
        case .emptySpeech: return "No hay texto para reproducir."
        case .speechTooLong: return "La respuesta hablada supera los 3.500 caracteres."
        case .unauthorized: return "La sesión no es válida. Vuelve a iniciar sesión."
        case .forbidden: return "No tienes permiso para utilizar esta función."
        case .server(_, let message): return message
        case .invalidResponse: return "Tralixia devolvió una respuesta inesperada."
        case .contextMismatch: return "La respuesta no corresponde a la empresa y caso autorizados."
        }
    }
}

public struct BridgeAssistantClient {
    private let baseURL: URL
    private let session: URLSession

    /// Inyectar URLSession permite usar un mock de red en pruebas sin Supabase.
    /// Este cliente no contiene claves privilegiadas ni tokens persistentes.
    public init(baseURL: URL, session: URLSession = .shared) throws {
        guard baseURL.scheme == "https", baseURL.host != nil,
              baseURL.user == nil, baseURL.password == nil,
              baseURL.query == nil, baseURL.fragment == nil
        else { throw BridgeClientError.invalidConfiguration }
        self.baseURL = baseURL
        self.session = session
    }

    public func ask(orderID: UUID, question: String, accessToken: String) async throws -> BridgeAssistantReply {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { throw BridgeClientError.emptyQuestion }
        guard question.count <= 4000 else { throw BridgeClientError.questionTooLong }
        let payload = try JSONEncoder().encode(QuestionBody(pregunta: question))
        let data = try await post(orderID: orderID, endpoint: "asistente", body: payload, token: accessToken)
        guard let reply = try? JSONDecoder().decode(BridgeAssistantReply.self, from: data),
              !reply.respuesta.isEmpty else { throw BridgeClientError.invalidResponse }
        return reply
    }


    /// Consume the existing OT Viva contract. Scope must come from a freshly
    /// authorized server context, not from unverified voice recognition.
    /// The server must independently authorize the OT before generating a reply;
    /// this additional validation prevents speaking a mismatched response.
    public func askAuthorized(orderID: UUID, companyID: UUID, caseID: UUID, question: String, accessToken: String) async throws -> BridgeAssistantReply {
        let reply = try await ask(orderID: orderID, question: question, accessToken: accessToken)
        guard UUID(uuidString: reply.empresaId) == companyID,
              UUID(uuidString: reply.casoId) == caseID,
              UUID(uuidString: reply.eventoId) != nil else {
            throw BridgeClientError.contextMismatch
        }
        return reply
    }

    /// Devuelve los bytes MP3; la aplicación iOS gestionará AVAudioSession,
    /// interrupciones de llamadas y la salida Bluetooth de los lentes.
    public func speech(orderID: UUID, text: String, accessToken: String) async throws -> Data {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw BridgeClientError.emptySpeech }
        guard text.count <= 3500 else { throw BridgeClientError.speechTooLong }
        let payload = try JSONEncoder().encode(SpeechBody(texto: text))
        let data = try await post(orderID: orderID, endpoint: "voz-respuesta", body: payload, token: accessToken)
        guard !data.isEmpty else { throw BridgeClientError.invalidResponse }
        return data
    }

    private func post(orderID: UUID, endpoint: String, body: Data, token: String) async throws -> Data {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, !token.contains("\n"), !token.contains("\r") else {
            throw BridgeClientError.emptyToken
        }
        let url = baseURL
            .appendingPathComponent("api")
            .appendingPathComponent("ot")
            .appendingPathComponent(orderID.uuidString.lowercased())
            .appendingPathComponent("viva")
            .appendingPathComponent(endpoint)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        request.httpBody = body

        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BridgeClientError.invalidResponse }
        if http.statusCode == 401 { throw BridgeClientError.unauthorized }
        if http.statusCode == 403 { throw BridgeClientError.forbidden }
        guard (200..<300).contains(http.statusCode) else {
            let message = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error
                ?? "El servidor devolvió un error."
            throw BridgeClientError.server(status: http.statusCode, message: message)
        }
        return data
    }
}

private struct QuestionBody: Encodable { let pregunta: String }
private struct SpeechBody: Encodable { let texto: String }
private struct ErrorBody: Decodable { let error: String }
