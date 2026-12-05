public struct SavedLayout: Hashable, Sendable, Codable {
  struct WindowEntry: Hashable, Sendable, Codable {
    var id: WindowID
    var pid: ProcessID
    var workspace: String
    var isFloating: Bool
    var floatingFrame: Rect
  }

  struct WorkspaceEntry: Hashable, Sendable, Codable {
    var name: String
    var layout: LayoutKind
    var configuredLayout: LayoutKind
    var masterPosition: MasterPosition
    var masterOrientation: Orientation?
    var masterCount: Int?
    var root: Container
    var floating: [WindowID]
    var recentWindows: [WindowID]
    var monitor: MonitorID?
    var homeMonitor: MonitorID?
  }

  var windows: [WindowEntry]
  var workspaces: [WorkspaceEntry]
  var configuredMaster: LayoutSettings.Master
  var visibleWorkspaces: [MonitorID: String]
  var focusedWorkspace: String
  var previousWorkspace: String?
}

struct Restoration: Hashable, Sendable {
  var pending: [WindowID: SavedLayout.WindowEntry]
  var templates: [String: SavedLayout.WorkspaceEntry]
  var configuredMaster: LayoutSettings.Master
}

extension CoreState {
  public var savedLayout: SavedLayout? {
    guard restoration == nil else { return nil }
    return SavedLayout(
      windows: windows.keys.sorted().compactMap { id in
        windows[id].map {
          SavedLayout.WindowEntry(
            id: id, pid: $0.pid, workspace: $0.workspace, isFloating: $0.kind == .floating,
            floatingFrame: $0.floatingFrame)
        }
      },
      workspaces: sortedWorkspaceNames().compactMap { name in
        workspaces[name].flatMap { space in
          space.isEmpty
            ? nil
            : SavedLayout.WorkspaceEntry(
              name: name, layout: space.layout, configuredLayout: configuredLayout(of: name),
              masterPosition: space.masterPosition,
              masterOrientation: space.masterOrientation, masterCount: space.masterCount,
              root: space.root, floating: space.floating,
              recentWindows: space.recentWindows, monitor: space.monitor,
              homeMonitor: space.homeMonitor)
        }
      },
      configuredMaster: config.layout.master,
      visibleWorkspaces: visibleWorkspaces,
      focusedWorkspace: focusedWorkspace,
      previousWorkspace: previousWorkspace
    )
  }

  mutating func restore(_ layout: SavedLayout) {
    let pending = layout.windows.filter { apps[$0.pid] != nil }
    guard !pending.isEmpty else { return }
    restoration = Restoration(
      pending: Dictionary(pending.map { ($0.id, $0) }) { first, _ in first },
      templates: Dictionary(layout.workspaces.map { ($0.name, $0) }) { first, _ in first },
      configuredMaster: layout.configuredMaster
    )
    let shown = layout.visibleWorkspaces.sorted { $0.key.rawValue < $1.key.rawValue }
    for (monitor, name) in shown
    where self.monitor(withID: monitor) != nil
      && (visibleWorkspaces[monitor] == name || !visibleWorkspaces.values.contains(name))
    {
      prepareRestoredWorkspace(name)
      relocate(name, to: monitor, rehoming: false)
      visibleWorkspaces[monitor] = name
    }
    if isVisible(layout.focusedWorkspace) {
      focusWorkspace(layout.focusedWorkspace)
      previousWorkspace = layout.previousWorkspace
    }
    for id in windows.keys.sorted() {
      guard let pid = windows[id]?.pid, let saved = pendingPlacement(of: id, pid: pid) else {
        continue
      }
      detach(id)
      windows[id]?.requested = nil
      settle(id, as: saved)
    }
  }

  func pendingPlacement(of id: WindowID, pid: ProcessID) -> SavedLayout.WindowEntry? {
    guard let saved = restoration?.pending[id], saved.pid == pid else { return nil }
    return saved
  }

  mutating func settle(_ id: WindowID, as saved: SavedLayout.WindowEntry) {
    prepareRestoredWorkspace(saved.workspace)
    windows[id]?.kind = saved.isFloating ? .floating : .tiling
    windows[id]?.floatingFrame = saved.floatingFrame
    insert(id, into: saved.workspace)
    applyRestoredTree(of: saved.workspace)
    forgetPendingRestoration { $0.id == id }
  }

  mutating func forgetPendingRestoration(where predicate: (SavedLayout.WindowEntry) -> Bool) {
    guard var restoration else { return }
    restoration.pending = restoration.pending.filter { !predicate($0.value) }
    self.restoration = restoration.pending.isEmpty ? nil : restoration
  }

  private mutating func prepareRestoredWorkspace(_ name: String) {
    guard workspaces[name] == nil else { return }
    let template = restoration?.templates[name]
    ensureWorkspace(name, preferring: template?.monitor)
    if let home = template?.homeMonitor, monitor(withID: home) != nil {
      workspaces[name]?.homeMonitor = home
    }
  }

  private mutating func applyRestoredTree(of name: String) {
    guard let restoration, let template = restoration.templates[name],
      let space = workspaces[name]
    else { return }
    let root = template.root.pruned(keeping: Set(space.root.windows))
    let restored = Set(root.windows)
    let present = Set(space.windows)
    let floating = template.floating.filter { space.floating.contains($0) }
    let recent = template.recentWindows.filter(present.contains)
    workspaces[name]?.layout = template.layout
    workspaces[name]?.masterPosition = template.masterPosition
    workspaces[name]?.masterOrientation = template.masterOrientation
    workspaces[name]?.masterCount = template.masterCount
    workspaces[name]?.root = root
    workspaces[name]?.floating = floating + space.floating.filter { !floating.contains($0) }
    workspaces[name]?.recentWindows = recent + space.recentWindows.filter { !recent.contains($0) }
    for id in space.root.windows where !restored.contains(id) {
      insertTile(id, into: name, beside: nil, before: nil)
    }
    followConfig(
      name, configuredLayout: template.configuredLayout, master: restoration.configuredMaster)
  }
}
