extension CoreState {
  mutating func run(_ commands: [Command], window: WindowID?, effects: inout [Effect])
    throws(CommandError)
  {
    for command in commands {
      try run(command, window: window, effects: &effects)
    }
  }

  mutating func run(_ command: Command, window: WindowID?, effects: inout [Effect])
    throws(CommandError)
  {
    if command.needsWindowManagement, !readiness.canManageWindows {
      throw unmanagedReason
    }
    switch command {
    case .mode(let name):
      guard config.modes.contains(where: { $0.name == name }) else { throw .unknownMode(name) }
      if mode != name {
        mode = name
        effects.append(.registerHotkeys(activeBindings.map(\.hotkey)))
      }
    case .exec(let script):
      effects.append(.spawn(script))
    case .reloadConfig:
      effects.append(.reloadConfig)
    case .enable(let toggle):
      setEnabled(toggle.resolve(readiness.isEnabled), effects: &effects)
    case .workspace(let target):
      if let name = try resolve(target) { focusWorkspace(name) }
    case .focusMonitor(let target):
      guard let monitor = resolve(target) else { throw .noMonitor }
      if let name = visibleWorkspaces[monitor.id] { focusWorkspace(name) }
    case .moveWorkspaceToMonitor(let target):
      try moveFocusedWorkspace(to: target)
    case .focusWindow(let target):
      guard windows[target] != nil else { throw .noWindow(target) }
      focus(target)
    case .focusKind(let kinds):
      try focusRecentWindow(cyclingThrough: kinds, from: window ?? focusedWindow)
    case .focus(let direction) where (window ?? focusedWindow) == nil:
      if let name = adjacentWorkspace(of: focusedWorkspace, direction) { focusWorkspace(name) }
    case .focus(let direction):
      focus(from: try target(window).id, direction)
    case .focusInOrder(let order):
      let id = try target(window).id
      if let other = windowInOrder(from: id, order, includingFloating: true) { focus(other) }
    case .moveInOrder(let order):
      let id = try tiledTarget(window, for: command)
      if let other = windowInOrder(from: id, order, includingFloating: false) {
        exchange(id, other)
      }
    case .swap(let direction):
      let id = try target(window).id
      if let other = neighbor(of: id, direction) ?? neighborAcrossMonitors(of: id, direction) {
        exchange(id, other)
      }
    case .promote:
      promote(try tiledTarget(window, for: command))
    case .edit(.balanceSizes):
      try apply(.balanceSizes, in: targetWorkspace(of: window), window: nil)
    case .edit(let edit):
      let current = try target(window)
      try apply(edit, in: current.workspace, window: current.tile)
    case .tree(.flatten):
      try run(.flatten, in: targetWorkspace(of: window), window: nil)
    case .tree(let command):
      let current = try target(window)
      try run(command, in: current.workspace, window: current.tile)
    case .master(let command):
      try run(command, in: targetWorkspace(of: window))
    case .scroll(let command):
      let current = try target(window)
      try run(command, in: current.workspace, window: current.tile)
    case .layout(let kinds):
      let name = targetWorkspace(of: window)
      if let layout = workspaces[name]?.layoutKind {
        switchLayout(of: name, to: kinds.cycled(after: layout))
      }
    case .float(let toggle):
      let current = try target(window)
      setFloating(current.id, toggle.resolve(current.kind == .floating))
    case .fullscreen(let toggle, let keepsOuterGaps):
      let current = try target(window)
      setFullscreen(current, toggle, keepsOuterGaps: keepsOuterGaps)
    case .moveToWorkspace(let workspace, let follows):
      let id = try target(window).id
      if let name = try resolve(workspace) { transfer(id, to: name, follows: follows) }
    case .moveToMonitor(let monitor, let follows):
      let id = try target(window).id
      guard let monitor = resolve(monitor), let name = visibleWorkspaces[monitor.id] else {
        throw .noMonitor
      }
      transfer(id, to: name, follows: follows)
    case .close:
      let current = try target(window)
      effects.append(.app(current.pid, .close(current.id)))
    }
  }

  private func target(_ window: WindowID?) throws(CommandError) -> Window {
    guard let id = window ?? focusedWindow, let current = windows[id] else {
      throw .noFocusedWindow
    }
    return current
  }

  private func tiledTarget(_ window: WindowID?, for command: Command) throws(CommandError)
    -> WindowID
  {
    guard let id = try target(window).tile else {
      throw .needsTiledWindow(command: command.name)
    }
    return id
  }

