mod block;
mod value;

use block::{block_range, edit_block, remove_entries, render};
use serde_json::{json, Map, Value as JV};
use std::collections::{HashMap, HashSet};
use std::path::PathBuf;
use value::supported_chord;
pub use value::{
    coerce, coerce_loaded, format_duration, lua_key, lua_string, lua_value, parse_duration,
};

#[derive(Clone, Default)]
pub struct OptionDef {
    pub key: String,
    pub kind: String,
    pub default: JV,
    pub title: String,
    pub choices: Vec<String>,
    pub choice_titles: HashMap<String, String>,
    pub provider: String,
    pub min: Option<f64>,
    pub max: Option<f64>,
    pub step: Option<f64>,
    pub unit: String,
    pub group: String,
    pub page: String,
    pub tab: String,
    pub subgroup: String,
    pub order: i64,
    pub package: String,
    pub hidden: bool,
}

impl OptionDef {
    pub fn label(&self) -> std::borrow::Cow<'_, str> {
        if self.title.is_empty() {
            title_case(self.key.rsplit('.').next().unwrap_or("")).into()
        } else {
            self.title.as_str().into()
        }
    }

    pub fn page_id(&self) -> &str {
        if self.page.is_empty() {
            self.key.split('.').next().unwrap_or("")
        } else {
            &self.page
        }
    }
}

#[derive(Clone, Default)]
pub struct Page {
    pub id: String,
    pub title: String,
    pub icon: String,
    pub group: String,
    pub order: i64,
}

#[derive(Clone)]
struct Location {
    path: String,
    line: usize,
    literal: Option<std::ops::Range<usize>>,
}

#[derive(Clone, Default)]
pub struct Options {
    pub defs: Vec<OptionDef>,
    index: HashMap<String, usize>,
    groups: HashMap<String, ()>,
    user_raw: Map<String, JV>,
    declared_raw: Vec<Map<String, JV>>,
    dotted: bool,
    user: Map<String, JV>,
    user_loaded: bool,
    declared: Map<String, JV>,
    twice: Vec<String>,
    locations: HashMap<String, Location>,
    source: String,
    disk_block: Option<String>,
    read_error: Option<String>,
    session: Map<String, JV>,
    themes: Vec<(String, Map<String, JV>)>,
    pages: Vec<Page>,
    path: PathBuf,
    backed_up: bool,
    staging: bool,
    protected: HashMap<String, usize>,
    block_keys: HashMap<String, (usize, bool)>,
    block_line: usize,
    cache: std::cell::RefCell<HashMap<String, JV>>,
}

pub const FENCE_BEGIN: &str = "-- zwei:settings begin";
pub const FENCE_END: &str = "-- zwei:settings end";

fn resolved_config(path: &std::path::Path) -> Result<PathBuf, String> {
    match path.canonicalize() {
        Ok(real) => Ok(real),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound && !path.is_symlink() => {
            let parent = path.parent().ok_or("Missing configuration directory")?;
            Ok(parent
                .canonicalize()
                .map_err(|e| e.to_string())?
                .join(path.file_name().ok_or("Missing configuration file")?))
        }
        Err(e) => Err(format!("{}: {e}", path.display())),
    }
}

fn read_config(path: &std::path::Path) -> Result<String, String> {
    match std::fs::read_to_string(path) {
        Ok(s) => Ok(s),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(String::new()),
        Err(e) => Err(format!("{}: {e}", path.display())),
    }
}

impl Options {
    pub fn new(path: PathBuf) -> Options {
        Options {
            path,
            ..Default::default()
        }
    }

    pub fn reset(&mut self) {
        let backed_up = self.backed_up;
        *self = Options::new(std::mem::take(&mut self.path));
        self.backed_up = backed_up;
    }

    pub fn startup(&mut self) -> (String, Option<String>) {
        let result = read_config(&self.path).and_then(|text| {
            self.source = text.clone();
            let Some(range) = block_range(&text)? else {
                return Ok((String::new(), None));
            };
            let block = text[range.clone()].to_string();
            let mut rest = String::with_capacity(text.len());
            rest.push_str(&text[..range.start]);
            rest.extend(block.bytes().filter(|&c| c == b'\n').map(|_| '\n'));
            rest.push_str(&text[range.end..]);
            self.disk_block = Some(block.clone());
            self.index_block();
            Ok((block, Some(rest)))
        });
        result.unwrap_or_else(|e| {
            self.read_error = Some(e);
            (String::new(), None)
        })
    }

    pub fn load_user(&mut self, tree: JV, managed: bool) {
        let values = tree.as_object().cloned().unwrap_or_default();
        self.dotted |= has_dots(&values);
        if managed {
            self.user_raw = values;
            self.user_loaded = true;
        } else {
            self.declared_raw.push(values);
        }
        self.normalize();
    }

    fn normalize(&mut self) {
        let mut twice = Vec::new();
        self.user = self.expand(&self.user_raw, &mut twice);
        self.twice = twice;
        fn merge(
            index: &HashMap<String, usize>,
            prefix: &str,
            to: &mut Map<String, JV>,
            from: Map<String, JV>,
        ) {
            for (key, value) in from {
                let full = join(prefix, &key);
                if !index.contains_key(&full) {
                    if let JV::Object(incoming) = value {
                        if let Some(JV::Object(existing)) = to.get_mut(&key) {
                            merge(index, &full, existing, incoming);
                        } else {
                            to.insert(key, JV::Object(incoming));
                        }
                        continue;
                    }
                }
                to.insert(key, value);
            }
        }
        let mut declared = Map::new();
        for raw in &self.declared_raw {
            let tree = self.expand(raw, &mut Vec::new());
            merge(&self.index, "", &mut declared, tree);
        }
        self.declared = declared;
        self.cache.get_mut().clear();
    }

    fn expand(&self, raw: &Map<String, JV>, twice: &mut Vec<String>) -> Map<String, JV> {
        let mut out = Map::new();
        self.put_all(&mut out, "", raw, twice);
        out
    }

