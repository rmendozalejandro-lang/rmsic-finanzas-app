import SwiftUI
import UIKit
import AVFoundation
import MWDATCore
import MWDATCamera
import Speech
import LocalAuthentication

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
    @State private var authorizationUntil: Date? = nil
    @State private var lastActivity = Date.distantPast
    @State private var authenticationContext: LAContext? = nil
    @State private var securityStatus = "Bloqueado"
    @State private var authenticating = false
    // Volatile, short-lived retention only for the isolated foreground audio trial.
    @State private var pilotResumeUntil: Date?
    @State private var pilotInterruptionConfirmed = false

    @State private var pilotEmail = "piloto@tralixia.example"
    @State private var pilotPassword = ""
    @State private var pilotToken = ""
    @State private var pilotUserID: UUID?
    @State private var nextSyncAttempt = Date.distantPast
    @State private var syncNeedsLogin = false
    @State private var pilotServer = ""
    @State private var pilotCompanies: [BridgeCompany] = []
    @State private var pilotOrders: [BridgeOrder] = []
    @State private var pilotCompanyID: UUID? = nil
    @State private var pilotOrderID: UUID? = nil
    @State private var pilotStatus = "Sin sesión"
    @State private var pilotRequest: Task<Void, Never>? = nil
    @State private var pilotGeneration = UUID()
    @State private var observationContext = ""
    @State private var observationBinding: PilotObservationBinding?
    @State private var observationSubmitted = false
    @State private var observationSendBusy = false
    @State private var offlineScope: PilotObservationBinding?
    @State private var offlineScopeUntil = Date.distantPast
    @State private var retainedOfflineContext: PilotOfflineContext?
    @State private var offlineLocalMode = false
    @State private var interruptedDraft: PilotPendingObservation?
    @State private var interruptedStatus = ""
    @State private var pendingStatus = ""
    @State private var observationReader: BridgeObservationReader?

    private var authorized: Bool {
        guard pilotResumeUntil == nil, let expiry = authorizationUntil else { return false }
        return Date() < expiry && Date().timeIntervalSince(lastActivity) < 1800
    }

    @State private var continuous = true
    @State private var handsFree = false
    @State private var openPilotQuestions = false
    @State private var pilotKeepContext = false
    @State private var pilotPriorTurn: BridgePilotPriorTurn?
    @State private var pilotCloudTranscript = ""
    @State private var pilotAppleTranscript = ""
    @AppStorage("bridgePauseMs") private var pauseMs = 3500
    @AppStorage("bridgeAdaptivePacing") private var adaptivePacing = true
    @StateObject private var voice = BridgeVoiceLab()
    @State private var photoPreview: UIImage?
    @State private var photoBusy = false
    @State private var datDiagnostic = "Sin diagnóstico todavía."
    @State private var datDiagnosticBusy = false
    @State private var signingDiagnostic = "Sin diagnóstico todavía."
    @State private var photoStatus = "Selecciona una OT e inicia la prueba con el iPhone desbloqueado."
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            monitoredForm
        }
    }

    private var bridgeForm: some View {
            Form {
                Section("Conexión Meta Wearables") {
                    LabeledContent("Autorización Meta AI", value: registrationStatus)
                    LabeledContent("Dispositivos visibles por SDK", value: "\(deviceCount)")
                    LabeledContent("Salida Bluetooth") {
                        Label(bluetoothOutput ? "Activa" : "No activa", systemImage: bluetoothOutput ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(bluetoothOutput ? Color.green : Color.secondary)
                    }
                    LabeledContent("Ruta de audio iOS", value: audioRoute)
                    Button(datDiagnosticBusy ? "Comprobando Meta DAT…" : "Diagnosticar conexión DAT") {
                        Task { await inspectDAT() }
                    }.disabled(datDiagnosticBusy || photoBusy || voice.busy || !registered)
                    Text(datDiagnostic).font(.footnote).textSelection(.enabled)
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
                Section("Diagnóstico de firma y Wi-Fi") {
                    Button("Comprobar perfil instalado") {
                        signingDiagnostic = installedSigningReport()
                    }.disabled(photoBusy || voice.busy)
                    Text(signingDiagnostic).font(.footnote).textSelection(.enabled)
                    Text("Solo inspección local. No conecta a redes, no envía identificadores ni modifica OT.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Seguridad del piloto") {
                    LabeledContent("Acceso local", value: securityStatus)
                    if pilotResumeUntil != nil {
                        Text("Escucha detenida. La sesión piloto permanece bloqueada temporalmente. Autoriza con Face ID para revalidar la OT; después inicia el piloto nuevamente.").font(.footnote)
                    }
                    if !interruptedStatus.isEmpty { Text(interruptedStatus).font(.footnote) }
                    Button(authenticating ? "Verificando identidad..." : "Autorizar con Face ID") {
                        Task { await authenticate() }
                    }.disabled(authenticating || authorized || !registered || !bluetoothOutput)
                    Button("Bloquear acceso", role: .destructive) { lockAccess() }
                        .disabled(!authorized && !authenticating && pilotResumeUntil == nil)
                    Text("La biometría protege esta prueba local. Todavía no inicia sesión en Tralixia. Se requiere salida Bluetooth activa.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("Empresa y OT · Piloto") {
                    if authorized {
                        Text("Solo piloto: las observaciones confirmadas se sincronizan al recuperar internet, con sesión válida.")
                            .font(.footnote)
                        TextField("URL HTTPS de vista previa", text: $pilotServer)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .disabled(!pilotToken.isEmpty || pilotRequest != nil)
                        if pilotToken.isEmpty {
                            if retainedOfflineContext != nil && !offlineLocalMode {
                                Button("Recuperar última OT sin internet") { restoreOfflineContext() }
                                    .disabled(voice.busy || pilotRequest != nil)
                            }
                            if offlineLocalMode { Text("Modo local: solo captura. Inicia sesión con internet para sincronizar.").font(.footnote) }
                            TextField("Correo del piloto", text: $pilotEmail)
                                .keyboardType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            SecureField("Contraseña del piloto", text: $pilotPassword)
                                .textContentType(.password)
                            Button("Iniciar sesión") { signInPilot() }
                                .disabled(pilotEmail.isEmpty || pilotPassword.isEmpty || pilotRequest != nil)
                        } else {
                            Button("Actualizar empresas") { loadPilotContext(company: nil) }
                                .disabled(pilotRequest != nil || voice.busy)
                        }
                        Text(pilotStatus).font(.footnote)
                        if offlineLocalMode {
                            Button("Recuperar dictado interrumpido local") { restoreOfflineDraft() }
                                .disabled(voice.busy || observationSendBusy)
                        }
                        if !pilotToken.isEmpty {
                            Button("Recuperar dictado interrumpido") {
                                Task { await restoreInterruptedDraft() }
                            }.disabled(voice.busy || pilotRequest != nil || observationSendBusy || pilotOrderID == nil)
                            Button("Reintentar sincronización de observaciones") {
                                nextSyncAttempt = .distantPast
                            }.disabled(pilotRequest != nil || observationSendBusy || syncNeedsLogin)
                            if !pendingStatus.isEmpty { Text(pendingStatus).font(.footnote) }
                        }
                        if !observationContext.isEmpty { Text("Contexto de observación: " + observationContext).font(.footnote) }
                        ForEach(pilotCompanies) { company in
                            Button {
                                loadPilotContext(company: company.id)
                            } label: {
                                HStack {
                                    Text(company.nombre)
                                    Spacer()
                                    if pilotCompanyID == company.id { Image(systemName: "checkmark") }
                                }
                            }.disabled(pilotRequest != nil || voice.busy)
                        }
                        ForEach(pilotOrders) { order in
                            Button {
                                pilotOrderID = order.id
                                lastActivity = Date()
                            } label: {
                                HStack {
                                    Text("OT " + order.folio + " · " + (order.titulo ?? ""))
                                    Spacer()
                                    if pilotOrderID == order.id { Image(systemName: "checkmark") }
                                }
                            }.disabled(voice.busy || pilotRequest != nil)
                        }
                        Button("Cerrar sesión piloto", role: .destructive) {
                            retainedOfflineContext = nil
                            clearPilotContext()
                        }
                    } else {
                        Text("Autoriza con Face ID para acceder al piloto.")
                    }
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
                    .disabled(voice.busy)
                    Button("Detener mensaje") {
                        speech.stopSpeaking(at: .immediate)
                        voice.stopReply()
                    }
                }
                voiceTrialSection
                Section("Cámara Meta · prueba local") {
                    Text("Captura solicitada expresamente. La imagen permanece en memoria; no se envía a ninguna OT.")
                        .font(.footnote)
                    Button(photoBusy ? "Capturando..." : "Tomar fotografía de prueba") {
                        Task { photoStatus = await capturePilotPhoto() }
                    }.disabled(photoBusy || voice.busy || !authorized || !registered || !bluetoothOutput || pilotToken.isEmpty || pilotOrderID == nil)
                    Text(photoStatus).font(.footnote)
                    if !authorized || !registered || !bluetoothOutput || pilotToken.isEmpty || pilotOrderID == nil {
                        Text("Requisitos: Face ID, Meta autorizado, Bluetooth activo, sesión piloto y OT seleccionada.").font(.footnote).foregroundStyle(.secondary)
                    }
                    if voice.busy { Text("Finaliza la conversación para probar el botón manual.").font(.footnote) }
                    if authorized, let photoPreview {
                        Image(uiImage: photoPreview).resizable().scaledToFit()
                        Button("Descartar fotografía", role: .destructive) { self.photoPreview = nil }
                    }
                }
                Section("Estado del piloto") {
                    Label("Cuenta Meta y modo desarrollador: configurados por el técnico", systemImage: "checkmark.shield")
                    Label("Registro de esta aplicación: consultar estado arriba", systemImage: "iphone")
                    Label("Consultas y evidencias reales: no habilitadas aquí", systemImage: "lock.shield")
                }
            }
    }

    private var sessionObservedForm: some View {
        bridgeForm
            .navigationTitle("Tralixia Bridge")
            .onChange(of: scenePhase) { _, phase in
                if phase != .active && voice.isPilotAudioTrial {
                    suspendPilotAudioForInterruption(confirmed: false)
                }
                if phase == .background && !mayContinueInBackground {
                    // Only an actual audio interruption may retain the blocked
                    // session across backgrounding, never ordinary app switching.
                    if pilotResumeUntil == nil || !pilotInterruptionConfirmed || authenticating { lockAccess() }
                }
                if phase == .active {
                    if let deadline = pilotResumeUntil {
                        if Date() >= deadline || !registered { lockAccess() }
                    } else if authorizationUntil != nil && (!authorized || !registered || !bluetoothOutput) {
                        lockAccess()
                    }
                }
            }
            .onDisappear { lockAccess() }
            .onChange(of: pilotCompanyID) { _, _ in observationReader = nil; openPilotQuestions = false; pilotCloudTranscript = ""; pilotAppleTranscript = ""; if voice.isPilotAudioTrial || voice.isPilotTextTrial { voice.cancel() } }
            .onChange(of: pilotOrderID) { _, _ in observationReader = nil; openPilotQuestions = false; pilotCloudTranscript = ""; pilotAppleTranscript = ""; if voice.isPilotAudioTrial || voice.isPilotTextTrial { voice.cancel() } }
            .onChange(of: pilotToken) { _, _ in openPilotQuestions = false; pilotCloudTranscript = ""; pilotAppleTranscript = ""; if voice.isPilotAudioTrial || voice.isPilotTextTrial { voice.cancel() } }
            .onChange(of: pilotKeepContext) { _, enabled in if !enabled { pilotPriorTurn = nil } }
            .onChange(of: openPilotQuestions) { _, enabled in if !enabled { pilotKeepContext = false; pilotPriorTurn = nil } }
            .onChange(of: voice.pilotVoiceMode) { _, active in if !active { pilotKeepContext = false; pilotPriorTurn = nil } }
            .onChange(of: voice.busy) { _, busy in
                if !busy && scenePhase == .background && (pilotResumeUntil == nil || !pilotInterruptionConfirmed) { lockAccess() }
            }
            .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification)) { notification in
                guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
                if voice.isPilotAudioTrial || pilotResumeUntil != nil {
                    suspendPilotAudioForInterruption(confirmed: true)
                } else if voice.busy { lockAccess() }
            }
            .onChange(of: voice.transcript) { _, _ in
                if authorized && voice.busy { lastActivity = Date() }
            }
            .onChange(of: voice.status) { _, status in
                if status.contains("desconectad") && pilotResumeUntil == nil { lockAccess() }
            }
    }

    private var monitoredForm: some View {
        sessionObservedForm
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
                    if !registered { lockAccess() }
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
                    if let deadline = pilotResumeUntil {
                        if Date() >= deadline || !registered || (authenticating && !bluetoothOutput) { lockAccess() }
                    } else if (authorizationUntil != nil && !authorized) || (!bluetoothOutput && (authorized || authenticating)) {
                        lockAccess()
                    }
                    do { try await Task.sleep(for: .seconds(1)) } catch { break }
                }
            }
            .task {
                // Retry even if Wi-Fi is connected but the internet or server is unavailable.
                while !Task.isCancelled {
                    if scenePhase == .active || mayContinueInBackground {
                        await synchronizePendingObservations()
                        if scenePhase == .active && authorized && registered && bluetoothOutput && !voice.busy && !speech.isSpeaking && !photoBusy,
                           let notice = voice.takeSyncNotice() {
                            let utterance = AVSpeechUtterance(string: notice)
                            utterance.voice = AVSpeechSynthesisVoice(language: "es-CL")
                            speech.speak(utterance)
                        }
                    }
                    do { try await Task.sleep(for: .seconds(5)) } catch { break }
                }
            }
            .task {
                for await ids in Wearables.shared.devicesStream() {
                    deviceCount = ids.count
                }
            }
    }

    private var voiceTrialSection: some View {
        Section("Prueba de comandos por voz") {
            LabeledContent("Micrófono", value: voice.inputName)
            LabeledContent("Escucha", value: voice.status)
            Text("Prueba local. Solo se activa al pulsar Iniciar escucha. Requiere reconocimiento de voz en el dispositivo.")
                .font(.footnote)
            pilotVoiceControls
            Toggle("Conversación continua", isOn: $continuous).disabled(voice.busy)
            Toggle("Modo manos libres con pantalla bloqueada", isOn: $handsFree)
                .disabled(voice.busy || !authorized || (pilotToken.isEmpty && !offlineLocalMode))
            Text("Permite escuchar en segundo plano durante una conversación autorizada. El micrófono permanece activo; finaliza la conversación cuando termines.")
                .font(.footnote).foregroundStyle(.secondary)
            Toggle("Ritmo adaptativo", isOn: $adaptivePacing).disabled(voice.busy)
            Picker("Ritmo base", selection: $pauseMs) {
                Text("Rápido (1,8 s)").tag(1800)
                Text("Natural (3,5 s)").tag(3500)
                Text("Paciente (6 s)").tag(6000)
            }.disabled(voice.busy)
            Text("En ritmo adaptativo, los comandos de lectura cortos esperan 1,2 s. El dictado conserva al menos 3,5 s de pausa.").font(.footnote).foregroundStyle(.secondary)
            LabeledContent("Modo", value: voice.dictating ? "Observación técnica" : "Conversación")
            if authorized, let timing = voice.lastLatency {
                LabeledContent("Escucha → primer texto", value: latencyLabel(timing.firstTextMs))
                LabeledContent("Pausa de cierre", value: latencyLabel(timing.endpointMs))
                if let confirmation = timing.confirmationMs {
                    LabeledContent("Confirmación y transición", value: latencyLabel(confirmation))
                }
                LabeledContent("Consulta / procesamiento", value: latencyLabel(timing.processingMs))
                LabeledContent("Inicio de síntesis", value: latencyLabel(timing.synthesisMs))
                LabeledContent("Último texto → inicio de voz", value: latencyLabel(timing.responseMs))
                Text("Medición local de la última respuesta; el primer indicador incluye el tiempo antes de hablar. En los pilotos con confirmación, último texto → voz incluye la lectura, autorización y transición; consulta/procesamiento empieza después de confirmar. No mide el retardo acústico Bluetooth.").font(.footnote).foregroundStyle(.secondary)
            }
            if authorized && voice.dictating { Text("Dictado activo: espera a que termine el aviso hablado antes de comenzar.").font(.footnote) }
            if authorized && !voice.lastObservation.isEmpty {
                Text("Última observación local: " + voice.lastObservation)
            }
            Button("Iniciar escucha") {
                speech.stopSpeaking(at: .immediate)
                guard authorized else { lockAccess(); return }
                lastActivity = Date()
                voice.start(continuous: continuous, pauseMs: pauseMs, adaptive: adaptivePacing, openQuestions: openPilotQuestions, commandHandler: handlePilotCommand)
            }
            .disabled(voice.busy || !authorized)
            Button("Iniciar observación técnica") {
                speech.stopSpeaking(at: .immediate)
                guard authorized else { lockAccess(); return }
                lastActivity = Date()
                guard pilotToken.isEmpty && !offlineLocalMode else { pilotStatus = "Usa Iniciar escucha y di iniciar observación técnica para verificar permisos."; return }
                voice.start(continuous: continuous, pauseMs: pauseMs, adaptive: adaptivePacing, dictation: true, commandHandler: handlePilotCommand)
            }.disabled(voice.busy || !authorized)
            Button(voice.dictating ? "Finalizar observación" : "Detener y responder") {
                voice.finish()
            }
            .disabled(!voice.listening)
            Button("Finalizar conversación", role: .cancel) {
                voice.cancel()
            }
            .disabled(!voice.busy)
            Text(!authorized ? "Acceso bloqueado" : (voice.transcript.isEmpty ? "Sin texto reconocido" : voice.transcript))
            if authorized && !voice.lastCommand.isEmpty { Text("Último comando procesado: " + voice.lastCommand).font(.footnote) }
            if authorized && !voice.reply.isEmpty {
                Text(voice.reply).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var pilotVoiceControls: some View {
        if authorized && !pilotToken.isEmpty {
            if BridgeOpenPilotQuestion.matchesScope(companyID: pilotCompanyID, orderID: pilotOrderID) {
                Toggle("Consultas abiertas · OT ficticia", isOn: $openPilotQuestions)
                    .disabled(voice.busy || offlineLocalMode)
                Text("Al activar, autorizas enviar a OpenAI el texto completo de las preguntas dirigidas a Tralixia sobre la OT 71 ficticia. No dictes nombres, datos de clientes, credenciales ni información real. Comienza cada consulta con Tralixia. Las observaciones y comandos de control conservan su flujo local.")
                    .font(.footnote).foregroundStyle(.secondary)
                if openPilotQuestions && !offlineLocalMode {
                    Text("V74 · Comparación de transcripción. Graba una sola pregunta ficticia en privado. El audio queda en memoria hasta que confirmes expresamente su envío a OpenAI. No uses datos reales ni voces de terceros. Consume una consulta del límite diario. La escucha normal y el dictado siguen siendo locales.")
                        .font(.footnote)
                    Button("Grabar pregunta ficticia · V74") {
                        speech.stopSpeaking(at: .immediate)
                        guard authorized, registered, bluetoothOutput, scenePhase == .active else { return }
                        lastActivity = Date()
                        pilotCloudTranscript = ""
                        pilotAppleTranscript = ""
                        voice.start(continuous: false, pauseMs: pauseMs, adaptive: false, openQuestions: true, pilotAudio: true)
                    }.disabled(voice.busy || pilotRequest != nil || !authorized)
                    Toggle("Continuidad de conversación · OT ficticia", isOn: $pilotKeepContext)
                        .disabled(voice.busy || pilotRequest != nil)
                    Text("Opcional: al confirmar cada pregunta, se enviará también el último intercambio ficticio (texto de pregunta y respuesta) a OpenAI. Solo en memoria durante esta conversación; nunca se registra en la OT. Desactivado por defecto.")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text("V79 · Piloto manos libres, iPhone desbloqueado. En privado y sin datos reales: di Nueva consulta, espera el aviso, formula tu pregunta y confirma Sí, autorizo o Enviar consulta; para cancelar, di Descartar consulta. Si el ruido impide confirmar, puedes usar el botón de envío. Finalizar conversación detiene el piloto. No se envían los comandos locales.")
                        .font(.footnote)
                    Button("Iniciar piloto manos libres · V79") {
                        speech.stopSpeaking(at: .immediate)
                        guard authorized, registered, bluetoothOutput, scenePhase == .active else { return }
                        lastActivity = Date()
                        pilotCloudTranscript = ""
                        pilotAppleTranscript = ""
                        pilotPriorTurn = nil
                        voice.start(continuous: true, pauseMs: pauseMs, adaptive: false, openQuestions: true,
                                    pilotAudio: true, pilotVoiceConsent: true, pilotHistoryConsent: pilotKeepContext, pilotAudioHandler: handlePilotAudio)
                    }.disabled(voice.busy || pilotRequest != nil || !authorized)
                    Text("V85 · Piloto de texto manos libres. Activa conversación continua y manos libres con pantalla bloqueada. Di Nueva consulta, pregunta con naturalidad y confirma el texto leído. Solo se envía texto ficticio, nunca audio. En V85 la pausa natural y los comandos de control son más breves.")
                        .font(.footnote)
                    Button("Iniciar piloto texto manos libres · V85") {
                        speech.stopSpeaking(at: .immediate)
                        guard authorized, registered, bluetoothOutput, scenePhase == .active, handsFree, continuous else { return }
                        lastActivity = Date()
                        pilotCloudTranscript = ""
                        pilotAppleTranscript = ""
                        pilotPriorTurn = nil
                        voice.start(continuous: true, pauseMs: pauseMs, adaptive: false, openQuestions: true,
                                    pilotText: true, pilotVoiceConsent: true, pilotHistoryConsent: pilotKeepContext, pilotTextHandler: handlePilotText)
                    }.disabled(voice.busy || pilotRequest != nil || !authorized || !handsFree || !continuous)
                    if voice.pilotVoiceMode {
                        LabeledContent("Diagnóstico local", value: voice.pilotControlStatus)
                            .font(.footnote)
                        Button("Nueva consulta · manual") { voice.startPilotQuestionManually() }
                            .disabled(!voice.canManuallyStartPilotQuestion || !authorized || !registered || !bluetoothOutput || scenePhase != .active)
                    }
                    if voice.hasPendingPilotQuestion {
                        Text("Apple: " + (voice.lastCommand.isEmpty ? "Sin texto reconocido" : voice.lastCommand))
                            .font(.footnote).textSelection(.enabled)
                    }
                    if voice.hasPendingPilotQuestion {
                        Button(voice.isPilotTextTrial ? (pilotKeepContext ? "Enviar texto y contexto ficticio a OpenAI" : "Enviar texto ficticio a OpenAI") : (voice.pilotVoiceMode && pilotKeepContext ? "Enviar audio y contexto ficticio a OpenAI" : "Enviar audio ficticio a OpenAI")) {
                            pilotAppleTranscript = voice.lastCommand
                            if voice.isPilotTextTrial { voice.submitPilotText() }
                            else { voice.submitPilotAudio(handler: handlePilotAudio) }
                        }.disabled(!voice.canManuallyConfirmPilotQuestion || !authorized || !registered || !bluetoothOutput || scenePhase != .active)
                        Button("Descartar pregunta", role: .destructive) { voice.cancel() }
                    }
                    if !pilotCloudTranscript.isEmpty {
                        Text("Apple: " + (pilotAppleTranscript.isEmpty ? "Sin texto reconocido" : pilotAppleTranscript)).font(.footnote)
                        Text("OT Viva: " + pilotCloudTranscript).font(.footnote).textSelection(.enabled)
                    }
                }
            } else {
                Text("Asistencia técnica de solo lectura. Las consultas abiertas de IA están limitadas a la OT 71 ficticia.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func latencyLabel(_ ms: Int?) -> String {
        guard let ms else { return "—" }
        return String(format: "%.2f s", Double(ms) / 1000)
    }

    private var mayContinueInBackground: Bool {
        !voice.isPilotAudioTrial && handsFree && continuous && authorized && registered && bluetoothOutput && (!pilotToken.isEmpty || offlineLocalMode) && voice.busy
    }

    @MainActor
    private func suspendPilotAudioForInterruption(confirmed: Bool) {
        if let deadline = pilotResumeUntil {
            guard Date() < deadline else { lockAccess(); return }
            if confirmed { pilotInterruptionConfirmed = true }
            return
        }
        guard voice.isPilotAudioTrial, authorized, registered, !pilotToken.isEmpty,
              pilotUserID != nil, !offlineLocalMode, !syncNeedsLogin, pilotRequest == nil,
              !observationSendBusy, observationBinding == nil || observationSubmitted,
              BridgeOpenPilotQuestion.matchesScope(companyID: pilotCompanyID, orderID: pilotOrderID),
              let expiry = authorizationUntil,
              let deadline = BridgePilotVoiceControl.resumeDeadline(now: Date(), authorizationExpiry: expiry, lastActivity: lastActivity)
        else { lockAccess(); return }

        pilotPriorTurn = nil
        pilotKeepContext = false
        // Block all authenticated operations immediately and invalidate work
        // already in flight. Do not retain any WAV, consent or response text.
        pilotResumeUntil = deadline
        pilotInterruptionConfirmed = confirmed
        authorizationUntil = nil
        pilotGeneration = UUID()
        openPilotQuestions = false
        handsFree = false
        pilotCloudTranscript = ""
        pilotAppleTranscript = ""
        photoPreview = nil
        observationReader = nil
        voice.cancel()
        voice.clearInterruptedPilotQuestion()
        speech.stopSpeaking(at: .immediate)
        securityStatus = "Interrumpido · requiere Face ID"
        pilotStatus = "OT seleccionada retenida temporalmente, sin escucha."
    }

    @MainActor
    private func lockAccess() {
        pilotResumeUntil = nil
        pilotInterruptionConfirmed = false
        handsFree = false
        clearPilotContext()
        authenticationContext?.invalidate()
        authenticationContext = nil
        authenticating = false
        authorizationUntil = nil
        securityStatus = "Bloqueado"
        voice.cancel()
        voice.stopReply()
        speech.stopSpeaking(at: .immediate)
    }

    @MainActor
    private func clearPilotContext() {
        pilotPriorTurn = nil
        pilotKeepContext = false
        openPilotQuestions = false
        pilotCloudTranscript = ""
        pilotAppleTranscript = ""
        photoPreview = nil
        handsFree = false
        pilotGeneration = UUID()
        observationReader = nil
        pilotRequest?.cancel()
        pilotRequest = nil
        voice.cancel()
        if let binding = observationBinding, !observationSubmitted,
           !voice.lastObservation.isEmpty, !voice.originalObservation.isEmpty {
            do {
                try PilotInterruptedStore.write(PilotPendingObservation(binding: binding, original: voice.originalObservation, cleaned: voice.lastObservation))
                interruptedStatus = "Borrador interrumpido conservado. Requiere recuperación y confirmación."
            } catch {
                interruptedDraft = PilotPendingObservation(binding: binding, original: voice.originalObservation, cleaned: voice.lastObservation)
                interruptedStatus = "No se pudo guardar en disco. Borrador conservado temporalmente en memoria."
            }
        }
        voice.clearPilotObservation()
        observationContext = ""
        pendingStatus = ""
        offlineScope = nil
        offlineScopeUntil = .distantPast
        offlineLocalMode = false
        observationBinding = nil
        observationSubmitted = false
        pilotPassword = ""
        pilotToken = ""
        pilotUserID = nil
        nextSyncAttempt = .distantPast
        syncNeedsLogin = false
        speech.stopSpeaking(at: .immediate)
        pilotCompanies = []
        pilotOrders = []
        pilotCompanyID = nil
        pilotOrderID = nil
        pilotStatus = "Sin sesión"
    }

    @MainActor private func datDeviceReport() -> String {
        let wearables = Wearables.shared
        let selector = AutoDeviceSelector(wearables: wearables)
        var lines = ["Registrados: " + String(wearables.devices.count),
                     "Selector automático: " + (selector.activeDevice == nil ? "sin dispositivo" : "dispositivo disponible")]
        for (index, id) in wearables.devices.enumerated() {
            guard let device = wearables.deviceForIdentifier(id) else {
                lines.append("Dispositivo " + String(index + 1) + ": objeto DAT no disponible")
                continue
            }
            lines.append("Dispositivo " + String(index + 1) + " · " + String(describing: device.deviceType()))
            lines.append("Enlace DAT: " + String(describing: device.linkState))
            lines.append("Compatibilidad: " + String(describing: device.compatibility()))
            lines.append("Batería: " + (device.batteryLevel.map { String($0) + "%" } ?? "sin dato"))
            lines.append("Uso: " + String(describing: device.donState) + " · Bisagra: " + String(describing: device.hingeState))
            lines.append("Estado térmico: " + String(describing: device.thermalLevel))
        }
        return lines.joined(separator: "\n")
    }

    private func installedSigningReport() -> String {
        let keys = [
            "com.apple.developer.networking.HotspotConfiguration",
            "com.apple.developer.networking.wifi-info"
        ]
        let info = Bundle.main.infoDictionary ?? [:]
        let local = (info["NSLocalNetworkUsageDescription"] as? String)?.isEmpty == false
        let bonjour = (info["NSBonjourServices"] as? [String])?.contains("_bonjour._tcp") == true
        var lines = [
            "Red local (Info.plist): " + (local ? "declarada" : "ausente"),
            "Bonjour _bonjour._tcp: " + (bonjour ? "declarado" : "ausente")
        ]
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") else {
            lines.append("Perfil embebido: no encontrado. No permite concluir sobre la firma efectiva.")
            return lines.joined(separator: "\n")
        }
        guard let data = try? Data(contentsOf: url), data.count <= 4_000_000,
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data.subdata(in: start.lowerBound..<end.upperBound), options: [], format: nil),
              let profile = plist as? [String: Any],
              let entitlements = profile["Entitlements"] as? [String: Any] else {
            lines.append("Perfil embebido presente, pero no se pudo interpretar.")
            return lines.joined(separator: "\n")
        }
        lines.append("Perfil embebido: leído (sin verificar firma CMS).")
        for key in keys {
            let status: String
            if let value = entitlements[key] as? Bool {
                status = value ? "autorizado en perfil" : "desactivado en perfil"
            } else {
                status = entitlements[key] == nil ? "ausente del perfil" : "valor no reconocido"
            }
            lines.append(key + ": " + status)
        }
        lines.append("El perfil no demuestra los entitlements efectivos del ejecutable.")
        return lines.joined(separator: "\n")
    }

    @MainActor private func inspectDAT() async {
        guard registered, !datDiagnosticBusy, !photoBusy, !voice.busy else { return }
        datDiagnosticBusy = true
        defer { datDiagnosticBusy = false }
        datDiagnostic = datDeviceReport()
        do {
            let permission = try await Wearables.shared.checkPermissionStatus(.camera)
            datDiagnostic = datDeviceReport() + "\nPermiso cámara: " + String(describing: permission)
        } catch {
            datDiagnostic = datDeviceReport() + "\nPermiso cámara: " + error.localizedDescription
        }
    }

    @MainActor private func capturePilotPhoto() async -> String {
        guard authorized, registered, bluetoothOutput, !pilotToken.isEmpty, pilotOrderID != nil, !photoBusy else { return "Selecciona una OT autorizada antes de capturar." }
        guard scenePhase == .active else { return "Desbloquea el iPhone para esta primera prueba de cámara." }
        photoBusy = true
        photoStatus = "Verificando permiso de cámara Meta…"
        photoPreview = nil
        let generation = pilotGeneration
        defer { photoBusy = false }
        do {
            let wearables = Wearables.shared
            var permission = try await wearables.checkPermissionStatus(.camera)
            if permission != .granted {
                photoStatus = "Solicitando autorización de cámara en Meta AI…"
                permission = try await wearables.requestPermission(.camera)
            }
            guard permission == .granted else { return "Permiso de cámara no concedido." }
            guard authorized, pilotGeneration == generation, !Task.isCancelled else { return "Captura cancelada." }
            photoStatus = "Permiso concedido. Buscando lentes e iniciando sesión DAT…"
            let automatic = AutoDeviceSelector(wearables: wearables)
            let selectionDeadline = Date().addingTimeInterval(15)
            var selected: (any DeviceSelector)?
            while selected == nil {
                guard authorized, registered, bluetoothOutput, pilotGeneration == generation, !Task.isCancelled, scenePhase == .active else { return "Captura cancelada." }
                if let id = automatic.activeDevice,
                   let device = wearables.deviceForIdentifier(id),
                   device.linkState == .connected, device.compatibility() == .compatible {
                    selected = automatic
                    break
                }
                if wearables.devices.count == 1, let id = wearables.devices.first,
                   let device = wearables.deviceForIdentifier(id),
                   device.linkState == .connected, device.compatibility() == .compatible {
                    let specific = SpecificDeviceSelector(device: id)
                    if specific.activeDevice != nil {
                        selected = specific
                        break
                    }
                }
                guard Date() < selectionDeadline else {
                    datDiagnostic = datDeviceReport() + "\nPermiso cámara: concedido"
                    return "Meta DAT: ningún lente elegible después de 15 segundos. Dispositivos registrados: " + String(wearables.devices.count)
                }
                photoStatus = "Esperando dispositivo DAT conectado y compatible…"
                try await Task.sleep(for: .milliseconds(250))
            }
            guard let selector = selected, authorized, registered, bluetoothOutput, pilotGeneration == generation, !Task.isCancelled, scenePhase == .active else { return "Captura cancelada." }
            photoStatus = selector is SpecificDeviceSelector ? "Selección directa del único lente compatible. Creando sesión DAT…" : "Lente detectado automáticamente. Creando sesión DAT…"
            let session = try wearables.createSession(deviceSelector: selector)
            defer { session.stop() }
            try session.start()
            let deadline = Date().addingTimeInterval(20)
            while session.state != .started {
                guard Date() < deadline, authorized, pilotGeneration == generation, session.state != .stopped else { return "No se pudo iniciar la sesión de cámara." }
                try await Task.sleep(for: .milliseconds(150))
            }
            photoStatus = "Sesión DAT iniciada. Activando cámara…"
            guard let camera = try session.addCamera() else { return "Cámara no disponible." }
            defer { camera.stop() }
            let stream = camera.stream
            let diagnostics = CameraStreamDiagnostics()
            let errorListener = stream.errorPublisher.listen { error in
                diagnostics.recordError(error.description)
            }
            let stateListener = stream.statePublisher.listen { state in
                diagnostics.recordState(String(describing: state))
            }
            defer {
                Task {
                    await errorListener.cancel()
                    await stateListener.cancel()
                }
            }
            diagnostics.recordState(String(describing: stream.state))
            let (images, continuation) = AsyncStream<Data>.makeStream(bufferingPolicy: .bufferingNewest(1))
            let listener = stream.photoDataPublisher.listen { photo in continuation.yield(photo.data) }
            defer { continuation.finish(); Task { await listener.cancel() } }
            photoStatus = "Esperando conexión de transmisión de cámara…"
            stream.start()
            defer { stream.stop() }
            let streamDeadline = Date().addingTimeInterval(20)
            while stream.state != .streaming {
                guard authorized, registered, bluetoothOutput, pilotGeneration == generation, !Task.isCancelled, scenePhase == .active else { return "Captura cancelada." }
                let report = diagnostics.report()
                if diagnostics.hasError {
                    return "Error de transmisión Meta DAT. " + report
                }
                guard Date() < streamDeadline else {
                    return "No se pudo activar la cámara. Estado final: " + String(describing: stream.state) + ". Cámara: " + String(describing: camera.state) + ". Sesión: " + String(describing: session.state) + ". " + report
                }
                photoStatus = "Activando cámara: " + String(describing: stream.state) + ". " + report
                try await Task.sleep(for: .milliseconds(150))
            }
            guard authorized, registered, bluetoothOutput, pilotGeneration == generation, !Task.isCancelled, scenePhase == .active else { return "Captura cancelada." }
            photoStatus = "Cámara activa. Solicitando fotografía JPEG…"
            guard stream.capturePhoto(format: .jpeg) else { return "Los lentes no aceptaron la captura." }
            photoStatus = "Solicitud aceptada. Esperando imagen de los lentes…"
            let timeout = Task { try? await Task.sleep(for: .seconds(20)); continuation.finish() }
            defer { timeout.cancel() }
            for await data in images {
                guard authorized, registered, bluetoothOutput, pilotGeneration == generation, !Task.isCancelled, let image = UIImage(data: data) else { return "Fotografía no disponible." }
                photoPreview = image
                return "Fotografía recibida en el iPhone. Aún no está guardada en la OT."
            }
            return "No se recibió la fotografía. " + diagnostics.report()
        } catch {
            return "Prueba de cámara interrumpida: " + error.localizedDescription
        }
    }

    @MainActor private func handlePilotCommand(_ text: String) async -> String? {
        guard authorized, registered, bluetoothOutput, scenePhase != .background || mayContinueInBackground else { return "Acceso bloqueado." }
        let normalized = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es-CL")).lowercased()
        let tokens = normalized.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        var command = tokens.joined(separator: " ")
        command = command.replacingOccurrences(of: "o t e", with: "ot")
            .replacingOccurrences(of: "o te", with: "ot")
            .replacingOccurrences(of: "o t", with: "ot")
            .replacingOccurrences(of: "r m s i c", with: "rmsic")
        let exact: String
        if command.hasPrefix("tralixia ") { exact = String(command.dropFirst(9)) }
        else if command.hasPrefix("hey tralixia ") || command.hasPrefix("oye tralixia ") { exact = String(command.dropFirst(13)) }
        else { exact = command }
        let navigation = BridgeReadingAction.navigation(exact)
        if navigation == .stop {
            observationReader = nil
            return "Lectura detenida."
        }
        if navigation != nil && observationReader == nil {
            return "No hay una lectura activa. Di leer observaciones para iniciarla."
        }
        if command.hasPrefix("tralixia "), ["toma una fotografia", "tomar una fotografia", "toma una foto", "tomar foto"].contains(exact) {
            let result = await capturePilotPhoto()
            photoStatus = result
            return result
        }
        if ["confirmar observacion", "confirmo observacion", "confirmar guardado", "guardar observacion"].contains(exact) {
            return await savePilotObservation()
        }
        if exact == "descartar observacion" {
            guard !observationSendBusy else { return "Hay un envío en curso." }
            if let binding = observationBinding {
                do { if try PilotPendingStore.read(id: binding.id) != nil { return "La observación ya fue confirmada y está en cola. No se eliminará por voz." } } catch { return "No pude comprobar el respaldo local." }
            }
            if let binding = observationBinding {
                do { try PilotInterruptedStore.remove(id: binding.id) } catch { return "No pude retirar el borrador interrumpido." }
                if interruptedDraft?.binding.id == binding.id { interruptedDraft = nil }
                interruptedStatus = ""
            }
            observationBinding = nil
            observationSubmitted = false
            observationContext = ""
            voice.discardObservation()
            return "Borrador descartado."
        }
        let words = command.split(separator: " ").map(String.init)
        let rawOpen = BridgeOpenPilotQuestion.candidate(text, enabled: openPilotQuestions && !pilotToken.isEmpty && !offlineLocalMode,
            dictating: voice.dictating, companyID: pilotCompanyID, orderID: pilotOrderID)
        let orderMention = words.contains("ot") || words.contains("orden") || words.contains("ordenes")
        let companyMention = words.contains("empresa") || words.contains("empresas") || words.contains("rmsic") || words.contains("industrial")
        let selectionVerb = words.contains(where: { ["seleccionar", "selecciona", "seleccione", "elige", "elegir", "abrir", "abre", "cambiar", "cambia"].contains($0) })
        let selection = selectionVerb && (rawOpen == nil || orderMention || companyMention)
        let orderSelect = selection && orderMention && !companyMention
        let companySelect = selection && companyMention && !orderMention
        let current = command.contains("en que ot") || command.contains("en que orden") || command.contains("ot activa") || command.contains("orden activa") || command.contains("ot estoy")
        let companyList = words.contains("empresas") && !selection
        let orderList = orderMention && !selection && !current && rawOpen == nil && BridgeTechnicalIntent.parse(command) == nil && (words.contains("disponibles") || words.contains("tengo") || words.contains("listar") || words.contains("lista") || words.contains("ordenes"))
        let dictation = BridgeObservationIntent.startsDictation(command)
        let vivaTime = (rawOpen == nil && command.contains("cuanto tiempo")) || command.contains("cuanto llevamos") || command.contains("tiempo transcurrido") || command.contains("horas llevamos") || command.contains("cuanto tiempo llevamos")
        let vivaSession = command.contains("sesion tecnica") || command.contains("sesion activa") || command.contains("sesion abierta")
        let canAsk = !dictation && !voice.dictating && !selection && !companyList && !orderList && !current &&
            !vivaTime && !vivaSession && navigation == nil
        let localReading = navigation ?? BridgeReadingAction.query(exact)
        // Explicit reading commands and existing OT operations retain priority.
        // Otherwise an opted-in directed utterance is sent verbatim, not classified.
        let openQuestion = canAsk ? rawOpen : nil
        let technicalQuery = canAsk && openQuestion == nil ? BridgeTechnicalIntent.parse(command) : nil
        let readingQuery = !dictation && !selection && technicalQuery == nil && openQuestion == nil ? localReading : nil
        if openQuestion == nil, technicalQuery == nil, readingQuery == nil, canAsk,
           BridgeTechnicalIntent.needsClarification(command) {
            return "Si estás en la OT ficticia 71, activa Consultas abiertas y comienza la pregunta con Tralixia. También puedes consultar un tema a la vez."
        }
        if dictation || selection { observationReader = nil }
        let vivaEvents = !dictation && (readingQuery != nil || command.contains("antecedentes") || command.contains("actividades hemos") || command.contains("hallazgos") || command.contains("que hemos hecho"))
        let vivaSummary = command.contains("contexto") || command.contains("resumen") || command.contains("ot viva") || command.contains("como va la intervencion")
        let vivaQuery = !dictation && !selection && !companyList && (openQuestion != nil || technicalQuery != nil || vivaTime || vivaSession || vivaEvents || vivaSummary)
        guard companyList || companySelect || orderList || orderSelect || current || dictation || vivaQuery else {
            if selection || orderMention || companyMention { return "No pude interpretar la selección. Indica una empresa o el número de la orden de trabajo." }
            return nil
        }
        if offlineLocalMode {
            guard let context = retainedOfflineContext, Date() < context.expires,
                  context.binding.empresa_id == pilotCompanyID, context.binding.ot_id == pilotOrderID else {
                return "Autorización local vencida. Conéctate a internet para continuar."
            }
            if current { return context.label + ". Modo local, permisos pendientes de revalidación." }
            guard dictation else {
                observationReader = nil
                return "Consulta disponible al recuperar internet."
            }
            if interruptedDraft != nil || PilotInterruptedStore.exists {
                return "Recupera primero el dictado interrumpido."
            }
            if observationBinding != nil && !observationSubmitted && !voice.lastObservation.isEmpty {
                return "Confirma o descarta primero el borrador actual."
            }
            observationBinding = PilotObservationBinding(id: UUID(), empresa_id: context.binding.empresa_id, ot_id: context.binding.ot_id, caso_id: context.binding.caso_id, sesion_id: context.binding.sesion_id, usuario: context.binding.usuario)
            observationSubmitted = false
            observationContext = context.label + " · captura local"
            return nil
        }
        if pilotToken.isEmpty { observationReader = nil; return dictation ? nil : "Inicia sesión en el piloto antes de consultar empresas u órdenes." }
        guard pilotRequest == nil else { return "Hay una consulta en curso." }
        guard let url = URL(string: pilotServer), url.scheme == "https",
              url.host == "rmsic-finanzas-app-git-f-b8ee4d-rmendozalejandro-3746s-projects.vercel.app" else { return "Servidor piloto no disponible." }
        if dictation && (interruptedDraft != nil || PilotInterruptedStore.exists) {
            return "Hay un dictado interrumpido por recuperar. Revísalo antes de iniciar otro."
        }
        if dictation && observationBinding != nil && !observationSubmitted && !voice.lastObservation.isEmpty {
            return "Hay un borrador pendiente. Confírmalo o descártalo primero."
        }
        let generation = pilotGeneration
        let session = URLSession(configuration: .ephemeral, delegate: PilotNoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        do {
            let client = try BridgeCompanyClient(baseURL: url, session: session)
            let selectedCompany = pilotCompanyID
            if vivaQuery && (openQuestion != nil || technicalQuery != nil) {
                observationReader = nil
                guard let companyID = selectedCompany, let orderID = pilotOrderID,
                      let user = pilotUserID else { return "Selecciona una OT autorizada primero." }
                let token = pilotToken
                let assistant = try BridgeAssistantClient(baseURL: url, session: session)
                if BridgeTechnicalIntent.isVerification(command) {
                    // Preserve the explicit read-only dry run on every authorized OT.
                    let result = try await assistant.validatePilotContext(orderID: orderID, companyID: companyID, userID: user, accessToken: token)
                    guard validSend(generation: generation, token: token),
                          scenePhase != .background || mayContinueInBackground,
                          pilotCompanyID == companyID, pilotOrderID == orderID, pilotUserID == user else { return nil }
                    lastActivity = Date()
                    return "Contexto del asistente central verificado. " +
                        String(result.eventos) + " eventos recientes, " +
                        String(result.decisiones) + " decisiones y " +
                        String(result.relaciones) + " relaciones visibles. Esta comprobación no invocó inteligencia artificial."
                }
                // V82: the POST independently verifies membership, exact OT/case,
                // capability, evidence and quota. No duplicate preflight GET.
                guard BridgeOpenPilotQuestion.matchesScope(companyID: companyID, orderID: orderID) else {
                    return "La inteligencia artificial del piloto solo está habilitada en RMSIC, OT 71 ficticia. No envié información."
                }
                let caseID = BridgeOpenPilotQuestion.vivaCase
                guard validSend(generation: generation, token: token),
                      scenePhase != .background || mayContinueInBackground,
                      pilotCompanyID == companyID, pilotOrderID == orderID, pilotUserID == user else { return nil }
                do {
                    let answer: BridgePilotReply
                    if let question = openQuestion {
                        guard openPilotQuestions else { return nil }
                        answer = try await assistant.askPilotOpen(orderID: orderID, companyID: companyID,
                            caseID: caseID, userID: user, question: question, consent: openPilotQuestions, accessToken: token)
                    } else {
                        guard let technical = technicalQuery else { return nil }
                        let intent: BridgePilotIntent
                        switch technical {
                        case .summary: intent = .summary
                        case .facts: intent = .facts
                        case .measurements: intent = .measurements
                        case .hypotheses: intent = .hypotheses
                        case .decisions: intent = .decisions
                        case .pending: intent = .pending
                        }
                        answer = try await assistant.askPilot(orderID: orderID, companyID: companyID,
                            caseID: caseID, userID: user, intent: intent, accessToken: token)
                    }
                    guard validSend(generation: generation, token: token),
                          scenePhase != .background || mayContinueInBackground,
                          pilotCompanyID == companyID, pilotOrderID == orderID, pilotUserID == user else { return nil }
                    lastActivity = Date()
                    return "Asistente de prueba, caso ficticio. " + answer.respuesta
                } catch {
                    guard validSend(generation: generation, token: token),
                          scenePhase != .background || mayContinueInBackground,
                          pilotCompanyID == companyID, pilotOrderID == orderID, pilotUserID == user else { return nil }
                    if let failure = error as? BridgeClientError {
                        if failure == .unauthorized || failure == .contextMismatch { throw failure }
                        return failure.localizedDescription
                    }
                    return "No se pudo consultar la inteligencia artificial. Tus observaciones se conservan."
                }
            }
            // The detailed endpoint checks membership, OT, case and authenticated user itself.
            // Reading does not need a redundant company-list request before that check.
            if vivaQuery, let action = readingQuery {
                guard let companyID = selectedCompany, let orderID = pilotOrderID else { return "Selecciona una OT autorizada primero." }
                let token = pilotToken
                let detail = try await client.context(accessToken: token, companyID: companyID, orderID: orderID)
                guard validSend(generation: generation, token: token),
                      scenePhase != .background || mayContinueInBackground,
                      pilotCompanyID == companyID, pilotOrderID == orderID,
                      let user = pilotUserID, BridgeObservationReader.permits(context: detail, user: user, company: companyID, order: orderID),
                      let viva = detail.viva, let technicalCase = viva.caso else {
                    observationReader = nil
                    return "No se pudo verificar el caso de OT Viva para este usuario."
                }
                pilotCompanies = detail.empresas
                pilotOrders = detail.ordenes
                lastActivity = Date()
                if action == .list || action == .latest {
                    observationReader = BridgeObservationReader(user: detail.usuario, company: companyID, order: orderID, technicalCase: technicalCase.id, events: viva.eventos)
                }
                guard var reader = observationReader,
                      reader.matches(user: detail.usuario, company: companyID, order: orderID, technicalCase: technicalCase.id) else {
                    observationReader = nil
                    return "Cambió el contexto de la OT. Solicita nuevamente las observaciones."
                }
                guard let message = reader.read(action, fresh: viva.eventos) else {
                    observationReader = nil
                    return "La lista cambió. Solicita nuevamente las observaciones."
                }
                observationReader = reader
                return message
            }
            let response = try await client.context(accessToken: pilotToken, companyID: companyList || companySelect ? nil : selectedCompany)
            guard !Task.isCancelled, authorized, pilotGeneration == generation else { return nil }
            pilotCompanies = response.empresas
            lastActivity = Date()
            if companyList {
                return response.empresas.isEmpty ? "No tienes empresas autorizadas." : "Tus empresas son: " + response.empresas.map(\.nombre).joined(separator: ", ")
            }
            if companySelect {
                let matches = response.empresas.filter {
                    let name = $0.nombre.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es-CL"))
                    let first = name.split(separator: " ").first.map(String.init) ?? name
                    return words.contains(first)
                }
                guard matches.count == 1, let company = matches.first else { return "Indica una empresa autorizada por su nombre." }
                let orders = try await client.context(accessToken: pilotToken, companyID: company.id)
                guard !Task.isCancelled, authorized, pilotGeneration == generation else { return nil }
                pilotCompanies = orders.empresas
                pilotCompanyID = company.id
                pilotOrderID = nil
                pilotOrders = orders.ordenes
                pilotStatus = "OT autorizadas: " + String(orders.ordenes.count)
                return "Empresa seleccionada: " + company.nombre + ". Tienes " + String(orders.ordenes.count) + " órdenes autorizadas."
            }
            guard selectedCompany != nil else { return "Selecciona primero una empresa." }
            pilotOrders = response.ordenes
            if !pilotOrders.contains(where: { $0.id == pilotOrderID }) { pilotOrderID = nil }
            if orderSelect {
                let numbers = ["uno":"1","una":"1","dos":"2","tres":"3","cuatro":"4","cinco":"5","seis":"6","siete":"7","ocho":"8","nueve":"9","diez":"10"]
                let candidates = words.compactMap { Int($0).map(String.init) ?? numbers[$0] }
                guard candidates.count == 1, let folio = candidates.first,
                      let order = pilotOrders.first(where: { $0.folio == folio }) else { return "No encontré una OT autorizada con ese número." }
                pilotOrderID = order.id
                return "Seleccionada OT " + order.folio + ", " + (order.titulo ?? "")
            }
            if orderList && !vivaQuery {
                return pilotOrders.isEmpty ? "No tienes órdenes autorizadas." : "Órdenes disponibles: " + pilotOrders.prefix(10).map { "OT " + $0.folio + ", " + ($0.titulo ?? "") }.joined(separator: ". ")
            }
            guard let company = pilotCompanies.first(where: { $0.id == selectedCompany }),
                  let order = pilotOrders.first(where: { $0.id == pilotOrderID }) else { return "Selecciona una OT autorizada primero." }
            let label = company.nombre + ", OT " + order.folio + ", " + (order.titulo ?? "")
            if vivaQuery {
                let detail = try await client.context(accessToken: pilotToken, companyID: company.id, orderID: order.id)
                guard !Task.isCancelled, authorized, pilotGeneration == generation, pilotCompanyID == company.id, pilotOrderID == order.id else { return nil }
                guard detail.usuario == pilotUserID,
                      let viva = detail.viva, let technicalCase = viva.caso else {
                    observationReader = nil
                    return "No se pudo verificar el caso de OT Viva para este usuario."
                }
                let summary = vivaSummary && !vivaTime && !vivaSession && !vivaEvents
                var answer = summary ? "OT " + order.folio + ". " + technicalCase.titulo + ". " : ""
                if vivaSession || summary {
                    answer += viva.sesion == nil ? "No hay una sesión técnica activa. " : "Hay una sesión técnica activa. "
                }
                if vivaTime || summary {
                    if let activeSession = viva.sesion {
                        let formatter = ISO8601DateFormatter()
                        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
                        var start = formatter.date(from: activeSession.iniciado_at)
                        if start == nil {
                            formatter.formatOptions = [.withInternetDateTime]
                            start = formatter.date(from: activeSession.iniciado_at)
                        }
                        if let start {
                            let minutes = max(0, Int(Date().timeIntervalSince(start) / 60))
                            answer += "Han transcurrido " + String(minutes / 60) + " horas y " + String(minutes % 60) + " minutos desde el inicio de la sesión. "
                        } else { answer += "No pude interpretar la hora de inicio. " }
                    } else if !summary && !vivaSession { answer += "No hay una sesión activa para calcular el tiempo. " }
                }
                if vivaEvents || summary {
                    if viva.eventos.isEmpty { answer += "No hay antecedentes registrados." }
                    else {
                        let count = BridgeObservationReader.observations(in: viva.eventos).count
                        answer += "Hay " + String(count) + " observaciones recientes disponibles. Di leer observaciones para escucharlas una a una."
                        if let event = viva.eventos.first {
                            answer += " Último antecedente: " + String(BridgeObservationText.cleaned(event.texto_depurado ?? event.texto_original).prefix(400))
                        }
                    }
                }
                return answer
            }
            if current { return label }
            if dictation {
                if observationBinding != nil && !observationSubmitted && !voice.lastObservation.isEmpty {
                    return "Hay una observación pendiente. Confírmala o descártala primero."
                }
                let detail = try await client.context(accessToken: pilotToken, companyID: company.id, orderID: order.id)
                guard !Task.isCancelled, authorized, pilotGeneration == generation, pilotCompanyID == company.id, pilotOrderID == order.id else { return "Contexto interrumpido." }
                guard let viva = detail.viva, let technicalCase = viva.caso, let active = viva.sesion else { return "No hay sesión técnica activa para registrar observaciones." }
                observationBinding = PilotObservationBinding(id: UUID(), empresa_id: company.id, ot_id: order.id, caso_id: technicalCase.id, sesion_id: active.id, usuario: detail.usuario)
                offlineScope = observationBinding
                offlineScopeUntil = Date().addingTimeInterval(1800)
                if let binding = observationBinding {
                    retainedOfflineContext = PilotOfflineContext(binding: binding, label: label, expires: offlineScopeUntil)
                }
                observationSubmitted = false
                observationContext = label
                return nil
            }
            return nil
        } catch {
            guard !Task.isCancelled, pilotGeneration == generation else { return nil }
            let networkCodes: Set<URLError.Code> = [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed]
            if dictation, authorized, registered, bluetoothOutput,
               let networkError = error as? URLError, networkCodes.contains(networkError.code),
               let scope = offlineScope, Date() < offlineScopeUntil,
               scope.empresa_id == pilotCompanyID, scope.ot_id == pilotOrderID {
                observationBinding = PilotObservationBinding(id: UUID(), empresa_id: scope.empresa_id, ot_id: scope.ot_id, caso_id: scope.caso_id, sesion_id: scope.sesion_id, usuario: scope.usuario)
                observationSubmitted = false
                observationContext = "Captura local · permisos pendientes de revalidación"
                return nil
            }
            observationReader = nil
            offlineScope = nil
            offlineScopeUntil = .distantPast
            retainedOfflineContext = nil
            pilotOrders = []
            pilotOrderID = nil
            pilotStatus = "No se pudieron verificar permisos. Actualiza la sesión."
            return "No pude verificar tus permisos. No se realizará ninguna operación."
        }
    }

    @MainActor
    private func restoreOfflineContext() {
        guard authorized, registered, bluetoothOutput, pilotToken.isEmpty, !voice.busy,
              let context = retainedOfflineContext, Date() < context.expires else {
            pilotStatus = "No hay autorización local vigente. Inicia sesión con internet."
            return
        }
        offlineLocalMode = true
        pilotCompanyID = context.binding.empresa_id
        pilotOrderID = context.binding.ot_id
        offlineScope = context.binding
        offlineScopeUntil = context.expires
        pilotStatus = context.label + " · modo local"
        lastActivity = Date()
    }

    @MainActor
    private func restoreOfflineDraft() {
        guard authorized, registered, bluetoothOutput, offlineLocalMode, !voice.busy,
              let context = retainedOfflineContext, Date() < context.expires else { return }
        guard observationBinding == nil || observationSubmitted || voice.lastObservation.isEmpty else {
            pendingStatus = "Primero confirma o descarta el borrador actual."
            return
        }
        do {
            guard let draft = try interruptedDraft ?? PilotInterruptedStore.read(),
                  draft.binding.usuario == context.binding.usuario,
                  draft.binding.empresa_id == context.binding.empresa_id,
                  draft.binding.ot_id == context.binding.ot_id,
                  draft.binding.caso_id == context.binding.caso_id,
                  draft.binding.sesion_id == context.binding.sesion_id else {
                pilotStatus = "No hay dictado recuperable para esta autorización local."
                return
            }
            if try PilotPendingStore.read(id: draft.binding.id) != nil {
                pilotStatus = "Este dictado ya está en cola. Sincronízalo con internet."
                return
            }
            observationBinding = draft.binding
            observationSubmitted = false
            voice.restoreObservation(original: draft.original, cleaned: draft.cleaned)
            observationContext = "Dictado interrumpido recuperado localmente"
            pilotStatus = "Revisa y confirma el texto recuperado."
        } catch { pilotStatus = "No pude leer el dictado local." }
    }

    @MainActor
    private func restoreInterruptedDraft() async {
        guard authorized, registered, bluetoothOutput, !pilotToken.isEmpty, !voice.busy,
              !observationSendBusy, pilotRequest == nil,
              let company = pilotCompanyID, let order = pilotOrderID,
              let url = URL(string: pilotServer), url.scheme == "https",
              url.host == "rmsic-finanzas-app-git-f-b8ee4d-rmendozalejandro-3746s-projects.vercel.app",
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/" else { return }
        guard observationBinding == nil || observationSubmitted || voice.lastObservation.isEmpty else {
            pendingStatus = "Primero confirma o descarta el borrador actual."
            return
        }
        let generation = pilotGeneration
        let session = URLSession(configuration: .ephemeral, delegate: PilotNoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        do {
            guard let pending = try interruptedDraft ?? PilotInterruptedStore.read() else {
                pendingStatus = "No hay dictado interrumpido."
                return
            }
            let client = try BridgeCompanyClient(baseURL: url, session: session)
            let context = try await client.context(accessToken: pilotToken, companyID: company, orderID: order)
            guard authorized, registered, bluetoothOutput, pilotGeneration == generation,
                  pilotCompanyID == company, pilotOrderID == order, !voice.busy,
                  pending.binding.empresa_id == company, pending.binding.ot_id == order,
                  context.usuario == pending.binding.usuario, context.viva?.caso?.id == pending.binding.caso_id else {
                return
            }
            if try PilotPendingStore.read(id: pending.binding.id) != nil {
                try PilotInterruptedStore.remove(id: pending.binding.id)
                interruptedDraft = nil
                interruptedStatus = ""
                pendingStatus = "Este dictado ya está confirmado en cola. Se sincronizará con una sesión válida."
                return
            }
            observationBinding = pending.binding
            observationSubmitted = false
            voice.restoreObservation(original: pending.original, cleaned: pending.cleaned)
            observationContext = "Dictado interrumpido recuperado"
            pendingStatus = "Revisa el texto y confirma o descarta la observación. No se envió automáticamente."
        } catch {
            if authorized, pilotGeneration == generation { pendingStatus = "No pude recuperar el dictado. Verifica conexión y permisos." }
        }
    }

    // Only confirmed on-disk payloads are eligible; never read the active voice draft.
    @MainActor
    private func synchronizePendingObservations() async {
        guard Date() >= nextSyncAttempt, !syncNeedsLogin, authorized, registered, bluetoothOutput,
              canSyncNow, !offlineLocalMode, !pilotToken.isEmpty,
              let user = pilotUserID, pilotRequest == nil, !observationSendBusy,
              let url = pilotObservationURL else { return }
        nextSyncAttempt = Date().addingTimeInterval(30)
        let generation = pilotGeneration
        let token = pilotToken
        observationSendBusy = true
        defer { observationSendBusy = false }
        var sent = 0
        var retained = 0
        defer {
            if validSend(generation: generation, token: token) {
                if sent > 0 { voice.enqueueSyncNotice(sent) }
                if sent > 0 || retained > 0 {
                    pendingStatus = "Sincronizadas: " + String(sent) + " · No confirmadas en este intento: " + String(retained)
                }
            }
        }
        do {
            let queue = try PilotPendingStore.all().filter { BridgePendingPolicy.belongsToUser($0.binding, user: user) }
            guard !queue.isEmpty else { return }
            let session = URLSession(configuration: .ephemeral, delegate: PilotNoRedirect(), delegateQueue: nil)
            defer { session.finishTasksAndInvalidate() }
            for pending in queue {
                guard validSend(generation: generation, token: token), canSyncNow else { return }
                do {
                    try await sendConfirmedPending(pending, url: url, session: session, token: token, generation: generation, automatic: true)
                    try PilotPendingStore.remove(id: pending.binding.id)
                    sent += 1
                } catch BridgeClientError.unauthorized {
                    retained += 1
                    // No further POSTs until a fresh authenticated login.
                    if validSend(generation: generation, token: token) {
                        syncNeedsLogin = true
                        pilotStatus = "Sesión vencida. Al terminar el dictado, cierra sesión e inicia nuevamente. Tus observaciones siguen protegidas."
                    }
                    return
                } catch BridgeClientError.forbidden {
                    retained += 1
                } catch BridgePendingError.contextMismatch {
                    retained += 1
                } catch BridgePendingError.conflict {
                    retained += 1
                } catch {
                    // Transport/unknown failures: stop the batch, preserve all remaining items.
                    retained += 1
                    return
                }
            }
        } catch {
            retained += 1
        }
    }

    private var canSyncNow: Bool { scenePhase == .active || mayContinueInBackground }

    private var pilotObservationURL: URL? {
        guard let url = URL(string: pilotServer), url.scheme == "https",
              url.host == "rmsic-finanzas-app-git-f-b8ee4d-rmendozalejandro-3746s-projects.vercel.app",
              url.user == nil, url.password == nil, url.port == nil, url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/" else { return nil }
        return url
    }

    private func handlePilotText(_ text: String) async -> String? {
        await handlePilotQuestion(wav: nil, text: text)
    }

    private func handlePilotAudio(_ wav: Data) async -> String? {
        await handlePilotQuestion(wav: wav, text: nil)
    }

    private func handlePilotQuestion(wav: Data?, text: String?) async -> String? {
        let textMode = text != nil && wav == nil
        guard (textMode ? voice.isPilotTextTrial : voice.isPilotAudioTrial) else { return nil }
        guard openPilotQuestions, (scenePhase == .active || (textMode && mayContinueInBackground)), !offlineLocalMode, pilotRequest == nil,
              let company = pilotCompanyID, let order = pilotOrderID, let user = pilotUserID,
              BridgeOpenPilotQuestion.matchesScope(companyID: company, orderID: order),
              let url = pilotObservationURL else { return "Piloto ficticio no autorizado." }
        let generation = pilotGeneration
        let token = pilotToken
        guard validSend(generation: generation, token: token) else { return nil }
        pilotAppleTranscript = voice.lastCommand
        pilotCloudTranscript = ""
        let retainContext = voice.pilotVoiceMode && pilotKeepContext
        let previous = retainContext ? pilotPriorTurn : nil
        pilotPriorTurn = nil // a failed or cancelled send must not retain old context
        // The synthetic case is fixed. The POST independently verifies auth,
        // scope, capability, fixture and quota; avoid a duplicate GET round trip.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = BridgePilotVoiceControl.responseBudgetSeconds
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration, delegate: PilotNoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        do {
            let client = try BridgeAssistantClient(baseURL: url, session: session)
            let recognized: String
            let answer: String
            if let wav {
                let reply = try await client.askPilotAudio(orderID: order, companyID: company, caseID: BridgeOpenPilotQuestion.vivaCase,
                    userID: user, wav: wav, consent: true, accessToken: token, priorTurn: previous, contextConsent: retainContext)
                recognized = reply.transcripcion
                answer = reply.respuesta
            } else if let text {
                let reply = try await client.askPilotConfirmedText(orderID: order, companyID: company, caseID: BridgeOpenPilotQuestion.vivaCase,
                    userID: user, question: text, consent: true, accessToken: token, priorTurn: previous, contextConsent: retainContext)
                recognized = text
                answer = reply.respuesta
            } else { return nil }
            guard validSend(generation: generation, token: token), (scenePhase == .active || (textMode && mayContinueInBackground)),
                  openPilotQuestions, pilotCompanyID == company, pilotOrderID == order, pilotUserID == user else { return nil }
            if !textMode { pilotCloudTranscript = recognized }
            if retainContext && voice.pilotVoiceMode && pilotKeepContext {
                pilotPriorTurn = BridgePilotPriorTurn(question: recognized, answer: answer)
            }
            lastActivity = Date()
            return answer
        } catch {
            guard validSend(generation: generation, token: token), (scenePhase == .active || (textMode && mayContinueInBackground)) else { return nil }
            if let failure = error as? BridgeClientError { return failure.localizedDescription }
            if (error as? URLError)?.code == .timedOut { return BridgePilotVoiceControl.timeoutMessage }
            return textMode ? "Consulta de OT Viva no disponible. No se reintentará el envío. Puedes iniciar otra consulta." : "Transcripción de OT Viva no disponible. No se reintentará el envío; puedes usar la escucha local."
        }
    }

    @MainActor
    private func validSend(generation: UUID, token: String) -> Bool {
        !Task.isCancelled && authorized && registered && bluetoothOutput &&
        pilotGeneration == generation && !token.isEmpty && pilotToken == token && !offlineLocalMode
    }

    @MainActor
    private func sendConfirmedPending(_ pending: PilotPendingObservation, url: URL, session: URLSession,
                                      token: String, generation: UUID, automatic: Bool) async throws {
        let binding = pending.binding
        guard validSend(generation: generation, token: token),
              !automatic || canSyncNow else { throw CancellationError() }
        let client = try BridgeCompanyClient(baseURL: url, session: session)
        let context = try await client.context(accessToken: token, companyID: binding.empresa_id, orderID: binding.ot_id)
        guard validSend(generation: generation, token: token),
              !automatic || canSyncNow else { throw CancellationError() }
        // The existing server also checks the original session; it can acknowledge an
        // already saved UUID even if the session has subsequently closed.
        guard BridgePendingPolicy.matches(binding, context: context) else { throw BridgePendingError.contextMismatch }
        var request = URLRequest(url: url.appendingPathComponent("api/bridge/observacion"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(PilotObservationBody(id: binding.id, empresa_id: binding.empresa_id, ot_id: binding.ot_id, caso_id: binding.caso_id, sesion_id: binding.sesion_id, texto: pending.original, texto_depurado: pending.cleaned))
        let (data, response) = try await session.data(for: request)
        guard validSend(generation: generation, token: token),
              !automatic || canSyncNow else { throw CancellationError() }
        guard let http = response as? HTTPURLResponse else { throw BridgeClientError.invalidResponse }
        try BridgePendingPolicy.validateReceipt(status: http.statusCode, data: data, id: binding.id)
    }

    @MainActor
    private func savePilotObservation() async -> String {
        guard authorized, registered, bluetoothOutput, (!pilotToken.isEmpty || offlineLocalMode),
              let binding = observationBinding, binding.empresa_id == pilotCompanyID, binding.ot_id == pilotOrderID else {
            return "No hay una observación vinculada a esta OT."
        }
        if observationSubmitted {
            do { if try PilotPendingStore.read(id: binding.id) == nil { return "La observación ya está guardada." } } catch { return "No pude comprobar el respaldo local." }
        }
        let original = voice.originalObservation
        let text = BridgeObservationText.cleaned(voice.lastObservation)
        guard !original.isEmpty, original.count <= 4000, !text.isEmpty, text.count <= 4000 else { return "No hay texto válido para guardar." }
        if offlineLocalMode {
            guard let context = retainedOfflineContext, Date() < context.expires,
                  context.binding.usuario == binding.usuario, context.binding.empresa_id == binding.empresa_id,
                  context.binding.ot_id == binding.ot_id, context.binding.caso_id == binding.caso_id,
                  context.binding.sesion_id == binding.sesion_id else { return "Autorización local vencida. Conserva el dictado y revalida con internet." }
        }
        let payload: PilotPendingObservation
        do {
            if let existing = try PilotPendingStore.read(id: binding.id) {
                guard existing.binding.id == binding.id, existing.binding.usuario == binding.usuario,
                      existing.binding.empresa_id == binding.empresa_id, existing.binding.ot_id == binding.ot_id,
                      existing.binding.caso_id == binding.caso_id, existing.binding.sesion_id == binding.sesion_id else {
                    return "Existe otro envío pendiente. No se sobrescribirá."
                }
                payload = existing
            } else {
                payload = PilotPendingObservation(binding: binding, original: original, cleaned: text)
                try PilotPendingStore.write(payload)
            }
        } catch { return "No pude proteger el respaldo local. No se enviará la observación." }
        observationSubmitted = true
        do { try PilotInterruptedStore.remove(id: binding.id) } catch { interruptedStatus = "Observación en cola; no pude retirar copia del dictado interrumpido." }
        if interruptedDraft?.binding.id == binding.id { interruptedDraft = nil }
        if offlineLocalMode { return "Observación conservada en cola local. Puedes iniciar otra observación." }
        guard !observationSendBusy, !syncNeedsLogin else {
            return "Observación confirmada en cola. Se enviará con una sesión válida; puedes continuar."
        }
        guard let url = pilotObservationURL else { return "Observación conservada localmente. Servidor piloto no disponible." }
        observationSendBusy = true
        defer { observationSendBusy = false }
        let generation = pilotGeneration
        let token = pilotToken
        let session = URLSession(configuration: .ephemeral, delegate: PilotNoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        do {
            try await sendConfirmedPending(payload, url: url, session: session, token: token, generation: generation, automatic: false)
            do { try PilotPendingStore.remove(id: binding.id) }
            catch { return "Observación guardada. No pude retirar el respaldo local; el reintento no duplicará el registro." }
            return "Observación guardada en OT Viva."
        } catch BridgeClientError.unauthorized {
            if validSend(generation: generation, token: token) {
                syncNeedsLogin = true
                pilotStatus = "Sesión vencida. Al terminar el dictado, cierra sesión e inicia nuevamente. Tus observaciones siguen protegidas."
            }
            return "Observación conservada en cola. Inicia sesión nuevamente cuando termines."
        } catch {
            if validSend(generation: generation, token: token) { nextSyncAttempt = .distantPast }
            return "Observación conservada en la cola local. Se reintentará con internet y sesión válida."
        }
    }

    @MainActor
    private func signInPilot() {
        guard authorized, pilotRequest == nil,
              let url = URL(string: pilotServer),
              url.scheme == "https",
              let host = url.host,
              host == "rmsic-finanzas-app-git-f-b8ee4d-rmendozalejandro-3746s-projects.vercel.app",
              url.user == nil, url.password == nil, url.port == nil,
              url.query == nil, url.fragment == nil,
              url.path.isEmpty || url.path == "/" else {
            pilotStatus = "Utiliza la URL HTTPS del despliegue Preview de RMSIC."
            return
        }
        guard pilotEmail.lowercased() == "piloto@tralixia.example" else {
            pilotStatus = "Utiliza solamente la cuenta ficticia del piloto."
            return
        }
        guard !offlineLocalMode || observationBinding == nil || observationSubmitted || voice.lastObservation.isEmpty else {
            pilotStatus = "Confirma o descarta el borrador antes de iniciar sesión."
            return
        }
        let generation = UUID()
        pilotGeneration = generation
        let email = pilotEmail
        let password = pilotPassword
        pilotPassword = ""
        pilotStatus = "Iniciando sesión..."
        pilotRequest = Task { @MainActor in
            defer { if pilotGeneration == generation { pilotRequest = nil } }
            do {
                var request = URLRequest(url: url.appendingPathComponent("api/bridge/login"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.setValue("no-store", forHTTPHeaderField: "Cache-Control")
                request.httpBody = try JSONEncoder().encode(["email": email, "password": password])
                let session = URLSession(configuration: .ephemeral, delegate: PilotNoRedirect(), delegateQueue: nil)
                defer { session.finishTasksAndInvalidate() }
                let (data, response) = try await session.data(for: request)
                guard let http = response as? HTTPURLResponse else { throw BridgeClientError.invalidResponse }
                guard http.statusCode == 200 else {
                    throw BridgeClientError.server(status: http.statusCode, message: "No se pudo iniciar sesión en el piloto. HTTP " + String(http.statusCode))
                }
                let login = try JSONDecoder().decode(PilotLoginReply.self, from: data)
                guard !Task.isCancelled, authorized, pilotGeneration == generation else { return }
                let client = try BridgeCompanyClient(baseURL: url, session: session)
                let result = try await client.context(accessToken: login.access_token)
                guard !Task.isCancelled, authorized, pilotGeneration == generation else { return }
                offlineLocalMode = false
                retainedOfflineContext = nil
                observationBinding = nil
                observationSubmitted = false
                voice.clearPilotObservation()
                pilotCompanyID = nil
                pilotOrderID = nil
                pilotOrders = []
                pilotToken = login.access_token
                pilotUserID = result.usuario
                nextSyncAttempt = .distantPast
                syncNeedsLogin = false
                pilotCompanies = result.empresas
                pilotStatus = "Selecciona una empresa."
                lastActivity = Date()
            } catch {
                guard !Task.isCancelled, pilotGeneration == generation else { return }
                clearPilotContext()
                pilotStatus = error.localizedDescription
            }
        }
    }

    @MainActor
    private func loadPilotContext(company: UUID?) {
        guard authorized, pilotRequest == nil,
              let url = URL(string: pilotServer),
              let host = url.host,
              host.hasPrefix("rmsic-finanzas-app-"),
              host.hasSuffix(".vercel.app"),
              url.path.isEmpty || url.path == "/" else {
            pilotStatus = "Utiliza la URL del despliegue Preview de RMSIC."
            return
        }
        let generation = UUID()
        pilotGeneration = generation
        observationReader = nil
        let token = pilotToken
        pilotOrders = []
        pilotOrderID = nil
        pilotCompanyID = nil
        pilotStatus = "Consultando permisos..."
        pilotRequest = Task { @MainActor in
            defer { if pilotGeneration == generation { pilotRequest = nil } }
            do {
                let session = URLSession(configuration: .ephemeral, delegate: PilotNoRedirect(), delegateQueue: nil)
                defer { session.finishTasksAndInvalidate() }
                let client = try BridgeCompanyClient(baseURL: url, session: session)
                let result = try await client.context(accessToken: token, companyID: company)
                guard !Task.isCancelled, authorized, pilotGeneration == generation else { return }
                pilotCompanies = result.empresas
                pilotOrders = result.ordenes
                pilotCompanyID = company
                pilotStatus = company == nil ? "Selecciona una empresa." : "OT autorizadas: " + String(result.ordenes.count)
                lastActivity = Date()
            } catch {
                guard !Task.isCancelled, pilotGeneration == generation else { return }
                clearPilotContext()
                pilotStatus = error.localizedDescription
            }
        }
    }

    @MainActor
    private func authenticate() async {
        guard !authenticating, registered, bluetoothOutput, scenePhase == .active else { return }
        let context = LAContext()
        context.localizedFallbackTitle = ""
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error), context.biometryType == .faceID else {
            securityStatus = "Face ID no disponible o no configurado"
            return
        }
        authenticationContext = context
        authenticating = true
        securityStatus = "Verificando identidad"
        let success = (try? await context.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: "Autorizar asistencia local de Tralixia")) == true
        guard authenticationContext === context else { return }
        authenticationContext = nil
        authenticating = false
        guard success, registered, bluetoothOutput, scenePhase != .background else {
            lockAccess()
            securityStatus = "Identidad no verificada"
            return
        }
        if pilotResumeUntil != nil {
            await revalidateInterruptedPilot()
            return
        }
        lastActivity = Date()
        authorizationUntil = Date().addingTimeInterval(14400)
        securityStatus = "Autorizado por Face ID"
    }

    @MainActor
    private func revalidateInterruptedPilot() async {
        // Face ID may return just before SwiftUI reports .active.
        authenticating = true
        let initialGeneration = pilotGeneration
        for _ in 0..<8 {
            if scenePhase == .active { break }
            guard pilotGeneration == initialGeneration, pilotResumeUntil != nil else { return }
            do { try await Task.sleep(for: .milliseconds(150)) } catch { lockAccess(); return }
        }
        guard pilotGeneration == initialGeneration else { return }
        guard let deadline = pilotResumeUntil, Date() < deadline, scenePhase == .active,
              let company = pilotCompanyID, let order = pilotOrderID, let user = pilotUserID,
              BridgeOpenPilotQuestion.matchesScope(companyID: company, orderID: order),
              !pilotToken.isEmpty, registered, bluetoothOutput, let url = pilotObservationURL else {
            lockAccess()
            return
        }
        let generation = pilotGeneration
        let token = pilotToken
        authenticating = true
        securityStatus = "Revalidando sesión piloto"
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForResource = 20
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration, delegate: PilotNoRedirect(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        do {
            let client = try BridgeAssistantClient(baseURL: url, session: session)
            let result = try await client.validatePilotContext(orderID: order, companyID: company, userID: user, accessToken: token)
            guard !Task.isCancelled, pilotGeneration == generation, pilotResumeUntil == deadline,
                  Date() < deadline, registered, bluetoothOutput, scenePhase == .active,
                  pilotToken == token, pilotCompanyID == company, pilotOrderID == order, pilotUserID == user,
                  result.casoId == BridgeOpenPilotQuestion.vivaCase else {
                if pilotGeneration == generation { lockAccess() }
                return
            }
            // Face ID was successful and the same server-authorized case is
            // still valid. Do not resume capture or prior consent automatically.
            pilotResumeUntil = nil
            pilotInterruptionConfirmed = false
            authenticating = false
            lastActivity = Date()
            authorizationUntil = Date().addingTimeInterval(14400)
            securityStatus = "Autorizado por Face ID"
            pilotStatus = "Sesión recuperada. Activa consultas abiertas e inicia el piloto."
        } catch {
            if pilotGeneration == generation {
                lockAccess()
                securityStatus = "Sesión no recuperada. Autoriza e inicia sesión nuevamente."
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

@MainActor
final class BridgeVoiceLab: ObservableObject {
    @Published private(set) var status = "Lista"
    @Published private(set) var inputName = "Sin captura"
    @Published private(set) var transcript = ""
    @Published private(set) var lastCommand = ""
    @Published private(set) var reply = ""
    @Published private(set) var busy = false
    @Published private(set) var listening = false

    @Published private(set) var dictating = false
    @Published private(set) var lastObservation = ""
    @Published private(set) var lastLatency: BridgeVoiceLatencySnapshot?
    private var latencyTrace: BridgeVoiceLatencyTrace?
    private var measuredUtterance: ObjectIdentifier?
    private lazy var timingDelegate = BridgeSpeechTimingDelegate { [weak self] id, time in
        Task { @MainActor [weak self] in
            guard let self, self.measuredUtterance == id else { return }
            self.latencyTrace?.startedAt = time
            self.lastLatency = self.latencyTrace?.snapshot
            self.measuredUtterance = nil
        }
    }
    private var observationParts: [String] = []
    private var dictationPartial = ""
    private var pauseMs = 3500
    private var adaptivePacing = true
    private var openQuestions = false
    @Published private(set) var isPilotAudioTrial = false
    @Published private(set) var hasPendingPilotQuestion = false
    private var pendingPilotAudio: Data?
    @Published private(set) var isPilotTextTrial = false
    private var pendingPilotText: String?
    private var pilotTextHandler: (@MainActor (String) async -> String?)?
    @Published private(set) var pilotVoiceMode = false
    @Published private(set) var pilotControlStatus = "Sin comando local"
    var canManuallyStartPilotQuestion: Bool {
        BridgePilotVoiceControl.canManuallyStart(pilotVoiceMode: pilotVoiceMode, phase: pilotPhase,
            listening: listening, endingControl: pilotEndingControl)
    }
    private var pilotPhase: BridgePilotVoiceControl.Phase = .question
    private var pilotHistoryConsent = false
    private var pilotAudioHandler: (@MainActor (Data) async -> String?)?
    private var pilotResponseTimeout: Task<Void, Never>?
    var canManuallyConfirmPilotQuestion: Bool {
        BridgePilotVoiceControl.canManuallyConfirm(pilotVoiceMode: pilotVoiceMode, phase: pilotPhase,
            pending: hasPendingPilotQuestion, listening: listening, endingControl: pilotEndingControl,
            unexpired: Date() < pilotPendingDeadline)
    }
    private var pilotPendingID: UUID?
    private var pilotPendingDeadline = Date.distantPast
    private var pilotPendingExpiryTask: Task<Void, Never>?
    private var pilotQuestionTrace: BridgeVoiceLatencyTrace?
    private var pilotControlFinal = false
    private var pilotEndingControl = false
    private var isPilotControlTurn: Bool {
        pilotVoiceMode && (pilotPhase == .waiting || pilotPhase == .confirming)
    }
    private let engine = AVAudioEngine()
    private let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "es-CL"))
    private let speaker = AVSpeechSynthesizer()
    private var pendingSyncNotice = 0
    private var recognition: SFSpeechRecognitionTask?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var tapInstalled = false
    private var captureGate = BridgeCaptureGate()
    private var sessionConfigured = false
    private var generation = UUID()
    private var timer: Task<Void, Never>?
    private var endpointTimer: Task<Void, Never>?
    private var routeMonitor: Task<Void, Never>?
    private var replyMonitor: Task<Void, Never>?
    private var continuous = false
    private var commandTask: Task<Void, Never>?
    private var commandHandler: (@MainActor (String) async -> String?)?
    private var conversationDeadline = Date.distantPast
    private var silentRetries = 0
    private var restartTask: Task<Void, Never>?
    private var conversationLimit: TimeInterval { continuous ? 1800 : 120 }

    func start(continuous: Bool = false, pauseMs: Int = 3500, adaptive: Bool = true, dictation: Bool = false, openQuestions: Bool = false, pilotAudio: Bool = false, pilotText: Bool = false, pilotVoiceConsent: Bool = false, pilotHistoryConsent: Bool = false, pilotAudioHandler: (@MainActor (Data) async -> String?)? = nil, pilotTextHandler: (@MainActor (String) async -> String?)? = nil, commandHandler: (@MainActor (String) async -> String?)? = nil) {
        guard !busy else { return }
        isPilotAudioTrial = pilotAudio && !dictation
        isPilotTextTrial = pilotText && !pilotAudio && !dictation && pilotVoiceConsent && pilotTextHandler != nil
        pilotVoiceMode = (isPilotAudioTrial && pilotVoiceConsent && pilotAudioHandler != nil) || isPilotTextTrial
        self.continuous = (isPilotAudioTrial || isPilotTextTrial) ? pilotVoiceMode : continuous
        pilotPhase = pilotVoiceMode ? .waiting : .question
        pilotControlStatus = "Sin comando local"
        self.pilotHistoryConsent = pilotVoiceMode && pilotHistoryConsent
        self.pilotAudioHandler = isPilotAudioTrial && pilotVoiceMode ? pilotAudioHandler : nil
        self.pilotTextHandler = isPilotTextTrial ? pilotTextHandler : nil
        discardPendingPilotQuestion()
        self.commandHandler = commandHandler
        self.pauseMs = min(6000, max(1800, pauseMs))
        self.adaptivePacing = adaptive
        self.openQuestions = openQuestions
        lastLatency = nil
        speaker.delegate = timingDelegate
        dictating = dictation
        if dictation {
            observationParts = []
            rawObservationParts = []
            dictationPartial = ""
            lastObservation = ""
        }
        silentRetries = 0
        conversationDeadline = Date().addingTimeInterval((dictation || pilotVoiceMode) ? 300 : conversationLimit)
        stopReply()
        busy = true
        transcript = ""
        reply = ""
        status = "Solicitando permisos"
        let token = UUID()
        generation = token
        Task { [weak self] in
            guard let self else { return }
            let speechAllowed = await Self.requestSpeechPermission()

            guard generation == token else { return }
            guard speechAllowed else { fail("Permiso de reconocimiento no autorizado"); return }
            status = "Solicitando permiso de micrófono"
            let micAllowed = await AVAudioApplication.requestRecordPermission()
            guard generation == token else { return }
            guard micAllowed else { fail("Permiso de micrófono no autorizado"); return }
            status = "Configurando micrófono Bluetooth"
            do { try begin(token: token) } catch { fail(error.localizedDescription) }
        }
    }

    // Speech authorization completes on an arbitrary system queue.
    // Do not inherit MainActor isolation in that callback.
    private nonisolated static func requestSpeechPermission() async -> Bool {
        await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            SFSpeechRecognizer.requestAuthorization { @Sendable result in
                continuation.resume(returning: result == .authorized)
            }
        }
    }

    private func begin(token: UUID) throws {
        guard Date() < conversationDeadline else { fail("Tiempo máximo de conversación alcanzado"); return }
        guard let recognizer, recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            fail("Reconocimiento local es-CL no disponible en este dispositivo")
            return
        }
        let session = AVAudioSession.sharedInstance()
        if !sessionConfigured {
            try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.allowBluetoothHFP])
            try session.setActive(true)
            sessionConfigured = true
        }
        guard let port = session.availableInputs?.first(where: { $0.portType == .bluetoothHFP }) else {
            fail("Micrófono Bluetooth desconectado o no disponible")
            return
        }
        if !session.currentRoute.inputs.contains(where: { $0.uid == port.uid }) { try session.setPreferredInput(port) }
        guard session.currentRoute.inputs.contains(where: { $0.uid == port.uid }) else {
            fail("iOS no seleccionó el micrófono Bluetooth. Intenta nuevamente.")
            return
        }
        inputName = port.portName
        if isPilotAudioTrial && pilotVoiceMode {
            // Re-prime only the foreground synthetic trial between turns.
            // Do not carry a possibly stale Bluetooth input tap across TTS.
            captureGate.set(nil)
            engine.stop()
            if tapInstalled {
                engine.inputNode.removeTap(onBus: 0)
                tapInstalled = false
            }
            engine.reset()
        }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.requiresOnDeviceRecognition = true
        req.shouldReportPartialResults = true
        req.contextualStrings = ["Tralixia", "RMSIC", "OT Viva", "Mespack", "Finalizar conversación", "Iniciar observación técnica", "Finalizar observación", "Confirmar observación", "Descartar observación", "Orden de trabajo", "Contexto técnico", "Antecedentes", "Rodamiento", "Acople"]
        if isPilotControlTurn {
            req.contextualStrings = ["Nueva consulta", "Enviar consulta", "Sí, autorizo", "Sí, envía la consulta", "No autorizo", "Descartar consulta", "Finalizar conversación"]
        }
        pilotControlFinal = false
        pilotEndingControl = false
        request = req
        let node = engine.inputNode
        let format = node.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            fail("Formato de entrada no disponible")
            return
        }
        captureGate.set(req, pilotRate: isPilotAudioTrial && pilotPhase == .question ? Int(format.sampleRate) : nil)
        if !tapInstalled {
            let gate = captureGate
            node.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in
                gate.append(buffer)
            }
            tapInstalled = true
        }
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
        listening = true
        measuredUtterance = nil
        latencyTrace = (dictating || isPilotControlTurn) ? nil : BridgeVoiceLatencyTrace(listeningAt: .now)
        if pilotVoiceMode {
            switch pilotPhase {
            case .waiting: status = (isPilotTextTrial ? "V85" : "V79") + " · listo, di Nueva consulta"
            case .question: status = (isPilotTextTrial ? "V85" : "V79") + " · formula tu pregunta ficticia"
            case .confirming: status = (isPilotTextTrial ? "V85" : "V79") + " · di Sí, autorizo o Enviar consulta"
            case .processing: fail("Consulta ficticia en procesamiento"); return
            }
        } else {
            status = dictating ? "Dictando observación. Di finalizar observación" : "Escuchando por Bluetooth"
        }
        recognition = recognizer.recognitionTask(with: req) { @Sendable [weak self] result, error in
            let text = result?.bestTranscription.formattedString
            let final = result?.isFinal ?? false
            let failed = error != nil
            Task { @MainActor [weak self] in
                guard let self, self.generation == token else { return }
                if let text, text != self.transcript {
                    self.transcript = text
                    if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        self.latencyTrace?.textChanged(at: .now)
                    }
                    self.scheduleEndpoint(token: token)
                }
                if self.isPilotControlTurn {
                    if final {
                        // A fresh final result is required; an earlier partial is never consent.
                        self.pilotControlFinal = text != nil
                        if text == nil { self.transcript = "" }
                        self.finish()
                    } else if failed {
                        self.handleUnverifiedPilotControl()
                    }
                    return
                }
                if self.dictating {
                    self.updateDictationDraft(self.transcript)
                    if self.isStopCommand(self.transcript, target: "conversacion") {
                        self.cancel()
                    } else if self.isStopCommand(self.transcript, target: "observacion") || self.hasObservationStopSuffix(self.transcript) {
                        self.finish()
                    } else if final {
                        self.rotateDictation()
                    } else if failed {
                        self.preserveObservation()
                        self.fail("Dictado interrumpido: texto parcial conservado")
                    }
                } else if final {
                    self.finish()
                } else if failed {
                    if self.isPilotAudioTrial || self.isPilotTextTrial { self.finish(); return }
                    if self.continuous && self.normalized(self.transcript).isEmpty {
                        self.resumeAfterSilence()
                    } else {
                        self.fail("Reconocimiento interrumpido")
                    }
                }
            }
        }
        timer = Task { [weak self] in
            guard let self else { return }
            do { try await Task.sleep(for: .seconds(self.dictating ? 45 : (self.isPilotAudioTrial && self.pilotPhase == .question ? 18 : 30))) } catch { return }
            guard self.generation == token else { return }
            if self.dictating && Date() < self.conversationDeadline { self.rotateDictation() }
            else { self.finish() }
        }
        let monitorInput = pilotVoiceMode
        let inputCheckDeadline = ContinuousClock.now.advanced(by: .seconds(3))
        routeMonitor = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                guard let self, self.generation == token else { return }
                if !AVAudioSession.sharedInstance().currentRoute.inputs.contains(where: { $0.uid == port.uid }) {
                    self.fail("Micrófono Bluetooth desconectado")
                    return
                }
                if monitorInput && !self.pilotEndingControl &&
                    ContinuousClock.now >= inputCheckDeadline && !self.captureGate.hasInputFrames() {
                    self.pilotControlStatus = "Sin muestras desde el micrófono Bluetooth"
                    self.fail("Micrófono sin audio. Inicia el piloto nuevamente.")
                    return
                }
            }
        }
    }

    // A stable partial result is a provisional endpoint, not proof of silence.
    // Use the latest partial text; the hard capture limit remains a fallback.
    private func scheduleEndpoint(token: UUID) {
        // Once endAudio is requested, wait for the final callback without
        // allowing another partial result to cancel the safety timeout.
        guard !pilotEndingControl else { return }
        endpointTimer?.cancel()
        guard !transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let delay = isPilotTextTrial
            ? BridgePilotVoiceControl.textEndpointMilliseconds(text: transcript, phase: pilotPhase, manual: pauseMs)
            : BridgeVoicePacing.endpointMilliseconds(text: transcript, dictating: dictating, adaptive: adaptivePacing, manual: pauseMs, openQuestions: openQuestions)
        endpointTimer = Task { [weak self] in
            guard let self else { return }
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            guard self.generation == token, self.listening else { return }
            if self.dictating { self.rotateDictation() } else { self.finish() }
        }
    }

    private func normalized(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es-CL"))
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
    }

    private func isStopCommand(_ raw: String, target: String) -> Bool {
        let words = normalized(raw).components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        let command = words.filter { !["tralixia", "por", "favor", "la", "el"].contains($0) }.joined(separator: " ")
        let verbs = ["finalizar", "finaliza", "finalice", "terminar", "termina", "termine", "detener", "deten", "detenga", "cerrar", "cierra", "cierre"]
        return verbs.contains { command == $0 + " " + target }
    }

    private func hasObservationStopSuffix(_ raw: String) -> Bool {
        BridgeObservationText.endsDictation(raw)
    }

    private func observationContent(_ raw: String) -> String {
        BridgeObservationText.cleaned(raw)
    }

    private func updateDictationDraft(_ raw: String) {
        let candidate = observationContent(raw)
        let key = normalized(candidate)
        let control = key.replacingOccurrences(of: #"^tralixia[\s,.:]*"#, with: "", options: .regularExpression)
        let prefixes = ["finaliza", "finalizar", "finalice", "termina", "terminar", "termine", "deten", "detener", "detenga", "cierra", "cerrar", "cierre"]
        if key.isEmpty || control.isEmpty || prefixes.contains(where: { control == $0 || control == $0 + " la" || control == $0 + " el" }) ||
            isStopCommand(raw, target: "conversacion") || isStopCommand(raw, target: "observacion") { return }
        if hasObservationStopSuffix(raw) { dictationPartial = candidate; return }
        if !dictationPartial.isEmpty && key.count < normalized(dictationPartial).count &&
            !key.hasPrefix(normalized(dictationPartial)) { return }
        dictationPartial = candidate
    }

    private var rawObservationParts: [String] = []
    var originalObservation: String { rawObservationParts.joined(separator: " ") }

    private func preserveObservation() {
        let captured = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        if !captured.isEmpty { rawObservationParts.append(captured) }
        updateDictationDraft(transcript)
        let part = dictationPartial
        if !part.isEmpty { observationParts.append(part) }
        lastObservation = observationContent(observationParts.joined(separator: " "))
        dictationPartial = ""
        transcript = ""
    }

    private func rotateDictation() {
        preserveObservation()
        cleanup(keepAudio: true)
        guard Date() < conversationDeadline else {
            cleanup()
            dictating = false
            status = "Límite de dictado alcanzado. Texto local conservado"
            return
        }
        busy = true
        do { try begin(token: generation) } catch { fail(error.localizedDescription) }
    }

    private func resumeAfterSilence() {
        guard continuous, !dictating, Date() < conversationDeadline else { fail("Tiempo máximo de conversación alcanzado"); return }
        silentRetries = min(silentRetries + 1, 8)
        cleanup(keepAudio: true)
        busy = true
        status = "En espera · reactivando escucha"
        let token = generation
        let delay = min(1000, 100 * silentRetries)
        restartTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
            guard let self, self.generation == token, !Task.isCancelled else { return }
            self.restartTask = nil
            self.transcript = ""
            do { try self.begin(token: token) } catch { self.fail(error.localizedDescription) }
        }
    }

    func finish() {
        guard listening else { return }
        if isPilotTextTrial || isPilotAudioTrial {
            if isPilotControlTurn { finishPilotControl(); return }
            guard pilotPhase == .question else { return }
            if isPilotTextTrial { finishPilotText() } else { finishPilotRecording() }
            return
        }
        let text = normalized(transcript)
        if text.isEmpty && continuous && !dictating && Date() < conversationDeadline {
            resumeAfterSilence()
            return
        }
        silentRetries = 0
        let wasDictating = dictating
        if !wasDictating { lastCommand = transcript }
        if wasDictating { preserveObservation() }
        var completedTrace = wasDictating ? nil : latencyTrace
        completedTrace?.endpointAt = .now
        cleanup(keepAudio: true)
        latencyTrace = completedTrace
        if wasDictating {
            dictating = false
            continuous = true
            conversationDeadline = Date().addingTimeInterval(conversationLimit)
            speakReply(lastObservation.isEmpty ? "No se capturó contenido técnico. Inicia otra observación e intenta nuevamente." : "Borrador: " + lastObservation + ". Di confirmar observación para guardar en el piloto, o descartar observación.")
            return
        }
        if isStopCommand(text, target: "conversacion") {
            continuous = false
            speakReply("Conversación finalizada.")
            return
        }
        if let handler = commandHandler, !text.isEmpty {
            busy = true
            status = "Verificando comando"
            let token = generation
            commandTask = Task { @MainActor [weak self] in
                let started = ContinuousClock.now
                self?.latencyTrace?.processingAt = started
                let answer = await handler(text)
                let ended = ContinuousClock.now
                guard let self, !Task.isCancelled, self.generation == token else { return }
                self.latencyTrace?.processedAt = ended
                self.commandTask = nil
                if let answer { self.speakReply(answer) }
                else { self.finishLocalCommand(text) }
            }
            return
        }
        finishLocalCommand(text)
    }

    /// The pilot has two strictly local control turns. End the request on a stable
    /// partial and require Apple's final transcript before doing anything.
    private func finishPilotControl() {
        guard isPilotControlTurn else { return }
        if !pilotControlFinal {
            guard !pilotEndingControl else { return }
            pilotEndingControl = true
            endpointTimer?.cancel()
            timer?.cancel()
            timer = nil
            captureGate.set(nil)
            request?.endAudio()
            let token = generation
            endpointTimer = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                guard let self, self.generation == token, self.isPilotControlTurn else { return }
                self.handleUnverifiedPilotControl()
            }
            return
        }

        let phase = pilotPhase
        let decision = BridgePilotVoiceControl.decide(transcript, phase: phase, finalized: pilotControlFinal)
        pilotControlStatus = decision == .ignore ? (transcript.isEmpty ? "Sin texto final" : "Texto final fuera de los comandos admitidos") : "Comando local reconocido"
        cleanup(keepAudio: true)
        transcript = ""
        switch decision {
        case .start:
            discardPendingPilotQuestion()
            pilotPhase = .question
            speakReply(isPilotTextTrial ? "Pregunta ahora." : "Adelante, formula tu pregunta ficticia.")
        case .send:
            guard phase == .confirming,
                  hasPendingPilotQuestion, Date() < pilotPendingDeadline else {
                discardPendingPilotQuestion()
                pilotPhase = .waiting
                speakReply("No hay una pregunta vigente para enviar.")
                return
            }
            if isPilotTextTrial { performConfirmedPilotText() }
            else if let handler = pilotAudioHandler { performConfirmedPilotAudio(handler: handler) }
            else { fail("Piloto no autorizado") }
        case .discard:
            discardPendingPilotQuestion()
            pilotPhase = .waiting
            speakReply("Pregunta descartada. Puedes iniciar otra.")
        case .stop:
            discardPendingPilotQuestion()
            continuous = false
            speakReply("Conversación finalizada.")
        case .ignore:
            continueAfterUnverifiedPilotControl(phase)
        }
    }

    private func handleUnverifiedPilotControl() {
        guard isPilotControlTurn else { return }
        let phase = pilotPhase
        let retryStart = phase == .waiting && BridgePilotVoiceControl.command(transcript) == .start
        pilotControlStatus = transcript.isEmpty ? "Sin texto reconocido" : "Texto parcial sin confirmación final"
        cleanup(keepAudio: true)
        transcript = ""
        if retryStart {
            // A partial can trigger a local clarification, never recording or consent.
            speakReply("No confirmé el comando. Repite Nueva consulta.")
        } else {
            continueAfterUnverifiedPilotControl(phase)
        }
    }

    private func continueAfterUnverifiedPilotControl(_ phase: BridgePilotVoiceControl.Phase) {
        if phase == .confirming {
            guard hasPendingPilotQuestion, Date() < pilotPendingDeadline else {
                discardPendingPilotQuestion()
                pilotPhase = .waiting
                speakReply("Pregunta descartada por tiempo de espera.")
                return
            }
            // No upload from an incomplete, ambiguous or failed recognition.
            speakReply(isPilotTextTrial ? "Repite enviar consulta o descartar consulta." : "No confirmé el envío. Di Sí, autorizo, Enviar consulta o Descartar consulta.")
        } else {
            // Ignore unrelated ambient speech without creating any WAV.
            resumeAfterSilence()
        }
    }

    func startPilotQuestionManually() {
        guard canManuallyStartPilotQuestion else { return }
        cleanup(keepAudio: true)
        discardPendingPilotQuestion()
        pilotControlStatus = "Inicio solicitado por botón"
        pilotPhase = .question
        speakReply(isPilotTextTrial ? "Pregunta ahora." : "Adelante, formula tu pregunta ficticia.")
    }

    private func finishPilotRecording() {
        let wav = captureGate.takePilotWav()
        lastCommand = transcript
        var trace = latencyTrace
        trace?.endpointAt = .now
        cleanup(keepAudio: true)
        discardPendingPilotQuestion()
        if pilotVoiceMode {
            // These words spoken in the question turn never mean consent.
            if BridgePilotVoiceControl.command(lastCommand) == .stop {
                continuous = false
                speakReply("Conversación finalizada.")
                return
            }
            if lastCommand.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                BridgePilotVoiceControl.command(lastCommand) != nil || wav == nil {
                pilotPhase = .waiting
                speakReply("No quedó una pregunta válida. Puedes iniciar otra.")
                return
            }
        }
        guard let wav else { fail("No se conservó audio válido. Intenta nuevamente."); return }
        pendingPilotAudio = wav
        stagePilotQuestion(trace: trace)
    }

    private func stagePilotQuestion(trace: BridgeVoiceLatencyTrace?) {
        latencyTrace = trace
        pilotQuestionTrace = trace
        if isPilotTextTrial { pilotQuestionTrace?.confirmationStartedAt = trace?.endpointAt }
        hasPendingPilotQuestion = true
        let id = UUID()
        pilotPendingID = id
        pilotPendingDeadline = Date().addingTimeInterval(45)
        pilotPendingExpiryTask = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(45)) } catch { return }
            guard let self, self.pilotPendingID == id, self.hasPendingPilotQuestion else { return }
            self.cancel()
            self.status = "Pregunta descartada por tiempo de espera"
        }
        if pilotVoiceMode {
            pilotPhase = .confirming
            // The question trace is preserved separately; the spoken preview
            // is not counted as the AI's answer. Do not open the mic during TTS.
            latencyTrace = nil
            if isPilotTextTrial {
                speakReply(BridgePilotVoiceControl.textConfirmationPrompt(question: lastCommand, includeContext: pilotHistoryConsent))
            } else {
                speakReply("Reconocí: " + lastCommand + (pilotHistoryConsent ? ". Se incluirá el último intercambio ficticio si existe." : "") + ". Para enviar, di Sí, autorizo o Enviar consulta. Para cancelar, di Descartar consulta.")
            }
        } else {
            status = "Pregunta capturada · revisa y confirma el envío"
        }
    }

    private func discardPendingPilotQuestion() {
        pilotPendingExpiryTask?.cancel()
        pilotPendingExpiryTask = nil
        pilotPendingID = nil
        pilotPendingDeadline = .distantPast
        pendingPilotAudio = nil
        pendingPilotText = nil
        hasPendingPilotQuestion = false
        pilotQuestionTrace = nil
    }

    // V74's existing explicit manual button is unchanged; V75 send requests
    // can reach the common transport only through the final local control.
    func submitPilotAudio(handler: @escaping @MainActor (Data) async -> String?) {
        guard canManuallyConfirmPilotQuestion else { return }
        // A deliberate tap is a separate explicit consent path, not an
        // interpretation of partial speech. Cancel the local control turn first.
        if pilotVoiceMode { cleanup(keepAudio: true) }
        performConfirmedPilotAudio(handler: handler)
    }

    private func finishPilotText() {
        lastCommand = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        var trace = latencyTrace
        trace?.endpointAt = .now
        cleanup(keepAudio: true)
        discardPendingPilotQuestion()
        if BridgePilotVoiceControl.command(lastCommand) == .stop {
            continuous = false
            speakReply("Conversación finalizada.")
            return
        }
        guard !lastCommand.isEmpty, lastCommand.utf16.count <= 990,
              BridgePilotVoiceControl.command(lastCommand) == nil else {
            pilotPhase = .waiting
            speakReply("No quedó una pregunta válida. Puedes iniciar otra.")
            return
        }
        pendingPilotText = lastCommand
        stagePilotQuestion(trace: trace)
    }

    func submitPilotText() {
        guard isPilotTextTrial, canManuallyConfirmPilotQuestion else { return }
        cleanup(keepAudio: true)
        performConfirmedPilotText()
    }

    private func performConfirmedPilotText() {
        guard isPilotTextTrial, hasPendingPilotQuestion, let text = pendingPilotText,
              let handler = pilotTextHandler, Date() < pilotPendingDeadline, !listening else { return }
        performConfirmedPilotRequest { await handler(text) }
    }

    private func performConfirmedPilotAudio(handler: @escaping @MainActor (Data) async -> String?) {
        guard isPilotAudioTrial, hasPendingPilotQuestion, let wav = pendingPilotAudio,
              Date() < pilotPendingDeadline, !listening else { return }
        performConfirmedPilotRequest { await handler(wav) }
    }

    private func performConfirmedPilotRequest(_ handler: @escaping @MainActor () async -> String?) {
        let trace = pilotQuestionTrace
        discardPendingPilotQuestion()
        latencyTrace = trace
        pilotPhase = .processing
        timer?.cancel(); timer = nil
        status = "Consulta enviada · esperando OT Viva"
        let token = generation
        pilotResponseTimeout?.cancel()
        pilotResponseTimeout = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(BridgePilotVoiceControl.responseBudgetSeconds)) } catch { return }
            guard let self, self.generation == token, self.pilotPhase == .processing else { return }
            self.commandTask?.cancel()
            self.commandTask = nil
            self.pilotResponseTimeout = nil
            self.latencyTrace?.processedAt = .now
            if self.pilotVoiceMode { self.pilotPhase = .waiting }
            self.speakReply(BridgePilotVoiceControl.timeoutMessage)
        }
        commandTask = Task { @MainActor [weak self] in
            self?.latencyTrace?.processingAt = .now
            let answer = await handler()
            guard let self, !Task.isCancelled, self.generation == token else { return }
            self.pilotResponseTimeout?.cancel()
            self.pilotResponseTimeout = nil
            self.latencyTrace?.processedAt = .now
            self.commandTask = nil
            guard let answer else { self.fail("Consulta cancelada o contexto no autorizado"); return }
            // Resume only the local waiting stage; never capture/upload another
            // question automatically after the response.
            if self.pilotVoiceMode { self.pilotPhase = .waiting }
            self.speakReply(answer)
        }
    }

    private func finishLocalCommand(_ text: String) {
        if BridgeObservationIntent.startsDictation(text) {
            dictating = true
            observationParts = []
        rawObservationParts = []
            dictationPartial = ""
            lastObservation = ""
            continuous = true
            conversationDeadline = Date().addingTimeInterval(300)
            speakReply("Adelante, te escucho. Di finalizar observación cuando termines.")
            return
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            continuous = false
            cleanup()
            status = "Conversación finalizada: sin voz reconocida"
            return
        }
        let end = isStopCommand(text, target: "conversacion")
        if end { continuous = false }
        if end { speakReply("Conversación finalizada."); return }
        if text.contains("escuchas") { speakReply("Sí, te escucho."); return }
        if normalized(text).hasPrefix("tralixia") {
            speakReply("No entendí la instrucción. ¿Puedes repetirla?")
            return
        }
        // Ignore unrecognized ambient speech without playing a generic answer.
        if continuous && Date() < conversationDeadline {
            resumeAfterSilence()
        } else {
            cleanup()
            status = "Sin comando reconocido"
        }
    }

    func enqueueSyncNotice(_ count: Int) { pendingSyncNotice += count }

    func takeSyncNotice() -> String? {
        guard pendingSyncNotice > 0 else { return nil }
        let count = pendingSyncNotice
        pendingSyncNotice = 0
        return count == 1 ? "Una observación pendiente sincronizada en OT Viva." : String(count) + " observaciones pendientes sincronizadas en OT Viva."
    }

    private func speakReply(_ message: String) {
        status = "Respondiendo"
        reply = message
        if !dictating, let notice = takeSyncNotice() { reply += " " + notice }
        let session = AVAudioSession.sharedInstance()
        do {
            guard sessionConfigured, engine.isRunning else { fail("Sesión de audio interrumpida"); return }
            guard session.currentRoute.outputs.contains(where: { [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains($0.portType) }) else {
                fail("Salida Bluetooth desconectada")
                return
            }
            let utterance = AVSpeechUtterance(string: reply)
            utterance.voice = AVSpeechSynthesisVoice(language: "es-CL")
            // Keep technical answers at the validated pace. Local V85 prompts
            // use the standard speaking rate; full readback is still required.
            if isPilotAudioTrial || (isPilotTextTrial && latencyTrace != nil) {
                utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 0.90
            }
            busy = true
            if latencyTrace != nil {
                latencyTrace?.requestedAt = .now
                measuredUtterance = ObjectIdentifier(utterance)
            }
            speaker.speak(utterance)
            let token = generation
            replyMonitor = Task { [weak self] in
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                guard let self, self.generation == token else { return }
                while self.speaker.isSpeaking || self.speaker.isPaused {
                    guard Date() < self.conversationDeadline else { self.cancel(); return }
                    guard AVAudioSession.sharedInstance().currentRoute.outputs.contains(where: { [.bluetoothA2DP, .bluetoothHFP, .bluetoothLE].contains($0.portType) }) else { self.cancel(); self.status = "Salida Bluetooth desconectada"; return }
                    do { try await Task.sleep(for: .milliseconds(150)) } catch { return }
                }
                // Additional separation for the pilot so the spoken question
                // preview cannot be heard as the next local consent command.
                do { try await Task.sleep(for: .milliseconds(self.pilotVoiceMode ? 500 : 120)) } catch { return }
                guard self.generation == token else { return }
                self.replyMonitor = nil
                guard self.continuous, Date() < self.conversationDeadline else {
                    self.cleanup()
                    self.status = "Conversación finalizada"
                    return
                }
                self.transcript = ""
                self.status = "Reactivando escucha Bluetooth"
                do { try self.begin(token: token) } catch { self.fail(error.localizedDescription) }
            }
        }
    }

    func restoreObservation(original: String, cleaned: String) {
        rawObservationParts = [original]
        observationParts = [cleaned]
        dictationPartial = ""
        lastObservation = cleaned
    }

    func discardObservation() {
        lastObservation = ""
        dictationPartial = ""
        observationParts = []
        rawObservationParts = []
    }

    func clearInterruptedPilotQuestion() {
        lastCommand = ""
        transcript = ""
        reply = ""
        lastLatency = nil
        pilotControlStatus = "Interrumpido"
    }

    func clearPilotObservation() {
        pendingSyncNotice = 0
        latencyTrace = nil
        measuredUtterance = nil
        lastLatency = nil
        lastObservation = ""
        dictationPartial = ""
        lastCommand = ""
        observationParts = []
        rawObservationParts = []
        transcript = ""
        reply = ""
        commandHandler = nil
    }

    func stopReply() {
        if replyMonitor != nil { cancel() }
        speaker.stopSpeaking(at: .immediate)
    }

    func cancel() {
        guard busy else { return }
        continuous = false
        if dictating && listening { preserveObservation() }
        dictating = false
        speaker.stopSpeaking(at: .immediate)
        cleanup()
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        status = "Conversación finalizada"
    }

    private func fail(_ message: String) {
        if dictating && listening { preserveObservation() }
        dictating = false
        cleanup()
        status = message
    }

    private func cleanup(keepAudio: Bool = false) {
        latencyTrace = nil
        measuredUtterance = nil
        generation = UUID()
        pilotResponseTimeout?.cancel()
        pilotResponseTimeout = nil
        restartTask?.cancel()
        restartTask = nil
        commandTask?.cancel()
        commandTask = nil
        replyMonitor?.cancel()
        replyMonitor = nil
        timer?.cancel()
        timer = nil
        endpointTimer?.cancel()
        endpointTimer = nil
        routeMonitor?.cancel()
        routeMonitor = nil
        captureGate.set(nil)
        pilotControlFinal = false
        pilotEndingControl = false
        if !keepAudio {
            discardPendingPilotQuestion()
            isPilotAudioTrial = false
            isPilotTextTrial = false
            pilotTextHandler = nil
            pilotVoiceMode = false
            pilotPhase = .question
            pilotAudioHandler = nil
            pilotHistoryConsent = false
            engine.stop()
            if tapInstalled {
                engine.inputNode.removeTap(onBus: 0)
                tapInstalled = false
            }
        }
        request?.endAudio()
        recognition?.cancel()
        recognition = nil
        request = nil
        if sessionConfigured && !keepAudio {
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            sessionConfigured = false
        }
        listening = false
        if !keepAudio {
            busy = false
            inputName = "Sin captura"
        }
    }
}

