import HitagiCore
import Synchronization

final class FocusRevisions: Sendable {
  private let requested = Atomic<UInt64>(0)
  private let applied = Atomic<UInt64>(0)

  var lastApplied: Revision {
    Revision(rawValue: applied.load(ordering: .acquiring))
  }

  func request(_ revision: Revision) {
    requested.max(revision.rawValue, ordering: .releasing)
  }

  func isSuperseded(_ revision: Revision) -> Bool {
    requested.load(ordering: .acquiring) > revision.rawValue
  }

  func markApplied(_ revision: Revision) {
    applied.max(revision.rawValue, ordering: .releasing)
  }
}