    fn put_all(
        &self,
        out: &mut Map<String, JV>,
        prefix: &str,
        from: &Map<String, JV>,
        twice: &mut Vec<String>,
    ) {
        let mut keys: Vec<&String> = from.keys().collect();
        keys.sort_by_key(|k| (k.matches('.').count(), k.as_str()));
        for k in keys {
            self.put(out, prefix, k, from[k].clone(), twice);
        }
    }

    fn put(
        &self,
        out: &mut Map<String, JV>,
        prefix: &str,
        key: &str,
        value: JV,
        twice: &mut Vec<String>,
    ) {
        let full = join(prefix, key);
        if let Some((head, tail)) = key.split_once('.') {
            let at = join(prefix, head);
            let child = out
                .entry(head.to_string())
                .or_insert_with(|| JV::Object(Map::new()));
            if !child.is_object() {
                twice.push(at.clone());
                *child = JV::Object(Map::new());
            }
            let child = child.as_object_mut().unwrap();
            if self.index.contains_key(&at) {
                if child.insert(tail.to_string(), value).is_some() {
                    twice.push(full);
                }
            } else {
                self.put(child, &at, tail, value, twice);
            }
            return;
        }
        match value {
            JV::Object(m) if !self.index.contains_key(&full) => {
                let child = out
                    .entry(key.to_string())
                    .or_insert_with(|| JV::Object(Map::new()));
                if !child.is_object() {
                    twice.push(full.clone());
                    *child = JV::Object(Map::new());
                }
                self.put_all(child.as_object_mut().unwrap(), &full, &m, twice);
            }
            v => {
                if out.insert(key.to_string(), v).is_some() {
                    twice.push(full);
                }
            }
        }
    }

    pub fn define(&mut self, def: OptionDef) {
        let mut prefix = String::new();
        let parts: Vec<&str> = def.key.split('.').collect();
        for part in &parts[..parts.len() - 1] {
            if !prefix.is_empty() {
                prefix.push('.');
            }
            prefix.push_str(part);
            self.groups.insert(prefix.clone(), ());
        }
        let renormalize = self.dotted
            && (Self::value_at(&self.user, &def.key).is_some_and(JV::is_object)
                || Self::value_at(&self.declared, &def.key).is_some_and(JV::is_object));
        match self.index.get(&def.key) {
            Some(&i) => self.defs[i] = def,
            None => {
                self.index.insert(def.key.clone(), self.defs.len());
                self.defs.push(def);
            }
        }
        if renormalize {
            self.normalize();
        }
        self.cache.get_mut().clear();
    }

    pub fn def(&self, key: &str) -> Option<&OptionDef> {
        self.index.get(key).map(|&i| &self.defs[i])
    }

    pub fn is_group(&self, prefix: &str) -> bool {
        self.groups.contains_key(prefix)
    }

