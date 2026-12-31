# Architecture

This document explains how Hitagi is built and why. It is for contributors and for anyone who writes
presets or scripts against `hitagi-cli`. Settings and commands are described in
[configuration.md](configuration.md). Why Hitagi is fast, how its threads hand work to each other and
the rules for Accessibility code are in [performance.md](performance.md). Core and Platform below mean
the `HitagiCore` and `HitagiPlatform` modules.

## Overview

Hitagi is a tiling window manager that works with System Integrity Protection enabled. It moves and
focuses windows through the Accessibility (AX) API. The only private function it calls is
`_AXUIElementGetWindow`, which gives the window number of an AX element. macOS Spaces are not used:
a workspace that isn't on screen is emulated by moving its windows to a corner of their monitor.

Three ideas shape the design:

- **An AX call is a synchronous request to another app and can block for seconds.** Hitagi never makes
  one on the main thread. Each app gets its own thread, and every call has a timeout, so an app that hangs
  delays only its own windows.
- **The model is a pure function.** All window manager logic is one function, `reduce`, that takes
  events and returns effects. It reads no clock and does no I/O, so it is deterministic and is tested
  without a display.
- **Only changes reach the apps.** Core sends a placement only when it differs from the last one it
  requested. A worker keeps the newest placement per window and skips writes that match the window's
  frame.

## Modules

```mermaid
flowchart LR
  App["HitagiApp<br/>binary hitagi"] --> Platform[HitagiPlatform]
  App --> Config[HitagiConfig]
  App --> Core[HitagiCore]
  Platform --> Config
  Platform --> Core
  Platform --> IPC[HitagiIPC]
  Config --> Core
  CLI["HitagiCLI<br/>binary hitagi-cli"] --> IPC
  CLI -. Unix socket .-> Platform
```

Arrows point to dependencies; the dashed line is the socket at run time.

| Module | Contents | Boundary |
| --- | --- | --- |
| `HitagiCore` | layouts, workspaces, monitors, commands and their parser, the config model, `reduce`, `Presentation` | imports only Foundation; has its own geometry types instead of `CGRect`; no threads, clocks or randomness |
| `HitagiConfig` | the TOML parser, layers and presets, the built-in defaults and presets, `config show` | imports only Foundation and `HitagiCore`; gets file contents as bytes and never touches the disk |
| `HitagiPlatform` | AX workers, macOS observers, hotkeys, the window list, overlays, the IPC server | turns macOS notifications into events and effects into AX calls; the only module that converts between CoreGraphics and Core geometry |
| `HitagiIPC` | socket path, request and response types, framing | imports only Foundation; shared by the server and the CLI |
| `HitagiApp` | the menu bar app | connects the modules; contains no layout logic |
| `HitagiCLI` | `hitagi-cli` | sends its arguments to the running app and prints the answer; runs no commands itself |

## Data flow

```mermaid
flowchart LR
  macOS["macOS<br/>AX notifications, NSWorkspace,<br/>displays, hotkeys"] --> Platform
  CLI[hitagi-cli] --> Platform
  Platform -->|Event| Core["reduce<br/>hitagi.model"]
  Core -->|Effect, Presentation| Platform
  Platform -->|AX calls| Apps["Apps' windows"]
  Platform --> UI["menu bar, overlays,<br/>events stream"]
```

1. Workers, hotkeys, macOS observers, IPC and the window list post to `EventInbox`. The first
   message wakes `EventLoop` on `hitagi.model`. It processes pending `EventLoop.Message` values
   in order. Each accepted hotkey ends a batch.
2. `reduce(&state, events)` applies the batch to `CoreState` and returns `Effect`s. Layout and
   diffing run at the end of the batch, and also before a frame, focus or mouse event if earlier
   events changed something. `coalesce` keeps only the last focus request, config reload and reload
   report, and one re-read of windows per app.
