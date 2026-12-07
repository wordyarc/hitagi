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
    root.normalize(alternatingOrientation: true)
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
    root.normalize(alternatingOrientation: true)
    #expect(describe(.container(root)) == "v[1 2]")
  }

  @Test func nestedContainersAlternateOrientation() {
    let inner = Container(
      orientation: .horizontal, children: [Child(.window(window(2))), Child(.window(window(3)))])
    var root = Container(
      orientation: .horizontal, children: [Child(.window(window(1))), Child(.container(inner))])
    root.normalize(alternatingOrientation: true)
    #expect(describe(.container(root)) == "h[1 v[2 3]]")
  }

  @Test func nestedOrientationStaysWithoutAlternation() {
    let inner = Container(
      orientation: .horizontal, children: [Child(.window(window(2))), Child(.window(window(3)))])
    var root = Container(
      orientation: .horizontal, children: [Child(.window(window(1))), Child(.container(inner))])
    root.normalize(alternatingOrientation: false)
    #expect(describe(.container(root)) == "h[1 h[2 3]]")
  }
}
