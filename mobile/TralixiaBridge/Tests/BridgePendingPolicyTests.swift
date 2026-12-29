import XCTest
import Foundation
@testable import TralixiaBridge

final class BridgePendingPolicyTests: XCTestCase {
    private let id = UUID()
    private let company = UUID()
    private let order = UUID()
    private let technicalCase = UUID()
    private let session = UUID()
    private let user = UUID()

    private var binding: PilotObservationBinding {
        PilotObservationBinding(id: id, empresa_id: company, ot_id: order, caso_id: technicalCase, sesion_id: session, usuario: user)
    }

    private func context(user overrideUser: UUID? = nil, company overrideCompany: UUID? = nil,
                         order overrideOrder: UUID? = nil, technicalCase overrideCase: UUID? = nil,
                         closed: Bool = false) throws -> BridgeCompanyContext {
        let viva: [String: Any] = [
            "caso": ["id": (overrideCase ?? technicalCase).uuidString, "titulo": "Piloto", "estado": "activo"],
            "sesion": closed ? NSNull() as Any : ["id": session.uuidString, "estado": "en_curso", "iniciado_at": "2026-01-01T00:00:00Z"] as Any,
            "eventos": []
        ]
        let raw: [String: Any] = [
            "usuario": (overrideUser ?? user).uuidString,
            "empresas": [["id": (overrideCompany ?? company).uuidString, "nombre": "Piloto", "rol": "tecnico_ot"]],
            "ordenes": [["id": (overrideOrder ?? order).uuidString, "folio": "1"]],
            "viva": viva
        ]
        return try JSONDecoder().decode(BridgeCompanyContext.self, from: JSONSerialization.data(withJSONObject: raw))
    }

    func testQueueFiltersByAuthenticatedUser() {
        XCTAssertTrue(BridgePendingPolicy.belongsToUser(binding, user: user))
        XCTAssertFalse(BridgePendingPolicy.belongsToUser(binding, user: UUID()))
    }

    func testScopeRequiresUserCompanyOrderAndCase() throws {
        XCTAssertTrue(BridgePendingPolicy.matches(binding, context: try context()))
        XCTAssertFalse(BridgePendingPolicy.matches(binding, context: try context(user: UUID())))
        XCTAssertFalse(BridgePendingPolicy.matches(binding, context: try context(company: UUID())))
        XCTAssertFalse(BridgePendingPolicy.matches(binding, context: try context(order: UUID())))
        XCTAssertFalse(BridgePendingPolicy.matches(binding, context: try context(technicalCase: UUID())))
    }

    func testClosedSessionAllowsOriginalUUIDReplayButNeverRebinds() throws {
        XCTAssertTrue(BridgePendingPolicy.matches(binding, context: try context(closed: true)))
        XCTAssertEqual(binding.sesion_id, session)
        XCTAssertEqual(binding.id, id)
    }

    func testOnlyMatchingSuccessfulReceiptAllowsRemoval() throws {
        let good = try JSONSerialization.data(withJSONObject: ["guardado": true, "id": id.uuidString])
        let wrong = try JSONSerialization.data(withJSONObject: ["guardado": true, "id": UUID().uuidString])
        let denied = try JSONSerialization.data(withJSONObject: ["guardado": false, "id": id.uuidString])
        for status in [200, 201] {
            XCTAssertNoThrow(try BridgePendingPolicy.validateReceipt(status: status, data: good, id: id))
            XCTAssertThrowsError(try BridgePendingPolicy.validateReceipt(status: status, data: wrong, id: id))
            XCTAssertThrowsError(try BridgePendingPolicy.validateReceipt(status: status, data: denied, id: id))
            XCTAssertThrowsError(try BridgePendingPolicy.validateReceipt(status: status, data: Data(), id: id))
        }
        for status in [401, 403, 409, 500, 302] {
            XCTAssertThrowsError(try BridgePendingPolicy.validateReceipt(status: status, data: good, id: id))
        }
        XCTAssertThrowsError(try BridgePendingPolicy.validateReceipt(status: 401, data: good, id: id)) {
            XCTAssertEqual($0 as? BridgeClientError, .unauthorized)
        }
        XCTAssertThrowsError(try BridgePendingPolicy.validateReceipt(status: 409, data: good, id: id)) {
            XCTAssertEqual($0 as? BridgePendingError, .conflict)
        }
    }
}