  private mutating func setFullscreen(_ window: Window, _ toggle: Toggle, keepsOuterGaps: Bool) {
    let isOn = workspaces[window.workspace]?.fullscreenWindow == window.id
    if toggle.resolve(isOn) {
      workspaces[window.workspace]?.fullscreenWindow = window.id
      workspaces[window.workspace]?.fullscreenKeepsOuterGaps = keepsOuterGaps
    } else if isOn {
      workspaces[window.workspace]?.fullscreenWindow = nil
    }
  }

  private mutating func apply(_ edit: LayoutEdit, in name: WorkspaceName, window: WindowID?)
    throws(CommandError)
  {
    guard var engine = workspaces[name]?.engine else { return }
    let result = engine.apply(edit, to: window, context: layoutContext(for: name))
    workspaces[name]?.engine = engine
    try settle(result, of: edit.name, in: name, layout: engine.kind, window: window)
  }

  private mutating func run(_ command: TreeCommand, in name: WorkspaceName, window: WindowID?)
    throws(CommandError)
  {
    guard let space = workspaces[name] else { return }
    guard case .tree(var layout) = space.tiling, layout.kind == .tree else {
      throw .needsLayout(command: command.name, layout: .tree, current: space.layoutKind)
    }
    switch command {
    case .focusParent:
      try select(levels: 1, above: window, in: layout, of: name, command: command)
    case .focusChild:
      try select(levels: -1, above: window, in: layout, of: name, command: command)
    case .joinWith, .split, .containerLayout, .flatten:
      let result = layout.apply(command, to: window, context: layoutContext(for: name))
      workspaces[name]?.tiling = .tree(layout)
      try settle(result, of: command.name, in: name, layout: .tree, window: window)
    }
  }

  private mutating func run(_ command: MasterCommand, in name: WorkspaceName)
    throws(CommandError)
  {
    guard let space = workspaces[name] else { return }
    guard case .master(var layout) = space.tiling else {
      throw .needsLayout(command: command.name, layout: .master, current: space.layoutKind)
    }
    layout.apply(command, context: layoutContext(for: name))
    workspaces[name]?.tiling = .master(layout)
  }

  private mutating func run(_ command: ScrollCommand, in name: WorkspaceName, window: WindowID?)
    throws(CommandError)
  {
    guard let space = workspaces[name] else { return }
    guard case .scroll(var layout) = space.tiling else {
      throw .needsLayout(command: command.name, layout: .scroll, current: space.layoutKind)
    }
    guard let window else { throw .needsTiledWindow(command: command.name) }
    layout.apply(command, to: window, context: layoutContext(for: name))
    workspaces[name]?.tiling = .scroll(layout)
  }

  private mutating func settle(
    _ result: EditResult, of command: String, in name: WorkspaceName, layout: LayoutKind,
    window: WindowID?
  ) throws(CommandError) {
    switch result {
    case .done:
      break
    case .swap(let other):
      if let window { exchange(window, other) }
    case .atEdge(let direction):
      if let window, let target = adjacentWorkspace(of: name, direction) {
        transfer(window, to: target, follows: true)
      }
    case .needsSetting(let setting):
      throw .needsSetting(command: command, setting: setting)
    case .unsupported:
      throw .unsupported(command: command, layout: layout)
    case .needsTiledWindow:
      throw .needsTiledWindow(command: command)
    }
  }

  private mutating func select(
    levels: Int, above window: WindowID?, in layout: TreeLayout, of name: WorkspaceName,
    command: TreeCommand
  ) throws(CommandError) {
    guard let window, let limit = layout.selectionLimit(of: window) else {
      throw .needsTiledWindow(command: command.name)
    }
    focus(window)
    let depth = workspaces[name]?.selectionDepth ?? 0
    workspaces[name]?.selectionDepth = min(max(depth + levels, 0), limit)
  }

  private mutating func targetWorkspace(of window: WindowID?) -> WorkspaceName {
    let name = window.flatMap { windows[$0]?.workspace } ?? focusedWorkspace
    ensureWorkspace(name)
    return name
  }

  private func windowInOrder(from id: WindowID, _ order: Order, includingFloating: Bool)
    -> WindowID?
  {
    guard let space = windows[id].flatMap({ workspaces[$0.workspace] }) else { return nil }
    let cycle = (space.engine.windows + (includingFloating ? space.floating : [])).filter(
      isLaidOut)
    guard cycle.count > 1, let index = cycle.firstIndex(of: id) else { return nil }
    return step(cycle, from: index, forward: order == .next, wrapsAround: true)
  }

  private mutating func promote(_ id: WindowID) {
    guard let name = windows[id]?.workspace, let space = workspaces[name] else { return }
    let order = space.engine.windows.filter(isLaidOut)
    guard order.contains(id), let promoted = order.first == id ? order.dropFirst().first : id
    else { return }
    let context = layoutContext(for: name)
    workspaces[name]?.engine.promote(promoted, context: context)
    focus(promoted)
  }

