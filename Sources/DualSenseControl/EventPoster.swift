import AppKit
import CoreGraphics

/// Posts synthetic mouse, scroll and keyboard events. Needs Accessibility access,
/// without which CGEvent.post silently does nothing.
///
/// All coordinates are CoreGraphics global coordinates (origin top-left of the main
/// display). Never mix in NSEvent.mouseLocation, which is bottom-left based.
@MainActor
final class EventPoster {
    private let source = CGEventSource(stateID: .hidSystemState)

    /// Sub-pixel pointer position we track ourselves, so slow stick moves aren't lost to rounding.
    private var cursor = EventPoster.systemCursor()

    /// Where we recently put the pointer. macOS applies posted events asynchronously, so
    /// reading the location right after posting can return one of our *older* positions.
    /// That must not be mistaken for the real mouse having moved.
    private var recentPosts: [(point: CGPoint, time: TimeInterval)] = []

    /// Mouse buttons held down, counted, since ✕ and the touchpad both map to the left button.
    private var held: [CGMouseButton: Int] = [:]
    private var clickState: [CGMouseButton: Int64] = [:]
    private var lastDown: (button: CGMouseButton, time: TimeInterval, point: CGPoint, count: Int64)?

    private var scrollRemainder = CGVector.zero

    init() {
        // Don't suppress the real trackpad/keyboard after each synthetic event.
        source?.localEventsSuppressionInterval = 0
    }

    // MARK: Pointer

    func moveCursor(by delta: CGVector) {
        guard delta.dx != 0 || delta.dy != 0 else { return }
        syncWithSystemCursor()
        let target = Displays.clamp(from: cursor, to: CGPoint(x: cursor.x + delta.dx, y: cursor.y + delta.dy))
        let moved = CGVector(dx: target.x - cursor.x, dy: target.y - cursor.y)
        cursor = target

        let type: CGEventType
        let button: CGMouseButton
        if isHeld(.left) {
            (type, button) = (.leftMouseDragged, .left)
        } else if isHeld(.right) {
            (type, button) = (.rightMouseDragged, .right)
        } else if isHeld(.center) {
            (type, button) = (.otherMouseDragged, .center)
        } else {
            (type, button) = (.mouseMoved, .left)
        }
        guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                  mouseCursorPosition: cursor, mouseButton: button) else { return }
        event.setIntegerValueField(.mouseEventDeltaX, value: Int64(moved.dx.rounded()))
        event.setIntegerValueField(.mouseEventDeltaY, value: Int64(moved.dy.rounded()))
        post(event)
    }

    func setButton(_ button: CGMouseButton, down: Bool) {
        let count = held[button, default: 0]
        if down {
            held[button] = count + 1
            guard count == 0 else { return }   // already down via another control
        } else {
            guard count > 0 else { return }
            held[button] = count - 1
            guard count == 1 else { return }   // still held via another control
        }

        syncWithSystemCursor()
        if down {
            // Count consecutive clicks so apps see double/triple-clicks.
            let now = ProcessInfo.processInfo.systemUptime
            var state: Int64 = 1
            if let last = lastDown, last.button == button,
               now - last.time <= NSEvent.doubleClickInterval,
               hypot(cursor.x - last.point.x, cursor.y - last.point.y) < 6 {
                state = last.count + 1
            }
            lastDown = (button, now, cursor, state)
            clickState[button] = state
        }

        let type: CGEventType = switch (button, down) {
        case (.left, true): .leftMouseDown
        case (.left, false): .leftMouseUp
        case (.right, true): .rightMouseDown
        case (.right, false): .rightMouseUp
        case (_, true): .otherMouseDown
        case (_, false): .otherMouseUp
        }
        guard let event = CGEvent(mouseEventSource: source, mouseType: type,
                                  mouseCursorPosition: cursor, mouseButton: button) else { return }
        event.setIntegerValueField(.mouseEventClickState, value: clickState[button, default: 1])
        post(event)
    }

    func releaseAllButtons() {
        for (button, count) in held where count > 0 {
            held[button] = 1
            setButton(button, down: false)
        }
    }

    private func isHeld(_ button: CGMouseButton) -> Bool { held[button, default: 0] > 0 }

    /// If the real mouse/trackpad moved the pointer, continue from there.
    private func syncWithSystemCursor() {
        let actual = Self.systemCursor()
        let now = ProcessInfo.processInfo.systemUptime
        recentPosts.removeAll { now - $0.time > 0.25 }
        let isOurs = recentPosts.contains { hypot(actual.x - $0.point.x, actual.y - $0.point.y) < 2 }
        if !isOurs { cursor = actual }
    }

    private static func systemCursor() -> CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    // MARK: Scroll

    /// Positive dy scrolls towards the top of the content, positive dx towards the left.
    func scroll(by delta: CGVector) {
        scrollRemainder.dx += delta.dx
        scrollRemainder.dy += delta.dy
        let x = scrollRemainder.dx.rounded(.towardZero)
        let y = scrollRemainder.dy.rounded(.towardZero)
        guard x != 0 || y != 0 else { return }
        scrollRemainder.dx -= x
        scrollRemainder.dy -= y
        guard let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                                  wheel1: Int32(y), wheel2: Int32(x), wheel3: 0) else { return }
        event.location = Self.systemCursor()
        event.post(tap: .cghidEventTap)
    }

    func resetScroll() { scrollRemainder = .zero }

    // MARK: Keyboard

    func key(_ code: CGKeyCode, down: Bool, flags: CGEventFlags = [], isRepeat: Bool = false) {
        guard let event = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: down) else { return }
        event.flags = flags
        if isRepeat { event.setIntegerValueField(.keyboardEventAutorepeat, value: 1) }
        event.post(tap: .cghidEventTap)
    }

    /// Presses the modifier keys too, since some system shortcuts (Spotlight) ignore flags alone.
    func shortcut(_ code: CGKeyCode, flags: CGEventFlags) {
        let modifiers: [(CGKeyCode, CGEventFlags)] = [
            (KeyCode.command, .maskCommand), (KeyCode.shift, .maskShift),
            (KeyCode.option, .maskAlternate), (KeyCode.control, .maskControl),
        ].filter { flags.contains($0.1) }

        var active: CGEventFlags = []
        for (modifier, flag) in modifiers {
            active.insert(flag)
            key(modifier, down: true, flags: active)
        }
        key(code, down: true, flags: flags)
        key(code, down: false, flags: flags)
        for (modifier, flag) in modifiers.reversed() {
            active.remove(flag)
            key(modifier, down: false, flags: active)
        }
    }

    private func post(_ event: CGEvent) {
        event.post(tap: .cghidEventTap)
        recentPosts.append((cursor, ProcessInfo.processInfo.systemUptime))
    }
}

enum Displays {
    static func bounds() -> [CGRect] {
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success, count > 0 else { return [] }
        var ids = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetActiveDisplayList(count, &ids, &count) == .success else { return [] }
        return ids.prefix(Int(count)).map { CGDisplayBounds($0) }
    }

    /// Keeps the pointer on a screen: crossing onto another display is allowed,
    /// otherwise it slides along the edge of the display it's on.
    static func clamp(from old: CGPoint, to new: CGPoint) -> CGPoint {
        let screens = bounds()
        if screens.contains(where: { $0.contains(new) }) { return new }
        guard let screen = screens.first(where: { $0.contains(old) }) ?? screens.first else { return old }
        return CGPoint(x: min(max(new.x, screen.minX), screen.maxX - 1),
                       y: min(max(new.y, screen.minY), screen.maxY - 1))
    }
}
