import Foundation

/** Scan each binary in a short-lived process so a broken bundle cannot crash a running chain. */
enum PluginCatalog {
    private static let cache = "plugin-catalog-v1"
    static var saved: [Plugin] {
        guard let data = UserDefaults.standard.data(forKey: cache) else { return [] }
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
