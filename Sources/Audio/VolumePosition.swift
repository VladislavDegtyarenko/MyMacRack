import Foundation

/** Keep the requested position while the device reports its nearest volume step. */
struct VolumePosition {
    private let requested: Double
    private let settleUntil: TimeInterval
    private var confirmed: Float?
    var confirmationTime: TimeInterval? { confirmed == nil ? settleUntil : nil }

    init(_ value: Double, now: TimeInterval) {
        requested = value
        // Bluetooth can echo the requested value before returning the hardware step.
        settleUntil = now + 0.4
    }

    /** Release the slider on external changes or a large mismatch after settling. */
    mutating func resolve(_ reading: Float, now: TimeInterval) -> Double? {
        if let confirmed {
            let noiseTolerance: Float = 0.0001
            return abs(reading - confirmed) <= noiseTolerance ? requested : nil
        }

        guard now >= settleUntil else {
            return requested
        }

        // Allow half a step on devices with eight or more equal intervals.
        let maximumRounding = 0.5 / 8
        guard abs(Double(reading) - requested) <= maximumRounding,
              requested != 0 || reading == 0 else {
            return nil
        }

        confirmed = reading
        return requested
    }
}
