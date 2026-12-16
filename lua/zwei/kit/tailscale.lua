local u = require("zwei.kit").util

local function ts(args, timeout)
  table.insert(args, 1, "tailscale")
  return u.exec(args, { timeout = timeout or 20 })
end

local function text(v) return type(v) == "string" and v ~= "" and v or nil end

local function status()
  local s = u.json({ "tailscale", "status", "--json" }, { timeout = 10 })
  if type(s) ~= "table" or not text(s.BackendState) then error("Could not read Tailscale status", 0) end
  if type(s.Peer) ~= "table" then s.Peer = {} end
  return s
end

local function host(p)
  if type(p) ~= "table" then return nil end
  local dns = (text(p.DNSName) or ""):gsub("%.$", "")
  local ip = type(p.TailscaleIPs) == "table" and text(p.TailscaleIPs[1]) or nil
  return {
    name = text(p.HostName) or text(dns) or ip or "Unknown device",
    dns = dns,
    ip = ip,
    os = text(p.OS),
    online = p.Online == true,
    exit = p.ExitNode == true,
    exitable = p.ExitNodeOption == true,
  }
end

return {
  name = "tailscale",
  title = "Tailscale",
  cli = "tailscale",
  app = "io.tailscale.ipn.macos",
  icon = "symbol:network",
  url = "https://tailscale.com/download/mac",
  summary = "Status, peers, exit nodes and pings",
  needs = "cli:tailscale",
  actions = {
    {
      "status",
      "Status",
      returns = "{state, self, tailnet, exit}",
      run = function()
        local s = status()
        local exit
        for _, p in pairs(s.Peer) do
          if type(p) == "table" and p.ExitNode == true then exit = text(p.HostName) end
        end
        return {
          state = s.BackendState,
          self = host(s.Self),
          tailnet = type(s.CurrentTailnet) == "table" and text(s.CurrentTailnet.Name) or nil,
          exit = exit,
        }
      end,
    },
    { "ip", "My IP", returns = "Tailscale IPv4 address", run = function() return ts { "ip", "-4" } end },
    { "up", "Connect", run = function() ts({ "up" }, 60) end },
    { "down", "Disconnect", run = function() ts { "down" } end },
    {
      "exit",
      "Use Exit Node",
      params = { { "node", "string", opt = true, hint = "blank to stop using one" } },
      run = function(p) ts { "set", "--exit-node=" .. (p.node or "") } end,
    },
    {
      "ping",
      "Ping",
      params = { { "host", "string" } },
      returns = "ping output",
      run = function(p) return ts({ "ping", "-c", "3", p.host }, 30) end,
    },
  },
  sources = {
    {
      "peers",
      "Peers",
      returns = "{name, dns, ip, os, online, exit, exitable}",
      ttl = 15,
      run = function()
        local out = {}
        for _, p in pairs(status().Peer) do
          out[#out + 1] = host(p)
        end
        table.sort(out, function(a, b)
          if a.online ~= b.online then return a.online end
          return a.name:lower() < b.name:lower()
        end)
        return out
      end,
      item = function(h)
        local address = h.ip or text(h.dns)
        return {
          title = h.name,
          subtitle = zwei.str.join(" · ", address, h.os, not h.online and "offline" or nil),
          icon = h.online and "symbol:circle.fill" or "symbol:circle",
          badge = h.exit and "exit node" or nil,
          text = address,
          disabled = not address and "No address",
          run = function() zwei.clip.copy(address) end,
          action = h.ip and "Copy IP" or "Copy DNS Name",
          actions = {
            {
              "Copy DNS Name",
              icon = "symbol:doc.on.doc",
              disabled = h.dns == "" and "No DNS name",
              run = function() zwei.clip.copy(h.dns) end,
            },
            {
              "SSH",
              key = "cmd+t",
              icon = "symbol:terminal",
              run = function() u.term("ssh -- " .. zwei.str.shell(text(h.dns) or h.ip)) end,
            },
            {
              h.exit and "Stop Using Exit Node" or "Use as Exit Node",
              icon = "symbol:arrow.up.forward.circle",
              disabled = not h.exit and (not h.exitable or not h.ip) and "No exit node address",
              run = function()
                ts { "set", "--exit-node=" .. (h.exit and "" or h.ip) }
                zwei.refresh()
              end,
            },
          },
        }
      end,
    },
  },
}
