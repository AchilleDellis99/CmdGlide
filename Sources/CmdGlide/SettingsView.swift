import AppKit
import CmdGlideCore
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State var tab = 0

    var body: some View {
        VStack(spacing: 0) {
            if !model.trusted { PermissionBanner(model: model) }
            TabView(selection: $tab) {
                PadTab(model: model).tabItem { Label("Trackpad", systemImage: "rectangle.and.hand.point.up.left") }.tag(0)
                ShapesTab(model: model).tabItem { Label("Forme", systemImage: "scribble.variable") }.tag(1)
                FingersTab(model: model).tabItem { Label("Più dita", systemImage: "hand.raised.fingers.spread") }.tag(2)
                LettersTab(model: model).tabItem { Label("Lettere", systemImage: "character.cursor.ibeam") }.tag(3)
                GeneralTab(model: model).tabItem { Label("Generali", systemImage: "gearshape") }.tag(4)
            }
            .padding(16)
        }
        .frame(width: 760, height: 600)
        .tint(.glide)
    }
}

private struct PermissionBanner: View {
    let model: AppModel
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text("Per funzionare, CmdGlide ha bisogno del permesso Accessibilità.")
                Text("Attivala nell’elenco. Se non c’è, trascinala lì dal Finder.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Concedi…") { model.requestPermission() }.buttonStyle(.borderedProminent)
        }
        .padding(12)
        .background(.orange.opacity(0.12))
    }
}

// MARK: - Trackpad

private struct PadTab: View {
    @ObservedObject var model: AppModel
    private let pad = CGSize(width: 680, height: 425)

    var body: some View {
        let s = model.settings
        let side = pad.width * s.sideWidth, edge = pad.height * s.edgeHeight
        VStack(spacing: 14) {
            Text(model.lastAction.map { "Ultima azione: \($0)" }
                 ?? "Con ⌘ premuto, scorri o fai clic nelle zone. Il punto mostra dove stai toccando.")
                .foregroundStyle(.secondary)
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.background.secondary)
                VStack(spacing: 0) {
                    band("Alto", [("Sinistra", $model.settings.topLeft, "arrow.left"),
                                  ("Centro", $model.settings.topTap, "hand.tap"),
                                  ("Destra", $model.settings.topRight, "arrow.right")]).frame(height: edge)
                    Spacer(minLength: 0)
                    band("Basso", [("Sinistra", $model.settings.bottomLeft, "arrow.left"),
                                   ("Centro", $model.settings.bottomTap, "hand.tap"),
                                   ("Destra", $model.settings.bottomRight, "arrow.right")]).frame(height: edge)
                }
                .padding(.horizontal, side)
                HStack(spacing: 0) {
                    slider($model.settings.left).frame(width: side)
                    VStack(spacing: 8) {
                        Image(systemName: "scribble.variable").font(.system(size: 34))
                        Text("Disegna una forma")
                    }
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity)
                    slider($model.settings.right).frame(width: side)
                }
                ForEach(model.fingers, id: \.id) { f in
                    Circle().fill(Color.glide.opacity(0.75)).frame(width: 26, height: 26)
                        .position(x: f.point.x * pad.width, y: (1 - f.point.y) * pad.height)
                }
                .allowsHitTesting(false)
            }
            .frame(width: pad.width, height: pad.height)
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(.separator))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func band(_ name: String, _ items: [(String, Binding<Action>, String)]) -> some View {
        HStack(spacing: 10) {
            ForEach(items, id: \.0) { label, action, symbol in
                VStack(spacing: 4) {
                    Label(label, systemImage: symbol).font(.caption).foregroundStyle(.secondary)
                    ActionPicker(action: action).controlSize(.small)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.glide.opacity(0.10))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }

    private func slider(_ target: Binding<SliderTarget>) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "chevron.up")
            Image(systemName: target.wrappedValue.symbol).font(.title)
            Menu(target.wrappedValue.title) {
                ForEach(SliderTarget.allCases, id: \.self) { t in Button(t.title) { target.wrappedValue = t } }
            }
            .menuStyle(.borderlessButton).fixedSize()
            Image(systemName: "chevron.down")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.glide.opacity(0.18))
    }
}