    fn value_at<'a>(mut node: &'a Map<String, JV>, key: &str) -> Option<&'a JV> {
        let mut parts = key.split('.').peekable();
        while let Some(part) = parts.next() {
            let v = node.get(part)?;
            if parts.peek().is_none() {
                return Some(v);
            }
            node = v.as_object()?;
        }
        None
    }

    fn theme_value(&self, key: &str) -> Option<&JV> {
        if key == "appearance.theme" {
            return None;
        }
        let name = self.get("appearance.theme");
        self.themes
            .iter()
            .find(|(n, _)| Some(n.as_str()) == name.as_str())?
            .1
            .get(key)
    }

    pub fn get(&self, key: &str) -> JV {
        self.with(key, JV::clone)
    }

    pub fn with<R>(&self, key: &str, f: impl FnOnce(&JV) -> R) -> R {
        if let Some(v) = self.cache.borrow().get(key) {
            return f(v);
        }
        let v = self.resolve(key, None);
        let r = f(&v);
        self.cache.borrow_mut().insert(key.to_string(), v);
        r
    }

    fn resolve(&self, key: &str, preset: Option<&Map<String, JV>>) -> JV {
        let def = self.def(key);
        let valid = |v: &JV| match def {
            Some(d) => coerce_loaded(d, v.clone()).ok(),
            None => Some(v.clone()),
        };
        self.session
            .get(key)
            .cloned()
            .or_else(|| Self::value_at(&self.user, key).and_then(valid))
            .or_else(|| Self::value_at(&self.declared, key).and_then(valid))
            .or_else(|| match preset {
                Some(values) => values.get(key).and_then(valid),
                None => self.theme_value(key).and_then(valid),
            })
            .or_else(|| def.map(|d| d.default.clone()))
            .unwrap_or(JV::Null)
    }

    pub fn origin(&self, key: &str) -> &'static str {
        let def = self.def(key);
        let valid = |v: &JV| def.is_none_or(|d| coerce_loaded(d, v.clone()).is_ok());
        if self.session.contains_key(key) {
            "code"
        } else if Self::value_at(&self.user, key).is_some_and(valid)
            || Self::value_at(&self.declared, key).is_some_and(valid)
        {
            "settings"
        } else if self.theme_value(key).is_some() {
            "theme"
        } else {
            "default"
        }
    }

    pub fn set(&mut self, key: &str, value: JV, save: bool) -> Result<JV, String> {
        let value = match self.def(key) {
            Some(d) if save && d.kind == "credential" => {
                return Err(format!(
                    "Use {} in Zwei to save this credential.",
                    d.provider
                ))
            }
            Some(d) => coerce(d, value)?,
            None => return Err(self.unknown(key)),
        };
        if !save {
            self.session.insert(key.to_string(), value.clone());
            self.cache.get_mut().clear();
            return Ok(value);
        }
        self.validate(key, &value)?;
        if self.session.contains_key(key) {
            self.write_literal(key, Some(&value))?;
            return Ok(value);
        }
        let base = Self::value_at(&self.declared, key)
            .cloned()
            .or_else(|| self.theme_value(key).cloned())
            .or_else(|| self.def(key).map(|d| d.default.clone()));
        let stored = (base.as_ref() != Some(&value)).then_some(value.clone());
        self.save(key, stored)?;
        Ok(value)
    }

    pub fn set_many(&mut self, values: &Map<String, JV>) -> Result<(), String> {
        if values.len() < 2 {
            if let Some((key, value)) = values.iter().next() {
                self.set(key, value.clone(), true)?;
            }
            return Ok(());
        }
        let mut next = self.clone();
        next.staging = true;
        for (key, value) in values {
            next.set(key, value.clone(), true)?;
        }
        next.staging = false;
        if next.source != self.source {
            let expected = self.source.clone();
            self.write_config(|old| {
                if old != expected {
                    return Err("init.lua changed on disk. Reload the config and try again.".into());
                }
                Ok(next.source.clone())
            })?;
            next.backed_up = self.backed_up;
        }
        *self = next;
        Ok(())
    }

    fn validate(&self, key: &str, value: &JV) -> Result<(), String> {
        if key == "appearance.theme"
            && !self
                .themes
                .iter()
                .any(|(name, _)| Some(name.as_str()) == value.as_str())
        {
            return Err(format!("Unknown theme {value}. Choose a registered theme."));
        }
        if self.def(key).is_some_and(|d| d.kind == "hotkey") {
            if let Some(chord) = value.as_str().filter(|s| !supported_chord(s)) {
                return Err(format!(
                    "Unsupported shortcut ‘{chord}’ for `{key}`. Record a shortcut in Settings."
                ));
            }
        }
        Ok(())
    }

    pub fn locate(&mut self, key: &str, source: Option<String>, line: usize) {
        self.locations.remove(key);
        let Some(path) = source.and_then(|s| s.strip_prefix('@').map(str::to_owned)) else {
            return;
        };
        let mut loc = Location {
            path,
            line,
            literal: None,
        };
        if std::path::Path::new(&loc.path) == self.path && line > 0 {
            let offset: usize = self
                .source
                .split_inclusive('\n')
                .take(line - 1)
                .map(str::len)
                .sum();
            if let Some(text) = self.source[offset..].lines().next() {
                let prefix = format!("zwei.opt.{key}");
                if let Some(rhs) = text
                    .trim_start()
                    .strip_prefix(&prefix)
                    .and_then(|s| s.trim_start().strip_prefix('='))
                {
                    if let Some((span, raw)) = crate::flow::literal_rhs(rhs) {
                        let valid = self.def(key).and_then(|d| coerce(d, raw).ok());
                        let tail = &self.source[offset + text.len()..];
                        if valid.as_ref() == self.session.get(key)
                            && !crate::flow::continues_rhs(tail)
                        {
                            let start = text.len() - rhs.len();
                            loc.literal = Some(start + span.start..start + span.end);
                        }
                    }
                }
            }
        }
        self.locations.insert(key.into(), loc);
    }

    fn write_literal(&mut self, key: &str, value: Option<&JV>) -> Result<(), String> {
        let Some(loc) = self.locations.get(key).cloned() else {
            return Err(format!(
                "Lua code sets `{key}`. Edit its assignment and reload."
            ));
        };
        let Some(span) = loc.literal.clone() else {
            return Err(format!(
                "Edit {}:{} to change `{key}`, then reload.",
                loc.path, loc.line
            ));
        };
        let mut raw = String::new();
        if let Some(v) = value {
            lua_value(&mut raw, v, 0);
        }
        let raw = raw.lines().map(str::trim).collect::<Vec<_>>().join(" ");
        let expected = self.source.clone();
        let offset: usize = expected
            .split_inclusive('\n')
            .take(loc.line - 1)
            .map(str::len)
            .sum();
        let start = if value.is_some() {
            offset + span.start
        } else {
            let line = &expected[offset..offset + span.start];
            offset + line.len() - line.trim_start().len()
        };
        let end = offset + span.end;
        self.write_config(|old| {
            if old != expected {
                return Err("init.lua changed on disk. Reload the config and try again.".into());
            }
            let mut new = old.to_owned();
            new.replace_range(start..end, &raw);
            Ok(new)
        })?;
        if let Some(v) = value {
            self.locations.get_mut(key).unwrap().literal = Some(span.start..span.start + raw.len());
            self.session.insert(key.into(), v.clone());
        } else {
            self.locations.remove(key);
            self.session.remove(key);
        }
        self.cache.get_mut().clear();
        Ok(())
    }

    pub fn unset(&mut self, key: &str) -> Result<bool, String> {
        if self.def(key).is_none() {
            return Err(self.unknown(key));
        }
        if self.session.contains_key(key) {
            self.write_literal(key, None)?;
            Ok(true)
        } else {
            if Self::value_at(&self.user, key).is_none()
                && Self::value_at(&self.declared, key).is_some()
            {
                return Err(format!(
                    "`{key}` is inherited. Edit its zwei.settings declaration and reload."
                ));
            }
            self.save(key, None)?;
            Ok(false)
        }
    }

    pub fn reset_option(&mut self, key: &str) -> Result<(), String> {
        if self.def(key).is_none() {
            return Err(self.unknown(key));
        }
        self.save(key, None)?;
        self.session.remove(key);
        self.locations.remove(key);
        self.cache.get_mut().clear();
        Ok(())
    }

    fn save(&mut self, key: &str, value: Option<JV>) -> Result<(), String> {
        if let Some(e) = &self.read_error {
            return Err(e.clone());
        }
        if self.disk_block.is_some() && !self.user_loaded {
            return Err("Fix the settings block in init.lua and reload before editing it.".into());
        }
        self.check_edit(key)?;
        if Self::value_at(&self.user, key) == value.as_ref() {
            return Ok(());
        }
        let mut raw = self.user_raw.clone();
        let stored = value.as_ref().map(|v| match (self.def(key), v.as_f64()) {
            (Some(d), Some(secs)) if d.kind == "duration" => JV::String(format_duration(secs)),
            _ => v.clone(),
        });
        remove_key(&mut raw, key);
        if let Some(value) = value {
            let mut node = &mut raw;
            let mut parts = key.split('.').peekable();
            while let Some(part) = parts.next() {
                if parts.peek().is_none() {
                    node.insert(part.into(), value);
                    break;
                }
                let child = node.entry(part).or_insert_with(|| json!({}));
                if child.as_array().is_some_and(Vec::is_empty) {
                    *child = json!({});
                }
                node = child
                    .as_object_mut()
                    .ok_or("Edit the conflicting settings in init.lua and reload.")?;
            }
        }
        let next = self.expand(&raw, &mut Vec::new());
        let block = match &self.disk_block {
            Some(old) => {
                let base = self.block_line;
                edit_block(old, key, stored.as_ref(), &|at| {
                    base + old[..at].matches('\n').count()
                })?
            }
            None => self.render_values(&next, false),
        };
        if self.disk_block.as_deref() != Some(block.as_str()) {
            self.write_block(&block)?;
        }
        self.apply_block(raw, next, block);
        Ok(())
    }

    fn apply_block(&mut self, raw: Map<String, JV>, next: Map<String, JV>, block: String) {
        self.dotted |= has_dots(&raw);
        self.user_raw = raw;
        self.user = next;
        self.user_loaded = true;
        self.cache.get_mut().clear();
        self.disk_block = Some(block);
        self.index_block();
    }

    fn check_edit(&self, key: &str) -> Result<(), String> {
        if let Some((line, true)) = self.block_key(key) {
            return Err(format!("Edit `{key}` in init.lua at line {line} to preserve code, comments or dotted entries."));
        }
        Ok(())
    }

    pub fn reset_managed(&mut self, keys: &[String]) -> Result<(), String> {
        let Some(block) = &self.disk_block else {
            return Err("Reload your settings and try again.".into());
        };
        let mut raw = self.user_raw.clone();
        let mut selected = HashSet::new();
        for key in keys {
            if self.def(key).is_none()
                || self.session.contains_key(key)
                || !self.user_loaded
                || self.block_key(key).is_none()
                || Self::value_at(&self.user, key).is_none()
                || !selected.insert(key.as_str())
            {
                return Err(format!(
                    "Cannot reset `{key}`. Reload your settings and try again."
                ));
            }
            self.check_edit(key)?;
            remove_key(&mut raw, key);
        }
        let block = remove_entries(block, &selected)?;
        self.write_block(&block)?;
        let next = self.expand(&raw, &mut Vec::new());
        self.apply_block(raw, next, block);
        Ok(())
    }

    fn index_block(&mut self) {
        self.block_keys.clear();
        self.protected.clear();
        let (Some(block), Ok(Some(range))) = (&self.disk_block, block_range(&self.source)) else {
            return;
        };
        self.block_line = self.source[..range.start].matches('\n').count() + 1;
        block::index(
            block,
            self.block_line,
            &mut self.block_keys,
            &mut self.protected,
        );
    }

    fn block_key(&self, key: &str) -> Option<(usize, bool)> {
        let mut found = self
            .protected
            .get(key)
            .map(|line| (*line, true))
            .or_else(|| self.block_keys.get(key).copied());
        let mut prefix = key;
        while let Some((head, _)) = prefix.rsplit_once('.') {
            prefix = head;
            if let Some(&(line, true)) = self.block_keys.get(prefix) {
                found = Some((line, true));
            }
        }
        self.block_keys.get("").copied().or(found)
    }

    pub fn unknown(&self, key: &str) -> String {
        let best = self
            .defs
            .iter()
            .map(|d| (edit_distance(&d.key, key), &d.key))
            .min();
        match best {
            Some((d, k)) if d <= 4 => format!("unknown option `{key}` (did you mean `{k}`?)"),
            _ => format!("unknown option `{key}`"),
        }
    }

    pub fn problems(&self) -> Vec<String> {
        fn leaves(o: &Options, prefix: &str, node: &Map<String, JV>, out: &mut Vec<String>) {
            for (k, v) in node {
                let key = if prefix.is_empty() {
                    k.clone()
                } else {
                    format!("{prefix}.{k}")
                };
                match (o.def(&key), v) {
                    (Some(d), _) => {
                        if let Err(e) = coerce(d, v.clone()).and_then(|v| o.validate(&key, &v)) {
                            out.push(e);
                        }
                    }
                    (None, JV::Object(child)) if o.is_group(&key) || child.len() == 1 => {
                        leaves(o, &key, child, out)
                    }
                    (None, _) => out.push(o.unknown(&key)),
                }
            }
        }
        let mut out: Vec<String> = self
            .twice
            .iter()
            .map(|k| format!("`{k}` is set twice in the settings block. Keep one."))
            .collect();
        leaves(self, "", &self.user, &mut out);
        out.dedup();
        out
    }

    fn write_block(&mut self, block: &str) -> Result<(), String> {
        let disk_block = self.disk_block.clone();
        let previous = self.source.clone();
        let mut threshold = 0;
        let mut delta = 0isize;
        self.write_config(|old| {
            let range = block_range(old)?;
            if range.as_ref().map(|r| &old[r.clone()]) != disk_block.as_deref() {
                return Err(
                    "The settings block changed on disk. Reload the config and try again.".into(),
                );
            }
            let out = if let Some(r) = range {
                threshold = old[..r.end].lines().count();
                format!("{}{}{}", &old[..r.start], block, &old[r.end..])
            } else {
                let bom = usize::from(old.starts_with('\u{feff}')) * 3;
                let start = if old[bom..].starts_with("#!") {
                    old[bom..].find('\n').map_or(old.len(), |i| bom + i + 1)
                } else {
                    bom
                };
                let sep = if start > bom && !old[..start].ends_with('\n') {
                    "\n"
                } else {
                    ""
                };
                let gap = if old[start..].is_empty() { "" } else { "\n" };
                format!("{}{sep}{block}{gap}{}", &old[..start], &old[start..])
            };
            delta = out.lines().count() as isize - old.lines().count() as isize;
            Ok(out)
        })?;
        for loc in self
            .locations
            .values_mut()
            .filter(|loc| std::path::Path::new(&loc.path) == self.path)
        {
            let old_line = loc.line;
            if old_line > threshold {
                loc.line = loc.line.saturating_add_signed(delta);
            }
            if let Some(span) = &loc.literal {
                let now = self.source.lines().nth(loc.line.saturating_sub(1));
                if now != previous.lines().nth(old_line.saturating_sub(1))
                    || now.is_none_or(|s| span.end > s.len())
                {
                    loc.literal = None;
                }
            }
        }
        Ok(())
    }

    pub fn save_source(
        &mut self,
        target: &str,
        expected: Option<&str>,
        text: &str,
    ) -> Result<(), String> {
        let path = self.path.clone();
        self.write_config(|old| {
            let resolved = resolved_config(&path)?;
            if resolved != std::path::Path::new(target)
                || expected != resolved.exists().then_some(old)
            {
                return Err("init.lua changed on disk. Copy your edits, choose Revert, then paste them back.".into());
            }
            block_range(text)?;
            let mut code = text.trim_start_matches('\u{feff}');
            if code.starts_with("#!") {
                code = code.find('\n').map_or("", |i| &code[i..]);
            }
            mlua::Lua::new().load(code).set_name("@init.lua")
                .into_function().map_err(|e| e.to_string())?;
            Ok(text.into())
        })
    }

    fn write_config(
        &mut self,
        edit: impl FnOnce(&str) -> Result<String, String>,
    ) -> Result<(), String> {
        use std::os::fd::AsRawFd;
        if self.staging {
            self.source = edit(&self.source)?;
            return Ok(());
        }
        let path = resolved_config(&self.path)?;
        let dir = path.parent().ok_or("Missing configuration directory")?;
        let directory = std::fs::File::open(dir).map_err(|e| format!("{}: {e}", dir.display()))?;
        if unsafe { libc::flock(directory.as_raw_fd(), libc::LOCK_EX) } != 0 {
            return Err(format!(
                "Cannot lock {}: {}",
                dir.display(),
                std::io::Error::last_os_error()
            ));
        }
        if resolved_config(&self.path)? != path {
            return Err("The init.lua link changed. Reload your settings.".into());
        }
        let old = read_config(&path)?;
        let out = edit(&old)?;
        if !self.backed_up && path.exists() {
            use std::io::Write;
            let bak = path.with_extension("lua.bak");
            let error = |e| format!("Cannot back up {}: {e}", path.display());
            let (tmp, mut file) = crate::writer::temp(dir, 0o600).map_err(error)?;
            if let Err(e) = file
                .write_all(old.as_bytes())
                .and_then(|_| file.sync_all())
                .and_then(|_| std::fs::rename(&tmp, &bak))
            {
                let _ = std::fs::remove_file(tmp);
                return Err(error(e));
            }
            self.backed_up = true;
        }
        crate::writer::atomic_mode(&path, out.as_bytes(), 0o600)
            .map_err(|e| format!("{}: {e}", path.display()))?;
        self.source = out;
        Ok(())
    }

    pub fn render(&self) -> String {
        self.render_values(&self.user, true)
    }

    fn render_values(&self, values: &Map<String, JV>, redact: bool) -> String {
        fn prep(o: &Options, m: &Map<String, JV>, prefix: &str, redact: bool) -> Map<String, JV> {
            let mut out = Map::new();
            for (k, v) in m {
                let key = if prefix.is_empty() {
                    k.clone()
                } else {
                    format!("{prefix}.{k}")
                };
                let def = o.def(&key);
                if redact && def.is_some_and(|d| d.kind == "credential") {
                    continue;
                }
                let v = match (v, def) {
                    (JV::Object(child), None) => JV::Object(prep(o, child, &key, redact)),
                    (v, Some(d)) if d.kind == "duration" && v.is_number() => {
                        JV::String(format_duration(v.as_f64().unwrap_or(0.0)))
                    }
                    (v, _) => v.clone(),
                };
                out.insert(k.clone(), v);
            }
            out
        }
        let tree = JV::Object(prep(self, values, "", redact));
        format!(
            "{FENCE_BEGIN}\nzwei.settings {}\n{FENCE_END}\n",
            render(&tree, "", "  ", false)
        )
    }

    pub fn stamp(&self) -> u64 {
        use std::hash::{Hash, Hasher};
        let mut h = std::collections::hash_map::DefaultHasher::new();
        crate::VERSION.hash(&mut h);
        include_str!("../../../lua/zwei/types.lua").hash(&mut h);
        for d in self.defs.iter().filter(|d| !d.hidden) {
            (&d.key, &d.kind, &d.title, &d.choices).hash(&mut h);
            match &d.default {
                JV::Bool(_) | JV::Number(_) | JV::String(_) => d.default.hash(&mut h),
                _ => 0_u8.hash(&mut h),
            }
        }
        for (n, _) in &self.themes {
            n.hash(&mut h);
        }
        h.finish()
    }

    pub fn define_theme(&mut self, name: &str, values: Map<String, JV>) {
        match self.themes.iter_mut().find(|(n, _)| n == name) {
            Some(t) => t.1 = values,
            None => self.themes.push((name.to_string(), values)),
        }
        self.cache.get_mut().clear();
    }

    pub fn define_page(&mut self, p: Page) {
        match self.pages.iter_mut().find(|x| x.id == p.id) {
            Some(x) => *x = p,
            None => self.pages.push(p),
        }
    }

    pub fn schema(&self) -> JV {
        let mut ids: Vec<String> = Vec::new();
        for d in self.defs.iter().filter(|d| !d.hidden) {
            let id = d.page_id().to_string();
            if !ids.contains(&id) {
                ids.push(id);
            }
        }
        let meta = |id: &str| {
            self.pages
                .iter()
                .find(|s| s.id == id)
                .cloned()
                .unwrap_or_default()
        };
        ids.sort_by_key(|id| {
            let m = meta(id);
            (
                m.group != "Zwei",
                m.group.clone(),
                if m.order == 0 { 500 } else { m.order },
            )
        });
        let pages: Vec<JV> = ids
            .iter()
            .map(|id| {
                let m = meta(id);
                let mut defs: Vec<&OptionDef> = self
                    .defs
                    .iter()
                    .filter(|d| !d.hidden && d.page_id() == id.as_str())
                    .collect();
                let first = |f: fn(&OptionDef) -> &str| {
                    let mut seen: Vec<&str> = Vec::new();
                    for d in &defs {
                        let d: &OptionDef = d;
                        if !seen.contains(&f(d)) {
                            seen.push(f(d));
                        }
                    }
                    seen
                };
                let (tabs, groups, subs) = (
                    first(|d| &d.tab),
                    first(|d| &d.group),
                    first(|d| &d.subgroup),
                );
                let pos = |v: &Vec<&str>, s: &str| v.iter().position(|x| *x == s);
                defs.sort_by_key(|d| {
                    (
                        pos(&tabs, &d.tab),
                        pos(&groups, &d.group),
                        pos(&subs, &d.subgroup),
                        d.order,
                    )
                });
                let line = defs
                    .iter()
                    .filter_map(|d| self.block_key(&d.key).map(|b| b.0))
                    .chain(self.block_keys.get(id.as_str()).map(|b| b.0))
                    .min()
                    .unwrap_or(self.block_line);
                json!({
                    "id": id,
                    "line": line,
                    "title": if m.title.is_empty() { title_case(id) } else { m.title },
                    "icon": if m.icon.is_empty() { "shippingbox".to_string() } else { m.icon },
                    "group": if m.group.is_empty() { "Packages".to_string() } else { m.group },
                    "options": defs.iter().map(|d| self.describe(d)).collect::<Vec<_>>(),
                })
            })
            .collect();
        json!({ "pages": pages })
    }

    pub fn public_value(&self, d: &OptionDef) -> JV {
        if d.kind == "credential" {
            JV::Null
        } else {
            self.get(&d.key)
        }
    }

    pub fn projection(
        &self,
        theme: Option<&str>,
    ) -> Result<impl Fn(&OptionDef) -> JV + '_, String> {
        let preset = theme
            .map(|name| {
                self.themes
                    .iter()
                    .find(|(n, _)| n == name)
                    .ok_or_else(|| format!("Unknown theme {name}"))
            })
            .transpose()?;
        Ok(move |d: &OptionDef| match preset {
            Some((name, _)) if d.key == "appearance.theme" => JV::String(name.clone()),
            Some((_, values)) if d.kind != "credential" => self.resolve(&d.key, Some(values)),
            _ => self.public_value(d),
        })
    }

    pub fn choices<'a>(&'a self, d: &'a OptionDef) -> Vec<&'a str> {
        if d.key == "appearance.theme" {
            self.themes.iter().map(|(n, _)| n.as_str()).collect()
        } else {
            d.choices.iter().map(String::as_str).collect()
        }
    }

    pub fn describe(&self, d: &OptionDef) -> JV {
        let swatches: Map<String, JV> = if d.key == "appearance.theme" {
            self.themes
                .iter()
                .map(|(n, t)| {
                    let pick = |k: &str| {
                        t.get(k)
                            .and_then(|v| v.as_str())
                            .filter(|s| !s.is_empty())
                            .map(String::from)
                    };
                    let material = pick("appearance.material").unwrap_or_else(|| "glass".into());
                    let bg =
                        pick("appearance.background").unwrap_or_else(|| match material.as_str() {
                            "clear" => "#ffffff40".into(),
                            "blur" => "#9aa4b8".into(),
                            _ => "#c7d2e6".into(),
                        });
                    let accent = pick("appearance.selection_color")
                        .or_else(|| pick("appearance.accent"))
                        .unwrap_or_else(|| "accent".into());
                    let text = pick("appearance.text").unwrap_or_else(|| {
                        match pick("appearance.scheme").as_deref() {
                            Some("dark") => "#f2f2f7".to_string(),
                            Some("light") => "#1c1c1e".to_string(),
                            _ => "text".to_string(),
                        }
                    });
                    (n.clone(), json!([bg, accent, text]))
                })
                .collect()
        } else {
            Map::new()
        };
        let themes: Map<String, JV> = if d.key == "appearance.theme" {
            self.themes
                .iter()
                .map(|(n, t)| (n.clone(), JV::Object(t.clone())))
                .collect()
        } else {
            Map::new()
        };
        let location = self.locations.get(&d.key);
        let block = self.block_key(&d.key).filter(|_| location.is_none());
        let computed = block.is_some_and(|b| b.1);
        let managed = block.is_some() && Self::value_at(&self.user, &d.key).is_some();
        let editable = !computed
            && (!self.session.contains_key(&d.key)
                || location.is_some_and(|loc| loc.literal.is_some()));
        let path = self.path.display().to_string();
        json!({
            "editable": editable, "managed": managed,
            "resettable": editable && (managed || self.session.contains_key(&d.key)),
            "computed": computed,
            "source": location.map(|loc| loc.path.clone()).or(block.map(|_| path)),
            "line": location.map(|loc| loc.line).or(block.map(|b| b.0)),
            "key": d.key, "type": d.kind, "default": d.default, "value": self.public_value(d),
            "origin": self.origin(&d.key), "themes": themes,
            "title": d.label(),
            "choices": self.choices(d), "choice_titles": d.choice_titles, "provider": d.provider,
            "min": d.min, "max": d.max, "step": d.step, "unit": d.unit,
            "group": d.group, "package": d.package, "swatches": swatches,
            "page": d.page_id(), "tab": d.tab, "subgroup": d.subgroup, "order": d.order,
        })
    }
}

