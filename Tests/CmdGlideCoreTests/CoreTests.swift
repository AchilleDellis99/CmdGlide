import XCTest
@testable import CmdGlideCore

private struct Seeded: RandomNumberGenerator {
    var s: UInt64
    mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s ^ (s >> 29) }
}

/// Percorre i vertici a passi fitti, come le letture a ~100 Hz del trackpad.
private func trace(_ corners: [PadPoint], steps: Int = 25) -> [PadPoint] {
    var out = [corners[0]]
    for (a, b) in zip(corners, corners.dropFirst()) {
        for i in 1...steps {
            let t = Double(i) / Double(steps)
            out.append(PadPoint(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t))
        }
    }
    return out
}

final class EngineTests: XCTestCase {
    typealias Out = GestureEngine.Output

    private func run(_ pts: [PadPoint], dt: Double = 0.01, engine e: GestureEngine = GestureEngine()) -> [Out] {
        var out = e.command(down: true, at: 0)
        var t = 0.2
        for p in pts { out += e.touches([Touch(id: 1, point: p)], at: t); t += dt }
        out += e.touches([], at: t)
        return out
    }
    private func total(_ out: [Out], _ zone: Zone) -> Double {
        out.reduce(0) { if case .adjust(zone, let d) = $1 { return $0 + d }; return $0 }
    }

