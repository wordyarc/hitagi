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
  private var traces: [LatencyTrace] = []
  private var submittedAt: UInt64?

  mutating func add(_ effects: [Effect], trace: LatencyTrace?, at time: UInt64) {
    for effect in effects {
      add(effect)
    }
    if let trace {
      traces.append(trace)
    }
    submittedAt = submittedAt ?? time
  }

  mutating func add(_ effect: Effect) {
    switch effect {
    case .place(let window, _, let placement, let revision):
      placements[window] = PendingPlacement(
        window: window, placement: placement, revision: revision)
    case .focus(let window, _, let revision):
      focus = PendingFocus(window: window, revision: revision)
    case .close(let window, _):
      placements[window] = nil
      if !closes.contains(window) {
        closes.append(window)
      }
    case .requestSnapshot:
      wantsSnapshot = true
    case .coverParkedWindows, .showTabBars, .outlineSelection, .releaseFocus, .registerHotkeys,
      .hotkeyFailed, .spawn, .reloadConfig, .reply, .broadcast:
      break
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

  mutating func takeFocus() -> PendingFocus? {
    defer { focus = nil }
    return focus
  }

  mutating func take() -> WorkerBatch {
    var batch = WorkerBatch(
      focus: focus, closes: closes, wantsSnapshot: wantsSnapshot, traces: traces,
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
    traces = []
    submittedAt = nil
    return batch
  }
}
