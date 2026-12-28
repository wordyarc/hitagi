# Configuration

Hitagi reads `~/.config/hitagi/hitagi.toml`, or `$XDG_CONFIG_HOME/hitagi/hitagi.toml` if that variable is
set, and applies the file each time you save it. The Open Config menu item creates the file from a
commented template. Without the file, Hitagi runs on the built-in defaults with the `hitagi` preset.

Hitagi opened from the Finder or at login doesn't see variables from your shell profile, so
`XDG_CONFIG_HOME` set there has no effect. To keep the config elsewhere, such as in a dotfiles
repository, link it into place. Hitagi follows the link and applies the file on each save, but reads
presets from `presets/` next to the link.

```sh
mkdir -p ~/.config/hitagi
ln -s ~/dotfiles/hitagi.toml ~/.config/hitagi/hitagi.toml
```

`--config <path>` reads another file for one launch only: `open -a Hitagi --args --config <path>` passes
it only if Hitagi isn't running, and Launch at Login starts Hitagi without it.

If an entry is invalid, Hitagi skips it, applies the rest of the file and shows a warning in the menu
bar. If the file has a TOML syntax error, Hitagi keeps the config it is running; at launch, that is the
built-in defaults with the `hitagi` preset. The menu shows the first error, and `hitagi-cli config show`
prints all of them with their line and column.

## Layers and presets

Hitagi builds its settings from three layers. The built-in defaults come first, a preset is applied over
them, and your file is applied over the preset. Put only the values you change in your file: a copied
default would override the preset.

