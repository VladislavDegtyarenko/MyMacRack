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
    private var sampleRate = 0
    var onIssue: ((String?) -> Void)?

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
            while let data = try? input.read(upToCount: 4096), !data.isEmpty {
                pending.append(data)
                while let end = pending.firstIndex(of: 10) {
                    let line = pending.prefix(upTo: end)
                    pending.removeSubrange(...end)
                    guard line.starts(with: "TONEBAR ".utf8),
                          let reply = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(8))) as? [String: Any],
                          let error = reply["error"] as? String else { continue }
                    DispatchQueue.main.async { [weak self] in
                        self?.onIssue?(error.isEmpty ? nil : error)
                    }
                }
            }
        }
    }

    /** Reordering or changing rate invalidates queued audio. Mix edits use the active route. */
    func update(_ effects: [Effect], rate: Int) {
        guard let memory, rate > 0, effects != previous || rate != sampleRate else { return }
        if effects.map(\.id) != previous.map(\.id) || rate != sampleRate {
            revision += 1
            transportUpdate(memory, revision)
        }

        previous = effects
        sampleRate = rate
        let rows: [[String: Any]] = effects.map {
            ["id": $0.id.uuidString, "plugin": $0.plugin.fields, "wet": $0.wet, "bypass": $0.isBypassed]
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
