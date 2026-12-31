import HitagiCore

struct PendingPlacement: Hashable, Sendable {
  var window: WindowID
  var placement: Placement
  var revision: Revision
}

struct PendingFocus: Hashable, Sendable {
  var window: WindowID
  var revision: Revision
}

struct WorkerBatch: Hashable, Sendable {
  var shown: [PendingPlacement] = []
  var focus: PendingFocus?
  var hidden: [PendingPlacement] = []
  var closes: [WindowID] = []
  var wantsSnapshot = false
  var traces: [LatencyTrace] = []
  var submittedAt: UInt64?

  var changesWindows: Bool {
    !shown.isEmpty || focus != nil || !hidden.isEmpty || !closes.isEmpty
  }

  var isEmpty: Bool {
    !changesWindows && !wantsSnapshot
  }
}

struct WorkerInbox: Sendable {
  var isDrainScheduled = false
  private var placements: [WindowID: PendingPlacement] = [:]
  private var focus: PendingFocus?
  private var closes: [WindowID] = []
  private var wantsSnapshot = false
  private var traces = LatencyBuffer<LatencyTrace>(capacity: LatencyLog.sampleCapacity)
  private var submittedAt: UInt64?

  mutating func add(_ effects: [AppEffect], trace: LatencyTrace?, at time: UInt64) {
    for effect in effects {
      add(effect)
    }
    if let trace {
      traces.record(trace)
    }
    submittedAt = submittedAt ?? time
  }

  mutating func add(_ effect: AppEffect) {
    switch effect {
    case .place(let window, let placement, let revision):
      placements[window] = PendingPlacement(
        window: window, placement: placement, revision: revision)
    case .focus(let window, let revision):
      focus = PendingFocus(window: window, revision: revision)
    case .close(let window):
      placements[window] = nil
      if !closes.contains(window) {
        closes.append(window)
      }
    case .snapshot:
      wantsSnapshot = true
    }
  }

  mutating func discard(_ window: WindowID) {
    placements[window] = nil
    closes.removeAll { $0 == window }
  }

  mutating func restore(_ unapplied: [PendingPlacement]) {
    for placement in unapplied where placements[placement.window] == nil {
      placements[placement.window] = placement
    }
  }

  mutating func skipFocus() -> (focus: PendingFocus?, cancelled: [LatencyTrace]) {
    defer { focus = nil }
    guard placements.isEmpty, closes.isEmpty, !wantsSnapshot else { return (focus, []) }
    submittedAt = nil
    return (focus, takeTraces())
  }

  mutating func takeTraces() -> [LatencyTrace] {
    defer { traces = LatencyBuffer(capacity: LatencyLog.sampleCapacity) }
    return traces.values
  }

  mutating func takeInterruption() -> WorkerBatch? {
    guard !placements.isEmpty || focus != nil, closes.isEmpty, !wantsSnapshot else { return nil }
    return take()
  }

  mutating func take() -> WorkerBatch {
    var batch = WorkerBatch(
      focus: focus, closes: closes, wantsSnapshot: wantsSnapshot, traces: takeTraces(),
      submittedAt: submittedAt)
    for placement in placements.values.sorted(by: { $0.window < $1.window }) {
      if case .frame = placement.placement {
        batch.shown.append(placement)
      } else {
        batch.hidden.append(placement)
      }
    }
    placements = [:]
    focus = nil
    closes = []
    wantsSnapshot = false
    submittedAt = nil
    return batch
  }
}
