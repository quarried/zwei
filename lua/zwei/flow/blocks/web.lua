local values <const> = require "zwei.flow.values"

return function(register)
  register("http", {
    title = "HTTP Request",
    icon = "network",
    group = "Web",
    keywords = "api rest fetch get post json curl request",
    summary = "Sends a request; JSON parses the response. Fails on 4xx/5xx",
    fields = {
      { "url", "https://", type = "string" },
      { "method", "GET", key = "method", choices = { "GET", "POST", "PUT", "PATCH", "DELETE" } },
      { "headers", {}, key = "headers", type = "map" },
      { "body", "", key = "body", type = "text", hint = "JSON of the input when empty" },
      { "json", false, key = "json" },
    },
    presets = {
      {
        title = "GET JSON",
        icon = "arrow.down.circle",
        args = { "https://api.github.com/zen", { key = "json", value = true } },
        keywords = "api fetch",
      },
      {
        title = "POST JSON",
        icon = "arrow.up.circle",
        args = { "https://", { key = "method", value = "POST" }, { key = "json", value = true } },
        keywords = "api send webhook",
      },
    },
    run = function(input, cfg, ctx)
      local headers = {}
      for k, v in pairs(cfg.headers or {}) do
        headers[k] = ctx.text(v)
      end
      local method = cfg.method or "GET"
      local body
      if method ~= "GET" then
        if (cfg.body or "") ~= "" then
          body = ctx.text(cfg.body)
        elseif type(input) == "table" then
          body = zwei.json.encode(input)
        elseif input ~= nil then
          body = values.show(input)
        end
        if body and (cfg.json or type(input) == "table") then
          headers["Content-Type"] = headers["Content-Type"] or "application/json"
        end
      end
      if cfg.json then headers.Accept = headers.Accept or "application/json" end
      local r, err = zwei.http.request { url = ctx.text(cfg[1]), method = method, headers = headers, body = body }
      if not r then error(err, 0) end
      if r.status >= 400 then error("HTTP " .. r.status .. ": " .. zwei.str.truncate(r.body, 200), 0) end
      if cfg.json then return values.decoded(r.body) end
      return r.body
    end,
  })
  register("download", {
    title = "Download",
    icon = "arrow.down.circle",
    group = "Web",
    keywords = "save fetch file curl",
    summary = "Downloads the input URL into a folder; outputs the path",
    fields = { { "to", "~/Downloads", type = "folder" } },
    run = function(input, cfg, ctx)
      local url = values.show(values.one(input))
      local parsed = zwei.url.parse(url)
      if not parsed or (parsed.scheme:lower() ~= "https" and parsed.scheme:lower() ~= "http") or parsed.host == "" then
        error("Download needs an HTTP or HTTPS URL", 0)
      end
      local dest = zwei.path.expand(ctx.text(cfg[1] or "~/Downloads"))
      local st = zwei.fs.stat(dest)
      if not st and not cfg[1] then error("Choose an existing download folder", 0) end
      if st and st.dir then
        local name = parsed.path:match("([^/]+)$") or "download"
        if name == "." or name == ".." or name:find("[/\\%c]") then error("Choose a URL with a single filename", 0) end
        dest = zwei.path.join(dest, name)
      end
      if zwei.fs.exists(dest) then error(dest .. " already exists. Choose another download location.", 0) end
      local p, err = zwei.http.download(url, dest, nil, true)
      if not p then error(err, 0) end
      return p
    end,
  })
  register("tab", {
    title = "Browser Tab",
    icon = "safari",
    group = "Web",
    keywords = "url title current page safari chrome arc",
    summary = "{url, title, app} of the front browser's tab",
    fields = { { "browser", "", key = "browser", hint = "the front one" } },
    run = function(_, cfg)
      local t, err = zwei.auto.tab((cfg.browser or "") ~= "" and cfg.browser or nil)
      if not t then error(err, 0) end
      return t
    end,
  })
  register("urlparse", {
    title = "Parse URL",
    icon = "link.circle",
    group = "Web",
    keywords = "query host path scheme params",
    summary = "{scheme, host, path, query, fragment?}",
    run = function(input) return (zwei.url.parse(values.show(input))) end,
  })
end
