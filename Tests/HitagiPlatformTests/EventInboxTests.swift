import Dispatch
import HitagiCore
import Testing

@testable import HitagiPlatform

@MainActor
private final class EventCollector {
  var events: [Event] = []
  var waiter: CheckedContinuation<Void, Never>?
  var expected = 0

  func receive(_ messages: [EventLoop.Message]) {
    MainActor.assertIsolated()
    for message in messages {
      switch message {
      case .event(let event): events.append(event)
      case .observations(_, let batch): events += batch
      default: Issue.record("Unexpected message")
      }
    }
    if events.count >= expected {
      waiter?.resume()
      waiter = nil
    }
  }
}

@Suite(.timeLimit(.minutes(1)))
struct EventInboxTests {
  @Test @MainActor func postsFromManyThreadsReachTheConsumerInOrder() async {
    let producers = 8
    let posts = 5_000
    let inbox = EventInbox()
    let collector = EventCollector()
    collector.expected = producers * posts
    inbox.setHandler {
      DispatchQueue.main.async { collector.receive(inbox.take()) }
    }
    defer { inbox.close() }
    await withCheckedContinuation { waiter in
      collector.waiter = waiter
      DispatchQueue.global().async {
        DispatchQueue.concurrentPerform(iterations: producers) { producer in
          let worker = WorkerEventSource(pid: ProcessID(rawValue: Int32(producer)), inbox: inbox)
          for index in 0..<posts {
            let event = Event.windowTitleChanged(WindowID(rawValue: UInt32(producer)), "\(index)")
            if index.isMultiple(of: 3) {
              worker.post(contentsOf: [event])
            } else {
              inbox.post(event)
            }
          }
        }
      }
    }
    #expect(collector.events.count == producers * posts)
    for producer in 0..<producers {
      let indices = collector.events.compactMap { event -> Int? in
        guard case .windowTitleChanged(let id, let title) = event, id.rawValue == producer
        else { return nil }
        return Int(title)
      }
      #expect(indices == Array(0..<posts))
    }
    #expect(inbox.take().isEmpty)
  }
}
