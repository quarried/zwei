local u = require("zwei.kit").util

local ENV <const> = { HOMEBREW_NO_AUTO_UPDATE = "1", HOMEBREW_NO_ENV_HINTS = "1", HOMEBREW_NO_EMOJI = "1" }

local function brew(args, timeout)
  table.insert(args, 1, "brew")
  return u.exec(args, { env = ENV, timeout = timeout or 60 })
end

local function read(...) return u.sh({ "brew", ... }, { env = ENV, timeout = 60 }) end

local function json(args, timeout)
  table.insert(args, 1, "brew")
  return u.json(args, { env = ENV, timeout = timeout or 60 })
end

local function pkg(p)
  return {
    title = p.name,
    subtitle = p.subtitle,
    badge = p.cask and "cask" or nil,
    icon = "symbol:shippingbox",
    text = p.name,
    run = function() zwei.open("https://formulae.brew.sh/" .. (p.cask and "cask/" or "formula/") .. p.name) end,
    action = "Open on formulae.brew.sh",
    actions = {
      {
        "Copy Install Command",
        icon = "symbol:doc.on.doc",
        run = function() zwei.clip.set("brew install " .. (p.cask and "--cask " or "") .. p.name) end,
      },
    },
  }
end

return {
  name = "brew",
  title = "Homebrew",
  cli = "brew",
  icon = "symbol:mug",
  url = "https://brew.sh",
  summary = "Outdated, installed, search, install and services",
  actions = {
    {
      "info",
      "Package Info",
      params = { { "name", "string" } },
      returns = "{name, desc, homepage, version, installed}",
      run = function(p)
        local d = json { "info", "--json=v2", p.name }
        local f = (d.formulae or {})[1]
        if f then
          return {
            name = f.name,
            desc = f.desc,
            homepage = f.homepage,
            version = f.versions and f.versions.stable,
            installed = f.installed and f.installed[1] and f.installed[1].version or false,
          }
        end
        local c = (d.casks or {})[1]
        if not c then error("no package named " .. p.name, 0) end
        return {
          name = c.token,
          desc = c.desc,
          homepage = c.homepage,
          version = c.version,
          installed = c.installed or false,
        }
      end,
    },
    {
      "install",
      "Install",
      params = { { "name", "string" }, { "cask", "bool", default = false } },
      returns = "brew output",
      run = function(p) return brew(p.cask and { "install", "--cask", p.name } or { "install", p.name }, 1800) end,
    },
    {
      "uninstall",
      "Uninstall",
      params = { { "name", "string" } },
      returns = "brew output",
      run = function(p) return brew({ "uninstall", p.name }, 600) end,
    },
    {
      "upgrade",
      "Upgrade",
      params = { { "name", "string", opt = true, hint = "blank for everything" } },
      returns = "brew output",
      confirm = function(p)
        if not p.name then return "Upgrade all installed Homebrew packages?" end
      end,
      run = function(p) return brew({ "upgrade", p.name }, 3600) end,
    },
    {
      "update",
      "Update Homebrew",
      returns = "brew output",
      run = function() return u.exec({ "brew", "update" }, { timeout = 600, env = { HOMEBREW_NO_ENV_HINTS = "1" } }) end,
    },
    {
      "service",
      "Control Service",
      params = { { "name", "string" }, { "action", "enum", choices = { "start", "stop", "restart" } } },
      returns = "brew output",
      run = function(p) return brew({ "services", p.action, p.name }, 120) end,
    },
  },
  sources = {
    {
      "outdated",
      "Outdated",
      returns = "{name, installed, current, cask}",
      ttl = 600,
      run = function()
        local d = json({ "outdated", "--json=v2" }, 120)
        local out = {}
        for _, f in ipairs(d.formulae or {}) do
          out[#out + 1] =
            { name = f.name, installed = f.installed_versions[1], current = f.current_version, cask = false }
        end
        for _, c in ipairs(d.casks or {}) do
          out[#out + 1] =
            { name = c.name, installed = c.installed_versions[1], current = c.current_version, cask = true }
        end
        return out
      end,
      item = function(p)
        local it =
          pkg { name = p.name, cask = p.cask, subtitle = tostring(p.installed) .. " → " .. tostring(p.current) }
        it.actions[#it.actions + 1] = {
          "Upgrade",
          key = "cmd+enter",
          icon = "symbol:arrow.up.circle",
          run = function()
            zwei.go(function()
              zwei.toast("Upgrading " .. p.name .. "…")
              local ok, err = pcall(brew, { "upgrade", p.cask and "--cask" or "--formula", p.name }, 3600)
              zwei.toast(ok and ("Upgraded " .. p.name) or tostring(err), { kind = ok and "ok" or "error" })
              zwei.refresh()
            end)
          end,
        }
        return it
      end,
    },
    {
      "installed",
      "Installed",
      returns = "{name, version, cask}",
      ttl = 300,
      run = function()
        local out = {}
        for _, l in ipairs(u.lines(read("list", "--formula", "--versions"))) do
          local n, v = l:match("^(%S+)%s+(.*)$")
          if n then out[#out + 1] = { name = n, version = v, cask = false } end
        end
        for _, l in ipairs(u.lines(read("list", "--cask", "--versions"))) do
          local n, v = l:match("^(%S+)%s+(.*)$")
          if n then out[#out + 1] = { name = n, version = v, cask = true } end
        end
        return out
      end,
      item = function(p) return pkg { name = p.name, cask = p.cask, subtitle = p.version } end,
    },
    {
      "search",
      "Search",
      params = { { "query", "string" } },
      returns = "{name, cask}",
      run = function(p)
        local out, cask = {}, false
        for _, l in ipairs(u.lines(read("search", p.query))) do
          if l:find("^==> Casks") then
            cask = true
          elseif l:find("^==> Formulae") then
            cask = false
          elseif not l:find("^==>") then
            out[#out + 1] = { name = l:gsub("%s*✔$", ""), cask = cask }
          end
        end
        return out
      end,
      item = function(p) return pkg { name = p.name, cask = p.cask } end,
    },
    {
      "services",
      "Services",
      returns = "{name, status, user, file}",
      ttl = 30,
      run = function() return json { "services", "list", "--json" } end,
      item = function(s)
        local on = s.status == "started"
        return {
          title = s.name,
          subtitle = s.status,
          icon = on and "symbol:play.circle.fill" or "symbol:stop.circle",
          run = function()
            brew({ "services", on and "stop" or "start", s.name }, 120)
            zwei.refresh()
          end,
          action = on and "Stop" or "Start",
        }
      end,
    },
  },
}
