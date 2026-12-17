import Carbon
import CoreGraphics
import Foundation

@MainActor
final class ScrollCaptureHoldKey {
    private var holdKeyTap: CFMachPort?
    private var holdKeySource: CFRunLoopSource?
    private(set) var holdingS = false
    var available: Bool { holdKeyTap != nil }

    /// Intercept unmodified S only in the window owner's process during manual capture.
    func install(for pid: pid_t) {
        guard CGPreflightPostEventAccess() else { return }
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
        guard let tap = CGEvent.tapCreateForPid(pid: pid, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(mask), callback: { _, type, event, context in
                MainActor.assumeIsolated {
                    guard let context else { return Unmanaged.passUnretained(event) }
                    let capture = Unmanaged<ScrollCaptureHoldKey>.fromOpaque(context).takeUnretainedValue()
                    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                        capture.holdingS = false
                        if let tap = capture.holdKeyTap { CGEvent.tapEnable(tap: tap, enable: true) }
                        return Unmanaged.passUnretained(event)
                    }
                    return capture.consume(type, event) ? nil : Unmanaged.passUnretained(event)
                }
            }, userInfo: Unmanaged.passUnretained(self).toOpaque()),
            let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else { return }
        holdKeyTap = tap
        holdKeySource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        // The initial key-down belongs to the region editor, before the target receives focus.
        holdingS = CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_ANSI_S))
    }

    func remove() {
        if let source = holdKeySource { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let tap = holdKeyTap { CFMachPortInvalidate(tap) }
        holdKeySource = nil
        holdKeyTap = nil
        holdingS = false
    }

    func consume(_ type: CGEventType, _ event: CGEvent) -> Bool {
        guard event.getIntegerValueField(.keyboardEventKeycode) == kVK_ANSI_S else { return false }
        if type == .keyUp {
            let consumed = holdingS
            holdingS = false
            return consumed
        }
        guard type == .keyDown else { return false }
        guard event.flags.intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty else {
            holdingS = false
            return false
        }
        if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { holdingS = true }
        return true
    }

    func checkFocus(_ focused: Bool) {
        if holdingS && (!focused || !CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(kVK_ANSI_S)) ||
            !CGEventSource.flagsState(.combinedSessionState).intersection([.maskCommand, .maskAlternate, .maskControl, .maskShift]).isEmpty) {
            holdingS = false
        }
    }

    func stopUntilNextPress() { holdingS = false }
}
