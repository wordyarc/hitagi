import Foundation
import HitagiCore
import HitagiIPC

enum QueryRenderer {
  private struct WorkspaceView: Encodable {
    let name: WorkspaceName
    let layout: String
    let monitor: String?
    let isVisible: Bool
    let isFocused: Bool
    let windows: [UInt32]
  }

  private struct WindowView: Encodable {
    let id: UInt32
    let pid: Int32
    let app: String
    let title: String
    let workspace: WorkspaceName
    let isFloating: Bool
    let isMinimized: Bool
    let isFullscreen: Bool
    let frame: Rect
  }

  private struct MonitorView: Encodable {
    let id: String
    let name: String
    let isMain: Bool
    let workspace: WorkspaceName?
    let frame: Rect
    let visibleFrame: Rect
  }

  private struct FocusView: Encodable {
    let workspace: WorkspaceName
    let window: WindowView?
  }

  private struct AppView: Encodable {
    let pid: Int32
    let bundleID: String?
    let name: String
    let isHidden: Bool
    let isResponsive: Bool
  }

  private struct EventView: Encodable {
    private enum CodingKeys: String, CodingKey {
      case event, workspace, window, mode, enabled, errors
    }

    let change: StateChange

    func encode(to encoder: any Encoder) throws {
      var container = encoder.container(keyedBy: CodingKeys.self)
      switch change {
      case .workspaceFocused(let name):
        try container.encode("workspace", forKey: .event)
        try container.encode(name, forKey: .workspace)
      case .windowFocused(let window):
        try container.encode("window", forKey: .event)
        try container.encode(window?.rawValue, forKey: .window)
      case .modeChanged(let mode):
        try container.encode("mode", forKey: .event)
        try container.encode(mode, forKey: .mode)
      case .enabledChanged(let isEnabled):
        try container.encode("enabled", forKey: .event)
        try container.encode(isEnabled, forKey: .enabled)
      case .configReloaded(let errors):
        try container.encode("config", forKey: .event)
        try container.encode(errors, forKey: .errors)
      }
    }
  }

  private struct LatencyView: Encodable {
    let stage: String
    let count: Int
    let p50Ms: Double?
    let p95Ms: Double?
    let p99Ms: Double?
    let maxMs: Double?

    init(_ summary: LatencySummary) {
      stage = summary.stage.rawValue
      count = summary.count
      p50Ms = summary.p50.map(milliseconds)
      p95Ms = summary.p95.map(milliseconds)
      p99Ms = summary.p99.map(milliseconds)
      maxMs = summary.max.map(milliseconds)
    }
  }

  static func render(_ query: Query, state: CoreState, json: Bool) -> String {
    switch query {
    case .workspaces:
      let views = workspaces(in: state)
      return json
        ? encode(views)
        : lines(views) { workspace in
          var line = workspace.name.rawValue
          if workspace.isFocused { line += " *" }
          if workspace.isVisible, let monitor = workspace.monitor {
            line += " on \(state.monitors.first { $0.id.rawValue == monitor }?.name ?? monitor)"
          }
          return line + " (\(workspace.layout), \(workspace.windows.count) windows)"
        }
    case .windows:
      let views = state.windows.keys.sorted().compactMap { window(for: $0, in: state) }
      return json ? encode(views) : lines(views, describe)
    case .monitors:
      let views = state.monitors.map { monitor in
        MonitorView(
          id: monitor.id.rawValue,
          name: monitor.name,
          isMain: monitor.isMain,
          workspace: state.visibleWorkspaces[monitor.id],
          frame: monitor.frame,
          visibleFrame: monitor.visibleFrame
        )
      }
      return json
        ? encode(views)
        : lines(views) { monitor in
          "\(monitor.name)\(monitor.isMain ? " (main)" : ""): workspace "
            + "\(monitor.workspace?.rawValue ?? "-"), \(describe(monitor.frame)), \(monitor.id)"
        }
    case .focused:
      let view = FocusView(
        workspace: state.focusedWorkspace,
        window: state.focusedWindow.flatMap { window(for: $0, in: state) }
      )
      return json
        ? encode(view)
        : "workspace \(view.workspace)\n" + "window \(view.window.map(describe) ?? "-")\n"
    case .mode:
      return json ? encode(["mode": state.mode]) : "\(state.mode)\n"
    case .apps:
      let views = state.apps.keys.sorted().compactMap { pid in
        state.apps[pid].map {
          AppView(
            pid: pid.rawValue,
            bundleID: $0.bundleID,
            name: $0.name,
            isHidden: $0.isHidden,
            isResponsive: $0.isResponsive
          )
        }
      }
      return json
        ? encode(views)
        : lines(views) { app in
          var line = "\(app.pid) \(app.name)"
          if let bundleID = app.bundleID { line += " (\(bundleID))" }
          if app.isHidden { line += " hidden" }
          if !app.isResponsive { line += " not responding" }
          return line
        }
    }
  }

