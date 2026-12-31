import Foundation

public enum Zone: String, Codable, CaseIterable, Sendable { case left, right, top, bottom }
public enum Direction: String, Codable, Sendable { case left, right }

/// Trasforma ⌘ + dita in eventi. Nessuna dipendenza dal sistema: si testa con dati finti.
public final class GestureEngine {
    public enum Output: Equatable {
        case engaged(Zone)              // da qui il cursore va bloccato
        case adjust(Zone, Double)       // bordo sinistro/destro: frazione dell'altezza percorsa
        case step(Direction)            // bordo superiore: uno scatto
        case swipe(Direction)           // bordo inferiore: una volta, quando si solleva il dito
        case abandoned(Zone)            // era una forma iniziata sul bordo: annulla gli effetti
        case tap(Zone, Direction?)      // bordo alto/basso: terzo sinistro, centro (nil) o destro
        case drawing([PadPoint])        // tratto in corso
        case stroke([PadPoint])         // tratto finito, da riconoscere
        case chord(Int)                 // tocco con 2, 3 o 4 dita
        case knobBegan
        case knob(Double)               // gradi, positivi in senso orario
        case ended
    }

    public var sideWidth = 0.15
    public var edgeHeight = 0.18
    public var stepDistance = 0.08

    static let moveThreshold = 0.05
    static let swipeDistance = 0.12
    static let bandEscape = 0.2         // spostamento verticale che trasforma un bordo in disegno
    static let tapMaxDuration = 0.35
    static let commandSettle = 0.08     // evita scatti durante ⌘C, ⌘V...
    static let minStrokeLength = 0.4
    static let strayDepth = 0.2         // quanto si esce da una zona prima di considerarla un disegno
    static let straightness = 0.9       // oltre: è solo il cursore che si sposta

    private enum Phase {
        case undecided, slider(Zone), media(anchor: Double), utility, draw
    }
    private struct Session {
        var id: Int32
        var start: PadPoint
        var last: PadPoint
        var startTime: Double
        var touchBeganWithCommand: Bool
        var phase = Phase.undecided
        var clicked = false
        var points: [PadPoint]
    }

    private var session: Session?
    private var multi: MultiTouch?
    private var lastMotion = -Double.infinity
    /// Dopo uno scorrimento le dita ritoccano spesso il trackpad: non è un accordo.
    static let chordCooldown = 0.5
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
            else if fingers.count > 1, !awaitingLift {
                multi = MultiTouch(startTime: time, quick: false)
                _ = multi?.update(fingers, at: time)
            }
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

    /// Più dita appoggiate con ⌘: gli eventi di scorrimento che ne nascono non sono un'interruzione.
    public var isMultiTouch: Bool { multi != nil }

    /// Due dita appoggiate, ma non si sa ancora se ruotano o scorrono.
    public var mayBecomeKnob: Bool { multi?.isUndecided ?? false && fingers.count == 2 }

    /// Dita appoggiate, se un clic destro (due dita) può ancora valere come accordo.
    public var pendingChord: Int? {
        multi.flatMap { $0.isUndecided && fingers.count == 2 ? 2 : nil }
    }
    public func pressChord() { multi?.clicked = true }

    /// Punto in cui un clic premuto ora vale come un tocco. Nil se è un normale ⌘-clic.
    public var clickSpot: (zone: Zone, side: Direction?)? {
        guard commandDownAt != nil, !blocked, fingers.count == 1, let s = session else { return nil }
        return tapSpot(s.start)
    }

    /// Clic premuto su un bordo: se il dito poi scorre conta lo scorrimento, altrimenti è un tocco.
    public func pressClick() { session?.clicked = true }

    public func releaseClick() -> [Output] {
        guard let s = session, s.clicked, case .undecided = s.phase, let spot = tapSpot(s.start) else { return [] }
        session = nil
        awaitingLift = true // sollevare il dito non deve contare come un secondo tocco
        return [.tap(spot.zone, spot.side), .ended]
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
        if multi != nil || touches.count > 1 { return multiTouch(touches, at: time) }
        let touch = touches[0]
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
        if let zone = strayed(s.phase, at: p), isDeliberate(s.points) {
            s.phase = .draw
            out.append(.abandoned(zone))
        }

        switch s.phase {
        case .undecided, .utility: break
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
        case .draw:
            if isDeliberate(s.points) { out.append(.drawing(s.points)) }
        }
        s.last = p
        session = s
        return out
    }

