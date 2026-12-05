// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed


import XCTest
@testable import CameraHeartRate

class MathTests: XCTestCase {

  override func setUpWithError() throws {
      // Put setup code here. This method is called before the invocation of each test method in the class.
  }

  override func tearDownWithError() throws {
      // Put teardown code here. This method is called after the invocation of each test method in the class.
  }
  
  
  class Wrapped {
    let num: Double
    init(num: Double) {
      self.num = num
    }
  }
  
  fileprivate func falses(_ count: Int) -> [Bool] {
    return [Bool](repeating: false, count: count)
  }
  
  func testSlidingMax() throws {
    let cases : [(inputs:[Double], maxes:[Bool], name: String)] = [
      (inputs: [1.0,2,3,4,5,6,7,8,9,10,11], maxes: falses(11), name: "increasing"),
      (inputs: [11,10,9,8,7,6,5,4,3,2,1], maxes: falses(11), name: "decreasing"),
      // really shouldn't return true...
      //(inputs: [1,2,1,2,1,2,1,2,1,2,1,2], maxes: falses(5) + [true] + falses(6), name: "alternating"),
      (inputs: [1,2,3,4,5,6,5,4,3,2,1], maxes: falses(5) + [true] + falses(5), name: "mountain"),
      // really shouldn't return true...
      //(inputs: [1,2,3,4,5,6,5,6,5,4,3,2,1], maxes: falses(5) + [true] + falses(7), name: "twin peaks"),
      (inputs: [6,5,4,3,2,1,2,3,4,5,6], maxes: falses(11), name: "valley"),
      (inputs: [9,10,9,8,7,6,5,4,3,2,1], maxes: falses(11), name: "premature"),
      (inputs: [1,2,3,4,5,6,7,8,9,10,9], maxes: falses(11), name: "late bloom"),
      (inputs: [1,2,3,4,5,4,3,2,4,5,4,3,2,1], maxes: falses(4) + [true] + falses(4) + [true] + falses(4), name: "healthy distance"),
    ]
    for (inputs, maxes, name) in cases {
      guard inputs.count == maxes.count else {
        XCTFail("Invalid test case \(name). inputs: \(inputs.count), maxes: \(maxes.count)")
        continue
      }
      let appliedMax = SlidingMax(window:8).apply(inputs.publisher.map { Wrapped(num:$0) }, { $0.num })
      guard let (maybeOutputs, completion) = appliedMax.collectBlocking(timeout: .now() + 2) else {
        XCTFail("timed out on test case \(name)")
        continue
      }
      guard let outputs = maybeOutputs else {
        XCTFail("No outputs produced for test case \(name). Failed with \(completion)")
        continue
      }
      XCTAssertEqual(outputs.count, inputs.count, "Incorrect number of outputs in test case \(name).")
      
      for i in 0..<inputs.count {
        XCTAssertEqual(outputs[i].element.num, inputs[i], "Incorrect element at index \(i) in test case \(name)")
        XCTAssertEqual(outputs[i].max, maxes[i], "Incorrect max label at index \(i) in test case \(name)")
      }
    }
  }
}