3. `EventLoop` publishes a snapshot for queries. `WorkerRouter` sends each app its effects on
   the same model thread. `AppWorker.submit` stores them and returns. Each worker applies its
   batch on its own thread and reports observations back to the model.
4. `EventLoop` sends changes to IPC subscribers and submits the latest `Presentation` to AppKit.

Switching from workspace 1 (Mail, Safari window A) to workspace 2 (Safari window B):

```mermaid
sequenceDiagram
  participant H as InputMonitor (hitagi.input)
  participant R as EventLoop (hitagi.model)
  participant S as AppWorker (Safari)
  participant M as AppWorker (Mail)
  H-)R: hotkeyPressed(alt-2)
  R->>R: lay out workspace 2, diff, coalesce
  R-)S: show B, hide A, focus B
  R-)M: hide the Mail window
  par Safari's thread
    S->>S: AX: show B, hide A, then focus B
  and Mail's thread
    M->>M: AX: hide the Mail window
  end
  S--)R: observed focus (next batch)
```

Within one app, new windows are shown before old ones are hidden, so the screen doesn't flash empty.
Focus comes last: it is the slowest step, and the hidden windows would otherwise wait for the app to
handle it. Apps work in parallel, so a slow app doesn't delay the others. The frames a worker wrote
don't come back as events; only a change made by the app or the user does.

### Events and effects

`Event`s describe what happened in macOS or came from the user: changes to apps, windows, focus and
monitors, hotkeys, commands, a new config.

`Effect`s describe what to do, never how to get there: place, hide, focus or close a window, re-read an
app's windows, run a shell command, answer a request. Every effect is absolute ("put the window
here", not "move it by 10"), so effects can be merged and dropped safely.

`Presentation` contains the menu bar status, focused window, tab bars, selection outline and covers
over parked `scroll` columns. `EventLoop` compares consecutive batches for `hitagi-cli events`.
`Presenter` keeps only the latest pending update and compares it with the last one AppKit displayed.

### Hotkeys

`InputMonitor` runs an active session event tap on its own run loop. It passes unbound keys through
and consumes a matched press, its repeats and its release. Only matched hotkeys enter the inbox.
The model prepares a lookup table for each mode and pause state. Accepting a press advances the
table immediately, so a second key can use the new mode while the model handles the first.

External changes to bindings temporarily suspend matching until the model installs the updated
table. During Secure Input or when the tap is unavailable, Carbon handles hotkeys on the main
thread. The inbox accepts one source at a time. `--observe-only` starts neither source.

`InputMonitor` checks the tap on a disable notification and every two seconds. It tries to enable
the port, then replaces it if necessary. If creation fails, Carbon stays active until a retry
succeeds. Events from before recovery or at least 0.5 s old pass through without running a command.

### Mouse

A separate listen-only tap on `hitagi.input` observes left button presses and releases, including
in `--observe-only`. Dragging uses the coordinates from each event. If the tap fails, a global
`NSEvent` monitor takes over until the tap recovers.

### Revisions

Core numbers every event it handles with a revision. Every placement and focus request carries the
revision it was made at, and every observation carries the last revision its worker had applied. An
observation older than the latest request for that window is stale and is ignored. This is how Hitagi
tells a frame the user dragged from a late echo of its own write, without timers.

Workers share focus revisions. Before each step of a focus request, a worker checks for a newer
request, even in another app. An AX call already in progress can still finish.

### What a worker does

