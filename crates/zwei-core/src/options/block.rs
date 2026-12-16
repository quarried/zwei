use super::{join, lua_key, lua_value, FENCE_BEGIN, FENCE_END};
use serde_json::{json, Map, Value as JV};
use std::collections::{HashMap, HashSet};

pub(super) fn index(
    block: &str,
    first: usize,
    keys: &mut HashMap<String, (usize, bool)>,
    protected: &mut HashMap<String, usize>,
) {
    let Some((b, root)) = Block::root(block) else {
        keys.insert(String::new(), (first, true));
        return;
    };
    let mut start = 0;
    let mut line = first;
    b.index(&root, "", keys, protected, &mut |at| {
        line += block[start..at].matches('\n').count();
        start = at;
        line
    });
}

pub(super) fn block_range(text: &str) -> Result<Option<std::ops::Range<usize>>, String> {
    let mut start = None;
    let mut range = None;
    let note = format!("{FENCE_BEGIN} (");
    for span in crate::flow::comment_lines(text) {
        let marker = text[span.clone()].trim();
        if marker == FENCE_BEGIN || marker.starts_with(&note) {
            if start.is_some() || range.is_some() {
                return Err("Remove the duplicate settings marker in init.lua and reload.".into());
            }
            start = Some(span.start);
        } else if marker == FENCE_END {
            let begin = start
                .take()
                .ok_or("Add a matching settings begin marker in init.lua and reload.")?;
            range = Some(begin..span.end);
        }
    }
    if start.is_some() {
        return Err(format!("Add `{FENCE_END}` to init.lua and reload."));
    }
    Ok(range)
}

type Span = std::ops::Range<usize>;

#[derive(Debug)]
enum Val {
    Lit(JV),
    Table(Tbl),
    Code,
}

#[derive(Debug)]
struct Entry {
    key: Option<String>,
    start: usize,
    vstart: usize,
    vend: usize,
    end: usize,
    sep: bool,
    val: Val,
}

#[derive(Debug)]
struct Tbl {
    open: usize,
    close: usize,
    entries: Vec<Entry>,
}

struct Block<'a> {
    src: &'a str,
    toks: Vec<crate::flow::Tok>,
    comments: Vec<Span>,
    i: usize,
}

