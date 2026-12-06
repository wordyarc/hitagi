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
    guard canManageWindows else {
      return announce(covers: [], bars: [], selection: nil) + announceFocus()
    }
    var effects: [Effect] = []
    var arranged: [String: Arrangement] = [:]
    for name in visibleWorkspaces.values where isVisible(name) {
      arranged[name] = arrangement(of: name)
    }
    effects += request(changedPlacements(arranged: arranged))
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
    effects += announce(
      covers: parkingCovers(arranged), bars: tabBars(arranged),
      selection: selectionOutline(arranged))
    return effects + announceFocus()
  }

  private mutating func announce(
    covers: [ParkingCover], bars: [TabBar], selection: SelectionOutline?
  ) -> [Effect] {
    var effects: [Effect] = []
    if announcedCovers != covers {
      announcedCovers = covers
      effects.append(.coverParkedWindows(covers))
    }
    if announcedTabBars != bars {
      announcedTabBars = bars
      effects.append(.showTabBars(bars))
    }
    if announcedSelection != selection {
      announcedSelection = selection
      effects.append(.outlineSelection(selection))
    }
    return effects
  }

  private mutating func announceFocus() -> [Effect] {
    var effects: [Effect] = []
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
    request(changedPlacements(revealingAll: true))
  }

  private mutating func request(_ placements: [(WindowID, Placement)]) -> [Effect] {
    var effects: [Effect] = []
    for (id, placement) in placements {
      guard let window = windows[id], window.requested != placement else { continue }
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

  private func parkingCovers(_ arranged: [String: Arrangement]) -> [ParkingCover] {
    monitors.flatMap { monitor -> [ParkingCover] in
      guard let name = visibleWorkspaces[monitor.id], let arrangement = arranged[name] else {
        return []
      }
      let parked = parkedFrames(of: name, arranged: arrangement)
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

  private func tabBars(_ arranged: [String: Arrangement]) -> [TabBar] {
    arranged.keys.sorted(by: Self.precedes).flatMap { name -> [TabBar] in
      guard let space = workspaces[name], let arrangement = arranged[name],
        space.fullscreenWindow.map(isLaidOut) != true
      else { return [] }
      return arrangement.tabStrips.map { strip in
        TabBar(
          frame: strip.frame,
          orientation: strip.orientation,
          tabs: strip.windows.enumerated().map { index, id in
            TabBar.Tab(window: id, title: tabTitle(of: id), isActive: index == strip.active)
          })
      }
    }
  }

  private func selectionOutline(_ arranged: [String: Arrangement]) -> SelectionOutline? {
    guard let space = workspaces[focusedWorkspace], space.selection != nil,
      let arrangement = arranged[focusedWorkspace], space.fullscreenWindow.map(isLaidOut) != true
    else { return nil }
    return space.tiling.selectedFrame(layoutContext(for: focusedWorkspace), in: arrangement)
  }

  private func tabTitle(of id: WindowID) -> String {
    guard let window = windows[id] else { return "" }
    return window.title.isEmpty ? apps[window.pid]?.name ?? "" : window.title
  }

  private func changedPlacements(
    revealingAll: Bool = false, arranged: [String: Arrangement] = [:]
  ) -> [(WindowID, Placement)] {
    var placed: [WindowID: Rect] = [:]
    var hiddenOn: [String: Monitor] = [:]
    for name in workspaces.keys {
      guard let monitor = monitor(of: name) else { continue }
      hiddenOn[name] = monitor
      if revealingAll {
        placed.merge(frames(of: name, revealing: true)) { _, frame in frame }
      } else if let arrangement = arranged[name] {
        let shown = frames(of: name, arranged: arrangement, revealing: false)
        placed.merge(parkedFrames(of: name, arranged: arrangement)) { _, frame in frame }
        placed.merge(shown) { _, frame in frame }
      }
    }
    var changes: [(WindowID, Placement)] = []
    for (id, frame) in placed where windows[id]?.requested != .frame(frame) {
      changes.append((id, .frame(frame)))
    }
    for window in windows.values where placed[window.id] == nil && isLaidOut(window) {
      guard let monitor = hiddenOn[window.workspace] else { continue }
      let placement = Placement.hidden(window.frame.hiddenOrigin(on: monitor, among: monitors))
      if window.requested != placement {
        changes.append((window.id, placement))
      }
    }
    return changes.sorted { $0.0 < $1.0 }
  }
}
