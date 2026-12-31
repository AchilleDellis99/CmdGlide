import Foundation

/// Riconoscitore a tratto unico, nato da $1 (Wobbrock et al.) e reso tollerante ai disegni sul trackpad:
/// - confronta posizione e direzione del tratto, così angoli e curve si distinguono anche se imprecisi;
/// - allinea i punti in modo elastico, quindi i lati possono essere di lunghezza diversa;
/// - le figure chiuse si possono iniziare ovunque, in entrambi i versi, e chiudere male.
/// L'orientamento conta: Z non è N.
public struct ShapeRecognizer {
    public struct Template {
        public let id: String
        let nodes: [Node]
        let closed: Bool

        /// `points` in coordinate trackpad (0...1). Restituisce nil se il tratto è troppo corto.
        public init?(id: String, points: [PadPoint]) {
            guard let path = ShapeRecognizer.usable(points) else { return nil }
            let loop = ShapeRecognizer.closedLoop(path, maxGap: 0.15)
            self.id = id
            self.closed = loop != nil
            self.nodes = ShapeRecognizer.nodes(ShapeRecognizer.resample(loop ?? path), closed: loop != nil)
        }
    }

    public struct Match: Equatable {
        public let id: String
        public let score: Double
    }

    /// Un punto della figura normalizzata con la direzione del tratto in quel punto.
    struct Node { var x, y, dx, dy: Double }

    static let samples = 48
    static let directionWeight = 0.18
    static let elasticity = 5
    static let rotations = Array(stride(from: -25.0, through: 25.0, by: 5.0))

    public var minScore = 0.84
    /// Basta meno se nessun'altra forma ci somiglia: un tratto vero è più storto del modello.
    public var clearScore = 0.77
    public var clearMargin = 0.12
    public var templates: [Template]

    public init(templates: [Template]) { self.templates = templates }

    public func recognize(_ stroke: [PadPoint]) -> Match? {
        let all = ranked(stroke)
        guard let best = all.first else { return nil }
        let second = all.dropFirst().first?.score ?? 0
        let clear = best.score >= clearScore && best.score - second >= clearMargin
        return best.score >= minScore || clear ? best : nil
    }

    /// Una voce per forma, dalla più simile. Una forma può avere più esempi: vale il migliore.
    func ranked(_ stroke: [PadPoint]) -> [Match] {
        guard let path = Self.usable(stroke) else { return [] }
        // Una figura lasciata un po' aperta si prova sia come chiusa sia come aperta.
        let open = Self.variants(Self.resample(path), closed: false)
        let loop = Self.closedLoop(path, maxGap: 0.25).map { Self.variants(Self.resample($0), closed: true) }
        var best: [String: Double] = [:]
        for t in templates {
            guard let candidates = t.closed ? loop : open else { continue }
            let score = max(0, 1 - Self.distance(candidates, t))
            best[t.id] = max(best[t.id] ?? 0, score)
        }
        return best.map { Match(id: $0.key, score: $0.value) }.sorted { $0.score > $1.score }
    }

    // MARK: - Confronto

    private static func variants(_ points: [PadPoint], closed: Bool) -> [[Node]] {
        rotations.flatMap { degrees -> [[Node]] in
            let r = rotate(points, degrees * .pi / 180)
            return closed ? [nodes(r, closed: true), nodes(r.reversed(), closed: true)] : [nodes(r, closed: false)]
        }
    }

    private static func distance(_ variants: [[Node]], _ t: Template) -> Double {
        var best = Double.infinity
        for v in variants {
            var shift = 0
            if t.closed {
                // Prima il punto di partenza migliore con un confronto rigido, poi quello elastico.
                var rigid = Double.infinity
                for s in 0..<samples {
                    var sum = 0.0
                    for i in 0..<samples { sum += cost(v[(i + s) % samples], t.nodes[i]) }
                    if sum < rigid { rigid = sum; shift = s }
                }
            }
            best = min(best, elastic(v, t.nodes, shift))
        }
        return best
    }

