import CoreServices
import Foundation
import HitagiConfig
import HitagiCore

actor ConfigWatcher {
  private static let latency: CFTimeInterval = 0.2

  nonisolated let file: ConfigFile
  private nonisolated let queue: DispatchSerialQueue
  private let deliver: @Sendable (Event) -> Void
  private var stream: FSEventStreamRef?
  private var directories: [String] = []
  private var sources: ConfigSources?

  nonisolated var unownedExecutor: UnownedSerialExecutor {
    queue.asUnownedSerialExecutor()
  }

  init(file: ConfigFile, queue: DispatchSerialQueue, deliver: @escaping @Sendable (Event) -> Void) {
    self.file = file
    self.queue = queue
    self.deliver = deliver
  }

  nonisolated func start() {
    queue.async { [self] in
      assumeIsolated {
        $0.watch()
        $0.refresh(force: true)
      }
    }
  }

  nonisolated func reload() {
    queue.async { [self] in assumeIsolated { $0.refresh(force: true) } }
  }

  nonisolated func stop() {
    queue.async { [self] in assumeIsolated { $0.unwatch() } }
  }

  private nonisolated func filesChanged() {
    queue.async { [self] in assumeIsolated { $0.refresh(force: false) } }
  }

  private func refresh(force: Bool) {
    guard force || stream != nil else { return }
    if stream != nil, file.watchedDirectories != directories {
      watch()
    }
    let sources = file.read()
    guard force || sources != self.sources else { return }
    self.sources = sources
    deliver(event(for: sources))
  }

  private func event(for sources: ConfigSources) -> Event {
    let load = file.load(sources)
    switch load {
    case .missing:
      Diagnostics.config.notice(
        "No config at \(self.file.displayPath, privacy: .public), using defaults")
    case .failed(let error):
      Diagnostics.config.error("\(error.description, privacy: .public)")
    case .decoded(_, let errors):
      for error in errors {
        Diagnostics.config.error("\(error.description, privacy: .public)")
      }
      Diagnostics.config.notice("Loaded \(self.file.displayPath, privacy: .public)")
    }
    return load.event
  }

  private func watch() {
    unwatch()
    directories = file.watchedDirectories
    var context = FSEventStreamContext(
      version: 0,
      info: Unmanaged.passUnretained(self).toOpaque(),
      retain: { info in
        guard let info else { return nil }
        _ = Unmanaged<ConfigWatcher>.fromOpaque(info).retain()
        return info
      },
      release: { info in
        guard let info else { return }
        Unmanaged<ConfigWatcher>.fromOpaque(info).release()
      },
      copyDescription: nil
    )
    guard
      let stream = FSEventStreamCreate(
        kCFAllocatorDefault,
        { _, info, _, _, _, _ in
          guard let info else { return }
          Unmanaged<ConfigWatcher>.fromOpaque(info).takeUnretainedValue().filesChanged()
        },
        &context,
        directories as CFArray,
        FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
        Self.latency,
        FSEventStreamCreateFlags(kFSEventStreamCreateFlagWatchRoot)
      )
    else {
      Diagnostics.config.error("Cannot watch \(self.file.displayPath, privacy: .public)")
      return
    }
    FSEventStreamSetDispatchQueue(stream, queue)
    guard FSEventStreamStart(stream) else {
      Diagnostics.config.error("Cannot watch \(self.file.displayPath, privacy: .public)")
      FSEventStreamInvalidate(stream)
      FSEventStreamRelease(stream)
      return
    }
    self.stream = stream
    Diagnostics.config.debug(
      "Watching \(self.directories.joined(separator: ", "), privacy: .public)")
  }

  private func unwatch() {
    guard let stream else { return }
    FSEventStreamStop(stream)
    FSEventStreamInvalidate(stream)
    FSEventStreamRelease(stream)
    self.stream = nil
  }
}

extension ConfigLoad {
  var event: Event {
    switch self {
    case .missing: .configLoaded(.default)
    case .failed(let error): .configFailed(error)
    case .decoded(let decoded, let errors): .configLoaded(decoded.config, errors: errors)
    }
  }
}
