import ApplicationServices
import HitagiCore
import Synchronization

final class AccessibilityWatcher: Sendable {
  private let mailbox: MainMailbox
  private let lastValue = Mutex<Bool?>(nil)

  init(mailbox: MainMailbox) {
    self.mailbox = mailbox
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
      mailbox.post(.accessibilityChanged(isGranted: isGranted))
    }
  }
}
