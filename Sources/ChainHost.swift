import Foundation

/** Audio moves through shared memory. The pipes carry only control messages. */
final class ChainHost {
    static let replyPrefix = "MYMACRACK ".utf8
    static var executable: URL { Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/MyMacRackChain") }
    private var process = Process()
    var editorPID: pid_t? { process.isRunning ? process.processIdentifier : nil }
    private var commands = Pipe()
    private var device: UInt32 = 0
    private var automatic = false
    private var bypass: GlobalBypassMode?
    private var audioEnabled = true
    private var missing = Set<UUID>()
    var onLoading: ((Bool) -> Void)?
    var onUnavailable: ((Set<UUID>) -> Void)?
    private let queue = DispatchQueue(label: "local.mymacrack.commands")
    private let name = "/mmr" + UUID().uuidString.prefix(23)
    private(set) var memory: UnsafeMutableRawPointer?
    private var revision: UInt64 = 0
    private var previous = [Effect]()
    private var confirmedRevision: UInt64?
    private var sampleRate = 0
    var onIssue: ((String?) -> Void)?

    private let condition = NSCondition()
    private var states = [UUID: Data]()
    private var positions = [UUID: CGPoint]()

    /** Seed the helper cache without opening editors on launch. */
    func restorePositions(_ saved: [UUID: CGPoint]) {
        condition.lock()
        positions = saved
        condition.unlock()
    }
    private var requested = 0
    private var received = 0
    private var capturedIDs = Set<String>()
    private var snapshotRevision: UInt64 = 0
    var onSettingsChanged: (() -> Void)?
    private var capturePending = false
    private var retriedMissingState = false
    var onSnapshot: (() -> Void)?
    var onMissingState: ((String?) -> Void)?

    /** The reader signals directly so Quit can wait briefly without needing the main run loop. */
    private func receive(_ number: Int, encoded: [String: String], points: [String: [Double]], deferred: [String]) {
        condition.lock()
        guard number > received else {
            condition.unlock()
            return
        }

        for (key, value) in encoded {
            if let id = UUID(uuidString: key), let data = Data(base64Encoded: value) {
                states[id] = data
            }
        }

        for (key, point) in points {
            if let id = UUID(uuidString: key), point.count == 2, point.allSatisfy(\.isFinite) {
                positions[id] = CGPoint(x: point[0], y: point[1])
            }
        }

        let captured = Set(encoded.keys).union(deferred)
        capturedIDs = captured
        received = number
        condition.broadcast()
        condition.unlock()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.requested == number && self.snapshotRevision == self.revision {
                let missing = self.previous.first { !self.missing.contains($0.id) && !captured.contains($0.id.uuidString) }
                self.onMissingState?(missing?.plugin.rawValue)
                if missing != nil && !self.retriedMissingState {
                    self.retriedMissingState = true
                    self.capturePending = true
                } else if missing == nil {
                    self.retriedMissingState = false
                }
            }
            self.onSnapshot?()
            if self.capturePending {
                self.capturePending = false
                self.onSettingsChanged?()
            }
        }
    }

    /** Background saves never wait. Before retiring instances request their latest state in FIFO order. */
    @discardableResult
    func capture(wait: Bool = true) -> Bool {
        guard !previous.isEmpty else { return true }
        guard process.isRunning else { return false }
        condition.lock()
        defer { condition.unlock() }
        guard wait || received == requested else {
            capturePending = true
            return false
        }
        requested += 1
        snapshotRevision = revision
        send(["snapshot": requested])
        if wait {
            let deadline = Date().addingTimeInterval(2)
            while received < requested && condition.wait(until: deadline) {}
        }
        return received == requested && previous.allSatisfy {
            missing.contains($0.id) || capturedIDs.contains($0.id.uuidString)
        }
    }

