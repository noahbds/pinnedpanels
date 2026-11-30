# Plan: a debugger for Claude Code that does not need the VS Code extension

Written 2026-10-12, second version. Companion to [gluals-debugger.md](gluals-debugger.md), which
describes how the debugger works today and lists the twelve limits met while testing Pinned Panels and
Rareload.

The first version improved the MCP host inside the VS Code extension. This version changes direction:
the debugger and the AI tools move into a standalone program that Claude Code starts by itself. The
extension keeps everything else it does (language server, annotations, explorer, error view, module
updates) and is not modified.

## Status on 2026-10-12: first version built

Built at `C:\Users\Noah\gmod-debug-mcp` (local git repository, not pushed), registered in Claude Code
at user scope as `gmod-debug`, and tested against the running server and client.

**The four checks of Phase 0**

| Question | Answer |
|---|---|
| One debugger per port? | Yes. A second connection is closed at once. VS Code and this server cannot both hold a port |
| `eval` while the game runs? | No: "debugger is not paused" |
| Does the client module run Lua? | No. On 21112, `run_lua`, `command` and `get_entities` are "method not found". It does breakpoints, stack and console output only |
| Licence of the extension | MIT |

**What changed from the plan below.** Because the client module cannot run Lua, results do not travel
over the debugger port. The server and the in-game helper exchange files in
`data/claude_debug/<realm>/in` and `out`. This works in both realms directly, has no size limit, and
works while VS Code holds the debugger port. The port is used only for breakpoints, stepping and
console output. The server is plain JavaScript with no dependencies and no build step.

**Working, verified in the game**

- `status`, `run_lua` (values, prints, errors with traceback, `await`/`done`, both realms),
  `run_file`, `wait_for`, `run_command`, `get_output`
- `get_errors` from the game's `OnLuaError` hook in both realms, with a cursor
- `trace` on functions, hooks and net receivers
- `screenshot`, returned as an image
- `breakpoint_snapshot` (the game is stopped for about 50 ms) and manual `debug`: breakpoints, pause,
  step over / in / out, inspect, auto-continue after 60 s, `release` / `attach` of the port
- The helper loads itself (through the port, then to the client by `SendLua`) and reloads when its
  source changes
- `dbg.*` inside chunks: `dump`, `upvalues`, `setupvalue`, `hooks`, `ents`, `where`, `panels`, `test`

**Done since (same day)**

- The repository is on GitHub, private: `noahbds/gmod-debug-mcp`
- The old `gluals` entry is removed from `~/.claude.json`
- Two hooks are wired in `.claude/settings.local.json` of both addons: `hook-mark` when a prompt is sent,
  `hook-stop` when Claude stops. Lua errors raised in the game during a turn come back to Claude
- The same file allows the read-only tools, `run_lua`, `run_file`, `run_tests`, `trace` and
  `screenshot` without a prompt; `run_command`, `breakpoint_snapshot` and `debug` still ask
- First tests, run with `run_tests`: 31 cases in `pinnedpanels/tests/` (util, storage, the live layout)
  and 28 in `Rareload/tests/` (util and settings in both realms, storage, pipeline and snapshot). All pass.
  Both `tests/` folders are ignored by git, as they were before

**Tests that change the player's data (added after the go-ahead)**

- `pinnedpanels/tests/layout_cl.lua`, 13 cases: pins two never-seen tools, merges, splits, minimizes,
  unpins, reopens, undoes, saves the file, then restores the layout, the Seen list and the backup file
- `Rareload/tests/history_sv.lua`, 9 cases: a real save, a restore of position and health, undo,
  delete, then restores the saves document, the player, the safe positions and the backup files
- After each, the addon's data folder was compared with a copy taken before: identical (Pinned Panels
  apart from `nextId`, which only goes forward by design)
- Helper additions for such tests: `t.pause`, `t.finally`, `t.start(done)`

**Second round, version 0.2 (same day)**

- Errors come with the local variables of the frames where they happened: in `run_lua`, in `trace`,
  and in failed test cases
- `run_lua` takes a bare expression, and `S` keeps values between calls
- New tools: `reload_file`, `where`, `watch`, `net_watch`, `profile`, `entities`, `entity`, `ui`
- `breakpoint_snapshot` takes `hits` (a logpoint); `screenshot` takes a `panel`
- The server no longer dies when the game resets a connection
- Learned the hard way: `gm_rdb` lives in Lua's one debug hook. The first profiler replaced that
  hook and left the module deaf in both realms until it was restarted with `rdb.deactivate()` and
  `rdb.activate(port)`. The profiler now does that restart itself
