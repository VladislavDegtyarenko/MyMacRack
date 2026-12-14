import Foundation

/** Starts the bundled chain process. Closing the pipe also releases it on parent exit. */
final class ChainHost {
    private let process = Process()
    private let commands = Pipe()

    func start(onExit: @escaping () -> Void) throws {
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/TonebarChain")
        process.standardInput = commands
        process.terminationHandler = { _ in
            DispatchQueue.main.async { onExit() }
        }
        try process.run()
    }

    func stop() {
        process.terminationHandler = nil
        try? commands.fileHandleForWriting.close()
        if process.isRunning {
            process.waitUntilExit()
        }
    }
}
