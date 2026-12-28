import AudioToolbox
import Foundation

@main enum AudioTests {
    static func main() throws {
        var permission = AudioSession.State()
        permission.isOn = true
        permission.applyCaptureAccess(.unknown)
        precondition(permission.isOn && !permission.captureDenied)
        permission.applyCaptureAccess(.denied)
        precondition(!permission.isOn && permission.captureDenied)
        permission.applyCaptureAccess(.allowed)
        precondition(!permission.isOn && !permission.captureDenied)
        permission.isOn = true
        permission.applyCaptureAccess(.allowed)
        precondition(permission.isOn && !permission.captureDenied)
        precondition(CaptureAccess(status: 0) == .allowed)
        precondition(CaptureAccess(status: 1) == .denied)
        precondition(CaptureAccess(status: 2) == .unknown)
        precondition(CaptureAccess(status: -1) == .unknown)
        print("PASS capture denial stops processing and granting access requires explicit restart")

        let watched = DeviceEvents.addresses.map(\.mSelector)
        precondition(!watched.contains(kAudioObjectPropertySelectorWildcard))
        precondition(!watched.contains(kAudioDevicePropertyDeviceIsRunning))
        precondition(!watched.contains(kAudioDeviceProcessorOverload))
        precondition(watched.contains(kAudioDevicePropertyNominalSampleRate))
        precondition(watched.contains(kAudioDevicePropertyBufferFrameSize))
        precondition(watched.contains(Devices.volume))
        precondition(watched.contains(Devices.mute))
        precondition(!watched.contains(kAudioDevicePropertyDeviceIsRunningSomewhere))
        var switching = Selection(fixed: .speakers)
        precondition(switching.decisionTime == nil)

        var processes: Set<AudioObjectID> = [10, 11]
        var playing: Set<AudioObjectID> = [10]
        var callbacks = [AudioObjectID: () -> Void]()
        var reads = 0
        var failed = false
        var missingOutputObserver = false
        let activity = OutputActivity(processes: { processes }, running: { id in
            reads += 1
            return failed ? nil : playing.contains(id)
        }, observe: { id, key, callback in
            if key == kAudioProcessPropertyIsRunningOutput {
                return missingOutputObserver ? nil : {}
            }

            precondition(key == kAudioProcessPropertyIsRunning || key == kAudioHardwarePropertyProcessObjectList)
            callbacks[id] = callback
            return { callbacks[id] = nil }
        })
        var starts = 0
        activity.onPlayback = { starts += 1 }
        activity.start()
        for _ in 0..<100 {
            precondition(activity.hasOutput)
        }
        precondition(reads == 2 && starts == 1)
        playing.insert(11)
        callbacks[11]?()
        playing.remove(10)
        callbacks[10]?()
        precondition(activity.hasOutput && reads == 4 && starts == 1)
        processes.remove(11)
        callbacks[Devices.system]?()
        precondition(!activity.hasOutput && callbacks[11] == nil)
        processes.insert(12)
        playing.insert(12)
        callbacks[Devices.system]?()
        precondition(activity.hasOutput && starts == 2)
        failed = true
        callbacks[12]?()
        precondition(activity.hasOutput && activity.needsRetry)
        failed = false
        playing.remove(12)
        activity.start()
        precondition(!activity.hasOutput && !activity.needsRetry)
        missingOutputObserver = true
        processes.insert(13)
        callbacks[Devices.system]?()
        precondition(activity.needsRetry)
        missingOutputObserver = false
        playing.insert(13)
        activity.start()
        precondition(activity.hasOutput && !activity.needsRetry)
        activity.stop()
        precondition(callbacks.isEmpty && !activity.hasOutput)
        print("PASS output activity follows client changes without repeated HAL reads")

        let speakers = AudioDevice(output: .speakers, object: 1, rate: 44_100, buffer: 256, volume: 0.5, isMuted: false)
        let phones = AudioDevice(output: .headphones, object: 2, rate: 48_000, buffer: 512, volume: 0.2, isMuted: false)
        let reconnected = AudioDevice(output: .headphones, object: 3, rate: 48_000, buffer: 512, volume: 0.2, isMuted: false)
        _ = switching.resolve([speakers, phones], current: 2, now: 1)
        precondition(switching.decisionTime == 2)
        _ = switching.resolve([speakers, phones], current: 2, now: 2)
        precondition(switching.decisionTime == nil)
        print("PASS device notifications and one-shot selection deadline")

        var restored = Selection(fixed: phones.output, restoring: true)
        precondition(restored.resolve([speakers, phones], current: 1, now: 0) == .restore(phones))
        precondition(restored.resolve([speakers, phones], current: 2, now: 1) == .use(phones))
        var waking = Selection(fixed: phones.output, restoring: true)
        precondition(waking.resolve([speakers], current: 1, now: 0) == .wait)
        precondition(waking.resolve([speakers, reconnected], current: 1, now: 4) == .restore(reconnected))
        precondition(waking.resolve([speakers, reconnected], current: 1, now: 6) == .restore(reconnected))
        precondition(waking.resolve([speakers, reconnected], current: 3, now: 7) == .use(reconnected))
        print("PASS wake waits for the fixed UID even when speakers become the default")

        for device in [speakers, phones, reconnected] {
            precondition(!Route.shouldPlay(activeID: nil, device: device, hasClient: false))
            precondition(Route.shouldPlay(activeID: nil, device: device, hasClient: true))
            precondition(Route.shouldPlay(activeID: device.object, device: device, hasClient: false))
        }
        precondition(!Route.shouldPlay(activeID: speakers.object, device: phones, hasClient: false))
        print("PASS idle wake and device changes wait for another Mac audio client")

        let route = Route()
        var original: SystemTap?
        try route.prepareCapture { original = $0 }
        try route.prepareCapture { precondition($0 === original) }
        route.sleep()
        route.sleep()
        var renewed: SystemTap?
        try route.prepareCapture { renewed = $0 }
        precondition(renewed != nil && renewed !== original)
        try route.prepareCapture { precondition($0 === renewed) }
        print("PASS capture is replaced once after sleep and reused between ordinary pauses")

        var fixed = Selection(fixed: .headphones)
        precondition(fixed.resolve([speakers, phones], current: 2, now: 0) == .use(phones))
        precondition(fixed.resolve([speakers, phones], current: 1, now: 1) == .wait)
        precondition(fixed.resolve([speakers], current: 1, now: 1.1) == .wait)
        precondition(fixed.resolve([speakers], current: 1, now: 30) == .wait)
        precondition(fixed.resolve([speakers, reconnected], current: 1, now: 31) == .restore(reconnected))
        precondition(fixed.resolve([speakers, reconnected], current: 3, now: 32) == .use(reconnected))
        precondition(fixed.resolve([speakers, reconnected], current: 1, now: 33) == .wait)
        precondition(fixed.resolve([speakers, reconnected], current: 1, now: 35) == .use(speakers))
        precondition(fixed.fixed == speakers.output)
        var automatic = Selection()
        precondition(automatic.resolve([], current: 0, now: 1) == .wait)
        precondition(automatic.resolve([phones], current: 2, now: 2) == .use(phones))
        precondition(automatic.resolve([speakers], current: 1, now: 3) == .use(speakers))
        print("PASS default, delayed disconnect, no fallback, UID restore, external selection")

        for steps in [8, 10, 16, 32, 127] {
            for percent in 0...100 {
                let target = Double(percent) / 100
                let rounded = Float((target * Double(steps)).rounded() / Double(steps))
                var position = VolumePosition(target, now: 0)
                precondition(position.resolve(0.5, now: 0.02) == target)
                precondition(position.resolve(Float(target), now: 0.1) == target)
                precondition(position.resolve(rounded, now: 0.5) == target)
                precondition(position.resolve(rounded, now: 60) == target)
                let external = rounded > 0.5 ? rounded - 0.01 : rounded + 0.01
                precondition(position.resolve(external, now: 61) == nil)
            }
        }

        var mismatch = VolumePosition(0.3, now: 0)
        precondition(mismatch.resolve(0.9, now: 0.5) == nil)
        var silent = VolumePosition(0, now: 0)
        precondition(silent.resolve(0.03, now: 0.5) == nil)
        print("PASS continuous slider, delayed rounding, external changes and rejected levels")

        var volume = SoftwareVolume()
        for data in [0x10a00, 0x10a01, 0x10b00, 0x70a00, 0x70a01, 0x70b00] {
            precondition(VolumeKey.handle(subtype: 8, data: data) { volume.apply($0) })
        }

        precondition(volume.level == 0.875 && volume.muted && volume.gain == 0)
        precondition(!VolumeKey.handle(subtype: 8, data: 0x100a00) { _ in preconditionFailure() })
        precondition(!VolumeKey.handle(subtype: 1, data: 0xa00) { _ in preconditionFailure() })
        let saved = [speakers.output.id: OutputState(software: volume), phones.output.id: OutputState()]
        let data = try! PropertyListEncoder().encode(saved)
        let loaded = try! PropertyListDecoder().decode([String: OutputState].self, from: data)
        precondition(loaded[speakers.output.id]?.software == volume && loaded[phones.output.id]?.software == nil)
        precondition(VolumeKey.handle(subtype: 8, data: 0xa00) { volume.apply($0) })
        precondition(!volume.muted && volume.level == 0.9375)
        volume.apply(.mute)
        volume.setLevel(0.5)
        precondition(!volume.muted && volume.gain == 0.25)
        for _ in 0..<20 {
            volume.apply(.down)
        }

        precondition(volume.gain == 0)
        print("PASS volume keys, repeats, mute, unrelated events and per-device persistence")

        var meter = MeterReading()
        meter.update(peak: 1, rms: 0.5, now: 0, hold: 2)
        meter.update(peak: 0.1, rms: 0.05, now: 0.05, hold: 2)
        precondition(meter.peak == -5 && meter.maximum == 0 && meter.held == 0)
        meter.update(peak: 0, rms: 0, now: 1.99, hold: 2)
        precondition(meter.held == 0 && meter.peak == -.infinity)
        meter.update(peak: 0, rms: 0, now: 2, hold: 2)
        precondition(meter.held == -.infinity && meter.maximum == 0)
        meter.update(peak: 1.25, rms: 0.5, now: 2.1, hold: 0)
        let clipped = meter.peak
        meter.update(peak: 0.25, rms: 0.2, now: 3, hold: 0)
        precondition(clipped > 0 && meter.maximum == clipped && meter.held == meter.peak)
        print("PASS immediate attack, timed release, two-second hold and independent peak maximum")
        checkSpectrum()
    }

