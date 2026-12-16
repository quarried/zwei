use clap::{CommandFactory, Parser, Subcommand};
use serde_json::{json, Value as JV};
use std::io::{BufRead, IsTerminal, Read, Write};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};
use zwei_core::{ipc, packages, paths::Paths, runtime};

mod editor;
mod engine;
mod help;
mod install;
mod mcp;

#[derive(Parser)]
#[command(
    name = "zwei",
    version,
    about = "Control the Zwei launcher",
    arg_required_else_help = true,
    disable_help_subcommand = true
)]
struct Cli {
    #[arg(long, global = true, help = "Print machine-readable JSON")]
    json: bool,
    #[command(subcommand)]
    cmd: Cmd,
}

#[derive(Subcommand)]
enum Cmd {
    #[command(about = "Show the launcher")]
    Show {
        query: Option<String>,
        #[arg(short, long, help = "Open a named view (e.g. clipboard, emoji)")]
        view: Option<String>,
    },
    #[command(about = "Hide the launcher")]
    Hide,
    #[command(about = "Show or hide the launcher")]
    Toggle,
    #[command(about = "Search without opening the launcher")]
    Query {
        text: String,
        #[arg(short, long, default_value_t = 12)]
        limit: usize,
        #[arg(long, help = "Repeat the query N times and report timing")]
        bench: Option<u32>,
    },
    #[command(about = "Run a command by name")]
    Run { name: Vec<String> },
    #[command(about = "Evaluate Lua in the running app")]
    Eval {
        code: Option<String>,
        #[arg(short, long)]
        file: Option<PathBuf>,
    },
    #[command(about = "Reload configuration and plugins")]
    Reload,
    #[command(about = "Read and change settings")]
    Config {
        #[command(subcommand)]
        cmd: Option<ConfigCmd>,
    },
    #[command(alias = "plugin", about = "Manage packages")]
    Pkg {
        #[command(subcommand)]
        cmd: Option<PkgCmd>,
    },
    #[command(about = "Show or switch the theme")]
    Theme { name: Option<String> },
    #[command(about = "Pick one line from stdin (dmenu mode)")]
    Dmenu {
        #[arg(short, long, default_value = "")]
        prompt: String,
    },
    #[command(about = "Editor support")]
    Editor {
        #[command(subcommand)]
        cmd: EditorCmd,
    },
    #[command(about = "Check installation, permissions and script errors")]
    Doctor,
    #[command(about = "Show the log")]
    Log {
        #[arg(short, long)]
        follow: bool,
    },
    #[command(
        about = "Format, check, or run workflows. Checking executes the file's top-level Lua"
    )]
    Flow {
        #[arg(value_parser = ["fmt", "check", "run"])]
        action: String,
        #[arg(required = true)]
        files: Vec<PathBuf>,
        #[arg(long, help = "Print instead of rewriting")]
        stdout: bool,
        #[arg(long, help = "Input for `run`")]
        input: Option<String>,
    },
    #[command(about = "Install the Zwei app")]
    Install {
        #[arg(
            long,
            help = "Use a locally built Zwei.app instead of downloading a release"
        )]
        from_app: Option<PathBuf>,
        #[arg(
            long,
            help = "Folder to install into (default: /Applications, else ~/Applications)"
        )]
        dir: Option<PathBuf>,
        #[arg(long, help = "Do not open Zwei afterwards")]
        no_launch: bool,
    },
    #[command(about = "Update Zwei and this command")]
    Update {
        #[arg(long, help = "Only report whether an update is available")]
        check: bool,
        #[arg(long, help = "Install even if already up to date")]
        force: bool,
        #[arg(long, hide = true, help = "Only install the advertised version")]
        expect: Option<String>,
        #[arg(
            long,
            hide = true,
            help = "Leave the reason for a failure where the app shows it"
        )]
        report: bool,
    },
    #[command(about = "Remove Zwei and this command")]
    Uninstall {
        #[arg(long, help = "Also move settings, packages and data to the Trash")]
        purge: bool,
        #[arg(short, long, help = "Do not ask for confirmation")]
        yes: bool,
    },
    #[command(about = "Start, stop or restart the app")]
    App {
        #[arg(value_parser = ["start", "stop", "restart", "status"])]
        action: String,
    },
    #[command(about = "Print versions")]
    Version,
    #[command(
        about = "Print shell completions for zsh, bash, fish or nu",
        long_about = "Print shell completions for zsh, bash, fish or nu\n\n\
            `zwei install` adds them where shells already look: fish completions, Homebrew's zsh \
            site-functions, bash-completion and the nushell autoload folder. Elsewhere, write one yourself, \
            for example `zwei completions zsh > ~/.zfunc/_zwei` with `~/.zfunc` on your fpath"
    )]
    Completions {
        #[arg(value_parser = ["zsh", "bash", "fish", "nu", "elvish", "powershell"])]
        shell: String,
    },
    #[command(about = "Serve the Model Context Protocol on stdio for AI agents")]
    Mcp,
    #[command(about = "Open Zwei Help at a topic, or print it as Markdown when piped")]
    Help {
        #[arg(help = "A page (start, lua, api, cli…), page#section, or a question")]
        topic: Vec<String>,
        #[arg(
            short,
            long,
            help = "Print Markdown instead of opening the Help window"
        )]
        print: bool,
    },
}

