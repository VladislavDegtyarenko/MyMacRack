import SwiftUI

struct OutputControls: View {
    @Bindable var rack: Rack
    @Environment(\.colorScheme) private var scheme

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
                            rack.followsSystem = true
                            rack.output = .speakers
                            rack.scene = .normal
                        } label: {
                            Label("System Default", systemImage: rack.followsSystem ? "checkmark" : "speaker.wave.2")
                        }
                        Divider()
                        ForEach(Output.allCases, id: \.self) { device in
                            Button {
                                rack.output = device
                                rack.followsSystem = false
                                rack.scene = .normal
                            } label: {
                                Label(device.rawValue, systemImage: device == rack.output && !rack.followsSystem ? "checkmark" : device.symbol)
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(rack.output.rawValue).font(.system(size: 16, weight: .semibold))
                            Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                        }
                    }
                    .compactMenu().tint(Color.primary).accessibilityLabel("Output, \(rack.output.rawValue)")
                    HStack(spacing: 8) {
                        Menu {
                            ForEach([44_100, 48_000, 96_000], id: \.self) { rate in
                                Button(rateLabel(rate)) { rack.device.rate = rate }
                            }
                        } label: {
                            optionLabel(rateLabel(rack.device.rate))
                        }
                        .compactMenu().tint(Color.secondary).accessibilityLabel("Sample rate")
                        Text("·").foregroundStyle(.secondary)
                        Menu {
                            ForEach([64, 128, 256, 512, 1_024], id: \.self) { buffer in
                                Button("\(buffer) samples") { rack.device.buffer = buffer }
                            }
                        } label: {
                            optionLabel("\(rack.device.buffer) samples")
                        }
                        .compactMenu().tint(Color.secondary).accessibilityLabel("Buffer size")
                    }
                }
                Spacer(minLength: 0)
                Text(rack.followsSystem ? "Default" : "Fixed")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(.primary.opacity(0.06), in: Capsule())
            }
            HStack(spacing: 9) {
                IconButton(symbol: rack.device.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                           label: rack.device.isMuted ? "Unmute" : "Mute", color: .primary) {
                    rack.device.isMuted.toggle()
                }
                LevelSlider(value: $rack.device.volume, label: "Volume", tint: Color.accent(scheme), thickness: 6)
                    .opacity(rack.device.isMuted ? 0.42 : 1)
                Text(rack.device.isMuted ? "Mute" : rack.device.volume.formatted(.percent.precision(.fractionLength(0))))
                    .font(.system(size: 13, weight: .medium)).monospacedDigit()
                    .frame(width: 40, alignment: .trailing)
            }
            Meter(rack: rack)
        }
        .padding(14)
        .background(scheme == .dark ? Color.white.opacity(0.055) : .white, in: RoundedRectangle(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(.primary.opacity(0.07), lineWidth: 0.7))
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
