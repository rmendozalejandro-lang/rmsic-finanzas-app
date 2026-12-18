import Foundation

/// Local-only control of the synthetic V75 audio trial. The state, not the
/// presence of a phrase in recorded speech, determines whether consent exists.
enum BridgePilotVoiceControl {
    enum Phase: Equatable { case waiting, question, confirming, processing }
    enum Command: Equatable { case start, send, discard, stop }
    enum Decision: Equatable { case start, send, discard, stop, ignore }

    static func command(_ raw: String) -> Command? {
        let text = raw.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es-CL"))
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        switch text {
        case "nueva consulta": return .start
        case "enviar consulta": return .send
        case "descartar consulta": return .discard
        case "finalizar conversacion": return .stop
        default: return nil
        }
    }

    /// An unfinalized, ambiguous or out-of-phase result never authorizes upload.
    static func decide(_ raw: String, phase: Phase, finalized: Bool) -> Decision {
        guard finalized, let command = command(raw) else { return .ignore }
        switch (phase, command) {
        case (.waiting, .start): return .start
        case (.confirming, .send): return .send
        case (.confirming, .discard): return .discard
        case (.waiting, .stop), (.confirming, .stop): return .stop
        default: return .ignore
        }
    }
}
