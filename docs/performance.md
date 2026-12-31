# Performance and concurrency

This document explains why Hitagi reacts quickly and how its threads work together. It is for
contributors who change `HitagiPlatform` or the hot paths of `HitagiCore`. The modules, the event
pipeline and the list of threads are described in [architecture.md](architecture.md).

## Where the time goes

A workspace switch spends almost all of its time in Accessibility (AX) calls. An AX call is a
synchronous message to another app, which answers it on its own main thread. Everything Hitagi does
by itself is much cheaper:

| Step | Typical cost |
| --- | --- |
| `reduce` for a workspace switch | 0.2–0.3 ms on an idle CPU, tens of microseconds on a busy one; with 300 windows, about 0.7 ms and 0.1 ms |
| handing a batch from the model to a worker | tens of microseconds |
| one AX write to a window | from 0.3 ms to a few milliseconds, depending on the app and the CPU state |
| activating another app | tens of milliseconds |

So the time of a switch depends on the AX calls on its critical path: how many there are and which
of them wait for each other. Hitagi makes their number independent of how many windows are open. It
works with apps in parallel, and a slow app can't hold up the others.

## What keeps a switch fast

### Nothing is asked before a command

Core knows the focused window and window frames from earlier events. The event tap sends a matched
hotkey straight to the model, which submits effects to existing workers without waiting for AppKit
or asking the active app for its focus. The Carbon fallback depends on the main thread for input.

### Only changes are written

- In Core, `PlacementLedger` records the last placement requested for each window. `reduce` sends a
  placement only for a window whose placement has changed, so windows that stay hidden produce no
  effects.
- In the worker, `FrameWrite.plan` compares the target with the frame the worker knows. A window that
  only moved gets one position write, a window that was only resized gets one size write, and a
  window that is already in its corner gets none. When a window shrinks and moves within one
  display, the worker writes the size first if only the new size fits at the destination.
- A hidden window keeps its size. If its tile hasn't changed, hiding and showing it take one position
  write each, and the app doesn't lay out its content again, which is the expensive part of a resize
  in a large app.

The AX work of a switch grows with the number of windows that change, not with the number of open
windows.

### No refresh and no echoes

- An AX notification only marks a window as changed. The worker takes all queued notifications, then
  reads only what changed; a dragged window is read at most once per 8 ms, and a title that keeps
  changing, such as a spinner in a terminal, at most once per 0.5 s.
- A switch never makes Hitagi re-read windows. All windows of an app are read only when:
  - its worker starts;
  - the app answers again after a hang;
  - the session or the Accessibility permission comes back, or Hitagi resumes after a pause;
  - the system's window list shows a window that no worker has reported, or one that left the
    screen while its app kept another on it.
