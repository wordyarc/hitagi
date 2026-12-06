extension CoreState {
  mutating func settleDisplacedWindows(droppedAt location: Point) {
    for id in windows.keys.sorted() {
      guard let window = windows[id], let origin = window.displacedFrom else { continue }
      windows[id]?.displacedFrom = nil
      if canManageWindows, window.kind == .tiling, case .frame(let laidOut)? = window.requested {
        let isResized =
          abs(window.frame.width - origin.width) >= 1
          || abs(window.frame.height - origin.height) >= 1
        if isResized {
          if workspaces[window.workspace]?.fullscreenWindow != id {
            let context = layoutContext(for: window.workspace)
            workspaces[window.workspace]?.tiling.resize(
              id, from: origin, to: window.frame, laidOutAt: laidOut, context: context)
          }
        } else if let name = visibleWorkspace(at: location), name != window.workspace {
          drop(id, at: location, into: name)
        } else if let target = tile(at: location, in: window.workspace, excluding: id) {
          swapWindows(id, target, in: window.workspace)
        }
      }
      windows[id]?.requested = nil
    }
    for id in windows.keys.sorted() {
      moveFloatingWindowToItsMonitor(id)
    }
  }

  mutating func moveFloatingWindowToItsMonitor(_ id: WindowID) {
    guard canManageWindows, let window = windows[id], window.kind == .floating, isLaidOut(id),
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
    guard canManageWindows,
      let monitor = monitors.first(where: { $0.visibleFrame.contains(location) }),
      let name = visibleWorkspaces[monitor.id], name != focusedWorkspace, frames(of: name).isEmpty
    else { return }
    focusWorkspace(name)
    focusTarget = nil
  }

  private func visibleWorkspace(at location: Point) -> String? {
    monitors.first { $0.frame.contains(location) }.flatMap { visibleWorkspaces[$0.id] }
  }

  private mutating func drop(_ id: WindowID, at location: Point, into name: String) {
    let target = tile(at: location, in: name, excluding: id)
    let before = target.flatMap { target -> Bool? in
      guard let frame = frames(of: name)[target],
        let axis = workspaces[name]?.tiling.dropAxis(
          beside: target, frame: frame, context: layoutContext(for: name))
      else { return nil }
      return location.coordinate(along: axis) < frame.middle(along: axis)
    }
    detach(id)
    insert(id, into: name, beside: target, before: before)
    focus(id)
  }

  private func tile(at location: Point, in workspace: String, excluding id: WindowID) -> WindowID? {
    frames(of: workspace).sorted { $0.key < $1.key }.first { other, frame in
      other != id && frame.contains(location)
        && workspaces[workspace]?.tiling.contains(other) == true
    }?.key
  }
}
