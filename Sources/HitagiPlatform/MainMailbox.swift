import Dispatch
import HitagiCore
import Synchronization

enum DriverMessage: Sendable {
  case event(Event)
  case windowList(known: Set<WindowID>, entries: [WindowListEntry])
}

final class MainMailbox: Sendable {
  private struct State {
    var messages: [DriverMessage] = []
    var isScheduled = false
    var handler: (@MainActor @Sendable () -> Void)?
  }

  private let state = Mutex(State())

  func setHandler(_ handler: @escaping @MainActor @Sendable () -> Void) {
    state.withLock { $0.handler = handler }
  }

  func post(_ event: Event) {
    post(.event(event))
  }

  func post(contentsOf events: [Event]) {
    guard !events.isEmpty else { return }
    schedule { $0.messages += events.map(DriverMessage.event) }
  }

  func post(_ message: DriverMessage) {
    schedule { $0.messages.append(message) }
  }

  func take() -> [DriverMessage] {
    state.withLock { state in
      state.isScheduled = false
      defer { state.messages.removeAll(keepingCapacity: true) }
      return state.messages
    }
  }

  private func schedule(_ append: (inout State) -> Void) {
    let handler = state.withLock { state -> (@MainActor @Sendable () -> Void)? in
      append(&state)
      guard !state.isScheduled, let handler = state.handler else { return nil }
      state.isScheduled = true
      return handler
    }
    if let handler {
      DispatchQueue.main.async { MainActor.assumeIsolated { handler() } }
    }
  }
}
