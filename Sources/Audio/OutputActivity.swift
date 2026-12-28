import CoreAudio
import Foundation

/** Observe all destinations because the global tap also mutes non-default outputs.
    All reads and listener callbacks run on the audio control queue. */
final class OutputActivity {
    typealias Cancel = () -> Void
    typealias Observe = (AudioObjectID, UInt32, @escaping () -> Void) -> Cancel?

    private let processes: () -> Set<AudioObjectID>
    private let running: (AudioObjectID) -> Bool?
    private let observe: Observe
    private var cancelList: Cancel?
    private var clients = [AudioObjectID: Cancel]()
    private var incomplete = Set<AudioObjectID>()
    private var active = Set<AudioObjectID>()
    private var started = false
    private(set) var needsRetry = false
    var onPlayback: (() -> Void)?
    var hasOutput: Bool { !active.isEmpty }

    convenience init(queue: DispatchQueue) {
        self.init(processes: {
            Set(Devices.objects(Devices.system, kAudioHardwarePropertyProcessObjectList))
        }, running: { id in
            guard let playing = Devices.read(id, kAudioProcessPropertyIsRunningOutput, UInt32(0)) else {
                return nil
            }

            guard playing == 1 else { return false }
            return Devices.read(id, kAudioProcessPropertyPID, pid_t(0)).map { $0 != getpid() }
        }, observe: { id, key, changed in
            var address = AudioObjectPropertyAddress(mSelector: key, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
            let listener: AudioObjectPropertyListenerBlock = { _, _ in changed() }
            guard AudioObjectAddPropertyListenerBlock(id, &address, queue, listener) == noErr else {
                return nil
            }

            return { AudioObjectRemovePropertyListenerBlock(id, &address, queue, listener) }
        })
    }

    init(processes: @escaping () -> Set<AudioObjectID>, running: @escaping (AudioObjectID) -> Bool?,
         observe: @escaping Observe) {
        self.processes = processes
        self.running = running
        self.observe = observe
    }

    func start() {
        started = true
        if cancelList == nil {
            cancelList = observe(Devices.system, kAudioHardwarePropertyProcessObjectList) { [weak self] in
                self?.syncClients()
            }
        }

        syncClients()
    }

    func stop() {
        started = false
        cancelList?()
        cancelList = nil
        for cancel in clients.values {
            cancel()
        }

        clients.removeAll()
        incomplete.removeAll()
        active.removeAll()
        needsRetry = false
    }

    private func syncClients() {
        guard started else { return }
        let current = processes()
        needsRetry = cancelList == nil || current.isEmpty
        // The host itself is a Core Audio client. An empty list can mean a failed read.
        guard !current.isEmpty else { return }
        active.formIntersection(current)
        for id in incomplete {
            clients.removeValue(forKey: id)?()
        }
        incomplete.removeAll()

        for id in clients.keys where !current.contains(id) {
            clients.removeValue(forKey: id)?()
        }

        for id in current where clients[id] == nil {
            // macOS 26.5 can report only IsRunning when output starts or stops.
            let changed = { [weak self] in
                guard let self, self.clients[id] != nil else { return }
                self.update(id)
            }
            let running = observe(id, kAudioProcessPropertyIsRunning, changed)
            let output = observe(id, kAudioProcessPropertyIsRunningOutput, changed)
            if running != nil || output != nil {
                clients[id] = {
                    running?()
                    output?()
                }
            }

            if running == nil || output == nil {
                incomplete.insert(id)
                needsRetry = true
            }

            update(id)
        }
    }

    private func update(_ id: AudioObjectID) {
        guard let playing = running(id) else {
            // Keep the last known state until we can subscribe and read again.
            clients.removeValue(forKey: id)?()
            needsRetry = true
            return
        }

        if playing {
            let wasIdle = active.isEmpty
            active.insert(id)
            if wasIdle {
                onPlayback?()
            }
        } else {
            active.remove(id)
        }
    }
}
