import Foundation

enum PluginGrouping: String, CaseIterable {
    case none = "No Grouping"
    case vendor = "Vendor"
    case effectType = "Effect Type"

    struct Section: Identifiable {
        let title: String?
        let plugins: [Plugin]
        var id: String? { title }
    }

    /** Preserve catalog order within each section and keep missing metadata visible. */
    func sections(for plugins: [Plugin]) -> [Section] {
        guard !plugins.isEmpty else { return [] }
        guard self != .none else { return [Section(title: nil, plugins: plugins)] }

        let fallback = self == .vendor ? "Unknown Vendor" : "Uncategorized"
        let groups = Dictionary(grouping: plugins) { plugin in
            let vendor = plugin.vendor.trimmingCharacters(in: .whitespacesAndNewlines)
            switch self {
            case .none: return fallback
            case .vendor: return vendor.isEmpty ? fallback : vendor
            case .effectType: return plugin.effectType ?? fallback
            }
        }
        return groups.map { Section(title: $0.key, plugins: $0.value) }.sorted {
            ($0.title ?? "").localizedStandardCompare($1.title ?? "") == .orderedAscending
        }
    }

    /** Normalize format-specific tags and skip generic markers such as VST3's Fx. */
    fileprivate static func categoryName(for tag: String) -> String? {
        switch tag.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "eq", "equalizer": "EQ"
        case "dynamics", "compressor", "expander", "gate", "limiter", "de-esser", "transient-shaper": "Dynamics"
        case "modulation", "chorus", "flanger", "phaser", "tremolo": "Modulation"
        case "pitch shift", "pitch-shifter", "pitch-correction", "frequency-shifter": "Pitch Shift"
        case "tools", "utility": "Utility"
        case "delay": "Delay"
        case "reverb": "Reverb"
        case "filter": "Filter"
        case "distortion": "Distortion"
        case "analyzer": "Analyzer"
        case "restoration": "Restoration"
        case "mastering": "Mastering"
        case "multi-effects": "Multi-effects"
        case "mixing": "Mixing"
        case "bass": "Bass"
        case "channel strip": "Channel Strip"
        case "drums": "Drums"
        case "generator": "Generator"
        case "guitar": "Guitar"
        case "microphone": "Microphone"
        case "network": "Network"
        case "spatial": "Spatial"
        case "vocals": "Vocals"
        case "surround": "Surround"
        default: nil
        }
    }
}

extension Plugin {
    var effectType: String? {
        categories?.lazy.compactMap(PluginGrouping.categoryName(for:)).first
    }
}

/** Scan each binary in a short-lived process so a broken bundle cannot crash a running chain. */
enum PluginCatalog {
    private static let cache = "plugin-catalog-v2"
    static var needsRefresh: Bool { UserDefaults.standard.data(forKey: cache) == nil }

    static var saved: [Plugin] {
        let defaults = UserDefaults.standard
        guard let data = defaults.data(forKey: cache) ?? defaults.data(forKey: "plugin-catalog-v1") else { return [] }
        return (try? JSONDecoder().decode([Plugin].self, from: data)) ?? []
    }

    static func scan(completion: @escaping ([Plugin], Int) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            let folders = ["/Library/Audio/Plug-Ins", NSHomeDirectory() + "/Library/Audio/Plug-Ins"]
            var paths = ["AU"]
            for folder in folders {
                for format in ["CLAP", "VST3"] {
                    let base = URL(fileURLWithPath: folder).appendingPathComponent(format)
                    guard let files = FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil,
                                                                    options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                    for case let file as URL in files where file.pathExtension.uppercased() == format {
                        paths.append(file.path)
                        files.skipDescendants()
                    }
                }
            }

            var plugins = [Plugin]()
            var failures = 0
            for path in paths {
                if let results = scanBundle(path) {
                    plugins.append(contentsOf: results)
                } else {
                    failures += 1
                }
            }
            let sorted = plugins.sorted { $0.rawValue.localizedCaseInsensitiveCompare($1.rawValue) == .orderedAscending }
            if let data = try? JSONEncoder().encode(sorted) {
                UserDefaults.standard.set(data, forKey: cache)
            }
            let skipped = failures
            DispatchQueue.main.async { completion(sorted, skipped) }
        }
    }

    /** Limit a hung scan without interrupting the process hosting active effects. */
    private static func scanBundle(_ path: String) -> [Plugin]? {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = ChainHost.executable
        process.arguments = [path]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
            DispatchQueue.global().asyncAfter(deadline: .now() + 10) { [weak process] in
                if let process, process.isRunning {
                    process.terminate()
                }
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0,
                  let line = data.split(separator: 10).last(where: { $0.starts(with: ChainHost.replyPrefix) }) else { return nil }
            return try JSONDecoder().decode([Plugin].self, from: Data(line.dropFirst(ChainHost.replyPrefix.count)))
        } catch {
            return nil
        }
    }
}
