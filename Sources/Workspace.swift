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
    var globalBypassMode: GlobalBypassMode?
    var holdEnabled: Bool
    var holdSeconds: Double
    var rms: Double
    var alwaysDarkAnalyzers: Bool?
    var spectrumFirst: Bool?
    var spectrumHeight: Int?
    var meterHeight: Int?
    var showMeter: Bool?
    var spectrumSize: Int?
    var showSpectrum: Bool?
    var spectrumTrail: Bool?
    var spectrumFPS: Int?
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
        globalBypassMode = rack.globalBypassMode
        holdEnabled = rack.holdEnabled
        holdSeconds = rack.holdSeconds
        rms = rack.rmsMilliseconds
        alwaysDarkAnalyzers = rack.alwaysDarkAnalyzers
        spectrumFirst = rack.spectrumFirst
        spectrumHeight = rack.spectrumHeight
        meterHeight = rack.meterHeight
        showMeter = rack.showMeter
        spectrumSize = rack.spectrumSize
        showSpectrum = rack.showSpectrum
        spectrumTrail = rack.spectrumTrail
        spectrumFPS = rack.analyzerFPS
    }
}

/** Serialize writes and atomically replace the last complete session. */
final class WorkspaceStore {
    private let url: URL
    private let queue = DispatchQueue(label: "local.mymacrack.save", qos: .utility)
    private var last: Workspace?

    private let legacyURL: URL?

    /** Keep test sessions isolated from the installed app. */
    init(url: URL, legacyURL: URL? = nil) {
        self.legacyURL = legacyURL
        self.url = url
    }

    /** Import the last session once and leave the original available for rollback. */
    convenience init() {
        let support = URL.applicationSupportDirectory
        self.init(url: support.appending(path: "MyMacRack/Workspace-v1.plist"),
                  legacyURL: support.appending(path: "Tonebar/Workspace-v1.plist"))
    }

    /** Preserve an unreadable session before allowing the next save. */
    func load() throws -> Workspace? {
        let files = FileManager.default
        if !files.fileExists(atPath: url.path) {
            guard let legacyURL, files.fileExists(atPath: legacyURL.path) else {
                return nil
            }

            try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try files.copyItem(at: legacyURL, to: url)
        }

        let data = try Data(contentsOf: url)
        do {
            last = try PropertyListDecoder().decode(Workspace.self, from: data)
            return last
        } catch {
            try FileManager.default.copyItem(at: url, to: url.appendingPathExtension(UUID().uuidString + ".backup"))
            throw error
        }
    }

    /** Serialize the write with any pending autosaves and report failure before restarting. */
    func saveBeforeUpdate(_ value: Workspace) -> Bool {
        queue.sync {
            do {
                try write(value)
                return true
            } catch {
                return false
            }
        }
    }

    /** Only call from the workspace queue. */
    private func write(_ value: Workspace) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try PropertyListEncoder().encode(value)
        try data.write(to: url, options: .atomic)
        last = value
    }

    /** Flush pending disk writes on normal termination. */
    func save(_ value: Workspace, wait: Bool = false, onError: @escaping () -> Void) {
        queue.async {
            guard self.last != value else { return }
            do {
                try self.write(value)
            } catch {
                DispatchQueue.main.async { onError() }
            }
        }

        if wait {
            queue.sync {}
        }
    }
}
