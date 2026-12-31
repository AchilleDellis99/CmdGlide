import AppKit
import CmdGlideCore
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    private let model = AppModel()
    private var statusItem: NSStatusItem!
    private var window: NSWindow?
    private let toggleItem = NSMenuItem(title: "Gesti attivi", action: #selector(toggle), keyEquivalent: "")

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        if let i = CommandLine.arguments.firstIndex(of: "--snapshot"), i + 1 < CommandLine.arguments.count {
            Snapshot.write(to: URL(fileURLWithPath: CommandLine.arguments[i + 1]), model: model)
            exit(0)
        }
        #endif
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "scribble.variable", accessibilityDescription: "CmdGlide")
        let menu = NSMenu()
        menu.delegate = self
        menu.addItem(toggleItem)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Impostazioni…", action: #selector(openSettings), keyEquivalent: ",")
        menu.addItem(.separator())
        menu.addItem(withTitle: "Esci da CmdGlide", action: #selector(NSApplication.terminate), keyEquivalent: "q")
        statusItem.menu = menu
        model.start()
        if !model.trusted { openSettings() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.monitor.stop()
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    func applicationShouldHandleReopen(_ app: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openSettings()
        return true
    }

    func menuWillOpen(_ menu: NSMenu) { toggleItem.state = model.settings.enabled ? .on : .off }

    @objc private func toggle() { model.settings.enabled.toggle() }

    @objc private func openSettings() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            w.title = "CmdGlide"
            w.styleMask = [.titled, .closable, .miniaturizable]
            w.isReleasedWhenClosed = false
            w.delegate = self
            w.center()
            window = w
        }
        model.settingsVisible = true
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        model.settingsVisible = false
        model.fingers = []
    }
}

#if DEBUG
/// `swift run CmdGlide --snapshot <cartella>`: immagini dell'interfaccia per controlli e README.
enum Snapshot {
    static func write(to dir: URL, model: AppModel) {
        model.lastStroke = LastStroke(points: [PadPoint(0.3, 0.8), PadPoint(0.68, 0.76), PadPoint(0.36, 0.25), PadPoint(0.75, 0.2)], shapeID: nil)
        let s: Ink = [(0...24).map { i in
            let t = Double(i) / 24
            return PadPoint(0.5 + 0.16 * cos(0.5 + t * 5.6) * (t < 0.5 ? 1 : -1), 0.85 - 0.7 * t)
        }]
        model.lastLetter = LastLetter(ink: s, letters: ["S"])
        let saved = UserDefaults.standard.data(forKey: "settings")
        defer { UserDefaults.standard.set(saved, forKey: "settings") }
        model.settings.letterActions = ["C": .openApp("/System/Applications/Calendar.app"), "G": .openURL("https://github.com")]
        let found = AppSearch(letters: [["S"]], in: AppCatalog.scan()).apps
        render(HUDView(content: .writing(ink: s, letters: "S", apps: Array(found.prefix(5)), selected: 0, note: nil)).background(Color(white: 0.2)).environment(\.colorScheme, .dark), dir, "hud-lettera")
        for (i, name) in ["trackpad", "forme", "dita", "lettere", "generali"].enumerated() {
            render(SettingsView(model: model, tab: i).background(Color(nsColor: .windowBackgroundColor)), dir, name)
        }
        render(HUDView(content: .level(symbol: "speaker.wave.3.fill", value: 0.6)), dir, "hud-volume")
        render(HUDView(content: .knob(symbol: "play.rectangle.fill", angle: 75, value: nil)), dir, "hud-manopola")
        render(HUDView(content: .knob(symbol: "speaker.wave.3.fill", angle: 0.6 * 270 - 135, value: 0.6)), dir, "hud-manopola-volume")
        render(HUDView(content: .drawing(Settings.defaultShapes[2].points)), dir, "hud-zeta")
    }
    private static func render(_ view: some View, _ dir: URL, _ name: String) {
        let host = NSHostingView(rootView: view)
        let w = NSWindow(contentRect: NSRect(origin: NSPoint(x: -5000, y: -5000), size: host.fittingSize),
                         styleMask: .borderless, backing: .buffered, defer: false)
        w.contentView = host
        w.orderFrontRegardless()
        RunLoop.main.run(until: Date() + 0.5)
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appendingPathComponent(name + ".png"))
    }
}
#endif

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
