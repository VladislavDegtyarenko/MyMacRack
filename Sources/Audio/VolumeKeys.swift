import AppKit
import ApplicationServices

enum VolumeKey: Int {
    case up = 0
    case down = 1
    case mute = 7

    /** Decode NX_SUBTYPE_AUX_CONTROL_BUTTONS. Consume releases without repeating Mute. */
    static func handle(subtype: Int, data: Int, action: (VolumeKey) -> Void) -> Bool {
        guard subtype == 8, let key = VolumeKey(rawValue: (data >> 16) & 0xffff) else {
            return false
        }

        let phase = (data >> 8) & 0xff
        if phase == 0x0a && (key != .mute || data & 1 == 0) {
            action(key)
        }

        return phase == 0x0a || phase == 0x0b
    }
}

/** Main run loop only. Intercept media buttons exclusively during software playback. */
final class VolumeKeys {
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var action: ((VolumeKey) -> Void)?

    private static let callback: CGEventTapCallBack = { _, type, event, context in
        let pass = Unmanaged.passUnretained(event)
        guard let context else { return pass }
        let owner = Unmanaged<VolumeKeys>.fromOpaque(context).takeUnretainedValue()
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap = owner.tap {
                CGEvent.tapEnable(tap: tap, enable: true)
            }

            return pass
        }

        guard let action = owner.action, let key = NSEvent(cgEvent: event),
              key.type == .systemDefined else { return pass }
        return VolumeKey.handle(subtype: Int(key.subtype.rawValue), data: key.data1, action: action) ? nil : pass
    }

    /** Never request permission in the background. */
    func start(_ action: @escaping (VolumeKey) -> Void) -> Bool {
        guard AXIsProcessTrusted() else {
            stop()
            return false
        }

        if let tap, CFMachPortIsValid(tap), CGEvent.tapIsEnabled(tap: tap) {
            self.action = action
            return true
        }

        stop()
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                  options: .defaultTap, eventsOfInterest: 1 << NSEvent.EventType.systemDefined.rawValue,
                  callback: Self.callback, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { return false }
        self.action = action
        self.source = source
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    func stop() {
        action = nil
        if let source {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }

        if let tap {
            CFMachPortInvalidate(tap)
        }

        source = nil
        tap = nil
    }

    deinit {
        stop()
    }
}
