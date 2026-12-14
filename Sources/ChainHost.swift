import Foundation

/** Audio moves through shared memory. The pipes carry only control messages. */
final class ChainHost {
    static var executable: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/TonebarChain") }
    private let process = Process()
    var editorPID: pid_t? { process.isRunning ? process.processIdentifier : nil }
    private let commands = Pipe()
    private let replies = Pipe()
    private let queue = DispatchQueue(label: "local.tonebar.commands")
    private let name = "/tb" + UUID().uuidString.prefix(23)
    private(set) var memory: UnsafeMutableRawPointer?
    private var revision: UInt64 = 0
    private var previous = [Effect]()
    private var confirmedRevision: UInt64?
    private var sampleRate = 0
    var onIssue: ((String?) -> Void)?

    private let condition = NSCondition()
    private var states = [UUID: Data]()
    private var requested = 0
    private var received = 0
    private var snapshotRevision: UInt64 = 0
    var onSnapshot: (() -> Void)?
    var onReady: (() -> Void)?
    var onMissingState: ((String?) -> Void)?

    /** The reader signals directly so Quit can wait briefly without needing the main run loop. */
    private func receive(_ number: Int, encoded: [String: String]) {
        condition.lock()
        for (key, value) in encoded {
            if let id = UUID(uuidString: key), let data = Data(base64Encoded: value) {
                states[id] = data
            }
        }

        let captured = Set(encoded.keys)
        received = number
        condition.broadcast()
        condition.unlock()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.requested == number && self.snapshotRevision == self.revision {
                let missing = self.previous.first { !captured.contains($0.id.uuidString) }
                self.onMissingState?(missing?.plugin.rawValue)
            }
            self.onSnapshot?()
        }
    }

    /** Periodic saves never wait. Before retiring instances request their latest state in FIFO order. */
    func capture(wait: Bool = true) {
        guard process.isRunning, !previous.isEmpty else { return }
        condition.lock()
        defer { condition.unlock() }
        guard wait || received == requested else { return }
        requested += 1
        snapshotRevision = revision
        send(["snapshot": requested])
        if wait {
            let deadline = Date().addingTimeInterval(2)
            while received < requested && condition.wait(until: deadline) {}
        }
    }

    /** Drop retired instances and return one consistent set for the disk writer. */
    func savedStates(for ids: Set<UUID>) -> [UUID: Data] {
        condition.lock()
        defer { condition.unlock() }
        states = states.filter { ids.contains($0.key) }
        return states
    }

    /** Preserve the last successful state when a plug-in goes missing. */
    func savedEffect(_ effect: Effect) -> Effect {
        condition.lock()
        defer { condition.unlock() }
        var copy = effect
        copy.state = states[effect.id] ?? effect.state
        return copy
    }

    func start(onExit: @escaping () -> Void) throws {
        memory = transportCreate(String(name))
        guard memory != nil else { throw AudioFailure(message: "Cannot allocate the chain buffers.") }

        process.executableURL = Self.executable
        process.arguments = [String(name)]
        process.standardInput = commands
        process.standardOutput = replies
        process.terminationHandler = { _ in
            DispatchQueue.main.async { onExit() }
        }
        try process.run()
        let input = replies.fileHandleForReading
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var pending = Data()
            while true {
                // Messages span multiple pipe reads. Consume partial buffers immediately.
                let data = input.availableData
                guard !data.isEmpty else { break }
                pending.append(data)
                while let end = pending.firstIndex(of: 10) {
                    let line = pending.prefix(upTo: end)
                    pending.removeSubrange(...end)
                    guard line.starts(with: "TONEBAR ".utf8),
                          let reply = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(8))) as? [String: Any] else { continue }
                    if let number = reply["snapshot"] as? Int, let encoded = reply["states"] as? [String: String] {
                        self?.receive(number, encoded: encoded)
                        continue
                    }

                    guard let error = reply["error"] as? String else { continue }
                    DispatchQueue.main.async { [weak self] in
                        if let revision = reply["revision"] as? UInt64, revision > 0 {
                            self?.confirmedRevision = error.isEmpty ? revision : nil
                            if revision == self?.revision && error.isEmpty {
                                self?.onReady?()
                            }
                        }
                        self?.onIssue?(error.isEmpty ? nil : error)
                    }
                }
            }
        }
    }

    /** Reordering or changing rate invalidates queued audio. Mix edits use the active route. */
    func update(_ effects: [Effect], rate: Int) {
        guard let memory, rate > 0, effects != previous || rate != sampleRate else { return }
        let previousIDs = Set(previous.map(\.id))
        if !previousIDs.isSubset(of: effects.map(\.id)) {
            capture()
        }

        let changed = effects.map(\.id) != previous.map(\.id) || rate != sampleRate
        let needsState = confirmedRevision != revision || changed
        if changed {
            onMissingState?(nil)
            revision += 1
            transportUpdate(memory, revision)
        }

        previous = effects
        sampleRate = rate
        let rows: [[String: Any]] = effects.map { effect in
            var row: [String: Any] = ["id": effect.id.uuidString, "plugin": effect.plugin.fields,
                                      "wet": effect.wet, "bypass": effect.isBypassed]
            if needsState {
                row["state"] = savedEffect(effect).state?.base64EncodedString()
            }
            return row
        }
        send(["revision": revision, "rate": rate, "effects": rows])
    }

    func open(_ effect: Effect) {
        send(["open": effect.id.uuidString, "name": effect.plugin.rawValue])
    }

    /** Avoid blocking the panel if a plug-in is busy loading. */
    private func send(_ object: [String: Any]) {
        guard process.isRunning, var data = try? JSONSerialization.data(withJSONObject: object) else { return }
        data.append(10)
        let bytes = data
        let handle = commands.fileHandleForWriting
        queue.async { try? handle.write(contentsOf: bytes) }
    }

    func stop() {
        process.terminationHandler = nil
        try? commands.fileHandleForWriting.close()
        if process.isRunning {
            for _ in 0..<50 where process.isRunning {
                Thread.sleep(forTimeInterval: 0.01)
            }
            if process.isRunning {
                process.terminate()
            }
        }
    }

    deinit {
        if let memory {
            transportRelease(memory, String(name))
        }
    }
}
