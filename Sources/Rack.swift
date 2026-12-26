import Foundation
import Observation

enum Theme: String, CaseIterable, Codable {
    case system = "System"
    case light = "Light"
    case black = "Black"

    var next: Theme {
        switch self {
        case .system: .light
        case .light: .black
        case .black: .system
        }
    }
}

enum GlobalBypassMode: Int, Codable {
    case dry = 1
    case undelayed = 2
}

struct Plugin: Hashable, Codable {
    let name: String
    let format: String
    var vendor = ""
    var path = ""
    var key = ""
    var categories: [String]?
    var favoriteID: String { key.isEmpty ? "preview:\(format):\(name)" : "\(format):\(key)" }
    var rawValue: String { vendor == "FabFilter" && !name.hasPrefix(vendor) ? "FabFilter " + name : name }
    var fields: [String: String] {
        ["name": name, "format": format, "vendor": vendor, "path": path, "key": key]
    }

    /** These RX 11 components use ARA clip access, which the stereo tap cannot provide. */
    var restriction: String? {
        switch (format, key) {
        case ("AU", "61756678724d4f31695a7470"), ("AU", "61756678725a5331695a7470"),
             ("VST3", "VlNUclpTMVJYIDExIFNwZQ=="):
            return "Unavailable for live system audio processing"
        default:
            return nil
        }
    }

    static let equalizer = Plugin(name: "FabFilter Pro-Q 4", format: "AU", vendor: "FabFilter", categories: ["EQ"])
    static let compressor = Plugin(name: "FabFilter Pro-C 3", format: "CLAP", vendor: "FabFilter", categories: ["compressor"])
    static let reverb = Plugin(name: "ValhallaSupermassive", format: "VST3", vendor: "Valhalla DSP", categories: ["Reverb"])
    static let filter = Plugin(name: "Low Pass Filter", format: "AU", categories: ["Filter"])
    static let allCases = [equalizer, compressor, reverb, filter]

    var parameters: [String] {
        switch self {
        case .equalizer: ["Frequency", "Gain", "Bandwidth"]
        case .compressor: ["Threshold", "Ratio", "Attack"]
        case .reverb: ["Delay", "Warp", "Feedback"]
        default: ["Cutoff", "Resonance"]
        }
    }
}

struct Effect: Identifiable, Equatable, Codable {
    var state: Data?
    var id = UUID()
    let plugin: Plugin
    var wet = 1.0
    var isBypassed = false
    var parameters = [0.35, 0.62, 0.45]

    /** Gives a pasted effect a separate editor and identity. */
    func duplicate() -> Self {
        var copy = self
        copy.id = UUID()
        return copy
    }
}

struct OutputState: Codable, Equatable {
    var isGlobal = true
    var effects = [Effect]()
    var software: SoftwareVolume?
    var volume = 0.68
    var isMuted = false
    var rate = 48_000
    var buffer = 256
}

enum SceneState: String, CaseIterable {
    case normal = "Ready"
    case permission = "Allow system audio access"
    case denied = "Audio access denied"
    case disconnected = "Waiting for device"
    case unsupported = "Sample rate unavailable"
    case missing = "Plug-in unavailable"
    case restarting = "Restarting effects"
    case failed = "Recovery stopped"
    case loading = "Loading effects"
    case clipping = "Clipping"

    var detail: String {
        switch self {
        case .permission: "Access is required to process audio."
        case .denied: "System audio is playing without effects."
        case .disconnected: "Muted until the selected output reconnects."
        case .unsupported: "The previous rate is still active."
        case .missing: "The selected effect could not load."
        case .restarting: "Muted while restoring the last saved chain."
        case .failed: "Muted after one unsuccessful restart."
        case .loading: "Preparing the current chain."
        case .normal, .clipping: ""
        }
    }
}

@Observable final class Rack {
    static let sample = [
        Effect(plugin: .equalizer),
        Effect(plugin: .compressor, wet: 0.72),
        Effect(plugin: .reverb, wet: 0.24)
    ]

    var outputs = Dictionary(uniqueKeysWithValues: Output.samples.map { ($0.id, OutputState()) })
    var session: AudioSession?
    var live = AudioSession.State()
    var levels = [MeterReading(), MeterReading()] {
        didSet {
            if levels[0].maximum != maxima[0] || levels[1].maximum != maxima[1] {
                maxima = levels.map(\.maximum)
            }
        }
    }
    private(set) var maxima = [-Double.infinity, -Double.infinity]
    private(set) var spectrum = [Float]()
    private(set) var spectrumLayers = [[Float]]()
    @ObservationIgnored private var recentSpectra = [[Float]]()
    private static let TRAIL_LAYERS = 6
    private static let TRAIL_INTERVAL = 0.19
    var hostFailed = false
    var hostLoading = false
    var unavailable = Set<UUID>()
    private var attemptedRecovery = false

