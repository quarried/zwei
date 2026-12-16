local N <const> = _zwei_native
local M = {}
local entries, names, max_words = {}, nil, 0

local function index()
  if names then return end
  names, max_words = {}, 0
  local configured = {}
  for alias, target in pairs(N.opt_get("launcher.aliases") or {}) do
    if type(target) == "string" then
      local key = N.alias_key(target)
      configured[key] = configured[key] or {}
      table.insert(configured[key], alias)
    end
  end
  for id, e in pairs(entries) do
    local seen = {}
    local function add(s)
      if type(s) ~= "string" then return end
      local key = N.alias_key(s)
      if key == "" or seen[key] then return end
      seen[key] = true
      local _, spaces = key:gsub(" ", "")
      max_words = math.max(max_words, spaces + 1)
      names[key] = names[key] or {}
      table.insert(names[key], id)
    end
    add(e.item.title)
    local aliases = {}
    for _, list in ipairs({
      configured[N.alias_key(e.item.title)] or {},
      configured[N.alias_key(id)] or {},
      { e.alias },
    }) do
      for _, alias in ipairs(list) do
        if type(alias) == "string" and alias ~= "" and not seen[N.alias_key(alias)] then
          aliases[#aliases + 1] = alias
          add(alias)
        end
      end
    end
    e.item.alias = aliases
  end
  for _, ids in pairs(names) do
    table.sort(ids)
  end
end

function M.match(text)
  index()
  return N.workflow_match(names, max_words, text)
end

function M.lookup(name, args, ctx)
  local ids, input
  if entries[name] then
    ids = { name }
  else
    ids, input = M.match(name)
  end
  if #ids == 0 then return nil, "no command named " .. name end
  if #ids > 1 then return nil, "Choose a workflow in the launcher: " .. name end
  local e = entries[ids[1]]
  if args == nil then args = input or "" end
  return e.item.title,
    function()
      if ctx then
        ctx:_command(e.node, args)
      else
        e.emit(args)
      end
      return true
    end
end

function M.run(name, args, ctx)
  local title, run = M.lookup(name, args, ctx)
  if not title then return false, run end
  return run()
end

function M.start(cfg, emit, f, node)
  local title = cfg[1] ~= "" and cfg[1] or f.meta.name or "Workflow"
  assert(type(title) == "string", "The Command title must be text")
  local key = cfg.id and ("id:" .. zwei.url.encode(cfg.id)) or ("title:" .. zwei.url.encode(title))
  local base = "flow:" .. (rawget(f, "path") or title) .. ":" .. key
  local id, i = base, 1
  while entries[id] do
    i = i + 1
    id = base .. ":" .. i
  end
  local item = {
    title = title,
    id = id,
    badge = f.meta.name ~= title and f.meta.name or nil,
    icon = cfg.icon or f.meta.icon or "point.3.connected.trianglepath.dotted",
    keywords = { "workflow", f.meta.name },
    subtitle = "Right Arrow to enter text",
    action = "Run",
    run = function(_, input) emit(input or "") end,
    drill_title = "Enter Text…",
    drill = function()
      local input = zwei.ask("Workflow input", { title = title, ok = "Run", verbatim = true })
      if input ~= nil then emit(input) end
    end,
  }
  entries[id], names = { item = item, alias = cfg.alias, emit = emit, node = node }, nil
  N.source {
    name = id,
    title = "Workflows",
    icon = "symbol:point.3.connected.trianglepath.dotted",
    items = function()
      index()
      return { item }
    end,
  }
  return function()
    entries[id], names = nil, nil
    N.source_remove(id)
  end
end

zwei._workflow_commands = M.match
zwei.option.watch("launcher.aliases", function()
  names = nil
  for id in pairs(entries) do
    N.refresh(id)
  end
end)
return M