#[derive(Subcommand)]
enum ConfigCmd {
    #[command(about = "List every setting with its value")]
    List {
        prefix: Option<String>,
    },
    Get {
        key: String,
    },
    Set {
        key: String,
        value: String,
    },
    #[command(about = "Flip an on/off setting")]
    Toggle {
        key: String,
    },
    #[command(about = "Restore the default")]
    Unset {
        key: String,
    },
    #[command(about = "Open init.lua in $EDITOR")]
    Edit,
    #[command(about = "Print config locations")]
    Path,
    #[command(about = "Print the settings schema")]
    Schema,
    #[command(about = "Print the settings block as Lua")]
    Lua,
}

#[derive(Subcommand)]
enum PkgCmd {
    List,
    #[command(
        alias = "install",
        about = "Install from user/repo, a git URL, or a local folder"
    )]
    Add {
        source: String,
    },
    #[command(
        alias = "remove",
        about = "Unlink a local package or move it to removed-packages"
    )]
    Rm {
        name: String,
    },
    Update {
        name: Option<String>,
    },
    Enable {
        name: String,
    },
    Disable {
        name: String,
    },
    #[command(about = "Scaffold a new package")]
    New {
        name: String,
    },
}

#[derive(Subcommand)]
enum EditorCmd {
    #[command(about = "Write type definitions, runtime source and a workspace .luarc.json")]
    Setup { dir: Option<PathBuf> },
    #[command(
        about = "Install editor support, the Zwei skill and the MCP server: nvim, vscode, zed, claude, codex, cursor, pi, gemini, opencode or all"
    )]
    Install {
        editor: String,
        #[arg(long, help = "Print what would change without writing")]
        dry_run: bool,
    },
    #[command(
        about = "Remove what install wrote, except files you changed: nvim, vscode, zed, claude, codex, cursor, pi, gemini, opencode or all (default)"
    )]
    Uninstall { editors: Vec<String> },
    #[command(about = "Write a read-only copy of the builtin Lua runtime (default <data>/source)")]
    Source { dir: Option<PathBuf> },
}

struct Ctx {
    e: engine::Engine,
    json: bool,
}

impl std::ops::Deref for Ctx {
    type Target = engine::Engine;
    fn deref(&self) -> &engine::Engine {
        &self.e
    }
}

impl std::ops::DerefMut for Ctx {
    fn deref_mut(&mut self) -> &mut engine::Engine {
        &mut self.e
    }
}

impl Ctx {
    fn app(&mut self, method: &str, args: JV) -> Result<JV, String> {
        if !self.running() {
            let app = install::app_path().ok_or("Zwei is not installed")?;
            let status = std::process::Command::new("open")
                .arg("-g")
                .arg(&app)
                .status()
                .map_err(|e| format!("Could not open {}: {e}", app.display()))?;
            if !status.success() {
                return Err(format!("Could not open {}", app.display()));
            }
            let end = Instant::now() + Duration::from_secs(5);
            while !self.running() {
                if Instant::now() > end {
                    return Err("Zwei is not running and could not be started".into());
                }
                std::thread::sleep(Duration::from_millis(60));
            }
        }
        ipc::request(&self.paths, method, args, None)?
            .ok_or_else(|| "Zwei is not running".to_string())
    }

    fn print(&self, v: &JV) {
        if self.json {
            println!("{}", serde_json::to_string_pretty(v).unwrap_or_default());
        }
    }

    fn assigned(&self, key: &str, out: &JV) {
        if self.json {
            self.print(out);
        } else {
            println!("{key} = {}", show(&out["value"]));
        }
    }
}

fn show(v: &JV) -> String {
    match v {
        JV::String(s) => s.clone(),
        JV::Null => "nil".into(),
        other => other.to_string(),
    }
}

