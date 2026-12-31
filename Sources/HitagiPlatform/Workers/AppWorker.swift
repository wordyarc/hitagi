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
    var previousFrame: Rect?
    var revision = Revision.initial
    var isMinimized: Bool
    var isNativeFullscreen: Bool
    var hiddenAt: Point?
    var watch: PlacementWatch?

    mutating func notePlaced(_ frame: Rect, hiddenAt origin: Point? = nil) {
      let target = Rect(origin: origin ?? frame.origin, size: frame.size)
      let placed = PlacementWatch(target, isHidden: origin != nil, at: uptimeNanoseconds())
      if !frame.isClose(to: self.frame) {
        previousFrame = self.frame
      }
      self.frame = frame
      hiddenAt = origin
      watch = watch?.replaced(by: placed) ?? placed
    }

    func isHidden(at origin: Point) -> Bool {
      frame.origin.isClose(to: origin)
        || (hiddenAt?.isClose(to: origin) == true && abs(frame.minX - origin.x) <= 1)
    }

    func isClampedWhileHidden(_ observed: Rect) -> Bool {
      guard let hiddenAt else { return false }
      return abs(observed.minX - hiddenAt.x) <= 1 && observed.size.isClose(to: frame.size)
    }

    func isTabPeer(of info: WindowInfo) -> Bool {
      canShareTabs(with: info)
        && (frame.isClose(to: info.frame) || isClampedWhileHidden(info.frame))
    }

    func wasTabPeer(of info: WindowInfo) -> Bool {
      canShareTabs(with: info) && previousFrame?.isClose(to: info.frame) == true
    }

    private func canShareTabs(with info: WindowInfo) -> Bool {
      !isMinimized && isNativeFullscreen == info.isNativeFullscreen
    }
  }

  private enum Admission {
    case created(WindowInfo)
    case replaced(WindowID, WindowInfo)
    case background

    var event: Event? {
      switch self {
      case .created(let info): .windowCreated(info)
      case .replaced(let id, let info): .windowReplaced(id, by: info)
      case .background: nil
      }
    }
  }

  private struct PreviousTab {
    let id: WindowID
    let isGone: Bool
  }

  private enum Subscription {
    case subscribed
    case retry
    case unsupported
  }

  private enum DeferredWork {
    case discovery
    case frames
    case titles
  }

  private static let applicationNotifications = [
    kAXWindowCreatedNotification,
    kAXFocusedWindowChangedNotification,
    kAXMainWindowChangedNotification,
    kAXApplicationActivatedNotification,
  ]
  private static let windowNotifications = [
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
    kAXCloseButtonAttribute,
    kAXMinimizeButtonAttribute,
    kAXZoomButtonAttribute,
    kAXDefaultButtonAttribute,
    kAXCancelButtonAttribute,
  ]
  private static let frameAttributes = [
    kAXPositionAttribute, kAXSizeAttribute, AX.fullScreenAttribute,
  ]
  private static let notificationMode = CFRunLoopMode("hitagi.notifications" as CFString)
  private static let mouseDownRecheckDelay = 0.05
  private static let dragSettleDelay = 0.25
  private static let frameReadInterval: UInt64 = 8_000_000
  private static let titleReadInterval: UInt64 = 500_000_000
  private static let displayChangeDelays = [0.025, 0.1, 0.4]

  nonisolated let pid: ProcessID
  private nonisolated let executor: RunLoopExecutor
  private nonisolated let inbox = Mutex(WorkerInbox())
  private let application: NSRunningApplication
  private lazy var element = makeElement(timeout: AX.messagingTimeout)
  private lazy var probeElement = makeElement(timeout: AX.probeTimeout)
  nonisolated let events: WorkerEventSource
  private let focusRevisions: FocusRevisions
  private let latency: LatencyRecorder
  private let observesOnly: Bool

  private var observer: AXObserver?
  private var runLoopObserver: CFRunLoopObserver?
  private var windows: [WindowID: TrackedWindow] = [:]
  private var backgroundTabs: [WindowID: AXUIElement] = [:]
  private var windowIDs: [AXUIElement: WindowID] = [:]
  private var observations = ObservationBuffer<AXUIElement>()
  private var unidentified = UnidentifiedWindows<AXUIElement>()
  private var isIdentificationArmed = false
  private var hasNewNotifications = false
  private var frameReads = ReadThrottle(interval: frameReadInterval)
  private var titleReads = ReadThrottle(interval: titleReadInterval)
  private var lastFocused: WindowID?
  private var activation: Revision?
  private var appliedFocus = Revision.initial
  private var responsiveness = Responsiveness()
  private var enhancedUI: EnhancedUI
  private var restoreTimer: CFRunLoopTimer?
  private let startedAt = uptimeNanoseconds()
  private var isStarting = true
  private var isSubscribed = false
  private var awaitingSubscription: Set<WindowID> = []
  private var armedFlushes: Set<DeferredWork> = []
  private var unsettled: [WindowID: UInt64] = [:]
  private var isSettleTimerArmed = false
  private var isRereadArmed = false
  private var rereadAttempts = 0
  private var isStopped = false
  private var probeTimer: CFRunLoopTimer?

  nonisolated var unownedExecutor: UnownedSerialExecutor {
    executor.asUnownedSerialExecutor()
  }

  private nonisolated var context: UnsafeMutableRawPointer {
    Unmanaged.passUnretained(self).toOpaque()
  }

  init(
    application: NSRunningApplication,
    eventInbox: EventInbox,
    focusRevisions: FocusRevisions,
    latency: LatencyRecorder,
    observesOnly: Bool,
    isAssistiveTechnologyActive: Bool
  ) {
    pid = ProcessID(rawValue: application.processIdentifier)
    executor = RunLoopExecutor(name: "hitagi.worker.\(application.processIdentifier)")
    self.application = application
    events = WorkerEventSource(pid: pid, inbox: eventInbox)
    self.focusRevisions = focusRevisions
    self.latency = latency
    self.observesOnly = observesOnly
    enhancedUI = EnhancedUI(isAssistiveTechnologyActive: isAssistiveTechnologyActive)
  }

  private func makeElement(timeout: Float) -> AXUIElement {
    let element = AXUIElementCreateApplication(pid.rawValue)
    AXUIElementSetMessagingTimeout(element, timeout)
    return element
  }

  nonisolated func start() {
    executor.perform(on: self) { $0.setUp() }
  }

  nonisolated func submit(_ effects: [AppEffect], trace: LatencyTrace? = nil) {
    let now = uptimeNanoseconds()
    let needsDrain = inbox.withLock { inbox in
      inbox.add(effects, trace: trace, at: now)
      guard !inbox.isDrainScheduled else { return false }
      inbox.isDrainScheduled = true
      return true
    }
    if needsDrain {
      executor.perform(on: self) { $0.drain() }
    }
  }

  nonisolated func reportActivation(afterRevision revision: Revision) {
    executor.perform(on: self) { worker in
      worker.activation = max(revision, worker.appliedFocus)
      worker.observations.focusChanged = true
    }
  }

  nonisolated func setAssistiveTechnologyActive(_ active: Bool) {
    executor.perform(on: self) { worker in
      worker.enhancedUI.isAssistiveTechnologyActive = active
      if active, worker.responsiveness.isResponsive {
        worker.restoreEnhancedUI()
      }
    }
  }

  nonisolated func stop(then completion: @escaping @Sendable () -> Void = {}) {
    executor.perform(on: self) { worker in
      worker.tearDown()
      completion()
    }
    executor.stop()
  }

  fileprivate func receive(_ notification: String, from element: AXUIElement) {
    hasNewNotifications = true
    responsiveness.noteNotification()
    observations.record(notification, from: element, window: windowIDs[element])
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
    latency.cancel(inbox.withLock { $0.takeTraces() })
    restoreEnhancedUI()
    if let runLoopObserver {
      CFRunLoopObserverInvalidate(runLoopObserver)
    }
    if let observer {
      for mode in [.defaultMode, Self.notificationMode] {
        CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), mode)
      }
    }
    runLoopObserver = nil
    observer = nil
    windows = [:]
    backgroundTabs = [:]
    windowIDs = [:]
    awaitingSubscription = []
    observations = ObservationBuffer()
    unidentified = UnidentifiedWindows()
    frameReads.reset()
    titleReads.reset()
    unsettled = [:]
    lastFocused = nil
    activation = nil
  }

  private func subscribe() {
    guard !isStopped else { return }
    switch registerApplicationNotifications() {
    case .subscribed:
      isStarting = false
      isSubscribed = true
      snapshot()
    case .retry:
      let elapsed = Double(uptimeNanoseconds() - startedAt) / 1_000_000_000
      guard let delay = Backoff.delay(afterStartingFor: elapsed) else {
        isStarting = false
        Diagnostics.worker.error("Giving up on observing pid \(self.pid.rawValue)")
        return
      }
      after(delay) { $0.subscribe() }
    case .unsupported:
      isStarting = false
      Diagnostics.worker.info("Pid \(self.pid.rawValue) does not support AX notifications")
    }
  }

  private func registerApplicationNotifications() -> Subscription {
    if observer == nil {
      var created: AXObserver?
      guard AXObserverCreate(pid.rawValue, observerCallback, &created) == .success,
        let created
      else { return .retry }
      for mode in [.defaultMode, Self.notificationMode] {
        CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(created), mode)
      }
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
    for notification in Self.windowNotifications {
      let code = AXObserverAddNotification(observer, element, notification as CFString, context)
      if code == .cannotComplete { return .retry }
    }
    return .subscribed
  }

  private func flush() {
    guard !isStopped, !isStarting else { return }
    if hasNewNotifications {
      receiveQueuedNotifications()
    }
    if responsiveness.takeNotificationWhileUnresponsive() {
      probeNow()
    }
    guard !observations.isEmpty else { return }
    let signpost = Diagnostics.axSignposts.beginInterval(
      "flush", id: Diagnostics.axSignposts.makeSignpostID(), "pid \(self.pid.rawValue)")
    defer { Diagnostics.axSignposts.endInterval("flush", signpost) }
    let pending = observations
    observations = ObservationBuffer()
    var output: [Event] = []

    for id in pending.destroyed.sorted() {
      if backgroundTabs[id] != nil {
        forget(id)
      } else if windows[id] != nil {
        output.append(depart(id))
      }
    }
    if pending.created.isEmpty || !responsiveness.isResponsive {
      events.post(contentsOf: output)
      output = []
    }
    guard responsiveness.isResponsive else { return }

    if !pending.created.isEmpty {
      if let delay = discoveryDelay(afterDrag: pending.createdDuringDrag) {
        observations.created = pending.created
        observations.createdDuringDrag = true
        scheduleFlush(for: .discovery, after: delay)
      } else {
        output += discover(pending.created)
      }
    }

    for (id, isMinimized) in pending.minimized.sorted(by: { $0.key < $1.key }) {
      guard let window = windows[id], window.isMinimized != isMinimized else { continue }
      windows[id]?.isMinimized = isMinimized
      output.append(.windowMinimizedChanged(id, isMinimized: isMinimized))
    }

    let now = uptimeNanoseconds()
    let frames = frameReads.split(pending.frames.filter { windows[$0] != nil }, at: now)
    output += surface(pending.frames.filter { backgroundTabs[$0] != nil })
    for id in frames.due {
      output += readFrame(of: id)
    }
    observations.frames.formUnion(frames.deferred)
    if let deadline = frames.deadline {
      scheduleFlush(for: .frames, after: Double(deadline - now) / 1_000_000_000)
    }

    let titles = titleReads.split(pending.titles.filter { windows[$0] != nil }, at: now)
    observations.titles.formUnion(titles.deferred)
    if let deadline = titles.deadline {
      scheduleFlush(for: .titles, after: Double(deadline - now) / 1_000_000_000)
    }
    for id in titles.due where responsiveness.isResponsive {
      guard let window = windows[id] else { continue }
      titleReads.noteRead(id, at: uptimeNanoseconds())
      do {
        if let title = AX.string(try window.element.value(of: kAXTitleAttribute)) {
          output.append(.windowTitleChanged(id, title))
        }
      } catch {
        output += handle(error, of: id)
      }
    }

    if pending.focusChanged || observations.focusChanged {
      observations.focusChanged = false
      output += observeFocus()
    }
    events.post(contentsOf: output)
  }

  private func receiveQueuedNotifications() {
    executor.runQueuedSources(in: Self.notificationMode)
    hasNewNotifications = false
  }

  private func discover(_ created: [AXUIElement]) -> [Event] {
    var identified: [(AXUIElement, WindowID)] = []
    for window in created where responsiveness.isResponsive {
      do {
        if let id = try window.readWindowID() {
          identified.append((window, id))
          if unidentified.remove(window) {
            observations.focusChanged = true
          }
        } else {
          noteUnidentified(window)
        }
      } catch {
        note(error)
        if error.isGone {
          unidentified.remove(window)
        } else {
          noteUnidentified(window)
        }
      }
    }
    identifyLater()
    let entries = WindowList.entries(of: identified.map(\.1).filter { windows[$0] == nil })
    return identified.compactMap { window, id in
      admit(window, id: id, level: entries[id]?.level ?? 0)?.event
    }
  }

  private func noteUnidentified(_ window: AXUIElement) {
    if !unidentified.noteAttempt(window) {
      Diagnostics.worker.info("Pid \(self.pid.rawValue) created a window that has no ID")
    }
  }

  private func identifyLater() {
    guard !isIdentificationArmed, let delay = unidentified.nextDelay else { return }
    isIdentificationArmed = true
    after(delay) { worker in
      worker.isIdentificationArmed = false
      worker.observations.created += worker.unidentified.windows
      worker.flush()
    }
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

  private func scheduleFlush(for work: DeferredWork, after delay: Double) {
    guard armedFlushes.insert(work).inserted else { return }
    after(delay) { worker in
      worker.armedFlushes.remove(work)
      worker.flush()
    }
  }

  private func readFrame(of id: WindowID) -> [Event] {
    guard responsiveness.isResponsive, let window = windows[id] else { return [] }
    frameReads.noteRead(id, at: uptimeNanoseconds())
    let values: [CFTypeRef?]
    do {
      values = try window.element.values(of: Self.frameAttributes)
    } catch {
      return handle(error, of: id)
    }
    var output: [Event] = []
    if let isNativeFullscreen = AX.bool(values[2]), isNativeFullscreen != window.isNativeFullscreen
    {
      windows[id]?.isNativeFullscreen = isNativeFullscreen
      output.append(.windowNativeFullscreenChanged(id, isFullscreen: isNativeFullscreen))
    }
    if let origin = AX.point(values[0]), let size = AX.size(values[1]) {
      let frame = Rect(origin: Point(origin), size: Size(size))
      if !frame.isClose(to: window.frame) {
        noteFrame(frame, of: id)
        if !window.isClampedWhileHidden(frame) {
          output.append(.windowFrameObserved(id, frame, afterRevision: window.revision))
        }
      }
    }
    return output
  }

  private func noteFrame(_ frame: Rect, of id: WindowID) {
    let now = uptimeNanoseconds()
    windows[id]?.frame = frame
    windows[id]?.watch?.noteObserved(frame, at: now)
    guard windows[id]?.watch?.isAway(frame) == true else {
      unsettled[id] = nil
      return
    }
    unsettled[id] = now
    scheduleSettleCheck(after: PlacementWatch.settleTime)
  }

  private func scheduleSettleCheck(after delay: UInt64) {
    guard !isSettleTimerArmed else { return }
    isSettleTimerArmed = true
    after(Double(delay) / 1_000_000_000) { worker in
      worker.isSettleTimerArmed = false
      worker.returnStrays()
    }
  }

  private func returnStrays() {
    guard !isStopped else { return }
    let now = uptimeNanoseconds()
    let settled = unsettled.filter { now >= $0.value + PlacementWatch.settleTime }.keys.sorted()
    if !settled.isEmpty, CGEventSource.buttonState(.combinedSessionState, button: .left) {
      for id in settled {
        unsettled[id] = now
      }
    } else {
      events.post(contentsOf: settled.flatMap { returnStray($0) })
    }
    if let movedAt = unsettled.values.min() {
      let deadline = movedAt + PlacementWatch.settleTime
      scheduleSettleCheck(after: deadline > now ? deadline - now : 0)
    }
  }

  private func returnStray(_ id: WindowID) -> [Event] {
    unsettled[id] = nil
    guard responsiveness.isResponsive, windows[id]?.isMinimized == false else { return [] }
    let changes = readFrame(of: id)
    guard changes.isEmpty, let window = windows[id], !window.isNativeFullscreen,
      windows[id]?.watch?.takeReturn(from: window.frame, at: uptimeNanoseconds()) == true
    else { return changes }
    return [.windowStrayed(id, afterRevision: window.revision)]
  }

  private func observeFocus() -> [Event] {
    guard responsiveness.isResponsive else { return [] }
    let revision = activation ?? focusRevisions.lastApplied
    let values: [CFTypeRef?]
    do {
      values = try element.values(of: [
        kAXFrontmostAttribute, kAXFocusedWindowAttribute, kAXMainWindowAttribute,
      ])
    } catch {
      note(error)
      return []
    }
    guard AX.bool(values[0]) == true else {
      guard let main = AX.element(values[2]), let id = windowIDs[main], backgroundTabs[id] != nil
      else { return [] }
      return surface([id])
    }
    activation = nil
    var output: [Event] = []
    var focused: WindowID?
    if let window = AX.element(values[1]).map(sheetOwner) {
      if let id = windowIDs[window], windows[id] != nil {
        focused = id
      } else if let id = windowIDs[window] ?? window.windowID {
        if let event = admit(window, id: id)?.event {
          output.append(event)
        }
        focused = id
      }
    }
    if let previous = lastFocused, previous != focused {
      output += checkExistence(of: previous)
    }
    lastFocused = focused
    let main = AX.element(values[2]).flatMap { windowIDs[$0] ?? $0.windowID }
    output.append(.focusObserved(pid, focused, main: main, afterRevision: revision))
    return output
  }

  private func sheetOwner(of window: AXUIElement) -> AXUIElement {
    var owner = window
    do {
      while windowIDs[owner] == nil, let parent = try owner.sheetParent() {
        owner = parent
      }
    } catch {
      note(error)
    }
    return owner
  }

  private func checkExistence(of id: WindowID) -> [Event] {
    guard let window = windows[id] else { return [] }
    receiveQueuedNotifications()
    guard observations.destroyed.remove(id) == nil else { return [depart(id)] }
    do {
      _ = try window.element.value(of: kAXRoleAttribute)
      return []
    } catch {
      return error.isGone ? [remove(id)] : handle(error, of: id)
    }
  }

  private func snapshot() {
    guard !isStopped, !isStarting, responsiveness.isResponsive else { return }
    let signpost = Diagnostics.axSignposts.beginInterval(
      "snapshot", id: Diagnostics.axSignposts.makeSignpostID(), "pid \(self.pid.rawValue)")
    defer { Diagnostics.axSignposts.endInterval("snapshot", signpost) }
    let listed: [AXUIElement]
    do {
      listed = AX.elements(try element.value(of: kAXWindowsAttribute))
    } catch {
      note(error)
      return
    }
    var shown: [WindowID: AXUIElement] = [:]
    for window in listed where responsiveness.isResponsive {
      do {
        let id: WindowID? =
          if let known = windowIDs[window] { known } else { try window.readWindowID() }
        if let id, shown[id] == nil {
          shown[id] = window
        }
      } catch {
        note(error)
      }
    }
    let entries = WindowList.entries(of: Set(shown.keys).union(windows.keys))
    var output: [Event] = []
    var infos: [WindowID: WindowInfo] = [:]
    let elements = Set(listed)
    for (id, window) in shown.sorted(by: { $0.key < $1.key }) where windows[id] == nil {
      switch admit(window, id: id, level: entries[id]?.level ?? 0, listed: elements) {
      case .created(let info):
        infos[id] = info
      case .replaced(let previous, let info):
        output.append(.windowReplaced(previous, by: info))
        infos[id] = info
      case .background, nil:
        break
      }
    }
    output += retireMergedTabs(windows.keys.filter { shown[$0] == nil }, shown: listed)
    var unreadable: [WindowID] = []
    do {
      for id in windows.keys.sorted() where infos[id] == nil {
        if responsiveness.isResponsive, let batch = inbox.withLock({ $0.takeInterruption() }) {
          run(batch)
        }
        guard responsiveness.isResponsive else { break }
        if let info = try refresh(id, level: entries[id]?.level ?? 0, listedAs: shown[id]) {
          infos[id] = info
        } else if entries[id]?.isOnScreen == true {
          unreadable.append(id)
        } else {
          forget(id)
        }
      }
    } catch {
      note(error)
      events.post(contentsOf: output)
      return
    }
    if responsiveness.isResponsive {
      let present = infos.filter { windows[$0.key] != nil }.sorted { $0.key < $1.key }
      output.append(.appSnapshot(pid, present.map(\.value), unreadable: unreadable))
    }
    events.post(contentsOf: output)
    if unreadable.isEmpty {
      rereadAttempts = 0
    } else {
      rereadLater(unreadable)
    }
  }

  private func rereadLater(_ ids: [WindowID]) {
    guard !isRereadArmed, rereadAttempts < Backoff.delays.count else { return }
    let list = ids.map { String($0.rawValue) }.joined(separator: ", ")
    Diagnostics.worker.notice(
      "Pid \(self.pid.rawValue) lost AX elements of on-screen windows \(list, privacy: .public)")
    isRereadArmed = true
    after(Backoff.delay(forAttempt: rereadAttempts)) { worker in
      worker.isRereadArmed = false
      worker.snapshot()
      worker.drain()
    }
    rereadAttempts += 1
  }

  private func refresh(_ id: WindowID, level: Int, listedAs listed: AXUIElement?)
    throws(AXFailure) -> WindowInfo?
  {
    guard let window = windows[id] else { return nil }
    let info: WindowInfo
    do {
      info = try readInfo(of: window.element, id: id, level: level)
    } catch  where error.isGone {
      guard let listed, listed != window.element else { return nil }
      return try rebind(id, to: listed, level: level)
    }
    windows[id]?.isMinimized = info.isMinimized
    windows[id]?.isNativeFullscreen = info.isNativeFullscreen
    noteFrame(info.frame, of: id)
    return info
  }

  private func rebind(_ id: WindowID, to element: AXUIElement, level: Int) throws(AXFailure)
    -> WindowInfo?
  {
    guard let window = windows[id] else { return nil }
    let info: WindowInfo
    do {
      info = try readInfo(of: element, id: id, level: level)
    } catch  where error.isGone {
      return nil
    }
    windowIDs[window.element] = nil
    track(element, info: info, inheriting: window)
    return info
  }

  private func admit(
    _ window: AXUIElement, id: WindowID, level: Int? = nil, listed: Set<AXUIElement>? = nil
  ) -> Admission? {
    guard responsiveness.isResponsive, windows[id] == nil else { return nil }
    let wasBackgroundTab = backgroundTabs[id] != nil
    let info: WindowInfo
    do {
      let level = level ?? WindowList.entries(of: [id])[id]?.level ?? 0
      info = try readInfo(of: window, id: id, level: level)
    } catch {
      if error.isGone {
        forget(id)
      }
      note(error)
      return nil
    }
    let peers = info.canBeTab ? windows.filter { $0.value.isTabPeer(of: info) } : [:]
    let formerPeers = info.canBeTab ? windows.filter { $0.value.wasTabPeer(of: info) } : [:]
    if !peers.isEmpty || !formerPeers.isEmpty {
      do {
        let listed = if let listed { listed } else { try listedWindows() }
        if try isBackgroundTab(window, behind: peers, listed: listed) {
          if !wasBackgroundTab {
            backgroundTabs[id] = window
            windowIDs[window] = id
            subscribe(window, id: id)
          }
          return .background
        }
        var previous = try previousTab(
          of: window, among: peers, listed: listed, wasBackgroundTab: wasBackgroundTab)
        if previous == nil {
          previous = try previousTab(
            of: window, among: formerPeers.filter { !listed.contains($0.value.element) },
            listed: listed, wasBackgroundTab: wasBackgroundTab)
        }
        if let previous {
          let replaced = windows[previous.id]
          if previous.isGone {
            forget(previous.id)
          } else {
            sendToBackground(previous.id)
          }
          track(window, info: info, inheriting: replaced)
          if lastFocused == previous.id {
            lastFocused = id
          }
          return .replaced(previous.id, info)
        }
      } catch {
        note(error)
      }
    }
    track(window, info: info)
    return .created(info)
  }

  private func listedWindows() throws(AXFailure) -> Set<AXUIElement> {
    Set(AX.elements(try element.value(of: kAXWindowsAttribute)))
  }

  private func isBackgroundTab(
    _ window: AXUIElement, behind peers: [WindowID: TrackedWindow], listed: Set<AXUIElement>
  ) throws(AXFailure) -> Bool {
    guard !listed.contains(window) else { return false }
    for peer in peers.values where listed.contains(peer.element) {
      if try peer.element.nativeTabButtons().count > 1 {
        return true
      }
    }
    return false
  }

  private func previousTab(
    of window: AXUIElement, among peers: [WindowID: TrackedWindow], listed: Set<AXUIElement>,
    wasBackgroundTab: Bool
  ) throws(AXFailure) -> PreviousTab? {
    var presence: [WindowID: TabPresence] = [:]
    for (id, peer) in peers {
      guard !listed.contains(peer.element) else {
        presence[id] = .listed
        continue
      }
      do {
        _ = try peer.element.value(of: kAXRoleAttribute)
        presence[id] = .unlisted
      } catch  where error.isGone {
        presence[id] = .gone
      }
    }
    var isTab = wasBackgroundTab
    var inTabBar: Set<WindowID> = []
    let alive = presence.filter { $0.value != .gone }
    if wasBackgroundTab ? !alive.isEmpty : alive.values.contains(.unlisted) {
      let buttons = try window.nativeTabButtons()
      isTab = isTab || buttons.count > 1
      if buttons.count > 1, alive.count > 1 || alive.values.contains(.listed) {
        inTabBar = try windows(alive.keys, listedIn: buttons)
      }
    }
    return NativeTabs.previousTab(among: presence, isTab: isTab, inTabBar: inTabBar).map {
      PreviousTab(id: $0, isGone: presence[$0] == .gone)
    }
  }

  private func windows(_ ids: some Sequence<WindowID>, listedIn buttons: [AXUIElement])
    throws(AXFailure) -> Set<WindowID>
  {
    let background = Set(try NativeTabs.read(buttons).filter { !$0.isSelected }.map(\.title))
    var listed: Set<WindowID> = []
    for id in ids {
      guard let window = windows[id] else { continue }
      if let title = AX.string(try window.element.value(of: kAXTitleAttribute)),
        background.contains(title)
      {
        listed.insert(id)
      }
    }
    return listed
  }

  private func depart(_ id: WindowID) -> Event {
    if let (window, info) = nextTab(after: id), let closed = windows[id] {
      forget(id)
      track(window, info: info, inheriting: closed)
      if lastFocused == id {
        lastFocused = info.id
      }
      return .windowReplaced(id, by: info)
    }
    return remove(id)
  }

  private func nextTab(after id: WindowID) -> (AXUIElement, WindowInfo)? {
    guard responsiveness.isResponsive, !backgroundTabs.isEmpty, let closed = windows[id],
      !closed.isMinimized
    else { return nil }
    do {
      guard let main = AX.element(try element.value(of: kAXMainWindowAttribute)),
        let next = windowIDs[main] ?? main.windowID, next != id, windows[next] == nil
      else { return nil }
      let level = WindowList.entries(of: [next])[next]?.level ?? 0
      let info = try readInfo(of: main, id: next, level: level)
      guard info.canBeTab, closed.isTabPeer(of: info) else { return nil }
      return (main, info)
    } catch {
      note(error)
      return nil
    }
  }

  private func surface(_ tabs: Set<WindowID>) -> [Event] {
    guard responsiveness.isResponsive, !tabs.isEmpty else { return [] }
    let listed: Set<AXUIElement>
    do {
      listed = try listedWindows()
    } catch {
      note(error)
      return []
    }
    return tabs.sorted().compactMap { id in
      guard let window = backgroundTabs[id], listed.contains(window) else { return nil }
      return admit(window, id: id, listed: listed)?.event
    }
  }

  private func retireMergedTabs(_ unlisted: [WindowID], shown: [AXUIElement]) -> [Event] {
    let candidates = unlisted.filter { id in
      windows[id].map { !$0.isMinimized && !$0.isNativeFullscreen } ?? false
    }
    guard responsiveness.isResponsive, !candidates.isEmpty else { return [] }
    var tabs: [NativeTab] = []
    var titles: [WindowID: String] = [:]
    do {
      for window in shown {
        tabs += try window.nativeTabs()
      }
      guard tabs.contains(where: { !$0.isSelected }) else { return [] }
      for id in candidates {
        guard let window = windows[id] else { continue }
        titles[id] = AX.string(try window.element.value(of: kAXTitleAttribute)) ?? ""
      }
    } catch {
      note(error)
      return []
    }
    return NativeTabs.absorbed(titles, into: tabs).map { id in
      sendToBackground(id)
      return .windowDestroyed(id)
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
      isNativeFullscreen: AX.bool(values[6]) ?? false,
      isModal: AX.bool(values[7]) ?? false,
      isFullscreenButtonEnabled: isFullscreenButtonEnabled,
      hasButtons: values[8...].contains { AX.element($0) != nil }
    )
  }

  private func track(
    _ window: AXUIElement, info: WindowInfo, inheriting previous: TrackedWindow? = nil
  ) {
    enhancedUI.invalidateCache()
    let isSubscribed = backgroundTabs.removeValue(forKey: info.id) != nil
    windows[info.id] = TrackedWindow(
      element: window,
      frame: info.frame,
      revision: previous?.revision ?? .initial,
      isMinimized: info.isMinimized,
      isNativeFullscreen: info.isNativeFullscreen,
      hiddenAt: previous?.hiddenAt,
      watch: previous?.watch
    )
    windowIDs[window] = info.id
    noteFrame(info.frame, of: info.id)
    if !isSubscribed {
      subscribe(window, id: info.id)
    }
  }

  private func subscribe(_ window: AXUIElement, id: WindowID) {
    guard let observer else { return }
    let code = AXObserverAddNotification(
      observer, window, kAXUIElementDestroyedNotification as CFString, context)
    guard code != .cannotComplete else {
      awaitingSubscription.insert(id)
      note(AXFailure(code: code))
      return
    }
    awaitingSubscription.remove(id)
    if code == .invalidUIElement {
      after(0) { $0.events.post(contentsOf: $0.handle(AXFailure(code: code), of: id)) }
    }
  }

  private func finishSubscriptions() {
    for id in awaitingSubscription.sorted() where responsiveness.isResponsive {
      if let window = windows[id]?.element ?? backgroundTabs[id] {
        subscribe(window, id: id)
      }
    }
  }

  private func sendToBackground(_ id: WindowID) {
    guard let window = windows.removeValue(forKey: id) else { return }
    backgroundTabs[id] = window.element
    frameReads.forget(id)
    titleReads.forget(id)
    unsettled[id] = nil
    inbox.withLock { $0.discard(id) }
  }

  private func forget(_ id: WindowID) {
    guard
      let element = windows.removeValue(forKey: id)?.element
        ?? backgroundTabs.removeValue(forKey: id)
    else { return }
    windowIDs[element] = nil
    awaitingSubscription.remove(id)
    frameReads.forget(id)
    titleReads.forget(id)
    unsettled[id] = nil
    inbox.withLock { $0.discard(id) }
  }

  private func drain() {
    guard !isStopped else { return }
    inbox.withLock { $0.isDrainScheduled = false }
    guard observesOnly || responsiveness.isResponsive else {
      let skipped = inbox.withLock { $0.skipFocus() }
      if let focus = skipped.focus {
        focusRevisions.markApplied(focus.revision)
      }
      latency.cancel(skipped.cancelled)
      return
    }
    run(inbox.withLock { $0.take() })
  }

  private func run(_ batch: WorkerBatch) {
    if !batch.isEmpty, let submittedAt = batch.submittedAt {
      latency.record(.queue, since: submittedAt)
    }
    if batch.changesWindows {
      if observesOnly {
        pretendToApply(batch)
      } else {
        let start = uptimeNanoseconds()
        apply(batch)
        latency.record(.apply, since: start)
      }
    }
    if batch.isEmpty {
      latency.cancel(batch.traces)
    } else {
      latency.finish(batch.traces)
    }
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
    for placement in batch.shown where !place(placement) {
      unapplied.append(placement)
    }
    for placement in batch.hidden where !place(placement) {
      unapplied.append(placement)
    }
    if let focus = batch.focus {
      focusWindow(focus)
    }
    finishFrameWrites()
    for id in batch.closes where responsiveness.isResponsive {
      close(id)
    }
    if !unapplied.isEmpty {
      inbox.withLock { $0.restore(unapplied) }
    }
  }

  private func prepareFrameWrite() throws(AXFailure) {
    do {
      try enhancedUI.prepare(element, at: uptimeNanoseconds())
    } catch {
      if error.isTimeout { throw error }
    }
  }

  private func finishFrameWrites() {
    guard let delay = enhancedUI.finishBatch(at: uptimeNanoseconds()), responsiveness.isResponsive
    else { return }
    if delay == 0 {
      restoreEnhancedUI()
    } else {
      let seconds = Double(delay) / 1_000_000_000
      if let restoreTimer {
        CFRunLoopTimerSetNextFireDate(restoreTimer, CFAbsoluteTimeGetCurrent() + seconds)
      } else {
        restoreTimer = after(seconds) { $0.restoreEnhancedUI() }
      }
    }
  }

  private func restoreEnhancedUI() {
    if let restoreTimer {
      CFRunLoopTimerInvalidate(restoreTimer)
      self.restoreTimer = nil
    }
    guard enhancedUI.needsRestore, isStopped || responsiveness.isResponsive else { return }
    do {
      try enhancedUI.restore(element)
    } catch {
      Diagnostics.worker.notice(
        "Cannot restore AXEnhancedUserInterface for pid \(self.pid.rawValue): \(error.code.rawValue)"
      )
      guard !isStopped else { return }
      note(error)
      if enhancedUI.shouldRetryRestore, !error.isTimeout {
        restoreTimer = after(Backoff.delay(forAttempt: 0)) { $0.restoreEnhancedUI() }
      }
    }
  }

  private func place(_ pending: PendingPlacement) -> Bool {
    guard responsiveness.isResponsive else { return false }
    guard let window = windows[pending.window] else { return true }
    let signpost = Diagnostics.axSignposts.beginInterval(
      "place", id: Diagnostics.axSignposts.makeSignpostID(), "window \(pending.window.rawValue)")
    defer { Diagnostics.axSignposts.endInterval("place", signpost) }
    do {
      switch pending.placement {
      case .frame(let target):
        let written = try write(target, to: window.element, from: window.frame)
        windows[pending.window]?.notePlaced(written.frame)
        if written.awaitsDisplayChange {
          resizeAfterDisplayChange(pending, attempt: 0)
        }
      case .hidden(let origin):
        var frame = window.frame
        if !window.isHidden(at: origin) {
          try prepareFrameWrite()
          try window.element.set(kAXPositionAttribute, to: AX.value(origin))
          frame = Rect(origin: origin, size: frame.size)
        }
        windows[pending.window]?.notePlaced(frame, hiddenAt: origin)
      }
      windows[pending.window]?.revision = pending.revision
      unsettled[pending.window] = nil
      return true
    } catch {
      events.post(contentsOf: handle(error, of: pending.window))
      return error.isGone ? windows[pending.window] == nil : !error.isTimeout
    }
  }

  private func write(_ target: Rect, to window: AXUIElement, from known: Rect) throws(AXFailure)
    -> (frame: Rect, awaitsDisplayChange: Bool)
  {
    var frame = known
    var awaitsDisplayChange = false
    let plan = FrameWrite.plan(
      from: known, to: target, display: Displays.display(containing:),
      bounds: { Rect(CGDisplayBounds($0)) })
    if !plan.isEmpty { try prepareFrameWrite() }
    try FrameWrite.apply(plan) { write throws(AXFailure) in
      switch write {
      case .position(let origin):
        try window.set(kAXPositionAttribute, to: AX.value(origin))
        frame = Rect(origin: origin, size: frame.size)
      case .size(let size):
        try window.set(kAXSizeAttribute, to: AX.value(size))
        frame = Rect(origin: frame.origin, size: size)
      case .alignRight(let edge, let top):
        let size = AX.size(try window.value(of: kAXSizeAttribute)).map(Size.init) ?? frame.size
        let origin = Point(x: edge - size.width, y: top)
        try window.set(kAXPositionAttribute, to: AX.value(origin))
        frame = Rect(origin: origin, size: size)
      case .resizeAfterDisplayChange(let size):
        let current = AX.size(try? window.value(of: kAXSizeAttribute)).map(Size.init)
        awaitsDisplayChange = current.map { !$0.isClose(to: size) } ?? false
      }
    }
    return (frame, awaitsDisplayChange)
  }

  private func resizeAfterDisplayChange(_ pending: PendingPlacement, attempt: Int) {
    guard attempt < Self.displayChangeDelays.count else { return }
    after(Self.displayChangeDelays[attempt]) { worker in
      worker.finishResize(pending, attempt: attempt)
    }
  }

  private func finishResize(_ pending: PendingPlacement, attempt: Int) {
    guard !isStopped, responsiveness.isResponsive, let window = windows[pending.window],
      window.revision == pending.revision, case .frame(let target) = pending.placement,
      !CGEventSource.buttonState(.combinedSessionState, button: .left),
      let size = AX.size(try? window.element.value(of: kAXSizeAttribute)).map(Size.init),
      !size.isClose(to: target.size)
    else { return }
    defer { finishFrameWrites() }
    do {
      try prepareFrameWrite()
      try window.element.set(kAXSizeAttribute, to: AX.value(target.size))
    } catch {
      events.post(contentsOf: handle(error, of: pending.window))
      return
    }
    resizeAfterDisplayChange(pending, attempt: attempt + 1)
  }

  private struct WindowFocus: FocusTarget {
    let window: AXUIElement
    let app: AXUIElement
    let application: NSRunningApplication

    func makeMain() throws(AXFailure) {
      try Diagnostics.axSignposts.measure("main") { () throws(AXFailure) in
        try window.set(kAXMainAttribute, to: true as CFBoolean)
      }
    }

    func raise() throws(AXFailure) {
      try Diagnostics.axSignposts.measure("raise") { () throws(AXFailure) in
        try window.perform(kAXRaiseAction)
      }
    }

    func activate() -> Bool {
      Diagnostics.axSignposts.measure("activate") { application.activate(options: []) }
    }

    func makeFrontmost() throws(AXFailure) {
      try Diagnostics.axSignposts.measure("frontmost") { () throws(AXFailure) in
        try app.set(kAXFrontmostAttribute, to: true as CFBoolean)
      }
    }
  }

  private func focusWindow(_ focus: PendingFocus) {
    defer { focusRevisions.markApplied(focus.revision) }
    guard responsiveness.isResponsive, let window = windows[focus.window] else { return }
    let target = WindowFocus(window: window.element, app: element, application: application)
    do {
      guard try focusRevisions.apply(focus.revision, to: target) else { return }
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
    guard WindowList.entries(of: [id])[id]?.isOnScreen != true else {
      rereadLater([id])
      return []
    }
    return [remove(id)]
  }

  private func remove(_ id: WindowID) -> Event {
    forget(id)
    return .windowDestroyed(id)
  }

  private func note(_ failure: AXFailure) {
    guard failure.isTimeout, responsiveness.noteTimeout() else { return }
    Diagnostics.worker.notice("Pid \(self.pid.rawValue) stopped responding to AX requests")
    events.post(.appResponsivenessChanged(pid, isResponsive: false))
    scheduleProbe()
  }

  private func scheduleProbe() {
    guard let delay = responsiveness.probeDelay else { return }
    probeTimer = after(delay) { $0.probe() }
  }

  private func probeNow() {
    if let probeTimer {
      CFRunLoopTimerInvalidate(probeTimer)
    }
    probeTimer = nil
    probe()
  }

  private func probe() {
    guard !isStopped, !responsiveness.isResponsive else { return }
    do {
      let target = responsiveness.probesQuickly ? probeElement : element
      _ = try target.value(of: kAXRoleAttribute)
    } catch {
      if error.isTimeout {
        responsiveness.noteProbeTimedOut()
        scheduleProbe()
      }
      return
    }
    Diagnostics.worker.notice("Pid \(self.pid.rawValue) responds to AX requests again")
    responsiveness.noteResponded()
    if enhancedUI.shouldRetryRestore {
      restoreEnhancedUI()
      guard responsiveness.isResponsive else { return }
    }
    observations.focusChanged = true
    events.post(.appResponsivenessChanged(pid, isResponsive: true))
    if isSubscribed {
      finishSubscriptions()
      snapshot()
    } else {
      subscribe()
    }
    drain()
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
