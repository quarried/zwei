local u = require("zwei.kit").util

local ID <const> = "com.figma.Desktop"

local function list(t) return type(t) == "table" and t or {} end

local function recent()
  local raw = zwei.fs.read(zwei.path.expand("~/Library/Application Support/Figma/settings.json"))
  local data = list(raw and zwei.json.decode(raw))
  local out, seen = {}, {}
  local function add(t, open)
    if
      type(t) ~= "table"
      or type(t.title) ~= "string"
      or t.title == ""
      or type(t.path) ~= "string"
      or not t.path:match("^/[^/%s]")
      or t.path:find("[%c\\]")
      or seen[t.path]
    then
      return
    end
    seen[t.path] = true
    out[#out + 1] = {
      title = t.title,
      url = "https://www.figma.com" .. t.path,
      open = open,
      kind = type(t.editorType) == "string" and t.editorType or nil,
      time = (tonumber(t.lastViewedAt) or 0) / 1000,
    }
  end
  for _, w in ipairs(list(data.windows)) do
    for _, t in ipairs(list(list(w).tabs)) do
      add(t, true)
    end
  end
  for _, t in ipairs(list(data.sharedTabHistory)) do
    add(t, false)
  end
  table.sort(out, function(a, b)
    if a.open ~= b.open then return a.open end
    if a.time ~= b.time then return a.time > b.time end
    return a.url < b.url
  end)
  return out
end

return {
  name = "figma",
  title = "Figma",
  app = ID,
  url = "https://www.figma.com/downloads/",
  summary = "Open files and recent tabs",
  actions = {
    { "open", "Open Figma", run = function() u.open(ID) end },
    {
      "file",
      "Open File",
      params = { { "url", "url", hint = "figma.com link" } },
      run = function(p) u.open(ID, p.url) end,
    },
  },
  sources = {
    {
      "recent",
      "Recent Files",
      returns = "{title, url, kind?, open, time}",
      ttl = 60,
      run = recent,
      item = function(f)
        return {
          title = f.title,
          subtitle = f.kind,
          badge = f.open and "open" or nil,
          url = f.url,
          icon = "symbol:paintbrush.pointed",
          run = function() u.open(ID, f.url) end,
        }
      end,
    },
  },
}
