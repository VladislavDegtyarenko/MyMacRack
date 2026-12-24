import SwiftUI

struct IconButton: View {
    let symbol: String
    let label: String
    var color: Color = .secondary
    var keepsColorOnHover = false
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(hovered && !keepsColorOnHover ? .primary : color)
                .frame(width: 26, height: 26)
                .background(.primary.opacity(hovered ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
        .onHover { hovered = $0 }
    }
}