    func testRightEdgeUpRaises() {
        let out = run(trace([PadPoint(0.95, 0.2), PadPoint(0.95, 0.8)]))
        XCTAssertEqual(total(out, .right), 0.55, accuracy: 0.05)
        XCTAssertEqual(total(out, .left), 0)
        XCTAssertEqual(out.last, .ended)
    }
    func testLeftEdgeDownLowers() {
        XCTAssertLessThan(total(run(trace([PadPoint(0.05, 0.8), PadPoint(0.05, 0.2)])), .left), -0.5)
    }
    func testTopSlideSteps() {
        let fwd = run(trace([PadPoint(0.3, 0.95), PadPoint(0.64, 0.95)]))
        XCTAssertEqual(fwd.filter { $0 == .step(.right) }.count, 4)
        let back = run(trace([PadPoint(0.64, 0.95), PadPoint(0.3, 0.95)]))
        XCTAssertEqual(back.filter { $0 == .step(.left) }.count, 4)
    }
    func testBottomSwipeFiresOnce() {
        let out = run(trace([PadPoint(0.2, 0.05), PadPoint(0.8, 0.05)]))
        XCTAssertEqual(out.filter { $0 == .swipe(.right) }.count, 1)
    }
    func testCornerIsDecidedByDirection() {
        let corner = PadPoint(0.95, 0.95)
        XCTAssertTrue(run(trace([corner, PadPoint(0.95, 0.4)])).contains(.engaged(.right)))
        XCTAssertTrue(run(trace([corner, PadPoint(0.4, 0.95)])).contains(.engaged(.top)))
    }
    func testTapsOnlyOnTopAndBottom() {
        XCTAssertTrue(run([PadPoint(0.5, 0.95), PadPoint(0.5, 0.95)]).contains(.tap(.top, nil)))
        XCTAssertTrue(run([PadPoint(0.5, 0.05), PadPoint(0.5, 0.05)]).contains(.tap(.bottom, nil)))
        XCTAssertEqual(run([PadPoint(0.5, 0.5), PadPoint(0.5, 0.5)]), [.ended])
    }
    func testPressedClickCountsOnceAndCanRepeat() {
        let e = GestureEngine()
        _ = e.command(down: true, at: 0)
        for t in [0.2, 1.2] {
            _ = e.touches([Touch(id: 1, point: PadPoint(0.5, 0.05))], at: t)
            XCTAssertEqual(e.clickSpot?.zone, .bottom)
            e.pressClick()
            XCTAssertEqual(e.releaseClick(), [.tap(.bottom, nil), .ended])
            XCTAssertNil(e.clickSpot)
            XCTAssertEqual(e.touches([Touch(id: 1, point: PadPoint(0.5, 0.05))], at: t + 0.05), [])
            XCTAssertEqual(e.touches([], at: t + 0.1), [], "il rilascio non deve valere come secondo tocco")
        }
    }
    func testTapSides() {
        XCTAssertTrue(run([PadPoint(0.2, 0.95), PadPoint(0.2, 0.95)]).contains(.tap(.top, .left)))
        XCTAssertTrue(run([PadPoint(0.8, 0.05), PadPoint(0.8, 0.05)]).contains(.tap(.bottom, .right)))
    }
    func testVerticalSettlingDoesNotLoseTheSwipe() {
        // Il dito si appoggia, il punto letto sale, poi scorre in orizzontale.
        let bottom = run(trace([PadPoint(0.4, 0.04), PadPoint(0.41, 0.13), PadPoint(0.7, 0.13)]))
        XCTAssertEqual(bottom.filter { $0 == .swipe(.right) }.count, 1)
        let top = run(trace([PadPoint(0.6, 0.96), PadPoint(0.59, 0.87), PadPoint(0.3, 0.87)]))
        XCTAssertGreaterThanOrEqual(top.filter { $0 == .step(.left) }.count, 3)
    }
    func testPressAndSlideIsASwipeNotAClick() {
        let e = GestureEngine()
        _ = e.command(down: true, at: 0)
        _ = e.touches([Touch(id: 1, point: PadPoint(0.4, 0.05))], at: 0.2)
        e.pressClick()
        var out: [Out] = []
        for (i, p) in trace([PadPoint(0.4, 0.05), PadPoint(0.7, 0.05)]).enumerated() {
            out += e.touches([Touch(id: 1, point: p)], at: 0.21 + Double(i) * 0.01)
        }
        out += e.releaseClick() + e.touches([], at: 1)
        XCTAssertEqual(out, [.engaged(.bottom), .swipe(.right), .ended])
    }
    func testClickElsewhereIsANormalClick() {
        let e = GestureEngine()
        _ = e.touches([Touch(id: 1, point: PadPoint(0.5, 0.05))], at: 0)
        XCTAssertNil(e.clickSpot, "senza ⌘")
        _ = e.touches([], at: 0.1)
        _ = e.command(down: true, at: 0.2)
        _ = e.touches([Touch(id: 1, point: PadPoint(0.5, 0.5))], at: 0.3)
        XCTAssertNil(e.clickSpot, "al centro")
    }
    func testLongRestIsNotATap() {
        XCTAssertEqual(run([PadPoint(0.5, 0.95), PadPoint(0.5, 0.95)], dt: 0.3), [.ended])
    }
    func testNothingWithoutCommand() {
        let e = GestureEngine()
        for p in trace([PadPoint(0.95, 0.2), PadPoint(0.95, 0.8)]) {
            XCTAssertEqual(e.touches([Touch(id: 1, point: p)], at: 1), [])
        }
        XCTAssertEqual(e.touches([], at: 2), [])
    }
    func testFingerAlreadyRestingWhenCommandGoesDown() {
        let e = GestureEngine()
        _ = e.touches([Touch(id: 1, point: PadPoint(0.95, 0.2))], at: 0)
        _ = e.command(down: true, at: 1)
        var out: [Out] = []
        for (i, p) in trace([PadPoint(0.95, 0.2), PadPoint(0.95, 0.8)]).enumerated() {
            out += e.touches([Touch(id: 1, point: p)], at: 1.1 + Double(i) * 0.01)
        }
        XCTAssertGreaterThan(total(out, .right), 0.5)
    }
    func testShortcutBlocksUntilCommandReleased() {
        let e = GestureEngine()
        _ = e.command(down: true, at: 0)
        _ = e.interrupt()
        XCTAssertEqual(e.touches([Touch(id: 1, point: PadPoint(0.95, 0.2))], at: 0.2), [])
        XCTAssertEqual(e.touches([Touch(id: 1, point: PadPoint(0.95, 0.8))], at: 0.3), [])
        XCTAssertEqual(e.touches([], at: 0.4), [])
        _ = e.command(down: false, at: 0.5)
        XCTAssertTrue(run(trace([PadPoint(0.95, 0.2), PadPoint(0.95, 0.8)]), engine: e).contains(.engaged(.right)))
    }
    func testSecondFingerCancels() {
        let e = GestureEngine()
        _ = e.command(down: true, at: 0)
        _ = e.touches([Touch(id: 1, point: PadPoint(0.95, 0.2))], at: 0.2)
        let two = [Touch(id: 1, point: PadPoint(0.95, 0.5)), Touch(id: 2, point: PadPoint(0.5, 0.5))]
        _ = e.touches([Touch(id: 1, point: PadPoint(0.95, 0.4))], at: 0.25)
        XCTAssertEqual(e.touches(two, at: 0.3), [.ended])
        XCTAssertEqual(e.touches([Touch(id: 1, point: PadPoint(0.95, 0.9))], at: 0.4), [])
    }
    func testStraightCursorMoveIsNotAStroke() {
        let out = run(trace([PadPoint(0.3, 0.3), PadPoint(0.7, 0.7)]))
        XCTAssertEqual(out, [.ended])
    }
    func testDrawingYieldsStrokeOnCommandRelease() {
        let e = GestureEngine()
        _ = e.command(down: true, at: 0)
        for p in trace([PadPoint(0.3, 0.7), PadPoint(0.7, 0.7), PadPoint(0.3, 0.3), PadPoint(0.7, 0.3)]) {
            _ = e.touches([Touch(id: 1, point: p)], at: 0.5)
        }
        guard case .stroke = e.command(down: false, at: 1).first else { return XCTFail("nessun tratto") }
    }
    func testShapeStartedOnTheEdgeBecomesADrawing() {
        let corners = [PadPoint(0.3, 0.9), PadPoint(0.7, 0.9), PadPoint(0.3, 0.3), PadPoint(0.7, 0.3)]
        let out = run(trace(corners))
        XCTAssertTrue(out.contains(.abandoned(.top)))
        guard case .stroke(let points) = out[out.count - 2] else { return XCTFail("nessun tratto") }
        XCTAssertEqual(Settings().recognizer.recognize(points)?.id, "zeta")
        let square = [PadPoint(0.3, 0.1), PadPoint(0.7, 0.1), PadPoint(0.7, 0.7), PadPoint(0.3, 0.7), PadPoint(0.3, 0.1)]
        XCTAssertFalse(run(trace(square)).contains { if case .swipe = $0 { return true }; return false })
    }
    func testDecodeRawFrames() {
        var raw = [UInt8](repeating: 0, count: Touch.stride * 2)
        raw.withUnsafeMutableBytes { b in
            b.storeBytes(of: 7, toByteOffset: 16, as: Int32.self)
            b.storeBytes(of: 5, toByteOffset: 20, as: Int32.self)
            b.storeBytes(of: 0.25, toByteOffset: 32, as: Float.self)
            b.storeBytes(of: 0.75, toByteOffset: 36, as: Float.self)
            b.storeBytes(of: 7, toByteOffset: 96 + 20, as: Int32.self) // dito che si sta staccando
        }
        XCTAssertEqual(raw.withUnsafeBytes { Touch.decode($0.baseAddress!, count: 2) },
                       [Touch(id: 7, point: PadPoint(0.25, 0.75))])
    }
}

