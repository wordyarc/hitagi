import ApplicationServices
import Dispatch
import HitagiCore
import Testing

@testable import HitagiPlatform

struct FocusTests {
  enum Step: CaseIterable {
    case main, raise, activate, frontmost
  }

  private final class Target: FocusTarget {
    var steps: [Step] = []
    var onStep: (Step) -> Void = { _ in }
    var activates = true
    var timeout: Step?

    func makeMain() throws(AXFailure) { try perform(.main) }
    func raise() throws(AXFailure) { try perform(.raise) }
    func makeFrontmost() throws(AXFailure) { try perform(.frontmost) }

    func activate() -> Bool {
      steps.append(.activate)
      onStep(.activate)
      return activates
    }

    private func perform(_ step: Step) throws(AXFailure) {
      steps.append(step)
      onStep(step)
      if timeout == step { throw AXFailure(code: .cannotComplete) }
    }
  }

  private let revisions = FocusRevisions()
  private let first = Revision(rawValue: 1)
  private let second = Revision(rawValue: 2)
  private let third = Revision(rawValue: 3)

  @Test(arguments: [true, false])
  func onlyFailedActivationNeedsFrontmost(activates: Bool) throws {
    let app = Target()
    app.activates = activates
    revisions.request(first)
    #expect(try revisions.apply(first, to: app))
    #expect(app.steps == (activates ? [.main, .raise, .activate] : Step.allCases))
    revisions.request(second)
    let stale = Target()
    #expect(try !revisions.apply(first, to: stale))
    #expect(stale.steps.isEmpty)
  }

  @Test(arguments: Step.allCases)
  func switchingBackStopsTheOtherAppAfterItsInFlightCall(step: Step) throws {
    let a = Target()
    let b = Target()
    revisions.request(first)
    #expect(try revisions.apply(first, to: a))
    revisions.markApplied(first)
    a.steps = []
    revisions.request(second)
    b.activates = false
    b.onStep = { current in
      guard current == step else { return }
      revisions.request(third)
      #expect((try? revisions.apply(third, to: a)) == true)
      revisions.markApplied(third)
    }
    #expect(try !revisions.apply(second, to: b))
    revisions.markApplied(second)
    #expect(revisions.lastApplied == third)
    #expect(a.steps == [.main, .raise, .activate])
    #expect(b.steps == Array(Step.allCases.prefix { $0 != step }) + [step])
  }

  @Test func successfulButLateActivationIsNotReportedAsCurrent() throws {
    let app = Target()
    revisions.request(first)
    app.onStep = { if $0 == .activate { revisions.request(second) } }
    #expect(try !revisions.apply(first, to: app))
    #expect(app.steps == [.main, .raise, .activate])
  }

  @Test func aBlockedRaiseDoesNotHoldUpFocusInAnotherProcess() async {
    let slow = RunLoopExecutor(name: "hitagi.tests.slow")
    let fast = RunLoopExecutor(name: "hitagi.tests.fast")
    defer {
      slow.stop()
      fast.stop()
    }
    revisions.request(first)
    await withCheckedContinuation { done in
      slow.perform {
        let app = Target()
        let activated = DispatchSemaphore(value: 0)
        app.onStep = { step in
          guard step == .raise else { return }
          fast.perform {
            defer { activated.signal() }
            revisions.request(second)
            #expect((try? revisions.apply(second, to: Target())) == true)
            revisions.markApplied(second)
          }
          #expect(activated.wait(timeout: .now() + 2) == .success)
        }
        #expect((try? revisions.apply(first, to: app)) == false)
        revisions.markApplied(first)
        #expect(app.steps == [.main, .raise])
        done.resume()
      }
    }
    #expect(revisions.lastApplied == second)
  }

  @Test(arguments: [Step.main, .raise, .frontmost])
  func timeoutIsReportedEvenIfTheRequestWasSuperseded(step: Step) {
    let app = Target()
    app.activates = false
    app.timeout = step
    revisions.request(first)
    app.onStep = { if $0 == step { revisions.request(second) } }
    #expect(throws: AXFailure(code: .cannotComplete)) {
      try revisions.apply(first, to: app)
    }
    #expect(app.steps.last == step)
  }
}
