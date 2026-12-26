import SwiftUI

/** Leave room around the label when the menu highlights, without moving adjacent controls. */
struct PanelMenuStyle: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    @State private var hovered = false

    func body(content: Content) -> some View {
        content
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden)
            .background(.primary.opacity(enabled && hovered ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 6))
            .onHover { hovered = $0 }
    }
}
