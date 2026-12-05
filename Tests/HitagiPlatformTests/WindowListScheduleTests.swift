import Testing

@testable import HitagiPlatform

struct WindowListScheduleTests {
  let second: UInt64 = 1_000_000_000

  @Test func listsAreDueUntilTheFirstRequest() {
    #expect(WindowListSchedule().isDue(at: 0))
  }

  @Test func quietPeriodsWaitForTheIdleInterval() {
    var schedule = WindowListSchedule()
    schedule.noteRequest(at: 100 * second)
    #expect(!schedule.isDue(at: 105 * second))
    #expect(!schedule.isDue(at: 129 * second))
    #expect(schedule.isDue(at: 130 * second))
  }

  @Test func activityMakesTheNextTickDue() {
    var schedule = WindowListSchedule()
    schedule.noteRequest(at: 100 * second)
    schedule.noteActivity()
    #expect(schedule.isDue(at: 105 * second))
    schedule.noteRequest(at: 105 * second)
    #expect(!schedule.isDue(at: 110 * second))
  }
}
