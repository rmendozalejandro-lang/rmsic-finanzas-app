import Foundation

// Only complete, read-only commands get the short endpoint. This never grants
// permission or dispatches an action: the existing command handler still does that.
enum BridgeVoicePacing {
    static func endpointMilliseconds(text: String, dictating: Bool, adaptive: Bool, manual: Int, openQuestions: Bool = false) -> Int {
        let selected = min(6000, max(1800, manual))
        if dictating { return max(3500, selected) }
        guard adaptive else { return selected }
        var words = BridgeObservationText.words(text)
        if words.first == "tralixia" { words.removeFirst() }
        if words.suffix(2).elementsEqual(["por", "favor"]) { words.removeLast(2) }
        let command = words.joined(separator: " ")
        if BridgeReadingAction.navigation(command) != nil ||
            ["ultima observacion", "leer observaciones", "lee observaciones", "me escuchas"].contains(command) {
            return 1200
        }
        if openQuestions && BridgeOpenPilotQuestion.invoked(text) && !BridgeTechnicalIntent.isVerification(text) { return max(3500, selected) }
        if BridgeTechnicalIntent.parseExact(command) != nil { return 1800 }
        if ["en que ot estoy", "en que orden estoy", "ot activa", "contexto tecnico", "resumen de ot viva", "cuanto tiempo llevamos", "cuales son las ultimas observaciones", "cuales son las ultimas observaciones de la ot"].contains(command) {
            return 1800
        }
        // Mutations, incomplete utterances and unfamiliar commands retain the
        // manual pause; do not accelerate confirmations or selections.
        return selected
    }
}

struct BridgeVoiceLatencySnapshot: Equatable, Sendable {
    let firstTextMs: Int?
    let endpointMs: Int?
    let confirmationMs: Int?
    let processingMs: Int?
    let synthesisMs: Int?
    let responseMs: Int?
}

// Monotonic time only; never retain transcripts, identifiers or credentials.
struct BridgeVoiceLatencyTrace {
    let listeningAt: ContinuousClock.Instant
    var firstTextAt: ContinuousClock.Instant?
    var lastTextAt: ContinuousClock.Instant?
    var endpointAt: ContinuousClock.Instant?
    var confirmationStartedAt: ContinuousClock.Instant?
    var processingAt: ContinuousClock.Instant?
    var processedAt: ContinuousClock.Instant?
    var requestedAt: ContinuousClock.Instant?
    var startedAt: ContinuousClock.Instant?

    mutating func textChanged(at time: ContinuousClock.Instant) {
        if firstTextAt == nil { firstTextAt = time }
        lastTextAt = time
    }

    private func ms(_ from: ContinuousClock.Instant?, _ to: ContinuousClock.Instant?) -> Int? {
        guard let from, let to, to >= from else { return nil }
        let parts = from.duration(to: to).components
        return Int(parts.seconds * 1000 + parts.attoseconds / 1_000_000_000_000_000)
    }

    var snapshot: BridgeVoiceLatencySnapshot {
        BridgeVoiceLatencySnapshot(firstTextMs: ms(listeningAt, firstTextAt),
                                   endpointMs: ms(lastTextAt, endpointAt),
                                   confirmationMs: ms(confirmationStartedAt, processingAt),
                                   processingMs: ms(processingAt, processedAt),
                                   synthesisMs: ms(requestedAt, startedAt),
                                   responseMs: ms(lastTextAt, startedAt))
    }
}