fn join(prefix: &str, key: &str) -> String {
    if prefix.is_empty() {
        key.to_string()
    } else {
        format!("{prefix}.{key}")
    }
}

fn remove_key(node: &mut Map<String, JV>, key: &str) {
    node.retain(|k, v| {
        if k == key {
            return false;
        }
        if let (Some(rest), JV::Object(child)) =
            (key.strip_prefix(k).and_then(|s| s.strip_prefix('.')), v)
        {
            remove_key(child, rest);
            return !child.is_empty();
        }
        true
    });
}

fn has_dots(m: &Map<String, JV>) -> bool {
    m.iter()
        .any(|(k, v)| k.contains('.') || v.as_object().is_some_and(has_dots))
}

pub fn title_case(s: &str) -> String {
    s.split(['_', '-', '.'])
        .filter(|w| !w.is_empty())
        .map(|w| {
            let mut c = w.chars();
            c.next()
                .map(|f| f.to_uppercase().collect::<String>() + c.as_str())
                .unwrap_or_default()
        })
        .collect::<Vec<_>>()
        .join(" ")
}

fn edit_distance(a: &str, b: &str) -> usize {
    let (a, b): (Vec<char>, Vec<char>) = (a.chars().collect(), b.chars().collect());
    let mut prev: Vec<usize> = (0..=b.len()).collect();
    for i in 1..=a.len() {
        let mut cur = vec![i];
        for j in 1..=b.len() {
            let cost = usize::from(a[i - 1] != b[j - 1]);
            cur.push((prev[j] + 1).min(cur[j - 1] + 1).min(prev[j - 1] + cost));
        }
        prev = cur;
    }
    prev[b.len()]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn generated_types_stamp_tracks_defaults_and_visibility() {
        let mut options = Options::default();
        options.defs.push(OptionDef {
            key: "custom.enabled".into(),
            kind: "bool".into(),
            default: json!(false),
            ..Default::default()
        });
        let original = options.stamp();
        options.defs[0].default = json!(true);
        assert_ne!(original, options.stamp());
        options.defs[0].hidden = true;
        let hidden = options.stamp();
        assert_ne!(original, hidden);
        options.defs[0].default = json!(false);
        assert_eq!(hidden, options.stamp());
    }

    #[test]
    fn duration_round_trips_through_settings_text() {
        for seconds in [0.0, 0.125, 1.5, 65.75, 3599.9, 3600.0, 3661.0, -0.25, 1e20] {
            let text = format_duration(seconds);
            assert_eq!(parse_duration(&text), Some(seconds), "{text}");
        }
        assert_eq!(format_duration(3661.0), "1h1m1s");
        assert_eq!(parse_duration("0:NaN"), None);
        assert_eq!(parse_duration("0:inf"), None);
    }

    fn fixture(block: &str, user: JV) -> (PathBuf, Options) {
        let dir = crate::writer::temp_dir(&std::env::temp_dir()).unwrap();
        let path = dir.join("init.lua");
        std::fs::write(
            &path,
            format!("{FENCE_BEGIN}\nzwei.settings {block}\n{FENCE_END}\n"),
        )
        .unwrap();
        let mut o = Options::new(path);
        o.startup();
        o.load_user(user, true);
        for (key, kind, default) in [
            ("appearance.width", "int", json!(700)),
            ("appearance.icons", "bool", json!(true)),
            ("appearance.opacity", "number", json!(0.5)),
            ("launcher.aliases", "map", json!({})),
            ("search.reserve", "map", json!({})),
            ("appearance.theme", "enum", json!("glass")),
            ("launcher.hotkey", "hotkey", json!("cmd+space")),
        ] {
            o.define(OptionDef {
                key: key.into(),
                kind: kind.into(),
                default,
                ..Default::default()
            });
        }
        (dir, o)
    }

    #[test]
    fn backup_replaces_link_and_never_writes_its_target() {
        let (dir, mut o) = fixture("{}", json!({}));
        let victim = dir.join("sample");
        std::fs::write(&victim, "unchanged").unwrap();
        let backup = dir.join("init.lua.bak");
        std::os::unix::fs::symlink(&victim, &backup).unwrap();
        let original = o.source.clone();
        o.set("appearance.icons", json!(false), true).unwrap();
        assert_eq!(read_config(&victim).unwrap(), "unchanged");
        assert_eq!(read_config(&backup).unwrap(), original);
        assert!(!backup.is_symlink());
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn a_linked_backup_and_an_empty_group_are_safe() {
        let (dir, mut o) = fixture("{ appearance = {} }", json!({"appearance":[]}));
        let victim = dir.join("sample");
        std::fs::write(&victim, "keep").unwrap();
        let backup = dir.join("init.lua.bak");
        std::fs::hard_link(&victim, &backup).unwrap();
        let original = o.source.clone();
        o.set("appearance.width", json!(740), true).unwrap();
        assert_eq!(read_config(&victim).unwrap(), "keep");
        assert_eq!(read_config(&backup).unwrap(), original);
        o.reset_managed(&["appearance.width".into()]).unwrap();
        o.set("appearance.icons", json!(false), true).unwrap();
        assert_eq!(read_config(&backup).unwrap(), original);
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn editor_checks_source_target_syntax_and_backup_before_saving() {
        let (dir, mut o) = fixture("{}", json!({}));
        let target = o.path.canonicalize().unwrap();
        let link = dir.join("linked");
        std::os::unix::fs::symlink(&target, &link).unwrap();
        o.path = link;
        let path = target.to_str().unwrap();
        let original = o.source.clone();
        let expected = Some(original.as_str());
        let text = "\u{feff}return true";
        assert!(o.save_source(path, Some("stale"), text).is_err());
        assert!(o.save_source("other", expected, text).is_err());
        assert!(o.save_source(path, expected, "oops =").is_err());
        let backup = dir.join("init.lua.bak");
        std::fs::create_dir(&backup).unwrap();
        assert!(o.save_source(path, expected, text).is_err());
        assert_eq!(read_config(&target).unwrap(), original);
        std::fs::remove_dir(&backup).unwrap();
        o.save_source(path, expected, text).unwrap();
        assert_eq!(read_config(&target).unwrap(), text);
        assert!(o.path.is_symlink());
        assert_eq!(read_config(&backup).unwrap(), original);
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn nested_code_comments_and_dotted_descendants_are_protected() {
        for aliases in [
            r#"{ home = "Open" .. " Home" }"#,
            r#"{ [name] = "Home" }"#,
            r#"{ home = { make() } }"#,
            "{ home = 'Home', -- keep\n }",
        ] {
            let (dir, mut o) = fixture(&format!("{{ launcher = {{ aliases = {aliases} }}, [\"search.reserve.files.root\"] = 2 }}"),
                json!({"launcher":{"aliases":{"home":"Home"}}, "search.reserve.files.root":2}));
            let old = o.source.clone();
            for key in ["launcher.aliases", "search.reserve"] {
                let meta = o.describe(o.def(key).unwrap());
                assert_eq!(meta["editable"], false);
                assert_eq!(meta["resettable"], false);
                assert!(o.set(key, json!({"new":"value"}), true).is_err());
                assert!(o.unset(key).is_err());
            }
            assert_eq!(o.get("search.reserve"), json!({"files.root":2}));
            assert_eq!(read_config(&o.path).unwrap(), old);
            std::fs::remove_dir_all(dir).unwrap();
        }
    }

    #[test]
    fn linked_settings_change_together_or_stay_untouched() {
        let (dir, mut o) = fixture(
            "{ launcher = { aliases = { home = 'Open' .. ' Home' } } }",
            json!({"launcher":{"aliases":{"home":"Open Home"}}}),
        );
        let old = o.source.clone();
        let bad = json!({"appearance.icons":false,"launcher.aliases":{"home":"New"}});
        assert!(o.set_many(bad.as_object().unwrap()).is_err());
        assert_eq!(o.get("appearance.icons"), true);
        assert_eq!(o.source, old);
        assert_eq!(read_config(&o.path).unwrap(), old);
        assert!(!dir.join("init.lua.bak").exists());
        let good = json!({"appearance.icons":false,"appearance.width":780});
        let other = format!("{old}-- changed elsewhere\n");
        std::fs::write(&o.path, &other).unwrap();
        assert!(o.set_many(good.as_object().unwrap()).is_err());
        assert_eq!(read_config(&o.path).unwrap(), other);
        assert_eq!(o.get("appearance.width"), 700);
        std::fs::write(&o.path, &old).unwrap();
        o.set_many(good.as_object().unwrap()).unwrap();
        assert_eq!(read_config(&dir.join("init.lua.bak")).unwrap(), old);
        assert_eq!(read_config(&o.path).unwrap(), o.source);
        assert!(o.source.contains("'Open' .. ' Home'"));
        assert_eq!(o.get("appearance.width"), 780);
        assert_eq!(o.get("appearance.icons"), false);
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn batch_shrinking_a_block_keeps_following_code_editable() {
        let (dir, mut o) = fixture(
            "{ appearance = {\n  icons = false\n }\n}",
            json!({"appearance":{"icons":false}}),
        );
        o.source
            .push_str("zwei.opt.appearance.width = 720 -- keep\n");
        std::fs::write(&o.path, &o.source).unwrap();
        o.set("appearance.width", json!(720), false).unwrap();
        o.locate(
            "appearance.width",
            Some(format!("@{}", o.path.display())),
            o.source.lines().count(),
        );
        let changes = json!({"appearance.icons":true,"appearance.width":810});
        o.set_many(changes.as_object().unwrap()).unwrap();
        assert!(o.source.contains("zwei.opt.appearance.width = 810 -- keep"));
        assert_eq!(o.get("appearance.icons"), true);
        o.set("appearance.width", json!(860), true).unwrap();
        assert!(o.source.contains("zwei.opt.appearance.width = 860 -- keep"));
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn managed_reset_is_atomic_and_preserves_neighbors() {
        let (dir, mut o) = fixture(
            "{ appearance = { opacity = 1/2, -- keep\n width = 720, icons = false } }",
            json!({"appearance":{"width":720,"icons":false,"opacity":0.5}}),
        );
        o.load_user(json!({"appearance":{"width":777,"icons":false}}), false);
        let old = o.source.clone();
        assert!(o
            .reset_managed(&["appearance.width".into(), "appearance.opacity".into()])
            .is_err());
        assert_eq!(read_config(&o.path).unwrap(), old);
        let keys = ["appearance.width".into(), "appearance.icons".into()];
        std::fs::write(&o.path, old.replace("720", "900")).unwrap();
        assert!(o.reset_managed(&keys).is_err());
        assert_eq!(o.get("appearance.width"), 720);
        std::fs::write(&o.path, &old).unwrap();
        o.reset_managed(&keys).unwrap();
        assert_eq!(o.get("appearance.width"), 777);
        assert!(o.unset("appearance.width").is_err());
        assert_eq!(o.get("appearance.icons"), false);
        assert!(!o.source.contains("720"));
        assert!(o.source.contains("opacity = 1/2, -- keep"));
        assert_eq!(
            o.describe(o.def("appearance.width").unwrap())["resettable"],
            false
        );
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn single_unset_keeps_previous_comment_and_map_keys_stay_literal() {
        let (dir, mut o) = fixture("{ search = { reserve = { ['files.root'] = 2 } }, appearance = { width = 720, -- keep width\n icons = false } }",
            json!({"search":{"reserve":{"files.root":2}},"appearance":{"width":720,"icons":false}}));
        assert_eq!(o.get("search.reserve"), json!({"files.root":2}));
        o.unset("appearance.icons").unwrap();
        assert!(o.source.contains("-- keep width"));
        o.set("search.reserve", json!({"apps":3}), true).unwrap();
        assert!(!o.source.contains("files.root"));
        std::fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn validate_registered_themes_and_hotkeys_only_on_save() {
        let (dir, mut o) = fixture("{}", json!({}));
        assert!(o.set("appearance.theme", json!("mine"), true).is_err());
        o.define_theme("mine", Map::new());
        o.set("appearance.theme", json!("mine"), true).unwrap();
        assert!(o
            .set("launcher.hotkey", json!("ctrl+badkey"), true)
            .is_err());
        for value in [json!(false), json!("cmd++"), json!("ctrl+f12")] {
            o.set("launcher.hotkey", value, true).unwrap();
        }
        std::fs::remove_dir_all(dir).unwrap();
    }
}
