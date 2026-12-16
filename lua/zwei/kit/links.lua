local M = {}

local function parts(s)
  if type(s) ~= "string" or #s > 16384 then return end
  s = zwei.str.trim(s)
  if s:find("[%c%s\\]") then return end
  local scheme, host, path = s:match("^([%a][%w+.-]*)://([%w.-]+)(/.*)$")
  if not scheme then return end
  if host:find("%.%.") or host:find("^%.") then return end
  return scheme:lower(), host:lower(), path
end

local function number(s)
  if s and s:find("^%d+$") and #s >= 9 and #s <= 11 then return s end
end

function M.zoom(s, password)
  if type(s) ~= "string" then return end
  local id = number((s:gsub("[%s-]", "")))
  local host, pwd = "zoom.us"
  if not id then
    local scheme, domain, path = parts(s)
    if not domain or not (domain == "zoom.us" or domain:sub(-8) == ".zoom.us") then return end
    host = domain
    if scheme == "zoommtg" and path:match("^/join%?") then
      id = number(path:match("[?&]confno=([^&#]+)"))
    elseif scheme == "https" or scheme == "http" then
      local route = path:match("^[^?#]*")
      id = number(route:match("^/[jsw]/(%d+)/?$"))
      if not id and route:match("^/my/[%w.-]+/?$") and not password then return "https://" .. host .. path end
    end
    if not id then return end
    local raw = path:match("[?&]pwd=([^&#]+)")
    if raw then pwd = zwei.url.unescape(raw) end
  end
  return zwei.url.build("zoommtg://" .. host .. "/join", { action = "join", confno = id, pwd = password or pwd })
end

function M.teams(s)
  if type(s) ~= "string" then return end
  local scheme, host, path = parts(s)
  if s:match("^msteams:/[^/]") then
    scheme, host, path = parts("msteams://teams.microsoft.com" .. s:sub(9))
  end
  if not path or not (scheme == "https" or scheme == "msteams") then return end
  if host ~= "teams.microsoft.com" and host ~= "teams.live.com" then return end
  if not path:match("^/l/meetup%-join/[^?#/]+") and not path:match("^/meet/%d+") then return end
  if host == "teams.live.com" then return "https://" .. host .. path end
  return "msteams:" .. path
end

function M.discord(s)
  if type(s) ~= "string" then return end
  local scheme, host, path = parts(zwei.url.full(zwei.str.trim(s), true))
  if not path then return end
  if scheme == "discord" then
    if host ~= "-" then return end
  elseif scheme == "https" or scheme == "http" then
    if host == "discord.gg" then
      path = "/invite" .. path
    elseif
      host ~= "discord.com"
      and host ~= "discordapp.com"
      and host ~= "canary.discord.com"
      and host ~= "ptb.discord.com"
    then
      return
    end
  else
    return
  end
  path = path:match("^[^?#]*"):gsub("/$", "")
  if path:match("^/invite/[%w_-]+$") then return "discord://-" .. path end
  local server, rest = path:match("^/channels/([^/]+)(.*)$")
  if not server or (server ~= "@me" and not server:match("^%d+$")) then return end
  if rest == "" or rest:match("^/%d+$") or rest:match("^/%d+/%d+$") then return "discord://-" .. path end
end

function M.spotify(s)
  if type(s) ~= "string" then return end
  s = zwei.str.trim(s)
  if s:match("^spotify:[%w%-]+:[^%c]+$") then return s end
  local scheme, host, path = parts(zwei.url.full(s, true))
  if host ~= "open.spotify.com" or (scheme ~= "https" and scheme ~= "http") then return end
  path = path:match("^[^?#]*"):gsub("^/intl%-[%a%-]+/", "/"):gsub("^/embed/", "/")
  local kind, id = path:match("^/([%a%-]+)/(%w+)/?$")
  if id then return "spotify:" .. kind .. ":" .. id end
end

function M.slack(s)
  if type(s) ~= "string" then return end
  if s:match("^slack://[%w%-]+[^%c%s]*$") then return s end
  local scheme, host = parts(s)
  if scheme ~= "https" and scheme ~= "http" then return end
  if
    host == "slack.com"
    or host:match("%.slack%.com$")
    or host == "slack-gov.com"
    or host:match("%.slack%-gov%.com$")
  then
    return s
  end
end

function M.default(kind)
  local text = zwei.clip.safe_text()
  if text and M[kind](text) then return zwei.str.trim(text) end
end

return M
