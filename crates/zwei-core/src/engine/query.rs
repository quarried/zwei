use super::policy::{expand, length, policy, prefix, source_eligible, Policy};
use super::rank::{rank, Cached, EmptyKey, Pattern, Scope};
use super::response::{Presentation, Row};
use super::{cancel_inactive, ensure_loaded, run_dynamic, view_info, ResultRef, Source};
use crate::state::{Client, State};
use mlua::{Lua, Table, Value as LV};
use std::borrow::Cow;
use std::fmt::Write;
use std::rc::Rc;
use std::time::Instant;

fn exact_root_alias(lua: &Lua, st: &State, raw: &str) -> bool {
    let alias = super::alias_key(raw);
    let len = length(raw);
    let configured = st.opt("launcher.aliases");
    let target = configured
        .as_object()
        .and_then(|map| {
            map.iter()
                .find(|(key, _)| super::alias_key(key) == alias)
                .and_then(|(_, target)| target.as_str())
        })
        .map(str::to_lowercase);
    let hints = lua
        .globals()
        .raw_get::<Table>("zwei")
        .and_then(|z| z.raw_get::<mlua::Function>("_alias_sources"))
        .and_then(|f| f.call::<Table>((alias.as_str(), target)));
    let pending: Vec<_> = {
        let sources = st.sources.borrow();
        let policy = policy(st);
        policy
            .root
            .iter()
            .filter(|&&i| policy.rules[i].items.is_some_and(|min| len >= min))
            .map(|&i| &sources[i])
            .filter(|s| {
                (s.loaded.is_none() || s.dirty)
                    && (s.aliases.contains_key(alias.as_str())
                        || hints
                            .as_ref()
                            .ok()
                            .and_then(|h| h.raw_get::<bool>(s.name.as_str()).ok())
                            == Some(true))
            })
            .map(|s| s.uid)
            .collect()
    };
    for uid in pending {
        ensure_loaded(lua, st, uid, true);
    }
    let sources = st.sources.borrow();
    let policy = policy(st);
    policy.root.iter().any(|&i| {
        policy.rules[i].items.is_some_and(|min| len >= min)
            && sources[i].aliases.contains_key(alias.as_str())
    })
}

fn exact_command(lua: &Lua, st: &State, text: &str) -> bool {
    let lower = text.trim().to_lowercase();
    let candidate = lua
        .globals()
        .raw_get::<Table>("zwei")
        .and_then(|z| z.raw_get::<Table>("_command_titles"))
        .and_then(|t| t.raw_get::<String>(lower.as_str()));
    let Ok(name) = candidate else { return false };
    if !source_eligible(st, &name, Some(text)) {
        return false;
    }
    let uid = st.sources.borrow()[policy(st).by_name[&name]].uid;
    ensure_loaded(lua, st, uid, false);
    super::source(st, uid).is_some_and(|s| {
        s.items.iter().any(|it| {
            !it.disabled
                && match &it.title {
                    nucleo_matcher::Utf32String::Ascii(t) => t.eq_ignore_ascii_case(text.trim()),
                    _ => it
                        .display
                        .as_ref()
                        .is_some_and(|t| t.to_lowercase() == lower),
                }
        })
    })
}

fn direct(lua: &Lua, st: &State, text: &str) -> bool {
    let Some(p) = Pattern::tuned(text.trim(), &policy(st).tune) else {
        return false;
    };
    let uids: Vec<u64> = {
        let sources = st.sources.borrow();
        let policy = policy(st);
        let len = length(text);
        policy
            .root
            .iter()
            .filter(|&&i| policy.rules[i].items.is_some_and(|min| len >= min))
            .map(|&i| sources[i].uid)
            .collect()
    };
    for uid in uids {
        ensure_loaded(lua, st, uid, true);
        if super::source(st, uid).is_some_and(|s| s.items.iter().any(|it| p.strong(it))) {
            return true;
        }
    }
    false
}

fn workflow_command(lua: &Lua, st: &State, raw: &str) -> (Vec<String>, Option<String>) {
    let matches = lua
        .globals()
        .raw_get::<Table>("zwei")
        .and_then(|z| z.raw_get::<mlua::Function>("_workflow_commands"))
        .and_then(|f| f.call::<(Vec<String>, Option<String>)>(raw));
    let Ok((mut commands, input)) = matches else {
        return Default::default();
    };
    commands.retain(|id| source_eligible(st, id, Some(raw)));
    if commands.is_empty() {
        return Default::default();
    }
    if input.is_some() && (exact_command(lua, st, raw) || exact_root_alias(lua, st, raw)) {
        return (commands, None);
    }
    (commands, input)
}

