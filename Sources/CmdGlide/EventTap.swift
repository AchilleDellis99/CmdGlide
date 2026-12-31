import CoreGraphics
import Foundation

/// Osserva ⌘, tasti e clic, e blocca il cursore durante un gesto. Richiede Accessibilità.
final class EventTap {
    /// Marca gli eventi generati da noi, così non annullano il gesto in corso.
    static let signature: Int64 = 0x436D64476C

    var onCommand: ((Bool) -> Void)?
    var onInterrupt: (() -> Void)?
    /// ⌘⌥ premuti o rilasciati: si scrive una lettera.
    var onWriting: ((Bool) -> Void)?
    private var writing = false
    /// Restituisce true se il clic è un gesto e non deve arrivare alle altre app.
    var onClick: (() -> Bool)?
    var onClickReleased: (() -> Void)?
    /// Come onClick, per il clic destro che macOS genera con due dita.
    var onRightClick: (() -> Bool)?
    /// Vero con più dita appoggiate: lo scorrimento viene da loro e non annulla il gesto.
    var isMultiTouch: (() -> Bool)?
    /// Vero finché due dita possono ancora diventare una manopola: lo scorrimento aspetta.
    var mayBecomeKnob: (() -> Bool)?
    /// Durante la manopola le altre app non devono scorrere, ruotare o ingrandire.
    var knobActive = false {
        didSet { if oldValue, !knobActive { swallowMomentumUntil = ProcessInfo.processInfo.systemUptime + 2 } }
    }

    private var tap: CFMachPort?
    private var frozenAt: CGPoint?
    private var swallowClicksUntil = 0.0
    private var swallowMouseUp = false
    private var swallowRightUp = false
    private var swallowMomentumUntil = 0.0
    private var heldScrollStart = false
    /// NSEvent.EventType.gesture: rotazione e zoom del trackpad.
    private static let gesture: UInt32 = 29

    var isRunning: Bool { tap != nil }

    func start() -> Bool {
        guard tap == nil else { return true }
        let types: [CGEventType] = [.flagsChanged, .keyDown, .mouseMoved, .leftMouseDown, .leftMouseUp,
                                    .rightMouseDown, .rightMouseUp, .leftMouseDragged, .scrollWheel]
        let mask = types.reduce(CGEventMask(1) << Self.gesture) { $0 | (1 << $1.rawValue) }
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
        if type.rawValue == Self.gesture { return !knobActive && mayBecomeKnob?() != true }
        switch type {
        case .flagsChanged:
            command(event.flags)
        case .mouseMoved, .leftMouseDragged:
            if let p = frozenAt {
                CGWarpMouseCursorPosition(p)
                return false
            }
            if swallowMouseUp, type == .leftMouseDragged { return false }
        case .leftMouseDown:
            if ProcessInfo.processInfo.systemUptime < swallowClicksUntil {
                swallowMouseUp = true
                return false
            }
            swallowMouseUp = onClick?() ?? false
            if swallowMouseUp { return false }
            onInterrupt?()
        case .leftMouseUp:
            if swallowMouseUp {
                swallowMouseUp = false
                // Al rilascio, così uno screenshot non parte a pulsante premuto.
                DispatchQueue.main.async { self.onClickReleased?() }
                return false
            }
        case .rightMouseDown:
            swallowRightUp = ProcessInfo.processInfo.systemUptime < swallowClicksUntil || onRightClick?() ?? false
            if swallowRightUp { return false }
            onInterrupt?()
        case .rightMouseUp:
            if swallowRightUp {
                swallowRightUp = false
                DispatchQueue.main.async { self.onClickReleased?() }
                return false
            }
        case .scrollWheel:
            return scroll(event)
        case .keyDown:
            writing = false // ⌘⌥ + tasto è una scorciatoia: onInterrupt annulla anche la scrittura
            onInterrupt?()
        default: break
        }
        return true
    }

    private func scroll(_ event: CGEvent) -> Bool {
        // L'inerzia di uno scorrimento già finito non è un'azione dell'utente.
        if event.getIntegerValueField(.scrollWheelEventMomentumPhase) != 0 {
            return !knobActive && ProcessInfo.processInfo.systemUptime >= swallowMomentumUntil
        }
        if knobActive {
            heldScrollStart = false
            // La fine passa sempre, o l'app in primo piano resterebbe a metà di uno scorrimento.
            let ended: Int64 = 4, cancelled: Int64 = 8
            return [ended, cancelled].contains(event.getIntegerValueField(.scrollWheelEventScrollPhase))
        }
        let began: Int64 = 1, changed: Int64 = 2
        if event.getIntegerValueField(.scrollWheelEventScrollPhase) == began { heldScrollStart = false }
        if mayBecomeKnob?() == true {
            heldScrollStart = true
            return false
        }
        if heldScrollStart {
            // Era uno scorrimento: chi lo riceve deve comunque vederne l'inizio.
            heldScrollStart = false
            if event.getIntegerValueField(.scrollWheelEventScrollPhase) == changed {
                event.setIntegerValueField(.scrollWheelEventScrollPhase, value: began)
            }
        }
        swallowMomentumUntil = 0
        if isMultiTouch?() != true { onInterrupt?() }
        return true
    }

    private func command(_ flags: CGEventFlags) {
        let held = flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
        if held == [.maskCommand, .maskAlternate] {
            onInterrupt?() // il gesto con il solo ⌘ finisce qui
            writing = true
            onWriting?(true)
            return
        }
        if writing {
            writing = false
            // Si conferma togliendo un tasto; aggiungerne un altro annulla.
            if held.isSubset(of: [.maskCommand, .maskAlternate]) { onWriting?(false) } else { onInterrupt?() }
        }
        if !held.contains(.maskCommand) { onCommand?(false) }
        else if held == .maskCommand { onCommand?(true) }
        else { onInterrupt?() } // ⌘⇧, ⌘⌃...: è l'inizio di una scorciatoia
    }
}
