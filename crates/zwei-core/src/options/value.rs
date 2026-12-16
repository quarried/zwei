use super::OptionDef;
use serde_json::{json, Value as JV};
use std::collections::HashSet;

pub fn parse_duration(s: &str) -> Option<f64> {
    let s = s.trim();
    if let Ok(n) = s.parse::<f64>() {
        return n.is_finite().then_some(n);
    }
    if let Some((m, sec)) = s.split_once(':') {
        let total = m.parse::<f64>().ok()? * 60.0 + sec.parse::<f64>().ok()?;
        return total.is_finite().then_some(total);
    }
    let (mut total, mut num, mut any) = (0.0, String::new(), false);
    for c in s.chars() {
        if c.is_ascii_digit() || c == '.' {
            num.push(c);
        } else if !c.is_whitespace() {
            let mult = match c.to_ascii_lowercase() {
                's' => 1.0,
                'm' => 60.0,
                'h' => 3600.0,
                'd' => 86400.0,
                'w' => 604800.0,
                _ => return None,
            };
            total += num.parse::<f64>().ok()? * mult;
            num.clear();
            any = true;
        }
    }
    (any && num.is_empty() && total.is_finite()).then_some(total)
}

pub fn format_duration(secs: f64) -> String {
    if secs < 0.0 || secs.fract() != 0.0 || secs >= u64::MAX as f64 {
        return secs.to_string();
    }
    let s = secs as u64;
    let (h, m, sec) = (s / 3600, s % 3600 / 60, s % 60);
    let mut out = String::new();
    if h > 0 {
        out.push_str(&format!("{h}h"));
    }
    if m > 0 {
        out.push_str(&format!("{m}m"));
    }
    if sec > 0 || out.is_empty() {
        out.push_str(&format!("{sec}s"));
    }
    if parse_duration(&out) == Some(secs) {
        out
    } else {
        secs.to_string()
    }
}

fn list(value: JV) -> Option<Vec<JV>> {
    match value {
        JV::Array(a) => Some(a),
        JV::Object(o) if o.is_empty() => Some(Vec::new()),
        JV::String(s) => match serde_json::from_str::<JV>(&s) {
            Ok(JV::Array(a)) => Some(a),
            _ => Some(
                s.split(',')
                    .map(str::trim)
                    .filter(|p| !p.is_empty())
                    .map(|p| JV::String(p.into()))
                    .collect(),
            ),
        },
        _ => None,
    }
}

pub(super) fn supported_chord(chord: &str) -> bool {
    if chord.is_empty() || chord == "+" || chord.ends_with("++") {
        return true;
    }
    let key = chord.rsplit('+').next().unwrap_or_default();
    (key.len() == 1 && key.as_bytes()[0].is_ascii_graphic())
        || matches!(
            key,
            "space"
                | "enter"
                | "tab"
                | "escape"
                | "delete"
                | "forwarddelete"
                | "up"
                | "down"
                | "left"
                | "right"
                | "home"
                | "end"
                | "pageup"
                | "pagedown"
        )
        || key
            .strip_prefix('f')
            .and_then(|n| n.parse::<u8>().ok())
            .is_some_and(|n| (1..=12).contains(&n))
}

pub fn coerce_loaded(d: &OptionDef, value: JV) -> Result<JV, String> {
    if d.kind == "multiselect" {
        if let Some(mut items) = list(value.clone()) {
            items.retain(|v| v.as_str().is_some_and(|s| d.choices.iter().any(|c| c == s)));
            return coerce(d, JV::Array(items));
        }
    }
    coerce(d, value)
}

