import Foundation

public struct WindowID: RawRepresentable, Hashable, Comparable, Sendable, Codable {
  public let rawValue: UInt32

  public init(rawValue: UInt32) {
    self.rawValue = rawValue
  }

  public static func < (lhs: WindowID, rhs: WindowID) -> Bool {
    lhs.rawValue < rhs.rawValue
  }
}

public struct ProcessID: RawRepresentable, Hashable, Comparable, Sendable, Codable {
  public let rawValue: Int32

  public init(rawValue: Int32) {
    self.rawValue = rawValue
  }

  public static func < (lhs: ProcessID, rhs: ProcessID) -> Bool {
    lhs.rawValue < rhs.rawValue
  }
}

public struct MonitorID: RawRepresentable, Hashable, Sendable, Codable {
  public let rawValue: String

  public init(rawValue: String) {
    self.rawValue = rawValue
  }
}

public struct WorkspaceName: RawRepresentable, Hashable, Comparable, Sendable, Codable,
  CodingKeyRepresentable, ExpressibleByStringLiteral, CustomStringConvertible
{
  public let rawValue: String

  public init(rawValue: String) {
    self.rawValue = rawValue
  }

  public init(stringLiteral value: String) {
    rawValue = value
  }

  public var description: String { rawValue }

  public static func < (lhs: WorkspaceName, rhs: WorkspaceName) -> Bool {
    switch lhs.rawValue.compare(rhs.rawValue, options: .numeric) {
    case .orderedAscending: true
    case .orderedDescending: false
    case .orderedSame: lhs.rawValue < rhs.rawValue
    }
  }
}

public struct RequestID: RawRepresentable, Hashable, Sendable, Codable {
  public let rawValue: UInt64

  public init(rawValue: UInt64) {
    self.rawValue = rawValue
  }
}

public struct Revision: RawRepresentable, Hashable, Comparable, Sendable, Codable {
  public let rawValue: UInt64

  public init(rawValue: UInt64) {
    self.rawValue = rawValue
  }

  public static let initial = Revision(rawValue: 0)

  func next() -> Revision {
    Revision(rawValue: rawValue + 1)
  }

  public static func < (lhs: Revision, rhs: Revision) -> Bool {
    lhs.rawValue < rhs.rawValue
  }
}

public struct ModeName: RawRepresentable, Hashable, Sendable, Codable, ExpressibleByStringLiteral,
  CustomStringConvertible
{
  public let rawValue: String

  public init(rawValue: String) {
    self.rawValue = rawValue
  }

  public init(stringLiteral value: String) {
    rawValue = value
  }

  public var description: String { rawValue }

  public static let main: ModeName = "main"
}
