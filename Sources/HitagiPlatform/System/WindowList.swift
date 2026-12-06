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
  static func entries() -> [WindowListEntry] {
    let options: CGWindowListOption = [.optionAll, .excludeDesktopElements]
    guard let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else {
      return []
    }
    return list.compactMap(entry)
  }

  static func onScreen() -> Set<WindowID> {
    let list = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]]
    return Set((list ?? []).compactMap(entry).map(\.id))
  }

  static func levels(of windows: [WindowID]) -> [WindowID: Int] {
    guard !windows.isEmpty else { return [:] }
    var values = windows.map { UnsafeRawPointer(bitPattern: UInt($0.rawValue)) }
    let array = CFArrayCreate(nil, &values, values.count, nil)
    let list = CGWindowListCreateDescriptionFromArray(array) as? [[String: Any]] ?? []
    return Dictionary(list.compactMap(entry).map { ($0.id, $0.layer) }) { first, _ in first }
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

  mutating func noteActivity() {
    isActive = true
  }

  mutating func noteRequest(at now: UInt64) {
    lastRequest = now
    isActive = false
  }
}

struct WindowListChanges: Hashable, Sendable {
  var vanished: [WindowID] = []
  var unknownOwners: [ProcessID] = []
}

struct WindowListReconciler {
  private var reported: Set<WindowID> = []

  mutating func noteReported(_ windows: some Sequence<WindowID>) {
    reported.formUnion(windows)
  }

  mutating func noteDestroyed(_ window: WindowID) {
    reported.remove(window)
  }

  mutating func reset() {
    reported = []
  }

  mutating func reconcile(
    known: Set<WindowID>, entries: [WindowListEntry], ownPID: ProcessID
  ) -> WindowListChanges {
    let present = Set(entries.map(\.id))
    var owners: Set<ProcessID> = []
    for entry in entries
    where entry.layer == 0 && entry.isOnScreen && entry.pid != ownPID
      && reported.insert(entry.id).inserted
    {
      owners.insert(entry.pid)
    }
    return WindowListChanges(
      vanished: known.subtracting(present).sorted(), unknownOwners: owners.sorted())
  }
}
