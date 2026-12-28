import HitagiCore
import Testing

struct CommandParserTests {
  @Test func parsesBatchesWithFlags() throws {
    let commands = try Command.parse(
      "focus left; move-to-workspace web --focus-follows-window; layout master-stack bsp dwindle")
    #expect(
      commands == [
        .focus(.left),
        .moveToWorkspace(.name("web"), focusFollowsWindow: true),
        .layout([.masterStack, .bsp, .dwindle]),
      ]
    )
  }

  @Test func parsesTheLayoutVocabulary() throws {
    #expect(
      try Command.parse("orientation horizontal vertical")
        == [.edit(.orientation([.horizontal, .vertical]))])
    #expect(try Command.parse("float") == [.float(.toggle)])
    #expect(try Command.parse("float on") == [.float(.on)])
    #expect(try Command.parse("promote") == [.promote])
    #expect(try Command.parse("focus next") == [.focusInOrder(.next)])
    #expect(try Command.parse("move prev") == [.moveInOrder(.previous)])
    #expect(throws: CommandParseError.invalidArgument(command: "layout", argument: "floating")) {
      try Command.parse("layout floating")
    }
    #expect(throws: CommandParseError.missingArgument(command: "orientation")) {
      try Command.parse("orientation")
    }
  }

  @Test func parsesFocusByKind() throws {
    #expect(try Command.parse("focus floating") == [.focusKind([.floating])])
    #expect(try Command.parse("focus floating tiling") == [.focusKind([.floating, .tiling])])
    #expect(throws: CommandParseError.invalidArgument(command: "focus", argument: "sideways")) {
      try Command.parse("focus sideways")
    }
    #expect(throws: CommandParseError.invalidArgument(command: "focus", argument: "left")) {
      try Command.parse("focus floating left")
    }
  }

  @Test func parsesResizeAmounts() throws {
    #expect(try Command.parse("resize smart -50") == [.edit(.resize(.smart, .by(-50)))])
    #expect(try Command.parse("resize width +10") == [.edit(.resize(.width, .by(10)))])
    #expect(try Command.parse("resize height 300") == [.edit(.resize(.height, .to(300)))])
  }

  @Test func parsesColumnCommands() throws {
    #expect(try Command.parse("consume-or-expel left") == [.scroll(.consumeOrExpel(.left))])
    #expect(try Command.parse("column-width next") == [.scroll(.columnWidth(.preset(.next)))])
    #expect(try Command.parse("column-width prev") == [.scroll(.columnWidth(.preset(.previous)))])
    #expect(try Command.parse("column-width -10%") == [.scroll(.columnWidth(.share(.by(-0.1))))])
    #expect(try Command.parse("column-width 50%") == [.scroll(.columnWidth(.share(.to(0.5))))])
    #expect(try Command.parse("maximize-column") == [.scroll(.maximizeColumn(.toggle))])
    #expect(try Command.parse("maximize-column off") == [.scroll(.maximizeColumn(.off))])
    #expect(try Command.parse("center-column") == [.scroll(.centerColumn)])
    #expect(throws: CommandParseError.invalidArgument(command: "consume-or-expel", argument: "up"))
    {
      try Command.parse("consume-or-expel up")
    }
    #expect(throws: CommandParseError.invalidArgument(command: "column-width", argument: "500")) {
      try Command.parse("column-width 500")
    }
  }

  @Test func parsesTreeContainerCommands() throws {
    #expect(try Command.parse("focus parent") == [.tree(.focusParent)])
    #expect(try Command.parse("focus child") == [.tree(.focusChild)])
    #expect(try Command.parse("split horizontal") == [.tree(.split(.horizontal))])
    #expect(try Command.parse("split vertical") == [.tree(.split(.vertical))])
    #expect(try Command.parse("split toggle") == [.tree(.split(.toggle))])
    #expect(
      try Command.parse("container-layout tabbed stacked tiles")
        == [.tree(.containerLayout([.tabbed, .stacked, .tiles]))])
    #expect(throws: CommandParseError.invalidArgument(command: "split", argument: "diagonal")) {
      try Command.parse("split diagonal")
    }
  }

  @Test func parsesMasterAdjustments() throws {
    #expect(try Command.parse("master-size +5%") == [.masterStack(.size(.by(0.05)))])
    #expect(try Command.parse("master-size 60%") == [.masterStack(.size(.to(0.6)))])
    #expect(try Command.parse("master-count -1") == [.masterStack(.count(.by(-1)))])
    #expect(try Command.parse("master-count 2") == [.masterStack(.count(.to(2)))])
    #expect(throws: CommandParseError.invalidArgument(command: "master-size", argument: "0.6")) {
      try Command.parse("master-size 0.6")
    }
    #expect(throws: CommandParseError.invalidArgument(command: "master-count", argument: "1.5")) {
      try Command.parse("master-count 1.5")
    }
  }

  @Test func keepsExecScriptVerbatim() throws {
    #expect(
      try Command.parse("exec open -a 'Visual Studio Code'") == [
        .exec("open -a 'Visual Studio Code'")
      ])
    #expect(
      try Command.parse(arguments: ["exec", "open", "-a", "Visual Studio Code"])
        == .exec("open -a 'Visual Studio Code'"))
  }

  @Test func honoursQuotesInArguments() throws {
    #expect(
      try Command.parse("workspace \"my space\"") == [
        .workspace(.name("my space"))
      ])
    #expect(try Command.parse("mode 'a;b'") == [.mode("a;b")])
  }

  @Test func parsesMonitorTargets() throws {
    #expect(
      try Command.parse("focus-monitor right") == [
        .focusMonitor(.direction(.right))
      ])
    #expect(
      try Command.parse("move-workspace-to-monitor next --wrap-around") == [
        .moveWorkspaceToMonitor(.relative(.next, wrapsAround: true))
      ])
    #expect(
      try Command.parse("focus-monitor 2") == [
        .focusMonitor(.pattern(.index(2)))
      ])
    #expect(
      try Command.parse("focus-monitor dell") == [
        .focusMonitor(.pattern(.name("dell")))
      ])
  }

  @Test func acceptsTargetFlagsOnlyWhereTheyMeanSomething() throws {
    #expect(
      try Command.parse("workspace --auto-back-and-forth 2")
        == [.workspace(.name("2", autoBackAndForth: true))])
    #expect(
      try Command.parse("workspace prev --wrap-around")
        == [.workspace(.relative(.previous, wrapsAround: true))])
    #expect(
      throws: CommandParseError.invalidArgument(command: "workspace", argument: "--wrap-around")
    ) {
      try Command.parse("workspace --wrap-around 2")
    }
    #expect(
      throws: CommandParseError.invalidArgument(
        command: "workspace", argument: "--auto-back-and-forth")
    ) {
      try Command.parse("workspace next --auto-back-and-forth")
    }
    #expect(
      throws: CommandParseError.invalidArgument(command: "focus-monitor", argument: "--wrap-around")
    ) {
      try Command.parse("focus-monitor --wrap-around left")
    }
  }

  @Test func parsesToggles() throws {
    #expect(try Command.parse("enable off; enable toggle") == [.enable(.off), .enable(.toggle)])
    #expect(try Command.parse("fullscreen") == [.fullscreen(.toggle, keepsOuterGaps: true)])
    #expect(
      try Command.parse("fullscreen on --no-outer-gaps") == [
        .fullscreen(.on, keepsOuterGaps: false)
      ])
    #expect(throws: CommandParseError.missingArgument(command: "enable")) {
      try Command.parse("enable")
    }
    #expect(throws: CommandParseError.invalidArgument(command: "enable", argument: "maybe")) {
      try Command.parse("enable maybe")
    }
  }

  @Test func reportsErrors() {
    #expect(throws: CommandParseError.unknownCommand("jump")) { try Command.parse("jump") }
    #expect(throws: CommandParseError.missingArgument(command: "move")) {
      try Command.parse("move")
    }
    #expect(throws: CommandParseError.invalidArgument(command: "focus", argument: "west")) {
      try Command.parse("focus west")
    }
    #expect(throws: CommandParseError.invalidArgument(command: "close", argument: "now")) {
      try Command.parse("close now")
    }
    #expect(throws: CommandParseError.unterminatedQuote) { try Command.parse("workspace 'web") }
    #expect(throws: CommandParseError.empty) { try Command.parse(" ; ") }
  }
}
