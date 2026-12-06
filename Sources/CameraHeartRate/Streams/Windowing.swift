// SPDX-License-Identifier: Apache-2.0
// Copyright 2021-2026 Adam Ahmed

import Foundation
import Combine

/// Re-emits every element of `p`, each one only after `n - 1` later elements have arrived
/// (the tail is released when `p` finishes).
public func delayBy<T, E, P : Publisher>(by n: Int, _ p: P) -> AnyPublisher<T, E>
where T == P.Output, E == P.Failure{
  if n <= 1 {
    return p.eraseToAnyPublisher()
  }
  return p
    .map { Optional($0) }
    .append([T?](repeating: nil, count: n))
    .scan([] as [T?], {
      var ts = $0.suffix(n-1)
      ts.append($1)
      return Array(ts)
    })
    .compactMap({ (ts: [T?]) -> T? in
      if ts.count < n {
        return nil
      }
      return ts[0]
    })
    .eraseToAnyPublisher()
}

/// Sliding windows of up to `size` elements: growing windows while the stream starts, full
/// windows while it runs, and shrinking windows after it finishes.
public func windowing<T, E, P : Publisher>(publisher : P, maxSize size: Int) -> AnyPublisher<[T], E>
  where T == P.Output, E == P.Failure {
  return Deferred { () -> AnyPublisher<[T], E> in
    var last : [T]? = nil
    return publisher
      .map({ p in [p] as [T] })
      .scan([T]()) {
        if ($0.count != size) {
          return $0 + $1
        }

        var t = $0.dropFirst()
        t.append($1[0])
        return [T](t)
      }
      .append([])
      .flatMap({ (ts : [T]) -> AnyPublisher<[T], E> in
        if ts.count == 0 {
          guard let last = last else {
            return Empty<[T], E>().eraseToAnyPublisher()
          }
          // the tails of the last window, after the window itself (already published)
          var real : ArraySlice<T> = last.dropFirst()
          var outs : [[T]] = []
          while(real.count > 0) {
            outs.append([T](real))
            real = real.dropFirst()
          }
          return outs.publisher.setFailureType(to: E.self).eraseToAnyPublisher()
        }
        last = ts
        return Just(ts).setFailureType(to: E.self).eraseToAnyPublisher()
      })
      .eraseToAnyPublisher()
  }
  .eraseToAnyPublisher()
}
public func windowing<T, E, P : Publisher>(publisher : P, size: Int) -> AnyPublisher<[T], E>
  where T == P.Output, E == P.Failure {
  return windowing(publisher: publisher, maxSize: size)
    .compactMap({ return $0.count == size ? $0 : nil })
    .eraseToAnyPublisher()
}

/// One window per element of `publisher`, in order: the element together with up to `before`
/// elements preceding it and up to `after` following it. Windows are clipped at the ends of the
/// stream, so every element is emitted exactly once; `center` is the element's index in `window`.
func centeredWindows<T, E, P : Publisher>(_ publisher: P, before: Int, after: Int) -> AnyPublisher<(window: [T], center: Int), E>
  where T == P.Output, E == P.Failure {
  let before = max(0, before), after = max(0, after)
  return Deferred { () -> AnyPublisher<(window: [T], center: Int), E> in
    var buffer = [T]()
    var next = 0 // index in `buffer` of the next element to emit
    func ready(finished: Bool) -> [(window: [T], center: Int)] {
      var out = [(window: [T], center: Int)]()
      while next < buffer.count && (finished || buffer.count - 1 - next >= after) {
        let lo = max(0, next - before)
        let hi = min(buffer.count - 1, next + after)
        out.append((window: Array(buffer[lo...hi]), center: next - lo))
        next += 1
        let stale = next - before
        if stale > 0 {
          buffer.removeFirst(stale)
          next -= stale
        }
      }
      return out
    }
    return publisher
      .map { (element: T) -> [(window: [T], center: Int)] in
        buffer.append(element)
        return ready(finished: false)
      }
      .append(Deferred { Just(ready(finished: true)).setFailureType(to: E.self) })
      .flatMap(maxPublishers: .unlimited) { Publishers.Sequence<[(window: [T], center: Int)], E>(sequence: $0) }
      .eraseToAnyPublisher()
  }
  .eraseToAnyPublisher()
}