fn table(rows: &[Vec<String>]) {
    let cols = rows.iter().map(Vec::len).max().unwrap_or(0);
    let widths: Vec<usize> = (0..cols)
        .map(|c| {
            rows.iter()
                .filter_map(|r| r.get(c))
                .map(|s| s.chars().count())
                .max()
                .unwrap_or(0)
        })
        .collect();
    for r in rows {
        let line: Vec<String> = r
            .iter()
            .enumerate()
            .map(|(i, s)| {
                if i + 1 == r.len() {
                    s.clone()
                } else {
                    format!("{s:<w$}", w = widths[i])
                }
            })
            .collect();
        println!("{}", line.join("  ").trim_end());
    }
}

fn filter_schema(mut schema: JV, prefix: &str) -> JV {
    if !prefix.is_empty() {
        if let Some(pages) = schema["pages"].as_array_mut() {
            for page in pages.iter_mut() {
                if let Some(opts) = page["options"].as_array_mut() {
                    opts.retain(|o| o["key"].as_str().is_some_and(|k| k.starts_with(prefix)));
                }
            }
            pages.retain(|pg| pg["options"].as_array().is_some_and(|o| !o.is_empty()));
        }
    }
    schema
}

fn config(ctx: &mut Ctx, cmd: ConfigCmd) -> Result<(), String> {
    match cmd {
        ConfigCmd::List { prefix } => {
            let schema = filter_schema(
                ctx.rpc("config.schema", JV::Null)?,
                prefix.as_deref().unwrap_or_default(),
            );
            if ctx.json {
                ctx.print(&schema);
                return Ok(());
            }
            let mut rows = Vec::new();
            for sec in schema["pages"].as_array().into_iter().flatten() {
                for o in sec["options"].as_array().into_iter().flatten() {
                    let key = o["key"].as_str().unwrap_or("");
                    let origin = o["origin"].as_str().unwrap_or("");
                    let mark = if origin == "default" {
                        String::new()
                    } else {
                        origin.to_string()
                    };
                    rows.push(vec![key.to_string(), show(&o["value"]), mark]);
                }
            }
            table(&rows);
        }
        ConfigCmd::Get { key } => {
            let o = ctx.rpc("config.get", json!({ "key": key }))?;
            if ctx.json {
                ctx.print(&o);
            } else {
                println!("{}", show(&o["value"]));
            }
        }
        ConfigCmd::Set { key, value } => {
            let v = serde_json::from_str::<JV>(&value).unwrap_or(JV::String(value));
            let out = ctx.rpc("config.set", json!({ "key": key, "value": v }))?;
            ctx.assigned(&key, &out);
        }
        ConfigCmd::Unset { key } => {
            let out = ctx.rpc("config.unset", json!({ "key": key }))?;
            ctx.assigned(&key, &out);
        }
        ConfigCmd::Edit => {
            let p = &ctx.paths;
            p.ensure();
            runtime::materialize(p, "");
            if !p.init_lua.exists() {
                std::fs::File::create_new(&p.init_lua)
                    .and_then(|mut f| {
                        f.write_all(
                            runtime::file("zwei/template.lua")
                                .unwrap_or_default()
                                .as_bytes(),
                        )
                    })
                    .map_err(|e| format!("{}: {e}", p.init_lua.display()))?;
            }
            let editor = std::env::var("VISUAL")
                .or_else(|_| std::env::var("EDITOR"))
                .unwrap_or_else(|_| "open -W -t".into());
            let status = std::process::Command::new("/bin/sh")
                .arg("-c")
                .arg(format!("{editor} \"$1\""))
                .arg("sh")
                .arg(&p.init_lua)
                .status()
                .map_err(|e| e.to_string())?;
            if !status.success() {
                return Err(format!("Editor failed: {status}"));
            }
            ctx.reload_saved("Config saved", None)?;
        }
        ConfigCmd::Path => {
            let p = &ctx.paths;
            let v = json!({
                "config": p.config, "init": p.init_lua,
                "data": p.data, "packages": p.plugins, "types": p.types, "log": p.log,
            });
            if ctx.json {
                ctx.print(&v);
            } else {
                let rows: Vec<Vec<String>> = v
                    .as_object()
                    .unwrap()
                    .iter()
                    .map(|(k, v)| vec![k.clone(), show(v)])
                    .collect();
                table(&rows);
            }
        }
        ConfigCmd::Toggle { key } => {
            let cur = ctx.rpc("config.get", json!({ "key": key }))?;
            let Some(b) = cur["value"].as_bool() else {
                return Err(format!("`{key}` is not an on/off setting"));
            };
            let out = ctx.rpc("config.set", json!({ "key": key, "value": !b }))?;
            ctx.assigned(&key, &out);
        }
        ConfigCmd::Lua => {
            let out = ctx.rpc("config.render", JV::Null)?;
            print!("{}", out.as_str().unwrap_or(""));
        }
        ConfigCmd::Schema => {
            let schema = ctx.rpc("config.schema", JV::Null)?;
            println!(
                "{}",
                serde_json::to_string_pretty(&schema).unwrap_or_default()
            );
        }
    }
    Ok(())
}

