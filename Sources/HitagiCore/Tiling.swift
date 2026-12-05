enum Tiling: Hashable, Sendable, Codable {
  case tree(TreeLayout)

  init(_ kind: LayoutKind, windows: [WindowID], context: LayoutContext) {
    switch kind {
    case .dwindle: self = .tree(TreeLayout(.dwindle, windows: windows, context: context))
    case .master: self = .tree(TreeLayout(.master, windows: windows, context: context))
    case .tree: self = .tree(TreeLayout(.tree, windows: windows, context: context))
    }
  }
}

enum LayoutEdit: Hashable, Sendable {
  case move(Direction)
  case resize(ResizeDimension, Adjustment<Double>)
  case balanceSizes
  case orientation([Orientation])
  case joinWith(Direction)
  case flatten
  case masterSize(Adjustment<Double>)
  case masterCount(Adjustment<Int>)
}

enum EditResult: Hashable, Sendable {
  case done
  case swap(with: WindowID)
  case atEdge(Direction)
  case unsupported(needs: LayoutKind)
  case needsTiledWindow
}

extension Tiling {
  var kind: LayoutKind {
    switch self {
    case .tree(let tree): tree.style.kind
    }
  }

  var windows: [WindowID] {
    switch self {
    case .tree(let tree): tree.root.windows
    }
  }

  var order: [WindowID] {
    switch self {
    case .tree(let tree): tree.order
    }
  }

  func contains(_ window: WindowID) -> Bool {
    switch self {
    case .tree(let tree): tree.root.contains(window)
    }
  }

  func frames(_ context: LayoutContext) -> [WindowID: Rect] {
    switch self {
    case .tree(let tree): tree.frames(context)
    }
  }

  func neighbor(of window: WindowID, _ direction: Direction, context: LayoutContext) -> WindowID? {
    switch self {
    case .tree(let tree): tree.neighbor(of: window, direction, context: context)
    }
  }

  func dropAxis(beside target: WindowID, frame: Rect) -> Orientation? {
    switch self {
    case .tree(let tree): tree.dropAxis(beside: target, frame: frame)
    }
  }

  func pruned(keeping windows: Set<WindowID>) -> Tiling {
    switch self {
    case .tree(let tree): .tree(tree.pruned(keeping: windows))
    }
  }

  mutating func insert(
    _ window: WindowID, beside neighbor: WindowID?, before: Bool?, context: LayoutContext
  ) {
    update { $0.insert(window, beside: neighbor, before: before, context: context) }
  }

  mutating func remove(_ window: WindowID, context: LayoutContext) {
    update { $0.remove(window, context: context) }
  }

  mutating func swap(_ first: WindowID, _ second: WindowID) {
    update { $0.swap(first, second) }
  }

  mutating func replace(_ window: WindowID, with replacement: WindowID) {
    update { $0.replace(window, with: replacement) }
  }

  mutating func apply(_ edit: LayoutEdit, to window: WindowID?, context: LayoutContext)
    -> EditResult
  {
    update { $0.apply(edit, to: window, context: context) }
  }

  mutating func resize(
    _ window: WindowID, from origin: Rect, to frame: Rect, laidOutAt laidOut: Rect,
    context: LayoutContext
  ) {
    update { $0.resize(window, from: origin, to: frame, laidOutAt: laidOut, context: context) }
  }

  mutating func arrange(_ context: LayoutContext) {
    update { $0.arrange(context) }
  }

  mutating func follow(_ previous: LayoutSettings, context: LayoutContext) {
    update { $0.follow(previous, context: context) }
  }

  private mutating func update<Result>(_ tree: (inout TreeLayout) -> Result) -> Result {
    switch self {
    case .tree(var layout):
      let result = tree(&layout)
      self = .tree(layout)
      return result
    }
  }
}

extension CoreState {
  func configuredLayout(of workspace: String) -> LayoutKind {
    config.settings(of: workspace)?.layout ?? config.layout.defaultKind
  }

  func layoutContext(for workspace: String) -> LayoutContext {
    layoutContext(for: workspace, on: monitor(of: workspace))
  }

  func layoutContext(for workspace: String, on monitor: Monitor?) -> LayoutContext {
    let members = windows.values.filter { $0.workspace == workspace }
    return LayoutContext(
      area: monitor.map(tilingArea(of:)),
      monitorAxis: monitor?.visibleFrame.longAxis,
      innerGap: config.innerGap,
      tiled: Set(members.map(\.id).filter(isLaidOut)),
      recency: Dictionary(
        (workspaces[workspace]?.recentWindows ?? []).enumerated().map { ($1, $0) },
        uniquingKeysWith: min),
      knownFrames: Dictionary(uniqueKeysWithValues: members.map { ($0.id, $0.frame) }),
      settings: config.layout
    )
  }

  func tileFrames(of workspace: String) -> [WindowID: Rect] {
    workspaces[workspace]?.tiling.frames(layoutContext(for: workspace)) ?? [:]
  }

  mutating func insertTile(
    _ id: WindowID, into workspace: String, beside neighbor: WindowID?, before: Bool?
  ) {
    let context = layoutContext(for: workspace)
    workspaces[workspace]?.tiling.insert(id, beside: neighbor, before: before, context: context)
  }

  mutating func switchLayout(of workspace: String, to kind: LayoutKind) {
    guard let space = workspaces[workspace], space.layout != kind else { return }
    let context = layoutContext(for: workspace)
    workspaces[workspace]?.tiling = Tiling(kind, windows: space.tiling.order, context: context)
  }

  mutating func arrangeLayouts() {
    for name in workspaces.keys.sorted() {
      let context = layoutContext(for: name)
      workspaces[name]?.tiling.arrange(context)
    }
  }
}
