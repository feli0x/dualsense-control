import GameController

/// Finds the controller, hands it to the mapper and keeps the light bar in sync.
@MainActor
final class ControllerManager {
    private let mapper: InputMapper
    private(set) var controller: GCController?
    var onChange: (() -> Void)?

    init(mapper: InputMapper) {
        self.mapper = mapper
    }

    func start() {
        let center = NotificationCenter.default
        center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
            let controller = note.object as? GCController
            MainActor.assumeIsolated { self?.connect(controller) }
        }
        center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] note in
            let controller = note.object as? GCController
            MainActor.assumeIsolated { self?.disconnect(controller) }
        }
        let existing = GCController.controllers()
        Log.info("controllers at launch: \(existing.count)")
        existing.forEach { connect($0) }
    }

    var statusText: String {
        guard let controller else { return "No controller — press the PS button" }
        var text = controller.vendorName ?? "Controller"
        if let battery = controller.battery, battery.batteryState != .unknown {
            text += " — \(Int((battery.batteryLevel * 100).rounded()))%"
            if battery.batteryState == .charging { text += " (charging)" }
        }
        return text
    }

    func updateLight(enabled: Bool) {
        controller?.light?.color = enabled
            ? GCColor(red: 0.0, green: 0.35, blue: 1.0)
            : GCColor(red: 0.35, green: 0.12, blue: 0.0)
    }

    private func connect(_ new: GCController?) {
        guard let new else { return }
        let name = new.vendorName ?? "unknown"
        guard let pad = new.extendedGamepad else {
            Log.info("ignoring \(name): no extended gamepad profile")
            return
        }
        if let current = controller, current !== new {
            Log.info("ignoring \(name): already using \(current.vendorName ?? "a controller")")
            return
        }
        controller = new
        Log.info("connected: \(name), dualSense=\(pad is GCDualSenseGamepad)")
        mapper.attach(pad)
        updateLight(enabled: mapper.enabled)
        onChange?()
    }

    private func disconnect(_ gone: GCController?) {
        guard let gone, gone === controller else { return }
        Log.info("disconnected: \(gone.vendorName ?? "unknown")")
        mapper.detach()
        controller = nil
        // Fall back to another controller that is still connected, if any.
        GCController.controllers().first { $0 !== gone && $0.extendedGamepad != nil }.map(connect)
        onChange?()
    }
}
