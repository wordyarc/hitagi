import CoreGraphics
import HitagiCore

enum FrameWrite: Hashable, Sendable {
  case position(Point)
  case size(Size)
  case alignRight(edge: Double, top: Double)
  case resizeAfterDisplayChange(Size)

  static func plan(
    from known: Rect, to target: Rect, display: (Point) -> CGDirectDisplayID?,
    bounds: (CGDirectDisplayID) -> Rect
  ) -> [FrameWrite] {
    let moves = !known.origin.isClose(to: target.origin)
    let resizes = !known.size.isClose(to: target.size)
    guard let leading = display(Point(x: target.minX, y: target.center.y)) else {
      if resizes {
        return [.size(target.size), .alignRight(edge: target.maxX, top: target.minY)]
      }
      let origin = Point(x: target.maxX - known.width, y: target.minY)
      return known.origin.isClose(to: origin) ? [] : [.position(origin)]
    }
    switch (moves, resizes) {
    case (false, false):
      return []
    case (true, false):
      return [.position(target.origin)]
    case (false, true):
      return [.size(target.size)]
    case (true, true):
      let source = display(known.center)
      let sameDisplay: Bool
      if source == leading, target.width <= known.width, target.height <= known.height {
        let screen = bounds(leading)
        sameDisplay = screen.contains(target.center)
        if sameDisplay, wouldClamp(known.size, at: target, within: screen) {
          return [.size(target.size), .position(target.origin)]
        }
      } else {
        sameDisplay = source == display(target.center)
      }
      if sameDisplay {
        return [.position(target.origin), .size(target.size)]
      }
      let writes = [FrameWrite.size(target.size), .position(target.origin), .size(target.size)]
      return source == nil ? writes : writes + [.resizeAfterDisplayChange(target.size)]
    }
  }

  private static func wouldClamp(_ size: Size, at target: Rect, within screen: Rect) -> Bool {
    guard target.minX >= screen.minX, target.minY >= screen.minY,
      target.maxX <= screen.maxX, target.maxY <= screen.maxY
    else { return false }
    return target.x + size.width > screen.maxX || target.y + size.height > screen.maxY
  }

  static func apply(_ plan: [FrameWrite], write: (FrameWrite) throws(AXFailure) -> Void)
    throws(AXFailure)
  {
    for (index, step) in plan.enumerated() {
      do {
        try write(step)
      } catch {
        if index == 0, plan.count == 2, case .size = step, case .position = plan[1],
          !error.isTimeout, !error.isGone
        {
          try write(plan[1])
        }
        throw error
      }
    }
  }
}
