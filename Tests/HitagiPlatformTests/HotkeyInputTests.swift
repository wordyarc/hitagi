import HitagiConfig
import HitagiCore
import Testing

@testable import HitagiPlatform

struct HotkeyInputTests {
  private let inbox = EventInbox()
  private let prefix = Hotkey([.option, .shift], .semicolon)
  private let f = Hotkey([], .f)
  private let workspace = Hotkey(.option, .digit2)

  private func configured() -> CoreState {
    var state = CoreState(config: .default)
    _ = reduce(&state, .configLoaded(.default))
    inbox.install(InputBindings(state), completing: 0)
    return state
  }

  @Test(arguments: [HotkeySource.carbon, .tap])
  func aFastModeSequenceDoesNotLeakTheFirstFOrSwallowTheSecond(source: HotkeySource) {
    var state = configured()
    inbox.acceptHotkeys(from: source)
    #expect(inbox.press(prefix, from: source, delay: 0))
    #expect(inbox.carbonKeys.contains(f) == (source == .carbon))
    #expect(inbox.press(f, from: source, delay: 0))
    #expect(!inbox.press(f, from: source, delay: 0))
    let messages = inbox.take()
    #expect(messages.count == 2)
    for case .press(let press) in messages {
      _ = reduce(&state, .hotkeyPressed(press.hotkey))
    }
    #expect(state.mode == .main)
    #expect(!inbox.carbonKeys.contains(f))
  }

  @Test func onlyTheActiveSourceCanConsumeKeys() {
    _ = configured()
    #expect(!inbox.press(workspace, from: .tap, delay: 0))
    inbox.acceptHotkeys(from: .tap)
    #expect(inbox.carbonKeys.isEmpty)
    #expect(!inbox.press(workspace, from: .carbon, delay: 0))
    #expect(inbox.press(workspace, from: .tap, delay: 0))
    inbox.acceptHotkeys(from: .carbon)
    #expect(inbox.carbonKeys.contains(workspace))
    #expect(inbox.press(workspace, from: .carbon, delay: 0))
    inbox.close()
    #expect(!inbox.press(workspace, from: .carbon, delay: 0))
    inbox.post(.terminationRequested)
    #expect(inbox.take().count == 2)
  }

  @Test func noInputUntilConfigIsLoadedOrWhileSessionIsSuspended() {
    var state = CoreState(config: .default)
    inbox.install(InputBindings(state), completing: 0)
    #expect(inbox.carbonKeys.isEmpty)
    _ = reduce(&state, [.configLoaded(.default), .sessionChanged(isActive: false)])
    inbox.install(InputBindings(state), completing: 0)
    #expect(!inbox.press(workspace, from: .carbon, delay: 0))
  }

  @Test func externalChangesAreBarriersEvenWhenTheModelHasTakenTheFirstBatch() {
    var state = configured()
    let mode = Event.command(CommandRequest(commands: [.mode("service")]))
    inbox.post(mode)
    _ = inbox.take()
    #expect(!inbox.press(workspace, from: .carbon, delay: 0))
    let secure = Event.secureInputChanged(isEnabled: true)
    inbox.post(secure)
    _ = reduce(&state, mode)
    inbox.install(InputBindings(state), completing: 1)
    #expect(!inbox.press(f, from: .carbon, delay: 0))
    _ = inbox.take()
    _ = reduce(&state, secure)
    inbox.install(InputBindings(state), completing: 1)
    #expect(inbox.press(Hotkey(.control, .f), from: .carbon, delay: 0))
    #expect(inbox.press(Hotkey([.control, .option], .digit2), from: .carbon, delay: 0))
  }

  @Test func carbonRefreshesOnlyWhenTheActiveTableChanges() {
    var config = Config.default
    let toggle = Hotkey([.option, .control], .p)
    config.modes = [
      BindingMode(
        name: .main,
        bindings: [
          Keybinding(toggle, [.enable(.toggle)]), Keybinding(workspace, [.mode(.main)]),
        ])
    ]
    var state = CoreState(config: config)
    _ = reduce(&state, .configLoaded(config))
    inbox.install(InputBindings(state), completing: 0)
    var changes: [Set<Hotkey>] = []
    func press(_ key: Hotkey) -> Bool {
      inbox.press(key, from: .carbon, delay: 0) {
        changes.append(Set(inbox.carbonKeys))
      }
    }
    #expect(press(workspace))
    #expect(press(toggle))
    #expect(!press(workspace))
    #expect(press(toggle))
    #expect(press(workspace))
    #expect(changes == [[toggle], [toggle, workspace]])
  }

  @Test func unboundKeysAndTheirRepeatsPassThrough() {
    var capture = KeyCapture()
    #expect(capture.keyDown(f, repeating: false) { _ in false } == false)
    #expect(capture.keyDown(f, repeating: true) { _ in true } == false)
    #expect(capture.keyUp(.f) == false)
  }

  @Test func matchedKeysKeepTheirRepeatsAndReleaseEvenAfterModifiersChange() {
    var capture = KeyCapture()
    var presses: [Hotkey] = []
    func accept(_ key: Hotkey) -> Bool {
      presses.append(key)
      return true
    }
    #expect(capture.keyDown(workspace, repeating: false, accept: accept) == true)
    #expect(capture.keyDown(workspace, repeating: true, accept: accept) == true)
    #expect(capture.keyDown(Hotkey([], .digit2), repeating: true, accept: accept) == true)
    #expect(capture.keyUp(.digit2) == true)
    #expect(capture.keyUp(.digit2) == false)
    #expect(presses == [workspace, workspace])
  }
}
