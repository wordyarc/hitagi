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

extension DriverMessage {
  static func deferringFocusObservations(_ messages: [DriverMessage]) -> [DriverMessage] {
    guard let last = messages.lastIndex(where: \.isDeparture) else { return messages }
    let head = messages[...last]
    return head.filter { !$0.isFocusObservation } + head.filter(\.isFocusObservation)
      + messages[(last + 1)...]
  }

  private var isDeparture: Bool {
    switch self {
    case .event(.appTerminated), .event(.appHiddenChanged(_, isHidden: true)): true
    default: false
    }
  }

  private var isFocusObservation: Bool {
    if case .event(.focusObserved) = self { true } else { false }
  }
}
