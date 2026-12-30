import HitagiCore
import Synchronization

struct KeyPress: Sendable {
  let hotkey: Hotkey
  let source: HotkeySource
  let received: UInt64
  let delay: UInt64
}

final class WorkerEventSource: Sendable {
  let pid: ProcessID
  private let inbox: EventInbox

  init(pid: ProcessID, inbox: EventInbox) {
    self.pid = pid
    self.inbox = inbox
  }

  func post(_ event: Event) {
    post(contentsOf: [event])
  }

  func post(contentsOf events: [Event]) {
    if !events.isEmpty { inbox.post(.observations(self, events)) }
  }
}

struct InputBindings: Sendable {
  private var transitions: [BindingState: [Hotkey: BindingState]] = [:]
  private(set) var current: BindingState
  var isEmpty: Bool { transitions[current]?.isEmpty ?? true }
  var keys: [Hotkey] { transitions[current].map { Array($0.keys) } ?? [] }

  init(_ state: CoreState) {
    current = state.bindingState
    guard state.hasLoadedConfig, state.readiness.isSessionActive else { return }
    for mode in state.config.modes {
      for enabled in [true, false] {
        let from = BindingState(mode: mode.name, isEnabled: enabled)
        let bindings = from.bindings(in: state.config, secureInput: state.isSecureInputEnabled)
        var keys: [Hotkey: BindingState] = [:]
        for binding in bindings where keys[binding.hotkey] == nil {
          keys[binding.hotkey] = from.afterPressing(binding, in: state.config)
        }
        transitions[from] = keys
      }
    }
  }

  mutating func accept(_ hotkey: Hotkey) -> Bool {
    guard let next = transitions[current]?[hotkey] else { return false }
    current = next
    return true
  }
}

enum HotkeySource: Sendable {
  case carbon, tap
}

final class EventInbox: Sendable {
  private struct State {
    var messages: [EventLoop.Message] = []
    var handler: (@Sendable () -> Void)?
    var isClosed = false
    var source = HotkeySource.carbon
    var bindings: InputBindings?
    var pendingChanges = 0
  }

  private let state = Mutex(State())

  func setHandler(_ handler: @escaping @Sendable () -> Void) {
    let pending = state.withLock {
      $0.handler = handler
      return !$0.messages.isEmpty
    }
    if pending { handler() }
  }

  func close() {
    state.withLock {
      $0.isClosed = true
      $0.handler = nil
    }
  }

  func acceptHotkeys(from source: HotkeySource) {
    state.withLock { $0.source = source }
  }

  var carbonKeys: [Hotkey] {
    let bindings = state.withLock { $0.source == .carbon && !$0.isClosed ? $0.bindings : nil }
    return bindings?.keys ?? []
  }

  func install(_ bindings: InputBindings, completing changes: Int) {
    let previous = state.withLock {
      precondition(changes <= $0.pendingChanges)
      let previous = $0.bindings
      $0.bindings = bindings
      $0.pendingChanges -= changes
      return previous
    }
    withExtendedLifetime(previous) {}
  }

  @discardableResult
  func press(
    _ hotkey: Hotkey, from source: HotkeySource, delay: UInt64,
    received: UInt64 = uptimeNanoseconds(), onBindingsChange: () -> Void = {}
  ) -> Bool {
    var wake: (@Sendable () -> Void)?
    var changed = false
    let accepted = state.withLock { state in
      guard !state.isClosed, state.source == source, state.pendingChanges == 0 else { return false }
      let previous = state.bindings?.current
      guard state.bindings?.accept(hotkey) == true else { return false }
      changed = state.bindings?.current != previous
      if state.messages.isEmpty { wake = state.handler }
      let press = KeyPress(hotkey: hotkey, source: source, received: received, delay: delay)
      state.messages.append(.press(press))
      return true
    }
    wake?()
    if changed { onBindingsChange() }
    return accepted
  }

  func post(_ event: Event) {
    post(.event(event))
  }

  func post(_ message: EventLoop.Message) {
    let changesBindings = message.changesBindings
    let wake = state.withLock { state -> (@Sendable () -> Void)? in
      guard !state.isClosed else { return nil }
      if changesBindings { state.pendingChanges += 1 }
      let wake = state.messages.isEmpty ? state.handler : nil
      state.messages.append(message)
      return wake
    }
    wake?()
  }

  func take() -> [EventLoop.Message] {
    state.withLock {
      let messages = $0.messages
      $0.messages = []
      return messages
    }
  }
}