  private var unmanagedReason: CommandError {
    if !readiness.isEnabled {
      .paused
    } else if !readiness.isAccessibilityGranted {
      .accessibilityNotGranted
    } else {
      .suspended
    }
  }

  private mutating func setEnabled(_ enabled: Bool, effects: inout [Effect]) {
    guard enabled != readiness.isEnabled else { return }
    readiness.isEnabled = enabled
    if enabled {
      resynchronize(effects: &effects)
    } else {
      effects += revealAll()
    }
    effects.append(.registerHotkeys(activeBindings.map(\.hotkey)))
  }

  func resolve(_ target: WorkspaceTarget) throws(CommandError) -> WorkspaceName? {
    switch target {
    case .backAndForth:
      guard let previousWorkspace else { throw .noPreviousWorkspace }
      return previousWorkspace
    case .name(let name, true) where name == focusedWorkspace:
      guard let previousWorkspace else { throw .noPreviousWorkspace }
      return previousWorkspace
    case .name(let name, _):
      return name.rawValue.isEmpty ? nil : name
    case .relative(let order, let wrapsAround):
      let names = sortedWorkspaceNames(on: workspaces[focusedWorkspace]?.monitor)
      guard let index = names.firstIndex(of: focusedWorkspace) else { return nil }
      return step(names, from: index, forward: order == .next, wrapsAround: wrapsAround)
    }
  }

  func resolve(_ target: MonitorTarget) -> Monitor? {
    guard let current = focusedMonitor ?? monitors.first else { return nil }
    switch target {
    case .direction(let direction):
      return monitors.filter { $0.id != current.id }.nearest(
        from: current.frame, direction, frame: \.frame)
    case .relative(let order, let wrapsAround):
      guard let index = monitors.firstIndex(where: { $0.id == current.id }) else { return nil }
      return step(monitors, from: index, forward: order == .next, wrapsAround: wrapsAround)
    case .pattern(let pattern):
      return pattern.resolve(in: monitors)
    }
  }

  private mutating func moveFocusedWorkspace(to target: MonitorTarget) throws(CommandError) {
    guard let source = focusedMonitor, let destination = resolve(target) else { throw .noMonitor }
    guard destination.id != source.id else { return }
    let name = focusedWorkspace
    relocate(name, to: destination.id, rehoming: true)
    visibleWorkspaces[destination.id] = name
    let replacement = replacementWorkspace(for: source.id)
    ensureWorkspace(replacement, preferring: source.id)
    relocate(replacement, to: source.id, rehoming: workspaces[replacement]?.homeMonitor == nil)
    visibleWorkspaces[source.id] = replacement
  }

  private mutating func focusRecentWindow(cyclingThrough kinds: [WindowKind], from id: WindowID?)
    throws(CommandError)
  {
    let current = id.flatMap { windows[$0] }
    guard let kind = kinds.first(where: { $0 != current?.kind }) else { return }
    let name = current?.workspace ?? focusedWorkspace
    guard
      let target = workspaces[name]?.recentWindows.first(where: {
        windows[$0]?.kind == kind && isFocusable($0)
      })
    else { throw .noWindowToFocus(kind) }
    focus(target)
  }

  private mutating func focus(from id: WindowID, _ direction: Direction) {
    if let target = neighbor(of: id, direction) ?? neighborAcrossMonitors(of: id, direction) {
      focus(target)
    } else if let name = windows[id].flatMap({ adjacentWorkspace(of: $0.workspace, direction) }) {
      focusWorkspace(name)
    }
  }

  func neighbor(of id: WindowID, _ direction: Direction) -> WindowID? {
    guard let window = windows[id], let space = workspaces[window.workspace] else { return nil }
    if window.kind == .tiling, space.engine.contains(id) {
      return space.engine.neighbor(
        of: id, direction, context: layoutContext(for: window.workspace))
    }
    let frames = frames(of: window.workspace)
    guard let origin = frames[id] else { return nil }
    return frames.filter { $0.key != id }.sorted { $0.key < $1.key }.nearest(
      from: origin, direction, frame: \.value)?.key
  }

  func neighborAcrossMonitors(of id: WindowID, _ direction: Direction) -> WindowID? {
    guard let window = windows[id], let name = adjacentWorkspace(of: window.workspace, direction)
    else { return nil }
    let origin = frames(of: window.workspace)[id] ?? window.frame
    return frames(of: name).sorted { $0.key < $1.key }.nearest(
      from: origin, direction, frame: \.value)?.key
      ?? frames(of: name).keys.sorted().first
  }