final class MultiTouchTests: XCTestCase {
    typealias Out = GestureEngine.Output

    /// Fotogrammi a 100 Hz; ⌘ è premuto da 0.
    private func run(_ frames: [[PadPoint]], lift: Bool = true) -> [Out] {
        let e = GestureEngine()
        var out = e.command(down: true, at: 0), t = 0.2
        for f in frames {
            out += e.touches(f.enumerated().map { Touch(id: Int32($0.offset), point: $0.element) }, at: t)
            t += 0.01
        }
        if lift { out += e.touches([], at: t) }
        return out
    }
    private func rest(_ n: Int, frames: Int = 10) -> [[PadPoint]] {
        Array(repeating: (0..<n).map { PadPoint(0.3 + 0.12 * Double($0), 0.5) }, count: frames)
    }
    /// Due dita opposte attorno a un centro, `degrees` positivi in senso orario.
    private func twist(_ degrees: Double, frames: Int = 50, drift: Double = 0) -> [[PadPoint]] {
        (0...frames).map { i in
            let k = Double(i) / Double(frames), a = -degrees * k * .pi / 180 + 0.6
            return [0, Double.pi].map { side in
                PadPoint(0.5 + drift * k + 0.2 * cos(a + side) / PadPoint.aspect, 0.5 + 0.2 * sin(a + side))
            }
        }
    }
    private func turned(_ out: [Out]) -> Double {
        out.reduce(0) { if case .knob(let d) = $1 { return $0 + d }; return $0 }
    }

