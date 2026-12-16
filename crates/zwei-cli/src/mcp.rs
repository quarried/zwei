use crate::engine::Engine;
use serde_json::{json, Map, Value as JV};
use std::io::{BufRead, Read, Write};
use std::path::{Component, Path, PathBuf};
use std::sync::{
    atomic::{AtomicBool, Ordering},
    Arc, Weak,
};
use std::time::{Duration, Instant};
use zwei_core::{flow, packages, paths::Paths, runtime, Client};

const VERSIONS: &[&str] = &[
    "2026-07-28",
    "2025-11-25",
    "2025-06-18",
    "2025-03-26",
    "2024-11-05",
];
const LEGACY: &str = "2025-11-25";
const VKEY: &str = "io.modelcontextprotocol/protocolVersion";

const INSTRUCTIONS: &str = "Zwei is a macOS launcher scripted in Lua 5.4. Before writing code, read the guide \
(`guide` tool or zwei://guide) and look functions up with `types_search`; don't guess signatures. Loop: pkg_new -> \
edit files -> reload -> problems -> eval/query/run -> log. Workflows: flow_fmt -> flow_check -> flow_run or flow_trace. \
Each tool says whether it changes state. When the Zwei app isn't running, calls go to a headless engine on the same \
files, where UI, windows and hotkeys do nothing.";

type R = Result<JV, String>;

struct Srv {
    e: Engine,
}

impl std::ops::Deref for Srv {
    type Target = Engine;
    fn deref(&self) -> &Engine {
        &self.e
    }
}

impl std::ops::DerefMut for Srv {
    fn deref_mut(&mut self) -> &mut Engine {
        &mut self.e
    }
}

fn walk(dir: &Path, depth: usize, out: &mut Vec<PathBuf>) {
    let Ok(rd) = std::fs::read_dir(dir) else {
        return;
    };
    let mut list: Vec<PathBuf> = rd.flatten().map(|e| e.path()).collect();
    list.sort();
    for p in list {
        if p.file_name()
            .is_some_and(|n| n.to_string_lossy().starts_with('.'))
        {
            continue;
        }
        if p.is_dir() {
            if depth > 0 {
                walk(&p, depth - 1, out);
            }
        } else {
            out.push(p);
        }
    }
}

fn is_text(p: &Path) -> bool {
    matches!(
        p.extension().and_then(|e| e.to_str()),
        Some("lua" | "md" | "json" | "txt" | "toml")
    )
}

fn lua_str(s: &str) -> String {
    let mut eq = String::new();
    let tail = format!("{s}]");
    while tail.contains(&format!("]{eq}]")) {
        eq.push('=');
    }
    format!("[{eq}[\n{s}]{eq}]")
}

fn safe(rel: &str) -> bool {
    !rel.is_empty()
        && Path::new(rel)
            .components()
            .all(|c| matches!(c, Component::Normal(_)))
}

fn pretty(v: &JV) -> String {
    serde_json::to_string_pretty(v).unwrap_or_default()
}

fn arg<'a>(a: &'a JV, k: &str) -> &'a str {
    a.get(k).and_then(|v| v.as_str()).unwrap_or("")
}

fn need<'a>(a: &'a JV, k: &str) -> Result<&'a str, String> {
    Some(arg(a, k))
        .filter(|s| !s.is_empty())
        .ok_or_else(|| format!("missing `{k}`"))
}

fn num(a: &JV, k: &str, d: f64) -> f64 {
    a.get(k).and_then(|v| v.as_f64()).unwrap_or(d)
}

impl Srv {
    fn live(&self) -> bool {
        self.app_route.unwrap_or_else(|| self.running())
    }

    fn engine(&self) -> &'static str {
        if self.live() {
            "app"
        } else {
            "headless"
        }
    }

    fn call(&mut self, method: &str, args: JV) -> R {
        if self.cancelled() {
            return Err("Cancelled".into());
        }
        self.rpc(method, args)
    }

    fn settle(&self, secs: f64) {
        let end = Instant::now() + Duration::from_secs_f64(secs.clamp(0.0, 10.0));
        while !self.cancelled() && Instant::now() < end {
            let d = end
                .saturating_duration_since(Instant::now())
                .min(Duration::from_millis(25));
            if let Some(c) = self.core.as_ref().filter(|_| !self.live()) {
                c.pump_for(d)
            } else {
                std::thread::park_timeout(d)
            }
        }
    }

    fn lua_json(&mut self, code: &str) -> R {
        match self.call("eval", json!({ "code": code }))? {
            JV::String(s) => serde_json::from_str(&s).map_err(|e| format!("bad reply: {e}")),
            other => Ok(other),
        }
    }

    fn reload(&mut self) -> R {
        if self.app_route == Some(true) {
            self.app_only("reload", JV::Null)?;
        } else if self.app_route.is_none() && self.request("reload", JV::Null)?.is_some() {
            self.app_route = Some(true);
        } else {
            self.app_route = Some(false);
            self.close();
            self.headless()?;
        }
        self.problems()
    }

    fn reload_package(&mut self, pkg: &JV) -> R {
        let state = self.reload().map_err(|e| {
            format!(
                "Saved {}. Reload failed: {e}. Run `zwei reload`.",
                pkg["path"]
            )
        })?;
        let list = self.call("packages", JV::Null)?;
        crate::engine::loaded(&list, pkg["name"].as_str().unwrap_or_default())?;
        Ok(state)
    }

    fn problems(&mut self) -> R {
        let st = self.call("status", JV::Null)?;
        Ok(json!({ "engine": self.engine(), "errors": st["errors"] }))
    }

    fn flow_path(&self, p: &str) -> PathBuf {
        let p = p.trim();
        if p.starts_with(['/', '~']) {
            return zwei_core::paths::expand(p);
        }
        let name = if p.ends_with(".lua") {
            p.to_string()
        } else {
            format!("{p}.lua")
        };
        self.paths.config.join("flows").join(name)
    }

    fn flows(&self, one: &str) -> Vec<PathBuf> {
        if !one.is_empty() {
            return vec![self.flow_path(one)];
        }
        let mut out = Vec::new();
        walk(&self.paths.config.join("flows"), 0, &mut out);
        out.retain(|p| p.extension().is_some_and(|e| e == "lua"));
        out
    }

    fn type_sources(&self) -> Vec<(String, String)> {
        let mut files = runtime::type_files();
        if let Ok(s) = std::fs::read_to_string(self.paths.types.join("options.lua")) {
            files.push(("options.lua".into(), s));
        }
        files
    }
}

