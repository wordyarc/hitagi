public enum Event: Sendable, Equatable {
  case windowAppeared(WindowID)
  case windowDisappeared(WindowID)
}

public enum Effect: Sendable, Equatable {}

public struct CoreState: Sendable, Equatable {
  public internal(set) var windows: Set<WindowID> = []

  public init() {}
}

public func reduce(_ state: inout CoreState, _ event: Event) -> [Effect] {
  switch event {
  case .windowAppeared(let id):
    state.windows.insert(id)
  case .windowDisappeared(let id):
    state.windows.remove(id)
  }
  return []
}
