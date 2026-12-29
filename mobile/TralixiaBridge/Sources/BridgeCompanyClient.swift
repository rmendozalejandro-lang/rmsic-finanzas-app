import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public struct BridgeCompany: Codable, Sendable, Identifiable {
    public let id: UUID
    public let nombre: String
    public let rol: String
}

public struct BridgeOrder: Codable, Sendable, Identifiable {
    public let id: UUID
    public let folio: String
    public let titulo: String?
    public let estado: String?
    enum CodingKeys: String, CodingKey { case id, folio, titulo, estado }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        if let number = try? c.decode(Int.self, forKey: .folio) {
            folio = String(number)
        } else {
            folio = try c.decode(String.self, forKey: .folio)
        }
        titulo = try c.decodeIfPresent(String.self, forKey: .titulo)
        estado = try c.decodeIfPresent(String.self, forKey: .estado)
    }
}

public struct BridgeVivaCase: Decodable, Sendable { public let id: UUID; public let titulo: String; public let estado: String }
public struct BridgeVivaSession: Decodable, Sendable { public let id: UUID; public let estado: String; public let iniciado_at: String }
public struct BridgeVivaEvent: Decodable, Sendable { public let id: UUID; public let tipo_evento: String; public let texto_original: String; public let texto_depurado: String?; public let ocurrido_at: String; public let nivel_certeza: String?; public let autor_tipo: String?; public let estado_validacion: String? }
public struct BridgeVivaContext: Decodable, Sendable { public let caso: BridgeVivaCase?; public let sesion: BridgeVivaSession?; public let eventos: [BridgeVivaEvent]; public let asistencia: BridgeTechnicalEvidence? }

public struct BridgeCompanyContext: Decodable, Sendable {
    public let usuario: UUID
    public let empresas: [BridgeCompany]
    public let ordenes: [BridgeOrder]
    public let viva: BridgeVivaContext?
}

public struct BridgeCompanyClient: Sendable {
    private let baseURL: URL
    private let session: URLSession

    public init(baseURL: URL, session: URLSession = URLSession(configuration: .ephemeral)) throws {
        guard baseURL.scheme == "https", baseURL.host != nil,
              baseURL.user == nil, baseURL.password == nil,
              baseURL.query == nil, baseURL.fragment == nil else {
            throw BridgeClientError.invalidConfiguration
        }
        self.baseURL = baseURL
        self.session = session
    }

    public func context(accessToken: String, companyID: UUID? = nil, orderID: UUID? = nil, technical: Bool = false) async throws -> BridgeCompanyContext {
        guard !accessToken.isEmpty, !accessToken.contains("\n"), !accessToken.contains("\r") else {
            throw BridgeClientError.emptyToken
        }
        let endpoint = baseURL.appendingPathComponent("api/bridge/context")
        guard var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false) else {
            throw BridgeClientError.invalidConfiguration
        }
        if let companyID {
            components.queryItems = [URLQueryItem(name: "empresa", value: companyID.uuidString.lowercased())]
        }
        if let orderID {
            guard companyID != nil else { throw BridgeClientError.invalidOrderID }
            components.queryItems = (components.queryItems ?? []) + [URLQueryItem(name: "ot", value: orderID.uuidString.lowercased())]
        }
        if technical {
            guard companyID != nil, orderID != nil else { throw BridgeClientError.invalidOrderID }
            components.queryItems = (components.queryItems ?? []) + [URLQueryItem(name: "asistencia", value: "1")]
        }
        guard let url = components.url else { throw BridgeClientError.invalidConfiguration }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "GET"
        request.setValue("Bearer " + accessToken, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw BridgeClientError.invalidResponse }
        switch http.statusCode {
        case 200:
            let result = try JSONDecoder().decode(BridgeCompanyContext.self, from: data)
            if let companyID, !result.empresas.contains(where: { $0.id == companyID }) {
                throw BridgeClientError.forbidden
            }
            if let orderID, !result.ordenes.contains(where: { $0.id == orderID }) || result.viva == nil { throw BridgeClientError.forbidden }
            return result
        case 401: throw BridgeClientError.unauthorized
        case 403: throw BridgeClientError.forbidden
        case 404: throw BridgeClientError.server(status: 404, message: "El piloto empresarial no está habilitado.")
        default: throw BridgeClientError.server(status: http.statusCode, message: "No se pudo consultar el entorno de pruebas.")
        }
    }
}
