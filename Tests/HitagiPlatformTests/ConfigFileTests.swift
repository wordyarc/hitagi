import Foundation
import HitagiCore
import Synchronization
import Testing

@testable import HitagiConfig
@testable import HitagiPlatform

private struct TemporaryDirectory {
  let url = FileManager.default.temporaryDirectory
    .appending(path: "hitagi-tests-\(UUID().uuidString)", directoryHint: .isDirectory)

  init() throws {
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  }

  func remove() {
    try? FileManager.default.removeItem(at: url)
  }

  func file(_ path: String) -> URL {
    url.appending(path: path, directoryHint: .notDirectory)
  }

  func realPath(_ path: String) -> String {
    let root = realpath(url.path(percentEncoded: false), nil)!
    defer { free(root) }
    return (String(cString: root) as NSString).appendingPathComponent(path)
  }
}

private func write(_ text: String, to url: URL) throws {
  try FileManager.default.createDirectory(
    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
  try Data(text.utf8).write(to: url, options: .atomic)
}

private func config(innerGap: Double) -> Config {
  var config = Config.default
  config.innerGap = innerGap
  return config
}

private func configOnOwnPreset(innerGap: Double) throws -> Config {
  var config = try Config.decode(toml: "preset = \"own\"", presets: ["own": ""]).config
  config.innerGap = innerGap
  return config
}

struct ConfigFileTests {
  @Test func missingFileLoadsDefaults() throws {
    let directory = try TemporaryDirectory()
    defer { directory.remove() }
    let file = ConfigFile(url: directory.file("hitagi.toml"))
    #expect(file.read() == ConfigFiles(contents: .missing))
    #expect(file.load(file.read()).event == .configLoaded(.default))
  }

  @Test func fileIsParsed() throws {
    let directory = try TemporaryDirectory()
    defer { directory.remove() }
    let file = ConfigFile(url: directory.file("hitagi.toml"))
    try write("gaps = { inner = 2 }\n", to: file.url)
    #expect(file.load(file.read()).event == .configLoaded(config(innerGap: 2)))
  }

  @Test func directoriesAreReportedAsUnreadable() throws {
    let directory = try TemporaryDirectory()
    defer { directory.remove() }
    let file = ConfigFile(url: directory.url)
    guard case .unreadable = file.read().contents else {
      Issue.record("A directory was read as a config file")
      return
    }
  }

  @Test func creatingWritesTheTemplateOnlyOnce() throws {
    let directory = try TemporaryDirectory()
    defer { directory.remove() }
    let file = ConfigFile(url: directory.file("nested/hitagi/hitagi.toml"))
    try file.createIfMissing()
    #expect(file.read().contents == .data(Data(Config.templateTOML.utf8)))
    #expect(file.load(file.read()).event == .configLoaded(.default))
    try write("gaps = { inner = 2 }\n", to: file.url)
    try file.createIfMissing()
    #expect(file.read().contents == .data(Data("gaps = { inner = 2 }\n".utf8)))
  }

  @Test func presetsComeFromThePresetsDirectoryBeforeTheBuiltInOnes() throws {
    let directory = try TemporaryDirectory()
    defer { directory.remove() }
    let file = ConfigFile(url: directory.file("hitagi.toml"))
    try write("gaps = { inner = 3 }\n", to: directory.file("presets/mine.toml"))
    try write("[layout]\ndefault = \"master\"\n", to: directory.file("presets/dwm.toml"))
    try write("preset = \"mine\"\n", to: file.url)
    #expect(file.load(file.read()).event == .configLoaded(try configOnOwnPreset(innerGap: 3)))
    #expect(file.preset(named: "dwm") == "[layout]\ndefault = \"master\"\n")
    #expect(file.preset(named: "aerospace") == Config.builtInPresets["aerospace"])
    #expect(file.preset(named: "missing") == nil)
  }

  @Test func symlinkedFilesAreWatchedWhereTheyLive() throws {
    let directory = try TemporaryDirectory()
    defer { directory.remove() }
    let target = directory.file("dotfiles/hitagi.toml")
    let link = directory.file("config/hitagi/hitagi.toml")
    try write("", to: target)
    try FileManager.default.createDirectory(
      at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
    #expect(
      ConfigFile(url: link).watchedDirectories
        == [
          directory.realPath("config/hitagi"), directory.realPath("config/hitagi/presets"),
          directory.realPath("dotfiles"),
        ])
  }

  @Test func missingDirectoriesAreWatchedBelowTheirResolvedParent() throws {
    let directory = try TemporaryDirectory()
    defer { directory.remove() }
    let file = ConfigFile(url: directory.file("config/hitagi/hitagi.toml"))
    #expect(
      file.watchedDirectories
        == [directory.realPath("config/hitagi"), directory.realPath("config/hitagi/presets")])
    #expect(ConfigFile.resolvingExistingPrefix(of: "/") == "/")
  }

  @Test func defaultLocationFollowsXDG() {
    #expect(
      ConfigFile.defaultURL(environment: ["XDG_CONFIG_HOME": "/tmp/xdg"]).path(
        percentEncoded: false)
        == "/tmp/xdg/hitagi/hitagi.toml")
    #expect(
      ConfigFile.defaultURL(environment: ["XDG_CONFIG_HOME": ""]).path(percentEncoded: false)
        == URL.homeDirectory.appending(path: ".config/hitagi/hitagi.toml").path(
          percentEncoded: false))
  }
}

