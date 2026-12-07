struct Detachment: Hashable, Sendable {
  var workspace: WorkspaceName
  var displaced: WorkspaceName?
}

extension CoreState {
  mutating func updateMonitors(_ newMonitors: [Monitor]) {
    let previousMonitors = monitors
    monitors = newMonitors.sorted {
      ($0.frame.minX, $0.frame.minY) < ($1.frame.minX, $1.frame.minY)
    }
    let connected = Set(monitors.map(\.id))
    let fallback = (monitors.first(where: \.isMain) ?? monitors.first)?.id
    if Set(previousMonitors.map(\.id)) != connected {
      followAssignments()
    }
    var evacuee: WorkspaceName?
    for (monitor, name) in visibleWorkspaces where !connected.contains(monitor) {
      detachments[monitor] = Detachment(workspace: name)
      visibleWorkspaces[monitor] = nil
      if name == focusedWorkspace {
        evacuee = name
      }
    }
    for name in sortedWorkspaceNames() {
      guard let space = workspaces[name] else { continue }
      if isVisible(name) {
        relocate(name, to: space.monitor, rehoming: false, previousMonitors: previousMonitors)
      } else if let assigned = assignedMonitor(of: name) {
        relocate(name, to: assigned, rehoming: true, previousMonitors: previousMonitors)
      } else if let home = space.homeMonitor, connected.contains(home) {
        relocate(name, to: home, rehoming: false, previousMonitors: previousMonitors)
      } else if let monitor = space.monitor, connected.contains(monitor) {
        relocate(name, to: monitor, rehoming: false, previousMonitors: previousMonitors)
      } else {
        relocate(
          name, to: fallback, rehoming: space.homeMonitor == nil, previousMonitors: previousMonitors
        )
      }
    }
    for monitor in monitors where visibleWorkspaces[monitor.id] == nil {
      reattach(monitor.id)
    }
    for monitor in monitors where visibleWorkspaces[monitor.id] == nil {
      let name = replacementWorkspace(for: monitor.id)
      ensureWorkspace(name, preferring: monitor.id)
      relocate(name, to: monitor.id, rehoming: workspaces[name]?.homeMonitor == nil)
      display(name, on: monitor.id)
    }
    if let evacuee, let monitor = workspaces[evacuee]?.monitor, connected.contains(monitor) {
      display(evacuee, on: monitor)
    }
    if !isVisible(focusedWorkspace) {
      let monitor = workspaces[focusedWorkspace]?.monitor ?? fallback
      if let name = monitor.flatMap({ visibleWorkspaces[$0] }) {
        focusWorkspace(name)
      }
    }
    ledger.forgetAll()
  }

  mutating func display(_ name: WorkspaceName, on monitor: MonitorID) {
    guard let displaced = visibleWorkspaces.updateValue(name, forKey: monitor), displaced != name
    else { return }
    for (departed, detachment) in detachments where detachment.workspace == name {
      detachments[departed]?.displaced = displaced
    }
    returnHome(displaced)
  }

  mutating func returnHome(_ name: WorkspaceName) {
    guard let space = workspaces[name], !isVisible(name) else { return }
    if let assigned = assignedMonitor(of: name) {
      relocate(name, to: assigned, rehoming: true)
    } else if let home = space.homeMonitor, home != space.monitor, monitor(withID: home) != nil {
      relocate(name, to: home, rehoming: false)
    }
  }

  func assignedMonitor(of name: WorkspaceName) -> MonitorID? {
    guard workspaces[name]?.ignoresAssignment != true else { return nil }
    return config.settings(of: name)?.monitor?.resolve(in: monitors)?.id
  }

  mutating func followAssignments() {
    for name in workspaces.keys {
      workspaces[name]?.ignoresAssignment = false
    }
  }

  private mutating func reattach(_ monitor: MonitorID) {
    guard let detachment = detachments.removeValue(forKey: monitor),
      let space = workspaces[detachment.workspace],
      (assignedMonitor(of: detachment.workspace) ?? space.homeMonitor) == monitor
    else { return }
    let name = detachment.workspace
    let host = isVisible(name) ? space.monitor : nil
    if let host {
      visibleWorkspaces[host] = nil
    }
    if space.monitor != monitor {
      relocate(name, to: monitor, rehoming: false)
    }
    display(name, on: monitor)
    if let host, let displaced = detachment.displaced, workspaces[displaced]?.monitor == host,
      !isVisible(displaced)
    {
      display(displaced, on: host)
    }
  }
}
