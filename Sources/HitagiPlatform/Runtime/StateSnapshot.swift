import HitagiCore
import Synchronization

final class StateSnapshot: Sendable {
  private let state: Mutex<CoreState>

  init(_ state: CoreState) {
    self.state = Mutex(state)
  }

  var current: CoreState {
    state.withLock { $0 }
  }

  func publish(_ newState: CoreState) {
    state.withLock { $0 = newState }
  }
}
