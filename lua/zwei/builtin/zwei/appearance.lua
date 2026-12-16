local N <const> = _zwei_native
local THEME <const> = "appearance.theme"
local COLORS <const> = {
  { "Ink", "#12151C" },
  { "Slate", "#46566D" },
  { "Mist", "#D7DDE7" },
  { "Paper", "#FAF7F0" },
  { "White", "#FFFFFF" },
  { "Black", "#000000" },
  { "Blue", "#007AFF" },
  { "Sky", "#52B8FF" },
  { "Teal", "#008C91" },
  { "Mint", "#52D9AF" },
  { "Forest", "#237354" },
  { "Gold", "#F5BB39" },
  { "Orange", "#F47729" },
  { "Red", "#E2384D" },
  { "Rose", "#F15490" },
  { "Purple", "#9254D8" },
  { "Lilac", "#B4A0FF" },
  { "Indigo", "#5856D6" },
}
local M = {}

local function label(o, value)
  if o.type == "bool" then return value and "On" or "Off" end
  if type(value) == "number" then return ("%g"):format(value) .. o.unit end
  if o.type == "font" then return value ~= "" and value or "System Font" end
  if o.type == "color" then return value ~= "" and value or "Automatic" end
  if o.themes[value] and o.themes[value].title then return o.themes[value].title end
  return o.choice_titles[value] or zwei.str.title((value:gsub("_", " ")))
end

local function icon(o, value)
  if o.type == "color" then return value ~= "" and "color:" .. value or "symbol:circle.lefthalf.filled" end
  if o.type == "font" then return "symbol:textformat" end
  return o.key == THEME and "symbol:paintpalette" or "symbol:slider.horizontal.3"
end

local function title(o) return o.subgroup ~= "" and o.subgroup .. " " .. o.title or o.title end

function M.choose(key)
  local o = N.opt_describe(key)
  if not o.editable then zwei.fail("Edit this setting in init.lua") end
  local items, values, seen = {}, {}, {}
  local pane = key == "launcher.preview" or key == "appearance.preview_position" or key == "appearance.preview_width"
  local function row(value, name)
    local current = value == o.value
    return {
      title = name,
      keywords = { tostring(value) },
      action = "Apply",
      badge = current and "✓" or nil,
      icon = icon(o, value),
      subtitle = o.type == "color" and value ~= name and value or key ~= THEME and title(o) or nil,
      preview = pane and {
        title = title(o),
        subtitle = name,
        icon = "symbol:rectangle.split.2x1",
        text = "Previews show details about the selected result here.",
      } or nil,
      run = function()
        if zwei.option.get(key) ~= o.value then zwei.fail("This setting changed. Open it again.") end
        if not current then zwei.option.set(key, value) end
        zwei.pop()
      end,
    }
  end
  local function add(value, name)
    if seen[value] then return end
    name = name or label(o, value)
    while values[name] ~= nil do
      name = name .. " (" .. tostring(value) .. ")"
    end
    values[name], seen[value] = value, true
    items[#items + 1] = row(value, name)
  end
  local query, spans
  local hint = "Preview with ↑ ↓    Return to apply    Esc to cancel"
  if o.type == "color" then
    add("")
    for _, pair in ipairs(COLORS) do
      add(pair[2], pair[1])
    end
    hint = "Choose a color or type #RRGGBB or #RRGGBBAA"
    query = function(text)
      local hex = text:match("^%s*#(%x+)%s*$")
      if not hex or (#hex ~= 3 and #hex ~= 4 and #hex ~= 6 and #hex ~= 8) then return {} end
      hex = "#" .. hex:upper()
      if seen[hex] then return {} end
      return { row(hex, hex) }
    end
    local token = key:match("^appearance%.token_(.+)$")
    if token then spans = function(text) return { { 1, #text, token } } end end
  elseif o.type == "font" then
    add("")
    for _, name in ipairs(N.host("ui.fonts", {}) or {}) do
      add(name)
    end
  elseif o.type == "bool" then
    add(true)
    add(false)
  elseif o.min and o.max then
    local step = o.step or 1
    for i = 0, math.floor((o.max - o.min) / step + 0.5) do
      add(tonumber(("%.8g"):format(o.min + i * step)))
    end
  else
    for _, v in ipairs(o.choices) do
      add(v)
    end
  end
  add(o.value)
  zwei.push {
    title = key == THEME and "Themes" or title(o),
    icon = icon(o, o.value),
    items = items,
    limit = #items,
    placeholder = hint,
    query = query,
    spans = spans,
    _appearance = { key = key, values = values, color = o.type == "color" },
  }
end

local function settings()
  local out = {}
  for _, key in ipairs(require "zwei.options") do
    local o = N.opt_describe(key)
    local function choose() M.choose(key) end
    local actions
    if o.resettable then
      actions = {
        {
          "Reset to Inherited Value",
          icon = "symbol:arrow.uturn.backward",
          keep_open = true,
          run = function()
            zwei.option.reset(key)
            zwei.refresh()
          end,
        },
      }
    end
    out[#out + 1] = {
      id = key,
      title = title(o),
      subtitle = label(o, o.value),
      section = o.tab,
      icon = icon(o, o.value),
      keywords = { key, o.group },
      disabled = not o.editable and "Edit in init.lua" or nil,
      action = "Choose",
      run = choose,
      drill = choose,
      drill_title = "Preview",
      actions = actions,
    }
  end
  return out
end

function M.show()
  zwei.push {
    title = "Customize Launcher",
    placeholder = "Find an appearance setting",
    items = settings,
    limit = #require("zwei.options"),
    icon = "symbol:slider.horizontal.3",
  }
end

return M