- Checked and dropped: stopping at the point of an error through the module (`stop_on_error`). It
  pauses after the error, in an unrelated frame, so it gives no locals

**Third round, version 0.3 (same day)**

- `run_tests` guards the addon's data: it compares `data/<addon>` on the server and the client
  before and after, and fails when a test left a file changed. Test files can declare
  `-- settle: <seconds>` and `-- may-change: <file>`
- `game`: respawn, map change, client reconnect, each waiting until both realms answer. A reload of
  gm_construct took 7 s for the server and 35 s more for the client; the helper and the debugger came
  back by themselves
- `bots`: add, list, remove. Bots have their own SteamID64 and Rareload saves them like players
- `diff`: what an action changes in a value
- The debugger port is taken only when needed and given back after 30 s, so VS Code can attach

**Fourth round, version 0.4 (same day)**

- `instrument`: every error in one addon's hooks, receivers, commands and timers comes with its
  locals. With ULib the hook functions are swapped in place, so priorities are kept
- `timers`: the timers created since the helper loaded
- `coverage`: which lines of an addon its tests ran. Rareload's tests run about 30% of the code
  lines of the files they touch; seven files do not run at all (commands, spawn, the menu, the
  history window, the tool, vehicle adapters)
- `net_watch` with `contents`, `screenshot` with `baseline`, `get_output` with `log`,
  `get_errors` with `history_minutes` (an error log on disk, per realm)
- `docs/gm_rdb-notes.md` in the tool's repository: five observations for the module's author, not filed

**Fifth round, version 0.5**

- Deep entity & client-side model introspection (`entity`, `entities`, `diff`):
  - `e:GetNW2VarTable()` (`nw2vars`), `e:GetSaveTable()` (`save_table` / `full_save_table`),
    `constraint.GetTable()` + `constraint.GetAllConstrainedEntities()` (contraption graphs),
    detailed `PhysObj` properties, attachments and pose parameters
  - Client `ClientsideModel` / `ClientsideRagdoll` / `ClientsideScene` (`CSEnt`, `EntIndex() == -1`)
    creation-site tracking (`include_csents: true`, `csent: <id>`)
- Gameplay input & spatial driver:
  - `player_input` (`dbg.drivePlayer`): `StartCommand` (`CUserCmd`) controller for `look_at`,
    `move` / `walk_to`, `buttons` (`IN_*`), `select_weapon`, `tool_mode`, vehicles, and multi-step `sequence`
  - `trace_query` (`dbg.trace`): `line`, `hull` (player stuck check), `sphere`, `box`, and `navmesh`
  - `dbg.withPlayer`: scoped player privilege/rank/CAMI override (`superadmin`, `admin`, `listen_host`,
    `usergroup`, `team`, `cami`) with `xpcall` restoration
- LuaJIT benchmarking & zero-`sethook` profiling (`profile`):
  - `mode: "bench"`: `jit.on()` micro-benchmark with warmup, exact GC heap allocation (`KB/call`),
    wall time (`µs/call`), and `jit.util.funcinfo`
  - `mode: "bench_frames"`: `jit.on()` frame/render p95 ms and `KB/frame` memory tracking
  - `mode: "hooks"`: zero-`sethook` hook/net/command profiler keeping `jit.on()` and `gm_rdb` attached
- Ported from `vscode-gmod-glua-ls`:
  - Non-blocking LRDB `debug { action: "logpoint" }` and `"logpoint_logs"` with `{expr}` interpolation,
    `hit_condition` (`% 10`, `<= 5`), `max_hits`/`max_seconds`, and `pcall(..., return false)` safety
  - Hook/net/concommand-rewiring `trace` with coroutine yield safety
  - `check` tool (`glua_check --output-format json` with `CompileString` syntax fallback, plus
    `reload_file { check: true }`)
- Transactional `run_tests` v2:
  - `-- sql_guard: true` (SQLite `SAVEPOINT` rollback for `sv.db`/`cl.db` + `cookie` rollback)
  - `-- cleanup: <lua>` (`dbg.registerTestCleanup`) to sync in-memory addon caches after `restore: true`
  - Cross-realm `t.client` / `t.server` (`dbg.peer`) test cases

**Sixth round, version 0.6**

