# Zwei

Zwei is a keyboard launcher for macOS 26. A Rust engine embeds Lua 5.4. A Swift app (AppKit and SwiftUI with Liquid Glass) draws the UI. Lua packages provide launcher commands, views and workflows. This file is for agents working on Zwei itself. For writing plugins, read `editors/claude/AGENTS.md`, which ships to users as `~/.config/zwei/AGENTS.md`.

## Map

| Path | What |
| - | - |
| `crates/zwei-core/src/lib.rs` | `Core`: boot, reload, pump, `call(method, args)` dispatch, draw |
| `crates/zwei-core/src/api.rs` | `_zwei_native`, the natives behind the Lua library |
| `crates/zwei-core/src/engine/` | Sources, item index and views. `query.rs` loads sources, `policy.rs` resolves search rules, `rank.rs` ranks matches and `response.rs` writes result rows |
| `crates/zwei-core/src/options.rs` | Options resolve in order from code, the settings block in init.lua, the theme and defaults. `options/value.rs` converts values and `options/block.rs` edits the settings block |
| `crates/zwei-core/src/flow.rs` | Workflow files: parse and render graphs, preserve layout, and recognize computed settings that require editing Lua |
| `crates/zwei-core/src/packages.rs` | Installed packages under `<data>/plugins` (git or linked folder) |
| `crates/zwei-core/src/runtime.rs` | Embedded Lua, the module searcher, and type and guide materialisation at boot |
| `crates/zwei-core/src/runtime/agents.rs` | Agent guide in the config dir, `llms.txt`, LuaLS annotation search |
| `crates/zwei-core/src/ipc.rs` | Unix socket `<data>/zwei.sock`, newline-delimited JSON `{method, args}` |
| `crates/zwei-core/src/ffi.rs` | C ABI for the Swift app (main thread only) |
| `crates/zwei-core/src/{state,index,apps,sqlite,writer,paths,…}.rs` | Engine state, file index, app list, read-only snapshots of other apps' databases, the ordered background writer (`writer::sync` before exit), path helpers |
| `crates/zwei-core/examples/bench.rs` | Query latency benchmark |
| `crates/zwei-core/build.rs` | Embeds `lua/**` (`FILES`) and `editors/**` (`EDITORS`) into the binary |
| `crates/zwei-cli/src/main.rs` | The `zwei` CLI. It talks to the app over IPC, or boots a headless `Core` |
| `crates/zwei-cli/src/help.rs` | Help text and topic resolution shared by the CLI and MCP |
| `crates/zwei-cli/src/editor/command.rs` | Editor installation and removal. `editor.rs` handles editor-specific configuration |
| `crates/zwei-cli/src/engine.rs` | IPC to the running app, else a headless `Core` (shared by the CLI and MCP) |
| `crates/zwei-cli/src/install.rs` | Installing, updating and uninstalling the app |
| `crates/zwei-cli/src/mcp.rs` | `zwei mcp` (stdio MCP server) and MCP registration for `zwei editor install` |
| `app/Sources/Zwei/` | Swift app, launcher, canvas and FFI bridge. See `Host/` for calls from Lua and `Settings/`, `Switcher/`, `Syntax/` and `Workflows/` for the respective features |
| `lua/zwei/` | Lua library: `init.lua` (the `zwei` table, lazy modules), `pkg.lua`, `launcher.lua`, `view.lua`, `ui.lua`, `flow.lua`, `task.lua`, `kit/` |
| `lua/zwei/flow/` | Workflow blocks grouped by feature in `blocks/`, the editor catalog, expressions, schedules and value conversions. `flow.lua` runs the graph |
| `lua/zwei/builtin/<name>/` | Builtin packages, each an `init.lua` returning a package spec |
| `lua/zwei/builtin/agents/` | Everything AI in the GUI: harness detection and launch, skill and MCP setup (via `zwei editor install`), and `ax` sessions, usage, runs and the menu bar item |
| `lua/zwei/builtin/develop/` | Code folders: config, packages, builtin source, `New Package…`, and "Open in ▸" (editors plus `agents.menu`) |
| `lua/zwei/builtin/browsers/` | Tabs, history, bookmarks and actions across every browser kit |
| `lua/zwei/kit/` | One file per app kit. `kit/browser.lua` holds the shared Chromium, WebKit and Gecko builders. `zwei.kit.types()` generates `help/types/kit.luadoc` from the kits and `help/kit-header.luadoc` |
| `lua/zwei/game/`, `lua/zwei/builtin/games/` | The `zwei.game` engine and the builtin games (`chesscore.lua` is the chess rules and search) |
| `lua/zwei/time/zone.lua` | `zwei.time.zone`: city and time-zone table, and the TZif reader |
| `lua/zwei/nl.lua` | Natural-language slots and intents used by `builtin/nl` |
| `lua/zwei/help/` | Help pages; `12-api` and `13-kits` are generated from the types |
| `lua/zwei/url.lua` | `zwei://` links: `help` opens directly, `run` and package routes always ask first |
| `lua/zwei/scaffold.lua` | Template for `zwei pkg new` (`{name}`, `{title}`) |
| `lua/zwei/help/types/` | LuaLS reference sources. The build embeds each `.luadoc` as `types/<name>.lua` for Help, editors and MCP. `zwei.flow.types()` generates `zwei/flow.luadoc` |
| `editors/` | nvim, vscode, zed and claude (agent guide, skill) files, installed by `zwei editor install` |
| `scripts/dev` | The developer script for `build`, `check`, `lint`, `bundle` (`dist/Zwei.app`, CLI at `Contents/Helpers/zwei`), `release`, `site`, `dmg`, `notices` |
| `site/` | Download site (PHP) and `install.sh`, the installer, updater and uninstaller for source builds |