// Immutable callback bridge; only the utterance identity and monotonic timestamp cross queues.
private final class BridgeSpeechTimingDelegate: NSObject, AVSpeechSynthesizerDelegate, @unchecked Sendable {
    private let onStart: @Sendable (ObjectIdentifier, ContinuousClock.Instant) -> Void
    init(onStart: @escaping @Sendable (ObjectIdentifier, ContinuousClock.Instant) -> Void) {
        self.onStart = onStart
        super.init()
    }
    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        onStart(ObjectIdentifier(utterance), .now)
    }
}

// Audio is discarded while the assistant is speaking or processing.
// Only the current ASR request gets buffers; V77 re-primes its pilot tap per turn.
private final class BridgeCaptureGate: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var pilotRate: Int?
    private var samples: [Int16] = []
    private var invalid = false
    private var receivedInput = false

    func hasInputFrames() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return receivedInput
    }

    func set(_ value: SFSpeechAudioBufferRecognitionRequest?, pilotRate: Int? = nil) {
        lock.lock()
        defer { lock.unlock() }
        request = value
        receivedInput = false
        self.pilotRate = pilotRate
        samples.removeAll(keepingCapacity: false)
        invalid = false
        if let pilotRate, (8000...48000).contains(pilotRate) {
            samples.reserveCapacity(pilotRate * 20)
        }
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        if request != nil && buffer.frameLength > 0 { receivedInput = true }
        request?.append(buffer)
        guard let rate = pilotRate, !invalid else { return }
        let count = Int(buffer.frameLength)
        guard (8000...48000).contains(rate), Int(buffer.format.sampleRate) == rate,
              buffer.format.channelCount == 1, samples.count + count <= rate * 20 else { invalid = true; samples.removeAll(); return }
        if let floats = buffer.floatChannelData {
            for i in 0..<count {
                let value = floats[0][i]
                guard value.isFinite else { invalid = true; samples.removeAll(); return }
                samples.append(Int16(max(-1, min(1, value)) * 32767))
            }
        } else if let integers = buffer.int16ChannelData {
            samples.append(contentsOf: UnsafeBufferPointer(start: integers[0], count: count))
        } else { invalid = true; samples.removeAll() }
    }

    func takePilotWav() -> Data? {
        lock.lock()
        defer { lock.unlock() }
        defer { samples.removeAll(keepingCapacity: false); pilotRate = nil }
        guard !invalid, let rate = pilotRate else { return nil }
        return BridgePilotWav.encode(samples: samples, sampleRate: rate)
    }
}

