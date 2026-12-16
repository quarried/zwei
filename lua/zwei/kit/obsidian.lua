local u = require("zwei.kit").util

local ID <const> = "md.obsidian"

local function vaults()
  local raw = zwei.fs.read(zwei.path.expand("~/Library/Application Support/obsidian/obsidian.json"))
  local data = raw and zwei.json.decode(raw) or {}
  local out = {}
  if type(data) ~= "table" or type(data.vaults) ~= "table" then return out end
  for id, v in pairs(data.vaults) do
    if type(v) == "table" and type(v.path) == "string" and zwei.fs.exists(v.path) then
      out[#out + 1] = {
        id = id,
        name = zwei.path.base(v.path),
        path = v.path,
        open = v.open == true,
        time = (tonumber(v.ts) or 0) / 1000,
      }
    end
  end
  table.sort(out, function(a, b)
    if a.open ~= b.open then return a.open end
    return a.time > b.time
  end)
  return out
end

local function vault(name)
  for _, v in ipairs(vaults()) do
    if not name or v.name == name or v.id == name then return v end
  end
  error(name and ("no Obsidian vault named " .. name) or "no Obsidian vaults found", 0)
end

local function go(action, q) u.need(zwei.open(zwei.url.build("obsidian://" .. action, q)), "Could not open Obsidian") end

local function markdown(path)
  local rows, err = zwei.store.cache("obsidian.notes:" .. path, 30, function()
    local r = zwei.proc.run(
      { "find", path, "-mindepth", "1", "-name", ".*", "-prune", "-o", "-type", "f", "-iname", "*.md", "-print0" },
      { timeout = 10 }
    )
    if not r.ok then error(zwei.str.trim(r.stderr), 0) end
    local out = {}
    for f in r.stdout:gmatch("[^%z]+") do
      out[#out + 1] = f
    end
    table.sort(out)
    return out
  end, { mem = true })
  if not rows then error(err, 0) end
  return rows
end

local function content(path, q)
  local rg = zwei.proc.which("rg")
  local argv = rg and { rg, "-l", "-0", "-iF", "--no-ignore", "-g", "*.[mM][dD]", "--", q, path }
    or { "grep", "-rliF", "--include=*.md", "--exclude-dir=.*", "-e", q, path }
  local r = zwei.proc.run(argv, { timeout = 10 })
  if not r.ok and r.code ~= 1 then error(zwei.str.trim(r.stderr), 0) end
  local hits = {}
  for f in r.stdout:gmatch(rg and "[^%z]+" or "[^\n]+") do
    hits[f] = true
  end
  return hits
end

local function notes(v, query)
  local files = markdown(v.path)
  local matched, titles = {}, {}
  if query and query ~= "" then
    local q = query:lower()
    for _, f in ipairs(files) do
      if zwei.path.stem(f):lower():find(q, 1, true) then
        matched[#matched + 1], titles[f] = f, true
        if #matched == 400 then break end
      end
    end
    if #matched < 400 and #matched < #files then
      local hits = content(v.path, query)
      for _, f in ipairs(files) do
        if hits[f] and not titles[f] then matched[#matched + 1] = f end
        if #matched >= 400 then break end
      end
    end
    files = matched
  end
  local out = {}
  for i, f in ipairs(files) do
    if i > 400 then break end
    out[#out + 1] = { title = zwei.path.stem(f), path = f, rel = f:sub(#v.path + 2), vault = v.name, vault_id = v.id }
  end
  return out
end

local function note(n)
  return {
    title = n.title,
    subtitle = n.vault .. " · " .. n.rel,
    file = n.path,
    icon = "symbol:doc.richtext",
    run = function() go("open", { vault = n.vault_id, file = n.rel }) end,
    actions = {
      {
        "Copy Obsidian Link",
        key = "cmd+shift+c",
        icon = "symbol:link",
        run = function() zwei.clip.copy(zwei.url.build("obsidian://open", { vault = n.vault_id, file = n.rel })) end,
      },
    },
  }
end

return {
  name = "obsidian",
  title = "Obsidian",
  app = ID,
  url = "https://obsidian.md/download",
  summary = "Vault search, daily notes, new notes",
  actions = {
    {
      "open",
      "Open Note",
      params = { { "file", "string", hint = "path inside the vault" }, { "vault", "string", opt = true } },
      run = function(p) go("open", { vault = vault(p.vault).id, file = p.file }) end,
    },
    {
      "new",
      "New Note",
      params = { { "name", "string" }, { "content", "string", opt = true }, { "vault", "string", opt = true } },
      run = function(p) go("new", { vault = vault(p.vault).id, name = p.name, content = p.content }) end,
    },
    {
      "daily",
      "Daily Note",
      params = { { "vault", "string", opt = true } },
      run = function(p) go("daily", { vault = vault(p.vault).id }) end,
    },
    {
      "search",
      "Search in Obsidian",
      params = { { "query", "string" }, { "vault", "string", opt = true } },
      run = function(p) go("search", { vault = vault(p.vault).id, query = p.query }) end,
    },
  },
  sources = {
    {
      "vaults",
      "Vaults",
      returns = "{id, name, path, open}",
      ttl = 120,
      run = vaults,
      item = function(v)
        return {
          title = v.name,
          subtitle = zwei.path.short(v.path),
          badge = v.open and "open" or nil,
          file = v.path,
          icon = "symbol:books.vertical",
          run = function() go("open", { vault = v.id }) end,
        }
      end,
    },
    {
      "notes",
      "Notes",
      params = { { "query", "string", opt = true }, { "vault", "string", opt = true } },
      returns = "{title, path, rel, vault, vault_id}",
      ttl = 30,
      run = function(p) return notes(vault(p.vault), p.query) end,
      item = note,
    },
  },
}
