import AppKit
import GameController

/// Turns gamepad state into pointer, scroll and key events.
/// Buttons arrive via handlers; sticks are polled in `tick()`, because a stick
/// held still produces no change events but should keep the pointer moving.
@MainActor
final class InputMapper {
    private let poster: EventPoster
    private var pad: GCExtendedGamepad?

    private(set) var enabled = true
    var onEnabledChange: ((Bool) -> Void)?

    var speed: CursorSpeed {
        get { CursorSpeed(rawValue: UserDefaults.standard.string(forKey: "cursorSpeed") ?? "") ?? .normal }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "cursorSpeed") }
    }

    private var lastTick: TimeInterval?
    private var repeating: [CGKeyCode: TimeInterval] = [:]   // key → next repeat time
    private var heldKeys: Set<CGKeyCode> = []
    private var lastTouch: (x: Float, y: Float, time: TimeInterval)?
    /// Touchpad movement since the last tick. x and y arrive as separate callbacks,
    /// so they're collected here and posted together with the stick movement.
    private var pendingTouch = CGVector.zero
    private var touchLogBudget = 20

    init(poster: EventPoster) {
        self.poster = poster
    }

    // MARK: Wiring

    func attach(_ pad: GCExtendedGamepad) {
        self.pad = pad
        lastTick = nil

        bind(pad.buttonA, .cross)
        bind(pad.buttonB, .circle)
        bind(pad.buttonX, .square)
        bind(pad.buttonY, .triangle)
        bind(pad.leftShoulder, .l1)
        bind(pad.rightShoulder, .r1)
        if let l3 = pad.leftThumbstickButton { bind(l3, .l3) }
        if let r3 = pad.rightThumbstickButton { bind(r3, .r3) }
        bind(pad.buttonMenu, .options)
        if let create = pad.buttonOptions { bind(create, .create) }
        if let ps = pad.buttonHome { bind(ps, .ps) }
        bind(pad.dpad.up, .dpadUp)
        bind(pad.dpad.down, .dpadDown)
        bind(pad.dpad.left, .dpadLeft)
        bind(pad.dpad.right, .dpadRight)

        // Ask macOS not to use PS / Create for its own gestures (Launchpad, screenshots).
        for element in [pad.buttonHome, pad.buttonOptions].compactMap({ $0 }) {
            element.preferredSystemGestureState = .disabled
        }

        let touchpad: (button: GCControllerButtonInput, primary: GCControllerDirectionPad)? =
            if let ds = pad as? GCDualSenseGamepad { (ds.touchpadButton, ds.touchpadPrimary) }
            else if let ds4 = pad as? GCDualShockGamepad { (ds4.touchpadButton, ds4.touchpadPrimary) }
            else { nil }
        if let touchpad {
            bind(touchpad.button, .touchpad)
            touchpad.primary.valueChangedHandler = { [weak self] _, x, y in
                MainActor.assumeIsolated { self?.touchMoved(x: x, y: y) }
            }
        }
    }

    func detach() {
        releaseEverything()
        pad = nil
    }

    private func bind(_ input: GCControllerButtonInput, _ button: PadButton) {
        input.pressedChangedHandler = { [weak self] _, _, pressed in
            // Handlers run on the controller's handlerQueue, which defaults to main.
            MainActor.assumeIsolated { self?.handle(button, pressed: pressed) }
        }
    }

    // MARK: Enable / disable

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        if !on { releaseEverything() }
        enabled = on
        Log.info(on ? "enabled" : "paused")
        onEnabledChange?(on)
    }

    private func releaseEverything() {
        poster.releaseAllButtons()
        for code in heldKeys { poster.key(code, down: false) }
        heldKeys.removeAll()
        repeating.removeAll()
        poster.resetScroll()
        lastTouch = nil
        pendingTouch = .zero
    }

    // MARK: Buttons

    private func handle(_ button: PadButton, pressed: Bool) {
        Log.info("\(button.symbol) \(pressed ? "down" : "up")\(enabled ? "" : " (paused)")")
        guard let action = Mapping.actions[button] else { return }
        if case .toggleEnabled = action {
            if pressed { setEnabled(!enabled) }
            return
        }
        guard enabled else { return }

        switch action {
        case .leftClick:
            poster.setButton(.left, down: pressed)
        case .rightClick:
            poster.setButton(.right, down: pressed)
        case .middleClick:
            poster.setButton(.center, down: pressed)
        case .key(let code, let flags) where flags.isEmpty:
            if pressed { heldKeys.insert(code) } else { heldKeys.remove(code) }
            poster.key(code, down: pressed)
        case .key(let code, let flags):
            if pressed { poster.shortcut(code, flags: flags) }
        case .repeatingKey(let code):
            if pressed {
                heldKeys.insert(code)
                poster.key(code, down: true)
                repeating[code] = ProcessInfo.processInfo.systemUptime + Tuning.repeatDelay
            } else {
                heldKeys.remove(code)
                repeating[code] = nil
                poster.key(code, down: false)
            }
        case .openApp(let path):
            if pressed {
                NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path),
                                                   configuration: NSWorkspace.OpenConfiguration())
            }
        case .toggleEnabled:
            break
        }
    }

    // MARK: Sticks (polled)

    func tick() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(now - (lastTick ?? now), 0.05)
        lastTick = now
        guard enabled, let pad, dt > 0 else { return }

        let multiplier = speedMultiplier(pad)

        let move = Self.shape(pad.leftThumbstick, deadzone: Tuning.stickDeadzone, curve: Tuning.stickCurve)
        let step = speed.pixelsPerSecond * multiplier * dt
        // Stick up is +y, screen up is -y.
        let delta = CGVector(dx: move.dx * step + pendingTouch.dx, dy: -move.dy * step + pendingTouch.dy)
        pendingTouch = .zero
        poster.moveCursor(by: delta)

        let scroll = Self.shape(pad.rightThumbstick, deadzone: Tuning.scrollDeadzone, curve: Tuning.scrollCurve)
        if scroll != .zero {
            let step = Tuning.scrollSpeed * multiplier * dt * (Tuning.invertScroll ? -1 : 1)
            poster.scroll(by: CGVector(dx: -scroll.dx * step, dy: scroll.dy * step))
        } else {
            poster.resetScroll()
        }

        for (code, next) in repeating where now >= next {
            poster.key(code, down: true, isRepeat: true)
            repeating[code] = now + Tuning.repeatInterval
        }
    }

    /// L2 slows down, R2 speeds up, both analog.
    private func speedMultiplier(_ pad: GCExtendedGamepad) -> Double {
        let l2 = Double(pad.leftTrigger.value)
        let r2 = Double(pad.rightTrigger.value)
        return (1 - l2 * (1 - Tuning.precisionFactor)) * (1 + r2 * (Tuning.turboFactor - 1))
    }

    /// Radial deadzone plus a response curve; returns a vector of length 0...1.
    static func shape(_ stick: GCControllerDirectionPad, deadzone: Double, curve: Double) -> CGVector {
        let x = Double(stick.xAxis.value)
        let y = Double(stick.yAxis.value)
        let length = hypot(x, y)
        guard length > deadzone else { return .zero }
        let strength = pow((min(length, 1) - deadzone) / (1 - deadzone), curve)
        return CGVector(dx: x / length * strength, dy: y / length * strength)
    }

    // MARK: Touchpad

    private func touchMoved(x: Float, y: Float) {
        let now = ProcessInfo.processInfo.systemUptime
        if touchLogBudget > 0 {
            touchLogBudget -= 1
            Log.info(String(format: "touchpad x=%.3f y=%.3f", x, y))
        }

        // Touch start and lift arrive one axis at a time, with the other axis at exactly 0
        // (e.g. lift: x→0, then y→0). A real finger hitting exactly 0 is rare and costs one sample.
        if x == 0 || y == 0 {
            lastTouch = nil
            return
        }
        defer { lastTouch = (x, y, now) }

        // The first sample of a new touch only sets the starting point.
        guard enabled, let pad, let last = lastTouch, now - last.time < Tuning.touchGap else { return }
        let dx = Double(x - last.x)
        let dy = Double(y - last.y)
        guard hypot(dx, dy) < Tuning.touchMaxJump else { return }

        let scale = Tuning.touchpadSpeed * speedMultiplier(pad)
        pendingTouch.dx += dx * scale
        pendingTouch.dy -= dy * scale * Tuning.touchpadAspect   // pad up is +y, screen up is -y
    }
}
