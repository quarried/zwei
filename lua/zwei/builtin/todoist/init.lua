local K <const> = require "zwei.kit"
local td <const> = K.todoist

local ICON <const> = "symbol:checklist"

local function store(token)
  token = zwei.str.trim(token or "")
  if token == "" or not K.util.secret("todoist", token) then return false end
  zwei.refresh()
  zwei.toast("Todoist token saved to the Keychain", { icon = ICON })
  return true
end

local function save(token)
  if zwei.str.trim(token or "") ~= "" and not store(token) then
    zwei.fail("Could not save the Todoist token to the Keychain")
  end
end

local function migrate(value)
  if type(value) == "string" and store(value) then zwei.option.reset("todoist.token") end
end

local function add(text)
  local r = td.add(text)
  zwei.toast(r and ("Added “" .. text .. "”") or "Opened in Todoist", { icon = ICON })
end

local function rows(api)
  return function(text)
    if not text:find("%S") then
      return {
        {
          title = "Type a task",
          subtitle = "Try “Pay rent every 1st p1 #Home”",
          icon = ICON,
          disabled = "Type something first",
        },
      }
    end
    return {
      {
        title = text,
        subtitle = api and "Quick add through the API" or "Quick add in the app",
        icon = ICON,
        action = api and "Add" or "Open",
        run = function() add(text) end,
      },
    }
  end
end

local function tasks(filter)
  return function()
    return {
      title = filter,
      icon = ICON,
      placeholder = "Search tasks",
      items = function() return K.items("todoist", "tasks", { filter = filter }) end,
      empty = { icon = "checkmark.circle", title = "No Tasks", subtitle = "Nothing matches “" .. filter .. "”." },
    }
  end
end

return {
  name = "todoist",
  title = "Todoist",
  icon = ICON,
  order = 61,
  needs = "kit:todoist",
  options = {
    { "token", "", title = "API Token", group = "Account", type = "credential", provider = "Todoist: Set API Token" },
    { "filter", "today | overdue", title = "Today Filter", group = "Tasks" },
  },
  commands = {
    {
      "Todoist: Quick Add",
      icon = ICON,
      keywords = { "task", "todo" },
      view = function()
        return {
          title = "Quick Add",
          icon = ICON,
          placeholder = "Buy milk tomorrow p1 #Errands",
          query = rows(K.util.secret("todoist") ~= nil),
        }
      end,
    },
    {
      "Todoist: Today",
      icon = ICON,
      keywords = { "tasks", "todo" },
      needs = "secret:todoist",
      view = function() return tasks(zwei.opt.todoist.filter)() end,
    },
    {
      "Todoist: Filter…",
      icon = ICON,
      needs = "secret:todoist",
      run = function()
        local f = zwei.ask("Todoist filter", { placeholder = "overdue | #Work & p1", icon = ICON })
        if f and f ~= "" then zwei.push(tasks(f)()) end
      end,
    },
    {
      "Todoist: Projects",
      icon = ICON,
      needs = "secret:todoist",
      view = function()
        return {
          title = "Projects",
          icon = ICON,
          placeholder = "Search projects",
          items = function() return K.items("todoist", "projects") end,
        }
      end,
    },
    { "Todoist: Open Today", icon = ICON, run = function() td.show("today") end },
    { "Todoist: Open Upcoming", icon = ICON, run = function() td.show("upcoming") end },
    { "Todoist: Open Inbox", icon = ICON, run = function() td.show("inbox") end },
    {
      "Todoist: Set API Token",
      icon = "symbol:key",
      keywords = { "login", "account" },
      run = function()
        save(
          zwei.ask(
            "Todoist API token",
            { secret = true, placeholder = "Settings › Integrations › Developer", icon = ICON }
          )
        )
      end,
    },
  },
  sources = {
    {
      name = "todoist.add",
      title = "Add to Todoist",
      icon = ICON,
      fallback = true,
      query = function(text)
        if not text:find("%S") then return {} end
        return { { title = "Add “" .. text .. "” to Todoist", icon = ICON, run = function() add(text) end } }
      end,
    },
  },
  setup = function()
    migrate(zwei.option.get("todoist.token"))
    zwei.option.watch("todoist.token", migrate)
  end,
}
