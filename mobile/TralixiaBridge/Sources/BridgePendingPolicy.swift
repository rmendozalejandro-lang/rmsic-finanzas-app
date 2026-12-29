import Foundation

// Shared by the native app and the Swift package tests. Only explicitly confirmed
// observations enter the pending store; UUID and original scope are immutable.
struct PilotObservationBinding: Codable, Sendable {
    let id: UUID
    let empresa_id: UUID
    let ot_id: UUID
    let caso_id: UUID
    let sesion_id: UUID
    let usuario: UUID
}

enum BridgePendingError: Error, Equatable {
    case contextMismatch
    case conflict
    case invalidReceipt
}

enum BridgePendingPolicy {
    static func belongsToUser(_ binding: PilotObservationBinding, user: UUID) -> Bool { binding.usuario == user }

    static func matches(_ binding: PilotObservationBinding, context: BridgeCompanyContext) -> Bool {
        context.usuario == binding.usuario &&
        context.empresas.contains { $0.id == binding.empresa_id } &&
        context.ordenes.contains { $0.id == binding.ot_id } &&
        context.viva?.caso?.id == binding.caso_id
    }

    // Only these acknowledgements authorize local removal. A different/closed
    // active session is deliberately not substituted: the original session is
    // sent unchanged and the server handles replay or rejects a new insert.
    static func validateReceipt(status: Int, data: Data, id: UUID) throws {
        switch status {
        case 401: throw BridgeClientError.unauthorized
        case 403: throw BridgeClientError.forbidden
        case 409: throw BridgePendingError.conflict
        case 200, 201: break
        default: throw BridgePendingError.invalidReceipt
        }
        guard let receipt = try? JSONDecoder().decode(Receipt.self, from: data),
              receipt.guardado, receipt.id == id else { throw BridgePendingError.invalidReceipt }
    }

    private struct Receipt: Decodable {
        let guardado: Bool
        let id: UUID
    }
}
