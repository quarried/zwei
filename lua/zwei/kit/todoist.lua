local u = require("zwei.kit").util

local ID <const> = "com.todoist.mac.Todoist"
local API <const> = "https://api.todoist.com/api/v1/"

local function token()
  local t = u.secret("todoist")
  if not t or t == "" then error("Set your Todoist API token first (Settings › Integrations › Developer)", 0) end
  return t
end

local function open(url)
  if not zwei.open(url) then error("Could not open Todoist", 0) end
end

local function id(v)
  if type(v) ~= "string" or not v:match("^[%w_%-]+$") then error("Check the Todoist ID", 0) end
  return v
end

local function api(method, path, body, key)
  local r, err = zwei.http.request {
    method = method,
    url = API .. path,
    body = body,
    timeout = 15,
    headers = { Authorization = "Bearer " .. (key or token()) },
  }
  local warning = method == "POST" and ". Check Todoist before trying again" or ""
  if not r then error("Todoist: " .. tostring(err) .. warning, 0) end
  if r.status == 401 or r.status == 403 then error("Todoist rejected the API token", 0) end
  if r.ok and (r.body == "" or r.status == 204) and path:match("/close$") then return true end
  local v = r:json()
  if not r.ok then
    local extra = type(v) == "table" and v.error_extra
    local retry = tonumber((r.headers or {})["retry-after"]) or (type(extra) == "table" and tonumber(extra.retry_after))
    if retry and retry > 0 and retry < 1e7 then
      error("Todoist is busy. Try again in " .. zwei.time.fmt(math.ceil(retry), "short") .. warning, 0)
    end
    if r.status == 429 then error("Todoist rate limit reached. Try again later" .. warning, 0) end
    error("Todoist: HTTP " .. r.status .. warning, 0)
  end
  if type(v) ~= "table" then error("Unreadable response from Todoist" .. warning, 0) end
  return v
end

local function results(path, field)
  local out, seen, cursor, key = {}, {}, nil, token()
  local sep = path:find("?", 1, true) and "&" or "?"
  repeat
    local url = path .. sep .. "limit=200" .. (cursor and "&cursor=" .. zwei.url.encode(cursor) or "")
    local page = api("GET", url, nil, key)
    if type(page.results) ~= "table" or (#page.results == 0 and next(page.results)) then
      error("Unexpected list response from Todoist", 0)
    end
    for _, v in ipairs(page.results) do
      if type(v) ~= "table" or type(v[field]) ~= "string" then error("Incomplete result from Todoist", 0) end
      id(v.id)
      out[#out + 1] = v
    end
    cursor = page.next_cursor
    if cursor == nil or cursor == zwei.json.null or cursor == "" then return out end
    if type(cursor) ~= "string" or seen[cursor] or #page.results == 0 then error("Invalid page from Todoist", 0) end
    seen[cursor] = true
  until #out >= 10000
  error("More than 10,000 results. Narrow the Todoist filter", 0)
end

local PRIORITY <const> = { [4] = "p1", [3] = "p2", [2] = "p3", [1] = "p4" }

local function task(t)
  local due = type(t.due) == "table" and (type(t.due.string) == "string" and t.due.string or t.due.date)
  if type(due) ~= "string" then due = nil end
  return {
    title = t.content,
    subtitle = zwei.str.join(" · ", due, PRIORITY[t.priority]),
    icon = t.priority == 4 and "symbol:flag.fill" or "symbol:circle",
    url = "todoist://task?id=" .. t.id,
    run = function() open("todoist://task?id=" .. t.id) end,
    action = "Open",
    actions = {
      {
        "Complete",
        key = "cmd+enter",
        icon = "symbol:checkmark.circle",
        run = function()
          api("POST", "tasks/" .. t.id .. "/close")
          zwei.refresh()
        end,
      },
      { "Copy", key = "cmd+c", icon = "symbol:doc.on.doc", run = function() zwei.clip.set(t.content) end },
    },
  }
end

local VIEWS <const> = { "today", "upcoming", "inbox" }

return {
  name = "todoist",
  title = "Todoist",
  app = ID,
  url = "https://todoist.com/downloads",
  summary = "Quick add, views and today's tasks through the API",
  actions = {
    {
      "add",
      "Quick Add",
      params = { { "text", "string", "Task", hint = "Buy milk tomorrow p1 #Errands" } },
      summary = "Uses the API when a token is saved, otherwise the app",
      returns = "task id when added through the API",
      run = function(p)
        local t = u.secret("todoist")
        if t and t ~= "" then
          local task = api("POST", "tasks/quick", { text = p.text }, t)
          if type(task.id) ~= "string" or task.id == "" then
            error("No task ID returned. Check Todoist before trying again", 0)
          end
          return id(task.id)
        end
        open("todoist://addtask?content=" .. zwei.url.encode(p.text))
      end,
    },
    {
      "show",
      "Show View",
      params = { { "view", "enum", choices = VIEWS } },
      run = function(p) open("todoist://" .. p.view) end,
    },
    {
      "search",
      "Search",
      params = { { "query", "string" } },
      run = function(p) open("todoist://search?query=" .. zwei.url.encode(p.query)) end,
    },
    {
      "complete",
      "Complete Task",
      needs = "secret:todoist",
      params = { { "id", "string", "Task ID" } },
      run = function(p) api("POST", "tasks/" .. id(p.id) .. "/close") end,
    },
    {
      "token",
      "Save API Token",
      params = { { "token", "string", secret = true } },
      summary = "Stored in the Keychain",
      run = function(p)
        if not u.secret("todoist", p.token) then error("Could not save the Todoist token to the Keychain", 0) end
      end,
    },
  },
  sources = {
    {
      "tasks",
      "Tasks",
      needs = "secret:todoist",
      params = { { "filter", "string", default = "today | overdue" } },
      returns = "API task objects {id, content, due, priority, project_id}",
      ttl = 60,
      run = function(p) return results("tasks/filter?query=" .. zwei.url.encode(p.filter), "content") end,
      item = task,
    },
    {
      "projects",
      "Projects",
      needs = "secret:todoist",
      returns = "{id, name, color}",
      ttl = 600,
      run = function() return results("projects", "name") end,
      item = function(pr)
        return {
          title = pr.name,
          icon = "symbol:number",
          run = function() open("todoist://project?id=" .. pr.id) end,
          actions = {
            {
              "Copy Project ID",
              key = "cmd+c",
              icon = "symbol:doc.on.doc",
              run = function() zwei.clip.copy(pr.id) end,
            },
          },
        }
      end,
    },
  },
}