    /** One automatic attempt per session. Only an explicit restart renews the allowance. */
    func startHost(manual: Bool = false) {
        guard let host else { return }
        if manual {
            attemptedRecovery = false
        }

        host.onLoading = { [weak self] in self?.hostLoading = $0 }
        host.onIssue = { [weak self] in self?.hostIssue = $0 }
        host.onUnavailable = { [weak self] in self?.unavailable = $0 }
        do {
            try host.start { [weak self] in
                guard let self else { return }
                self.hostLoading = false
                if self.attemptedRecovery {
                    self.hostFailed = true
                    return
                }

                self.attemptedRecovery = true
                self.hostIssue = "Restarting effects…"
                self.startHost()
            }
            hostFailed = false
            syncChain(retry: true)
        } catch {
            hostFailed = true
        }
    }

    /** Prioritize a failure that is holding playback in silence. */
    var failedEffect: Effect? {
        let failed = effects.filter { unavailable.contains($0.id) }
        return failed.first { !$0.isBypassed } ?? failed.first
    }

    var mutedByFailure: Bool {
        !isChainBypassed && !isAutoBypass && failedEffect?.isBypassed == false
    }

    var hostIssue: String?
    var host: ChainHost?
    var catalog = [Plugin]()
    var scanning = false
    var skipped = 0
    private static let FAVORITES_KEY = "favorite-plugin-ids"
    private(set) var favoritePluginIDs = Set(UserDefaults.standard.stringArray(forKey: FAVORITES_KEY) ?? [])

    func toggleFavorite(_ plugin: Plugin) {
        let id = plugin.favoriteID
        if favoritePluginIDs.remove(id) == nil {
            favoritePluginIDs.insert(id)
        }

        UserDefaults.standard.set(favoritePluginIDs.sorted(), forKey: Self.FAVORITES_KEY)
    }

    func scan() {
        guard !scanning else { return }
        scanning = true
        PluginCatalog.scan { [weak self] found, failures in
            self?.catalog = found
            self?.skipped = failures
            self?.scanning = false
        }
    }

    /** Send the active chain only after macOS confirms the output format. */
    func syncChain(retry: Bool = false) {
        guard !hostFailed else { return }
        host?.update(effects, rate: live.selected.map { Int($0.rate.rounded()) },
                     device: live.selected?.object, automatic: isAutoBypass,
                     bypass: isChainBypassed ? globalBypassMode : nil, audioEnabled: runsEffects, retry: retry)
    }

    var runsEffectsWithoutCapture = false
    var runsEffects: Bool { session == nil || live.isOn || runsEffectsWithoutCapture }

    func canOpenEditor(_ effect: Effect) -> Bool {
        runsEffects && !isChainBypassed && !effect.isBypassed && !unavailable.contains(effect.id)
    }

    private let volumeKeys = VolumeKeys()
    var keysUnavailable = false

    /** Stop swallowing system keys as soon as direct or hardware playback resumes. */
    func syncVolumeKeys() {
        guard live.usesSoftware, let uid = live.selected?.output.id else {
            volumeKeys.stop()
            keysUnavailable = false
            return
        }

        keysUnavailable = !volumeKeys.start { [weak self] key in
            self?.session?.press(key, for: uid)
        }
    }

    var switching = false
    var output = Output.speakers
    var followsSystem = true
    var isPinned = false
    var isPanelVisible = false {
        didSet { if oldValue != isPanelVisible { syncAnalyzers() } }
    }
    var theme = Theme.system
    var scene = SceneState.normal
    var isAutoBypass = false {
        didSet { syncChain() }
    }
    var globalBypassMode = GlobalBypassMode.dry {
        didSet { syncChain() }
    }
    var isChainBypassed = false {
        didSet { syncChain() }
    }
    var holdEnabled = true
    var holdSeconds = 2.0
    var rmsMilliseconds = MeterReading.DEFAULT_RMS_MS {
        didSet { session?.setWindow(rmsMilliseconds) }
    }
    var alwaysDarkAnalyzers = true
    var spectrumFirst = false
    var spectrumHeight = AnalyzerHeight.spectrum.normal
    var meterHeight = AnalyzerHeight.meter.normal
    var spectrumTrail = false {
        didSet {
            if !spectrumTrail {
                clearSpectrumTrail()
            }
        }
    }
    var showMeter = true {
        didSet {
            if oldValue != showMeter {
                session?.setMeterEnabled(showMeter)
                syncAnalyzers()
            }
        }
    }
    var spectrumSize = SpectrumAnalyzer.DEFAULT_SIZE {
        didSet {
            if oldValue != spectrumSize { syncAnalyzers() }
        }
    }
    var analyzerFPS = SpectrumAnalyzer.DEFAULT_FPS {
        didSet {
            if oldValue != analyzerFPS { syncAnalyzers() }
        }
    }
    var showSpectrum = true {
        didSet { if oldValue != showSpectrum { syncAnalyzers() } }
    }
    var isAnimating = true
    var copied = [Effect]()
    var presets = ["Music": sample, "Voice": Array(sample.prefix(2))]
    var shared = sample
    var saveIssue: String?
    var stateIssue: String?

