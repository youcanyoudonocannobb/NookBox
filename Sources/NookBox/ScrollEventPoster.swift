import CoreGraphics

/// How a synthetic scroll event reaches the captured app.
enum ScrollEventPath: Equatable {
    /// Through the HID event tap, exactly like a real trackpad. Electron and
    /// web views rebuild their input pipeline around this tap, so events that
    /// are posted straight to a pid can be dropped there.
    case hid
    /// Straight to the process, for apps that only listen to their own queue.
    case pid

    var alternate: Self { self == .hid ? .pid : .hid }
}

/// Tracks the active scroll delivery path and alternates paths when a step
/// produces no movement, stopping once both paths have been retried.
struct ScrollDeliveryFallback {
    private(set) var path: ScrollEventPath
    private(set) var retries = 0
    let maximumRetries: Int

    init(initial: ScrollEventPath = .hid, maximumRetries: Int = 3) {
        self.path = initial
        self.maximumRetries = max(0, maximumRetries)
    }

    mutating func recordProgress() {
        retries = 0
    }

    /// Switches to the alternate delivery path immediately when a step produced
    /// no movement. Returns `false` once the retry budget is exhausted so the
    /// capture can conclude it reached the bottom of the page.
    mutating func shouldRetryAfterNoMovement() -> Bool {
        guard retries < maximumRetries else { return false }
        retries += 1
        path = path.alternate
        return true
    }
}

/// Builds the synthetic scroll steps used by long capture.
///
/// A bare, phase-less wheel event is easy for a scroll view to ignore: apps
/// that track gestures expect a trackpad-style sequence (`began` with zero
/// displacement, one or more `changed` events carrying the pixel deltas, then
/// `ended`), and smooth-scrolling apps need a stream of small deltas rather
/// than one large jump. Every step is therefore a complete small gesture whose
/// deltas still add up to the requested amount.
enum ScrollGesture {
    /// Precise pixels per event: small enough for animated scrolling, large
    /// enough to keep a step cheap.
    static let chunk = 40
    static let maximumChunks = 8
    /// Gap between the events of one step.
    static let spacingMilliseconds = 16

    /// Splits `amount` into same-signed deltas that add up to it exactly.
    static func deltas(for amount: Int) -> [Int] {
        let magnitude = abs(amount)
        guard magnitude > 0 else { return [] }
        let sign = amount < 0 ? -1 : 1
        let count = max(1, min(maximumChunks, (magnitude + chunk - 1) / chunk))
        let base = magnitude / count
        let remainder = magnitude % count
        return (0..<count).map { sign * (base + ($0 < remainder ? 1 : 0)) }
    }

    /// A `began`/`changed`…/`ended` sequence for one step, or an empty array
    /// when the system refuses to create the events.
    static func events(amount: Int, at location: CGPoint) -> [CGEvent] {
        let deltas = deltas(for: amount)
        guard !deltas.isEmpty else { return [] }
        let source = CGEventSource(stateID: .privateState)
        var events: [CGEvent] = []
        guard let began = preciseEvent(source: source, delta: 0, at: location) else { return [] }
        began.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(CGScrollPhase.began.rawValue))
        events.append(began)
        for delta in deltas {
            guard let event = preciseEvent(source: source, delta: delta, at: location) else { return [] }
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(CGScrollPhase.changed.rawValue))
            events.append(event)
        }
        guard let ended = preciseEvent(source: source, delta: 0, at: location) else { return [] }
        ended.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(CGScrollPhase.ended.rawValue))
        events.append(ended)
        return events
    }

    /// Moves the pointer into the captured area when it sits outside (for
    /// example on the dismissed toolbar button), because macOS routes HID
    /// scroll events to the window under the active pointer rather than
    /// `event.location`.
    static func movePointerInto(_ bounds: CGRect, target: CGPoint) {
        if let current = CGEvent(source: nil)?.location, bounds.contains(current) { return }
        CGWarpMouseCursorPosition(target)
        let source = CGEventSource(stateID: .privateState)
        if let moved = CGEvent(mouseEventSource: source, mouseType: .mouseMoved,
                               mouseCursorPosition: target, mouseButton: .left) {
            moved.flags = []
            moved.post(tap: .cghidEventTap)
        }
    }

    private static func preciseEvent(source: CGEventSource?, delta: Int, at location: CGPoint) -> CGEvent? {
        guard let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 1,
                                  wheel1: Int32(delta), wheel2: 0, wheel3: 0) else { return nil }
        event.location = location
        event.flags = []
        event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        return event
    }
}
