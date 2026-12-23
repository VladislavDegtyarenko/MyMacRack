import CoreAudio
import AudioToolbox
import Foundation

struct AudioFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }

    /** Preserves the Core Audio status for diagnosing driver errors. */
    static func check(_ status: OSStatus, _ operation: String) throws {
        guard status == noErr else {
            throw AudioFailure(message: "\(operation) (\(status)).")
        }
    }
}

struct Output: Hashable, Identifiable, Codable {
    let id: String
    let rawValue: String
    let symbol: String

    static let speakers = Output(id: "demo-speakers", rawValue: "MacBook Pro Speakers", symbol: "laptopcomputer")
    static let headphones = Output(id: "demo-headphones", rawValue: "AirPods Pro", symbol: "airpodspro")
    static let interface = Output(id: "demo-interface", rawValue: "USB Audio Interface", symbol: "hifispeaker.2")
    static let samples = [speakers, headphones, interface]
    static let unavailable = Output(id: "", rawValue: "No output", symbol: "speaker.slash")
}

struct AudioDevice: Equatable {
    let output: Output
    let object: AudioObjectID
    let rate: Double
    let buffer: UInt32
    let volume: Float?
    let isMuted: Bool?
    var rates = [Int]()
    var buffers = [Int]()
    var isBluetooth = false
}

enum Devices {
    static let system = AudioObjectID(kAudioObjectSystemObject)
    static let outputScope = kAudioObjectPropertyScopeOutput
    static let volume = kAudioHardwareServiceDeviceProperty_VirtualMainVolume
    static let mute = kAudioDevicePropertyMute

    /** Reads one fixed-size HAL property. */
    static func read<T: BitwiseCopyable>(_ id: AudioObjectID, _ key: UInt32, _ initial: T,
                                         scope: UInt32 = kAudioObjectPropertyScopeGlobal) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: key, mScope: scope, mElement: 0)
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr,
              size == MemoryLayout<T>.size else { return nil }
        return value
    }

    /** Some interfaces expose a readable but fixed main volume. */
    private static func writableVolume(_ id: AudioObjectID) -> Float? {
#if SIMULATE_FIXED_VOLUME
        return nil
#else
        var address = AudioObjectPropertyAddress(mSelector: volume, mScope: outputScope, mElement: 0)
        var writable = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(id, &address, &writable) == noErr, writable.boolValue else {
            return nil
        }

        return read(id, volume, Float(0), scope: outputScope)
#endif
    }

    /** Writes a scalar value only when the device allows it. */
    static func write<T: BitwiseCopyable>(_ id: AudioObjectID, _ key: UInt32, _ value: T,
                                          scope: UInt32 = kAudioObjectPropertyScopeGlobal) throws {
        var address = AudioObjectPropertyAddress(mSelector: key, mScope: scope, mElement: 0)
        var mutable = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(id, &address, &mutable) == noErr, mutable.boolValue else {
            throw AudioFailure(message: "This control is read-only on the selected output.")
        }

        var data = value
        try AudioFailure.check(AudioObjectSetPropertyData(id, &address, 0, nil, UInt32(MemoryLayout<T>.size),
                                                         &data), "Could not change the device setting")
    }

    /** Takes ownership of the retained Core Foundation string returned by HAL. */
    static func string(_ id: AudioObjectID, _ key: UInt32) -> String? {
        var address = AudioObjectPropertyAddress(mSelector: key, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout.size(ofValue: value))
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    /** Lists object IDs for a system or device property, ignoring a list changing mid-read. */
    static func objects(_ id: AudioObjectID, _ key: UInt32,
                        scope: UInt32 = kAudioObjectPropertyScopeGlobal) -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(mSelector: key, mScope: scope, mElement: 0)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var values = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &values) == noErr else { return [] }
        return Array(values.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    static var current: AudioObjectID {
        read(system, kAudioHardwarePropertyDefaultOutputDevice, UInt32(0)) ?? 0
    }

    /** Detect a Mac audio client without starting an audio stream. */
    static func hasOtherOutput(on device: AudioObjectID, or alternate: AudioObjectID? = nil) -> Bool {
        objects(system, kAudioHardwarePropertyProcessObjectList).contains { process in
            guard read(process, kAudioProcessPropertyIsRunningOutput, UInt32(0)) == 1,
                  let pid = read(process, kAudioProcessPropertyPID, pid_t(0)), pid != getpid() else { return false }
            return objects(process, kAudioProcessPropertyDevices, scope: outputScope).contains {
                $0 == device || $0 == alternate
            }
        }
    }

    /** Excludes input-only hardware and the private tap device. */
    static func list() -> [AudioDevice] {
        objects(system, kAudioHardwarePropertyDevices).compactMap { id in
            guard read(id, kAudioDevicePropertyDeviceIsAlive, UInt32(0)) == 1,
                  !objects(id, kAudioDevicePropertyStreams, scope: outputScope).isEmpty,
                  let uid = string(id, kAudioDevicePropertyDeviceUID),
                  let name = string(id, kAudioObjectPropertyName),
                  let rate = read(id, kAudioDevicePropertyNominalSampleRate, 0.0), rate > 0,
                  let buffer = read(id, kAudioDevicePropertyBufferFrameSize, UInt32(0)), buffer > 0 else { return nil }
            let transport = read(id, kAudioDevicePropertyTransportType, UInt32(0))
            let symbol: String
            switch transport {
            case kAudioDeviceTransportTypeBuiltIn: symbol = "laptopcomputer"
            case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
                symbol = name.contains("AirPods") ? "airpodspro" : "headphones"
            default: symbol = "hifispeaker.2"
            }

            return AudioDevice(output: Output(id: uid, rawValue: name, symbol: symbol), object: id,
                               rate: rate, buffer: buffer, volume: writableVolume(id),
                               isMuted: read(id, mute, UInt32(0), scope: outputScope).map { $0 != 0 },
                               rates: choices(id, rate: true, current: Int(rate)),
                               buffers: choices(id, rate: false, current: Int(buffer)),
                               isBluetooth: transport == kAudioDeviceTransportTypeBluetooth
                                         || transport == kAudioDeviceTransportTypeBluetoothLE)
        }
    }
}
