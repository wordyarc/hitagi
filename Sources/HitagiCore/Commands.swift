extension CoreState {
  mutating func run(_ commands: [Command], window: WindowID?, effects: inout [Effect])
    -> CommandResult
  {
    for command in commands {
      if case .failure(let message) = run(command, window: window, effects: &effects) {
        return .failure(message)
      }
    }
    return .success
  }

  private mutating func run(_ command: Command, window: WindowID?, effects: inout [Effect])
    -> CommandResult
  {
    switch command {
    case .mode(let name):
      guard config.modes.contains(where: { $0.name == name }) else {
        return .failure("Unknown mode '\(name)'")
      }
      if mode != name {
        mode = name
        effects.append(.registerHotkeys(activeBindings.map(\.hotkey)))
        effects.append(.broadcast(.modeChanged(name)))
      }
      return .success
    case .exec(let script):
      effects.append(.spawn(script))
      return .success
    case .reloadConfig:
      effects.append(.reloadConfig)
      return .success
    case .enable(let toggle):
      setEnabled(toggle.resolve(isEnabled), effects: &effects)
      return .success
    default:
      break
    }
    guard canManageWindows else { return .failure(unmanagedReason) }
    switch command {
    case .workspace(let target, let wrapsAround, let autoBackAndForth):
      var target = target
      if autoBackAndForth, target == .name(focusedWorkspace) { target = .backAndForth }
      guard let name = resolve(target, wrapsAround: wrapsAround) else { return noWorkspace(target) }
      focusWorkspace(name)
      return .success
    case .focusMonitor(let target, let wrapsAround):
      guard let monitor = resolve(target, wrapsAround: wrapsAround) else {
        return .failure("No such monitor")
      }
      if let name = visibleWorkspaces[monitor.id] { focusWorkspace(name) }
      return .success
    case .moveWorkspaceToMonitor(let target, let wrapsAround):
      return moveFocusedWorkspace(to: target, wrapsAround: wrapsAround)
    case .focusWindow(let target):
      guard windows[target] != nil else { return .failure("No window with id \(target.rawValue)") }
      focus(target)
      return .success
    case .focusKind(let kinds):
      return focusRecentWindow(cyclingThrough: kinds, from: window ?? focusedWindow)
    case .focus(let direction) where (window ?? focusedWindow) == nil:
      if let name = adjacentWorkspace(of: focusedWorkspace, direction) { focusWorkspace(name) }
      return .success
    case .layout(let kinds):
      let name = targetWorkspace(of: window)
      if let layout = workspaces[name]?.layout {
        switchLayout(of: name, to: kinds.cycled(after: layout))
      }
      return .success
    case .masterSize(let amount):
      return edit(.masterSize(amount), in: targetWorkspace(of: window), window: nil)
    case .masterCount(let amount):
      return edit(.masterCount(amount), in: targetWorkspace(of: window), window: nil)
    default:
      break
    }
    guard let id = window ?? focusedWindow, let current = windows[id] else {
      return .failure("No window is focused")
    }
    let tiled = current.kind == .tiling ? id : nil
    switch command {
    case .focus(let direction):
      focus(from: id, direction)
    case .focusInOrder(let order):
      if let other = windowInOrder(from: id, order, includingFloating: true) { focus(other) }
    case .focusParent:
      return select(levels: 1, above: tiled, in: current.workspace, command: "focus parent")
    case .focusChild:
      return select(levels: -1, above: tiled, in: current.workspace, command: "focus child")
    case .move(let direction):
      return edit(.move(direction), in: current.workspace, window: tiled)
    case .moveInOrder(let order):
      guard current.kind == .tiling else {
        return .failure("Floating windows can't be moved in the layout")
      }
      if let other = windowInOrder(from: id, order, includingFloating: false) {
        exchange(id, other)
      }
    case .swap(let direction):
      if let other = neighbor(of: id, direction) ?? neighborAcrossMonitors(of: id, direction) {
        exchange(id, other)
      }
    case .promote:
      guard current.kind == .tiling else { return .failure("Floating windows can't be promoted") }
      promote(id)
    case .joinWith(let direction):
      return edit(.joinWith(direction), in: current.workspace, window: tiled)
    case .split(let split):
      return edit(.split(split), in: current.workspace, window: tiled)
    case .containerLayout(let layouts):
      return edit(.containerLayout(layouts), in: current.workspace, window: tiled)
    case .orientation(let orientations):
      return edit(.orientation(orientations), in: current.workspace, window: tiled)
    case .float(let toggle):
      setFloating(id, toggle.resolve(current.kind == .floating))
    case .resize(let dimension, let amount):
      return edit(.resize(dimension, amount), in: current.workspace, window: tiled)
    case .balanceSizes:
      return edit(.balanceSizes, in: current.workspace, window: tiled)
    case .flattenWorkspaceTree:
      return edit(.flatten, in: current.workspace, window: tiled)
    case .consumeOrExpel(let direction):
      return edit(.consumeOrExpel(direction), in: current.workspace, window: tiled)
    case .columnWidth(let width):
      return edit(.columnWidth(width), in: current.workspace, window: tiled)
    case .maximizeColumn(let toggle):
      return edit(.maximizeColumn(toggle), in: current.workspace, window: tiled)
    case .centerColumn:
      return edit(.centerColumn, in: current.workspace, window: tiled)
    case .fullscreen(let toggle, let keepsOuterGaps):
      let isOn = workspaces[current.workspace]?.fullscreenWindow == id
      if toggle.resolve(isOn) {
        workspaces[current.workspace]?.fullscreenWindow = id
        workspaces[current.workspace]?.fullscreenKeepsOuterGaps = keepsOuterGaps
      } else if isOn {
        workspaces[current.workspace]?.fullscreenWindow = nil
      }
    case .moveToWorkspace(let target, let wrapsAround, let follows):
      guard let name = resolve(target, wrapsAround: wrapsAround) else { return noWorkspace(target) }
      transfer(id, to: name, follows: follows)
    case .moveToMonitor(let target, let wrapsAround, let follows):
      guard let monitor = resolve(target, wrapsAround: wrapsAround),
        let name = visibleWorkspaces[monitor.id]
      else {
        return .failure("No such monitor")
      }
      transfer(id, to: name, follows: follows)
    case .close:
      effects.append(.close(id, current.pid))
    case .mode, .exec, .reloadConfig, .enable, .workspace, .focusMonitor,
      .moveWorkspaceToMonitor, .focusWindow, .focusKind, .layout, .masterSize, .masterCount:
      break
    }
    return .success
  }

  private mutating func edit(_ edit: LayoutEdit, in name: String, window: WindowID?)
    -> CommandResult
  {
    guard var tiling = workspaces[name]?.tiling else { return .success }
    let result = tiling.apply(edit, to: window, context: layoutContext(for: name))
    workspaces[name]?.tiling = tiling
    switch result {
    case .done:
      break
    case .swap(let other):
      if let window { exchange(window, other) }
    case .atEdge(let direction):
      if let window, let target = adjacentWorkspace(of: name, direction) {
        transfer(window, to: target, follows: true)
      }
    case .needsLayout(let kind):
      return .failure(
        "'\(edit.name)' needs the \(kind.rawValue) layout; this workspace uses \(tiling.kind.rawValue)"
      )
    case .needsSetting(let setting):
      return .failure("'\(edit.name)' needs \(setting)")
    case .unsupported:
      return .failure("The \(tiling.kind.rawValue) layout has no '\(edit.name)'")
    case .needsTiledWindow:
      return .failure(edit.floatingFailure)
    }
    return .success
  }

  private mutating func select(
    levels: Int, above window: WindowID?, in name: String, command: String
  ) -> CommandResult {
    guard let space = workspaces[name] else { return .success }
    guard space.layout == .tree else {
      return .failure(
        "'\(command)' needs the tree layout; this workspace uses \(space.layout.rawValue)")
    }
    guard let window, let limit = space.tiling.selectionLimit(of: window) else {
      return .failure("Floating windows aren't in a container")
    }
    focus(window)
    let depth = workspaces[name]?.selectionDepth ?? 0
    workspaces[name]?.selectionDepth = min(max(depth + levels, 0), limit)
    return .success
  }

  private mutating func targetWorkspace(of window: WindowID?) -> String {
    let name = window.flatMap { windows[$0]?.workspace } ?? focusedWorkspace
    ensureWorkspace(name)
    return name
  }

  private func windowInOrder(from id: WindowID, _ order: Order, includingFloating: Bool)
    -> WindowID?
  {
    guard let space = windows[id].flatMap({ workspaces[$0.workspace] }) else { return nil }
    let cycle = (space.tiling.windows + (includingFloating ? space.floating : [])).filter(
      isLaidOut)
    guard cycle.count > 1, let index = cycle.firstIndex(of: id) else { return nil }
    return step(cycle, from: index, forward: order == .next, wrapsAround: true)
  }

  private mutating func promote(_ id: WindowID) {
    guard let name = windows[id]?.workspace, let space = workspaces[name] else { return }
    let order = space.tiling.windows.filter(isLaidOut)
    guard order.contains(id), let promoted = order.first == id ? order.dropFirst().first : id
    else { return }
    let context = layoutContext(for: name)
    workspaces[name]?.tiling.promote(promoted, context: context)
    focus(promoted)
  }

  private var unmanagedReason: String {
    if !isEnabled {
      "Window management is paused"
    } else if !isAccessibilityGranted {
      "Accessibility permission is not granted"
    } else {
      "Window management is suspended"
    }
  }

  private mutating func setEnabled(_ enabled: Bool, effects: inout [Effect]) {
    guard enabled != isEnabled else { return }
    isEnabled = enabled
    if enabled {
      resynchronize(effects: &effects)
    } else {
      effects += revealAll()
    }
    effects.append(.registerHotkeys(activeBindings.map(\.hotkey)))
    effects.append(.broadcast(.enabledChanged(enabled)))
  }

  private func noWorkspace(_ target: WorkspaceTarget) -> CommandResult {
    target == .backAndForth ? .failure("No previous workspace") : .success
  }

  func resolve(_ target: WorkspaceTarget, wrapsAround: Bool) -> String? {
    switch target {
    case .name(let name):
      return name.isEmpty ? nil : name
    case .backAndForth:
      return previousWorkspace
    case .next, .previous:
      let names = sortedWorkspaceNames(on: workspaces[focusedWorkspace]?.monitor)
      guard let index = names.firstIndex(of: focusedWorkspace) else { return nil }
      return step(names, from: index, forward: target == .next, wrapsAround: wrapsAround)
    }
  }

  func resolve(_ target: MonitorTarget, wrapsAround: Bool) -> Monitor? {
    guard let current = focusedMonitor ?? monitors.first else { return nil }
    switch target {
    case .direction(let direction):
      return monitors.filter { $0.id != current.id }.nearest(
        from: current.frame, direction, frame: \.frame)
    case .next, .previous:
      guard let index = monitors.firstIndex(where: { $0.id == current.id }) else { return nil }
      return step(monitors, from: index, forward: target == .next, wrapsAround: wrapsAround)
    case .pattern(let pattern):
      return pattern.resolve(in: monitors)
    }
  }

  private mutating func moveFocusedWorkspace(to target: MonitorTarget, wrapsAround: Bool)
    -> CommandResult
  {
    guard let source = focusedMonitor, let destination = resolve(target, wrapsAround: wrapsAround)
    else {
      return .failure("No such monitor")
    }
    guard destination.id != source.id else { return .success }
    let name = focusedWorkspace
    relocate(name, to: destination.id, rehoming: true)
    visibleWorkspaces[destination.id] = name
    let replacement = replacementWorkspace(for: source.id)
    ensureWorkspace(replacement, preferring: source.id)
    relocate(replacement, to: source.id, rehoming: workspaces[replacement]?.homeMonitor == nil)
    visibleWorkspaces[source.id] = replacement
    return .success
  }

  private mutating func focusRecentWindow(cyclingThrough kinds: [WindowKind], from id: WindowID?)
    -> CommandResult
  {
    let current = id.flatMap { windows[$0] }
    guard let kind = kinds.first(where: { $0 != current?.kind }) else { return .success }
    let name = current?.workspace ?? focusedWorkspace
    guard
      let target = workspaces[name]?.recentWindows.first(where: {
        windows[$0]?.kind == kind && isFocusable($0)
      })
    else {
      return .failure("No \(kind == .floating ? "floating" : "tiled") window to focus")
    }
    focus(target)
    return .success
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
    if window.kind == .tiling, space.tiling.contains(id) {
      return space.tiling.neighbor(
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

  private func adjacentWorkspace(of name: String, _ direction: Direction) -> String? {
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
      workspaces[a.workspace]?.tiling.contains(first) == true,
      workspaces[b.workspace]?.tiling.contains(second) == true
    {
      workspaces[a.workspace]?.tiling.replace(first, with: second)
      workspaces[b.workspace]?.tiling.replace(second, with: first)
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

  private mutating func transfer(_ id: WindowID, to name: String, follows: Bool) {
    guard let window = windows[id], window.workspace != name else { return }
    reassign(id, to: name)
    workspaces[name]?.markRecent(id)
    if follows {
      focus(id)
    }
  }

  mutating func reassign(_ id: WindowID, to name: String) {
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

extension Workspace {
  mutating func forgetRecency(of window: WindowID, replacingWith replacement: WindowID) {
    recentWindows = recentWindows.map { $0 == window ? replacement : $0 }
    if fullscreenWindow == window {
      fullscreenWindow = nil
    }
  }
}

extension LayoutEdit {
  fileprivate var name: String {
    switch self {
    case .move: "move"
    case .resize(.width, _): "resize width"
    case .resize(.height, _): "resize height"
    case .resize(.smart, _): "resize smart"
    case .resize(.smartOpposite, _): "resize smart-opposite"
    case .balanceSizes: "balance-sizes"
    case .orientation: "orientation"
    case .joinWith: "join-with"
    case .split: "split"
    case .containerLayout: "container-layout"
    case .flatten: "flatten-workspace-tree"
    case .masterSize: "master-size"
    case .masterCount: "master-count"
    case .consumeOrExpel: "consume-or-expel"
    case .columnWidth: "column-width"
    case .maximizeColumn: "maximize-column"
    case .centerColumn: "center-column"
    }
  }

  fileprivate var floatingFailure: String {
    switch self {
    case .move: "Floating windows can't be moved in the layout"
    case .resize: "Floating windows can't be resized by weight"
    case .orientation: "Floating windows have no split"
    case .joinWith: "Floating windows can't be joined"
    case .split: "Floating windows can't be split"
    case .containerLayout: "Floating windows aren't in a container"
    case .consumeOrExpel, .columnWidth, .maximizeColumn, .centerColumn:
      "Floating windows aren't in a column"
    case .balanceSizes, .flatten, .masterSize, .masterCount: "Floating windows aren't tiled"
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
