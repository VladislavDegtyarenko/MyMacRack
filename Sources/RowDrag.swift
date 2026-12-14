import Foundation

/** Project a drag onto fixed-height slots without changing the audio chain. */
struct RowDrag {
    let source: Int
    let position: CGFloat
    let destination: Int

    init(source: Int, translation: CGFloat, height: CGFloat, count: Int) {
        self.source = source
        let proposed = CGFloat(source) * height + translation
        position = min(max(proposed, 0), CGFloat(count - 1) * height)
        destination = Int((position / height).rounded())
    }

    /** Shift only the rows between the original and proposed locations. */
    func slot(for index: Int) -> Int {
        if source < index && index <= destination {
            return index - 1
        }

        if destination <= index && index < source {
            return index + 1
        }

        return index
    }
}
