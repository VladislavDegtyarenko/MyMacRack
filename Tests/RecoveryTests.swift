import Foundation
import CoreAudio

/** Runs in a private test bundle. No system devices or installed plug-ins are modified. */
@main enum RecoveryTests {
    /** Let the real child process handle its commands and deliver replies. */
    static func wait(_ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(6)
        repeat {
            RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            precondition(Date() < deadline, "Timed out waiting for the chain")
        } while !condition()
    }

    /** Exercise the Core Audio callbacks with a synthetic stereo signal. */
    static func signal(_ bridge: OpaquePointer, count: Int = 24) -> Float {
        var energy: Float = 0
        for _ in 0..<count {
            var samples = (0..<1024).map { Float(sin(Double($0) * 0.1) * 0.1) }
            samples.withUnsafeMutableBytes { raw in
                var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                    mNumberChannels: 2, mDataByteSize: UInt32(raw.count), mData: raw.baseAddress))
                bridgeCapture(0, nil, &list, nil, nil, nil, UnsafeMutableRawPointer(bridge))
                bridgeRender(UnsafeMutableRawPointer(bridge), nil, nil, 0, 512, &list)
            }
            energy += samples.reduce(0) { $0 + abs($1) }
            usleep(10000)
        }
        return energy
    }

    /** Terminate only the helper launched by this test. */
    static func crash(_ host: ChainHost) {
        guard let pid = host.editorPID, pid > 1 else { preconditionFailure("Missing test helper") }
        precondition(kill(pid, SIGKILL) == 0)
    }

    static func main() {
        Darwin.signal(SIGPIPE, SIG_IGN)
        setbuf(stdout, nil)
        let rack = Rack()
        let host = ChainHost()
        rack.host = host
        rack.effects = []
        rack.startHost()
        guard let memory = host.memory, let bridge = bridgeCreate() else { preconditionFailure() }
        defer {
            bridgeDestroy(bridge)
            host.stop()
        }
        let output = AudioDevice(output: .speakers, object: 41, rate: 44100, buffer: 512, volume: 0.5, isMuted: false)
        rack.live.selected = output
        bridgeConnect(bridge, memory)
        bridgeDevice(bridge, output.object)
        bridgeConfigure(bridge, 44100, 44100, 512)
        let eq = Plugin(name: "Pro-Q 4", format: "AU", key: "61756d664651347046616246")
        let comp = Plugin(name: "Pro-C 3", format: "CLAP", path: "/Library/Audio/Plug-Ins/CLAP/FabFilter Pro-C 3.clap", key: "com.FabFilter.Pro-C.3")
        let verb = Plugin(name: "Supermassive", format: "VST3", path: "/Library/Audio/Plug-Ins/VST3/ValhallaSupermassive.vst3", key: "VlNUc01hc3ZhbGhhbGxhcw==")
        let chain = [Effect(plugin: eq), Effect(plugin: comp, wet: 0.72), Effect(plugin: verb, wet: 0.24)]
        rack.effects = chain
        let saved = rack.captureChain()
        wait { rack.hostIssue == nil }
        precondition(saved.allSatisfy { $0.state != nil })
        let id = chain[1].id
        rack.effects = []
        var missing = comp
        missing.path = "/missing/Pro-C 3.clap"
        var broken = saved
        broken[1] = Effect(state: saved[1].state, id: id, plugin: missing, wet: 0.72)
        rack.effects = broken
        wait { rack.failedEffect?.id == id }
        precondition(signal(bridge) == 0 && rack.captureChain()[1] == broken[1])
        rack.isAutoBypass = true
        wait { rack.hostIssue == nil }
        precondition(signal(bridge) > 0 && rack.failedEffect?.id == id)
        precondition(rack.captureChain().allSatisfy { $0.state != nil })
        rack.isAutoBypass = false
        wait { rack.hostIssue != nil }
        rack.update(id) { $0.isBypassed = true }
        wait { rack.hostIssue == nil }
        precondition(signal(bridge) > 0)
        rack.effects = saved
        rack.syncChain(retry: true)
        wait { rack.failedEffect == nil }
        precondition(signal(bridge) > 0)
        print("PASS missing CLAP, mute, automatic and manual bypass, retry with original state")

        rack.effects = []
        var invalid = saved
        invalid[1].id = UUID()
        invalid[1].state = Data([1, 2, 3])
        rack.effects = invalid
        wait { rack.failedEffect?.id == invalid[1].id }
        precondition(signal(bridge) == 0 && rack.captureChain()[1].state == invalid[1].state)
        rack.isAutoBypass = true
        wait { rack.hostIssue == nil }
        precondition(signal(bridge) > 0)
        rack.isAutoBypass = false
        wait { rack.hostIssue != nil }
        let first = host.editorPID
        crash(host)
        wait { host.editorPID != nil && host.editorPID != first && rack.hostIssue?.contains("Cannot load") == true }
        precondition(signal(bridge) == 0)
        rack.effects.remove(at: 1)
        wait { rack.failedEffect == nil }
        precondition(signal(bridge) > 0)
        print("PASS refused state, restart while muted, remove and resume")
        crash(host)
        wait { rack.hostFailed }
        precondition(signal(bridge) == 0 && host.editorPID == nil)
        rack.startHost(manual: true)
        wait { !rack.hostLoading && rack.hostIssue == nil && !rack.hostFailed }
        host.capture()
        precondition(signal(bridge) > 0)
        print("PASS second crash requires manual restart")

        rack.live.selected = nil
        bridgeSuspend(bridge)
        let old = host.editorPID
        crash(host)
        wait { host.editorPID != nil && host.editorPID != old }
        bridgeDevice(bridge, 42)
        bridgeConfigure(bridge, 44100, 44100, 512)
        precondition(signal(bridge) == 0)
        rack.live.selected = output
        rack.syncChain()
        wait { rack.hostIssue == nil }
        precondition(signal(bridge) == 0)
        bridgeDevice(bridge, output.object)
        bridgeConfigure(bridge, 44100, 44100, 512)
        precondition(signal(bridge, count: 5) == 0 && signal(bridge) > 0)
        print("PASS disconnected, wrong device, fresh blocks after return")

        crash(host)
        wait { rack.hostFailed }
        rack.startHost(manual: true)
        wait { !rack.hostLoading && !rack.hostFailed }
        let running = host.editorPID
        crash(host)
        wait { host.editorPID != nil && host.editorPID != running }
        crash(host)
        wait { rack.hostFailed }
        precondition(host.editorPID == nil && signal(bridge) == 0)
        print("PASS crash during recovery, no third launch")
    }
}
