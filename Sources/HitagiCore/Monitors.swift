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
    ledger.forgetAll()
  }
}
