import SwiftUI

@MainActor enum Snapshot {
    /** Exports the actual AppKit views with fixed demo data for visual review. */
    static func export(to path: String) {
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        let hardware = Rack()
        hardware.attach(AudioSession())
        hardware.theme = .black
        RunLoop.current.run(until: Date().addingTimeInterval(0.6))
        render(PanelView(rack: hardware).myMacRackTheme(hardware), to: folder.appendingPathComponent("Audio.png"))
        hardware.session?.close()

        // Preview the button states without starting capture or changing the output.
        for theme in [Theme.black, .light] {
            hardware.theme = theme
            for enabled in [false, true] {
                hardware.live.isOn = enabled
                let name = "Power-\(theme.rawValue)-\(enabled ? "on" : "off").png"
                render(PanelView(rack: hardware).myMacRackTheme(hardware), to: folder.appendingPathComponent(name))
            }
        }

        let rack = Rack()
        rack.theme = .black
        rack.isAnimating = false
        rack.isPinned = true
        rack.spectrumFirst = true
        rack.spectrumTrail = true
        for frame in -rack.analyzerFPS * 2...0 {
            rack.updateSpectrum(SpectrumTrace.demo(phase: Double(frame) / Double(rack.analyzerFPS)))
        }
        let light = Rack()
        light.theme = .light
        light.alwaysDarkAnalyzers = false
        light.isAnimating = false
        light.isPinned = true
        let pair = HStack(spacing: 28) {
            PanelView(rack: rack).myMacRackTheme(rack)
            PanelView(rack: light).myMacRackTheme(light)
        }
        .shadow(color: .black.opacity(0.18), radius: 14, y: 7)
        .padding(32)
        .background(Color(red: 0.81, green: 0.84, blue: 0.86))
        render(pair, to: folder.appendingPathComponent("MyMacRack.png"))
        rack.spectrumTrail = false
        for theme in Theme.allCases {
            rack.theme = theme
            let name = theme.rawValue
            render(PanelView(rack: rack).myMacRackTheme(rack), to: folder.appendingPathComponent("\(name).png"))
        }
        rack.theme = .black
        rack.device.isGlobal = false
        render(PanelView(rack: rack).myMacRackTheme(rack), to: folder.appendingPathComponent("Empty.png"))
        rack.device.isGlobal = true
        render(Editor(rack: rack, id: rack.effects[0].id).myMacRackTheme(rack), to: folder.appendingPathComponent("Editor.png"))
        rack.isAnimating = true
        render(Preferences(rack: rack, updates: Updates(), preview: {}, about: {}).myMacRackTheme(rack), to: folder.appendingPathComponent("Settings.png"))
        rack.isAnimating = false
        rack.scene = .missing
        render(PanelView(rack: rack).myMacRackTheme(rack), to: folder.appendingPathComponent("Missing.png"))
    }

    private static func render<Content: View>(_ root: Content, to url: URL) {
        let view = NSHostingView(rootView: root)
        let frame = CGRect(origin: .zero, size: view.fittingSize)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = view
        view.frame = frame
        view.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date().addingTimeInterval(0.12))
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        do {
            try bitmap.representation(using: .png, properties: [:])?.write(to: url)
        } catch {
            print(error)
        }
    }
}
