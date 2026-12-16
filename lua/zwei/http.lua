local N <const> = _zwei_native
local task <const> = zwei._task

local M = {}
local Response = {}
Response.__index = Response

function Response:json() return N.json_decode(self.body) end

local marker <const> = "\nZwei HTTP response\n"

local function response(r)
  local diagnostics, code, raw = r.stderr:match("^(.-)" .. marker .. "(%d%d%d)\n(.*)$")
  if not r.ok then return nil, ((diagnostics or r.stderr):gsub("^curl: %(%d+%) ", ""):gsub("%s+$", "")) end
  local status = tonumber(code)
  local headers = raw and N.json_decode(raw)
  if not status or type(headers) ~= "table" then return nil, "Could not read the HTTP response headers" end
  for k, values in pairs(headers) do
    headers[k] = values[#values]
  end
  return setmetatable(
    { ok = status >= 200 and status < 300, status = status, headers = headers, body = r.stdout },
    Response
  )
end

local function send(req, cb, download, exclusive)
  local argv = {
    "curl",
    "-q",
    "-sS",
    "-L",
    "-w",
    "%{stderr}" .. marker .. "%{response_code}\n%{header_json}",
    "--globoff",
    "--proto",
    "=https,http",
    "--proto-redir",
    "=https,http",
  }
  if download then
    argv[#argv + 1] = "-f"
  else
    argv[#argv + 1], argv[#argv + 2] = "--max-time", tostring(req.timeout or 20)
    argv[#argv + 1], argv[#argv + 2] = "-X", req.method or "GET"
  end
  local lines = {}
  for k, v in pairs(req.headers or {}) do
    assert(type(k) == "string" and k:match("^[%w!#$%%&'*+.^_`|~%-]+$"), "Invalid HTTP header name")
    lines[#lines + 1] = k .. ": " .. tostring(v):gsub("[\r\n%z]", " ")
  end
  local body = req.body
  if type(body) == "table" then
    body = N.json_encode(body)
    argv[#argv + 1], argv[#argv + 2] = "-H", "Content-Type: application/json"
  end
  if body then
    argv[#argv + 1], argv[#argv + 2] = "--data-binary", "@-"
  end
  local url = zwei.url.build(req.url, req.query)
  local dest = req.output and N.expand(req.output)
  return task.call(function(done)
    local hfile, staging, id, cancelled
    local function clean()
      if hfile then
        os.remove(hfile)
        hfile = nil
      end
      if staging then
        os.remove(staging)
        staging = nil
      end
    end
    local _ <close> = setmetatable({}, {
      __close = function()
        if not id then clean() end
      end,
    })
    if dest then
      local tmp, err = N.fs_temp(zwei.path.dir(dest))
      if not tmp then
        done(nil, err)
        return
      end
      staging = tmp
      argv[#argv + 1], argv[#argv + 2] = "-o", staging
    end
    if #lines > 0 then
      local headers = table.concat(lines, "\n") .. "\n"
      if body then
        hfile = assert(N.fs_temp(os.getenv("TMPDIR") or "/tmp"))
        assert(N.fs_write(hfile, headers))
      else
        body = headers
      end
      argv[#argv + 1], argv[#argv + 2] = "-H", "@" .. (hfile or "-")
    end
    argv[#argv + 1], argv[#argv + 2] = "--", url
    id = N.proc_run(argv, { stdin = body }, function(r)
      if cancelled then return end
      local result, err = response(r)
      if staging and result and result.ok then
        local ok, why = (exclusive and N.fs_move_exclusive or os.rename)(staging, dest)
        if ok then
          staging = nil
        else
          result, err = nil, why
        end
      end
      clean()
      if download and result then
        if result.ok then return done(req.output) end
        return done(nil, "Download failed (HTTP " .. result.status .. ")")
      end
      done(result, err)
    end)
    return function()
      cancelled = true
      N.proc_kill(id)
      clean()
    end
  end, cb)
end

function M.request(req, cb) return send(req, cb) end

function M.get(url, opts, cb)
  if type(opts) == "function" then
    cb, opts = opts, nil
  end
  local req = zwei.tbl.copy(opts or {})
  req.url = url
  return send(req, cb)
end

function M.post(url, body, opts, cb)
  if type(opts) == "function" then
    cb, opts = opts, nil
  end
  local req = zwei.tbl.copy(opts or {})
  req.url, req.body, req.method = url, body, "POST"
  return send(req, cb)
end

function M.download(url, path, cb, exclusive) return send({ url = url, output = path }, cb, true, exclusive) end

return M
