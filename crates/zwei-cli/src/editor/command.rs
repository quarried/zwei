use crate::{Ctx, EditorCmd};
use serde_json::{json, Value as JV};
use std::path::{Path, PathBuf};
use zwei_core::{paths::Paths, runtime};

fn vscode_dir() -> String {
    let manifest = runtime::EDITORS
        .iter()
        .find(|(n, _)| *n == "vscode/package.json")
        .and_then(|(_, s)| serde_json::from_str::<JV>(s).ok())
        .unwrap_or_default();
    let field = |k: &str| manifest[k].as_str().unwrap_or_default().to_string();
    format!(
        "{}.{}-{}",
        field("publisher"),
        field("name"),
        field("version")
    )
}

fn version(s: &str) -> Option<[u32; 3]> {
    let mut v = s.split('.');
    let parts = [
        v.next()?.parse().ok()?,
        v.next()?.parse().ok()?,
        v.next()?.parse().ok()?,
    ];
    (v.next().is_none() && s == format!("{}.{}.{}", parts[0], parts[1], parts[2])).then_some(parts)
}

fn prune_vscode(dest: &Path, dry: bool, details: &mut Vec<String>) -> bool {
    let Some((stem, current)) = dest
        .file_name()
        .and_then(|s| s.to_str())
        .and_then(|s| s.rsplit_once('-'))
    else {
        return false;
    };
    let Some(latest) = version(current) else {
        return false;
    };
    let mut changed = false;
    for old in std::fs::read_dir(dest.parent().unwrap())
        .into_iter()
        .flatten()
        .flatten()
    {
        let path = old.path();
        let file = old.file_name();
        let Some(v) = file
            .to_str()
            .and_then(|s| s.strip_prefix(stem))
            .and_then(|s| s.strip_prefix('-'))
        else {
            continue;
        };
        if version(v).is_none_or(|x| x >= latest) {
            continue;
        }
        if path.is_symlink() {
            details.push(format!("left symbolic link {} unchanged", path.display()));
            continue;
        }
        let mut files = Vec::new();
        for (key, text) in runtime::EDITORS {
            let Some(rel) = key.strip_prefix("vscode/") else {
                continue;
            };
            let file = path.join(rel);
            let expected = if rel == "package.json" {
                text.replacen(
                    &format!("\"version\": \"{current}\""),
                    &format!("\"version\": \"{v}\""),
                    1,
                )
            } else {
                text.to_string()
            };
            if file.is_symlink()
                || std::fs::read(&file).ok().as_deref() != Some(expected.as_bytes())
            {
                files.clear();
                break;
            }
            files.push(file);
        }
        if files.is_empty() || std::fs::read_dir(&path).map(|r| r.count()).ok() != Some(files.len())
        {
            details.push(format!(
                "left {} unchanged; check it before removing",
                path.display()
            ));
            continue;
        }
        changed = true;
        let status = if dry {
            "would remove"
        } else if files.iter().all(|file| std::fs::remove_file(file).is_ok())
            && std::fs::remove_dir(&path).is_ok()
        {
            "removed"
        } else {
            "could not fully remove"
        };
        details.push(format!("{status} {}", path.display()));
    }
    changed
}

fn copy_tree(prefix: &str, dest: &Path, keep_existing: bool, dry: bool) -> Result<usize, String> {
    let mut n = 0;
    for (name, src) in runtime::EDITORS {
        if let Some(rel) = name.strip_prefix(prefix) {
            let target = dest.join(rel);
            if target
                .ancestors()
                .take_while(|p| p.starts_with(dest))
                .any(Path::is_symlink)
            {
                return Err(format!(
                    "{}: check the symbolic link first",
                    target.display()
                ));
            }
            if keep_existing && target.symlink_metadata().is_ok()
                || std::fs::read(&target).ok().as_deref() == Some(src.as_bytes())
            {
                continue;
            }
            if !dry {
                zwei_core::writer::atomic(&target, src.as_bytes())
                    .map_err(|e| format!("{}: {e}", target.display()))?;
            }
            n += 1;
        }
    }
    Ok(n)
}

fn remove_tree(prefix: &str, dest: &Path, home: &Path) -> Vec<String> {
    let mut out = Vec::new();
    for (name, src) in runtime::EDITORS {
        if let Some(rel) = name.strip_prefix(prefix) {
            let target = dest.join(rel);
            if target
                .ancestors()
                .take_while(|p| p.starts_with(dest))
                .any(Path::is_symlink)
            {
                continue;
            }
            out.extend(super::drop_file(&target, src, home));
            if let Some(d) = target.parent() {
                super::prune(d, dest);
            }
        }
    }
    let _ = std::fs::remove_dir(dest);
    out
}

const EDITORS: [&str; 6] = ["nvim", "vscode", "zed", "claude", "codex", "cursor"];
const AGENTS: [&str; 4] = ["pi", "gemini", "opencode", "cursor-agent"];

fn targets(name: &str) -> Result<Vec<&'static str>, String> {
    Ok(match name {
        "all" => EDITORS
            .into_iter()
            .chain(["pi", "gemini", "opencode"])
            .collect(),
        "neovim" | "vim" => vec!["nvim"],
        "code" => vec!["vscode"],
        "cursor-agent" => vec!["cursor"],
        e => match EDITORS.iter().chain(&AGENTS).find(|t| **t == e) {
            Some(t) => vec![t],
            None => {
                return Err(format!(
                    "unknown target `{e}` ({}, {}, all)",
                    EDITORS.join(", "),
                    AGENTS.join(", ")
                ))
            }
        },
    })
}

