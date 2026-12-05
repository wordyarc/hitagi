extension Config {
  public static let defaultTOML = """
    # hitagi configuration. Keys left out keep the values shown here.
    # Apply changes with `hitagi-cli reload` or alt-shift-semicolon, then escape.

    inner-gap = 8
    outer-gaps = 8  # or { top = 8, left = 8, bottom = 8, right = 8 }
    default-orientation = "auto"  # "auto", "horizontal" or "vertical"
    default-layout = "tiles"  # "tiles" or "accordion"
    accordion-padding = 30
    flatten-single-child-containers = true
    alternate-nested-orientation = true
    persistent-workspaces = []
    startup-commands = []  # for example ["exec open -a Terminal"]

    # A monitor is "main", "secondary", a number from 1 or a part of its name.
    [workspace-to-monitor]
    # 9 = "secondary"

    # Rules apply to new windows. Matchers: bundle-id, app-name, title (a regular
    # expression) and subrole. Actions: float, tile, ignore and workspace <name>.
    # [[rule]]
    # bundle-id = "com.apple.systempreferences"
    # action = "float"

    # Modifiers: ctrl, alt (or opt), shift and cmd. A value is a command, several
    # commands separated by ';' or an array of commands.
    # Defining any mode replaces all modes below.
    [mode.main.binding]
    alt-h = "focus left"
    alt-j = "focus down"
    alt-k = "focus up"
    alt-l = "focus right"
    alt-shift-h = "move left"
    alt-shift-j = "move down"
    alt-shift-k = "move up"
    alt-shift-l = "move right"
    alt-1 = "workspace 1"
    alt-2 = "workspace 2"
    alt-3 = "workspace 3"
    alt-4 = "workspace 4"
    alt-5 = "workspace 5"
    alt-6 = "workspace 6"
    alt-7 = "workspace 7"
    alt-8 = "workspace 8"
    alt-9 = "workspace 9"
    alt-shift-1 = "move-node-to-workspace 1"
    alt-shift-2 = "move-node-to-workspace 2"
    alt-shift-3 = "move-node-to-workspace 3"
    alt-shift-4 = "move-node-to-workspace 4"
    alt-shift-5 = "move-node-to-workspace 5"
    alt-shift-6 = "move-node-to-workspace 6"
    alt-shift-7 = "move-node-to-workspace 7"
    alt-shift-8 = "move-node-to-workspace 8"
    alt-shift-9 = "move-node-to-workspace 9"
    alt-slash = "layout tiles horizontal vertical"
    alt-comma = "layout accordion horizontal vertical"
    alt-minus = "resize smart -50"
    alt-equal = "resize smart +50"
    alt-f = "fullscreen"
    alt-tab = "workspace-back-and-forth"
    alt-shift-tab = "move-workspace-to-monitor --wrap-around next"
    alt-shift-semicolon = "mode service"

    [mode.service.binding]
    escape = ["reload-config", "mode main"]
    r = ["flatten-workspace-tree", "mode main"]
    f = ["layout floating tiling", "mode main"]
    b = ["balance-sizes", "mode main"]
    backspace = ["close", "mode main"]

    """
}