    func testChords() {
        for n in 2...4 { XCTAssertEqual(run(rest(n)), [.chord(n), .ended]) }
        XCTAssertEqual(run(rest(5)), [.ended])
    }
    func testFingersLandAndLiftOneAtATime() {
        XCTAssertEqual(run(rest(1, frames: 3) + rest(2, frames: 3) + rest(3, frames: 6) + rest(2, frames: 2) + rest(1, frames: 2)),
                       [.chord(3), .ended])
    }
    func testThumbIsNotPartOfAChord() {
        let bottom = Array(repeating: [PadPoint(0.4, 0.08), PadPoint(0.45, 0.4)], count: 10)
        let high = Array(repeating: [PadPoint(0.35, 0.25), PadPoint(0.5, 0.75)], count: 10)
        XCTAssertEqual(run(bottom), [.ended])
        XCTAssertEqual(run(high), [.ended])
    }
    func testFingersLandingFarApartInTimeAreNotAChord() {
        XCTAssertEqual(run(rest(1, frames: 16) + rest(2, frames: 8)), [.ended])
    }
    func testTouchRightAfterAScrollIsNotAChord() {
        let e = GestureEngine()
        func two(_ y: Double) -> [Touch] { [Touch(id: 1, point: PadPoint(0.4, y)), Touch(id: 2, point: PadPoint(0.52, y))] }
        _ = e.command(down: true, at: 0)
        for i in 0...20 { _ = e.touches(two(0.3 + Double(i) * 0.015), at: 0.2 + Double(i) * 0.01) }
        _ = e.touches([], at: 0.45)
        _ = e.touches(two(0.4), at: 0.55)
        XCTAssertEqual(e.touches([], at: 0.65), [.ended])
        _ = e.touches(two(0.4), at: 2)
        XCTAssertEqual(e.touches([], at: 2.1), [.chord(2), .ended])
    }
    /// Scorrimenti veri: le dita non vanno parallele né alla stessa velocità.
    func testSloppyScrollsNeverTurnTheKnob() {
        var rng = Seeded(s: 5)
        for _ in 0..<300 {
            let angle = Double.random(in: 0...(2 * .pi), using: &rng), gap = Double.random(in: 0.12...0.35, using: &rng)
            let aAngle = angle + .random(in: -0.35...0.35, using: &rng), bAngle = angle + .random(in: -0.35...0.35, using: &rng)
            let aSpeed = Double.random(in: 0.006...0.015, using: &rng), bSpeed = aSpeed * .random(in: 0.6...1.4, using: &rng)
            let frames = (0...40).map { i -> [PadPoint] in
                let t = Double(i)
                return [PadPoint(0.45 + cos(aAngle) * aSpeed * t, 0.5 + sin(aAngle) * aSpeed * t),
                        PadPoint(0.45 + gap + cos(bAngle) * bSpeed * t, 0.52 + sin(bAngle) * bSpeed * t)]
            }
            XCTAssertEqual(run(frames), [.ended])
        }
    }
    func testKnobStartsBeforeScrollIsReleased() {
        // Finché è incerta lo scorrimento resta fermo, poi subito manopola: la pagina non si muove.
        let e = GestureEngine()
        _ = e.command(down: true, at: 0)
        var began = false
        for (i, f) in twist(120, frames: 60).enumerated() where !began {
            let out = e.touches(f.enumerated().map { Touch(id: Int32($0.offset), point: $0.element) }, at: 0.2 + Double(i) * 0.01)
            began = out.contains(.knobBegan)
            XCTAssertTrue(began || e.mayBecomeKnob)
        }
        XCTAssertTrue(began)
    }
    func testLongRestIsNotAChord() {
        XCTAssertEqual(run(rest(2, frames: 60)), [.ended])
    }
    func testKnobBothWays() {
        let right = run(twist(180)), left = run(twist(-180))
        XCTAssertEqual(right.first, .knobBegan)
        XCTAssertEqual(right.last, .ended)
        XCTAssertEqual(turned(right), 180 - 12, accuracy: 5)
        XCTAssertEqual(turned(left), -180 + 12, accuracy: 5)
    }
    func testKnobPastAFullTurnWithDrift() {
        XCTAssertEqual(turned(run(twist(400, frames: 120, drift: 0.05))), 388, accuracy: 8)
    }
    func testScrollAndPinchAreLeftAlone() {
        let scroll = (0...30).map { i in [PadPoint(0.4, 0.3 + Double(i) * 0.015), PadPoint(0.55, 0.32 + Double(i) * 0.015)] }
        let pinch = (0...30).map { i in [PadPoint(0.45 - Double(i) * 0.008, 0.5), PadPoint(0.55 + Double(i) * 0.008, 0.52)] }
        XCTAssertEqual(run(scroll), [.ended])
        XCTAssertEqual(run(pinch), [.ended])
    }
    func testRestingThumbIsNotAKnob() {
        let move = (0...30).map { i in [PadPoint(0.3, 0.1), PadPoint(0.4 + Double(i) * 0.012, 0.7 - Double(i) * 0.01)] }
        XCTAssertEqual(run(move), [.ended])
    }
    func testKnobEndsWhenAFingerLeavesAndNeedsALift() {
        let out = run(twist(90) + [[PadPoint(0.9, 0.2)], [PadPoint(0.9, 0.5)], [PadPoint(0.9, 0.8)]])
        XCTAssertEqual(out.filter { $0 == .ended }.count, 1)
        XCTAssertEqual(out.last, .ended)
    }
    func testShortcutCancelsAndCommandReleaseIsNotAChord() {
        let e = GestureEngine()
        let two = [Touch(id: 1, point: PadPoint(0.4, 0.5)), Touch(id: 2, point: PadPoint(0.6, 0.5))]
        _ = e.command(down: true, at: 0)
        _ = e.touches(two, at: 0.2)
        XCTAssertEqual(e.command(down: false, at: 0.25), [.ended])
        _ = e.touches([], at: 0.3)
        _ = e.command(down: true, at: 1)
        _ = e.touches(two, at: 1.2)
        XCTAssertEqual(e.interrupt(), [.ended])
        XCTAssertEqual(e.touches([], at: 1.3), [])
    }
    func testTwoFingerPressIsAChord() {
        let e = GestureEngine()
        let two = [Touch(id: 1, point: PadPoint(0.4, 0.5)), Touch(id: 2, point: PadPoint(0.6, 0.5))]
        _ = e.command(down: true, at: 0)
        _ = e.touches(two, at: 0.2)
        XCTAssertEqual(e.pendingChord, 2)
        e.pressChord()
        XCTAssertEqual(e.touches([], at: 1.5), [.chord(2), .ended])
    }
    func testSettingsFromVersion01KeepTheirValues() throws {
        var s = Settings()
        s.right = .brightness
        s.shapes[0].name = "Patata"
        var json = try JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as! [String: Any]
        for k in ["chord2", "chord3", "chord4", "knob"] { XCTAssertNotNil(json.removeValue(forKey: k)) }
        XCTAssertEqual(try JSONDecoder().decode(Settings.self, from: JSONSerialization.data(withJSONObject: json)), s)
    }
}

