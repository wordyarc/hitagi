import Foundation
import Synchronization

final class RunLoopExecutor: SerialExecutor, @unchecked Sendable {
  private let runLoop: CFRunLoop

  init(name: String) {
    let ready = DispatchSemaphore(value: 0)
    let handoff = Mutex<Unmanaged<CFRunLoop>?>(nil)
    let thread = Thread {
      var context = CFRunLoopSourceContext()
      let keepAlive = CFRunLoopSourceCreate(nil, 0, &context)
      CFRunLoopAddSource(CFRunLoopGetCurrent(), keepAlive, .defaultMode)
      handoff.withLock { $0 = Unmanaged.passRetained(CFRunLoopGetCurrent()) }
      ready.signal()
      CFRunLoopRun()
    }
    thread.name = name
    thread.qualityOfService = .userInteractive
    thread.start()
    ready.wait()
    runLoop = handoff.withLock { $0!.takeRetainedValue() }
  }

  func enqueue(_ job: consuming ExecutorJob) {
    let job = UnownedJob(job)
    let executor = asUnownedSerialExecutor()
    CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue) {
      job.runSynchronously(on: executor)
    }
    CFRunLoopWakeUp(runLoop)
  }

  func checkIsolated() {
    precondition(CFRunLoopGetCurrent() === runLoop, "Expected to run on the executor's run loop")
  }

  func perform(_ body: @escaping @Sendable () -> Void) {
    CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue, body)
    CFRunLoopWakeUp(runLoop)
  }

  func perform<Target: Actor>(
    on actor: Target, _ body: @escaping @Sendable (isolated Target) -> Void
  ) {
    perform { actor.assumeIsolated(body) }
  }

  func runQueuedSources(in mode: CFRunLoopMode) {
    var idlePasses = 0
    while idlePasses < 2 {
      idlePasses = CFRunLoopRunInMode(mode, 0, true) == .handledSource ? 0 : idlePasses + 1
    }
    CFRunLoopWakeUp(runLoop)
  }

  func stop() {
    perform { CFRunLoopStop(CFRunLoopGetCurrent()) }
  }
}
