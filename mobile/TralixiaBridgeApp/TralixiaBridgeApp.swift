import SwiftUI
import MWDATCore

/// Punto de entrada de la futura aplicación iOS de laboratorio.
/// Añadir este archivo a un target iOS de Xcode con MWDATCore y TralixiaBridge.
@main
struct TralixiaBridgeApp: App {
    init() {
        do {
            try Wearables.configure()
        } catch {
            // El mensaje queda disponible en los registros del dispositivo.
            // Nunca se guardan tokens o datos personales.
            NSLog("Tralixia Bridge: no fue posible configurar Meta DAT: \(error.localizedDescription)")
        }
    }

    var body: some Scene {
        WindowGroup {
            BridgeHomeView()
                .onOpenURL { url in
                    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                          components.queryItems?.contains(where: {
                              $0.name == "metaWearablesAction"
                          }) == true else {
                        return
                    }
                    Task {
                        do {
                            _ = try await Wearables.shared.handleUrl(url)
                        } catch {
                            NSLog("Tralixia Bridge: retorno Meta AI falló: \(error.localizedDescription)")
                        }
                    }
                }
        }
    }
}
