public struct SavedSession: Hashable, Sendable, Codable {
  struct WindowEntry: Hashable, Sendable, Codable {
    var id: WindowID
    var pid: ProcessID
    var workspace: WorkspaceName
    var isFloating: Bool
    var floatingFrame: Rect
  }

  struct WorkspaceEntry: Hashable, Sendable, Codable {
    var name: WorkspaceName
    var configuredLayout: LayoutKind
    var layout: WorkspaceLayout
    var floating: [WindowID]
    var recentWindows: [WindowID]
    var monitor: MonitorID?
    var homeMonitor: MonitorID?
  }

  var windows: [WindowEntry]
  var workspaces: [WorkspaceEntry]
  var configuredSettings: LayoutSettings
  var visibleWorkspaces: [MonitorID: WorkspaceName]
  var focusedWorkspace: WorkspaceName
  var previousWorkspace: WorkspaceName?
}

struct Restoration: Hashable, Sendable {
  var pending: [WindowID: SavedSession.WindowEntry]
  var templates: [WorkspaceName: SavedSession.WorkspaceEntry]
  var configuredSettings: LayoutSettings
}

extension CoreState {
  public var savedSession: SavedSession? {
    guard restoration == nil else { return nil }
    return SavedSession(
      windows: windows.keys.sorted().compactMap { id in
        windows[id].map {
          SavedSession.WindowEntry(
            id: id, pid: $0.pid, workspace: $0.workspace, isFloating: $0.kind == .floating,
            floatingFrame: $0.floatingFrame)
        }
      },
      workspaces: sortedWorkspaceNames().compactMap { name in
        workspaces[name].flatMap { space in
          space.isEmpty
            ? nil
            : SavedSession.WorkspaceEntry(
              name: name, configuredLayout: configuredLayout(of: name), layout: space.layout,
              floating: space.floating,
              recentWindows: space.recentWindows, monitor: space.monitor,
              homeMonitor: space.homeMonitor)
        }
      },
      configuredSettings: config.layout,
      visibleWorkspaces: visibleWorkspaces,
      focusedWorkspace: focusedWorkspace,
      previousWorkspace: previousWorkspace
    )
  }

  mutating func restore(_ session: SavedSession) {
    let pending = session.windows.filter { apps[$0.pid] != nil }
    guard !pending.isEmpty else { return }
    restoration = Restoration(
      pending: Dictionary(pending.map { ($0.id, $0) }) { first, _ in first },
      templates: Dictionary(session.workspaces.map { ($0.name, $0) }) { first, _ in first },
      configuredSettings: session.configuredSettings
    )
    let shown = session.visibleWorkspaces.sorted { $0.key.rawValue < $1.key.rawValue }
    for (monitor, name) in shown
    where self.monitor(withID: monitor) != nil
      && (visibleWorkspaces[monitor] == name || !visibleWorkspaces.values.contains(name))
    {
      prepareRestoredWorkspace(name)
      relocate(name, to: monitor, rehoming: false)
      display(name, on: monitor)
    }
    if isVisible(session.focusedWorkspace) {
      focusWorkspace(session.focusedWorkspace)
      previousWorkspace = session.previousWorkspace
    }
    for id in windows.keys.sorted() {
      guard let pid = windows[id]?.pid, let saved = pendingPlacement(of: id, pid: pid) else {
        continue
      }
      detach(id)
      ledger.forget(id)
      settle(id, as: saved)
    }
  }

  func pendingPlacement(of id: WindowID, pid: ProcessID) -> SavedSession.WindowEntry? {
    guard let saved = restoration?.pending[id], saved.pid == pid else { return nil }
    return saved
  }

  mutating func settle(_ id: WindowID, as saved: SavedSession.WindowEntry) {
    prepareRestoredWorkspace(saved.workspace)
    windows[id]?.kind = saved.isFloating ? .floating : .tiling
    windows[id]?.floatingFrame = saved.floatingFrame
    insert(id, into: saved.workspace)
    applyRestoredLayout(of: saved.workspace)
    forgetPendingRestoration { $0.id == id }
  }

  mutating func forgetPendingRestoration(where predicate: (SavedSession.WindowEntry) -> Bool) {
    guard var restoration else { return }
    restoration.pending = restoration.pending.filter { !predicate($0.value) }
    self.restoration = restoration.pending.isEmpty ? nil : restoration
  }

  private mutating func prepareRestoredWorkspace(_ name: WorkspaceName) {
    guard workspaces[name] == nil else { return }
    let template = restoration?.templates[name]
    ensureWorkspace(name, preferring: template?.monitor)
    if let home = template?.homeMonitor, monitor(withID: home) != nil {
      workspaces[name]?.homeMonitor = home
    }
    returnHome(name)
  }

  private mutating func applyRestoredLayout(of name: WorkspaceName) {
    guard let restoration, let template = restoration.templates[name],
      let space = workspaces[name]
    else { return }
    let engine = template.layout.engine.pruned(keeping: Set(space.engine.windows))
    let restored = Set(engine.windows)
    let present = Set(space.windows)
    let floating = template.floating.filter { space.floating.contains($0) }
    let recent = template.recentWindows.filter(present.contains)
    workspaces[name]?.engine = engine
    workspaces[name]?.floating = floating + space.floating.filter { !floating.contains($0) }
    workspaces[name]?.recentWindows = recent + space.recentWindows.filter { !recent.contains($0) }
    for id in space.engine.windows where !restored.contains(id) {
      insertTile(id, into: name, beside: nil, side: nil)
    }
    followConfig(
      name, configuredLayout: template.configuredLayout, settings: restoration.configuredSettings)
  }
}
