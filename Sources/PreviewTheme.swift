import SwiftUI

struct PreviewTheme: ViewModifier {
    let rack: Rack

    func body(content: Content) -> some View {
        content
            .environment(\.colorScheme, rack.isDark ? .dark : .light)
            .tint(rack.isDark ? Color.signal : Color.accent(.light))
    }
}
