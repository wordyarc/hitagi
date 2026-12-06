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
      if readiness.isSessionActive {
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
      if readiness.isSessionActive {
        removeWindow(id)
      }
    case .windowFrameObserved(let id, let frame, let revision):
      observe(frame, of: id, after: revision)
    case .windowMinimizedChanged(let id, let isMinimized):
      setMinimized(id, isMinimized)
    case .windowNativeFullscreenChanged(let id, let isFullscreen):
      guard windows[id]?.isNativeFullscreen != isFullscreen else { return }
      windows[id]?.isNativeFullscreen = isFullscreen
      windows[id]?.request.placement = nil
    case .windowTitleChanged(let id, let title):
      windows[id]?.title = title
    case .focusObserved(_, let id, let revision):
      guard revision >= focusTracking.pendingRevision, let id, windows[id] != nil else { return }
      setMinimized(id, false)
      focusTracking.requested = id
      focus(id)
    case .monitorsChanged(let monitors):
      updateMonitors(monitors)
    case .sessionChanged(let isActive):
      let resumes = isActive && !readiness.isSessionActive
      readiness.isSessionActive = isActive
      if resumes { resynchronize(effects: &effects) }
    case .accessibilityChanged(let isGranted):
      let resumes = isGranted && !readiness.isAccessibilityGranted
      readiness.isAccessibilityGranted = isGranted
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
      for command in binding.commands {
        if case .failure(let message) = run([command], window: nil, effects: &effects) {
          effects.append(.hotkeyFailed(hotkey, message))
        }
      }
    case .command(let request):
      restoration = nil
      let result = run(request.commands, window: request.window, effects: &effects)
      if let id = request.id {
        if result == .success, request.commands.contains(.reloadConfig) {
          pendingConfigReplies.append(id)
        } else {
          effects.append(.reply(id, result))
        }
      }
    case .configLoaded(let config, let errors):
      load(config, effects: &effects)
      finishConfigReload(errors: errors, effects: &effects)
    case .configFailed(let message):
      if !hasLoadedConfig {
        load(config, effects: &effects)
      }
      finishConfigReload(errors: [message], effects: &effects)
    case .sessionRestored(let session):
      restore(session)
    case .terminationRequested:
      readiness.isTerminating = true
      effects += revealAll()
    }
  }

  func classify(_ reported: WindowInfo) -> (kind: WindowKind, workspace: WorkspaceName?)? {
    let info = reported.revealed(isAppHidden: apps[reported.pid]?.isHidden == true)
    var kind: WindowKind?
    if info.role == "AXWindow", info.level == 0 {
      switch info.subrole {
      case "AXStandardWindow"
      where !info.isModal && (info.isFullscreen || info.isFullscreenButtonEnabled):
        kind = .tiling
      case "AXStandardWindow", "AXDialog", "AXSystemDialog", "AXFloatingWindow":
        kind = .floating
      default:
        kind = nil
      }
    }
    var workspace: WorkspaceName?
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

  func workspace(containing point: Point) -> WorkspaceName {
    let monitor =
      monitors.first { $0.frame.contains(point) }
      ?? monitors.min { distance(from: point, to: $0.frame) < distance(from: point, to: $1.frame) }
    return monitor.flatMap { visibleWorkspaces[$0.id] } ?? focusedWorkspace
  }

  mutating func adopt(_ info: WindowInfo, into preferred: WorkspaceName) {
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
      windows[info.id]?.request.placement = .frame(info.frame)
    }
    insert(info.id, into: name)
  }

  mutating func update(with info: WindowInfo) {
    guard let window = windows[info.id] else { return }
    windows[info.id]?.title = info.title
    if window.isNativeFullscreen != info.isFullscreen {
      windows[info.id]?.isNativeFullscreen = info.isFullscreen
      windows[info.id]?.request.placement = nil
    }
    setMinimized(info.id, info.isMinimized)
  }

  mutating func setMinimized(_ id: WindowID, _ isMinimized: Bool) {
    guard let window = windows[id], window.isMinimized != isMinimized else { return }
    windows[id]?.isMinimized = isMinimized
    windows[id]?.request.placement = nil
    if !isMinimized, !isVisible(window.workspace) {
      reassign(id, to: focusedWorkspace)
    }
  }

  mutating func insert(
    _ id: WindowID, into name: WorkspaceName, beside neighbor: WindowID? = nil,
    side: InsertionSide? = nil
  ) {
    guard let window = windows[id], workspaces[name] != nil else { return }
    windows[id]?.workspace = name
    switch window.kind {
    case .floating: workspaces[name]?.floating.append(id)
    case .tiling: insertTile(id, into: name, beside: neighbor, side: side)
    }
    workspaces[name]?.recentWindows.append(id)
  }

  mutating func detach(_ id: WindowID) {
    guard let name = windows[id]?.workspace else { return }
    workspaces[name]?.forget(id)
    let context = layoutContext(for: name)
    workspaces[name]?.engine.remove(id, context: context)
  }

  mutating func removeWindow(_ id: WindowID) {
    detach(id)
    windows[id] = nil
    forgetPendingRestoration { $0.id == id }
    if focusTracking.requested == id {
      focusTracking.requested = nil
    }
  }

  mutating func observe(_ frame: Rect, of id: WindowID, after revision: Revision) {
    guard let window = windows[id], revision >= window.request.revision else { return }
    windows[id]?.frame = frame
    guard isVisible(window.workspace), isLaidOut(id) else { return }
    switch window.kind {
    case .floating where workspaces[window.workspace]?.fullscreenWindow != id:
      windows[id]?.floatingFrame = frame
      windows[id]?.request.placement = .frame(frame)
      if !isMouseDown {
        moveFloatingWindowToItsMonitor(id)
      }
    case .floating, .tiling:
      if readiness.canManageWindows, isMouseDown, window.displacedFrom == nil,
        window.request.placement != .frame(frame)
      {
        windows[id]?.displacedFrom = window.frame
      }
    }
  }

  mutating func swapWindows(_ first: WindowID, _ second: WindowID, in name: WorkspaceName) {
    workspaces[name]?.engine.swap(first, second)
  }

  mutating func forgetRequests(where predicate: (Window) -> Bool) {
    for id in windows.keys where predicate(windows[id]!) {
      windows[id]?.request.placement = nil
    }
  }

  mutating func resynchronize(effects: inout [Effect]) {
    forgetRequests { _ in true }
    focusTracking.requested = nil
    for pid in apps.keys.sorted() {
      effects.append(.requestSnapshot(pid))
    }
  }

  mutating func finishConfigReload(errors: [String], effects: inout [Effect]) {
    configErrors = errors
    effects.append(.configReloaded(errors: errors))
    let result =
      errors.isEmpty ? CommandResult.success : .failure(errors.joined(separator: "\n"))
    for id in pendingConfigReplies {
      effects.append(.reply(id, result))
    }
    pendingConfigReplies = []
  }

  mutating func load(_ newConfig: Config, effects: inout [Effect]) {
    let previous = config
    let configuredLayouts = sortedWorkspaceNames().map { ($0, configuredLayout(of: $0)) }
    config = newConfig
    for (name, layout) in configuredLayouts {
      followConfig(name, configuredLayout: layout, settings: previous.layout)
    }
    if !config.modes.contains(where: { $0.name == mode }) {
      mode = Config.mainMode
    }
    if !hasLoadedConfig || previous.modes != config.modes {
      effects.append(.registerHotkeys(activeBindings.map(\.hotkey)))
    }
    for name in config.persistentWorkspaces {
      ensureWorkspace(name)
    }
    for settings in config.workspaces where !isVisible(settings.name) {
      if workspaces[settings.name] != nil, let monitor = settings.monitor?.resolve(in: monitors) {
        relocate(settings.name, to: monitor.id, rehoming: true)
      }
    }
    if !hasLoadedConfig {
      hasLoadedConfig = true
      for command in config.startupCommands {
        _ = run([command], window: nil, effects: &effects)
      }
    }
  }

  mutating func followConfig(
    _ name: WorkspaceName, configuredLayout layout: LayoutKind, settings previous: LayoutSettings
  ) {
    let configured = configuredLayout(of: name)
    if configured != layout {
      switchLayout(of: name, to: configured)
    }
    let context = layoutContext(for: name)
    workspaces[name]?.engine.follow(previous, context: context)
  }
}

extension WindowInfo {
  fileprivate func revealed(isAppHidden: Bool) -> WindowInfo {
    guard subrole == "AXDialog", isMinimized || isAppHidden else { return self }
    var info = self
    info.subrole = "AXStandardWindow"
    return info
  }
}

private func distance(from point: Point, to rect: Rect) -> Double {
  let dx = max(rect.minX - point.x, 0, point.x - rect.maxX)
  let dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
  return dx * dx + dy * dy
}
