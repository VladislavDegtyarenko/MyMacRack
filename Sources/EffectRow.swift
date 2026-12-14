import SwiftUI

struct EffectRow: View {
    let rack: Rack
    let effect: Effect
    let open: () -> Void
    @Environment(\.colorScheme) private var scheme
    @GestureState private var offset: CGFloat = 0

    private var isMissing: Bool { rack.unavailableID == effect.id }
    private var active: Bool { !effect.isBypassed && !isMissing }
    private var mix: Binding<Double> {
        Binding(get: { effect.wet }, set: { v in rack.update(effect.id) { $0.wet = v } })
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "circle.grid.2x2.fill")
                .font(.system(size: 10)).foregroundStyle(.secondary.opacity(0.7))
                .frame(width: 14, height: 40).contentShape(Rectangle())
                .gesture(DragGesture().updating($offset) { drag, value, _ in
                    value = drag.translation.height
                }.onEnded {
                    let shift = Int(($0.translation.height / Layout.rowHeight).rounded())
                    withAnimation(.easeOut(duration: 0.15)) { rack.move(effect.id, by: shift) }
                })
                .help("Drag to reorder")
                .accessibilityLabel("Reorder \(effect.plugin.rawValue)")
                .accessibilityAction(named: "Move up") { rack.move(effect.id, by: -1) }
                .accessibilityAction(named: "Move down") { rack.move(effect.id, by: 1) }

            Button(action: open) {
                EffectArtwork(plugin: effect.plugin).frame(width: 40, height: 40)
                    .saturation(active ? 1 : 0).opacity(active ? 1 : 0.54)
            }
            .buttonStyle(.plain).accessibilityLabel("Open \(effect.plugin.rawValue)")
            .disabled(isMissing)
            VStack(spacing: 4) {
                HStack(spacing: 5) {
                    Button(action: open) {
                        Text(effect.plugin.rawValue)
                            .font(.system(size: 13, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.9)
                            .foregroundStyle(active ? .primary : .secondary)
                    }
                    .buttonStyle(.plain).disabled(isMissing).help("Open editor")
                    Text(isMissing ? "Error" : effect.plugin.format)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(isMissing ? Color.orange : .secondary)
                        .padding(.horizontal, 4).padding(.vertical, 2)
                        .background(.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 4))
                    Spacer(minLength: 0)
                    IconButton(symbol: "power", label: active ? "Bypass \(effect.plugin.rawValue)" : "Enable \(effect.plugin.rawValue)",
                               color: active ? .accent(scheme) : .secondary) {
                        rack.update(effect.id) { $0.isBypassed.toggle() }
                    }
                    .disabled(isMissing)
                    IconButton(symbol: "xmark", label: "Remove \(effect.plugin.rawValue)") {
                        if isMissing { rack.scene = .normal }
                        rack.effects.removeAll { $0.id == effect.id }
                    }
                }

                HStack(spacing: 8) {
                    Text("Dry/Wet").foregroundStyle(.secondary)
                    LevelSlider(value: mix, label: "\(effect.plugin.rawValue) Dry/Wet",
                                tint: active ? Color.accent(scheme) : .secondary)
                    Text(effect.wet.formatted(.percent.precision(.fractionLength(0))))
                        .monospacedDigit().frame(width: 36, alignment: .trailing)
                }
                .font(.system(size: 11, weight: .medium))
                .disabled(isMissing).opacity(active ? 1 : 0.6)
                .padding(.trailing, 5)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: Layout.rowHeight)
        .background(offset == 0 ? Color.clear : scheme == .dark ? .ink : .paper)
        .offset(y: offset).zIndex(offset == 0 ? 0 : 1)
        .contextMenu {
            Button("Move Up") { rack.move(effect.id, by: -1) }
            Button("Move Down") { rack.move(effect.id, by: 1) }
        }
    }
}