## Data flow

- The Swift host calls `Core` through `ffi.rs`. Lua reaches the host through `_zwei_native.host(op, args)`, which `HostOps.swift` handles.
- The CLI and IPC go through `Core::call`. Methods the engine doesn't handle fall through to Lua `zwei._rpc[method]` (or `zwei._deferred` for async replies).
- Boot runs `runtime::install`, `api::install`, `canvas::install`, `require "zwei"`, then `zwei._boot()`. That loads builtins, installed packages and `init.lua`, then materialises types.

## Build and verify

```sh
scripts/dev build     # cargo and swift release builds
scripts/dev fmt       # format Rust, Swift and Lua (brew install stylua)
scripts/dev fmt --check
scripts/dev check     # lint, clippy, Rust tests, scratch engine checks, Swift build
scripts/dev lint      # luac -p on lua/**, sh -n on scripts
scripts/dev bundle    # dist/Zwei.app; --install installs it
scripts/dev site      # upload dist/zwei-site.zip and extract it in the domain's document root
```

`scripts/dev` with no task lists the rest (`release`, `dmg`, `notices`). `scripts/bundle.sh` is a one-line shim for 0.1.0 installers building newer tags. `site/install.sh` calls `scripts/dev bundle`, or `scripts/bundle.sh` for tags before 0.1.1. CI runs `scripts/dev fmt --check` and `scripts/dev check`, including scratch engine checks for the calculator, generated types and workflow templates.

- Run against a scratch engine: `ZWEI_CONFIG_DIR=/tmp/z/config ZWEI_DATA_DIR=/tmp/z/data target/release/zwei <cmd>`. With no app on that socket, the CLI boots headless.
- `ZWEI_RUNTIME=$PWD/lua` loads the Lua runtime from disk instead of the embedded copy, so Lua changes need no rebuild.
- Smoke check:
  - `zwei reload` (exit 1 on script errors)
  - `zwei eval '<lua>'`, `zwei query <text>`, `zwei doctor`
  - `zwei flow check <file>`
- MCP check: pipe JSON-RPC lines into `zwei mcp`: `initialize`, `tools/list`, then `tools/call` for `eval`.
- Never point a scratch run at the real `~/.config/zwei` or `~/.local/share/zwei`. To test `zwei editor install`, set `HOME` to a scratch dir and unset `CLAUDE_CONFIG_DIR` and `CODEX_HOME`, which point outside it.

## Code style

- Keep code terse: short names, small functions, no ceremony. Lua uses `local x <const> = …`.
- Keep source free of comments. Put documentation in `lua/zwei/help/`. Preserve tool directives, type annotations, settings markers and workflow layout data.
- Don't add docs files, READMEs or changelogs unless asked. Don't add dependencies without need; `serde_json`, `mlua` and `clap` are there.
- User-facing text is plain and short. Errors say what to do.
- Update `lua/zwei/*.lua` and `lua/zwei/help/types/*.luadoc` together. The annotations feed Help, completion, `llms.txt` and MCP `types_search`. Update `editors/claude/AGENTS.md` when the API shape changes.
- Keep the plugin guide under about 400 lines and derive it from the code and types.
