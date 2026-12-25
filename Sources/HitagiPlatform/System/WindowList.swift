import CoreGraphics
import Foundation
import HitagiCore

struct WindowListEntry: Hashable, Sendable {
  var id: WindowID
  var pid: ProcessID
  var layer: Int
  var isOnScreen: Bool
}

enum WindowList {
  static func entries() -> [WindowListEntry]? {
    let options: CGWindowListOption = [.optionAll, .excludeDesktopElements]
    guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]],
      !list.isEmpty
    else { return nil }
    return list.compactMap(entry)
  }

  static func onScreen() -> Set<WindowID> {
    let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
    return Set((list ?? []).compactMap(entry).map(\.id))
  }

  static func entries(of windows: some Collection<WindowID>) -> [WindowID: WindowListEntry] {
    guard !windows.isEmpty else { return [:] }
    var values = windows.map { UnsafeRawPointer(bitPattern: UInt($0.rawValue)) }
    let array = CFArrayCreate(nil, &values, values.count, nil)
    let list = CGWindowListCreateDescriptionFromArray(array) as? [[String: Any]] ?? []
    return Dictionary(list.compactMap(entry).map { ($0.id, $0) }) { first, _ in first }
  }

  static func entry(_ info: [String: Any]) -> WindowListEntry? {
    guard let number = info[kCGWindowNumber as String] as? NSNumber,
      let pid = info[kCGWindowOwnerPID as String] as? NSNumber,
      let layer = info[kCGWindowLayer as String] as? NSNumber
    else { return nil }
    return WindowListEntry(
      id: WindowID(rawValue: number.uint32Value),
      pid: ProcessID(rawValue: pid.int32Value),
      layer: layer.intValue,
      isOnScreen: (info[kCGWindowIsOnscreen as String] as? NSNumber)?.boolValue ?? false
    )
  }
}

struct WindowListSchedule {
  static let idleInterval: UInt64 = 30_000_000_000

  private var lastRequest: UInt64?
  private var isActive = true

  func isDue(at now: UInt64) -> Bool {
    guard !isActive, let lastRequest else { return true }
    return now >= lastRequest + Self.idleInterval
  }

  mutating func note(_ events: [Event]) {
    isActive =
      isActive
      || events.contains { event in
        if case .windowTitleChanged = event { false } else { true }
      }
  }

  mutating func noteRequest(at now: UInt64) {
    lastRequest = now
    isActive = false
  }
}

struct WindowListChanges: Hashable, Sendable {
  var vanished: [WindowID] = []
  var staleOwners: [ProcessID] = []
}

struct WindowListReconciler {
  private var reported: Set<WindowID> = []
  private var departed: Set<WindowID> = []

  mutating func noteReported(_ windows: some Sequence<WindowID>) {
    reported.formUnion(windows)
  }

  mutating func noteDestroyed(_ window: WindowID) {
    reported.remove(window)
  }

  mutating func reset() {
    reported = []
    departed = []
  }

  mutating func reconcile(
    known: Set<WindowID>, shown: Set<WindowID>, entries: [WindowListEntry], ownPID: ProcessID
  ) -> WindowListChanges {
    let present = Set(entries.map(\.id))
    let windows = entries.filter { $0.layer == 0 && $0.pid != ownPID }
    let ownersOnScreen = Set(windows.filter(\.isOnScreen).map(\.pid))
    var owners: Set<ProcessID> = []
    for entry in windows where entry.isOnScreen && reported.insert(entry.id).inserted {
      owners.insert(entry.pid)
    }
    let offScreen = Set(windows.filter { !$0.isOnScreen && shown.contains($0.id) }.map(\.id))
    for entry in windows
    where offScreen.contains(entry.id) && ownersOnScreen.contains(entry.pid)
      && departed.insert(entry.id).inserted
    {
      owners.insert(entry.pid)
    }
    departed.formIntersection(offScreen)
    return WindowListChanges(
      vanished: known.subtracting(present).sorted(), staleOwners: owners.sorted())
  }
}