private extension SliderTarget {
    var title: String {
        switch self { case .none: "Niente"; case .volume: "Volume"; case .brightness: "Luminosità" }
    }
    var symbol: String {
        switch self { case .none: "circle.dashed"; case .volume: "speaker.wave.2.fill"; case .brightness: "sun.max.fill" }
    }
}

// MARK: - Scelta azione

struct ActionPicker: View {
    @Binding var action: Action

    var body: some View {
        Menu {
            Button("Nessuna azione") { action = .none }
            ForEach(Action.simple, id: \.0) { group, actions in
                Section(group) {
                    ForEach(actions, id: \.self) { a in
                        Button { action = a } label: { Label(a.title, systemImage: a.symbol) }
                    }
                }
            }
            Section("Personalizzate") {
                Button("Apri app…", action: chooseApp)
                Button("Apri link…") {
                    ask("Link da aprire", "https://…") { t in
                        guard let u = URL(string: t), u.scheme != nil else { return nil }
                        return .openURL(t)
                    }
                }
                Button("Esegui comando rapido…") { ask("Nome del comando rapido", "Come appare in Comandi Rapidi") { .runShortcut($0) } }
                Button("Premi tasti…") { ask("Combinazione di tasti", "cmd+shift+t") { KeyCombo($0) == nil ? nil : .keystroke($0) } }
            }
        } label: { Label(action.title, systemImage: action.symbol) }
        .labelStyle(.titleAndIcon)
    }

    private func chooseApp() {
        if let app = Self.pickApp() { action = app }
    }

    static func pickApp() -> Action? {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.applicationBundle]
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        return p.runModal() == .OK ? p.url.map { .openApp($0.path) } : nil
    }

    private func ask(_ title: String, _ hint: String, _ make: (String) -> Action?) {
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.placeholderString = hint
        let alert = NSAlert()
        alert.messageText = title
        alert.accessoryView = field
        alert.addButton(withTitle: "Salva")
        alert.addButton(withTitle: "Annulla")
        alert.window.initialFirstResponder = field
        while alert.runModal() == .alertFirstButtonReturn {
            let text = field.stringValue.trimmingCharacters(in: .whitespaces)
            if !text.isEmpty, let a = make(text) { action = a; return }
            alert.informativeText = "Valore non valido. Esempio: \(hint)"
        }
    }
}

// MARK: - Forme

