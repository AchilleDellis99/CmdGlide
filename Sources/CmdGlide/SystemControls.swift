import AudioToolbox
import CoreAudio
import CoreGraphics
import Foundation

enum Volume {
    private static var device: AudioDeviceID? {
        var id = AudioDeviceID(0), size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var a = address(kAudioHardwarePropertyDefaultOutputDevice, kAudioObjectPropertyScopeGlobal)
        let rc = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id)
        return rc == noErr && id != 0 ? id : nil
    }
    private static func address(_ s: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeOutput)
        -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: s, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    static var level: Double? {
        get {
            guard let device else { return nil }
            var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
            var v = Float32(0), size = UInt32(4)
            return AudioObjectGetPropertyData(device, &a, 0, nil, &size, &v) == noErr ? Double(v) : nil
        }
        set {
            guard let device, let newValue else { return }
            var a = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume)
            var v = Float32(min(1, max(0, newValue)))
            AudioObjectSetPropertyData(device, &a, 0, nil, 4, &v)
        }
    }

    static var muted: Bool {
        get {
            guard let device else { return false }
            var a = address(kAudioDevicePropertyMute)
            var v = UInt32(0), size = UInt32(4)
            return AudioObjectGetPropertyData(device, &a, 0, nil, &size, &v) == noErr && v == 1
        }
        set {
            guard let device else { return }
            var a = address(kAudioDevicePropertyMute)
            var v = UInt32(newValue ? 1 : 0)
            AudioObjectSetPropertyData(device, &a, 0, nil, 4, &v)
        }
    }
}

/// Luminosità dello schermo integrato, tramite il framework privato DisplayServices.
enum Brightness {
    private typealias Get = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias Set = @convention(c) (UInt32, Float) -> Int32
    private static let handle = dlopen(
        "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_NOW)
    private static let get = dlsym(handle, "DisplayServicesGetBrightness").map { unsafeBitCast($0, to: Get.self) }
    private static let set = dlsym(handle, "DisplayServicesSetBrightness").map { unsafeBitCast($0, to: Set.self) }

    private static var display: CGDirectDisplayID? {
        var ids = [CGDirectDisplayID](repeating: 0, count: 16), n: UInt32 = 0
        CGGetOnlineDisplayList(16, &ids, &n)
        return ids.prefix(Int(n)).first { CGDisplayIsBuiltin($0) != 0 }
    }

    static var level: Double? {
        get {
            var v: Float = 0
            guard let display, let get, get(display, &v) == 0 else { return nil }
            return Double(v)
        }
        set {
            guard let display, let set, let newValue else { return }
            _ = set(display, Float(min(1, max(0, newValue))))
        }
    }
}
