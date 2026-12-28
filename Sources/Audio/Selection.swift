import Foundation

/** A fixed choice survives disappearance. A live external switch can still change it. */
struct Selection {
    var fixed: Output?
    private(set) var waiting = false
    private var changedAt: TimeInterval?

    var decisionTime: TimeInterval? { changedAt.map { $0 + 1 } }

    init(fixed: Output? = nil, restoring: Bool = false) {
        waiting = restoring && fixed != nil
        self.fixed = fixed
    }

    enum Action: Equatable {
        case use(AudioDevice)
        case wait
        case restore(AudioDevice)
    }

    /** Give disconnect events time to catch up with an earlier default-output event. */
    mutating func resolve(_ available: [AudioDevice], current: UInt32, now: TimeInterval) -> Action {
        let selected = available.first { $0.object == current }
        guard let fixed else { return selected.map(Action.use) ?? .wait }
        guard let original = available.first(where: { $0.output.id == fixed.id }) else {
            waiting = true
            changedAt = nil
            return .wait
        }

        if original.object == current {
            changedAt = nil
            waiting = false
            self.fixed = original.output
            return .use(original)
        }

        if waiting {
            return .restore(original)
        }

        guard let selected else {
            changedAt = nil
            return .wait
        }
        if changedAt == nil {
            changedAt = now
        }

        guard let decisionTime, now >= decisionTime else { return .wait }
        changedAt = nil
        self.fixed = selected.output
        return .use(selected)
    }
}