private struct ShapesTab: View {
    @ObservedObject var model: AppModel
    @State private var adding = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Con ⌘ premuto, disegna in un tratto solo. Con questa finestra davanti è una prova: l’azione non parte.")
                    .foregroundStyle(.secondary)
                Spacer()
                Button { adding = true } label: { Label("Nuova forma", systemImage: "plus") }
            }
            if let stroke = model.lastStroke { lastStroke(stroke) }
            List {
                ForEach($model.settings.shapes) { $shape in
                    HStack(spacing: 16) {
                        StrokeShape(points: shape.points)
                            .stroke(Color.glide, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                            .frame(width: 80, height: 50)
                        VStack(alignment: .leading, spacing: 2) {
                            TextField("Nome", text: $shape.name).textFieldStyle(.plain).font(.headline)
                            if let n = shape.samples?.count, n > 0 {
                                HStack(spacing: 6) {
                                    Text(n == 1 ? "1 esempio tuo" : "\(n) esempi tuoi").foregroundStyle(.secondary)
                                    Button("Dimentica") { shape.samples = nil }.buttonStyle(.link)
                                }
                                .font(.caption)
                            }
                        }
                        Spacer()
                        ActionPicker(action: $shape.action).frame(width: 220)
                        Button(role: .destructive) {
                            let id = shape.id
                            model.settings.shapes.removeAll { $0.id == id }
                        } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).accessibilityLabel("Elimina \(shape.name)")
                    }
                    .padding(.vertical, 6)
                }
            }
            .overlay { if model.settings.shapes.isEmpty { Text("Nessuna forma. Creane una con “Nuova forma”.").foregroundStyle(.secondary) } }
        }
        .padding(8)
        .sheet(isPresented: $adding) { NewShapeSheet(model: model) }
    }

    private func lastStroke(_ stroke: LastStroke) -> some View {
        let name = model.settings.shapes.first { $0.id == stroke.shapeID }?.name
        return HStack(spacing: 16) {
            StrokeShape(points: stroke.points)
                .stroke(Color.glide, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                .frame(width: 80, height: 50)
            VStack(alignment: .leading, spacing: 2) {
                Text(name.map { "Riconosciuto: \($0)" } ?? "Non riconosciuto").font(.headline)
                Text("Se ha sbagliato, scegli la forma giusta: impara il tuo modo di disegnarla.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Menu("Era…") {
                ForEach(model.settings.shapes) { s in Button(s.name) { model.teach(stroke, as: s.id) } }
            }
            .fixedSize()
        }
        .padding(12)
        .background(Color.glide.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
    }
}

private struct NewShapeSheet: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var points: [PadPoint] = []
    @State private var name = ""
    @State private var action = Action.none
    private let size = CGSize(width: 440, height: 275)

    private var tooShort: Bool { ShapeRecognizer.Template(id: "", points: points) == nil }
    private var conflict: String? {
        return model.settings.recognizer.recognize(points).flatMap { m in model.settings.shapes.first { $0.id == m.id }?.name }
    }

    var body: some View {
        VStack(spacing: 16) {
            Text("Disegna la forma tenendo premuto il mouse o il trackpad").font(.headline)
            ZStack {
                RoundedRectangle(cornerRadius: 16).fill(.background.secondary)
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.separator))
                StrokeShape(points: points)
                    .stroke(Color.glide, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
            }
            .frame(width: size.width, height: size.height)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                if v.translation == .zero { points = [] }
                points.append(PadPoint(min(1, max(0, v.location.x / size.width)),
                                       min(1, max(0, 1 - v.location.y / size.height))))
            })
            if let conflict {
                Label("Somiglia molto a “\(conflict)”: potrebbero confondersi.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
            }
            HStack {
                TextField("Nome", text: $name)
                ActionPicker(action: $action).frame(width: 200)
            }
            HStack {
                Spacer()
                Button("Annulla", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Aggiungi") {
                    model.settings.shapes.append(ShapeGesture(name: name.isEmpty ? "Forma" : name, points: points, action: action))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction).disabled(tooShort)
            }
        }
        .padding(20).frame(width: 480)
    }
}

// MARK: - Lettere

private struct LettersTab: View {
    @ObservedObject var model: AppModel
    private static let alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZ".map(String.init)
    var body: some View {
        Form {
            Section {
                Toggle("Apri le app scrivendo l’iniziale", isOn: $model.settings.lettersEnabled)
            } footer: {
                Text("Tieni premuti ⌘⌥ e scrivi una lettera maiuscola, anche in più tratti. Rilascia per aprire l’app evidenziata.")
                    .foregroundStyle(.secondary)
            }
            Section {
                ForEach(model.settings.letterActions.keys.sorted(), id: \.self) { letter in
                    HStack {
                        Text(letter).font(.system(size: 20, weight: .semibold, design: .rounded)).foregroundStyle(Color.glide).frame(width: 30)
                        if case .openApp(let path) = model.settings.letterActions[letter] {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: path)).resizable().frame(width: 22, height: 22)
                        }
                        Spacer()
                        ActionPicker(action: Binding(get: { model.settings.letterActions[letter] ?? .none },
                                                     set: { model.settings.letterActions[letter] = $0 }))
                            .frame(width: 240).accessibilityLabel("Azione della lettera \(letter)")
                        Button { model.settings.letterActions[letter] = nil } label: { Image(systemName: "trash") }
                            .buttonStyle(.borderless).accessibilityLabel("Togli la lettera \(letter)")
                    }
                }
                Menu("Associa una lettera…") {
                    ForEach(Self.alphabet.filter { model.settings.letterActions[$0] == nil }, id: \.self) { l in
                        Button(l) { if let app = ActionPicker.pickApp() { model.settings.letterActions[l] = app } }
                    }
                }
                .fixedSize()
            } header: { Text("Le tue lettere") } footer: {
                Text("Scegli la lettera, poi l’app. Dal menu a destra puoi cambiarla con un link, un comando rapido o un’azione.")
                    .foregroundStyle(.secondary)
            }
            Section("Impara la tua scrittura") {
                if let last = model.lastLetter {
                    HStack(spacing: 16) {
                        InkView(ink: last.ink, width: 3).frame(width: 80, height: 50)
                        Text(last.letters.isEmpty ? "Non riconosciuta" : "Letta come " + last.letters.joined(separator: " o ")).font(.headline)
                        Spacer()
                        Menu("Era…") {
                            ForEach(Self.alphabet, id: \.self) { l in
                                Button(l) { model.teach(last, as: l) }
                            }
                        }
                        .fixedSize()
                    }
                } else {
                    Text("Scrivi una lettera: comparirà qui. Con questa finestra davanti è solo una prova.").foregroundStyle(.secondary)
                }
                let taught = model.settings.letterSamples
                if !taught.isEmpty {
                    HStack {
                        Text("Insegnate: " + taught.keys.sorted().joined(separator: ", "))
                        Spacer()
                        Button("Dimentica tutte") { model.settings.letterSamples = [:] }
                    }
                }
            }
            Section("Mentre tieni premuti ⌘⌥") {
                hint("hand.tap", "Tocca", "passa all’app successiva")
                hint("textformat.abc", "Aspetta un attimo e scrivi un’altra lettera", "restringe la scelta: S, poi P")
                hint("questionmark.circle", "Se la lettera è dubbia", "non si apre niente finché non scegli")
            }
        }
        .formStyle(.grouped)
    }

    private func hint(_ symbol: String, _ what: String, _ effect: String) -> some View {
        LabeledContent { Text(effect) } label: { Label(what, systemImage: symbol) }
    }
}

