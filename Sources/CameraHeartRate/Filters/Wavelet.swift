// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation
import Combine

public struct Wavelet {
  public let mother: [Double]
  public let father: [Double]
  // length of mother (wavelet, g) and father (scaling, h)
  public let f: Int
  public init(mother: [Double], father: [Double]) {
    if (mother.count != father.count) {
      fatalError("mother and father must be same length")
    }
    self.mother = mother
    self.father = father
    self.f = mother.count
  }
}


public let symlet4 = Wavelet(
  mother: [
    0,          -0.1071489,  0.04191097, 0.70373907, -1.13665824,  0.42123453,
    0.14031762, -0.0178247, -0.04557035, 0,           0,           0,
    0,           0,          0
  ],
  father: [
    0,           0.04557035, -0.0178247,-0.14031762,  0.42123453,  1.13665824,
    0.70373907, -0.04191097, -0.1071489, 0,           0,           0,
    0,           0,           0
  ]
)
public let haar = Wavelet(
  mother: [0, 1, -1, 0],
  father: [0, 1, 1, 0]
)

fileprivate struct BufferLevel {
  var approx : WindowingArray<[Double]>
  var detail : WindowingArray<[Double]>
  init(levels: Int, level: Int, f: Int) {
    // calculating level 4's 0-index requires the f'th index of level 3, which requires the 3*f'th index of level 2, which requires the 7*f'th index of level 1
    let pow2Minus1 = (1 << (levels - level)) - 1
    // level 0 is purely detail
    detail = WindowingArray<[Double]>(repeating: 0, count: level > 0 ? f * pow2Minus1 : 0)
    approx = WindowingArray<[Double]>(repeating: 0, count: f * pow2Minus1)
  }
}

fileprivate func formatRounded(_ d: Double, n: Int = 1) -> String {
  let pow10 = pow(10, Double(n))
  return String((d*pow10).rounded()/pow10)
}

fileprivate func printBuffers(_ bufferLevels: [BufferLevel]) {
  #if DEBUG
  var str = "\n"
  for (i, buffers) in bufferLevels.enumerated() {
    let approxStr = buffers.approx.map({ formatRounded($0) }).joined(separator: " ")
    let detailStr = buffers.detail.map({ formatRounded($0) }).joined(separator: " ")
    str += "\(i):\n\(approxStr)\n\(detailStr)\n\n"
  }
  NSLog(str)
  #endif
}


fileprivate func waveletForward<Point: Point2D>(wavelet: Wavelet, p: Point, i: Int, buffers: inout [BufferLevel]) -> Int? {
  let f = wavelet.f
  let levels = buffers.count
  buffers[0].approx[i] = p.y
  
  // a cell in a level "completes" when it has received all its input from the level above it.
  // We care about that event because that's when we can safely propagate its value into the next level.
  // This happens when
  // i == f*(2^level - 1) + j*2^level
  // where j is the index of the completing cell in that level
  // that is:
  // level 0 is raw data and every index is complete as soon as it is filled, that is i=j
  // level 1's 0-index completes at i=f, index 1 complets at i=f + 2, index 2 completes at i=f + 4, ...
  // level 2's 0-index completes at i=3f, index 1 complets at i=3f + 4, index 2 completes at i=3f + 8, ...
  // (I figured this out by manually writing it out)
  //
  // So to solve for j and find the last completed index
  // i - (2^level - 1)*f == j * 2^level
  // (i - (2^level - 1) * f) / 2^level == j
  //
  // We only want to populate this level when a cell in the level above is complete
  // That happens when j is an integer. When is j an integer? Rephrase the above
  // j == i/2^level - f * 2^level/2^level + f/2^level
  // j == (i + f)/2^level - f
  // Since f and i are always integers, then (i + f) has to be a multiple of 2^level for the whole thing to be an integer.
  var propagatingIndex : Int = i
  
  // every cell is an input to `f` cells in the next buffer level
  // each new raw data point
  for level in 1..<levels {
    let propagatedValue = buffers[level - 1].approx[propagatingIndex]
    
    // each cell with index J in this level is populated from cells in the level above that are ranging in indices from
    // 2*J to 2*J + f (each of which is populated by a simlar range of indices in the level above it)
    
    // lowest index that cares about completedPreviousIndex (the j where the highest cell it looks at is prevLevel[2j + f]):
    //2 * j + f == completedPreviousIndex
    // j = (completedPreviousIndex - f)/2
    let j = max(0, (propagatingIndex - f) / 2)
    
    // highest index that cares about completedPreviousIndex (the j' where the lowest/first cell it looks at is prevLevel[2j'])
    // but in this case, we're iterating from a variable we've already called j, so we expand j' as j' = j + maxK
    // 2*(j + maxK) == completedPreviousIndex
    // j + maxK = completedPreviousIndex/2
    // maxK = completedPreviousIndex/2 - j = (completedPrevioudsIndex/2) - (completedPreviousIndex - f)/2
    // maxK = (completedPreviousIndex - completedPreviousIndex + f)/2 = f / 2
    if (level == levels - 1) {
      for k in 0..<f/2 {
        buffers[level].detail[j + k] += propagatedValue*wavelet.father[f - k - 1]
        // ignore the last approx? since we will be filtering it out anyway
        buffers[level].approx[j + k] += propagatedValue*wavelet.mother[f - k - 1]
      }
    } else {
      for k in 0..<f/2 {
        buffers[level].detail[j + k] += propagatedValue*wavelet.father[f - k - 1]
        buffers[level].approx[j + k] += propagatedValue*wavelet.mother[f - k - 1]
      }
    }
    
    // calculate the propagating index for the next level, if there is one.
    guard let completedIndex = Int(exactly: Double(i + f) / Double(1 << level)).map({ $0 - f }) else {
      return nil
    }
    if (completedIndex < 0) {
      return nil
    }
    propagatingIndex = completedIndex
  }
  return propagatingIndex
}


