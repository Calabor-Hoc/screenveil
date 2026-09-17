# ScreenVeil

**English** | [简体中文](README.zh-CN.md)

**Automatically hide your Mac screen when you look away, leave your desk, or remove your headphones.**

ScreenVeil is a macOS menu bar privacy utility. It can use head-motion data from compatible AirPods or analyze face state locally with the Mac camera. When you stop facing the display, leave your desk, or another person appears nearby, ScreenVeil blurs the screen to reduce accidental exposure of your work.

> ScreenVeil reduces the chance of accidental disclosure. It does not replace screen locking, FileVault, or your organization's information security controls.

## Features

- **AirPods protection:** Blurs the screen when you look up or turn left or right. Looking down at a keyboard or notes does not trigger it.
- **Headphone removal protection:** Hides the screen immediately when the AirPods stop providing motion data.
- **Camera protection:** Detects no face, the user leaving, looking up, turning away, and a nearby second face.
- **Stable recovery:** Clears the blur automatically after one stable, forward-facing face returns.
- **Four-point calibration:** Recalibrate AirPods by looking at each corner of the display and pressing Space.
- **Presentation mode:** Pauses automatic protection for 5, 15, or 30 minutes while sharing content with someone.
- **Manual protection:** Immediately hides the screen with `Control–Option–P` by default.
- **Timed app switching:** Switches to a selected application after the screen has remained blurred for a chosen duration.
- **Multiple displays:** Places privacy overlays on every connected display.
- **Lock-state preservation:** If protection was stopped, unlocking the Mac does not start it again.

## How it works

### AirPods mode

ScreenVeil uses headphone attitude data provided by Core Motion. On first use and manual recalibration, it displays four calibration targets. After the headphones are put on again, it waits for a stable head pose before recording a temporary forward-facing reference. While the head remains still and no turn-away has been confirmed, the yaw reference follows slow Core Motion drift; it freezes as soon as a real turn is detected. Pitch correction remains bounded, and noisy threshold crossings must persist briefly before changing the blur state.

AirPods models with head-motion data include AirPods Pro, AirPods Max, AirPods 3, and AirPods 4 with Active Noise Cancellation. AirPods mode requires macOS 14 or later and Motion & Fitness permission.

### Camera mode

ScreenVeil uses Apple Vision to analyze face rectangles and head angles in low-resolution frames entirely on the Mac. The camera normally captures at 640×480 and up to about 5 FPS. Analysis runs at about 2 FPS while the screen is visible and up to about 5 FPS while it is blurred.

Protection is triggered when:

- the user leaves the frame or their apparent distance changes substantially;
- the user looks up or turns left or right;
- a second, sufficiently close face appears; or
- the camera reference has not been established yet.

The blur clears after one stable, forward-facing face returns. Opening the ScreenVeil menu temporarily reveals the menu area so protection can be disabled or presentation mode can be selected.

### No available sensor

If the camera cannot start and no AirPods motion data is available, ScreenVeil turns automatic protection off and keeps the screen visible. Manual protection remains available from the menu or with `Control–Option–P`.

## Privacy

- Camera frames are processed only in local memory. They are not saved, recorded, or uploaded.
- AirPods motion data is computed locally and is not saved or uploaded.
- The app contains no telemetry, user analytics, or account system.
- Default release builds make no automatic-update network requests. Updates can be enabled explicitly after configuring an independent Sparkle signing key.

See [PRIVACY.md](PRIVACY.md) for the full privacy description.

## Requirements

- macOS 13 Ventura or later;
- Camera permission for camera mode;
- macOS 14 or later, compatible hardware, and Motion & Fitness permission for AirPods mode;
- Apple Silicon Mac (`arm64`).

## Installation

1. Download `ScreenVeil-vX.Y.Z.dmg` from [Releases](../../releases).
2. Open the DMG and drag `ScreenVeil.app` into Applications.
3. Launch ScreenVeil and grant the permissions required by the selected mode.

Local review packages use ad-hoc signing. Another Mac may require opening the app with Finder's **Open** context-menu command. Public distribution should use an Apple Developer ID signature and Apple notarization so users can install it through the normal macOS flow.

## Usage

ScreenVeil stays in the menu bar after launch. Its menu provides controls to:

- blur the screen immediately or clear a manual lock;
- enable or disable AirPods protection;
- recalibrate AirPods;
- enable or disable camera protection;
- start or end presentation mode;
- open Settings; and
- quit the app.

The **Support ScreenVeil** menu offers both [Ko-fi (PayPal)](https://ko-fi.com/leo_xiyuan) and [AFDIAN](https://afdian.com/a/Leo_xiyuan). Support is optional and does not unlock any app features.

If camera protection has already blurred the display, the default `Control–Option–P` shortcut stops the camera and clears the blur. The green camera indicator shown by macOS is the system privacy indicator.

## Building from source

### Requirements

- Xcode Command Line Tools;
- Swift 5.9 or later.

```bash
git clone https://github.com/jzymessi/screenveil.git
cd screenveil

# Run tests
swift test --disable-sandbox

# Native development build
./build.sh --dev

# Apple Silicon release build
./build.sh

# Create local-review ZIP, DMG, and SHA-256 files
./release.sh 1.0.0
```

The application is written to `build/ScreenVeil.app`; release artifacts are written to `dist/1.0.0/`. `release.sh` only creates local files. It does not create a Git tag, push code, or upload a GitHub Release.

### Automatic updates

Default builds disable Sparkle updates. After configuring a ScreenVeil-specific Sparkle EdDSA public key, updates can be enabled explicitly:

```bash
SPARKLE_PUBLIC_ED_KEY="your public key" ./build.sh --with-updater
```

## Project structure

```text
Sources/
├── App/             # Application entry point
├── AppDelegate/     # Lifecycle, privacy modes, and calibration flows
├── Core/            # State and privacy decision logic
├── Detectors/       # AirPods and camera detectors
├── Settings/        # Settings and migration
├── System/          # System-event monitoring
└── UI/              # Menu bar, settings, calibration, and overlay UI
```

## Known limitations

- Camera detection depends on lighting, occlusion, and camera placement. A short visible window can still exist before protection activates.
- AirPods availability depends on the exact model, macOS version, and whether Core Motion continues to provide data.
- The default blur effect uses a private macOS CoreGraphics API. Compatibility mode uses the public `NSVisualEffectView` API.
- Review packages without Developer ID signing and Apple notarization are not suitable for frictionless distribution to general users.

## License

[MIT License](LICENSE)
