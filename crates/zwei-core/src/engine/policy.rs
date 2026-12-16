use super::rank::Tuning;
use crate::state::State;
use std::collections::HashMap;
use std::rc::Rc;
use unicode_segmentation::UnicodeSegmentation;

fn tight(prefix: &str) -> bool {
    let mut chars = prefix.chars();
    chars.next().is_some_and(|c| !c.is_alphanumeric()) && chars.next().is_none()
}

fn keyword(st: &State, word: &str) -> Option<String> {
    st.options.borrow().with("launcher.keywords", |m| {
        m.get(word.to_lowercase())?.as_str().map(String::from)
    })
}

pub(super) fn expand(st: &State, text: &str) -> Option<String> {
    let (word, rest) = text.split_once(' ')?;
    let to = keyword(st, word)?;
    let rest = rest.trim_start();
    Some(if tight(&to) {
        format!("{to}{rest}")
    } else {
        format!("{} {rest}", to.trim_end())
    })
}

pub(super) struct Rule {
    pub(super) disabled: bool,
    pub(super) root: bool,
    pub(super) items: Option<usize>,
    pub(super) dynamic: Option<usize>,
}

impl Rule {
    pub(super) fn eligible(&self, len: usize) -> bool {
        self.root
            && (self.items.is_some_and(|n| len >= n) || self.dynamic.is_some_and(|n| len >= n))
    }
}

#[derive(Default)]
pub(crate) struct Policy {
    pub(super) tune: Tuning,
    pub(super) by_name: HashMap<String, usize>,
    pub(super) by_uid: HashMap<u64, usize>,
    pub(super) rules: Vec<Rule>,
    pub(super) root: Vec<usize>,
    prefixes: Vec<usize>,
    pub(super) weights: Vec<Option<f32>>,
    pub(super) priorities: Vec<usize>,
    pub(super) reserves: Vec<usize>,
    pub(super) favorites: HashMap<String, usize>,
}

pub(super) fn length(text: &str) -> usize {
    let text = text.trim();
    if text.is_ascii() {
        text.len()
    } else {
        text.graphemes(true).count()
    }
}

pub(super) fn policy(st: &State) -> Rc<Policy> {
    if let Some(policy) = st.search_policy.borrow().as_ref() {
        return policy.clone();
    }
    let sources = st.sources.borrow();
    let mut p = Policy {
        tune: tuning(st),
        ..Policy::default()
    };
    for (i, s) in sources.iter().enumerate() {
        p.by_name.insert(s.name.clone(), i);
        p.by_uid.insert(s.uid, i);
    }
    let disabled = names(st, "search.disabled");
    let hidden = names(st, "search.hidden");
    let order = names(st, "search.order");
    let min_query = st.opt("search.min_query");
    let weights = st.opt("search.weights");
    let reserves = st.opt("search.reserve");
    for (i, s) in sources.iter().enumerate() {
        let named = |key: &str| {
            p.by_name.get(key).map_or_else(
                || key.eq_ignore_ascii_case(&s.name) || key.eq_ignore_ascii_case(&s.title),
                |&idx| idx == i,
            )
        };
        let lookup = |map: &serde_json::Value| {
            let v = map.get(&s.name).or_else(|| {
                map.as_object()?
                    .iter()
                    .find(|(k, _)| named(k))
                    .map(|(_, value)| value)
            })?;
            v.as_f64()
                .or_else(|| v.as_str()?.trim().parse().ok())
                .filter(|n| n.is_finite())
        };
        let disabled = disabled.iter().any(|key| named(key));
        let root =
            s.root && s.prefix.is_empty() && !disabled && !hidden.iter().any(|key| named(key));
        let min = lookup(&min_query).map(|n| n as usize);
        p.rules.push(Rule {
            disabled,
            root,
            items: s
                .has_items
                .then(|| min.unwrap_or(if s.has_query { 0 } else { s.min_query })),
            dynamic: s.has_query.then(|| min.unwrap_or(s.min_query)),
        });
        if root {
            p.root.push(i);
        } else if !disabled && !s.prefix.is_empty() {
            p.prefixes.push(i);
        }
        p.weights
            .push(lookup(&weights).and_then(super::rank::weight));
        if order.is_empty() {
            p.reserves
                .push(lookup(&reserves).unwrap_or_default() as usize);
        } else {
            p.priorities
                .push(order.iter().position(|k| named(k)).unwrap_or(usize::MAX));
        }
    }
    if !order.is_empty() {
        p.root.sort_by_key(|&i| p.priorities[i]);
    }
    p.prefixes
        .sort_by_key(|&i| std::cmp::Reverse(sources[i].prefix.len()));
    for (i, key) in names(st, "launcher.favorites").into_iter().enumerate() {
        p.favorites.entry(key).or_insert(i);
    }
    let p = Rc::new(p);
    st.empty_rank.take();
    st.search_policy.replace(Some(p.clone()));
    p
}

pub(super) fn prefix(st: &State, policy: &Policy, text: &str) -> Option<(usize, usize)> {
    let sources = st.sources.borrow();
    policy.prefixes.iter().find_map(|&i| {
        let p = &sources[i].prefix;
        let rest = text.strip_prefix(p.as_str())?;
        (tight(p) || rest.starts_with(char::is_whitespace)).then_some((i, p.len()))
    })
}

pub(crate) fn query_prefix(st: &State, raw: &str) -> (usize, usize) {
    let text = raw.trim_start();
    let offset = raw.len() - text.len();
    let len = prefix(st, &policy(st), text).map(|(_, n)| n).or_else(|| {
        let (word, _) = text.split_once(' ')?;
        keyword(st, word).map(|_| word.len())
    });
    len.map_or((0, 0), |n| (offset + 1, offset + n))
}

pub(crate) fn source_eligible(st: &State, name: &str, query: Option<&str>) -> bool {
    let policy = policy(st);
    policy.by_name.get(name).is_some_and(|&i| {
        let rule = &policy.rules[i];
        query.map_or(rule.root, |text| rule.eligible(length(text)))
    })
}

fn names(st: &State, key: &str) -> Vec<String> {
    st.options.borrow().with(key, |v| {
        v.as_array()
            .into_iter()
            .flatten()
            .filter_map(|v| v.as_str().map(String::from))
            .collect()
    })
}

fn tuning(st: &State) -> Tuning {
    let d = Tuning::default();
    let n = |k: &str, v: f32| st.opt_num(k, v as f64) as f32;
    Tuning {
        substring: st.opt_is("search.match", "substring"),
        case: st.options.borrow().with("search.case", |v| {
            v.as_str().unwrap_or("ignore").to_string()
        }),
        strictness: n("search.strictness", d.strictness),
        frecency: n("search.rank.frecency", d.frecency),
        prefix: n("search.rank.prefix", d.prefix),
        exact: n("search.rank.exact", d.exact),
        alias: n("search.rank.alias", d.alias),
        keywords: n("search.rank.keywords", d.keywords),
        fallbacks: st.opt_num("search.max_fallbacks", d.fallbacks as f64) as usize,
    }
}
