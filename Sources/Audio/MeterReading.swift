import Foundation

struct MeterReading {
    static let DEFAULT_RMS_MS = 700.0
    private static let RELEASE_DB_PER_SECOND = 100.0

    var peak = -Double.infinity
    var maximum = -Double.infinity
    var rms = -Double.infinity
    var held = -Double.infinity
    private var heldAt: TimeInterval = 0
    private var updatedAt: TimeInterval = 0

    /** Smooth only the falling bar. The readout and timed marker track actual sample peaks. */
    mutating func update(peak: Float, rms: Float, now: TimeInterval, hold: Double) {
        let measured = 20 * log10(Double(peak))
        let released = self.peak - Self.RELEASE_DB_PER_SECOND * (now - updatedAt)
        self.peak = max(measured, released < -60 ? -.infinity : released)
        updatedAt = now
        maximum = max(maximum, measured)
        self.rms = 20 * log10(Double(rms))

        if measured >= held || now - heldAt >= hold {
            held = measured
            heldAt = now
        }
    }
}
