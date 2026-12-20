import SwiftUI

/** Only this layer observes the incoming frequency levels. */
struct SpectrumTrace: View {
    let rack: Rack
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let bands = rack.session == nil ? Self.demo : rack.spectrum
        Canvas { context, size in
            drawTrace(bands, in: context, plot: OutputSpectrum.plot(in: size))
        }
    }

    private func drawTrace(_ bands: [Float], in context: GraphicsContext, plot: CGRect) {
        guard bands.count > 1, bands.contains(where: { $0 > SpectrumAnalyzer.FLOOR_DB }) else { return }
        let step = plot.width / CGFloat(SpectrumAnalyzer.BAND_COUNT)
        var line = Path()
        for (index, level) in bands.enumerated() {
            let point = CGPoint(x: plot.minX + (CGFloat(index) + 0.5) * step, y: OutputSpectrum.pointY(level, plot: plot))
            if index == 0 {
                line.move(to: point)
            } else {
                line.addLine(to: point)
            }
        }

        var area = line
        area.addLine(to: CGPoint(x: plot.minX + (CGFloat(bands.count) - 0.5) * step, y: plot.maxY))
        area.addLine(to: CGPoint(x: plot.minX + step * 0.5, y: plot.maxY))
        area.closeSubpath()
        context.fill(area, with: .linearGradient(
            Gradient(colors: [Color.accent(scheme).opacity(0.22), Color.accent(scheme).opacity(0.035)]),
            startPoint: CGPoint(x: plot.midX, y: plot.minY), endPoint: CGPoint(x: plot.midX, y: plot.maxY)
        ))
        let trace = scheme == .dark ? Color(red: 0.63, green: 0.86, blue: 0.82) : Color.accent(scheme)
        context.stroke(line, with: .color(trace), lineWidth: 1.15)
    }

    private static let demo: [Float] = (0..<SpectrumAnalyzer.BAND_COUNT).map { band in
        let x = Double(band) / Double(SpectrumAnalyzer.BAND_COUNT - 1)
        let bass = 36 * exp(-pow((x - 0.26) / 0.21, 2))
        let mids = 30 * exp(-pow((x - 0.63) / 0.22, 2))
        let detail = (sin(105 * x) * 2.5 + cos(179 * x) * 2) * x
        return Float(-80 + bass + mids + detail)
    }
}
