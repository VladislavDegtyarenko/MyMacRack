import Foundation

/** Core Audio can connect successfully even after the user denies system audio recording. */
enum CaptureAccess: Error {
    case allowed, denied, unknown

    init(status: Int32) {
        switch status {
        case 0: self = .allowed
        case 1: self = .denied
        default: self = .unknown
        }
    }

    // No public audio-only preflight exists. Keep this optional and let Core Audio
    // handle the prompt when the system's private interface is unavailable.
    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int32
    private static let preflight: Preflight? = {
        guard let library = dlopen("/System/Library/PrivateFrameworks/TCC.framework/TCC", RTLD_LAZY),
              let symbol = dlsym(library, "TCCAccessPreflight") else {
            return nil
        }

        return unsafeBitCast(symbol, to: Preflight.self)
    }()

    static func current() -> CaptureAccess {
        guard let preflight else { return .unknown }
        return CaptureAccess(status: preflight("kTCCServiceAudioCapture" as CFString, nil))
    }
}
