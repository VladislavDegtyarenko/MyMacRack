import CoreAudio
import Foundation

/** Owns just the process tap and its private input device, independent of physical outputs. */
final class SystemTap {
    private var tap: AudioObjectID = 0
    private var aggregate: AudioObjectID = 0
    private var callback: AudioDeviceIOProcID?
    private(set) var buffer: UInt32 = 0

    var rate: Double? {
        Devices.read(aggregate, kAudioDevicePropertyNominalSampleRate, 0.0)
    }

    /** Refuse to capture if Core Audio cannot identify our renderer. */
    private func processID() throws -> AudioObjectID {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
                                                 mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var pid = getpid()
        var id: AudioObjectID = 0
        var size = UInt32(MemoryLayout.size(ofValue: id))
        try AudioFailure.check(AudioObjectGetPropertyData(Devices.system, &address, UInt32(MemoryLayout.size(ofValue: pid)),
                                                          &pid, &size, &id), "Cannot identify MyMacRack")
        guard id != 0 else { throw AudioFailure(message: "Cannot exclude MyMacRack from capture.") }
        return id
    }

    /** Keep the source muted while the tap's reader is paused. */
    func prepare(bridge: OpaquePointer) throws {
        guard callback == nil else { return }
        let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [try processID()])
        description.name = "MyMacRack System Audio"
        description.isPrivate = true
        description.muteBehavior = .muted
        try AudioFailure.check(AudioHardwareCreateProcessTap(description, &tap), "Cannot access system audio")
        guard tap != 0, let uid = Devices.string(tap, kAudioTapPropertyUID),
              let format = Devices.read(tap, kAudioTapPropertyFormat, AudioStreamBasicDescription()),
              format.mFormatID == kAudioFormatLinearPCM, format.mChannelsPerFrame == 2,
              format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32 else {
            throw AudioFailure(message: "A stereo Float32 system tap is unavailable.")
        }

        let properties: [String: Any] = [
            kAudioAggregateDeviceUIDKey: "local.mymacrack.tap.\(UUID().uuidString)",
            kAudioAggregateDeviceNameKey: "MyMacRack Capture",
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: uid, kAudioSubTapDriftCompensationKey: true]]
        ]
        try AudioFailure.check(AudioHardwareCreateAggregateDevice(properties as CFDictionary, &aggregate),
                               "Cannot create private capture device")
        guard aggregate != 0, let frames = Devices.read(aggregate, kAudioDevicePropertyBufferFrameSize, UInt32(0)),
              frames > 0 else { throw AudioFailure(message: "Cannot read the capture buffer.") }
        buffer = frames
        let status = bridgeAttach(bridge, aggregate, &callback)
        // Attaching presents the system prompt. Checking earlier can cache an undecided result.
        if CaptureAccess.current() == .denied {
            stop()
            throw CaptureAccess.denied
        }

        try AudioFailure.check(status, "Cannot connect capture")
    }

    func start() throws {
        guard let callback else { throw AudioFailure(message: "Cannot start capture.") }
        try AudioFailure.check(AudioDeviceStart(aggregate, callback), "Cannot start system audio capture")
    }

    func pause() throws {
        guard let callback else { return }
        try AudioFailure.check(AudioDeviceStop(aggregate, callback), "Cannot pause system audio capture")
    }

    func stop() {
        if let callback {
            AudioDeviceStop(aggregate, callback)
            AudioDeviceDestroyIOProcID(aggregate, callback)
            self.callback = nil
        }

        if aggregate != 0 {
            AudioHardwareDestroyAggregateDevice(aggregate)
            aggregate = 0
        }

        if tap != 0 {
            AudioHardwareDestroyProcessTap(tap)
            tap = 0
        }
    }

    deinit { stop() }
}
