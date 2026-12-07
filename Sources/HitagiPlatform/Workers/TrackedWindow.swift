import HitagiCore

struct TrackedWindow<Element> {
  let element: Element
  var frame: Rect
  var revision = Revision.initial
  var isMinimized: Bool
  var isFullscreen: Bool
  var hiddenAt: Point?

  func isHidden(at origin: Point) -> Bool {
    frame.origin.isClose(to: origin)
      || (hiddenAt?.isClose(to: origin) == true && abs(frame.minX - origin.x) <= 1)
  }

  func isClampedWhileHidden(_ observed: Rect) -> Bool {
    guard let hiddenAt else { return false }
    return abs(observed.minX - hiddenAt.x) <= 1 && observed.size.isClose(to: frame.size)
  }
}
