public func reduce(_ state: inout CoreState, _ event: Event) -> [Effect] {
  reduce(&state, [event])
}

public func reduce(_ state: inout CoreState, _ events: [Event]) -> [Effect] {
  var effects: [Effect] = []
  var isReconciled = true
  for event in Event.deferringFocusObservations(events) {
    if !isReconciled, event.readsRequests {
      effects += state.reconcile()
    }
    state.revision = state.revision.next()
    state.handle(event, effects: &effects)
    state.arrangeLayouts()
    state.collectGarbage()
    isReconciled = false
  }
  if !isReconciled {
    effects += state.reconcile()
  }
  return coalesce(effects).filter { effect in
    guard case .app(_, .place(let id, _, _)) = effect else { return true }
    return state.windows[id] != nil
  }
}