private struct PilotLoginReply: Decodable { let access_token: String }

private final class PilotNoRedirect: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private struct PilotObservationBody: Codable {
    let id: UUID
    let empresa_id: UUID
    let ot_id: UUID
    let caso_id: UUID
    let sesion_id: UUID
    let texto: String
    let texto_depurado: String
    let confirmado = true
}



// Thread-safe snapshot of SDK callbacks. No image data or device identifiers are stored.
private final class CameraStreamDiagnostics: @unchecked Sendable {
    private let lock = NSLock()
    private var states: [String] = []
    private var lastError: String?

    func recordState(_ state: String) {
        lock.lock()
        defer { lock.unlock() }
        if states.last != state {
            states.append(state)
            if states.count > 12 { states.removeFirst() }
        }
    }

    func recordError(_ error: String) {
        lock.lock()
        defer { lock.unlock() }
        lastError = error
    }

    var hasError: Bool {
        lock.lock()
        defer { lock.unlock() }
        return lastError != nil
    }

    func report() -> String {
        lock.lock()
        defer { lock.unlock() }
        return "Estados: " + states.joined(separator: " → ") + ". Error SDK: " + (lastError ?? "sin error notificado")
    }
}


// One confirmed pilot observation, protected by iOS Data Protection.
// No credentials are stored. A retry must retain the same UUID and payload.
private struct PilotPendingObservation: Codable {
    let binding: PilotObservationBinding
    let original: String
    let cleaned: String
}

