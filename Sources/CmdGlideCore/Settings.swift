import Foundation

public enum SliderTarget: String, Codable, CaseIterable, Sendable { case none, volume, brightness }

/// Cosa regola la manopola a due dita.
public enum KnobTarget: String, Codable, CaseIterable, Sendable { case none, seek, zoom, volume, brightness }

public enum Action: Codable, Hashable, Sendable {
    case none
    case playPause, nextTrack, previousTrack, seekForward, seekBackward, toggleMute
    case screenshotArea, screenshotFull, screenshotToolbar, screenshotAreaToClipboard
    case lockScreen, missionControl, showDesktop
    case openApp(String)        // percorso dell'app
    case openURL(String)
    case runShortcut(String)    // nome in Comandi Rapidi
    case keystroke(String)      // "cmd+shift+t"
}

public struct ShapeGesture: Codable, Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var points: [PadPoint]
    public var action: Action
    /// Disegni fatti a mano dall'utente. Opzionale per leggere le impostazioni salvate prima.
    public var samples: [[PadPoint]]?
    public init(id: String = UUID().uuidString, name: String, points: [PadPoint], action: Action) {
        self.id = id; self.name = name; self.points = points; self.action = action
    }

    public static let maxSamples = 8
    public mutating func learn(_ stroke: [PadPoint]) {
        samples = Array(((samples ?? []) + [stroke]).suffix(Self.maxSamples))
    }
}

public struct Settings: Codable, Equatable, Sendable {
    public var enabled = true
    public var left = SliderTarget.brightness
    public var right = SliderTarget.volume
    public var topTap = Action.playPause
    public var topLeft = Action.seekBackward
    public var topRight = Action.seekForward
    public var bottomTap = Action.screenshotArea
    public var bottomLeft = Action.missionControl
    public var bottomRight = Action.screenshotFull
    /// Due dita servono già per scorrere: l'accordo parte spento.
    public var chord2 = Action.none
    public var chord3 = Action.toggleMute
    public var chord4 = Action.screenshotToolbar
    public var knob = KnobTarget.seek
    public var lettersEnabled = true
    /// Lettere scritte dall'utente, per imparare la sua mano.
    public var letterSamples: [String: [Ink]] = [:]
    /// Lettere associate a mano: vincono sulla scelta automatica.
    public var letterActions: [String: Action] = [:]
    public var sensitivity = 1.0
    public var sideWidth = 0.15
    public var edgeHeight = 0.18
    public var shapes = Settings.defaultShapes
    public init() {}

    /// Ogni voce mancante prende il valore iniziale: le impostazioni salvate
    /// da una versione precedente non si perdono quando se ne aggiungono di nuove.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, _ value: inout T) throws {
            if let v = try c.decodeIfPresent(T.self, forKey: key) { value = v }
        }
        try read(.enabled, &enabled)
        try read(.left, &left)
        try read(.right, &right)
        try read(.topTap, &topTap)
        try read(.topLeft, &topLeft)
        try read(.topRight, &topRight)
        try read(.bottomTap, &bottomTap)
        try read(.bottomLeft, &bottomLeft)
        try read(.bottomRight, &bottomRight)
        try read(.chord2, &chord2)
        try read(.chord3, &chord3)
        try read(.chord4, &chord4)
        try read(.knob, &knob)
        try read(.lettersEnabled, &lettersEnabled)
        try read(.letterSamples, &letterSamples)
        try read(.letterActions, &letterActions)
        try read(.sensitivity, &sensitivity)
        try read(.sideWidth, &sideWidth)
        try read(.edgeHeight, &edgeHeight)
        try read(.shapes, &shapes)
    }

    public mutating func learn(letter: String, ink: Ink) {
        letterSamples[letter] = Array(((letterSamples[letter] ?? []) + [ink]).suffix(ShapeGesture.maxSamples))
    }

    public var recognizer: ShapeRecognizer {
        ShapeRecognizer(templates: shapes.flatMap { s in
            ([s.points] + (s.samples ?? [])).compactMap { .init(id: s.id, points: $0) }
        })
    }

    public static let defaultShapes: [ShapeGesture] = [
        ShapeGesture(id: "circle", name: "Cerchio", points: (0...48).map {
            let a = Double($0) / 48 * 2 * .pi + .pi / 2
            return PadPoint(0.5 + 0.35 * cos(a) / PadPoint.aspect, 0.5 + 0.35 * sin(a))
        }, action: .screenshotAreaToClipboard),
        ShapeGesture(id: "square", name: "Quadrato", points: [
            PadPoint(0.28, 0.85), PadPoint(0.72, 0.85), PadPoint(0.72, 0.15), PadPoint(0.28, 0.15), PadPoint(0.28, 0.85),
        ], action: .showDesktop),
        ShapeGesture(id: "zeta", name: "Zeta", points: [
            PadPoint(0.28, 0.85), PadPoint(0.72, 0.85), PadPoint(0.28, 0.15), PadPoint(0.72, 0.15),
        ], action: .lockScreen),
    ]
}

/// Interpreta "cmd+shift+t" in modificatori e tasto.
public struct KeyCombo: Equatable {
    public enum Modifier: CaseIterable { case command, shift, option, control }
    public var modifiers: Set<Modifier> = []
    public var keyCode: UInt16

    public init?(_ text: String) {
        let parts = text.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let key = parts.last, let code = Self.codes[key] else { return nil }
        for p in parts.dropLast() {
            switch p {
            case "cmd", "command", "⌘": modifiers.insert(.command)
            case "shift", "maiusc", "⇧": modifiers.insert(.shift)
            case "alt", "opt", "option", "⌥": modifiers.insert(.option)
            case "ctrl", "control", "⌃": modifiers.insert(.control)
            default: return nil
            }
        }
        keyCode = code
    }

    /// Codici tasto fisici (layout ANSI; le lettere coincidono sul layout italiano).
    static let codes: [String: UInt16] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13,
        "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "9": 25, "7": 26,
        "8": 28, "0": 29, "o": 31, "u": 32, "i": 34, "p": 35, "l": 37, "j": 38, "k": 40, "n": 45, "m": 46,
        "enter": 36, "return": 36, "invio": 36, "tab": 48, "space": 49, "spazio": 49, "delete": 51, "esc": 53,
        "left": 123, "right": 124, "down": 125, "up": 126, "home": 115, "end": 119, "pageup": 116, "pagedown": 121,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109,
        "f11": 103, "f12": 111,
        "plus": 69, "minus": 78, // tastierino: uguali su ogni layout
    ]
}
