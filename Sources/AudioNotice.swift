import SwiftUI

struct AudioNotice: View {
    let rack: Rack

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if rack.live.captureDenied {
                Label("System audio access required", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 13, weight: .semibold))
                Text("Effects are off. Enable MyMacRack under System Audio Recording Only, then try again.")
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Open System Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    Button("Try Again") {
                        rack.switching = true
                        rack.session?.enable(true)
                    }
                    .disabled(rack.live.selected == nil || rack.hostFailed || rack.switching)
                }
                .controlSize(.small)
            } else if let issue = rack.live.issue {
                Text(issue)
                if !rack.live.isOn {
                    Text("Direct playback is active.")
                }
            } else if rack.live.waiting {
                Text(rack.live.isOn ? "Waiting for the selected output. Playback is paused." : "Select an available output.")
            }

            if let issue = rack.saveIssue ?? rack.stateIssue {
                Text(issue)
            }

            if rack.hostFailed {
                Text("Effects stopped. Audio is paused.")
                Button("Restart Effects") { rack.startHost(manual: true) }
                    .controlSize(.small)
            } else if let effect = rack.failedEffect {
                let muted = rack.mutedByFailure
                Text(effect.plugin.rawValue + (muted ? " unavailable. Audio paused." : " unavailable. Bypassed."))
                    .lineLimit(2)
                HStack {
                    Button("Retry") { rack.syncChain(retry: true) }
                    if muted {
                        Button("Bypass") { rack.update(effect.id) { $0.isBypassed = true } }
                    }
                    Button("Remove") { rack.effects.removeAll { $0.id == effect.id } }
                }
                .controlSize(.small)
            } else if let issue = rack.hostIssue {
                Text(issue)
            }
        }
        .font(.system(size: 12))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
    }
}
