import SwiftUI

struct Meter: View {
    static let topInset: CGFloat = 6

    @Bindable var rack: Rack
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                        Text(String(db)).position(x: MeterBar.fraction(Double(db)) * proxy.size.width, y: 6)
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

    /** Use the synthetic envelope only for design snapshots. */
    private func channelMeter(_ channel: Int, time: Double) -> some View {
        let side = Double(channel)
        let phase = time * 3 + side * 0.8
        let demoPeak = rack.scene == .clipping ? 1.4 : -7.5 - side + sin(phase) * 2.7 + cos(phase * 2.9) * 1.3
        let demoRMS = -17 - side * 2 + sin(phase) * min(4, 800 / rack.rmsMilliseconds)
        let live = rack.session != nil
        let maximum = live ? rack.maxima[channel] : demoPeak
        let isQuiet = live ? !maximum.isFinite : rack.isSilent
        let label = channel == 0 ? "L" : "R"

        func demoReading() -> MeterReading {
            var reading = MeterReading()
            guard !isQuiet else { return reading }
            let duration = max(0.01, rack.holdSeconds)
            let cycle = time.truncatingRemainder(dividingBy: duration) / duration
            reading.peak = demoPeak
            reading.maximum = demoPeak
            reading.rms = demoRMS
            reading.held = max(demoPeak, -2.5 - side - max(0, cycle - 0.85) * 25)
            return reading
        }

        return HStack(spacing: 8) {
            Text(label).foregroundStyle(.primary.opacity(0.82)).frame(width: 8)
                .accessibilityHidden(true)
            MeterBar(rack: rack, channel: channel, demo: live ? nil : demoReading())
                .frame(height: max(6, 8 + CGFloat(rack.meterHeight - AnalyzerHeight.meter.normal) / 2))
            Text(isQuiet || maximum < -99 ? "−∞" : String(format: "%.1f", maximum))
                .foregroundStyle(maximum > 0 ? .red : .primary)
                .frame(width: 36, alignment: .trailing)
                .accessibilityHidden(true)
        }
        .font(.custom("Menlo", size: 11))
    }
}
