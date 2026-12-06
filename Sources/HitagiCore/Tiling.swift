enum Tiling: Hashable, Sendable, Codable {
  case tree(TreeLayout)
  case master(MasterLayout)
  case strip(StripLayout)

  init(_ kind: LayoutKind, windows: [WindowID], context: LayoutContext) {
    switch kind {
    case .dwindle: self = .tree(TreeLayout(.dwindle, windows: windows, context: context))
    case .master: self = .master(MasterLayout(windows: windows))
    case .tree: self = .tree(TreeLayout(.tree, windows: windows, context: context))
    case .scroll: self = .strip(StripLayout(windows: windows, context: context))
    }
  }
}

enum LayoutEdit: Hashable, Sendable {
  case move(Direction)
  case resize(ResizeDimension, Adjustment<Double>)
  case balanceSizes
  case orientation([Orientation])
  case joinWith(Direction)
  case split(Split)
  case containerLayout([ContainerLayout])
  case flatten
  case masterSize(Adjustment<Double>)
  case masterCount(Adjustment<Int>)
  case consumeOrExpel(Direction)
  case columnWidth(ColumnWidth)
  case maximizeColumn(Toggle)
  case centerColumn
}

enum EditResult: Hashable, Sendable {
  case done
  case swap(with: WindowID)
  case atEdge(Direction)
  case needsLayout(LayoutKind)
  case needsSetting(String)
  case unsupported
  case needsTiledWindow
}

extension Tiling {
  var kind: LayoutKind {
    switch self {
    case .tree(let tree): tree.style.kind
    case .master: .master
    case .strip: .scroll
    }
  }

  var windows: [WindowID] {
    switch self {
    case .tree(let tree): tree.root.windows
    case .master(let master): master.windows
    case .strip(let strip): strip.windows
    }
  }

  var isEmpty: Bool {
    switch self {
    case .tree(let tree): !tree.root.containsWindows
    case .master(let master): master.tiles.isEmpty
    case .strip(let strip): strip.columns.allSatisfy(\.windows.isEmpty)
    }
  }

  func contains(_ window: WindowID) -> Bool {
    switch self {
    case .tree(let tree): tree.root.contains(window)
    case .master(let master): master.contains(window)
    case .strip(let strip): strip.column(of: window) != nil
    }
  }

  func frames(_ context: LayoutContext) -> [WindowID: Rect] {
    switch self {
    case .tree(let tree): tree.frames(context)
    case .master(let master): master.frames(context)
    case .strip(let strip): strip.frames(context)
    }
  }

  func arrangement(_ context: LayoutContext) -> Arrangement {
    switch self {
    case .tree(let tree): tree.root.arrangement(context)
    case .master(let master): Arrangement(frames: master.frames(context))
    case .strip(let strip): Arrangement(frames: strip.frames(context))
    }
  }

  func selectionLimit(of window: WindowID) -> Int? {
    switch self {
    case .tree(let tree): tree.selectionLimit(of: window)
    case .master, .strip: nil
    }
  }

  func selectedFrame(_ context: LayoutContext, in arrangement: Arrangement) -> SelectionOutline? {
    switch self {
    case .tree(let tree): tree.selectedFrame(context, in: arrangement)
    case .master, .strip: nil
    }
  }

  func neighbor(of window: WindowID, _ direction: Direction, context: LayoutContext) -> WindowID? {
    switch self {
    case .tree(let tree): tree.neighbor(of: window, direction, context: context)
    case .master(let master): master.neighbor(of: window, direction, context: context)
    case .strip(let strip): strip.neighbor(of: window, direction, context: context)
    }
  }

  func dropAxis(beside target: WindowID, frame: Rect, context: LayoutContext) -> Orientation? {
    switch self {
    case .tree(let tree): tree.dropAxis(beside: target, frame: frame)
    case .master(let master): master.dropAxis(beside: target, context: context)
    case .strip(let strip): strip.dropAxis(beside: target)
    }
  }

  func pruned(keeping windows: Set<WindowID>) -> Tiling {
    switch self {
    case .tree(let tree): .tree(tree.pruned(keeping: windows))
    case .master(let master): .master(master.pruned(keeping: windows))
    case .strip(let strip): .strip(strip.pruned(keeping: windows))
    }
  }

