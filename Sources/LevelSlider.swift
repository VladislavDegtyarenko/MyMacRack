import SwiftUI

struct LevelSlider: View {
    @Binding var value: Double
    let label: String
    let tint: Color
    var thickness: CGFloat = 4
    @State private var hovered = false

    var body: some View {
        GeometryReader { proxy in
            let knob = thickness + 9
            let travel = max(1, proxy.size.width - knob)
            let x = travel * value
            ZStack(alignment: .leading) {
                Capsule().fill(.primary.opacity(0.13)).frame(height: thickness)
                Capsule().fill(tint).frame(width: x + knob / 2, height: thickness)
                Circle().fill(.white).frame(width: knob, height: knob)
                    .overlay(Circle().stroke(.black.opacity(0.14), lineWidth: 0.6))
                    .shadow(color: .black.opacity(0.24), radius: 1.5, y: 1)
                    .scaleEffect(hovered ? 1.12 : 1)
                    .offset(x: x)
            }
            .frame(height: proxy.size.height)
            .contentShape(Rectangle())
            .onHover { hovered = $0 }
            .gesture(DragGesture(minimumDistance: 0).onChanged {
                value = min(1, max(0, ($0.location.x - knob / 2) / travel))
            })
        }
        .frame(height: 22)
        .focusable()
        .onKeyPress(.leftArrow) { value = max(0, value - 0.01); return .handled }
        .onKeyPress(.rightArrow) { value = min(1, value + 0.01); return .handled }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(value.formatted(.percent.precision(.fractionLength(0))))
        .accessibilityAdjustableAction { direction in
            value = max(0, min(1, value + (direction == .increment ? 0.01 : -0.01)))
        }
    }
}
