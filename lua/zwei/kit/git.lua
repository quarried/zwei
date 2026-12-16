local u = require("zwei.kit").util

local DIR <const> = { "dir", "file", "Repository", dir = true }

local ENV <const> = { GIT_TERMINAL_PROMPT = "0", LC_ALL = "C" }

local function git(dir, args, timeout)
  table.insert(args, 1, "git")
  return u.sh(args, { cwd = dir, timeout = timeout or 30, env = ENV })
end

local function raw(dir, args)
  table.insert(args, 1, "git")
  local r = zwei.proc.run(args, { cwd = dir, timeout = 30, env = ENV })
  if not r.ok then error(zwei.str.trim(r.stderr), 0) end
  return r.stdout
end

local function say(dir, args, timeout)
  table.insert(args, 1, "git")
  return u.exec(args, { cwd = dir, timeout = timeout or 30, env = ENV })
end

local function root(dir) return (raw(dir, { "rev-parse", "--show-toplevel" }):gsub("\n$", "")) end

local function web(url)
  url = url:gsub("[?#].*$", ""):gsub("^([%a][%w+%.%-]*://)[^/]*@", "%1"):gsub("%.git/?$", "")
  local host, path = url:match("^git@([^:]+):(.+)$")
  if host then return "https://" .. host .. "/" .. path end
  return (url:gsub("^ssh://", "https://"))
end

