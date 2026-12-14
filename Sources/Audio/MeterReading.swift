import Foundation

struct MeterReading {
    var peak = -Double.infinity
    var rms = -Double.infinity
    var held = -Double.infinity
    private var heldAt: TimeInterval = 0

    /** Apply peak hold using elapsed time, independent of the UI frame rate. */
    mutating func update(peak: Float, rms: Float, now: TimeInterval, hold: Double) {
        self.peak = 20 * log10(Double(peak))
        self.rms = 20 * log10(Double(rms))
        if self.peak >= held || now - heldAt >= hold {
            held = self.peak
            heldAt = now
        }
    }
}
