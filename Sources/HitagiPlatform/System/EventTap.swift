import CoreGraphics
import Foundation

protocol EventTap {
  var isEnabled: Bool { get }
  func enable()
  func invalidate()
}

struct SessionEventTap: EventTap {
  private let port: CFMachPort
  private let source: CFRunLoopSource

  init?(callback: @escaping CGEventTapCallBack, context: UnsafeMutableRawPointer) {
    let mask: CGEventMask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
    let port = CGEvent.tapCreate(
      tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .defaultTap,
      eventsOfInterest: mask, callback: callback, userInfo: context)
    self.init(port: port)
  }

  init?(port: CFMachPort?) {
    guard let port else { return nil }
    guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else {
      CFMachPortInvalidate(port)
      return nil
    }
    self.port = port
    self.source = source
    CFRunLoopAddSource(CFRunLoopGetCurrent(), source, .commonModes)
  }

  var isEnabled: Bool {
    CFMachPortIsValid(port) && CGEvent.tapIsEnabled(tap: port)
  }

  func enable() {
    if CFMachPortIsValid(port) { CGEvent.tapEnable(tap: port, enable: true) }
  }

  func invalidate() {
    CFRunLoopRemoveSource(CFRunLoopGetCurrent(), source, .commonModes)
    CFMachPortInvalidate(port)
  }
}
