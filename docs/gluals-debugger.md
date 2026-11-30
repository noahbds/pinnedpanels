# How the GMod debugger (gluals MCP) works

Written 2026-10-12 from two sources: reading the installed extension's compiled code, and several
sessions of using it to test Pinned Panels and Rareload. Where something was only observed and not read
in the code, it says so.

## The pieces

```
Claude  ──HTTP + bearer token──►  MCP host            (inside the VS Code extension, 127.0.0.1:52000)
                                     │ executeControlCommand
                                     ▼
                                  debug session        (VS Code debug adapter, type "gluals_gmod")
                                     │ JSON-RPC over TCP
                                     ▼
                                  gm_rdb module        (gmsv_rdb in the server, port 21111;
                                     │                  gmcl_rdb in the client, port 21112)
                                     ▼
                                  the game's Lua state
```

- **Extension**: "Garry's Mod Language Server" by Pollux, `pollux.gmod-glua-ls` 1.2.1, installed at
  `~/.vscode/extensions/pollux.gmod-glua-ls-1.2.1-win32-x64`. Source: `github.com/Pollux12/vscode-gmod-glua-ls`,
  site `gluals.arnux.net`. Only compiled JavaScript is installed (`out/`), no TypeScript.
- **Game module**: `gm_rdb` (`github.com/Pollux12/gm_rdb`), a binary module. Installed here as
  `gmod_server/garrysmod/lua/bin/gmsv_rdb_win64.dll` (server) and
  `GarrysMod/garrysmod/lua/bin/gmcl_rdb_win64.dll` (client). The extension can update it by itself
  (`gluals.gmod.debugger.autoUpdateRdb`).
- **Debug sessions**: two debugger types. `gluals_gmod` attaches to the server (SRCDS) on port 21111;
  `gluals_gmod_client` attaches to the client on port 21112. The session the MCP host uses here is
  "[SERVER] Attach to SRCDS".
- **MCP host**: a small HTTP server inside the extension. Configured in `~/.claude.json` as
  `mcpServers.gluals` = `{ type: "http", url: "http://127.0.0.1:52000/mcp", headers: { Authorization } }`.

## Files in the extension worth reading

| File (under `out/`) | What it is |
|---|---|
| `gmodMcpHost.js` (890 lines) | The MCP host: HTTP routes, auth, rate limit, the tool list, the buffers |
| `debugger/gmod_debugger/GmodDebugControlService.js` | Turns a command (`runLua`, `runFile`, `runCommand`…) into a call on the transport, with checks |
| `debugger/gmod_debugger/GmodDebugSession.js` (1489 lines) | The server debug adapter: breakpoints, stack, variables, and the notifications from the game |
| `debugger/gmod_debugger/GmodClientDebugSession.js` | The same for the client session |
| `debugger/gmod_debugger/lrdb/Client.js` | The JSON-RPC client that talks to `gm_rdb` (every method the module answers) |
| `extension.js` | Wires the pieces: starts the host, routes debug events to the buffers |
| `tools/gmod*Tool.js` | The same seven tools offered to VS Code's own language-model tools |

## The MCP host

- Routes: `GET /health`; `POST /mcp` (or `/`) for MCP JSON-RPC (`initialize`, `tools/list`,
  `tools/call`); `POST /tool` for a plain call. Server name `gluals-gmod-mcp`.
- Loopback only, `Authorization: Bearer <token>`, compared in constant time. The token is generated
  unless `gluals.gmod.mcp.authToken` is set. Port is random unless `gluals.gmod.mcp.port` is set.
- Rate limit: 60 requests a minute per client address (`gluals.gmod.mcp.rateLimitPerMinute`).
- Request body limit: 64 KB. A long script has to be read from a file by a short chunk.
- Everything that comes back from the game is wrapped in
  `[BEGIN GAME SERVER OUTPUT - …]` … `[END GAME SERVER OUTPUT]` and cut at 8000 characters per string.
  The wrapping is applied to every string field, including ids and metadata, which makes results very long.
- Commands in VS Code: `gluals.gmod.mcp.startHost`, `stopHost`, `restartHost`, `healthCheck`.
  Restarting the host does not restart the game.

### The seven tools