public func windowing2<T, E, P : Publisher>(_ p: P) -> AnyPublisher<(T?, T?), E>
  where T == P.Output, E == P.Failure {
  return p.map({ (p: T) -> T? in p }).append(nil, nil)
    .scan((nil, nil), { ($0.1, $1) })
    .eraseToAnyPublisher()
}
public func windowing3<T, E, P : Publisher>(_ p: P) -> AnyPublisher<(T?, T?, T?), E>
  where T == P.Output, E == P.Failure {
  return p.map({ (p: T) -> T? in p }).append(nil, nil, nil)
    .scan((nil, nil, nil), { ($0.1, $0.2, $1) })
    .eraseToAnyPublisher()
}
public func windowing4<T, E, P : Publisher>(_ p: P) -> AnyPublisher<(T?, T?, T?, T?), E>
  where T == P.Output, E == P.Failure {
    return p.map({ (p: T) -> T? in p }).append(nil, nil, nil, nil)
    .scan((nil, nil, nil, nil), { ($0.1, $0.2, $0.3, $1) })
    .eraseToAnyPublisher()
}

public func fullWindows<T, E, P : Publisher>(_ p: P) -> AnyPublisher<(T, T), E>
  where (T?, T?) == P.Output, E == P.Failure {
  return p
  .compactMap { (ps: (T?, T?)) -> (T, T)? in
    if ps.0 != nil && ps.1 != nil {
      return (ps.0!, ps.1!)
    }
    return nil
  }
  .eraseToAnyPublisher()
}
public func fullWindows<T, E, P : Publisher>(_ p: P) -> AnyPublisher<(T, T, T), E>
  where (T?, T?, T?) == P.Output, E == P.Failure {
  return p
  .compactMap { (ps: (T?, T?, T?)) -> (T, T, T)? in
    if ps.0 != nil && ps.2 != nil {
      return (ps.0!, ps.1!, ps.2!)
    }
    return nil
  }
  .eraseToAnyPublisher()
}
public func fullWindows<T, E, P : Publisher>(_ p: P) -> AnyPublisher<(T, T, T, T), E>
  where (T?, T?, T?, T?) == P.Output, E == P.Failure {
  return p
  .compactMap { (ps: (T?, T?, T?, T?)) -> (T, T, T, T)? in
    if ps.0 != nil && ps.3 != nil {
      return (ps.0!, ps.1!, ps.2!, ps.3!)
    }
    return nil
  }
  .eraseToAnyPublisher()
}

public struct WindowingArray<Base : MutableCollection> where Base.Index == Int {
  private var _base : Base
  private let _size : Int
  private var _offset : Int
  private var _innerOffset : Int
  
  public init(_ base : Base) {
    self._base = base
    self._size = base.count
    self._offset = 0
    self._innerOffset = 0
  }
  
  public init<T>(repeating: T, count: Int) where Base == [T] {
    self._base = [T](repeating: repeating, count: count)
    self._size = count
    self._offset = 0
    self._innerOffset = 0
  }
}

extension WindowingArray : RandomAccessCollection, MutableCollection {
  public subscript(position: Base.Index) -> Base.Element {
    get {
      self._base[(_innerOffset + position - _offset) % _size]
    }
    set(newValue) {
      self._base[(_innerOffset + position - _offset) % _size] = newValue
    }
  }
  
  public func index(after i: Int) -> Int {
    _base.index(after: i)
  }
  
  public typealias Index = Base.Index
  
  public var startIndex: Index { _offset }
  public var endIndex: Index { _offset + _size }
  
  public mutating func append(_ item: Base.Element) {
    let i = _innerOffset // what is currently the oldest element, becomes the newest
    _innerOffset = (_innerOffset + 1) % _size
    _offset += 1
    _base[i] = item
  }
}
//
//extension WindowingArray: Sequence {
//  typealias Element = Base.Element
//
//  struct Iterator {
//    internal let _base: Base
//
//    internal var _position: Base.Index
//
//    /// Creates an instance with a base. The position is set to the start index
//    init(_base: Base) {
//      self._base = _base
//      self._position = _base.startIndex
//    }
//  }
//
//  func makeIterator() -> Iterator {
//    return Iterator(_base: _base)
//  }
//}
//
//extension WindowingArray.Iterator : IteratorProtocol {
//    typealias Element = Base.Element
//
//    mutating func next() -> Element? {
//        guard _position < _base.endIndex else { return nil }
//        let element = _base[_position]
//        _base.formIndex(after: &_position)
//
//        return element
//    }
//}
