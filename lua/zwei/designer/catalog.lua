local function prop(key, title, kind, default) return { key = key, title = title, type = kind, default = default } end

local function string_prop(key, title, default) return prop(key, title, "string", default) end
local function bool(key, title, default) return prop(key, title, "bool", default) end

local function num(key, title, min, max, default, step)
  local p = prop(key, title, "number", default)
  p.min, p.max, p.step = min, max, step
  return p
end

local function enum(key, title, default, ...)
  local p = prop(key, title, "enum", default)
  p.choices = { ... }
  return p
end

local common <const> = {
  string_prop("title", "Panel Title"),
  num("width", "Panel Width", 240, 1200),
  num("height", "Panel Height", 100, 1000),
  num("w", "Width", 0, 1200),
  num("h", "Height", 0, 1000),
  bool("grow", "Grow"),
  bool("hidden", "Hidden"),
  num("opacity", "Opacity", 0, 1, 1),
  string_prop("tip", "Tooltip"),
}
for i = 1, 3 do
  common[i].hint = "Applies to the root component"
end

local align <const> = enum("align", "Alignment", "fill", "start", "center", "end", "fill", "baseline")
local gap <const> = num("gap", "Spacing", 0, 100, 12)
local pad <const> = num("pad", "Padding", 0, 100)
local equal <const> = bool("equal", "Equal Sizes")
local enabled <const> = bool("enabled", "Enabled", true)
local size <const> = enum("size", "Size", "regular", "small", "regular", "large")
local label <const> = string_prop("label", "Label")
local bind <const> = string_prop("bind", "State Key")
bind.hint = "Share a value across controls and include it in workflow output"
local value_text <const> = string_prop("value", "Initial Value", "")
local choices <const> = prop("choices", "Choices", "list", { "Option" })
local icon <const> = string_prop("icon", "SF Symbol")
local on_click <const> = enum("on_click", "On Click", "none", "none", "continue", "submit", "cancel")
local on_submit <const> = enum("on_submit", "On Return", "none", "none", "continue", "submit", "cancel")

local entries, kinds = {}, {}

local function add(kind, title, group, symbol, container, props, events, input, reads)
  local entry = {
    kind = kind,
    title = title,
    group = group,
    icon = symbol,
    container = container,
    properties = {},
    events = setmetatable({}, { __array = true }),
  }
  local by = {}
  for _, p in ipairs(props) do
    entry.properties[#entry.properties + 1], by[p.key] = p, p
  end
  for _, p in ipairs(common) do
    entry.properties[#entry.properties + 1], by[p.key] = p, p
  end
  for _, e in ipairs(events or {}) do
    entry.events[#entry.events + 1] = { key = e.key, title = e.title, choices = e.choices }
  end
  entries[#entries + 1], kinds[kind] = entry, { properties = by, container = container, input = input, reads = reads }
end

add("col", "Column", "Layout", "rectangle.split.1x2", true, { gap, pad, align, equal })
add("row", "Row", "Layout", "rectangle.split.2x1", true, { gap, pad, align, equal, bool("wrap", "Wrap Rows") })
add("scroll", "Scroll", "Layout", "scroll", true, { gap, pad })
add("card", "Card", "Layout", "rectangle.roundedtop", true, {
  gap,
  pad,
  align,
  num("radius", "Corner Radius", 0, 80, 12),
  enum("style", "Style", "fill", "fill", "glass", "clear", "outline"),
  enum("axis", "Direction", "vertical", "vertical", "horizontal"),
  string_prop("color", "Color"),
})
add("section", "Section", "Layout", "list.bullet.rectangle", true, { label, gap })
add("spacer", "Spacer", "Layout", "arrow.left.and.right", false, {})
add("divider", "Divider", "Layout", "minus", false, {})
add("text", "Text", "Display", "textformat", false, {
  string_prop("text", "Text", "Text"),
  bind,
  enum("style", "Style", "body", "title", "headline", "body", "caption", "label", "mono", "digits"),
  num("size", "Font Size", 8, 96),
  num("lines", "Lines", 0, 100, nil, 1),
  enum("align", "Alignment", "left", "left", "center", "right"),
  string_prop("color", "Color"),
  bool("selectable", "Selectable"),
}, nil, nil, "string")
add(
  "icon",
  "Icon",
  "Display",
  "star",
  false,
  { string_prop("icon", "SF Symbol", "star"), num("size", "Size", 8, 128, 18), string_prop("color", "Color") }
)
add(
  "progress",
  "Progress",
  "Display",
  "chart.bar",
  false,
  { num("value", "Fraction", 0, 1, 0), bind, bool("ring", "Show as Ring") },
  nil,
  nil,
  "number"
)
add("button", "Button", "Controls", "button.programmable", false, {
  string_prop("label", "Label", "Continue"),
  icon,
  size,
  enabled,
  enum("style", "Style", "push", "push", "glass", "plain", "primary"),
  on_click,
}, { on_click })
add("field", "Text Field", "Controls", "character.cursor.ibeam", false, {
  label,
  bind,
  value_text,
  string_prop("placeholder", "Placeholder"),
  size,
  enabled,
  bool("mono", "Monospaced"),
  on_submit,
}, { on_submit }, "string")
add(
  "editor",
  "Text Editor",
  "Controls",
  "doc.text",
  false,
  { label, bind, value_text, bool("editable", "Editable", true) },
  nil,
  "string"
)
add(
  "toggle",
  "Toggle",
  "Controls",
  "switch.2",
  false,
  { label, bind, bool("value", "Initial Value", false), size, enabled },
  nil,
  "boolean"
)
for _, k in ipairs { { "picker", "Picker", "list.bullet" }, { "segmented", "Segmented", "rectangle.split.3x1" } } do
  add(
    k[1],
    k[2],
    "Controls",
    k[3],
    false,
    { label, bind, string_prop("value", "Initial Choice"), choices, size, enabled },
    nil,
    "string"
  )
end
add("stepper", "Stepper", "Controls", "plusminus", false, {
  label,
  bind,
  num("value", "Initial Value", -1e9, 1e9, 0),
  num("min", "Minimum", -1e9, 1e9, -100),
  num("max", "Maximum", -1e9, 1e9, 100),
  num("step", "Step", 0.0001, 1e9, 1),
  bool("integer", "Whole Numbers", true),
  string_prop("unit", "Unit"),
  enabled,
}, nil, "number")
add("slider", "Slider", "Controls", "slider.horizontal.3", false, {
  label,
  bind,
  num("value", "Initial Value", -1e9, 1e9, 0),
  num("min", "Minimum", -1e9, 1e9, 0),
  num("max", "Maximum", -1e9, 1e9, 1),
  enabled,
}, nil, "number")
add(
  "duration",
  "Duration",
  "Controls",
  "timer",
  false,
  { label, bind, num("value", "Initial Seconds", 0, 1e9, 0), enabled },
  nil,
  "number"
)
add(
  "color",
  "Color",
  "Controls",
  "paintpalette",
  false,
  { label, bind, string_prop("value", "Initial Hex Color", "#808080") },
  nil,
  "string"
)

return { entries = entries, kinds = kinds }
