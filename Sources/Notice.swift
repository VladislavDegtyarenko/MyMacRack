import SwiftUI

struct Notice: View {
    let rack: Rack
    let settings: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(rack.scene.rawValue, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 13, weight: .semibold))
            Text(rack.scene == .missing ? (rack.isAutoBypass ? "Bypassed automatically." : "Output is muted.") : rack.scene.detail)
                .font(.system(size: 12))
            HStack {
                if rack.scene == .missing, let id = rack.unavailableID {
                    Button("Retry") { rack.scene = .normal }
                    Button("Bypass") {
                        rack.update(id) { $0.isBypassed = true }
                        rack.scene = .normal
                    }
                    Button("Remove") {
                        rack.effects.removeAll { $0.id == id }
                        rack.scene = .normal
                    }
                } else {
                    Button(rack.scene == .failed ? "Restart chain" : "Reset preview") { rack.scene = .normal }
                }
                Spacer()
                Button("Settings", action: settings)
            }.controlSize(.small)
        }
        .padding(12)
        .background(.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 10))
    }
}
