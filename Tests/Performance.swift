
extension MyMacRack {
    /** Exercise UI and autosave on the main thread while the synthetic device renders. */
    private func checkPerformance() async {
        setbuf(stdout, nil)
        guard let seconds = Int(CommandLine.arguments.last ?? ""), (2...3600).contains(seconds) else {
            print("Use 2 to 3600 seconds per phase.")
            exit(2)
        }

        await waitForDaily { rack.live.selected != nil && !rack.hostLoading && panel.isVisible }
        guard let output = rack.live.selected, let pid = chain.editorPID, let memory = chain.memory else {
            fatalError("No test output or helper")
        }

        precondition(!rack.live.isOn && output.rate == 44100 && output.buffer == 512)
        useDailyPlugins()
        rack.isPinned = true
        let address = UInt(bitPattern: memory)
        for phase in 0...2 {
            if phase == 1 {
                loadTestEffects()
                await waitForDaily { !rack.hostLoading }
                precondition(rack.effects.count == 3 && rack.failedEffect == nil)
            }

            if phase == 2 {
                rack.effects[2].isBypassed = false
                rack.effects.forEach(showEditor)
                await waitForDaily { editorCount >= 3 }
            }

            precondition(!rack.hostFailed && rack.hostIssue == nil && !rack.live.isOn)
            print("START", phase, seconds, "windows", editorCount)
            let render = Task.detached(priority: .high) {
                measureChain(UnsafeMutableRawPointer(bitPattern: address), output.object, pid, Int32(seconds), Int32(phase))
            }
            var worstGap = 0.0
            var previous = ProcessInfo.processInfo.systemUptime
            for tick in 1...seconds {
                try? await Task.sleep(for: .seconds(1), tolerance: .milliseconds(2))
                let now = ProcessInfo.processInfo.systemUptime
                worstGap = max(worstGap, now - previous - 1)
                previous = now
                precondition(chain.editorPID == pid && rack.live.selected?.object == output.object && rack.live.selected?.rate == output.rate && rack.live.selected?.buffer == output.buffer && !rack.live.isOn)
                if phase > 0 && tick % 5 == 0 {
                    rack.effects[1].wet = tick % 10 == 0 ? 0.72 : 0.48
                    rack.effects[2].isBypassed = tick % 20 == 0
                }

                if phase == 2 && tick % 120 == 0 && tick < seconds {
                    let helper = NSRunningApplication(processIdentifier: pid)
                    _ = helper?.hide()
                    try? await Task.sleep(for: .milliseconds(250))
                    _ = helper?.unhide()
                    rack.effects.forEach(showEditor)
                    previous = ProcessInfo.processInfo.systemUptime
                }
            }

            await render.value
            print("END", phase, "main thread max excess seconds", worstGap, "windows", editorCount)
        }

        NSApp.terminate(nil)
    }
}