- Universal target & metatable resolution (`where`, `trace`, `profile { mode: "bench" }`):
  - Resolves engine & custom metatables via `FindMetaTable` (`Player:Nick`, `Entity:FireBullets`,
    `PhysObj:ApplyForceCenter`), scripted classes (`ENT:class:Method`, `SWEP:class:Method`,
    `TOOL:mode:Method`, `PANEL:class:Method`, `GM:Method`), `hook:Event:Id` (including ULib),
    `net:name`, `cmd:name`, and `timer:name`
  - Rewires live spawned entity/weapon/tool instance tables during `trace` and extracts parameter
    names (`param_names`, `named_args`)
- `code_lookup`: offline + live symbol lookup across workspace `.lua` files and auto-discovered
  GMod API annotations (`gmod-annotations`) with LuaDoc/EmmyLua comments and source excerpts, plus
  `map: "all"|"net"|"hooks"|"convars"|"nw2"|"classes"` addon topology scanner (with unmatched net
  message warnings)
- `check` v2: normalizes numeric LSP severities (`1..4` from `lsp_types::Diagnostic`), resolves the
  enclosing workspace root for single-file checks, auto-passes `--gmod-annotations`, and displays
  the offending source line (`| <code line>`)
- Reactive waiting & timer-failure detection: `wait_ms`, `wait_count`, and `/regex/` filtering on
  `get_output` and `get_errors`, plus automatic warning when GMod destroys a failing `timer.Create` timer
- `inspect`: one-call runtime health inspector (`mode: "addon"|"convars"|"net_strings"|"physenv"`)
- `net_simulate` (`dbg.simulateNetReceive`): synthetic `net.Read*` queue, underflow detection,
  outbound `net.Start`/`net.Send` capture, and `player_overrides` for 1 ms single-realm net testing
- `screenshot` v2: custom 3D `camera` vantage rendering (`render.RenderView` with wall-safe entity
  framing) and 3D wireframe bounding boxes + 2D `[#index] class` `overlay` tags
- `read_data_file`: reads files or lists directories under `garrysmod/data/` on server and client
- Debugger ergonomics (`debug` & `breakpoint_snapshot`): shows numbered source lines around the
  paused frame, moves breakpoints on blank/comment lines to the next code line, and adds
  `debug { action: "set_var" }` to modify locals, upvalues or globals while paused
- Post-edit lint hook (`node src/cli.js hook-edit` on `PostToolUse` for `Edit|Write|MultiEdit`),
  Claude Code plugin packaging (`.claude-plugin/plugin.json`, `.mcp.json`, `hooks/hooks.json`,
  `skills/gmod-{test,debug,shot,check}/SKILL.md`), and `CLAUDE.md` in `pinnedpanels` and `Rareload`

The rest of this document is the plan as written before building. Statements marked **(to check)**
are answered above.

## Goal

Start the game, open Claude Code in an addon folder, and the debugger is there. No VS Code window, no
"Attach to SRCDS", no token, no port to configure.

| Today | Target |
|---|---|
| VS Code must be open with a debug session attached | Claude Code starts the debugger itself |
| Bearer token and port in `~/.claude.json` | No token, no port: the server is a child process of Claude Code |
| "No active GMod debug session" when VS Code is closed | Connects to the game alone, reconnects when the game restarts |
| `run_lua` returns "dispatched" | Returns values, prints and the error |
| Lua errors invisible to MCP | Returned with the call and listed by `get_errors` |
| Client realm goes through the server by a net message | Direct connection to the client on port 21112 |
| No breakpoints, stack or variables from Claude | Available as tools |
| Recipe re-explained each session | In a Claude Code plugin: instructions, skills, hooks |

## Why this is possible

Read in the source and seen on this machine:

1. **The game listens with or without VS Code.** `garrysmod/lua/autorun/debug.lua` loads `gm_rdb` and
   opens port 21111 on the server and 21112 on the client at startup. Both ports were listening when
   this was written. VS Code is only one possible client.
2. **The protocol client has no VS Code dependency.** `src/debugger/gmod_debugger/lrdb/` (`Client.ts`,
   `JsonRpc.ts`, the TCP adapter) imports nothing from `vscode`. `GmodDebugControlService.ts` imports
   only `fs` and `path`. Only `GmodDebugSession.ts` depends on the VS Code debug adapter library, and
   it is not needed.
3. **Every debugger method is already typed** in `Client.ts`: stepping, breakpoints, stack, locals,
   upvalues, globals, `eval`, `set_var`, entities, `run_lua`, `run_file`, `refresh_file`, `command`.
