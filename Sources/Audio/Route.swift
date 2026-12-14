import CoreAudio
import Foundation

/** All changes to the route run on one control queue, outside both audio callbacks. */
final class Route {
    private let tap = SystemTap()
    private let output = Playback()
    private let bridge = bridgeCreate()!
    private var activeID: AudioObjectID?
    private(set) var inputRate = 0.0
    private var outputRate = 0.0
    private var blockSize: UInt32 = 0
    private(set) var capturing = false

    func connectHost(_ memory: UnsafeMutableRawPointer?) {
        bridgeConnect(bridge, memory)
    }

    /** Give the output time to render the fade before changing the device format. */
    func fadeAndSuspend() {
        guard activeID != nil else { return }
        bridgeFadeOut(bridge)
        Thread.sleep(forTimeInterval: 0.01 + 2 * Double(blockSize) / outputRate)
        suspend()
    }

    /** Stop only playback while waiting for the same device to reconnect. */
    func suspend() {
        guard activeID != nil else { return }
        output.stop()
        bridgeSuspend(bridge)
        activeID = nil
    }

    /** Starts playback in silence before allowing macOS to suppress the direct signal. */
    @discardableResult func connect(_ device: AudioDevice) throws -> Bool {
        if activeID == device.object, outputRate == device.rate, blockSize == device.buffer, tap.rate == inputRate {
            return false
        }

        suspend()
        do {
            try output.prepare(device, bridge: bridge)
            if !capturing {
                try tap.prepare(bridge: bridge)
            }

            guard let rate = tap.rate, rate.isFinite, rate > 0, device.rate.isFinite, device.rate > 0,
                  (0.125...8.0).contains(rate / device.rate), max(tap.buffer, device.buffer) <= 8192 else {
                throw AudioFailure(message: "Unsupported capture or output format.")
            }

            inputRate = rate
            outputRate = device.rate
            blockSize = device.buffer
            bridgeConfigure(bridge, rate, device.rate, max(tap.buffer, device.buffer))
            try output.start()
            if !capturing {
                try tap.start()
                capturing = true
            }

            activeID = device.object
            return true
        } catch {
            output.stop()
            bridgeSuspend(bridge)
            if !capturing {
                tap.stop()
            }

            throw error
        }
    }

    /** Consume peaks and counters without copying audio to the control thread. */
    func levels(milliseconds: Double) -> Levels {
        let frames = min(960_000, max(1, outputRate * milliseconds / 1000))
        bridgeSetWindow(bridge, UInt32(frames))
        return bridgeRead(bridge)
    }

    /** Stop the renderer before releasing macOS's direct playback path. */
    func stop() {
        output.stop()
        bridgeSuspend(bridge)
        activeID = nil
        tap.stop()
        capturing = false
    }

    deinit {
        stop()
        bridgeDestroy(bridge)
    }
}
