local url <const> = zwei.url
local T <const> = require "zwei.builtin.web.template"

local ENGINES <const> = {
  g = { "Google", "https://www.google.com/search?q={q}", "magnifyingglass" },
  ddg = { "DuckDuckGo", "https://duckduckgo.com/?q={q}", "magnifyingglass" },
  gh = { "GitHub", "https://github.com/search?q={q}", "chevron.left.forwardslash.chevron.right" },
  yt = { "YouTube", "https://www.youtube.com/results?search_query={q}", "play.rectangle" },
  w = { "Wikipedia", "https://en.wikipedia.org/w/index.php?search={q}", "book" },
  maps = { "Maps", "maps://?q={q}", "map" },
  so = { "Stack Overflow", "https://stackoverflow.com/search?q={q}", "text.bubble" },
  crates = { "crates.io", "https://crates.io/search?q={q}", "shippingbox" },
  npm = { "npm", "https://www.npmjs.com/search?q={q}", "shippingbox" },
  tr = { "Translate", "https://translate.google.com/?sl=auto&op=translate&text={q}", "character.bubble" },
  amz = { "Amazon", "https://www.amazon.com/s?k={q}", "cart" },
  r = { "Reddit", "https://www.reddit.com/search/?q={q}", "bubble.left.and.bubble.right" },
  x = { "X", "https://x.com/search?q={q}", "bubble.left" },
  wa = { "Wolfram|Alpha", "https://www.wolframalpha.com/input?i={q}", "function" },
  pplx = { "Perplexity", "https://www.perplexity.ai/search?q={q}", "sparkle.magnifyingglass" },
  gpt = { "ChatGPT", "https://chatgpt.com/?q={q}", "sparkles" },
  cl = { "Claude", "https://claude.ai/new?q={q}", "sparkles" },
  imdb = { "IMDb", "https://www.imdb.com/find/?q={q}", "film" },
  ebay = { "eBay", "https://www.ebay.com/sch/i.html?_nkw={q}", "tag" },
  mdn = { "MDN", "https://developer.mozilla.org/search?q={q}", "book.closed" },
  hn = { "Hacker News", "https://hn.algolia.com/?q={q}", "newspaper" },
  pypi = { "PyPI", "https://pypi.org/search/?q={q}", "shippingbox" },
  brew = { "Homebrew", "https://formulae.brew.sh/search?q={q}", "mug" },
  docs = { "Docs.rs", "https://docs.rs/releases/search?query={q}", "book.closed" },
  dev = { "Apple Developer", "https://developer.apple.com/search/?q={q}", "apple.logo" },
  li = { "LinkedIn", "https://www.linkedin.com/search/results/all/?keywords={q}", "person.2" },
  gmail = { "Gmail", "https://mail.google.com/mail/u/0/#search/{q}", "envelope" },
}

local engine_cache
local function engines()
  if engine_cache then return engine_cache end
  local out = {}
  for k, v in pairs(ENGINES) do
    out[k] = { title = v[1], url = v[2], icon = v[3] }
  end
  local custom = zwei.opt.web.engines
  for _, k in ipairs(zwei.tbl.keys(custom)) do
    local v, original = custom[k], k
    k = k:lower()
    if v == false then
      out[k] = nil
    elseif type(v) == "string" and v ~= "" then
      out[k] = { title = original, url = v, icon = "globe" }
    elseif type(v) == "table" and type(v.url) == "string" and v.url ~= "" then
      out[k] = { title = v.title or k, url = v.url, icon = v.icon }
    end
  end
  engine_cache = out
  return out
end

local function open(u, opener)
  if not opener and u:sub(1, 8):lower():match("^https?://") then opener = zwei.opt.web.browser end
  if opener == "" then opener = nil end
  if not zwei.open(u, opener and { with = opener }) then
    zwei.fail(
      opener and "Couldn’t open with “" .. opener .. "”. Check the app and destination."
        or "Check the link or file path"
    )
  end
end

