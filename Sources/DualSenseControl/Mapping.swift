import CoreGraphics
import Foundation

/// Every tunable number lives here.
enum Tuning {
    static let pollHz: Double = 120

    // Left stick → pointer
    static let stickDeadzone = 0.12
    static let stickCurve = 2.2            // > 1 gives finer control near the centre
    static let precisionFactor = 0.3       // speed with L2 fully pressed
    static let turboFactor = 2.5           // speed with R2 fully pressed

    // Right stick → scroll
    static let scrollDeadzone = 0.15
    static let scrollCurve = 2.0
    static let scrollSpeed = 1600.0        // pixels per second at full deflection
    static let invertScroll = false        // false: stick up scrolls towards the top of the page

    // Touchpad → pointer (pad axes run -1...1)
    static let touchpadSpeed = 550.0       // pixels per pad unit, horizontally
    static let touchpadAspect = 0.55       // the pad is about half as tall as it is wide
    static let touchGap: TimeInterval = 0.1 // longer silence than this = a new touch
    static let touchMaxJump = 0.5          // ignore bigger jumps (finger lifted / re-placed)

    // D-pad key repeat
    static let repeatDelay: TimeInterval = 0.4
    static let repeatInterval: TimeInterval = 1.0 / 25
}

enum CursorSpeed: String, CaseIterable {
    case slow, normal, fast

    var pixelsPerSecond: Double {
        switch self {
        case .slow: 900
        case .normal: 1600
        case .fast: 2600
        }
    }

    var title: String { rawValue.capitalized }
}

/// macOS virtual key codes (Carbon kVK_*), US/ANSI positions.
enum KeyCode {
    static let `return`: CGKeyCode = 36
    static let tab: CGKeyCode = 48
    static let space: CGKeyCode = 49
    static let escape: CGKeyCode = 53
    static let leftBracket: CGKeyCode = 33
    static let rightBracket: CGKeyCode = 30
    static let left: CGKeyCode = 123
    static let right: CGKeyCode = 124
    static let down: CGKeyCode = 125
    static let up: CGKeyCode = 126
    static let command: CGKeyCode = 55
    static let shift: CGKeyCode = 56
    static let option: CGKeyCode = 58
    static let control: CGKeyCode = 59
}

enum PadButton: CaseIterable {
    case cross, circle, square, triangle
    case l1, r1, l3, r3
    case create, options, ps, touchpad
    case dpadUp, dpadDown, dpadLeft, dpadRight

    var symbol: String {
        switch self {
        case .cross: "✕"
        case .circle: "○"
        case .square: "□"
        case .triangle: "△"
        case .l1: "L1"
        case .r1: "R1"
        case .l3: "L3"
        case .r3: "R3"
        case .create: "Create"
        case .options: "Options"
        case .ps: "PS"
        case .touchpad: "Touchpad click"
        case .dpadUp: "D-pad ↑"
        case .dpadDown: "D-pad ↓"
        case .dpadLeft: "D-pad ←"
        case .dpadRight: "D-pad →"
        }
    }
}

enum Action {
    case leftClick, rightClick, middleClick
    /// Without modifiers the key is held for as long as the button is.
    /// With modifiers it fires the shortcut once on press.
    case key(CGKeyCode, CGEventFlags = [])
    /// Like a held keyboard key: repeats while the button is held.
    case repeatingKey(CGKeyCode)
    case openApp(String)
    case toggleEnabled
}

struct Binding {
    let button: PadButton
    let action: Action
    let label: String
}

/// The button layout. Edit this to remap.
enum Mapping {
    static let bindings: [Binding] = [
        Binding(button: .cross, action: .leftClick, label: "Click (hold to drag)"),
        Binding(button: .circle, action: .rightClick, label: "Right-click"),
        Binding(button: .square, action: .key(KeyCode.space), label: "Space"),
        Binding(button: .triangle, action: .key(KeyCode.space, .maskCommand), label: "Spotlight"),
        Binding(button: .l1, action: .key(KeyCode.leftBracket, .maskCommand), label: "Back (⌘[)"),
        Binding(button: .r1, action: .key(KeyCode.rightBracket, .maskCommand), label: "Forward (⌘])"),
        Binding(button: .l3, action: .middleClick, label: "Middle-click"),
        Binding(button: .r3, action: .key(KeyCode.return), label: "Return"),
        Binding(button: .create, action: .key(KeyCode.escape), label: "Escape"),
        Binding(button: .options, action: .openApp("/System/Applications/Mission Control.app"), label: "Mission Control"),
        Binding(button: .ps, action: .toggleEnabled, label: "Pause / resume"),
        Binding(button: .touchpad, action: .leftClick, label: "Click"),
        Binding(button: .dpadUp, action: .repeatingKey(KeyCode.up), label: "Arrow up"),
        Binding(button: .dpadDown, action: .repeatingKey(KeyCode.down), label: "Arrow down"),
        Binding(button: .dpadLeft, action: .repeatingKey(KeyCode.left), label: "Arrow left"),
        Binding(button: .dpadRight, action: .repeatingKey(KeyCode.right), label: "Arrow right"),
    ]

    static let actions: [PadButton: Action] =
        Dictionary(uniqueKeysWithValues: bindings.map { ($0.button, $0.action) })

    /// Shown in the menu bar's Controls submenu.
    static let legend: [String] = [
        "Left stick — move pointer",
        "Right stick — scroll",
        "Touchpad — move pointer",
        "L2 / R2 (hold) — slower / faster",
    ] + bindings.map { "\($0.button.symbol) — \($0.label)" }
}
