import AppKit

/** Keep the app icon in sync with macOS even when the panel has its own theme. */
@MainActor final class AppIcon: NSObject {
    private static let themeChange = Notification.Name("AppleInterfaceThemeChangedNotification")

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
