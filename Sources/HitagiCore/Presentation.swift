public struct Status: Hashable, Sendable {
  public var workspace: WorkspaceName
  public var mode: ModeName
  public var isEnabled: Bool
  public var isAccessibilityGranted: Bool
  public var isSecureInputEnabled: Bool
  public var configErrors: [ConfigError]
  public var menuBarStyle: MenuBarStyle
  public var groups: [WorkspaceGroup]
  public var scroll: ScrollStatus?
}

public struct WorkspaceGroup: Hashable, Sendable {
  public var monitorName: String?
  public var workspaces: [WorkspaceIndicator]
}

public struct WorkspaceIndicator: Hashable, Sendable {
  public enum Emphasis: Hashable, Sendable {
    case plain
    case dimmed
    case filled
    case outlined
  }

  public var name: WorkspaceName
  public var isVisible: Bool
  public var isFocused: Bool
  public var emphasis: Emphasis
  public var scroll: ScrollStatus?
}

public struct ScrollStatus: Hashable, Sendable {
  public var columnCount: Int
  public var visibleColumns: Range<Int>
  public var focusedColumn: Int?
}

public struct Presentation: Hashable, Sendable {
  public internal(set) var status: Status
  public internal(set) var focusedWindow: WindowID?
  public internal(set) var covers: [ParkingCover] = []
  public internal(set) var tabBars: [TabBar] = []
  public internal(set) var selection: SelectionOutline?

  public func changes(since previous: Presentation) -> [StateChange] {
    var changes: [StateChange] = []
    if status.workspace != previous.status.workspace {
      changes.append(.workspaceFocused(status.workspace))
    }
    if focusedWindow != previous.focusedWindow {
      changes.append(.windowFocused(focusedWindow))
    }
    if status.mode != previous.status.mode {
      changes.append(.modeChanged(status.mode))
    }
    if status.isEnabled != previous.status.isEnabled {
      changes.append(.enabledChanged(status.isEnabled))
    }
    return changes
  }
}

public struct MonitorStatus: Hashable, Sendable {
  public var name: String
  public var workspaces: [WorkspaceStatus]
}

public struct WorkspaceStatus: Hashable, Sendable {
  public var name: WorkspaceName
  public var apps: [String]
  public var isVisible: Bool
  public var isFocused: Bool
}

public enum StateChange: Hashable, Sendable {
  case workspaceFocused(WorkspaceName)
  case windowFocused(WindowID?)
  case modeChanged(ModeName)
  case enabledChanged(Bool)
  case configReloaded(errors: [ConfigError])
}

public struct ParkingCover: Hashable, Sendable {
  public var monitor: MonitorID
  public var side: Direction
  public var frame: Rect
  public var windows: [WindowID]

  public init(monitor: MonitorID, side: Direction, frame: Rect, windows: [WindowID]) {
    self.monitor = monitor
    self.side = side
    self.frame = frame
    self.windows = windows
  }
}

public struct SelectionOutline: Hashable, Sendable {
  public var frame: Rect
  public var windows: [WindowID]
}

public struct TabBar: Hashable, Sendable {
  public struct Tab: Hashable, Sendable {
    public var window: WindowID
    public var title: String
    public var isActive: Bool
  }

  public var frame: Rect
  public var orientation: Orientation
  public var tabs: [Tab]
}

extension CoreState {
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