final class ShapeTests: XCTestCase {
    private let recognizer = ShapeRecognizer(templates: Settings.defaultShapes.compactMap {
        .init(id: $0.id, points: $0.points)
    })

    /// Disegno "a mano": inizio e verso casuali se chiuso, storto, deformato e tremolante.
    private func handDrawn(_ id: String, _ rng: inout Seeded) -> [PadPoint] {
        var corners = Settings.defaultShapes.first { $0.id == id }!.points
        if id != "zeta" {
            corners.removeLast()
            let k = Int.random(in: 0..<corners.count, using: &rng)
            corners = Array(corners[k...] + corners[..<k])
            if Bool.random(using: &rng) { corners.reverse() }
            corners.append(corners[0])
        }
        let a = Double.random(in: -0.17...0.17, using: &rng)
        let sx = Double.random(in: 0.5...1.1, using: &rng), sy = Double.random(in: 0.5...1.1, using: &rng)
        var wobble = PadPoint(0, 0)
        return trace(corners, steps: id == "circle" ? 2 : 25).map { p in
            wobble.x = wobble.x * 0.9 + Double.random(in: -0.008...0.008, using: &rng)
            wobble.y = wobble.y * 0.9 + Double.random(in: -0.008...0.008, using: &rng)
            let x = (p.x - 0.5) * PadPoint.aspect * sx, y = (p.y - 0.5) * sy
            return PadPoint(0.5 + (x * cos(a) - y * sin(a)) / PadPoint.aspect + wobble.x,
                            0.5 + x * sin(a) + y * cos(a) + wobble.y)
        }
    }

