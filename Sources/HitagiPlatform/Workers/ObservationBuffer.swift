import ApplicationServices
import HitagiCore

struct ObservationBuffer<Element> {
  var created: [Element] = []
  var createdDuringDrag = false
  var destroyed: Set<WindowID> = []
  var frames: Set<WindowID> = []
  var titles: Set<WindowID> = []
  var minimized: [WindowID: Bool] = [:]
  var focusChanged = false

  var isEmpty: Bool {
    created.isEmpty && destroyed.isEmpty && frames.isEmpty && titles.isEmpty
      && minimized.isEmpty && !focusChanged
  }

  mutating func record(_ notification: String, from element: Element, window: WindowID?) {
    switch notification {
    case kAXWindowCreatedNotification:
      created.append(element)
    case kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification,
      kAXApplicationActivatedNotification:
      focusChanged = true
    default:
      guard let window else { return }
      switch notification {
      case kAXUIElementDestroyedNotification: destroyed.insert(window)
      case kAXMovedNotification, kAXResizedNotification: frames.insert(window)
      case kAXWindowMiniaturizedNotification: minimized[window] = true
      case kAXWindowDeminiaturizedNotification: minimized[window] = false
      case kAXTitleChangedNotification: titles.insert(window)
      default: break
      }
    }
  }
}

struct ReadThrottle {
  struct Split: Equatable {
    var due: [WindowID]
    var deferred: Set<WindowID>
    var deadline: UInt64?
  }

  let interval: UInt64
  private var lastRead: [WindowID: UInt64] = [:]

  init(interval: UInt64) {
    self.interval = interval
  }

  func split(_ windows: Set<WindowID>, at now: UInt64) -> Split {
    var split = Split(due: [], deferred: [], deadline: nil)
    for id in windows.sorted() {
      guard let last = lastRead[id], last + interval > now else {
        split.due.append(id)
        continue
      }
      let due = last + interval
      split.deferred.insert(id)
      split.deadline = min(split.deadline ?? due, due)
    }
    return split
  }

  mutating func noteRead(_ window: WindowID, at time: UInt64) {
    lastRead[window] = time
  }

  mutating func forget(_ window: WindowID) {
    lastRead[window] = nil
  }

  mutating func reset() {
    lastRead = [:]
  }
}
