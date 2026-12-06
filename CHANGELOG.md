# Changelog

All notable changes to this project are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/) and the project uses
[Semantic Versioning](https://semver.org/). Until 1.0.0, minor versions may
contain breaking API changes.

## [Unreleased]

### Added
- Test coverage of the library raised from 59% to 94% of lines. Tests that pin down known bugs
  are written against the correct behaviour and skipped while `mainHasKnownBugs` (in
  `Tests/CameraHeartRateTests/KnownBugs.swift`) is `true`; set it to `false` once the fixes land.
- Initial extraction of the PPG signal-processing pipeline from the In8 iOS app
  as a standalone Swift package, with a public API.
- `PublicAPITests` covering the end-to-end pipeline through the public API only.

### Fixed
- Finger-placement suggestions: the "white flash" (press harder) and "strong
  red" (press lighter) checks compared 0–1 colour averages against 0–255
  thresholds, so they could never trigger. Thresholds are now 150/255 and 200/255.
- Dropped-frame ranges ended 1/fps *milliseconds* after the last dropped frame
  instead of one frame duration (1000/fps ms), so each range was about one
  frame too short and a single dropped frame had almost zero duration.

### Changed
- `PeakDetectionSmoothing.bandpass` is not yet implemented (the Butterworth
  band-pass filter is being reimplemented) and is a fatal error if used.
- `WindowingArray`'s subscript uses a plain getter instead of a `_read`
  coroutine, working around a Swift 6.4 compiler crash.