  private func adjacentWorkspace(of name: WorkspaceName, _ direction: Direction) -> WorkspaceName? {
    guard let monitor = monitor(of: name),
      let next = monitors.filter({ $0.id != monitor.id }).nearest(
        from: monitor.frame, direction, frame: \.frame)
    else { return nil }
    return visibleWorkspaces[next.id]
  }

  private mutating func exchange(_ first: WindowID, _ second: WindowID) {
    guard let a = windows[first], let b = windows[second] else { return }
    if a.workspace == b.workspace {
      if a.kind == .tiling, b.kind == .tiling {
        swapWindows(first, second, in: a.workspace)
      }
    } else if a.kind == .tiling, b.kind == .tiling,
      workspaces[a.workspace]?.engine.contains(first) == true,
      workspaces[b.workspace]?.engine.contains(second) == true
    {
      workspaces[a.workspace]?.engine.replace(first, with: second)
      workspaces[b.workspace]?.engine.replace(second, with: first)
      workspaces[a.workspace]?.forgetRecency(of: first, replacingWith: second)
      workspaces[b.workspace]?.forgetRecency(of: second, replacingWith: first)
      windows[first]?.workspace = b.workspace
      windows[second]?.workspace = a.workspace
    }
    focus(first)
  }

  private mutating func setFloating(_ id: WindowID, _ isFloating: Bool) {
    guard let window = windows[id], (window.kind == .floating) != isFloating else { return }
    if isFloating {
      let tile = frames(of: window.workspace)[id] ?? window.frame
      let remembered = window.floatingFrame
      let bounds = monitor(of: window.workspace)?.visibleFrame ?? tile
      detach(id)
      windows[id]?.kind = .floating
      windows[id]?.floatingFrame =
        remembered.width >= 1 && remembered.height >= 1
        ? remembered.centered(on: tile.center, within: bounds) : tile
      workspaces[window.workspace]?.floating.append(id)
    } else {
      detach(id)
      windows[id]?.kind = .tiling
      insert(id, into: window.workspace)
    }
    workspaces[window.workspace]?.markRecent(id)
  }

  private mutating func transfer(_ id: WindowID, to name: WorkspaceName, follows: Bool) {
    guard let window = windows[id], window.workspace != name else { return }
    reassign(id, to: name)
    workspaces[name]?.markRecent(id)
    if follows {
      focus(id)
    }
  }

  mutating func reassign(_ id: WindowID, to name: WorkspaceName) {
    guard let window = windows[id], window.workspace != name else { return }
    ensureWorkspace(name)
    let source = monitor(of: window.workspace)
    let target = monitor(of: name)
    detach(id)
    if window.kind == .floating, let source, let target {
      windows[id]?.floatingFrame = window.floatingFrame.mapped(
        from: source.visibleFrame, to: target.visibleFrame)
    }
    insert(id, into: name)
  }
}

extension Command {
  fileprivate var needsWindowManagement: Bool {
    switch self {
    case .mode, .exec, .reloadConfig, .enable: false
    default: true
    }
  }
}

extension Window {
  fileprivate var tile: WindowID? {
    kind == .tiling ? id : nil
  }
}

extension Workspace {
  mutating func forgetRecency(of window: WindowID, replacingWith replacement: WindowID) {
    recentWindows = recentWindows.map { $0 == window ? replacement : $0 }
    if fullscreenWindow == window {
      fullscreenWindow = nil
    }
  }
}

extension Array where Element: Equatable {
  func cycled(after current: Element) -> Element {
    firstIndex(of: current).map { self[(($0 + 1) % count)] } ?? self[0]
  }
}

func step<Element>(_ elements: [Element], from index: Int, forward: Bool, wrapsAround: Bool)
  -> Element?
{
  let next = index + (forward ? 1 : -1)
  if elements.indices.contains(next) { return elements[next] }
  guard wrapsAround, !elements.isEmpty else { return nil }
  return elements[(next + elements.count) % elements.count]
}

extension Sequence {
  func nearest(from origin: Rect, _ direction: Direction, frame: (Element) -> Rect) -> Element? {
    let center = origin.center
    var best: (element: Element, score: Double)?
    for element in self {
      let candidate = frame(element).center
      let primary: Double
      let secondary: Double
      switch direction {
      case .left: (primary, secondary) = (center.x - candidate.x, candidate.y - center.y)
      case .right: (primary, secondary) = (candidate.x - center.x, candidate.y - center.y)
      case .up: (primary, secondary) = (center.y - candidate.y, candidate.x - center.x)
      case .down: (primary, secondary) = (candidate.y - center.y, candidate.x - center.x)
      }
      guard primary > 0.5 else { continue }
      let score = primary + 2 * abs(secondary)
      if best == nil || score < best!.score {
        best = (element, score)
      }
    }
    return best?.element
  }
}