fn read(p: &Path) -> Result<String, String> {
    std::fs::read_to_string(p).map_err(|e| format!("{}: {e}", p.display()))
}

fn ids(g: &JV) -> Vec<(String, String)> {
    g["nodes"]
        .as_array()
        .into_iter()
        .flatten()
        .map(|n| {
            (
                n["id"].as_str().unwrap_or("?").to_string(),
                n["kind"].as_str().unwrap_or("?").to_string(),
            )
        })
        .collect()
}

const COMMANDS: &str = r#"
local out = {}
for id, e in pairs(require("zwei.pkg").commands()) do
  local it = e.item
  if Q == "" or (id .. " " .. it.title):lower():find(Q, 1, true) then
    out[#out + 1] = { id = id, title = it.title, package = e.pkg.name, subtitle = it.subtitle,
                      disabled = it.disabled or nil, view = e.spec.view ~= nil or nil }
  end
end
table.sort(out, function(a, b) return a.id < b.id end)
return #out == 0 and "[]" or zwei.json.encode(out)
"#;

const EVAL: &str = r#"
local f, e = load("return " .. SRC, "=eval")
if not f then f, e = load(SRC, "=eval") end
if not f then error(e, 0) end
local r = table.pack(xpcall(f, debug.traceback))
if not r[1] then error(r[2], 0) end
return table.unpack(r, 2, r.n)
"#;

fn bind(code: &str, vars: &[(&str, String)]) -> String {
    let mut out = String::new();
    for (k, v) in vars {
        out.push_str(&format!("local {k} = {v}\n"));
    }
    out + code
}

fn tool(name: &str, title: &str, desc: &str, props: JV, req: &[&str], ro: bool, kill: bool) -> JV {
    let external = matches!(
        name,
        "run"
            | "eval"
            | "reload"
            | "flow_run"
            | "flow_trace"
            | "flow_check"
            | "pkg_install"
            | "pkg_new"
            | "pkg_remove"
            | "pkg_enable"
            | "pkg_disable"
    );
    json!({
        "name": name, "title": title, "description": desc,
        "inputSchema": { "type": "object", "properties": props, "required": req, "additionalProperties": false },
        "annotations": { "title": title, "readOnlyHint": ro, "destructiveHint": kill || external, "idempotentHint": ro, "openWorldHint": external },
    })
}

fn check_args(schema: &JV, a: &JV) -> Result<(), String> {
    let a = a.as_object().ok_or("arguments must be an object")?;
    let props = &schema["properties"];
    for (k, v) in a.iter().filter(|(_, v)| !v.is_null()) {
        let Some(p) = props.get(k) else {
            let known: Vec<&str> = props
                .as_object()
                .into_iter()
                .flat_map(|o| o.keys().map(String::as_str))
                .collect();
            return Err(format!(
                "unknown argument `{k}`; expected {}",
                if known.is_empty() {
                    "none".into()
                } else {
                    known.join(", ")
                }
            ));
        };
        let ok = match p["type"].as_str() {
            Some("string") => v.is_string(),
            Some("number") => v.is_number(),
            Some("boolean") => v.is_boolean(),
            _ => true,
        };
        if !ok {
            return Err(format!(
                "`{k}` must be a {}",
                p["type"].as_str().unwrap_or("value")
            ));
        }
    }
    for k in schema["required"].as_array().into_iter().flatten() {
        let k = k.as_str().unwrap_or("");
        if a.get(k).is_none_or(JV::is_null) {
            return Err(format!("missing `{k}`"));
        }
    }
    Ok(())
}

