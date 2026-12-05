import AppKit
import ApplicationServices
import HitagiCore

public enum WindowRecovery {
  public static let argument = "--recover-windows"

  struct Helper {
    let process: Process
    let lifeline: FileHandle
  }

  private static let cascadeStep = 28.0
  private static let minimumVisibleLength = 16.0
  private static let deadline = 60.0

  static func startHelper() -> Helper? {
    guard let executable = Bundle.main.executableURL else { return nil }
    let lifeline = Pipe()
    let process = Process()
    process.executableURL = executable
    process.arguments = [argument]
    process.standardInput = lifeline
    process.standardOutput = FileHandle.nullDevice
    process.standardError = FileHandle.nullDevice
    do {
      try process.run()
    } catch {
      Diagnostics.driver.error("Cannot start window recovery: \(error, privacy: .public)")
      return nil
    }
    try? lifeline.fileHandleForReading.close()
    return Helper(process: process, lifeline: lifeline.fileHandleForWriting)
  }

  @MainActor
  public static func runHelper() -> Never {
    signal(SIGINT, SIG_IGN)
    signal(SIGHUP, SIG_IGN)
    _ = try? FileHandle.standardInput.readToEnd()
    let monitors = Screens.monitors()
    let pids = NSWorkspace.shared.runningApplications
      .filter { $0.activationPolicy != .prohibited && $0.processIdentifier != getpid() }
      .map(\.processIdentifier)
    let done = DispatchSemaphore(value: 0)
    Thread {
      recover(windowsOf: pids, on: monitors)
      done.signal()
    }.start()
    if done.wait(timeout: .now() + deadline) == .timedOut {
      Diagnostics.driver.error("Window recovery timed out")
    }
    exit(0)
  }

  static func recoveryFrame(for frame: Rect, on monitors: [Monitor], index: Int) -> Rect? {
    guard frame.width > 0, frame.height > 0,
      !monitors.contains(where: { isVisible(frame, on: $0.frame) }),
      let monitor = monitors.min(by: { distance(frame, $0.frame) < distance(frame, $1.frame) })
    else { return nil }
    let area = monitor.visibleFrame
    let x = (Double(index) * cascadeStep).truncatingRemainder(dividingBy: max(area.width / 3, 1))
    let y = (Double(index) * cascadeStep).truncatingRemainder(dividingBy: max(area.height / 3, 1))
    return Rect(
      x: area.minX + x, y: area.minY + y,
      width: min(frame.width, area.width - x), height: min(frame.height, area.height - y))
  }

  private static func recover(windowsOf pids: [pid_t], on monitors: [Monitor]) {
    var index = 0
    for pid in pids {
      let application = AXUIElementCreateApplication(pid)
      AXUIElementSetMessagingTimeout(application, AX.messagingTimeout)
      guard let listed = try? application.value(of: kAXWindowsAttribute) else { continue }
      var restoresEnhancedInterface: Bool?
      for window in AX.elements(listed) {
        guard
          let values = try? window.values(of: [
            kAXRoleAttribute, kAXMinimizedAttribute, AX.fullScreenAttribute, kAXPositionAttribute,
            kAXSizeAttribute,
          ]),
          AX.string(values[0]) == kAXWindowRole, AX.bool(values[1]) != true,
          AX.bool(values[2]) != true, let origin = AX.point(values[3]),
          let size = AX.size(values[4]),
          let target = recoveryFrame(
            for: Rect(origin: Point(origin), size: Size(size)), on: monitors, index: index)
        else { continue }
        if restoresEnhancedInterface == nil {
          restoresEnhancedInterface = disableEnhancedUserInterface(of: application)
        }
        try? window.set(kAXSizeAttribute, to: AX.value(target.size))
        if (try? window.set(kAXPositionAttribute, to: AX.value(target.origin))) != nil {
          index += 1
        }
      }
      if restoresEnhancedInterface == true {
        try? application.set(AX.enhancedUserInterfaceAttribute, to: true as CFBoolean)
      }
    }
  }

  private static func disableEnhancedUserInterface(of application: AXUIElement) -> Bool {
    guard (try? application.value(of: AX.enhancedUserInterfaceAttribute)).flatMap(AX.bool) == true
    else { return false }
    return (try? application.set(AX.enhancedUserInterfaceAttribute, to: false as CFBoolean)) != nil
  }

  private static func isVisible(_ frame: Rect, on screen: Rect) -> Bool {
    let width = min(frame.maxX, screen.maxX) - max(frame.minX, screen.minX)
    let height = min(frame.maxY, screen.maxY) - max(frame.minY, screen.minY)
    return width >= min(frame.width, minimumVisibleLength)
      && height >= min(frame.height, minimumVisibleLength)
  }

  private static func distance(_ frame: Rect, _ screen: Rect) -> Double {
    let dx = max(screen.minX - frame.maxX, 0, frame.minX - screen.maxX)
    let dy = max(screen.minY - frame.maxY, 0, frame.minY - screen.maxY)
    return dx * dx + dy * dy
  }
}
