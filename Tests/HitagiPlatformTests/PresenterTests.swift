import Testing

@testable import HitagiCore
@testable import HitagiPlatform

@MainActor
struct PresenterTests {
  @Test func skipsIntermediateFramesAndComparesWithTheLastDisplayedFrame() {
    let latency = LatencyRecorder()
    let presenter = Presenter(overlays: nil, latency: latency)
    var shown: [WorkspaceName] = []
    presenter.onStatusChange = { shown.append($0.workspace) }
    var frame = CoreState(config: .blank).presentation
    let names: [WorkspaceName] = ["1", "2", "3"]
    for name in names {
      frame.status.workspace = name
      presenter.submit(frame)
    }
    presenter.displayLatest()
    #expect(shown == ["3"])
    frame.status.workspace = "2"
    presenter.submit(frame)
    frame.status.workspace = "3"
    presenter.submit(frame)
    presenter.displayLatest()
    #expect(shown == ["3"])
    #expect(latency.summaries(resetting: false).first?.count == 1)
    frame.status.workspace = "4"
    presenter.submit(frame)
    presenter.stop()
    presenter.displayLatest()
    #expect(shown == ["3"])
  }
}
