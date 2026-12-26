import SwiftUI

/** Match the picker's effect groups, including the three examples without catalog metadata. */
struct EffectIcon: View, Equatable {
    let plugin: Plugin

    private var family: String {
        if plugin.name.contains("Pro-Q") { return "EQ" }
        if plugin.name.contains("Pro-C") { return "Dynamics" }
        if plugin.name.contains("Supermassive") { return "Reverb" }
        return plugin.effectType ?? ""
    }

    private var style: (tint: Color, symbol: String?) {
        switch family {
        case "EQ": (Plugin.equalizer.tint, nil)
        case "Dynamics": (Plugin.compressor.tint, nil)
        case "Reverb": (Plugin.reverb.tint, nil)
        case "Filter": (.signal, "line.3.horizontal.decrease")
        case "Delay": (.pink, "wave.3.right")
        case "Modulation": (.indigo, "waveform.path")
        case "Pitch Shift": (.indigo, "tuningfork")
        case "Distortion": (.red, "bolt.fill")
        case "Analyzer": (.signal, "chart.bar.fill")
        default: (.signal, "slider.horizontal.3")
        }
    }

    var body: some View {
        let (color, symbol) = style
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(color.opacity(0.13))
            if let symbol {
                Image(systemName: symbol).font(.system(size: 18)).foregroundStyle(color)
            } else {
                curves(color)
            }
        }
        .accessibilityHidden(true)
    }

    private func curves(_ color: Color) -> some View {
        let type = family
        return Canvas { context, size in
            context.scaleBy(x: size.width / 38, y: size.height / 38)
            for index in 0..<5 {
                let i = CGFloat(index)
                var line = Path()
                switch type {
                case "EQ":
                    line.move(to: CGPoint(x: 4, y: 21))
                    line.addCurve(to: CGPoint(x: 20, y: 18), control1: CGPoint(x: 12, y: 21),
                                  control2: CGPoint(x: 12, y: -8 + 5 * i))
                    line.addCurve(to: CGPoint(x: 34, y: 18), control1: CGPoint(x: 27, y: 40 - 5 * i),
                                  control2: CGPoint(x: 28, y: 18))
                case "Dynamics":
                    line.addLines([CGPoint(x: 6, y: 31 - 3 * i), CGPoint(x: 20, y: 15 + i), CGPoint(x: 32, y: 10 + 2 * i)])
                case "Reverb":
                    let x = 7 + 6 * i
                    line.move(to: CGPoint(x: x, y: 29))
                    line.addCurve(to: CGPoint(x: x, y: 9), control1: CGPoint(x: x - 9, y: 21),
                                  control2: CGPoint(x: x + 9, y: 17))
                default: return
                }
                context.stroke(line, with: .color(color.opacity(1 - 0.17 * Double(index))),
                               style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            }
        }
    }
}