- **Observing.** Most AX notifications are registered once on the app element, which also delivers
  them for windows opened later. Only `AXUIElementDestroyed` is registered on each window: on the app
  it would also report every other element an AX client has read. Moves, resizes and title changes of
  anything but a known window are ignored. A notification only marks a window as changed. The run loop
  delivers notifications one at a time, so the worker first takes all that are already queued, then
  reads what changed and posts the events. Queued moves and resizes of one window turn into one frame
  read, and [frequent changes are read less often](performance.md#no-refresh-and-no-echoes). A frame
  that matches what the worker itself wrote isn't reported. When focus leaves a window, the worker
  checks that the window still exists. It looks for a queued `AXUIElementDestroyed` first and asks the
  app only if there is none, because an app that is busy after closing a window answers late.
- **Watching placements.** When a window leaves its place and then keeps still for 0.5 s with the mouse
  button up, the worker reads its frame again and posts `windowStrayed`. See [Failures](#failures).
- **Applying.** The worker's inbox keeps one pending placement per window, and a newer one replaces
  it, so a worker that was stuck in a slow call applies only the latest placements. A placement doesn't
  wait until the worker has re-read every window of the app: it is applied after the current one.
  Writes are planned from the known frame: a window that only moved or was only resized gets one
  write, and a window that moves to another monitor is resized before and after the move, so macOS
  doesn't clamp its size to the old display. To avoid animations, the worker temporarily turns off
  `AXEnhancedUserInterface` unless VoiceOver or Switch Control is active. If the app stops responding,
  the worker retries restoration when the app responds again.
- **Discovering.** A new window is read with one multi-attribute AX call, plus its level from the
  window list. Core then classifies it. Some apps announce a window before it has an ID; the worker
  asks for the ID up to five more times over about 1.5 s. A standard, non-modal window with an enabled
  full screen button is tiled. Other standard windows, dialogs and floating panels float. Anything
  else is ignored, including windows above the normal level and dialogs and panels that aren't modal
  and have no title bar, default or cancel button, such as completion popups. `[[rule]]`s can change
  the result.
- **Native tabs.** Each tab is a separate window, and an app lists only the selected one. Hitagi
  treats a tab group as one window with the number of the selected tab: when the selection changes,
  the worker reports `windowReplaced`, and the new tab takes the old one's place. If a placement moved
  only the old tab, because the app was busy opening the new one, the worker recognizes the new tab by
  the frame the old one had before, and Core places it again. Merging windows into tabs sends no
  notification; the window list check finds it (see [Failures](#failures)).

## Threads

| Thread | QoS | Runs | Never |
| --- | --- | --- | --- |
| main | user-interactive | menu bar, overlays, `NSWorkspace`, displays, worker lifecycle, Secure Input checks, Carbon fallback, activating Hitagi itself when no window should have focus | AX calls, waiting for a worker |
| `hitagi.input` | user-interactive | hotkey matching, left mouse button events, tap recovery | AX calls, AppKit, waiting for the model |
| `hitagi.model` | user-interactive | `EventLoop`, `CoreState`, `reduce`, snapshots and effect routing | AX calls, AppKit, waiting for a worker |
| one per app (`AppWorker`) | user-interactive | every AX call and AX notification of that app, on its own `CFRunLoop` | reading or changing Core's state |
| `hitagi.ipc` | user-initiated | the socket; queries answered from the published snapshot | AX calls, changing state |
| `hitagi.overlays` | user-initiated | reading which windows are on screen, so an overlay appears only once a window it belongs to is shown; repeated for up to a second, because macOS reports a new or unhidden window before showing it | AX calls |
| `hitagi.shell` | user-initiated | starting `exec` commands | AX calls |
| `hitagi.utility` | user-initiated | reading and parsing the config, reading the window list, saving the session, setting the global AX timeout, polling the Accessibility permission | AX calls to apps |
| `hitagi.recorder` | utility | writing events to the file given with `--record`; exists only with that flag | AX calls |

`AppWorker` is an actor whose executor runs jobs on the worker's thread through its run loop, so the
AX notification callbacks and the actor share one thread. An AX element never leaves its worker:
everywhere else, a window is a `WindowID`. Why the threads are split this way and how work crosses
between them is explained in [performance.md](performance.md#threads); the rules for AX code are in
[Rules for Accessibility code](performance.md#rules-for-accessibility-code).

## Workspaces, hiding and monitors

Each monitor shows one workspace. Windows of every other workspace are hidden: each keeps its size and
is moved so its top-left corner is in the bottom-right corner of its monitor. When that would reach
into another monitor, its top-right corner goes to the bottom-left corner instead. If other monitors
take both corners, the window hides in a free corner of one of them.

```
┌─────────────── monitor ────────────────┐
│                                        │
│           visible workspace            │
│                                        │
│                                       ┌┼──────────────┐
└───────────────────────────────────────┼┘              │
                                        │ hidden window │
                                        └───────────────┘
```

macOS doesn't let a window leave the screen entirely, so a sliver stays visible. Showing the workspace
again is one position write per window, and re-laying out hidden workspaces costs nothing, because
their placements don't change.

In the `scroll` layout, columns outside the view are parked at the side of the monitor with 1 pt on
screen. Opaque cover windows sit over these slivers, so macOS reports the parked windows as occluded and
their apps can stop drawing them.

Platform builds monitors from `NSScreen` and identifies each one by its display UUID. Display changes
take several steps, so Platform waits for 0.3 s without changes, but no longer than 1 s, before it
reports the new set of monitors. Until then, and right after the session resumes, Core doesn't trust
the monitors it knows: `monitorsChanging` makes it hold placements and overlays. Commands still change
the state and move the focus, and `monitorsChanged` places every window once. The workspaces of a
disconnected monitor move to the main monitor and return when it is reconnected.

`NSScreen` uses Cocoa coordinates, with the origin at the bottom left. Core uses AX coordinates, with
the origin at the top left of the main display. Only Platform converts between them.

## Focus

The focus can also be in places the layout doesn't know about:

- **Popups.** Hitagi doesn't manage menus and other popups, but they can take the focus. When one
  closes, macOS may focus a window on a hidden workspace. If that is the window the popup took the focus
  from, Core stays on the current workspace; otherwise it switches to the window's workspace.
- **Sheets.** AX reports a focused sheet as a separate window. The worker reports the window it belongs
  to instead.
- **Outside the layout.** After a click on the desktop or on an unmanaged panel, Core leaves the focus
  there. The next `focus`, `focus-monitor` or `workspace` command takes it back, even if it leads to the
  current window or workspace.

A focus request can reach a slow app after the user has already clicked elsewhere. While a request is
unanswered, a click on another window of the layout replaces it, so the old request is cancelled like
any other superseded one. If windows overlap at that point, Core can't tell which one was clicked and
leaves the request alone.

## Layouts

Each workspace has its own `WorkspaceLayout`. This enum stores the state of one `LayoutEngine`.
`LayoutKind` names the engine in commands and configuration. Every engine is a value type, so copying
the state is cheap and two states can be compared in tests.

- `tree` stores containers with weighted children and supports tabs and stacks.
- `dwindle` and `bsp` use binary trees of weighted tiles. `dwindle` splits along the longer side
  of the target tile. `bsp` starts along the monitor's longer side and switches axes at each
  visible split on the path from the root to the tile. Inserting a window preserves the orientations
  and weights of existing splits.
- `master-stack` stores its tiles and the changes made by commands, and builds a two-area tree from them
  each time it is asked.
- `scroll` stores columns with their widths and the position of the view.

Workspaces, floating windows, full screen, hiding and rules are handled outside the engines, in
`CoreState`.

## Configuration

### Layers

A config is built in three layers. Each is applied over the result of the one before, entry by entry.

```mermaid
flowchart BT
  defaults["<b>1. Built-in defaults</b><br/>hitagi.default.toml<br/>every setting, no bindings"]
  preset["<b>2. Preset</b><br/>chosen in your file (hitagi by default)<br/>gaps, layout, all bindings"]
  file["<b>3. Your file</b><br/>~/.config/hitagi/hitagi.toml<br/>only what you change"]
  runtime["Commands on one workspace<br/>layout, master size, count, position<br/>until the config changes them"]
  defaults -->|overridden by| preset -->|overridden by| file -.->|overridden by| runtime
  style runtime stroke-dasharray: 5 5
```

- **Built-in defaults** (`Sources/HitagiConfig/hitagi.default.toml`) set every key, and a test checks
  that none is left to `Config.blank`, Core's empty base. They are neutral: each layout behaves as in
  the window manager it comes from, with no gaps. Hitagi's own taste lives in the `hitagi` preset, so
  it doesn't leak into the other presets.
- **A preset** is a config file without `preset`. It sets the layout and gaps of its window manager and
  all bindings. A built-in preset must set `gaps` and `layout.default` itself
  and must not repeat a layout setting with its default value; tests check both.
- **Your file** holds only differences. `hitagi-cli config show` prints just what it changes on top of
  its preset: the decoder records where each value came from.
- **Commands** such as `layout` and `master-size` change a setting on one workspace only. The change
  doesn't go into your file and lasts until the config changes the same setting or the workspace is
  removed.

How each kind of value merges, with a worked example, is in
[configuration.md](configuration.md#layers-and-presets). Some details follow from applying entries one
at a time:

- `clear-bindings` in a layer runs before that layer's bindings, wherever it stands in the table.
- An invalid entry is skipped, so the value or binding it would have replaced stays inherited.
- A `mode <name>` command in the config can name only a mode that an earlier layer or the same layer
  defines.

### Building a config

```mermaid
flowchart TD
  read[Read hitagi.toml] --> syntax{Valid TOML?}
  syntax -- no --> keep(["Keep the running config<br/>at launch: defaults + the hitagi preset"])
  syntax -- yes --> name["Take the preset your file names,<br/>or the hitagi preset"]
  name --> find["Look for presets/NAME.toml,<br/>else the built-in NAME"]
  find --> valid{Found and<br/>valid TOML?}
  valid -- no --> fallback["Report an error<br/>and use the hitagi preset"]
  valid -- yes --> apply
  fallback --> apply["Apply defaults, the preset,<br/>then your file"]
  apply --> result(["Config and the list<br/>of skipped entries"])
```

- Without a file, Hitagi uses the defaults with the built-in `hitagi` preset.
- `preset` is read only from your file; in a preset it is an error.
- A file in `presets/` with the name of a built-in preset replaces it completely and sits directly on
  the defaults.
- The fallback to `hitagi` also looks in `presets/` first, unless that file is the one that failed.

### Reloading

1. `ConfigWatcher`, on the utility queue, watches directories with FSEvents: the one with
   `hitagi.toml`, the one its symbolic link points to, and `presets/`. Editors save by replacing the
   file, and a watch on the file itself would stay on the deleted one. A 0.2 s latency merges a burst
   of writes.
2. It re-reads the file and all presets and compares their bytes with the last read. Saving without
   changes does nothing. The `reload-config` command reads again without comparing.
3. `ConfigSources.load` in `HitagiConfig` decodes the bytes; the result becomes
   `configLoaded(config, errors:)` or `configFailed`. The decoding is pure, so tests cover it without a
   disk.
4. `reduce` compares the new config with the old one:
   - if the current mode is gone, it switches to `main`;
   - a workspace keeps a layout or `master-stack` setting that a command changed, unless the config changed
     that setting too;
   - persistent workspaces are created, and workspaces move to their assigned monitors.

   `startup-commands` run only for the first config. Errors appear in the menu bar and in
   `hitagi-cli events`.

Window rules apply when Hitagi first sees a window, so a reload doesn't move existing windows between
workspaces.

## Failures

- **An app that hangs.** AX calls time out after 0.5 s; the timeout is set on each app element and on
  the system-wide element. After a timeout, the worker skips the placements and reads that are left. From
  the next batch on, it makes no calls to the app: it keeps only the latest placement for each window
  and drops focus requests, so later switches don't wait for the timeout again. For about 2 s it probes
  the app almost continuously, with a 0.1 s timeout. After that it waits 0.5 s between probes. It also
  probes right away when the app sends an AX notification. When the app answers, the worker subscribes
  again to windows whose subscription timed out, re-reads the app's windows and applies the latest
  placements. Core repeats the focus request if the app never answered it and its window should still
  have the focus. The main thread and other apps aren't affected.
- **The Accessibility permission is revoked.** Hitagi checks the permission every 2 s. Without it, all
  workers stop, Core stops producing window effects, and the menu bar shows a warning. Hidden windows
  stay in their corners, because nothing can move them without the permission. When it returns, the
  workers start again and every window is placed anew.
- **Sleep, a locked screen, switching users.** While the session is inactive, Core produces no window
  effects and doesn't remove windows that seem to have disappeared. When the session returns, every app
  is asked for its windows and the layout is applied again.
- **AX loses a window that is still open.** If a window's element becomes invalid while the window list
  still shows it on screen, the window keeps its workspace and the worker re-reads the app later.
- **A window that moves by itself.** An app or macOS can move or resize a tile, or bring a hidden window
  back on screen. Core puts it back, but not endlessly: an app that insists on its frame keeps it. A new
  size right after a placement is the app's answer, such as a minimum size, and is also kept. Floating
  windows on a visible workspace stay where they are.
- **Missed notifications.** AX doesn't always report a closed window, so Hitagi compares its model with
  the system's window list after windows open or close and [periodically](performance.md#idle). A window
  missing from the list is removed; a window no worker has reported, or one that left the screen while
  its app kept another on it, makes its app re-read its windows. The list gives window numbers, owners,
  levels and bounds, so this check needs no Screen Recording permission.
- **Quitting and pausing.** Hitagi puts every hidden window back on screen. When quitting, it waits up
  to 1 s for the workers to finish.
- **A crash.** At launch, Hitagi starts a copy of itself with `--recover-windows` and keeps a pipe to
  it open. The kernel closes the pipe however Hitagi ends, even on `SIGKILL`. The helper then moves
  back every window with less than 16 pt on screen and exits.
- **Restarting Hitagi.** The layout of every workspace, the visible workspaces and the focus are saved
  to a file in the user's temporary directory, at most once a second. The file is valid only until the
  Mac restarts, because window numbers and process IDs change. At launch, windows return to their
  saved places as their apps report them.

## IPC

`hitagi-cli` talks to the app through a Unix domain socket, `hitagi.sock`, in the user's temporary
directory, which only that user can open. `HITAGI_SOCKET` sets another path. The server also checks
that the client runs as the same user.

- Every message is a 4-byte big-endian length followed by JSON. Each request carries the protocol
  version, and a mismatched CLI gets an error that says so.
- The CLI sends its arguments as they are, and the server parses them with Core's command parser, so
  the CLI and the app can't disagree about commands.
- The IPC queue answers queries from the snapshot published after each batch. Commands go through
  `EventInbox`, and the reply is sent after `reduce`.
  `reload` replies after the new config is loaded, with its errors.
- `hitagi-cli events` keeps the connection open and receives a line for each change of the focused
  workspace or window, the mode, the paused state and the config. Each subscriber has a 1 MiB buffer;
  a subscriber that falls that far behind is disconnected, and the main thread never waits for one.

## Diagnostics

- **Logs** go to the unified log under the app's bundle ID, in the categories `runtime`, `worker`,
  `ipc`, `hotkeys` and `config`: `log stream --predicate 'subsystem BEGINSWITH "ashen.hitagi"'`.
  Every removed window is logged with the reason. Each `reduce`, each worker batch and each step of
  the batch is also a [signpost interval](performance.md#tools).
- **`hitagi-cli debug latency`** prints [stage percentiles](performance.md#measuring) for input,
  the model, the workers and AppKit. `--reset` clears the samples.

Two launch flags help too. Quit Hitagi first: `open -a Hitagi --args …` passes arguments only when it
launches the app.

- **`--observe-only`** tracks windows without moving them, registers no hotkeys and shows no overlays.
- **`--record <file>`** writes every event `reduce` receives as a JSON line, with its batch number and
  time, to show what macOS reported and in what order.
