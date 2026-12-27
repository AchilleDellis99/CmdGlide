import CoreGraphics
import Foundation

/// Osserva ⌘, tasti e clic, e blocca il cursore durante un gesto. Richiede Accessibilità.
final class EventTap {
    /// Marca gli eventi generati da noi, così non annullano il gesto in corso.
    static let signature: Int64 = 0x436D64476C

    var onCommand: ((Bool) -> Void)?
    var onInterrupt: (() -> Void)?
    /// Restituisce l'azione da eseguire al rilascio, o nil se il clic va lasciato passare.
    var onClick: (() -> (() -> Void)?)?

    private var tap: CFMachPort?
    private var frozenAt: CGPoint?
    private var swallowClicksUntil = 0.0
    private var swallowMouseUp = false
    private var clickAction: (() -> Void)?

    var isRunning: Bool { tap != nil }

    func start() -> Bool {
        guard tap == nil else { return true }
        let types: [CGEventType] = [.flagsChanged, .keyDown, .mouseMoved, .leftMouseDown, .leftMouseUp,
                                    .rightMouseDown, .leftMouseDragged, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                eventsOfInterest: mask, callback: { _, type, event, context in
            let me = Unmanaged<EventTap>.fromOpaque(context!).takeUnretainedValue()
            return me.handle(type, event) ? Unmanaged.passUnretained(event) : nil
        }, userInfo: Unmanaged.passUnretained(self).toOpaque())
        guard let tap else { return false }
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes)
        return true
    }

    func freezeCursor() {
        guard frozenAt == nil else { return }
        frozenAt = CGEvent(source: nil)?.location
        CGAssociateMouseAndMouseCursorPosition(0)
    }

    func releaseCursor() {
        guard let p = frozenAt else { return }
        frozenAt = nil
        CGWarpMouseCursorPosition(p)
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    /// Con "Tocca per fare clic" attivo, dopo un tap arriva anche un clic: va scartato.
    func swallowTapClick() { swallowClicksUntil = ProcessInfo.processInfo.systemUptime + 0.35 }

    /// Restituisce false per scartare l'evento.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            command(CGEventSource.flagsState(.combinedSessionState))
            return true
        }
        guard event.getIntegerValueField(.eventSourceUserData) != Self.signature else { return true }
        switch type {
        case .flagsChanged:
            command(event.flags)
        case .mouseMoved, .leftMouseDragged:
            if swallowMouseUp, type == .leftMouseDragged { return false }
            if let p = frozenAt {
                CGWarpMouseCursorPosition(p)
                return false
            }
        case .leftMouseDown:
            if ProcessInfo.processInfo.systemUptime < swallowClicksUntil {
                swallowMouseUp = true
                return false
            }
            clickAction = onClick?()
            swallowMouseUp = clickAction != nil
            if swallowMouseUp { return false }
            onInterrupt?()
        case .leftMouseUp:
            if swallowMouseUp {
                swallowMouseUp = false
                // Al rilascio, così uno screenshot non parte a pulsante premuto.
                if let action = clickAction { clickAction = nil; DispatchQueue.main.async(execute: action) }
                return false
            }
        case .keyDown, .rightMouseDown, .scrollWheel:
            onInterrupt?()
        default: break
        }
        return true
    }

    private func command(_ flags: CGEventFlags) {
        let held = flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
        if !held.contains(.maskCommand) { onCommand?(false) }
        else if held == .maskCommand { onCommand?(true) }
        else { onInterrupt?() } // ⌘⇧, ⌘⌥...: è l'inizio di una scorciatoia
    }
}
