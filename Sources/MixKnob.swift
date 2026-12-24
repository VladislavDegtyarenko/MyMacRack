import SwiftUI

struct MixKnob: View {
    @Binding var value: Double
    let label: String
    let tint: Color
    @GestureState private var drag: (y: CGFloat, wet: Double, fine: Bool)?
    @State private var hovered = false

    private let travel: CGFloat = 160
    private let fineFactor: CGFloat = 4
    private let sweep = 280.0
    private var percent: String {
        if drag?.fine == true && value > 0 && value < 1 {
            return String(format: "%.1f%%", value * 100)
        }

        return "\(Int((value * 100).rounded()))%"
    }

    var body: some View {
        HStack(spacing: 6) {
            ZStack {
                arc(1, color: .primary.opacity(0.13))
                arc(value, color: tint)
                Capsule().fill(tint)
                    .frame(width: 2, height: 5)
                    .offset(y: -5)
                    .rotationEffect(.degrees((value - 0.5) * sweep))
            }
            .frame(width: 18, height: 18)
            Text(percent).font(.system(size: 11.5, weight: .medium)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.85).frame(width: 34, alignment: .trailing)
        }
        .padding(.horizontal, 4)
        .frame(height: 30)
        .background(.primary.opacity(hovered || drag != nil ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 7))
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($drag) { gesture, state, _ in
                // Scale only new movement so changing Command mid-drag never jumps.
                let fine = NSApp.currentEvent?.modifierFlags.contains(.command) == true
                let y = gesture.translation.height
                let delta = (y - (state?.y ?? 0)) / (fine ? travel * fineFactor : travel)
                let previous = state?.wet ?? value
                let next = min(1, max(0, previous - delta))
                state = (y, next, fine)
                if next != previous {
                    value = next
                }
            })
        .focusable(interactions: .activate)
        .onKeyPress(keys: [.upArrow, .rightArrow]) { _ in step(1); return .handled }
        .onKeyPress(keys: [.downArrow, .leftArrow]) { _ in step(-1); return .handled }
        .help("Drag up or down for Dry/Wet. Hold ⌘ for fine adjustment.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(percent)
        .accessibilityAdjustableAction { step($0 == .increment ? 1 : -1) }
    }

    private func arc(_ fraction: Double, color: Color) -> some View {
        Circle().trim(from: 0, to: fraction * sweep / 360)
            .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            .rotationEffect(.degrees(-90 - sweep / 2))
    }

    private func step(_ direction: Double) {
        value = min(1, max(0, value + direction * 0.01))
    }
}
