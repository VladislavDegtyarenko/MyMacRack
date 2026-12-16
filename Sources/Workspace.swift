import Foundation

/** A single local snapshot. Preset states are frozen when the user saves them. */
struct Workspace: Codable, Equatable {
    var shared: [Effect]
    var outputs: [String: OutputState]
    var presets: [String: [Effect]]
    var copied: [Effect]
    var fixed: Output?
    var enabled: Bool
    var pinned: Bool
    var theme: Theme
    var autoBypass: Bool
    var holdEnabled: Bool
    var holdSeconds: Double
    var rms: Double
    var editorPositions: [UUID: CGPoint]?

    init(_ rack: Rack) {
        let instances = rack.shared + rack.outputs.values.flatMap(\.effects)
        let snapshot = rack.host?.savedStates(for: Set(instances.map(\.id)))
        editorPositions = snapshot?.positions.isEmpty == false ? snapshot?.positions : nil
        let capture = { (effect: Effect) -> Effect in
            var copy = effect
            copy.state = snapshot?.states[effect.id] ?? effect.state
            return copy
        }

        shared = rack.shared.map(capture)
        outputs = rack.outputs.mapValues { output in
            var copy = output
            copy.effects = output.effects.map(capture)
            return copy
        }
        presets = rack.presets
        copied = rack.copied
        fixed = rack.live.fixed
        enabled = rack.live.isOn
        pinned = rack.isPinned
        theme = rack.theme
        autoBypass = rack.isAutoBypass
        holdEnabled = rack.holdEnabled
        holdSeconds = rack.holdSeconds
        rms = rack.rmsMilliseconds
    }
}

/** Serialize writes and atomically replace the last complete session. */
final class WorkspaceStore {
    private let url: URL
    private let queue = DispatchQueue(label: "local.tonebar.save", qos: .utility)
    private var last: Workspace?

    init(url: URL = URL.applicationSupportDirectory.appending(path: "Tonebar/Workspace-v1.plist")) {
        self.url = url
    }

    /** Preserve an unreadable session before allowing the next save. */
    func load() throws -> Workspace? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        do {
            last = try PropertyListDecoder().decode(Workspace.self, from: data)
            return last
        } catch {
            try FileManager.default.copyItem(at: url, to: url.appendingPathExtension(UUID().uuidString + ".backup"))
            throw error
        }
    }

    /** Flush pending disk writes on normal termination. */
    func save(_ value: Workspace, wait: Bool = false, onError: @escaping () -> Void) {
        queue.async {
            guard self.last != value else { return }
            do {
                try FileManager.default.createDirectory(at: self.url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let data = try PropertyListEncoder().encode(value)
                try data.write(to: self.url, options: .atomic)
                self.last = value
            } catch {
                DispatchQueue.main.async { onError() }
            }
        }

        if wait {
            queue.sync {}
        }
    }
}