    var device: OutputState {
        get { outputs[output.id] ?? OutputState() }
        set { outputs[output.id] = newValue }
    }

    /** Replace design fixtures with live data before displaying the panel. */
    func attach(_ session: AudioSession, saved: Workspace? = nil) {
        self.session = session
        output = .unavailable
        outputs = saved?.outputs ?? [:]
        shared = saved?.shared ?? []
        presets = saved?.presets ?? [:]
        copied = saved?.copied ?? []
        if let saved {
            host?.restorePositions(saved.editorPositions ?? [:])
            live.fixed = saved.fixed
            live.isOn = saved.enabled
            isPinned = saved.pinned
            isAutoBypass = saved.autoBypass
            globalBypassMode = saved.globalBypassMode ?? .dry
            holdEnabled = saved.holdEnabled
            holdSeconds = saved.holdSeconds
            rmsMilliseconds = saved.rms
            alwaysDarkAnalyzers = saved.alwaysDarkAnalyzers ?? true
            spectrumFirst = saved.spectrumFirst ?? false
            spectrumHeight = AnalyzerHeight.spectrum.clamped(saved.spectrumHeight)
            meterHeight = AnalyzerHeight.meter.clamped(saved.meterHeight)
            showMeter = saved.showMeter ?? true
            showSpectrum = saved.showSpectrum ?? true
            spectrumTrail = saved.spectrumTrail ?? false
            if let size = saved.spectrumSize, SpectrumAnalyzer.FFT_SIZES.contains(size) {
                spectrumSize = size
            }
            if let fps = saved.spectrumFPS, SpectrumAnalyzer.FRAME_RATES.contains(fps) {
                analyzerFPS = fps
            }
            theme = saved.theme
        }
        isAnimating = false
        host?.onMissingState = { [weak self] name in
            self?.stateIssue = name.map { "Could not save settings for " + $0 + "." }
        }
        session.onState = { [weak self] state in
            DispatchQueue.main.async { self?.apply(state) }
        }
        session.onLevels = { [weak self] levels in
            DispatchQueue.main.async { self?.measure(levels) }
        }
        session.setMeterEnabled(showMeter)
        session.setWindow(rmsMilliseconds)
        syncAnalyzers()
        session.monitor(saved: saved)
    }

    private var spectrumRequest = 0

    /** Sample the last 1.14 seconds of display data at the live refresh rate. */
    func updateSpectrum(_ bands: [Float]) {
        let countChanged = bands.count != spectrum.count
        if spectrum != bands { spectrum = bands }
        guard spectrumTrail else { return }

        let hasSignal = bands.contains { $0 > SpectrumAnalyzer.FLOOR_DB }
        if countChanged || !hasSignal { clearSpectrumTrail() }
        guard hasSignal else { return }

        let spacing = Double(analyzerFPS) * Self.TRAIL_INTERVAL
        let layers = (1...Self.TRAIL_LAYERS).compactMap { layer -> [Float]? in
            let delay = max(1, Int((Double(layer) * spacing).rounded()))
            let index = recentSpectra.count - delay
            return index >= 0 ? recentSpectra[index] : nil
        }
        if layers != spectrumLayers { spectrumLayers = layers }
        recentSpectra.append(bands)
        if recentSpectra.count > Int((Double(Self.TRAIL_LAYERS) * spacing).rounded()) {
            recentSpectra.removeFirst()
        }
    }

    /** Discard all readings when the graph resets or the trail is disabled. */
    private func clearSpectrumTrail() {
        recentSpectra.removeAll(keepingCapacity: true)
        if !spectrumLayers.isEmpty { spectrumLayers = [] }
    }

