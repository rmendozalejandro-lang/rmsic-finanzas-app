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

/// A successful dry run is not an assistant answer and has no event ID.
public struct BridgeAssistantValidation: Decodable, Sendable {
    public let usuario: UUID
    public let empresaId: UUID
    public let otId: UUID
    public let casoId: UUID
    public let estado: String
    public let iaInvocada: Bool
    public let eventos: Int
    public let decisiones: Int
    public let relaciones: Int
    public let limite_eventos: Int
}

public enum BridgePilotIntent: String, Encodable, Sendable {
    case summary, facts, measurements, hypotheses, decisions, pending
}

public struct BridgePilotReply: Decodable, Sendable {
    public let usuario: UUID
    public let empresaId: UUID
    public let otId: UUID
    public let casoId: UUID
    public let respuesta: String
    public let iaInvocada: Bool
}

public struct BridgePilotAudioReply: Decodable, Sendable {
    public let usuario: UUID
    public let empresaId: UUID
    public let otId: UUID
    public let casoId: UUID
    public let transcripcion: String
    public let respuesta: String
    public let iaInvocada: Bool
}

/// V79: one previous fictional turn, held only in memory by the caller.
public struct BridgePilotPriorTurn: Encodable, Sendable {
    public let pregunta: String
    public let respuesta: String
    public init?(question: String, answer: String) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, q.utf16.count <= 990, !a.isEmpty, a.utf16.count <= 2000 else { return nil }
        pregunta = q; respuesta = a
    }
}

public enum BridgeClientError: Error, LocalizedError, Equatable {
    case invalidConfiguration
    case emptyToken
    case invalidOrderID
    case emptyQuestion
    case questionTooLong
    case pilotQuestionTooLong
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
        case .pilotQuestionTooLong: return "La consulta ficticia supera los 1.000 caracteres. Reformúlala sin datos reales."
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


    /// Dry run only, on the authenticated pilot context endpoint.
    /// No question text, provider call, or event write is required.
    public func validatePilotContext(orderID: UUID, companyID: UUID, userID: UUID, accessToken: String) async throws -> BridgeAssistantValidation {
        let url = baseURL.appendingPathComponent("api").appendingPathComponent("bridge").appendingPathComponent("context")
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { throw BridgeClientError.invalidConfiguration }
        components.queryItems = [
            URLQueryItem(name: "empresa", value: companyID.uuidString.lowercased()),
            URLQueryItem(name: "ot", value: orderID.uuidString.lowercased()),
            URLQueryItem(name: "validar_asistente", value: "1")
        ]
        guard let target = components.url else { throw BridgeClientError.invalidConfiguration }
        var request = URLRequest(url: target)
        request.httpMethod = "GET"
        request.timeoutInterval = 20
        let data = try await perform(request, token: accessToken)
        guard let result = try? JSONDecoder().decode(BridgeAssistantValidation.self, from: data),
              result.estado == "contexto_validado", !result.iaInvocada,
              result.limite_eventos == 30, (0...30).contains(result.eventos),
              result.decisiones >= 0, result.relaciones >= 0 else { throw BridgeClientError.invalidResponse }
        guard result.usuario == userID, result.empresaId == companyID, result.otId == orderID else {
            throw BridgeClientError.contextMismatch
        }
        return result
    }

    /// Only a fixed intent is sent, never a raw speech transcript.
    public func askPilot(orderID: UUID, companyID: UUID, caseID: UUID, userID: UUID,
                         intent: BridgePilotIntent, accessToken: String) async throws -> BridgePilotReply {
        let body = try JSONEncoder().encode(PilotQuestionBody(
            empresa_id: companyID.uuidString.lowercased(), ot_id: orderID.uuidString.lowercased(),
            caso_id: caseID.uuidString.lowercased(), intencion: intent))
        return try await pilotReply(orderID: orderID, companyID: companyID, caseID: caseID, userID: userID,
                                    body: body, accessToken: accessToken)
    }

