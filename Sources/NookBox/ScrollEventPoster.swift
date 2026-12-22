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

/// How a synthetic scroll event is encoded.
enum ScrollEventMode: Equatable {
    /// Trackpad-style continuous pixel deltas with `began`/`changed`/`ended` phases.
    /// Preferred by local macOS scroll views, Electron, and browsers.
    case continuousPixel
    /// Classic discrete mouse-wheel line ticks without gesture phases.
    /// Remote desktop clients (Windows App / RDP, VNC, ToDesk, RustDesk, etc.)
    /// forward these cleanly to remote `MOUSEEVENTF_WHEEL` events where
    /// continuous pixel phases are often dropped or badly quantized.
    case discreteLine

    var alternate: Self { self == .continuousPixel ? .discreteLine : .continuousPixel }
}

/// Tracks the active scroll delivery path and event encoding, switching across
/// alternatives when a step produces no movement and remembering the combination
/// that worked once movement resumes.
struct ScrollDeliveryFallback {
    private(set) var path: ScrollEventPath
    private(set) var mode: ScrollEventMode
    private(set) var retries = 0
    let maximumRetries: Int
    private let candidates: [(ScrollEventPath, ScrollEventMode)]?

    init(initial: ScrollEventPath = .hid, maximumRetries: Int = 3) {
        self.path = initial
        self.mode = .continuousPixel
        self.maximumRetries = max(0, maximumRetries)
        self.candidates = nil
    }

    init(remoteDesktop: Bool) {
        let sequence: [(ScrollEventPath, ScrollEventMode)] = remoteDesktop
            ? [(.hid, .discreteLine), (.hid, .continuousPixel), (.pid, .discreteLine), (.pid, .continuousPixel)]
            : [(.hid, .continuousPixel), (.pid, .continuousPixel), (.hid, .discreteLine), (.pid, .discreteLine)]
        self.path = sequence[0].0
        self.mode = sequence[0].1
        self.maximumRetries = max(0, sequence.count - 1)
        self.candidates = sequence
    }

    mutating func recordProgress() {
        retries = 0
    }

    /// Switches to the next delivery path/mode immediately when a step produced
    /// no movement. Returns `false` once the retry budget is exhausted so the
    /// capture can conclude it reached the bottom of the page.
    mutating func shouldRetryAfterNoMovement() -> Bool {
        guard retries < maximumRetries else { return false }
        retries += 1
        if let candidates, !candidates.isEmpty {
            if let currentIndex = candidates.firstIndex(where: { $0.0 == path && $0.1 == mode }) {
                let next = candidates[(currentIndex + 1) % candidates.count]
                path = next.0
                mode = next.1
            } else {
                let next = candidates[retries % candidates.count]
                path = next.0
                mode = next.1
            }
        } else {
            path = path.alternate
        }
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
    /// Gap between the events of one continuous step.
    static let spacingMilliseconds = 16
    /// Gap between discrete wheel ticks sent to remote desktop clients.
    static let discreteSpacingMilliseconds = 50
    /// Conservative pixel-to-notch conversion for remote desktop wheel events.
    static let pixelsPerNotch = 110

    /// Converts a pixel displacement into a conservative number of discrete
    /// wheel notches (preserving direction, clamped to `1...3` per step so
    /// remote Windows apps keep generous overlap between frames).
    static func notches(forPixels amount: Int, maximumNotches: Int = 3) -> Int {
        guard amount != 0 else { return 0 }
        let cap = max(1, maximumNotches)
        let count = max(1, min(cap, (abs(amount) + pixelsPerNotch / 2) / pixelsPerNotch))
        return amount < 0 ? -count : count
    }

    /// Builds discrete mouse-wheel notch events (`units: .line`, no scroll
    /// phases) for remote desktop apps such as Windows App / RDP.
    static func discreteEvents(notches: Int, at location: CGPoint) -> [CGEvent] {
        let count = abs(notches)
        guard count > 0 else { return [] }
        let tick: Int32 = notches < 0 ? -1 : 1
        let source = CGEventSource(stateID: .privateState)
        var events: [CGEvent] = []
        events.reserveCapacity(count)
        for _ in 0..<count {
            guard let event = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 1,
                                      wheel1: tick, wheel2: 0, wheel3: 0) else { return [] }
            event.location = location
            event.flags = []
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 0)
            events.append(event)
        }
        return events
    }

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
