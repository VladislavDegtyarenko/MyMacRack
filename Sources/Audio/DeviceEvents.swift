import CoreAudio
import Foundation

/** Watch devices before reading their properties, including devices still coming online. */
final class DeviceEvents {
    // A selector wildcard also subscribes to synchronous I/O notifications. Those can
    // deadlock AudioDeviceStop while the control queue waits for the I/O thread.
    static let addresses: [AudioObjectPropertyAddress] = {
        let global = [
            kAudioObjectPropertyName, kAudioDevicePropertyDeviceIsAlive, kAudioDevicePropertyDeviceUID,
            kAudioDevicePropertyTransportType, kAudioDevicePropertyNominalSampleRate,
            kAudioDevicePropertyAvailableNominalSampleRates, kAudioDevicePropertyBufferFrameSize,
            kAudioDevicePropertyBufferFrameSizeRange, kAudioObjectPropertyControlList
        ]
        let output = [
            kAudioDevicePropertyStreams, kAudioDevicePropertyDataSource, kAudioDevicePropertyVolumeScalar,
            Devices.volume, Devices.mute
        ]
        return global.map {
            AudioObjectPropertyAddress(mSelector: $0, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
        } + output.map {
            AudioObjectPropertyAddress(mSelector: $0, mScope: Devices.outputScope, mElement: 0)
        }
    }()

    private let queue: DispatchQueue
    private let listener: AudioObjectPropertyListenerBlock
    private var watched = [AudioObjectID: [AudioObjectPropertyAddress]]()

    init(queue: DispatchQueue, changed: @escaping () -> Void) {
        self.queue = queue
        listener = { _, _ in changed() }
    }

    func sync(_ ids: Set<AudioObjectID>) -> Bool {
        for id in watched.keys where !ids.contains(id) {
            for var address in watched.removeValue(forKey: id) ?? [] {
                AudioObjectRemovePropertyListenerBlock(id, &address, queue, listener)
            }
        }

        var complete = true
        for id in ids {
            let registered = Set(watched[id, default: []].map(\.mSelector))
            for var address in Self.addresses where !registered.contains(address.mSelector) {
                guard AudioObjectHasProperty(id, &address) else { continue }
                if AudioObjectAddPropertyListenerBlock(id, &address, queue, listener) == noErr {
                    watched[id, default: []].append(address)
                } else {
                    complete = false
                }
            }
        }

        return complete
    }
}