- The worker posts no event for a frame it wrote itself, so a switch doesn't start a second round of
  layout. A frame read before the latest placement was applied carries an older
  [revision](architecture.md#revisions), and Core drops it.

### Apps work in parallel

Effects are grouped by app, and each app's worker applies its own effects on its own thread. A slow
app delays only its own windows. The focus request goes only to the app that gets the focus, so it
doesn't wait for other apps to move their windows.

### Focus comes last within an app

A worker applies a batch in this order:

1. windows that are shown or moved;
2. windows that are hidden;
3. focus: `AXMain` and `AXRaise` on the window, then activation of the app;
4. windows to close.

Showing before hiding keeps the screen from flashing empty. Focus is the slowest step of a switch, so
it comes after the hides. Otherwise the app's window on the old workspace would stay visible until
the app had handled the focus change.

### Bursts collapse

A worker's inbox keeps one pending placement per window and one focus request, and a newer one
replaces the older. If keys are pressed faster than a worker applies its batches, it skips the states
in between: after the batch in progress, it applies only the newest one. A newer focus request
cancels the remaining steps of the old one, including the `AXFrontmost` fallback if activation
fails. See [What a worker does](architecture.md#what-a-worker-does) and
[Revisions](architecture.md#revisions).

### A hung app costs one timeout

AX calls time out after `AX.messagingTimeout`, 0.5 s, which is shorter than the system default. After
a timeout, the worker skips the rest of the batch's placements and the remaining reads, and makes no
calls to the app in later batches until a probe gets an answer. Later switches don't wait for the hung
app again, and other apps and the main thread are never affected.

Most hangs end soon after the timeout. So for about 2 s the worker keeps probing the app, with 20 ms
between probes and the shorter `AX.probeTimeout`, 0.1 s, and places the app's windows as soon as it
answers. The short timeout lets the worker drop focus requests between probes. Later probes are 0.5 s
apart and use `AX.messagingTimeout`. See [Failures](architecture.md#failures).

### Smaller things

- A new window is read with one `AXUIElementCopyMultipleAttributeValues` call, and the levels of all
  windows created together come from one window server call. It needs one AX subscription of its own;
  the others are registered once for the app.
- A window created while the mouse button is held, for example by dragging a tab out of a window, is
  read after the drag ends, so it is placed once.
- The worker caches `AXEnhancedUserInterface` when it's off or unsupported. During rapid moves or
  resizes, it schedules restoration after 150 ms of inactivity or 500 ms total, whichever comes first.
- Covers over the parked `scroll` columns make macOS report them as occluded, so their apps can stop
  drawing them.

## Threads

The threads and what runs on each are listed in [architecture.md](architecture.md#threads).

### Why each app has its own thread

An AX call blocks its thread until the app answers or the timeout passes. Which thread makes the call
decides who waits:

- **The main thread:** a hung app would freeze the menu bar, overlays and Carbon fallback.
- **Input or model:** one AX call could delay typing or every command.
- **Swift's cooperative pool** (`Task`, `async let`, task groups): the call would hold one of the
  pool's few threads, about one per CPU core. A few hung apps would stall every task in the process.
- **One queue shared by all apps:** one hung app would delay all the others.

A separate thread for each app keeps the wait inside that app. The thread runs a `CFRunLoop`, because
`AXObserver` delivers notifications through a run loop source. `RunLoopExecutor`, the actor's
executor, runs the actor's jobs on the same run loop. So the notification callback is already on the
actor's thread, enters the actor with `assumeIsolated` and doesn't need to switch threads.

The run loop delivers one notification per pass. To handle a burst with one read, the worker takes the
queued notifications in a separate run loop mode, where no jobs or timers run. That pass can consume
the wake-up of a job queued meanwhile, so `RunLoopExecutor` wakes the run loop again afterwards. A
pending wake-up can also end a pass before it reaches the notifications, so the executor stops only
after two passes in a row find nothing.

Worker threads run at the user-interactive quality of service, like the main thread, so background
work doesn't delay a switch. Every regular app has a worker, and a worker that has nothing to do uses
no CPU.

### How work crosses threads

```mermaid
flowchart LR
  input["hitagi.input"] -->|hotkey| loop
  subgraph model["hitagi.model"]
    loop["EventLoop<br/>reduce"]
  end
  subgraph workers["one thread per app"]
    worker[AppWorker]
  end
  worker -->|"Event<br/>EventInbox"| loop
  loop -->|"AppEffect<br/>WorkerInbox"| worker
  loop -->|"latest Presentation"| main["AppKit<br/>main thread"]
  loop -->|publish| snapshot[("StateSnapshot")]
  snapshot --> ipc["hitagi.ipc<br/>queries"]
  loop <-.->|FocusRevisions| worker
```

- **`EventInbox`, from input, observers, IPC and workers to the model.**
  - A `Mutex` orders binding transitions and messages. The first message schedules a drain on
    `hitagi.model`. Each hotkey ends a batch, even if several arrived before the drain.
  - From `reduce` through publishing the snapshot and submitting effects, the model never suspends.
  - Workers attach before reporting observations. The model checks the worker instance as well as
    the PID, so late events from a replaced worker are ignored.
- **`WorkerInbox`, from the model to a worker.**
  - `AppWorker.submit` is `nonisolated`. It merges the effects into the inbox under a `Mutex`.
  - If no drain is pending, it schedules one with `CFRunLoopPerformBlock` and wakes the run loop.
    Effects submitted before the drain runs join the same batch.
- **`FocusRevisions`, a focus counter shared by all apps.**
  - It holds two atomics: the revision of the newest focus request and the revision of the newest
    request that was applied or dropped.
  - The model raises the first, and workers read it to skip superseded requests.
  - Whoever applies or drops a request raises the second: a worker, the model, or the main thread
    when it takes the focus for Hitagi itself.
- **`StateSnapshot`, for IPC and the menu.**
  - It is a `Mutex` around a copy of `CoreState`.
  - The state is a value type, so publishing it after each batch is cheap. The IPC queue answers
    queries from it, so scripts and status bars that poll Hitagi neither use the main thread nor
    trigger a layout.

Workers never read Core's state, and Core never sees an `AXUIElement`. No lock spans an AX call.

Other slow work also stays off the main thread. The `hitagi.utility` queue reads and parses the
config, reads the window list, saves the session and polls the Accessibility permission. Despite its
name, it runs at the user-initiated quality of service: at the utility one, a busy CPU delays a config
reload from 3 ms to about 80 ms and a window list read from 8 ms to hundreds. `exec` commands start from their own queue, `hitagi.shell`,
so they don't wait for a window list read. A `hitagi-cli events` subscriber that falls behind is
disconnected rather than waited for.

### Ordering

- Within one app, batches are applied one after another, each in the order described in
  [Focus comes last within an app](#focus-comes-last-within-an-app).
- Between apps there is no order: focus can reach one app before another app has hidden its windows.
  Core doesn't depend on this order, because every effect is absolute and every observation carries a
  revision.
- Events from one worker reach Core in the order in which the worker posted them.

### Worker lifecycle

- A worker starts for every regular app when Hitagi launches and whenever such an app starts. An
  accessory app gets a worker when it activates or when the window list shows one of its windows.
- Subscribing to AX notifications fails while an app is still starting: until the app serves AX, every
  request is refused at once. The worker reads nothing from the app until the subscription succeeds, so
  a starting app doesn't count as one that hangs. It retries after 20 ms, then after a tenth of the time
  it has already waited, so a new window is found soon after the app is ready. After a minute it gives
  up. An app that refuses AX notifications is logged and left without them. If an app hangs while the
  worker subscribes to one of its windows, the worker subscribes again when the app answers.
- A worker stops when its app quits or when the Accessibility permission is revoked. Each worker comes
  with a kernel process source that reports the exit, because macOS posts no termination notification
  for accessory apps. When Hitagi quits, it waits up to 1 s for the workers to finish their batches.

## Rules for Accessibility code

These rules keep a hung app from hanging Hitagi. A change that breaks one of them is a bug even if
every test passes.

1. **No AX calls outside the AX threads.**
   - Never make an AX call on the main thread, on `@MainActor` or in Swift's cooperative pool.
   - Calls about one app run on that app's worker.
   - Calls that aren't about one app run on the `hitagi.utility` queue: setting the system-wide timeout
     and checking the permission.
   - Hitagi activates itself with `setAccessibilityFrontmost` on the main thread. An AX call to its own
     process isn't a message: AppKit would run it on the calling thread.
2. **One `AppWorker` per app.** Each worker has its own thread and run loop. The app's `AXObserver`
   source is added to that run loop, not to the main one.
3. **An `AXUIElement` never leaves its worker.**
   - It isn't part of `Event`, `Effect`, Core's state or anything a worker returns. Outside the
     worker, a window is a `WindowID`.
   - Don't wrap an element in `@unchecked Sendable` to move it out.
4. **Every app element gets a timeout** right after it is created: `AX.messagingTimeout`, or
   `AX.probeTimeout` for the element that only probes a hung app. The values are kept only in these
   constants.
5. **`EventLoop` owns Core's state on `hitagi.model`.** Workers send events and receive effects. They never read
   or change the state directly.
6. **Unsafe constructs need a reason.** Explain each `@preconcurrency`, `nonisolated(unsafe)` and
   `@unchecked Sendable` in the pull request that adds it: where it is and why it is safe. There are
   two today:
   - `RunLoopExecutor` is `@unchecked Sendable`. Its only stored property is an immutable
     `CFRunLoop`. Other threads only schedule blocks on it and wake it, and Core Foundation allows that
     from any thread.
   - The AX observer callback marks the element `nonisolated(unsafe)`. The observer's source is on
     the worker's run loop, so the callback runs on the worker's thread. It passes the element to the
     actor synchronously with `assumeIsolated`, which checks that it is on that thread.

## Measuring

### Tools

- **`hitagi-cli debug latency`** prints percentiles for each stage of a hotkey:
  - `hotkey`: from the key event to its handler;
  - `tap` and `carbon`: the same delivery times split by input source;
  - `recover`: from detecting a tap failure until the tap is enabled again, including retries.
    This excludes the time before detection and periods when the tap is deliberately off;
  - `model`: from the handler until the model starts the hotkey batch;
  - `reduce` and `route`: computing and dispatching effects per batch;
  - `submit`: from the key event through submission to workers;
  - `present`: time spent updating the menu and overlays on the main thread;
  - `queue`: the wait in a worker's inbox;
  - `apply`: applying the batch;
  - `total`: from the key event until the last worker finishes, for hotkeys with worker batches;
  - `expired` and `dropped`: counts of unfinished totals that reached 10 s or were cancelled
    earlier. The log and each worker keep at most 4096 traces. Eviction counts once per hotkey.
  These measurements overlap and have different sample counts. Compare percentiles per stage.
- **Instruments:**
  - Points of Interest shows `hotkey` events and `reduce` intervals.
  - The `ax` category has an `apply` interval for each worker batch, with the app's process ID and the
    number of shown and hidden windows. Inside it are the steps: `place` for each window, `main`,
    `raise`, `activate` and `frontmost` for the focus, and `read enhanced UI` and `set enhanced UI`.
    `flush` covers the reads after AX notifications, and `snapshot` a re-read of all windows of the app;
    both show what a batch waited for.
  - `log show --last 10m --signpost --predicate 'subsystem == "ashen.hitagi" AND category == "ax"'`
    prints the recent intervals without Instruments.
- **`--record <file>`** writes the events and their batches, to show what macOS reported and in what
  order.

### What distorts the numbers

- **CPU state.**
  - On an idle Mac, an AX round trip can be up to ten times slower than when the CPU is busy, because
    of power and frequency states.
  - Most real hotkey presses happen on an idle CPU.
  - The state changes by itself between runs, so compare variants in one session, alternating them,
    and note which state each number comes from.
  - A busy loop in the background makes every number look better than what users get.
- **Test windows are light.** A test window moves and resizes cheaply, while a browser or a large
  editor may take much longer to handle the same write. Check a change with real apps through
  `debug latency`.
- **Debug builds.** Measure Core in a release build; a debug build is many times slower.

### Changing a hot path

The hot paths are `AppWorker.apply`, `FrameWrite`, discovery in `AppWorker`, and `reduce` with the
layout and diff that follow it.

- Say what the change adds to a workspace switch or to each event: AX calls, window server calls, work
  in `reduce`.
- Keep extra AX calls off the path of a switch. Run a check that matters only in a rare case only in
  that case.
- Measure before and after the change with the same method, alternating the two versions.

## Idle

When nothing happens, Hitagi rarely wakes up. Three timers run, all with a 250 ms leeway so that
macOS can merge their wakeups:

- **Input, every 2 s.** One timer checks both taps on `hitagi.input` and schedules a Secure Input check
  on the main thread independently. macOS sends no notification when Secure Event Input
  turns on, and Option hotkeys don't arrive while it is on. Polling is the only way to show this state
  in the menu bar and to register the `ctrl` copies of hotkeys.
- **The Accessibility permission, every 2 s, on `hitagi.utility`.**
- **The window list, every 5 s, on `hitagi.utility`.** The model requests a read only when it is due:
  every 5 s while events keep arriving and every 30 s when nothing happens or only titles change. It is
  also read 0.25 s after a window opens or closes.