| Value | How your file changes it |
| --- | --- |
| Tables (`gaps`, `menu-bar`, `layout.*`, `workspace.<name>`) | key by key; a number for `gaps` or a string for `menu-bar.workspaces` sets all their keys |
| Bindings | by hotkey, see [`[mode.<name>]`](#modename) |
| `[[rule]]` | added after the preset's rules |
| Everything else, arrays included | replaced |

For example, with the default preset and this file:

```toml
gaps = 12

[layout.master-stack]
master-size = "60%"

[layout.scroll]
preset-column-widths = ["50%", "100%"]

[mode.main.binding]
alt-enter = "exec open -a Terminal"
alt-e = "unbind"
```

| Setting | Defaults | `hitagi` preset | Your file | In use |
| --- | --- | --- | --- | --- |
| `gaps` | `0` | `8` | `12` | `12` |
| `layout.master-stack.master-position` | `"left"` | `"auto"` | — | `"auto"` |
| `layout.master-stack.master-size` | `"55%"` | — | `"60%"` | `"60%"` |
| `layout.scroll.preset-column-widths` | `["33.333%", "50%", "66.667%"]` | — | `["50%", "100%"]` | `["50%", "100%"]` |
| `alt-e` in `main` | — | `"workspace E"` | `"unbind"` | unbound |
| `alt-enter` in `main` | — | — | `"exec open -a Terminal"` | `"exec open -a Terminal"` |

Loading and reloading are described in [architecture.md](architecture.md#configuration).

### Presets

| `preset =` | `layout.default` | `gaps` | Modes | Other settings |
| --- | --- | --- | --- | --- |
| `"hitagi"` (default) | `"dwindle"` | `8` | `main`, `service` | `master-stack.master-position = "auto"`, `master-stack.new-window = "stack"`, `tree.normalize = true` |
| `"aerospace"` | `"tree"` | `0` | `main`, `service` | `tree.normalize = true` |
| `"dwm"` | `"master-stack"` | `0` | `main` | |
| `"hyprland"` | `"dwindle"` | `{ inner = 10, outer = 20 }` | `main` | |
| `"i3"` | `"tree"` | `0` | `main`, `resize` | |
| `"niri"` | `"scroll"` | `16` | `main` | |

A preset named after a window manager binds that window manager's default hotkeys, with Alt as the
modifier key. Hotkeys without a Hitagi counterpart stay unbound; `hitagi-cli config preset <name>`
prints the preset with a comment that lists them. `hitagi` binds AeroSpace's.

A file `presets/<name>.toml` next to the config file adds preset `<name>`; select it with
`preset = "<name>"`. It has the format of the config file, without `preset`. A file named after a
built-in preset replaces that preset completely; it doesn't extend it. To build on a built-in preset,
save a copy under a new name, edit it and set `preset = "mine"`:

```sh
mkdir -p ~/.config/hitagi/presets
hitagi-cli config preset hitagi > ~/.config/hitagi/presets/mine.toml
```

If the selected preset doesn't exist or has a TOML syntax error, Hitagi shows a warning and uses
`hitagi`.

```sh
hitagi-cli config show         # what your file changes on top of its preset, and its errors
hitagi-cli config defaults     # every setting with its default and a comment
hitagi-cli config preset i3    # a preset's settings and bindings
```

## Settings

Default is the built-in value. In parentheses is the `hitagi` preset's value, where it differs; that
preset applies when you don't set `preset`. [Presets](#presets) shows what the other presets change.

| Key | Values | Default |
| --- | --- | --- |
| `preset` | a preset name | `"hitagi"` |
| `gaps` | points: a number, or `{ inner, outer }` | `0` (`hitagi`: `8`) |
| `startup-commands` | a command or an array of [commands](#commands) | `[]` |

A plain `gaps` number sets every gap. `outer` takes a number or a table of `top`, `left`, `bottom` and
`right`. Keys you leave out keep their inherited value:

```toml
gaps = { inner = 6, outer = { top = 4, bottom = 12 } }
```

`startup-commands` run only at launch, not on reload:

```toml
startup-commands = ["exec open -a Terminal", "workspace 1"]
```

### `[menu-bar]`

| Key | Values | Default |
| --- | --- | --- |
| `style` | `"names"`: workspace names; `"icon"`: Hitagi's icon | `"names"` |
| `workspaces` | a value below for any number of monitors, or a table of `single-monitor` and `multi-monitor` | `{ single-monitor = "focused", multi-monitor = "all-by-monitor" }` |

| `workspaces` | The label shows |
| --- | --- |
| `"focused"` | the focused workspace |
| `"visible"` | the workspace on each monitor |
| `"all-by-monitor"` | every workspace, grouped by monitor |
| `"all-by-name"` | every workspace, in one row sorted by name |

"Every workspace" means each workspace that has windows, is on screen or is persistent. With a `scroll`
layout, the workspace's columns follow the names. `workspaces` and the columns apply only to `"names"`.
Any mode other than `main` is shown by name with either style.

An icon reports a problem, before the names or in place of Hitagi's icon: a warning sign when the config
has errors or Hitagi lacks the Accessibility permission, and a shield while Secure Input is on (see
[`[mode.<name>]`](#modename)). While Hitagi is paused, the label is only a pause icon.

### `[layout]`

A layout's keys go in its own table and affect only that layout: `master-stack.master-size` is
`master-size` in `[layout.master-stack]`.

Both `dwindle` and `bsp` split the focused tile in half. `dwindle` uses the tile's longer side.
`bsp` starts along the monitor's longer side and alternates axes down the branch, skipping splits
whose other side has no visible windows. For example, on an ultrawide monitor the second split
in `bsp` puts the windows one above the other even when the tile is wide. `move` in `bsp` swaps
the window with its neighbor, keeping the split sizes and orientations.

| Key | Values | Default |
| --- | --- | --- |
| `default` | `"dwindle"`, `"bsp"`, `"master-stack"`, `"tree"`, `"scroll"` | `"dwindle"` |
| `dwindle.new-window` | new window `"after"` or `"before"` the focused one | `"after"` |
| `bsp.new-window` | new window `"after"` or `"before"` the focused one | `"after"` |
| `master-stack.master-position` | `"left"`, `"right"`, `"top"`, `"bottom"`, `"auto"` (left on wide monitors, top on tall ones) | `"left"` (`hitagi`: `"auto"`) |
| `master-stack.master-size` | the master area's share, `"5%"` to `"95%"` | `"55%"` |
| `master-stack.master-count` | windows in the master area, from 1 | `1` |
| `master-stack.new-window` | `"master"`: first in the master area; `"stack"`: last in the stack | `"master"` (`hitagi`: `"stack"`) |
| `tree.orientation` | of a new tree: `"horizontal"`, `"vertical"`, `"auto"` (along the monitor's longer side) | `"auto"` |
| `tree.normalize` | `true` normalizes the tree as AeroSpace does; `false` keeps containers as i3 does and allows `split` | `false` (`hitagi`: `true`) |
| `scroll.column-width` | width of a new column, `"5%"` to `"100%"` | `"50%"` |
| `scroll.preset-column-widths` | widths that `column-width next` and `prev` cycle through | `["33.333%", "50%", "66.667%"]` |

Column widths are shares of the monitor's width: two `"50%"` columns fill it.

Some commands change a setting on the current workspace only:

- `layout` changes its layout.
- In `master-stack`: `master-size`, `resize` and resizing a window with the mouse change the master area's
  size, and `balance-sizes` returns it to `master-size`. `master-count` changes the number of windows
  in the master area, and `orientation` its position.

The change lasts until you change the same setting in the config or the workspace is removed. The
`master-stack` changes also end when the workspace switches to another layout.

### `[workspace.<name>]`

| Key | Values | Default |
| --- | --- | --- |
| `monitor` | a number from 1, counting monitors from the left, then from the top; `"main"`; `"secondary"`: the first monitor in that order other than the main one; or part of the monitor's name, case ignored | none |
| `persistent` | `true` keeps the workspace when it is empty | `false` |
| `layout` | `"dwindle"`, `"bsp"`, `"master-stack"`, `"tree"`, `"scroll"` | `default` from `[layout]` |

A workspace assigned to a monitor opens on that monitor. If the monitor is disconnected, the workspace
moves to the main monitor and returns when the monitor is reconnected. `hitagi-cli query monitors` lists
the monitor names. Workspace names are case-sensitive; quote a name that contains spaces:
`[workspace."web dev"]`, and in commands `'workspace "web dev"'`. A rule's `workspace` action takes only
a name without spaces.

```toml
[workspace.web]
monitor = "secondary"
persistent = true

[workspace.code]
monitor = "built-in"
layout = "master-stack"
```

### `[mode.<name>]`

Bindings belong to modes. `main` is active at launch, and the `mode <name>` command switches to another
mode. A mode doesn't inherit `main`'s bindings, so give every other mode a way back. If you get stuck in
a mode, run `hitagi-cli mode main`.

A binding's value is a command, several commands separated by `;`, or an array of commands. `"unbind"`
removes a binding inherited from the preset. `clear-bindings = true` in `[mode.<name>]` removes all
inherited bindings of that mode.

```toml
[mode.main.binding]
alt-enter = "exec open -a Terminal"
alt-e = "unbind"          # Option-E types accents again
alt-r = "mode resize"

[mode.resize.binding]
h = "resize width -50"
l = "resize width +50"
escape = "mode main"
```

A hotkey is a key with optional modifiers joined by `-`, such as `alt-shift-h`. Case doesn't matter. A
hotkey takes its key combination away from every app.

- **Modifiers:** `ctrl`, `alt` (also `opt`), `shift`, `cmd`.
- **Keys:** named by their position on a US keyboard:
  - `a`–`z`, `0`–`9`, `keypad0`–`keypad9`, `f1`–`f20`
  - `minus`, `equal`, `leftSquareBracket`, `rightSquareBracket`, `backslash`, `semicolon`, `quote`,
    `comma`, `period`, `slash`, `backtick`
  - `tab`, `space`, `enter` (also `return`), `escape` (also `esc`), `backspace`, `forwardDelete`
  - `left`, `right`, `up`, `down`, `home`, `end`, `pageUp`, `pageDown`

While Hitagi is paused, only bindings that run `enable` work. To pause and resume from the keyboard,
bind `enable toggle`.

While Secure Input is on, in a password field or with a terminal's Secure Keyboard Entry, macOS types
Option hotkeys such as `alt-1` into the field. Hitagi then also accepts each hotkey without `ctrl` or
`cmd` with `ctrl` added: `ctrl-alt-1` runs what `alt-1` runs, unless it has its own binding. Hitagi
notices Secure Input within about 2 s.

### `[[rule]]`

| Key | Value |
| --- | --- |
| `bundle-id` | the app's bundle ID |
| `app-name` | the app's name |
| `title` | a regular expression found anywhere in the window title |
| `subrole` | the accessibility subrole, such as `AXDialog` |
| `action` | required: `float`, `tile`, `ignore` (leave the window alone) or `workspace <name>`, or an array of them |

A rule matches a window when all of its keys except `action` match, so a rule with only `action` matches
every window. Matching is case-sensitive; start a `title` pattern with `(?i)` to ignore case. All
matching rules apply in order, and when their actions conflict, the last one wins.

Hitagi ignores panels that aren't modal and have no buttons, such as completion popups. `float` or `tile`
makes it manage such a panel, for example the window of an app that hides its title bar.

Rules apply once, when Hitagi first sees a window. Many apps open a window before they set its title, so
a `title` rule may not match.

`hitagi-cli query apps` lists running apps with their names and bundle IDs. Hitagi doesn't show
subroles; Accessibility Inspector, which comes with Xcode, does.

```toml
[[rule]]
app-name = "Mail"
action = ["tile", "workspace mail"]

[[rule]]
bundle-id = "com.apple.systempreferences"
action = "float"
```

## Commands

Bindings, `startup-commands` and `hitagi-cli` all accept the same commands. In the tables below, `a|b`
is one of the values, `[x]` is optional, and `x…` is a list of one or more values: each run switches to
the value after the current one, so a single value sets it.

| Argument | Values |
| --- | --- |
| `<dir>` | `left`, `right`, `up` or `down` |
| `<monitor>` | a `<dir>`, `next`, `prev`, or a monitor as in `[workspace.<name>]` |
| `<layout>` | `dwindle`, `bsp`, `master-stack`, `tree` or `scroll` |
| `<n>` | a number: `+N` or `-N` changes the value by N, `N` sets it |
| `<toggle>` | `on`, `off` or `toggle`; `toggle` when omitted |

`exec` passes the rest of the command, up to a `;` outside quotes, to `/bin/sh -c` as written, so quotes
must be paired; to run several shell commands, join them with `&&`. Hitagi adds `hitagi-cli` and
Homebrew to `PATH`, but doesn't load your shell profile. To use double quotes in a command, write the
TOML value as a literal string: `alt-c = 'exec open -a "System Settings"'`.

| Command | Effect |
| --- | --- |
| `focus <dir>` | focus the neighbor in that direction, also on the neighboring monitor |
| `focus next\|prev` | focus the next or previous window of the workspace, floating ones included |
| `focus floating\|tiling…` | focus the workspace's most recent floating or tiled window; `focus floating tiling` switches between the two |
| `move <dir>` | move the window; at the monitor's edge, to the neighboring monitor |
| `move next\|prev` | swap the window with the next or previous tile of the workspace |
| `swap <dir>` | swap the window with its neighbor, also on the neighboring monitor |
| `promote` | make the window the first tile (the master in `master-stack`) |
| `float [<toggle>]` | float or tile the window |
| `fullscreen [<toggle>]` | fill the monitor; this isn't macOS full screen |
| `close` | close the window |
| `layout <layout>…` | switch the workspace's layout |
| `orientation horizontal\|vertical…` | switch the orientation of the window's split; in `master-stack`, move the master area to the side or to the top or bottom; not in `scroll` |
| `resize width\|height\|smart\|smart-opposite <n>` | resize the window, in points; `smart` along its split, `smart-opposite` across it; in `scroll`, `width` and `smart` change the column's width |
| `balance-sizes` | make the tiles equal; in `master-stack`, also return the master area to `master-size`; in `scroll`, give every column `column-width` |
| `workspace <name>\|next\|prev`, `workspace-back-and-forth` | switch workspaces; on the current one, return the focus to its window, for example after a click on the desktop |
| `move-to-workspace <name>\|next\|prev` | move the window to a workspace |
| `focus-monitor <monitor>`, `move-to-monitor <monitor>`, `move-workspace-to-monitor <monitor>` | focus a monitor, or move the window or the workspace to it |
| `mode <name>` | switch the binding mode |
| `exec <command>` | run a shell command |
| `reload-config` | reload the config |
| `enable <toggle>` | resume or pause Hitagi; the argument is required |

### `master-stack` only

| Command | Effect |
| --- | --- |
| `master-size <n>%` | change the master area's share of the monitor, such as `+5%` or `60%` |
| `master-count <n>` | change the number of windows in the master area |

### `tree` only

| Command | Effect |
| --- | --- |
| `focus parent`, `focus child` | select the container around the selection, shown with an outline, or step back down; `move`, `resize` and the commands below then act on the whole container |
| `join-with <dir>` | put the window and its neighbor in that direction into a new container, or move the window into the neighbor if it is a container |
| `split horizontal\|vertical\|toggle` | put the window in a new container of that orientation, so the next window opens beside it along that axis; `toggle` takes the orientation opposite to its container's; requires `normalize = false` |
| `container-layout tiles\|tabbed\|stacked…` | show the window's container as tiles, tabs or a stack |
| `flatten-workspace-tree` | remove every container: all windows of the workspace go into one |

### `scroll` only

| Command | Effect |
| --- | --- |
| `consume-or-expel left\|right` | move a window that is alone in its column into the neighboring column on that side; otherwise move it out of its column into a new one on that side |
| `column-width next\|prev\|<n>%` | set the column's width to the next or previous of `preset-column-widths`, or to `<n>%` of the monitor's width |
| `maximize-column [<toggle>]` | widen the column to the monitor's full width, or restore its width |
| `center-column` | scroll the column to the middle of the monitor |

### Flags

A flag can stand anywhere after the command's name: `workspace --auto-back-and-forth 1`. `focus` and
`move` with `next` or `prev` always wrap around.

| Flag | Commands | Effect |
| --- | --- | --- |
| `--wrap-around` | `workspace`, `move-to-workspace`, `focus-monitor`, `move-to-monitor`, `move-workspace-to-monitor`, with `next` or `prev` | `next` goes from the last to the first, `prev` from the first to the last |
| `--focus-follows-window` | `move-to-workspace`, `move-to-monitor` | focus the moved window |
| `--auto-back-and-forth` | `workspace <name>` | go back to the previous workspace when `<name>` is already focused |
| `--no-outer-gaps` | `fullscreen` | cover the outer gaps too |
