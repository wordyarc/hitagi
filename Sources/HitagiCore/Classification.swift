extension CoreState {
  func classify(_ reported: WindowInfo) -> (kind: WindowKind, workspace: WorkspaceName?)? {
    let info = reported.revealed(isAppHidden: apps[reported.pid]?.isHidden == true)
    var kind: WindowKind?
    if info.role == "AXWindow", info.level == 0 {
      switch info.subrole {
      case "AXStandardWindow"
      where !info.isModal && (info.isNativeFullscreen || info.isFullscreenButtonEnabled):
        kind = .tiling
      case "AXStandardWindow":
        kind = .floating
      case "AXDialog", "AXSystemDialog", "AXFloatingWindow":
        kind = info.isModal || info.hasButtons ? .floating : nil
      default:
        kind = nil
      }
    }
    var workspace: WorkspaceName?
    for rule in config.windowRules where rule.matches(info, app: apps[info.pid]) {
      for action in rule.actions {
        switch action {
        case .float: kind = .floating
        case .tile: kind = .tiling
        case .ignore: kind = nil
        case .moveToWorkspace(let name): workspace = name
        }
      }
    }
    return kind.map { ($0, workspace) }
  }
}

extension WindowInfo {
  fileprivate func revealed(isAppHidden: Bool) -> WindowInfo {
    guard subrole == "AXDialog", isMinimized || isAppHidden else { return self }
    var info = self
    info.subrole = "AXStandardWindow"
    return info
  }
}
