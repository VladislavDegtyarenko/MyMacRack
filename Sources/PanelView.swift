import SwiftUI

struct PanelView: View {
    @Bindable var rack: Rack
    var openEditor: (Effect) -> Void = { _ in }
    var settings: () -> Void = {}
    var closeUnused: () -> Void = {}
    var maxHeight: CGFloat = 800
    @Environment(\.colorScheme) private var scheme
    @State private var isPasting = false
    @State private var isSaving = false
    @State private var presetName = ""
    @State private var didCopy = false

    private var accent: Color { Color.accent(scheme) }
    private var hasNotice: Bool { ![.normal, .clipping].contains(rack.scene) }
    private var listHeight: CGFloat {
        let needed = CGFloat(max(2, rack.effects.count)) * Layout.rowHeight
        return min(needed, max(50, maxHeight - (hasNotice ? 470 : 370)))
    }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.bottom, 12)
            if hasNotice {
                Notice(rack: rack, settings: settings).padding(.bottom, 10)
            }
            OutputControls(rack: rack)
            chainToolbar.padding(.top, 16).padding(.bottom, 10)
            effectList
            addMenu.padding(.top, 10)
        }
        .padding(14).frame(width: Layout.width)
        .background(scheme == .dark ? Color.ink : Color.paper)
        .clipShape(RoundedRectangle(cornerRadius: Layout.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Layout.radius, style: .continuous).strokeBorder(.primary.opacity(0.14)))
        .onChange(of: rack.effects.map(\.id)) { closeUnused() }
        .alert("Save Preset", isPresented: $isSaving) {
            TextField("Preset name", text: $presetName)
            Button("Cancel", role: .cancel) {}
            Button(rack.presets[presetName] == nil ? "Save" : "Replace") {
                rack.presets[presetName] = rack.effects
            }.disabled(presetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } message: { Text("Save an independent copy of the active chain.") }
        .alert("Paste into \(rack.device.isGlobal ? "Global" : rack.output.rawValue)?", isPresented: $isPasting) {
            Button("Replace") { rack.insert(rack.copied) }
            Button("Append") { rack.insert(rack.copied, append: true) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(rack.device.isGlobal ? "All outputs using Global will share the new chain." : "Replace the current effects or add the copy at the end.")
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "waveform").font(.system(size: 17, weight: .bold)).foregroundStyle(accent)
            Text("Tonebar").font(.system(size: 16, weight: .bold))
            Text("AUDIO DEMO").font(.system(size: 9, weight: .semibold)).tracking(0.6)
                .foregroundStyle(.secondary).padding(.horizontal, 5).padding(.vertical, 3)
                .overlay(RoundedRectangle(cornerRadius: 5).stroke(.secondary.opacity(0.35)))
                .help("Simulated signal and devices. System audio is unchanged.")
            Spacer()
            IconButton(symbol: rack.isDark ? "sun.max" : "moon", label: "Switch appearance") { rack.isDark.toggle() }
            IconButton(symbol: rack.isPinned ? "pin.fill" : "pin", label: rack.isPinned ? "Unpin panel" : "Pin panel",
                       color: rack.isPinned ? accent : .secondary) { rack.isPinned.toggle() }
            IconButton(symbol: "gearshape", label: "Settings", action: settings)
        }.padding(.horizontal, 3)
    }

    private var chainToolbar: some View {
        HStack(spacing: 5) {
            HStack(spacing: 2) {
                ForEach([true, false], id: \.self) { global in
                    let selected = rack.device.isGlobal == global
                    Button {
                        rack.device.isGlobal = global
                        rack.scene = .normal
                    } label: {
                        Text(global ? "Global" : "Device")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(selected ? .primary : .secondary)
                            .frame(width: 65, height: 25)
                            .background(selected ? (scheme == .dark ? .white.opacity(0.16) : .white) : .clear,
                                        in: RoundedRectangle(cornerRadius: 6))
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .help(global ? "Shared across outputs" : "Only for \(rack.output.rawValue)")
                }
            }
            .padding(3).background(.primary.opacity(0.065), in: RoundedRectangle(cornerRadius: 9))
            Spacer()
            Menu {
                Button("Save Preset…") { presetName = ""; isSaving = true }
                Divider()
                ForEach(rack.presets.keys.sorted(), id: \.self) { name in
                    Button(name) { rack.insert(rack.presets[name] ?? []) }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "slider.horizontal.3")
                    Text("Presets")
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                }.font(.system(size: 12, weight: .medium))
            }.compactMenu()
            Divider().frame(height: 15).padding(.horizontal, 3)
            IconButton(symbol: didCopy ? "checkmark" : "doc.on.doc", label: "Copy Chain",
                       color: didCopy ? accent : .secondary) {
                rack.copied = rack.effects
                didCopy = true
                Task {
                    try? await Task.sleep(for: .seconds(1))
                    didCopy = false
                }
            }.disabled(rack.effects.isEmpty)
            IconButton(symbol: "doc.on.clipboard", label: "Paste Chain") {
                if rack.effects.isEmpty {
                    rack.insert(rack.copied)
                } else {
                    isPasting = true
                }
            }.disabled(rack.copied.isEmpty).opacity(rack.copied.isEmpty ? 0.42 : 1)
        }
    }

    private var effectList: some View {
        Group {
            if rack.effects.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "waveform.path").font(.system(size: 26)).foregroundStyle(.secondary)
                    Text("No effects").font(.headline)
                    Text("Add an effect or paste a chain.").font(.system(size: 12)).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(rack.effects) { effect in
                            EffectRow(rack: rack, effect: effect) { openEditor(effect) }
                                .overlay(alignment: .bottom) {
                                    if effect.id != rack.effects.last?.id {
                                        Divider().padding(.leading, 80).padding(.trailing, 14)
                                    }
                                }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
            }
        }
        .frame(height: listHeight)
        .background(scheme == .dark ? .white.opacity(0.055) : .white, in: RoundedRectangle(cornerRadius: 14))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.primary.opacity(0.07)))
    }

    private var addMenu: some View {
        Menu {
            ForEach(Plugin.allCases, id: \.self) { plugin in
                Button("\(plugin.rawValue)  ·  \(plugin.format)") { rack.effects.append(Effect(plugin: plugin)) }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus").fontWeight(.semibold)
                Text("Add Effect").fontWeight(.semibold)
            }.foregroundStyle(accent)
        }.menuStyle(.borderlessButton).menuIndicator(.hidden)
            .frame(maxWidth: .infinity, minHeight: 34)
            .background(accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 10))
    }
}
