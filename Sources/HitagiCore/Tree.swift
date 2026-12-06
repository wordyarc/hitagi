public struct Container: Hashable, Sendable, Codable {
  public var orientation: Orientation
  public var layout: ContainerLayout
  public var children: [Child]

  public init(
    orientation: Orientation, layout: ContainerLayout = .tiles, children: [Child] = []
  ) {
    self.orientation = orientation
    self.layout = layout
    self.children = children
  }
}

public enum ContainerLayout: Hashable, Sendable, Codable {
  case tiles
  case tabbed
  case stacked
}

public struct Child: Hashable, Sendable, Codable {
  public var node: Node
  public var weight: Double

  public init(_ node: Node, weight: Double = 1) {
    self.node = node
    self.weight = weight
  }
}

public enum Node: Hashable, Sendable, Codable {
  case window(WindowID)
  case container(Container)

  public var windows: [WindowID] {
    switch self {
    case .window(let id): [id]
    case .container(let container): container.windows
    }
  }

  func contains(_ window: WindowID) -> Bool {
    switch self {
    case .window(let id): id == window
    case .container(let container): container.contains(window)
    }
  }

  func containsAny(of windows: Set<WindowID>) -> Bool {
    switch self {
    case .window(let id): windows.contains(id)
    case .container(let container): container.children.contains { $0.node.containsAny(of: windows) }
    }
  }

  var containsWindows: Bool {
    switch self {
    case .window: true
    case .container(let container): container.containsWindows
    }
  }
}

typealias TreePath = [Int]

extension Container {
  public var windows: [WindowID] {
    children.flatMap(\.node.windows)
  }

  var showsTabs: Bool {
    layout != .tiles
  }

  var axis: Orientation {
    axis(of: layout)
  }

  func nextLayout(in layouts: [ContainerLayout]) -> ContainerLayout {
    guard !layouts.contains(layout) else { return layouts.cycled(after: layout) }
    return layouts.first { axis(of: $0) == axis } ?? layouts[0]
  }

  private func axis(of layout: ContainerLayout) -> Orientation {
    switch layout {
    case .tiles: orientation
    case .tabbed: .horizontal
    case .stacked: .vertical
    }
  }

  func contains(_ window: WindowID) -> Bool {
    children.contains { $0.node.contains(window) }
  }

  var containsWindows: Bool {
    children.contains { $0.node.containsWindows }
  }

  func path(to window: WindowID) -> TreePath? {
    for (index, child) in children.enumerated() {
      switch child.node {
      case .window(let id) where id == window:
        return [index]
      case .container(let container):
        if let path = container.path(to: window) {
          return [index] + path
        }
      case .window:
        continue
      }
    }
    return nil
  }

  func node(at path: some Collection<Int>) -> Node {
    guard let index = path.first else { return .container(self) }
    let node = children[index].node
    guard path.count > 1, case .container(let container) = node else { return node }
    return container.node(at: path.dropFirst())
  }

  func container(at path: some Collection<Int>) -> Container {
    guard case .container(let container) = node(at: path) else {
      preconditionFailure("No container at \(Array(path))")
    }
    return container
  }

  mutating func modifyContainer<Result>(
    at path: some Collection<Int>,
    _ body: (inout Container) -> Result
  ) -> Result {
    guard let index = path.first else { return body(&self) }
    guard case .container(var container) = children[index].node else {
      preconditionFailure("No container at \(Array(path))")
    }
    let result = container.modifyContainer(at: path.dropFirst(), body)
    children[index].node = .container(container)
    return result
  }

  @discardableResult
  mutating func removeChild(at path: TreePath) -> Child {
    modifyContainer(at: path.dropLast()) { $0.children.remove(at: path[path.count - 1]) }
  }

  mutating func insert(_ node: Node, at path: TreePath, weight: Double? = nil) {
    modifyContainer(at: path.dropLast()) { container in
      let weight = weight ?? container.averageWeight
      container.children.insert(Child(node, weight: weight), at: path[path.count - 1])
    }
  }

  @discardableResult
  mutating func remove(_ window: WindowID) -> Bool {
    guard let path = path(to: window) else { return false }
    removeChild(at: path)
    return true
  }

  mutating func swap(_ first: WindowID, _ second: WindowID) {
    guard let a = path(to: first), let b = path(to: second) else { return }
    modifyContainer(at: a.dropLast()) { $0.children[a[a.count - 1]].node = .window(second) }
    modifyContainer(at: b.dropLast()) { $0.children[b[b.count - 1]].node = .window(first) }
  }

  @discardableResult
  mutating func turn(at path: some Collection<Int>, to orientations: [Orientation])
    -> Orientation
  {
    modifyContainer(at: path) { container in
      if !container.showsTabs || !orientations.contains(container.orientation) {
        container.orientation = orientations.cycled(after: container.orientation)
      }
      container.layout = .tiles
      return container.orientation
    }
  }

  mutating func replace(_ window: WindowID, with replacement: WindowID) {
    for index in children.indices {
      switch children[index].node {
      case .window(let id) where id == window:
        children[index].node = .window(replacement)
      case .container(var container):
        container.replace(window, with: replacement)
        children[index].node = .container(container)
      case .window:
        continue
      }
    }
  }

  func pruned(keeping windows: Set<WindowID>) -> Container {
    var pruned = self
    pruned.children = children.compactMap { child in
      switch child.node {
      case .window(let id):
        return windows.contains(id) ? child : nil
      case .container(let container):
        let inner = container.pruned(keeping: windows)
        return inner.children.isEmpty ? nil : Child(.container(inner), weight: child.weight)
      }
    }
    return pruned
  }

  var averageWeight: Double {
    children.isEmpty ? 1 : children.reduce(0) { $0 + $1.weight } / Double(children.count)
  }

  mutating func removeEmptyContainers() {
    children = children.compactMap { child in
      guard case .container(var container) = child.node else { return child }
      container.removeEmptyContainers()
      return container.children.isEmpty ? nil : Child(.container(container), weight: child.weight)
    }
  }

  mutating func normalize(alternatingOrientation: Bool) {
    normalizeChildren()
    if children.count == 1, case .container(let only) = children[0].node {
      self = only
    }
    if alternatingOrientation {
      alternateNestedOrientation()
    }
  }

  private mutating func normalizeChildren() {
    children = children.compactMap { child in
      guard case .container(var container) = child.node else { return child }
      container.normalizeChildren()
      if container.children.isEmpty {
        return nil
      }
      if container.children.count == 1 {
        return Child(container.children[0].node, weight: child.weight)
      }
      return Child(.container(container), weight: child.weight)
    }
  }

  private mutating func alternateNestedOrientation() {
    for index in children.indices {
      guard case .container(var container) = children[index].node else { continue }
      if !showsTabs, !container.showsTabs {
        container.orientation = orientation.opposite
      }
      container.alternateNestedOrientation()
      children[index].node = .container(container)
    }
  }

  mutating func balance() {
    for index in children.indices {
      children[index].weight = 1
      if case .container(var container) = children[index].node {
        container.balance()
        children[index].node = .container(container)
      }
    }
  }
}
