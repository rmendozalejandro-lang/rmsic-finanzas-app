import SwiftUI
import AVFoundation
import MWDATCore

/// Pantalla inicial de laboratorio: registro de la app y prueba de audio local.
/// No consulta OT reales ni inicia capturas sin autorización.
struct BridgeHomeView: View {
    @State private var registrationStatus = "Pendiente de comprobar"
    @State private var detail = "Registra esta aplicación con Meta AI cuando esté instalada en el iPhone."
    @State private var registering = false
    @State private var registrationReady = false
    @State private var deviceCount = 0
    @State private var speech = AVSpeechSynthesizer()
    @State private var observingRegistration = false
    @State private var registered = false
    @State private var audioRoute = "Pendiente de comprobar"
    @State private var bluetoothOutput = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Conexión Meta Wearables") {
                    LabeledContent("Autorización Meta AI", value: registrationStatus)
                    LabeledContent("Dispositivos visibles por SDK", value: "\(deviceCount)")
                    LabeledContent("Salida Bluetooth") {
                        Label(bluetoothOutput ? "Activa" : "No activa", systemImage: bluetoothOutput ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(bluetoothOutput ? Color.green : Color.secondary)
                    }
                    LabeledContent("Ruta de audio iOS", value: audioRoute)
                    Text("La ruta de audio no confirma por sí sola una sesión de conexión DAT. El conteo puede incluir lentes apagados.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button(registered ? "Aplicación autorizada" : (registering ? "Abriendo Meta AI..." : "Conectar aplicación con Meta AI")) {
                        Task { await register() }
                    }
                    .disabled(registered || registering || !registrationReady)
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
                    Label("Registro de esta aplicación: consultar estado arriba", systemImage: "iphone")
                    Label("Consultas y evidencias reales: no habilitadas aquí", systemImage: "lock.shield")
                }
            }
            .navigationTitle("Tralixia Bridge")
            .task {
                guard !observingRegistration else { return }
                observingRegistration = true
                let initial = Wearables.shared.registrationState
                registered = initial == .registered
                registrationStatus = registered ? "Autorizada" : (initial == .available ? "Pendiente de autorización" : String(describing: initial))
                registrationReady = initial == .available
                defer { observingRegistration = false }
                for await state in Wearables.shared.registrationStateStream() {
                    registered = state == .registered
                    registrationStatus = registered ? "Autorizada" : (state == .available ? "Pendiente de autorización" : String(describing: state))
                    registrationReady = state == .available
                    if state == .registered {
                        detail = "Aplicación autorizada por Meta AI. El conteo indica dispositivos visibles para el SDK, no confirma micrófono ni audio."
                    }
                }
            }
            .task {
                while !Task.isCancelled {
                    let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
                    audioRoute = outputs.isEmpty ? "Sin ruta informada" : outputs.map { $0.portName }.joined(separator: ", ")
                    bluetoothOutput = outputs.contains { [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains($0.portType) }
                    do { try await Task.sleep(for: .seconds(1)) } catch { break }
                }
            }
            .task {
                for await ids in Wearables.shared.devicesStream() {
                    deviceCount = ids.count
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
