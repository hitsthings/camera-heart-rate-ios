// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import XCTest

/// `main` has bugs that a full code review found; their fixes live on a separate branch. The tests
/// that pin those bugs down are written against the correct behaviour and skipped here. Once the
/// fixes are merged, set this to `false`: every skipped test then runs and must pass.
let mainHasKnownBugs = false

/// Skips the rest of the current test because it exercises a known bug on `main`.
///
/// Assertions made before this call still count, so a test can check what already works and then
/// skip the part that does not.
func skipKnownBug(_ bug: String) throws {
  if mainHasKnownBugs { throw XCTSkip("Known bug on main: \(bug)") }
}
