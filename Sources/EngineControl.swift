import SwiftUI

struct EngineControl: View {
    @Bindable var rack: Rack
    @Environment(\.colorScheme) private var scheme

    private var status: (symbol: String, description: String) {
        if rack.live.isOn && (rack.hostFailed || rack.mutedByFailure) {
            return ("pause.fill", "Audio paused")
        }

        if rack.switching || (rack.live.isOn && rack.hostLoading) {
            return ("arrow.triangle.2.circlepath", "Connecting")
        }

        if rack.live.isOn && rack.live.waiting {
            return ("hourglass", "Waiting for output")
        }

        return ("power", rack.live.isOn ? "Audio on" : "Audio off")
    }

    var body: some View {
        let action = rack.live.isOn ? "Disable audio" : "Enable audio"
        let foreground: Color = scheme == .dark ? .black : .white
        Button {
            rack.switching = true
            rack.session?.enable(!rack.live.isOn)
        } label: {
            Image(systemName: status.symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(rack.live.isOn ? foreground : Color.primary)
                .frame(width: 26, height: 26)
                .background(rack.live.isOn ? Color.accent(scheme) : Color.primary.opacity(0.1), in: Circle())
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(rack.switching || (!rack.live.isOn && (rack.live.selected == nil || rack.hostFailed)))
        .accessibilityLabel(action)
        .accessibilityValue(status.description)
        .help(rack.switching ? status.description : "\(status.description). \(action)")
    }
}
