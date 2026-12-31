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
      for window in windows.values where window.pid == pid {
        ledger.forget(window.id)
      }
    case .appResponsivenessChanged(let pid, let isResponsive):
      apps[pid]?.isResponsive = isResponsive
      if isResponsive, ledger.focus.isAwaitingAnswer, let target = focusedWindow,
        windows[target]?.pid == pid
      {
        ledger.focus.forgetRequest()
      }
    case .appSnapshot(let pid, let infos, let unreadable):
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
        let present = Set(infos.map(\.id)).union(unreadable)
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
    case .windowReplaced(let id, let info):
      replaceWindow(id, with: info)
    case .windowFrameObserved(let id, let frame, let revision):
      observe(frame, of: id, after: revision)
    case .windowStrayed(let id, let revision):
      returnStray(id, after: revision)
    case .windowMinimizedChanged(let id, let isMinimized):
      setMinimized(id, isMinimized)
    case .windowNativeFullscreenChanged(let id, let isFullscreen):
      guard windows[id]?.isNativeFullscreen != isFullscreen else { return }
      windows[id]?.isNativeFullscreen = isFullscreen
      ledger.forget(id)
    case .windowTitleChanged(let id, let title):
      windows[id]?.title = title
    case .focusObserved(let pid, let id, let main, let revision):
      observeFocus(on: id, main: main, of: pid, after: revision)
    case .monitorsChanging:
      isAwaitingMonitors = true
    case .monitorsChanged(let monitors):
      isAwaitingMonitors = false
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
        redirectPendingFocus(clickedAt: location)
      } else {
        settleDisplacedWindows(droppedAt: location)
      }
    case .hotkeyPressed(let hotkey):
      restoration = nil
      guard let binding = activeBindings.first(where: { $0.hotkey == hotkey }) else { return }
      for command in binding.commands {
        do throws(CommandError) {
          try run(command, window: nil, effects: &effects)
        } catch {
          effects.append(.hotkeyFailed(hotkey, error))
        }
      }
    case .command(let request):
      restoration = nil
      let result: CommandResult
      do throws(CommandError) {
        try run(request.commands, window: request.window, effects: &effects)
        result = .success
      } catch {
        result = .failure(error)
      }
      if let id = request.id {
        if result == .success, request.commands.contains(.reloadConfig) {
          pendingConfigReplies.append(id)
        } else {
          effects.append(.reply(id, result))
        }
      }
    case .configLoaded(let loaded, let errors):
      load(loaded, effects: &effects)
      finishConfigReload(errors: errors, effects: &effects)
    case .configFailed(let error):
      if !hasLoadedConfig {
        load(config, effects: &effects)
      }
      finishConfigReload(errors: [error], effects: &effects)
    case .sessionRestored(let session):
      restore(session)
    case .terminationRequested:
      readiness.isTerminating = true
      effects += revealAll()
    }
  }

  func workspace(containing point: Point) -> WorkspaceName {
    let monitor =
      monitors.first { $0.frame.contains(point) }
      ?? monitors.min { $0.frame.squaredDistance(to: point) < $1.frame.squaredDistance(to: point) }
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
      ledger.assume(.frame(info.frame), for: info.id)
    }
    insert(info.id, into: name)
  }

  mutating func update(with info: WindowInfo) {
    guard let window = windows[info.id] else { return }
    windows[info.id]?.title = info.title
    if window.isNativeFullscreen != info.isNativeFullscreen {
      windows[info.id]?.isNativeFullscreen = info.isNativeFullscreen
      ledger.forget(info.id)
    }
    setMinimized(info.id, info.isMinimized)
  }

  mutating func setMinimized(_ id: WindowID, _ isMinimized: Bool) {
    guard let window = windows[id], window.isMinimized != isMinimized else { return }
    windows[id]?.isMinimized = isMinimized
    ledger.forget(id)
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
    ledger.remove(id)
    forgetPendingRestoration { $0.id == id }
  }

  mutating func replaceWindow(_ id: WindowID, with info: WindowInfo) {
    guard let window = windows[id], window.pid == info.pid else {
      if windows[info.id] == nil {
        adopt(info, into: focusedWorkspace)
      } else {
        update(with: info)
      }
      return
    }
    guard windows[info.id] == nil else {
      removeWindow(id)
      update(with: info)
      return
    }
    var replacement = Window(info: info, workspace: window.workspace, kind: window.kind)
    replacement.floatingFrame = window.floatingFrame
    windows[id] = nil
    windows[info.id] = replacement
    workspaces[window.workspace]?.replace(id, with: info.id)
    ledger.replace(id, with: info.id)
    if !isMouseDown, info.frame != window.frame {
      ledger.forget(info.id)
    }
    forgetPendingRestoration { $0.id == info.id }
  }

  mutating func observe(_ frame: Rect, of id: WindowID, after revision: Revision) {
    guard let window = windows[id], revision >= ledger.revision(of: id) else { return }
    windows[id]?.frame = frame
    guard isVisible(window.workspace), isLaidOut(id) else { return }
    switch window.kind {
    case .floating where workspaces[window.workspace]?.fullscreenWindow != id:
      windows[id]?.floatingFrame = frame
      ledger.assume(.frame(frame), for: id)
      if !isMouseDown {
        moveFloatingWindowToItsMonitor(id)
      }
    case .floating, .tiling:
      if readiness.canManageWindows, isMouseDown, ledger.placement(of: id) != .frame(frame) {
        ledger.noteDisplaced(id, from: window.frame)
      }
    }
  }

  mutating func observeFocus(
    on id: WindowID?, main: WindowID?, of pid: ProcessID, after revision: Revision
  ) {
    guard ledger.focus.accepts(observedAfter: revision) else { return }
    ledger.focus.noteAnswered()
    guard let id else {
      if let opener = ledger.focus.popupOpener, windows[opener]?.pid != pid {
        ledger.focus.forgetPopup()
      }
      return
    }
    guard let window = windows[id] else {
      let main = main.flatMap { windows[$0]?.id }
      ledger.focus.notePopup(
        openedFrom: main ?? ledger.focus.recent.last { windows[$0]?.pid == pid })
      return
    }
    if ledger.focus.popupOpener == id, readiness.canManageWindows, !window.isMinimized,
      !isVisible(window.workspace)
    {
      ledger.focus.noteTarget(id)
      return
    }
    setMinimized(id, false)
    ledger.focus.noteObserved(id)
    focus(id)
  }

  mutating func returnStray(_ id: WindowID, after revision: Revision) {
    guard readiness.canManageWindows, !isMouseDown, let window = windows[id],
      revision >= ledger.revision(of: id)
    else { return }
    let isFree =
      window.kind == .floating && isVisible(window.workspace)
      && workspaces[window.workspace]?.fullscreenWindow != id
    if !isFree {
      ledger.forget(id)
    }
  }

  mutating func swapWindows(_ first: WindowID, _ second: WindowID, in name: WorkspaceName) {
    workspaces[name]?.engine.swap(first, second)
  }

  mutating func resynchronize(effects: inout [Effect]) {
    ledger.forgetAll()
    ledger.focus.forgetRequest()
    for pid in apps.keys.sorted() {
      effects.append(.app(pid, .snapshot))
    }
  }

  mutating func finishConfigReload(errors: [ConfigError], effects: inout [Effect]) {
    configErrors = errors
    effects.append(.configReloaded(errors: errors))
    let result = errors.isEmpty ? CommandResult.success : .failure(.configErrors(errors))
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
      mode = .main
    }
    for name in config.persistentWorkspaces {
      ensureWorkspace(name)
    }
    followAssignments()
    for settings in config.workspaces {
      returnHome(settings.name)
    }
    if !hasLoadedConfig {
      hasLoadedConfig = true
      for command in config.startupCommands {
        try? run(command, window: nil, effects: &effects)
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
