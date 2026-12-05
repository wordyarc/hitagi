import CoreGraphics
import HitagiCore

extension Point {
  init(_ point: CGPoint) {
    self.init(x: Double(point.x), y: Double(point.y))
  }

  func isClose(to other: Point, tolerance: Double = 1) -> Bool {
    abs(x - other.x) <= tolerance && abs(y - other.y) <= tolerance
  }
}

extension Size {
  init(_ size: CGSize) {
    self.init(width: Double(size.width), height: Double(size.height))
  }

  func isClose(to other: Size, tolerance: Double = 1) -> Bool {
    abs(width - other.width) <= tolerance && abs(height - other.height) <= tolerance
  }
}

extension Rect {
  init(_ rect: CGRect) {
    self.init(origin: Point(rect.origin), size: Size(rect.size))
  }

  func isClose(to other: Rect, tolerance: Double = 1) -> Bool {
    origin.isClose(to: other.origin, tolerance: tolerance)
      && size.isClose(to: other.size, tolerance: tolerance)
  }
}

extension CGPoint {
  init(_ point: Point) {
    self.init(x: point.x, y: point.y)
  }
}

extension CGSize {
  init(_ size: Size) {
    self.init(width: size.width, height: size.height)
  }
}

extension CGRect {
  init(_ rect: Rect) {
    self.init(origin: CGPoint(rect.origin), size: CGSize(rect.size))
  }
}

enum CocoaCoordinates {
  static func rect(_ rect: CGRect, primaryHeight: Double) -> Rect {
    Rect(
      x: Double(rect.minX),
      y: primaryHeight - Double(rect.maxY),
      width: Double(rect.width),
      height: Double(rect.height)
    )
  }

  static func point(_ point: CGPoint, primaryHeight: Double) -> Point {
    Point(x: Double(point.x), y: primaryHeight - Double(point.y))
  }

  static func cocoaRect(_ rect: Rect, primaryHeight: Double) -> CGRect {
    CGRect(x: rect.x, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
  }
}

enum Displays {
  static func display(containing point: Point) -> CGDirectDisplayID? {
    var display: CGDirectDisplayID = 0
    var count: UInt32 = 0
    guard CGGetDisplaysWithPoint(CGPoint(point), 1, &display, &count) == .success, count > 0
    else { return nil }
    return display
  }

  static func isOffscreen(_ rect: Rect) -> Bool {
    var count: UInt32 = 0
    return CGGetDisplaysWithRect(CGRect(rect), 0, nil, &count) == .success && count == 0
  }
}
