extension CoreState {
  func configuredLayout(of workspace: String) -> LayoutKind {
    config.settings(of: workspace)?.layout ?? config.layout.defaultKind
  }

  func rootOrientation(for kind: LayoutKind, on monitor: Monitor?) -> Orientation {
    let configured = kind == .tree ? config.layout.tree.orientation : nil
    return configured ?? monitor?.visibleFrame.longAxis ?? .horizontal
  }

  func tileFrames(of workspace: String) -> [WindowID: Rect] {
    guard let space = workspaces[workspace], let monitor = monitor(of: workspace) else {
      return [:]
    }
    return space.root.frames(in: tilingArea(of: monitor), context: layoutContext(for: space))
  }

  func layoutOrder(of space: Workspace) -> [WindowID] {
    space.layout == .master
      ? masterOrder(of: space).order.flatMap(\.node.windows) : space.root.windows
  }

  mutating func normalize(_ workspace: String) {
    switch workspaces[workspace]?.layout {
    case .tree: workspaces[workspace]?.root.normalize(alternatingOrientation: true)
    case .dwindle: workspaces[workspace]?.root.normalize(alternatingOrientation: false)
    case .master: arrangeMaster(workspace)
    case nil: break
    }
  }

  mutating func insertTile(
    _ id: WindowID, into workspace: String, beside neighbor: WindowID?, before: Bool?
  ) {
    guard let space = workspaces[workspace] else { return }
    let recent = space.recentWindows.first { space.root.contains($0) && isLaidOut($0) }
    switch space.layout {
    case .tree:
      if let anchor = neighbor ?? recent, var path = space.root.path(to: anchor) {
        if before != true {
          path[path.count - 1] += 1
        }
        workspaces[workspace]?.root.insert(.window(id), at: path)
      } else {
        workspaces[workspace]?.root.children.append(
          Child(.window(id), weight: space.root.averageWeight))
      }
    case .dwindle:
      if let anchor = neighbor ?? recent ?? space.root.windows.last {
        split(
          anchor, in: workspace, with: id, along: splitAxis(of: anchor, in: workspace),
          before: before ?? config.layout.dwindle.placesNewWindowFirst)
      } else {
        let orientation = rootOrientation(for: .dwindle, on: monitor(of: workspace))
        workspaces[workspace]?.root = Container(
          orientation: orientation, children: [Child(.window(id))])
      }
    case .master:
      var order = masterOrder(of: space).order
      let index =
        neighbor.flatMap { neighbor in order.firstIndex { $0.node == .window(neighbor) } }
        .map { before == true ? $0 : $0 + 1 }
        ?? (config.layout.master.placesNewWindowInMaster ? 0 : order.count)
      order.insert(Child(.window(id)), at: index)
      arrangeMaster(workspace, order: order)
    }
    normalize(workspace)
  }

  func splitAxis(of anchor: WindowID, in workspace: String) -> Orientation {
    (tileFrames(of: workspace)[anchor] ?? windows[anchor]?.frame)?.longAxis ?? .horizontal
  }

  mutating func split(
    _ anchor: WindowID, in workspace: String, with id: WindowID, along axis: Orientation,
    before: Bool
  ) {
    guard let path = workspaces[workspace]?.root.path(to: anchor) else { return }
    let index = path[path.count - 1]
    workspaces[workspace]?.root.modifyContainer(at: path.dropLast()) { parent in
      if parent.children.count == 1 {
        parent.orientation = axis
        parent.children.insert(
          Child(.window(id), weight: parent.children[index].weight),
          at: before ? index : index + 1)
      } else {
        let pair = [Child(.window(anchor)), Child(.window(id))]
        parent.children[index].node = .container(
          Container(orientation: axis, children: before ? pair.reversed() : pair))
      }
    }
  }

  mutating func switchLayout(of workspace: String, to kind: LayoutKind) {
    guard let space = workspaces[workspace], space.layout != kind else { return }
    let order = layoutOrder(of: space)
    let orientation = rootOrientation(for: kind, on: monitor(of: workspace))
    workspaces[workspace]?.layout = kind
    workspaces[workspace]?.masterOrientation = nil
    workspaces[workspace]?.masterCount = nil
    workspaces[workspace]?.root = Container(orientation: orientation)
    switch kind {
    case .tree, .master:
      workspaces[workspace]?.root.children = order.map { Child(.window($0)) }
    case .dwindle:
      var previous: WindowID?
      for id in order {
        if let previous {
          split(
            previous, in: workspace, with: id, along: splitAxis(of: previous, in: workspace),
            before: false)
        } else {
          workspaces[workspace]?.root.children = [Child(.window(id))]
        }
        previous = id
      }
    }
    normalize(workspace)
  }

  func masterOrder(of space: Workspace) -> (order: [Child], share: Double) {
    let root = space.root
    let position = space.masterPosition
    guard root.orientation == position.orientation, root.children.count == 2,
      case .container(let first) = root.children[0].node,
      case .container(let second) = root.children[1].node
    else {
      return (root.leaves, config.layout.master.size)
    }
    let (masters, stack) = position.isLast ? (second, first) : (first, second)
    let total = root.children[0].weight + root.children[1].weight
    let share =
      total > 0
      ? root.children[position.isLast ? 1 : 0].weight / total : config.layout.master.size
    return (masters.leaves + stack.leaves, share)
  }

  mutating func arrangeMaster(_ workspace: String, order: [Child]? = nil, share: Double? = nil) {
    guard let space = workspaces[workspace], space.layout == .master else { return }
    let current = masterOrder(of: space)
    let order = order ?? current.order
    let share = min(max(share ?? current.share, 0.05), 0.95)
    let configured =
      config.layout.master.position
      ?? (monitor(of: workspace)?.visibleFrame.longAxis == .vertical ? .top : .left)
    let position = space.masterOrientation.map(configured.turned(to:)) ?? configured
    let count = space.masterCount ?? config.layout.master.count
    var split = order.count
    var masters = 0
    for (index, child) in order.enumerated() where child.node.windows.contains(where: isLaidOut) {
      masters += 1
      if masters == count {
        split = index + 1
        break
      }
    }
    let axis = position.orientation
    let areas = [
      Child(
        .container(Container(orientation: axis.opposite, children: Array(order[..<split]))),
        weight: share),
      Child(
        .container(Container(orientation: axis.opposite, children: Array(order[split...]))),
        weight: 1 - share),
    ]
    let root = Container(orientation: axis, children: position.isLast ? areas.reversed() : areas)
    if root != space.root {
      workspaces[workspace]?.root = root
    }
    workspaces[workspace]?.masterPosition = position
  }

  mutating func arrangeMasterLayouts() {
    for (name, space) in workspaces where space.layout == .master {
      arrangeMaster(name)
    }
  }
}
