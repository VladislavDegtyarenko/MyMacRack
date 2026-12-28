import SwiftUI

struct PanelView: View {
    @Bindable var rack: Rack
    var openEditor: (Effect) -> Void = { _ in }
    var settings: () -> Void = {}
    var closeUnused: () -> Void = {}
    var themeChanged: (Theme) -> Void = { _ in }
    var maxHeight: CGFloat = 800
    @Environment(\.colorScheme) private var scheme
    @State private var isPasting = false
    @State private var isLoadingPreset = false
    @State private var isSaving = false
    @State private var presetName = ""
    @State private var didCopy = false

    private var accent: Color { Color.accent(scheme) }
    private var audioNotice: Bool {
        rack.session != nil && (rack.live.captureDenied || rack.live.waiting || rack.live.issue != nil || rack.hostFailed || rack.failedEffect != nil || rack.hostIssue != nil || rack.saveIssue != nil || rack.stateIssue != nil)
    }

    private var hasNotice: Bool { audioNotice || ![.normal, .clipping].contains(rack.scene) }
    private var availableHeight: CGFloat {
        let volumeHeight: CGFloat = rack.live.usesSoftware ? 56 : (rack.live.software == nil ? 0 : 24)
        let meterHeight = rack.showMeter ? CGFloat(rack.meterHeight) + (rack.showSpectrum ? 0 : Meter.topInset) : 0
        let spacing: CGFloat = rack.showMeter || rack.showSpectrum ? 8 + AnalyzerResizeHandle.bottomInset : 0
        return maxHeight - volumeHeight - meterHeight - spacing - (hasNotice ? 318 : 218)
    }

    /** Preserve room for Add Effect on short screens without changing the saved height. */
    private var spectrumLimit: Int {
        let minimumList: CGFloat = rack.effects.isEmpty ? 96 : 50
        return AnalyzerHeight.spectrum.clamped(Int(availableHeight - minimumList))
    }

    private var listHeight: CGFloat {
        let needed = rack.effects.isEmpty ? 144 : CGFloat(rack.effects.count) * Layout.rowHeight + Layout.addHeight
        let spectrumHeight = rack.showSpectrum ? CGFloat(min(rack.spectrumHeight, spectrumLimit)) : 0
        return min(needed, max(50, availableHeight - spectrumHeight))
    }

    var body: some View {
        VStack(spacing: 0) {
            header.padding(.bottom, 16)
            if audioNotice {
                AudioNotice(rack: rack).padding(.bottom, 10)
            } else if hasNotice {
                Notice(rack: rack, settings: settings).padding(.bottom, 10)
            }
            OutputControls(rack: rack, spectrumLimit: spectrumLimit)
                .zIndex(1)
            chainToolbar.padding(.top, 12).padding(.bottom, 6)
                .alert("Replace \(rack.device.isGlobal ? "Global" : rack.output.rawValue) chain?", isPresented: $isLoadingPreset) {
                    Button("Cancel", role: .cancel) {}
                    Button("Replace", role: .destructive) {
                        if let preset = rack.presets[presetName] {
                            rack.insert(preset)
                        }
                    }
                } message: {
                    Text(rack.device.isGlobal
                         ? "Load “\(presetName)” for all outputs using Global."
                         : "Load “\(presetName)” only for this device.")
                }
            effectList
        }
        .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 4)
        .frame(width: Layout.width)
        .background(scheme == .dark ? Color.ink : Color.paper)
        .clipShape(RoundedRectangle(cornerRadius: Layout.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Layout.radius, style: .continuous).strokeBorder(.primary.opacity(0.14)))
        .onChange(of: rack.effects.map(\.id)) { closeUnused() }
        .onChange(of: rack.theme) { themeChanged(rack.theme) }
        .onChange(of: rack.output.id) {
            isLoadingPreset = false
            isPasting = false
            isSaving = false
        }
        .alert("Save Preset", isPresented: $isSaving) {
            TextField("Preset name", text: $presetName)
            Button("Cancel", role: .cancel) {}
            Button(rack.presets[presetName] == nil ? "Save" : "Replace") {
                rack.presets[presetName] = rack.captureChain()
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
            Image(nsImage: AppIcon.image(dark: scheme == .dark))
                .resizable().frame(width: 28, height: 28)
                .accessibilityHidden(true)
            Text("MyMacRack").font(.system(size: 16, weight: .bold))
            if rack.session != nil {
                EngineControl(rack: rack)
            }
            Spacer()
            ThemeButton(theme: $rack.theme)
            IconButton(symbol: rack.isPinned ? "pin.fill" : "pin", label: rack.isPinned ? "Unpin panel" : "Pin panel",
                       color: rack.isPinned ? accent : .secondary) { rack.isPinned.toggle() }
            IconButton(symbol: "gearshape", label: "Settings", action: settings)
        }
    }

    private var chainToolbar: some View {
        HStack(spacing: 5) {
            HStack(spacing: 2) {
                ForEach([true, false], id: \.self) { global in
                    let selected = rack.device.isGlobal == global
                    Button {
                        rack.device.isGlobal = global
                        rack.syncChain()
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
            IconButton(symbol: "power", label: rack.isChainBypassed ? "Turn Global Bypass off" : "Turn Global Bypass on",
                       color: rack.isChainBypassed || rack.effects.isEmpty ? .secondary : accent,
                       keepsColorOnHover: true) {
                rack.isChainBypassed.toggle()
            }
            .accessibilityValue(rack.isChainBypassed ? "Global Bypass on" : "Global Bypass off")
            .disabled(rack.effects.isEmpty)
            Menu {
                Button("Save Preset…") { presetName = ""; isSaving = true }
                Divider()
                ForEach(rack.presets.keys.sorted(), id: \.self) { name in
                    Button(name) {
                        presetName = name
                        isLoadingPreset = true
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "slider.horizontal.3")
                    Text("Presets")
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold))
                }.font(.system(size: 12, weight: .medium))
            }.compactMenu().disabled(rack.session != nil && rack.output.id.isEmpty)
            Divider().frame(height: 15).padding(.horizontal, 3)
            Menu {
                Button("Copy Chain", systemImage: "doc.on.doc") {
                    rack.copied = rack.captureChain()
                    didCopy = true
                    Task {
                        try? await Task.sleep(for: .seconds(1))
                        didCopy = false
                    }
                }.disabled(rack.effects.isEmpty)
                Button("Paste Chain", systemImage: "doc.on.clipboard") {
                    if rack.effects.isEmpty {
                        rack.insert(rack.copied)
                    } else {
                        isPasting = true
                    }
                }.disabled(rack.copied.isEmpty)
            } label: {
                Image(systemName: didCopy ? "checkmark" : "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(didCopy ? accent : .secondary)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .modifier(PanelMenuStyle())
            .accessibilityLabel("Chain actions").help("Copy or paste chain")
        }
    }

    private var effectList: some View {
        Group {
            if rack.effects.isEmpty {
                PluginPicker(rack: rack, openEditor: openEditor)
            } else {
                EffectList(rack: rack, openEditor: openEditor)
            }
        }
        .frame(height: listHeight)
    }
}
