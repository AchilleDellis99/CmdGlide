import Foundation

/// Gesti a più dita: accordi (tocco con 2, 3 o 4 dita) e manopola (due dita che ruotano).
/// Scorrimenti e pizzichi non vengono riconosciuti, così restano alle altre app.
struct MultiTouch {
    enum Event: Equatable { case none, knobBegan, turned(Double), knobEnded }

    static let chordMaxDuration = 0.3
    static let landingWindow = 0.12      // le dita di un accordo arrivano insieme
    static let thumbArea = 0.15          // in basso si appoggia il pollice
    static let chordHeight = 0.4         // le dita di un accordo sono affiancate, il pollice no
    static let tapSlop = 0.05
    static let knobStart = 12.0          // gradi
    /// Entrambe le dita devono muoversi: un pollice appoggiato non trasforma il cursore in manopola.
    static let minFingerTravel = 0.025
    static let otherGesture = 0.05       // scorrimento o pizzico: non è più una manopola

    private enum State { case undecided, knob, other }
    private struct Pair {
        var a: Int32, b: Int32
        var startA: PadPoint, startB: PadPoint
        var angle: Double
        var rotation = 0.0
    }

    private let startTime: Double
    private let quick: Bool              // le dita sono arrivate con ⌘ già premuto
    private var starts: [Int32: PadPoint] = [:]
    private var maxFingers = 0
    private var lastLanding: Double
    private var moved = false
    private var state = State.undecided
    private var pair: Pair?
    var clicked = false

    init(startTime: Double, quick: Bool, first: Touch? = nil) {
        self.startTime = startTime
        self.quick = quick
        lastLanding = startTime
        if let first { starts[first.id] = first.point }
    }

    var isKnob: Bool { state == .knob }
    var isUndecided: Bool { state == .undecided }

    /// Numero di dita dell'accordo, se sollevandole ora ne è stato fatto uno.
    func chord(at time: Double) -> Int? {
        guard state == .undecided, !moved, (2...4).contains(maxFingers), starts.count == maxFingers else { return nil }
        if clicked { return maxFingers }
        let heights = starts.values.map(\.y)
        guard quick, time - startTime <= Self.chordMaxDuration, lastLanding - startTime <= Self.landingWindow,
              let low = heights.min(), let high = heights.max(),
              low >= Self.thumbArea, high - low <= Self.chordHeight else { return nil }
        return maxFingers
    }

    mutating func update(_ touches: [Touch], at time: Double) -> Event {
        maxFingers = max(maxFingers, touches.count)
        for t in touches {
            if starts[t.id] == nil { lastLanding = time }
            let start = starts[t.id, default: t.point]
            starts[t.id] = start
            if start.physical.distance(to: t.point.physical) > Self.tapSlop { moved = true }
        }
        guard touches.count == 2, maxFingers == 2 else {
            pair = nil
            return state == .knob ? .knobEnded : .none
        }

        let t = touches.sorted { $0.id < $1.id }
        let a = t[0].point.physical, b = t[1].point.physical
        let angle = atan2(b.y - a.y, b.x - a.x)
        guard var p = pair, p.a == t[0].id, p.b == t[1].id else {
            pair = Pair(a: t[0].id, b: t[1].id, startA: a, startB: b, angle: angle)
            return state == .knob ? .knobEnded : .none
        }
        var delta = angle - p.angle
        if delta > .pi { delta -= 2 * .pi } else if delta < -.pi { delta += 2 * .pi }
        let clockwise = -delta * 180 / .pi   // y cresce verso l'alto
        p.angle = angle
        p.rotation += clockwise
        pair = p

        switch state {
        case .knob: return clockwise == 0 ? .none : .turned(clockwise)
        case .other: return .none
        case .undecided:
            let gap = a.distance(to: b), startGap = p.startA.distance(to: p.startB)
            let arc = abs(p.rotation) * .pi / 180 * gap / 2
            let shift = hypot((a.x + b.x - p.startA.x - p.startB.x) / 2, (a.y + b.y - p.startA.y - p.startB.y) / 2)
            let pinch = abs(gap - startGap) / 2
            let travel = min(a.distance(to: p.startA), b.distance(to: p.startB))
            // In una rotazione le dita vanno in versi opposti, in uno scorrimento nello stesso.
            let opposite = (a.x - p.startA.x) * (b.x - p.startB.x) + (a.y - p.startA.y) * (b.y - p.startB.y) < 0
            if abs(p.rotation) >= Self.knobStart, travel >= Self.minFingerTravel, opposite, arc > shift, arc > pinch {
                state = .knob
                return .knobBegan
            }
            if max(shift, pinch) >= Self.otherGesture, max(shift, pinch) > arc { state = .other }
            return .none
        }
    }
}