4. **Client code runs through the server today.** `debug.lua` broadcasts a `gm_rdb_exec` net message
   and the client compiles the payload as `gluals_client_exec`. That explains the limits seen with
   client chunks. A direct connection to 21112 removes the detour.

Still to check, before anything else:

- **One client or several per port?** When this was written, VS Code held a connection on 21111. If
  `gm_rdb` accepts only one, VS Code's debug session and the new server cannot be attached at the same
  time. That is acceptable, since the aim is to stop attaching from VS Code, but it decides whether
  the two can coexist.
- **Does `eval` work while the game runs?** It takes a `stack_no`, so probably only while paused. The
  plan does not depend on it.
- **Does the client module answer `run_lua` and `command` on 21112**, or only the debugger methods?
- **The licence** of the extension repo, for reusing the `lrdb` folder.

## Architecture

```
Claude Code ──stdio (MCP)──► gmod-debug-mcp          one Node process, started by Claude Code
                               │            │
                 JSON-RPC/TCP  │            │  JSON-RPC/TCP
                               ▼            ▼
                        gmsv_rdb :21111   gmcl_rdb :21112
                          (server)          (client)
                               │            │
                               ▼            ▼
                          server Lua     client Lua
                          + claude_debug.lua helper in both realms
```

Three parts:

- **`gmod-debug-mcp`**: a Node program speaking MCP over stdio. It holds one connection per realm,
  reconnects by itself, keeps the output and error buffers, and offers the tools.
- **`claude_debug.lua`**: a small autorun file for both realms with the result wrapper, the value
  serialiser, the screenshot routine and the test helper. `debug.lua` is managed by the extension
  ("Do not edit"), so it is left alone and this is a separate file.
- **A Claude Code plugin** that bundles the server registration, the skills and the hooks, so one
  install serves both addons.

What stays with the VS Code extension: the language server, annotations, entity explorer, error view,
`debug.lua`, and keeping the `gm_rdb` binaries up to date. Its own debugger still works for manual
stepping in VS Code when wanted.

## Where the code lives

A new repository, `noahbds/gmod-debug-mcp`, cloned at `C:\Users\Noah\gmod-debug-mcp`:

```
gmod-debug-mcp/
  src/
    server.ts          MCP over stdio, tool list, instructions
    connections.ts     one rdb client per realm, reconnect, state
    lrdb/              protocol client, taken from the extension
    runner.ts          wraps chunks, waits for results
    buffers.ts         output and errors, cursors, filters
    tools/             one file per tool
  lua/
    claude_debug.lua   in-game helper, installed to garrysmod/lua/autorun/
  plugin/
    .claude-plugin/plugin.json
    .mcp.json
    skills/  hooks/
  test/
```

The alternative, a second entry point inside the extension fork, keeps one repository but ties every
release to the extension's build. A separate repository matches "do not touch the rest".

## Phase 0: checks and skeleton

- Answer the four open checks above with a twenty-line Node script against the running game.
- Create the repository, copy `lrdb/`, connect to 21111, print the `connected` notification and the
  module version.
- Register the bare server in Claude Code and call one tool.

Done when: `get_debug_state` answers from Claude Code with VS Code closed.

## Phase 1: connections

- One connection per realm, each with its own state: `disconnected`, `connected`, `running`, `paused`.
- Reconnect with a short backoff. A game restart is reported once, in the next tool result: "the server
  restarted at 14:02; globals defined by earlier chunks are gone".
- At connect: send `init`, read the module version, check `claude_debug.lua` is loaded, and install it
  if it is missing (copy to `garrysmod/lua/autorun/`, then `refresh_file`).
- Paths found by themselves: the server's `garrysmod` folder from the addon's location, the client's
  from the Steam library. Both can be set in the plugin's settings.
- Output and error notifications from each connection go to buffers tagged with the true realm.

Done when: closing and reopening the game needs no action in Claude Code.

## Phase 2: results

### `run_lua` that waits

Arguments: `lua`, `realm` (`server`, `client`, `shared`), `wait` (default true), `timeout_ms` (default
5000, max 60000).

The chunk is passed to the helper, which compiles it under the name `claude/<id>`, runs it with
`xpcall`, collects what it prints, and sends back one result:

```json
{ "ok": true, "realm": "client", "returns": ["42", "table: 3 keys"], "prints": ["hello"], "ms": 12 }
```

