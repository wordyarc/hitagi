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
  public var hasFullscreenButton: Bool
  public var hasMinimizeButton: Bool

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
    hasFullscreenButton: Bool = true,
    hasMinimizeButton: Bool = true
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
    self.hasFullscreenButton = hasFullscreenButton
    self.hasMinimizeButton = hasMinimizeButton
  }
}

public enum WindowKind: Hashable, Sendable {
  case tiling
  case floating
}

public enum Placement: Hashable, Sendable, Codable {
  case frame(Rect)
  case hidden(Point)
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

  var isOnScreenCandidate: Bool { !isMinimized && !isNativeFullscreen }
}

public struct StackBar: Hashable, Sendable, Codable {
  public struct Tab: Hashable, Sendable, Codable {
    public var window: WindowID
    public var title: String
    public var isActive: Bool
  }

  public var frame: Rect
  public var tabs: [Tab]
}

public struct Status: Hashable, Sendable {
  public var workspace: String
  public var monitors: [MonitorStatus]
  public var mode: String
  public var isEnabled: Bool
  public var isAccessibilityGranted: Bool
  public var isSecureInputEnabled: Bool
  public var configError: String?
}

public struct MonitorStatus: Hashable, Sendable {
  public var name: String
  public var workspaces: [WorkspaceStatus]
}

public struct WorkspaceStatus: Hashable, Sendable {
  public var name: String
  public var windowCount: Int
  public var isVisible: Bool
  public var isFocused: Bool
}

public struct Workspace: Hashable, Sendable {
  public let name: String
  public internal(set) var root: Container
  public internal(set) var floating: [WindowID] = []
  public internal(set) var recentWindows: [WindowID] = []
  public internal(set) var fullscreenWindow: WindowID?
  public internal(set) var fullscreenKeepsOuterGaps = true
  public internal(set) var monitor: MonitorID?
  var homeMonitor: MonitorID?

  init(name: String, orientation: Orientation, layout: ContainerLayout, monitor: MonitorID?) {
    self.name = name
    root = Container(orientation: orientation, layout: layout)
    self.monitor = monitor
    homeMonitor = monitor
  }

  public var windows: [WindowID] { root.windows + floating }
  public var isEmpty: Bool { root.children.isEmpty && floating.isEmpty }

  func contains(_ window: WindowID) -> Bool {
    floating.contains(window) || root.contains(window)
  }

  mutating func markRecent(_ window: WindowID) {
    recentWindows.removeAll { $0 == window }
    recentWindows.insert(window, at: 0)
  }

  mutating func forget(_ window: WindowID) {
    recentWindows.removeAll { $0 == window }
    floating.removeAll { $0 == window }
    root.remove(window)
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
}
