extension CoreState {
  mutating func reconcile() -> [Effect] {
    guard readiness.canManageWindows else {
      presentation = Presentation(status: status, focusedWindow: focusedWindow)
      return []
    }
    var effects: [Effect] = []
    var arranged: [WorkspaceName: Arrangement] = [:]
    if !isAwaitingMonitors {
      for name in visibleWorkspaces.values where isVisible(name) {
        arranged[name] = arrangement(of: name)
      }
      effects += request(changedPlacements(arranged: arranged))
    }
    let target = focusedWindow
    if let target, ledger.focus.needsRequest(for: target), let pid = windows[target]?.pid {
      ledger.focus.noteRequest(at: revision, awaitingAnswer: true)
      effects.append(.app(pid, .focus(target, revision)))
    } else if target == nil, let previous = ledger.focus.target, needsFocusRelease(after: previous)
    {
      ledger.focus.noteRequest(at: revision, awaitingAnswer: false)
      effects.append(.releaseFocus(revision))
    }
    if let target {
      ledger.focus.noteTarget(target)
    } else {
      ledger.focus.forgetTarget()
      if workspaces[focusedWorkspace]?.isEmpty == true {
        ledger.focus.forgetRequest()
      }
    }
    presentation = Presentation(
      status: status(arranged: arranged), focusedWindow: target,
      covers: parkingCovers(arranged),
      tabBars: tabBars(arranged), selection: selectionOutline(arranged))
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
      guard let window = windows[id], ledger.placement(of: id) != placement else { continue }
      ledger.request(placement, for: id, at: revision)
      switch placement {
      case .frame(let frame): windows[id]?.frame = frame
      case .hidden(let origin): windows[id]?.frame = Rect(origin: origin, size: window.frame.size)
      }
      effects.append(.app(window.pid, .place(id, placement, revision)))
    }
    return effects
  }

  private func changedPlacements(
    revealingAll: Bool = false, arranged: [WorkspaceName: Arrangement] = [:]
  ) -> [(WindowID, Placement)] {
    var placed: [WindowID: Rect] = [:]
    var hiddenOn: [WorkspaceName: Monitor] = [:]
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
    for (id, frame) in placed where windows[id] != nil && ledger.placement(of: id) != .frame(frame)
    {
      changes.append((id, .frame(frame)))
    }
    for window in windows.values where placed[window.id] == nil && isLaidOut(window) {
      guard let monitor = hiddenOn[window.workspace] else { continue }
      let placement = Placement.hidden(window.frame.hiddenOrigin(on: monitor, among: monitors))
      if ledger.placement(of: window.id) != placement {
        changes.append((window.id, placement))
      }
    }
    return changes.sorted { $0.0 < $1.0 }
  }
}