pub fn alias_conflicts(lua: &Lua, st: &State, load: bool) -> serde_json::Value {
    use std::collections::BTreeMap;
    if load {
        let ids: Vec<_> = {
            let sources = st.sources.borrow();
            policy(st)
                .root
                .iter()
                .filter(|&&i| sources[i].has_items)
                .map(|&i| sources[i].uid)
                .collect()
        };
        for uid in ids {
            ensure_loaded(lua, st, uid, true);
        }
    }
    let sources = st.sources.borrow();
    let mut owners = BTreeMap::<&str, BTreeMap<&str, String>>::new();
    let policy = policy(st);
    for &i in &policy.root {
        let s = &sources[i];
        let d = &s.dynamic[Client::Ui as usize];
        for (index, items) in [(&s.aliases, &s.items), (&d.aliases, &d.items)] {
            for (alias, rows) in index {
                if !policy.rules[i].eligible(length(alias)) {
                    continue;
                }
                for &i in rows {
                    let item = &items[i];
                    let title = item.label();
                    let owner = format!(
                        "{} · {} ({})",
                        title,
                        s.title,
                        item.key.as_deref().unwrap_or(&title)
                    );
                    owners
                        .entry(alias)
                        .or_default()
                        .entry(item.identity())
                        .or_insert(owner);
                }
            }
        }
    }
    let conflicts: Vec<_> = owners.into_iter().filter(|(_, v)| v.len() > 1)
        .map(|(alias, v)| serde_json::json!({"alias": alias, "owners": v.into_values().collect::<Vec<_>>() })).collect();
    conflicts.into()
}

fn ambiguous(sources: &[Source], active: &[usize], slot: usize, alias: &str) -> bool {
    if alias.is_empty() {
        return false;
    }
    let mut first = None;
    for &index in active {
        let source = &sources[index];
        let live = &source.dynamic[slot];
        for (index, items) in [
            (&source.aliases, &source.items),
            (&live.aliases, &live.items),
        ] {
            let Some(rows) = index.get(alias) else {
                continue;
            };
            for &row in rows {
                let id = items[row].identity();
                if first.is_some_and(|owner| owner != id) {
                    return true;
                }
                first = Some(id);
            }
        }
    }
    false
}

fn load_sources(
    lua: &Lua,
    st: &State,
    client: Client,
    initial: &Policy,
    plan: &[usize],
    text: &str,
    chars: usize,
) -> Vec<usize> {
    let slot = client as usize;
    let mut active = Vec::with_capacity(plan.len());
    let mut run = vec![false; initial.rules.len()];
    let mut jobs = Vec::new();
    {
        let sources = st.sources.borrow();
        for &i in plan {
            let s = &sources[i];
            let rule = &initial.rules[i];
            let items = rule.items.is_some_and(|min| chars >= min);
            run[i] = rule.dynamic.is_some_and(|min| chars >= min);
            if items || run[i] {
                active.push(i);
            }
            let load = items && s.needs_load();
            let query = run[i] && (s.dynamic[slot].request == 0 || s.dynamic[slot].text != text);
            if load || query {
                jobs.push((s.uid, load, query));
            }
        }
    }
    cancel_inactive(st, client, &run);
    for (uid, load, query) in jobs {
        if load {
            ensure_loaded(lua, st, uid, client == Client::Remote);
        }
        if query {
            run_dynamic(lua, st, uid, client, text);
        }
    }

    active
}

fn remap_sources(
    active: &mut Vec<usize>,
    initial: &Policy,
    current: &Policy,
    rooted: bool,
    chars: usize,
) {
    let mut remap = vec![None; initial.rules.len()];
    for (uid, &old) in &initial.by_uid {
        remap[old] = current.by_uid.get(uid).copied();
    }
    active.retain_mut(|index| {
        let Some(i) = remap[*index] else {
            return false;
        };
        *index = i;
        let rule = &current.rules[i];
        if rooted {
            rule.eligible(chars)
        } else {
            !rule.disabled
        }
    });
}

