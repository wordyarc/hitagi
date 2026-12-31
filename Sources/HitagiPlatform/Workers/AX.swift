import ApplicationServices
import Foundation
import HitagiCore

enum AX {
  static let messagingTimeout: Float = 0.5
  static let probeTimeout: Float = 0.1
  static let fullScreenAttribute = "AXFullScreen"
  static let enhancedUserInterfaceAttribute = "AXEnhancedUserInterface"
  static let trustedCheckPromptOption = "AXTrustedCheckOptionPrompt"

  fileprivate typealias GetWindow =
    @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError

  fileprivate static let getWindow: GetWindow? = dlsym(
    UnsafeMutableRawPointer(bitPattern: -2), "_AXUIElementGetWindow"
  ).map { unsafeBitCast($0, to: GetWindow.self) }

  static func activateOwnApplication(ifCurrent isCurrent: () -> Bool) throws(AXFailure) {
    let element = AXUIElementCreateApplication(getpid())
    AXUIElementSetMessagingTimeout(element, messagingTimeout)
    guard isCurrent() else { return }
    try element.set(kAXFrontmostAttribute, to: true as CFBoolean)
  }

  static func point(_ value: CFTypeRef?) -> CGPoint? {
    var point = CGPoint.zero
    guard let value = axValue(value), AXValueGetValue(value, .cgPoint, &point) else { return nil }
    return point
  }

  static func size(_ value: CFTypeRef?) -> CGSize? {
    var size = CGSize.zero
    guard let value = axValue(value), AXValueGetValue(value, .cgSize, &size) else { return nil }
    return size
  }

  static func bool(_ value: CFTypeRef?) -> Bool? {
    (value as? NSNumber)?.boolValue
  }

  static func string(_ value: CFTypeRef?) -> String? {
    value as? String
  }

  static func element(_ value: CFTypeRef?) -> AXUIElement? {
    guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
    return (value as! AXUIElement)
  }

  static func elements(_ value: CFTypeRef?) -> [AXUIElement] {
    guard let value, CFGetTypeID(value) == CFArrayGetTypeID() else { return [] }
    return (value as! [AnyObject]).compactMap(element)
  }

  static func value(_ point: Point) -> AXValue {
    var point = CGPoint(point)
    return AXValueCreate(.cgPoint, &point)!
  }

  static func value(_ size: Size) -> AXValue {
    var size = CGSize(size)
    return AXValueCreate(.cgSize, &size)!
  }

  private static func axValue(_ value: CFTypeRef?) -> AXValue? {
    guard let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
    return (value as! AXValue)
  }
}

struct AXFailure: Error, Hashable {
  let code: AXError

  var isTimeout: Bool { code == .cannotComplete }
  var isGone: Bool { code == .invalidUIElement }
}

extension AXUIElement {
  var windowID: WindowID? {
    try? readWindowID()
  }

  func readWindowID() throws(AXFailure) -> WindowID? {
    var id: CGWindowID = 0
    guard let getWindow = AX.getWindow else { return nil }
    let code = getWindow(self, &id)
    guard code == .success else { throw AXFailure(code: code) }
    return id == 0 ? nil : WindowID(rawValue: id)
  }

  func value(of attribute: String, reportingUnsupported: Bool = false) throws(AXFailure)
    -> CFTypeRef?
  {
    var value: CFTypeRef?
    let code = AXUIElementCopyAttributeValue(self, attribute as CFString, &value)
    switch code {
    case .success: return value
    case .noValue: return nil
    case .attributeUnsupported where !reportingUnsupported: return nil
    default: throw AXFailure(code: code)
    }
  }

  func values(of attributes: [String]) throws(AXFailure) -> [CFTypeRef?] {
    var values: CFArray?
    let code = AXUIElementCopyMultipleAttributeValues(
      self, attributes as CFArray, AXCopyMultipleAttributeOptions(), &values)
    guard code == .success else { throw AXFailure(code: code) }
    let array = (values as [AnyObject]?) ?? []
    guard array.count == attributes.count else { throw AXFailure(code: .failure) }
    return array.map { value in
      guard CFGetTypeID(value) == AXValueGetTypeID(),
        AXValueGetType(value as! AXValue) == .axError
      else { return value }
      return nil
    }
  }

  func sheetParent() throws(AXFailure) -> AXUIElement? {
    let values = try values(of: [kAXRoleAttribute, kAXParentAttribute])
    guard AX.string(values[0]) == kAXSheetRole else { return nil }
    return AX.element(values[1])
  }

  func set(_ attribute: String, to value: CFTypeRef) throws(AXFailure) {
    let code = AXUIElementSetAttributeValue(self, attribute as CFString, value)
    guard code == .success else { throw AXFailure(code: code) }
  }

  func perform(_ action: String) throws(AXFailure) {
    let code = AXUIElementPerformAction(self, action as CFString)
    guard code == .success else { throw AXFailure(code: code) }
  }
}

extension AXUIElement: EnhancedUITarget {
  func readEnhancedUI() throws(AXFailure) -> Bool? {
    try Diagnostics.axSignposts.measure("read enhanced UI") { () throws(AXFailure) in
      AX.bool(try value(of: AX.enhancedUserInterfaceAttribute, reportingUnsupported: true))
    }
  }

  func setEnhancedUI(_ enabled: Bool) throws(AXFailure) {
    try Diagnostics.axSignposts.measure("set enhanced UI") { () throws(AXFailure) in
      try set(AX.enhancedUserInterfaceAttribute, to: enabled as CFBoolean)
    }
  }
}
