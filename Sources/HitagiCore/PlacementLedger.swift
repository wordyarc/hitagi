struct FocusTracking: Hashable, Sendable {
  private var requested: WindowID?
  private(set) var target: WindowID?
  private var pendingRevision = Revision.initial

  func needsRequest(for window: WindowID) -> Bool {
    window != requested
  }

  func accepts(observedAfter revision: Revision) -> Bool {
    revision >= pendingRevision
  }

  mutating func noteRequest(at revision: Revision) {
    pendingRevision = revision
  }

  mutating func noteTarget(_ window: WindowID?, updatesRequest: Bool) {
    if updatesRequest {
      requested = window
    }
    target = window
  }

  mutating func noteObserved(_ window: WindowID) {
    requested = window
  }

  mutating func forgetTarget() {
    target = nil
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
    focus.forgetRequest(for: window)
  }
}
