import Dispatch
import HitagiCore

final class ExitWatcher {
  private let source: any DispatchSourceProcess

  init(_ pid: ProcessID, onExit: @escaping @MainActor @Sendable () -> Void) {
    source = DispatchSource.makeProcessSource(
      identifier: pid.rawValue, eventMask: .exit, queue: .main)
    source.setEventHandler {
      MainActor.assumeIsolated { onExit() }
    }
    source.activate()
  }

  deinit {
    source.cancel()
  }
}
