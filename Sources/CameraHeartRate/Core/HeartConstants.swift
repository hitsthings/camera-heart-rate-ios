// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed


fileprivate let absoluteMinInterval = 60000.0/220.0 // 220 max bpm = 60000/220 ms per beat. tachycardia can get up to 480 but they probably shouldn't be using this app...
fileprivate let aggressiveAbsoluteMinInterval = 60000.0/120.0 // unlikely to see higher than 120bpm
fileprivate let absoluteMaxInterval = 60000.0/26.0 // 26 min bpm world record minimum = 60000/26 ms per beat

public let minimumHeartBeatDurationMs = aggressiveAbsoluteMinInterval
public let maximumHeartBeatDurationMs = absoluteMaxInterval
