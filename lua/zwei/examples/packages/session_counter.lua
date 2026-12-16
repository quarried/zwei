local NAME <const> = "example_session_counter"
local ICON <const> = "symbol:plus.forwardslash.minus"

local function state() return zwei.store(NAME) end
local function count() return state().count or 0 end

local function save(value)
  state().count = value
  local bar = zwei.bar.get(NAME)
  if bar then bar:update() end
end

local function add()
  save(count() + 1)
  zwei.toast("Sessions: " .. count())
end

---@type zwei.Package
return {
  name = NAME,
  title = "Session Counter",
  icon = ICON,
  options = { { "bar", false, title = "Show in Menu Bar" } },
  commands = {
    { "Count Completed Session", icon = ICON, run = add },
  },
  bar = {
    show = NAME .. ".bar",
    icon = ICON,
    tooltip = "Completed Sessions",
    state = function() return { title = tostring(count()) } end,
    menu = function()
      return {
        { "Add Session", icon = "symbol:plus", run = add },
        { "Copy Count", icon = "symbol:doc.on.doc", run = function() zwei.clip.set(tostring(count())) end },
        "-",
        {
          "Reset Count",
          icon = "symbol:arrow.counterclockwise",
          run = function()
            if zwei.confirm("Reset the session count?") then save(0) end
          end,
        },
      }
    end,
  },
}
