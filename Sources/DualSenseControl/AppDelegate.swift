import AppKit
import ApplicationServices

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let poster = EventPoster()
    private let mapper: InputMapper
    private let controllers: ControllerManager
    private var statusItem: NSStatusItem!
    private var pollTimer: Timer?
    private var accessibilityTimer: Timer?
    private var activity: NSObjectProtocol?

    override init() {
        mapper = InputMapper(poster: poster)
        controllers = ControllerManager(mapper: mapper)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Log.reset()
        Log.info("launched, accessibility=\(AXIsProcessTrusted()) postEvents=\(CGPreflightPostEventAccess())")

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        statusItem.menu = menu

        mapper.onEnabledChange = { [weak self] _ in self?.refresh() }
        controllers.onChange = { [weak self] in self?.controllerChanged() }
        controllers.start()

        requestAccessibilityIfNeeded()
        refresh()
    }

    // MARK: Polling (only while a controller is connected)

    private func controllerChanged() {
        if controllers.controller != nil {
            startPolling()
        } else {
            stopPolling()
        }
        refresh()
    }

    private func startPolling() {
        guard pollTimer == nil else { return }
        // Keep App Nap from throttling the timer while we sit in the background.
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical],
            reason: "Reading game controller input")
        let timer = Timer(timeInterval: 1 / Tuning.pollHz, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.mapper.tick() }
        }
        // .common keeps it running while the status menu is open.
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func stopPolling() {
        pollTimer?.invalidate()
        pollTimer = nil
        if let activity { ProcessInfo.processInfo.endActivity(activity) }
        activity = nil
    }

    // MARK: Accessibility

    private func requestAccessibilityIfNeeded() {
        // Shows the system prompt once; the user then flips the switch in System Settings.
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        guard !AXIsProcessTrustedWithOptions(options) else { return }
        Log.info("waiting for Accessibility access")
        let timer = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkAccessibility() }
        }
        RunLoop.main.add(timer, forMode: .common)
        accessibilityTimer = timer
    }

    private func checkAccessibility() {
        guard AXIsProcessTrusted() else { return }
        Log.info("Accessibility access granted")
        accessibilityTimer?.invalidate()
        accessibilityTimer = nil
        refresh()
    }

    @objc private func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }

    // MARK: Menu bar

    private func refresh() {
        let connected = controllers.controller != nil
        let trusted = AXIsProcessTrusted()
        let symbol = !trusted ? "exclamationmark.triangle"
            : (connected && mapper.enabled) ? "gamecontroller.fill" : "gamecontroller"
        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "DualSense Control")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.appearsDisabled = trusted && !(connected && mapper.enabled)
        controllers.updateLight(enabled: mapper.enabled)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()

        menu.addItem(label(controllers.statusText))
        let toggle = item("Control the Mac", #selector(toggleEnabled))
        toggle.state = mapper.enabled ? .on : .off
        menu.addItem(toggle)

        let speedMenu = NSMenu()
        for speed in CursorSpeed.allCases {
            let entry = item(speed.title, #selector(setSpeed(_:)))
            entry.representedObject = speed.rawValue
            entry.state = speed == mapper.speed ? .on : .off
            speedMenu.addItem(entry)
        }
        let speedItem = NSMenuItem(title: "Pointer speed", action: nil, keyEquivalent: "")
        speedItem.submenu = speedMenu
        menu.addItem(speedItem)

        let controlsMenu = NSMenu()
        Mapping.legend.forEach { controlsMenu.addItem(label($0)) }
        let controlsItem = NSMenuItem(title: "Controls", action: nil, keyEquivalent: "")
        controlsItem.submenu = controlsMenu
        menu.addItem(controlsItem)

        menu.addItem(.separator())
        if AXIsProcessTrusted() {
            menu.addItem(label("Accessibility access: allowed"))
        } else {
            menu.addItem(item("Allow Accessibility access…", #selector(openAccessibilitySettings)))
        }
        menu.addItem(item("Open log", #selector(openLog)))
        menu.addItem(.separator())
        menu.addItem(NSMenuItem(title: "Quit DualSense Control",
                                action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
    }

    @objc private func toggleEnabled() { mapper.setEnabled(!mapper.enabled) }

    @objc private func setSpeed(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String, let speed = CursorSpeed(rawValue: raw) else { return }
        mapper.speed = speed
    }

    @objc private func openLog() { NSWorkspace.shared.open(Log.url) }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    private func label(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
}