fn pkg(ctx: &mut Ctx, cmd: PkgCmd) -> Result<(), String> {
    match cmd {
        PkgCmd::List => {
            let list = ctx.rpc("packages", JV::Null)?;
            if ctx.json {
                ctx.print(&list);
                return Ok(());
            }
            let rows: Vec<Vec<String>> = list
                .as_array()
                .into_iter()
                .flatten()
                .map(|p| {
                    let state = if p["load_error"] == true {
                        "unavailable"
                    } else if p["enabled"] != true {
                        "off"
                    } else if p["reason"].is_string() {
                        "unavailable"
                    } else {
                        "on"
                    };
                    vec![
                        show(
                            p.get("install_name")
                                .filter(|n| n.is_string())
                                .unwrap_or(&p["name"]),
                        ),
                        state.to_string(),
                        if p["plugin"] == true {
                            "installed".into()
                        } else {
                            "builtin".into()
                        },
                        p["reason"]
                            .as_str()
                            .or(p["summary"].as_str())
                            .unwrap_or("")
                            .to_string(),
                    ]
                })
                .collect();
            table(&rows);
        }
        PkgCmd::Add { source } => {
            let out = packages::install(&ctx.paths, &source)?;
            if ctx.json {
                ctx.print(&out);
            } else {
                println!("installed {} → {}", show(&out["name"]), show(&out["path"]));
            }
            ctx.reload_saved("Package saved", out["name"].as_str())?;
        }
        PkgCmd::Rm { name } => {
            let catalog = if packages::is_installed(&ctx.paths, &name)? {
                JV::Null
            } else {
                ctx.rpc("packages", JV::Null)?
            };
            let id = packages::installed_alias(&catalog, &name).unwrap_or(&name);
            let out = packages::remove(&ctx.paths, id)?;
            if ctx.json {
                ctx.print(&out);
            } else {
                println!("removed {name}");
                if let Some(path) = out["recovery"].as_str() {
                    println!("Saved in {path}");
                }
            }
            ctx.reload_saved("Package removed", None)?;
        }
        PkgCmd::Update { name } => {
            let out = packages::update(&ctx.paths, name.as_deref())?;
            let rows = out.as_array().into_iter().flatten();
            if rows.clone().any(|p| p["changed"] == true) {
                ctx.reload_saved("Package changes saved", None)?;
            }
            if ctx.json {
                ctx.print(&out);
            }
            let mut failed = false;
            for p in rows {
                if let Some(e) = p["error"].as_str() {
                    failed = true;
                    if !ctx.json {
                        eprintln!("{} failed: {e}", show(&p["name"]));
                    }
                } else if !ctx.json && p["changed"] == true {
                    println!(
                        "{} {} → {}",
                        show(&p["name"]),
                        show(&p["from"]),
                        show(&p["to"])
                    );
                } else if !ctx.json {
                    println!("{} up to date", show(&p["name"]));
                }
            }
            if failed {
                return Err(String::new());
            }
        }
        PkgCmd::Enable { name } => {
            let out = ctx.rpc("packages.enable", json!({ "name": name }))?;
            ctx.print(&out);
        }
        PkgCmd::Disable { name } => {
            let out = ctx.rpc("packages.disable", json!({ "name": name }))?;
            ctx.print(&out);
        }
        PkgCmd::New { name } => {
            runtime::materialize(&ctx.paths, "");
            let out = packages::scaffold(&ctx.paths, &name)?;
            if ctx.json {
                ctx.print(&out);
            } else {
                println!("{}", show(&out["path"]));
            }
            ctx.reload_saved("Package saved", out["name"].as_str())?;
        }
    }
    Ok(())
}

