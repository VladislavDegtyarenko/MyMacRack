import Foundation

@main enum RackTests {
    static func main() {
        let rack = Rack()
        let original = rack.effects
        let first = original[0].id
        rack.copied = original
        rack.device.volume = 0.21
        rack.output = .headphones
        precondition(rack.device.volume != 0.21)
        precondition(rack.effects[0].id == first)
        rack.update(first) { $0.wet = 0.9 }
        rack.device.isGlobal = false
        precondition(rack.effects.isEmpty)
        rack.insert(rack.copied)
        let local = rack.effects[0].id
        precondition(local != first && rack.effects[0].wet == 1)
        rack.insert(rack.copied, append: true)
        precondition(rack.effects.count == 6 && Set(rack.effects.map(\.id)).count == 6)
        rack.move(local, by: 2)
        precondition(rack.effects[2].id == local)
        rack.update(local) { $0.isBypassed = true }
        rack.output = .speakers
        precondition(rack.device.volume == 0.21 && rack.effects[0].wet == 0.9)
        precondition(!rack.effects[0].isBypassed)
        rack.output = .headphones
        precondition(!rack.device.isGlobal && rack.effects[2].isBypassed)
        rack.insert(rack.presets["Music"]!)
        precondition(rack.effects.count == 3 && rack.effects[0].wet == 1)
        rack.scene = .missing
        precondition(rack.isSilent && rack.unavailableID == rack.effects[1].id)
        rack.isAutoBypass = true
        precondition(!rack.isSilent)
        rack.scene = .disconnected
        precondition(rack.isSilent)
        print("PASS: routing, volume, copy, append, reorder, bypass, presets and warning states")
    }
}
