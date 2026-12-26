import SwiftUI

enum Layout {
    static let width: CGFloat = 392
    static let rowHeight: CGFloat = 50
    static let addHeight: CGFloat = 44
    static let radius: CGFloat = 21
}

extension Color {
    static let signal = Color(red: 0.17, green: 0.83, blue: 0.67)
    static let ink = Color.black
    static let paper = Color(red: 0.955, green: 0.961, blue: 0.971)
    static let meterBackground = Color(red: 0.043, green: 0.067, blue: 0.082)

    /** Keeps small green labels readable in either appearance. */
    static func accent(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .signal : Color(red: 0, green: 0.46, blue: 0.36)
    }
}

extension View {
    /** Use the chosen appearance consistently in every preview window. */
    func myMacRackTheme(_ rack: Rack) -> some View {
        modifier(PreviewTheme(rack: rack))
    }

    /** Styles compact menu controls without the system's outer bezel. */
    func compactMenu() -> some View {
        self.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
    }
}