fn doctor(ctx: &mut Ctx) -> Result<(), String> {
    let st = ctx.rpc("status", JV::Null)?;
    let live = ctx.app_route == Some(true);
    if ctx.json {
        ctx.print(&st);
        return match st["errors"].as_array() {
            Some(e) if !e.is_empty() => Err(String::new()),
            _ => Ok(()),
        };
    }
    let mut rows = vec![
        vec!["version".into(), show(&st["version"])],
        vec![
            "app".into(),
            if live {
                format!("running (pid {})", st["pid"])
            } else {
                "not running".into()
            },
        ],
        vec![
            "sources".into(),
            format!("{} ({} items)", st["sources"], st["items"]),
        ],
        vec!["lua heap".into(), format!("{} KB", st["lua_kb"])],
    ];
    if let Some(h) = st["host"].as_object() {
        for (k, v) in h {
            rows.push(vec![k.replace('_', " "), show(v)]);
        }
    }
    for (k, v) in st["paths"].as_object().into_iter().flatten() {
        rows.push(vec![k.clone(), show(v)]);
    }
    table(&rows);
    let errors = st["errors"].as_array().cloned().unwrap_or_default();
    if errors.is_empty() {
        println!("\nno script errors");
    } else {
        println!("\n{} script error(s):", errors.len());
        for e in errors {
            println!("  {}", show(&e));
        }
        return Err(String::new());
    }
    Ok(())
}

fn flow_check(e: &mut engine::Engine, path: &Path, src: &str, fmt: &str) -> Result<JV, String> {
    let canon = path
        .canonicalize()
        .map_err(|err| format!("{}: {err}", path.display()))?;
    let found = e.rpc("flow.validate", json!({ "path": canon, "source": src }))?;
    let mut problems = match found {
        JV::Array(a) => a,
        JV::Object(m) if m.is_empty() => vec![],
        _ => return Err("Invalid workflow check response. Reload Zwei.".into()),
    };
    let (nodes, wires, problem) = zwei_core::flow::lint(src, fmt);
    problems.extend(problem.map(JV::String));
    Ok(
        json!({ "path": path, "ok": problems.is_empty(), "problems": problems, "nodes": nodes, "wires": wires }),
    )
}

fn flow_run(
    e: &mut engine::Engine,
    path: &Path,
    src: &str,
    input: JV,
    trace: bool,
    wait: Duration,
) -> Result<JV, String> {
    let p = path
        .canonicalize()
        .map_err(|err| format!("{}: {err}", path.display()))?;
    let end = Instant::now() + wait;
    let args = json!({ "path": p, "source": src, "input": input, "trace": trace });
    let mut run = e.rpc("flow.execute", args)?;
    while run["running"] == true {
        let left = end.saturating_duration_since(Instant::now());
        if let Some(core) = e.core.as_ref().filter(|_| e.app_route == Some(false)) {
            core.pump_for(left.min(Duration::from_millis(20)));
        } else {
            std::thread::sleep(left.min(Duration::from_millis(50)));
        }
        if e.cancelled() {
            e.rpc("flow.poll", json!({"id":run["id"],"cancel":true}))?;
            return Err("Workflow cancelled".into());
        }
        let release = Instant::now() >= end;
        run = e.rpc("flow.poll", json!({ "id": run["id"], "release": release }))?;
        if release {
            break;
        }
    }
    Ok(run)
}

