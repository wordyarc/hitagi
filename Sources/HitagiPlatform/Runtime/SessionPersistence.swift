import Foundation
import HitagiCore

@MainActor
final class SessionPersistence {
  private static let saveDelay = 1.0

  private let store: SessionStore
  private let queue: DispatchSerialQueue
  private var saved: SavedSession?
  private var pending: (@MainActor () -> SavedSession?)?
  private var isClosed = false

  init(store: SessionStore, queue: DispatchSerialQueue) {
    self.store = store
    self.queue = queue
  }

  func load() -> SavedSession? {
    store.load()
  }

  func scheduleSave(_ session: @escaping @MainActor () -> SavedSession?) {
    guard !isClosed else { return }
    let isScheduled = pending != nil
    pending = session
    guard !isScheduled else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + Self.saveDelay) { [weak self] in
      MainActor.assumeIsolated {
        guard let self, !self.isClosed, let session = self.pending else { return }
        self.pending = nil
        self.save(session())
      }
    }
  }

  func close(saving session: SavedSession?) {
    isClosed = true
    pending = nil
    save(session)
  }

  private func save(_ session: SavedSession?) {
    guard let session, session != saved else { return }
    saved = session
    queue.async { [store] in store.save(session) }
  }
}
