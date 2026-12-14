import Foundation

@main enum RackTests {
    static func main() {
        let rack = Rack()
        precondition(rack.theme == .system)
        precondition(Theme.system.next == .light && Theme.light.next == .black && Theme.black.next == .system)
        for count in 1...12 {
            for source in 0..<count {
                for target in 0..<count {
                    let drag = RowDrag(source: source, translation: CGFloat(target - source) * 78, height: 78, count: count)
                    var expected = Array(0..<count)
                    expected.insert(expected.remove(at: source), at: target)
                    for (slot, index) in expected.enumerated() {
                        precondition((source == index ? drag.destination : drag.slot(for: index)) == slot)
                    }
                }
            }
        }
        precondition(RowDrag(source: 1, translation: 38, height: 78, count: 3).destination == 1)
        precondition(RowDrag(source: 1, translation: -40, height: 78, count: 3).destination == 0)
        precondition(RowDrag(source: 1, translation: 8_000, height: 78, count: 3).position == 156)
        precondition(RowDrag(source: 1, translation: -8_000, height: 78, count: 3).position == 0)
        print("PASS: theme cycle, reorder previews, half-row thresholds and edge clamping")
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