fn run(ctx: &mut Ctx, cmd: Cmd) -> Result<(), String> {
    match cmd {
        Cmd::Show { query, view } => {
            ctx.app("show", json!({ "query": query, "view": view }))?;
        }
        Cmd::Hide => {
            ctx.app("hide", JV::Null)?;
        }
        Cmd::Toggle => {
            ctx.app("toggle", JV::Null)?;
        }
        Cmd::Query { text, limit, bench } => {
            if let Some(n) = bench {
                let n = n.max(1);
                let mut times: Vec<u64> = Vec::with_capacity(n as usize);
                let mut last = JV::Null;
                for _ in 0..n {
                    last = ctx.rpc("query", json!({ "text": text, "limit": limit }))?;
                    times.push(last["took_us"].as_u64().unwrap_or(0));
                }
                times.sort_unstable();
                let pick = |q: f64| times[((times.len() - 1) as f64 * q) as usize];
                let v = json!({
                    "runs": n, "scanned": last["scanned"], "matched": last["total"],
                    "p50_us": pick(0.5), "p99_us": pick(0.99), "max_us": times[times.len() - 1],
                });
                if ctx.json {
                    ctx.print(&v);
                } else {
                    println!(
                        "{} runs over {} items: p50 {} µs, p99 {} µs, max {} µs",
                        n, v["scanned"], v["p50_us"], v["p99_us"], v["max_us"]
                    );
                }
                return Ok(());
            }
            let out = ctx.rpc("query", json!({ "text": text, "limit": limit }))?;
            if ctx.json {
                ctx.print(&out);
            } else {
                let rows: Vec<Vec<String>> = out["items"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .map(|i| {
                        vec![
                            i["title"].as_str().unwrap_or("").to_string(),
                            i["badge"].as_str().unwrap_or("").to_string(),
                            i["disabled"]
                                .as_str()
                                .or(i["subtitle"].as_str())
                                .unwrap_or("")
                                .to_string(),
                        ]
                    })
                    .collect();
                table(&rows);
                eprintln!(
                    "{} of {} in {} µs",
                    rows.len(),
                    out["total"],
                    out["took_us"]
                );
            }
        }
        Cmd::Run { name } => {
            let out = ctx.app("run", json!({ "name": name.join(" ") }))?;
            ctx.print(&out);
        }
        Cmd::Eval { code, file } => {
            let code = match (code, file) {
                (Some(c), _) => c,
                (None, Some(f)) => {
                    std::fs::read_to_string(&f).map_err(|e| format!("{}: {e}", f.display()))?
                }
                (None, None) => {
                    let mut s = String::new();
                    std::io::stdin()
                        .read_to_string(&mut s)
                        .map_err(|e| e.to_string())?;
                    s
                }
            };
            let out = ctx.rpc("eval", json!({ "code": code }))?;
            if ctx.json {
                ctx.print(&out);
            } else if !out.is_null() {
                match &out {
                    JV::String(s) => println!("{s}"),
                    other => println!(
                        "{}",
                        serde_json::to_string_pretty(other).unwrap_or_default()
                    ),
                }
            }
        }
        Cmd::Reload => {
            ctx.app_route = Some(
                ipc::request(
                    &ctx.paths,
                    "reload",
                    JV::Null,
                    Some(Duration::from_secs(30)),
                )?
                .is_some(),
            );
            let st = ctx.rpc("status", JV::Null)?;
            let errors = st["errors"].as_array().cloned().unwrap_or_default();
            for e in &errors {
                eprintln!("{}", show(e));
            }
            if !errors.is_empty() {
                return Err(String::new());
            }
        }
        Cmd::Config { cmd } => config(ctx, cmd.unwrap_or(ConfigCmd::List { prefix: None }))?,
        Cmd::Pkg { cmd } => pkg(ctx, cmd.unwrap_or(PkgCmd::List))?,
        Cmd::Theme { name } => match name {
            Some(n) => config(
                ctx,
                ConfigCmd::Set {
                    key: "appearance.theme".into(),
                    value: n,
                },
            )?,
            None => {
                let o = ctx.rpc("config.get", json!({ "key": "appearance.theme" }))?;
                if ctx.json {
                    ctx.print(&o);
                    return Ok(());
                }
                let cur = o["value"].as_str().unwrap_or("");
                for c in o["choices"].as_array().into_iter().flatten() {
                    let c = c.as_str().unwrap_or("");
                    println!("{} {c}", if c == cur { "●" } else { "○" });
                }
            }
        },
        Cmd::Dmenu { prompt } => {
            if std::io::stdin().is_terminal() {
                return Err("dmenu mode reads choices from stdin".into());
            }
            let items: Vec<String> = std::io::stdin()
                .lock()
                .lines()
                .map_while(Result::ok)
                .filter(|l| !l.is_empty())
                .collect();
            let out = ctx.app("pick", json!({ "items": items, "prompt": prompt }))?;
            match out.as_str() {
                Some(s) => println!("{s}"),
                None => return Err(String::new()),
            }
        }
        Cmd::Editor { cmd } => editor::run(ctx, cmd)?,
        Cmd::Doctor => doctor(ctx)?,
        Cmd::Log { follow } => {
            let path = ctx.paths.log.clone();
            let mut c = std::process::Command::new("tail");
            c.args(["-n", "80"]);
            if follow {
                c.arg("-f");
            }
            let status = c.arg(path).status().map_err(|e| e.to_string())?;
            if !status.success() {
                return Err(format!("tail: {status}"));
            }
        }
        Cmd::Flow {
            action,
            files,
            stdout,
            input,
        } => {
            let mut rows = Vec::new();
            let mut bad = false;
            for f in &files {
                let src =
                    std::fs::read_to_string(f).map_err(|e| format!("{}: {e}", f.display()))?;
                let row = match action.as_str() {
                    "fmt" => {
                        let out = zwei_core::flow::format(&src)
                            .map_err(|err| format!("{}: {err}", f.display()))?;
                        if stdout {
                            if !ctx.json {
                                print!("{out}");
                            }
                            json!({ "path": f, "source": out })
                        } else {
                            if out != src {
                                zwei_core::writer::atomic(f, out.as_bytes())
                                    .map_err(|e| e.to_string())?;
                                if !ctx.json {
                                    println!("formatted {}", f.display());
                                }
                            }
                            json!({ "path": f, "changed": out != src })
                        }
                    }
                    "check" => {
                        let check = flow_check(ctx, f, &src, "`zwei flow fmt`")?;
                        bad |= check["ok"] != true;
                        if !ctx.json {
                            if check["ok"] == true {
                                println!(
                                    "{}: ok ({} nodes, {} wires)",
                                    f.display(),
                                    check["nodes"],
                                    check["wires"]
                                );
                            } else {
                                for p in check["problems"].as_array().into_iter().flatten() {
                                    println!("{}: {}", f.display(), show(p));
                                }
                            }
                        }
                        check
                    }
                    _ => {
                        let run =
                            flow_run(ctx, f, &src, json!(input), false, Duration::from_secs(120))?;
                        if run["running"] == true {
                            return Err("Workflow is still running after 120 seconds".into());
                        }
                        if let Some(error) = run["error"].as_str() {
                            return Err(error.to_owned());
                        }
                        let r = &run["result"];
                        if !ctx.json && !r.is_null() {
                            match r {
                                JV::String(s) => println!("{s}"),
                                other => println!(
                                    "{}",
                                    serde_json::to_string_pretty(other).unwrap_or_default()
                                ),
                            }
                        }
                        json!({ "path": f, "result": r })
                    }
                };
                if ctx.json {
                    rows.push(row);
                }
            }
            if ctx.json {
                ctx.print(&JV::Array(rows));
            }
            if bad {
                return Err(String::new());
            }
        }
        Cmd::Install {
            from_app,
            dir,
            no_launch,
        } => {
            let out = if let Some(app) = &from_app {
                install::install_local(&ctx.paths, app, dir, !no_launch)?
            } else {
                let rel = install::latest(&ctx.paths)?;
                eprintln!("Installing Zwei {}…", rel.version);
                install::install(&ctx.paths, &rel, dir, !no_launch, None)?
            };
            if ctx.json {
                ctx.print(&out)
            } else {
                println!(
                    "Zwei {} installed at {}",
                    show(&out["version"]),
                    show(&out["app"])
                );
                println!("Choose optional access in Zwei’s Permissions window. Reopen it from the menu bar at any time.");
                if from_app.is_some() {
                    if let Some(cli) = out["cli"].as_str() {
                        println!(
                            "To uninstall, run '{}' uninstall",
                            cli.replace('\'', "'\"'\"'")
                        );
                    }
                }
            }
        }
        Cmd::Update {
            check,
            force,
            expect,
            report,
        } => {
            let rel = install::latest(&ctx.paths).inspect_err(|e| {
                if report {
                    install::report_update_error(&ctx.paths, e);
                }
            })?;
            if let Some(expected) = expect.filter(|v| *v != rel.version) {
                let why = format!(
                    "The release changed from {expected} to {}. Check for updates again.",
                    rel.version
                );
                if report {
                    install::report_update_error(&ctx.paths, &why);
                }
                return Err(why);
            }
            let current = zwei_core::VERSION;
            let available = install::newer(&rel.version, current);
            if check {
                let brew = install::via_brew();
                let unavailable = if brew {
                    Some("Run brew upgrade --cask zwei to update.".to_string())
                } else {
                    rel.unavailable()
                        .map(str::to_owned)
                        .or_else(|| rel.source_update_blocker())
                };
                let v = json!({ "current": current, "latest": rel.version, "available": available, "notes": rel.notes,
                                "brew": brew, "source_url": rel.source_url(), "unavailable": unavailable });
                if ctx.json {
                    ctx.print(&v)
                } else if let Some(why) = unavailable.as_deref().filter(|_| available) {
                    println!("{why}")
                } else if available && rel.source_url().is_some() {
                    println!(
                        "Zwei {} is available to build from source (you have {current})",
                        rel.version
                    )
                } else if available {
                    println!("Zwei {} is available (you have {current})", rel.version)
                } else {
                    println!("Zwei {current} is up to date")
                }
                return Ok(());
            }
            if !available && !force {
                if ctx.json {
                    ctx.print(&json!({ "version": current, "updated": false }));
                } else {
                    println!("Zwei {current} is up to date");
                }
                return Ok(());
            }
            eprintln!("Updating Zwei {current} → {}…", rel.version);
            let was = ctx.running();
            let out = install::update(&ctx.paths, &rel, was, report)?;
            if ctx.json {
                ctx.print(&out)
            } else {
                println!("Updated to Zwei {}", rel.version)
            }
        }
        Cmd::Uninstall { purge, yes } => {
            if purge && !yes && !std::io::stdin().is_terminal() {
                return Err(
                    "Add --yes to move your settings and data to the Trash without asking.".into(),
                );
            }
            if !yes && std::io::stdin().is_terminal() {
                eprint!(
                    "Remove Zwei{}? [y/N] ",
                    if purge {
                        " and move its settings and data to the Trash"
                    } else {
                        ""
                    }
                );
                let mut line = String::new();
                std::io::stdin()
                    .read_line(&mut line)
                    .map_err(|e| e.to_string())?;
                if !line.trim().eq_ignore_ascii_case("y") {
                    return Err(String::new());
                }
            }
            let mut out = install::uninstall(&ctx.paths, purge)?;
            if let Some(home) = editor::home_dir()
                .ok()
                .filter(|_| out["retained"].is_null())
            {
                out["editors"] = json!(editor::remove(&ctx.paths, &home, &[])?);
            }
            if ctx.json {
                ctx.print(&out)
            } else {
                for r in out["removed"].as_array().into_iter().flatten() {
                    println!("removed {}", show(r));
                }
                for r in out["editors"].as_array().into_iter().flatten() {
                    println!("{}", show(r));
                }
            }
            if !out["retained"].is_null() {
                return Err("Some files were kept. Review the paths above.".into());
            }
        }
        Cmd::App { action } => match action.as_str() {
            "start" => install::launch(
                &ctx.paths,
                &install::app_path().ok_or("Zwei is not installed")?,
            )?,
            "stop" => install::quit(&ctx.paths)?,
            "restart" => {
                install::quit(&ctx.paths)?;
                install::launch(
                    &ctx.paths,
                    &install::app_path().ok_or("Zwei is not installed")?,
                )?;
            }
            _ => {
                let up = ctx.running();
                let v = json!({ "running": up, "app": install::app_path(), "brew": install::via_brew() });
                if ctx.json {
                    ctx.print(&v)
                } else {
                    println!("{}", if up { "running" } else { "not running" });
                    if let Some(p) = install::app_path() {
                        println!("{}", p.display())
                    }
                }
            }
        },
        Cmd::Version => {
            let app = install::app_path()
                .and_then(|p| {
                    std::process::Command::new("defaults")
                        .arg("read")
                        .arg(p.join("Contents/Info"))
                        .arg("CFBundleShortVersionString")
                        .output()
                        .ok()
                })
                .map(|o| String::from_utf8_lossy(&o.stdout).trim().to_string())
                .unwrap_or_default();
            if ctx.json {
                ctx.print(&json!({ "cli": zwei_core::VERSION, "app": app }))
            } else {
                println!("zwei {}", zwei_core::VERSION);
                if !app.is_empty() {
                    println!("Zwei.app {app}")
                }
            }
        }
        Cmd::Mcp => mcp::serve(ctx.paths.clone())?,
        Cmd::Help { topic, print } => help::run(ctx, &topic.join(" "), print)?,
        Cmd::Completions { shell } => print!("{}", completion(&shell).unwrap_or_default()),
    }
    Ok(())
}

fn main() {
    let cli = Cli::parse();
    let mut ctx = Ctx {
        e: engine::Engine::new(Paths::discover(), Duration::from_secs(10)),
        json: cli.json,
    };
    let res = run(&mut ctx, cli.cmd);
    ctx.close();
    if let Err(e) = res {
        if !e.is_empty() {
            let _ = writeln!(std::io::stderr(), "zwei: {e}");
        }
        std::process::exit(1);
    }
}

pub fn completion(shell: &str) -> Option<String> {
    let mut cmd = Cli::command();
    if shell == "nu" {
        fn walk(c: &clap::Command, name: &str, out: &mut String) {
            out.push_str(&format!("export extern \"{name}\" [\n"));
            for a in c.get_arguments().filter(|a| !a.is_hide_set()) {
                let ty = if a.get_action().takes_values() {
                    ": string"
                } else {
                    ""
                };
                if let Some(l) = a.get_long() {
                    let s = a.get_short().map(|s| format!("(-{s})")).unwrap_or_default();
                    out.push_str(&format!("  --{l}{s}{ty}\n"));
                } else if a.is_positional() {
                    let id = a.get_id().as_str().replace('_', "-");
                    let many = a.get_num_args().is_some_and(|r| r.max_values() > 1);
                    out.push_str(&if many {
                        format!("  ...{id}: string\n")
                    } else {
                        format!("  {id}?: string\n")
                    });
                }
            }
            out.push_str("]\n");
            for sub in c.get_subcommands().filter(|s| !s.is_hide_set()) {
                walk(sub, &format!("{name} {}", sub.get_name()), out);
            }
        }
        cmd.build();
        let mut out = String::new();
        walk(&cmd, "zwei", &mut out);
        return Some(out);
    }
    let sh: clap_complete::Shell = shell.parse().ok()?;
    let mut out = Vec::new();
    clap_complete::generate(sh, &mut cmd, "zwei", &mut out);
    String::from_utf8(out).ok()
}
