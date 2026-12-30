struct FocusTracking: Hashable, Sendable {
  private var requested: WindowID?
  private(set) var target: WindowID?
  private(set) var recent: [WindowID] = []
  private(set) var popupOpener: WindowID?
  private(set) var isAwaitingAnswer = false
  private var pendingRevision = Revision.initial

  func needsRequest(for window: WindowID) -> Bool {
    window != requested
  }

  func accepts(observedAfter revision: Revision) -> Bool {
    revision >= pendingRevision
  }

  mutating func noteRequest(at revision: Revision, awaitingAnswer: Bool) {
    pendingRevision = revision
    isAwaitingAnswer = awaitingAnswer
    popupOpener = nil
  }

  mutating func noteAnswered() {
    isAwaitingAnswer = false
  }

  mutating func noteTarget(_ window: WindowID) {
    requested = window
    target = window
  }

  mutating func noteObserved(_ window: WindowID) {
    requested = window
    popupOpener = nil
    recent.removeAll { $0 == window }
    recent.append(window)
  }

  mutating func notePopup(openedFrom window: WindowID?) {
    popupOpener = window
  }

  mutating func forgetPopup() {
    popupOpener = nil
  }

  mutating func remove(_ window: WindowID) {
    forgetRequest(for: window)
    recent.removeAll { $0 == window }
    if popupOpener == window {
      popupOpener = nil
    }
  }

  mutating func forgetTarget() {
    target = nil
  }

  mutating func replace(_ window: WindowID, with replacement: WindowID) {
    if requested == window {
      requested = replacement
    }
    if target == window {
      target = replacement
    }
    if popupOpener == window {
      popupOpener = replacement
    }
    recent = recent.map { $0 == window ? replacement : $0 }
  }

  mutating func forgetRequest(for window: WindowID? = nil) {
    if window == nil || requested == window {
      requested = nil
    }
  }
}

struct PlacementLedger: Hashable, Sendable {
  private struct Request: Hashable, Sendable {
    var placement: Placement?
    var revision = Revision.initial
  }

  private var requests: [WindowID: Request] = [:]
  private var displaced: [WindowID: Rect] = [:]
  var focus = FocusTracking()

  func placement(of window: WindowID) -> Placement? {
    requests[window]?.placement
  }

  func revision(of window: WindowID) -> Revision {
    requests[window]?.revision ?? .initial
  }

  mutating func request(_ placement: Placement, for window: WindowID, at revision: Revision) {
    requests[window] = Request(placement: placement, revision: revision)
  }

  mutating func assume(_ placement: Placement, for window: WindowID) {
    requests[window, default: Request()].placement = placement
  }

  mutating func forget(_ window: WindowID) {
    requests[window]?.placement = nil
  }

  mutating func forgetAll() {
    for window in requests.keys {
      requests[window]?.placement = nil
    }
  }

  mutating func noteDisplaced(_ window: WindowID, from frame: Rect) {
    displaced[window] = displaced[window] ?? frame
  }

  mutating func takeDisplaced() -> [(window: WindowID, origin: Rect)] {
    defer { displaced = [:] }
    return displaced.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
  }

  mutating func remove(_ window: WindowID) {
    requests[window] = nil
    displaced[window] = nil
    focus.remove(window)
  }

  mutating func replace(_ window: WindowID, with replacement: WindowID) {
    requests[replacement] = requests.removeValue(forKey: window)
    displaced[replacement] = displaced.removeValue(forKey: window)
    focus.replace(window, with: replacement)
  }
}
