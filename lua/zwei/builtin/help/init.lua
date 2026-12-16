local help <const> = require "zwei.help"

local QUESTION <const> = {
  how = true,
  what = true,
  why = true,
  where = true,
  when = true,
  can = true,
  does = true,
  is = true,
  which = true,
  who = true,
}

local function item(h, i)
  return {
    id = "help:" .. h.page .. "#" .. h.anchor .. ":" .. i,
    title = h.title,
    subtitle = h.page_title .. (h.snippet ~= "" and (" · " .. h.snippet) or ""),
    icon = "symbol:" .. (h.icon or "questionmark.circle"),
    section = "Help",
    action = "Open Help",
    preview = function()
      return zwei.preview.markdown("## " .. h.title .. "\n\n" .. h.md, { title = h.page_title, icon = "symbol:book" })
    end,
    run = function()
      zwei.hide()
      help.open(h.page, h.anchor ~= "" and h.anchor or nil)
    end,
    actions = {
      {
        "Copy Section",
        icon = "symbol:doc.on.doc",
        key = "cmd+c",
        run = function() zwei.clip.set("## " .. h.title .. "\n\n" .. h.md) end,
      },
    },
  }
end

local function results(text, limit)
  local out = {}
  for i, h in ipairs(help.search(text, limit)) do
    out[i] = item(h, i)
  end
  return out
end

local function topics()
  local out = {}
  for _, p in ipairs(help.list()) do
    out[#out + 1] = {
      title = p.title,
      subtitle = p.summary,
      icon = "symbol:" .. p.icon,
      section = "Help",
      action = "Open Help",
      run = function()
        zwei.hide()
        help.open(p.id)
      end,
    }
  end
  return out
end

local function ask(text)
  local first = text:lower():match("^(%a+)")
  local question = text:find("?", 1, true) or (first and QUESTION[first])
  if not question and not text:find(" ") then return {} end
  local hs = help.search(text, question and 3 or 2, true)
  local out = {}
  for i, h in ipairs(hs) do
    if question or h.score >= 18 then
      local it = item(h, i)
      it.score = -(i * 5)
      out[#out + 1] = it
    end
  end
  return out
end

---@type zwei.Package
return {
  name = "help",
  title = "Help",
  icon = "symbol:questionmark.circle",
  order = 1,
  summary = "Search the Zwei Help pages",
  sources = {
    {
      name = "help",
      title = "Help",
      icon = "symbol:questionmark.circle",
      prefix = "?",
      root = true,
      frecency = false,
      query = function(text) return text == "" and topics() or results(text, 40) end,
    },
    {
      name = "help.ask",
      title = "Help",
      icon = "symbol:questionmark.circle",
      root = true,
      frecency = false,
      weight = 0.4,
      min_query = 4,
      debounce = 0.08,
      query = ask,
    },
  },
  commands = {
    {
      "Zwei Help",
      icon = "symbol:questionmark.circle",
      keywords = { "user manual", "docs", "documentation", "guide", "features" },
      alias = "help",
      run = function() help.open("") end,
    },
    {
      "Lua API Reference",
      icon = "symbol:book",
      keywords = { "docs", "api", "lua", "reference" },
      run = function() help.open("api") end,
    },
  },
}
