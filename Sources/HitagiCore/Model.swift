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

public enum Placement: Hashable, Sendable, Codable {
  case frame(Rect)
  case hidden(Point)
}

public struct ParkingCover: Hashable, Sendable, Codable {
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

public struct SelectionOutline: Hashable, Sendable, Codable {
  public var frame: Rect
  public var windows: [WindowID]
}

public struct TabBar: Hashable, Sendable, Codable {
  public struct Tab: Hashable, Sendable, Codable {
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
  public internal(set) var workspace: String
  public internal(set) var kind: WindowKind
  public internal(set) var isMinimized: Bool
  public internal(set) var isNativeFullscreen: Bool
  public internal(set) var frame: Rect
  public internal(set) var floatingFrame: Rect
  var requested: Placement?
  var requestedRevision = Revision.initial
  var displacedFrom: Rect?

  init(info: WindowInfo, workspace: String, kind: WindowKind) {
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

public struct Status: Hashable, Sendable {
  public var workspace: String
  public var monitors: [MonitorStatus]
  public var mode: String
  public var isEnabled: Bool
  public var isAccessibilityGranted: Bool
  public var isSecureInputEnabled: Bool
  public var configErrors: [String]
}

public struct MonitorStatus: Hashable, Sendable {
  public var name: String
  public var workspaces: [WorkspaceStatus]
}

public struct WorkspaceStatus: Hashable, Sendable {
  public var name: String
  public var apps: [String]
  public var isVisible: Bool
  public var isFocused: Bool
}

public struct Workspace: Hashable, Sendable {
  public let name: String
  var tiling: Tiling
  public internal(set) var floating: [WindowID] = []
  public internal(set) var recentWindows: [WindowID] = []
  public internal(set) var fullscreenWindow: WindowID?
  public internal(set) var fullscreenKeepsOuterGaps = true
  public internal(set) var monitor: MonitorID?
  var homeMonitor: MonitorID?
  var selectionDepth = 0

  init(name: String, tiling: Tiling, monitor: MonitorID?) {
    self.name = name
    self.tiling = tiling
    self.monitor = monitor
    homeMonitor = monitor
  }

  public var layout: LayoutKind { tiling.kind }
  public var windows: [WindowID] { tiling.windows + floating }
  public var isEmpty: Bool { tiling.windows.isEmpty && floating.isEmpty }

  func contains(_ window: WindowID) -> Bool {
    floating.contains(window) || tiling.contains(window)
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
    let others = monitors.filter { $0.id != monitor.id }
    let bottom = monitor.frame.maxY - 1
    let candidates = [
      Point(x: monitor.frame.maxX - 1, y: bottom),
      Point(x: monitor.frame.minX - width + 1, y: bottom),
    ]
    return candidates.first { origin in
      !others.contains { Rect(origin: origin, size: size).intersects($0.frame) }
    } ?? candidates[0]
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
