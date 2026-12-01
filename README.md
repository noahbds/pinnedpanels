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
- **Drag tabs** between windows, to a place in another window's tabs, or out onto the screen as a window
  of their own. A tool dragged from the hub onto a window is pinned into it.
- **Click the world in cursor mode**: a click on empty screen uses your weapon on what is under the
  cursor, as in the C menu, so a pinned tool's settings and the prop are one click apart.
- **Show with the tool gun**: a window can be set, from its menu, to show only while the tool gun is out.
- **Window shortcuts**, while a window has the focus and there is a cursor: Ctrl+F searches it, Ctrl+Tab /
  Ctrl+Shift+Tab / Ctrl+1–9 switch its tabs, Esc stops typing in it. Each tab gets back the field it was
  typing in.
- **Tiling and snapping**: drag a header to a screen edge for a half (a quarter in a corner, all of it at
  the top); guides show what a window lines up with. Shift keeps a move on one axis, or a corner resize
  in proportion. The wheel over a header sets that window's idle opacity.
- **Sizes**: an embedded window is never made smaller than it allows; a window can be kept fitted to its
  content; windows against a screen edge stay there when the resolution changes.
- **Interface size**: everything that floats over the game (windows, taskbar, palette, picker, pin
  button, banner) follows the screen's height, or a size you pick. The hub stays at the size of the spawn
  menu it is in.
- **Layout profiles**: named layouts, by hand or one per gamemode or per server.

## Console commands

| Command | What it does |
|---|---|
| `pinnedpanels_pin <source>` | Pins a tool or content tab, e.g. `pinnedpanels_pin tool:weld` |
| `pinnedpanels_list` | Prints the pinned windows and their tabs |
| `pinnedpanels_reload` | Reloads the addon and rebuilds every window from the saved layout |
| `pinnedpanels_debug panels` / `nav` / `perf` | Diagnostics: window controls and tab hosts, keyboard navigation, or what the addon costs (timings now, then 10 s of counts) |
| `pinnedpanels_profile_save <name>` / `_load` / `_list` / `_delete` | Layout profiles |
| `+pinnedpanels_peek` | Shows every window at full opacity while held (bind it to a key) |
| `pinnedpanels_<action>` | Runs any action: `cursor`, `palette`, `arrange`, `undo`, `redo`, `minimize_all`, … Held actions (`peek`) toggle when typed |

## Settings (client convars)

Every setting in the hub's Settings page is a saved client convar named `pinnedpanels_<setting>`, for
example `pinnedpanels_idle_opacity`, `pinnedpanels_snap_distance`, `pinnedpanels_taskbar_side`. Keys
for actions are `pinnedpanels_key_<action>` and hold a key's name: `pinnedpanels_key_cursor F6`, or
`none`. (A number, as stored before 2.5, still works and is rewritten as a name.)

## Data files

All in `garrysmod/data/pinnedpanels/`, on the client:

| File | What it holds |
|---|---|
| `layout.json` | The pinned windows. Written half a second after a change, through a temp file |
| `layout_bak.json` | The layout as it was before the last write |
| `layout_corrupt_<time>.json` | A layout file that could not be read, moved aside (the newest 5 are kept) |
| `seen.json` | Everything ever pinned, for the hub's Seen page |
| `profiles/<name>.json` | Layout profiles |
| `profile_current.txt` | The profile the layout on screen belongs to |

Layouts can be shared as `PP2:` strings from Settings → Data. A shared layout never runs a console
command until the player allows it.

## Other addons

### Telling Pinned Panels about your panels

Call these from a `PinnedPanelsLoaded` hook, or any time after:

```lua
-- How the picker and the pin button treat a class: "whole", "piece", "click", "shown",
-- "transient" (never pinned), or nil to forget.
PinnedPanels.SetPanelKind("MyAddonIcon", "click")

-- What is known about a window, by its vgui class or the file that makes it ("lua/..."):
-- needsKeyboard (it types without a text field), recipe (how it opens), pinnable = false.
PinnedPanels.SetProfile("MyAddonEditor", { needsKeyboard = true })

-- How a window is opened again: a console command.
PinnedPanels.SetOpener("MyAddonFrame", "myaddon_menu")
```

Profiles ship for Wire's E2 editor, StarfallEx's editor, ULX's XGUI and PAC3's editor.

### What Pinned Panels changes

Pinned Panels replaces five global functions for good, each wrapped once and never twice across
reloads: `gui.EnableScreenClicker` (to know who shows a cursor), `RegisterDermaMenuForClose` (to know
which menus are open), and `vgui.Create`, `vgui.CreateFromTable` and `concommand.Run` (to learn which
command opened a window). Each wrapper calls the function it replaced.

## Development

- `tests/*_cl.lua` run in game with the gmod-debug MCP: `run_tests { path: "tests" }`.
- `AUDIT.md` lists the code audit and how each finding and idea was done; `tests/audit_cl.lua` and
  `tests/features_cl.lua` check them.