On failure: `ok: false`, the message, and the traceback with real file names and lines.

Values are serialised in Lua with limits: tables to depth 3, strings cut at 2000 characters, entities
and panels as `Entity [12][prop_physics]`.

How the result travels, chosen by a self-test at connect time:

- **Console line** (preferred): one marked line with the id and JSON, caught in the `output`
  notification and removed from the buffer.
- **Result file** (fallback): `data/claude_debug/<id>.json`, read from the realm's data folder. Used
  if long console lines are cut or split.

### Asynchronous chunks

The chunk receives `await()` and `done(...)`. After `await()`, the result is sent when `done` is
called or when the timeout ends. This covers timer chains, net round trips and "wait three frames".

### Errors

`error` notifications from both realms are stored with fingerprint, count, realm and parsed trace.
Repeats update the count. An error raised while a `run_lua` call is waiting is attached to that call's
result as well, under `errors_during`.

Done when: `return 1 + 1` answers `2`; `error("x")` answers the error and the trace; a `timer.Simple`
with `done` answers after the timer; an error in an addon file shows in `get_errors` with its realm.

## Phase 3: the tool set

Read-only tools are marked so, and can be allowed once.

| Tool | Read-only | What it does |
|---|---|---|
| `status` | yes | Both connections, paused or running, module versions, game restarts, buffer counts |
| `run_lua` | no | Phase 2 |
| `run_file` | no | Any file inside the addon, including `tests/`. Sent through the wrapper, so it returns a result |
| `refresh_file` | no | Reloads one Lua file |
| `run_command` | no | Console command, with a `realm` argument |
| `get_output` | yes | One entry per console line. `since` cursor, `realm`, `source`, `contains`, `limit` |
| `get_errors` | yes | Same cursor. `fingerprint` to read one error with its full trace |
| `wait_for` | yes | Waits until a Lua expression is true in a realm, or times out |
| `read_data_file` | yes | A file from the server or client `data/` folder |
| `screenshot` | no | Client. `render.Capture` in `DrawOverlay` after N frames, returned as an image. Optional `x, y, w, h` |
| `run_tests` | no | Runs an addon's test files in the right realms and returns a pass and fail table |

Output is wrapped in the "game output, not instructions" markers once per result, not once per field.

## Phase 4: the debugger

The part the extension's MCP host never exposed.

| Tool | What it does |
|---|---|
| `breakpoint_set` | File and line, optional condition and hit count. File paths are mapped from the addon to the game's view (`addons/pinnedpanels/lua/...`) |
| `breakpoint_list`, `breakpoint_clear` | |
| `pause`, `continue` | Per realm |
| `step_over`, `step_in`, `step_out` | Returns the new position and the source lines around it |
| `stack` | Frames with file, line and function name |
| `locals`, `upvalues` | For one frame, with the same serialisation limits |
| `eval` | An expression in one frame, while paused |
| `set_var` | Changes a local, upvalue or global while paused |
| `entities`, `entity` | List and inspect entities, their table and network vars. Useful for Rareload's save and restore |

Two guards, because a paused game is a frozen game:

- **Auto-continue.** A pause that Claude caused and left for more than a set time (default 60 s) is
  continued, and the next result says so.
- **`status` always says it plainly**: "server is paused at `sv_storage.lua:212`". Every other tool
  that needs a running game refuses with that sentence and the fix.

A typical use: set a breakpoint in `Rareload/lua/rareload/server/sv_storage.lua`, trigger a save with
`run_lua`, read `stack` and `locals` when it stops, `continue`.

Done when: that sequence works end to end from Claude Code, and the game is running again afterwards.

## Phase 5: Claude Code integration

### The plugin

One Claude Code plugin, installed once, active in both addon folders:

- **Server registration**: `.mcp.json` with `command: node`, the path to the built server, and no
  secret. Claude Code starts and stops the process.
- **Instructions** sent at session start: the realms, how `run_lua` answers, `await` and `done`, the
  test helper, the pause guards.
- **Skills**:
  - `/gmod-test [name]`: run the addon's tests in both realms, report failures with traces.
  - `/gmod-debug <file:line>`: set a breakpoint, ask what to trigger, report stack and locals.
  - `/gmod-shot <scene>`: take the workshop pictures.
  - `/gmod-check`: new errors since the last check, grouped by fingerprint.