    func testHandDrawnShapes() {
        var rng = Seeded(s: 42)
        for id in ["circle", "square", "zeta"] {
            let hits = (0..<100).filter { _ in recognizer.recognize(handDrawn(id, &rng))?.id == id }.count
            print("\(id): \(hits)/100")
            XCTAssertGreaterThanOrEqual(hits, 95, id)
        }
    }
    /// Come si disegna davvero sul trackpad: vertici fuori posto, angoli tondi, figura inclinata,
    /// chiusa male (aperta o oltre l'inizio) e con un piccolo gancio quando il dito si appoggia.
    private func sloppy(_ corners: [PadPoint], closed: Bool, _ rng: inout Seeded) -> [PadPoint] {
        var c = corners
        if closed {
            c.removeLast()
            let k = Int.random(in: 0..<c.count, using: &rng)
            c = Array(c[k...] + c[..<k])
            if Bool.random(using: &rng) { c.reverse() }
        }
        let jitter = c.count > 10 ? 0.012 : 0.06
        c = c.map { PadPoint($0.x + .random(in: -jitter...jitter, using: &rng) / PadPoint.aspect,
                             $0.y + .random(in: -jitter...jitter, using: &rng)) }
        if closed { c.append(c[0]) }
        var path = trace(c, steps: c.count > 10 ? 3 : 30)
        if closed {
            let n = Int(Double(path.count) * .random(in: -0.12...0.12, using: &rng))
            path = n < 0 ? Array(path.dropLast(-n)) : path + path[1..<(n + 1)]
        }
        let r = Int.random(in: 2...8, using: &rng) // angoli tondi
        path = path.indices.map { i in
            let w = path[max(0, i - r)...min(path.count - 1, i + r)]
            return PadPoint(w.map(\.x).reduce(0, +) / Double(w.count), w.map(\.y).reduce(0, +) / Double(w.count))
        }
        path.insert(PadPoint(path[0].x + .random(in: -0.02...0.02, using: &rng),
                             path[0].y + .random(in: -0.03...0.03, using: &rng)), at: 0)
        let a = Double.random(in: -0.35...0.35, using: &rng)
        let sx = Double.random(in: 0.45...1.2, using: &rng), sy = sx * .random(in: 0.65...1.5, using: &rng)
        return path.map { p in
            let x = (p.x - 0.5) * PadPoint.aspect * sx, y = (p.y - 0.5) * sy
            return PadPoint(0.5 + (x * cos(a) - y * sin(a)) / PadPoint.aspect, 0.5 + x * sin(a) + y * cos(a))
        }
    }

    func testSloppyShapes() {
        var rng = Seeded(s: 7)
        for shape in Settings.defaultShapes {
            var tally: [String: Int] = [:], scores: [Double] = []
            for _ in 0..<150 {
                let stroke = sloppy(shape.points, closed: shape.id != "zeta", &rng)
                tally[recognizer.recognize(stroke)?.id ?? "-", default: 0] += 1
                scores.append(recognizer.ranked(stroke).first?.score ?? 0)
            }
            scores.sort()
            print("storto \(shape.id): \(tally), punteggio 5%: \(scores[7]), mediano: \(scores[75])")
            XCTAssertGreaterThanOrEqual(tally[shape.id] ?? 0, 135, shape.id)
        }
    }

