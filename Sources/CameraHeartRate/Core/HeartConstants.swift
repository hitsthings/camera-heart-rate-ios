// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed


fileprivate let absoluteMinInterval = 60000.0/220.0 // 220 max bpm = 60000/220 ms per beat. tachycardia can get up to 480 but they probably shouldn't be using this app...
fileprivate let absoluteMaxInterval = 60000.0/26.0 // 26 min bpm world record minimum = 60000/26 ms per beat

/// The shortest beat-to-beat interval the detectors accept (220 bpm). Peak detection suppresses any
/// peak closer than this to a larger one, so it caps the heart rate that can be measured.
public let minimumHeartBeatDurationMs = absoluteMinInterval
/// The longest beat-to-beat interval the detectors accept (26 bpm).
public let maximumHeartBeatDurationMs = absoluteMaxInterval
