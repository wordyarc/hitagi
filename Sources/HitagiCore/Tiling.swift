protocol TilingEngine: Hashable, Sendable, Codable {
  var windows: [WindowID] { get }
  var tiling: Tiling { get }
  func contains(_ window: WindowID) -> Bool
  func arrangement(_ context: LayoutContext) -> Arrangement
  func neighbor(of window: WindowID, _ direction: Direction, context: LayoutContext) -> WindowID?
  func dropAxis(beside target: WindowID, frame: Rect, context: LayoutContext) -> Orientation?
  func pruned(keeping windows: Set<WindowID>) -> Self
  mutating func insert(
    _ window: WindowID, beside neighbor: WindowID?, side: InsertionSide?, context: LayoutContext)
  mutating func remove(_ window: WindowID, context: LayoutContext)
  mutating func swap(_ first: WindowID, _ second: WindowID)
  mutating func promote(_ window: WindowID, context: LayoutContext)
  mutating func replace(_ window: WindowID, with replacement: WindowID)
  mutating func apply(_ edit: LayoutEdit, to window: WindowID?, context: LayoutContext)
    throws(LayoutError) -> EditOutcome
  mutating func resize(
    _ window: WindowID, from origin: Rect, to frame: Rect, laidOutAt laidOut: Rect,
    context: LayoutContext)
  mutating func arrange(_ context: LayoutContext)
  mutating func follow(_ previous: LayoutSettings, context: LayoutContext)
}

extension TilingEngine {
  var isEmpty: Bool { windows.isEmpty }

  func contains(_ window: WindowID) -> Bool {
    windows.contains(window)
  }

  func frames(_ context: LayoutContext) -> [WindowID: Rect] {
    arrangement(context).frames
  }

  mutating func promote(_ window: WindowID, context: LayoutContext) {
    if let first = windows.first(where: context.tiled.contains) {
      swap(window, first)
    }
  }

  mutating func arrange(_ context: LayoutContext) {}

  mutating func follow(_ previous: LayoutSettings, context: LayoutContext) {}
}

enum Tiling: Hashable, Sendable, Codable {
  case dwindle(DwindleLayout)
  case master(MasterLayout)
  case tree(TreeLayout)
  case scroll(ScrollLayout)

  init(_ kind: LayoutKind, windows: [WindowID], context: LayoutContext) {
    switch kind {
    case .dwindle: self = .dwindle(DwindleLayout(windows: windows, context: context))
    case .master: self = .master(MasterLayout(windows: windows))
    case .tree: self = .tree(TreeLayout(windows: windows, context: context))
    case .scroll: self = .scroll(ScrollLayout(windows: windows, context: context))
    }
  }

  var kind: LayoutKind {
    switch self {
    case .dwindle: .dwindle
    case .master: .master
    case .tree: .tree
    case .scroll: .scroll
    }
  }

  var engine: any TilingEngine {
    get {
      switch self {
      case .dwindle(let layout): layout
      case .master(let layout): layout
      case .tree(let layout): layout
      case .scroll(let layout): layout
      }
    }
    set {
      self = newValue.tiling
    }
  }
}

protocol LayoutCommand {
  var name: String { get }
  var isWorkspaceWide: Bool { get }
  func apply(to tiling: inout Tiling, window: WindowID?, context: LayoutContext)
    throws(LayoutError) -> EditOutcome
}

extension LayoutEdit: LayoutCommand {
  var isWorkspaceWide: Bool { self == .balanceSizes }

  func apply(to tiling: inout Tiling, window: WindowID?, context: LayoutContext)
    throws(LayoutError) -> EditOutcome
  {
    try tiling.engine.apply(self, to: window, context: context)
  }
}

extension TreeCommand: LayoutCommand {
  var isWorkspaceWide: Bool { self == .flatten }

  func apply(to tiling: inout Tiling, window: WindowID?, context: LayoutContext)
    throws(LayoutError) -> EditOutcome
  {
    guard case .tree(var layout) = tiling else { throw .needsLayout(.tree) }
    let outcome = try layout.apply(self, to: window, context: context)
    tiling = .tree(layout)
    return outcome
  }
}

extension MasterCommand: LayoutCommand {
  var isWorkspaceWide: Bool { true }

  func apply(to tiling: inout Tiling, window: WindowID?, context: LayoutContext)
    throws(LayoutError) -> EditOutcome
  {
    guard case .master(var layout) = tiling else { throw .needsLayout(.master) }
    layout.apply(self, context: context)
    tiling = .master(layout)
    return .done
  }
}

extension ScrollCommand: LayoutCommand {
  var isWorkspaceWide: Bool { false }

  func apply(to tiling: inout Tiling, window: WindowID?, context: LayoutContext)
    throws(LayoutError) -> EditOutcome
  {
    guard case .scroll(var layout) = tiling else { throw .needsLayout(.scroll) }
    let outcome = try layout.apply(self, to: window, context: context)
    tiling = .scroll(layout)
    return outcome
  }
}

enum InsertionSide: Hashable, Sendable {
  case before
  case after
}

enum EditOutcome: Hashable, Sendable {
  case done
  case swap(with: WindowID)
  case atEdge(Direction)
  case select(depth: Int)
}

enum LayoutError: Error, Hashable, Sendable {
  case needsLayout(LayoutKind)
  case needsSetting(String)
  case unsupported
  case needsTiledWindow
}

extension CoreState {
  func configuredLayout(of workspace: WorkspaceName) -> LayoutKind {
    config.settings(of: workspace)?.layout ?? config.layout.defaultKind
  }

  func layoutContext(for workspace: WorkspaceName) -> LayoutContext {
    layoutContext(for: workspace, on: monitor(of: workspace))
  }

  func layoutContext(for workspace: WorkspaceName, on monitor: Monitor?) -> LayoutContext {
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

  func arrangement(of workspace: WorkspaceName) -> Arrangement {
    workspaces[workspace]?.engine.arrangement(layoutContext(for: workspace)) ?? Arrangement()
  }

  mutating func insertTile(
    _ id: WindowID, into workspace: WorkspaceName, beside neighbor: WindowID?, side: InsertionSide?
  ) {
    let context = layoutContext(for: workspace)
    workspaces[workspace]?.engine.insert(id, beside: neighbor, side: side, context: context)
  }

  mutating func switchLayout(of workspace: WorkspaceName, to kind: LayoutKind) {
    guard let space = workspaces[workspace], space.layoutKind != kind else { return }
    let context = layoutContext(for: workspace)
    workspaces[workspace]?.tiling = Tiling(kind, windows: space.engine.windows, context: context)
    workspaces[workspace]?.selectionDepth = 0
  }

  mutating func arrangeLayouts() {
    let scrolling = workspaces.compactMap { name, space in
      space.layoutKind == .scroll ? name : nil
    }
    for name in scrolling.sorted() {
      let context = layoutContext(for: name)
      workspaces[name]?.engine.arrange(context)
    }
  }
}
