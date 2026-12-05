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
      let name = targetWorkspace(of: window)
      guard let space = workspaces[name] else { return .success }
      guard space.layout == .master else {
        return unsupported("master-size", needs: .master, in: space.layout)
      }
      arrangeMaster(name, share: amount.applied(to: masterOrder(of: space).share))
      return .success
    case .masterCount(let amount):
      let name = targetWorkspace(of: window)
      guard let space = workspaces[name] else { return .success }
      guard space.layout == .master else {
        return unsupported("master-count", needs: .master, in: space.layout)
      }
      let laidOut = max(space.root.windows.filter(isLaidOut).count, 1)
      let current = min(space.masterCount ?? config.layout.master.count, laidOut)
      workspaces[name]?.masterCount =
        switch amount {
        case .by(let delta): min(max(current + delta, 1), laidOut)
        case .to(let count): max(count, 1)
        }
      arrangeMaster(name)
      return .success
    default:
      break
    }
    guard let id = window ?? focusedWindow, let current = windows[id] else {
      return .failure("No window is focused")
    }
    let layout = workspaces[current.workspace]?.layout ?? config.layout.defaultKind
    switch command {
    case .focus(let direction):
      focus(from: id, direction)
    case .focusInOrder(let order):
      if let other = windowInOrder(from: id, order, includingFloating: true) { focus(other) }
    case .move(let direction):
      guard current.kind == .tiling else {
        return .failure("Floating windows can't be moved in the layout")
      }
      move(id, direction)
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
      guard layout == .tree else { return unsupported("join-with", needs: .tree, in: layout) }
      guard current.kind == .tiling else { return .failure("Floating windows can't be joined") }
      join(id, direction)
    case .orientation(let orientations) where layout == .master:
      turnMaster(current.workspace, to: orientations)
    case .orientation(let orientations):
      guard current.kind == .tiling else { return .failure("Floating windows have no split") }
      turn(id, to: orientations)
    case .float(let toggle):
      setFloating(id, toggle.resolve(current.kind == .floating))
    case .resize(let dimension, let amount):
      guard current.kind == .tiling else {
        return .failure("Floating windows can't be resized by weight")
      }
      resize(id, dimension, amount)
    case .balanceSizes:
      workspaces[current.workspace]?.root.balance()
      arrangeMaster(current.workspace, share: config.layout.master.size)
    case .flattenWorkspaceTree:
      guard layout == .tree else {
        return unsupported("flatten-workspace-tree", needs: .tree, in: layout)
      }
      flatten(current.workspace)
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

  private func unsupported(_ command: String, needs kind: LayoutKind, in layout: LayoutKind)
    -> CommandResult
  {
    .failure(
      "'\(command)' needs the \(kind.rawValue) layout; this workspace uses \(layout.rawValue)")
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
    let cycle = (layoutOrder(of: space) + (includingFloating ? space.floating : [])).filter(
      isLaidOut)
    guard cycle.count > 1, let index = cycle.firstIndex(of: id) else { return nil }
    return step(cycle, from: index, forward: order == .next, wrapsAround: true)
  }

  private mutating func promote(_ id: WindowID) {
    guard let space = windows[id].flatMap({ workspaces[$0.workspace] }) else { return }
    let order = layoutOrder(of: space).filter(isLaidOut)
    guard let first = order.first, let other = first == id ? order.dropFirst().first : first
    else { return }
    exchange(id, other)
  }

  private mutating func turnMaster(_ name: String, to orientations: [Orientation]) {
    guard let space = workspaces[name] else { return }
    workspaces[name]?.masterOrientation = orientations.cycled(
      after: space.masterPosition.orientation)
    arrangeMaster(name)
  }

  private mutating func turn(_ id: WindowID, to orientations: [Orientation]) {
    guard let name = windows[id]?.workspace, let space = workspaces[name],
      let path = space.root.path(to: id)
    else { return }
    let parent = path.dropLast()
    let orientation = orientations.cycled(after: space.root.container(at: parent).orientation)
    workspaces[name]?.root.modifyContainer(at: parent) { $0.orientation = orientation }
    normalize(name)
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
    let context = layoutContext(for: space)
    if window.kind == .tiling, var path = space.root.path(to: id) {
      while let index = path.popLast() {
        let parent = space.root.container(at: path)
        guard parent.orientation == direction.orientation else { continue }
        if let sibling = parent.sibling(of: index, direction, context: context) {
          return parent.children[sibling].node.edgeWindow(facing: direction, context: context)
        }
      }
      return nil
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

  private mutating func move(_ id: WindowID, _ direction: Direction) {
    guard let name = windows[id]?.workspace, let layout = workspaces[name]?.layout else { return }
    switch layout {
    case .tree:
      moveInTree(id, direction)
    case .dwindle:
      moveInDwindle(id, direction)
    case .master:
      if let other = neighbor(of: id, direction) {
        exchange(id, other)
      } else if let target = adjacentWorkspace(of: name, direction) {
        transfer(id, to: target, follows: true)
      }
    }
  }

  private mutating func moveInDwindle(_ id: WindowID, _ direction: Direction) {
    guard let window = windows[id] else { return }
    let name = window.workspace
    guard let target = neighbor(of: id, direction) else {
      if let other = adjacentWorkspace(of: name, direction) {
        transfer(id, to: other, follows: true)
      }
      return
    }
    let origin = tileFrames(of: name)[id] ?? window.frame
    workspaces[name]?.root.remove(id)
    normalize(name)
    let frame = tileFrames(of: name)[target] ?? windows[target]?.frame ?? origin
    let axis = frame.longAxis
    let before =
      axis == direction.orientation
      ? !direction.isForward : origin.middle(along: axis) < frame.middle(along: axis)
    split(target, in: name, with: id, along: axis, before: before)
    normalize(name)
  }

  private mutating func moveInTree(_ id: WindowID, _ direction: Direction) {
    guard let name = windows[id]?.workspace, let space = workspaces[name],
      let path = space.root.path(to: id)
    else {
      return
    }
    let context = layoutContext(for: space)
    for depth in stride(from: path.count - 1, through: 0, by: -1) {
      let parentPath = Array(path[..<depth])
      let index = path[depth]
      let parent = space.root.container(at: parentPath)
      guard parent.orientation == direction.orientation else { continue }
      if depth == path.count - 1 {
        guard let sibling = parent.sibling(of: index, direction, context: context) else { continue }
        switch parent.children[sibling].node {
        case .window(let other):
          exchange(id, other)
        case .container(let container):
          workspaces[name]?.root.removeChild(at: path)
          let target = parentPath + [sibling > index ? sibling - 1 : sibling]
          let position: Int
          if container.orientation == direction.orientation {
            position = direction.isForward ? 0 : container.children.count
          } else {
            position = context.activeChild(of: container).map { $0 + 1 } ?? container.children.count
          }
          workspaces[name]?.root.insert(.window(id), at: target + [position])
        }
      } else {
        workspaces[name]?.root.removeChild(at: path)
        workspaces[name]?.root.insert(
          .window(id), at: parentPath + [direction.isForward ? index + 1 : index])
      }
      normalize(name)
      return
    }
    let root = space.root
    if root.orientation != direction.orientation,
      root.windows.filter(context.tiled.contains).count > 1
    {
      workspaces[name]?.root.remove(id)
      let rest = workspaces[name]!.root
      let moved = Child(.window(id))
      workspaces[name]?.root = Container(
        orientation: direction.orientation,
        children: direction.isForward
          ? [Child(.container(rest)), moved] : [moved, Child(.container(rest))]
      )
      normalize(name)
    } else if let target = adjacentWorkspace(of: name, direction) {
      transfer(id, to: target, follows: true)
    }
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
      let pathA = workspaces[a.workspace]?.root.path(to: first),
      let pathB = workspaces[b.workspace]?.root.path(to: second)
    {
      workspaces[a.workspace]?.root.modifyContainer(at: pathA.dropLast()) {
        $0.children[pathA[pathA.count - 1]].node = .window(second)
      }
      workspaces[b.workspace]?.root.modifyContainer(at: pathB.dropLast()) {
        $0.children[pathB[pathB.count - 1]].node = .window(first)
      }
      workspaces[a.workspace]?.forgetRecency(of: first, replacingWith: second)
      workspaces[b.workspace]?.forgetRecency(of: second, replacingWith: first)
      windows[first]?.workspace = b.workspace
      windows[second]?.workspace = a.workspace
    }
    focus(first)
  }

  private mutating func join(_ id: WindowID, _ direction: Direction) {
    guard let name = windows[id]?.workspace, let space = workspaces[name],
      let path = space.root.path(to: id)
    else {
      return
    }
    let parentPath = Array(path.dropLast())
    let index = path[path.count - 1]
    let parent = space.root.container(at: parentPath)
    guard parent.orientation == direction.orientation,
      let sibling = parent.sibling(of: index, direction, context: layoutContext(for: space))
    else { return }
    if case .container = parent.children[sibling].node {
      move(id, direction)
      return
    }
    workspaces[name]?.root.modifyContainer(at: parentPath) { container in
      let low = min(index, sibling)
      let high = max(index, sibling)
      let joined = Container(
        orientation: container.orientation.opposite,
        children: [Child(container.children[low].node), Child(container.children[high].node)]
      )
      let weight = container.children[sibling].weight
      container.children.remove(at: high)
      container.children[low] = Child(.container(joined), weight: weight)
    }
    normalize(name)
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

  private mutating func resize(
    _ id: WindowID, _ dimension: ResizeDimension, _ amount: Adjustment<Double>
  ) {
    guard let name = windows[id]?.workspace, let space = workspaces[name],
      let path = space.root.path(to: id)
    else {
      return
    }
    let context = layoutContext(for: space)
    let split =
      stride(from: path.count - 1, through: 0, by: -1).lazy
      .map { space.root.container(at: path[..<$0]) }
      .first { container in
        container.children.count(where: { context.participates($0.node) }) > 1
      } ?? space.root.container(at: path.dropLast())
    let axis: Orientation =
      switch dimension {
      case .width: .horizontal
      case .height: .vertical
      case .smart: split.orientation
      case .smartOpposite: split.orientation.opposite
      }
    let frames = tileFrames(of: name)
    for depth in stride(from: path.count - 1, through: 0, by: -1) {
      let containerPath = Array(path[..<depth])
      let container = space.root.container(at: containerPath)
      let visible = container.children.indices.filter {
        context.participates(container.children[$0].node)
      }
      guard container.orientation == axis, visible.count > 1 else { continue }
      let lengths = visible.map { container.children[$0].node.span(along: axis, frames: frames) }
      let total = lengths.reduce(0, +)
      let weights = visible.map { container.children[$0].weight }
      let totalWeight = weights.reduce(0, +)
      guard total > 0, totalWeight > 0, let position = visible.firstIndex(of: path[depth]) else {
        return
      }
      let minimum = total * 0.05
      let length = min(
        max(amount.applied(to: lengths[position]), minimum),
        total - minimum * Double(visible.count - 1))
      let newWeight = totalWeight * length / total
      let othersWeight = totalWeight - weights[position]
      let scale = othersWeight > 0 ? (totalWeight - newWeight) / othersWeight : 1
      workspaces[name]?.root.modifyContainer(at: containerPath) { container in
        for (offset, index) in visible.enumerated() {
          container.children[index].weight =
            offset == position ? newWeight : weights[offset] * scale
        }
      }
      return
    }
  }

  private mutating func flatten(_ name: String) {
    guard let root = workspaces[name]?.root else { return }
    workspaces[name]?.root.children = root.windows.map { Child(.window($0)) }
    normalize(name)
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

extension Container {
  fileprivate func sibling(of index: Int, _ direction: Direction, context: LayoutContext) -> Int? {
    let step = direction.isForward ? 1 : -1
    var candidate = index + step
    while children.indices.contains(candidate) {
      if context.participates(children[candidate].node) { return candidate }
      candidate += step
    }
    return nil
  }
}

extension Node {
  fileprivate func edgeWindow(facing direction: Direction, context: LayoutContext) -> WindowID? {
    switch self {
    case .window(let id):
      return id
    case .container(let container):
      let visible = container.children.indices.filter {
        context.participates(container.children[$0].node)
      }
      let index =
        container.orientation == direction.orientation
        ? (direction.isForward ? visible.first : visible.last)
        : context.activeChild(of: container)
      return index.flatMap {
        container.children[$0].node.edgeWindow(facing: direction, context: context)
      }
    }
  }

  func span(along axis: Orientation, frames: [WindowID: Rect]) -> Double {
    let rects = windows.compactMap { frames[$0] }
    guard let start = rects.map({ $0.start(along: axis) }).min(),
      let end = rects.map({ $0.end(along: axis) }).max()
    else { return 0 }
    return end - start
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