pub fn query(
    lua: &Lua,
    st: &State,
    client: Client,
    raw: &str,
    limit: Option<usize>,
    seen_view: u64,
) -> String {
    let t0 = Instant::now();
    if client == Client::Ui {
        raw.clone_into(&mut st.query_text.borrow_mut());
    }
    st.frecency.borrow_mut().tick();
    let view_limit = if client == Client::Ui {
        st.views.borrow().last().and_then(|view| view.limit)
    } else {
        None
    };
    let limit = view_limit
        .or(limit)
        .unwrap_or_else(|| st.opt_num("launcher.max_results", 50.0) as usize)
        .clamp(1, 500);

    let view_gen = st.view_gen.get();
    let view_sources: Option<Vec<u64>> = if client == Client::Ui {
        st.views.borrow().last().map(|v| v.sources.clone())
    } else {
        None
    };
    let mut rooted = view_sources.is_none();
    let (commands, input) = if rooted && raw.contains(char::is_whitespace) {
        workflow_command(lua, st, raw)
    } else {
        Default::default()
    };
    let expanded = if rooted && commands.is_empty() {
        expand(st, raw.trim_start()).filter(|_| {
            !exact_command(lua, st, raw) && !exact_root_alias(lua, st, raw) && !direct(lua, st, raw)
        })
    } else {
        None
    };
    let mut text = expanded.as_deref().unwrap_or(raw.trim_start());
    let initial = policy(st);
    let plan: Cow<'_, [usize]> = {
        let prefixed = (rooted && commands.is_empty())
            .then(|| prefix(st, &initial, text))
            .flatten();
        if input.is_some() {
            text = "";
            rooted = false;
            commands
                .iter()
                .filter_map(|k| initial.by_name.get(k).copied())
                .collect()
        } else if let Some((i, n)) = prefixed {
            text = text[n..].trim_start();
            rooted = false;
            Cow::Owned(vec![i])
        } else if let Some(uids) = &view_sources {
            uids.iter()
                .filter_map(|uid| initial.by_uid.get(uid).copied())
                .filter(|&i| !initial.rules[i].disabled)
                .collect()
        } else {
            Cow::Borrowed(&initial.root)
        }
    };
    let text = text.trim_end();
    let chars = length(if input.is_some() { raw } else { text });
    let slot = client as usize;
    let mut active = load_sources(lua, st, client, &initial, &plan, text, chars);
    let current = policy(st);
    if !Rc::ptr_eq(&initial, &current) {
        remap_sources(&mut active, &initial, &current, rooted, chars);
    }
    let pattern = Pattern::tuned(text, &current.tune);
    let (total, scanned, mut out);
    {
        let sources = st.sources.borrow();
        let frec = st.frecency.borrow();
        let mut matcher = st.matcher.borrow_mut();
        let alias = pattern.as_ref().map_or("", |p| p.lower.as_str());
        let presentation = Presentation {
            text,
            input: input.as_deref(),
            alias,
            conflict: ambiguous(&sources, &active, slot, alias),
            badges: rooted && pattern.is_some() && st.opt_bool("appearance.badges", true),
        };
        let learned = if rooted && pattern.is_some() && st.opt_bool("search.learn", true) {
            frec.learned_for(text)
        } else {
            Vec::new()
        };
        let scope = Scope {
            pattern: pattern.as_ref(),
            rooted,
            learned: &learned,
            suggestions: st.opt_num("launcher.suggestions", 6.0) as usize,
            browse: st.opt_is("launcher.empty", "all"),
            limit,
            tune: &current.tune,
            weights: &current.weights,
            priorities: &current.priorities,
            reserves: if rooted { &current.reserves } else { &[] },
            favorites: &current.favorites,
            client,
        };
        let mut cache;
        let ranked;
        let hits = if rooted && pattern.is_none() {
            let key = EmptyKey {
                client: slot,
                limit,
                suggestions: scope.suggestions,
                browse: scope.browse,
                frecency: (frec.gen, frec.minute()),
                sources: active
                    .iter()
                    .map(|&i| {
                        let s = &sources[i];
                        (i, s.uid, s.loaded, s.dynamic[slot].revision)
                    })
                    .collect(),
            };
            cache = st.empty_rank.borrow_mut();
            let entry = match &mut *cache {
                Some(entry) if entry.key == key => entry,
                slot => {
                    let (hits, total) = rank(&sources, &active, &scope, &frec, &mut matcher);
                    slot.insert(Cached { key, hits, total })
                }
            };
            total = entry.total;
            &entry.hits
        } else {
            (ranked, total) = rank(&sources, &active, &scope, &frec, &mut matcher);
            &ranked
        };
        scanned = active
            .iter()
            .map(|&i| sources[i].items.len())
            .sum::<usize>();
        let highlight = st.opt_bool("appearance.highlight_matches", true);
        let mut results = st.results.borrow_mut();
        let results = &mut results[slot];
        results.gen += 1;
        results.view = view_gen;
        results.refs.clear();
        results.refs.reserve(hits.len());
        if client == Client::Remote {
            results.loading.clear();
            results.loading.extend(
                active
                    .iter()
                    .filter_map(|&i| sources[i].loading.then_some(sources[i].uid)),
            );
        }
        out = String::with_capacity(256 + hits.len() * 160);
        let _ = write!(out, "{{\"gen\":{},\"items\":[", results.gen);
        let mut hl = Vec::new();
        for (i, h) in hits.iter().enumerate() {
            if i > 0 {
                out.push(',');
            }
            let s = &sources[h.src as usize];
            let (items, table) = if h.dynamic {
                let dynamic = &s.dynamic[slot];
                (&dynamic.items, &dynamic.table)
            } else {
                (&s.items, &s.table)
            };
            let it = &items[h.idx as usize];
            hl.clear();
            if let (Some(p), true, false) = (&pattern, highlight, h.dynamic) {
                p.indices(it, &mut matcher, &mut hl);
            }
            Row {
                source: s,
                item: it,
                section: h.section,
                data: table
                    .as_ref()
                    .and_then(|key| lua.registry_value::<Table>(key).ok())
                    .and_then(|t| t.raw_get::<LV>(h.idx as usize + 1).ok())
                    .and_then(|v| match v {
                        LV::Table(data) => Some(data),
                        _ => None,
                    }),
            }
            .write(&mut out, &presentation, &hl);
            results.refs.push(ResultRef {
                source: s.uid,
                idx: h.idx as usize,
                dynamic: h.dynamic.then(|| s.dynamic[slot].revision),
                id: it.id.clone(),
                key: it.key.clone(),
                rooted: rooted || input.is_some(),
                input: input.as_deref().map(Box::from),
            });
        }
    }

    let _ = write!(
        out,
        "],\"total\":{total},\"scanned\":{scanned},\"errors\":{},\"took_us\":{}",
        st.errors.borrow().len(),
        t0.elapsed().as_micros()
    );
    if client == Client::Ui && st.view_gen.get() != seen_view {
        let _ = write!(out, ",\"view\":{}", view_info(st));
    }
    if let Some(s) = (client == Client::Ui).then(|| spans(lua, raw)).flatten() {
        let _ = write!(out, ",\"spans\":{s}");
    }
    out.push('}');
    if client == Client::Ui {
        st.ui_dirty.set(false);
        st.view_dirty.set(false);
    }
    out
}

