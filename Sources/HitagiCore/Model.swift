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
  public var isNativeFullscreen: Bool
  public var isModal: Bool
  public var isFullscreenButtonEnabled: Bool
  public var hasButtons: Bool

  public init(
    id: WindowID,
    pid: ProcessID,
    title: String = "",
    role: String = "AXWindow",
    subrole: String = "AXStandardWindow",
    frame: Rect,
    level: Int = 0,
    isMinimized: Bool = false,
    isNativeFullscreen: Bool = false,
    isModal: Bool = false,
    isFullscreenButtonEnabled: Bool = true,
    hasButtons: Bool = true
  ) {
    self.id = id
    self.pid = pid
    self.title = title
    self.role = role
    self.subrole = subrole
    self.frame = frame
    self.level = level
    self.isMinimized = isMinimized
    self.isNativeFullscreen = isNativeFullscreen
    self.isModal = isModal
    self.isFullscreenButtonEnabled = isFullscreenButtonEnabled
    self.hasButtons = hasButtons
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

  init(info: WindowInfo, workspace: WorkspaceName, kind: WindowKind) {
    id = info.id
    pid = info.pid
    title = info.title
    self.workspace = workspace
    self.kind = kind
    isMinimized = info.isMinimized
    isNativeFullscreen = info.isNativeFullscreen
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

public struct Workspace: Hashable, Sendable {
  public let name: WorkspaceName
  var layout: WorkspaceLayout
  public internal(set) var floating: [WindowID] = []
  public internal(set) var recentWindows: [WindowID] = []
  public internal(set) var fullscreenWindow: WindowID?
  public internal(set) var fullscreenKeepsOuterGaps = true
  public internal(set) var monitor: MonitorID?
  var homeMonitor: MonitorID?
  var ignoresAssignment = false
  var selectionDepth = 0

  init(name: WorkspaceName, layout: WorkspaceLayout, monitor: MonitorID?) {
    self.name = name
    self.layout = layout
    self.monitor = monitor
    homeMonitor = monitor
  }

  var engine: any LayoutEngine {
    get { layout.engine }
    set { layout.engine = newValue }
  }

  public var layoutKind: LayoutKind { layout.kind }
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

  mutating func replace(_ window: WindowID, with replacement: WindowID) {
    engine.replace(window, with: replacement)
    floating = floating.map { $0 == window ? replacement : $0 }
    recentWindows = recentWindows.map { $0 == window ? replacement : $0 }
    if fullscreenWindow == window {
      fullscreenWindow = replacement
    }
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
