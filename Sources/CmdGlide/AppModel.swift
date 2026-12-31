import AppKit
import CmdGlideCore
import ServiceManagement

struct LastStroke {
    let points: [PadPoint]
    let shapeID: String?
}

final class AppModel: ObservableObject {
    @Published var settings: Settings { didSet { if settings != oldValue { save(); apply() } } }
    @Published var fingers: [Touch] = []
    @Published var lastAction: String?
    @Published var lastStroke: LastStroke?
    @Published var trusted = AXIsProcessTrusted()
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    var settingsVisible = false

    let monitor = TrackpadMonitor()
    private let engine = GestureEngine()
    private let tap = EventTap()
    private let hud = HUD()
    private var recognizer = ShapeRecognizer(templates: [])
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
            self.handle(self.engine.command(down: down, at: ProcessInfo.processInfo.systemUptime))
        }
        tap.onInterrupt = { [weak self] in self.map { $0.handle($0.engine.interrupt()) } }
        tap.onClick = { [weak self] in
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
