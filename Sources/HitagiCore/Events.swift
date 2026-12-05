extension CoreState {
  mutating func handle(_ event: Event, effects: inout [Effect]) {
    switch event {
    case .appLaunched(let app):
      apps[app.pid] = app
    case .appTerminated(let pid):
      for id in windows.keys.sorted() where windows[id]?.pid == pid {
        removeWindow(id)
      }
      apps[pid] = nil
      forgetPendingRestoration { $0.pid == pid }
    case .appHiddenChanged(let pid, let isHidden):
      apps[pid]?.isHidden = isHidden
      forgetRequests { $0.pid == pid }
    case .appResponsivenessChanged(let pid, let isResponsive):
      apps[pid]?.isResponsive = isResponsive
    case .appSnapshot(let pid, let infos):
      if apps[pid] == nil {
        apps[pid] = App(pid: pid, bundleID: nil, name: "")
      }
      for info in infos {
        if windows[info.id] == nil {
          adopt(info, into: workspace(containing: info.frame.center))
        } else {
          update(with: info)
        }
      }
      if isSessionActive {
        let present = Set(infos.map(\.id))
        for id in windows.keys.sorted() where windows[id]?.pid == pid && !present.contains(id) {
          removeWindow(id)
        }
        forgetPendingRestoration { $0.pid == pid && !present.contains($0.id) }
      }
    case .windowCreated(let info):
      if windows[info.id] == nil {
        adopt(info, into: focusedWorkspace)
      } else {
        update(with: info)
      }
    case .windowDestroyed(let id):
      if isSessionActive {
        removeWindow(id)
      }
    case .windowFrameObserved(let id, let frame, let revision):
      observe(frame, of: id, after: revision)
    case .windowMinimizedChanged(let id, let isMinimized):
      setMinimized(id, isMinimized)
    case .windowNativeFullscreenChanged(let id, let isFullscreen):
      guard windows[id]?.isNativeFullscreen != isFullscreen else { return }
      windows[id]?.isNativeFullscreen = isFullscreen
      windows[id]?.requested = nil
    case .windowTitleChanged(let id, let title):
      windows[id]?.title = title
    case .focusObserved(_, let id, let revision):
      guard revision >= pendingFocusRevision, let id, windows[id] != nil else { return }
      setMinimized(id, false)
      requestedFocus = id
      focus(id)
    case .monitorsChanged(let monitors):
      updateMonitors(monitors)
    case .sessionChanged(let isActive):
      let resumes = isActive && !isSessionActive
      isSessionActive = isActive
      if resumes { resynchronize(effects: &effects) }
    case .accessibilityChanged(let isGranted):
      let resumes = isGranted && !isAccessibilityGranted
      isAccessibilityGranted = isGranted
      if resumes { resynchronize(effects: &effects) }
    case .secureInputChanged(let isEnabled):
      isSecureInputEnabled = isEnabled
    case .mouseButtonChanged(let isPressed, let location):
      restoration = nil
      isMouseDown = isPressed
      if isPressed {
        focusEmptyMonitor(clickedAt: location)
      } else {
        settleDisplacedWindows(droppedAt: location)
      }
    case .hotkeyPressed(let hotkey):
      restoration = nil
      guard let binding = activeBindings.first(where: { $0.hotkey == hotkey }) else { return }
      if case .failure(let message) = runFlashingFocus(binding.commands, effects: &effects) {
        effects.append(.hotkeyFailed(hotkey, message))
      }
    case .command(let request):
      restoration = nil
      let result = runFlashingFocus(request.commands, window: request.window, effects: &effects)
      if let id = request.id {
        if result == .success, request.commands.contains(.reloadConfig) {
          pendingConfigReplies.append(id)
        } else {
          effects.append(.reply(id, result))
        }
      }
    case .configLoaded(let config):
      load(config, effects: &effects)
      finishConfigReload(error: nil, effects: &effects)
    case .configFailed(let message):
      if !hasLoadedConfig {
        load(config, effects: &effects)
      }
      finishConfigReload(error: message, effects: &effects)
    case .layoutRestored(let layout):
      restore(layout)
    case .terminationRequested:
      isTerminating = true
      effects += revealAll()
    }
  }

  private mutating func runFlashingFocus(
    _ commands: [Command], window: WindowID? = nil, effects: inout [Effect]
  ) -> CommandResult {
    let previous = focusedWindow
    let result = run(commands, window: window, effects: &effects)
    if config.flashesFocus, canManageWindows, let id = focusedWindow, id != previous,
      let name = windows[id]?.workspace, let frame = frames(of: name)[id]
    {
      effects.append(.flashFocus(frame))
    }
    return result
  }

  func classify(_ info: WindowInfo) -> (kind: WindowKind, workspace: String?)? {
    var kind: WindowKind?
    if info.role == "AXWindow", info.level == 0 {
      switch info.subrole {
      case "AXStandardWindow"
      where !info.isModal && (info.hasFullscreenButton || info.hasMinimizeButton):
        kind = .tiling
      case "AXStandardWindow", "AXDialog", "AXSystemDialog", "AXFloatingWindow":
        kind = .floating
      default:
        kind = nil
      }
    }
    var workspace: String?
    for rule in config.windowRules where rule.matches(info, app: apps[info.pid]) {
      for action in rule.actions {
        switch action {
        case .float: kind = .floating
        case .tile: kind = .tiling
        case .ignore: kind = nil
        case .moveToWorkspace(let name): workspace = name
        }
      }
    }
    return kind.map { ($0, workspace) }
  }

  func workspace(containing point: Point) -> String {
    let monitor =
      monitors.first { $0.frame.contains(point) }
      ?? monitors.min { distance(from: point, to: $0.frame) < distance(from: point, to: $1.frame) }
    return monitor.flatMap { visibleWorkspaces[$0.id] } ?? focusedWorkspace
  }

  mutating func adopt(_ info: WindowInfo, into preferred: String) {
    guard let (kind, ruleWorkspace) = classify(info) else { return }
    if let saved = pendingPlacement(of: info.id, pid: info.pid) {
      windows[info.id] = Window(info: info, workspace: saved.workspace, kind: kind)
      settle(info.id, as: saved)
      return
    }
    let name = ruleWorkspace ?? preferred
    ensureWorkspace(name)
    windows[info.id] = Window(info: info, workspace: name, kind: kind)
    if kind == .floating {
      windows[info.id]?.requested = .frame(info.frame)
    }
    insert(info.id, into: name)
  }

  mutating func update(with info: WindowInfo) {
    guard let window = windows[info.id] else { return }
    windows[info.id]?.title = info.title
    if window.isNativeFullscreen != info.isFullscreen {
      windows[info.id]?.isNativeFullscreen = info.isFullscreen
      windows[info.id]?.requested = nil
    }
    setMinimized(info.id, info.isMinimized)
  }

  mutating func setMinimized(_ id: WindowID, _ isMinimized: Bool) {
    guard let window = windows[id], window.isMinimized != isMinimized else { return }
    windows[id]?.isMinimized = isMinimized
    windows[id]?.requested = nil
    if !isMinimized, !isVisible(window.workspace) {
      reassign(id, to: focusedWorkspace)
    }
  }

  mutating func insert(
    _ id: WindowID, into name: String, beside neighbor: WindowID? = nil, before: Bool = false
  ) {
    guard let window = windows[id], let space = workspaces[name] else { return }
    windows[id]?.workspace = name
    switch window.kind {
    case .floating:
      workspaces[name]?.floating.append(id)
    case .tiling:
      let anchor =
        neighbor ?? space.recentWindows.first { space.root.contains($0) && isLaidOut($0) }
      if let anchor, var path = space.root.path(to: anchor) {
        if !before {
          path[path.count - 1] += 1
        }
        workspaces[name]?.root.insert(.window(id), at: path)
        if isCramped(id, in: name) {
          workspaces[name]?.root.remove(id)
          stack(id, onto: anchor, in: name)
        }
      } else {
        let weight = space.root.averageWeight
        workspaces[name]?.root.children.append(Child(.window(id), weight: weight))
      }
      normalize(name)
    }
    workspaces[name]?.recentWindows.append(id)
  }

  private func isCramped(_ id: WindowID, in name: String) -> Bool {
    guard let space = workspaces[name], let path = space.root.path(to: id),
      let frame = frames(of: name)[id]
    else { return false }
    let parent = space.root.container(at: path.dropLast())
    let minimum =
      parent.orientation == .horizontal ? config.minTileWidth : config.minTileHeight
    return parent.layout == .tiles && frame.length(along: parent.orientation) < minimum
  }

  private mutating func stack(_ id: WindowID, onto anchor: WindowID, in name: String) {
    guard let path = workspaces[name]?.root.path(to: anchor) else { return }
    workspaces[name]?.root.modifyContainer(at: path.dropLast()) { parent in
      parent.children[path[path.count - 1]].node = .container(
        Container(
          orientation: parent.orientation.opposite,
          layout: .accordion,
          children: [Child(.window(anchor)), Child(.window(id))]
        ))
    }
  }

  mutating func detach(_ id: WindowID) {
    guard let name = windows[id]?.workspace else { return }
    workspaces[name]?.forget(id)
    normalize(name)
  }

  mutating func removeWindow(_ id: WindowID) {
    detach(id)
    windows[id] = nil
    forgetPendingRestoration { $0.id == id }
    if requestedFocus == id {
      requestedFocus = nil
    }
  }

  mutating func observe(_ frame: Rect, of id: WindowID, after revision: Revision) {
    guard let window = windows[id], revision >= window.requestedRevision else { return }
    windows[id]?.frame = frame
    guard isVisible(window.workspace), isLaidOut(id) else { return }
    switch window.kind {
    case .floating where workspaces[window.workspace]?.fullscreenWindow != id:
      windows[id]?.floatingFrame = frame
      windows[id]?.requested = .frame(frame)
      if !isMouseDown {
        moveFloatingWindowToItsMonitor(id)
      }
    case .floating, .tiling:
      if canManageWindows, isMouseDown, window.displacedFrom == nil,
        window.requested != .frame(frame)
      {
        windows[id]?.displacedFrom = window.frame
      }
    }
  }

  mutating func swapWindows(_ first: WindowID, _ second: WindowID, in name: String) {
    guard let space = workspaces[name], let a = space.root.path(to: first),
      let b = space.root.path(to: second)
    else { return }
    workspaces[name]?.root.modifyContainer(at: a.dropLast()) {
      $0.children[a[a.count - 1]].node = .window(second)
    }
    workspaces[name]?.root.modifyContainer(at: b.dropLast()) {
      $0.children[b[b.count - 1]].node = .window(first)
    }
  }

  mutating func forgetRequests(where predicate: (Window) -> Bool) {
    for id in windows.keys where predicate(windows[id]!) {
      windows[id]?.requested = nil
    }
  }

  mutating func resynchronize(effects: inout [Effect]) {
    forgetRequests { _ in true }
    requestedFocus = nil
    for pid in apps.keys.sorted() {
      effects.append(.requestSnapshot(pid))
    }
  }

  mutating func finishConfigReload(error: String?, effects: inout [Effect]) {
    configError = error
    effects.append(.broadcast(.configReloaded(error: error)))
    for id in pendingConfigReplies {
      effects.append(.reply(id, error.map(CommandResult.failure) ?? .success))
    }
    pendingConfigReplies = []
  }

  mutating func load(_ newConfig: Config, effects: inout [Effect]) {
    let previous = config
    config = newConfig
    if !config.modes.contains(where: { $0.name == mode }) {
      mode = Config.mainMode
    }
    if !hasLoadedConfig || previous.modes != config.modes {
      effects.append(.registerHotkeys(activeBindings.map(\.hotkey)))
    }
    for name in config.persistentWorkspaces {
      ensureWorkspace(name)
    }
    for name in sortedWorkspaceNames() {
      normalize(name)
    }
    for assignment in config.workspaceAssignments where !isVisible(assignment.workspace) {
      if workspaces[assignment.workspace] != nil,
        let monitor = assignment.monitor.resolve(in: monitors)
      {
        relocate(assignment.workspace, to: monitor.id, rehoming: true)
      }
    }
    if !hasLoadedConfig {
      hasLoadedConfig = true
      _ = run(config.startupCommands, window: nil, effects: &effects)
    }
  }
}

private func distance(from point: Point, to rect: Rect) -> Double {
  let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
  let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
  return dx * dx + dy * dy
}
