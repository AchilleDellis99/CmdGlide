import AppKit
import CmdGlideCore
import ServiceManagement

struct LastLetter {
    let ink: Ink
    let letters: [String]
}

struct LastStroke {
    let points: [PadPoint]
    let shapeID: String?
}

final class AppModel: ObservableObject {
    @Published var settings: Settings { didSet { if settings != oldValue { save(); apply() } } }
    @Published var fingers: [Touch] = []
    @Published var lastAction: String?
    @Published var lastStroke: LastStroke?
    @Published var lastLetter: LastLetter?
    @Published var trusted = AXIsProcessTrusted()
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    var settingsVisible = false

    let monitor = TrackpadMonitor()
    private let engine = GestureEngine()
    private let tap = EventTap()
    private let hud = HUD()
    private var recognizer = ShapeRecognizer(templates: [])
    private let catalog = AppCatalog()
    private var letterRecognizer = LetterRecognizer()
    private var writer: LetterWriter?
    private var search = AppSearch(letters: [], in: [])
    private var selected = 0
    private var picked = false
    /// Dopo aver scritto, ⌘ può restare giù un attimo più di ⌥: non deve partire un gesto.
    private var waitForRelease = false
    /// Quante volte ogni app è stata aperta con le stesse lettere.
    private var choices = UserDefaults.standard.dictionary(forKey: "letterChoices") as? [String: [String: Int]] ?? [:]
    private var level: Double?
    private var initialLevel: Double?
    private var netSteps = 0
    private var knobAngle = 0.0
    private var knobPending = 0.0
    private var drawingShown = false
    private var permissionTimer: Timer?
    private static let key = "settings"

    init() {
        settings = UserDefaults.standard.data(forKey: Self.key)
            .flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
        apply()
    }