pub fn coerce(d: &OptionDef, value: JV) -> Result<JV, String> {
    let bad = |want: &str| format!("`{}` expects {want}, got {}", d.key, value);
    let clamp = |n: f64| {
        d.max.map_or(d.min.map_or(n, |m| n.max(m)), |m| {
            d.min.map_or(n, |lo| n.max(lo)).min(m)
        })
    };
    let number = |v: &JV| {
        match v {
            JV::Number(n) => n.as_f64(),
            JV::String(s) => s.trim().parse::<f64>().ok(),
            _ => None,
        }
        .filter(|n| n.is_finite())
    };
    match d.kind.as_str() {
        "bool" => match &value {
            JV::Bool(_) => Ok(value),
            JV::String(s) => match s.to_lowercase().as_str() {
                "true" | "on" | "yes" | "1" => Ok(JV::Bool(true)),
                "false" | "off" | "no" | "0" => Ok(JV::Bool(false)),
                _ => Err(bad("true or false")),
            },
            _ => Err(bad("true or false")),
        },
        "int" => number(&value)
            .map(|n| JV::from(clamp(n.round()) as i64))
            .ok_or_else(|| bad("a whole number")),
        "number" => number(&value)
            .map(|n| json!(clamp(n)))
            .ok_or_else(|| bad("a number")),
        "duration" => match &value {
            JV::Number(_) => number(&value)
                .map(|n| json!(clamp(n)))
                .ok_or_else(|| bad("a duration")),
            JV::String(s) => parse_duration(s)
                .map(|n| json!(clamp(n)))
                .ok_or_else(|| bad("a duration such as 25m")),
            _ => Err(bad("a duration such as 25m")),
        },
        "enum" => {
            let s = value
                .as_str()
                .ok_or_else(|| bad("one of the listed choices"))?;
            if d.choices.is_empty() || d.choices.iter().any(|c| c == s) {
                Ok(value)
            } else {
                Err(format!(
                    "`{}` must be one of: {}",
                    d.key,
                    d.choices.join(", ")
                ))
            }
        }
        "list" => list(value.clone())
            .map(JV::Array)
            .ok_or_else(|| bad("a list")),
        "multiselect" => {
            let mut items = list(value.clone()).ok_or_else(|| bad("a list of choice IDs"))?;
            if items
                .iter()
                .any(|v| !v.as_str().is_some_and(|s| d.choices.iter().any(|c| c == s)))
            {
                return Err(format!(
                    "Use these choices for `{}`: {}",
                    d.key,
                    d.choices.join(", ")
                ));
            }
            let mut seen = HashSet::new();
            items.retain(|item| seen.insert(item.as_str().unwrap_or("").to_owned()));
            Ok(JV::Array(items))
        }
        "map" => match &value {
            JV::Object(_) => Ok(value),
            JV::Array(a) if a.is_empty() => Ok(json!({})),
            JV::String(s) => match serde_json::from_str::<JV>(s) {
                Ok(JV::Object(o)) => Ok(JV::Object(o)),
                _ => Err(bad("a table")),
            },
            _ => Err(bad("a table")),
        },
        "hotkey" => match &value {
            JV::String(s) => Ok(JV::String(crate::keys::normalize(s))),
            JV::Bool(false) => Ok(JV::String(String::new())),
            _ => Err(bad("a key chord such as alt+space, or \"\" for none")),
        },
        _ => match &value {
            JV::String(_) => Ok(value),
            JV::Number(n) => Ok(JV::String(n.to_string())),
            JV::Bool(b) => Ok(JV::String(b.to_string())),
            _ => Err(bad("text")),
        },
    }
}

pub fn lua_key(k: &str) -> String {
    if crate::flow::ident(k) {
        k.to_string()
    } else {
        format!("[{}]", lua_string(k))
    }
}

pub fn lua_string(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 2);
    out.push('"');
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 32 => out.push_str(&format!("\\{:03}", c as u32)),
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

pub fn lua_value(out: &mut String, v: &JV, depth: usize) {
    match v {
        JV::Null => out.push_str("nil"),
        JV::Bool(b) => out.push_str(if *b { "true" } else { "false" }),
        JV::Number(n) => out.push_str(&n.to_string()),
        JV::String(s) => out.push_str(&lua_string(s)),
        JV::Array(a) if a.iter().all(|x| !x.is_object() && !x.is_array()) => {
            out.push_str("{ ");
            for (i, x) in a.iter().enumerate() {
                if i > 0 {
                    out.push_str(", ");
                }
                lua_value(out, x, depth);
            }
            out.push_str(if a.is_empty() { "}" } else { " }" });
        }
        JV::Array(a) => {
            out.push_str("{\n");
            for x in a {
                out.push_str(&"  ".repeat(depth + 1));
                lua_value(out, x, depth + 1);
                out.push_str(",\n");
            }
            out.push_str(&"  ".repeat(depth));
            out.push('}');
        }
        JV::Object(o) => {
            if o.is_empty() {
                out.push_str("{}");
                return;
            }
            out.push_str("{\n");
            let mut keys: Vec<&String> = o.keys().collect();
            keys.sort();
            for k in keys {
                out.push_str(&"  ".repeat(depth + 1));
                out.push_str(&lua_key(k));
                out.push_str(" = ");
                lua_value(out, &o[k], depth + 1);
                out.push_str(",\n");
            }
            out.push_str(&"  ".repeat(depth));
            out.push('}');
        }
    }
}
