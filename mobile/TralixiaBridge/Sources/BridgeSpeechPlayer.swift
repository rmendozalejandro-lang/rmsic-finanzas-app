#if canImport(AVFoundation)
import AVFoundation
import Foundation

/// Reproductor iOS de las respuestas obtenidas de OT Viva.
/// Nunca inicia grabaciones; el usuario puede detener el audio inmediatamente.
/// La ruta física se determina por iOS: no afirmamos que siempre sean los lentes.
@MainActor
public final class BridgeSpeechPlayer: NSObject, AVAudioPlayerDelegate {
    public enum State: Equatable {
        case idle
        case playing
        case interrupted
        case failed
    }

    public private(set) var state: State = .idle
    private var player: AVAudioPlayer?
    private var interruptionObserver: NSObjectProtocol?
    private var routeObserver: NSObjectProtocol?
    public var onStateChange: ((State) -> Void)?

    public override init() {
        super.init()
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor [weak self] in
                self?.handleInterruption(notification)
            }
        }
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            Task { @MainActor [weak self] in
                self?.handleRouteChange(notification)
            }
        }
    }

    /// Reproduce un MP3 obtenido por el endpoint autorizado de Tralixia.
    /// No eleva el volumen por encima de los controles de iOS.
    public func play(_ audioData: Data) throws {
        stop()
        guard !audioData.isEmpty else { throw BridgeClientError.invalidResponse }
        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playback, mode: .spokenAudio, options: [])
            try audioSession.setActive(true)
            let next = try AVAudioPlayer(data: audioData)
            next.delegate = self
            next.prepareToPlay()
            guard next.play() else { throw BridgeClientError.invalidResponse }
            player = next
            update(.playing)
        } catch {
            update(.failed)
            throw error
        }
    }

    public func stop() {
        player?.stop()
        player?.delegate = nil
        player = nil
        update(.idle)
    }

    /// Permite diagnosticar si iOS está reproduciendo por Bluetooth o por iPhone.
    public var outputRouteDescription: String {
        AVAudioSession.sharedInstance().currentRoute.outputs
            .map { "\($0.portName) [\($0.portType.rawValue)]" }
            .joined(separator: ", ")
    }

    private func handleInterruption(_ notification: Notification) {
        guard let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
        if type == .began {
            player?.pause()
            update(.interrupted)
        }
        // No reanudar automáticamente tras llamadas ni interrupciones.
        // Reanudar requiere una acción nueva del técnico.
    }

    private func handleRouteChange(_ notification: Notification) {
        guard let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
              let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else { return }
        if reason == .oldDeviceUnavailable {
            stop() // Evita continuar por el altavoz del iPhone al quitarse los lentes.
        }
    }

    public nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor [weak self] in
            self?.player = nil
            self?.update(flag ? .idle : .failed)
        }
    }

    private func update(_ next: State) {
        guard state != next else { return }
        state = next
        onStateChange?(next)
    }

    deinit {
        if let interruptionObserver { NotificationCenter.default.removeObserver(interruptionObserver) }
        if let routeObserver { NotificationCenter.default.removeObserver(routeObserver) }
    }
}
#endif
