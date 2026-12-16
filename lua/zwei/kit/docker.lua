local u = require("zwei.kit").util

local function docker(args, timeout)
  table.insert(args, 1, "docker")
  return u.exec(args, { timeout = timeout or 30 })
end

local function lines(args)
  table.insert(args, 1, "docker")
  return u.jsonl(args, { timeout = 15 })
end

local NAME <const> = { "container", "string", hint = "name or id" }

local function container(c)
  local up = c.State == "running"
  local function op(cmd)
    return function()
      docker({ cmd, c.ID }, 60)
      zwei.refresh()
    end
  end
  return {
    title = c.Names,
    subtitle = c.Image .. " · " .. c.Status .. (c.Ports ~= "" and (" · " .. c.Ports) or ""),
    icon = up and "symbol:shippingbox.fill" or "symbol:shippingbox",
    badge = up and "running" or nil,
    text = c.ID,
    action = up and "Stop" or "Start",
    run = op(up and "stop" or "start"),
    actions = {
      { "Restart", key = "cmd+r", icon = "symbol:arrow.clockwise", run = op("restart") },
      {
        "Logs",
        key = "cmd+l",
        icon = "symbol:text.alignleft",
        run = function() u.term("docker logs -f --tail 200 " .. zwei.str.shell(c.ID)) end,
      },
      {
        "Shell",
        key = "cmd+t",
        icon = "symbol:terminal",
        disabled = not up and "Not running",
        run = function()
          u.term(
            "docker exec -it " .. zwei.str.shell(c.ID) .. " sh -c 'command -v bash >/dev/null && exec bash || exec sh'"
          )
        end,
      },
      { "Copy ID", key = "cmd+c", icon = "symbol:doc.on.doc", run = function() zwei.clip.set(c.ID) end },
    },
  }
end

return {
  name = "docker",
  title = "Docker",
  cli = "docker",
  icon = "symbol:shippingbox",
  url = "https://www.docker.com/products/docker-desktop/",
  summary = "Containers, images, logs and compose",
  actions = {
    { "start", "Start Container", params = { NAME }, run = function(p) docker { "start", p.container } end },
    { "stop", "Stop Container", params = { NAME }, run = function(p) docker({ "stop", p.container }, 60) end },
    { "restart", "Restart Container", params = { NAME }, run = function(p) docker({ "restart", p.container }, 60) end },
    {
      "rm",
      "Remove Container",
      params = { NAME, { "force", "bool", default = false } },
      run = function(p) docker(p.force and { "rm", "-f", p.container } or { "rm", p.container }) end,
    },
    {
      "logs",
      "Logs",
      params = { NAME, { "lines", "number", default = 100 } },
      returns = "log text",
      run = function(p) return docker { "logs", "--tail", tostring(math.floor(p.lines)), p.container } end,
    },
    {
      "shell",
      "Open Shell",
      params = { NAME },
      summary = "Opens a terminal with docker exec",
      run = function(p) u.term("docker exec -it " .. zwei.str.shell(p.container) .. " sh") end,
    },
    {
      "up",
      "Compose Up",
      params = { { "dir", "file", "Project", dir = true } },
      returns = "compose output",
      run = function(p) return u.exec({ "docker", "compose", "up", "-d" }, { cwd = p.dir, timeout = 900 }) end,
    },
    {
      "down",
      "Compose Down",
      params = { { "dir", "file", "Project", dir = true } },
      returns = "compose output",
      run = function(p) return u.exec({ "docker", "compose", "down" }, { cwd = p.dir, timeout = 300 }) end,
    },
    {
      "running",
      "Daemon Running",
      returns = "true when the Docker daemon answers",
      run = function() return zwei.sh({ "docker", "info", "--format", "{{.ServerVersion}}" }, { timeout = 10 }) ~= nil end,
    },
  },
  sources = {
    {
      "containers",
      "Containers",
      params = { { "all", "bool", default = true } },
      returns = "docker ps JSON rows",
      ttl = 5,
      run = function(p)
        return lines(p.all and { "ps", "-a", "--format", "{{json .}}" } or { "ps", "--format", "{{json .}}" })
      end,
      item = container,
    },
    {
      "images",
      "Images",
      returns = "docker images JSON rows",
      ttl = 30,
      run = function() return lines { "images", "--format", "{{json .}}" } end,
      item = function(i)
        local name = i.Repository .. (i.Tag ~= "<none>" and (":" .. i.Tag) or "")
        return {
          title = name,
          subtitle = i.Size .. " · " .. i.CreatedSince,
          text = i.ID,
          icon = "symbol:square.stack.3d.up",
          run = function() zwei.clip.set(name) end,
          action = "Copy Name",
        }
      end,
    },
  },
}
