import Foundation

/// Riconoscitore a tratto unico, ispirato a $1 (Wobbrock et al.), con due differenze:
/// l'orientamento conta (Z non è N) e le figure chiuse si possono iniziare
/// da qualsiasi punto e disegnare in entrambi i versi.
public struct ShapeRecognizer {
    public struct Template {
        public let id: String
        let points: [PadPoint]
        let closed: Bool

        /// `points` in coordinate trackpad (0...1). Restituisce nil se il tratto è troppo corto.
        public init?(id: String, points: [PadPoint]) {
            guard let n = ShapeRecognizer.normalize(points) else { return nil }
            self.id = id
            self.points = ShapeRecognizer.fit(n.points)
            self.closed = n.closed
        }
    }

    public struct Match: Equatable {
        public let id: String
        public let score: Double
    }

    static let samples = 64
    public var minScore = 0.80
    public var templates: [Template]

    public init(templates: [Template]) { self.templates = templates }

    public func recognize(_ stroke: [PadPoint]) -> Match? {
        guard let best = ranked(stroke).first, best.score >= minScore else { return nil }
        return best
    }

    func ranked(_ stroke: [PadPoint]) -> [Match] {
        guard let s = Self.normalize(stroke) else { return [] }
        return templates
            .filter { $0.closed == s.closed }
            .map { Match(id: $0.id, score: Self.score(s.points, $0)) }
            .sorted { $0.score > $1.score }
    }

    private static func score(_ s: [PadPoint], _ t: Template) -> Double {
        var best = Double.infinity
        // Tollera un disegno un po' storto. Si raddrizza prima di scalare, o la figura si deforma.
        for degrees in stride(from: -15.0, through: 15.0, by: 5.0) {
            let r = fit(rotate(s, degrees * .pi / 180))
            if t.closed {
                let reversed = Array(r.reversed())
                for shift in 0..<samples {
                    best = min(best, distance(r, t.points, shift), distance(reversed, t.points, shift))
                }
            } else {
                best = min(best, distance(r, t.points, 0))
            }
        }
        return max(0, 1 - best / 0.5)
    }

    private static func distance(_ a: [PadPoint], _ b: [PadPoint], _ shift: Int) -> Double {
        var sum = 0.0
        for i in 0..<samples { sum += a[(i + shift) % samples].distance(to: b[i]) }
        return sum / Double(samples)
    }

    static func normalize(_ raw: [PadPoint]) -> (points: [PadPoint], closed: Bool)? {
        let path = raw.map(\.physical)
        let length = pathLength(path)
        guard path.count >= 2, length > 0.05, let a = path.first, let b = path.last else { return nil }
        let closed = a.distance(to: b) / length < 0.15
        // Chiude il piccolo spazio che resta quasi sempre a fine disegno.
        return (resample(closed ? path + [a] : path), closed)
    }

    private static func resample(_ path: [PadPoint]) -> [PadPoint] {
        let step = pathLength(path) / Double(samples - 1)
        var out = [path[0]], previous = path[0], carried = 0.0, i = 1
        while i < path.count, out.count < samples {
            let d = previous.distance(to: path[i])
            if d > 0, carried + d >= step {
                let t = (step - carried) / d
                let q = PadPoint(previous.x + t * (path[i].x - previous.x),
                                 previous.y + t * (path[i].y - previous.y))
                out.append(q)
                previous = q
                carried = 0
            } else {
                carried += d
                previous = path[i]
                i += 1
            }
        }
        while out.count < samples { out.append(path[path.count - 1]) }
        return out
    }

    /// Porta la figura in un quadrato 1×1 centrato sull'origine. Quelle molto
    /// schiacciate mantengono le proporzioni, altrimenti il rumore esploderebbe.
    private static func fit(_ p: [PadPoint]) -> [PadPoint] {
        let xs = p.map(\.x), ys = p.map(\.y)
        let minX = xs.min()!, minY = ys.min()!
        let w = xs.max()! - minX, h = ys.max()! - minY, m = max(w, h, 1e-9)
        let flat = min(w, h) / m < 0.3
        let sx = flat ? m : w, sy = flat ? m : h
        return p.map { PadPoint(($0.x - minX - w / 2) / sx, ($0.y - minY - h / 2) / sy) }
    }

    private static func rotate(_ p: [PadPoint], _ a: Double) -> [PadPoint] {
        p.map { PadPoint($0.x * cos(a) - $0.y * sin(a), $0.x * sin(a) + $0.y * cos(a)) }
    }
}
