<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/logo/png/hitagi-logo-dark.png">
  <img src="docs/logo/png/hitagi-logo-light.png" alt="hitagi" width="420">
</picture>

---

[![Swift 6.2](https://img.shields.io/badge/Swift-6.2-F05138.svg?logo=swift&logoColor=white)](https://www.swift.org)
[![macOS 15+](https://img.shields.io/badge/macOS-15%2B-000000.svg?logo=apple)](https://www.apple.com/macos/)
[![License](https://img.shields.io/badge/license-Apache_2.0-blue.svg)](LICENSE.txt)

Hitagi is a tiling window manager for macOS. It manages windows through the Accessibility API and works
with System Integrity Protection enabled. Workspaces are emulated by moving the windows of hidden
workspaces to a corner of the screen; macOS Spaces are not used.

Hitagi runs in the menu bar and is controlled with hotkeys and `hitagi-cli`. It is in early development,
and commands and config keys may change.

## Features

- Five layouts, chosen per workspace: `dwindle` (Hyprland), `bsp` (alternating binary splits),
  `master-stack` (dwm), `tree` (i3, with tabbed and stacked containers) and `scroll` (niri's
  scrollable columns).
- Presets with the layout, gaps and default bindings of AeroSpace, dwm, Hyprland, i3 and niri. The
  default preset, `hitagi`, combines Hyprland's dwindle layout with AeroSpace's bindings.
- Named workspaces, one visible per monitor. When a monitor is disconnected, its workspaces move to the
  main one and return when it is reconnected.
- Floating windows, window rules and binding modes. Tiles can be swapped, moved to another monitor and
  resized with the mouse.
- Each app's Accessibility calls run on a separate thread with a timeout, so an app that hangs does not
  block hotkeys or other windows.
- Hidden windows are put back on screen when Hitagi quits, is paused or crashes.

## Installation

Hitagi needs macOS 15 or later.

### Manual

Download `Hitagi.app` from the [latest release](https://github.com/wordyarc/hitagi/releases/latest), move
it to `/Applications` and open it. On first launch, allow Hitagi in System Settings → Privacy & Security →
Accessibility.

To use `hitagi-cli` from a shell, link it into a directory on your `PATH`:

```sh
ln -s /Applications/Hitagi.app/Contents/MacOS/hitagi-cli ~/.local/bin/
```

### From source

Building requires Xcode 26.3 or later (Swift 6.2).

```sh
git clone https://github.com/wordyarc/hitagi.git
cd hitagi
HITAGI_CODESIGN_IDENTITY="<certificate name>" scripts/build-app.sh --release --install
open ~/Applications/Hitagi.app
```

`--install` copies the app to `~/Applications`. macOS ties the Accessibility permission to the app's
signature, so sign every build with the same code-signing certificate from your keychain, such as an
Apple Development or a self-signed one. Otherwise the permission has to be granted again after each
rebuild. The Accessibility and `hitagi-cli` steps are the same as above, with `~/Applications/Hitagi.app`.

## Configuration

Hitagi reads `~/.config/hitagi/hitagi.toml` (under `$XDG_CONFIG_HOME` if it is set) and applies it on
save. Open Config in the menu creates the file from a commented template. Every setting and command is
described in [docs/configuration.md](docs/configuration.md).

Settings are layered: built-in defaults, a preset, and your file, which holds only what you change.
Tables merge, bindings merge by hotkey, rules are added, and other values replace the preset's.

```toml
preset = "i3"  # aerospace, dwm, hitagi (default), hyprland, i3, niri
gaps = 12

[workspace.web]
monitor = "secondary"
persistent = true

[mode.main.binding]
alt-enter = "exec open -a Terminal"
alt-e = "unbind"  # removes the preset's binding

[[rule]]
app-name = "Safari"
action = "workspace web"
```

Hotkeys are written as `alt-shift-h`: the modifiers `ctrl`, `alt`, `shift` and `cmd`, then a key named
by its position on a US keyboard. A rule matches windows by `bundle-id`, `app-name`, `subrole` and a
`title` regex, and applies `float`, `tile`, `ignore` or `workspace <name>` when Hitagi first sees a
window.

An invalid entry is skipped and reported in the menu bar; the rest of the file still applies. A file
`presets/<name>.toml` next to the config adds a preset or replaces a built-in one.

```sh
hitagi-cli config show         # what your file changes, and where each value comes from
hitagi-cli config defaults     # every setting with its default and a description
hitagi-cli config preset i3    # the settings and bindings of a preset
```

## Usage

Default bindings of the `hitagi` preset (`alt` is Option):

| Hotkey                         | Action                                            |
|--------------------------------|---------------------------------------------------|
| `alt-h/j/k/l`                  | focus left, down, up, right                       |
| `alt-shift-h/j/k/l`            | move the window                                   |
| `alt-<digit or letter>`        | go to workspace 1–10 or A–Z, except H, J, K, L    |
| `alt-shift-<digit or letter>`  | move the window to that workspace                 |
| `alt-tab`                      | go to the previous workspace                      |
| `alt-slash`                    | change the split orientation                      |
| `alt-minus`, `alt-equal`       | shrink, grow the window                           |
| `alt-shift-space`              | toggle floating                                   |
| `alt-shift-semicolon`          | service mode: change layout, reload config        |

In service mode, press `d` for `dwindle`, `p` for `bsp`, `m` for `master-stack`, `t` for `tree` or
`s` for `scroll`. Each returns to the main mode.

`hitagi-cli config preset hitagi` lists all bindings. Alt-letter bindings take precedence over typing
with Option; unbind the letters you need.

The same commands work in bindings, in `startup-commands` and with `hitagi-cli`:

- Windows: `focus <dir>|next|prev`, `move <dir>|next|prev`, `swap <dir>`, `promote`, `float`,
  `fullscreen` (fills the monitor), `close`
- Layout: `layout dwindle|bsp|master-stack|tree|scroll`, `orientation horizontal|vertical`,
  `resize width|height|smart ±N` (points), `balance-sizes`
- `master-stack`: `master-size ±N%`, `master-count ±N`
- `tree`: `focus parent|child`, `join-with <dir>`, `split horizontal|vertical|toggle`,
  `container-layout tiles|tabbed|stacked`, `flatten-workspace-tree`
- `scroll`: `consume-or-expel left|right`, `column-width next|prev|±N%`, `maximize-column`,
  `center-column`
- Workspaces and monitors: `workspace <name>|next|prev`, `workspace-back-and-forth`,
  `move-to-workspace <name>|next|prev`, `focus-monitor <monitor>`, `move-to-monitor <monitor>`,
  `move-workspace-to-monitor <monitor>`
- Other: `mode <name>`, `exec <shell command>`, `reload-config`, `enable on|off|toggle` (pause)

`<dir>` is `left`, `right`, `up` or `down`. `<monitor>` is a direction, `next`, `prev`, `main`,
`secondary`, a number or part of the monitor's name. Sizes take a change (`+50`, `-10%`) or an absolute
value (`60%`).

```sh
hitagi-cli workspace 3
hitagi-cli --batch 'layout master-stack; master-count 2'
hitagi-cli query windows --json    # also workspaces, monitors, focused, mode, apps
hitagi-cli events                  # a line per workspace, focus or mode change
```

## Limitations

- macOS does not let a window move fully off screen, so a sliver of each hidden window stays visible in
  a corner of its monitor, or of another one if its own corners touch other monitors.
- Windows in native full screen and minimized windows are left out of the layout until they return.
- While Secure Input is on, for example in a password field, Option hotkeys need Ctrl added:
  `ctrl-alt-1` instead of `alt-1`.

## Development

```sh
swift build
swift test
scripts/build-app.sh  # debug build: Hitagi Debug.app, with its own bundle ID and permissions
```

Launched with `--observe-only`, Hitagi tracks windows without moving them and registers no hotkeys. How
Hitagi is built is described in [docs/architecture.md](docs/architecture.md). Why it is fast and the
rules for Accessibility code are in [docs/performance.md](docs/performance.md).

## Acknowledgements

Hitagi is inspired by [AeroSpace](https://github.com/nikitabobko/AeroSpace) and
[rift](https://github.com/acsandmann/rift).

## License

[Apache License 2.0](LICENSE.txt)