    private static func cost(_ a: Node, _ b: Node) -> Double {
        let p = ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
        let d = ((a.dx - b.dx) * (a.dx - b.dx) + (a.dy - b.dy) * (a.dy - b.dy)).squareRoot()
        return p + directionWeight * d
    }

    /// Dynamic time warping con banda: costo medio lungo l'allineamento.
    private static func elastic(_ a: [Node], _ b: [Node], _ shift: Int) -> Double {
        let n = samples
        var previous = [Double](repeating: .infinity, count: n + 1)
        previous[0] = 0
        for i in 1...n {
            var row = [Double](repeating: .infinity, count: n + 1)
            for j in max(1, i - elasticity)...min(n, i + elasticity) {
                let c = cost(a[(i - 1 + shift) % n], b[j - 1])
                // La diagonale pesa doppio: così ogni percorso ha la stessa lunghezza, 2n.
                row[j] = min(previous[j - 1] + 2 * c, previous[j] + c, row[j - 1] + c)
            }
            previous = row
        }
        return previous[n] / Double(2 * n)
    }

    // MARK: - Preparazione del tratto

    static func usable(_ raw: [PadPoint]) -> [PadPoint]? {
        let path = raw.map(\.physical)
        return path.count >= 2 && pathLength(path) > 0.05 ? path : nil
    }

    /// Se inizio e fine sono vicini restituisce l'anello, tagliando le code che superano il punto d'incontro.
    static func closedLoop(_ path: [PadPoint], maxGap: Double) -> [PadPoint]? {
        let p = resample(path, count: 64)
        let reach = 11 // cerca l'incontro nel primo e nell'ultimo sesto
        var best = (gap: Double.infinity, cost: Double.infinity, i: 0, j: 63)
        for i in 0..<reach {
            for j in (64 - reach)..<64 {
                let gap = p[i].distance(to: p[j])
                let cost = gap + 0.004 * Double(i + 63 - j) * pathLength(path) / 2
                if cost < best.cost { best = (gap, cost, i, j) }
            }
        }
        guard best.gap / pathLength(path) < maxGap else { return nil }
        return Array(p[best.i...best.j]) + [p[best.i]]
    }

    static func resample(_ path: [PadPoint], count: Int = samples) -> [PadPoint] {
        let step = pathLength(path) / Double(count - 1)
        var out = [path[0]], previous = path[0], carried = 0.0, i = 1
        while i < path.count, out.count < count {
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
        while out.count < count { out.append(path[path.count - 1]) }
        return out
    }

    /// Porta la figura in un quadrato 1×1 centrato sull'origine e calcola le direzioni. Le figure
    /// molto schiacciate mantengono le proporzioni, altrimenti il rumore esploderebbe.
    static func nodes(_ p: [PadPoint], closed: Bool) -> [Node] {
        let xs = p.map(\.x), ys = p.map(\.y)
        let minX = xs.min()!, minY = ys.min()!
        let w = xs.max()! - minX, h = ys.max()! - minY, m = max(w, h, 1e-9)
        let flat = min(w, h) / m < 0.3
        let sx = flat ? m : w, sy = flat ? m : h
        let q = p.map { PadPoint(($0.x - minX - w / 2) / sx, ($0.y - minY - h / 2) / sy) }
        let n = q.count
        return q.indices.map { i in
            let a = closed ? q[(i - 2 + n) % n] : q[max(0, i - 2)]
            let b = closed ? q[(i + 2) % n] : q[min(n - 1, i + 2)]
            let l = max(a.distance(to: b), 1e-9)
            return Node(x: q[i].x, y: q[i].y, dx: (b.x - a.x) / l, dy: (b.y - a.y) / l)
        }
    }

    private static func rotate(_ p: [PadPoint], _ a: Double) -> [PadPoint] {
        p.map { PadPoint($0.x * cos(a) - $0.y * sin(a), $0.x * sin(a) + $0.y * cos(a)) }
    }
}
