import XCTest
@testable import CmdGlideCore

/// Scrittura a mano simulata: lettera deformata in modo morbido, inclinata, con tratti
/// spostati tra loro e un po' più lunghi o corti del dovuto.
func handwritten(_ ink: Ink, _ rng: inout Seeded, amount: Double = 1) -> Ink {
    func r(_ k: Double) -> Double { .random(in: -k * amount...k * amount, using: &rng) }
    let w = (0..<8).map { _ in r(0.05) }, ph = (0..<4).map { _ in Double.random(in: 0...6.28, using: &rng) }
    let tilt = r(0.2), sx = 0.45 * .random(in: 0.75...1.25, using: &rng), sy = 0.55 * .random(in: 0.75...1.25, using: &rng)
    return ink.map { stroke in
        let ox = r(0.05), oy = r(0.05), grow = 1 + r(0.1)
        let c = stroke[stroke.count / 2]
        var dense: [PadPoint] = [stroke[0]]
        for (a, b) in zip(stroke, stroke.dropFirst()) {
            let n = max(1, Int(hypot(b.x - a.x, b.y - a.y) * 40))
            for i in 1...n { let t = Double(i) / Double(n); dense.append(PadPoint(a.x + (b.x - a.x) * t, a.y + (b.y - a.y) * t)) }
        }
        let k = 3 // angoli tondi
        dense = dense.indices.map { i in
            let s = dense[max(0, i - k)...min(dense.count - 1, i + k)]
            return PadPoint(s.map(\.x).reduce(0, +) / Double(s.count), s.map(\.y).reduce(0, +) / Double(s.count))
        }
        return dense.map { p in
            let x = c.x + (p.x - c.x) * grow, y = c.y + (p.y - c.y) * grow
            let wx = x + ox + w[0] * sin(3 * y + ph[0]) + w[1] * sin(5 * x + ph[1]) + w[2] * y
            let wy = y + oy + w[3] * sin(3 * x + ph[2]) + w[4] * sin(5 * y + ph[3]) + w[5] * x
            let u = (wx - 0.4) * sx, v = (wy - 0.5) * sy
            return PadPoint(0.5 + (u * cos(tilt) - v * sin(tilt)) / PadPoint.aspect, 0.5 + u * sin(tilt) + v * cos(tilt))
        }
    }
}

final class LetterTests: XCTestCase {
    struct Tally { var sure = 0, doubt = 0, lost = 0, wrong = 0, total = 0, notes: [String: Int] = [:], truth: [Double] = [] }

    private func measure(_ amount: Double, repeats: Int, seed: UInt64) -> Tally {
        let r = LetterRecognizer()
        var rng = Seeded(s: seed), t = Tally()
        for (letter, ink) in LetterRecognizer.alphabet {
            for _ in 0..<repeats {
                let sample = handwritten(ink, &rng, amount: amount)
                let c = r.candidates(sample).map(\.letter)
                t.total += 1
                t.truth.append(r.ranked(sample).first { $0.letter == letter }!.score)
                if c == [letter] { t.sure += 1; continue }
                if c.contains(letter) { t.doubt += 1 } else if c.isEmpty { t.lost += 1 } else { t.wrong += 1 }
                t.notes[letter + ">" + (c.isEmpty ? "-" : c.sorted().joined()), default: 0] += 1
            }
        }
        t.truth.sort()
        return t
    }

