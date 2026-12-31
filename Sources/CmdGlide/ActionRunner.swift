import AppKit
import CmdGlideCore

extension Action {
    static let simple: [(String, [Action])] = [
        ("Video e musica", [.playPause, .seekBackward, .seekForward, .previousTrack, .nextTrack, .toggleMute]),
        ("Schermate", [.screenshotArea, .screenshotAreaToClipboard, .screenshotFull, .screenshotToolbar]),
        ("Sistema", [.missionControl, .showDesktop, .lockScreen]),
    ]

    var title: String {
        switch self {
        case .none: "Nessuna azione"
        case .playPause: "Play / Pausa"
        case .nextTrack: "Brano successivo"
        case .previousTrack: "Brano precedente"
        case .seekForward: "Avanti"
        case .seekBackward: "Indietro"
        case .toggleMute: "Muto"
        case .screenshotArea: "Cattura area"
        case .screenshotFull: "Schermo intero"
        case .screenshotToolbar: "Strumenti di cattura"
        case .screenshotAreaToClipboard: "Copia area"
        case .lockScreen: "Blocca schermo"
        case .missionControl: "Mission Control"
        case .showDesktop: "Mostra scrivania"
        case .openApp(let path): FileManager.default.displayName(atPath: path)
        case .openURL(let url): URL(string: url)?.host() ?? url
        case .runShortcut(let name): name
        case .keystroke(let keys): keys
        }
    }

    var symbol: String {
        switch self {
        case .none: "circle.dashed"
        case .playPause: "playpause.fill"
        case .nextTrack: "forward.end.fill"
        case .previousTrack: "backward.end.fill"
        case .seekForward: "goforward"
        case .seekBackward: "gobackward"
        case .toggleMute: "speaker.slash.fill"
        case .screenshotArea: "rectangle.dashed"
        case .screenshotFull: "macwindow"
        case .screenshotToolbar: "camera.viewfinder"
        case .screenshotAreaToClipboard: "doc.on.clipboard"
        case .lockScreen: "lock.fill"
        case .missionControl: "rectangle.3.group"
        case .showDesktop: "menubar.dock.rectangle"
        case .openApp: "app.fill"
        case .openURL: "link"
        case .runShortcut: "square.stack.3d.up.fill"
        case .keystroke: "keyboard"
        }
    }
}

extension KnobTarget {
    var title: String {
        switch self {
        case .none: "Nessuna azione"
        case .seek: "Avanti e indietro nel video"
        case .zoom: "Zoom"
        case .volume: "Volume"
        case .brightness: "Luminosità"
        }
    }
    var symbol: String {
        switch self {
        case .none: "circle.dashed"
        case .seek: "play.rectangle.fill"
        case .zoom: "plus.magnifyingglass"
        case .volume: "speaker.wave.3.fill"
        case .brightness: "sun.max.fill"
        }
    }
}

enum ActionRunner {
    static func run(_ action: Action) {
        switch action {
        case .none: break
        case .playPause: mediaKey(16)
        case .nextTrack: mediaKey(17)
        case .previousTrack: mediaKey(18)
        // Le frecce valgono in YouTube, Netflix, VLC, IINA... nell'app in primo piano.
        case .seekForward: key("right")
        case .seekBackward: key("left")
        case .toggleMute: Volume.muted.toggle()
        // Le scorciatoie di sistema rispettano la cartella scelta dall'utente
        // e non richiedono il permesso di registrazione schermo.
        case .screenshotArea: key("cmd+shift+4")
        case .screenshotFull: key("cmd+shift+3")
        case .screenshotToolbar: key("cmd+shift+5")
        case .screenshotAreaToClipboard: key("cmd+ctrl+shift+4")
        case .lockScreen: lockScreen()
        case .missionControl: missionControl([])
        case .showDesktop: missionControl(["1"])
        case .openApp(let path):
            NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: .init())
        case .openURL(let text):
            if let url = URL(string: text), url.scheme != nil { NSWorkspace.shared.open(url) }
        case .runShortcut(let name): launch("/usr/bin/shortcuts", ["run", name])
        case .keystroke(let combo): key(combo)
        }
    }

    /// Blocco immediato, qualunque app sia in primo piano. La scorciatoia ⌃⌘Q invece passa
    /// dal menu dell'app attiva, che può ignorarla: resta come riserva.
    private static func lockScreen() {
        typealias Lock = @convention(c) () -> Int32
        let login = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_NOW)
        if let symbol = dlsym(login, "SACLockScreenImmediate"), unsafeBitCast(symbol, to: Lock.self)() == 0 { return }
        key("cmd+ctrl+q")
    }

    /// Va aperta da LaunchServices: macOS uccide le app di sistema avviate come processi figli.
    private static func missionControl(_ arguments: [String]) {
        let config = NSWorkspace.OpenConfiguration()
        config.arguments = arguments
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(
            at: URL(fileURLWithPath: "/System/Applications/Mission Control.app"), configuration: config) { _, error in
                if let error { NSLog("CmdGlide: Mission Control: %@", "\(error)") }
            }
    }

    private static func launch(_ path: String, _ arguments: [String]) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = arguments
        do { try p.run() } catch { NSLog("CmdGlide: impossibile avviare %@: %@", path, "\(error)") }
    }

    private static func key(_ text: String) {
        guard let combo = KeyCombo(text) else { return }
        let source = CGEventSource(stateID: .privateState)
        source?.userData = EventTap.signature
        var flags: CGEventFlags = []
        for m in combo.modifiers {
            switch m {
            case .command: flags.insert(.maskCommand)
            case .shift: flags.insert(.maskShift)
            case .option: flags.insert(.maskAlternate)
            case .control: flags.insert(.maskControl)
            }
        }
        for down in [true, false] {
            let e = CGEvent(keyboardEventSource: source, virtualKey: combo.keyCode, keyDown: down)
            // Le frecce vere portano anche questi flag, e alcune app li controllano.
            if (123...126).contains(combo.keyCode) { e?.flags = flags.union([.maskNumericPad, .maskSecondaryFn]) }
            else { e?.flags = flags } // esplicito: ⌘ è ancora premuto fisicamente
            e?.post(tap: .cghidEventTap)
        }
    }

    private static func mediaKey(_ code: Int) {
        for state in [0xA, 0xB] {
            NSEvent.otherEvent(with: .systemDefined, location: .zero,
                               modifierFlags: NSEvent.ModifierFlags(rawValue: UInt(state << 8)),
                               timestamp: 0, windowNumber: 0, context: nil, subtype: 8,
                               data1: (code << 16) | (state << 8), data2: -1)?
                .cgEvent?.post(tap: .cghidEventTap)
        }
    }
}
