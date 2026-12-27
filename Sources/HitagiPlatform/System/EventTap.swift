import CoreGraphics
import Foundation

protocol EventTap {
  var isEnabled: Bool { get }
  func enable()
  func invalidate()
}

struct SessionEventTap: EventTap {
  enum Input {
    case keyboard
    case mouse

    var mask: CGEventMask {
      switch self {
      case .keyboard: (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
      case .mouse:
        (1 << CGEventType.leftMouseDown.rawValue) | (1 << CGEventType.leftMouseUp.rawValue)
      }
    }
  }

  private let port: CFMachPort
  private let source: CFRunLoopSource

  init?(_ input: Input, callback: @escaping CGEventTapCallBack, context: UnsafeMutableRawPointer) {
    let port = CGEvent.tapCreate(
      tap: input == .mouse ? .cgAnnotatedSessionEventTap : .cgSessionEventTap,
      place: .tailAppendEventTap, options: input == .mouse ? .listenOnly : .defaultTap,
      eventsOfInterest: input.mask, callback: callback, userInfo: context)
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