local function status(dir)
  local out = raw(dir, { "status", "--porcelain=v1", "-z", "--branch" })
  local head, from = out:match("^## ([^%z]*)%z()")
  head, from = head or "", from or 1
  local name = head:gsub(" %[[^%]]*%]$", ""):gsub("^No commits yet on ", "")
  name = name:match("^(.-)%.%.%.") or (name:find("^HEAD %(") and "HEAD") or name
  local res = {
    branch = name,
    ahead = tonumber(head:match("ahead (%d+)")) or 0,
    behind = tonumber(head:match("behind (%d+)")) or 0,
    changes = {},
  }
  while from <= #out do
    local code, path, next_record = out:match("^(..) ([^%z]+)%z()", from)
    if not next_record then break end
    local old
    from = next_record
    if code:find("[RC]") then
      old, from = out:match("^([^%z]+)%z()", from)
    end
    res.changes[#res.changes + 1] = { status = code, path = path, old = old }
    if not from then break end
  end
  res.clean = #res.changes == 0
  return res
end

return {
  name = "git",
  title = "Git",
  cli = "git",
  icon = "symbol:arrow.triangle.branch",
  url = "https://git-scm.com",
  summary = "Status, branches, log, pull, push and commit",
  actions = {
    {
      "status",
      "Status",
      params = { DIR },
      returns = "{branch, ahead, behind, clean, changes}",
      run = function(p) return status(p.dir) end,
    },
    {
      "branch",
      "Current Branch",
      params = { DIR },
      returns = "branch name",
      run = function(p) return git(p.dir, { "rev-parse", "--abbrev-ref", "HEAD" }) end,
    },
    {
      "root",
      "Repository Root",
      params = { { "path", "file" } },
      returns = "top-level path",
      run = function(p)
        local st = zwei.fs.stat(p.path)
        if not st then error("Path does not exist: " .. p.path, 0) end
        return root(st.dir and p.path or zwei.path.dir(p.path))
      end,
    },
    {
      "remote",
      "Remote URL",
      params = { DIR },
      returns = "web URL of origin",
      run = function(p) return web(git(p.dir, { "remote", "get-url", "origin" })) end,
    },
    {
      "fetch",
      "Fetch",
      params = { DIR },
      returns = "git output",
      run = function(p) return say(p.dir, { "fetch", "--all", "--prune" }, 120) end,
    },
    {
      "pull",
      "Pull",
      params = { DIR },
      returns = "git output",
      run = function(p) return say(p.dir, { "pull", "--ff-only" }, 120) end,
    },
    {
      "push",
      "Push",
      params = { DIR },
      returns = "git output",
      run = function(p) return say(p.dir, { "push" }, 120) end,
    },
    {
      "commit",
      "Commit",
      params = { DIR, { "message", "string" }, { "all", "bool", "Stage All", default = false } },
      returns = "git output",
      run = function(p)
        if p.all then git(p.dir, { "add", "-A" }) end
        return say(p.dir, { "commit", "-m", p.message })
      end,
    },
    {
      "checkout",
      "Switch Branch",
      params = { DIR, { "branch", "string" } },
      returns = "git output",
      run = function(p) return say(p.dir, { "switch", "--", p.branch }) end,
    },
  },
  sources = {
    {
      "branches",
      "Branches",
      params = { DIR },
      returns = "{name, current, upstream, date}",
      ttl = 10,
      run = function(p)
        local out = {}
        local fmt = "%(HEAD)%09%(refname:short)%09%(upstream:short)%09%(committerdate:unix)"
        for _, l in ipairs(u.lines(git(p.dir, { "branch", "--sort=-committerdate", "--format=" .. fmt }))) do
          local head, name, up, date = l:match("^(.)\t([^\t]*)\t([^\t]*)\t(%d*)")
          if name then
            out[#out + 1] = { name = name, current = head == "*", upstream = up, date = tonumber(date), dir = p.dir }
          end
        end
        return out
      end,
      item = function(b)
        return {
          title = b.name,
          subtitle = (b.upstream ~= "" and (b.upstream .. " · ") or "") .. zwei.time.ago(b.date or 0),
          badge = b.current and "current" or nil,
          icon = "symbol:arrow.triangle.branch",
          run = function() git(b.dir, { "switch", "--", b.name }) end,
          action = "Switch",
        }
      end,
    },
    {
      "log",
      "Log",
      params = { DIR, { "count", "number", default = 30 } },
      returns = "{hash, subject, author, date}",
      ttl = 10,
      run = function(p)
        local out = {}
        local lines =
          u.lines(git(p.dir, { "log", "-n", tostring(math.floor(p.count)), "--format=%h%x09%s%x09%an%x09%ct" }))
        for _, l in ipairs(lines) do
          local h, s, a, d = l:match("^([^\t]*)\t([^\t]*)\t([^\t]*)\t(%d*)")
          if h then out[#out + 1] = { hash = h, subject = s, author = a, date = tonumber(d) } end
        end
        return out
      end,
      item = function(c)
        return {
          title = c.subject,
          subtitle = c.hash .. " · " .. c.author .. " · " .. zwei.time.ago(c.date or 0),
          icon = "symbol:smallcircle.filled.circle",
          text = c.hash,
          run = function() zwei.clip.set(c.hash) end,
          action = "Copy Hash",
        }
      end,
    },
    {
      "changes",
      "Changes",
      params = { DIR },
      returns = "{status, path, old}",
      ttl = 5,
      run = function(p)
        local base = root(p.dir)
        local s = status(base)
        for _, c in ipairs(s.changes) do
          c.full = zwei.path.join(base, c.path)
        end
        return s.changes
      end,
      item = function(c)
        return {
          title = c.path,
          subtitle = c.old and ("Renamed from " .. c.old) or nil,
          badge = c.status,
          file = c.full,
          icon = "symbol:doc.badge.ellipsis",
        }
      end,
    },
    {
      "repos",
      "Repositories",
      params = { { "root", "file", "Search In", dir = true, default = "~" }, { "depth", "number", default = 4 } },
      returns = "{path, name}",
      ttl = 600,
      run = function(p)
        local argv = {
          "find",
          p.root,
          "-maxdepth",
          tostring(math.floor(p.depth)),
          "(",
          "-name",
          "Library",
          "-o",
          "-name",
          "node_modules",
          "-o",
          "-name",
          ".Trash",
          ")",
          "-prune",
          "-o",
          "-name",
          ".git",
          "-print0",
          "-prune",
        }
        local r = zwei.proc.run(argv, { timeout = 20 })
        if not r.ok and r.stdout == "" then error(zwei.str.trim(r.stderr), 0) end
        local out = {}
        for l in r.stdout:gmatch("[^%z]+") do
          local dir = l:gsub("/%.git$", "")
          out[#out + 1] = { path = dir, name = zwei.path.base(dir) }
        end
        table.sort(out, function(a, b) return a.name:lower() < b.name:lower() end)
        return out
      end,
      item = function(r)
        return {
          title = r.name,
          subtitle = zwei.path.short(r.path),
          file = r.path,
          icon = "symbol:folder.badge.gearshape",
          run = function() zwei.open(r.path) end,
          actions = {
            {
              "View Changes",
              icon = "symbol:doc.badge.ellipsis",
              run = function() zwei.kit.browse("git", "changes", { dir = r.path }) end,
            },
            {
              "View Branches",
              icon = "symbol:arrow.triangle.branch",
              run = function() zwei.kit.browse("git", "branches", { dir = r.path }) end,
            },
            {
              "View Commits",
              icon = "symbol:clock",
              run = function() zwei.kit.browse("git", "log", { dir = r.path }) end,
            },
            { "Open in Terminal", icon = "symbol:terminal", key = "cmd+t", run = function() u.term(nil, r.path) end },
          },
        }
      end,
    },
  },
}
