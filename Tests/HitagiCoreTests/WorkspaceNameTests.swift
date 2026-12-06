import Foundation
import HitagiCore
import Testing

struct WorkspaceNameTests {
  @Test func namesSortNaturally() {
    let names: [WorkspaceName] = ["10", "web", "2", "1", "01"]
    #expect(names.sorted() == ["01", "1", "2", "10", "web"])
  }

  @Test func namesEncodeAsPlainStrings() throws {
    let data = try JSONEncoder().encode([
      WorkspaceName(rawValue: "2"): [WorkspaceName(rawValue: "web")]
    ])
    #expect(String(decoding: data, as: UTF8.self) == #"{"2":["web"]}"#)
    #expect(
      try JSONDecoder().decode([WorkspaceName: Int].self, from: Data(#"{"a":1}"#.utf8)) == ["a": 1])
  }
}
