import Foundation

@main enum AudioTests {
    static func main() {
        let speakers = AudioDevice(output: .speakers, object: 1, rate: 44_100, buffer: 256, volume: 0.5, isMuted: false)
        let phones = AudioDevice(output: .headphones, object: 2, rate: 48_000, buffer: 512, volume: 0.2, isMuted: false)
        let reconnected = AudioDevice(output: .headphones, object: 3, rate: 48_000, buffer: 512, volume: 0.2, isMuted: false)
        var restored = Selection(fixed: phones.output, restoring: true)
        precondition(restored.resolve([speakers, phones], current: 1, now: 0) == .restore(phones))
        precondition(restored.resolve([speakers, phones], current: 2, now: 1) == .use(phones))
        var waking = Selection(fixed: phones.output, restoring: true)
        precondition(waking.resolve([speakers], current: 1, now: 0) == .wait)
        precondition(waking.resolve([speakers, reconnected], current: 1, now: 4) == .restore(reconnected))
        precondition(waking.resolve([speakers, reconnected], current: 1, now: 6) == .restore(reconnected))
        precondition(waking.resolve([speakers, reconnected], current: 3, now: 7) == .use(reconnected))
        print("PASS wake waits for the fixed UID even when speakers become the default")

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
    }
}
