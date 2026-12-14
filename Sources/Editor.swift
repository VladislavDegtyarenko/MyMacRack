import SwiftUI

struct Editor: View {
    let rack: Rack
    let id: UUID
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if let effect = rack.effects.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Text(effect.plugin.rawValue).font(.title2.bold())
                    Spacer()
                    Text(effect.plugin.format).foregroundStyle(.secondary)
                }
                EffectArtwork(plugin: effect.plugin, intensity: effect.parameters[0])
                    .frame(height: 124)
                ForEach(Array(effect.plugin.parameters.enumerated()), id: \.offset) { index, name in
                    HStack {
                        Text(name).frame(width: 100, alignment: .leading)
                        LevelSlider(value: Binding(get: { effect.parameters[index] }, set: { value in
                            rack.update(id) { $0.parameters[index] = value }
                        }), label: name, tint: effect.plugin.tint)
                        Text(effect.parameters[index].formatted(.percent.precision(.fractionLength(0))))
                            .monospacedDigit().frame(width: 46, alignment: .trailing)
                    }
                }
                Divider()
                Text("Editor preview · Simulated controls, no audio processing")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .padding(22).frame(width: 454)
            .background(scheme == .dark ? Color.ink : .paper)
        }
    }
}
