import Foundation

@main enum AudioTests {
    static func main() {
        let speakers = AudioDevice(output: .speakers, object: 1, rate: 44_100, buffer: 256, volume: 0.5, isMuted: false)
        let phones = AudioDevice(output: .headphones, object: 2, rate: 48_000, buffer: 512, volume: 0.2, isMuted: false)
        let reconnected = AudioDevice(output: .headphones, object: 3, rate: 48_000, buffer: 512, volume: 0.2, isMuted: false)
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

        var meter = MeterReading()
        meter.update(peak: 1, rms: 0.5, now: 0, hold: 2)
        meter.update(peak: 0, rms: 0, now: 1.99, hold: 2)
        precondition(meter.held == 0 && meter.peak == -.infinity)
        meter.update(peak: 0, rms: 0, now: 2, hold: 2)
        precondition(meter.held == -.infinity)
        print("PASS peak hold expires at two seconds")
    }
}
