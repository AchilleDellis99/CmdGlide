import CmdGlideCore
import Foundation
import IOKit

/// Legge le dita dal framework privato MultitouchSupport: macOS non offre
/// un'API pubblica per conoscerne la posizione quando l'app è in background.
final class TrackpadMonitor {
    /// Chiamata sul thread principale.
    static var onTouches: (([Touch], Double) -> Void)?

    private typealias Callback = @convention(c) (UnsafeRawPointer?, UnsafeRawPointer?, Int32, Double, Int32) -> Int32
    private typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    private typealias Register = @convention(c) (UnsafeRawPointer, Callback) -> Void
    private typealias Start = @convention(c) (UnsafeRawPointer, Int32) -> Int32
    private typealias Stop = @convention(c) (UnsafeRawPointer) -> Int32

    private static let handle = dlopen(
        "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_NOW)
    private static func symbol<T>(_ name: String, _ type: T.Type) -> T? {
        dlsym(handle, name).map { unsafeBitCast($0, to: type) }
    }

    private static let callback: Callback = { _, data, count, _, _ in
        let touches = data.map { Touch.decode($0, count: Int(count)) } ?? []
        let now = ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.async { TrackpadMonitor.onTouches?(touches, now) }
        return 0
    }

    private var devices: CFArray?
    private var port: IONotificationPortRef?
    private var iterator: io_iterator_t = 0
    private(set) var deviceCount = 0

    private func forEachDevice(_ body: (UnsafeRawPointer) -> Void) {
        guard let devices else { return }
        for i in 0..<CFArrayGetCount(devices) {
            if let d = CFArrayGetValueAtIndex(devices, i) { body(d) }
        }
    }

    func restart() {
        stop()
        guard let create = Self.symbol("MTDeviceCreateList", CreateList.self),
              let register = Self.symbol("MTRegisterContactFrameCallback", Register.self),
              let start = Self.symbol("MTDeviceStart", Start.self) else { return }
        devices = create()?.takeRetainedValue()
        deviceCount = devices.map { CFArrayGetCount($0) } ?? 0
        forEachDevice { register($0, Self.callback); _ = start($0, 0) }
    }

    func stop() {
        let unregister = Self.symbol("MTUnregisterContactFrameCallback", Register.self)
        let stop = Self.symbol("MTDeviceStop", Stop.self)
        forEachDevice { unregister?($0, Self.callback); _ = stop?($0) }
        devices = nil
    }

    /// Si riaggancia da solo quando si collega un Magic Trackpad.
    func watchForNewDevices() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        let me = Unmanaged.passUnretained(self).toOpaque()
        IOServiceAddMatchingNotification(port, kIOFirstMatchNotification,
            IOServiceMatching("AppleMultitouchDevice"), { context, iterator in
                TrackpadMonitor.drain(iterator)
                let monitor = Unmanaged<TrackpadMonitor>.fromOpaque(context!).takeUnretainedValue()
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { monitor.restart() }
            }, me, &iterator)
        Self.drain(iterator) // va svuotato, altrimenti la notifica non si attiva
    }

    private static func drain(_ iterator: io_iterator_t) {
        while case let s = IOIteratorNext(iterator), s != 0 { IOObjectRelease(s) }
    }
}