  mutating func insert(
    _ window: WindowID, beside neighbor: WindowID?, before: Bool?, context: LayoutContext
  ) {
    update(
      tree: { $0.insert(window, beside: neighbor, before: before, context: context) },
      master: { $0.insert(window, beside: neighbor, before: before, context: context) },
      strip: { $0.insert(window, beside: neighbor, before: before, context: context) })
  }

  mutating func remove(_ window: WindowID, context: LayoutContext) {
    update(
      tree: { $0.remove(window, context: context) },
      master: { $0.remove(window, context: context) },
      strip: { $0.remove(window, context: context) })
  }

  mutating func swap(_ first: WindowID, _ second: WindowID) {
    update(
      tree: { $0.swap(first, second) },
      master: { $0.swap(first, second) },
      strip: { $0.swap(first, second) })
  }

  mutating func promote(_ window: WindowID, context: LayoutContext) {
    let first = windows.first(where: context.tiled.contains)
    update(
      tree: { if let first { $0.swap(window, first) } },
      master: { $0.promote(window, context: context) },
      strip: { if let first { $0.swap(window, first) } })
  }

  mutating func replace(_ window: WindowID, with replacement: WindowID) {
    update(
      tree: { $0.replace(window, with: replacement) },
      master: { $0.replace(window, with: replacement) },
      strip: { $0.replace(window, with: replacement) })
  }

  mutating func apply(_ edit: LayoutEdit, to window: WindowID?, context: LayoutContext)
    -> EditResult
  {
    update(
      tree: { $0.apply(edit, to: window, context: context) },
      master: { $0.apply(edit, to: window, context: context) },
      strip: { $0.apply(edit, to: window, context: context) })
  }

  mutating func resize(
    _ window: WindowID, from origin: Rect, to frame: Rect, laidOutAt laidOut: Rect,
    context: LayoutContext
  ) {
    update(
      tree: { $0.resize(window, from: origin, to: frame, laidOutAt: laidOut, context: context) },
      master: { $0.resize(window, from: origin, to: frame, laidOutAt: laidOut, context: context) },
      strip: { $0.resize(window, from: origin, to: frame, laidOutAt: laidOut, context: context) })
  }

  mutating func arrange(_ context: LayoutContext) {
    guard case .strip(var strip) = self else { return }
    strip.arrange(context)
    self = .strip(strip)
  }

  mutating func follow(_ previous: LayoutSettings, context: LayoutContext) {
    update(
      tree: { $0.follow(context) },
      master: { $0.follow(previous, context: context) },
      strip: { _ in })
  }

  private mutating func update<Result>(
    tree: (inout TreeLayout) -> Result, master: (inout MasterLayout) -> Result,
    strip: (inout StripLayout) -> Result
  ) -> Result {
    switch self {
    case .tree(var layout):
      let result = tree(&layout)
      self = .tree(layout)
      return result
    case .master(var layout):
      let result = master(&layout)
      self = .master(layout)
      return result
    case .strip(var layout):
      let result = strip(&layout)
      self = .strip(layout)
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
    var tiled: Set<WindowID> = []
    var knownFrames: [WindowID: Rect] = [:]
    for window in windows.values where window.workspace == workspace {
      knownFrames[window.id] = window.frame
      if isLaidOut(window) {
        tiled.insert(window.id)
      }
    }
    var recency: [WindowID: Int] = [:]
    for (rank, id) in (workspaces[workspace]?.recentWindows ?? []).enumerated()
    where recency[id] == nil {
      recency[id] = rank
    }
    return LayoutContext(
      area: monitor.map(tilingArea(of:)),
      monitorAxis: monitor?.visibleFrame.longAxis,
      innerGap: config.innerGap,
      tiled: tiled,
      recency: recency,
      knownFrames: knownFrames,
      settings: config.layout,
      selection: workspaces[workspace]?.selection
    )
  }

  func arrangement(of workspace: String) -> Arrangement {
    workspaces[workspace]?.tiling.arrangement(layoutContext(for: workspace)) ?? Arrangement()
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
    workspaces[workspace]?.tiling = Tiling(kind, windows: space.tiling.windows, context: context)
    workspaces[workspace]?.selectionDepth = 0
  }

  mutating func arrangeLayouts() {
    let strips = workspaces.compactMap { name, space in space.layout == .scroll ? name : nil }
    for name in strips.sorted() {
      let context = layoutContext(for: name)
      workspaces[name]?.tiling.arrange(context)
    }
  }
}
