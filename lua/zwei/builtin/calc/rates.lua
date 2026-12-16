local U <const> = require "zwei.builtin.calc.units"

local URL <const> = "https://api.frankfurter.dev/v1/latest"
local TTL <const> = 12 * 3600
local KEY <const> = "calc.rates"

local M = {}
local flight, retry = nil, 0

local function valid(r)
  if
    type(r) ~= "table"
    or type(r.date) ~= "string"
    or not r.date:match("^%d%d%d%d%-%d%d%-%d%d$")
    or type(r.rates) ~= "table"
    or not r.rates.USD
  then
    return false
  end
  for _, v in pairs(r.rates) do
    if type(v) ~= "number" or not (v > 0 and v < math.huge) then return false end
  end
  return true
end

local function adopt(r)
  M.current = r
  U.set_rates(r.rates)
  return r
end

function M.load()
  if M.current then return M.current end
  local r = zwei.store.peek(KEY)
  if r == nil then return end
  if valid(r) and r.rates.EUR == 1 and type(r.at) == "number" and r.at <= os.time() then return adopt(r) end
  zwei.store("cache")[KEY] = nil
end

function M.due(force)
  local now = os.time()
  return (force or now >= retry) and (not M.current or now - M.current.at >= TTL)
end

function M.label(r)
  local old = r.date < os.date("!%Y-%m-%d", os.time() - 7 * 86400) or os.time() - r.at >= TTL
  return (old and "Stale ECB rates · " or "ECB rates · ") .. r.date, old
end

local function fetch()
  local res = zwei.http.get(URL, { timeout = 6 })
  local j = res and res.ok and res:json()
  if not valid(j) or j.base ~= "EUR" then return end
  j.rates.EUR = 1
  return { at = os.time(), date = j.date, rates = j.rates }
end

function M.refresh(force)
  if not force and not M.due() then return end
  if not flight or flight:done() then
    retry = 0
    flight = zwei.go(function()
      local r = zwei.store.cache(KEY, force and 0 or TTL, fetch)
      if r then return adopt(r) end
      retry = os.time() + 60
    end)
  end
  return flight
end

return M
