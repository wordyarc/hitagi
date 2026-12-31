import Dispatch

extension DispatchSerialQueue {
  func async<Target: Actor>(
    on actor: Target, _ body: @escaping @Sendable (isolated Target) -> Void
  ) {
    async { actor.assumeIsolated(body) }
  }
}