impl<'a> Block<'a> {
    fn new(src: &'a str) -> Block<'a> {
        let (comments, toks) = crate::flow::lex(src)
            .into_iter()
            .partition::<Vec<_>, _>(|t| t.kind == crate::flow::Tk::Comment);
        Block {
            src,
            comments: comments.iter().map(|t| t.start..t.end).collect(),
            toks,
            i: 0,
        }
    }

    fn at(&self, k: usize) -> &str {
        self.toks.get(k).map_or("", |t| &self.src[t.start..t.end])
    }

    fn root(src: &'a str) -> Option<(Block<'a>, Tbl)> {
        let mut b = Block::new(src);
        let k = (0..b.toks.len()).rev().find(|&k| {
            b.at(k) == "zwei"
                && b.at(k + 1) == "."
                && b.at(k + 2) == "settings"
                && (b.at(k + 3) == "{" || (b.at(k + 3) == "(" && b.at(k + 4) == "{"))
        })?;
        b.i = k + if b.at(k + 3) == "(" { 4 } else { 3 };
        let t = b.table()?;
        Some((b, t))
    }

    fn table(&mut self) -> Option<Tbl> {
        let open = self.toks.get(self.i)?.start;
        self.i += 1;
        let mut entries = Vec::new();
        loop {
            let start = self.toks.get(self.i)?.start;
            if self.at(self.i) == "}" {
                self.i += 1;
                return Some(Tbl {
                    open,
                    close: start,
                    entries,
                });
            }
            let mut key = None;
            let mut code = false;
            if self.toks[self.i].kind == crate::flow::Tk::Name && self.at(self.i + 1) == "=" {
                key = Some(self.at(self.i).to_string());
                self.i += 2;
            } else if self.at(self.i) == "[" {
                let k = self.i + 1;
                match self.toks.get(k) {
                    Some(t)
                        if t.kind == crate::flow::Tk::Str
                            && self.at(k + 1) == "]"
                            && self.at(k + 2) == "=" =>
                    {
                        key = crate::flow::decode_string(self.at(k));
                        code = key.is_none();
                        self.i = k + 3;
                    }
                    _ => code = true,
                }
            }
            let vstart = self.toks.get(self.i)?.start;
            let first = self.i;
            let mut val = Val::Code;
            if !code && self.at(self.i) == "{" {
                if let Some(t) = self
                    .table()
                    .filter(|_| matches!(self.at(self.i), "," | ";" | "}"))
                {
                    val = Val::Table(t);
                } else {
                    self.i = first;
                }
            }
            if matches!(val, Val::Code) {
                self.skip();
                if !code {
                    if let Some(v) = self.literal(first, self.i) {
                        val = Val::Lit(v);
                    }
                }
            }
            if self.i == first {
                return None;
            }
            let vend = self.toks[self.i - 1].end;
            let sep = matches!(self.at(self.i), "," | ";");
            if sep {
                self.i += 1;
            } else if self.at(self.i) != "}" {
                return None;
            }
            entries.push(Entry {
                key,
                start,
                vstart,
                vend,
                end: self.toks[self.i - 1].end,
                sep,
                val,
            });
        }
    }

    fn skip(&mut self) {
        let mut depth = 0i32;
        while let Some(t) = self.toks.get(self.i) {
            let s = &self.src[t.start..t.end];
            let name = t.kind == crate::flow::Tk::Name;
            if depth == 0 && t.kind == crate::flow::Tk::Sym && matches!(s, "," | ";" | "}") {
                return;
            }
            match s {
                "(" | "{" | "[" if !name => depth += 1,
                ")" | "}" | "]" if !name => depth -= 1,
                "function" | "if" | "do" | "repeat" if name => depth += 1,
                "end" | "until" if name => depth -= 1,
                _ => {}
            }
            self.i += 1;
        }
    }

    fn literal(&self, a: usize, b: usize) -> Option<JV> {
        let toks: Vec<&crate::flow::Tok> = self.toks[a..b].iter().collect();
        crate::flow::scalar(self.src, &toks, true)
    }

    fn line_start(&self, at: usize) -> usize {
        self.src[..at].rfind('\n').map_or(0, |i| i + 1)
    }

    fn indent(&self, at: usize) -> &str {
        let s = &self.src[self.line_start(at)..];
        &s[..s.len() - s.trim_start_matches([' ', '\t']).len()]
    }

    fn owns_line(&self, at: usize) -> bool {
        self.src[self.line_start(at)..at].trim().is_empty()
    }

    fn rest_of_line(&self, at: usize) -> Option<usize> {
        let tail = &self.src[at..];
        let blank = tail.len() - tail.trim_start_matches([' ', '\t', '\r']).len();
        let mut j = at + blank;
        if let Some(c) = self.comments.iter().find(|c| c.start == j) {
            if self.src[c.clone()].contains('\n') {
                return None;
            }
            j = c.end;
            j += self.src[j..].len() - self.src[j..].trim_start_matches([' ', '\t', '\r']).len();
        }
        match self.src.as_bytes().get(j) {
            Some(b'\n') => Some(j + 1),
            None => Some(j),
            _ => None,
        }
    }

    fn removal(&self, t: &Tbl, idx: usize) -> Span {
        let e = &t.entries[idx];
        if self.owns_line(e.start) {
            if let Some(end) = self.rest_of_line(e.end) {
                return self.line_start(e.start)..end;
            }
        }
        if e.sep {
            let tail = &self.src[e.end..t.close];
            return e.start..e.end + tail.len() - tail.trim_start_matches([' ', '\t']).len();
        }
        e.start..e.end
    }

    fn commented(&self, t: &Tbl, except: &Span) -> bool {
        self.comments
            .iter()
            .any(|c| c.start > t.open && c.start < t.close && !except.contains(&c.start))
    }

    fn lead(&self, t: &Tbl, at: usize) -> usize {
        let mut start = self.line_start(at);
        while start > t.open + 1 {
            let prev = self.line_start(start - 1);
            if prev <= t.open || !self.src[prev..start].trim_start().starts_with("--") {
                break;
            }
            start = prev;
        }
        start
    }
}

enum Change {
    Same,
    Edit(Vec<(Span, String)>),
    Empty,
}

fn short(s: &str) -> bool {
    !s.contains('\n') && s.len() <= 72
}

pub(super) fn render(v: &JV, indent: &str, unit: &str, inline: bool) -> String {
    let inner = format!("{indent}{unit}");
    match v {
        JV::Array(a) if a.is_empty() => "{}".into(),
        JV::Object(o) if o.is_empty() => "{}".into(),
        JV::Array(a) => {
            let items: Vec<String> = a.iter().map(|x| render(x, &inner, unit, inline)).collect();
            let one = format!("{{ {} }}", items.join(", "));
            if inline || (short(&one) && a.iter().all(|x| !x.is_object() && !x.is_array())) {
                return one;
            }
            let mut out = String::from("{\n");
            for x in items {
                out.push_str(&format!("{inner}{x},\n"));
            }
            out + indent + "}"
        }
        JV::Object(o) => {
            let mut keys: Vec<&String> = o.keys().collect();
            keys.sort();
            let items: Vec<String> = keys
                .iter()
                .map(|k| format!("{} = {}", lua_key(k), render(&o[*k], &inner, unit, inline)))
                .collect();
            if inline {
                return format!("{{ {} }}", items.join(", "));
            }
            let mut out = String::from("{\n");
            for x in items {
                out.push_str(&format!("{inner}{x},\n"));
            }
            out + indent + "}"
        }
        v => {
            let mut out = String::new();
            lua_value(&mut out, v, 0);
            out
        }
    }
}

fn nest(rest: &[&str], v: JV) -> JV {
    rest.iter().rev().fold(v, |v, k| {
        let mut m = Map::new();
        m.insert((*k).to_string(), v);
        JV::Object(m)
    })
}

impl Block<'_> {
    fn index(
        &self,
        table: &Tbl,
        prefix: &str,
        keys: &mut HashMap<String, (usize, bool)>,
        protected: &mut HashMap<String, usize>,
        line: &mut impl FnMut(usize) -> usize,
    ) -> bool {
        let mut locked = false;
        for entry in &table.entries {
            let at = line(entry.start);
            let Some(name) = &entry.key else {
                if self.src[entry.start..].starts_with('[') {
                    keys.insert(prefix.into(), (at, true));
                    locked = true;
                }
                if let Val::Table(t) = &entry.val {
                    locked |= !literal_table(t);
                }
                locked |= matches!(entry.val, Val::Code);
                continue;
            };
            for (i, _) in name.match_indices('.') {
                protected.insert(join(prefix, &name[..i]), at);
            }
            let key = join(prefix, name);
            let code = matches!(entry.val, Val::Code);
            if keys.insert(key.clone(), (at, code)).is_some() {
                keys.insert(key.clone(), (at, true));
                locked = true;
            }
            let comment = self.comments.partition_point(|c| c.start < entry.start);
            let inside = self
                .comments
                .get(comment)
                .is_some_and(|c| c.start < entry.vend);
            let nested = match &entry.val {
                Val::Table(t) => self.index(t, &key, keys, protected, line),
                _ => false,
            };
            if inside || nested {
                protected.insert(key, at);
            }
            locked |= code || inside || nested;
        }
        locked
    }

