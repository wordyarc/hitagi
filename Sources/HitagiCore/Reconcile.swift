extension CoreState {
  mutating func updateMonitors(_ newMonitors: [Monitor]) {
    let previousMonitors = monitors
    monitors = newMonitors.sorted {
      ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY)
    }
    let connected = Set(monitors.map(\.id))
    let fallback = (monitors.first(where: \.isMain) ?? monitors.first)?.id
    for (monitor, name) in visibleWorkspaces where !connected.contains(monitor) {
      detachedVisibleWorkspaces[monitor] = name
      visibleWorkspaces[monitor] = nil
    }
    for name in sortedWorkspaceNames() {
      guard let space = workspaces[name] else { continue }
      if let home = space.homeMonitor, connected.contains(home) {
        if space.monitor != home, !visibleWorkspaces.values.contains(name) {
          relocate(name, to: home, rehoming: false, previousMonitors: previousMonitors)
        } else {
          relocate(name, to: space.monitor, rehoming: false, previousMonitors: previousMonitors)
        }
      } else if let monitor = space.monitor, connected.contains(monitor) {
        relocate(name, to: monitor, rehoming: false, previousMonitors: previousMonitors)
      } else {
        relocate(
          name, to: fallback, rehoming: space.homeMonitor == nil, previousMonitors: previousMonitors
        )
      }
    }
    for monitor in monitors where visibleWorkspaces[monitor.id] == nil {
      if let name = detachedVisibleWorkspaces.removeValue(forKey: monitor.id),
        workspaces[name]?.monitor == monitor.id, !visibleWorkspaces.values.contains(name)
      {
        visibleWorkspaces[monitor.id] = name
      }
    }
    for monitor in monitors where visibleWorkspaces[monitor.id] == nil {
      let name = replacementWorkspace(for: monitor.id)
      ensureWorkspace(name, preferring: monitor.id)
      relocate(name, to: monitor.id, rehoming: workspaces[name]?.homeMonitor == nil)
      visibleWorkspaces[monitor.id] = name
    }
    if !isVisible(focusedWorkspace) {
      let monitor = workspaces[focusedWorkspace]?.monitor ?? fallback
      if let name = monitor.flatMap({ visibleWorkspaces[$0] }) {
        focusWorkspace(name)
      }
    }
    forgetRequests { _ in true }
  }

  mutating func reconcile() -> [Effect] {
    var effects: [Effect] = []
    if canManageWindows {
      effects += request(placements(revealingAll: false))
      let target = focusedWindow
      if let target, target != requestedFocus, let pid = windows[target]?.pid {
        pendingFocusRevision = revision
        effects.append(.focus(target, pid, revision))
      } else if target == nil, let previous = focusTarget, needsFocusRelease(after: previous) {
        pendingFocusRevision = revision
        effects.append(.releaseFocus(revision))
      }
      if target != nil || workspaces[focusedWorkspace]?.isEmpty == true {
        requestedFocus = target
      }
      focusTarget = target
    }
    let covers = parkingCovers()
    if announcedCovers != covers {
      announcedCovers = covers
      effects.append(.coverParkedWindows(covers))
    }
    let bars = tabBars()
    if announcedTabBars != bars {
      announcedTabBars = bars
      effects.append(.showTabBars(bars))
    }
    let selection = selectionOutline()
    if announcedSelection != selection {
      announcedSelection = selection
      effects.append(.outlineSelection(selection))
    }
    if announcedWorkspace != focusedWorkspace {
      announcedWorkspace = focusedWorkspace
      effects.append(.broadcast(.workspaceFocused(focusedWorkspace)))
    }
    if announcedWindow != focusedWindow {
      announcedWindow = focusedWindow
      effects.append(.broadcast(.windowFocused(focusedWindow)))
    }
    return effects
  }

  private func needsFocusRelease(after previous: WindowID) -> Bool {
    guard let window = windows[previous], apps[window.pid]?.isHidden != true else { return true }
    return isFocusable(previous) && !isVisible(window.workspace)
  }

  mutating func revealAll() -> [Effect] {
    request(placements(revealingAll: true))
  }

  private mutating func request(_ placements: [WindowID: Placement]) -> [Effect] {
    var effects: [Effect] = []
    for id in windows.keys.sorted() {
      guard let placement = placements[id], let window = windows[id],
        window.requested != placement
      else { continue }
      windows[id]?.requested = placement
      windows[id]?.requestedRevision = revision
      switch placement {
      case .frame(let frame): windows[id]?.frame = frame
      case .hidden(let origin): windows[id]?.frame = Rect(origin: origin, size: window.frame.size)
      }
      effects.append(.place(id, window.pid, placement, revision))
    }
    return effects
  }

  func parkingCovers() -> [ParkingCover] {
    guard canManageWindows else { return [] }
    return monitors.flatMap { monitor -> [ParkingCover] in
      guard let name = visibleWorkspaces[monitor.id] else { return [] }
      let parked = parkedFrames(of: name)
      return [Direction.left, .right].compactMap { side in
        let edge = side == .left ? monitor.frame.minX : monitor.frame.maxX - 1
        let slivers = parked.filter { _, frame in
          frame.minX < edge + 1 && frame.maxX > edge
            && (frame.minX < monitor.frame.minX || frame.maxX > monitor.frame.maxX)
        }
        guard let top = slivers.values.map(\.minY).min(),
          let bottom = slivers.values.map(\.maxY).max()
        else { return nil }
        return ParkingCover(
          monitor: monitor.id, side: side,
          frame: Rect(x: edge, y: top, width: 1, height: bottom - top),
          windows: slivers.keys.sorted())
      }
    }
  }

  func tabBars() -> [TabBar] {
    guard canManageWindows else { return [] }
    return sortedWorkspaceNames().filter(isVisible).flatMap { name -> [TabBar] in
      guard let space = workspaces[name], space.fullscreenWindow.map(isLaidOut) != true else {
        return []
      }
      return space.tiling.tabStrips(layoutContext(for: name)).map { strip in
        TabBar(
          frame: strip.frame,
          orientation: strip.orientation,
          tabs: strip.windows.enumerated().map { index, id in
            TabBar.Tab(window: id, title: tabTitle(of: id), isActive: index == strip.active)
          })
      }
    }
  }

  func selectionOutline() -> SelectionOutline? {
    guard canManageWindows, let space = workspaces[focusedWorkspace], isVisible(focusedWorkspace),
      space.fullscreenWindow.map(isLaidOut) != true
    else { return nil }
    return space.tiling.selectedFrame(layoutContext(for: focusedWorkspace))
  }

  private func tabTitle(of id: WindowID) -> String {
    guard let window = windows[id] else { return "" }
    return window.title.isEmpty ? apps[window.pid]?.name ?? "" : window.title
  }

  func placements(revealingAll: Bool) -> [WindowID: Placement] {
    var placements: [WindowID: Placement] = [:]
    for name in sortedWorkspaceNames() {
      guard let space = workspaces[name], let monitor = monitor(of: name) else { continue }
      var placed: [WindowID: Rect] = [:]
      if revealingAll {
        placed = frames(of: name, revealing: true)
      } else if isVisible(name) {
        placed = parkedFrames(of: name).merging(frames(of: name)) { _, shown in shown }
      }
      for (id, frame) in placed {
        placements[id] = .frame(frame)
      }
      for id in space.windows where placed[id] == nil && isLaidOut(id) {
        guard let window = windows[id] else { continue }
        placements[id] = .hidden(window.frame.hiddenOrigin(on: monitor, among: monitors))
      }
    }
    return placements
  }
}
