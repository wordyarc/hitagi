import CoreGraphics
import HitagiCore

enum FrameWrite: Hashable, Sendable {
  case position(Point)
  case size(Size)
  case alignRight(edge: Double, top: Double)
  case resizeAfterDisplayChange(Size)

  static func plan(
    from known: Rect, to target: Rect, display: (Point) -> CGDirectDisplayID?
  ) -> [FrameWrite] {
    let moves = !known.origin.isClose(to: target.origin)
    let resizes = !known.size.isClose(to: target.size)
    guard display(Point(x: target.minX, y: target.center.y)) != nil else {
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
      if source == display(target.center) {
        return [.position(target.origin), .size(target.size)]
      }
      let writes = [FrameWrite.size(target.size), .position(target.origin), .size(target.size)]
      return source == nil ? writes : writes + [.resizeAfterDisplayChange(target.size)]
    }
  }
}