fn editor_tree(e: &str, home: &Path, paths: &Paths) -> Option<PathBuf> {
    match e {
        "nvim" => Some(super::nvim_pack(home)),
        "vscode" => Some(home.join(".vscode/extensions").join(vscode_dir())),
        "zed" => Some(paths.config.join(".zed")),
        _ => None,
    }
}

pub(crate) fn remove(paths: &Paths, home: &Path, names: &[String]) -> Result<Vec<String>, String> {
    let mut list: Vec<&str> = Vec::new();
    if names.is_empty() {
        list.extend(targets("all")?);
    }
    for n in names {
        list.extend(targets(n)?);
    }
    list.dedup();
    let mut out = Vec::new();
    for e in list {
        let tree = editor_tree(e, home, paths);
        let lines = tree
            .iter()
            .flat_map(|d| remove_tree(&format!("{e}/"), d, home));
        out.extend(
            lines
                .chain(super::uninstall(e, home))
                .map(|l| format!("{e}: {l}")),
        );
    }
    Ok(out)
}

pub(crate) fn home_dir() -> Result<PathBuf, String> {
    std::env::var_os("HOME")
        .map(PathBuf::from)
        .filter(|h| h.is_absolute())
        .ok_or_else(|| "Set HOME to your home folder, then run this again.".into())
}

pub(crate) fn run(ctx: &mut Ctx, cmd: EditorCmd) -> Result<(), String> {
    let home = home_dir()?;
    if let EditorCmd::Uninstall { editors } = &cmd {
        let lines = remove(&ctx.paths, &home, editors)?;
        if ctx.json {
            ctx.print(&json!(lines))
        } else {
            for line in lines {
                println!("{line}")
            }
        }
        return Ok(());
    }
    let materialize = |ctx: &mut Ctx| {
        let types = ctx
            .rpc("types.options", JV::Null)
            .ok()
            .and_then(|v| v.as_str().map(String::from));
        runtime::materialize(&ctx.paths, types.as_deref().unwrap_or(""));
    };
    if !matches!(cmd, EditorCmd::Install { .. }) {
        materialize(ctx);
    }
    match cmd {
        EditorCmd::Source { dir } => {
            let dir = dir.unwrap_or_else(|| ctx.paths.data.join("source"));
            super::source(&ctx.paths, &dir)?;
            if ctx.json {
                ctx.print(&json!({"source":dir}));
            } else {
                println!("{}", dir.display());
            }
        }
        EditorCmd::Setup { dir } => {
            let dir = dir.unwrap_or_else(|| ctx.paths.config.clone());
            let source = ctx.paths.data.join("source");
            super::source(&ctx.paths, &source)?;
            let rc = runtime::editor_luarc(&ctx.paths, &dir)
                .map_err(|e| format!("{}: {e}", dir.display()))?;
            if ctx.json {
                ctx.print(&json!({"types":ctx.paths.types,"source":source,"luarc":rc}));
                return Ok(());
            }
            println!("types   {}", ctx.paths.types.display());
            println!("source  {}", source.display());
            println!("luarc   {}", rc.display());
        }
        EditorCmd::Uninstall { .. } => {}
        EditorCmd::Install { editor, dry_run } => {
            let mut results = Vec::new();
            let targets = targets(&editor)?;
            let mut plans = Vec::new();
            for &e in &targets {
                let check = super::install(e, &home, true).and_then(|lines| {
                    if let Some(dest) = editor_tree(e, &home, &ctx.paths) {
                        copy_tree(&format!("{e}/"), &dest, e == "zed", true)?;
                    }
                    Ok(lines)
                });
                if let Err(err) = check {
                    ctx.print(&json!([{"target":e,"error":err,"dry_run":dry_run}]));
                    return Err(format!("{e}: {err}"));
                }
                plans.push(check?);
            }
            if !dry_run {
                materialize(ctx);
            }
            for (e, plan) in targets.into_iter().zip(plans) {
                let lines = if dry_run {
                    plan
                } else {
                    super::install(e, &home, false)?
                };
                let mut changed = lines.iter().any(|line| line.changed);
                let mut details: Vec<_> = lines.into_iter().map(|line| line.detail).collect();
                if let Some(dest) = editor_tree(e, &home, &ctx.paths) {
                    let n = copy_tree(&format!("{e}/"), &dest, e == "zed", dry_run)?;
                    changed |= n != 0;
                    let verb = if dry_run { "would copy" } else { "copied" };
                    details.push(format!("{verb} {n} files → {}", dest.display()));
                    if e == "vscode" {
                        changed |= prune_vscode(&dest, dry_run, &mut details);
                    }
                }
                if !ctx.json {
                    for line in &details {
                        println!("{e}: {line}");
                    }
                }
                results.push(
                    json!({"target":e,"changed":changed,"dry_run":dry_run,"details":details}),
                );
            }
            ctx.print(&JV::Array(results));
        }
    }
    Ok(())
}
