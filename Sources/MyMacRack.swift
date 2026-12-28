import SwiftUI

@main @MainActor
final class MyMacRack: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private let rack = Rack()
    private let updates = Updates()
    private let chain = ChainHost()
    private var store: WorkspaceStore?
    private var snapshotPending = false
    private let panel = PanelWindow(contentRect: .zero, styleMask: [.borderless, .fullSizeContentView],
                                    backing: .buffered, defer: false)
    private var item: NSStatusItem!
    private var appIcon: AppIcon?
    private var windows = [String: NSWindow]()
    private var panelOrigin = NSPoint.zero
    private var localMonitor: Any?

    static func main() {
        let app = NSApplication.shared
        let delegate = MyMacRack()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if let index = CommandLine.arguments.firstIndex(of: "--snapshots"),
           CommandLine.arguments.indices.contains(index + 1) {
            Snapshot.export(to: CommandLine.arguments[index + 1])
            NSApp.terminate(nil)
            return
        }

        let theme = UserDefaults.standard.string(forKey: "theme")
            ?? UserDefaults.standard.persistentDomain(forName: "local.tonebar.preview")?["theme"] as? String
        rack.theme = Theme(rawValue: theme ?? "") ?? .system
        #if !TEST_WINDOWS
        guard NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .allSatisfy({ $0.processIdentifier == getpid() }) else {
            NSApp.terminate(nil)
            return
        }

        signal(SIGPIPE, SIG_IGN)
        rack.host = chain
        rack.startHost()

        rack.catalog = PluginCatalog.saved
        var saved: Workspace?
        if !CommandLine.arguments.contains("--check-plugins") && !CommandLine.arguments.contains("--check-audio") {
            #if DAILY_TEST
            let storage = WorkspaceStore(url: URL(fileURLWithPath: CommandLine.arguments[1]))
            #else
            let storage = WorkspaceStore()
            #endif
            do {
                saved = try storage.load()
                store = storage
            } catch {
                rack.saveIssue = "Cannot read the saved session. Autosave is paused to protect it."
            }
        }

        if CommandLine.arguments.contains("--check-audio") && CommandLine.arguments.contains("--simulate-missing-output") {
            saved = Workspace(rack)
            saved?.shared = []
            saved?.outputs = [:]
            saved?.fixed = .interface
            saved?.enabled = true
        }

        let notifications = NSWorkspace.shared.notificationCenter
        notifications.addObserver(self, selector: #selector(willSleep(_:)), name: NSWorkspace.willSleepNotification, object: nil)
        notifications.addObserver(self, selector: #selector(didWake(_:)), name: NSWorkspace.didWakeNotification, object: nil)
        #if DAILY_TEST
        rack.runsEffectsWithoutCapture = true
        #else
        rack.runsEffectsWithoutCapture = CommandLine.arguments.contains("--check-plugins")
        #endif
        rack.attach(AudioSession(transport: chain.memory), saved: saved)
        if store != nil {
            updates.start(rack: rack) { [weak self] in
                guard let self, self.chain.capture() else { return false }
                return self.store?.saveBeforeUpdate(Workspace(self.rack)) == true
            }
            chain.onSnapshot = { [weak self] in self?.save() }
            chain.onSettingsChanged = { [weak self] in self?.scheduleSnapshot() }
            observeWorkspace()
        }
        if CommandLine.arguments.contains("--check-plugins") {
            Task { await checkPlugins() }
        } else if CommandLine.arguments.contains("--check-audio") {
            Task { await checkAudio() }
        }
        #endif
        applyTheme(rack.theme)
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = AppIcon.menuBarIcon
        appIcon = AppIcon()
        item.button?.action = #selector(togglePanel)
        item.button?.target = self
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.isFloatingPanel = true
        panel.level = .floating
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(applicationActivated(_:)),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        panel.hidesOnDeactivate = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        panel.title = "MyMacRack"
        let height = (NSScreen.main?.visibleFrame.height ?? 850) - 24
        let root = PanelView(rack: rack, openEditor: showEditor, settings: showSettings,
                             closeUnused: closeUnusedEditors, themeChanged: applyTheme,
                             maxHeight: height).myMacRackTheme(rack)
        let host = NSHostingView(rootView: root)
        host.wantsLayer = true
        host.sizingOptions = [.preferredContentSize, .minSize, .maxSize]
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            if event.keyCode == 53 && self.panel.isKeyWindow && self.panel.attachedSheet == nil {
                self.hidePanel()
                return nil
            }

            return event
        }
        // AppKit sets the status item's screen position after applicationDidFinishLaunching.
        Task {
            try? await Task.sleep(for: .milliseconds(150))
            if !panel.isVisible {
                showPanel()
            }
        }
        #if DAILY_TEST
        Task { await checkDaily() }
        #endif
        #if TEST_WINDOWS
        Task { await checkWindows() }
        #endif
    }

    /** Observation fires once. Save the latest edits together and arm the next observation. */
    private func observeWorkspace() {
        withObservationTracking {
            save()
        } onChange: { [weak self] in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self?.observeWorkspace()
            }
        }
    }

    /** Limit expensive plug-in serialization during drags, even with multiple editors open. */
    private func scheduleSnapshot() {
        guard !snapshotPending else { return }
        snapshotPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self else { return }
            self.snapshotPending = false
            self.chain.capture(wait: false)
        }
    }

    /** Save UI settings even if the helper has stopped responding. */
    private func save(wait: Bool = false) {
        store?.save(Workspace(rack), wait: wait) { [weak self] in
            self?.rack.saveIssue = "Cannot save MyMacRack settings. Check available disk space."
        }
    }

    @objc private func willSleep(_ notification: Notification) {
        rack.session?.sleep()
    }

    @objc private func didWake(_ notification: Notification) {
        rack.session?.wake()
    }

    func applicationWillTerminate(_ notification: Notification) {
        NSWorkspace.shared.notificationCenter.removeObserver(self)
        appIcon?.stop()
        rack.session?.close()
        if store != nil {
            chain.capture()
            save(wait: true)
        }
        chain.stop()
    }

    /** Select only the agreed formats in diagnostics, without falling back to another binary. */
    private func loadTestEffects(openEditors: Bool = false) {
        for (name, format) in [("Pro-Q 4", "AU"), ("Pro-C 3", "CLAP"), ("ValhallaSupermassive", "VST3")] {
            guard let plugin = rack.catalog.first(where: { $0.name.contains(name) && $0.format == format }) else {
                print("Missing", name, format)
                continue
            }
            if openEditors {
                rack.add(plugin, openEditor: showEditor)
            } else {
                rack.effects.append(Effect(plugin: plugin, wet: format == "VST3" ? 0.24 : 1))
            }
            print("Added", plugin.name, plugin.format)
        }
    }

    /** Check the real registry and editor commands without starting capture. */
    private func checkPlugins() async {
        rack.scan()
        while rack.scanning {
            try? await Task.sleep(for: .milliseconds(100))
        }

        print("Catalog", rack.catalog.count, "skipped", rack.skipped)
        showPanel()
        loadTestEffects(openEditors: true)

        try? await Task.sleep(for: .seconds(1))
        print("On add, panel visible", panel.isVisible, "editor active",
              NSWorkspace.shared.frontmostApplication?.processIdentifier == chain.editorPID)
        for effect in rack.effects {
            showEditor(effect)
        }

        try? await Task.sleep(for: .seconds(1))
        print("Effects", rack.effects.count, "host", rack.hostFailed, rack.hostIssue ?? "OK",
              "panel visible", panel.isVisible, "pinned", rack.isPinned)
        if let effect = rack.effects.first {
            rack.update(effect.id) { $0.wet = 0.5 }
            rack.update(effect.id) { $0.isBypassed = true }
            rack.move(effect.id, by: 2)
        }

        try? await Task.sleep(for: .milliseconds(250))
        rack.effects = []
        try? await Task.sleep(for: .milliseconds(500))
        print("Removed", rack.effects.count, rack.hostIssue ?? "OK")
        fflush(stdout)
        NSApp.terminate(nil)
    }

    /** Load real instances before capture and wait for the helper's reply. */
    private func prepareTestEffects() async -> Bool {
        let deadline = ContinuousClock.now + .seconds(15)
        while rack.live.selected == nil && !rack.hostFailed && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard rack.live.selected != nil, !rack.hostFailed else { return false }

        let previous = rack.runsEffectsWithoutCapture
        rack.runsEffectsWithoutCapture = true
        defer { rack.runsEffectsWithoutCapture = previous }
        loadTestEffects()
        guard rack.effects.count == 3, rack.hostLoading else { return false }
        while rack.hostLoading && !rack.hostFailed && ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        return !rack.hostLoading && !rack.hostFailed && rack.hostIssue == nil && rack.unavailable.isEmpty
    }

    /** Exercise the packaged app under its own audio permission. Emit only numeric diagnostics. */
    private func checkAudio() async {
        try? await Task.sleep(for: .seconds(1))
        guard let session = rack.session else { return }
        let simulateMissing = CommandLine.arguments.contains("--simulate-missing-output")
        if simulateMissing {
            // The first capture can be delayed by macOS audio authorization.
            let deadline = ContinuousClock.now + .seconds(30)
            while !rack.live.waiting && rack.live.issue == nil && ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(100))
            }

            try? await Task.sleep(for: .seconds(3))
            guard rack.live.waiting, rack.live.fixed == .interface, session.isWaitingWithTap() else {
                print("Missing output check failed", rack.live.issue ?? "Unexpected output",
                      "enabled", rack.live.isOn, "waiting", rack.live.waiting, "output", rack.output.rawValue)
                session.printDiagnostics()
                NSApp.terminate(nil)
                return
            }

            print("Waiting for missing output. Selecting System Default.")
            session.select(nil)
        }

        if CommandLine.arguments.contains("--with-effects") {
            guard await prepareTestEffects() else {
                print("Effect check unavailable", rack.hostIssue ?? "Could not confirm all three effects")
                NSApp.terminate(nil)
                return
            }
        }

        if !simulateMissing {
            session.enable(true)
        }

        var activeSeconds = 0
        for _ in 0..<90 {
            try? await Task.sleep(for: .seconds(1))
            print("MyMacRack", rack.output.rawValue, rack.live.isOn, rack.live.waiting,
                  rack.live.captureDenied ? "System audio access denied" : rack.live.issue ?? rack.hostIssue ?? "OK", rack.levels.map { $0.peak })
            fflush(stdout)
            if rack.live.isOn {
                activeSeconds += 1
            }

            if activeSeconds == 5 && CommandLine.arguments.contains("--simulate-sleep") {
                // In-process notifications exercise the real route without putting the Mac to sleep.
                let notifications = NSWorkspace.shared.notificationCenter
                notifications.post(name: NSWorkspace.willSleepNotification, object: nil)
                session.printDiagnostics()
                try? await Task.sleep(for: .seconds(4))
                session.printDiagnostics()
                notifications.post(name: NSWorkspace.didWakeNotification, object: nil)
            }

            if rack.live.captureDenied || rack.live.issue != nil || activeSeconds >= 18 {
                break
            }
        }

        session.printDiagnostics()
        session.enable(false)
        try? await Task.sleep(for: .seconds(1))
        NSApp.terminate(nil)
    }

    /** Identify local builds even when the release version stays the same. */
    @objc private func showAbout() {
        NSApp.activate(ignoringOtherApps: true)
        let info = Bundle.main.infoDictionary
        var options: [NSApplication.AboutPanelOptionKey: Any] = [:]
        if let build = info?["CFBundleVersion"] as? String, let revision = info?["SourceRevision"] as? String {
            options[.version] = "\(build), \(revision)"
        }

        NSApp.orderFrontStandardAboutPanel(options: options)
    }

    @objc private func togglePanel() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            let menu = NSMenu()
            menu.addItem(withTitle: "About MyMacRack", action: #selector(showAbout), keyEquivalent: "").target = self
            menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: ",").target = self
            menu.addItem(withTitle: "Quit MyMacRack", action: #selector(NSApp.terminate(_:)), keyEquivalent: "q")
            item.menu = menu
            item.button?.performClick(nil)
            item.menu = nil
        } else if panel.isVisible {
            hidePanel()
        } else {
            showPanel()
        }
    }

    private func showPanel() {
        guard let button = item.button?.window, let bounds = button.screen?.visibleFrame else { return }
        let x = min(max(bounds.minX + 8, button.frame.midX - Layout.width / 2), bounds.maxX - Layout.width - 8)
        panelOrigin = NSPoint(x: x, y: bounds.maxY - 5)
        panel.setFrameTopLeftPoint(panelOrigin)
        panel.reveal(from: button.frame.midX)
        panel.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        rack.isPanelVisible = panel.isVisible
    }

    private func hidePanel() {
        panel.orderOut(nil)
        rack.isPanelVisible = false
    }

    func windowDidResize(_ notification: Notification) {
        if let sender = notification.object as? NSWindow, sender === panel, panelOrigin != .zero {
            panel.setFrameTopLeftPoint(panelOrigin)
        }
    }

    /** Follow activation even when focus moves from the separate editor process to another app. */
    @objc private func applicationActivated(_ notification: Notification) {
        let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
        dismissIfExternal(app?.processIdentifier)
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        rack.session?.checkCaptureAccess()
    }

    func applicationDidResignActive(_ notification: Notification) {
        // AppKit can report the departing app until the next run loop turn.
        Task { @MainActor in
            dismissIfExternal(NSWorkspace.shared.frontmostApplication?.processIdentifier)
        }
    }

    func applicationDidHide(_ notification: Notification) {
        rack.isPanelVisible = false
    }

    func applicationDidUnhide(_ notification: Notification) {
        rack.isPanelVisible = panel.isVisible
    }

    private func dismissIfExternal(_ pid: pid_t?) {
        guard let pid, pid != getpid(), pid != chain.editorPID else { return }
        if !rack.isPinned && panel.attachedSheet == nil {
            hidePanel()
        }
    }

    /** A nil override lets AppKit follow live changes to the system appearance. */
    private func applyTheme(_ theme: Theme) {
        switch theme {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .black: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
        UserDefaults.standard.set(theme.rawValue, forKey: "theme")
    }

    @objc private func showSettings() {
        showWindow("settings", title: "MyMacRack Settings",
                   content: Preferences(rack: rack, updates: updates, preview: showPanel, about: showAbout).myMacRackTheme(rack))
        NSApp.activate(ignoringOtherApps: true)
    }

    private func showEditor(_ effect: Effect) {
        guard rack.canOpenEditor(effect) else { return }
        if rack.session != nil {
            chain.open(effect)
            return
        }

        showWindow(effect.id.uuidString, title: "\(effect.plugin.rawValue) · Preview",
                   content: Editor(rack: rack, id: effect.id).myMacRackTheme(rack))
    }

    private func showWindow<Content: View>(_ key: String, title: String, content: Content) {
        if let window = windows[key] {
            // AppKit moves the window to this Space when it becomes visible again.
            if window.isVisible && !window.isOnActiveSpace {
                window.orderOut(nil)
            }

            if window.isMiniaturized {
                window.deminiaturize(nil)
            }

            window.makeKeyAndOrderFront(nil)
            return
        }

        let window = NSWindow(contentViewController: NSHostingController(rootView: content))
        window.title = title
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        window.isReleasedWhenClosed = false
        window.setContentSize(window.contentView?.fittingSize ?? .zero)
        window.center()
        let offset = CGFloat(windows.count % 5) * 28
        var origin = NSPoint(x: window.frame.minX + offset, y: window.frame.minY - offset)
        if panel.isVisible, let screen = panel.screen?.visibleFrame {
            let gap: CGFloat = 16
            let left = panel.frame.minX - window.frame.width - gap
            let right = panel.frame.maxX + gap
            if left >= screen.minX {
                origin.x = min(max(screen.minX, origin.x), left)
            } else if right + window.frame.width <= screen.maxX {
                origin.x = right
            }
        }

        window.setFrameOrigin(origin)
        windows[key] = window
        window.makeKeyAndOrderFront(nil)
    }

    private func closeUnusedEditors() {
        let active = Set(rack.effects.map { $0.id.uuidString })
        for key in Array(windows.keys) where key != "settings" && !active.contains(key) {
            windows.removeValue(forKey: key)?.close()
        }
    }
}

