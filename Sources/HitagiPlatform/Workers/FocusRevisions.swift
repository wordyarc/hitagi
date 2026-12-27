import HitagiCore
import Synchronization

protocol FocusTarget {
  func makeMain() throws(AXFailure)
  func raise() throws(AXFailure)
  func activate() -> Bool
  func makeFrontmost() throws(AXFailure)
}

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

  func apply(_ revision: Revision, to target: some FocusTarget) throws(AXFailure) -> Bool {
    guard !isSuperseded(revision) else { return false }
    try target.makeMain()
    guard !isSuperseded(revision) else { return false }
    try target.raise()
    guard !isSuperseded(revision) else { return false }
    if !target.activate() {
      guard !isSuperseded(revision) else { return false }
      try target.makeFrontmost()
    }
    return !isSuperseded(revision)
  }
}