    func testRandomScribblesAreMostlyRejected() {
        var rng = Seeded(s: 99)
        var accepted = 0, scores: [Double] = []
        for _ in 0..<100 {
            let c = (0..<7).map { _ in PadPoint(.random(in: 0.2...0.8, using: &rng), .random(in: 0.2...0.8, using: &rng)) }
            if recognizer.recognize(trace(c)) != nil { accepted += 1 }
            scores.append(recognizer.ranked(trace(c)).first?.score ?? 0)
        }
        print("scarabocchi accettati: \(accepted)/100, punteggi più alti: \(scores.sorted().suffix(5))")
        XCTAssertLessThanOrEqual(accepted, 10)
    }

    func testOtherShapesAreRejected() {
        let n = trace([PadPoint(0.3, 0.2), PadPoint(0.3, 0.8), PadPoint(0.7, 0.2), PadPoint(0.7, 0.8)])
        let v = trace([PadPoint(0.3, 0.8), PadPoint(0.5, 0.2), PadPoint(0.7, 0.8)])
        let mirroredZ = trace([PadPoint(0.7, 0.8), PadPoint(0.3, 0.8), PadPoint(0.7, 0.2), PadPoint(0.3, 0.2)])
        for (name, s) in [("N", n), ("V", v), ("S", mirroredZ)] {
            XCTAssertNil(recognizer.recognize(s), "\(name): \(recognizer.ranked(s))")
        }
        let triangle = trace([PadPoint(0.5, 0.8), PadPoint(0.75, 0.2), PadPoint(0.25, 0.2), PadPoint(0.5, 0.8)])
        XCTAssertNil(recognizer.recognize(triangle), "triangolo: \(recognizer.ranked(triangle))")
    }
    func testRoundedWavyZetaIsRecognized() {
        // Come esce spesso dal trackpad: angoli tondi, quasi un 2.
        let wavy = trace([PadPoint(0.3, 0.6), PadPoint(0.5, 0.75), PadPoint(0.6, 0.6), PadPoint(0.4, 0.35), PadPoint(0.5, 0.2), PadPoint(0.8, 0.35)])
        XCTAssertEqual(recognizer.recognize(wavy)?.id, "zeta")
    }
    func testLearningAnUnusualStroke() {
        var s = Settings()
        // Molto lontano dal modello: una W insegnata al posto della zeta.
        let odd = trace([PadPoint(0.2, 0.8), PadPoint(0.35, 0.2), PadPoint(0.5, 0.7), PadPoint(0.65, 0.2), PadPoint(0.8, 0.8)])
        XCTAssertNil(s.recognizer.recognize(odd))
        s.shapes[2].learn(odd)
        XCTAssertEqual(s.recognizer.recognize(odd)?.id, "zeta")
        for _ in 0..<20 { s.shapes[2].learn(odd) }
        XCTAssertEqual(s.shapes[2].samples?.count, ShapeGesture.maxSamples)
    }
    func testOldSettingsStillLoad() throws {
        let old = #"{"id":"a","name":"A","points":[{"x":0,"y":0}],"action":{"none":{}}}"#
        XCTAssertNil(try JSONDecoder().decode(ShapeGesture.self, from: Data(old.utf8)).samples)
    }
    func testSettingsRoundTripAndCombo() throws {
        var s = Settings()
        s.shapes[0].action = .openApp("/Applications/Safari.app")
        XCTAssertEqual(try JSONDecoder().decode(Settings.self, from: JSONEncoder().encode(s)), s)
        XCTAssertEqual(KeyCombo("cmd + shift + T")?.keyCode, 17)
        XCTAssertEqual(KeyCombo("cmd+shift+t")?.modifiers, [.command, .shift])
        XCTAssertNil(KeyCombo("cmd+"))
        XCTAssertNil(KeyCombo("foo+t"))
    }
}
