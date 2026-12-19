import AppKit

/** Keep the app icon in sync with macOS even when the panel has its own theme. */
@MainActor final class AppIcon: NSObject {
    private static let themeChange = Notification.Name("AppleInterfaceThemeChangedNotification")

    /** Preserve the logo's fader positions and cutouts at menu bar scale. */
    static let menuBarIcon: NSImage = {
        let icon = NSImage(size: NSSize(width: 20, height: 20), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else {
                return false
            }

            context.setLineCap(.round)
            context.setLineWidth(1.5)
            for (x, y): (CGFloat, CGFloat) in [(4, 6), (10, 14), (16, 9.5)] {
                context.move(to: CGPoint(x: x, y: 2))
                context.addLine(to: CGPoint(x: x, y: 18))
                context.strokePath()
                context.fillEllipse(in: CGRect(x: x - 2.5, y: y - 2.5, width: 5, height: 5))
            }

            context.setBlendMode(.clear)
            context.setLineWidth(1)
            for (x, y): (CGFloat, CGFloat) in [(4, 6), (16, 9.5)] {
                context.move(to: CGPoint(x: x - 1, y: y))
                context.addLine(to: CGPoint(x: x + 1, y: y))
            }
            context.strokePath()
            context.setLineWidth(0.75)
            for x: CGFloat in [9, 10, 11] {
                let height: CGFloat = x == 10 ? 1.25 : 0.5
                context.move(to: CGPoint(x: x, y: 14 - height))
                context.addLine(to: CGPoint(x: x, y: 14 + height))
            }
            context.strokePath()
            return true
        }
        icon.isTemplate = true
        icon.accessibilityDescription = "MyMacRack"
        return icon
    }()

    /** Observe the system preference independently of NSApp.appearance. */
    override init() {
        super.init()
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(refresh(_:)), name: Self.themeChange, object: nil,
            suspensionBehavior: .deliverImmediately
        )
        refresh()
    }

    /** Load each vector once for the panel and application. */
    private static func load(_ name: String) -> NSImage? {
        Bundle.main.url(forResource: name, withExtension: "svg").flatMap { NSImage(contentsOf: $0) }
    }

    private static let lightIcon = load("Light")
    private static let darkIcon = load("Dark")

    /** Use the bundled system icon if a vector is missing. */
    static func image(dark: Bool) -> NSImage {
        (dark ? darkIcon : lightIcon) ?? NSApp.applicationIconImage
    }

    @objc private func refresh(_ notification: Notification? = nil) {
        let dark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        NSApp.applicationIconImage = Self.image(dark: dark)
    }

    func stop() {
        DistributedNotificationCenter.default().removeObserver(self)
    }
}
