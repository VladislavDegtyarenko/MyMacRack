import AppKit
import Combine
import Sparkle

@MainActor
final class Updates: NSObject, ObservableObject, SPUUpdaterDelegate {
    let isConfigured = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") != nil
        && Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") != nil
    private weak var rack: Rack?
    private var saveSession: (() -> Bool)?
    private lazy var controller = SPUStandardUpdaterController(
        startingUpdater: false, updaterDelegate: self, userDriverDelegate: nil
    )

    @Published private(set) var canCheck = false
    @Published private(set) var automatic = false

    func start(rack: Rack, saveSession: @escaping () -> Bool) {
        guard isConfigured, self.rack == nil else {
            return
        }

        self.rack = rack
        self.saveSession = saveSession
        controller.startUpdater()
        controller.updater.publisher(for: \.canCheckForUpdates).assign(to: &$canCheck)
        controller.updater.publisher(for: \.automaticallyChecksForUpdates).assign(to: &$automatic)
    }

    func setAutomatic(_ enabled: Bool) {
        controller.updater.automaticallyChecksForUpdates = enabled
    }

    func check() {
        controller.checkForUpdates(nil)
    }

    /** Normal app termination saves the chain and stops the tap after confirmation. */
    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool {
        guard let rack else { return false }

        if rack.live.isOn {
            let alert = NSAlert()
            alert.messageText = "Restart MyMacRack to update?"
            alert.informativeText = "Audio processing will stop briefly. MyMacRack will restore your chain after restarting."
            alert.addButton(withTitle: "Cancel")
            alert.addButton(withTitle: "Restart and Update")
            guard alert.runModal() == .alertSecondButtonReturn else { return false }
        }

        guard saveSession?() == true else {
            let alert = NSAlert()
            alert.messageText = "Cannot save the current session"
            alert.informativeText = "Check your plug-ins and available disk space before updating MyMacRack."
            alert.runModal()
            return false
        }

        return true
    }
}