| Tool | Arguments | What it really does |
|---|---|---|
| `run_lua` | `lua` or `chunk`, `realm` (`server`, `client`, `shared`; default: the session's realm) | Sends the chunk to the module. Returns as soon as it is **dispatched**: no return value, no error, no output |
| `run_file` | `path` or `file`, `realm` | Resolves the path, requires it to exist on disk and to be **inside a `lua/` directory**, then asks the module to run that relative path |
| `run_command` | `command` | Sends a console command to the server |
| `get_output` | `limit` (default 50, max 200) | The last entries of the host's output buffer |
| `get_errors` | `limit` (default 50, max 200) | The last entries of the host's error buffer |
| `get_debug_state` | none | Session id, name, type, realm, `serverState`, host health, buffer counts |
| `list_realms` | none | `server`, `client`, `shared` and the current one |

`run_lua`, `run_file` and `run_command` answer `E_DEBUG_SESSION_MISSING` (409) when no debug session
is attached. A command the backend refuses comes back as `E_BACKEND_REJECTED` (422).

## What the module can do that the MCP host does not expose

`lrdb/Client.js` lists every JSON-RPC method `gm_rdb` answers. Only three are reachable through MCP
(`run_lua`, `run_file`, `command`). The rest exist and work in VS Code:

- Execution control: `init`, `step`, `step_in`, `step_out`, `continue`, `pause`, `pause_now`
- Breakpoints: `add_breakpoint`, `get_breakpoints`, `clear_breakpoints`
- Inspection: `get_stacktrace`, `get_local_variable`, `get_upvalues`, `get_global`, **`eval`**, `set_var`
- Files: `refresh_file`
- Entities: `get_entities`, `get_entity`, `get_entity_table`, `get_entity_network_vars`,
  `set_entity_network_var`, `set_entity_table_value`, `set_entity_property`

Notifications the module sends: `paused`, `running`, `exit`, `connected`, `output`, `error`.
Requests time out after 8 seconds.

## The limits met while using it

These are the things that cost time in practice, and so the natural places to upgrade.

1. **`run_lua` returns nothing.** The result is "Lua chunk dispatched". A value, a print or an error
   from the chunk never comes back. Every test therefore writes its result with `file.Write` and the
   file is read from disk afterwards. The module has an `eval` method that returns a value, but it is
   not exposed.
2. **`get_errors` does not show the game's Lua errors.** Read in the code: the `error` notification
   from the game becomes a `gmod.error` event, which `extension.js` puts in the VS Code error view and
   in the VS Code tool buffer (`gmodToolErrorEntries`), but **never passes to the MCP host**. The host's
   error buffer only receives rejected control commands and backend errors. `gmod.output` and
   `gmod.controlResult` are passed to the host; `gmod.error` is the one that is missing.
3. **Client output is not captured.** `get_output` holds the server console (the session is the
   server's) and one "command=runLua …" entry per call. A `print` in the client realm never showed up.
4. **`get_output` is noisy.** One entry per printed argument and one per control command, each field
   wrapped in the begin/end markers. A `limit` of 2 to 4 is the most that is readable.
5. **Client realm goes through the server.** Observed, not read: a client chunk's error names the chunk
   `gluals_client_exec`, and client chunks cannot read files that only exist on the server. Client
   chunks do run while the game window is unfocused, slowly.
6. **`run_file` is strict.** Only files under a `lua/` directory, so a test in `tests/` is refused.
   The workaround is `RunString(file.Read("addons/<addon>/tests/x.lua", "GAME"), "tests/x.lua")`.
7. **`run_command` only reaches the server console**, and on some days failed outright ("Backend
   rejected" / "unrecognized request", seen 2026-10-10). Client console commands go through
   `run_lua` with `RunConsoleCommand`, which the game blocks for some commands (`net_graph`,
   sometimes `gmod_language`).
8. **No way to wait.** Nothing tells the caller that a chunk finished or that a timer chain ended.
   The caller polls a result file with a shell loop.
9. **No screenshots.** They are made in Lua with `render.Capture` inside a `DrawOverlay` hook and
   written to the data folder.
10. **No file access to the game's data folders.** Results are read from two hard-coded paths: the
    server's `gmod_server/garrysmod/data/` and the client's `GarrysMod/garrysmod/data/`.
11. **The debug session can be paused.** `get_debug_state` showed `serverState: "stopped"` while the
    game kept running; what that field means for dispatch was not looked into.
12. **A dropped session loses nothing in the game but everything in between**: after "GMod MCP host
    restarted" the token and port are the same here, but if the game restarted, globals defined by
    earlier chunks are gone.

## Ideas that follow from the list

Not built, only what the code suggests is cheap:

- Forward `gmod.error` to `gmodMcpHost` (one call in `extension.js`, next to the one for
  `gmod.output`): `get_errors` would then show real Lua errors with their fingerprint and count.
- Expose `eval` as a tool, or make `run_lua` wait for a result: wrap the chunk so that its return
  values and its error are sent back, and return them in the tool result.
- Expose the client session (port 21112) to the host, so client output and client errors are captured
  and client chunks do not go through the server.
- A `read_data_file` tool (server and client data folders), and a `wait_for_file` or
  `run_lua_and_wait` tool, to replace the file polling.
- A `screenshot` tool that does the `render.Capture` in `DrawOverlay` and returns the image.
- A quieter `get_output`: one entry per line, markers once per result, a `since` cursor and a
  `realm`/`source` filter.
- Expose the entity methods and breakpoints/stack if stepping through code from Claude is wanted.

## How it is used today (the working recipe)

```lua
-- client or server chunk, sent with run_lua
local ok, err = pcall(function()
    -- the test
    file.Write("mytest/result.txt", "what was found")
end)
if not ok then file.Write("mytest/result.txt", "ERR " .. tostring(err)) end
```

Then, from the shell, wait for the file and read it:

```bash
f="/c/Program Files (x86)/Steam/steamapps/common/GarrysMod/garrysmod/data/mytest/result.txt"
until [ -f "$f" ]; do sleep 2; done; cat "$f"
```

Delete the result file before each run, or the previous run's file ends the wait at once.
