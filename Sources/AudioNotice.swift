import SwiftUI

struct AudioNotice: View {
    let rack: Rack

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let issue = rack.live.issue {
                Text(issue)
                if !rack.live.isOn {
                    Text("Direct playback is active.")
                    Button("Open Privacy Settings") {
                        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .controlSize(.small)
                }
            } else if rack.live.waiting {
                Text(rack.live.isOn ? "Waiting for the selected output. Playback is paused." : "Select an available output.")
            }

            if let issue = rack.saveIssue ?? rack.stateIssue {
                Text(issue)
            }

            if rack.hostFailed {
                Text("The plug-in host stopped. Restart Tonebar to reload effects.")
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
