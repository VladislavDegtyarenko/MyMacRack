
extension Tonebar {
    /** Exercise real editors and persistence in a private bundle with audio capture off. */
    private func checkDaily() async {
        setbuf(stdout, nil)
        await waitForDaily { rack.live.selected != nil && !rack.hostLoading && panel.isVisible }
        precondition(!rack.live.isOn && !rack.hostFailed && rack.saveIssue == nil)
        if CommandLine.arguments.last == "first" {
            useDailyPlugins()
            loadTestEffects(openEditors: true)
            await waitForDaily { !rack.hostLoading && editorCount >= 3 }
            precondition(panel.isVisible && rack.hostIssue == nil)
            print("PASS three native windows and visible panel")
            rack.effects[1].wet = 0.62
            rack.presets["Daily"] = rack.captureChain()
            rack.copied = rack.captureChain()
            precondition(rack.copied.allSatisfy { $0.state?.isEmpty == false })
            rack.device.isGlobal = false
            rack.syncChain()
            rack.insert(rack.copied)
            await waitForDaily { !rack.hostLoading }
            rack.effects[1].wet = 0.35
            panel.orderOut(nil)
            try? await Task.sleep(for: .seconds(3.5))
            let saved = try! WorkspaceStore(url: URL(fileURLWithPath: CommandLine.arguments[1])).load()
            precondition(!panel.isVisible && saved?.outputs[rack.output.id]?.effects[1].wet == 0.35)
            print("PASS hidden panel, autosave and Device copy")
            rack.effects[0].isBypassed = true
        } else {
            precondition(!rack.device.isGlobal && rack.effects.count == 3 && rack.effects[0].isBypassed)
            precondition(rack.effects[1].wet == 0.35 && rack.shared[1].wet == 0.62 && rack.copied[1].wet == 0.62)
            precondition(rack.effects.allSatisfy { $0.state?.isEmpty == false })
            let preset = rack.presets["Daily"]!
            precondition(preset[1].wet == 0.62 && !preset[0].isBypassed)
            rack.insert(preset)
            await waitForDaily { !rack.hostLoading }
            precondition(rack.effects[1].id != preset[1].id && rack.effects[1].wet == 0.62)
            precondition(rack.hostIssue == nil && !rack.hostFailed && rack.failedEffect == nil)
            print("PASS quit, relaunch, native states, independent Global, Device, clipboard and preset")
        }

        NSApp.terminate(nil)
    }

    private func useDailyPlugins() {
        rack.catalog = [
            Plugin(name: "Pro-Q 4", format: "AU", key: "61756d664651347046616246"),
            Plugin(name: "Pro-C 3", format: "CLAP", path: "/Library/Audio/Plug-Ins/CLAP/FabFilter Pro-C 3.clap",
                   key: "com.FabFilter.Pro-C.3"),
            Plugin(name: "ValhallaSupermassive", format: "VST3",
                   path: "/Library/Audio/Plug-Ins/VST3/ValhallaSupermassive.vst3", key: "VlNUc01hc3ZhbGhhbGxhcw==")
        ]
    }

    /** Count only normal visible windows belonging to this helper. */
    private var editorCount: Int {
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
        return windows?.filter {
            $0[kCGWindowOwnerPID as String] as? pid_t == chain.editorPID &&
            $0[kCGWindowLayer as String] as? Int == 0
        }.count ?? 0
    }

    /** Allow the child to load plug-ins while AppKit processes window events. */
    private func waitForDaily(_ ready: () -> Bool) async {
        for _ in 0..<200 {
            if ready() {
                return
            }

            try? await Task.sleep(for: .milliseconds(50))
        }

        fatalError("Timed out. Windows: \(editorCount), host: \(rack.hostIssue ?? "OK"), panel: \(panel.isVisible)")
    }
}