// MARK: - Più dita

private struct FingersTab: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Form {
            Section {
                chord(2, $model.settings.chord2)
                chord(3, $model.settings.chord3)
                chord(4, $model.settings.chord4)
            } header: { Text("Accordi") } footer: {
                Text("Con ⌘ premuto, tocca con le dita affiancate e sollevale subito. Il pollice in basso non conta.").foregroundStyle(.secondary)
            }
            Section {
                HStack(spacing: 24) {
                    KnobView(symbol: model.settings.knob.symbol, angle: 40, value: nil)
                    Picker("Ruotando regoli", selection: $model.settings.knob) {
                        ForEach(KnobTarget.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                }
            } header: { Text("Manopola") } footer: {
                Text("Con ⌘ premuto, appoggia due dita e ruotale come su una manopola vera.").foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func chord(_ fingers: Int, _ action: Binding<Action>) -> some View {
        HStack {
            HStack(spacing: 5) {
                ForEach(0..<fingers, id: \.self) { _ in Circle().fill(Color.glide).frame(width: 12, height: 12) }
            }
            .frame(width: 80, alignment: .leading)
            .accessibilityHidden(true)
            Text("\(fingers) dita")
            Spacer()
            ActionPicker(action: action).frame(width: 220).accessibilityLabel("Azione con \(fingers) dita")
        }
    }
}

// MARK: - Generali

private struct GeneralTab: View {
    @ObservedObject var model: AppModel
    var body: some View {
        Form {
            Section {
                Toggle("Gesti attivi", isOn: $model.settings.enabled)
                Toggle("Apri al login", isOn: Binding(get: { model.launchAtLogin }, set: model.setLaunchAtLogin))
            }
            Section("Sensibilità") {
                Slider(value: $model.settings.sensitivity, in: 0.4...2.5) { Text("Volume e luminosità") }
                Slider(value: $model.settings.sideWidth, in: 0.08...0.25) { Text("Larghezza dei lati") }
                Slider(value: $model.settings.edgeHeight, in: 0.10...0.28) { Text("Altezza dei bordi") }
            }
            Section {
                Button("Ripristina impostazioni iniziali", role: .destructive) {
                    let a = NSAlert()
                    a.messageText = "Ripristinare le impostazioni iniziali?"
                    a.informativeText = "Le forme che hai creato verranno eliminate."
                    a.addButton(withTitle: "Ripristina")
                    a.addButton(withTitle: "Annulla")
                    if a.runModal() == .alertFirstButtonReturn { model.settings = Settings() }
                }
            }
        }
        .formStyle(.grouped)
    }
}
