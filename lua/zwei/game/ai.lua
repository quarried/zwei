local WIN <const> = 1e6

return function(a)
  local G = require(a.rules)
  local moves = G.moves(a.state)
  if #moves == 0 then return nil end
  if a.noise and math.random() < a.noise then return moves[math.random(#moves)] end

  local deadline = os.clock() + (a.budget or 1.5)
  local nodes, out = 0, false
  local score = G.score or function() return 0 end

  local function negamax(s, depth, alpha, beta, ply)
    nodes = nodes + 1
    if nodes % 512 == 0 and os.clock() > deadline then
      out = true
      return 0
    end
    local w = G.winner(s)
    if w ~= nil then
      if w == 0 then return 0 end
      return (w == s.turn and 1 or -1) * (WIN - ply)
    end
    if depth == 0 then return score(s) end
    local best = -math.huge
    for _, m in ipairs(G.moves(s)) do
      local v = -negamax(G.play(s, m), depth - 1, -beta, -alpha, ply + 1)
      if out then return 0 end
      if v > best then best = v end
      if v > alpha then alpha = v end
      if alpha >= beta then break end
    end
    return best
  end

  local best, order = moves[1], moves
  for depth = 1, a.depth or 4 do
    local scored, alpha = {}, -math.huge
    for k, m in ipairs(order) do
      local v = -negamax(G.play(a.state, m), depth - 1, -math.huge, -alpha, 1)
      if out then break end
      scored[#scored + 1] = { m = m, v = v - k * 1e-6 }
      if v > alpha then alpha = v end
    end
    if out then break end
    table.sort(scored, function(x, y) return x.v > y.v end)
    best = scored[1].m
    order = {}
    for i, e in ipairs(scored) do
      order[i] = e.m
    end
    if scored[1].v >= WIN - 100 then break end
  end
  return best
end
