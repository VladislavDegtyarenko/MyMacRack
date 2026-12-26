import SwiftUI

struct EffectRow: View {
    let rack: Rack
    let effect: Effect
    let open: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isMissing: Bool { rack.unavailableID == effect.id || rack.unavailable.contains(effect.id) }
    private var active: Bool { !effect.isBypassed && !isMissing }
    private var processing: Bool { active && !rack.isChainBypassed }
    private var bypassAction: String { effect.isBypassed ? "Enable" : "Bypass" }
    private var mix: Binding<Double> {
        Binding(get: { effect.wet }, set: { v in rack.update(effect.id) { $0.wet = v } })
    }

    var body: some View {
        HStack(spacing: 4) {
            Button {
                if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
                    toggleBypass()
                } else if rack.canOpenEditor(effect) {
                    open()
                }
            } label: {
                HStack(spacing: 4) {
                    EffectIcon(plugin: effect.plugin).equatable().frame(width: 38, height: 38)
                        .brightness(scheme == .light ? -0.13 : 0)
                        .saturation(processing ? 1 : 0).opacity(processing ? 1 : 0.54)
                        .padding(.trailing, 4)
                    Text(effect.plugin.rawValue)
                        .font(.system(size: 12.5, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.9)
                        .foregroundStyle(processing ? .primary : .secondary)
                    Text(isMissing ? "Error" : effect.plugin.format)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(isMissing ? Color.orange : .secondary)
                        .fixedSize()
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open \(effect.plugin.rawValue) \(effect.plugin.format)")
            .help(rack.canOpenEditor(effect) ? "Open editor. Shift-click to bypass." :
                "Enable audio, the chain and the effect to edit. Shift-click to \(bypassAction.lowercased()).")
            .disabled(isMissing)
            MixKnob(value: mix, label: "\(effect.plugin.rawValue) Dry/Wet",
                    tint: processing ? .accent(scheme) : .secondary)
                .disabled(isMissing).opacity(processing ? 1 : 0.65)
            IconButton(symbol: "power", label: "\(bypassAction) \(effect.plugin.rawValue) (Shift-click plug-in)",
                       color: active ? .accent(scheme) : .secondary, action: toggleBypass)
                .disabled(isMissing)
            IconButton(symbol: "xmark", label: "Remove \(effect.plugin.rawValue)") {
                if isMissing {
                    rack.scene = .normal
                }

                rack.effects.removeAll { $0.id == effect.id }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: processing)
        .frame(height: Layout.rowHeight)
        .contextMenu {
            if rack.unavailable.contains(effect.id) {
                Button("Retry") { rack.syncChain(retry: true) }
                if !effect.isBypassed {
                    Button("Bypass") { rack.update(effect.id) { $0.isBypassed = true } }
                }
                Divider()
            }
            Button("Move Up") { rack.move(effect.id, by: -1) }
            Button("Move Down") { rack.move(effect.id, by: 1) }
        }
    }

    private func toggleBypass() {
        rack.update(effect.id) { $0.isBypassed.toggle() }
    }
}
