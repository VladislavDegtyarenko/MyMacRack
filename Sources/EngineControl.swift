import SwiftUI

struct EngineControl: View {
    @Bindable var rack: Rack
    @Environment(\.colorScheme) private var scheme

    private var status: String {
        if rack.live.isOn && (rack.hostFailed || rack.mutedByFailure) {
            return "Paused"
        }

        if rack.switching || (rack.live.isOn && rack.hostLoading) {
            return "Connecting…"
        }

        if rack.live.waiting && rack.live.isOn {
            return "Waiting…"
        }


        return rack.live.isOn ? "Audio on" : "Enable audio"
    }

    var body: some View {
        Button {
            rack.switching = true
            rack.session?.enable(!rack.live.isOn)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "power")
                Text(status)
            }
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(rack.live.isOn ? Color.accent(scheme) : Color.primary)
            .padding(.horizontal, 9).frame(height: 26)
            .background((rack.live.isOn ? Color.accent(scheme) : Color.primary).opacity(0.1), in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(rack.switching || (!rack.live.isOn && (rack.live.selected == nil || rack.hostFailed)))
        .help(rack.live.isOn ? "Stop capture and restore direct playback" : "Route system audio through MyMacRack")
    }
}
