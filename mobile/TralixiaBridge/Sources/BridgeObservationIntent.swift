import Foundation

enum BridgeObservationIntent {
    static func startsDictation(_ text: String) -> Bool {
        let words = BridgeOpenPilotQuestion.commandWords(text)
        let command = words.joined(separator: " ")
        let verbs = ["iniciar", "inicia", "inicie", "comenzar", "comienza", "empezar", "empieza", "registrar", "registra", "dictar", "dicta", "agregar", "agrega", "nueva"]
        let targets = ["observacion", "otra observacion", "una observacion", "una nueva observacion", "nueva observacion", "observacion tecnica", "otra observacion tecnica", "dictado"]
        return verbs.contains { verb in targets.contains { target in command == verb + " " + target || command == verb + " " + target + " por favor" } } || command == "otra observacion"
    }
}