    /** Drop retired instances and return one consistent set for the disk writer. */
    func savedStates(for ids: Set<UUID>) -> (states: [UUID: Data], positions: [UUID: CGPoint]) {
        condition.lock()
        defer { condition.unlock() }
        states = states.filter { ids.contains($0.key) }
        positions = positions.filter { ids.contains($0.key) }
        return (states, positions)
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
        guard !process.isRunning else { return }
        if memory == nil {
            memory = transportCreate(String(name))
        }
        guard let memory else { throw AudioFailure(message: "Cannot allocate the chain buffers.") }

        transportUpdate(memory, 0)
        sampleRate = 0
        confirmedRevision = nil
        previous = []
        condition.lock()
        received = requested
        condition.unlock()
        process = Process()
        commands = Pipe()
        let replies = Pipe()
        let child = process
        process.executableURL = Self.executable
        process.arguments = [String(name)]
        process.standardInput = commands
        process.standardOutput = replies
        process.terminationHandler = { [weak self] ended in
            guard let self, let link = self.memory else { return }
            transportUpdate(link, 0)
            DispatchQueue.main.async {
                guard self.process === ended else { return }
                onExit()
            }
        }
        try process.run()
        let input = replies.fileHandleForReading
        DispatchQueue.global(qos: .utility).async { [weak self] in
            var pending = Data()
            // The reader lives for the entire session. Release temporary Foundation objects per read.
            var reading = true
            while reading {
                autoreleasepool {
                    // Messages span multiple pipe reads. Consume partial buffers immediately.
                    let data = input.availableData
                    guard !data.isEmpty else {
                        reading = false
                        return
                    }

                    pending.append(data)
                    while let end = pending.firstIndex(of: 10) {
                        let line = pending.prefix(upTo: end)
                        pending.removeSubrange(...end)
                        guard line.starts(with: ChainHost.replyPrefix),
                              let reply = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(ChainHost.replyPrefix.count))) as? [String: Any] else { continue }
                        if let number = reply["snapshot"] as? Int, let encoded = reply["states"] as? [String: String] {
                            let points = reply["positions"] as? [String: [Double]] ?? [:]
                            self?.receive(number, encoded: encoded, points: points, deferred: reply["deferred"] as? [String] ?? [])
                            continue
                        }

                        if reply["dirty"] as? Bool == true {
                            DispatchQueue.main.async { [weak self] in
                                guard let self, self.process === child else { return }
                                self.onSettingsChanged?()
                            }
                            continue
                        }

                        guard let error = reply["error"] as? String else { continue }
                        DispatchQueue.main.async { [weak self] in
                            guard let self, self.process === child, child.isRunning else { return }
                            if let revision = reply["revision"] as? UInt64, revision > 0 {
                                guard revision == self.revision else { return }
                                self.onLoading?(false)
                                let ids = reply["missing"] as? [String] ?? []
                                self.missing = Set(ids.compactMap(UUID.init(uuidString:)))
                                self.onUnavailable?(self.missing)
                                self.confirmedRevision = error.isEmpty ? revision : nil
                                if error.isEmpty, self.audioEnabled, let memory = self.memory {
                                    transportApprove(memory, revision, self.device)
                                }
                            }
                            self.onIssue?(error.isEmpty ? nil : error)
                        }
                    }
                }
            }
        }
    }

    /** Reordering or changing rate invalidates queued audio. Mix edits use the active route. */
    func update(_ effects: [Effect], rate: Int?, device: UInt32?, automatic: Bool,
                bypass: GlobalBypassMode? = nil, audioEnabled: Bool = true, retry: Bool = false) {
        guard !audioEnabled || (rate != nil && device != nil) else { return }
        let rate = rate ?? sampleRate
        let device = device ?? self.device
        let reload = retry || device != self.device || automatic != self.automatic || rate != sampleRate
            || audioEnabled != self.audioEnabled
        guard let memory, rate > 0, process.isRunning, effects != previous || bypass != self.bypass || reload else { return }
        self.device = device
        self.automatic = automatic
        self.bypass = bypass
        self.audioEnabled = audioEnabled
        let previousIDs = Set(previous.map(\.id))
        if !previousIDs.isSubset(of: effects.map(\.id)) {
            capture()
        }

        let bypassChanged = zip(effects, previous).contains { current, old in
            missing.contains(current.id) && current.isBypassed != old.isBypassed
        }
        let changed = reload || effects.map(\.id) != previous.map(\.id) || bypassChanged || confirmedRevision == nil
        let needsState = confirmedRevision != revision || changed
        if changed {
            onLoading?(true)
            onMissingState?(nil)
            revision += 1
            transportUpdate(memory, revision)
        }

        previous = effects
        if changed && !effects.isEmpty {
            retriedMissingState = false
            onSettingsChanged?()
        }
        sampleRate = rate
        let rows: [[String: Any]] = effects.map { effect in
            var row: [String: Any] = ["id": effect.id.uuidString, "plugin": effect.plugin.fields,
                                      "wet": effect.wet, "bypass": effect.isBypassed]
            if needsState {
                row["state"] = savedEffect(effect).state?.base64EncodedString()
            }
            return row
        }
        send(["revision": revision, "rate": rate, "effects": rows, "automatic": automatic,
              "globalBypass": bypass?.rawValue ?? 0, "audioEnabled": audioEnabled])
    }

    func open(_ effect: Effect) {
        condition.lock()
        let position = positions[effect.id]
        condition.unlock()

        var command: [String: Any] = ["open": effect.id.uuidString, "name": effect.plugin.rawValue]
        if let position {
            command["position"] = [position.x, position.y]
        }

        send(command)
        onSettingsChanged?()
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
