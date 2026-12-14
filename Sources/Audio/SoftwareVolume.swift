import Foundation

/** Stored separately from the last hardware reading, keyed by output UID. */
struct SoftwareVolume: Codable, Equatable {
    var level = 1.0
    var muted = false

    var gain: Float {
        muted ? 0 : Float(level * level)
    }

    /** Moving the slider or pressing a volume key resumes playback. */
    mutating func setLevel(_ value: Double) {
        level = min(1, max(0, value))
        muted = false
    }

    mutating func apply(_ key: VolumeKey) {
        let step = 1.0 / 16
        switch key {
        case .mute:
            muted.toggle()
        case .up, .down:
            setLevel(level + (key == .up ? step : -step))
        }
    }
}