fn tools() -> Vec<JV> {
    let s = |d: &str| json!({ "type": "string", "description": d });
    let n = |d: &str| json!({ "type": "number", "description": d });
    let none = json!({});
    vec![
        tool("status", "Status", "Read-only. Version, whether the app is running (otherwise a headless engine answers), source and item counts, Lua heap, host info, paths and script errors.", none.clone(), &[], true, false),
        tool("doctor", "Doctor", "Read-only. Health checks: app installed and running, CLI path, types and llms.txt written, agent guide current or edited, permissions the app reports, script errors.", none.clone(), &[], true, false),
        tool("query", "Query launcher", "Read-only. Search the launcher as if the user typed `text`. Returns ranked items with title, subtitle, badge and any disabled reason.", json!({ "text": s("search text, including prefixes such as `'` or `>`"), "limit": n("max items, default 12") }), &["text"], true, false),
        tool("commands", "List commands", "Read-only. Registered commands with id, title, package and disabled reason. `run` accepts the ids.", json!({ "filter": s("substring of id or title") }), &[], true, false),
        tool("run", "Run command", "Changes state: runs a command by id or exact title, as if the user picked it. Needs the running app; pass headless=true to run it in the headless engine (no UI).", json!({ "name": s("command id (pkg.slug) or title"), "args": { "description": "optional args passed to run(item, args)" }, "headless": { "type": "boolean" } }), &["name"], false, false),
        tool("eval", "Eval Lua", "Can change state (arbitrary Lua). Evaluates an expression or chunk in the app, or in a headless engine when the app isn't running. Returns the values (tables via zwei.inspect), or the error with a Lua traceback. Async calls need zwei.go(fn); `wait` keeps the engine running that many seconds (max 10) so tasks can finish; read their output with `log`.", json!({ "code": s("Lua expression or chunk"), "wait": n("seconds to let tasks run, default 0") }), &["code"], false, false),
        tool("config_list", "List options", "Read-only. Every option with key, value, origin (default/theme/settings/code), type and title, optionally limited to a key prefix such as `launcher.`.", json!({ "prefix": s("key prefix") }), &[], true, false),
        tool("config_get", "Get option", "Read-only. One option with its value, default, origin, type, choices and limits.", json!({ "key": s("option key, e.g. appearance.theme") }), &["key"], true, false),
        tool("config_set", "Set option", "Changes state: sets an option and saves it to the settings block in init.lua. `value` is any JSON value of the option's type. If origin is `code`, init.lua code still overrides it.", json!({ "key": s("option key"), "value": { "description": "new value (JSON)" } }), &["key", "value"], false, false),
        tool("config_unset", "Reset option", "Changes state: restores an option's default and saves.", json!({ "key": s("option key") }), &["key"], false, false),
        tool("config_schema", "Options schema", "Read-only. The settings schema (pages, groups, option definitions with types and choices). Pass a key prefix to keep it short.", json!({ "prefix": s("key prefix") }), &[], true, false),
        tool("pkg_list", "List packages", "Read-only. Builtin and installed packages: enabled, unavailable reason, command count, and for installed ones path, source and whether linked.", none.clone(), &[], true, false),
        tool("pkg_enable", "Enable package", "Changes state: enables a package (saved in packages.disabled) and reloads.", json!({ "name": s("package name") }), &["name"], false, false),
        tool("pkg_disable", "Disable package", "Changes state: disables a package (saved in packages.disabled) and reloads.", json!({ "name": s("package name") }), &["name"], false, false),
        tool("pkg_install", "Install package", "Changes state: installs a package from user/repo or a git URL, or links a local folder, then reloads. Downloads with git.", json!({ "source": s("user/repo, git URL, or folder path") }), &["source"], false, false),
        tool("pkg_new", "Scaffold package", "Changes state: creates <data>/plugins/<name>/init.lua (a package with an option and a command) plus .luarc.json, reloads, and returns the path and the file. Edit that file, then call reload.", json!({ "name": s("package name (lowercase, underscores)") }), &["name"], false, false),
        tool("pkg_remove", "Remove package", "Changes state, destructive: moves an installed package to removed-packages (a linked folder is only unlinked) and reloads.", json!({ "name": s("package name") }), &["name"], false, true),
        tool("reload", "Reload", "Changes state: reloads init.lua, packages and workflows, then returns the script errors (empty when clean).", none.clone(), &[], false, false),
        tool("log", "Read log", "Read-only. The last lines of the Zwei log (print/zwei.log output, errors, reloads).", json!({ "lines": n("default 80"), "grep": s("only lines containing this") }), &[], true, false),
        tool("problems", "Script errors", "Read-only. Script errors collected since the last reload, each as `origin: message` with a traceback.", none.clone(), &[], true, false),
        tool("flow_list", "List workflows", "Read-only. Workflow files in <config>/flows with name, path, node and wire counts.", none.clone(), &[], true, false),
        tool("flow_check", "Check workflows", "Executes the top-level Lua in each selected workflow and can change state. Check only trusted workflows. Reports Lua errors, invalid nodes or connections, and formatting problems.", json!({ "path": s("file path or name in <config>/flows; all when omitted") }), &[], false, true),
        tool("flow_fmt", "Format workflows", "Changes state unless write=false: rewrites workflow files in the canonical form the visual editor writes. With write=false, returns each file's formatted source instead.", json!({ "path": s("file path or name; all when omitted"), "write": { "type": "boolean", "description": "default true" } }), &[], false, false),
        tool("flow_run", "Run workflow", "Changes state: runs the manual starts or, if absent, every trigger of a workflow with an optional input, as if triggered, runs its actions and waits for them. Returns the result, the run error, and `running` if it did not finish within `wait`.", json!({ "path": s("file path or name"), "input": { "description": "value passed to the first nodes" }, "wait": n("most seconds to wait for it to finish, default 30") }), &["path"], false, false),
        tool("flow_trace", "Trace workflow", "Changes state (runs the workflow): runs it like flow_run and returns each node's run/done/error event with node id, kind and value. Records up to 4096 events until this run finishes or reaches `timeout` seconds.", json!({ "path": s("file path or name"), "input": { "description": "value passed to the first nodes" }, "timeout": n("seconds, default 5") }), &["path"], false, false),
        tool("types_search", "Search API", "Read-only. Searches the LuaLS annotations (zwei.lua, gfx.lua, bar.lua, kit.lua, zwei/flow.lua, zwei/designer.lua, options.lua). Returns signatures with file:line and the annotation block. Every word must match.", json!({ "query": s("e.g. `toast`, `fs read`, `Package`, `gfx text`"), "limit": n("default 10") }), &["query"], true, false),
        tool("types_read", "Read types", "Read-only. Reads a LuaLS type file (zwei.lua, gfx.lua, bar.lua, kit.lua, zwei/flow.lua, zwei/designer.lua, options.lua) or llms.txt. Without `file`, lists them.", json!({ "file": s("file name") }), &[], true, false),
        tool("guide", "Plugin guide", "Read-only. The plugin-author guide (AGENTS.md). Covers the package spec, API, mini-apps, workflows, kits, async rules, testing and conventions. `section` returns the `##` sections whose heading contains it.", json!({ "section": s("heading substring, e.g. Workflows") }), &[], true, false),
        tool("help_search", "Search help", "Read-only. Full-text search over Zwei's documentation: the Lua guide, API reference, kit and flow catalogues bundled in the app, plus the plugin guide. Returns the matching sections; every word must match.", json!({ "query": s("e.g. `menu bar`, `kit music`, `flow shell`"), "limit": n("default 5") }), &["query"], true, false),
        tool("runtime_read", "Read runtime", "Read-only. Reads the Lua runtime embedded in Zwei, including builtin packages as examples (zwei/builtin/pomodoro/init.lua) and kits (zwei/kit/init.lua). A prefix or no path lists files.", json!({ "path": s("file path or prefix") }), &[], true, false),
    ]
}

