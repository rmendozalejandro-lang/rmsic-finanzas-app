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
    private let observers = ObserverTokens()
    public var onStateChange: ((State) -> Void)?

    public override init() {
        super.init()
        observers.interruption = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
            MainActor.assumeIsolated {
                self?.handleInterruption(rawType)
            }
        }
        observers.route = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt else { return }
            MainActor.assumeIsolated {
                self?.handleRouteChange(rawReason)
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

    private func handleInterruption(_ rawType: UInt) {
        guard let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
        if type == .began {
            player?.pause()
            update(.interrupted)
        }
        // No reanudar automáticamente tras llamadas ni interrupciones.
        // Reanudar requiere una acción nueva del técnico.
    }

    private func handleRouteChange(_ rawReason: UInt) {
        guard let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else { return }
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

    // Tokens are owned by this non-actor helper and removed on release.
    private final class ObserverTokens {
        var interruption: NSObjectProtocol?
        var route: NSObjectProtocol?

        deinit {
            if let interruption { NotificationCenter.default.removeObserver(interruption) }
            if let route { NotificationCenter.default.removeObserver(route) }
        }
    }
}
#endif