  private func appNames(in name: WorkspaceName) -> [String] {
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

  func menuBarLabel(
    arranged: [WorkspaceName: Arrangement]
  ) -> (groups: [WorkspaceGroup], scroll: ScrollStatus?) {
    guard config.menuBar.style == .names else { return ([], nil) }
    let spansMonitors = monitors.count > 1
    let groups: [WorkspaceGroup]
    switch config.menuBar.workspaces(monitorCount: monitors.count) {
    case .all where !monitors.isEmpty:
      let inlined = monitors.map { monitor in
        WorkspaceGroup(
          monitorName: spansMonitors ? monitor.name : nil,
          workspaces: listedWorkspaceNames(on: monitor.id).map { name in
            indicator(
              name, focused: .filled, visible: .plain,
              scroll: scrollStatus(of: name, arranged: arranged))
          })
      }
      return (inlined, nil)
    case .visible where spansMonitors:
      groups = monitors.compactMap { monitor in
        visibleWorkspaces[monitor.id].map { name in
          WorkspaceGroup(
            monitorName: monitor.name,
            workspaces: [indicator(name, focused: .plain, visible: .dimmed)])
        }
      }
    case .allByName:
      groups = [
        WorkspaceGroup(
          monitorName: nil,
          workspaces: listedWorkspaceNames().map { name in
            indicator(name, focused: .filled, visible: .outlined)
          })
      ]
    case .focused, .visible, .all:
      groups = [
        WorkspaceGroup(
          monitorName: nil,
          workspaces: [indicator(focusedWorkspace, focused: .plain, visible: .plain)])
      ]
    }
    return (groups, scrollStatus(of: focusedWorkspace, arranged: arranged))
  }

  private func listedWorkspaceNames(on monitor: MonitorID? = nil) -> [WorkspaceName] {
    sortedWorkspaceNames(on: monitor).filter { name in
      name == focusedWorkspace || isVisible(name) || workspaces[name]?.isEmpty == false
    }
  }

  private func indicator(
    _ name: WorkspaceName, focused: WorkspaceIndicator.Emphasis,
    visible: WorkspaceIndicator.Emphasis, scroll: ScrollStatus? = nil
  ) -> WorkspaceIndicator {
    let isFocused = name == focusedWorkspace
    let isOnScreen = isVisible(name)
    return WorkspaceIndicator(
      name: name, isVisible: isOnScreen, isFocused: isFocused,
      emphasis: isFocused ? focused : isOnScreen ? visible : .dimmed, scroll: scroll)
  }

  private func scrollStatus(
    of name: WorkspaceName, arranged: [WorkspaceName: Arrangement]
  ) -> ScrollStatus? {
    guard readiness.canManageWindows, isVisible(name),
      case .scroll(let layout) = workspaces[name]?.tiling,
      let monitor = monitor(of: name)
    else { return nil }
    let area = tilingArea(of: monitor)
    let frames = (arranged[name] ?? arrangement(of: name)).frames
    let columns = layout.columns.compactMap { column in
      column.windows.lazy.compactMap { frames[$0] }.first.map {
        (windows: column.windows, frame: $0)
      }
    }
    guard !columns.isEmpty else { return nil }
    let before = columns.count { $0.frame.maxX <= area.minX }
    let inView = columns.count { !$0.frame.isBeside(area) }
    return ScrollStatus(
      columnCount: columns.count,
      visibleColumns: before..<before + inView,
      focusedColumn: focusedWindow.flatMap { id in columns.firstIndex { $0.windows.contains(id) } }
    )
  }

  func parkingCovers(_ arranged: [WorkspaceName: Arrangement]) -> [ParkingCover] {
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

  func tabBars(_ arranged: [WorkspaceName: Arrangement]) -> [TabBar] {
    arranged.keys.sorted().flatMap { name -> [TabBar] in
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

  func selectionOutline(_ arranged: [WorkspaceName: Arrangement]) -> SelectionOutline? {
    guard let space = workspaces[focusedWorkspace], space.selection != nil,
      case .tree(let layout) = space.tiling, let arrangement = arranged[focusedWorkspace],
      space.fullscreenWindow.map(isLaidOut) != true
    else { return nil }
    return layout.selectedFrame(layoutContext(for: focusedWorkspace), in: arrangement)
  }

  private func tabTitle(of id: WindowID) -> String {
    guard let window = windows[id] else { return "" }
    return window.title.isEmpty ? apps[window.pid]?.name ?? "" : window.title
  }
}
