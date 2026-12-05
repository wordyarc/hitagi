import Foundation
import HitagiCore
import Testing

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

struct ConfigFileTests {
  @Test func missingFileLoadsDefaults() throws {
    let directory = try TemporaryDirectory()
    defer { directory.remove() }
    let file = ConfigFile(url: directory.file("hitagi.toml"))
    #expect(file.read() == .missing)
    #expect(file.decode(.missing) == .configLoaded(.default))
  }

  @Test func fileIsParsed() throws {
    let directory = try TemporaryDirectory()
    defer { directory.remove() }
    let file = ConfigFile(url: directory.file("hitagi.toml"))
    try write("inner-gap = 2\n", to: file.url)
    #expect(file.decode(file.read()) == .configLoaded(config(innerGap: 2)))
  }

  @Test func errorsNameTheFileAndThePosition() {
    let file = ConfigFile(url: URL(filePath: "/tmp/hitagi.toml"))
    #expect(
      file.decode(.data(Data("inner-gap = true\n".utf8)))
        == .configFailed("/tmp/hitagi.toml:1:13: 'inner-gap' must be a number"))
  }

  @Test func invalidUTF8IsReported() {
    let file = ConfigFile(url: URL(filePath: "/tmp/hitagi.toml"))
    #expect(
      file.decode(.data(Data([0x61, 0xFF, 0xFE])))
        == .configFailed("/tmp/hitagi.toml: The file is not valid UTF-8"))
  }

  @Test func directoriesAreReportedAsUnreadable() throws {
    let directory = try TemporaryDirectory()
    defer { directory.remove() }
    let file = ConfigFile(url: directory.url)
    guard case .unreadable = file.read() else {
      Issue.record("A directory was read as a config file")
      return
    }
  }

  @Test func creatingWritesTheDefaultsOnlyOnce() throws {
    let directory = try TemporaryDirectory()
    defer { directory.remove() }
    let file = ConfigFile(url: directory.file("nested/hitagi/hitagi.toml"))
    try file.createIfMissing()
    #expect(file.read() == .data(Data(Config.defaultTOML.utf8)))
    try write("inner-gap = 2\n", to: file.url)
    try file.createIfMissing()
    #expect(file.read() == .data(Data("inner-gap = 2\n".utf8)))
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
        == [directory.realPath("config/hitagi"), directory.realPath("dotfiles")])
  }

  @Test func missingDirectoriesAreWatchedBelowTheirResolvedParent() throws {
    let directory = try TemporaryDirectory()
    defer { directory.remove() }
    let file = ConfigFile(url: directory.file("config/hitagi/hitagi.toml"))
    #expect(file.watchedDirectories == [directory.realPath("config/hitagi")])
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

    try write("inner-gap = 1\n", to: url)
    #expect(await received.next() == .configLoaded(config(innerGap: 1)))

    try write("inner-gap = 1\n", to: url)
    try await Task.sleep(for: .milliseconds(600))
    try write("inner-gap = true\n", to: url)
    guard case .configFailed = await received.next() else {
      Issue.record("A broken file was not reported")
      return
    }

    try FileManager.default.removeItem(at: url)
    #expect(await received.next() == .configLoaded(.default))
  }

  @Test func followsSymlinksCreatedLater() async throws {
    let directory = try TemporaryDirectory()
    defer { directory.remove() }
    let target = directory.file("dotfiles/hitagi.toml")
    let link = directory.file("config/hitagi/hitagi.toml")
    try write("inner-gap = 1\n", to: target)
    var (watcher, received) = watch(link)
    defer { watcher.stop() }
    #expect(await received.next() == .configLoaded(.default))

    try FileManager.default.createDirectory(
      at: link.deletingLastPathComponent(), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
    #expect(await received.next() == .configLoaded(config(innerGap: 1)))

    try write("inner-gap = 2\n", to: target)
    #expect(await received.next() == .configLoaded(config(innerGap: 2)))
  }

  @Test func reloadingRereadsAnUnchangedFile() async throws {
    let directory = try TemporaryDirectory()
    defer { directory.remove() }
    let url = directory.file("hitagi.toml")
    try write("inner-gap = 3\n", to: url)
    var (watcher, received) = watch(url)
    defer { watcher.stop() }
    #expect(await received.next() == .configLoaded(config(innerGap: 3)))
    watcher.reload()
    #expect(await received.next() == .configLoaded(config(innerGap: 3)))
  }
}