    private func multiTouch(_ touches: [Touch], at time: Double) -> [Output] {
        if multi == nil {
            if let s = session {
                // Un secondo dito a gesto già iniziato lo annulla.
                guard case .undecided = s.phase, !s.clicked else {
                    awaitingLift = true
                    return cancel()
                }
                multi = MultiTouch(startTime: s.startTime, quick: s.touchBeganWithCommand,
                                   first: Touch(id: s.id, point: s.start))
                session = nil
            } else {
                multi = MultiTouch(startTime: time, quick: true)
            }
        }
        switch multi?.update(touches, at: time) {
        case .knobBegan: return [.knobBegan]
        case .turned(let degrees): return [.knob(degrees)]
        case .knobEnded:
            multi = nil
            lastMotion = time
            awaitingLift = true
            return [.ended]
        default: return []
        }
    }

    private func begin(_ t: Touch, at time: Double, withCommand: Bool) {
        session = Session(id: t.id, start: t.point, last: t.point, startTime: time,
                          touchBeganWithCommand: withCommand, points: [t.point])
    }

    private func cancel() -> [Output] {
        defer { session = nil; multi = nil }
        return session == nil && multi == nil ? [] : [.ended]
    }

    private func finish(at time: Double, lifted: Bool) -> [Output] {
        if let m = multi {
            multi = nil
            if !m.isUndecided { lastMotion = time }
            else if lifted, time - lastMotion >= Self.chordCooldown, let n = m.chord(at: time) { return [.chord(n), .ended] }
            return [.ended]
        }
        guard let s = session else { return [] }
        session = nil
        switch s.phase {
        case .undecided:
            let quick = lifted && s.touchBeganWithCommand && time - s.startTime <= Self.tapMaxDuration
            if s.clicked || quick, let spot = tapSpot(s.start) {
                return [.tap(spot.zone, spot.side), .ended]
            }
        case .utility:
            let dx = s.last.x - s.start.x
            if abs(dx) >= Self.swipeDistance { return [.swipe(dx > 0 ? .right : .left), .ended] }
        case .draw where isDeliberate(s.points):
            return [.stroke(s.points), .ended]
        default: break
        }
        return [.ended]
    }

    /// Negli angoli decide la direzione: in verticale vince il lato, in orizzontale il bordo.
    private func decide(from a: PadPoint, to b: PadPoint) -> Phase {
        let dx = abs(b.physical.x - a.physical.x), dy = abs(b.physical.y - a.physical.y)
        if dy > dx {
            if a.x >= 1 - sideWidth { return .slider(.right) }
            if a.x <= sideWidth { return .slider(.left) }
        }
        guard let zone = tapSpot(a)?.zone else { return .draw }
        // Appoggiando il dito sul bordo il punto letto scivola in verticale:
        // si aspetta che lo scorrimento sia chiaro invece di scartarlo subito.
        if dx >= Self.moveThreshold, dx > dy * 0.7 {
            return zone == .top ? .media(anchor: a.x) : .utility
        }
        return dy >= Self.bandEscape ? .draw : .undecided
    }

    private func tapSpot(_ p: PadPoint) -> (zone: Zone, side: Direction?)? {
        let side: Direction? = p.x < 1.0 / 3 ? .left : p.x > 2.0 / 3 ? .right : nil
        if p.y >= 1 - edgeHeight { return (.top, side) }
        if p.y <= edgeHeight { return (.bottom, side) }
        return nil
    }

    private func strayed(_ phase: Phase, at p: PadPoint) -> Zone? {
        switch phase {
        case .slider(.right) where p.x < 1 - sideWidth - Self.strayDepth: .right
        case .slider(.left) where p.x > sideWidth + Self.strayDepth: .left
        case .media where p.y < 1 - edgeHeight - Self.strayDepth: .top
        case .utility where p.y > edgeHeight + Self.strayDepth: .bottom
        default: nil
        }
    }

    private func isDeliberate(_ points: [PadPoint]) -> Bool {
        let path = points.map(\.physical)
        let length = pathLength(path)
        guard length >= Self.minStrokeLength, let a = path.first, let b = path.last else { return false }
        return a.distance(to: b) / length < Self.straightness
    }
}
