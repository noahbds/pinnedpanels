# Pinned Panels

A client-side Garry's Mod addon that pins tool panels, spawn-menu pages and other addons' windows to the
screen as movable, tabbed windows that stay up while you play. Nothing runs on the server except sending
the client files.

## What it does

- **Pin any tool or content tab** from the spawn menu, the hub, the command palette or the pin button
  that appears on a window's corner.
- **Pin another addon's window**, whole or a part of it. The addon learns how that window opens, and
  catches it again when its addon shows it.
- **Group windows into tabs**, minimize them to a taskbar, roll them up, crop them, and lay them out
  on the hub's Layout page.
- **Quick controls**: single sliders, checkboxes and combo boxes taken out of tool panels.
- **Keyboard navigation** of pinned windows, and a command palette for every action.

## Console commands

| Command | What it does |
|---|---|
| `pinnedpanels_pin <source>` | Pins a tool or content tab, e.g. `pinnedpanels_pin tool:weld` |
| `pinnedpanels_list` | Prints the pinned windows and their tabs |
| `pinnedpanels_reload` | Reloads the addon and rebuilds every window from the saved layout |
| `pinnedpanels_debug panels` / `nav` | Diagnostics: window controls and tab hosts, or keyboard navigation |
| `+pinnedpanels_peek` | Shows every window at full opacity while held (bind it to a key) |
| `pinnedpanels_<action>` | Runs any action: `cursor`, `palette`, `arrange`, `undo`, `redo`, `minimize_all`, … Held actions (`peek`) toggle when typed |

## Settings (client convars)

Every setting in the hub's Settings page is a saved client convar named `pinnedpanels_<setting>`, for
example `pinnedpanels_idle_opacity`, `pinnedpanels_snap_distance`, `pinnedpanels_taskbar_side`. Keys
for actions are `pinnedpanels_key_<action>` and hold a `KEY_*` number.

## Data files

All in `garrysmod/data/pinnedpanels/`, on the client:

| File | What it holds |
|---|---|
| `layout.json` | The pinned windows. Written half a second after a change, through a temp file |
| `layout_bak.json` | The layout as it was before the last write |
| `layout_corrupt_<time>.json` | A layout file that could not be read, moved aside (the newest 5 are kept) |
| `seen.json` | Everything ever pinned, for the hub's Seen page |

Layouts can be shared as `PP2:` strings from Settings → Data. A shared layout never runs a console
command until the player allows it.

## Other addons

Pinned Panels replaces five global functions for good, each wrapped once and never twice across
reloads: `gui.EnableScreenClicker` (to know who shows a cursor), `RegisterDermaMenuForClose` (to know
which menus are open), and `vgui.Create`, `vgui.CreateFromTable` and `concommand.Run` (to learn which
command opened a window). Each wrapper calls the function it replaced.

## Development

- `tests/*_cl.lua` run in game with the gmod-debug MCP: `run_tests { path: "tests" }`.
- `AUDIT.md` lists the code audit and its fixes; `READABILITY_PLAN.md` the naming and structure rules.
