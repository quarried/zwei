use crate::{show, table, Cli, Ctx};
use clap::CommandFactory;
use serde_json::{json, Value as JV};
use std::io::IsTerminal;

fn cli_markdown() -> String {
    fn walk(c: &clap::Command, path: &str, out: &mut String) {
        for s in c.get_subcommands().filter(|s| !s.is_hide_set()) {
            let name = format!("{path} {}", s.get_name());
            out.push_str(&format!("\n## {name}\n\n"));
            if let Some(a) = s.get_long_about().or(s.get_about()) {
                out.push_str(&format!("{a}.\n\n"));
            }
            if s.get_subcommands().next().is_some() {
                walk(s, &name, out);
                continue;
            }
            let args: Vec<&clap::Arg> = s
                .get_arguments()
                .filter(|a| {
                    !a.is_hide_set()
                        && !a.is_global_set()
                        && !["help", "version"].contains(&a.get_id().as_str())
                })
                .collect();
            let usage: Vec<String> = args
                .iter()
                .map(|a| {
                    let v = a
                        .get_value_names()
                        .and_then(|v| v.first())
                        .map(|v| v.to_string())
                        .unwrap_or_else(|| a.get_id().as_str().to_uppercase());
                    let many = matches!(a.get_num_args(), Some(r) if r.max_values() > 1);
                    let flag = !a.get_action().takes_values();
                    let body = match (a.get_long(), a.get_short()) {
                        (Some(l), _) if flag => format!("--{l}"),
                        (Some(l), _) => format!("--{l} <{v}>"),
                        (None, Some(s)) => format!("-{s}"),
                        _ => format!("<{v}>{}", if many { "..." } else { "" }),
                    };
                    if a.is_required_set() {
                        body
                    } else {
                        format!("[{body}]")
                    }
                })
                .collect();
            out.push_str(
                &format!("```sh\n{name} {}\n```\n\n", usage.join(" ")).replace(" \n", "\n"),
            );
            for a in args {
                let mut head = String::new();
                if let Some(s) = a.get_short() {
                    head.push_str(&format!("-{s}"));
                }
                if let Some(l) = a.get_long() {
                    if !head.is_empty() {
                        head.push_str(", ");
                    }
                    head.push_str(&format!("--{l}"));
                }
                if head.is_empty() {
                    head = a.get_id().as_str().to_uppercase();
                }
                let mut line = format!("- `{head}`");
                if let Some(h) = a.get_help() {
                    line.push_str(&format!(" — {h}"));
                }
                let pv: Vec<String> = a
                    .get_possible_values()
                    .iter()
                    .filter(|p| !p.is_hide_set())
                    .map(|p| p.get_name().to_string())
                    .collect();
                if !pv.is_empty() && pv.len() <= 12 {
                    line.push_str(&format!(
                        " One of: {}.",
                        pv.iter()
                            .map(|p| format!("`{p}`"))
                            .collect::<Vec<_>>()
                            .join(", ")
                    ));
                }
                let dv: Vec<String> = a
                    .get_default_values()
                    .iter()
                    .map(|d| d.to_string_lossy().into_owned())
                    .collect();
                if !dv.is_empty() && a.get_action().takes_values() {
                    line.push_str(&format!(" Default: `{}`.", dv.join(" ")));
                }
                out.push_str(&line);
                out.push('\n');
            }
            if name == "zwei flow" {
                for (action,help) in [
                    ("fmt","Format a workflow in place. Add `--stdout` to preview it without writing."),
                    ("check","Validate and lint a trusted workflow. Its top-level Lua runs during validation."),
                    ("run","Run a trusted workflow. Pass `--input TEXT` to supply the initial value."),
                ] {
                    out.push_str(&format!("\n### {name} {action}\n\n{help}\n\n```sh\n{name} {action} <FILES>...\n```\n"));
                }
            }
        }
    }
    let cmd = Cli::command();
    let mut out = String::from(
        "# CLI Reference\n\nEvery command accepts `--json` for machine-readable output. Commands talk to the running app; \
         when it isn't running, most of them start a headless engine on the same files.\n",
    );
    walk(&cmd, "zwei", &mut out);
    out
}

fn slug(s: &str) -> String {
    let mut out = String::new();
    for c in s.to_ascii_lowercase().chars() {
        if c.is_ascii_alphanumeric() {
            out.push(c);
        } else if !out.is_empty() && !out.ends_with('-') {
            out.push('-');
        }
    }
    out.trim_end_matches('-').to_string()
}

