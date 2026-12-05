import Foundation

public struct CoreState: Equatable, Sendable {
  public internal(set) var config: Config
  public internal(set) var monitors: [Monitor] = []
  public internal(set) var workspaces: [String: Workspace] = [:]
  public internal(set) var windows: [WindowID: Window] = [:]
  public internal(set) var apps: [ProcessID: App] = [:]
  public internal(set) var visibleWorkspaces: [MonitorID: String] = [:]
  public internal(set) var focusedWorkspace: String
  public internal(set) var previousWorkspace: String?
  public internal(set) var mode = Config.mainMode
  public internal(set) var revision = Revision.initial
  public internal(set) var isEnabled = true
  public internal(set) var isSessionActive = true
  public internal(set) var isAccessibilityGranted = true
  public internal(set) var isSecureInputEnabled = false
  public internal(set) var isTerminating = false
  public internal(set) var configError: String?
  var hasLoadedConfig = false
  var pendingConfigReplies: [RequestID] = []
  var isMouseDown = false
  var requestedFocus: WindowID?
  var focusTarget: WindowID?
  var pendingFocusRevision = Revision.initial
  var detachedVisibleWorkspaces: [MonitorID: String] = [:]
  var announcedWorkspace: String?
  var announcedWindow: WindowID?
  var announcedStackBars: [StackBar] = []
  var restoration: Restoration?

  public init(config: Config = .default) {
    self.config = config
    focusedWorkspace = config.persistentWorkspaces.first ?? "1"
    for name in config.persistentWorkspaces + [focusedWorkspace] {
      ensureWorkspace(name)
    }
  }

  public var canManageWindows: Bool {
    isEnabled && isSessionActive && isAccessibilityGranted && !isTerminating
  }

  public var status: Status {
    Status(
      workspace: focusedWorkspace,
      monitors: monitors.map { monitor in
        MonitorStatus(
          name: monitor.name,
          workspaces: sortedWorkspaceNames(on: monitor.id).map { name in
            WorkspaceStatus(
              name: name,
              apps: appNames(in: name),
              isVisible: visibleWorkspaces[monitor.id] == name,
              isFocused: name == focusedWorkspace
            )
          }
        )
      },
      mode: mode,
      isEnabled: isEnabled,
      isAccessibilityGranted: isAccessibilityGranted,
      isSecureInputEnabled: isSecureInputEnabled,
      configError: configError
    )
  }

  private func appNames(in name: String) -> [String] {
    guard let space = workspaces[name] else { return [] }
    let present = Set(space.windows)
    let ordered = space.recentWindows.filter(present.contains)
    let rest = space.windows.filter { !space.recentWindows.contains($0) }
    var seen: Set<String> = []
    return (ordered + rest).compactMap { id in
      guard let app = windows[id].flatMap({ apps[$0.pid] }) else { return nil }
      let name = app.name.isEmpty ? app.bundleID ?? "" : app.name
      return !name.isEmpty && seen.insert(name).inserted ? name : nil
    }
  }

  var activeBindings: [Keybinding] {
    let bindings = config.bindings(in: mode)
    return isEnabled ? bindings : bindings.filter { $0.commands.contains(where: \.isEnable) }
  }

  public var focusedWindow: WindowID? {
    workspaces[focusedWorkspace]?.recentWindows.first(where: isFocusable)
  }

  public var focusedMonitor: Monitor? {
    monitor(of: focusedWorkspace)
  }

  public func monitor(of workspace: String) -> Monitor? {
    workspaces[workspace]?.monitor.flatMap(monitor(withID:))
  }

  public func isVisible(_ workspace: String) -> Bool {
    guard let monitor = workspaces[workspace]?.monitor else { return false }
    return visibleWorkspaces[monitor] == workspace
  }

  public func frames(of workspace: String) -> [WindowID: Rect] {
    guard let space = workspaces[workspace], let monitor = monitor(of: workspace) else {
      return [:]
    }
    var frames = space.root.frames(in: tilingArea(of: monitor), context: layoutContext(for: space))
    for id in space.floating where isLaidOut(id) {
      frames[id] = windows[id]?.floatingFrame
    }
    if let id = space.fullscreenWindow, isLaidOut(id) {
      frames[id] =
        space.fullscreenKeepsOuterGaps ? tilingArea(of: monitor) : monitor.visibleFrame.rounded()
    }
    return frames
  }

  var stackBars: [StackBar] {
    guard canManageWindows, config.accordionTabHeight > 0 else { return [] }
    return visibleWorkspaces.values.sorted().flatMap { name -> [StackBar] in
      guard let space = workspaces[name], let monitor = monitor(of: name),
        space.fullscreenWindow.map(isLaidOut) != true
      else { return [] }
      return space.root.arrangement(in: tilingArea(of: monitor), context: layoutContext(for: space))
        .stacks.map { stack in
          StackBar(
            frame: stack.frame,
            orientation: stack.orientation,
            tabs: stack.windows.enumerated().map { index, id in
              StackBar.Tab(window: id, title: tabTitle(of: id), isActive: index == stack.active)
            })
        }
    }
  }

