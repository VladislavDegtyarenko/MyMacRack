import SwiftUI

struct OutputSpectrum: View {
    @Bindable var rack: Rack
    let heightLimit: Int

    private let frequencyTicks: [(Double, String)] = [
        (20, "20"), (50, "50"), (100, "100"), (200, "200"), (500, "500"),
        (1_000, "1k"), (2_000, "2k"), (5_000, "5k"), (10_000, "10k"), (20_000, "20k")
    ]
    @Environment(\.colorScheme) private var scheme
    private let levelTicks: [Float] = [-12, -40, -68, -96]
    private let axisFont = Font.custom("Menlo", size: 10)
    private var axisColor: Color {
        scheme == .dark ? Color(red: 0.64, green: 0.70, blue: 0.71) : .primary.opacity(0.68)
    }

    var body: some View {
        let isActive = rack.session == nil || (rack.live.isOn && !rack.live.waiting)
        let status = rack.live.waiting && rack.live.isOn ? "Output unavailable" : "Audio processing is off"

        Canvas { context, size in
            let plot = Self.plot(in: size)
            drawAxes(in: context, plot: plot)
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
        .padding(.horizontal, 6)
        .frame(height: CGFloat(min(rack.spectrumHeight, heightLimit)))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Output spectrum")
        .accessibilityValue(isActive ? "Stereo frequency levels in dBFS" : status)
        .contentShape(Rectangle())
        .overlay(alignment: .bottom) {
            AnalyzerResizeHandle(sizes: .spectrum, height: $rack.spectrumHeight, limit: heightLimit)
        }
        .contextMenu { AnalyzerMenu(rack: rack, display: .spectrum) }
        .help("Live stereo spectrum after effects, before output volume\nRight-click for settings")
    }

    private func drawAxes(in context: GraphicsContext, plot: CGRect) {
        var grid = Path()
        var ticks = Path()
        for (frequency, label) in frequencyTicks {
            let fraction = log10(frequency / SpectrumAnalyzer.MIN_HZ)
                / log10(SpectrumAnalyzer.MAX_HZ / SpectrumAnalyzer.MIN_HZ)
            let x = plot.minX + fraction * plot.width
            grid.move(to: CGPoint(x: x, y: plot.minY))
            grid.addLine(to: CGPoint(x: x, y: plot.maxY))
            ticks.addRect(CGRect(x: x - 0.5, y: plot.maxY + 1, width: 1, height: 3))
            context.draw(Text(label).font(axisFont).foregroundStyle(axisColor),
                         at: CGPoint(x: x, y: plot.maxY + 8), anchor: .top)
        }

        for level in levelTicks {
            let y = Self.pointY(level, plot: plot)
            grid.move(to: CGPoint(x: plot.minX, y: y))
            grid.addLine(to: CGPoint(x: plot.maxX, y: y))
        }

        let gridColor = scheme == .dark ? Color(red: 0.725, green: 1, blue: 0.973) : Color.primary
        context.stroke(grid, with: .color(gridColor.opacity(0.13)), lineWidth: 0.6)
        context.fill(ticks, with: .color(axisColor))
    }

    /** Keep the moving trace aligned with the static frequency and level axes. */
    static func plot(in size: CGSize) -> CGRect {
        CGRect(x: 12, y: 10, width: max(1, size.width - 24), height: max(1, size.height - 32))
    }

    /** Convert a decibel level to the plot's vertical scale. */
    static func pointY(_ level: Float, plot: CGRect) -> CGFloat {
        plot.minY + CGFloat(level / SpectrumAnalyzer.FLOOR_DB) * plot.height
    }
}
