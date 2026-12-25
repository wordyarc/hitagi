public struct Point: Hashable, Sendable, Codable {
  public var x: Double
  public var y: Double

  public init(x: Double, y: Double) {
    self.x = x
    self.y = y
  }
}

public struct Size: Hashable, Sendable, Codable {
  public var width: Double
  public var height: Double

  public init(width: Double, height: Double) {
    self.width = width
    self.height = height
  }
}

public struct Insets: Hashable, Sendable, Codable {
  public var top: Double
  public var left: Double
  public var bottom: Double
  public var right: Double

  public init(top: Double, left: Double, bottom: Double, right: Double) {
    self.top = top
    self.left = left
    self.bottom = bottom
    self.right = right
  }

  public init(all value: Double) {
    self.init(top: value, left: value, bottom: value, right: value)
  }

  public static let zero = Insets(all: 0)
}

public struct Rect: Hashable, Sendable, Codable {
  public var x: Double
  public var y: Double
  public var width: Double
  public var height: Double

  public init(x: Double, y: Double, width: Double, height: Double) {
    self.x = x
    self.y = y
    self.width = width
    self.height = height
  }

  public init(origin: Point, size: Size) {
    self.init(x: origin.x, y: origin.y, width: size.width, height: size.height)
  }

  public var origin: Point { Point(x: x, y: y) }
  public var size: Size { Size(width: width, height: height) }
  public var minX: Double { x }
  public var minY: Double { y }
  public var maxX: Double { x + width }
  public var maxY: Double { y + height }
  public var center: Point { Point(x: x + width / 2, y: y + height / 2) }

  public func contains(_ point: Point) -> Bool {
    point.x >= minX && point.x < maxX && point.y >= minY && point.y < maxY
  }

  public func intersects(_ other: Rect) -> Bool {
    minX < other.maxX && other.minX < maxX && minY < other.maxY && other.minY < maxY
  }

  public func inset(by insets: Insets) -> Rect {
    Rect(
      x: x + insets.left,
      y: y + insets.top,
      width: max(0, width - insets.left - insets.right),
      height: max(0, height - insets.top - insets.bottom)
    )
  }

  func rounded() -> Rect {
    let left = minX.rounded()
    let top = minY.rounded()
    return Rect(x: left, y: top, width: maxX.rounded() - left, height: maxY.rounded() - top)
  }

  func centered(on center: Point, within bounds: Rect) -> Rect {
    let width = min(width, bounds.width)
    let height = min(height, bounds.height)
    return Rect(
      x: min(max(center.x - width / 2, bounds.minX), bounds.maxX - width),
      y: min(max(center.y - height / 2, bounds.minY), bounds.maxY - height),
      width: width,
      height: height
    ).rounded()
  }

  func start(along orientation: Orientation) -> Double {
    orientation == .horizontal ? minX : minY
  }

  func middle(along orientation: Orientation) -> Double {
    start(along: orientation) + length(along: orientation) / 2
  }

  var longAxis: Orientation {
    width >= height ? .horizontal : .vertical
  }

  func length(along orientation: Orientation) -> Double {
    orientation == .horizontal ? width : height
  }

  func end(along orientation: Orientation) -> Double {
    start(along: orientation) + length(along: orientation)
  }

  func withSpan(start: Double, length: Double, along orientation: Orientation) -> Rect {
    switch orientation {
    case .horizontal: Rect(x: start, y: y, width: length, height: height)
    case .vertical: Rect(x: x, y: start, width: width, height: length)
    }
  }

  func mapped(from source: Rect, to target: Rect) -> Rect {
    let width = min(width, target.width)
    let height = min(height, target.height)
    func position(
      _ value: Double, _ sourceStart: Double, _ sourceSlack: Double, _ targetStart: Double,
      _ targetSlack: Double
    ) -> Double {
      let fraction = sourceSlack > 0 ? min(max((value - sourceStart) / sourceSlack, 0), 1) : 0
      return (targetStart + fraction * max(targetSlack, 0)).rounded()
    }
    return Rect(
      x: position(x, source.minX, source.width - self.width, target.minX, target.width - width),
      y: position(y, source.minY, source.height - self.height, target.minY, target.height - height),
      width: width,
      height: height
    )
  }
}

public enum Orientation: Hashable, Sendable, Codable {
  case horizontal
  case vertical

  public var opposite: Orientation {
    self == .horizontal ? .vertical : .horizontal
  }
}

public enum Direction: Hashable, Sendable, Codable, CaseIterable {
  case left
  case right
  case up
  case down

  public var orientation: Orientation {
    switch self {
    case .left, .right: .horizontal
    case .up, .down: .vertical
    }
  }

  public var isForward: Bool { self == .right || self == .down }
}

extension Point {
  func coordinate(along orientation: Orientation) -> Double {
    orientation == .horizontal ? x : y
  }
}

extension Rect {
  func hiddenOrigin(on monitor: Monitor, among monitors: [Monitor]) -> Point {
    let others = monitors.filter { $0.id != monitor.id }
    return clearCorner(of: monitor, among: monitors)
      ?? others.lazy.compactMap { clearCorner(of: $0, among: monitors) }.first
      ?? bottomCorners(of: monitor)[0]
  }

  private func clearCorner(of monitor: Monitor, among monitors: [Monitor]) -> Point? {
    bottomCorners(of: monitor).first { origin in
      let rect = Rect(origin: origin, size: size)
      return !monitors.contains { $0.id != monitor.id && rect.intersects($0.frame) }
    }
  }

  private func bottomCorners(of monitor: Monitor) -> [Point] {
    [monitor.frame.maxX - 1, monitor.frame.minX - width + 1].map {
      Point(x: $0, y: monitor.frame.maxY - 1)
    }
  }

  func squaredDistance(to point: Point) -> Double {
    let dx = max(minX - point.x, 0, point.x - maxX)
    let dy = max(minY - point.y, 0, point.y - maxY)
    return dx * dx + dy * dy
  }

  func entry(movingTowards direction: Direction, from point: Point) -> Point {
    let x = min(max(point.x, minX), maxX)
    let y = min(max(point.y, minY), maxY)
    return switch direction {
    case .left: Point(x: maxX, y: y)
    case .right: Point(x: minX, y: y)
    case .up: Point(x: x, y: maxY)
    case .down: Point(x: x, y: minY)
    }
  }

  func isBeside(_ area: Rect) -> Bool {
    (minX < area.minX && maxX <= area.minX) || (maxX > area.maxX && minX >= area.maxX)
  }

  func placed(in area: Rect, on monitor: Monitor, among monitors: [Monitor]) -> Rect {
    var placed = self
    if isBeside(area) {
      placed.x = maxX <= area.minX ? monitor.frame.minX - width + 1 : monitor.frame.maxX - 1
    }
    if monitors.contains(where: { $0.id != monitor.id && $0.frame.intersects(placed) }) {
      placed.x = min(max(placed.x, area.minX), area.maxX - width)
    }
    return placed
  }
}
