struct DwindleLayout: LayoutEngine {
  var root: Container

  init(windows order: [WindowID], context: LayoutContext) {
    root = Container(
      orientation: context.monitorAxis ?? .horizontal,
      children: order.prefix(1).map { Child(.window($0)) })
    for (previous, id) in zip(order, order.dropFirst()) {
      divide(previous, with: id, along: splitAxis(of: previous, context: context), before: false)
    }
    normalize()
  }
}

extension DwindleLayout {
  var workspaceLayout: WorkspaceLayout { .dwindle(self) }

  var windows: [WindowID] { root.windows }

  var isEmpty: Bool { !root.containsWindows }

  func contains(_ window: WindowID) -> Bool {
    root.contains(window)
  }

  func arrangement(_ context: LayoutContext) -> Arrangement {
    root.arrangement(context)
  }

  func neighbor(of id: WindowID, _ direction: Direction, context: LayoutContext) -> WindowID? {
    root.path(to: id).flatMap { root.neighbor(at: $0, direction, context: context) }
  }

  func dropAxis(beside target: WindowID, frame: Rect, context: LayoutContext) -> Orientation? {
    contains(target) ? frame.longAxis : nil
  }

  func pruned(keeping windows: Set<WindowID>) -> DwindleLayout {
    var layout = self
    layout.root = root.pruned(keeping: windows)
    return layout
  }

  mutating func insert(
    _ id: WindowID, beside neighbor: WindowID?, side: InsertionSide?, context: LayoutContext
  ) {
    if let anchor = neighbor ?? context.mostRecent(of: root.windows) ?? root.windows.last {
      divide(
        anchor, with: id, along: splitAxis(of: anchor, context: context),
        before: side.map { $0 == .before } ?? context.settings.dwindle.placesNewWindowFirst)
    } else {
      root = Container(
        orientation: context.monitorAxis ?? .horizontal, children: [Child(.window(id))])
    }
    normalize()
  }

  mutating func remove(_ id: WindowID, context: LayoutContext) {
    root.remove(id)
    normalize()
  }

  mutating func swap(_ first: WindowID, _ second: WindowID) {
    root.swap(first, second)
  }

  mutating func replace(_ window: WindowID, with replacement: WindowID) {
    root.replace(window, with: replacement)
  }

  mutating func apply(_ edit: LayoutEdit, to window: WindowID?, context: LayoutContext)
    throws(LayoutError) -> EditOutcome
  {
    let path = window.flatMap(root.path(to:))
    switch edit {
    case .move(let direction):
      guard let window, path != nil else { throw .needsTiledWindow }
      return move(window, direction, context: context)
    case .resize(let dimension, let amount):
      guard let path else { throw .needsTiledWindow }
      root.resize(at: path, dimension, amount, context: context)
    case .balanceSizes:
      root.balance()
    case .orientation(let orientations):
      guard let path else { throw .needsTiledWindow }
      root.turn(at: path.dropLast(), to: orientations)
      normalize()
    }
    return .done
  }

  mutating func resize(
    _ id: WindowID, from origin: Rect, to frame: Rect, laidOutAt laidOut: Rect,
    context: LayoutContext
  ) {
    root.resize(id, from: origin, to: frame, laidOutAt: laidOut, context: context)
  }

  mutating func follow(_ previous: LayoutSettings, context: LayoutContext) {
    normalize()
  }

  private mutating func normalize() {
    root.normalize(alternatingOrientation: false)
  }

  private func splitAxis(of anchor: WindowID, context: LayoutContext) -> Orientation {
    (frames(context)[anchor] ?? context.knownFrames[anchor])?.longAxis ?? .horizontal
  }

  private mutating func divide(
    _ anchor: WindowID, with id: WindowID, along axis: Orientation, before: Bool
  ) {
    guard let path = root.path(to: anchor) else { return }
    let index = path[path.count - 1]
    root.modifyContainer(at: path.dropLast()) { parent in
      if parent.children.count == 1 {
        parent.orientation = axis
        parent.children.insert(
          Child(.window(id), weight: parent.children[index].weight),
          at: before ? index : index + 1)
      } else {
        let pair = [Child(.window(anchor)), Child(.window(id))]
        parent.children[index].node = .container(
          Container(orientation: axis, children: before ? pair.reversed() : pair))
      }
    }
  }

  private mutating func move(_ id: WindowID, _ direction: Direction, context: LayoutContext)
    -> EditOutcome
  {
    guard let target = neighbor(of: id, direction, context: context) else {
      return .atEdge(direction)
    }
    guard let origin = frames(context)[id] ?? context.knownFrames[id] else { return .done }
    root.remove(id)
    normalize()
    let frame = frames(context)[target] ?? context.knownFrames[target] ?? origin
    let axis = frame.longAxis
    let before =
      axis == direction.orientation
      ? !direction.isForward : origin.middle(along: axis) < frame.middle(along: axis)
    divide(target, with: id, along: axis, before: before)
    normalize()
    return .done
  }
}
