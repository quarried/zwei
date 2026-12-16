local N <const> = _zwei_native
local ui <const> = zwei.ui
local task <const> = zwei._task
local catalog <const> = require "zwei.designer.catalog"
local source <const> = require "zwei.designer.source"

local M = {}
local array <const> = { __array = true }
local node_keys <const> = { id = true, kind = true, props = true, children = true }
local types <const> = { bool = "boolean", enum = "string", list = "table" }

local function id(v) return type(v) == "string" and #v <= 64 and v:match("^[A-Za-z0-9_-]+$") end

local function sequence(v)
  if type(v) ~= "table" then return false end
  local n = #v
  for k in pairs(v) do
    if math.type(k) ~= "integer" or k < 1 or k > n then return false end
  end
  for i = 1, n do
    if v[i] == nil then return false end
  end
  return true
end

local function contains(t, x)
  for _, v in ipairs(t) do
    if x == v then return true end
  end
  return false
end

local function prop_ok(d, v)
  if type(v) ~= (types[d.type] or d.type) then return false end
  if d.type == "enum" then return contains(d.choices, v) end
  if d.type == "number" then return v == v and v >= (d.min or -1e9) and v <= (d.max or 1e9) end
  if d.type == "string" then return #v <= 16384 and utf8.len(v) ~= nil end
  if d.type == "list" then
    if not sequence(v) or #v > 100 then return false end
    for _, item in ipairs(v) do
      if type(item) ~= "string" or #item > 256 or not utf8.len(item) then return false end
    end
  end
  return true
end

local function options(meta, p)
  local spec = {}
  for key, d in pairs(meta.properties) do
    local v = p[key]
    if v == nil then v = d.default end
    spec[key] = v
  end
  if spec.choices and spec.value == nil then spec.value = spec.choices[1] end
  if p.value == nil and spec.min and spec.max then spec.value = math.min(spec.max, math.max(spec.min, spec.value)) end
  return spec
end

local function equal(a, b)
  if type(a) ~= "table" then return a == b end
  if type(b) ~= "table" then return false end
  for k, v in pairs(a) do
    if not equal(v, b[k]) then return false end
  end
  for k in pairs(b) do
    if a[k] == nil then return false end
  end
  return true
end

local function input_domain(kind, s)
  if s.choices then
    local values = {}
    for _, item in ipairs(s.choices) do
      values[item] = true
    end
    return { choices = values }
  end
  if kind == "duration" then return { min = 0, max = 1e9 } end
  if s.min then return { min = s.min, max = s.max, integer = s.integer or nil } end
  if kind == "color" then return { color = true } end
  return {}
end

local function invalid_value(kind, spec, v)
  if kind == "color" and not v:match("^#%x%x%x%x%x%x$") then return "Use a color such as #808080" end
  if spec.choices and not contains(spec.choices, v) then return "Choose a listed value" end
  if spec.min and (v < spec.min or v > spec.max) then return "Check the minimum and maximum" end
  if spec.integer and v % 1 ~= 0 then return "Enter a whole number" end
end

local function validate(tree, shape)
  local count = 0
  local ids, bindings = {}, {}
  local function is(path, kind) return not shape or shape[path] == kind end
  local function walk(node, depth, path)
    count = count + 1
    if depth > 24 or count > 256 then return nil, "The form has too many nested controls" end
    if type(node) ~= "table" or not is(path, "object") then return nil, "Expected a form component" end
    if not id(node.id) then return nil, "Each component needs a valid ID" end
    if ids[node.id] then return nil, "Duplicate component ID: " .. node.id end
    ids[node.id] = true
    for key in pairs(node) do
      if not node_keys[key] then return nil, node.id .. ": unknown component field " .. tostring(key) end
    end
    local meta = catalog.kinds[node.kind]
    if not meta then return nil, node.id .. ": unknown component kind" end
    if type(node.props) ~= "table" or not is(path .. "/props", "object") then
      return nil, node.id .. ": expected a properties object"
    end
    if not sequence(node.children) or not is(path .. "/children", "array") then
      return nil, node.id .. ": expected a children list"
    end
    if not meta.container and #node.children ~= 0 then
      return nil, node.id .. ": this component cannot contain children"
    end

    local props = {}
    for key, v in pairs(node.props) do
      local d = meta.properties[key]
      if not d then return nil, node.id .. ": unknown property " .. tostring(key) end
      if not prop_ok(d, v) or (d.type == "list" and not is(path .. "/props/" .. key, "array")) then
        return nil, node.id .. ": invalid " .. d.title
      end
      if d.type == "list" then v = setmetatable({ table.unpack(v) }, array) end
      props[key] = v
    end
    local spec = options(meta, props)
    if spec.bind and spec.bind ~= "" then
      if not id(spec.bind) then return nil, node.id .. ": invalid state key" end
      local kind = meta.input or meta.reads
      local shared = bindings[spec.bind] or { kind = kind }
      if shared.kind ~= kind then return nil, node.id .. ": state key " .. spec.bind .. " has conflicting types" end
      local initial = spec.value
      if initial == nil then initial = spec.text end
      if meta.input then
        local domain = input_domain(node.kind, spec)
        if shared.domain and (not equal(domain, shared.domain) or shared.initial ~= initial) then
          return nil, node.id .. ": inputs sharing " .. spec.bind .. " need matching values and limits"
        end
        shared.initial, shared.domain = initial, domain
      elseif not shared.domain and (not shared.reader or node.id < shared.reader) then
        shared.initial, shared.reader = initial, node.id
      end
      bindings[spec.bind] = shared
    end
    if spec.icon and spec.icon ~= "" and not spec.icon:match("^[A-Za-z0-9._-]+$") then
      return nil, node.id .. ": enter a bare SF Symbol name"
    end
    if spec.choices then
      local seen = {}
      for _, v in ipairs(spec.choices) do
        if v == "" or seen[v] then return nil, node.id .. ": choices must be non-empty and unique" end
        seen[v] = true
      end
    end
    if meta.input then
      local reason = invalid_value(node.kind, spec, spec.value)
      if reason then return nil, node.id .. ": " .. reason end
      if spec.integer and (spec.min % 1 ~= 0 or spec.max % 1 ~= 0 or spec.step % 1 ~= 0) then
        return nil, node.id .. ": use whole numbers for the stepper"
      end
    end
    local children = setmetatable({}, array)
    for i, child in ipairs(node.children) do
      local out, err = walk(child, depth + 1, path .. "/children/" .. i)
      if not out then return nil, err end
      children[i] = out
    end
    return { id = node.id, kind = node.kind, props = props, children = children }
  end
  local result, err = walk(tree, 1, "")
  return result, err, bindings