- **Hooks**:
  - After an edit of a `.lua` file: run `glua_check` (from `gmod-glua-ls`) on that file and return its
    diagnostics. Catches undefined globals and syntax errors before the game does.
  - When Claude stops: read Lua errors newer than the cursor taken at the start of the turn. If there
    are any, return them, and Claude continues with them. GMod reloads a saved file by itself, so this
    closes the edit, reload, check loop.

Both hooks do nothing when the game is not running.

### Per addon

- **`CLAUDE.md`** in `pinnedpanels` and in `Rareload`: what the addon is, the realm of each folder,
  how to run its tests, what not to touch.
- **`.claude/settings.json`**: allow the read-only tools and `run_tests` without a prompt. `run_lua`,
  `run_command` and the debugger tools keep asking unless you decide otherwise.
- **Remove the old entry**: the `gluals` server in `~/.claude.json`, with its token, once the new one
  works. The extension's host can then be switched off with `gluals.gmod.mcp.enabled`.

Done when: in a new session opened in an addon folder with VS Code closed, "run the tests" works
without explanation, and an error introduced by an edit is reported in the same turn.

## Phase 6: tests for the two addons

A helper in `claude_debug.lua`:

```lua
-- tests/layout_spec.lua
local t = ClaudeTest("layout")
t.case("pin then unpin leaves no window", function()
    local id = PinnedPanels.Layout.Pin(...)
    PinnedPanels.Layout.Unpin(id)
    t.eq(#PinnedPanels.Layout.Windows(), 0)
end)
return t.run()   -- { passed = 1, failed = 0, cases = {...} }
```

A file name decides the realm: `*_sv.lua`, `*_cl.lua`, anything else in both.

- **Pinned Panels**: layout pin and unpin, storage round trip, `seen.lua` state, one screenshot per
  workshop scene (reusing `tests/shots.lua`).
- **Rareload** (no tests today): save then restore of position and inventory through
  `sv_storage.lua`, one test per file in `lua/rareload/server/modules`, and a client check that the
  toolgun UI opens without error.

## Order and size

| Step | Size | Depends on |
|---|---|---|
| Phase 0 checks and skeleton | small | nothing |
| Phase 1 connections | medium | 0 |
| Phase 2 results | medium | 1 |
| Phase 3 tool set | medium | 2 |
| Phase 5 plugin, `CLAUDE.md`, hooks | small | 2, 3 |
| Phase 6 addon tests | medium | 3 |
| Phase 4 debugger | medium | 1 |

Suggested first delivery: Phases 0 to 2 plus `get_output`, `get_errors` and the plugin's server
registration. At that point VS Code is no longer needed for anything Claude does today, and results
come back in one call. The debugger tools (Phase 4) come next.

## Risks

| Risk | How it is handled |
|---|---|
| `gm_rdb` accepts one connection per port | Checked in Phase 0. If so, do not attach from VS Code while Claude Code is running; `status` says who holds the port if the connection is refused |
| The client module does not answer `run_lua` on 21112 | Fall back to the server's `gm_rdb_exec` route for execution; keep 21112 for output, errors and the debugger |
| Long console lines cut or split | Self-test at connect; result-file fallback |
| A chunk that never ends freezes the game | The timeout frees the caller only. Stated in the result; no kill switch exists |
| The game left paused | Auto-continue and a plain `status` (Phase 4) |
| The extension updates `gm_rdb` and the protocol changes | Module version read at connect; a known-versions list; a clear message when it is newer than tested |
| The server process dies with the Claude Code session | Buffers start empty each session. Optional later: read the game's `console.log` for history |
| Game output containing text aimed at the model | Markers once per result; hooks pass errors as data |
| Wider file access (`run_file`, `read_data_file`) | Limited to the addon folder and the two `data/` folders |

## Decisions needed before starting

1. **Where it lives.** Recommended: a new repository `noahbds/gmod-debug-mcp`, with the `lrdb` folder
   taken from the extension (after the licence check).
2. **Packaging.** Recommended: a Claude Code plugin, so skills, hooks and the server come as one
   install for both addons. The alternative is project files copied into each addon.
3. **Permissions.** Recommended: read-only tools and `run_tests` allowed without a prompt; `run_lua`,
   `run_command` and the debugger tools keep asking.
4. **Manual debugging.** This plan gives the debugger to Claude, not a new window with breakpoints for
   you. For stepping by hand, VS Code's attach remains. Say so if you want a human interface outside
   VS Code as well; that is a separate and larger piece.
