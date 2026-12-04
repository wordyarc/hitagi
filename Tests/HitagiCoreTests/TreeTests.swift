import Testing

@testable import HitagiCore

struct TreeTests {
  @Test func normalizationRemovesEmptyAndFlattensSingleChildContainers() {
    var root = Container(
      orientation: .horizontal,
      children: [
        Child(.window(window(1))),
        Child(.container(Container(orientation: .vertical))),
        Child(
          .container(Container(orientation: .vertical, children: [Child(.window(window(2)))])),
          weight: 3),
      ]
    )
    root.normalize(flattening: true, alternatingOrientation: true)
    #expect(root.children == [Child(.window(window(1))), Child(.window(window(2)), weight: 3)])
  }

  @Test func rootAdoptsItsOnlyContainer() {
    var root = Container(
      orientation: .horizontal,
      children: [
        Child(
          .container(
            Container(
              orientation: .vertical,
              children: [Child(.window(window(1))), Child(.window(window(2)))])
          )
        )
      ]
    )
    root.normalize(flattening: true, alternatingOrientation: true)
    #expect(describe(.container(root)) == "v[1 2]")
  }

  @Test func nestedContainersAlternateOrientation() {
    let inner = Container(
      orientation: .horizontal, children: [Child(.window(window(2))), Child(.window(window(3)))])
    var root = Container(
      orientation: .horizontal, children: [Child(.window(window(1))), Child(.container(inner))])
    root.normalize(flattening: true, alternatingOrientation: true)
    #expect(describe(.container(root)) == "h[1 v[2 3]]")
  }

  @Test func normalizationKeepsStructureWhenDisabled() {
    let inner = Container(orientation: .horizontal, children: [Child(.window(window(2)))])
    var root = Container(
      orientation: .horizontal, children: [Child(.window(window(1))), Child(.container(inner))])
    root.normalize(flattening: false, alternatingOrientation: false)
    #expect(describe(.container(root)) == "h[1 h[2]]")
  }

  @Test func pathsAddressNestedWindows() {
    let inner = Container(
      orientation: .vertical, children: [Child(.window(window(2))), Child(.window(window(3)))])
    var root = Container(
      orientation: .horizontal, children: [Child(.window(window(1))), Child(.container(inner))])
    #expect(root.path(to: window(3)) == [1, 1])
    #expect(root.path(to: window(9)) == nil)
    root.insert(.window(window(4)), at: [1, 0])
    #expect(describe(.container(root)) == "h[1 v[4 2 3]]")
    root.remove(window(2))
    #expect(root.windows == [window(1), window(4), window(3)])
  }
}
