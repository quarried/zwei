local M = {}
local ICON <const> = "symbol:character.bubble"
local LANG <const> = zwei.nl.slots.lang

local function input(kind)
  if kind == "selection" then
    zwei.hide()
    local p, err = zwei.selection()
    if not p or not p.text or p.text == "" then zwei.fail(err or "Select text first") end
    return p.text
  end
  if kind == "clipboard" then
    local text = zwei.clip.safe_text()
    if not text or text == "" then zwei.fail("Clipboard text is unavailable or protected") end
    return text
  end
  return zwei.ask(
    "Text to translate",
    { title = "Google Translate", icon = ICON, ok = "Choose Language", verbatim = true }
  )
end

local function check(text)
  if not text or not text:find("%S") then return false end
  if zwei.url._verification(text) then zwei.fail("Verification links cannot be translated") end
  return true
end

local function translate(text, to, from)
  if not check(text) then return false end
  local url = "https://translate.google.com/?sl="
    .. (from or "auto")
    .. "&tl="
    .. to
    .. "&op=translate&text="
    .. zwei.url.encode(text)
  if not zwei.open(url) then zwei.fail("Could not open Google Translate") end
  return true
end

function M.choose(text, from)
  if not check(text) then return end
  local rows, seen = {}, {}
  local function add(name, pin)
    local lang = LANG.parse(name:lower())
    if lang and not seen[lang.name] then
      seen[lang.name] = true
      rows[#rows + 1] = {
        title = lang.name,
        icon = pin and "symbol:star.fill" or ICON,
        code = lang.code,
        subtitle = "Send to Google Translate",
        action = "Translate",
      }
    end
  end
  for _, name in ipairs(zwei.nl.opt("languages", {})) do
    add(name, true)
  end
  for _, name in ipairs(zwei.nl._languages()) do
    add(name)
  end
  local row = zwei.pick(rows, { title = "Google Translate", placeholder = "Translate to language" })
  if row then return translate(text, row.code, from) end
end

local titles <const> =
  { text = "Translate Text…", clipboard = "Translate Clipboard…", selection = "Translate Selected Text…" }
function M.command(kind)
  return {
    titles[kind],
    icon = ICON,
    subtitle = "Choose a language for Google Translate",
    needs = "host",
    run = function() return M.choose(input(kind)) end,
  }
end

local function source(S)
  if S.clipboard then return input("clipboard") end
  if S.selection then return input("selection") end
  return S.what
end

M.intent = {
  "translate {what} [from {source:lang}] (to|into|in) {lang:lang}",
  "{what} in {lang:lang}",
  id = "translate",
  score = -5,
  icon = ICON,
  subtitle = "Send text to Google Translate",
  action = "Open Google Translate",
  check = function(S, m)
    local first, last = table.unpack(m.words.slots.what)
    local raw = m.text:sub(m.words.at[first][3], m.words.at[last][4]):lower()
    S.clipboard, S.selection = raw == "clipboard", raw == "selection" or raw == "selected text"
    return S.what ~= ""
  end,
  title = function(S)
    local what = S.clipboard and "Clipboard" or S.selection and "Selected Text" or ("“" .. S.what .. "”")
    return "Translate " .. what .. (S.source and (" from " .. S.source.name) or "") .. " to " .. S.lang.name
  end,
  act = function(S)
    return {
      language = S.lang.code,
      from = S.source and S.source.code,
      text = S.what,
      clipboard = S.clipboard,
      selection = S.selection,
    }
  end,
  run = function(S, m) return translate(source(S), m.plan.language, m.plan.from) end,
  actions = function(S, m)
    return {
      { "Choose Another Language…", icon = ICON, run = function() return M.choose(source(S), m.plan.from) end },
    }
  end,
}

return M