fn spans(lua: &Lua, raw: &str) -> Option<String> {
    let zwei: Table = lua.globals().get("zwei").ok()?;
    zwei.get::<LV>("spans").ok()?;
    let f: mlua::Function = zwei.get("_spans").ok()?;
    let s: String = f.call::<Option<String>>(raw).ok()??;
    s.starts_with('[').then_some(s)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::engine::{query_prefix, register_source, remove_source, test_state as state};
    use crate::options::OptionDef;
    use serde_json::{json, Value};

    fn option(st: &State, key: &str, value: Value) {
        st.options.borrow_mut().define(OptionDef {
            key: key.into(),
            default: value,
            ..Default::default()
        });
        crate::engine::option_changed(st, key);
    }

    fn rows(lua: &Lua, st: &State, text: &str, limit: usize) -> Vec<Value> {
        let output = query(lua, st, Client::Ui, text, Some(limit), 1);
        let mut result: Value = serde_json::from_str(&output).unwrap();
        serde_json::from_value(result["items"].take()).unwrap()
    }

    #[test]
    fn duplicate_rows_keep_the_winning_sources_metadata() -> mlua::Result<()> {
        let lua = Lua::new();
        let st = state();
        for name in ["alpha", "beta"] {
            let spec = lua
                .load(
                    r#"
                local name = ...
                return {name = name, items = {{
                    id = "shared", title = 'Café "Paris"', badge = name,
                    alias = {"coffee", "co"}, _plugin_symbol = true
                }}}
            "#,
                )
                .call(name)?;
            register_source(&lua, &st, spec)?;
        }
        let list = rows(&lua, &st, "co", 10);
        assert_eq!(list.len(), 1);
        assert_eq!(list[0]["badge"], "alpha");
        assert_eq!(list[0]["alias_match"], "exact");
        assert_eq!(list[0]["matched_alias"], "co");
        option(&st, "search.weights", json!({"beta": 2}));
        let list = rows(&lua, &st, "café", 10);
        assert_eq!(list.len(), 1);
        assert_eq!(list[0]["title"], r#"Café "Paris""#);
        assert_eq!(list[0]["badge"], "beta");
        assert_eq!(list[0]["plugin_symbol"], true);
        assert_eq!(list[0]["hl"], json!([0, 1, 2, 3]));
        assert_eq!(rows(&lua, &st, "cof", 1)[0]["alias_match"], "prefix");
        Ok(())
    }

    #[test]
    fn favorites_keep_order_and_separate_usage_by_path() -> mlua::Result<()> {
        let lua = Lua::new();
        let st = state();
        register_source(
            &lua,
            &st,
            lua.load(
                r#"return {name="local", items={
            {title="Same", file="/a"}, {title="Same", file="/b"},
            {title="Else", id="else", shortcut="cmd+k"},
            {title="Missing", id="x", disabled="Install", fix=function() end}
        }}"#,
            )
            .eval()?,
        )?;
        option(&st, "launcher.favorites", json!(["x", "else", "/a", "/a"]));
        option(&st, "launcher.suggestions", json!(1));
        for id in ["/a", "/b"] {
            st.frecency
                .borrow_mut()
                .record(&format!("local\u{1f}{id}"), "s");
        }
        let list = rows(&lua, &st, "", 10);
        assert_eq!(list.len(), 3);
        assert_eq!(list[0]["shortcut"], "cmd+k");
        assert_eq!(list[1]["section"], "Favorites");
        assert_eq!(list[2]["section"], "Suggestions");
        assert_eq!(list[2]["id"], "local\u{1e}/b");
        assert_eq!(rows(&lua, &st, "", 10), list);
        option(&st, "launcher.favorites", json!(["/a", "else"]));
        assert_eq!(rows(&lua, &st, "", 1), [list[1].clone()]);
        assert_eq!(rows(&lua, &st, "Missing", 1)[0]["fixable"], true);
        assert!(rows(&lua, &st, "Else", 1)[0]["section"].is_null());
        option(&st, "search.hidden", json!(["Local"]));
        assert!(rows(&lua, &st, "", 10).is_empty());
        Ok(())
    }

    #[test]
    fn remote_empty_search_waits_for_active_static_favorites_only() -> mlua::Result<()> {
        let lua = Lua::new();
        let st = state();
        let noop = lua.create_function(|_, ()| Ok(()))?;
        st.tramp.replace(Some(crate::state::Trampolines {
            run: noop.clone(),
            query: noop.clone(),
            cancel_query: noop,
            items: lua
                .load("return function(_, set) publish = set end")
                .eval()?,
        }));
        let uid = register_source(
            &lua,
            &st,
            lua.load("return {name='pins',items=function() end}")
                .eval()?,
        )?;
        register_source(
            &lua,
            &st,
            lua.load("return {name='other',prefix='?',items={}}")
                .eval()?,
        )?;
        option(&st, "launcher.favorites", json!(["/one"]));
        let remote = |text| query(&lua, &st, Client::Remote, text, None, 1);
        let pending = || crate::engine::query_activity(&st, Client::Remote).pending;
        remote("");
        assert!(pending());
        remote("?x");
        assert!(!pending());
        remote("");
        assert!(pending());
        lua.load("publish({{title='One',file='/one'}})").exec()?;
        assert!(!pending());
        let result: Value = serde_json::from_str(&remote("")).unwrap();
        assert_eq!(result["items"][0]["section"], "Favorites");
        remove_source(&lua, &st, uid);
        st.tramp.take();
        Ok(())
    }

    #[test]
    fn prefix_visibility_and_debounce_follow_the_latest_query() -> mlua::Result<()> {
        let lua = Lua::new();
        let st = state();
        register_source(
            &lua,
            &st,
            lua.load("return {name='smile', prefix='😎', debounce=3600, query=function() end}")
                .eval()?,
        )?;
        assert_eq!(query_prefix(&st, "  😎work"), (3, 6));
        for i in 0..100 {
            rows(&lua, &st, &format!("  😎{i}"), 1);
            assert_eq!(st.timers.borrow().len(), 1);
        }
        query(&lua, &st, Client::Remote, "😎remote", Some(1), 1);
        assert_eq!(st.timers.borrow().len(), 2);
        cancel_inactive(&st, Client::Ui, &[]);
        assert_eq!(st.timers.borrow().len(), 1);
        option(&st, "search.disabled", json!(["smile"]));
        assert_eq!(query_prefix(&st, "😎work"), (0, 0));
        assert!(st.timers.borrow().is_empty());
        Ok(())
    }

    #[test]
    fn visibility_and_order_follow_live_source_names_and_minimum_lengths() -> mlua::Result<()> {
        let lua = Lua::new();
        let st = state();
        option(&st, "search.hidden", json!(["File"]));
        option(&st, "search.order", json!(["two", "one"]));
        for spec in [
            "return {name='one', title='File', items={'Find Me'}}",
            "return {name='two', items={'Find Alternative'}}",
            "return {name='prefix', prefix='?', items={'Find Me'}}",
        ] {
            register_source(&lua, &st, lua.load(spec).eval()?)?;
        }
        assert!(!source_eligible(&st, "one", None));
        assert!(!source_eligible(&st, "prefix", None));
        let uid = register_source(
            &lua,
            &st,
            lua.load("return {name='File', items={}}").eval()?,
        )?;
        assert!(source_eligible(&st, "one", None));
        option(&st, "search.min_query", json!({"one": 10}));
        assert!(!direct(&lua, &st, "Find Me"));
        assert!(st.sources.borrow()[0].loaded.is_none());
        assert!(!source_eligible(&st, "one", Some("12345678e\u{301}")));
        assert!(source_eligible(&st, "one", Some("123456789é")));
        option(&st, "search.min_query", json!({}));
        assert_eq!(rows(&lua, &st, "Find", 1)[0]["title"], "Find Alternative");
        option(&st, "search.order", json!(["one", "two"]));
        assert_eq!(rows(&lua, &st, "Find", 1)[0]["title"], "Find Me");
        remove_source(&lua, &st, uid);
        assert!(!source_eligible(&st, "one", None));
        Ok(())
    }

    #[test]
    fn dynamic_aliases_ignore_duplicate_owners_and_stale_publications() -> mlua::Result<()> {
        let lua = Lua::new();
        let st = state();
        register_source(&lua, &st, lua.load("return {name='static', items={{title='Find', id='same', alias='find'}, 'Zqxv test'}}").eval()?)?;
        let uid = register_source(
            &lua,
            &st,
            lua.load("return {name='dynamic', query=function() end}")
                .eval()?,
        )?;
        let publish = |request, code| -> mlua::Result<bool> {
            Ok(crate::engine::set_dynamic(
                &lua,
                &st,
                uid,
                Client::Ui,
                request,
                Some(lua.load(code).eval()?),
            ))
        };
        let request = |text| {
            rows(&lua, &st, text, 3);
            st.sources.borrow()[1].dynamic[0].request
        };
        let first = request("find");
        let second = request("zqxv");
        assert!(publish(second, "return {{title='Shortcut',alias='zqxv'}}")?);
        assert_eq!(rows(&lua, &st, "zqxv", 1)[0]["title"], "Shortcut");
        let third = request("find");
        assert!(!publish(first, "return {'Obsolete'}")?);
        assert!(publish(
            third,
            "return {{title='Proxy',id='same',alias='find'}}"
        )?);
        assert_eq!(rows(&lua, &st, "find", 1)[0]["alias_match"], "exact");
        assert_eq!(alias_conflicts(&lua, &st, false), json!([]));
        assert!(publish(
            third,
            "return {{title='Distinct',id='other',alias='find'}}"
        )?);
        assert_eq!(rows(&lua, &st, "find", 1)[0]["alias_match"], "ambiguous");
        assert_eq!(alias_conflicts(&lua, &st, false)[0]["alias"], "find");
        option(&st, "search.disabled", json!(["dynamic"]));
        assert!(!publish(third, "return {'Obsolete'}")?);
        Ok(())
    }

    #[test]
    fn browse_redistributes_unused_space_without_starving_small_sources() -> mlua::Result<()> {
        let lua = Lua::new();
        let st = state();
        option(&st, "launcher.empty", json!("all"));
        option(&st, "launcher.suggestions", json!(6));
        for (name, count) in [("many", 50), ("none", 0), ("few", 2)] {
            let code = format!("local t={{}} for i=1,{count} do t[i]='{name}'..i end return {{name='{name}', items=t}}");
            register_source(&lua, &st, lua.load(code).eval()?)?;
        }
        let list = rows(&lua, &st, "", 20);
        assert_eq!(list.len(), 20);
        assert_eq!(list[17]["title"], "many18");
        assert_eq!(list[18]["title"], "few1");
        assert_eq!(list[19]["title"], "few2");
        Ok(())
    }

    #[test]
    fn small_limits_keep_local_matches_and_fill_spare_slots() -> mlua::Result<()> {
        let lua = Lua::new();
        let st = state();
        register_source(
            &lua,
            &st,
            lua.load("return {name='web',fallback=true,query=function() end}")
                .eval()?,
        )?;
        for count in [0, 1, 3, 12] {
            let code = format!("local items={{}} for i=1,{count} do items[i]='Local '..i end return {{name='local', items=items}}");
            register_source(&lua, &st, lua.load(code).eval()?)?;
            rows(&lua, &st, "local", 1);
            let request = st.sources.borrow()[0].dynamic[0].request;
            let uid = st.sources.borrow()[0].uid;
            let links = lua.load("return {'Web one', 'Web two'}").eval()?;
            assert!(crate::engine::set_dynamic(
                &lua,
                &st,
                uid,
                Client::Ui,
                request,
                Some(links)
            ));
            for limit in [1, 2, 3, 12] {
                let list = rows(&lua, &st, "local", limit);
                assert_eq!(list.len(), limit.min(count + 2));
                assert!(list
                    .iter()
                    .take(count.min(3))
                    .all(|r| r["title"].as_str().unwrap().starts_with("Local")));
            }
        }
        Ok(())
    }

    #[test]
    fn equivalent_titles_match_and_highlight_the_same_graphemes() -> mlua::Result<()> {
        let lua = Lua::new();
        let st = state();
        register_source(
            &lua,
            &st,
            lua.load("return {name='accent',items={'Café','Cafe','Cafe\u{301}','Calendar'}}")
                .eval()?,
        )?;
        let list = rows(&lua, &st, "café", 10);
        assert_eq!(list, rows(&lua, &st, "cafe\u{301}", 10));
        for row in list.iter().take(3) {
            assert_eq!(row["hl"], json!([0, 1, 2, 3]));
        }
        Ok(())
    }

    #[test]
    fn empty_query_rebuilds_after_an_inactive_source_is_removed() -> mlua::Result<()> {
        let lua = Lua::new();
        let st = state();
        option(&st, "launcher.empty", json!("all"));

        let inactive = lua
            .load("return {name = 'inactive', root = false}")
            .eval()?;
        let visible = lua
            .load("return {name = 'visible', items = {'Visible'}}")
            .eval()?;
        let uid = register_source(&lua, &st, inactive)?;
        register_source(&lua, &st, visible)?;

        let first = query(&lua, &st, Client::Ui, "", None, 1);
        let first: Value = serde_json::from_str(&first).unwrap();
        assert_eq!(first["items"][0]["title"], "Visible");
        let cached = query(&lua, &st, Client::Ui, "", None, 1);
        let cached: Value = serde_json::from_str(&cached).unwrap();
        assert_eq!(cached["items"], first["items"]);
        remove_source(&lua, &st, uid);
        assert!(st.ui_dirty.get());
        let updated = query(&lua, &st, Client::Ui, "", None, 1);
        let updated: Value = serde_json::from_str(&updated).unwrap();
        assert_eq!(updated["items"], first["items"]);
        Ok(())
    }
}