  private func tabTitle(of id: WindowID) -> String {
    guard let window = windows[id] else { return "" }
    return window.title.isEmpty ? apps[window.pid]?.name ?? "" : window.title
  }

  func monitor(withID id: MonitorID) -> Monitor? {
    monitors.first { $0.id == id }
  }

  func isFocusable(_ id: WindowID) -> Bool {
    guard let window = windows[id] else { return false }
    return !window.isMinimized && apps[window.pid]?.isHidden != true
  }

  func isLaidOut(_ id: WindowID) -> Bool {
    isFocusable(id) && windows[id]?.isNativeFullscreen == false
  }

  func tilingArea(of monitor: Monitor) -> Rect {
    monitor.visibleFrame.inset(by: config.outerGaps).rounded()
  }

  func layoutContext(for workspace: Workspace) -> LayoutContext {
    LayoutContext(
      innerGap: config.innerGap,
      accordionPadding: config.accordionPadding,
      tabHeight: config.accordionTabHeight,
      tiled: Set(workspace.root.windows.filter(isLaidOut)),
      recency: Dictionary(
        workspace.recentWindows.enumerated().map { ($1, $0) },
        uniquingKeysWith: min
      )
    )
  }

  func sortedWorkspaceNames(on monitor: MonitorID? = nil) -> [String] {
    workspaces.values
      .filter { monitor == nil || $0.monitor == monitor }
      .map(\.name)
      .sorted { $0.compare($1, options: .numeric) == .orderedAscending }
  }

  mutating func ensureWorkspace(_ name: String, preferring preferred: MonitorID? = nil) {
    guard workspaces[name] == nil else { return }
    let assigned = config.workspaceAssignments.first { $0.workspace == name }?.monitor.resolve(
      in: monitors)
    let monitor =
      assigned ?? preferred.flatMap(monitor(withID:)) ?? focusedMonitor ?? monitors.first
    let orientation =
      config.defaultOrientation
      ?? monitor.map { $0.visibleFrame.width >= $0.visibleFrame.height ? .horizontal : .vertical }
      ?? .horizontal
    workspaces[name] = Workspace(
      name: name,
      orientation: orientation,
      layout: config.defaultLayout,
      monitor: monitor?.id
    )
  }

  mutating func normalize(_ workspace: String) {
    workspaces[workspace]?.root.normalize(
      flattening: config.flattensSingleChildContainers,
      alternatingOrientation: config.alternatesNestedOrientation
    )
  }

  mutating func show(_ name: String) {
    ensureWorkspace(name)
    guard let space = workspaces[name] else { return }
    let monitor = space.monitor.flatMap(monitor(withID:)) ?? focusedMonitor ?? monitors.first
    guard let monitor else { return }
    if space.monitor != monitor.id {
      relocate(name, to: monitor.id, rehoming: true)
    }
    visibleWorkspaces[monitor.id] = name
  }

  mutating func focusWorkspace(_ name: String) {
    ensureWorkspace(name)
    if name != focusedWorkspace {
      previousWorkspace = focusedWorkspace
      focusedWorkspace = name
    }
    show(name)
  }

  mutating func focus(_ id: WindowID) {
    guard let window = windows[id] else { return }
    focusWorkspace(window.workspace)
    workspaces[window.workspace]?.markRecent(id)
    if let fullscreen = workspaces[window.workspace]?.fullscreenWindow, fullscreen != id,
      window.kind == .tiling
    {
      workspaces[window.workspace]?.fullscreenWindow = nil
    }
  }

  mutating func relocate(
    _ name: String, to monitorID: MonitorID?, rehoming: Bool, previousMonitors: [Monitor]? = nil
  ) {
    guard let space = workspaces[name] else { return }
    let known = (previousMonitors ?? []) + monitors
    let source = space.monitor.flatMap { id in known.first { $0.id == id } }
    let target = monitorID.flatMap(monitor(withID:))
    if let source, let target, source.visibleFrame != target.visibleFrame {
      for id in space.floating {
        if let frame = windows[id]?.floatingFrame {
          windows[id]?.floatingFrame = frame.mapped(
            from: source.visibleFrame, to: target.visibleFrame)
        }
      }
    }
    workspaces[name]?.monitor = monitorID
    if rehoming {
      workspaces[name]?.homeMonitor = monitorID
    }
  }

  func freshWorkspaceName() -> String {
    var number = 1
    while workspaces[String(number)] != nil { number += 1 }
    return String(number)
  }

  func replacementWorkspace(for monitor: MonitorID) -> String {
    let visible = Set(visibleWorkspaces.values)
    return sortedWorkspaceNames(on: monitor).first { !visible.contains($0) } ?? freshWorkspaceName()
  }

  mutating func collectGarbage() {
    let visible = Set(visibleWorkspaces.values)
    let persistent = Set(config.persistentWorkspaces)
    workspaces = workspaces.filter { name, space in
      !space.isEmpty || visible.contains(name) || persistent.contains(name)
        || name == focusedWorkspace
    }
  }
}
