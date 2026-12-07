import HitagiCore

struct RoutedEffects<Worker> {
  private(set) var batches: [(worker: Worker, effects: [AppEffect])] = []
  private(set) var requestedFocus: [Revision] = []
  private(set) var settledFocus: [Revision] = []

  init(
    _ effects: [ProcessID: [AppEffect]], workers: [ProcessID: Worker], adoptsSystemFocus: Bool
  ) {
    for (pid, effects) in effects.sorted(by: { $0.key < $1.key }) {
      let worker = workers[pid]
      var submitted: [AppEffect] = []
      for effect in effects {
        if case .focus(_, let revision) = effect {
          requestedFocus.append(revision)
          if adoptsSystemFocus || worker == nil {
            settledFocus.append(revision)
            continue
          }
        }
        submitted.append(effect)
      }
      if let worker, !submitted.isEmpty {
        batches.append((worker, submitted))
      }
    }
  }
}
