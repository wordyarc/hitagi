import AppKit
import ApplicationServices
import HitagiCore
import Synchronization

private let observerCallback: AXObserverCallback = { _, element, notification, context in
  guard let context else { return }
  let worker = Unmanaged<AppWorker>.fromOpaque(context).takeUnretainedValue()
  nonisolated(unsafe) let element = element
  let name = notification as String
  worker.assumeIsolated { $0.receive(name, from: element) }
}

actor AppWorker {
  private struct TrackedWindow {
    let element: AXUIElement
    var frame: Rect
    var revision = Revision.initial
    var isMinimized: Bool
    var isFullscreen: Bool
    var lastFrameRead: UInt64 = 0
    var hiddenAt: Point?

    func isHidden(at origin: Point) -> Bool {
      frame.origin.isClose(to: origin)
        || (hiddenAt?.isClose(to: origin) == true && abs(frame.minX - origin.x) <= 1)
    }

    func isClampedWhileHidden(_ observed: Rect) -> Bool {
      guard let hiddenAt else { return false }
      return abs(observed.minX - hiddenAt.x) <= 1 && observed.size.isClose(to: frame.size)
    }
  }

  private struct Observations {
    var created: [AXUIElement] = []
    var createdDuringDrag = false
    var destroyed: Set<WindowID> = []
    var frames: Set<WindowID> = []
    var titles: Set<WindowID> = []
    var minimized: [WindowID: Bool] = [:]
    var focusChanged = false

    var isEmpty: Bool {
      created.isEmpty && destroyed.isEmpty && frames.isEmpty && titles.isEmpty
        && minimized.isEmpty && !focusChanged
    }
  }

  private enum Health: Equatable {
    case healthy
    case unresponsive(attempt: Int)
  }

  private enum Subscription {
    case subscribed
    case retry
    case unsupported
  }

  private static let applicationNotifications = [
    kAXWindowCreatedNotification,
    kAXFocusedWindowChangedNotification,
    kAXMainWindowChangedNotification,
    kAXApplicationActivatedNotification,
  ]
  private static let windowNotifications = [
    kAXUIElementDestroyedNotification,
    kAXMovedNotification,
    kAXResizedNotification,
    kAXWindowMiniaturizedNotification,
    kAXWindowDeminiaturizedNotification,
    kAXTitleChangedNotification,
  ]
  private static let windowAttributes = [
    kAXRoleAttribute,
    kAXSubroleAttribute,
    kAXTitleAttribute,
    kAXPositionAttribute,
    kAXSizeAttribute,
    kAXMinimizedAttribute,
    AX.fullScreenAttribute,
    kAXModalAttribute,
    kAXFullScreenButtonAttribute,
  ]
  private static let frameAttributes = [
    kAXPositionAttribute, kAXSizeAttribute, AX.fullScreenAttribute,
  ]
  private static let retryDelays: [Double] = [0.5, 1, 2, 4, 8]
  private static let maximumSubscriptionAttempts = 10
  private static let frameReadInterval: UInt64 = 8_000_000
  private static let mouseDownRecheckDelay = 0.05
  private static let dragSettleDelay = 0.25

  nonisolated let pid: ProcessID
  private nonisolated let executor: RunLoopExecutor
  private nonisolated let inbox = Mutex(WorkerInbox())
  private let application: NSRunningApplication
  private let element: AXUIElement
  private let events: MainMailbox
  private let focusRevisions: FocusRevisions
  private let latency: LatencyMonitor
  private let isReadOnly: Bool

  private var observer: AXObserver?
  private var runLoopObserver: CFRunLoopObserver?
  private var windows: [WindowID: TrackedWindow] = [:]
  private var windowIDs: [AXUIElement: WindowID] = [:]
  private var observations = Observations()
  private var lastFocused: WindowID?
  private var activation: Revision?
  private var appliedFocus = Revision.initial
  private var health = Health.healthy
  private var isSubscribed = false
  private var subscriptionAttempts = 0
  private var isFlushTimerArmed = false
  private var isStopped = false
  private var hasHeardWhileUnresponsive = false
  private var probeTimer: CFRunLoopTimer?

  nonisolated var unownedExecutor: UnownedSerialExecutor {
    executor.asUnownedSerialExecutor()
  }

  private nonisolated var context: UnsafeMutableRawPointer {
    Unmanaged.passUnretained(self).toOpaque()
  }

  init(
    application: NSRunningApplication,
    events: MainMailbox,
    focusRevisions: FocusRevisions,
    latency: LatencyMonitor,
    isReadOnly: Bool
  ) {
    pid = ProcessID(rawValue: application.processIdentifier)
    executor = RunLoopExecutor(name: "hitagi.worker.\(application.processIdentifier)")
    self.application = application
    element = AXUIElementCreateApplication(application.processIdentifier)
    AXUIElementSetMessagingTimeout(element, AX.messagingTimeout)
    self.events = events
    self.focusRevisions = focusRevisions
    self.latency = latency
    self.isReadOnly = isReadOnly
  }

  nonisolated func start() {
    executor.perform { [self] in assumeIsolated { $0.setUp() } }
  }

  nonisolated func submit(_ effects: [Effect], trace: LatencyTrace? = nil) {
    let now = uptimeNanoseconds()
    let needsDrain = inbox.withLock { inbox in
      inbox.add(effects, trace: trace, at: now)
      guard !inbox.isDrainScheduled else { return false }
      inbox.isDrainScheduled = true
      return true
    }
    if needsDrain {
      executor.perform { [self] in assumeIsolated { $0.drain() } }
    }
  }

  nonisolated func reportActivation(stamp: Revision) {
    executor.perform { [self] in
      assumeIsolated { worker in
        worker.activation = max(stamp, worker.appliedFocus)
        worker.observations.focusChanged = true
      }
    }
  }

  nonisolated func barrier(_ body: @escaping @Sendable () -> Void) {
    executor.perform(body)
  }

  nonisolated func stop() {
    executor.perform { [self] in assumeIsolated { $0.tearDown() } }
    executor.stop()
  }

  fileprivate func receive(_ notification: String, from element: AXUIElement) {
    if health != .healthy {
      hasHeardWhileUnresponsive = true
    }
    switch notification {
    case kAXWindowCreatedNotification:
      observations.created.append(element)
    case kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification,
      kAXApplicationActivatedNotification:
      observations.focusChanged = true
    case kAXUIElementDestroyedNotification:
      if let id = windowIDs[element] { observations.destroyed.insert(id) }
    case kAXMovedNotification, kAXResizedNotification:
      if let id = windowIDs[element] { observations.frames.insert(id) }
    case kAXWindowMiniaturizedNotification:
      if let id = windowIDs[element] { observations.minimized[id] = true }
    case kAXWindowDeminiaturizedNotification:
      if let id = windowIDs[element] { observations.minimized[id] = false }
    case kAXTitleChangedNotification:
      if let id = windowIDs[element] { observations.titles.insert(id) }
    default:
      break
    }
  }

  private func setUp() {
    let observer = CFRunLoopObserverCreateWithHandler(
      nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 0
    ) { [weak self] _, _ in
      self?.assumeIsolated { $0.flush() }
    }
    CFRunLoopAddObserver(CFRunLoopGetCurrent(), observer, .commonModes)
    runLoopObserver = observer
    subscribe()
  }

  private func tearDown() {
    isStopped = true
    if let runLoopObserver {
      CFRunLoopObserverInvalidate(runLoopObserver)
    }
    if let observer {
      CFRunLoopRemoveSource(
        CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .defaultMode)
    }
    runLoopObserver = nil
    observer = nil
    windows = [:]
    windowIDs = [:]
    observations = Observations()
    lastFocused = nil
    activation = nil
  }

  private func subscribe() {
    guard !isStopped else { return }
    switch registerApplicationNotifications() {
    case .subscribed:
      isSubscribed = true
      snapshot()
    case .retry:
      subscriptionAttempts += 1
      guard subscriptionAttempts < Self.maximumSubscriptionAttempts else {
        Diagnostics.worker.error("Giving up on observing pid \(self.pid.rawValue)")
        return
      }
      after(delay(forAttempt: subscriptionAttempts - 1)) { $0.subscribe() }
    case .unsupported:
      Diagnostics.worker.info("Pid \(self.pid.rawValue) does not support AX notifications")
    }
  }

  private func registerApplicationNotifications() -> Subscription {
    if observer == nil {
      var created: AXObserver?
      guard AXObserverCreate(pid.rawValue, observerCallback, &created) == .success,
        let created
      else { return .retry }
      CFRunLoopAddSource(
        CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(created), .defaultMode)
      observer = created
    }
    guard let observer else { return .retry }
    for notification in Self.applicationNotifications {
      switch AXObserverAddNotification(observer, element, notification as CFString, context) {
      case .success, .notificationAlreadyRegistered: continue
      case .notificationUnsupported, .notImplemented: return .unsupported
      default: return .retry
      }
    }
    return .subscribed
  }

  private func flush() {
    guard !isStopped else { return }
    if hasHeardWhileUnresponsive {
      hasHeardWhileUnresponsive = false
      probeNow()
    }
    guard !observations.isEmpty else { return }
    let pending = observations
    observations = Observations()
    var output: [Event] = []

    for id in pending.destroyed.sorted() where windows[id] != nil {
      forget(id)
      output.append(.windowDestroyed(id))
    }
    guard health == .healthy else {
      events.post(contentsOf: output)
      return
    }

    if !pending.created.isEmpty {
      if let delay = discoveryDelay(afterDrag: pending.createdDuringDrag) {
        observations.created = pending.created
        observations.createdDuringDrag = true
        scheduleFlush(after: delay)
      } else {
        for window in pending.created {
          if let id = window.windowID, let info = discover(window, id: id) {
            output.append(.windowCreated(info))
          }
        }
      }
    }

    for (id, isMinimized) in pending.minimized.sorted(by: { $0.key < $1.key }) {
      guard let window = windows[id], window.isMinimized != isMinimized else { continue }
      windows[id]?.isMinimized = isMinimized
      output.append(.windowMinimizedChanged(id, isMinimized: isMinimized))
    }

    let now = uptimeNanoseconds()
    var earliestDue: UInt64?
    for id in pending.frames.sorted() {
      guard let window = windows[id] else { continue }
      let due = window.lastFrameRead + Self.frameReadInterval
      if due > now {
        observations.frames.insert(id)
        earliestDue = min(earliestDue ?? due, due)
      } else {
        output += readFrame(of: id)
      }
    }
    if let earliestDue {
      scheduleFlush(after: Double(earliestDue - now) / 1_000_000_000)
    }

    for id in pending.titles.sorted() {
      guard let window = windows[id] else { continue }
      do {
        if let title = AX.string(try window.element.value(of: kAXTitleAttribute)) {
          output.append(.windowTitleChanged(id, title))
        }
      } catch {
        output += handle(error, of: id)
      }
    }

    if pending.focusChanged {
      output += observeFocus()
    }
    events.post(contentsOf: output)
  }

  private func discoveryDelay(afterDrag: Bool) -> Double? {
    if CGEventSource.buttonState(.combinedSessionState, button: .left) {
      return Self.mouseDownRecheckDelay
    }
    guard afterDrag else { return nil }
    let released = CGEventSource.secondsSinceLastEventType(
      .combinedSessionState, eventType: .leftMouseUp)
    return released < Self.dragSettleDelay ? Self.dragSettleDelay - released : nil
  }

  private func scheduleFlush(after delay: Double) {
    guard !isFlushTimerArmed else { return }
    isFlushTimerArmed = true
    after(delay) { worker in
      worker.isFlushTimerArmed = false
      worker.flush()
    }
  }

  private func readFrame(of id: WindowID) -> [Event] {
    guard let window = windows[id] else { return [] }
    windows[id]?.lastFrameRead = uptimeNanoseconds()
    let values: [CFTypeRef?]
    do {
      values = try window.element.values(of: Self.frameAttributes)
    } catch {
      return handle(error, of: id)
    }
    var output: [Event] = []
    if let isFullscreen = AX.bool(values[2]), isFullscreen != window.isFullscreen {
      windows[id]?.isFullscreen = isFullscreen
      output.append(.windowNativeFullscreenChanged(id, isFullscreen: isFullscreen))
    }
    if let origin = AX.point(values[0]), let size = AX.size(values[1]) {
      let frame = Rect(origin: Point(origin), size: Size(size))
      if !frame.isClose(to: window.frame) {
        windows[id]?.frame = frame
        if !window.isClampedWhileHidden(frame) {
          output.append(.windowFrameObserved(id, frame, afterRevision: window.revision))
        }
      }
    }
    return output
  }

  private func observeFocus() -> [Event] {
    let stamp = activation ?? focusRevisions.lastApplied
    let values: [CFTypeRef?]
    do {
      values = try element.values(of: [kAXFrontmostAttribute, kAXFocusedWindowAttribute])
    } catch {
      note(error)
      return []
    }
    guard AX.bool(values[0]) == true else { return [] }
    activation = nil
    var output: [Event] = []
    var focused: WindowID?
    if let window = AX.element(values[1]) {
      if let id = windowIDs[window] {
        focused = id
      } else if let id = window.windowID {
        if let info = discover(window, id: id) {
          output.append(.windowCreated(info))
        }
        focused = id
      }
    }
    if let previous = lastFocused, previous != focused {
      output += checkExistence(of: previous)
    }
    lastFocused = focused
    output.append(.focusObserved(pid, focused, afterRevision: stamp))
    return output
  }

  private func checkExistence(of id: WindowID) -> [Event] {
    guard let window = windows[id] else { return [] }
    do {
      _ = try window.element.value(of: kAXRoleAttribute)
      return []
    } catch {
      return handle(error, of: id)
    }
  }

  private func snapshot() {
    guard !isStopped, health == .healthy else { return }
    let listed: [AXUIElement]
    do {
      listed = AX.elements(try element.value(of: kAXWindowsAttribute))
    } catch {
      note(error)
      return
    }
    var elements: [WindowID: AXUIElement] = [:]
    for window in listed {
      if let id = window.windowID, elements[id] == nil {
        elements[id] = window
      }
    }
    for (id, window) in windows where elements[id] == nil {
      elements[id] = window.element
    }
    let levels = WindowList.levels(of: Array(elements.keys))
    var infos: [WindowInfo] = []
    do {
      for (id, window) in elements.sorted(by: { $0.key < $1.key }) {
        if let info = try refresh(window, id: id, level: levels[id] ?? 0) {
          infos.append(info)
        }
      }
    } catch {
      note(error)
      return
    }
    guard health == .healthy else { return }
    events.post(.appSnapshot(pid, infos))
  }

  private func refresh(
    _ window: AXUIElement, id: WindowID, level: Int
  ) throws(AXFailure) -> WindowInfo? {
    let info: WindowInfo
    do {
      info = try readInfo(of: window, id: id, level: level)
    } catch  where error.isGone {
      forget(id)
      return nil
    }
    if windows[id] == nil {
      track(window, info: info)
    } else {
      windows[id]?.frame = info.frame
      windows[id]?.isMinimized = info.isMinimized
      windows[id]?.isFullscreen = info.isFullscreen
    }
    return info
  }

  private func discover(_ window: AXUIElement, id: WindowID) -> WindowInfo? {
    guard windows[id] == nil else { return nil }
    do {
      let info = try readInfo(of: window, id: id, level: WindowList.levels(of: [id])[id] ?? 0)
      track(window, info: info)
      return info
    } catch {
      note(error)
      return nil
    }
  }

  private func readInfo(
    of window: AXUIElement, id: WindowID, level: Int
  ) throws(AXFailure) -> WindowInfo {
    let values = try window.values(of: Self.windowAttributes)
    let origin = AX.point(values[3]).map(Point.init) ?? Point(x: 0, y: 0)
    let size = AX.size(values[4]).map(Size.init) ?? Size(width: 0, height: 0)
    var isFullscreenButtonEnabled = false
    if let button = AX.element(values[8]) {
      isFullscreenButtonEnabled = AX.bool(try button.value(of: kAXEnabledAttribute)) == true
    }
    return WindowInfo(
      id: id,
      pid: pid,
      title: AX.string(values[2]) ?? "",
      role: AX.string(values[0]) ?? "",
      subrole: AX.string(values[1]) ?? "",
      frame: Rect(origin: origin, size: size),
      level: level,
      isMinimized: AX.bool(values[5]) ?? false,
      isFullscreen: AX.bool(values[6]) ?? false,
      isModal: AX.bool(values[7]) ?? false,
      isFullscreenButtonEnabled: isFullscreenButtonEnabled
    )
  }

  private func track(_ window: AXUIElement, info: WindowInfo) {
    windows[info.id] = TrackedWindow(
      element: window,
      frame: info.frame,
      isMinimized: info.isMinimized,
      isFullscreen: info.isFullscreen
    )
    windowIDs[window] = info.id
    guard let observer else { return }
    for notification in Self.windowNotifications {
      let code = AXObserverAddNotification(observer, window, notification as CFString, context)
      if code == .cannotComplete {
        note(AXFailure(code: code))
        return
      }
    }
  }

  private func forget(_ id: WindowID) {
    guard let window = windows.removeValue(forKey: id) else { return }
    windowIDs[window.element] = nil
    if let observer {
      for notification in Self.windowNotifications {
        AXObserverRemoveNotification(observer, window.element, notification as CFString)
      }
    }
    inbox.withLock { $0.discard(id) }
  }

  private func drain() {
    guard !isStopped else { return }
    inbox.withLock { $0.isDrainScheduled = false }
    guard isReadOnly || health == .healthy else {
      if let focus = inbox.withLock({ $0.takeFocus() }) {
        focusRevisions.markApplied(focus.revision)
      }
      return
    }
    let batch = inbox.withLock { $0.take() }
    if !batch.isEmpty, let submittedAt = batch.submittedAt {
      latency.record(.queue, since: submittedAt)
    }
    if batch.changesWindows {
      if isReadOnly {
        pretendToApply(batch)
      } else {
        let start = uptimeNanoseconds()
        apply(batch)
        latency.record(.apply, since: start)
      }
    }
    latency.finish(batch.traces)
    if batch.wantsSnapshot {
      snapshot()
    }
  }

  private func pretendToApply(_ batch: WorkerBatch) {
    for placement in batch.shown + batch.hidden {
      windows[placement.window]?.revision = placement.revision
    }
    if let focus = batch.focus {
      focusRevisions.markApplied(focus.revision)
    }
  }

  private func apply(_ batch: WorkerBatch) {
    let signpost = Diagnostics.axSignposts.beginInterval(
      "apply", id: Diagnostics.axSignposts.makeSignpostID(),
      "pid \(self.pid.rawValue): \(batch.shown.count) shown, \(batch.hidden.count) hidden")
    defer { Diagnostics.axSignposts.endInterval("apply", signpost) }

    var unapplied: [PendingPlacement] = []
    let restoresEnhancedInterface =
      batch.shown.isEmpty && batch.hidden.isEmpty ? false : disableEnhancedUserInterface()
    for placement in batch.shown where !place(placement) {
      unapplied.append(placement)
    }
    if let focus = batch.focus {
      focusWindow(focus)
    }
    for placement in batch.hidden where !place(placement) {
      unapplied.append(placement)
    }
    if restoresEnhancedInterface, health == .healthy {
      try? element.set(AX.enhancedUserInterfaceAttribute, to: true as CFBoolean)
    }
    for id in batch.closes where health == .healthy {
      close(id)
    }
    if !unapplied.isEmpty {
      inbox.withLock { $0.restore(unapplied) }
    }
  }

  private func disableEnhancedUserInterface() -> Bool {
    do {
      guard AX.bool(try element.value(of: AX.enhancedUserInterfaceAttribute)) == true else {
        return false
      }
      try element.set(AX.enhancedUserInterfaceAttribute, to: false as CFBoolean)
      return true
    } catch {
      note(error)
      return false
    }
  }

  private func place(_ pending: PendingPlacement) -> Bool {
    guard health == .healthy else { return false }
    guard let window = windows[pending.window] else { return true }
    do {
      switch pending.placement {
      case .frame(let target):
        windows[pending.window]?.frame = try write(target, to: window.element, from: window.frame)
        windows[pending.window]?.hiddenAt = nil
      case .hidden(let origin):
        if !window.isHidden(at: origin) {
          try window.element.set(kAXPositionAttribute, to: AX.value(origin))
          windows[pending.window]?.frame = Rect(origin: origin, size: window.frame.size)
        }
        windows[pending.window]?.hiddenAt = origin
      }
      windows[pending.window]?.revision = pending.revision
      return true
    } catch {
      events.post(contentsOf: handle(error, of: pending.window))
      return !error.isTimeout
    }
  }

  private func write(_ target: Rect, to window: AXUIElement, from known: Rect) throws(AXFailure)
    -> Rect
  {
    if Displays.display(containing: Point(x: target.minX, y: target.center.y)) == nil {
      return try writeKeepingRightEdge(target, to: window, from: known)
    }
    let moves = !known.origin.isClose(to: target.origin)
    let resizes = !known.size.isClose(to: target.size)
    let position = AX.value(target.origin)
    let size = AX.value(target.size)
    switch (moves, resizes) {
    case (false, false):
      break
    case (true, false):
      try window.set(kAXPositionAttribute, to: position)
    case (false, true):
      try window.set(kAXSizeAttribute, to: size)
    case (true, true):
      if Displays.display(containing: known.center) != Displays.display(containing: target.center) {
        try window.set(kAXSizeAttribute, to: size)
        try window.set(kAXPositionAttribute, to: position)
        try window.set(kAXSizeAttribute, to: size)
      } else {
        try window.set(kAXPositionAttribute, to: position)
        try window.set(kAXSizeAttribute, to: size)
      }
    }
    return target
  }

  private func writeKeepingRightEdge(_ target: Rect, to window: AXUIElement, from known: Rect)
    throws(AXFailure) -> Rect
  {
    let resizes = !known.size.isClose(to: target.size)
    var size = known.size
    if resizes {
      try window.set(kAXSizeAttribute, to: AX.value(target.size))
      size = AX.size(try window.value(of: kAXSizeAttribute)).map(Size.init) ?? target.size
    }
    let frame = Rect(origin: Point(x: target.maxX - size.width, y: target.minY), size: size)
    if resizes || !known.origin.isClose(to: frame.origin) {
      try window.set(kAXPositionAttribute, to: AX.value(frame.origin))
    }
    return frame
  }

  private func focusWindow(_ focus: PendingFocus) {
    defer { focusRevisions.markApplied(focus.revision) }
    guard !focusRevisions.isSuperseded(focus.revision), let window = windows[focus.window] else {
      return
    }
    do {
      try window.element.set(kAXMainAttribute, to: true as CFBoolean)
      try window.element.perform(kAXRaiseAction)
      if !application.activate(options: []) {
        try element.set(kAXFrontmostAttribute, to: true as CFBoolean)
      }
    } catch {
      events.post(contentsOf: handle(error, of: focus.window))
      return
    }
    appliedFocus = focus.revision
    observations.focusChanged = true
  }

  private func close(_ id: WindowID) {
    guard let window = windows[id] else { return }
    do {
      if let button = AX.element(try window.element.value(of: kAXCloseButtonAttribute)) {
        try button.perform(kAXPressAction)
      }
    } catch {
      events.post(contentsOf: handle(error, of: id))
    }
  }

  private func handle(_ failure: AXFailure, of id: WindowID) -> [Event] {
    guard failure.isGone else {
      note(failure)
      return []
    }
    guard windows[id] != nil else { return [] }
    forget(id)
    return [.windowDestroyed(id)]
  }

  private func note(_ failure: AXFailure) {
    guard failure.isTimeout, health == .healthy else { return }
    Diagnostics.worker.notice("Pid \(self.pid.rawValue) stopped responding to AX requests")
    health = .unresponsive(attempt: 0)
    events.post(.appResponsivenessChanged(pid, isResponsive: false))
    scheduleProbe()
  }

  private func scheduleProbe() {
    guard case .unresponsive(let attempt) = health else { return }
    probeTimer = after(delay(forAttempt: attempt)) { $0.probe() }
  }

  private func probeNow() {
    if let probeTimer {
      CFRunLoopTimerInvalidate(probeTimer)
    }
    probeTimer = nil
    probe()
  }

  private func probe() {
    guard !isStopped, case .unresponsive(let attempt) = health else { return }
    do {
      _ = try element.value(of: kAXRoleAttribute)
    } catch {
      if error.isTimeout {
        health = .unresponsive(attempt: attempt + 1)
        scheduleProbe()
      }
      return
    }
    Diagnostics.worker.notice("Pid \(self.pid.rawValue) responds to AX requests again")
    health = .healthy
    observations.focusChanged = true
    events.post(.appResponsivenessChanged(pid, isResponsive: true))
    if isSubscribed {
      snapshot()
    } else {
      subscribe()
    }
    drain()
  }

  private func delay(forAttempt attempt: Int) -> Double {
    Self.retryDelays[min(attempt, Self.retryDelays.count - 1)]
  }

  @discardableResult
  private func after(_ delay: Double, _ action: @escaping (isolated AppWorker) -> Void)
    -> CFRunLoopTimer?
  {
    let timer = CFRunLoopTimerCreateWithHandler(
      nil, CFAbsoluteTimeGetCurrent() + delay, 0, 0, 0
    ) { [weak self] _ in
      self?.assumeIsolated(action)
    }
    CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .commonModes)
    return timer
  }
}