end

function M.catalog() return zwei.tbl.copy(catalog.entries, true) end

local function read(s, hit)
  local tree, err, shape = source.decode(s, hit)
  if err then return nil, err end
  return validate(tree, shape)
end

function M.read(s)
  if type(s) ~= "string" then return nil, "Expected workflow source" end
  local tree, problem, empty = N.flow_design(s)
  if problem then return nil, problem end
  local hit, err = source.locate(s)
  if err then return nil, err end
  if tree ~= nil then
    if hit then return nil, "Multiple managed form blocks" end
    return validate(tree)
  end
  if not hit then return nil, nil, nil, empty end
  return read(s, hit)
end

function M.write(s, tree, opts)
  if type(s) ~= "string" then return nil, "Expected workflow source" end
  local tree, err = validate(tree)
  if not tree then return nil, err end
  if s:match("^%s*$") and opts and opts.scaffold == true then
    local title = tree.props.title
    if not title or not title:match("%S") then title = "Designed Form" end
    local function literal(v) return ("%q"):format(v):gsub("\\\n", "\\n") end
    s = (
      'local flow = require "zwei.flow"\nlocal f = flow.new { name = %s, icon = "list.bullet.rectangle" }\n\n'
      .. "local start = f:command { %s }\nlocal form = f:designer_form {}\n"
      .. 'local show = f:show { "Submitted Form" }\n\nf:wire(start, form, show)\n\nreturn f\n'
    ):format(literal(title), literal("Open " .. title))
  else
    local previous, problem = M.read(s)
    if problem then return nil, problem end
    if previous and equal(previous, tree) then return s end
    local hit = source.locate(s)
    if hit then s = s:sub(1, hit.start - 1) .. s:sub(hit.finish + 1) end
  end
  return N.flow_design_set(s, tree)
end

