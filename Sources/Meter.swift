import SwiftUI

struct Meter: View {
    let rack: Rack
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let ticks = [-60, -48, -36, -24, -18, -12, -6, 0]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !rack.isAnimating || reduceMotion)) { context in
            let time = rack.isAnimating && !reduceMotion ? context.date.timeIntervalSinceReferenceDate : 0
            VStack(spacing: 4) {
                ForEach(0..<2, id: \.self) { channel in
                    channelMeter(channel, time: time)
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
                .foregroundStyle(.white.opacity(0.65))
                .frame(height: 12)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(Color(red: 0.06, green: 0.075, blue: 0.09), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(.white.opacity(0.07), lineWidth: 0.6))
        .contentShape(Rectangle())
        .onTapGesture { rack.resetMeters() }
        .accessibilityAction(named: "Reset peak and RMS") { rack.resetMeters() }
        .help("RMS / Peak / Peak Hold · Before volume\nClick to reset peak and RMS")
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
            Text(label).foregroundStyle(.white.opacity(0.82)).frame(width: 8)
            Canvas { context, size in
                let count = 80
                let step = size.width / Double(count)
                for index in 0..<count {
                    let position = Double(index) / Double(count)
                    let hue = position < fraction(-12) ? Color.signal : position < fraction(-3) ? Color.orange : Color.red
                    let opacity = position > fraction(max(peak, rms)) || (!live && isQuiet) ? 0.14 : position < fraction(rms) ? 1 : 0.56
                    let rect = CGRect(x: Double(index) * step, y: 1, width: step - 0.8, height: size.height - 2)
                    context.fill(Path(roundedRect: rect, cornerRadius: 0.5), with: .color(hue.opacity(opacity)))
                }

                if rack.holdEnabled && (live ? rack.levels[channel].held >= -60 : !isQuiet) {
                    let duration = max(0.01, rack.holdSeconds)
                    let cycle = time.truncatingRemainder(dividingBy: duration) / duration
                    let held = live ? rack.levels[channel].held : max(peak, -2.5 - side - max(0, cycle - 0.85) * 25)
                    let x = min(size.width - 1.5, fraction(held) * size.width)
                    context.fill(Path(CGRect(x: x, y: 0, width: 1.5, height: size.height)), with: .color(.white))
                }
            }
            .frame(height: 10)
            Text(isQuiet || maximum < -99 ? "−∞" : String(format: "%.1f", maximum))
                .foregroundStyle(maximum > 0 ? .red : .white)
                .frame(width: 36, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .medium, design: .monospaced))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label == "L" ? "Left channel" : "Right channel")
        .accessibilityValue(isQuiet ? "Silent" : String(format: "Maximum peak %.1f, RMS %.1f dBFS", maximum, rms))
    }
}