@Suite(.timeLimit(.minutes(1)))
struct ConfigWatcherTests {
  private func watch(_ url: URL) -> (ConfigWatcher, AsyncStream<Event>.Iterator) {
    let (events, continuation) = AsyncStream.makeStream(of: Event.self)
    let watcher = ConfigWatcher(
      file: ConfigFile(url: url), queue: DispatchSerialQueue(label: "hitagi.tests.config")
    ) { continuation.yield($0) }
    watcher.start()
    return (watcher, events.makeAsyncIterator())
  }

  @Test func reloadsWhenTheContentsChange() async throws {
    let directory = try TemporaryDirectory()
    defer { directory.remove() }
    let url = directory.file("hitagi/hitagi.toml")
    var (watcher, received) = watch(url)
    defer { watcher.stop() }
    #expect(await received.next() == .configLoaded(.default))

    try write("gaps = { inner = 1 }\n", to: url)
    #expect(await received.next() == .configLoaded(config(innerGap: 1)))

    try write("gaps = \n", to: url)
    guard case .configFailed = await received.next() else {
      Issue.record("A broken file was not reported")
      return
    }

    try FileManager.default.removeItem(at: url)
    #expect(await received.next() == .configLoaded(.default))
  }

  @Test func filesThatDidNotChangeAreNotReloaded() async throws {
    let directory = try TemporaryDirectory()
    defer { directory.remove() }
    let url = directory.file("hitagi/hitagi.toml")
    try write("gaps = { inner = 1 }\n", to: url)
    let queue = DispatchSerialQueue(label: "hitagi.tests.config")
    let received = Mutex<[Event]>([])
    let watcher = ConfigWatcher(file: ConfigFile(url: url), queue: queue) { event in
      received.withLock { $0.append(event) }
    }
    defer { watcher.stop() }
    func settle() async {
      await withCheckedContinuation { done in queue.async { done.resume() } }
    }

    watcher.start()
    watcher.filesChanged()
    await settle()
    #expect(received.withLock { $0 } == [.configLoaded(config(innerGap: 1))])

    try write("gaps = { inner = 1 }\n", to: url)
    watcher.filesChanged()
    await settle()
    #expect(received.withLock { $0 } == [.configLoaded(config(innerGap: 1))])

    try write("gaps = { inner = 2 }\n", to: url)
    watcher.filesChanged()
    watcher.filesChanged()
    await settle()
    #expect(
      received.withLock { $0 } == [
        .configLoaded(config(innerGap: 1)), .configLoaded(config(innerGap: 2)),
      ])

    watcher.reload()
    await settle()
    #expect(received.withLock { $0 }.count == 3)
  }

  @Test func followsSymlinksCreatedLater() async throws {
    let directory = try TemporaryDirectory()
    defer { directory.remove() }
    let target = directory.file("dotfiles/hitagi.toml")
    let link = directory.file("config/hitagi/hitagi.toml")
    try write("gaps = { inner = 1 }\n", to: target)
    var (watcher, received) = watch(link)
    defer { watcher.stop() }
    #expect(await received.next() == .configLoaded(.default))

    try FileManager.default.createDirectory(
      at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
    #expect(await received.next() == .configLoaded(config(innerGap: 1)))

    try write("gaps = { inner = 2 }\n", to: target)
    #expect(await received.next() == .configLoaded(config(innerGap: 2)))
  }

  @Test func reloadsWhenAPresetChanges() async throws {
    let directory = try TemporaryDirectory()
    defer { directory.remove() }
    let url = directory.file("hitagi/hitagi.toml")
    try write("gaps = { inner = 1 }\n", to: directory.file("hitagi/presets/mine.toml"))
    try write("preset = \"mine\"\n", to: url)
    var (watcher, received) = watch(url)
    defer { watcher.stop() }
    #expect(await received.next() == .configLoaded(try configOnOwnPreset(innerGap: 1)))

    try write("gaps = { inner = 2 }\n", to: directory.file("hitagi/presets/mine.toml"))
    #expect(await received.next() == .configLoaded(try configOnOwnPreset(innerGap: 2)))
  }

  @Test func reloadingRereadsAnUnchangedFile() async throws {
    let directory = try TemporaryDirectory()
    defer { directory.remove() }
    let url = directory.file("hitagi.toml")
    try write("gaps = { inner = 3 }\n", to: url)
    var (watcher, received) = watch(url)
    defer { watcher.stop() }
    #expect(await received.next() == .configLoaded(config(innerGap: 3)))
    watcher.reload()
    #expect(await received.next() == .configLoaded(config(innerGap: 3)))
  }
}