    /// Nel dubbio meglio nessuna app che quella sbagliata: gli errori devono essere rarissimi.
    private func check(_ amount: Double, sure: Double, wrong: Double) {
        let t = measure(amount, repeats: 6, seed: UInt64(amount * 100))
        print("LETTERE x\(amount): sicure \(t.sure) dubbie \(t.doubt) perse \(t.lost) sbagliate \(t.wrong) su \(t.total)",
              t.notes.sorted { $0.value > $1.value }.prefix(8).map { "\($0.key):\($0.value)" })
        XCTAssertGreaterThanOrEqual(Double(t.sure) / Double(t.total), sure)
        XCTAssertLessThanOrEqual(Double(t.wrong) / Double(t.total), wrong)
    }
    func testNeatWriting() { check(1, sure: 0.95, wrong: 0) }
    func testMessyWriting() { check(1.5, sure: 0.9, wrong: 0.01) }
    func testScribblesAreNotLetters() {
        let r = LetterRecognizer()
        var rng = Seeded(s: 3)
        var scores: [Double] = []
        for _ in 0..<100 {
            let ink = [(0..<8).map { _ in PadPoint(.random(in: 0.3...0.7, using: &rng), .random(in: 0.2...0.8, using: &rng)) }]
            scores.append(r.ranked(ink).first?.score ?? 0)
        }
        scores.sort()
        XCTAssertLessThan(scores[90], r.minScore)
    }

    // MARK: - Scrittura

    private func write(_ inks: [(Ink, pause: Double)], tapsAfter: Int = 0) -> (LetterWriter, [LetterWriter.Output]) {
        let w = LetterWriter(recognizer: LetterRecognizer())
        var t = 1.0, out: [LetterWriter.Output] = []
        for (ink, pause) in inks {
            t += pause
            for stroke in ink {
                for (a, b) in zip(stroke, stroke.dropFirst()) {
                    for i in 0...10 {
                        let k = Double(i) / 10
                        let p = PadPoint(0.3 + 0.3 * (a.x + (b.x - a.x) * k), 0.25 + 0.5 * (a.y + (b.y - a.y) * k))
                        if let o = w.touches([Touch(id: 1, point: p)], at: t) { out.append(o) }
                        t += 0.005
                    }
                }
                if let o = w.touches([], at: t) { out.append(o) }
                t += 0.2
            }
        }
        for _ in 0..<tapsAfter {
            _ = w.touches([Touch(id: 2, point: PadPoint(0.5, 0.5))], at: t)
            if let o = w.touches([], at: t + 0.08) { out.append(o) }
            t += 0.3
        }
        return (w, out)
    }
    private func ink(_ l: String) -> Ink { LetterRecognizer.alphabet.first { $0.0 == l }!.1 }

    func testMultiStrokeLettersAndPause() {
        XCTAssertEqual(write([(ink("E"), 0)]).0.letters, [["E"]])
        XCTAssertEqual(write([(ink("S"), 0), (ink("P"), 0.8)]).0.letters, [["S"], ["P"]])
    }
    func testTapMovesToTheNextAppWithoutTouchingTheLetter() {
        let (w, out) = write([(ink("S"), 0)], tapsAfter: 2)
        XCTAssertEqual(out.filter { $0 == .next }.count, 2)
        XCTAssertEqual(w.letters, [["S"]])
    }
    func testUnreadableLetterIsRewritten() {
        let junk: Ink = [[PadPoint(0, 0), PadPoint(1, 0.8), PadPoint(0.1, 0.9), PadPoint(0.9, 0.1), PadPoint(0.2, 0.5), PadPoint(1, 0.5), PadPoint(0.5, 1), PadPoint(0.4, 0)]]
        let (bad, _) = write([(junk, 0)])
        XCTAssertEqual(bad.letters, [[]])
        XCTAssertEqual(write([(junk, 0), (ink("M"), 0.8)]).0.letters, [["M"]])
    }
    func testSecondFingerDropsTheStroke() {
        let w = LetterWriter(recognizer: LetterRecognizer())
        for i in 0..<20 { _ = w.touches([Touch(id: 1, point: PadPoint(0.3 + Double(i) * 0.01, 0.5))], at: Double(i) * 0.01) }
        _ = w.touches([Touch(id: 1, point: PadPoint(0.5, 0.5)), Touch(id: 2, point: PadPoint(0.7, 0.5))], at: 0.3)
        XCTAssertNil(w.touches([], at: 0.4))
        XCTAssertTrue(w.isEmpty)
    }

    // MARK: - Scelta dell'app