#if TEST_WINDOWS
extension MyMacRack {
    /** Exercise only this app's own windows and model, without system audio. */
    private func checkWindows() async {
        try? await Task.sleep(for: .milliseconds(300))
        print("Panel", panel.isVisible, panel.frame, "status item", item.button!.window!.frame)
        precondition(panel.isVisible && panel.frame.width == Layout.width)
        showSettings()
        let settings = windows["settings"]!
        precondition(panel.isVisible && settings.isVisible && settings.isOnActiveSpace)
        precondition(settings.collectionBehavior.contains(.moveToActiveSpace))
        let settingsOrigin = settings.frame.origin
        settings.close()

        showSettings()
        precondition(windows["settings"] === settings && settings.isVisible && settings.isOnActiveSpace)
        showSettings()
        precondition(settings.isKeyWindow && settings.frame.origin == settingsOrigin)

        windows.removeValue(forKey: "settings")?.close()
        showEditor(rack.effects[0])
        precondition(panel.isVisible)
        dismissIfExternal(getpid())
        precondition(panel.isVisible)
        dismissIfExternal(-1)
        precondition(!panel.isVisible)
        showPanel()
        rack.isPinned = true
        dismissIfExternal(-1)
        precondition(panel.isVisible)
        print("PASS: settings and editor focus, app deactivation, pin")
        for theme in [Theme.light, .black, .system] {
            rack.theme = theme
            try? await Task.sleep(for: .milliseconds(90))
            print("Theme", theme.rawValue, NSApp.appearance?.name.rawValue ?? "System")
        }

        for effect in rack.effects {
            showEditor(effect)
        }
        try? await Task.sleep(for: .milliseconds(150))
        print("Editors", windows.count, windows.values.map { $0.frame.size })
        let first = rack.effects[0]
        let editor = windows[first.id.uuidString]!
        let initialPosition = editor.frame.origin
        showEditor(first)
        print("Reopen in place", windows.count == 3 && editor.frame.origin == initialPosition)
        panel.orderOut(nil)
        print("Independent windows", windows.values.allSatisfy(\.isVisible))
        editor.close()
        print("Close keeps effect", !editor.isVisible && rack.effects.count == 3)
        showPanel()
        rack.effects.removeLast()
        try? await Task.sleep(for: .milliseconds(220))
        precondition(windows.count == 2)
        print("After removal", windows.count, panel.frame)
        rack.scene = .missing
        try? await Task.sleep(for: .milliseconds(220))
        print("With notice", panel.frame)
        rack.device.isGlobal = false
        rack.scene = .normal
        try? await Task.sleep(for: .milliseconds(200))
        print("Empty", windows.count, panel.frame)
        showSettings()
        print("Settings", windows["settings"]!.frame)
        NSApp.terminate(nil)
    }
}
#endif