impl Srv {
    fn tool(&mut self, name: &str, a: &JV) -> Result<String, String> {
        let out: JV = match name {
            "status" => {
                let mut st = self.call("status", JV::Null)?;
                st["engine"] = json!(self.engine());
                st
            }
            "doctor" => self.doctor()?,
            "query" => {
                let limit = num(a, "limit", 12.0) as u64;
                let r = self.call("query", json!({ "text": arg(a, "text"), "limit": limit }))?;
                let items: Vec<JV> = r["items"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .map(|i| {
                        let mut o = Map::new();
                        for k in ["title", "subtitle", "badge", "section", "disabled", "id"] {
                            if let Some(v) = i.get(k).filter(|v| !v.is_null() && *v != "") {
                                o.insert(k.into(), v.clone());
                            }
                        }
                        JV::Object(o)
                    })
                    .collect();
                json!({ "engine": self.engine(), "total": r["total"], "items": items })
            }
            "commands" => {
                let q = lua_str(&arg(a, "filter").to_lowercase());
                self.lua_json(&bind(COMMANDS, &[("Q", q)]))?
            }
            "run" => {
                let n = need(a, "name")?;
                let args = json!({ "name": n, "args": a.get("args") });
                let local = a["headless"] == true;
                self.app_route = Some(!local);
                self.call("run", args)?;
                self.settle(0.3);
                json!({ "ran": n, "engine": self.engine() })
            }
            "eval" => {
                let code = need(a, "code")?;
                let src = lua_str(code);
                let v = self
                    .call("eval", json!({ "code": bind(EVAL, &[("SRC", src)]) }))
                    .map_err(|e| {
                        let e = e.strip_prefix("runtime error: ").unwrap_or(&e);
                        let cut = e
                            .find("\n\t[C]: in function 'xpcall'")
                            .or_else(|| e.find("\nstack traceback:"))
                            .unwrap_or(e.len());
                        e[..cut].to_string()
                    })?;
                let wait = num(a, "wait", 0.0);
                if wait > 0.0 {
                    self.settle(wait);
                }
                return Ok(match v {
                    JV::String(s) => s,
                    JV::Null => "nil".into(),
                    other => pretty(&other),
                });
            }
            "config_list" => {
                let schema =
                    crate::filter_schema(self.call("config.schema", JV::Null)?, arg(a, "prefix"));
                let mut rows = Vec::new();
                for page in schema["pages"].as_array().into_iter().flatten() {
                    for o in page["options"].as_array().into_iter().flatten() {
                        rows.push(json!({ "key": o["key"], "value": o["value"], "origin": o["origin"], "type": o["type"], "title": o["title"] }));
                    }
                }
                JV::Array(rows)
            }
            "config_get" => self.call("config.get", json!({ "key": need(a, "key")? }))?,
            "config_set" => {
                let v = a.get("value").cloned().ok_or("missing `value`")?;
                self.call("config.set", json!({ "key": need(a, "key")?, "value": v }))?
            }
            "config_unset" => self.call("config.unset", json!({ "key": need(a, "key")? }))?,
            "config_schema" => {
                crate::filter_schema(self.call("config.schema", JV::Null)?, arg(a, "prefix"))
            }
            "pkg_list" => {
                let mut list = self.call("packages", JV::Null)?;
                let disk = packages::list(&self.paths);
                for p in list.as_array_mut().into_iter().flatten() {
                    let installed = p["install_name"]
                        .as_str()
                        .unwrap_or_else(|| p["name"].as_str().unwrap_or_default());
                    if let Some(d) = disk
                        .as_array()
                        .into_iter()
                        .flatten()
                        .find(|d| d["name"] == installed)
                    {
                        for k in ["path", "source", "rev", "linked"] {
                            p[k] = d[k].clone();
                        }
                    }
                }
                list
            }
            "pkg_enable" | "pkg_disable" => {
                let m = if name == "pkg_enable" {
                    "packages.enable"
                } else {
                    "packages.disable"
                };
                let r = self.call(m, json!({ "name": need(a, "name")? }))?;
                if !self.live() {
                    self.close();
                }
                json!({ "result": r, "reload": self.problems()? })
            }
            "pkg_install" => {
                let r = packages::install(&self.paths, need(a, "source")?)?;
                json!({ "installed": r, "reload": self.reload_package(&r)? })
            }
            "pkg_remove" => {
                let name = need(a, "name")?;
                let catalog = if packages::is_installed(&self.paths, name)? {
                    JV::Null
                } else {
                    self.call("packages", JV::Null)?
                };
                let id = packages::installed_alias(&catalog, name).unwrap_or(name);
                let r = packages::remove(&self.paths, id)?;
                json!({ "removed": r, "reload": self.reload().map_err(|e|format!("Removed {r}. Run `zwei reload`: {e}"))? })
            }
            "pkg_new" => {
                runtime::materialize(&self.paths, "");
                let r = packages::scaffold(&self.paths, need(a, "name")?)?;
                let dir = PathBuf::from(r["path"].as_str().unwrap_or(""));
                let init = read(&dir.join("init.lua"))?;
                let rl = self.reload_package(&r)?;
                return Ok(format!(
                    "Created {}\nreload: {}\n\n--- init.lua ---\n{init}",
                    dir.join("init.lua").display(),
                    pretty(&rl)
                ));
            }
            "reload" => self.reload()?,
            "log" => return self.log(a),
            "problems" => self.problems()?,
            "flow_list" => {
                let rows: Vec<JV> = self
                    .flows("")
                    .iter()
                    .map(|p| {
                        let g = flow::parse(&std::fs::read_to_string(p).unwrap_or_default());
                        json!({
                            "path": p, "name": g["meta"]["name"],
                            "nodes": g["nodes"].as_array().map_or(0, |a| a.len()),
                            "wires": g["wires"].as_array().map_or(0, |a| a.len()),
                        })
                    })
                    .collect();
                JV::Array(rows)
            }
            "flow_check" => {
                let mut rows = Vec::new();
                for p in self.flows(arg(a, "path")) {
                    if self.cancelled() {
                        return Err("Cancelled".into());
                    }
                    rows.push(crate::flow_check(
                        self,
                        &p,
                        &read(&p)?,
                        "the `flow_fmt` tool",
                    )?);
                }
                JV::Array(rows)
            }
            "flow_fmt" => {
                let write = a.get("write") != Some(&JV::Bool(false));
                let mut rows = Vec::new();
                for p in self.flows(arg(a, "path")) {
                    let src = read(&p)?;
                    let out =
                        flow::format(&src).map_err(|err| format!("{}: {err}", p.display()))?;
                    if !write {
                        rows.push(json!({ "path": p, "source": out }));
                        continue;
                    }
                    let changed = out != src;
                    if changed {
                        zwei_core::writer::atomic(&p, out.as_bytes()).map_err(|e| e.to_string())?;
                    }
                    rows.push(json!({ "path": p, "changed": changed }));
                }
                JV::Array(rows)
            }
            "flow_run" | "flow_trace" => self.run_flow(a, name == "flow_trace")?,
            "types_search" => {
                let all = runtime::entries(&self.type_sources());
                let hits = runtime::search(&all, need(a, "query")?, num(a, "limit", 10.0) as usize);
                if hits.is_empty() {
                    return Ok("no matches; try one word, e.g. a function or class name".into());
                }
                let mut out = String::new();
                for e in hits {
                    out.push_str(&format!("{}\n  {}:{}\n", e.sig, e.file, e.line));
                    for d in e.doc.iter().take(30) {
                        out.push_str(&format!("  {d}\n"));
                    }
                    out.push('\n');
                }
                return Ok(out);
            }
            "types_read" => {
                let f = arg(a, "file");
                if f == "llms.txt" {
                    return Ok(runtime::llms());
                }
                let files = self.type_sources();
                if let Some((_, s)) = files
                    .iter()
                    .find(|(n, _)| n == f || n.ends_with(&format!("/{f}")))
                {
                    return Ok(s.clone());
                }
                let mut names: Vec<String> = files
                    .iter()
                    .map(|(n, s)| format!("{n} ({} lines)", s.lines().count()))
                    .collect();
                names.push("llms.txt".into());
                let head = if f.is_empty() {
                    String::new()
                } else {
                    format!("no type file `{f}`; files:\n")
                };
                return Ok(head + &names.join("\n"));
            }
            "guide" => return Ok(section(runtime::guide(), arg(a, "section"))),
            "help_search" => {
                return self.help_search(need(a, "query")?, (num(a, "limit", 5.0) as usize).max(1))
            }
            "runtime_read" => {
                let p = arg(a, "path");
                if !p.is_empty() {
                    if let Some(s) = runtime::file(p) {
                        return Ok(s.into_owned());
                    }
                }
                let names: Vec<&str> = runtime::runtime_files()
                    .into_iter()
                    .filter(|n| n.starts_with(p) && !n.starts_with("types/"))
                    .collect();
                if names.is_empty() {
                    return Err(format!("no runtime file `{p}`"));
                }
                return Ok(names.join("\n"));
            }
            other => return Err(format!("unknown tool `{other}`")),
        };
        Ok(match out {
            JV::String(s) => s,
            v => pretty(&v),
        })
    }

    fn run_flow(&mut self, a: &JV, trace: bool) -> R {
        let p = self.flow_path(need(a, "path")?);
        let src = read(&p)?;
        let wait = if trace {
            num(a, "timeout", 5.0).clamp(0.2, 60.0)
        } else {
            num(a, "wait", 30.0).clamp(0.0, 120.0)
        };
        let run = crate::flow_run(
            self,
            &p,
            &src,
            a["input"].clone(),
            trace,
            Duration::from_secs_f64(wait),
        )?;
        let st = self.call("status", JV::Null)?;
        let mut out = json!({ "engine": self.engine(), "running": run["running"], "result": run["result"],
                              "error": run["error"], "errors": st["errors"] });
        if trace {
            let names = ids(&flow::parse(&src));
            let events: Vec<JV> = run["events"]
                .as_array()
                .into_iter()
                .flatten()
                .map(|e| {
                    let i = e["node"].as_u64().unwrap_or(0) as usize;
                    let (id, kind) = names.get(i.wrapping_sub(1)).cloned().unwrap_or_default();
                    let matches = e["count"] == names.len() && e["kind"] == kind;
                    let mut event = e.clone();
                    if matches {
                        event["node"] = json!(id);
                    }
                    event
                })
                .collect();
            out["events"] = JV::Array(events);
            out["path"] = json!(p);
            out["truncated"] = json!(run["truncated"] == true);
        } else {
            out["ran"] = json!(p);
        }
        Ok(out)
    }

    fn log(&mut self, a: &JV) -> Result<String, String> {
        let mut lines: Vec<String> = Vec::new();
        if self.live() {
            if let Ok(v) = self.call("log", JV::Null) {
                lines = v
                    .as_array()
                    .into_iter()
                    .flatten()
                    .map(|l| match l {
                        JV::String(s) => s.clone(),
                        o => o.to_string(),
                    })
                    .collect();
            }
        } else {
            if let Ok(s) = std::fs::read_to_string(&self.paths.log) {
                lines.extend(s.lines().map(String::from));
            } else if let Ok(v) = self.headless()?.call(Client::Remote, "log", JV::Null) {
                lines.extend(v.into_json().as_array().into_iter().flatten().map(|l| {
                    l.as_str()
                        .map(String::from)
                        .unwrap_or_else(|| l.to_string())
                }));
            }
        }
        let g = arg(a, "grep");
        lines.retain(|l| g.is_empty() || l.contains(g));
        let n = num(a, "lines", 80.0) as usize;
        let skip = lines.len().saturating_sub(n);
        Ok(lines[skip..].join("\n"))
    }

    fn doctor(&mut self) -> R {
        let st = self.call("status", JV::Null)?;
        let live = self.live();
        let p = &self.paths;
        let guide = match std::fs::read_to_string(p.config.join("AGENTS.md")) {
            Ok(s) if runtime::pristine(&s) => "current",
            Ok(_) => "edited by you; Zwei no longer updates it",
            Err(_) => "missing (written at the next start)",
        };
        let errors = st["errors"].as_array().map_or(0, |e| e.len());
        let checks = json!([
            { "check": "app installed", "ok": crate::install::app_path().is_some(), "detail": crate::install::app_path() },
            { "check": "app running", "ok": live, "detail": if live { "tools talk to the app" } else { "tools use a headless engine" } },
            { "check": "cli", "ok": true, "detail": crate::editor::exe() },
            { "check": "types", "ok": p.types.join("zwei.lua").exists(), "detail": p.types },
            { "check": "llms.txt", "ok": p.types.join("llms.txt").exists(), "detail": p.types.join("llms.txt") },
            { "check": "agent guide", "ok": guide == "current", "detail": format!("{} ({guide})", p.config.join("AGENTS.md").display()) },
            { "check": "script errors", "ok": errors == 0, "detail": st["errors"] },
        ]);
        Ok(json!({ "version": st["version"], "checks": checks, "host": st["host"] }))
    }

    fn help_call(&mut self, method: &str, args: JV) -> R {
        match self.call(method, args.clone()) {
            Ok(value) => Ok(value),
            Err(_) => {
                self.call("eval", json!({ "code": "require('zwei.help') and true" }))?;
                self.call(method, args)
            }
        }
    }

    fn help_search(&mut self, query: &str, limit: usize) -> Result<String, String> {
        if let Some(anchor) = crate::help::cli_topic(query) {
            let text = crate::help::text("cli", &anchor, &JV::Null)?;
            return Ok(format!("[zwei://help/cli#{anchor}] {text}"));
        }
        let hits = self.help_call("help.search", json!({ "query": query, "limit": limit }))?;
        let mut sections = hits
            .as_array()
            .into_iter()
            .flatten()
            .map(|hit| {
                let page = arg(hit, "page");
                let anchor = arg(hit, "anchor");
                let uri = if anchor.is_empty() {
                    format!("zwei://help/{page}")
                } else {
                    format!("zwei://help/{page}#{anchor}")
                };
                let title = arg(hit, "title");
                let body: String = arg(hit, "md").chars().take(2000).collect();
                format!("## {title}\n{uri}\n\n{body}")
            })
            .collect::<Vec<_>>();
        let words: Vec<String> = query
            .to_lowercase()
            .split_whitespace()
            .map(String::from)
            .collect();
        if !words.is_empty() {
            for part in runtime::guide().split("\n## ") {
                let text = part.to_lowercase();
                if words.iter().all(|word| text.contains(word)) {
                    let body: String = part.chars().take(2000).collect();
                    sections.push(format!(
                        "[AGENTS.md] ## {}",
                        body.trim_start_matches('#').trim_start()
                    ));
                }
            }
        }
        if sections.is_empty() {
            return Ok(
                "no matching help section; try fewer words, or types_search for a signature".into(),
            );
        }
        sections.truncate(limit);
        Ok(sections.join("\n\n---\n\n"))
    }

    fn resources(&mut self) -> Vec<JV> {
        let r = |uri: String, name: String, mime: &str, desc: &str| json!({ "uri": uri, "name": name, "mimeType": mime, "description": desc });
        let mut out = vec![
            r(
                "zwei://guide".into(),
                "AGENTS.md".into(),
                "text/markdown",
                "Guide for agents writing Zwei plugins, workflows and mini-apps",
            ),
            r(
                "zwei://llms.txt".into(),
                "llms.txt".into(),
                "text/plain",
                "Compact signatures of the whole Lua API",
            ),
        ];
        for (n, _) in self.type_sources() {
            out.push(r(
                format!("zwei://types/{n}"),
                n.clone(),
                "text/x-lua",
                "LuaLS type definitions",
            ));
        }
        if let Ok(JV::Array(pages)) = self.help_call("help.pages", JV::Null) {
            for page in &pages {
                out.push(r(
                    format!("zwei://help/{}", arg(page, "id")),
                    arg(page, "title").into(),
                    "text/markdown",
                    arg(page, "summary"),
                ));
            }
        }
        let mut cfg = Vec::new();
        walk(&self.paths.config, 0, &mut cfg);
        for f in cfg
            .iter()
            .filter(|f| f.extension().is_some_and(|e| e == "lua"))
        {
            let n = f.file_name().unwrap().to_string_lossy();
            out.push(r(
                format!("zwei://config/{n}"),
                n.to_string(),
                "text/x-lua",
                "User config (read-only here)",
            ));
        }
        for f in self.flows("") {
            let n = f.file_name().unwrap().to_string_lossy();
            out.push(r(
                format!("zwei://flows/{n}"),
                n.to_string(),
                "text/x-lua",
                "Workflow",
            ));
        }
        let mut pk = Vec::new();
        walk(&self.paths.plugins, 3, &mut pk);
        for f in pk.iter().filter(|f| is_text(f)).take(300) {
            if let Ok(rel) = f.strip_prefix(&self.paths.plugins) {
                let rel = rel.to_string_lossy();
                out.push(r(
                    format!("zwei://packages/{rel}"),
                    rel.to_string(),
                    if rel.ends_with(".lua") {
                        "text/x-lua"
                    } else {
                        "text/plain"
                    },
                    "Installed package file",
                ));
            }
        }
        out
    }

    fn resource(&mut self, uri: &str) -> Result<(String, &'static str), String> {
        let rest = uri.strip_prefix("zwei://").ok_or("not a zwei:// URI")?;
        let (kind, rel) = rest.split_once('/').unwrap_or((rest, ""));
        let file = |base: &Path| -> Result<String, String> {
            if !safe(rel) {
                return Err(format!("bad path in {uri}"));
            }
            read(&base.join(rel))
        };
        Ok(match kind {
            "guide" => (runtime::guide().to_string(), "text/markdown"),
            "help" if rel == "AGENTS.md" => (runtime::guide().to_string(), "text/markdown"),
            "help" => {
                let (name, anchor) = rel.split_once('#').unwrap_or((rel, ""));
                let pages = self.help_call("help.pages", JV::Null)?;
                let page = pages
                    .as_array()
                    .into_iter()
                    .flatten()
                    .find(|p| {
                        arg(p, "id") == name
                            || arg(p, "file").strip_prefix("zwei/help/") == Some(name)
                    })
                    .ok_or_else(|| format!("no help page {name}"))?;
                let id = arg(page, "id");
                let data = if id == "cli" {
                    JV::Null
                } else {
                    self.help_call("help.page", json!({"id":id,"anchor":anchor}))?
                };
                (crate::help::text(id, anchor, &data)?, "text/markdown")
            }
            "llms.txt" => (runtime::llms(), "text/plain"),
            "types" => (
                self.type_sources()
                    .into_iter()
                    .find(|(n, _)| n == rel)
                    .map(|(_, s)| s)
                    .ok_or_else(|| format!("no type file {rel}"))?,
                "text/x-lua",
            ),
            "config" => (file(&self.paths.config)?, "text/x-lua"),
            "flows" => (file(&self.paths.config.join("flows"))?, "text/x-lua"),
            "packages" => (file(&self.paths.plugins)?, "text/plain"),
            "runtime" => (
                runtime::file(rel)
                    .map(|s| s.into_owned())
                    .ok_or_else(|| format!("no runtime file {rel}"))?,
                "text/x-lua",
            ),
            _ => return Err(format!("unknown resource {uri}")),
        })
    }
}

fn section(doc: &str, want: &str) -> String {
    if want.is_empty() {
        return doc.to_string();
    }
    let w = want.to_lowercase();
    let parts: Vec<String> = doc
        .split("\n## ")
        .skip(1)
        .filter(|s| {
            s.lines()
                .next()
                .is_some_and(|h| h.to_lowercase().contains(&w))
        })
        .map(|s| format!("## {s}"))
        .collect();
    if parts.is_empty() {
        let heads: Vec<&str> = doc
            .split("\n## ")
            .skip(1)
            .filter_map(|s| s.lines().next())
            .collect();
        return format!(
            "no section matching `{want}`; sections: {}",
            heads.join(", ")
        );
    }
    parts.join("\n")
}

fn prompts() -> JV {
    let p = |name: &str, desc: &str| json!({ "name": name, "description": desc, "arguments": [{ "name": "idea", "description": "what it should do", "required": true }] });
    json!([
        p(
            "new_package",
            "Build a Zwei package (commands, sources, options) and verify it"
        ),
        p(
            "new_workflow",
            "Build a Zwei workflow file and verify it round-trips and runs"
        ),
        p(
            "new_miniapp",
            "Build a Zwei mini-app view (ui tree or gfx canvas) inside a package"
        ),
    ])
}

fn prompt(name: &str, idea: &str) -> Result<JV, String> {
    let task = match name {
        "new_package" => format!("Build a Zwei package that does this: {idea}\n\nRead the `guide` tool (sections: A package, Core API, Async rules, Conventions). Look up every API you use with `types_search`. Then scaffold with `pkg_new`, edit the init.lua it returns, call `reload` until there are no errors, check the commands with `commands` and `query`, exercise the logic with `eval`, and read `log`. Finish by saying what you built and how to trigger it."),
        "new_workflow" => format!("Build a Zwei workflow that does this: {idea}\n\nRead `guide` section Workflows and keep its round-trip shape. Write <config>/flows/<name>.lua, then run `flow_fmt`, `flow_check` (fix every problem), and `flow_trace` to confirm each node's output. Finish by saying how it is triggered."),
        "new_miniapp" => format!("Build a Zwei mini-app that does this: {idea}\n\nRead `guide` section Mini-apps, and look at `runtime_read` zwei/builtin/pomodoro/init.lua or zwei/scaffold.lua for patterns. Scaffold a package with `pkg_new`, add the view as a command's `view`, keep state on `self`, never yield in ui/draw, `reload` until clean, and check with `eval`/`log`."),
        other => return Err(format!("unknown prompt `{other}`")),
    };
    Ok(
        json!({ "description": name, "messages": [{ "role": "user", "content": { "type": "text", "text": task } }] }),
    )
}

fn error(id: &JV, code: i64, msg: &str, data: Option<JV>) -> JV {
    let mut e = json!({ "code": code, "message": msg });
    if let Some(d) = data {
        e["data"] = d;
    }
    json!({ "jsonrpc": "2.0", "id": id, "error": e })
}

impl Srv {
    fn handle(&mut self, m: &JV) -> Option<JV> {
        self.begin_request();
        let id = m.get("id").cloned();
        let Some(method) = m.get("method").and_then(JV::as_str) else {
            let reply = m.get("result").is_some() || m.get("error").is_some();
            return id
                .filter(|_| !reply)
                .map(|id| error(&id, -32600, "invalid request: missing method", None));
        };
        let id = id?;
        let p = m.get("params").cloned().unwrap_or_else(|| json!({}));
        let modern = p["_meta"][VKEY].as_str();
        if let Some(v) = modern {
            if !VERSIONS.contains(&v) {
                return Some(error(
                    &id,
                    -32022,
                    "Unsupported protocol version",
                    Some(json!({ "supported": VERSIONS, "requested": v })),
                ));
            }
        }
        let caps = json!({ "tools": {}, "resources": {}, "prompts": {} });
        let info = json!({ "name": "zwei", "title": "Zwei", "version": zwei_core::VERSION });
        let res: Result<JV, (i64, String)> = match method {
            "initialize" => {
                let want = p["protocolVersion"].as_str().unwrap_or(LEGACY);
                let v = if VERSIONS[1..].contains(&want) {
                    want
                } else {
                    LEGACY
                };
                Ok(
                    json!({ "protocolVersion": v, "capabilities": caps, "serverInfo": info, "instructions": INSTRUCTIONS }),
                )
            }
            "server/discover" => Ok(json!({
                "supportedVersions": VERSIONS, "capabilities": caps,
                "_meta": { "io.modelcontextprotocol/serverInfo": info }, "instructions": INSTRUCTIONS,
            })),
            "ping" | "logging/setLevel" => Ok(json!({})),
            "tools/list" => Ok(json!({ "tools": tools() })),
            "tools/call" => {
                let name = p["name"].as_str().unwrap_or("");
                let args = match p.get("arguments") {
                    None | Some(JV::Null) => json!({}),
                    Some(a) => a.clone(),
                };
                match tools().iter().find(|t| t["name"] == name) {
                    None => Err((-32602, format!("unknown tool `{name}`"))),
                    Some(t) => match check_args(&t["inputSchema"], &args) {
                        Err(e) => Err((-32602, format!("{name}: {e}"))),
                        Ok(()) => {
                            let (text, bad) = match self.tool(name, &args) {
                                Ok(t) => (t, false),
                                Err(e) => (e, true),
                            };
                            Ok(
                                json!({ "content": [{ "type": "text", "text": text }], "isError": bad }),
                            )
                        }
                    },
                }
            }
            "resources/list" => Ok(json!({ "resources": self.resources() })),
            "resources/templates/list" => Ok(json!({ "resourceTemplates": [
                { "uriTemplate": "zwei://runtime/{path}", "name": "runtime", "mimeType": "text/x-lua", "description": "Embedded Lua runtime and builtin packages, e.g. zwei/builtin/pomodoro/init.lua" },
                { "uriTemplate": "zwei://packages/{name}/{path}", "name": "package file", "mimeType": "text/plain", "description": "File in an installed package" },
                { "uriTemplate": "zwei://flows/{file}", "name": "workflow", "mimeType": "text/x-lua", "description": "Workflow file" },
            ] })),
            "resources/read" => {
                let uri = p["uri"].as_str().unwrap_or("");
                match self.resource(uri) {
                    Ok((text, mime)) => {
                        Ok(json!({ "contents": [{ "uri": uri, "mimeType": mime, "text": text }] }))
                    }
                    Err(e) => Err((-32002, e)),
                }
            }
            "prompts/list" => Ok(json!({ "prompts": prompts() })),
            "prompts/get" => prompt(
                p["name"].as_str().unwrap_or(""),
                p["arguments"]["idea"].as_str().unwrap_or(""),
            )
            .map_err(|e| (-32602, e)),
            _ => Err((-32601, format!("method not found: {method}"))),
        };
        Some(match res {
            Ok(mut v) => {
                if modern.is_some() {
                    v["resultType"] = json!("complete");
                }
                json!({ "jsonrpc": "2.0", "id": id, "result": v })
            }
            Err((code, msg)) => error(&id, code, &msg, None),
        })
    }
}

fn wire() -> std::io::Result<(std::fs::File, std::fs::File)> {
    use std::os::fd::{AsRawFd, FromRawFd};
    let null = std::fs::OpenOptions::new()
        .read(true)
        .write(true)
        .open("/dev/null")?;
    let redirect = |fd| unsafe {
        let copy = libc::fcntl(fd, libc::F_DUPFD_CLOEXEC, 3);
        if copy < 0 {
            return Err(std::io::Error::last_os_error());
        }
        let file = std::fs::File::from_raw_fd(copy);
        if libc::dup2(null.as_raw_fd(), fd) < 0 {
            return Err(std::io::Error::last_os_error());
        }
        Ok(file)
    };
    Ok((redirect(0)?, redirect(1)?))
}

const MAX_LINE: u64 = 16 << 20;
type Request = (JV, Arc<AtomicBool>);
enum Frame {
    Reply(JV),
    Requests(Vec<Request>, bool),
}

fn receive(input: impl Read, tx: std::sync::mpsc::SyncSender<Frame>) -> std::io::Result<()> {
    let mut input = std::io::BufReader::new(input);
    let mut pending = std::collections::HashMap::<String, Weak<AtomicBool>>::new();
    let mut buf = Vec::new();
    let mut read = |buf: &mut Vec<u8>| {
        buf.clear();
        input.by_ref().take(MAX_LINE).read_until(b'\n', buf)
    };
    while read(&mut buf)? > 0 {
        let frame = if buf.len() as u64 == MAX_LINE && buf.last() != Some(&b'\n') {
            while read(&mut buf)? > 0 && buf.last() != Some(&b'\n') {}
            Frame::Reply(error(&JV::Null, -32600, "request too large", None))
        } else if buf.iter().all(u8::is_ascii_whitespace) {
            continue;
        } else {
            let (batch, msgs) = match serde_json::from_slice(&buf) {
                Ok(JV::Array(items)) if items.is_empty() => {
                    if tx
                        .send(Frame::Reply(error(
                            &JV::Null,
                            -32600,
                            "invalid request: empty batch",
                            None,
                        )))
                        .is_err()
                    {
                        break;
                    }
                    continue;
                }
                Ok(JV::Array(items)) => (true, items),
                Ok(item) => (false, vec![item]),
                Err(e) => {
                    if tx
                        .send(Frame::Reply(error(
                            &JV::Null,
                            -32700,
                            &format!("parse error: {e}"),
                            None,
                        )))
                        .is_err()
                    {
                        break;
                    }
                    continue;
                }
            };
            pending.retain(|_, v| v.strong_count() != 0);
            let mut jobs = Vec::new();
            for m in msgs {
                if m["method"] == "notifications/cancelled" && m.get("id").is_none() {
                    if let Some(flag) = pending
                        .get(&m["params"]["requestId"].to_string())
                        .and_then(Weak::upgrade)
                    {
                        flag.store(true, Ordering::Relaxed);
                    }
                    continue;
                }
                let flag = Arc::new(AtomicBool::new(false));
                if let Some(id) = m.get("id").filter(|_| m["method"] != "initialize") {
                    pending.insert(id.to_string(), Arc::downgrade(&flag));
                }
                jobs.push((m, flag));
            }
            if jobs.is_empty() {
                continue;
            }
            Frame::Requests(jobs, batch)
        };
        if tx.send(frame).is_err() {
            break;
        }
    }
    Ok(())
}

pub fn serve(paths: Paths) -> Result<(), String> {
    let (input, mut output) = wire().map_err(|e| e.to_string())?;
    let (tx, rx) = std::sync::mpsc::sync_channel(8);
    let reader = std::thread::spawn(move || receive(input, tx));
    let mut srv = Srv {
        e: Engine::new(paths, Duration::from_secs(30)),
    };
    for frame in rx {
        let reply = match frame {
            Frame::Reply(v) => v,
            Frame::Requests(jobs, batch) => {
                let mut out = Vec::new();
                for (m, flag) in jobs {
                    srv.cancel = flag;
                    if !srv.cancelled() {
                        let result = srv.handle(&m);
                        if !srv.cancelled() {
                            out.extend(result);
                        }
                    }
                    srv.cancel = Arc::default();
                }
                if out.is_empty() {
                    continue;
                }
                if batch {
                    JV::Array(out)
                } else {
                    out.pop().unwrap()
                }
            }
        };
        writeln!(output, "{reply}").map_err(|e| e.to_string())?;
    }
    srv.close();
    reader
        .join()
        .map_err(|_| "MCP input closed unexpectedly")?
        .map_err(|e| e.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cancel_only_pending_request() {
        let input=b"{\"id\":1,\"method\":\"tools/call\"}\n{\"method\":\"notifications/cancelled\",\"params\":{\"requestId\":1}}\n{\"id\":1,\"method\":\"ping\"}\n";
        let (tx, rx) = std::sync::mpsc::sync_channel(3);
        receive(input.as_slice(), tx).unwrap();
        let flags: Vec<_> = rx
            .into_iter()
            .map(|frame| {
                let Frame::Requests(jobs, false) = frame else {
                    panic!("expected request")
                };
                jobs[0].1.load(Ordering::Relaxed)
            })
            .collect();
        assert_eq!(flags, [true, false]);
    }

    #[test]
    fn annotate_external_actions() {
        let list = tools();
        for name in [
            "eval",
            "run",
            "flow_run",
            "flow_trace",
            "flow_check",
            "pkg_install",
        ] {
            let t = list.iter().find(|t| t["name"] == name).unwrap();
            assert_eq!(t["annotations"]["destructiveHint"], true);
            assert_eq!(t["annotations"]["openWorldHint"], true);
        }
    }
}
