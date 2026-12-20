import SwiftUI

struct OutputControls: View {
    @Bindable var rack: Rack
    @Environment(\.colorScheme) private var scheme

    private var volumeDisabled: Bool {
        rack.session != nil && !rack.live.usesSoftware && rack.live.selected?.volume == nil
    }

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Image(systemName: rack.output.symbol)
                    .font(.system(size: 23, weight: .medium))
                    .frame(width: 44, height: 44)
                    .foregroundStyle(Color.accent(scheme))
                    .background(Color.accent(scheme).opacity(0.11), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 4) {
                    Menu {
                        Button {
                            if let session = rack.session {
                                session.select(nil)
                            } else {
                                rack.followsSystem = true
                                rack.output = .speakers
                                rack.scene = .normal
                            }
                        } label: {
                            Label("System Default", systemImage: rack.followsSystem ? "checkmark" : "speaker.wave.2")
                        }
                        Divider()
                        ForEach(rack.session == nil ? Output.samples : rack.live.devices.map(\.output)) { device in
                            Button {
                                if let session = rack.session {
                                    if let selected = rack.live.devices.first(where: { $0.output.id == device.id }) {
                                        session.select(selected)
                                    }
                                } else {
                                    rack.output = device
                                    rack.followsSystem = false
                                    rack.scene = .normal
                                }
                            } label: {
                                Label(device.rawValue, systemImage: device == rack.output && !rack.followsSystem ? "checkmark" : device.symbol)
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(rack.output.rawValue).lineLimit(1).truncationMode(.middle).font(.system(size: 16, weight: .semibold))
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                        }
                    }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden)
                    .tint(Color.primary).accessibilityLabel("Output, \(rack.output.rawValue)")
                    if rack.session != nil && rack.live.selected == nil {
                        Text("Output unavailable")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .lineLimit(1).minimumScaleFactor(0.9)
                    } else {
                        HStack(spacing: 8) {
                            Menu {
                                ForEach(rack.live.selected?.rates ?? [44_100, 48_000, 96_000], id: \.self) { rate in
                                    Button(rateLabel(rate)) { changeFormat(rate: true, value: rate) }
                                }
                            } label: {
                                optionLabel(rateLabel(rack.device.rate))
                            }
                            .compactMenu().tint(Color.secondary).accessibilityLabel("Sample rate")
                            .disabled(rack.live.selected?.rates.count == 1)
                            .help(rack.live.selected?.rates.count == 1 ? "Sample rate is fixed on this output" : "Change sample rate")
                            Text("·").foregroundStyle(.secondary)
                            Menu {
                                ForEach(rack.live.selected?.buffers ?? [64, 128, 256, 512, 1_024], id: \.self) { buffer in
                                    Button("\(buffer) samples") { changeFormat(rate: false, value: buffer) }
                                }
                            } label: {
                                optionLabel("\(rack.device.buffer) samples")
                            }
                            .compactMenu().tint(Color.secondary).accessibilityLabel("Buffer size")
                            .disabled(rack.live.selected?.buffers.count == 1)
                            .help(rack.live.selected?.buffers.count == 1 ? "Buffer size is fixed on this output" : "Change buffer size")
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                Text(rack.followsSystem ? "Default" : "Fixed")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(.primary.opacity(0.06), in: Capsule())
            }
            HStack(spacing: 9) {
                IconButton(symbol: rack.device.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                           label: rack.device.isMuted ? "Unmute" : "Mute", color: .primary) {
                    rack.device.isMuted.toggle()
                    rack.session?.setMuted(rack.device.isMuted, for: rack.output.id)
                }.disabled(rack.session != nil && !rack.live.usesSoftware && (volumeDisabled || rack.live.selected?.isMuted == nil))
                LevelSlider(value: Binding(get: { rack.device.volume }, set: rack.setVolume), label: "Volume", tint: Color.accent(scheme), thickness: 6)
                    .disabled(volumeDisabled)
                    .opacity(rack.device.isMuted || (volumeDisabled) ? 0.42 : 1)
                Text(volumeDisabled ? "N/A" : rack.device.isMuted ? "Mute" : rack.device.volume.formatted(.percent.precision(.fractionLength(0))))
                    .font(.system(size: 13, weight: .medium)).monospacedDigit()
                    .frame(width: 40, alignment: .trailing)
            }
            if rack.live.usesSoftware {
                HStack {
                    Text(rack.keysUnavailable ? "Software volume · Slider only" : "Software volume · Keys active")
                    Spacer()
                    if rack.keysUnavailable {
                        Button("Enable keys") {
                            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
                            _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
                            rack.syncVolumeKeys()
                        }
                        .controlSize(.small)
                        .help("Allow MyMacRack in Privacy & Security > Accessibility, then retry.")
                    }
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    rack.syncVolumeKeys()
                }
                Text("Stopping MyMacRack restores full device output.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            } else if rack.live.selected?.volume == nil && rack.live.selected != nil {
                Text("Enable audio to use software volume.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if rack.showMeter || rack.showSpectrum {
                let dark = rack.alwaysDarkAnalyzers || scheme == .dark
                let divider = Color.primary.opacity(0.12).frame(height: 1).padding(.horizontal, 12)
                VStack(spacing: 0) {
                    if rack.showSpectrum && rack.spectrumFirst {
                        OutputSpectrum(rack: rack)
                        if rack.showMeter { divider }
                    }
                    if rack.showMeter {
                        Meter(rack: rack)
                    }
                    if rack.showSpectrum && !rack.spectrumFirst {
                        if rack.showMeter { divider }
                        OutputSpectrum(rack: rack)
                    }
                }
                .environment(\.colorScheme, dark ? .dark : .light)
                .background(dark ? Color.meterBackground : Color.paper, in: RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke((dark ? Color.white : .black).opacity(0.07), lineWidth: 0.6))
            }
        }
        .padding(14)
        .background(scheme == .dark ? Color.white.opacity(0.055) : .white, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(.primary.opacity(0.07), lineWidth: 0.7))
    }

    private func changeFormat(rate: Bool, value: Int) {
        if let session = rack.session {
            session.setFormat(rate: rate, value: value, for: rack.output.id)
        } else if rate {
            rack.device.rate = value
        } else {
            rack.device.buffer = value
        }
    }

    /** Uses one fractional digit only for non-integer rates. */
    private func rateLabel(_ rate: Int) -> String {
        String(format: rate % 1_000 == 0 ? "%.0f kHz" : "%.1f kHz", Double(rate) / 1_000)
    }

    private func optionLabel(_ text: String) -> some View {
        HStack(spacing: 4) {
            Text(text)
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
        }
        .font(.system(size: 12)).foregroundStyle(.secondary)
    }
}
