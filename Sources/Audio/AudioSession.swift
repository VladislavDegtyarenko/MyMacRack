import CoreAudio
import Foundation

/** Serializes device changes, capture lifecycle and level sampling. */
final class AudioSession {
    struct State: Equatable {
        var devices = [AudioDevice]()
        var fixed: Output?
        var selected: AudioDevice?
        var software: SoftwareVolume?
        var volumeRevision = 0
        var sliderPosition: Double?
        var usesSoftware: Bool { isOn && !waiting && software != nil }
        var isOn = false
        var waiting = false
        var issue: String?
        private(set) var captureDenied = false

        mutating func applyCaptureAccess(_ access: CaptureAccess) {
            captureDenied = access == .denied
            if captureDenied {
                isOn = false
            }
        }
    }

    private let queue = DispatchQueue(label: "local.mymacrack.audio")
    private let route = Route()
    private lazy var activity = OutputActivity(queue: queue)

    private let hasTransport: Bool

    init(transport: UnsafeMutableRawPointer? = nil) {
        hasTransport = transport != nil
        route.connectHost(transport)
    }

    private var isSleeping = false
    private var timer: DispatchSourceTimer?
    private var state = State()
    private var selection = Selection()
    private var previousState: State?
    private var nextActivityRetry = 0.0
    private var nextRefresh = 0.0
    private lazy var deviceEvents = DeviceEvents(queue: queue) { [weak self] in
        self?.nextRefresh = 0
    }
    private var lastMisses: UInt64 = 0
    private var lateSince: TimeInterval?
    private let lateWarning = "The effect chain is too slow. Increase the buffer or remove an effect."
    private var capture = StreamMonitor()
    private var playback = StreamMonitor()
    private var lastInputActivity: UInt64 = 0
    private var inputActiveAt = 0.0
    private let idleSeconds: TimeInterval = 2
    private var restoreDeadline: TimeInterval?
    private var listeners = [AudioObjectPropertyAddress]()
    private lazy var listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
        self?.nextRefresh = 0
    }
    var onState: ((State) -> Void)?
    var onLevels: ((Levels?) -> Void)?
    private var meterEnabled = true
    private var analyzerTimer: DispatchSourceTimer?
    private var onSpectrum: (([Float]) -> Void)?

    private var volumePosition: VolumePosition?
    private var volumes = [String: SoftwareVolume]()
    private var savedFormats = [String: (rate: Int, buffer: Int)]()

    func monitor(saved: Workspace? = nil) {
        // Capture stays muted until the matching device and chain revision are approved.
        state.isOn = saved?.enabled == true && hasTransport
        selection = Selection(fixed: saved?.fixed, restoring: true)
        volumes = saved?.outputs.compactMapValues { $0.software } ?? [:]
        savedFormats = saved?.outputs.mapValues { ($0.rate, $0.buffer) } ?? [:]
        for key in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice] {
            var address = AudioObjectPropertyAddress(mSelector: key, mScope: kAudioObjectPropertyScopeGlobal, mElement: 0)
            if AudioObjectAddPropertyListenerBlock(Devices.system, &address, queue, listener) == noErr {
                listeners.append(address)
            }
        }

        queue.async {
            self.activity.onPlayback = { [weak self] in
                self?.nextRefresh = 0
            }
            self.activity.start()
        }

        let clock = DispatchSource.makeTimerSource(queue: queue)
        clock.schedule(deadline: .now(), repeating: .milliseconds(50))
        clock.setEventHandler { [weak self] in self?.tick() }
        timer = clock
        clock.resume()
    }

    func close() {
        timer?.cancel()

        let finished = DispatchSemaphore(value: 0)
        queue.async {
            self.analyzerTimer?.cancel()
            self.route.setSpectrumSize(nil)
            for var address in self.listeners {
                AudioObjectRemovePropertyListenerBlock(Devices.system, &address, self.queue, self.listener)
            }
            _ = self.deviceEvents.sync([])
            self.activity.stop()
            self.route.stop()
            finished.signal()
        }
        // A pending system privacy prompt may block the HAL. Do not deadlock Quit.
        _ = finished.wait(timeout: .now() + 2)
    }

    /** Keep the tap muting the direct path while the hardware goes away. */
    func sleep() {
        queue.async {
            guard !self.isSleeping else { return }
            self.isSleeping = true
            _ = self.deviceEvents.sync([])
            self.activity.stop()
            if self.state.isOn {
                self.route.sleep()
            }

            self.onLevels?(nil)
            self.onSpectrum?([])
        }
    }

    /** Rebind playback by UID even if macOS reuses the same device object. */
    func wake() {
        queue.async {
            guard self.isSleeping else { return }
            self.isSleeping = false
            self.activity.start()
            if self.state.isOn {
                self.selection = Selection(fixed: self.selection.fixed, restoring: true)
                self.restoreDeadline = nil
                self.lateSince = nil
            }

            self.refresh()
        }
    }

    /** Recheck after returning from System Settings without restarting playback automatically. */
    func checkCaptureAccess() {
        queue.async {
            guard self.state.captureDenied || self.route.capturing || self.route.isParked else { return }
            self.updateCaptureAccess(CaptureAccess.current())
            self.publish()
        }
    }

    private func updateCaptureAccess(_ access: CaptureAccess) {
        state.applyCaptureAccess(access)
        if state.captureDenied {
            route.stop()
            state.issue = nil
        }
    }

    func enable(_ enabled: Bool) {
        queue.async {
            self.state.issue = nil
            self.state.isOn = enabled
            if self.state.captureDenied {
                self.updateCaptureAccess(CaptureAccess.current())
            }

            if !enabled {
                self.route.stop()
            }

            self.previousState = nil
            self.refresh()
        }
    }

    /** Explicit choices also update the macOS default output. */
    func select(_ device: AudioDevice?) {
        queue.async {
            do {
                self.route.suspend()
                if let device {
                    try self.choose(device)
                }

                self.selection = Selection(fixed: device?.output)
                self.restoreDeadline = nil
                self.state.issue = nil
            } catch {
                self.state.issue = error.localizedDescription
            }

            self.refresh()
        }
    }

    private func choose(_ device: AudioDevice) throws {
        guard Devices.string(device.object, kAudioDevicePropertyDeviceUID) == device.output.id else {
            throw AudioFailure(message: "Output disconnected.")
        }

        if Devices.current != device.object {
            try Devices.write(Devices.system, kAudioHardwarePropertyDefaultOutputDevice, device.object)
        }
    }

    func setVolume(_ value: Double, for uid: String, revision: Int) {
        adjust(uid, revision: revision, software: { $0.setLevel(value) }) { [weak self] object in
            try Devices.write(object, Devices.volume, Float(value), scope: Devices.outputScope)
            self?.volumePosition = VolumePosition(value, now: ProcessInfo.processInfo.systemUptime)
        }
    }

    func setMuted(_ value: Bool, for uid: String) {
        adjust(uid, software: { $0.muted = value }) {
            try Devices.write($0, Devices.mute, UInt32(value ? 1 : 0), scope: Devices.outputScope)
        }
    }

    func press(_ key: VolumeKey, for uid: String) {
        adjust(uid, software: { $0.apply(key) }, write: nil)
    }

    /** Avoid applying a pending slider event to a newly selected output. */
    private func adjust(_ uid: String, revision: Int? = nil, software: @escaping (inout SoftwareVolume) -> Void,
                        write: ((AudioObjectID) throws -> Void)?) {
        queue.async {
            if let revision {
                self.state.volumeRevision = revision
                self.volumePosition = nil
                self.nextRefresh = 0
            }

            guard let device = self.state.selected, device.output.id == uid, device.object == Devices.current else {
                return
            }

            if var value = self.state.software {
                guard self.state.usesSoftware else { return }
                software(&value)
                self.volumes[uid] = value
                self.state.software = value
                self.route.setGain(value.gain)
                self.publish()
                return
            }

            guard let write else { return }
            do {
                try write(device.object)
                self.state.issue = nil
            } catch {
                self.state.issue = error.localizedDescription
            }

            self.previousState = nil
            self.nextRefresh = 0
        }
    }

    func setFormat(rate: Bool, value: Int, for uid: String) {
        queue.async {
            guard !self.isSleeping, let selected = self.state.selected, selected.output.id == uid else { return }
            let previous = rate ? Int(selected.rate) : Int(selected.buffer)
            guard value != previous, (rate ? selected.rates : selected.buffers).contains(value) else { return }
            self.route.fadeAndSuspend()
            do {
                try Devices.applyFormat(selected, rate: rate, value: value)
                if self.state.isOn {
                    guard let updated = Devices.list().first(where: { $0.output.id == uid }),
                          Devices.current == updated.object else { throw AudioFailure(message: "Output changed.") }
                    try self.route.connect(updated, hasClient: self.activity.hasOutput, gain: self.softwareVolume(updated)?.gain ?? 1)
                    self.resetStreamMonitors()
                }

                self.state.issue = nil
            } catch CaptureAccess.denied {
                self.updateCaptureAccess(.denied)
            } catch {
                try? Devices.applyFormat(selected, rate: rate, value: previous)
                self.state.issue = error.localizedDescription
            }

            self.refresh()
        }
    }

    func setWindow(_ milliseconds: Double) {
        queue.async { self.route.rmsMilliseconds = milliseconds }
    }

    func setMeterEnabled(_ enabled: Bool) {
        queue.async {
            guard self.meterEnabled != enabled else { return }
            self.meterEnabled = enabled
            self.route.setMeterEnabled(enabled)
            self.onLevels?(nil)
        }
    }

    /** Sample both displays together. Device monitoring stays at its own rate. */
    func setAnalyzers(fps: Int?, size: Int, _ onSample: (([Float]) -> Void)?) {
        queue.async {
            self.analyzerTimer?.cancel()
            self.analyzerTimer = nil
            self.onSpectrum = onSample
            self.route.setSpectrumSize(onSample == nil ? nil : size)
            guard let fps else { return }

            let timer = DispatchSource.makeTimerSource(queue: self.queue)
            timer.schedule(deadline: .now(), repeating: 1.0 / Double(fps), leeway: .milliseconds(1))
            timer.setEventHandler { [weak self] in
                guard let self, !self.isSleeping, self.state.isOn, !self.state.waiting, !self.route.isParked else { return }
                if self.meterEnabled {
                    self.onLevels?(self.route.levels())
                }
                onSample?(self.route.readSpectrum(at: ProcessInfo.processInfo.systemUptime))
            }
            self.analyzerTimer = timer
            timer.resume()
        }
    }

    /** Order the reset with meter polling so pre-click peaks cannot reappear. */
    func resetMeters() {
        queue.async {
            self.route.resetMeters()
            self.onLevels?(nil)
        }
    }

    /** Reuse the saved attenuation only for a fixed-volume destination. */
    private func softwareVolume(_ device: AudioDevice) -> SoftwareVolume? {
        guard device.volume == nil else { return nil }
        return volumes[device.output.id] ?? SoftwareVolume()
    }

    private func refresh() {
        guard !isSleeping else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let ids = Devices.objects(Devices.system, kAudioHardwarePropertyDevices)
        let watching = deviceEvents.sync(Set(ids))
        state.devices = Devices.list(ids)
        let currentID = Devices.current
        let resolved = state.devices.contains { $0.object == currentID }
        nextRefresh = watching && listeners.count == 2 && resolved ? .infinity : now + 2
        let action = selection.resolve(state.devices, current: currentID, now: now)
        state.fixed = selection.fixed
        state.waiting = true
        let previousOutput = state.selected
        state.selected = nil
        state.software = nil
        do {
            switch action {
            case .wait:
                try route.waitForOutput(muteDirect: state.isOn && state.fixed != nil)
                restoreDeadline = nil
            case .restore(let device):
                // Changing the default alone can pull idle headphones away from a phone.
                if device.isBluetooth, restoreDeadline == nil,
                   !activity.hasOutput {
                    // Keep the device selectable for retry even if capture access is denied.
                    state.selected = device
                    state.waiting = false
                    if state.isOn {
                        try route.park()
                    }

                    break
                }

                try route.waitForOutput(muteDirect: state.isOn)
                if let restoreDeadline {
                    if now >= restoreDeadline {
                        state.issue = "Cannot restore the selected output. Select it again to retry."
                    }
                } else {
                    restoreDeadline = now + 3
                    try choose(device)
                }
            case .use(var device):
                if let format = savedFormats.removeValue(forKey: device.output.id) {
                    do {
                        if device.rates.contains(format.rate), Int(device.rate) != format.rate {
                            try Devices.applyFormat(device, rate: true, value: format.rate)
                        }

                        if device.buffers.contains(format.buffer), Int(device.buffer) != format.buffer {
                            try Devices.applyFormat(device, rate: false, value: format.buffer)
                        }
                    } catch {
                        state.issue = error.localizedDescription
                    }

                    guard let current = Devices.list().first(where: { $0.output.id == device.output.id }),
                          current.object == Devices.current else {
                        nextRefresh = 0
                        return
                    }
                    device = current
                }

                if restoreDeadline != nil {
                    state.issue = nil
                }

                restoreDeadline = nil
                state.selected = device
                state.software = softwareVolume(device)
                state.waiting = false
                if state.isOn, try route.connect(device, hasClient: activity.hasOutput, gain: state.software?.gain ?? 1) {
                    // Start the watchdog after the system permission dialog has closed.
                    resetStreamMonitors()
                }
            }
        } catch CaptureAccess.denied {
            updateCaptureAccess(.denied)
        } catch {
            if route.capturing && selection.fixed != nil && (state.waiting || state.selected?.object != Devices.current) {
                state.waiting = true
                nextRefresh = min(nextRefresh, now + 2)
                state.issue = "Output paused. \(error.localizedDescription)"
            } else {
                fail(error.localizedDescription)
            }
        }

        state.sliderPosition = nil
        if let selected = state.selected, let reading = selected.volume,
           previousOutput?.object == selected.object, previousOutput?.output.id == selected.output.id {
            state.sliderPosition = volumePosition?.resolve(reading, now: now)
        }

        if state.sliderPosition == nil {
            volumePosition = nil
        }

        for deadline in [selection.decisionTime, restoreDeadline, volumePosition?.confirmationTime] {
            if let deadline, deadline > now {
                nextRefresh = min(nextRefresh, deadline)
            }
        }

        publish()
    }

    /** Release the direct path if initialization fails or the callbacks stall. */
    private func fail(_ message: String) {
        route.stop()
        state.isOn = false
        state.issue = message
    }

    private func publish() {
        guard previousState != state else { return }
        previousState = state
        onState?(state)
    }

    private func resetStreamMonitors() {
        capture = StreamMonitor()
        playback = StreamMonitor()
        lastInputActivity = route.stats().inputActivity
        inputActiveAt = ProcessInfo.processInfo.systemUptime
    }

    private func tick() {
        guard !isSleeping else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if activity.needsRetry && now >= nextActivityRetry {
            nextActivityRetry = now + 1
            activity.start()
        }

        if now >= nextRefresh {
            refresh()
        }

        guard state.isOn, !state.waiting, route.capturing else {
            return
        }

        // Keep peak history while the panel is closed.
        let trackHiddenMeter = meterEnabled && analyzerTimer == nil
        let levels = trackHiddenMeter ? route.levels() : route.stats()
        let inputStalled = capture.stalled(levels.captured, at: now)
        let outputStalled = playback.stalled(levels.rendered, at: now)
        if levels.invalidLayout || inputStalled || outputStalled {
            if state.fixed != nil && state.selected?.object != Devices.current {
                refresh()
                return
            }

            if levels.invalidLayout {
                fail("Unsupported stereo buffer layout.")
            } else {
                fail(inputStalled ? "No input. Check System Audio Recording access." : "Output is not responding.")
            }

            publish()
            return
        }

        if state.selected != nil {
            if levels.inputActivity != lastInputActivity {
                lastInputActivity = levels.inputActivity
                inputActiveAt = now
            } else if now - inputActiveAt >= idleSeconds, !activity.hasOutput {
                do {
                    try route.park()
                    onLevels?(nil)
                    onSpectrum?([])
                    return
                } catch {
                    inputActiveAt = now
                }
            }
        }

        if levels.misses > lastMisses {
            lateSince = lateSince ?? now
            if now - (lateSince ?? now) > 0.6 && state.issue == nil {
                state.issue = lateWarning
                publish()
            }
        } else {
            lateSince = nil
            if state.issue == lateWarning {
                state.issue = nil
                publish()
            }
        }

        lastMisses = levels.misses
        if trackHiddenMeter {
            onLevels?(levels)
        }
    }

    /** Check the real tap and the paused bridge during the cold-start diagnostic. */
    func isWaitingWithTap() -> Bool {
        queue.sync {
            let stats = route.levels()
            return state.isOn && state.waiting && state.selected == nil
                && route.capturing && stats.captured == 0 && stats.rendered == 0
        }
    }

    /** Print only aggregate counters at the end of an explicit audio check. */
    func printDiagnostics() {
        queue.async {
            let stats = self.route.levels()
            print("Tap Hz", self.route.inputRate, "input frames", stats.captured, "output frames", stats.rendered,
                  "underruns", stats.underruns, "overruns", stats.overruns, "missed replies", stats.misses)
            fflush(stdout)
        }
    }

    private struct StreamMonitor {
        var frames: UInt64 = 0
        var progressedAt = ProcessInfo.processInfo.systemUptime

        /** Only measure time since the last frame for this direction. */
        mutating func stalled(_ count: UInt64, at now: TimeInterval) -> Bool {
            if frames != count {
                frames = count
                progressedAt = now
            }

            return now - progressedAt > 3
        }
    }
}
