extension CoreState {
  mutating func settleDisplacedWindows(droppedAt location: Point) {
    for id in windows.keys.sorted() {
      guard let window = windows[id], let origin = window.displacedFrom else { continue }
      windows[id]?.displacedFrom = nil
      if canManageWindows, window.kind == .tiling, case .frame(let laidOut)? = window.requested {
        let isResized =
          abs(window.frame.width - origin.width) >= 1
          || abs(window.frame.height - origin.height) >= 1
        if isResized {
          if workspaces[window.workspace]?.fullscreenWindow != id {
            resizeEdges(of: id, from: origin, to: window.frame, laidOutAt: laidOut)
          }
        } else if let name = visibleWorkspace(at: location), name != window.workspace {
          drop(id, at: location, into: name)
        } else if let target = tile(at: location, in: window.workspace, excluding: id) {
          swapWindows(id, target, in: window.workspace)
        }
      }
      windows[id]?.requested = nil
    }
    for id in windows.keys.sorted() {
      moveFloatingWindowToItsMonitor(id)
    }
  }

  mutating func moveFloatingWindowToItsMonitor(_ id: WindowID) {
    guard canManageWindows, let window = windows[id], window.kind == .floating, isLaidOut(id),
      isVisible(window.workspace), workspaces[window.workspace]?.fullscreenWindow != id,
      let name = visibleWorkspace(at: window.floatingFrame.center), name != window.workspace
    else { return }
    let isFocused = focusedWindow == id
    detach(id)
    insert(id, into: name)
    if isFocused {
      focus(id)
    }
  }

  mutating func focusEmptyMonitor(clickedAt location: Point) {
    guard canManageWindows,
      let monitor = monitors.first(where: { $0.visibleFrame.contains(location) }),
      let name = visibleWorkspaces[monitor.id], name != focusedWorkspace, frames(of: name).isEmpty
    else { return }
    focusWorkspace(name)
    focusTarget = nil
  }

  private func visibleWorkspace(at location: Point) -> String? {
    monitors.first { $0.frame.contains(location) }.flatMap { visibleWorkspaces[$0.id] }
  }

  private mutating func drop(_ id: WindowID, at location: Point, into name: String) {
    let target = tile(at: location, in: name, excluding: id)
    let before = target.flatMap { target -> Bool? in
      guard let space = workspaces[name], let path = space.root.path(to: target),
        let frame = frames(of: name)[target]
      else { return nil }
      return switch space.root.container(at: path.dropLast()).orientation {
      case .horizontal: location.x < frame.center.x
      case .vertical: location.y < frame.center.y
      }
    }
    detach(id)
    insert(id, into: name, beside: target, before: before ?? false)
    focus(id)
  }

  private func tile(at location: Point, in workspace: String, excluding id: WindowID) -> WindowID? {
    frames(of: workspace).sorted { $0.key < $1.key }.first { other, frame in
      other != id && frame.contains(location) && workspaces[workspace]?.root.contains(other) == true
    }?.key
  }

  private mutating func resizeEdges(
    of id: WindowID, from origin: Rect, to frame: Rect, laidOutAt laidOut: Rect
  ) {
    for axis in [Orientation.horizontal, .vertical] {
      if abs(frame.start(along: axis) - origin.start(along: axis)) >= 1 {
        moveEdge(
          of: id, along: axis, forward: false,
          by: frame.start(along: axis) - laidOut.start(along: axis))
      }
      if abs(frame.end(along: axis) - origin.end(along: axis)) >= 1 {
        moveEdge(
          of: id, along: axis, forward: true, by: frame.end(along: axis) - laidOut.end(along: axis))
      }
    }
  }

  private mutating func moveEdge(
    of id: WindowID, along axis: Orientation, forward: Bool, by offset: Double
  ) {
    guard let name = windows[id]?.workspace, let space = workspaces[name],
      let path = space.root.path(to: id)
    else { return }
    let context = layoutContext(for: space)
    let frames = frames(of: name)
    for depth in stride(from: path.count - 1, through: 0, by: -1) {
      let containerPath = Array(path[..<depth])
      let container = space.root.container(at: containerPath)
      guard container.orientation == axis, container.layout == .tiles else { continue }
      let visible = container.children.indices.filter {
        context.participates(container.children[$0].node)
      }
      guard let position = visible.firstIndex(of: path[depth]) else { return }
      let neighbour = position + (forward ? 1 : -1)
      guard visible.indices.contains(neighbour) else { continue }
      let lengths = visible.map { container.children[$0].node.span(along: axis, frames: frames) }
      let (own, other) = (visible[position], visible[neighbour])
      guard
        let weights = shiftedWeights(
          (container.children[own].weight, container.children[other].weight),
          lengths: (lengths[position], lengths[neighbour]),
          growth: forward ? offset : -offset,
          minimum: lengths.reduce(0, +) * 0.05
        )
      else { return }
      workspaces[name]?.root.modifyContainer(at: containerPath) {
        $0.children[own].weight = weights.0
        $0.children[other].weight = weights.1
      }
      return
    }
  }
}

private func shiftedWeights(
  _ weights: (Double, Double), lengths: (Double, Double), growth: Double, minimum: Double
) -> (Double, Double)? {
  let pair = lengths.0 + lengths.1
  guard pair > 2 * minimum else { return nil }
  let length = min(max(lengths.0 + growth, minimum), pair - minimum)
  let weight = (weights.0 + weights.1) * length / pair
  return (weight, weights.0 + weights.1 - weight)
}
