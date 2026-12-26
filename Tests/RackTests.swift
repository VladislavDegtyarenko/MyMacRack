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
        let effects = rack.effects
        rack.isChainBypassed = true
        precondition(rack.effects == effects)
        rack.isChainBypassed = false
        precondition(rack.effects == effects)
        rack.live.fixed = rack.output
        rack.live.isOn = true
        rack.isPinned = true
        rack.globalBypassMode = .undelayed
        rack.rmsMilliseconds = 850
        rack.theme = .black
        rack.holdEnabled = false
        rack.holdSeconds = 4.5
        rack.showSpectrum = false
        rack.spectrumTrail = true
        rack.analyzerFPS = 120
        rack.alwaysDarkAnalyzers = false
        rack.spectrumSize = 4096
        rack.spectrumFirst = true
        rack.spectrumHeight = 137
        rack.meterHeight = 53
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
        precondition(loaded?.spectrumHeight == 137 && loaded?.meterHeight == 53)
        precondition(loaded?.alwaysDarkAnalyzers == false)
        precondition(loaded?.showSpectrum == false && loaded?.spectrumFPS == 120)
        precondition(loaded?.spectrumTrail == true)
        precondition(loaded?.spectrumSize == 4096 && loaded?.showMeter == false)
        precondition(loaded?.globalBypassMode == .undelayed)
        var legacy = final
        legacy.globalBypassMode = nil
        legacy.alwaysDarkAnalyzers = nil
        legacy.showSpectrum = nil
        legacy.spectrumTrail = nil
        legacy.spectrumFPS = nil
        legacy.spectrumSize = nil
        legacy.spectrumFirst = nil
        legacy.spectrumHeight = nil
        legacy.meterHeight = nil
        legacy.showMeter = nil
        let legacyData = try PropertyListEncoder().encode(legacy)
        let legacyWorkspace = try PropertyListDecoder().decode(Workspace.self, from: legacyData)
        precondition(legacyWorkspace.spectrumFirst == nil)
        precondition(AnalyzerHeight.spectrum.clamped(legacyWorkspace.spectrumHeight) == 106)
        precondition(AnalyzerHeight.meter.clamped(legacyWorkspace.meterHeight) == 48)
        for sizes in [AnalyzerHeight.spectrum, .meter] {
            precondition(sizes.clamped(Int.min) == sizes.compact)
            precondition(sizes.clamped(Int.max) == sizes.extraLarge)
            precondition(sizes.clamped(sizes.normal + 1) == sizes.normal + 1)
        }
        precondition(legacyWorkspace.spectrumTrail == nil && !Rack().spectrumTrail)
        precondition(legacyWorkspace.showSpectrum == nil && legacyWorkspace.alwaysDarkAnalyzers == nil)
        precondition(legacyWorkspace.globalBypassMode == nil && Rack().globalBypassMode == .dry)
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

    /** Keep old catalog entries readable and group same-name variants using their own metadata. */
    static func checkPluginGrouping() throws {
        let legacy = Data(#"{"name":"Echo","format":"AU","vendor":"","key":"au-id","path":""}"#.utf8)
        let au = try JSONDecoder().decode(Plugin.self, from: legacy)
        let clap = Plugin(name: "Echo", format: "CLAP", vendor: "Example", key: "shared-id",
                          categories: ["audio-effect", "delay", "stereo"])
        let vst = Plugin(name: "Echo", format: "VST3", vendor: "Example", path: "/old/Echo.vst3",
                         key: "shared-id", categories: ["Fx", "Delay"])
        let moved = Plugin(name: "Echo 2", format: "VST3", vendor: "Example", path: "/new/Echo.vst3",
                           key: "shared-id", categories: ["Fx", "Reverb"])
        let plugins = [au, clap, vst]
        precondition(Set(plugins.map(\.favoriteID)).count == plugins.count)
        precondition(vst.favoriteID == moved.favoriteID)
        let flat = PluginGrouping.none.sections(for: plugins)
        precondition(flat.count == 1 && flat[0].title == nil && flat[0].plugins == plugins)
        let vendors = PluginGrouping.vendor.sections(for: plugins)
        precondition(vendors.map(\.title) == ["Example", "Unknown Vendor"])
        precondition(vendors.map(\.plugins) == [[clap, vst], [au]])
        let types = PluginGrouping.effectType.sections(for: plugins)
        precondition(types.map(\.title) == ["Delay", "Uncategorized"])
        precondition(types.map(\.plugins) == [[clap, vst], [au]])
        precondition(PluginGrouping.effectType.sections(for: []).isEmpty)
        print("PASS plug-in grouping, legacy metadata and stable format-specific favorite identities")
    }

    /** Check the age of all six layers at every supported refresh rate. */
    static func checkTrail() {
        let rack = Rack()
        rack.updateSpectrum([-24, -12])
        rack.updateSpectrum([-36, -8])
        precondition(rack.spectrumLayers.isEmpty)

        for fps in SpectrumAnalyzer.FRAME_RATES {
            rack.analyzerFPS = fps
            precondition(rack.spectrumLayers.isEmpty)
            rack.spectrumTrail = true
            for frame in 0...(2 * fps) {
                rack.updateSpectrum([-Float(frame) / Float(fps), -8])
            }
            precondition(rack.spectrum == [-2, -8] && rack.spectrumLayers.count == 6)
            for (index, layer) in rack.spectrumLayers.enumerated() {
                let age = layer[0] + 2
                precondition(abs(age - 0.19 * Float(index + 1)) <= 0.501 / Float(fps))
            }
        }

        rack.spectrumTrail = false
        precondition(rack.spectrumLayers.isEmpty && rack.spectrum == [-2, -8])
        rack.spectrumTrail = true
        rack.updateSpectrum([-56, -48])
        precondition(rack.spectrumLayers.isEmpty)
        rack.analyzerFPS = 5
        rack.updateSpectrum([-32, -40])
        rack.updateSpectrum([-42, -20])
        precondition(rack.spectrumLayers == [[-32, -40]])
        rack.updateSpectrum([SpectrumAnalyzer.FLOOR_DB, SpectrumAnalyzer.FLOOR_DB])
        precondition(rack.spectrumLayers.isEmpty)
        rack.updateSpectrum([-18, -10])
        rack.updateSpectrum([-24, -20])
        precondition(rack.spectrumLayers == [[-18, -10]])
        rack.showSpectrum = false
        precondition(rack.spectrumLayers.isEmpty && rack.spectrum.isEmpty)
        print("PASS six spectrum layers retain their timing at all frame rates and clear when hidden")
    }

    static func main() throws {
        checkTrail()
        try checkPersistence()
        try checkPluginGrouping()
        let testRack = Rack()
        precondition(testRack.rmsMilliseconds == 700)
        testRack.levels[0].update(peak: 1, rms: 0.5, now: 1, hold: 2)
        testRack.levels[1].update(peak: 0.5, rms: 0.2, now: 1, hold: 2)
        precondition(testRack.levels[0].maximum > testRack.levels[1].maximum)
        precondition(testRack.maxima == testRack.levels.map(\.maximum))
        testRack.resetMeters()
        precondition(testRack.maxima.allSatisfy { $0 == -.infinity })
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