    fn unit(&self, t: &Tbl) -> String {
        let outer = self.indent(t.open);
        t.entries
            .iter()
            .find(|e| self.owns_line(e.start))
            .map(|e| self.indent(e.start))
            .and_then(|i| i.strip_prefix(outer).filter(|u| !u.is_empty()))
            .unwrap_or("  ")
            .to_string()
    }

    fn insert(&self, t: &Tbl, key: &str, v: &JV, unit: &str) -> Vec<(Span, String)> {
        let outer = self.indent(t.open).to_string();
        let multi = self.src[t.open..t.close].contains('\n');
        let field = |indent: &str, inline: bool| {
            format!("{} = {}", lua_key(key), render(v, indent, unit, inline))
        };
        if !multi && !self.commented(t, &(0..0)) {
            if t.entries.is_empty() {
                let inner = format!("{outer}{unit}");
                return vec![(
                    t.open..t.close + 1,
                    format!("{{\n{inner}{},\n{outer}}}", field(&inner, false)),
                )];
            }
            let text = field("", true);
            if let Some(e) = t
                .entries
                .iter()
                .find(|e| e.key.as_deref().is_some_and(|k| k > key))
            {
                return vec![(e.start..e.start, format!("{text}, "))];
            }
            let last = t.entries.last().unwrap();
            return vec![if last.sep {
                (last.end..last.end, format!(" {text},"))
            } else {
                (last.vend..last.vend, format!(", {text}"))
            }];
        }
        let indent = t
            .entries
            .iter()
            .find(|e| self.owns_line(e.start))
            .map_or(format!("{outer}{unit}"), |e| {
                self.indent(e.start).to_string()
            });
        let line = format!("{indent}{},\n", field(&indent, false));
        let after = t
            .entries
            .iter()
            .find(|e| self.owns_line(e.start) && e.key.as_deref().is_some_and(|k| k > key));
        if let Some(e) = after {
            let at = self.lead(t, e.start);
            return vec![(at..at, line)];
        }
        let (p, comma) = match t.entries.last() {
            Some(l) => (l.end, if l.sep { "" } else { "," }),
            None => (t.open + 1, ""),
        };
        match self.rest_of_line(p).filter(|&at| at <= t.close) {
            Some(at) if comma.is_empty() => vec![(at..at, line)],
            Some(at) => vec![(p..p, comma.into()), (at..at, line)],
            None => vec![(p..p, format!("{comma}\n{}", line.trim_end_matches('\n')))],
        }
    }

