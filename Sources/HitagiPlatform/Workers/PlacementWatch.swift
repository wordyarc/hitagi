import HitagiCore

struct PlacementWatch: Hashable, Sendable {
  static let settleTime: UInt64 = 500_000_000
  static let responseTime: UInt64 = 1_000_000_000
  static let calmTime: UInt64 = 5_000_000_000
  static let maximumReturns = 3

  private let target: Rect
  private let isHidden: Bool
  private let placedAt: UInt64
  private var accepted: Rect?
  private var lastStray: Rect?
  private var returns = 0

  init(_ target: Rect, isHidden: Bool, at time: UInt64) {
    self.target = target
    self.isHidden = isHidden
    placedAt = time
  }

  func isAway(_ frame: Rect) -> Bool {
    !isInPlace(frame) && accepted?.isClose(to: frame) != true
  }

  func replaced(by next: PlacementWatch) -> PlacementWatch {
    guard next.isHidden == isHidden, next.target.isClose(to: target) else { return next }
    var next = next
    next.lastStray = lastStray
    next.returns = returns
    return next
  }

  mutating func noteObserved(_ frame: Rect, at time: UInt64) {
    if isInPlace(frame) {
      accepted = nil
    } else if time < placedAt + Self.responseTime, isResponse(frame) {
      accepted = frame
    }
  }

  mutating func takeReturn(from frame: Rect, at time: UInt64) -> Bool {
    guard isAway(frame) else { return false }
    if time >= placedAt + Self.calmTime {
      returns = 0
    }
    guard returns < Self.maximumReturns else { return false }
    returns += 1
    lastStray = frame
    return true
  }

  private func isInPlace(_ frame: Rect) -> Bool {
    isHidden ? abs(frame.minX - target.minX) <= 1 : frame.isClose(to: target)
  }

  private func isResponse(_ frame: Rect) -> Bool {
    (!isHidden && frame.origin.isClose(to: target.origin))
      || lastStray?.isClose(to: frame) == true
  }
}