    /** Invalidate queued readings when the graph or panel goes away. */
    private func syncAnalyzers() {
        spectrumRequest += 1
        let request = spectrumRequest
        updateSpectrum([])
        let active = isPanelVisible && live.isOn && !live.waiting
        guard active && showSpectrum else {
            session?.setAnalyzers(fps: active && showMeter ? analyzerFPS : nil, size: spectrumSize, nil)
            return
        }

        session?.setAnalyzers(fps: analyzerFPS, size: spectrumSize) { [weak self] bands in
            DispatchQueue.main.async {
                guard let self, self.spectrumRequest == request else { return }
                self.updateSpectrum(bands)
            }
        }
    }

    private var pendingVolumeRevision: Int?

    /** Ignore queued reports for earlier points in the same drag. */
    func setVolume(_ value: Double) {
        device.volume = value
        let revision = (pendingVolumeRevision ?? live.volumeRevision) + 1
        pendingVolumeRevision = live.usesSoftware ? nil : revision
        session?.setVolume(value, for: output.id, revision: revision)
    }

    private func apply(_ state: AudioSession.State) {
        if state.volumeRevision == pendingVolumeRevision || live.selected?.object != state.selected?.object
            || live.selected?.output.id != state.selected?.output.id || state.software != nil {
            pendingVolumeRevision = nil
        }

        switching = false
        if !state.isOn || state.waiting || live.selected?.object != state.selected?.object {
            levels = [MeterReading(), MeterReading()]
        }

        let spectrumRouteChanged = live.isOn != state.isOn || live.waiting != state.waiting
            || live.selected?.object != state.selected?.object || live.selected?.rate != state.selected?.rate
        live = state
        if spectrumRouteChanged {
            syncAnalyzers()
        }

        syncVolumeKeys()
        followsSystem = state.fixed == nil
        output = state.selected?.output ?? state.fixed ?? .unavailable
        guard let selected = state.selected else {
            syncChain()
            return
        }
        var values = device
        values.rate = Int(selected.rate.rounded())
        values.buffer = Int(selected.buffer)
        if let software = state.software {
            values.software = software
            values.volume = software.level
            values.isMuted = software.muted
        } else {
            if pendingVolumeRevision == nil {
                values.volume = state.sliderPosition ?? Double(selected.volume ?? 1)
            }

            values.isMuted = selected.isMuted ?? false
        }
        device = values
        syncChain()
    }

    /** Reset both channels together without interrupting playback. */
    func resetMeters() {
        if let session {
            session.resetMeters()
        } else {
            measure(nil)
        }
    }

    /** A reset arrives after any readings already queued before the click. */
    private func measure(_ values: Levels?) {
        guard let values else {
            levels = [MeterReading(), MeterReading()]
            return
        }

        let now = ProcessInfo.processInfo.systemUptime
        let hold = holdEnabled ? holdSeconds : 0
        var readings = levels
        readings[0].update(peak: values.peak.0, rms: values.rms.0, now: now, hold: hold)
        readings[1].update(peak: values.peak.1, rms: values.rms.1, now: now, hold: hold)
        levels = readings
    }

    var effects: [Effect] {
        get { device.isGlobal ? shared : device.effects }
        set {
            if device.isGlobal {
                shared = newValue
            } else {
                device.effects = newValue
            }
            syncChain()
        }
    }

    var unavailableID: UUID? {
        guard scene == .missing else { return nil }
        return (effects.first { $0.plugin == .compressor } ?? effects.first)?.id
    }

    var isSilent: Bool {
        switch scene {
        case .normal, .unsupported, .clipping: false
        case .missing: !isAutoBypass
        default: true
        }
    }

    /** Insert one distinct instance and open only that instance after configuration. */
    func add(_ plugin: Plugin, openEditor: (Effect) -> Void) {
        guard plugin.restriction == nil else { return }
        let effect = Effect(plugin: plugin)
        effects.append(effect)
        openEditor(effect)
    }

    /** Freeze current editor changes before making an independent preset or clipboard copy. */
    func captureChain() -> [Effect] {
        host?.capture()
        return effects.map { host?.savedEffect($0) ?? $0 }
    }

    /** Updates only the destination chain, never the clipboard or source preset. */
    func insert(_ chain: [Effect], append: Bool = false) {
        effects = (append ? effects : []) + chain.map { $0.duplicate() }
        scene = .normal
    }

    /** Reorders a row by identity so duplicate plug-ins remain independent. */
    func move(_ id: UUID, by offset: Int) {
        guard let index = effects.firstIndex(where: { $0.id == id }) else { return }
        let target = min(effects.count - 1, max(0, index + offset))
        var reordered = effects
        reordered.insert(reordered.remove(at: index), at: target)
        effects = reordered
    }

    /** Applies an edit only while the matching instance is active. */
    func update(_ id: UUID, edit: (inout Effect) -> Void) {
        guard let index = effects.firstIndex(where: { $0.id == id }) else { return }
        edit(&effects[index])
    }
}