private enum PilotPendingStore {
    private static func directory() throws -> URL {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var directory = root.appendingPathComponent("PilotPending", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return directory
    }
    private static func location(id: UUID) throws -> URL {
        try directory().appendingPathComponent(id.uuidString + ".json")
    }
    static func all() throws -> [PilotPendingObservation] {
        let dir = try directory()
        let legacy = dir.appendingPathComponent("confirmed.json")
        if FileManager.default.fileExists(atPath: legacy.path) {
            let pending = try JSONDecoder().decode(PilotPendingObservation.self, from: Data(contentsOf: legacy))
            let target = try location(id: pending.binding.id)
            if !FileManager.default.fileExists(atPath: target.path) {
                try FileManager.default.moveItem(at: legacy, to: target)
            } else {
                let existing = try JSONDecoder().decode(PilotPendingObservation.self, from: Data(contentsOf: target))
                guard existing.binding.id == pending.binding.id, existing.original == pending.original, existing.cleaned == pending.cleaned,
                      existing.binding.usuario == pending.binding.usuario, existing.binding.empresa_id == pending.binding.empresa_id,
                      existing.binding.ot_id == pending.binding.ot_id, existing.binding.caso_id == pending.binding.caso_id,
                      existing.binding.sesion_id == pending.binding.sesion_id else { throw CocoaError(.fileReadCorruptFile) }
                try FileManager.default.removeItem(at: legacy)
            }
        }
        let urls = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])
        return try urls.filter { $0.pathExtension == "json" }.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return a == b ? $0.lastPathComponent < $1.lastPathComponent : a < b
        }.map { try JSONDecoder().decode(PilotPendingObservation.self, from: Data(contentsOf: $0)) }
    }
    static func read(id: UUID) throws -> PilotPendingObservation? {
        try all().first { $0.binding.id == id }
    }
    static func write(_ pending: PilotPendingObservation) throws {
        let items = try all()
        guard items.count < 100, !items.contains(where: { $0.binding.id == pending.binding.id }) else { throw CocoaError(.fileWriteFileExists) }
        try JSONEncoder().encode(pending).write(to: location(id: pending.binding.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    static func remove(id: UUID) throws {
        guard try read(id: id) != nil else { return }
        try FileManager.default.removeItem(at: location(id: id))
    }
}


private enum PilotInterruptedStore {
    private static func location() throws -> URL {
        let root = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        var directory = root.appendingPathComponent("PilotDraft", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try directory.setResourceValues(values)
        return directory.appendingPathComponent("interrupted.json")
    }
    static var exists: Bool {
        guard let url = try? location() else { return true }
        return FileManager.default.fileExists(atPath: url.path)
    }
    static func read() throws -> PilotPendingObservation? {
        let url = try location()
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(PilotPendingObservation.self, from: Data(contentsOf: url))
    }
    static func write(_ draft: PilotPendingObservation) throws {
        if let existing = try read(), existing.binding.id != draft.binding.id { throw CocoaError(.fileWriteFileExists) }
        try JSONEncoder().encode(draft).write(to: location(), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }
    static func remove(id: UUID) throws {
        guard let existing = try read(), existing.binding.id == id else { return }
        try FileManager.default.removeItem(at: location())
    }
}


// Volatile local authorization, deliberately limited to a single previously verified OT.
// Never persists tokens or credentials; app termination invalidates access.
private struct PilotOfflineContext {
    let binding: PilotObservationBinding
    let label: String
    let expires: Date
}
