# DualSense Control

A macOS menu bar app that lets a PS5 DualSense (or PS4 DualShock) controller work as a mouse and keyboard.

## Build and run

```bash
scripts/build-app.sh --run
```

This builds `build/DualSenseControl.app` and signs it with your Apple Development certificate. A stable signature means the Accessibility grant survives rebuilds.

On first launch, allow the app under **System Settings → Privacy & Security → Accessibility**. Without that, macOS silently drops every event the app posts. The menu bar icon shows a warning triangle until access is granted.

Connect the controller over Bluetooth, or press the PS button if it's already paired.

## Controls

| Input | Action |
|---|---|
| Left stick | Move pointer |
| Right stick | Scroll |
| Touchpad | Move pointer; click = click |
| L2 / R2 (hold, analog) | Slower / faster pointer and scroll |
| ✕ | Click (hold to drag, tap twice to double-click) |
| ○ | Right-click |
| □ | Space |
| △ | Spotlight (⌘Space) |
| D-pad | Arrow keys (repeat while held) |
| L1 / R1 | Back / forward (⌘[ / ⌘]) |
| L3 / R3 | Middle-click / Return |
| Create | Escape |
| Options | Mission Control |
| PS | Pause / resume (the light bar turns orange while paused) |

To remap, edit `Mapping.bindings` in `Sources/DualSenseControl/Mapping.swift`. Speeds, deadzones and curves are in `Tuning` in the same file.

## Log

`~/Library/Logs/DualSenseControl.log` records connections, permission state and the first touchpad samples. The menu has an **Open log** item.
