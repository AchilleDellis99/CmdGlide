import AppKit
import CmdGlideCore
import SwiftUI

enum HUDContent: Equatable {
    case level(symbol: String, value: Double)
    case message(symbol: String, text: String)
    case drawing([PadPoint])
    /// `value` da 0 a 1 disegna l'arco pieno; nil per una manopola che gira senza fine.
    case knob(symbol: String, angle: Double, value: Double?)
}

extension Color {
    static let glide = Color(red: 0.36, green: 0.36, blue: 0.98)
}

struct StrokeShape: SwiftUI.Shape {
    var points: [PadPoint]
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.addLines(points.map { CGPoint(x: r.minX + $0.x * r.width, y: r.maxY - $0.y * r.height) })
        return p
    }
}

struct KnobView: View {
    let symbol: String
    let angle: Double
    let value: Double?
    var body: some View {
        ZStack {
            ForEach(0..<24, id: \.self) { i in
                let degrees = Double(i) * 15
                Capsule()
                    .fill(lit(degrees) ? Color.glide : Color.primary.opacity(0.2))
                    .frame(width: 3, height: 9)
                    .offset(y: -58)
                    .rotationEffect(.degrees(degrees))
            }
            Circle().fill(Color.primary.opacity(0.10)).frame(width: 92, height: 92)
            Capsule().fill(Color.glide).frame(width: 6, height: 18).offset(y: -32).rotationEffect(.degrees(angle))
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.title2)
                if let value { Text("\(Int((value * 100).rounded()))").font(.caption).monospacedDigit() }
            }
        }
        .frame(width: 130, height: 130)
    }

    private func lit(_ degrees: Double) -> Bool {
        if let value {
            // La corsa va da -135° a +135°, come su uno stereo.
            let position = (degrees + 135).truncatingRemainder(dividingBy: 360)
            return position <= 270 && value > 0 && position <= value * 270
        }
        let current = (angle.truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        let gap = abs(current - degrees)
        return min(gap, 360 - gap) <= 22.5
    }
}

struct HUDView: View {
    let content: HUDContent
    var body: some View {
        Group {
            switch content {
            case .level(let symbol, let value):
                HStack(spacing: 14) {
                    Image(systemName: symbol, variableValue: value).font(.title2).frame(width: 30)
                    GeometryReader { g in
                        Capsule().fill(Color.primary.opacity(0.15))
                            .overlay(alignment: .leading) {
                                Capsule().fill(Color.glide).frame(width: max(8, g.size.width * value))
                            }
                    }
                    .frame(width: 170, height: 8)
                    Text("\(Int((value * 100).rounded()))").monospacedDigit().frame(width: 32, alignment: .trailing)
                }
            case .message(let symbol, let text):
                HStack(spacing: 12) {
                    Image(systemName: symbol).font(.title2)
                    Text(text).font(.headline).lineLimit(1)
                }
            case .knob(let symbol, let angle, let value):
                KnobView(symbol: symbol, angle: angle, value: value)
            case .drawing(let points):
                StrokeShape(points: points)
                    .stroke(Color.glide, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                    .frame(width: 224, height: 140)
            }
        }
        .padding(.horizontal, 22).padding(.vertical, 16)
        .modifier(HUDBackground())
        .padding(20)
    }
}

private struct HUDBackground: ViewModifier {
    private let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
    func body(content: Content) -> some View {
        if #available(macOS 26, *) { content.glassEffect(.regular, in: shape) }
        else { content.background(.regularMaterial, in: shape) }
    }
}

final class HUD {
    private let panel: NSPanel
    private let host = NSHostingView(rootView: HUDView(content: .drawing([])))
    private var hideWork: DispatchWorkItem?

    init() {
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .screenSaver
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.contentView = host
    }

    func show(_ content: HUDContent) {
        hideWork?.cancel()
        host.rootView = HUDView(content: content)
        let size = host.fittingSize
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        let f = screen.visibleFrame
        panel.setFrame(NSRect(x: f.midX - size.width / 2, y: f.minY + 60, width: size.width, height: size.height),
                       display: true)
        panel.alphaValue = 1
        panel.orderFrontRegardless()
    }

    func hide(after delay: Double = 0.9) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [panel] in
            NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; panel.animator().alphaValue = 0 })
        }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Toglie subito il pannello, così non finisce negli screenshot.
    func dismiss() {
        hideWork?.cancel()
        panel.orderOut(nil)
    }
}
