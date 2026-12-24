/** Panel heights in points, independent of the audio analyzer settings. */
struct AnalyzerHeight {
    static let spectrum = AnalyzerHeight(title: "Spectrum Height", compact: 72, normal: 106, large: 160, extraLarge: 220)
    static let meter = AnalyzerHeight(title: "dB Meter Height", compact: 36, normal: 48, large: 64, extraLarge: 80)

    let title: String
    let compact: Int
    let normal: Int
    let large: Int
    let extraLarge: Int

    /** Older workspaces have no height. Keep saved and dragged values inside the same limits. */
    func clamped(_ value: Int?) -> Int {
        min(extraLarge, max(compact, value ?? normal))
    }
}
