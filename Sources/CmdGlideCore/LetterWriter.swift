import Foundation

/// Raccoglie ciò che si scrive mentre i tasti sono premuti: tratti, lettere, tocchi.
public final class LetterWriter {
    public enum Output: Equatable {
        case writing        // il disegno è cambiato
        case letter         // tratto finito: rileggere le lettere
        case next           // tocco: passa all'app successiva
    }

    /// Dopo questa pausa un nuovo tratto comincia un'altra lettera.
    static let letterPause = 0.7
    static let tapLength = 0.04
    static let tapDuration = 0.3

    private let recognizer: LetterRecognizer
    private var finished: [[String]] = []
    private var strokes: Ink = []
    private var stroke: [PadPoint] = []
    private var finger: Int32?
    private var strokeStart = 0.0
    private var lastLift = 0.0
    private var skipUntilLift = false
    private var current: [String] = []

    public init(recognizer: LetterRecognizer) { self.recognizer = recognizer }

    /// La lettera in corso, compreso il tratto che si sta facendo.
    public var ink: Ink { stroke.isEmpty ? strokes : strokes + [stroke] }
    public var isEmpty: Bool { finished.isEmpty && ink.isEmpty }
    /// Una voce per lettera scritta, ognuna con le lettere possibili. Voce vuota: non riconosciuta.
    public var letters: [[String]] { strokes.isEmpty ? finished : finished + [current] }

    public func touches(_ touches: [Touch], at time: Double) -> Output? {
        guard let t = touches.first else {
            defer { stroke = []; finger = nil; skipUntilLift = false }
            return skipUntilLift || stroke.isEmpty ? nil : endStroke(at: time)
        }
        guard touches.count == 1 else { // un secondo dito o il palmo: questo tratto non vale
            stroke = []
            skipUntilLift = true
            return .writing
        }
        guard !skipUntilLift else { return nil }
        if finger != t.id {
            finger = t.id
            stroke = []
            strokeStart = time
        }
        stroke.append(t.point)
        // Sotto questa lunghezza può essere un tocco: non si chiude ancora la lettera precedente.
        guard pathLength(stroke.map(\.physical)) >= Self.tapLength else { return nil }
        if !strokes.isEmpty, strokeStart - lastLift >= Self.letterPause {
            if !current.isEmpty { finished.append(current) } // se non era leggibile si riscrive
            strokes = []
            current = []
        }
        return .writing
    }

    private func endStroke(at time: Double) -> Output? {
        if pathLength(stroke.map(\.physical)) < Self.tapLength {
            return time - strokeStart <= Self.tapDuration && !isEmpty && !letters.isEmpty ? .next : nil
        }
        strokes.append(stroke)
        lastLift = time
        current = recognizer.candidates(strokes).map(\.letter)
        return .letter
    }
}

public struct AppEntry: Equatable, Sendable {
    public let name: String
    public let path: String
    public let uses: Double
    public let action: Action
    struct Key: Equatable { let text: String; let primary: Bool }
    /// "Utility Disco" si trova con U e, più in basso, con D. "Microsoft Word" vale sia M sia W.
    let keys: [Key]
    private static let vendors: Set<String> = ["MICROSOFT", "GOOGLE", "ADOBE"]

    /// `alias`: un altro nome della stessa app, per esempio quello inglese.
    public init(name: String, path: String, uses: Double = 0, alias: String? = nil) {
        self.name = name
        self.path = path
        self.uses = uses
        action = .openApp(path)
        var keys: [Key] = []
        for n in [name, alias].compactMap({ $0 }) {
            let words = n.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
                .uppercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            for i in words.indices {
                keys.append(Key(text: words[i...].joined(), primary: i == 0 || i == 1 && Self.vendors.contains(words[0])))
            }
        }
        self.keys = keys.filter(\.primary) + keys.filter { !$0.primary }
    }

    /// Voce scelta dall'utente per una lettera: può essere anche un link o un comando.
    public init(name: String, assigned action: Action) {
        self.name = name
        if case .openApp(let path) = action { self.path = path } else { path = "" }
        uses = 0
        self.action = action
        keys = []
    }
}

public struct AppSearch: Equatable {
    public let apps: [AppEntry]
    /// Le lettere fra cui non sa decidere. Se non è vuoto non si apre nulla.
    public let doubt: [String]

    /// `learned`: quante volte l'utente ha aperto ogni app (per percorso) con queste stesse lettere.
    /// `assigned`: lettere associate a mano. Con una lettera sola vengono prima di tutto.
    public init(letters: [[String]], in catalog: [AppEntry], learned: [String: Int] = [:], assigned: [String: AppEntry] = [:]) {
        guard !letters.isEmpty, letters.allSatisfy({ !$0.isEmpty }) else { apps = []; doubt = []; return }
        func matches(_ key: String) -> Bool {
            let k = key.map(String.init)
            return k.count >= letters.count && zip(k, letters).allSatisfy { $1.contains($0) }
        }
        var found: [(app: AppEntry, key: String, rank: Double)] = []
        for app in catalog {
            guard let key = app.keys.first(where: { matches($0.text) }) else { continue }
            let rank = Double(learned[app.path] ?? 0) * 1000 + (key.primary ? 100 : 0) + log(1 + app.uses)
            found.append((app, key.text, rank))
        }
        if letters.count == 1 {
            for letter in letters[0] {
                guard let entry = assigned[letter] else { continue }
                found.removeAll { $0.app.action == entry.action }
                found.append((entry, letter, 1_000_000))
            }
        }
        found.sort { ($0.rank, $1.app.name) > ($1.rank, $0.app.name) }
        apps = found.map(\.app)
        // Il dubbio conta solo se le lettere in gioco portano ad app diverse.
        var unsure: [String] = []
        for position in letters.indices where letters[position].count > 1 {
            let used = Set(found.map { String(Array($0.key)[position]) })
            if used.count > 1 { unsure += letters[position].filter(used.contains) }
        }
        doubt = unsure
    }
}