    private let apps = [
        AppEntry(name: "Safari", path: "/safari", uses: 200), AppEntry(name: "Spotify", path: "/spotify", uses: 90),
        AppEntry(name: "Microsoft Word", path: "/word", uses: 50), AppEntry(name: "WhatsApp", path: "/wa", uses: 80),
        AppEntry(name: "Utility Disco", path: "/disco"), AppEntry(name: "VLC", path: "/vlc"), AppEntry(name: "Èlite", path: "/elite"),
    ]
    func testMostUsedFirstAndSecondLetterNarrows() {
        XCTAssertEqual(AppSearch(letters: [["S"]], in: apps).apps.map(\.name), ["Safari", "Spotify"])
        XCTAssertEqual(AppSearch(letters: [["S"], ["P"]], in: apps).apps.map(\.name), ["Spotify"])
        XCTAssertEqual(AppSearch(letters: [["S"]], in: apps, learned: ["/spotify": 1]).apps.first?.name, "Spotify")
        XCTAssertEqual(AppSearch(letters: [["W"]], in: apps).apps.map(\.name), ["WhatsApp", "Microsoft Word"])
        XCTAssertEqual(AppSearch(letters: [["E"]], in: apps).apps.map(\.name), ["Èlite"])
        // L'iniziale vera viene prima di una parola interna, anche se quell'app si usa di più.
        let mixed = [AppEntry(name: "Screen Mirror", path: "/m", uses: 500), AppEntry(name: "Musica", path: "/mu", alias: "Music")]
        XCTAssertEqual(AppSearch(letters: [["M"]], in: mixed).apps.map(\.name), ["Musica", "Screen Mirror"])
        let notes = [AppEntry(name: "Promemoria", path: "/r", alias: "Reminders")]
        XCTAssertEqual(AppSearch(letters: [["R"]], in: notes).apps.map(\.name), ["Promemoria"])
    }
    func testDoubtOnlyWhenItLeadsToDifferentApps() {
        XCTAssertEqual(AppSearch(letters: [["U", "V"]], in: apps).doubt, ["U", "V"])
        XCTAssertEqual(AppSearch(letters: [["V", "Y"]], in: apps).doubt, [])       // nessuna app con Y
        XCTAssertEqual(AppSearch(letters: [["U", "V"], ["L"]], in: apps).doubt, []) // la seconda lettera decide
        XCTAssertEqual(AppSearch(letters: [["U", "V"], ["L"]], in: apps).apps.map(\.name), ["VLC"])
        XCTAssertEqual(AppSearch(letters: [[]], in: apps).apps, [])
    }
    func testAssignedLetterWins() {
        let mine = ["S": AppEntry(name: "Spotify", assigned: .openApp("/spotify")), "G": AppEntry(name: "GitHub", assigned: .openURL("https://github.com"))]
        // Vince anche su un'app molto più usata, e non compare due volte.
        XCTAssertEqual(AppSearch(letters: [["S"]], in: apps, learned: ["/safari": 50], assigned: mine).apps.map(\.name), ["Spotify", "Safari"])
        XCTAssertEqual(AppSearch(letters: [["G"]], in: apps, assigned: mine).apps.first?.action, .openURL("https://github.com"))
        // Con due lettere si cerca normalmente.
        XCTAssertEqual(AppSearch(letters: [["S"], ["A"]], in: apps, assigned: mine).apps.map(\.name), ["Safari"])
        // Una lettera assegnata non fa saltare la regola del dubbio.
        XCTAssertEqual(AppSearch(letters: [["C", "G"]], in: apps, assigned: mine).doubt, [])
        XCTAssertEqual(AppSearch(letters: [["S", "G"]], in: apps, assigned: mine).doubt, ["S", "G"])
    }
    func testLearnedLetter() {
        var s = Settings()
        let mine: Ink = [[PadPoint(0.3, 0.3), PadPoint(0.5, 0.8), PadPoint(0.7, 0.3), PadPoint(0.3, 0.55), PadPoint(0.7, 0.6)]]
        s.learn(letter: "A", ink: mine)
        XCTAssertEqual(LetterRecognizer(learned: s.letterSamples).candidates(mine).first?.letter, "A")
    }
}
