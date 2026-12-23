import CoreAudio
import Foundation

/** All changes to the route run on one control queue, outside both audio callbacks. */
final class Route {
    private var tap = SystemTap()
    private var renewCapture = false
    private let output = Playback()
    private let bridge = bridgeCreate()!
    private var spectrum: SpectrumAnalyzer?
    private var activeID: AudioObjectID?
    private(set) var inputRate = 0.0
    private var outputRate = 0.0
    var rmsMilliseconds = MeterReading.DEFAULT_RMS_MS {
        didSet { applyWindow() }
    }
    private var blockSize: UInt32 = 0
    private(set) var capturing = false
    private(set) var isParked = false

    /** An existing stream can drain effect tails. Only another app can start a new one. */
    static func shouldPlay(activeID: AudioObjectID?, device: AudioDevice,
                           hasClient: @autoclosure () -> Bool) -> Bool {
        activeID == device.object || hasClient()
    }

    func setGain(_ gain: Float) {
        bridgeVolume(bridge, gain)
    }

    func connectHost(_ memory: UnsafeMutableRawPointer?) {
        bridgeConnect(bridge, memory)
    }

    /** Give the output time to render the fade before changing the device format. */
    func fadeAndSuspend() {
        guard activeID != nil else { return }
        bridgeFadeOut(bridge)
        Thread.sleep(forTimeInterval: 0.01 + 2 * Double(blockSize) / outputRate)
        suspend()
    }

    /** Stop only playback while waiting for the same device to reconnect. */
    func suspend() {
        isParked = false
        guard activeID != nil else { return }
        output.stop()
        bridgeSuspend(bridge)
        spectrum?.reset()
        activeID = nil
    }

    /** Even a parked tap can retain the capture clock from before sleep. */
    func sleep() {
        renewCapture = true
        guard capturing else { return }
        do {
            try park()
        } catch {
            suspend()
        }
    }

    /** Keep direct audio muted until the replacement owns the mute. */
    func prepareCapture(_ prepare: (SystemTap) throws -> Void) throws {
        if renewCapture {
            let replacement = SystemTap()
            try prepare(replacement)
            if capturing {
                try tap.pause()
                capturing = false
            }

            tap.stop()
            tap = replacement
            renewCapture = false
        } else if !capturing {
            try prepare(tap)
        }
    }

    /** Release playback and capture I/O while the tap keeps direct playback muted. */
    func park() throws {
        guard !isParked else { return }
        if capturing {
            try tap.pause()
            capturing = false
        } else {
            try tap.prepare(bridge: bridge)
        }

        suspend()
        isParked = true
    }

    /** Suppress direct playback even when the saved device is absent at launch. */
    func waitForOutput(muteDirect: Bool) throws {
        suspend()
        guard muteDirect, !capturing else { return }

        // The bridge starts paused and discards input until connect configures playback.
        do {
            try tap.prepare(bridge: bridge)
            try tap.start()
            capturing = true
        } catch {
            tap.stop()
            throw error
        }
    }

    /** Keep the direct signal muted while waiting for an application to open this output. */
    @discardableResult func connect(_ device: AudioDevice, gain: Float = 1) throws -> Bool {
        if !Self.shouldPlay(activeID: activeID, device: device, hasClient: Devices.hasOtherOutput(on: device.object)) {
            try park()
            return false
        }

        if activeID == device.object, outputRate == device.rate,
           blockSize == device.buffer, tap.rate == inputRate {
            setGain(gain)
            return false
        }

        suspend()
        do {
            try output.prepare(device, bridge: bridge)
            try prepareCapture { try $0.prepare(bridge: bridge) }

            guard let rate = tap.rate, rate.isFinite, rate > 0, device.rate.isFinite, device.rate > 0,
                  (0.125...8.0).contains(rate / device.rate), max(tap.buffer, device.buffer) <= 8192 else {
                throw AudioFailure(message: "Unsupported capture or output format.")
            }

            inputRate = rate
            outputRate = device.rate
            blockSize = device.buffer
            setGain(gain)
            bridgeDevice(bridge, device.object)
            bridgeConfigure(bridge, rate, device.rate, max(tap.buffer, device.buffer))
            applyWindow()
            try output.start()
            if !capturing {
                try tap.start()
                capturing = true
            }

            activeID = device.object
            return true
        } catch {
            output.stop()
            bridgeSuspend(bridge)
            if !capturing {
                tap.stop()
            }

            throw error
        }
    }

    /** Apply the window before the first block and whenever the rate or duration changes. */
    private func applyWindow() {
        let frames = min(960_000, max(1, outputRate * rmsMilliseconds / 1000))
        bridgeSetWindow(bridge, UInt32(frames.rounded()))
    }

    /** Discard only the meter history on the next render block. */
    func resetMeters() {
        bridgeResetMeters(bridge)
    }

    /** Consume peaks and counters without copying audio to the control thread. */
    func stats() -> Levels {
        bridgeStats(bridge)
    }

    func levels() -> Levels {
        bridgeRead(bridge)
    }

    func setMeterEnabled(_ enabled: Bool) {
        bridgeSetMeterEnabled(bridge, enabled)
    }

    func setSpectrumSize(_ size: Int?) {
        guard spectrum?.frameCount != size else { return }
        spectrum = size.flatMap { SpectrumAnalyzer(frameCount: $0) }
        bridgeSetSpectrumFrames(bridge, UInt32(spectrum?.frameCount ?? 0))
    }

    func readSpectrum(at now: TimeInterval) -> [Float] {
        guard activeID != nil, let spectrum else { return [] }
        return spectrum.read(from: bridge, rate: outputRate, now: now)
    }

    /** Stop the renderer before releasing macOS's direct playback path. */
    func stop() {
        output.stop()
        bridgeSuspend(bridge)
        spectrum?.reset()
        activeID = nil
        isParked = false
        tap.stop()
        renewCapture = false
        capturing = false
    }

    deinit {
        stop()
        bridgeDestroy(bridge)
    }
}