local function open(tree, bindings, done)
  local values, locals, errors = {}, {}, {}
  for key, binding in pairs(bindings) do
    values[key] = binding.initial
  end
  local finished = false
  local hidden = not zwei.visible()
  local title = tree.props.title or "Designed Form"
  local view_id
  local function dismiss()
    if N.view_remove(view_id) and hidden and N.view_depth() == 0 then zwei.hide() end
  end
  local function finish(event)
    if finished or event == "none" then return end
    if event ~= "cancel" and next(errors) then
      zwei.toast(select(2, next(errors)), { kind = "error" })
      return
    end
    finished = true
    dismiss()
    if event == "cancel" then
      done(nil)
    else
      done(values)
    end
  end

  local function build(node)
    local kind, meta = node.kind, catalog.kinds[node.kind]
    local s = options(meta, node.props)
    local key = s.bind ~= "" and s.bind or nil
    s.bind, s.key = nil, node.id
    local state = key and values or locals
    key = key or node.id
    if meta.input or meta.reads then
      local initial = s.value
      if initial == nil then initial = s.text end
      if state[key] == nil then state[key] = initial end
    end
    local function set(v)
      if finished or s.enabled == false or s.editable == false then return end
      local reason
      if not prop_ok(meta.properties.value, v) then
        reason = type(v) == "string" and "Use at most 16,384 bytes of UTF-8 text" or "Check this value"
      else
        reason = invalid_value(kind, s, v)
      end
      if reason then
        local label = s.label and s.label ~= "" and s.label or key
        errors[node.id] = label .. ": " .. reason
        if type(v) == "string" and utf8.len(v) and (kind == "field" or kind == "editor") then state[key] = v end
        return
      end
      errors[node.id] = nil
      state[key] = v
      return true
    end
    if s.icon and s.icon ~= "" then s.icon = "symbol:" .. s.icon end
    if meta.input then s.value = state[key] end
    if kind == "text" then
      s[1] = state[key]
    elseif kind == "progress" then
      s[1] = math.min(1, math.max(0, state[key]))
    elseif kind == "icon" then
      s[1] = s.icon
    elseif kind == "button" then
      s[1] = s.label
      if s.enabled ~= false and s.on_click ~= "none" then s.on = function() finish(s.on_click) end end
    elseif kind == "section" then
      s.title = s.label
    elseif meta.input then
      if kind == "field" then
        s.change = set
        if s.on_submit ~= "none" then
          s.submit_on_return = true
          s.on = function(v)
            if s.on_submit == "cancel" or set(v) then finish(s.on_submit) end
          end
        end
      else
        s.on = set
        if kind ~= "editor" then s[1] = s.label end
      end
    end
    for i, child in ipairs(node.children) do
      local scaffold_heading = node == tree
        and i == 1
        and child.id == "heading"
        and child.kind == "text"
        and child.props.text == title
        and next(child.props) == "text"
        and not next(child.props, "text")
      if not scaffold_heading then s[#s + 1] = build(child) end
    end
    local component = ui[kind](s)
    if (kind == "field" or kind == "editor") and s.label and s.label ~= "" then
      component = ui.col {
        key = node.id,
        hidden = s.hidden,
        gap = 4,
        align = "fill",
        ui.text { s.label, style = "label" },
        component,
      }
    end
    if errors[node.id] then
      return ui.col { gap = 4, align = "fill", component, ui.text { errors[node.id], style = "caption", color = "red" } }
    end
    return component
  end

  local view, id = require("zwei.view").push {
    title = title,
    icon = "symbol:list.bullet.rectangle",
    size = { tree.props.width or 480, tree.props.height },
    ui = function() return build(tree) end,
    close = function()
      if not finished then
        finished = true
        done(nil)
      end
    end,
  }
  view_id = id
  zwei.show()
  return view._id,
    {
      title = title,
      depth = N.view_depth(),
      text = "",
      placeholder = "",
      data = { kind = "app", app = view._id, icon = "symbol:list.bullet.rectangle", input = false },
    },
    function()
      if finished then return end
      finished = true
      dismiss()
    end
end

local preview

function M.preview(tree)
  if zwei.headless then return nil, "Preview needs the Zwei app" end
  if preview and preview.status == "open" then return nil, "Close the current form preview first" end
  local tree, err, bindings = validate(tree)
  if not tree then return nil, err end
  local result = { status = "open" }
  local app, view = open(tree, bindings, function(values)
    result.status = values and "submitted" or "cancelled"
    result.values = values
  end)
  result.app, preview = app, result
  return { opened = true, app = app, view = view }
end

function M.result(app)
  if not preview or app ~= preview.app then return { status = "unknown" } end
  return { status = preview.status, values = preview.values and zwei.tbl.copy(preview.values, true) }
end

function M._check(design, src)
  if design ~= nil then return validate(design) end
  if src then
    local tree, problem, bindings = M.read(src)
    if tree or problem then return tree, problem, bindings end
  end
  return nil, "Open Design to initialize this form"
end

function M._run(design, src)
  if zwei.headless then error("Designed Form needs the Zwei app", 0) end
  local tree, problem, bindings = M._check(design, src)
  if not tree then error(problem, 0) end
  return task.suspend(function(done)
    local _, _, cancel = open(tree, bindings, done)
    return cancel
  end)
end

local null <const> = 0 / 0
zwei._rpc["designer.catalog"] = M.catalog
local function starter(a)
  return (
    validate {
      id = "root",
      kind = "col",
      props = { title = a and a.name or "Details" },
      children = {
        {
          id = "value",
          kind = "field",
          props = { label = "Value", bind = "value", on_submit = "submit" },
          children = {},
        },
        {
          id = "actions",
          kind = "row",
          props = {},
          children = {
            { id = "cancel", kind = "button", props = { label = "Cancel", on_click = "cancel" }, children = {} },
            {
              id = "submit",
              kind = "button",
              props = { label = "Submit", style = "primary", on_click = "submit" },
              children = {},
            },
          },
        },
      },
    }
  )
end
zwei._rpc["designer.read"] = function(a)
  if a and a.starter then return { tree = starter(a) } end
  local tree, err, _, empty = M.read(a and a.source)
  return { tree = tree or null, error = err, empty = empty }
end
zwei._rpc["designer.write"] = function(a)
  a = a or {}
  local s, err = M.write(a.source, a.tree, a)
  return { source = s or null, error = err }
end
zwei._rpc["designer.preview"] = function(a)
  local result, err = M.preview(a and a.tree)
  return result or { opened = false, error = err }
end
zwei._rpc["designer.result"] = function(a) return M.result(a and a.app) end

return M
