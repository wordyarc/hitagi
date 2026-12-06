import HitagiConfig
import HitagiCore

enum Query: String, CaseIterable, Sendable {
  case workspaces
  case windows
  case monitors
  case focused
  case mode
  case apps
}

enum ConfigOutput: Hashable, Sendable {
  case show
  case defaults
  case preset(String)
}

enum IPCAction: Hashable, Sendable {
  case commands([Command])
  case query(Query, json: Bool)
  case config(ConfigOutput)
  case latency(json: Bool, resets: Bool)
  case subscribe(json: Bool)
  case help
  case version

  struct UsageError: Error, Hashable {
    let message: String
  }

  static let usage = """
    Usage: hitagi-cli <command> [arguments]

      <command> [arguments]        run a command, e.g. `focus left`, `workspace 2`
      dispatch <command> [args]    the same, spelled like hyprctl
      --batch '<a>; <b>'           run several commands as one batch
      query <what> [--json]        print state: \(Query.allCases.map(\.rawValue).joined(separator: ", "))
      events [--json]              stream workspace, window, mode and pause changes
      debug latency [--json]       print latency percentiles; --reset clears them afterwards
      reload                       reload the config
      config show                  print what your config changes and where each value comes from
      config defaults              print every setting with its default value
      config preset <name>         print a preset: \(Config.builtInPresets.keys.sorted().joined(separator: ", ")) or one of yours
      version                      print the protocol version

    """

  init(arguments: [String]) throws(UsageError) {
    guard let verb = arguments.first else {
      self = .help
      return
    }
    let rest = Array(arguments.dropFirst())
    switch verb {
    case "help", "--help", "-h":
      self = .help
    case "version", "--version":
      self = .version
    case "query":
      guard let what = rest.first else { throw UsageError(message: "query needs a subject") }
      guard let query = Query(rawValue: what) else {
        throw UsageError(message: "Unknown query '\(what)'")
      }
      self = .query(query, json: try Self.jsonFlag(in: rest.dropFirst()))
    case "events":
      self = .subscribe(json: try Self.jsonFlag(in: rest[...]))
    case "debug":
      guard let subject = rest.first else { throw UsageError(message: "debug needs a subject") }
      guard subject == "latency" else {
        throw UsageError(message: "Unknown debug subject '\(subject)'")
      }
      var flags = Array(rest.dropFirst())
      let resets = flags.contains("--reset")
      flags.removeAll { $0 == "--reset" }
      self = .latency(json: try Self.jsonFlag(in: flags[...]), resets: resets)
    case "config":
      switch (rest.first, rest.count) {
      case ("show"?, 1): self = .config(.show)
      case ("defaults"?, 1): self = .config(.defaults)
      case ("preset"?, 2): self = .config(.preset(rest[1]))
      default:
        throw UsageError(message: "Usage: config show | config defaults | config preset <name>")
      }
    case "reload":
      guard rest.isEmpty else { throw UsageError(message: "reload takes no arguments") }
      self = .commands([.reloadConfig])
    case "--batch":
      self = .commands(try Self.parse(script: rest.joined(separator: " ")))
    case "dispatch":
      if rest.first == "--batch" {
        self = .commands(try Self.parse(script: rest.dropFirst().joined(separator: " ")))
      } else {
        self = .commands([try Self.parse(arguments: rest)])
      }
    default:
      self = .commands([try Self.parse(arguments: arguments)])
    }
  }

  private static func jsonFlag(in arguments: ArraySlice<String>) throws(UsageError) -> Bool {
    switch Array(arguments) {
    case []: false
    case ["--json"], ["-j"]: true
    default: throw UsageError(message: "Unexpected arguments: \(arguments.joined(separator: " "))")
    }
  }

  private static func parse(script: String) throws(UsageError) -> [Command] {
    do {
      return try Command.parse(script)
    } catch {
      throw UsageError(message: error.description)
    }
  }

  private static func parse(arguments: [String]) throws(UsageError) -> Command {
    do {
      return try Command.parse(arguments: arguments)
    } catch {
      throw UsageError(message: error.description)
    }
  }
}