    /** Read a bin-centered stereo tone through the same callbacks used by Core Audio. */
    private static func checkSpectrum() {
        let bridge = bridgeCreate()!
        defer { bridgeDestroy(bridge) }
        let context = UnsafeMutableRawPointer(bridge)
        let analyzer = SpectrumAnalyzer()!
        let rate = 48_000.0
        let frames = 512
        let frequency = rate * 10 / Double(frames)
        var input = (0..<frames).flatMap { frame -> [Float] in
            let sample = Float(0.5 * sin(2 * .pi * frequency * Double(frame) / rate))
            return [sample, -sample]
        }
        var output = [Float](repeating: 0, count: frames * 2)
        bridgeConfigure(bridge, rate, rate, UInt32(frames))
        bridgeVolume(bridge, 0.25)
        bridgeSetSpectrumFrames(bridge, UInt32(SPECTRUM_FRAMES))

        func capture() {
            input.withUnsafeMutableBytes { bytes in
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                    mNumberChannels: 2, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress
                ))
                bridgeCapture(0, nil, &list, nil, nil, nil, context)
            }
        }

        func render() {
            capture()
            output.withUnsafeMutableBytes { bytes in
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                    mNumberChannels: 2, mDataByteSize: UInt32(bytes.count), mData: bytes.baseAddress
                ))
                bridgeRender(context, nil, nil, 0, UInt32(frames), &list)
            }
        }

        for _ in 0..<3 { capture() }
        for _ in 0..<(Int(SPECTRUM_FRAMES) / frames) { render() }
        let bands = analyzer.read(from: bridge, rate: rate, now: 0)
        let peak = bands.indices.max { bands[$0] < bands[$1] }!
        let position = (Double(peak) + 0.5) / Double(SpectrumAnalyzer.BAND_COUNT)
        let measured = SpectrumAnalyzer.MIN_HZ * pow(SpectrumAnalyzer.MAX_HZ / SpectrumAnalyzer.MIN_HZ, position)
        precondition(abs(measured / frequency - 1) < 0.05 && abs(bands[peak] + 6.0206) < 0.15)
        precondition(abs(output.max()! - 0.125) < 0.0001)

        render()
        bridgeSetSpectrumFrames(bridge, 0)
        analyzer.reset()
        render()
        precondition(analyzer.read(from: bridge, rate: rate, now: 1).isEmpty)
        bridgeSetSpectrumFrames(bridge, UInt32(SPECTRUM_FRAMES))
        render()
        precondition(analyzer.read(from: bridge, rate: rate, now: 1.05).isEmpty)
        precondition(abs(output.max()! - 0.125) < 0.0001 && abs(bridgeRead(bridge).peak.0 - 0.5) < 0.0001)

        bridgeConfigure(bridge, rate, rate, UInt32(frames))
        for index in 0..<frames { input[index * 2 + 1] = 0 }
        for _ in 0..<3 { capture() }
        for _ in 0..<(Int(SPECTRUM_FRAMES) / frames) { render() }
        let mono = analyzer.read(from: bridge, rate: rate, now: 2)
        precondition(abs(mono.max()! + 9.0309) < 0.15)
        input = [Float](repeating: 0, count: frames * 2)
        for block in 1...22 {
            render()
            _ = analyzer.read(from: bridge, rate: rate, now: 2 + Double(block * frames) / rate)
        }

        let fading = analyzer.read(from: bridge, rate: rate, now: 2.25)
        precondition(!fading.isEmpty && fading.max()! < mono.max()!)
        render()
        precondition(analyzer.read(from: bridge, rate: rate, now: 4).isEmpty)
        bridgeSetMeterEnabled(bridge, false)
        for size in SpectrumAnalyzer.FFT_SIZES {
            let analyzer = SpectrumAnalyzer(frameCount: size)!
            bridgeSetSpectrumFrames(bridge, UInt32(size))
            bridgeConfigure(bridge, rate, rate, UInt32(frames))
            for index in 0..<frames {
                input[index * 2] = Float(0.5 * sin(2 * .pi * frequency * Double(index) / rate))
            }
            for _ in 0..<3 { capture() }
            for _ in 0..<(size / frames) { render() }
            let result = analyzer.read(from: bridge, rate: rate, now: 5)
            precondition(abs(result.max()! + 9.0309) < 0.15)
            precondition(bridgeRead(bridge).peak.0 == 0 && abs(output.max()! - 0.125) < 0.0001)
        }

        bridgeSetMeterEnabled(bridge, true)
        render()
        precondition(abs(bridgeRead(bridge).peak.0 - 0.5) < 0.0001)
        print("PASS all FFT sizes with meter disabled and re-enabled")
        print("PASS pre-volume spectrum retains opposite-phase stereo, rejects stale samples and preserves output and peak")
    }
}