    fn set(
        &self,
        t: &Tbl,
        segs: &[&str],
        v: Option<&JV>,
        line: &dyn Fn(usize) -> usize,
    ) -> Result<Change, String> {
        let unit = self.unit(t);
        let found = t
            .entries
            .iter()
            .enumerate()
            .filter_map(|(i, e)| {
                let k = e.key.as_deref()?;
                let n = k.split('.').count();
                (n <= segs.len() && segs[..n].join(".") == k).then_some((n, i))
            })
            .max();
        let Some((n, idx)) = found else {
            let Some(v) = v else {
                return Ok(Change::Same);
            };
            let head = format!("{}.", segs[0]);
            let dotted = t
                .entries
                .iter()
                .any(|e| e.key.as_deref().is_some_and(|k| k.starts_with(&head)));
            let (key, rest) = if dotted {
                (segs.join("."), &segs[segs.len()..])
            } else {
                (segs[0].to_string(), &segs[1..])
            };
            return Ok(Change::Edit(self.insert(
                t,
                &key,
                &nest(rest, v.clone()),
                &unit,
            )));
        };
        let e = &t.entries[idx];
        let remove = |t: &Tbl| {
            let span = self.removal(t, idx);
            if t.entries.len() == 1 && !self.commented(t, &span) {
                Change::Empty
            } else {
                Change::Edit(vec![(span, String::new())])
            }
        };
        let computed = || {
            Err(format!(
                "init.lua line {} computes this setting. Edit it there.",
                line(e.start)
            ))
        };
        let whole = n == segs.len();
        match (&e.val, whole, v) {
            (Val::Code, _, _) => computed(),
            (_, true, None) => Ok(remove(t)),
            (Val::Table(sub), false, _) => match self.set(sub, &segs[n..], v, line)? {
                Change::Empty => Ok(remove(t)),
                c => Ok(c),
            },
            (_, _, Some(v)) => {
                let v = nest(&segs[n..], v.clone());
                let text = render(
                    &v,
                    self.indent(e.start),
                    &unit,
                    !self.src[t.open..t.close].contains('\n'),
                );
                Ok(if self.src[e.vstart..e.vend] == text {
                    Change::Same
                } else {
                    Change::Edit(vec![(e.vstart..e.vend, text)])
                })
            }
            (_, _, None) => Ok(Change::Same),
        }
    }
}

fn walk_block(t: &Tbl, prefix: &str, out: &mut Vec<(String, usize, Option<JV>)>) {
    for e in &t.entries {
        let Some(k) = &e.key else { continue };
        let key = if prefix.is_empty() {
            k.clone()
        } else {
            format!("{prefix}.{k}")
        };
        match &e.val {
            Val::Lit(v) => out.push((key, e.start, Some(v.clone()))),
            Val::Code => out.push((key, e.start, None)),
            Val::Table(sub) => {
                out.push((key.clone(), e.start, Some(table_json(sub))));
                walk_block(sub, &key, out);
            }
        }
    }
}

fn table_json(t: &Tbl) -> JV {
    let mut arr = Vec::new();
    let mut map = Map::new();
    for e in &t.entries {
        let v = match &e.val {
            Val::Lit(v) => v.clone(),
            Val::Table(sub) => table_json(sub),
            Val::Code => JV::Null,
        };
        match &e.key {
            Some(k) => {
                map.insert(k.clone(), v);
            }
            None => arr.push(v),
        }
    }
    if map.is_empty() {
        JV::Array(arr)
    } else {
        JV::Object(map)
    }
}

