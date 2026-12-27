import AppKit
import CmdGlideCore
import ServiceManagement

final class AppModel: ObservableObject {
    @Published var settings: Settings { didSet { if settings != oldValue { save(); apply() } } }
    @Published var fingers: [Touch] = []
    @Published var lastAction: String?
    @Published var trusted = AXIsProcessTrusted()
    @Published var launchAtLogin = SMAppService.mainApp.status == .enabled
    var settingsVisible = false

    let monitor = TrackpadMonitor()
    private let engine = GestureEngine()
    private let tap = EventTap()
    private let hud = HUD()
    private var recognizer = ShapeRecognizer(templates: [])
    private var level: Double?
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
        recognizer.templates = settings.shapes.compactMap { .init(id: $0.id, points: $0.points) }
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
                tap.freezeCursor()
            case .adjust(let zone, let delta): adjust(zone, delta)
            case .step(let d): perform(d == .right ? settings.topRight : settings.topLeft)
            case .swipe(let d): perform(d == .right ? settings.bottomRight : settings.bottomLeft)
            case .tap(let zone, let side):
                let action = tapAction(zone, side)
                guard action != .none else { continue }
                tap.swallowTapClick()
                perform(action)
            case .drawing(let points):
                drawingShown = true
                hud.show(.drawing(points))
            case .stroke(let points):
                drawingShown = false
                if let match = recognizer.recognize(points),
                   let shape = settings.shapes.first(where: { $0.id == match.id }) {
                    perform(shape.action)
                } else {
                    hud.show(.message(symbol: "questionmark", text: "Forma non riconosciuta"))
                }
            case .ended:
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

    private func target(_ zone: Zone) -> SliderTarget { zone == .left ? settings.left : settings.right }

    private func adjust(_ zone: Zone, _ delta: Double) {
        guard let current = level else { return }
        let new = min(1, max(0, current + delta * settings.sensitivity))
        level = new
        switch target(zone) {
        case .none: return
        case .volume:
            Volume.level = new
            if delta > 0, Volume.muted { Volume.muted = false }
            hud.show(.level(symbol: new == 0 ? "speaker.slash.fill" : "speaker.wave.3.fill", value: new))
        case .brightness:
            Brightness.level = new
            hud.show(.level(symbol: "sun.max.fill", value: new))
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
    }
}
