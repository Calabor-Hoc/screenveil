# Changelog

All notable changes to ScreenVeil will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- Look-away blur calibration that records normal head motion at the display and blurs only past that range. Looking down is not part of the blur threshold
- DeskShade name, bundle identifier `com.calaborhoc.deskshade`, and a roller-shade menu bar icon so this build can sit beside ScreenVeil
- Wide-open mouth gesture that immediately switches to a user-chosen app or shows a user-chosen image file, with no black-screen transition and no screenshot
- Two-step mouth calibration that saves only summary statistics and refuses a threshold when the normal and wide-open sets overlap
- Decoy-image dismissal with Escape, an optional click, and the menu command Dismiss Decoy Image

### Changed
- Uncalibrated look-away blur uses a wider fixed turn threshold, about 35° of yaw, instead of about 20°
- Camera face recognition runs only while an external display is connected
- Look-away blur uses yaw and upward pitch. Looking down does not blur
- A distant face is excluded by its size in the frame, tightened after mouth calibration. A second face is no longer a separate trigger
- Camera privacy capture requests about 12 FPS, and the blur clears shortly after the near face is forward again

## [1.0.0] - 2026-09-17

- Added motion-gated AirPods yaw drift correction, stable neutral capture, and pose debounce to prevent false blur during long sessions.

### Added
- AirPods privacy protection for looking up, turning away, and removing the earbuds
- Camera privacy protection for absence, movement, head direction, and a nearby second face
- Presentation mode, manual privacy shortcut, and blur-timeout application switching
- Four-corner AirPods recalibration with per-session forward-pose recovery
- Local-only privacy processing with camera shutdown when protection is disabled

### Changed
- Rebranded the application as ScreenVeil with a new app icon and independent bundle identifier
- Release packages now target Apple Silicon only
- Simplified Settings and removed posture analytics and unrelated support UI
- Default release builds keep automatic updates disabled until a ScreenVeil-specific feed and signing key are configured

### Fixed
- Returning to a forward-facing pose reliably clears camera and AirPods blur
- Camera protection can be stopped while the screen is blurred
- Recalibration remains accessible during AirPods blur or temporary motion-data loss
- A stopped protection mode stays stopped across duplicate macOS lock, sleep, wake, and unlock events
