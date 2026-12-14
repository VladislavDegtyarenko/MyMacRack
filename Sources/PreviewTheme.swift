import SwiftUI

struct PreviewTheme: ViewModifier {
    let rack: Rack
    @Environment(\.colorScheme) private var systemScheme

    private var scheme: ColorScheme {
        switch rack.theme {
        case .system: systemScheme
        case .light: .light
        case .black: .dark
        }
    }

    func body(content: Content) -> some View {
        content
            .environment(\.colorScheme, scheme)
            .tint(Color.accent(scheme))
    }
}
