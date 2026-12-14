import SwiftUI

struct ThemeButton: View {
    @Binding var theme: Theme
    @Environment(\.colorScheme) private var scheme

    private var symbol: String {
        switch theme {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .black: "moon.fill"
        }
    }

    var body: some View {
        IconButton(symbol: symbol, label: "Theme: \(theme.rawValue). Switch to \(theme.next.rawValue)") {
            theme = theme.next
        }
        .overlay(alignment: .bottomTrailing) {
            if theme == .system {
                Text("A").font(.system(size: 9, weight: .heavy))
                    .frame(width: 11, height: 11)
                    .background(scheme == .dark ? Color.ink : .paper, in: Circle())
                    .accessibilityHidden(true).allowsHitTesting(false)
            }
        }
    }
}
