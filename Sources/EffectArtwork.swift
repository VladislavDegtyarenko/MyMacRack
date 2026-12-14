import SwiftUI

extension Plugin {
    var tint: Color {
        switch self {
        case .equalizer: Color(red: 0.22, green: 0.74, blue: 1)
        case .compressor: Color(red: 1, green: 0.63, blue: 0.22)
        case .reverb: Color(red: 0.76, green: 0.56, blue: 1)
        case .filter: .signal
        }
    }
}

struct EffectArtwork: View, Equatable {
    let plugin: Plugin
    var intensity = 0.5

    var body: some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            let color = plugin.tint
            var grid = Path()
            for n in 1..<8 {
                let t = Double(n) / 8
                grid.move(to: CGPoint(x: w * t, y: 0))
                grid.addLine(to: CGPoint(x: w * t, y: h))
                grid.move(to: CGPoint(x: 0, y: h * t))
                grid.addLine(to: CGPoint(x: w, y: h * t))
            }
            context.stroke(grid, with: .color(color.opacity(0.18)), lineWidth: 0.5)
            let isLarge = w > 80
            if plugin == .reverb {
                let count = isLarge ? 75 : 12
                for index in 1..<count {
                    let x = Double(index) / Double(count)
                    let scale = 0.31 + 0.14 * sin(Double(index) * 1.7)
                    let radius = h * scale * exp(-x * (2.6 - intensity * 2))
                    let line = CGRect(x: w * x - 0.9, y: h * 0.5 - radius, width: 1.8, height: 2 * radius)
                    context.fill(Path(roundedRect: line, cornerRadius: 0.9), with: .color(color))
                }
            } else {
                var curve = Path()
                for i in 0...120 {
                    let x = Double(i) / 120
                    let y: Double
                    switch plugin {
                    case .equalizer:
                        y = 0.60 - (0.25 + 0.4 * intensity) * exp(-pow((x - 0.38) * 6, 2)) + 0.19 * exp(-pow((x - 0.71) * 7, 2))
                    case .compressor:
                        y = 0.94 - min(x, 0.53) * 1.08 - max(0, x - 0.53) * (0.55 - 0.45 * intensity)
                    default:
                        y = 0.26 + 0.64 / (1 + exp(-15 * (x - 0.22 - intensity * 0.6)))
                    }
                    let point = CGPoint(x: x * w, y: y * h)
                    if i == 0 {
                        curve.move(to: point)
                    } else {
                        curve.addLine(to: point)
                    }
                }
                context.stroke(curve, with: .color(color), lineWidth: isLarge ? 2 : 1.6)
                curve.addLine(to: CGPoint(x: w, y: h))
                curve.addLine(to: CGPoint(x: 0, y: h))
                context.fill(curve, with: .linearGradient(Gradient(colors: [color.opacity(0.44), .clear]),
                                                        startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
            }
        }
        .background(plugin.tint.opacity(0.09))
        .background(Color(red: 0.065, green: 0.075, blue: 0.10))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .accessibilityHidden(true)
    }
}