fn literal_table(t: &Tbl) -> bool {
    t.entries.iter().all(|entry| match &entry.val {
        Val::Code => false,
        Val::Table(t) => literal_table(t),
        Val::Lit(_) => true,
    })
}

pub(super) fn remove_entries(block: &str, keys: &HashSet<&str>) -> Result<String, String> {
    fn collect(b: &Block<'_>, t: &Tbl, prefix: &str, keys: &HashSet<&str>, spans: &mut Vec<Span>) {
        for (i, entry) in t.entries.iter().enumerate() {
            let Some(name) = &entry.key else { continue };
            let key = join(prefix, name);
            if keys.contains(key.as_str()) {
                spans.push(b.removal(t, i));
            } else if let Val::Table(sub) = &entry.val {
                collect(b, sub, &key, keys, spans);
            }
        }
    }
    let (b, root) = Block::root(block).ok_or("Fix the settings block in init.lua and reload.")?;
    let mut spans = Vec::new();
    collect(&b, &root, "", keys, &mut spans);
    if spans.len() != keys.len() {
        return Err("Check for duplicate settings in init.lua and reload.".into());
    }
    let mut out = block.to_owned();
    for span in spans.into_iter().rev() {
        out.replace_range(span, "");
    }
    check_block(&out)?;
    Ok(out)
}

fn check_block(out: &str) -> Result<(), String> {
    mlua::Lua::new()
        .load(out)
        .set_name("=settings")
        .into_function()
        .map(|_| ())
        .map_err(|e| {
            format!(
                "Zwei stopped a settings write that would break init.lua ({e}). Edit it by hand."
            )
        })
}

pub(super) fn edit_block(
    block: &str,
    key: &str,
    value: Option<&JV>,
    line: &dyn Fn(usize) -> usize,
) -> Result<String, String> {
    let broken = || {
        "Zwei can't find `zwei.settings { … }` in the settings block. Fix init.lua and reload."
            .to_string()
    };
    let (b, root) = Block::root(block).ok_or_else(broken)?;
    let segs: Vec<&str> = key.split('.').collect();
    let mut edits = match b.set(&root, &segs, value, line)? {
        Change::Same => return Ok(block.to_string()),
        Change::Edit(e) => e,
        Change::Empty => vec![(root.open..root.close + 1, "{}".to_string())],
    };
    edits.sort_by_key(|(r, _)| std::cmp::Reverse(r.start));
    let mut out = block.to_string();
    for (r, s) in edits {
        out.replace_range(r, &s);
    }
    check_block(&out)?;
    let tree = |s: &str| -> Option<Vec<(String, Option<JV>)>> {
        let (_, t) = Block::root(s)?;
        let mut v = Vec::new();
        walk_block(&t, "", &mut v);
        Some(v.into_iter().map(|(k, _, v)| (k, v)).collect())
    };
    let (before, after) = (
        tree(block).ok_or_else(broken)?,
        tree(&out).ok_or_else(broken)?,
    );
    let other = |v: &[(String, Option<JV>)]| -> Vec<(String, Option<JV>)> {
        let mut v: Vec<_> = v
            .iter()
            .filter(|(k, _)| {
                k != key && !k.starts_with(&format!("{key}.")) && !key.starts_with(&format!("{k}."))
            })
            .cloned()
            .collect();
        v.sort_by(|a, b| a.0.cmp(&b.0));
        v.dedup_by(|a, b| a.0 == b.0);
        v.into_iter()
            .map(|(k, v)| (k, v.map(|v| norm(&v))))
            .collect()
    };
    let mut got = after.iter().filter(|(k, _)| k == key).map(|(_, v)| v);
    let ok = other(&before) == other(&after)
        && match value {
            Some(v) => got.any(|g| g.as_ref().map(norm) == Some(norm(v))),
            None => got.next().is_none(),
        };
    if !ok {
        return Err(
            "Zwei couldn't update the settings block safely. Edit init.lua by hand.".into(),
        );
    }
    Ok(out)
}

fn norm(v: &JV) -> JV {
    match v {
        JV::Object(o) if o.is_empty() => JV::Array(Vec::new()),
        JV::Object(o) => JV::Object(o.iter().map(|(k, v)| (k.clone(), norm(v))).collect()),
        JV::Array(a) => JV::Array(a.iter().map(norm).collect()),
        JV::Number(n) => n.as_f64().map_or(v.clone(), |f| json!(f)),
        v => v.clone(),
    }
}
