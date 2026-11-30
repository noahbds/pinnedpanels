# MODLOG

## 2026-11-17: audit and API research
- Code audit written to `AUDIT.md` (Part 1). Nothing has been checked in game yet.
- Web research on GMod APIs and tooling is in `AUDIT.md`, Part 2, with source URLs, the queries used and how much to trust each source.
- Checked locally against `garrysmod/lua`:
  - `derma/init.lua`: the built-in Derma fonts use `extended=true` and DejaVu Sans on Linux.
  - `includes/extensions/client/panel.lua`: `GetSkin` falls back to the parent's skin, and `IsOurChild` is just `HasParent`.
- Still to check in game: the HUD panel's children, the addon fonts' non-Latin glyphs, and the P1–P4 timings.

## 2026-11-17: review of popular addons and feature ideas
- Read source from wiremod/wire, CapsAdmin/pac3, StarfallEx, ULX/XGUI, EasyChat and pixel-ui (fetched with `gh api` into the session scratchpad, read only), plus the local stock Derma code (`dframe.lua`, `dragdrop.lua`, `animation.lua`).
- Findings and feature list F1–F23 are in `AUDIT.md`, Part 3.
- Main leads:
  - `SetWorldClicker` on the world panel, used by E2 and Starfall, to click the world while in cursor mode (F1).
  - Stock Derma drag and drop for tabs (F2).
  - DFrame's `GetMinWidth/MinHeight` for embedded windows (F8).
  - Turning on "needs keyboard" automatically for non-DTextEntry editors (F13).
  - "Only with the tool gun" (F21).
  - PIXEL-style scaling and fonts (F17).
- ULX's `xgui.anchor` show/hide supports audit bug B5.
- Not checked in game yet: F1 (do our windows still take their own clicks while the world clicker is on?) and F13 (typing into the E2 editor once pinned).

## 2026-11-17: local repo folder
- `/Users/noah/vehicule_addon/` has 29 cloned GMod repos, and the user said more can be cloned there. Grepped it for prior art; results are in the addendum to AUDIT.md Part 3.
- TTT2's HUD editor gives Shift modifiers and per-element minimum sizes (F3/F6). TTT2's `appearance` library is the model for the scale setting (F17). gPhone and helix show the drag-and-drop `Receiver` hover and drop pattern (F2).
- Wire and pac3 both toggle the world panel's world clicker, so F1 must only turn it off when it was the one that turned it on.

## 2026-11-17: repos cloned for this audit
- Shallow clones in `/Users/noah/vehicule_addon/`: garrysmod, Falcos-Prop-protection, FreSpawnmenu, gm-mediaplayer, wire-extras, improved-stacker, annotations-gmod-glua-ls, gmod-annotations (the `gluals-annotations` branch), GLuaFixer, GLuaTest, Small-GLua-Things, cfc_glua_style_guidelines.
- New compatibility risk: FreSpawnmenu returns `false` from `OnSpawnMenuOpen`/`Close`, which can stop our hooks from running (C1).
- FPP's `AdminPanel` upvalue is a real target for B3.
- No deprecated API is used. The "deprecated getupvalue" comments are out of date.
- `Panel:IsWorldClicker` exists, which F1 needs.
- GLuaTest supports `clientside = true` cases.

## 2026-11-18: readability plan
- Wrote `READABILITY_PLAN.md`, following Rareload's `docs/architecture/READABILITY_AUDIT.md` from `ba4c92dd^`: naming dictionary, names with several meanings (`w`, `win`, `e`), verb clashes, removing spec codes, file splits, a safe order and what must not be renamed.
- It is meant to be applied after the in-game check and the bug fixes in AUDIT.md. Steps 1–6 can be checked with the linters alone; the file splits (step 7) need a game run.

## 2026-11-30: audit fixes and readability pass (2.1)
- Fixed B1–B18, P1–P3, P6–P8, U1–U11, L1–L8, D1–D10 and O1–O4 of AUDIT.md; its "Fix status" table says how. New regression test: `tests/audit_cl.lua`.
- In game: P1's scan costs 64 ms with 8,447 panels; `ParentToHUD` panels sit under `GModParentToHUDPanel`, not `GetHUDPanel()`. B3 confirmed fixed with a builder that keeps its panel. Fonts draw non-Latin text.
- Readability plan applied except for some §7.4 extractions and §7.5 (see its Status). New files: `catch.lua`, `batch.lua`, `commands.lua`, `embed_colours.lua`, `vgui/dialogs.lua`. Adding files needs a client reconnect, since the server only sends new client files at join.
- The test `windows_cl.lua` searched for an English word; it now searches for a localized phrase.

## 2026-11-30: pin button placement
- The pin button sat just above a window's top-right corner whatever was there: in game it covered another window's button, so a click there pinned instead. Its inside fallback was a fixed 104 px from the right edge, whether or not the window had a DFrame's buttons.
- It keeps its "Pin" label (sized to the game's language), and its spot is chosen by what it would cover: seven spots around and inside the window are scored by what lies under the button and under the gap the cursor crosses (open screen 0, the window's own background 1, one of its controls 6, another window or a menu 10). A full-screen HUD page that takes no mouse doesn't count. While the cursor is on its way to the button the target is kept.
- Measured: 0.5 ms and 2.9 KB per placement on the spawn menu's tool menu, at most every 0.3 s while the window stays put. New test: `tests/pinbutton_cl.lua`.

## 2026-11-30: pinned LVS menu stops taking clicks after a tab change
- The LVS menu removes its page on every tab click and makes a new one with `vgui.Create("DPanel", LVS.Frame)`. Pinned, that frame is our emptied window (the shell), which takes no mouse. A panel made under a parent that takes no mouse is born without it too, and so was everything LVS built under the new page: 46 to 67 controls per page that no click could reach. The keyboard still worked because it is a separate flag.
- Fix: the `vgui.Create` wrapper (trace.lua) calls `Embed.CreateInShell` for a panel made under one of our shells, which gives the shell the mouse it had before it was pinned for the length of that one call. Children adopted later also get the window's original mouse state if they were born without it.
- Checked on the pinned LVS menu (every control on all three pages reachable again) and by `tests/embed_rebuild_cl.lua`, which fails with the fix switched off and passes with it.

## 2026-11-30: rest of the plan
- Readability: the remaining §7.4 extractions, `embed_shield.lua`, and §7.5 line wrapping (240 lines; 3 left on purpose). Every step checked with the scope checker and the suite.
- Audit: P5 (copy-on-write undo snapshots, 5.3 ms → 0.18 ms with 60 windows), C1 (the spawn menu key as a fallback for a blocked `OnSpawnMenuOpen`), U6 (the Layout page copies the real taskbar). P4 and P9 measured and left (0.001 ms a frame; 0.055 ms a build).
- B5 confirmed with real XGUI: `tests/xgui_cl.lua` fails with the fix taken out and passes with it.
- Tests: the window tests failed while the game's escape menu was open (HUD-parented panels don't think under it); `T.protect` closes it first.
- My measurement runs had left 61 entries in the Seen list and changed the tool menu entry's recipe to "session"; removed and put back.

## 2026-12-01: old docs removed
- Removed `READABILITY_PLAN.md` (finished) and `docs/gluals-debugger.md` / `docs/gluals-debugger-plan.md` (the old VS Code MCP host, replaced by the standalone gmod-debug MCP). They stay in git history, last at `375e781`.
