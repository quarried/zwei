use super::{rank::Section, Item, Source};
use crate::conv::{bool_field, json_str, str_field};
use mlua::{Table, Value};
use std::fmt::Write;

pub(super) struct Presentation<'a> {
    pub text: &'a str,
    pub input: Option<&'a str>,
    pub badges: bool,
    pub alias: &'a str,
    pub conflict: bool,
}

pub(super) struct Row<'a> {
    pub source: &'a Source,
    pub item: &'a Item,
    pub section: Section,
    pub data: Option<Table>,
}

fn put(out: &mut String, key: &str, value: &str) {
    if !value.is_empty() {
        let _ = write!(out, ",\"{key}\":");
        json_str(out, value);
    }
}

fn details(out: &mut String, data: &Table) {
    let alias = match data.raw_get::<Value>("alias") {
        Ok(Value::String(alias)) => alias.to_string_lossy(),
        Ok(Value::Table(aliases)) => aliases
            .sequence_values::<String>()
            .flatten()
            .min_by(|a, b| a.len().cmp(&b.len()).then_with(|| a.cmp(b)))
            .unwrap_or_default(),
        _ => String::new(),
    };
    put(out, "alias", &alias);
    if bool_field(data, "_plugin_symbol") == Some(true) {
        out.push_str(",\"plugin_symbol\":true");
    }
    let disabled = match data.raw_get::<Value>("disabled") {
        Ok(Value::String(reason)) => Some(reason.to_string_lossy()),
        Ok(Value::Boolean(true)) => Some("Not available on this Mac".into()),
        _ => None,
    };
    if let Some(reason) = disabled {
        if matches!(data.raw_get::<Value>("fix"), Ok(Value::Function(_))) {
            out.push_str(",\"fixable\":true");
        }
        put(out, "disabled", &reason);
    }
    if ["file", "url", "text", "image", "drag"]
        .iter()
        .any(|key| !matches!(data.raw_get::<Value>(*key), Ok(Value::Nil)))
    {
        out.push_str(",\"drag\":true");
    }
}

impl Row<'_> {
    fn field(&self, name: &str) -> String {
        self.data
            .as_ref()
            .map(|data| str_field(data, name))
            .unwrap_or_default()
    }

    fn write_alias(&self, out: &mut String, view: &Presentation) {
        if self.item.disabled || view.alias.is_empty() {
            return;
        }
        if let Some(alias) = self.item.matching_alias(view.alias) {
            put(out, "matched_alias", alias);
            put(
                out,
                "alias_match",
                if alias != view.alias {
                    "prefix"
                } else if view.conflict {
                    "ambiguous"
                } else {
                    "exact"
                },
            );
        }
    }

    pub fn write(&self, out: &mut String, view: &Presentation, highlights: &[u32]) {
        out.push_str("{\"id\":");
        match &self.item.key {
            Some(key) => json_str(out, &format!("{}\u{1e}{key}", self.source.name)),
            None => json_str(out, &self.item.id),
        }
        out.push_str(",\"title\":");
        json_str(out, &self.item.label());
        match view.input {
            Some(input) => put(out, "subtitle", input),
            None => put(out, "subtitle", &self.field("subtitle")),
        }
        let icon = self.field("icon");
        put(
            out,
            "icon",
            if icon.is_empty() {
                &self.source.icon
            } else {
                &icon
            },
        );
        let badge = self.field("badge");
        let show_source = badge.is_empty() && view.badges && self.section != Section::Fallback;
        put(
            out,
            "badge",
            if show_source {
                &self.source.title
            } else {
                &badge
            },
        );
        put(out, "mark", &self.field("mark"));
        put(out, "shortcut", &self.field("shortcut"));
        self.write_alias(out, view);
        if let Some(data) = &self.data {
            details(out, data);
        }
        match self.section {
            Section::Favorite => put(out, "section", "Favorites"),
            Section::Suggested => put(out, "section", "Suggestions"),
            Section::Source => put(out, "section", &self.source.title),
            Section::Fallback => put(out, "section", &format!("Use “{}” with", view.text)),
            Section::None => put(out, "section", &self.field("section")),
        }
        if !highlights.is_empty() {
            out.push_str(",\"hl\":[");
            for (i, n) in highlights.iter().enumerate() {
                if i > 0 {
                    out.push(',');
                }
                let _ = write!(out, "{n}");
            }
            out.push(']');
        }
        out.push('}');
    }
}
