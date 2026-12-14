import AudioToolbox
import CoreAudio

/** AUHAL stays bound to one hardware ID. It never follows a fallback output on its own. */
final class Playback {
    private var unit: AudioUnit?

    /** Configure only the output bus, even when the device also has a microphone. */
    func prepare(_ device: AudioDevice, bridge: OpaquePointer) throws {
        var description = AudioComponentDescription(componentType: kAudioUnitType_Output,
                                                    componentSubType: kAudioUnitSubType_HALOutput,
                                                    componentManufacturer: kAudioUnitManufacturer_Apple,
                                                    componentFlags: 0, componentFlagsMask: 0)
        guard let component = AudioComponentFindNext(nil, &description) else {
            throw AudioFailure(message: "The macOS output unit is unavailable.")
        }

        try AudioFailure.check(AudioComponentInstanceNew(component, &unit), "Cannot create output")
        guard let unit else { throw AudioFailure(message: "Missing output unit.") }
        var deviceID = device.object
        try AudioFailure.check(AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global,
                                                    0, &deviceID, UInt32(MemoryLayout.size(ofValue: deviceID))),
                               "Cannot bind the selected output")
        var format = AudioStreamBasicDescription(mSampleRate: device.rate, mFormatID: kAudioFormatLinearPCM,
                                                mFormatFlags: kAudioFormatFlagsNativeFloatPacked,
                                                mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8,
                                                mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
        try AudioFailure.check(AudioUnitSetProperty(unit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input,
                                                    0, &format, UInt32(MemoryLayout.size(ofValue: format))),
                               "Cannot configure stereo output")
        var callback = bridgeCallback(bridge)
        try AudioFailure.check(AudioUnitSetProperty(unit, kAudioUnitProperty_SetRenderCallback, kAudioUnitScope_Input,
                                                    0, &callback, UInt32(MemoryLayout.size(ofValue: callback))),
                               "Cannot connect output")
        try AudioFailure.check(AudioUnitInitialize(unit), "Cannot initialize output")
    }

    func start() throws {
        guard let unit else { throw AudioFailure(message: "Output is not ready.") }
        try AudioFailure.check(AudioOutputUnitStart(unit), "Cannot start output")
    }

    func stop() {
        guard let unit else { return }
        AudioOutputUnitStop(unit)
        AudioUnitUninitialize(unit)
        AudioComponentInstanceDispose(unit)
        self.unit = nil
    }

    deinit { stop() }
}
