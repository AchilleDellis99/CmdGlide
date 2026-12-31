import Foundation

public typealias Ink = [[PadPoint]]

/// Riconosce lettere maiuscole in uno o più tratti. Ordine e verso dei tratti non contano:
/// confronta i due disegni come immagini, punto per punto, tenendo conto della direzione del segno.
public struct LetterRecognizer {
    public struct Match: Equatable {
        public let letter: String
        public let score: Double
    }

    struct Dot { var x, y, dx, dy: Double }

    static let samples = 64
    static let directionWeight = 0.22
    /// Peso della parte che corrisponde peggio: è lì che P e R, C e G, E e F differiscono.
    static let worstWeight = 0.5

    /// Sotto questo punteggio non è una lettera.
    public var minScore = 0.62
    /// Le lettere entro questa distanza dalla migliore restano in gioco: è un dubbio.
    public var doubt = 0.08

    private var templates: [(letter: String, dots: [Dot])]

    /// `learned`: esempi scritti dall'utente, in coordinate trackpad.
    public init(learned: [String: [Ink]] = [:]) {
        templates = Self.alphabet.map { ($0.0, Self.dots($0.1.map { $0.map { p in PadPoint(p.x, p.y) } })) }
        for (letter, inks) in learned {
            for ink in inks where !ink.isEmpty { templates.append((letter, Self.dots(ink.map { $0.map(\.physical) }))) }
        }
    }

    /// Le lettere possibili, dalla più probabile. Vuoto: non riconosciuta. Più di una: dubbio.
    public func candidates(_ ink: Ink) -> [Match] {
        let all = ranked(ink)
        guard let best = all.first, best.score >= minScore else { return [] }
        return all.prefix { best.score - $0.score < doubt }
    }

    func ranked(_ ink: Ink) -> [Match] {
        let strokes = ink.filter { !$0.isEmpty }.map { $0.map(\.physical) }
        guard strokes.map(pathLength).reduce(0, +) > 0.1 else { return [] }
        let variants = stride(from: -15.0, through: 15.0, by: 5.0).map { d in
            Self.dots(strokes.map { Self.rotate($0, d * .pi / 180) })
        }
        var best: [String: Double] = [:]
        for t in templates {
            for v in variants {
                let score = max(0, 1 - Self.distance(v, t.dots))
                if score > best[t.letter] ?? -1 { best[t.letter] = score }
            }
        }
        return best.map { Match(letter: $0.key, score: $0.value) }
            .sorted { ($0.score, $1.letter) > ($1.score, $0.letter) }
    }

    // MARK: - Confronto

    private static func distance(_ a: [Dot], _ b: [Dot]) -> Double {
        var toB = [Double](repeating: .infinity, count: a.count), toA = [Double](repeating: .infinity, count: b.count)
        for i in a.indices {
            for j in b.indices {
                let p = a[i], q = b[j]
                let place = ((p.x - q.x) * (p.x - q.x) + (p.y - q.y) * (p.y - q.y)).squareRoot()
                if place >= toB[i], place >= toA[j] { continue }
                let c = place + directionWeight * abs(p.dx * q.dy - p.dy * q.dx) // seno: il verso non conta
                if c < toB[i] { toB[i] = c }
                if c < toA[j] { toA[j] = c }
            }
        }
        return max(spread(toB), spread(toA)) + min(spread(toB), spread(toA)) / 2
    }

    private static func spread(_ d: [Double]) -> Double {
        let worst = d.sorted().suffix(d.count / 6)
        return d.reduce(0, +) / Double(d.count) + worstWeight * worst.reduce(0, +) / Double(worst.count)
    }

    /// Punti equidistanti su tutti i tratti, in un quadrato 1×1 (le figure sottili tengono le proporzioni).
    private static func dots(_ strokes: [[PadPoint]]) -> [Dot] {
        let lengths = strokes.map(pathLength), total = max(lengths.reduce(0, +), 1e-9)
        var out: [Dot] = []
        for (stroke, length) in zip(strokes, lengths) where stroke.count > 1 {
            let n = Int((Double(samples) * length / total).rounded())
            guard n >= 3 else { continue }
            let p = ShapeRecognizer.resample(stroke, count: n)
            for i in p.indices {
                let a = p[max(0, i - 2)], b = p[min(n - 1, i + 2)]
                out.append(Dot(x: p[i].x, y: p[i].y, dx: b.x - a.x, dy: b.y - a.y))
            }
        }
        guard !out.isEmpty else { return out }
        let xs = out.map(\.x), ys = out.map(\.y)
        let minX = xs.min()!, minY = ys.min()!, w = xs.max()! - minX, h = ys.max()! - minY, m = max(w, h, 1e-9)
        let thin = min(w, h) / m < 0.32
        let sx = thin ? m : w, sy = thin ? m : h
        return out.map {
            let dx = $0.dx / sx, dy = $0.dy / sy, l = max(hypot(dx, dy), 1e-9)
            return Dot(x: ($0.x - minX - w / 2) / sx, y: ($0.y - minY - h / 2) / sy, dx: dx / l, dy: dy / l)
        }
    }

