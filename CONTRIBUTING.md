# Contributing to CameraHeartRate

Thanks for your interest in improving CameraHeartRate!

## Ground rules

- Be respectful. This project follows the [Code of Conduct](CODE_OF_CONDUCT.md).
- For anything larger than a small fix, open an issue first so we can agree on the approach.
- Security problems must **not** be reported in public issues — see [SECURITY.md](SECURITY.md).

## Development

```sh
swift build
swift test
```

All changes need passing CI on macOS, and on iOS for anything touching platform code.

### Changing the algorithms

The numbers this library produces (BPM, RMSSD, quality) are user-facing health
signals, so behaviour changes need evidence:

- Add or update tests in `Tests/CameraHeartRateTests` that demonstrate the change.
  Synthetic signals live in `TestSignals.swift`.
- Describe in the pull request how the output changes and why it is better.
- Do not commit recordings of real people's physiological data.

## Pull requests

1. Fork and create a topic branch from `main`.
2. Keep pull requests focused; update `CHANGELOG.md` under *Unreleased*.
3. Sign off every commit (see below).
4. A maintainer review is required before merge; `main` is protected.

## Developer Certificate of Origin

By contributing you certify the [Developer Certificate of Origin 1.1](https://developercertificate.org/):
that you wrote the change, or otherwise have the right to submit it under this
project's license. Indicate this by adding a `Signed-off-by` line to each commit:

```sh
git commit -s
```

Contributions are licensed under the [Apache License 2.0](LICENSE).
