import Foundation

/// Local-only control of the synthetic V75 audio trial. The state, not the
/// presence of a phrase in recorded speech, determines whether consent exists.
enum BridgePilotVoiceControl {
    enum Phase: Equatable { case waiting, question, confirming, processing }
    enum Command: Equatable { case start, send, discard, stop }
    enum Decision: Equatable { case start, send, discard, stop, ignore }

    static let responseBudgetSeconds: Double = 35
    static let timeoutMessage = "OT Viva no respondió a tiempo. No se reenviará automáticamente. Puedes iniciar otra consulta."

    /// V85: shorten only the local text pilot. A recognized partial can
    /// schedule endAudio earlier, but never authorizes any action by itself.
    static func textEndpointMilliseconds(text: String, phase: Phase, manual: Int) -> Int {
        let selected = min(6000, max(1800, manual))
        // Explicitly patient rhythm remains unchanged.
        guard selected <= 3500 else { return selected }
        if phase == .question { return min(selected, 2400) }
        // Only schedule the endpoint; dispatch still requires the separate
        // final recognition callback and its strict consent state machine.
        switch (phase, command(text)) {
        case (.confirming, .send): return 1800
        case (.waiting, .start), (.confirming, .discard),
             (.waiting, .stop), (.confirming, .stop): return 1200
        default: return selected
        }
    }

    static func textConfirmationPrompt(question: String, includeContext: Bool) -> String {
        "Reconocí: " + question + (includeContext ? ". Con el intercambio anterior, si existe." : "") +
            ". Di enviar consulta o descartar consulta."
    }

    /// Retain only a short in-memory blocked session, never extend the old local authorization.
    static func resumeDeadline(now: Date, authorizationExpiry: Date, lastActivity: Date) -> Date? {
        let deadline = min(now.addingTimeInterval(120), min(authorizationExpiry, lastActivity.addingTimeInterval(1800)))
        return deadline > now ? deadline : nil
    }

    static func canManuallyStart(pilotVoiceMode: Bool, phase: Phase, listening: Bool, endingControl: Bool) -> Bool {
        pilotVoiceMode && phase == .waiting && listening && !endingControl
    }

    static func canManuallyConfirm(pilotVoiceMode: Bool, phase: Phase, pending: Bool, listening: Bool, endingControl: Bool, unexpired: Bool) -> Bool {
        guard pending, unexpired else { return false }
        if !pilotVoiceMode { return phase == .question && !listening }
        return phase == .confirming && listening && !endingControl
    }

    static func command(_ raw: String) -> Command? {
        let text = raw.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "es-CL"))
            .lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        switch text {
        case "nueva consulta": return .start
        case "enviar consulta", "si autorizo", "si, autorizo", "si envia la consulta", "si, envia la consulta": return .send
        case "descartar consulta", "cancelar consulta", "no autorizo", "no, cancelar": return .discard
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
