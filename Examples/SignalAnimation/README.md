# Signal animation

Renders an animation of `HeartRateSession` working through a fingertip recording:

- **Raw signal**: each frame reduced to one value, the mean of its red and green channels.
- **Filtered signal and detected beats**: the real-time signal the peak detector runs on, with every
  beat it found marked (the faint lines carry each beat back up to the raw signal).
- **Signal quality**: the rolling 0–100% score and the finger-placement hint.
- **Heart rate**: the median of the latest five beat-to-beat intervals, with a heart that beats on
  each detected peak.
- **Session summary** at the end: heart rate, heart-rate variability (RMSSD), mean beat-to-beat
  interval, quality and the number of intervals measured.

It needs macOS and [ffmpeg](https://ffmpeg.org) on the `PATH` to encode.

`Recordings/fingertip.mp4` is a minute of a fingertip over an iPhone 6s camera with the torch on,
scaled down to 320 px wide with the sound removed. The README's animation and screenshots in
[`docs/images`](../../docs/images) were made from it:

```bash
cd Examples/SignalAnimation
swift run -c release signal-animation Recordings/fingertip.mp4 ../../docs/images/signal-animation.gif --width 640 --fps 12
swift run -c release signal-animation Recordings/fingertip.mp4 ../../docs/images/signal-animation.mp4 --width 1280 --fps 30
swift run -c release signal-animation Recordings/fingertip.mp4 ../../docs/images/live.png --width 1600 --at 30
swift run -c release signal-animation Recordings/fingertip.mp4 ../../docs/images/summary.png --width 1600 --at end
```

The output is a `.gif`, `.mp4`, `.mov` or `.png`. A `.png` is one moment: `--at` takes the time in
seconds, or `end` for the summary. Run with `--help` for the other options: `--window` sets how
many seconds of signal are on screen, `--summary-seconds` how long the summary is held at the end,
and `--speed` plays the recording faster.

Any video of a fingertip covering the camera with the torch on works, such as one recorded with the
Camera app.
