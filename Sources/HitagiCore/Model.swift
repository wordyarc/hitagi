public struct Monitor: Hashable, Sendable, Codable {
  public let id: MonitorID
  public var name: String
  public var frame: Rect
  public var visibleFrame: Rect
  public var isMain: Bool

  public init(id: MonitorID, name: String, frame: Rect, visibleFrame: Rect, isMain: Bool) {
    self.id = id
    self.name = name
    self.frame = frame
    self.visibleFrame = visibleFrame
    self.isMain = isMain
  }
}

public struct App: Hashable, Sendable, Codable {
  public let pid: ProcessID
  public var bundleID: String?
  public var name: String
  public var isHidden: Bool
  public var isResponsive: Bool

  public init(
    pid: ProcessID, bundleID: String?, name: String, isHidden: Bool = false,
    isResponsive: Bool = true
  ) {
    self.pid = pid
    self.bundleID = bundleID
    self.name = name
    self.isHidden = isHidden
    self.isResponsive = isResponsive
  }
}

public struct WindowInfo: Hashable, Sendable, Codable {
  public var id: WindowID
  public var pid: ProcessID
  public var title: String
  public var role: String
  public var subrole: String
  public var frame: Rect
  public var level: Int
  public var isMinimized: Bool
  public var isFullscreen: Bool
  public var isModal: Bool
  public var isFullscreenButtonEnabled: Bool

  public init(
    id: WindowID,
    pid: ProcessID,
    title: String = "",
    role: String = "AXWindow",
    subrole: String = "AXStandardWindow",
    frame: Rect,
    level: Int = 0,
    isMinimized: Bool = false,
    isFullscreen: Bool = false,
    isModal: Bool = false,
    isFullscreenButtonEnabled: Bool = true
  ) {
    self.id = id
    self.pid = pid
    self.title = title
    self.role = role
    self.subrole = subrole
    self.frame = frame
    self.level = level
    self.isMinimized = isMinimized
    self.isFullscreen = isFullscreen
    self.isModal = isModal
    self.isFullscreenButtonEnabled = isFullscreenButtonEnabled
  }
}

public enum WindowKind: Hashable, Sendable, Codable {
  case tiling
  case floating
}

public enum Placement: Hashable, Sendable {
  case frame(Rect)
  case hidden(Point)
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

public struct Window: Hashable, Sendable {
  public let id: WindowID
  public let pid: ProcessID
  public internal(set) var title: String
  public internal(set) var workspace: WorkspaceName
  public internal(set) var kind: WindowKind
  public internal(set) var isMinimized: Bool
  public internal(set) var isNativeFullscreen: Bool
  public internal(set) var frame: Rect
  public internal(set) var floatingFrame: Rect
  var request = PlacementRequest()
  var displacedFrom: Rect?

  init(info: WindowInfo, workspace: WorkspaceName, kind: WindowKind) {
    id = info.id
    pid = info.pid
    title = info.title
    self.workspace = workspace
    self.kind = kind
    isMinimized = info.isMinimized
    isNativeFullscreen = info.isFullscreen
    frame = info.frame
    floatingFrame = info.frame
  }
}

public struct Readiness: Hashable, Sendable {
  public internal(set) var isEnabled = true
  public internal(set) var isSessionActive = true
  public internal(set) var isAccessibilityGranted = true
  public internal(set) var isTerminating = false

  public var canManageWindows: Bool {
    isEnabled && isSessionActive && isAccessibilityGranted && !isTerminating
  }
}

struct FocusTracking: Hashable, Sendable {
  var requested: WindowID?
  var target: WindowID?
  var pendingRevision = Revision.initial
}

struct PlacementRequest: Hashable, Sendable {
  var placement: Placement?
  var revision = Revision.initial
}

public struct Status: Hashable, Sendable {
  public var workspace: WorkspaceName
  public var mode: String
  public var isEnabled: Bool
  public var isAccessibilityGranted: Bool
  public var isSecureInputEnabled: Bool
  public var configErrors: [String]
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

public struct Workspace: Hashable, Sendable {
  public let name: WorkspaceName
  var tiling: Tiling
  public internal(set) var floating: [WindowID] = []
  public internal(set) var recentWindows: [WindowID] = []
  public internal(set) var fullscreenWindow: WindowID?
  public internal(set) var fullscreenKeepsOuterGaps = true
  public internal(set) var monitor: MonitorID?
  var homeMonitor: MonitorID?
  var selectionDepth = 0

  init(name: WorkspaceName, tiling: Tiling, monitor: MonitorID?) {
    self.name = name
    self.tiling = tiling
    self.monitor = monitor
    homeMonitor = monitor
  }

  var engine: any TilingEngine {
    get { tiling.engine }
    set { tiling.engine = newValue }
  }

  public var layoutKind: LayoutKind { engine.kind }
  public var windows: [WindowID] { engine.windows + floating }
  public var isEmpty: Bool { floating.isEmpty && engine.isEmpty }

  func contains(_ window: WindowID) -> Bool {
    floating.contains(window) || engine.contains(window)
  }

  var selection: Selection? {
    guard selectionDepth > 0, let window = recentWindows.first else { return nil }
    return Selection(window: window, depth: selectionDepth)
  }

  mutating func markRecent(_ window: WindowID) {
    if recentWindows.first != window {
      selectionDepth = 0
    }
    recentWindows.removeAll { $0 == window }
    recentWindows.insert(window, at: 0)
  }

  mutating func forget(_ window: WindowID) {
    if recentWindows.first == window {
      selectionDepth = 0
    }
    recentWindows.removeAll { $0 == window }
    floating.removeAll { $0 == window }
    if fullscreenWindow == window {
      fullscreenWindow = nil
    }
  }
}

extension Rect {
  func hiddenOrigin(on monitor: Monitor, among monitors: [Monitor]) -> Point {
    let bottom = monitor.frame.maxY - 1
    let right = Point(x: monitor.frame.maxX - 1, y: bottom)
    let left = Point(x: monitor.frame.minX - width + 1, y: bottom)
    func isClear(_ origin: Point) -> Bool {
      let rect = Rect(origin: origin, size: size)
      return !monitors.contains { $0.id != monitor.id && rect.intersects($0.frame) }
    }
    return isClear(right) || !isClear(left) ? right : left
  }

  func isBeside(_ area: Rect) -> Bool {
    (minX < area.minX && maxX <= area.minX) || (maxX > area.maxX && minX >= area.maxX)
  }

  func placed(in area: Rect, on monitor: Monitor, among monitors: [Monitor]) -> Rect {
    var placed = self
    if isBeside(area) {
      placed.x = maxX <= area.minX ? monitor.frame.minX - width + 1 : monitor.frame.maxX - 1
    }
    if monitors.contains(where: { $0.id != monitor.id && $0.frame.intersects(placed) }) {
      placed.x = min(max(placed.x, area.minX), area.maxX - width)
    }
    return placed
  }
}
