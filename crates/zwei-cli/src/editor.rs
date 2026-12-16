mod command;

pub(crate) use command::{home_dir, remove, run};
use serde_json::{json, Map, Value as JV};
use std::path::{Path, PathBuf};
use std::process::Command;
use zwei_core::{paths::Paths, runtime};

fn pretty(v: &JV) -> String {
    serde_json::to_string_pretty(v).unwrap_or_default()
}

pub struct Change {
    pub changed: bool,
    pub detail: String,
}

fn change(detail: String) -> Change {
    Change {
        changed: true,
        detail,
    }
}
fn note(detail: String) -> Change {
    Change {
        changed: false,
        detail,
    }
}

pub fn source(paths: &Paths, dir: &Path) -> Result<usize, String> {
    let mut n = 0;
    for name in runtime::runtime_files()
        .into_iter()
        .filter(|n| n.starts_with("zwei/"))
    {
        let target = dir.join(name);
        let text = runtime::file(name).unwrap_or_default();
        if runtime::write_readonly(&target, &text)
            .map_err(|e| format!("{}: {e}", target.display()))?
        {
            n += 1;
        }
    }
    runtime::editor_luarc(paths, dir).map_err(|e| format!("{}: {e}", dir.display()))?;
    Ok(n)
}

pub fn exe() -> PathBuf {
    let me = std::env::current_exe().unwrap_or_else(|_| PathBuf::from("zwei"));
    let real = std::fs::canonicalize(&me).unwrap_or_else(|_| me.clone());
    match zwei_core::paths::which("zwei") {
        Some(p) if std::fs::canonicalize(&p).ok().as_ref() == Some(&real) => p,
        _ => me,
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
enum J {
    Open(u8),
    Close(u8),
    Colon,
    Comma,
    Str,
    Lit,
}

type Token = (J, usize, usize);

fn lex(s: &str) -> Result<Vec<Token>, String> {
    let b = s.as_bytes();
    let mut out = Vec::new();
    let mut i = 0;
    while i < b.len() {
        let c = b[i];
        let st = i;
        match c {
            b' ' | b'\t' | b'\n' | b'\r' => i += 1,
            b'/' if b.get(i + 1) == Some(&b'/') => {
                while i < b.len() && b[i] != b'\n' {
                    i += 1;
                }
            }
            b'/' if b.get(i + 1) == Some(&b'*') => {
                i += 2;
                while i + 1 < b.len() && !(b[i] == b'*' && b[i + 1] == b'/') {
                    i += 1;
                }
                if i + 1 >= b.len() {
                    return Err("unclosed block comment".into());
                }
                i += 2;
            }
            b'"' => {
                i += 1;
                while i < b.len() && b[i] != b'"' {
                    i += if b[i] == b'\\' { 2 } else { 1 };
                }
                i += 1;
                out.push((J::Str, st, i.min(b.len())));
            }
            b'{' | b'[' => {
                i += 1;
                out.push((J::Open(c), st, i));
            }
            b'}' | b']' => {
                i += 1;
                out.push((J::Close(c), st, i));
            }
            b':' => {
                i += 1;
                out.push((J::Colon, st, i));
            }
            b',' => {
                i += 1;
                out.push((J::Comma, st, i));
            }
            _ => {
                i += 1;
                while i < b.len()
                    && !matches!(
                        b[i],
                        b' ' | b'\t' | b'\n' | b'\r' | b',' | b'}' | b']' | b':' | b'/'
                    )
                {
                    i += 1;
                }
                out.push((J::Lit, st, i));
            }
        }
    }
    Ok(out)
}

fn indent(s: &str, pad: &str) -> String {
    s.replace('\n', &format!("\n{pad}"))
}

struct Config<'a> {
    text: &'a str,
    tokens: Vec<Token>,
    root: JV,
}

impl<'a> Config<'a> {
    fn parse(text: &'a str) -> Result<Self, String> {
        let tokens = lex(text)?;
        let mut plain = String::with_capacity(text.len());
        let mut keys = Vec::new();
        for (i, &(kind, start, end)) in tokens.iter().enumerate() {
            let next = tokens.get(i + 1).map(|t| t.0);
            let literal = &text[start..end];
            match kind {
                J::Open(b'{') => keys.push(std::collections::HashSet::new()),
                J::Close(b'}') => {
                    keys.pop();
                }
                J::Str if next == Some(J::Colon) => {
                    let key: String = serde_json::from_str(literal).map_err(|e| e.to_string())?;
                    if keys.last_mut().is_some_and(|set| !set.insert(key)) {
                        return Err(format!("duplicate key {literal}"));
                    }
                }
                J::Comma
                    if matches!(next, Some(J::Close(_)))
                        && i > 0
                        && matches!(tokens[i - 1].0, J::Str | J::Lit | J::Close(_)) =>
                {
                    continue
                }
                _ => {}
            }
            plain.push_str(literal);
            plain.push(' ');
        }
        let root: JV = serde_json::from_str(&plain).map_err(|e| format!("can't parse: {e}"))?;
        if !root.is_object() {
            return Err("not a JSON object".into());
        }
        Ok(Self { text, tokens, root })
    }

    fn member(&self, object: usize, name: &str) -> Option<usize> {
        let mut depth = 0;
        for (i, &(kind, start, end)) in self.tokens.iter().enumerate().skip(object + 1) {
            match kind {
                J::Open(_) => depth += 1,
                J::Close(_) if depth == 0 => break,
                J::Close(_) => depth -= 1,
                J::Str
                    if depth == 0
                        && self.tokens[i + 1].0 == J::Colon
                        && serde_json::from_str::<String>(&self.text[start..end]).ok()? == name =>
                {
                    return Some(i)
                }
                _ => {}
            }
        }
        None
    }

    fn remove(&self, key: usize) -> Result<String, String> {
        let mut depth = 0;
        let mut last = key + 2;
        for &(kind, _, _) in &self.tokens[last..] {
            match kind {
                J::Open(_) => depth += 1,
                J::Close(_) => depth -= 1,
                _ => {}
            }
            if depth == 0 {
                break;
            }
            last += 1;
        }
        let t = &self.tokens;
        let mut first = key;
        if t[last + 1].0 == J::Comma {
            last += 1;
        } else if t[first - 1].0 == J::Comma {
            first -= 1;
        }
        if t[first..=last]
            .windows(2)
            .any(|w| !self.text[w[0].2..w[1].1].trim().is_empty())
        {
            return Err("has comments in the registration".into());
        }
        let before = &self.text[..t[first].1];
        let after = &self.text[t[last].2..];
        let padding = &self.text[t[first - 1].2..t[first].1];
        let mut out = if padding.trim().is_empty() {
            before.trim_end()
        } else {
            before
        }
        .to_owned();
        out.push_str(after);
        Config::parse(&out)?;
        Ok(out)
    }
}

fn upsert(text: &str, top: &str, name: &str, val: &JV) -> Result<Option<String>, String> {
    if text.trim().is_empty() {
        return Ok(Some(pretty(&json!({ top: { name: val } })) + "\n"));
    }
    let cfg = Config::parse(text)?;
    let body = indent(&pretty(val), "    ");
    let (object, entry) = if let Some(t) = cfg.root.get(top) {
        let map = t
            .as_object()
            .ok_or_else(|| format!("`{top}` is not an object"))?;
        if let Some(existing) = map.get(name) {
            if existing == val {
                return Ok(None);
            }
            return Err(format!(
                "has a different `{top}.{name}` entry; replace it with\n\"{name}\": {}",
                pretty(val)
            ));
        }
        let key = cfg
            .member(0, top)
            .ok_or("could not locate the server table")?;
        (key + 2, format!("    \"{name}\": {body}"))
    } else {
        (0, format!("  \"{top}\": {{\n    \"{name}\": {body}\n  }}"))
    };
    let pos = cfg.tokens[object].2;
    let sep = if cfg.tokens[object + 1].0 == J::Close(b'}') {
        "\n"
    } else {
        ","
    };
    Ok(Some(format!(
        "{}\n{entry}{sep}{}",
        &text[..pos],
        &text[pos..]
    )))
}

fn tilde(p: &Path, home: &Path) -> String {
    match p.strip_prefix(home) {
        Ok(r) => format!("~/{}", r.display()),
        Err(_) => p.display().to_string(),
    }
}

fn read_config(path: &Path) -> Result<Option<String>, String> {
    match std::fs::read_to_string(path) {
        Ok(s) => Ok(Some(s)),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound && !path.is_symlink() => Ok(None),
        Err(e) => Err(format!("{}: {e}", path.display())),
    }
}

fn put(path: &Path, text: &str, home: &Path, dry: bool) -> Result<Change, String> {
    let old = read_config(path)?;
    let shown = tilde(path, home);
    if old.as_deref() == Some(text) {
        return Ok(note(format!("{shown}: unchanged")));
    }
    let verb = if old.is_some() { "update" } else { "create" };
    if dry {
        return Ok(change(format!("{shown}: would {verb}")));
    }
    if let Some(d) = path.parent() {
        std::fs::create_dir_all(d).map_err(|e| format!("{}: {e}", d.display()))?;
    }
    zwei_core::writer::atomic(path, text.as_bytes())
        .map_err(|e| format!("{}: {e}", path.display()))?;
    Ok(change(format!("{shown}: {verb}d")))
}

fn entry(path: &Path, top: &str, val: JV, home: &Path, dry: bool) -> Result<Change, String> {
    let text = read_config(path)?.unwrap_or_default();
    let shown = tilde(path, home);
    match upsert(&text, top, "zwei", &val).map_err(|e| format!("{shown}: {e}"))? {
        None => Ok(note(format!("{shown}: {top}.zwei unchanged"))),
        Some(new) => {
            let verb = if text.trim().is_empty() {
                "create"
            } else {
                "add"
            };
            if dry {
                return Ok(change(format!(
                    "{shown}: would {verb} {top}.zwei = {}",
                    serde_json::to_string(&val).unwrap_or_default()
                )));
            }
            zwei_core::writer::atomic(path, new.as_bytes())
                .map_err(|e| format!("{}: {e}", path.display()))?;
            Ok(change(format!("{shown}: set {top}.zwei")))
        }
    }
}

fn toml_upsert(text: &str, cmd: &str) -> Result<Option<String>, String> {
    let block = format!(
        "[mcp_servers.zwei]\ncommand = {}\nargs = [\"mcp\"]\n",
        serde_json::to_string(cmd).unwrap_or_default()
    );
    let refuse = || {
        Err(format!(
            "has an `mcp_servers.zwei` entry Zwei can't update; replace it with\n{block}"
        ))
    };
    let lines: Vec<&str> = text.lines().collect();
    let inside = continued(&lines);
    let key = |l: &str| {
        l.split('#')
            .next()
            .unwrap_or("")
            .replace([' ', '\t', '"', '\''], "")
    };
    let header = |i: usize| !inside[i] && lines[i].trim_start().starts_with('[');
    let mut ours = None;
    let mut table = String::new();
    for (i, l) in lines.iter().enumerate() {
        if inside[i] {
            continue;
        }
        let k = key(l);
        if header(i) {
            table = k;
            if table == "[mcp_servers.zwei]" {
                if ours.is_some() {
                    return refuse();
                }
                ours = Some(i);
            } else if table.starts_with("[mcp_servers.zwei.") || table.starts_with("[[mcp_servers")
            {
                return refuse();
            }
        } else if (table.is_empty()
            && ["mcp_servers=", "mcp_servers.zwei=", "mcp_servers.zwei."]
                .iter()
                .any(|p| k.starts_with(p)))
            || (table == "[mcp_servers]" && (k.starts_with("zwei=") || k.starts_with("zwei.")))
        {
            return refuse();
        }
    }
    let Some(s) = ours else {
        let mut out = text.trim_end().to_string();
        if !out.is_empty() {
            out.push_str("\n\n");
        }
        return Ok(Some(out + &block));
    };
    let end = (s + 1..lines.len())
        .find(|&i| header(i))
        .unwrap_or(lines.len());
    let mut e = end;
    while e > s + 1 && lines[e - 1].trim().is_empty() {
        e -= 1;
    }
    if lines[s..e].join("\n") + "\n" == block {
        return Ok(None);
    }
    refuse()
}

fn continued(lines: &[&str]) -> Vec<bool> {
    let (mut depth, mut quote) = (0i32, None::<&[u8]>);
    lines
        .iter()
        .map(|l| {
            let inside = depth > 0 || quote.is_some();
            let b = l.as_bytes();
            let mut i = if inside || !l.trim_start().starts_with('[') {
                0
            } else {
                b.len()
            };
            while i < b.len() {
                if let Some(q) = quote {
                    if b[i..].starts_with(q) {
                        quote = None;
                        i += q.len();
                    } else {
                        i += if q[0] == b'"' && b[i] == b'\\' { 2 } else { 1 };
                    }
                    continue;
                }
                match b[i] {
                    b'#' => break,
                    b'"' | b'\'' => {
                        let triple: &[u8] = if b[i] == b'"' { b"\"\"\"" } else { b"'''" };
                        if b[i..].starts_with(triple) {
                            quote = Some(triple);
                            i += 3;
                            continue;
                        }
                        let c = b[i];
                        i += 1;
                        while i < b.len() && b[i] != c {
                            i += if c == b'"' && b[i] == b'\\' { 2 } else { 1 };
                        }
                    }
                    b'[' => depth += 1,
                    b']' => depth -= 1,
                    _ => {}
                }
                i += 1;
            }
            inside
        })
        .collect()
}

fn claude_dir(home: &Path) -> PathBuf {
    std::env::var_os("CLAUDE_CONFIG_DIR")
        .map(PathBuf::from)
        .unwrap_or_else(|| home.join(".claude"))
}

fn claude_json(home: &Path) -> PathBuf {
    match std::env::var_os("CLAUDE_CONFIG_DIR") {
        Some(d) => PathBuf::from(d).join(".claude.json"),
        None => home.join(".claude.json"),
    }
}

fn codex_dir(home: &Path) -> PathBuf {
    std::env::var_os("CODEX_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| home.join(".codex"))
}

fn mcp_file(target: &str, home: &Path) -> Option<(PathBuf, &'static str)> {
    Some(match target {
        "gemini" => (home.join(".gemini/settings.json"), "mcpServers"),
        "opencode" => (home.join(".config/opencode/opencode.json"), "mcp"),
        "cursor" => (home.join(".cursor/mcp.json"), "mcpServers"),
        "vscode" => (
            home.join("Library/Application Support/Code/User/mcp.json"),
            "servers",
        ),
        "zed" => (home.join(".config/zed/settings.json"), "context_servers"),
        _ => return None,
    })
}

fn skill_files() -> impl Iterator<Item = (&'static str, &'static str)> {
    runtime::EDITORS
        .iter()
        .filter_map(|(name, src)| Some((name.strip_prefix("claude/skills/zwei/")?, *src)))
        .chain(std::iter::once(("guide.md", runtime::guide())))
}

fn skill(dir: &Path, home: &Path, dry: bool) -> Result<Vec<Change>, String> {
    skill_files()
        .map(|(rel, src)| put(&dir.join(rel), src, home, dry))
        .collect()
}

fn claude(home: &Path, cmd: &str, dry: bool) -> Result<Change, String> {
    let val = registration("claude", cmd);
    let path = claude_json(home);
    let plan = entry(&path, "mcpServers", val.clone(), home, true)?;
    let Some(bin) = zwei_core::paths::which("claude") else {
        return if dry {
            Ok(plan)
        } else {
            entry(&path, "mcpServers", val, home, false)
        };
    };
    let got = Command::new(&bin)
        .args(["mcp", "get", "zwei"])
        .output()
        .map_err(|e| format!("claude: {e}"))?;
    if got.status.success() {
        let output = String::from_utf8_lossy(&got.stdout);
        if !plan.changed
            && output.lines().any(|l| {
                l.trim()
                    .strip_prefix("Command:")
                    .is_some_and(|s| s.trim() == cmd)
            })
        {
            return Ok(plan);
        }
        return Err("Claude Code has another MCP server named zwei. Check `claude mcp get zwei` before changing it.".into());
    }
    if !plan.changed {
        return Err(
            "Claude Code could not verify the saved entry. Check `claude mcp get zwei`.".into(),
        );
    }
    let add = [
        "mcp",
        "add",
        "--transport",
        "stdio",
        "--scope",
        "user",
        "zwei",
        "--",
        cmd,
        "mcp",
    ];
    if dry {
        return Ok(change(format!("would run `claude {}`", add.join(" "))));
    }
    let o = Command::new(&bin)
        .args(add)
        .output()
        .map_err(|e| format!("claude: {e}"))?;
    if !o.status.success() {
        return Err(format!(
            "claude mcp add failed: {}",
            String::from_utf8_lossy(&o.stderr).trim()
        ));
    }
    Ok(change(
        "registered with `claude mcp add --scope user zwei`".into(),
    ))
}

fn zed_snippets(home: &Path) -> PathBuf {
    home.join(".config/zed/snippets/lua.json")
}

fn our_snippets() -> Map<String, JV> {
    runtime::EDITORS
        .iter()
        .find(|(n, _)| *n == "vscode/snippets.json")
        .and_then(|(_, s)| serde_json::from_str(s).ok())
        .unwrap_or_default()
}

fn snippets(path: &Path, home: &Path, dry: bool) -> Result<Change, String> {
    let ours = our_snippets();
    let text = match std::fs::read_to_string(path) {
        Ok(t) => t,
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => String::new(),
        Err(e) => return Err(format!("{}: {e}; left unchanged", tilde(path, home))),
    };
    let mut all: Map<String, JV> = if text.trim().is_empty() {
        Map::new()
    } else {
        match serde_json::from_str(&text) {
            Ok(m) => m,
            Err(_) => {
                return Ok(note(format!(
                    "{}: has comments; add the Zwei snippets by hand",
                    tilde(path, home)
                )))
            }
        }
    };
    let mut n = 0;
    for (k, v) in ours {
        if !all.contains_key(&k) {
            all.insert(k, v);
            n += 1;
        }
    }
    if n == 0 {
        return Ok(note(format!("{}: snippets unchanged", tilde(path, home))));
    }
    put(path, &(pretty(&JV::Object(all)) + "\n"), home, dry).map(|mut c| {
        c.detail.push_str(&format!(" ({n} snippets)"));
        c
    })
}

pub fn nvim_pack(home: &Path) -> PathBuf {
    let data = std::env::var_os("XDG_DATA_HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .unwrap_or_else(|| home.join(".local/share"));
    let profile = std::env::var_os("NVIM_APPNAME")
        .filter(|v| !v.is_empty())
        .unwrap_or_else(|| "nvim".into());
    data.join(profile).join("site/pack/zwei/start/zwei.nvim")
}

fn registration(target: &str, cmd: &str) -> JV {
    match target {
        "claude" => json!({"type":"stdio","command":cmd,"args":["mcp"],"env":{}}),
        "gemini" => json!({"command":cmd,"args":["mcp"]}),
        "opencode" => json!({"type":"local","command":[cmd,"mcp"],"enabled":true}),
        "zed" => json!({"command":cmd,"args":["mcp"],"env":{}}),
        _ => json!({"type":"stdio","command":cmd,"args":["mcp"]}),
    }
}

pub fn install(target: &str, home: &Path, dry: bool) -> Result<Vec<Change>, String> {
    let cmd = exe().to_string_lossy().into_owned();
    let mut out = Vec::new();
    match target {
        "claude" => {
            out.push(claude(home, &cmd, dry)?);
            out.extend(skill(&claude_dir(home).join("skills/zwei"), home, dry)?);
        }
        "codex" => {
            let dir = codex_dir(home);
            let path = dir.join("config.toml");
            let text = read_config(&path)?.unwrap_or_default();
            out.push(
                match toml_upsert(&text, &cmd)
                    .map_err(|e| format!("{}: {e}", tilde(&path, home)))?
                {
                    None => note(format!(
                        "{}: mcp_servers.zwei unchanged",
                        tilde(&path, home)
                    )),
                    Some(new) => put(&path, &new, home, dry)?,
                },
            );
            out.extend(skill(&dir.join("skills/zwei"), home, dry)?);
        }
        "pi" => out = skill(&home.join(".pi/agent/skills/zwei"), home, dry)?,
        "nvim" => out.push(note(format!(
            "lazy.nvim skips pack/*/start; add {{ dir = {:?}, lazy = false }} to your specs",
            nvim_pack(home)
        ))),
        _ => {
            if let Some((path, top)) = mcp_file(target, home) {
                out.push(entry(&path, top, registration(target, &cmd), home, dry)?);
                if target == "zed" {
                    out.push(snippets(&zed_snippets(home), home, dry)?);
                }
            }
        }
    }
    Ok(out)
}

pub fn drop_file(path: &Path, text: &str, home: &Path) -> Option<String> {
    let same = !path.is_symlink() && std::fs::read(path).ok()? == text.as_bytes();
    (same && std::fs::remove_file(path).is_ok()).then(|| format!("{}: removed", tilde(path, home)))
}

pub fn prune(dir: &Path, stop: &Path) {
    let mut d = Some(dir);
    while let Some(p) = d.filter(|p| p.starts_with(stop) && *p != stop) {
        if std::fs::remove_dir(p).is_err() {
            break;
        }
        d = p.parent();
    }
}

fn unskill(dir: &Path, home: &Path) -> Vec<String> {
    let out = skill_files()
        .filter_map(|(rel, src)| drop_file(&dir.join(rel), src, home))
        .collect();
    for (rel, _) in skill_files() {
        if let Some(d) = dir.join(rel).parent() {
            prune(d, dir);
        }
    }
    let _ = std::fs::remove_dir(dir);
    out
}

fn unentry(target: &str, path: &Path, top: &str, home: &Path) -> Option<String> {
    let text = std::fs::read_to_string(path).ok()?;
    let shown = tilde(path, home);
    let cfg = match Config::parse(&text) {
        Ok(cfg) => cfg,
        Err(e) => return Some(format!("{shown}: {e}; check `{top}.zwei` by hand")),
    };
    let expected = registration(target, &exe().to_string_lossy());
    let table = cfg.root.get(top)?.as_object()?;
    if table.get("zwei")? != &expected {
        return Some(format!(
            "{shown}: left `{top}.zwei`, which has been customized"
        ));
    }
    let parent = cfg.member(0, top)?;
    let key = cfg.member(parent + 2, "zwei")?;
    let done = if text == pretty(&json!({ top: { "zwei": expected } })) + "\n" {
        std::fs::remove_file(path)
    } else {
        let out = match cfg.remove(key) {
            Ok(out) => out,
            Err(e) => return Some(format!("{shown}: {e}; remove `{top}.zwei` by hand")),
        };
        zwei_core::writer::atomic(path, out.as_bytes())
    };
    Some(match done {
        Ok(()) => format!("{shown}: removed {top}.zwei"),
        Err(e) => format!("{shown}: {e}"),
    })
}

fn unsnippets(path: &Path, home: &Path) -> Option<String> {
    let mut all: Map<String, JV> =
        serde_json::from_str(&std::fs::read_to_string(path).ok()?).ok()?;
    let before = all.len();
    for (k, v) in our_snippets() {
        if all.get(&k) == Some(&v) {
            all.remove(&k);
        }
    }
    let n = before - all.len();
    if n == 0 {
        return None;
    }
    let shown = tilde(path, home);
    let done = if all.is_empty() {
        std::fs::remove_file(path)
    } else {
        zwei_core::writer::atomic(path, (pretty(&JV::Object(all)) + "\n").as_bytes())
    };
    Some(match done {
        Ok(()) => format!("{shown}: removed {n} snippets"),
        Err(e) => format!("{shown}: {e}"),
    })
}

fn untoml(path: &Path, home: &Path) -> Option<String> {
    let text = std::fs::read_to_string(path).ok()?;
    let lines: Vec<&str> = text.lines().collect();
    let inside = continued(&lines);
    let header = |i: usize| !inside[i] && lines[i].trim_start().starts_with('[');
    let s = (0..lines.len())
        .find(|&i| header(i) && lines[i].replace([' ', '\t'], "") == "[mcp_servers.zwei]")?;
    let e = (s + 1..lines.len())
        .find(|&i| header(i))
        .unwrap_or(lines.len());
    let shown = tilde(path, home);
    if !matches!(toml_upsert(&text, &exe().to_string_lossy()), Ok(None)) {
        return Some(format!(
            "{shown}: left `mcp_servers.zwei`; remove it by hand"
        ));
    }
    let mut out = lines[..s].join("\n");
    let rest = lines[e..].join("\n");
    if !rest.is_empty() {
        out = out.trim_end().to_string() + if out.trim().is_empty() { "" } else { "\n\n" } + &rest;
    }
    let out = out.trim_end().to_string() + if out.trim().is_empty() { "" } else { "\n" };
    let done = if out.is_empty() {
        std::fs::remove_file(path)
    } else {
        zwei_core::writer::atomic(path, out.as_bytes())
    };
    Some(match done {
        Ok(()) => format!("{shown}: removed mcp_servers.zwei"),
        Err(e) => format!("{shown}: {e}"),
    })
}

fn unclaude(home: &Path) -> Vec<String> {
    let mut out = unskill(&claude_dir(home).join("skills/zwei"), home);
    out.extend(unentry("claude", &claude_json(home), "mcpServers", home));
    out
}

pub fn uninstall(target: &str, home: &Path) -> Vec<String> {
    let mut out = match target {
        "claude" => unclaude(home),
        "codex" => {
            let dir = codex_dir(home);
            let mut out = unskill(&dir.join("skills/zwei"), home);
            out.extend(untoml(&dir.join("config.toml"), home));
            out
        }
        "pi" => unskill(&home.join(".pi/agent/skills/zwei"), home),
        "zed" => unsnippets(&zed_snippets(home), home).into_iter().collect(),
        _ => Vec::new(),
    };
    if let Some((path, top)) = mcp_file(target, home) {
        out.extend(unentry(target, &path, top, home));
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn preserve_custom_servers() {
        let cmd = "/tmp/Zwei Dev/zwei";
        let text = toml_upsert("model = 'demo'", cmd).unwrap().unwrap();
        assert!(toml_upsert(&text, cmd).unwrap().is_none());
        for custom in [
            text.replace(cmd, "helper"),
            text.replace("mcp\"", "extra\""),
            text + "# keep this\n",
        ] {
            assert!(toml_upsert(&custom, cmd).is_err());
        }
        let entry = registration("cursor", cmd);
        let mut custom = entry.clone();
        custom["env"] = json!({"MODE":"test"});
        let settings = json!({"mcpServers":{"zwei":custom}});
        assert!(upsert(&settings.to_string(), "mcpServers", "zwei", &entry).is_err());
    }

    #[test]
    fn edit_one_registration_in_place() {
        let entry = registration("cursor", "/tmp/Zwei Test/zwei");
        let text = r#"{
  "mcp\u0053ervers": { // Keep the user's server
    "other": {"opaque": 123456789012345678901, "args": [1,2,],},
  },
}"#;
        let updated = upsert(text, "mcpServers", "zwei", &entry).unwrap().unwrap();
        assert!(upsert(&updated, "mcpServers", "zwei", &entry)
            .unwrap()
            .is_none());
        let config = Config::parse(&updated).unwrap();
        let table = config.member(0, "mcpServers").unwrap() + 2;
        let key = config.member(table, "zwei").unwrap();
        assert_eq!(config.remove(key).unwrap(), text);
        for malformed in [
            r#"{"mcpServers": {}, "mcp\u0053ervers": {}}"#,
            r#"{"mcpServers": {,}}"#,
            r#"{} /*"#,
        ] {
            assert!(upsert(malformed, "mcpServers", "zwei", &entry).is_err());
        }
    }
}
