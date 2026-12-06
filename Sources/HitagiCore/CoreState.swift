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
  public internal(set) var configErrors: [String] = []
  var hasLoadedConfig = false
  var pendingConfigReplies: [RequestID] = []
  var isMouseDown = false
  var requestedFocus: WindowID?
  var focusTarget: WindowID?
  var pendingFocusRevision = Revision.initial
  var detachedVisibleWorkspaces: [MonitorID: String] = [:]
  var announcedWorkspace: String?
  var announcedWindow: WindowID?
  var announcedCovers: [ParkingCover] = []
  var announcedTabBars: [TabBar] = []
  var announcedSelection: SelectionOutline?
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
      mode: mode,
      isEnabled: isEnabled,
      isAccessibilityGranted: isAccessibilityGranted,
      isSecureInputEnabled: isSecureInputEnabled,
      configErrors: configErrors
    )
  }

  public var monitorStatuses: [MonitorStatus] {
    monitors.map { monitor in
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
    }
  }

  private func appNames(in name: String) -> [String] {
    guard let space = workspaces[name] else { return [] }
    let members = space.windows
    let present = Set(members)
    let recent = Set(space.recentWindows)
    let ordered = space.recentWindows.filter(present.contains)
    let rest = members.filter { !recent.contains($0) }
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
    frames(of: workspace, revealing: false)
  }

  func frames(of workspace: String, revealing: Bool) -> [WindowID: Rect] {
    frames(of: workspace, arranged: arrangement(of: workspace), revealing: revealing)
  }

  func frames(of workspace: String, arranged arrangement: Arrangement, revealing: Bool)
    -> [WindowID: Rect]
  {
    guard let space = workspaces[workspace], let monitor = monitor(of: workspace) else {
      return [:]
    }
    let area = tilingArea(of: monitor)
    var frames: [WindowID: Rect] = [:]
    for (id, frame) in arrangement.frames {
      if revealing {
        frames[id] = frame.centered(on: frame.center, within: area)
      } else if !frame.isBeside(area) {
        frames[id] = frame.placed(in: area, on: monitor, among: monitors)
      }
    }
    if revealing {
      frames.merge(arrangement.concealedFrames) { shown, _ in shown }
    }
    for id in space.floating where isLaidOut(id) {
      frames[id] = windows[id]?.floatingFrame
    }
    if let id = space.fullscreenWindow, isLaidOut(id) {
      frames[id] =
        space.fullscreenKeepsOuterGaps ? tilingArea(of: monitor) : monitor.visibleFrame.rounded()
    }
    return frames
  }

  func parkedFrames(of workspace: String, arranged arrangement: Arrangement) -> [WindowID: Rect] {
    guard let space = workspaces[workspace], let monitor = monitor(of: workspace) else {
      return [:]
    }
    let area = tilingArea(of: monitor)
    return arrangement.frames.filter {
      $0.key != space.fullscreenWindow && $0.value.isBeside(area)
    }.mapValues {
      $0.placed(in: area, on: monitor, among: monitors)
    }
  }

  func monitor(withID id: MonitorID) -> Monitor? {
    monitors.first { $0.id == id }
  }

  func isFocusable(_ id: WindowID) -> Bool {
    windows[id].map(isFocusable) ?? false
  }

  func isFocusable(_ window: Window) -> Bool {
    !window.isMinimized && apps[window.pid]?.isHidden != true
  }

  func isLaidOut(_ id: WindowID) -> Bool {
    windows[id].map(isLaidOut) ?? false
  }

  func isLaidOut(_ window: Window) -> Bool {
    isFocusable(window) && !window.isNativeFullscreen
  }

  func tilingArea(of monitor: Monitor) -> Rect {
    monitor.visibleFrame.inset(by: config.outerGaps).rounded()
  }

  func sortedWorkspaceNames(on monitor: MonitorID? = nil) -> [String] {
    workspaces.values
      .filter { monitor == nil || $0.monitor == monitor }
      .map(\.name)
      .sorted(by: Self.precedes)
  }

  static func precedes(_ name: String, _ other: String) -> Bool {
    name.compare(other, options: .numeric) == .orderedAscending
  }

  mutating func ensureWorkspace(_ name: String, preferring preferred: MonitorID? = nil) {
    guard workspaces[name] == nil else { return }
    let assigned = config.settings(of: name)?.monitor?.resolve(in: monitors)
    let monitor =
      assigned ?? preferred.flatMap(monitor(withID:)) ?? focusedMonitor ?? monitors.first
    let tiling = Tiling(
      configuredLayout(of: name), windows: [], context: layoutContext(for: name, on: monitor))
    workspaces[name] = Workspace(name: name, tiling: tiling, monitor: monitor?.id)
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
    let garbage = workspaces.compactMap { name, space in
      space.isEmpty && name != focusedWorkspace && !visibleWorkspaces.values.contains(name)
        && !config.persistentWorkspaces.contains(name) ? name : nil
    }
    for name in garbage {
      workspaces[name] = nil
    }
  }
}
