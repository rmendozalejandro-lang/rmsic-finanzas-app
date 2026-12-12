import SwiftUI
import AVFoundation
import MWDATCore

/// Pantalla inicial de laboratorio: registro de la app y prueba de audio local.
/// No consulta OT reales ni inicia capturas sin autorización.
struct BridgeHomeView: View {
    @State private var registrationStatus = "Pendiente de comprobar"
    @State private var detail = "Registra esta aplicación con Meta AI cuando esté instalada en el iPhone."
    @State private var registering = false
    @State private var speech = AVSpeechSynthesizer()
    @State private var observingRegistration = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Conexión Meta Wearables") {
                    LabeledContent("Estado", value: registrationStatus)
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button(registering ? "Abriendo Meta AI..." : "Conectar aplicación con Meta AI") {
                        Task { await register() }
                    }
                    .disabled(registering)
                }
                Section("Comprobación de audio") {
                    Text("Esta prueba usa la voz local del iPhone; no consulta OT Viva ni activa el micrófono de los lentes.")
                        .font(.footnote)
                    Button("Reproducir mensaje de prueba") {
                        speech.stopSpeaking(at: .immediate)
                        let utterance = AVSpeechUtterance(string: "Tralixia Bridge. Comprobación de audio en el iPhone.")
                        utterance.voice = AVSpeechSynthesisVoice(language: "es-CL")
                        speech.speak(utterance)
                    }
                    Button("Detener mensaje") {
                        speech.stopSpeaking(at: .immediate)
                    }
                }
                Section("Estado del piloto") {
                    Label("Cuenta Meta y modo desarrollador: configurados por el técnico", systemImage: "checkmark.shield")
                    Label("Registro de esta aplicación: pendiente", systemImage: "iphone")
                    Label("Consultas y evidencias reales: no habilitadas aquí", systemImage: "lock.shield")
                }
            }
            .navigationTitle("Tralixia Bridge")
            .task {
                guard !observingRegistration else { return }
                observingRegistration = true
                for await state in Wearables.shared.registrationStateStream() {
                    registrationStatus = String(describing: state)
                }
            }
        }
    }

    @MainActor
    private func register() async {
        registering = true
        detail = "Meta AI debe solicitar autorización para esta aplicación."
        defer { registering = false }
        do {
            try await Wearables.shared.startRegistration()
        } catch {
            detail = "No se pudo iniciar el registro: \(error.localizedDescription)"
        }
    }
}