    func start() {
        tap.onCommand = { [weak self] down in
            guard let self, self.settings.enabled || !down else { return }
            if !down { self.waitForRelease = false }
            guard !self.waitForRelease else { return }
            self.handle(self.engine.command(down: down, at: ProcessInfo.processInfo.systemUptime))
        }
        tap.onInterrupt = { [weak self] in
            guard let self else { return }
            self.cancelWriting()
            self.handle(self.engine.interrupt())
        }
        tap.onWriting = { [weak self] down in
            guard let self else { return }
            if down { self.startWriting() } else { self.commitWriting() }
        }
        catalog.refresh()
        tap.onClick = { [weak self] in
            // Con "Tocca per fare clic" anche un tocco mentre si scrive genera un clic.
            if let w = self?.writer, !w.isEmpty { return true }
            guard let self, let spot = self.engine.clickSpot,
                  self.tapAction(spot.zone, spot.side) != .none else { return false }
            self.engine.pressClick()
            return true
        }
        tap.isMultiTouch = { [weak self] in self?.engine.isMultiTouch ?? false }
        tap.mayBecomeKnob = { [weak self] in
            guard let self, self.settings.knob != .none else { return false }
            return self.engine.mayBecomeKnob
        }
        tap.onRightClick = { [weak self] in
            // L'angolo del trackpad può essere impostato come clic destro: sul bordo vale come gli altri.
            if self?.tap.onClick?() == true { return true }
            guard let self, self.engine.pendingChord != nil, self.settings.chord2 != .none else { return false }
            self.engine.pressChord()
            return true
        }
        tap.onClickReleased = { [weak self] in self.map { $0.handle($0.engine.releaseClick()) } }
        TrackpadMonitor.onTouches = { [weak self] touches, time in
            guard let self else { return }
            if self.settingsVisible { self.fingers = touches }
            if self.writer != nil { self.write(touches, at: time) }
            self.handle(self.engine.touches(touches, at: time))
        }
        monitor.restart()
        monitor.watchForNewDevices()
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                self.handle(self.engine.command(down: false, at: 0))
                self.monitor.restart()
            }
        checkPermission()
        // Il permesso si può concedere (o togliere) in qualsiasi momento.
        permissionTimer = .scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            self?.checkPermission()
        }
    }

    func requestPermission() {
        // Aggiunge l'app all'elenco, ma l'avviso di sistema non sempre compare:
        // apriamo comunque la pagina giusta e mostriamo l'app, da trascinare se manca.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func setLaunchAtLogin(_ on: Bool) {
        do { on ? try SMAppService.mainApp.register() : try SMAppService.mainApp.unregister() }
        catch { NSLog("CmdGlide: avvio al login: %@", "\(error)") }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func checkPermission() {
        let now = AXIsProcessTrusted()
        if now != trusted { trusted = now }
        if now, !tap.isRunning { _ = tap.start() }
    }

    private func save() {
        UserDefaults.standard.set(try? JSONEncoder().encode(settings), forKey: Self.key)
    }

    private func apply() {
        engine.sideWidth = settings.sideWidth
        engine.edgeHeight = settings.edgeHeight
        recognizer = settings.recognizer
        letterRecognizer = LetterRecognizer(learned: settings.letterSamples)
    }

    // MARK: - Lettere

    private func startWriting() {
        guard settings.enabled, settings.lettersEnabled else { return }
        catalog.refresh()
        writer = LetterWriter(recognizer: letterRecognizer)
        search = AppSearch(letters: [], in: [])
        selected = 0
        picked = false
        waitForRelease = true
    }

    private func write(_ touches: [Touch], at time: Double) {
        guard let writer, let output = writer.touches(touches, at: time) else { return }
        tap.freezeCursor()
        switch output {
        case .writing: break
        case .letter: updateSearch(writer)
        case .next:
            guard !search.apps.isEmpty else { return }
            selected = picked || search.doubt.isEmpty ? (selected + 1) % min(search.apps.count, Self.shownApps) : 0
            picked = true // scelta esplicita: il dubbio è risolto
        }
        showWriting()
    }

    private func updateSearch(_ writer: LetterWriter) {
        let assigned = settings.letterActions.filter { $0.value != .none }
            .mapValues { AppEntry(name: $0.title.replacingOccurrences(of: ".app", with: ""), assigned: $0) }
        search = AppSearch(letters: writer.letters, in: catalog.apps,
                           learned: choices[Self.key(writer.letters)] ?? [:], assigned: assigned)
        selected = 0
        picked = false
        if let last = writer.letters.last { lastLetter = LastLetter(ink: writer.ink, letters: last) }
    }

    static let shownApps = 5
    private static func key(_ letters: [[String]]) -> String { letters.map { $0.first ?? "" }.joined() }

    private func showWriting() {
        guard let writer else { return }
        let note: String? = if writer.letters.contains([]) { "Non la riconosco: riscrivila" }
            else if !search.doubt.isEmpty, !picked { "Forse " + search.doubt.joined(separator: " o ") + ": tocca per scegliere" }
            else if !writer.letters.isEmpty, search.apps.isEmpty { "Nessuna app" }
            else { nil }
        hud.show(.writing(ink: writer.ink, letters: writer.letters.map { $0.first ?? "?" }.joined(),
                          apps: Array(search.apps.prefix(Self.shownApps)),
                          selected: search.doubt.isEmpty || picked ? selected : nil, note: note))
    }

    private func commitWriting() {
        guard let writer else { return }
        self.writer = nil
        // Tasti rilasciati prima del dito: il tratto in corso vale lo stesso.
        if writer.touches([], at: ProcessInfo.processInfo.systemUptime) == .letter { updateSearch(writer) }
        tap.releaseCursor()
        guard !writer.isEmpty else { return }
        guard !writer.letters.isEmpty, !writer.letters.contains([]) else {
            hud.show(.message(symbol: "questionmark", text: "Lettera non riconosciuta"))
            return hud.hide()
        }
        guard search.doubt.isEmpty || picked else {
            hud.show(.message(symbol: "questionmark", text: "\(search.doubt.joined(separator: " o "))? Nel dubbio non apro niente"))
            return hud.hide(after: 1.4)
        }
        guard search.apps.indices.contains(selected) else {
            hud.show(.message(symbol: "app.dashed", text: "Nessuna app con \(Self.key(writer.letters))"))
            return hud.hide()
        }
        let app = search.apps[selected]
        if settingsVisible, NSApp.isActive {
            lastAction = "\(app.name) (prova)"
            hud.show(.message(symbol: "checkmark", text: "\(app.name): solo prova, chiudi le impostazioni"))
            return hud.hide(after: 1.4)
        }
        if !app.path.isEmpty {
            choices[Self.key(writer.letters), default: [:]][app.path, default: 0] += 1
            UserDefaults.standard.set(choices, forKey: "letterChoices")
        }
        perform(app.action)
        hud.hide()
    }

    private func cancelWriting() {
        guard writer != nil else { return }
        writer = nil
        tap.releaseCursor()
        hud.dismiss()
    }

    func teach(_ last: LastLetter, as letter: String) {
        settings.learn(letter: letter, ink: last.ink)
        lastLetter = nil
    }

    // MARK: - Dai gesti alle azioni

    private func handle(_ outputs: [GestureEngine.Output]) {
        for output in outputs {
            switch output {
            case .engaged(let zone):
                if zone == .left || zone == .right {
                    guard target(zone) != .none else { continue }
                    level = target(zone) == .volume ? Volume.level : Brightness.level
                    if level == nil {
                        hud.show(.message(symbol: "exclamationmark.triangle", text: "Non regolabile su questo dispositivo"))
                    }
                }
                initialLevel = level
                netSteps = 0
                tap.freezeCursor()
            case .adjust(let zone, let delta): adjust(zone, delta)
            case .step(let d):
                netSteps += d == .right ? 1 : -1
                perform(d == .right ? settings.topRight : settings.topLeft)
            case .abandoned(let zone): undo(zone)
            case .swipe(let d): perform(d == .right ? settings.bottomRight : settings.bottomLeft)
            case .tap(let zone, let side):
                let action = tapAction(zone, side)
                guard action != .none else { continue }
                tap.swallowTapClick()
                perform(action)
            case .chord(let fingers):
                let action = [2: settings.chord2, 3: settings.chord3, 4: settings.chord4][fingers] ?? .none
                guard action != .none else { continue }
                tap.swallowTapClick()
                perform(action)
            case .knobBegan:
                guard settings.knob != .none else { continue }
                knobAngle = 0
                knobPending = 0
                level = settings.knob == .volume ? Volume.level : settings.knob == .brightness ? Brightness.level : nil
                tap.knobActive = true
                tap.freezeCursor()
            case .knob(let degrees): turnKnob(degrees)
            case .drawing(let points):
                drawingShown = true
                hud.show(.drawing(points))
            case .stroke(let points):
                drawingShown = false
                let match = recognizer.recognize(points)
                lastStroke = LastStroke(points: points, shapeID: match?.id)
                if let shape = settings.shapes.first(where: { $0.id == match?.id }) {
                    // Con le impostazioni davanti si prova soltanto: la Z non deve bloccare lo schermo.
                    if settingsVisible, NSApp.isActive {
                        lastAction = "\(shape.name) (prova)"
                        hud.show(.message(symbol: "checkmark", text: "\(shape.name): solo prova, chiudi le impostazioni"))
                    } else {
                        perform(shape.action)
                    }
                } else {
                    hud.show(.message(symbol: "questionmark", text: "Forma non riconosciuta"))
                }
            case .ended:
                if tap.knobActive { tap.knobActive = false }
                tap.releaseCursor()
                if drawingShown { drawingShown = false; hud.dismiss() } else { hud.hide() }
            }
        }
    }

    private func tapAction(_ zone: Zone, _ side: Direction?) -> Action {
        switch side {
        case .left: zone == .top ? settings.topLeft : settings.bottomLeft
        case .right: zone == .top ? settings.topRight : settings.bottomRight
        case nil: zone == .top ? settings.topTap : settings.bottomTap
        }
    }

    func teach(_ stroke: LastStroke, as id: String) {
        guard let i = settings.shapes.firstIndex(where: { $0.id == id }) else { return }
        settings.shapes[i].learn(stroke.points)
        lastStroke = nil
    }

    /// Una forma iniziata sul bordo ha già mosso volume, luminosità o video: si torna indietro.
    private func undo(_ zone: Zone) {
        switch zone {
        case .left, .right:
            guard let initialLevel else { return }
            if target(zone) == .volume { Volume.level = initialLevel }
            if target(zone) == .brightness { Brightness.level = initialLevel }
        case .top where settings.topLeft == .seekBackward && settings.topRight == .seekForward:
            for _ in 0..<abs(netSteps) { ActionRunner.run(netSteps > 0 ? .seekBackward : .seekForward) }
        default: break
        }
    }

    private func target(_ zone: Zone) -> SliderTarget { zone == .left ? settings.left : settings.right }

    private func adjust(_ zone: Zone, _ delta: Double) {
        guard let (symbol, value) = setLevel(target(zone), by: delta) else { return }
        hud.show(.level(symbol: symbol, value: value))
    }

    private func setLevel(_ target: SliderTarget, by delta: Double) -> (symbol: String, value: Double)? {
        guard target != .none, let current = level else { return nil }
        let new = min(1, max(0, current + delta * settings.sensitivity))
        level = new
        if target == .brightness {
            Brightness.level = new
            return ("sun.max.fill", new)
        }
        Volume.level = new
        if delta > 0, Volume.muted { Volume.muted = false }
        return (new == 0 ? "speaker.slash.fill" : "speaker.wave.3.fill", new)
    }

    private func turnKnob(_ degrees: Double) {
        let target = settings.knob
        knobAngle += degrees
        switch target {
        case .none: return
        case .volume, .brightness:
            // Tre quarti di giro coprono tutta la corsa, come su uno stereo.
            guard let (symbol, value) = setLevel(target == .volume ? .volume : .brightness, by: degrees / 270) else {
                hud.show(.message(symbol: "exclamationmark.triangle", text: "Non regolabile su questo dispositivo"))
                return
            }
            hud.show(.knob(symbol: symbol, angle: value * 270 - 135, value: value))
        case .seek, .zoom:
            knobPending += degrees
            let notch = target == .seek ? 15.0 : 30.0
            while abs(knobPending) >= notch {
                let forward = knobPending > 0
                knobPending -= forward ? notch : -notch
                if target == .seek { ActionRunner.run(forward ? .seekForward : .seekBackward) }
                else { ActionRunner.run(.keystroke(forward ? "cmd+plus" : "cmd+minus")) }
            }
            lastAction = target.title
            hud.show(.knob(symbol: target.symbol, angle: knobAngle, value: nil))
        }
    }

    private func perform(_ action: Action) {
        lastAction = action.title
        switch action {
        case .none: return
        case .screenshotArea, .screenshotFull, .screenshotToolbar, .screenshotAreaToClipboard, .lockScreen:
            hud.dismiss()
        default: hud.show(.message(symbol: action.symbol, text: action.title))
        }
        ActionRunner.run(action)
        if action == .toggleMute {
            let muted = Volume.muted
            hud.show(.message(symbol: muted ? "speaker.slash.fill" : "speaker.wave.2.fill", text: muted ? "Muto" : "Audio attivo"))
        }
    }
}