local function address(title, u, icon, id)
  local function copy() zwei.clip.set(u) end
  return {
    title = title,
    icon = icon,
    url = u,
    id = id,
    run = function() open(u) end,
    actions = { { "Copy URL", key = "cmd+shift+c", icon = "symbol:link", run = copy } },
  }
end

local function resolve(template, q)
  local encoded = url.encode(q)
  return (template:gsub("{q}", function() return encoded end))
end

local function search_item(key, e, q)
  local title = q ~= "" and ("Search " .. e.title .. " for “" .. q .. "”") or e.title
  return address(title, resolve(e.url, q), "symbol:" .. (e.icon or "globe"), "web." .. key)
end

local LINK <const> = "symbol:link"
local KEY <const> = "web.links"
local trim <const> = zwei.str.trim
local function link(name, value)
  local u = type(value) == "table" and value.target or value
  if type(u) ~= "string" or u == "" then return end
  if type(value) ~= "table" then value = {} end
  local plan, err = T.parse(u)
  return {
    name = name,
    target = u,
    alias = type(value.alias) == "string" and value.alias or "",
    opener = type(value.opener) == "string" and value.opener ~= "" and value.opener or nil,
    plan = plan,
    problem = err,
    param = plan and #plan.fields > 0,
  }
end

local cache
local function catalog()
  if cache then return cache end
  local all, list, aliases = zwei.opt.web.links, {}, {}
  local templates = false
  for _, name in ipairs(zwei.tbl.keys(all)) do
    local e = link(name, all[name])
    if e then
      list[#list + 1] = e
      if e.param then
        templates = true
        local key = e.alias:lower()
        if key ~= "" and not aliases[key] then aliases[key] = e end
      end
    end
  end
  cache = { list = list, aliases = aliases, templates = templates }
  return cache
end

local function link_address(e, value)
  local t = e.plan
  local ready = t and not t.clipboard and #t.fields <= (value and 1 or 0)
  local u = ready and T.render(t, value and { [t.fields[1].key] = value } or {}) or e.target
  local function run()
    if not t then zwei.fail(e.problem .. ". Edit the quicklink.") end
    local dest = T.resolve(t, e.name, value)
    if not dest then return false end
    open(dest, e.opener)
  end
  local file = t and t.file
  local title = value and "Open " .. e.name .. " with “" .. value .. "”" or e.name
  return {
    title = title,
    id = "quicklink." .. e.name,
    icon = file and "symbol:folder" or LINK,
    subtitle = e.problem or u,
    run = run,
    action = not ready and (e.param and "Enter Values" or "Review") or "Open",
    url = ready and not file and u or nil,
    file = ready and t.path and zwei.path.expand(u) or nil,
    actions = {
      {
        not ready and "Copy Template" or (file and "Copy Path" or "Copy URL"),
        key = "cmd+shift+c",
        run = function()
          if ready and (t.date or t.time) then u = T.resolve(t, e.name, value) end
          zwei.clip.copy(u)
        end,
      },
    },
  }
end

local function query(text)
  if url._verification(text) then return zwei.drag.actions { url = text } end
  local key, rest = text:match("^(%S+)%s+(.+)$")
  if key then
    key = key:lower()
    local e = catalog().aliases[key]
    if e then
      local it = link_address(e, rest)
      it.score = 45
      return { it }
    end
    local engine = engines()[key]
    if engine then return { search_item(key, engine, rest) } end
  end
  local exact, u = url.is(text), url.full(text, true)
  if exact or u == "https://" .. text then
    local it = address("Open " .. text, u, "symbol:safari")
    it.score = exact and 40 or 1
    return { it }
  end
  return {}
end

local function fallback(text)
  if url._verification(text) then return {} end
  local all, out = engines(), {}
  local seen = {}
  for _, k in ipairs(zwei.opt.web.fallbacks) do
    local key = k:lower()
    if all[key] and not seen[key] then
      seen[key] = true
      out[#out + 1] = search_item(key, all[key], text)
    end
  end
  return out
end

local function choose_engine(text)
  local all, choices = engines(), {}
  for key, engine in pairs(all) do
    choices[#choices + 1] = {
      title = engine.title,
      alias = key,
      subtitle = key,
      key = key,
      icon = "symbol:" .. (engine.icon or "globe"),
      action = text and "Search" or "Enter Query",
    }
  end
  zwei.tbl.sort(choices, "title")
  if #choices == 0 then zwei.fail("Add a search engine in Web settings") end
  local choice = zwei.pick(choices, { title = "Search the Web", placeholder = "Choose a search engine" })
  if not choice then return false end
  local e = all[choice.key]
  if text then return open(resolve(e.url, text)) end
  zwei.push {
    title = e.title,
    icon = choice.icon,
    placeholder = "Search " .. e.title,
    query = function(q)
      if trim(q) == "" then return {} end
      return { search_item(choice.key, e, q) }
    end,
  }
  return false
end

local function set_links(all, old, name)
  local keys = require "zwei.builtin.zwei.personal"
  local ok, err = pcall(keys.retarget, old and "quicklink." .. old, name and "quicklink." .. name, { [KEY] = all })
  if ok then return true end
  zwei.toast(zwei._task.plain(err), { kind = "error" })
end

local function validate(draft, old, all)
  local name, target, alias, opener =
    trim(draft.name), trim(draft.target), trim(draft.alias):lower(), trim(draft.opener)
  if name == "" or name:find("%c") then return nil, "Enter a name" end
  if target == "" or target:find("%c") then return nil, "Enter a URL or file path" end
  if url._verification(target) then return nil, "Add verification codes in Passwords" end
  local plan, problem = T.parse(target)
  if not plan then return nil, problem end
  if not plan.file then
    local test = T.example(plan)
    local full = url.full(test, true)
    if not full or full:find("%s") or not full:match("^%a[%w+.-]*:.+") then
      return nil, "Enter a URL or an absolute path"
    end
    local canonical = full:lower()
    if canonical:match("^https?:") and not canonical:match("^https?://[^/?#]+") then
      return nil, "Enter a web URL with a host"
    end
    if full == "https://" .. test then target = "https://" .. target end
  elseif not target:match("^[/]") and not target:match("^~/") and not target:lower():match("^file://[^%s]+$") then
    return nil, "Enter an absolute path or a path starting with ~/"
  end
  if alias ~= "" and (not alias:match("^[%w][%w_-]*$") or engines()[alias] or zwei.opt.launcher.keywords[alias]) then
    return nil, "Use an unused alias with letters, numbers, hyphens or underscores"
  end
  if alias ~= "" then
    for k in pairs(zwei.opt.launcher.aliases) do
      if k:lower() == alias then return nil, "A launcher alias already uses “" .. alias .. "”" end
    end
    for _, entry in pairs(zwei.pkg.commands()) do
      if entry.aliases and entry.aliases[_zwei_native.alias_key(alias)] then
        return nil, "Alias already used by " .. entry.item.title
      end
    end
  end
  if opener:find("%c") then return nil, "Enter an app name, bundle ID or path" end
  for other, value in pairs(all) do
    if other ~= old then
      if other:lower() == name:lower() then return nil, "A quicklink already has this name" end
      local e = alias ~= "" and link(other, value)
      if e and e.alias:lower() == alias then return nil, "A quicklink already uses this alias" end
    end
  end
  local value = target
  if alias ~= "" or opener ~= "" then
    value = { target = target, alias = alias ~= "" and alias or nil, opener = opener ~= "" and opener or nil }
  end
  return { name, value }
end

local function same_link(a, b) return b and a.target == b.target and a.alias == b.alias and a.opener == b.opener end

local function edit(e, initial)
  local ui = zwei.ui
  local draft = {
    name = e and e.name or "",
    target = e and e.target or initial or "",
    alias = e and e.alias or "",
    opener = e and e.opener or "",
  }
  local old = e and e.name
  local view = old and "Edit Quicklink" or "Create Quicklink"
  local function save()
    local all = zwei.opt.web.links
    if old and not same_link(e, link(old, all[old])) then
      zwei.toast("This quicklink changed. Open it again.", { kind = "error" })
      return
    end
    local result, why = validate(draft, old, all)
    if not result then
      zwei.toast(why, { kind = "error" })
      return
    end
    if old then all[old] = nil end
    all[result[1]] = result[2]
    if set_links(all, old, result[1]) then
      zwei.pop()
      zwei.toast(old and "Quicklink saved" or "Quicklink created")
    end
  end
  local function field(label, key, placeholder)
    return ui.row {
      align = "center",
      gap = 8,
      ui.text { label, w = 82 },
      ui.field {
        bind = { draft, key },
        focus = key == "name",
        label = label,
        placeholder = placeholder,
        submit_on_return = true,
        on = save,
      },
    }
  end
  zwei.push {
    title = view,
    icon = LINK,
    size = { 590, 334 },
    shortcuts = { "cmd+s" },
    keypressed = function(_, key)
      if key ~= "cmd+s" then return false end
      save()
    end,
    ui = function()
      local plan, problem = T.parse(trim(draft.target))
      local example = plan and T.example(plan)
      return ui.col {
        pad = 16,
        gap = 10,
        align = "fill",
        field("Name", "name", "Project Docs"),
        field("Destination", "target", "URL, file or folder · {q} inserts input"),
        ui.text {
          "{q}    {argument:Name}    {date}    {time}    {selection}    {clipboard}",
          style = "caption",
          color = "dim",
        },
        ui.card {
          pad = 10,
          align = "fill",
          ui.text {
            problem or (example ~= "" and "Example · " .. example or "Enter a destination to preview it"),
            tip = example,
            lines = 2,
            color = problem and "warn" or "dim",
          },
        },
        field("Alias", "alias", "Optional shortcut"),
        field("Open With", "opener", "Default app, or enter an app name, bundle ID or path"),
        ui.row {
          gap = 8,
          ui.spacer { grow = true },
          ui.button { "Cancel", on = function() zwei.pop() end },
          ui.button { old and "Save" or "Create", style = "primary", on = save },
        },
      }
    end,
  }
end

local function remove(e)
  if not zwei.confirm("Delete “" .. e.name .. "”?", { ok = "Delete", danger = true, default = "cancel" }) then
    return
  end
  local all = zwei.opt.web.links
  if not same_link(e, link(e.name, all[e.name])) then
    zwei.toast("This quicklink changed. Open it again.", { kind = "error" })
    return
  end
  all[e.name] = nil
  if set_links(all, e.name) then zwei.toast("Quicklink deleted") end
end

local function links()
  local out = {}
  for _, e in ipairs(catalog().list) do
    local it = link_address(e)
    if e.param then
      it.drill, it.drill_title = it.run, "Enter Values"
    end
    it.alias = e.alias ~= "" and e.alias or nil
    it.actions[#it.actions + 1] =
      { "Edit Quicklink", icon = "symbol:pencil", key = "cmd+e", run = function() edit(e) end }
    it.actions[#it.actions + 1] = {
      "Delete Quicklink",
      icon = "symbol:trash",
      keep_open = true,
      run = function() remove(e) end,
    }
    out[#out + 1] = it
  end
  return out
end

local function create() edit() end
local function browse()
  zwei.push {
    title = "Quicklinks",
    source = "web.links",
    icon = LINK,
    placeholder = "Search quicklinks",
    empty = { icon = "link", title = "No Quicklinks", action = { "Create Quicklink…", run = create } },
  }
end

local function with_selection(p)
  local items = {}
  for _, e in ipairs(catalog().list) do
    if e.param then items[#items + 1] = link_address(e, p.text or p.url) end
  end
  zwei.push { title = "Use Quicklink", icon = LINK, items = items, placeholder = "Search quicklinks" }
end

local function has_templates() return catalog().templates end

local TRACKING <const> = { fbclid = true, gclid = true, msclkid = true }
local function clean_url(u)
  local base, query, fragment = u:match("^(https?://[^?#]*)%?([^#]*)(.*)$")
  if not base then return end
  local kept, removed = {}, false
  for part in (query .. "&"):gmatch("(.-)&") do
    local key = url.decode(part:match("^[^=]*")):lower()
    if TRACKING[key] or key:match("^utm_") then
      removed = true
    else
      kept[#kept + 1] = part
    end
  end
  if removed then
    local rest = table.concat(kept, "&")
    return base .. (rest ~= "" and "?" .. rest or "") .. fragment
  end
end

return {
  name = "web",
  title = "Web",
  icon = "symbol:globe",
  order = 21,
  options = {
    { "browser", "", type = "app", title = "Browser", group = "General" },
    { "fallbacks", { "g", "ddg" }, title = "Fallback Searches", group = "General" },
    { "engines", {}, type = "map", title = "Search Engines", group = "Searches" },
    { "links", { GitHub = "https://github.com" }, type = "map", title = "Quicklinks", group = "Searches" },
  },
  spans = function(text)
    local key = text:match("^(%S+)%s+%S")
    if key then
      key = key:lower()
      if catalog().aliases[key] or engines()[key] then return { { 1, #key, "prefix" } } end
    end
  end,
  sources = {
    {
      name = "web",
      title = "Web",
      icon = "symbol:globe",
      min_query = 2,
      query = query,
      frecency = false,
      weight = 1.1,
    },
    { name = "web.fallback", title = "Web", fallback = true, min_query = 1, query = fallback, frecency = false },
    {
      name = "web.links",
      _targets = "quicklink.",
      title = "Quicklinks",
      icon = "symbol:link",
      items = links,
      ttl = 30,
    },
  },
  commands = {
    {
      "Search the Web",
      icon = "symbol:globe",
      keywords = { "engines", "internet", "search with" },
      run = function() return choose_engine() end,
    },
    {
      "Quicklinks",
      icon = LINK,
      keywords = { "bookmarks", "web" },
      run = browse,
      actions = { { "Create Quicklink", icon = "symbol:link.badge.plus", run = create } },
    },
    {
      "Create Quicklink",
      icon = "symbol:link.badge.plus",
      keywords = { "add bookmark", "new quicklink" },
      needs = "host",
      run = create,
    },
    { "Manage Quicklinks", icon = LINK, keywords = { "edit bookmarks", "delete quicklinks" }, run = browse },
  },
  setup = function()
    zwei.option.watch("web.engines", function() engine_cache = nil end)
    zwei.option.watch(KEY, function()
      cache = nil
      zwei.refresh(KEY)
    end)
  end,
  actions = {
    {
      "Search the Web",
      accepts = { "text" },
      icon = "symbol:magnifyingglass",
      run = function(p)
        local first = fallback(p.text)[1]
        if first then return first.run() end
        return choose_engine(p.text)
      end,
    },
    {
      "Search With…",
      accepts = { "text" },
      icon = "symbol:globe",
      run = function(p) return choose_engine(p.text) end,
    },
    { "Use Quicklink", accepts = { "text", "url" }, icon = LINK, when = has_templates, run = with_selection },
    {
      "Save as Quicklink",
      accepts = { "url", "files" },
      icon = "symbol:link.badge.plus",
      when = function(p) return p.url or (p.files and #p.files == 1) end,
      run = function(p) edit(nil, p.url or p.files[1]) end,
    },
    { "Copy URL", accepts = { "url" }, icon = "symbol:doc.on.doc", run = function(p) zwei.clip.copy(p.url) end },
    {
      "Copy URL Without Tracking",
      accepts = { "url" },
      icon = "symbol:link",
      when = function(p) return clean_url(p.url) end,
      run = function(p) zwei.clip.copy(clean_url(p.url), { toast = "clean URL" }) end,
    },
    {
      "Copy as Markdown Link",
      accepts = { "url" },
      icon = LINK,
      run = function(p) zwei.clip.copy(zwei.str.mdlink(p.url, p.url)) end,
    },
    { "Open URL", accepts = { "url" }, icon = "symbol:safari", run = function(p) open(p.url) end },
  },
}
