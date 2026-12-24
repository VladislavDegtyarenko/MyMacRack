import SwiftUI

struct Meter: View {
    static let topInset: CGFloat = 6

    @Bindable var rack: Rack
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    private let ticks = [-60, -48, -36, -24, -18, -12, -6, 0]

    var body: some View {
        let compact = rack.meterHeight < 44
        let gap: CGFloat = compact ? 0 : 2
        let compactRowHeight = CGFloat(rack.meterHeight - 12) / 2
        VStack(spacing: gap) {
            TimelineView(.animation(minimumInterval: 1 / Double(rack.analyzerFPS), paused: !rack.isAnimating || reduceMotion)) { context in
                let time = rack.isAnimating && !reduceMotion ? context.date.timeIntervalSinceReferenceDate : 0
                VStack(spacing: gap) {
                    ForEach(0..<2, id: \.self) { channel in
                        channelMeter(channel, time: time)
                            .frame(height: compact ? compactRowHeight : nil)
                    }
                }
            }

            HStack(spacing: 8) {
                Color.clear.frame(width: 8)
                GeometryReader { proxy in
                    ForEach(ticks, id: \.self) { db in
                        Text(String(db)).position(x: fraction(Double(db)) * proxy.size.width, y: 6)
                    }
                }
                Text("dBFS").frame(width: 36, alignment: .trailing)
            }
            .font(.system(size: 9, weight: .medium, design: .monospaced))
            .foregroundStyle(.primary.opacity(0.65))
            .frame(height: 12)
        }
        .padding(.horizontal, 14)
        .frame(height: CGFloat(rack.meterHeight))
        .contentShape(Rectangle())
        .onTapGesture { rack.resetMeters() }
        .accessibilityAction(named: "Reset peak and RMS") { rack.resetMeters() }
        .overlay(alignment: .bottom) {
            AnalyzerResizeHandle(sizes: .meter, height: $rack.meterHeight)
        }
        .contextMenu { AnalyzerMenu(rack: rack, display: .meter) }
        .help("RMS / Peak / Peak Hold · Before volume\nClick to reset peak and RMS\nRight-click for settings")
    }

    /** Expands the upper part of the scale for easier peak reading. */
    private func fraction(_ db: Double) -> Double {
        db < -24 ? (db + 60) / 72 : 0.5 + (db + 24) / 48
    }

    /** Use the synthetic envelope only for design snapshots. */
    private func channelMeter(_ channel: Int, time: Double) -> some View {
        let side = Double(channel)
        let phase = time * 3 + side * 0.8
        let demoPeak = rack.scene == .clipping ? 1.4 : -7.5 - side + sin(phase) * 2.7 + cos(phase * 2.9) * 1.3
        let demoRMS = -17 - side * 2 + sin(phase) * min(4, 800 / rack.rmsMilliseconds)
        let live = rack.session != nil
        let peak = live ? rack.levels[channel].peak : demoPeak
        let rms = live ? rack.levels[channel].rms : demoRMS
        let maximum = live ? rack.levels[channel].maximum : demoPeak
        let isQuiet = live ? !maximum.isFinite : rack.isSilent
        let label = channel == 0 ? "L" : "R"

        return HStack(spacing: 8) {
            Text(label).foregroundStyle(.primary.opacity(0.82)).frame(width: 8)
            Canvas { context, size in
                let segments = 68.0
                let step = size.width / segments
                let style = StrokeStyle(lineWidth: size.height - 2, dash: [step - 1, 1])
                let normal = scheme == .dark ? Color(red: 0.286, green: 0.894, blue: 0.73) : .accent(scheme)
                let high = scheme == .dark ? Color(red: 0.765, green: 0.933, blue: 0.537) : .orange
                let colors = Gradient(stops: [
                    .init(color: normal, location: fraction(-9)),
                    .init(color: high, location: fraction(-9)),
                    .init(color: high, location: fraction(-3)),
                    .init(color: .orange, location: fraction(-3)),
                    .init(color: .red, location: 1)
                ])
                let shading = GraphicsContext.Shading.linearGradient(colors, startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0))
                let rmsEnd = isQuiet ? 0 : ceil(max(0, min(1, fraction(rms))) * segments)
                let peakEnd = isQuiet ? 0 : min(segments, max(rmsEnd, floor(fraction(peak) * segments) + 1))

                // Align each dashed stroke to the same segment boundaries.
                func draw(_ start: Double, _ end: Double, with color: GraphicsContext.Shading, opacity: Double) {
                    guard start < end else { return }
                    var line = Path()
                    line.move(to: CGPoint(x: start * step, y: size.height / 2))
                    line.addLine(to: CGPoint(x: end * step, y: size.height / 2))
                    context.opacity = opacity
                    context.stroke(line, with: color, style: style)
                }
                draw(peakEnd, segments, with: .color(.primary), opacity: 0.18)
                draw(rmsEnd, peakEnd, with: shading, opacity: 0.72)
                draw(0, rmsEnd, with: shading, opacity: 1)
                context.opacity = 1

                if rack.holdEnabled && (live ? rack.levels[channel].held >= -60 : !isQuiet) {
                    let duration = max(0.01, rack.holdSeconds)
                    let cycle = time.truncatingRemainder(dividingBy: duration) / duration
                    let held = live ? rack.levels[channel].held : max(peak, -2.5 - side - max(0, cycle - 0.85) * 25)
                    let x = min(size.width - 1.5, fraction(held) * size.width)
                    context.fill(Path(CGRect(x: x, y: 0, width: 1.5, height: size.height)), with: .color(.primary))
                }
            }
            .frame(height: max(6, 8 + CGFloat(rack.meterHeight - AnalyzerHeight.meter.normal) / 2))
            Text(isQuiet || maximum < -99 ? "−∞" : String(format: "%.1f", maximum))
                .foregroundStyle(maximum > 0 ? .red : .primary)
                .frame(width: 36, alignment: .trailing)
        }
        .font(.custom("Menlo", size: 11))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label == "L" ? "Left channel" : "Right channel")
        .accessibilityValue(isQuiet ? "Silent" : String(format: "Maximum peak %.1f, RMS %.1f dBFS", maximum, rms))
    }
}
