import Foundation

@main enum RackTests {
    /** Round-trip two independent instances and the inactive device chain through a new store. */
    static func checkPersistence() throws {
        let rack = Rack()
        rack.effects = [Effect(state: Data([1, 2]), plugin: .equalizer, wet: 0.3),
                        Effect(state: Data([3, 4]), plugin: .equalizer, isBypassed: true)]
        rack.copied = rack.captureChain()
        rack.presets["Night"] = rack.copied
        rack.device.isGlobal = false
        rack.insert(rack.copied)
        rack.effects[0].state = Data([5])
        rack.live.fixed = rack.output
        rack.live.isOn = true
        rack.isPinned = true
        rack.rmsMilliseconds = 850
        rack.theme = .black
        rack.holdEnabled = false
        rack.holdSeconds = 4.5
        rack.showSpectrum = false
        rack.analyzerFPS = 120
        rack.alwaysDarkAnalyzers = false
        rack.spectrumSize = 4096
        rack.spectrumFirst = true
        rack.showMeter = false
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let store = WorkspaceStore(url: file)
        store.save(Workspace(rack)) { preconditionFailure("Cannot save") }
        rack.effects.reverse()
        let final = Workspace(rack)
        store.save(final, wait: true) { preconditionFailure("Cannot flush") }
        let loaded = try WorkspaceStore(url: file).load()
        precondition(loaded == final)
        precondition(loaded?.spectrumFirst == true)
        precondition(loaded?.alwaysDarkAnalyzers == false)
        precondition(loaded?.showSpectrum == false && loaded?.spectrumFPS == 120)
        precondition(loaded?.spectrumSize == 4096 && loaded?.showMeter == false)
        var legacy = final
        legacy.alwaysDarkAnalyzers = nil
        legacy.showSpectrum = nil
        legacy.spectrumFPS = nil
        legacy.spectrumSize = nil
        legacy.spectrumFirst = nil
        legacy.showMeter = nil
        let legacyData = try PropertyListEncoder().encode(legacy)
        let legacyWorkspace = try PropertyListDecoder().decode(Workspace.self, from: legacyData)
        precondition(legacyWorkspace.spectrumFirst == nil)
        precondition(legacyWorkspace.showSpectrum == nil && legacyWorkspace.alwaysDarkAnalyzers == nil)
        precondition(store.saveBeforeUpdate(final))
        let invalid = WorkspaceStore(url: file.appendingPathComponent("unwritable.plist"))
        precondition(!invalid.saveBeforeUpdate(final))
        precondition(loaded?.shared.first?.state == Data([1, 2]))
        precondition(loaded?.outputs[rack.output.id]?.effects.last?.state == Data([5]))
        precondition(loaded?.presets["Night"]?.first?.state == Data([1, 2]))
        let folder = file.appendingPathExtension("migration")
        defer { try? FileManager.default.removeItem(at: folder) }
        let target = folder.appendingPathComponent("Workspace-v1.plist")
        let migrated = WorkspaceStore(url: target, legacyURL: file)
        let imported = try migrated.load()
        precondition(imported == final)
        precondition(FileManager.default.contentsEqual(atPath: file.path, andPath: target.path))
        var edited = final
        edited.rms = 1234
        migrated.save(edited, wait: true) { preconditionFailure("Cannot save migrated workspace") }
        let reopened = try WorkspaceStore(url: target, legacyURL: file).load()
        let original = try WorkspaceStore(url: file).load()
        precondition(reopened == edited && original == final)
        print("PASS one-time migration, original session preserved")
        print("PASS independent snapshots, presets, clipboard, settings and ordered writes")
    }

    static func main() throws {
        try checkPersistence()
        let testRack = Rack()
        precondition(testRack.rmsMilliseconds == 700)
        testRack.levels[0].update(peak: 1, rms: 0.5, now: 1, hold: 2)
        testRack.levels[1].update(peak: 0.5, rms: 0.2, now: 1, hold: 2)
        precondition(testRack.levels[0].maximum > testRack.levels[1].maximum)
        testRack.resetMeters()
        for channel in testRack.levels {
            precondition(channel.maximum == -.infinity && channel.held == -.infinity)
            precondition(channel.rms == -.infinity && channel.peak == -.infinity)
        }
        print("PASS default 700 ms and stereo meter reset")
        testRack.effects = []
        var opened = [UUID]()
        for _ in 0..<2 {
            testRack.add(.equalizer) { opened.append($0.id) }
        }
        precondition(opened == testRack.effects.map(\.id) && Set(opened).count == 2)
        let ara = Plugin(name: "RX 11 Music Rebalance", format: "AU", key: "61756678724d4f31695a7470")
        testRack.add(ara) { _ in preconditionFailure("ARA must not open") }
        precondition(testRack.effects.count == 2 && ara.restriction == "Unavailable for live system audio processing")
        precondition(Plugin(name: "RX 11 Voice De-noise", format: "AU", key: "61756678725a4431695a7470").restriction == nil)
        print("PASS open-on-add identity, duplicates and RX eligibility")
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