    private static func rotate(_ p: [PadPoint], _ a: Double) -> [PadPoint] {
        p.map { PadPoint($0.x * cos(a) - $0.y * sin(a), $0.x * sin(a) + $0.y * cos(a)) }
    }

    // MARK: - Alfabeto

    private static func line(_ c: Double...) -> [PadPoint] {
        stride(from: 0, to: c.count, by: 2).map { PadPoint(c[$0], c[$0 + 1]) }
    }
    /// Arco di ellisse, angoli in gradi, antiorario se `to` > `from`.
    private static func arc(_ x: Double, _ y: Double, _ rx: Double, _ ry: Double, _ from: Double, _ to: Double) -> [PadPoint] {
        (0...16).map { i in
            let a = (from + (to - from) * Double(i) / 16) * .pi / 180
            return PadPoint(x + rx * cos(a), y + ry * sin(a))
        }
    }

    static let alphabet: [(String, Ink)] = {
        let stem = line(0, 1, 0, 0)
        let bowlP = line(0, 1, 0.4, 1) + arc(0.4, 0.74, 0.35, 0.26, 90, -90) + line(0, 0.48)
        let bowlB = line(0, 0.52, 0.4, 0.52) + arc(0.4, 0.26, 0.42, 0.26, 90, -90) + line(0, 0)
        return [
            ("A", [line(0, 0, 0.45, 1, 0.9, 0), line(0.18, 0.38, 0.72, 0.38)]),
            ("B", [stem, bowlP, bowlB]),
            ("C", [arc(0.5, 0.5, 0.5, 0.5, 50, 310)]),
            ("D", [stem, line(0, 1, 0.25, 1) + arc(0.25, 0.5, 0.5, 0.5, 90, -90) + line(0, 0)]),
            ("E", [line(0.65, 1, 0, 1, 0, 0, 0.65, 0), line(0, 0.5, 0.55, 0.5)]),
            ("F", [line(0.65, 1, 0, 1, 0, 0), line(0, 0.52, 0.5, 0.52)]),
            ("G", [arc(0.5, 0.5, 0.5, 0.5, 50, 330) + line(0.95, 0.45, 0.55, 0.45)]),
            ("H", [stem, line(0.75, 1, 0.75, 0), line(0, 0.5, 0.75, 0.5)]),
            ("I", [line(0, 1, 0, 0)]),
            ("I", [line(0.25, 1, 0.25, 0), line(0, 1, 0.5, 1), line(0, 0, 0.5, 0)]),
            ("J", [line(0.6, 1, 0.6, 0.3) + arc(0.3, 0.3, 0.3, 0.3, 0, -180)]),
            ("J", [line(0.25, 1, 0.95, 1), line(0.6, 1, 0.6, 0.3) + arc(0.3, 0.3, 0.3, 0.3, 0, -180)]),
            ("K", [stem, line(0.7, 1, 0, 0.45), line(0.2, 0.6, 0.75, 0)]),
            ("L", [line(0, 1, 0, 0, 0.6, 0)]),
            ("M", [line(0, 0, 0, 1, 0.45, 0.35, 0.9, 1, 0.9, 0)]),
            ("M", [line(0, 0, 0.15, 1, 0.45, 0.2, 0.75, 1, 0.9, 0)]),
            ("N", [line(0, 0, 0, 1, 0.75, 0, 0.75, 1)]),
            ("O", [arc(0.5, 0.5, 0.5, 0.5, 90, 450)]),
            ("P", [stem, bowlP]),
            ("Q", [arc(0.5, 0.5, 0.5, 0.5, 90, 450), line(0.6, 0.35, 1.02, -0.08)]),
            ("R", [stem, bowlP, line(0.3, 0.48, 0.75, 0)]),
            ("S", [arc(0.4, 0.75, 0.36, 0.25, 30, 270) + arc(0.4, 0.25, 0.4, 0.25, 90, -150)]),
            ("T", [line(0, 1, 0.8, 1), line(0.4, 1, 0.4, 0)]),
            ("U", [line(0, 1, 0, 0.38) + arc(0.38, 0.38, 0.38, 0.38, 180, 360) + line(0.76, 1)]),
            ("V", [line(0, 1, 0.42, 0, 0.84, 1)]),
            ("W", [line(0, 1, 0.27, 0, 0.55, 0.75, 0.83, 0, 1.1, 1)]),
            ("W", [line(0, 1, 0, 0.3) + arc(0.27, 0.3, 0.27, 0.3, 180, 360) + line(0.54, 0.7, 0.54, 0.3)
                + arc(0.81, 0.3, 0.27, 0.3, 180, 360) + line(1.08, 1)]),
            ("X", [line(0, 1, 0.8, 0), line(0.8, 1, 0, 0)]),
            ("Y", [line(0, 1, 0.4, 0.5, 0.8, 1), line(0.4, 0.5, 0.4, 0)]),
            ("Y", [line(0, 1, 0.42, 0.45), line(0.8, 1, 0.15, 0)]),
            ("Z", [line(0, 1, 0.75, 1, 0, 0, 0.75, 0)]),
            ("Z", [line(0, 1, 0.75, 1, 0, 0, 0.75, 0), line(0.12, 0.5, 0.62, 0.5)]),
        ]
    }()
}
