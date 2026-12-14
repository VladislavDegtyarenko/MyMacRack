import CoreAudio
import Foundation

extension Devices {
    /** Restrict choices to ranges reported by this device, including nonstandard discrete rates. */
    static func choices(_ id: AudioObjectID, rate: Bool, current: Int) -> [Int] {
        let control = rate ? kAudioDevicePropertyNominalSampleRate : kAudioDevicePropertyBufferFrameSize
        let key = rate ? kAudioDevicePropertyAvailableNominalSampleRates : kAudioDevicePropertyBufferFrameSizeRange
        var address = AudioObjectPropertyAddress(mSelector: control, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        var canSet = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(id, &address, &canSet) == noErr, canSet.boolValue else { return [current] }

        address.mSelector = key
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(id, &address, 0, nil, &size) == noErr, size > 0 else { return [current] }
        var ranges = [AudioValueRange](repeating: AudioValueRange(), count: Int(size) / MemoryLayout<AudioValueRange>.stride)
        guard AudioObjectGetPropertyData(id, &address, 0, nil, &size, &ranges) == noErr else { return [current] }

        let standard = rate ? [22_050, 32_000, 44_100, 48_000, 88_200, 96_000, 176_400, 192_000]
                            : [32, 64, 128, 256, 512, 1024, 2048, 4096, 8192]
        var values: Set<Int> = [current]
        for range in ranges {
            let min = range.mMinimum
            let max = range.mMaximum
            if min == max && min >= 1 && min <= (rate ? 192_000 : 8192) {
                values.insert(Int(min))
            }

            for value in standard where Double(value) >= min && Double(value) <= max {
                values.insert(value)
            }
        }
        return values.sorted()
    }

    /** Wait for asynchronous hardware changes on the control queue, never the audio thread. */
    static func applyFormat(_ device: AudioDevice, rate: Bool, value: Int) throws {
        guard device.object == current, string(device.object, kAudioDevicePropertyDeviceUID) == device.output.id else {
            throw AudioFailure(message: "Output changed. Select the format again.")
        }

        if rate {
            try write(device.object, kAudioDevicePropertyNominalSampleRate, Double(value))
        } else {
            try write(device.object, kAudioDevicePropertyBufferFrameSize, UInt32(value))
        }

        for _ in 0..<40 {
            Thread.sleep(forTimeInterval: 0.025)
            let actual = rate ? read(device.object, kAudioDevicePropertyNominalSampleRate, 0.0).map { Int($0) }
                              : read(device.object, kAudioDevicePropertyBufferFrameSize, UInt32(0)).map { Int($0) }
            if actual == value {
                return
            }
        }
        throw AudioFailure(message: "The device did not accept the requested format.")
    }
}
