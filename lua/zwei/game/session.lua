local M = {}
local scores <const> = zwei.store("games")
local duels, paused = {}, setmetatable({}, { __mode = "k" })

local function ledger(two) return two and duels or scores end

function M.saved(G, two)
  if not (G and G.resume and zwei.opt.games.resume) then return end
  local saved = paused[G] and paused[G][two]
  if saved and saved.first == zwei.option.get("games." .. G.id .. ".first") then return saved end
end

function M.take(G, two)
  local saved = M.saved(G, two)
  if paused[G] then paused[G][two] = nil end
  return saved
end

function M.pause(G, v)
  if G.resume and zwei.opt.games.resume and not v.result and v.history and #v.history > 0 then
    paused[G] = paused[G] or {}
    paused[G][v.two] = {
      s = v.s,
      history = v.history,
      log = v.log,
      cursor = v.cursor,
      first = v.first,
      two = v.two,
      human = v.human,
      flip = v.flip,
      alternate = v.alternate,
      last = v.last,
    }
  end
end

function M.record(G, v, w)
  local board = ledger(v.two)
  v.previous = board[G.id]
  local rec = zwei.tbl.copy(v.previous or {})
  v.recorded = rec
  if v.two then
    rec[w] = (rec[w] or 0) + 1
  else
    local k = w == 0 and "draw" or (w == v.human and "win" or "loss")
    rec[k] = (rec[k] or 0) + 1
    rec.streak = k == "win" and (rec.streak or 0) + 1 or 0
    rec.best = math.max(rec.best or 0, rec.streak)
  end
  board[G.id] = rec
end

function M.undo(G, v)
  local board = ledger(v.two)
  if v.recorded and board[G.id] == v.recorded then board[G.id] = v.previous end
  v.recorded, v.previous = nil, nil
end

function M.reset(G, v)
  ledger(v.two)[G.id], v.recorded, v.previous = nil, nil, nil
end

function M.tally(G, two)
  if two then
    local d = duels[G.id] or {}
    local a, b = G.side and G.side(1) or "First", G.side and G.side(-1) or "Second"
    return string.format("%s %d · %s %d · Draw %d", a, d[1] or 0, b, d[-1] or 0, d[0] or 0)
  end
  local rec = scores[G.id]
  if not rec then return nil end
  local s = string.format("W %d · D %d · L %d", rec.win or 0, rec.draw or 0, rec.loss or 0)
  if (rec.streak or 0) > 1 then s = s .. " · Streak " .. rec.streak end
  return s, rec.best
end

return M
