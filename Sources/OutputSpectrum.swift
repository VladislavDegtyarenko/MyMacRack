import SwiftUI

struct OutputSpectrum: View {
    static let HEIGHT: CGFloat = 106

    let rack: Rack

    private let frequencyTicks: [(Double, String)] = [
        (20, "20"), (100, "100"), (1_000, "1k"), (5_000, "5k"), (20_000, "20k")
    ]
    private let levelTicks: [Float] = [0, -24, -48, -72, -96]
    private let axisFont = Font.system(size: 9, weight: .medium, design: .monospaced)
    private let axisColor = Color.primary.opacity(0.65)

    var body: some View {
        let isActive = rack.session == nil || (rack.live.isOn && !rack.live.waiting)
        let status = rack.live.waiting && rack.live.isOn ? "Output unavailable" : "Audio processing is off"

        Canvas { context, size in
            let plot = Self.plot(in: size)
            drawAxes(in: context, plot: plot, width: size.width)
            if !isActive {
                context.draw(Text(status).font(.system(size: 11)).foregroundStyle(axisColor),
                             at: CGPoint(x: plot.midX, y: plot.midY))
            }
        }
        .overlay {
            if isActive {
                SpectrumTrace(rack: rack)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(height: Self.HEIGHT)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Output spectrum")
        .accessibilityValue(isActive ? "Stereo frequency levels in dBFS" : status)
        .contentShape(Rectangle())
        .contextMenu { AnalyzerMenu(rack: rack, display: .spectrum) }
        .help("Live stereo spectrum after effects, before output volume\nRight-click for settings")
    }

    private func drawAxes(in context: GraphicsContext, plot: CGRect, width: CGFloat) {
        var grid = Path()
        for (frequency, label) in frequencyTicks {
            let fraction = log10(frequency / SpectrumAnalyzer.MIN_HZ)
                / log10(SpectrumAnalyzer.MAX_HZ / SpectrumAnalyzer.MIN_HZ)
            let x = plot.minX + fraction * plot.width
            grid.move(to: CGPoint(x: x, y: plot.minY))
            grid.addLine(to: CGPoint(x: x, y: plot.maxY))
            let anchor: UnitPoint = frequency == SpectrumAnalyzer.MAX_HZ ? .topTrailing : .top
            context.draw(Text(label).font(axisFont).foregroundStyle(axisColor),
                         at: CGPoint(x: x, y: plot.maxY + 4), anchor: anchor)
        }

        for level in levelTicks {
            let y = Self.pointY(level, plot: plot)
            grid.move(to: CGPoint(x: plot.minX, y: y))
            grid.addLine(to: CGPoint(x: plot.maxX, y: y))
            let label = level == 0 ? "0" : "−\(Int(-level))"
            context.draw(Text(label).font(axisFont).foregroundStyle(axisColor),
                         at: CGPoint(x: plot.minX - 4, y: y), anchor: .trailing)
        }

        context.stroke(grid, with: .color(.primary.opacity(0.14)), lineWidth: 0.6)
        context.draw(Text("Hz").font(axisFont).foregroundStyle(axisColor),
                     at: CGPoint(x: width, y: plot.maxY + 4), anchor: .topTrailing)
    }

    /** Keep the moving trace aligned with the static frequency and level axes. */
    static func plot(in size: CGSize) -> CGRect {
        CGRect(x: 25, y: 6, width: max(1, size.width - 39), height: max(1, size.height - 21))
    }

    /** Convert a decibel level to the plot's vertical scale. */
    static func pointY(_ level: Float, plot: CGRect) -> CGFloat {
        plot.minY + CGFloat(level / SpectrumAnalyzer.FLOOR_DB) * plot.height
    }
}
