local path = zwei.path
local menu = require "zwei.builtin.flows.menu"

local TEMPLATE <const> = [==[
local flow = require "zwei.flow"
local f = flow.new { name = %q, icon = "point.3.connected.trianglepath.dotted" }

local start = f:command { %q }
local done = f:toast { "Hello from {input}" }

f:wire(start, done)

return f

--[[ zwei:layout
start 80 140
done 360 140
]]
]==]

local function open(p)
  zwei.hide()
  zwei.host_op("flows.open", { path = p })
end

local N <const> = _zwei_native
local TPL <const> = "zwei/flows/templates/"

local function templates()
  local files, out = {}, {}
  for _, rel in ipairs(N.runtime_list(TPL)) do
    files[rel] = true
  end
  local runtime = os.getenv("ZWEI_RUNTIME")
  if runtime and runtime ~= "" then
    for _, entry in ipairs(zwei.fs.list(path.join(runtime, TPL))) do
      if not entry.dir and entry.name:match("%.lua$") then files[TPL .. entry.name] = true end
    end
  end
  for rel in pairs(files) do
    local src = N.runtime_read(rel) or ""
    local meta = src:match("flow%.new%s*(%b{})") or ""
    out[#out + 1] = {
      id = path.stem(rel),
      name = meta:match('name%s*=%s*"([^"]*)"') or path.stem(rel),
      icon = meta:match('icon%s*=%s*"([^"]*)"') or "point.3.connected.trianglepath.dotted",
      summary = meta:match('summary%s*=%s*"([^"]*)"') or "",
    }
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

local function create_file(base, src)
  local file = zwei.fs.free(zwei.flow.dir() .. "/" .. (base ~= "" and base or "workflow") .. ".lua")
  local revision, err = zwei.flow._save(file, src, false, function() return N.flow_create(file, src) end)
  if not revision then return nil, err end
  return file
end

local function create(id)
  if type(id) ~= "string" or not id:match("^[%w_-]+$") then return nil, "Choose a workflow template" end
  local src = N.runtime_read(TPL .. id .. ".lua")
  if not src then return nil, "no template " .. tostring(id) end
  local base = zwei.str.slug(src:match('name%s*=%s*"([^"]*)"') or id)
  return create_file(base, src)
end

zwei._rpc["flow.templates"] = templates
zwei._rpc["flow.create"] = function(a)
  local file, err = create(a.id)
  return { path = file, error = err }
end

local function list()
  local out = {}
  for _, f in ipairs(zwei.flow.list()) do
    out[#out + 1] = {
      title = f.name,
      subtitle = path.short(f.path),
      icon = f.icon,
      file = f.path,
      action = "Edit",
      run = function() open(f.path) end,
      actions = {
        { "Run", key = "cmd+enter", icon = "symbol:play.fill", run = function() zwei.flow.run(f.path) end },
        {
          "Edit as Lua",
          key = "cmd+e",
          icon = "symbol:chevron.left.forwardslash.chevron.right",
          run = function() zwei.edit(f.path) end,
        },
        { "Show in Finder", icon = "symbol:folder", run = function() zwei.open(f.path, { reveal = true }) end },
        "-",
        {
          "Delete",
          key = "cmd+delete",
          icon = "symbol:trash",
          run = function()
            if zwei.confirm("Delete " .. f.name .. "?", { ok = "Delete", danger = true }) then
              local ok, err = zwei.fs.trash(f.path)
              if not ok then zwei.fail(err or "Could not move the workflow to Trash") end
              zwei.reload()
            end
          end,
        },
      },
    }
  end
  return out
end

local function gallery()
  local out = {}
  for _, t in ipairs(templates()) do
    local src = N.runtime_read(TPL .. t.id .. ".lua")
    if src then
      out[#out + 1] = {
        id = t.id,
        title = t.name,
        subtitle = t.summary,
        icon = t.icon,
        keywords = { t.summary },
        preview = zwei.preview.text(src, "lua"),
        action = "Create",
        run = function()
          local file, err = create(t.id)
          if not file then zwei.fail(err) end
          open(file)
        end,
        actions = {
          {
            "Copy Lua Source",
            key = "cmd+c",
            icon = "symbol:doc.on.doc",
            keep_open = true,
            run = function() zwei.clip.set(src) end,
          },
        },
      }
    end
  end
  return out
end

local function browse()
  zwei.push { title = "Templates", icon = "symbol:square.grid.2x2", placeholder = "Search templates", items = gallery }
end

return {
  name = "flows",
  title = "Workflows",
  icon = "symbol:point.3.connected.trianglepath.dotted",
  order = 50,
  options = {
    { "split", "graph", choices = { "graph", "split", "code" }, title = "Default View", group = "Editor" },
    { "wires", "curved", choices = { "curved", "straight", "angled" }, title = "Wire Style", group = "Editor" },
    { "snap", true, title = "Snap to Grid", group = "Grid" },
    { "grid", 20, min = 8, max = 64, unit = "pt", title = "Grid Size", group = "Grid" },
    { "fit", true, title = "Fit Workflow to Window", group = "Zoom" },
    {
      "zoom",
      1,
      type = "number",
      min = 0.3,
      max = 2.2,
      step = 0.05,
      unit = "×",
      title = "Default Zoom",
      group = "Zoom",
    },
    table.unpack(menu.options),
  },
  commands = {
    {
      "Workflows",
      icon = "symbol:point.3.connected.trianglepath.dotted",
      keywords = { "flow", "automation", "visual" },
      drill = browse,
      drill_title = "Browse Templates",
      run = function()
        zwei.push {
          title = "Workflows",
          placeholder = "Search workflows",
          items = list,
          empty = {
            icon = "point.3.connected.trianglepath.dotted",
            title = "No Workflows",
            subtitle = "Chain triggers and actions into automations.",
            action = { "Browse Templates", run = browse },
          },
        }
      end,
    },
    {
      "New Workflow from Template",
      icon = "symbol:square.grid.2x2",
      keywords = { "flow", "automation", "example", "starter" },
      run = browse,
    },
    {
      "New Workflow",
      icon = "symbol:plus.square.dashed",
      keywords = { "flow", "automation", "create" },
      run = function()
        local name = zwei.str.trim(zwei.ask("Workflow name", { placeholder = "Name" }) or "")
        if name == "" then return end
        local file, err = create_file(zwei.str.slug(name), TEMPLATE:format(name, name))
        if not file then zwei.fail(err or "Could not create the workflow") end
        open(file)
      end,
    },
    {
      "Workflow Editor",
      icon = "symbol:square.grid.3x3.topleft.filled",
      keywords = { "flow" },
      run = function() open(nil) end,
    },
  },
  bar = not zwei.headless and require("zwei.pkg").feature_enabled("flowmenu") and menu.bar or nil,
  setup = function()
    local entries = zwei.fs.list(N.paths.config .. "/flows")
    if #entries > 0 then zwei.flow.boot(entries) end
  end,
  teardown = function()
    local flow = package.loaded["zwei.flow"]
    if flow then flow.stop_all() end
  end,
}