// when the ith index in the lowest level completes,
// we can regenerate the 2*i and 2*i + 1 indexes in the level above (no future index will use those)
// this in turn allows us to regenerate 4*i, 4*i+1, 4*i+2, and 4*i+3 in the next level up, and so on.
// ultimately we want to rebuild the original signal, but using only the details from minLevel through buffers.count-1 (maxLevel)
//
fileprivate func waveletBackward(wavelet: Wavelet, i: Int, buffers: inout [BufferLevel], minLevel: Int) -> [Double] {
  printBuffers(buffers)
  let completedLevel = buffers.count - 1
  var level = completedLevel
  let f = wavelet.f
  let halfF = f/2
  var approx = Array(buffers[completedLevel].detail).prefix(i+1).suffix(halfF)
  var rebuildBuffer = [Double](repeating: 0, count: 1<<completedLevel)
  while level > minLevel {
    level -= 1
    let pow2 = 1<<(completedLevel - level)
    
    let startJ = i * pow2 // first index to regenerate
    let startI = (startJ-f)/2 // offset in the buffer from calculated indices, due to dropping all the preceding irrelevant indices
    for j in startJ..<(startJ + pow2) { // for each index to regenerate
      let startIForJ = (j-f)/2 // the first cell index that populates this particular j
      for k in 0..<halfF { // iterate through all the cells to regenerate from
        let partFromNextLevel = (approx[startIForJ + k - startI])*wavelet.mother[f - k - 1]
        // the original buffers are not offset by startI
        let partFromThisLevel = startIForJ + k < 0
          ? 0
          : buffers[level].detail[startIForJ + k]*wavelet.father[f - k - 1]
        rebuildBuffer[j - startJ] += partFromNextLevel + partFromThisLevel
      }
    }
    if (level == minLevel) {
      return rebuildBuffer
    } else {
      approx = rebuildBuffer.prefix(pow2)
      for i in 0..<pow2 {
        rebuildBuffer[i] = 0
      }
    }
  }
  return Array(approx)
}


/*
 index and the index range it's populated from
 
 0   1   2   (n-1)f ... i-f/2   i           2i-f  2i-f/2  2i-1   2i
 ----------------------------------------------------------
 0   2   4   2nf-2f     2i-f    2i          4i-2f 4i-f    4i-2   4i
 1   3   5   2nf-2f+1   2i-f+1
 ...................
 f-1 f+1     2nf-f-1    2i-1
 f   f+2     2nf-f      2i      2i+f        4i-f  4i      4i-2+f 4i+f
 
 
 
 */

// smooth the signal to remove noise.
// Wavelets will be an improvement - https://www.youtube.com/watch?v=J2wSPZZLKTw&ab_channel=Dr.AjayKumarVerma
public func waveletRebuild<T: Point2D, E, P: Publisher>(_ subject: P, wavelet: Wavelet = symlet4, _ levelsOfInterest: ClosedRange<Int> = 3...3) -> AnyPublisher<SourcedPoint2D<T>, E>
where E == P.Failure, P.Output == SourcedPoint2D<T> {
  let levels = levelsOfInterest.upperBound
  let minLevel = levelsOfInterest.lowerBound
  
  var buffers : [BufferLevel] = []
  for level in 0..<levels {
    buffers.append(BufferLevel(levels:levels, level:level, f:wavelet.f))
  }
  var i = -1
  var pendingPoints = [SourcedPoint2D<T>]()
  return subject
    .flatMap({ p -> AnyPublisher<SourcedPoint2D<T>, E> in
      i += 1
      //pendingPoints.append(p)
      if let completedIndex = waveletForward(wavelet: wavelet, p: p, i: i, buffers: &buffers) {
        return Just(
          //NOTE - did I break something by changing this?
          // the original point's y will be unchanged but it wasn't before.
          //SourcedPoint2D<T>(T(sPoint2D(x: p.x, y: y), x:p.x, y: y), x: p.x, y: y)
          p.map(y: buffers[levels - 1].approx[i])
        ).setFailureType(to: E.self).eraseToAnyPublisher()
//        let rebuiltSignals: [Double] = waveletBackward(wavelet: wavelet, i: completedIndex, buffers: &buffers, minLevel: minLevel)
//        let transformedPoints : [SourcedPoint2D<T>] = rebuiltSignals.enumerated().map({
//          let (i, y) =  $0
//          let p = pendingPoints[i]
//          return p.transform(x:p.x, y:y)
//        })
//        pendingPoints.removeFirst(rebuiltSignals.count)
//        return transformedPoints.publisher.eraseToAnyPublisher()
      }
      return Empty<SourcedPoint2D<T>, E>().eraseToAnyPublisher()
    })
    .eraseToAnyPublisher()
}