    /// Explicitly opted-in, fictional, raw questions only. No free text is sent
    /// on any other company/order/case, even if called outside the view.
    public func askPilotOpen(orderID: UUID, companyID: UUID, caseID: UUID, userID: UUID,
                             question: String, consent: Bool, accessToken: String) async throws -> BridgePilotReply {
        guard consent, BridgeOpenPilotQuestion.matchesScope(companyID: companyID, orderID: orderID),
              caseID == BridgeOpenPilotQuestion.vivaCase else { throw BridgeClientError.forbidden }
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw BridgeClientError.emptyQuestion }
        guard text.utf16.count <= 1000 else { throw BridgeClientError.pilotQuestionTooLong }
        guard BridgeOpenPilotQuestion.candidate(text, enabled: consent, dictating: false,
              companyID: companyID, orderID: orderID) != nil else { throw BridgeClientError.forbidden }
        let body = try JSONEncoder().encode(PilotOpenQuestionBody(
            empresa_id: companyID.uuidString.lowercased(), ot_id: orderID.uuidString.lowercased(),
            caso_id: caseID.uuidString.lowercased(), pregunta: text, consulta_ficticia: true))
        return try await pilotReply(orderID: orderID, companyID: companyID, caseID: caseID, userID: userID,
                                    body: body, accessToken: accessToken)
    }

    /// V84: only the confirmed local transcript, never an audio recording.
    public func askPilotConfirmedText(orderID: UUID, companyID: UUID, caseID: UUID, userID: UUID,
                                      question: String, consent: Bool, accessToken: String,
                                      priorTurn: BridgePilotPriorTurn? = nil, contextConsent: Bool = false) async throws -> BridgePilotReply {
        guard consent, priorTurn == nil || contextConsent,
              BridgeOpenPilotQuestion.matchesScope(companyID: companyID, orderID: orderID),
              caseID == BridgeOpenPilotQuestion.vivaCase else { throw BridgeClientError.forbidden }
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { throw BridgeClientError.emptyQuestion }
        guard text.utf16.count <= 990 else { throw BridgeClientError.pilotQuestionTooLong }
        let directed = BridgeOpenPilotQuestion.invoked(text) ? text : "Tralixia, " + text
        guard BridgePilotVoiceControl.command(text) == nil,
              BridgePilotVoiceControl.command(BridgeOpenPilotQuestion.commandWords(directed).joined(separator: " ")) == nil,
              BridgeOpenPilotQuestion.candidate(directed, enabled: true, dictating: false,
                  companyID: companyID, orderID: orderID) != nil else { throw BridgeClientError.forbidden }
        var fields: [String: Any] = [
            "empresa_id": companyID.uuidString.lowercased(), "ot_id": orderID.uuidString.lowercased(),
            "caso_id": caseID.uuidString.lowercased(), "consulta_ficticia": true,
            "texto_consentido": true, "pregunta": text
        ]
        if let priorTurn {
            let encoded = try JSONEncoder().encode(priorTurn)
            guard let json = String(data: encoded, encoding: .utf8), json.utf16.count <= 12_000 else { throw BridgeClientError.invalidResponse }
            fields["contexto_consentido"] = true
            fields["turno_anterior"] = json
        }
        let body = try JSONSerialization.data(withJSONObject: fields)
        return try await pilotReply(orderID: orderID, companyID: companyID, caseID: caseID, userID: userID,
                                    body: body, accessToken: accessToken)
    }

    /// V74: a single explicitly confirmed in-memory WAV. No continuous or offline upload.
    public func askPilotAudio(orderID: UUID, companyID: UUID, caseID: UUID, userID: UUID,
                              wav: Data, consent: Bool, accessToken: String,
                              priorTurn: BridgePilotPriorTurn? = nil, contextConsent: Bool = false) async throws -> BridgePilotAudioReply {
        guard priorTurn == nil || contextConsent else { throw BridgeClientError.forbidden }
        guard consent, BridgeOpenPilotQuestion.matchesScope(companyID: companyID, orderID: orderID),
              caseID == BridgeOpenPilotQuestion.vivaCase else { throw BridgeClientError.forbidden }
        guard (45...1_920_044).contains(wav.count), wav.prefix(4) == Data("RIFF".utf8) else {
            throw BridgeClientError.invalidResponse
        }
        let boundary = "Bridge-" + UUID().uuidString
        var body = Data()
        var fields = [
            ("empresa_id", companyID.uuidString.lowercased()), ("ot_id", orderID.uuidString.lowercased()),
            ("caso_id", caseID.uuidString.lowercased()), ("consulta_ficticia", "true"), ("audio_consentido", "true")
        ]
        if let priorTurn {
            let encoded = try JSONEncoder().encode(priorTurn)
            guard let json = String(data: encoded, encoding: .utf8), json.utf16.count <= 12_000 else { throw BridgeClientError.invalidResponse }
            fields.append(("contexto_consentido", "true"))
            fields.append(("turno_anterior", json))
        }
        for (name, value) in fields {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"audio\"; filename=\"pregunta.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(wav)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let url = baseURL.appendingPathComponent("api").appendingPathComponent("bridge").appendingPathComponent("asistente")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let data = try await perform(request, token: accessToken)
        guard let reply = try? JSONDecoder().decode(BridgePilotAudioReply.self, from: data),
              reply.iaInvocada, !reply.transcripcion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !reply.respuesta.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BridgeClientError.invalidResponse
        }
        guard reply.usuario == userID, reply.empresaId == companyID,
              reply.otId == orderID, reply.casoId == caseID else { throw BridgeClientError.contextMismatch }
        return reply
    }

    private func pilotReply(orderID: UUID, companyID: UUID, caseID: UUID, userID: UUID,
                            body: Data, accessToken: String) async throws -> BridgePilotReply {
        let url = baseURL.appendingPathComponent("api").appendingPathComponent("bridge").appendingPathComponent("asistente")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let data = try await perform(request, token: accessToken)
        guard let reply = try? JSONDecoder().decode(BridgePilotReply.self, from: data),
              reply.iaInvocada, !reply.respuesta.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw BridgeClientError.invalidResponse
        }
        guard reply.usuario == userID, reply.empresaId == companyID,
              reply.otId == orderID, reply.casoId == caseID else {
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
        let url = baseURL
            .appendingPathComponent("api")
            .appendingPathComponent("ot")
            .appendingPathComponent(orderID.uuidString.lowercased())
            .appendingPathComponent("viva")
            .appendingPathComponent(endpoint)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 45
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        return try await perform(request, token: token)
    }

    private func perform(_ original: URLRequest, token: String) async throws -> Data {
        let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty, !token.contains("\n"), !token.contains("\r") else {
            throw BridgeClientError.emptyToken
        }
        var request = original
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")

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

private struct PilotQuestionBody: Encodable {
    let empresa_id: String
    let ot_id: String
    let caso_id: String
    let intencion: BridgePilotIntent
}

private struct PilotOpenQuestionBody: Encodable {
    let empresa_id: String
    let ot_id: String
    let caso_id: String
    let pregunta: String
    let consulta_ficticia: Bool
}
