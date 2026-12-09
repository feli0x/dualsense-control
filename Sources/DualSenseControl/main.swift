import AppKit
import GameController

// Must be set before any controller is touched. Without it macOS only delivers
// controller input to the frontmost app, and a menu bar app is never frontmost.
GCController.shouldMonitorBackgroundEvents = true

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()   // never returns, so `delegate` stays alive
}
