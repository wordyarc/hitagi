import Foundation
import HitagiCore

struct SessionPersistence: Sendable {
  private static let saveDelay = 1.0

  private let store: SessionStore
  private let queue: DispatchSerialQueue
  private var saved: SavedSession?
  private var pending = false
  private var isClosed = false

  init(store: SessionStore, queue: DispatchSerialQueue) {
    self.store = store
    self.queue = queue
  }

  func load() -> SavedSession? {
    store.load()
  }

  mutating func scheduleSave(on mailbox: EventMailbox) {
    guard !isClosed, !pending else { return }
    pending = true
    queue.asyncAfter(deadline: .now() + Self.saveDelay) {
      mailbox.post(.saveSession)
    }
  }

  mutating func close(saving session: SavedSession?) {
    save(session)
    isClosed = true
  }

  mutating func save(_ session: SavedSession?) {
    pending = false
    guard !isClosed, let session, session != saved else { return }
    saved = session
    queue.async { [store] in store.save(session) }
  }
}
