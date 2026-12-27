import Foundation

public enum Zone: String, Codable, CaseIterable, Sendable { case left, right, top, bottom }
public enum Direction: String, Codable, Sendable { case left, right }

/// Trasforma ⌘ + dita in eventi. Nessuna dipendenza dal sistema: si testa con dati finti.
public final class GestureEngine {
    public enum Output: Equatable {
        case engaged(Zone)              // da qui il cursore va bloccato
        case adjust(Zone, Double)       // bordo sinistro/destro: frazione dell'altezza percorsa
        case step(Direction)            // bordo superiore: uno scatto
        case swipe(Direction)           // bordo inferiore: una volta per gesto
        case tap(Zone)
        case drawing([PadPoint])        // tratto in corso
        case stroke([PadPoint])         // tratto finito, da riconoscere
        case ended
    }

    public var sideWidth = 0.15
    public var edgeHeight = 0.18
    public var stepDistance = 0.08

    static let moveThreshold = 0.05
    static let swipeDistance = 0.18
    static let tapMaxDuration = 0.35
    static let commandSettle = 0.08     // evita scatti durante ⌘C, ⌘V...
    static let minStrokeLength = 0.5
    static let straightness = 0.9       // oltre: è solo il cursore che si sposta

    private enum Phase {
        case undecided, slider(Zone), media(anchor: Double), utility(fired: Bool), draw
    }
    private struct Session {
        var id: Int32
        var start: PadPoint
        var last: PadPoint
        var startTime: Double
        var touchBeganWithCommand: Bool
        var phase = Phase.undecided
        var points: [PadPoint]
    }

    private var session: Session?
    private var blocked = false
    private var awaitingLift = false
    private var commandDownAt: Double?
    private var fingers: [Touch] = []

    public init() {}

    public func command(down: Bool, at time: Double) -> [Output] {
        if down {
            guard commandDownAt == nil else { return [] }
            commandDownAt = time
            blocked = false
            if fingers.count == 1 { begin(fingers[0], at: time, withCommand: false) }
            else if fingers.count > 1 { blocked = true }
            return []
        }
        guard commandDownAt != nil else { return [] }
        let out = finish(at: time, lifted: false)
        commandDownAt = nil
        blocked = false
        return out
    }

    /// Un tasto o un clic: era una scorciatoia, non un gesto.
    public func interrupt() -> [Output] {
        guard commandDownAt != nil else { return [] }
        blocked = true
        return cancel()
    }

    /// Zona in cui un clic premuto ora vale come un tocco. Nil se è un normale ⌘-clic.
    public var clickZone: Zone? {
        guard commandDownAt != nil, !blocked, fingers.count == 1, let s = session,
              case .undecided = s.phase else { return nil }
        return tapZone(s.last)
    }

    /// Il clic è stato usato: il dito va sollevato prima di un nuovo gesto,
    /// altrimenti il rilascio conterebbe come un secondo tocco.
    public func consumeClick() {
        session = nil
        awaitingLift = true
    }

    public func touches(_ touches: [Touch], at time: Double) -> [Output] {
        fingers = touches
        if touches.isEmpty { awaitingLift = false }
        guard !awaitingLift else { return [] }
        guard let commandDownAt else { return [] }
        if touches.isEmpty {
            let out = finish(at: time, lifted: true)
            // Dopo una scorciatoia si riparte solo rilasciando ⌘.
            return out
        }
        guard !blocked else { return [] }
        guard touches.count == 1, let touch = touches.first else {
            blocked = true
            return cancel()
        }
        guard var s = session, s.id == touch.id else {
            let out = finish(at: time, lifted: true)
            begin(touch, at: time, withCommand: true)
            return out
        }

        var out: [Output] = []
        let p = touch.point
        s.points.append(p)

        if case .undecided = s.phase,
           time - commandDownAt >= Self.commandSettle,
           s.start.physical.distance(to: p.physical) >= Self.moveThreshold {
            s.phase = decide(from: s.start, to: p)
            switch s.phase {
            case .slider(let z): out.append(.engaged(z)); s.last = p
            case .media: out.append(.engaged(.top))
            case .utility: out.append(.engaged(.bottom))
            default: break
            }
        }

        switch s.phase {
        case .undecided: break
        case .slider(let zone):
            let dy = p.y - s.last.y
            if dy != 0 { out.append(.adjust(zone, dy)) }
        case .media(var anchor):
            while abs(p.x - anchor) >= stepDistance {
                let forward = p.x > anchor
                anchor += forward ? stepDistance : -stepDistance
                out.append(.step(forward ? .right : .left))
            }
            s.phase = .media(anchor: anchor)
        case .utility(let fired):
            let dx = p.x - s.start.x
            if !fired, abs(dx) >= Self.swipeDistance {
                out.append(.swipe(dx > 0 ? .right : .left))
                s.phase = .utility(fired: true)
            }
        case .draw:
            if isDeliberate(s.points) { out.append(.drawing(s.points)) }
        }
        s.last = p
        session = s
        return out
    }

    private func begin(_ t: Touch, at time: Double, withCommand: Bool) {
        session = Session(id: t.id, start: t.point, last: t.point, startTime: time,
                          touchBeganWithCommand: withCommand, points: [t.point])
    }

    private func cancel() -> [Output] {
        defer { session = nil }
        return session == nil ? [] : [.ended]
    }

    private func finish(at time: Double, lifted: Bool) -> [Output] {
        guard let s = session else { return [] }
        session = nil
        switch s.phase {
        case .undecided:
            if lifted, s.touchBeganWithCommand, time - s.startTime <= Self.tapMaxDuration,
               let zone = tapZone(s.start) {
                return [.tap(zone), .ended]
            }
        case .draw where isDeliberate(s.points):
            return [.stroke(s.points), .ended]
        default: break
        }
        return [.ended]
    }

    /// Negli angoli decide la direzione: in verticale vince il lato, in orizzontale il bordo.
    private func decide(from a: PadPoint, to b: PadPoint) -> Phase {
        let d = PadPoint(b.physical.x - a.physical.x, b.physical.y - a.physical.y)
        if abs(d.y) > abs(d.x) {
            if a.x >= 1 - sideWidth { return .slider(.right) }
            if a.x <= sideWidth { return .slider(.left) }
        } else {
            if a.y >= 1 - edgeHeight { return .media(anchor: a.x) }
            if a.y <= edgeHeight { return .utility(fired: false) }
        }
        return .draw
    }

    private func tapZone(_ p: PadPoint) -> Zone? {
        if p.y >= 1 - edgeHeight { return .top }
        if p.y <= edgeHeight { return .bottom }
        return nil
    }

    private func isDeliberate(_ points: [PadPoint]) -> Bool {
        let path = points.map(\.physical)
        let length = pathLength(path)
        guard length >= Self.minStrokeLength, let a = path.first, let b = path.last else { return false }
        return a.distance(to: b) / length < Self.straightness
    }
}