  static func lines(for change: StateChange, json: Bool) -> String {
    guard !json else { return encode(EventView(change: change), pretty: false) }
    let events: [(String, String)] =
      switch change {
      case .workspaceFocused(let name): [("workspace", name.rawValue)]
      case .windowFocused(let window): [("window", window.map { String($0.rawValue) } ?? "")]
      case .modeChanged(let mode): [("mode", mode.rawValue)]
      case .enabledChanged(let isEnabled): [("enabled", String(isEnabled))]
      case .configReloaded(let errors):
        errors.isEmpty ? [("config", "loaded")] : errors.map { ("config-error", $0.description) }
      }
    return events.map { event, value in "\(event)>>\(value)\n" }.joined()
  }

  static func render(_ summaries: [LatencySummary], json: Bool) -> String {
    guard !json else { return encode(summaries.map(LatencyView.init)) }
    let rows = LatencyStage.allCases.map { stage in
      guard let summary = summaries.first(where: { $0.stage == stage }) else {
        return [stage.rawValue, "0", "-", "-", "-", "-"]
      }
      return [stage.rawValue, String(summary.count)]
        + [summary.p50, summary.p95, summary.p99, summary.max].map {
          $0.map { String(format: "%.2f", milliseconds($0)) } ?? "-"
        }
    }
    let table = ([["stage", "count", "p50", "p95", "p99", "max"]] + rows).map { row in
      leading(row[0])
        + row.dropFirst().map { String(repeating: " ", count: max(1, 9 - $0.count)) + $0 }
        .joined()
    }
    let note = "Milliseconds over the last \(LatencyLog.sampleCapacity) samples of each stage."
    let legend = LatencyStage.allCases.map { leading($0.rawValue) + describe($0) }
    return (table + ["", note] + legend).joined(separator: "\n") + "\n"
  }

  private static func leading(_ text: String) -> String {
    text.padding(toLength: 8, withPad: " ", startingAt: 0)
  }

  private static func describe(_ stage: LatencyStage) -> String {
    switch stage {
    case .hotkey: "key press until the input handler runs"
    case .model: "input handler until the model starts the hotkey batch"
    case .reduce: "one call to reduce, including layout and diff"
    case .route: "routing the effects of one batch"
    case .submit: "key press until all worker batches have been submitted"
    case .present: "updating the menu and overlays on the main thread"
    case .queue: "effects handed to an app worker until it starts on them"
    case .apply: "AX writes of one app for one batch"
    case .total: "key press until the last app has applied its effects"
    case .tap: "hotkey delivery through the session event tap"
    case .carbon: "hotkey delivery through Carbon"
    case .recover: "detected tap failure until the tap is enabled again"
    case .expired: "unfinished totals that reached the 10 s deadline"
    case .dropped: "unfinished totals cancelled or evicted before the deadline"
    }
  }

  private static func workspaces(in state: CoreState) -> [WorkspaceView] {
    state.workspaces.keys.sorted().compactMap { name in
      state.workspaces[name].map { workspace in
        WorkspaceView(
          name: name,
          layout: workspace.layoutKind.rawValue,
          monitor: workspace.monitor?.rawValue,
          isVisible: state.isVisible(name),
          isFocused: state.focusedWorkspace == name,
          windows: workspace.windows.map(\.rawValue)
        )
      }
    }
  }

  private static func window(for id: WindowID, in state: CoreState) -> WindowView? {
    guard let window = state.windows[id] else { return nil }
    return WindowView(
      id: id.rawValue,
      pid: window.pid.rawValue,
      app: state.apps[window.pid]?.name ?? "",
      title: window.title,
      workspace: window.workspace,
      isFloating: window.kind == .floating,
      isMinimized: window.isMinimized,
      isFullscreen: window.isNativeFullscreen,
      frame: window.frame
    )
  }

  private static func describe(_ window: WindowView) -> String {
    var line = "\(window.id) \(window.app) [\(window.workspace)]"
    if window.isFloating { line += " floating" }
    if window.isMinimized { line += " minimized" }
    if window.isFullscreen { line += " fullscreen" }
    return line + " \"\(window.title)\""
  }

  private static func describe(_ rect: Rect) -> String {
    "\(Int(rect.width))x\(Int(rect.height)) at \(Int(rect.x)),\(Int(rect.y))"
  }

  private static func lines<View>(_ views: [View], _ describe: (View) -> String) -> String {
    views.map { describe($0) + "\n" }.joined()
  }

  private static func encode(_ value: some Encodable, pretty: Bool = true) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys] : [.sortedKeys]
    guard let data = try? encoder.encode(value) else { return "" }
    return String(decoding: data, as: UTF8.self) + "\n"
  }
}

private func milliseconds(_ nanoseconds: UInt64) -> Double {
  (Double(nanoseconds) / 1_000).rounded() / 1_000
}
