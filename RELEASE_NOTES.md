# ScreenVeil 1.0.0

ScreenVeil is a macOS menu bar privacy tool that hides the screen when you look away, leave your desk, remove compatible AirPods, or when another nearby face appears.

## Highlights

- AirPods head-motion protection without using the camera
- Camera protection with local Apple Vision face analysis
- Four-corner AirPods calibration and automatic per-session forward reference
- Presentation mode for temporarily sharing the screen
- Manual privacy shortcut and blur-timeout application switching
- Multi-display overlays and fullscreen-space support
- No telemetry, accounts, image storage, or cloud processing

## Reliability improvements

- Follows slow AirPods yaw-reference drift while the head is still, then freezes correction after a real turn is confirmed
- Requires a stable head pose before capturing the per-session forward reference
- Filters brief motion-threshold noise to avoid blur flashes and delayed recovery
- Keeps AirPods recalibration available while the screen is blurred
- Lets the camera protection shortcut stop the camera and clear an active blur
- Keeps a manually stopped protection mode stopped after lock, sleep, wake, and unlock

## Requirements

- Apple Silicon Mac
- macOS 13 or later
- macOS 14 or later for AirPods motion protection
- Camera permission for camera protection
- Motion & Fitness permission for AirPods protection

## Install

Open `ScreenVeil-v1.0.0.dmg`, then drag `ScreenVeil.app` to Applications.

The current review package is ad-hoc signed and is not notarized. Public distribution should use a Developer ID signature and Apple notarization.
