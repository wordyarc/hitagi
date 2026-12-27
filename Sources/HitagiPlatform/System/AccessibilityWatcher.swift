import ApplicationServices
import Synchronization

final class AccessibilityWatcher: Sendable {
  private let onChange: @MainActor @Sendable (Bool) -> Void
  private let lastValue = Mutex<Bool?>(nil)

  init(onChange: @escaping @MainActor @Sendable (Bool) -> Void) {
    self.onChange = onChange
  }

  func check(prompting: Bool = false) {
    let isGranted =
      prompting
      ? AXIsProcessTrustedWithOptions([AX.trustedCheckPromptOption: true] as CFDictionary)
      : AXIsProcessTrusted()
    let changed = lastValue.withLock { lastValue in
      defer { lastValue = isGranted }
      return lastValue != isGranted
    }
    if changed {
      DispatchQueue.main.async { [onChange] in onChange(isGranted) }
    }
  }
}
