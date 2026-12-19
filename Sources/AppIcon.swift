import AppKit

/** Keep the app and status item in sync with macOS even when the panel has its own theme. */
@MainActor final class AppIcon: NSObject {
    private weak var button: NSStatusBarButton?
    private static let themeChange = Notification.Name("AppleInterfaceThemeChangedNotification")

    /** Observe the system preference independently of NSApp.appearance. */
    init(button: NSStatusBarButton?) {
        self.button = button
        super.init()
        DistributedNotificationCenter.default().addObserver(
            self, selector: #selector(refresh(_:)), name: Self.themeChange, object: nil,
            suspensionBehavior: .deliverImmediately
        )
        refresh()
    }

    /** Use the bundled icon if an SVG cannot be loaded. */
    @objc private func refresh(_ notification: Notification? = nil) {
        let dark = UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
        guard let url = Bundle.main.url(forResource: dark ? "Dark" : "Light", withExtension: "svg"),
              let image = NSImage(contentsOf: url) else {
            return
        }

        NSApp.applicationIconImage = image
        let statusIcon = image.copy() as! NSImage
        statusIcon.size = NSSize(width: 22, height: 22)
        statusIcon.accessibilityDescription = "MyMacRack"
        button?.image = statusIcon
    }

    func stop() {
        DistributedNotificationCenter.default().removeObserver(self)
    }
}
