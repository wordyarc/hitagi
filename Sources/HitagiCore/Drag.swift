extension CoreState {
  mutating func settleDisplacedWindows(droppedAt location: Point) {
    for (id, origin) in ledger.takeDisplaced() {
      guard let window = windows[id] else { continue }
      if readiness.canManageWindows, window.kind == .tiling,
        case .frame(let laidOut)? = ledger.placement(of: id)
      {
        let isResized =
          abs(window.frame.width - origin.width) >= 1
          || abs(window.frame.height - origin.height) >= 1
        if isResized {
          if workspaces[window.workspace]?.fullscreenWindow != id {
            let context = layoutContext(for: window.workspace)
            workspaces[window.workspace]?.engine.resize(
              id, from: origin, to: window.frame, laidOutAt: laidOut, context: context)
          }
        } else if let name = visibleWorkspace(at: location), name != window.workspace {
          drop(id, at: location, into: name)
        } else if let target = tile(at: location, in: window.workspace, excluding: id) {
          swapWindows(id, target, in: window.workspace)
        }
      }
      ledger.forget(id)
    }
    for id in windows.keys.sorted() {
      moveFloatingWindowToItsMonitor(id)
    }
  }

  mutating func moveFloatingWindowToItsMonitor(_ id: WindowID) {
    guard readiness.canManageWindows, let window = windows[id], window.kind == .floating,
      isLaidOut(id),
      isVisible(window.workspace), workspaces[window.workspace]?.fullscreenWindow != id,
      let name = visibleWorkspace(at: window.floatingFrame.center), name != window.workspace
    else { return }
    let isFocused = focusedWindow == id
    detach(id)
    insert(id, into: name)
    if isFocused {
      focus(id)
    }
  }

  mutating func focusEmptyMonitor(clickedAt location: Point) {
    guard readiness.canManageWindows,
      let monitor = monitors.first(where: { $0.visibleFrame.contains(location) }),
      let name = visibleWorkspaces[monitor.id], name != focusedWorkspace, frames(of: name).isEmpty
    else { return }
    focusWorkspace(name)
    ledger.focus.forgetTarget()
  }

  mutating func redirectPendingFocus(clickedAt location: Point) {
    guard readiness.canManageWindows, !isAwaitingMonitors, ledger.focus.isAwaitingAnswer,
      let clicked = onlyWindow(at: location)
    else { return }
    focus(clicked)
  }

  private func onlyWindow(at location: Point) -> WindowID? {
    guard let name = visibleWorkspace(at: location) else { return nil }
    let windows = frames(of: name).filter { $0.value.contains(location) }
    return windows.count == 1 ? windows.first?.key : nil
  }

  private func visibleWorkspace(at location: Point) -> WorkspaceName? {
    monitors.first { $0.frame.contains(location) }.flatMap { visibleWorkspaces[$0.id] }
  }

  private mutating func drop(_ id: WindowID, at location: Point, into name: WorkspaceName) {
    let target = tile(at: location, in: name, excluding: id)
    let side = target.flatMap { insertionSide(at: location, beside: $0, in: name) }
    detach(id)
    insert(id, into: name, beside: target, side: side)
    focus(id)
  }

  func insertionSide(at location: Point, beside target: WindowID, in name: WorkspaceName)
    -> InsertionSide?
  {
    guard let frame = frames(of: name)[target],
      let axis = workspaces[name]?.engine.dropAxis(
        beside: target, frame: frame, context: layoutContext(for: name))
    else { return nil }
    return location.coordinate(along: axis) < frame.middle(along: axis) ? .before : .after
  }

  private func tile(at location: Point, in workspace: WorkspaceName, excluding id: WindowID)
    -> WindowID?
  {
    frames(of: workspace).sorted { $0.key < $1.key }.first { other, frame in
      other != id && frame.contains(location)
        && workspaces[workspace]?.engine.contains(other) == true
    }?.key
  }
}