fn section(md: &str, anchor: &str) -> Option<String> {
    let mut out: Vec<&str> = Vec::new();
    let mut level = 0;
    let mut fenced = false;
    for line in md.lines() {
        if line.trim_start().starts_with("```") {
            fenced = !fenced;
        }
        let hashes = line.chars().take_while(|c| *c == '#').count();
        let head = !fenced && hashes > 0 && line[hashes..].starts_with(' ');
        if level > 0 && head && hashes <= level {
            break;
        }
        if level == 0 && head && slug(&line[hashes..]) == anchor {
            level = hashes;
        }
        if level > 0 {
            out.push(line);
        }
    }
    (level > 0).then(|| out.join("\n"))
}

pub(super) fn text(id: &str, anchor: &str, data: &JV) -> Result<String, String> {
    let missing = || format!("no section `{anchor}` in `{id}`");
    if id == "cli" {
        let md = cli_markdown();
        return if anchor.is_empty() {
            Ok(md)
        } else {
            section(&md, anchor).ok_or_else(missing)
        };
    }
    let text = data["text"].as_str().ok_or_else(missing)?;
    if anchor.is_empty() {
        return Ok(text.to_owned());
    }
    let headings = data["headings"].as_array().ok_or_else(missing)?;
    let mut iter = headings.iter();
    let h = iter.find(|h| h["anchor"] == anchor).ok_or_else(missing)?;
    let level = h["level"].as_u64().ok_or_else(missing)?;
    let first = h["line"].as_u64().ok_or_else(missing)?;
    let end = iter
        .find(|n| n["level"].as_u64().is_some_and(|v| v <= level))
        .and_then(|n| n["line"].as_u64())
        .unwrap_or(u64::MAX);
    Ok(text
        .lines()
        .skip(first.saturating_sub(1) as usize)
        .take(end.saturating_sub(first) as usize)
        .collect::<Vec<_>>()
        .join("\n"))
}

fn help_call(ctx: &mut Ctx, method: &str, args: JV) -> Result<JV, String> {
    match ctx.rpc(method, args.clone()) {
        Ok(v) if !v.is_null() || method == "help.page" => Ok(v),
        _ => {
            ctx.rpc("eval", json!({ "code": "require('zwei.help') and true" }))?;
            ctx.rpc(method, args)
        }
    }
}

pub(super) fn cli_topic(topic: &str) -> Option<String> {
    if topic.contains('#') || !topic.contains(' ') {
        return None;
    }
    let path = topic.strip_prefix("zwei ").unwrap_or(topic);
    let name = format!("zwei {path}");
    let md = cli_markdown();
    md.lines()
        .any(|line| {
            line.strip_prefix("## ")
                .or_else(|| line.strip_prefix("### "))
                == Some(&name)
        })
        .then(|| slug(&name))
}

pub(super) fn run(ctx: &mut Ctx, topic: &str, print: bool) -> Result<(), String> {
    let print = print || ctx.json || !std::io::stdout().is_terminal();
    if !print {
        ctx.app("help.open", json!({ "topic": topic }))?;
        return Ok(());
    }
    if topic.is_empty() {
        let pages = help_call(ctx, "help.pages", JV::Null)?;
        if ctx.json {
            ctx.print(&pages);
            return Ok(());
        }
        let rows: Vec<Vec<String>> = pages
            .as_array()
            .into_iter()
            .flatten()
            .map(|p| {
                vec![
                    show(&p["id"]),
                    show(&p["title"]),
                    p["summary"].as_str().unwrap_or("").to_string(),
                ]
            })
            .collect();
        table(&rows);
        return Ok(());
    }
    let r = match cli_topic(topic) {
        Some(anchor) => json!({"page":"cli","anchor":anchor}),
        None => help_call(ctx, "help.resolve", json!({ "topic": topic }))?,
    };
    let page = r["page"]
        .as_str()
        .ok_or_else(|| format!("no help for `{topic}`"))?
        .to_string();
    let data = if page == "cli" {
        JV::Null
    } else {
        help_call(ctx, "help.page", json!({"id":page,"anchor":r["anchor"]}))?
    };
    let text = text(&page, r["anchor"].as_str().unwrap_or(""), &data)?;
    if ctx.json {
        ctx.print(&json!({ "page": page, "anchor": r["anchor"], "text": text }));
    } else {
        println!("{}", text.trim_end());
    }
    Ok(())
}
