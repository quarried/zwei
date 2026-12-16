local anim <const> = require "zwei.anim"
local gfx <const> = require "zwei.gfx"

local BAR <const>, FOOT <const> = 52, 34
local FIRSTS <const> = { "you", "computer", "alternate" }
local session <const> = require "zwei.game.session"

return function(G, game)
  local B = game.board(G.board)
  local bw, bh = B:size()
  local W, H = bw + (G.panel or 0), BAR + bh + FOOT
  local key = "games." .. G.id .. "."
  local firsts = G.firsts or FIRSTS
  local total = B.cols * B.rows
  local V = { title = G.title, icon = G.icon, escape = true }

  function V:size()
    local scale = zwei.opt.games.scale or 1
    return { W * scale, H * scale }
  end

  local function opt(name) return zwei.option.get(key .. name) end
  local function look() return G.looks[opt("look")] or select(2, next(G.looks)) end
  local function sound(name)
    if zwei.opt.games.sound then zwei.audio.play(name) end
  end
  local function cells(m, s) return G.cells and G.cells(m, s) or { m } end

  function V:load(args)
    self.alternate = false
    self.cursor = G.fall and (B.cols + 1) // 2 or B:index((B.cols + 1) // 2, (B.rows + 1) // 2)
    self.opponent = args and args.opponent
    local saved = session.take(G, (self.opponent or opt("opponent")) == "friend")
    if saved then
      for k, v in pairs(saved) do
        self[k] = v
      end
      self.gen, self.land, self.slide, self.win = (self.gen or 0) + 1, {}, {}, { t = 0 }
      self.sel, self.hint, self.drag, self.result, self.line, self.choose = nil, nil, nil, nil, nil, nil
      self.recorded, self.previous = nil, nil
      return self:advance()
    end
    self:new()
  end

  function V:close()
    self:cancel()
    session.pause(G, self)
    if G.resume then zwei.refresh("games.play") end
  end

  function V:cancel()
    for _, k in ipairs { "job", "hintjob" } do
      if self[k] then self[k]:cancel() end
      self[k] = nil
    end
    if self.win then anim.stop(self.win) end
    if self.slide then
      for _, sl in pairs(self.slide) do
        anim.stop(sl)
      end
    end
    if self.land then
      for _, mark in pairs(self.land) do
        anim.stop(mark)
      end
    end
    self.thinking = false
  end

  function V:new()
    self:cancel()
    self.gen = (self.gen or 0) + 1
    self.s = G.start()
    self.history, self.log = {}, {}
    self.recorded, self.previous = nil, nil
    self.sel, self.last, self.hint, self.drag, self.result, self.line, self.choose = nil, nil, nil, nil, nil, nil, nil
    self.land, self.slide = {}, {}
    self.two = (self.opponent or opt("opponent")) == "friend"
    local first = opt("first")
    self.first = first
    if first == "alternate" then self.alternate = not self.alternate end
    self.human = (first == firsts[2] or (first == "alternate" and not self.alternate)) and -1 or 1
    self.flip = G.flip and not self.two and self.human == -1
    self.win = { t = 0 }
    self:advance()
  end

  function V:d(i) return self.flip and total + 1 - i or i end
  function V:center(i) return B:center(self:d(i)) end

  function V:mine() return self.two or self.s.turn == self.human end

  function V:advance()
    local w, line = G.winner(self.s)
    if w ~= nil then
      self.result, self.line = w, line
      anim.tween(self.win, { t = 1 }, 0.45, "out")
      session.record(G, self, w)
      return sound(w == 0 and "Tink" or (self.two or w == self.human) and "Glass" or "Basso")
    end
    if not self:mine() then self:think() end
  end

  function V:think()
    local gen, level = self.gen, G.levels[opt("difficulty")] or G.levels.medium or select(2, next(G.levels))
    self.thinking = true
    self:redraw()
    self.job = zwei.go(function()
      local t0 = zwei.time.now()
      local ok, m = pcall(game.search, {
        rules = G.module,
        work = G.work,
        state = self.s,
        depth = level.depth,
        noise = level.noise,
        budget = level.budget,
      })
      local wait = 0.35 - (zwei.time.now() - t0)
      if wait > 0 then zwei.wait(wait) end
      if gen ~= self.gen then return end
      self.thinking, self.job = false, nil
      local legal = ok and m ~= nil and G.legal(G, self.s, m)
      if not legal then
        legal = G.moves(self.s)[1]
        zwei.toast(
          legal and "Search failed. Played a legal move." or "No moves available. Undo or start a new game.",
          { kind = "warn" }
        )
      end
      if legal then
        self:apply(legal)
      else
        self:redraw()
      end
    end)
  end

  function V:apply(m, dragged)
    local before = self.s
    self.history[#self.history + 1] = before
    self.log[#self.log + 1] = G.notation and G.notation(before, m) or nil
    self.s = G.play(before, m)
    self.sel, self.hint, self.choose = nil, nil, nil
    self.last = {}
    local vacated, filled = {}, {}
    for i = 1, total do
      local a, b = G.at(before, i), G.at(self.s, i)
      if a ~= b then
        self.last[i] = true
        if self.slide[i] then
          anim.stop(self.slide[i])
          self.slide[i] = nil
        end
        if self.land[i] then
          anim.stop(self.land[i])
          self.land[i] = nil
        end
        if b == 0 or b == nil then
          vacated[#vacated + 1] = i
        else
          filled[#filled + 1] = i
        end
      end
    end
    for _, i in ipairs(filled) do
      local mark = G.at(self.s, i)
      local from
      for j, v in ipairs(vacated) do
        if G.at(before, v) == mark then
          from = table.remove(vacated, j)
          break
        end
      end
      if from and not dragged then
        local fx, fy = self:center(from)
        local tx, ty = self:center(i)
        local sl = { x = fx, y = fy }
        self.slide[i] = sl
        anim.tween(sl, { x = tx, y = ty }, 0.22, "inout"):done(function()
          if self.slide[i] == sl then self.slide[i] = nil end
        end)
      elseif not from then
        local l = { t = 0 }
        self.land[i] = l
        anim.tween(l, { t = 1 }, G.fall and 0.42 or 0.28, G.fall and "bounce" or "back")
      end
    end
    sound("Pop")
    self:advance()
    self:redraw()
  end

  function V:try(i)
    if not i or self.result or self.thinking or not self:mine() then return false end
    local m = G.pick(self.s, i, self.sel)
    if type(m) == "table" and m.select then
      self.sel = m.select
      return true
    end
    if type(m) == "table" and m.choose then
      self.choose = { moves = m.choose, at = 1 }
      return true
    end
    local legal = m ~= nil and G.legal(G, self.s, m) or nil
    if legal then
      self:apply(legal)
      return true
    end
    self.sel = nil
    return false
  end

  function V:undo()
    if #self.history == 0 then return end
    self:cancel()
    session.undo(G, self)
    self.drag = nil
    self.land, self.slide = {}, {}
    self.gen = self.gen + 1
    repeat
      self.s = table.remove(self.history)
      table.remove(self.log)
    until #self.history == 0 or self:mine()
    self.result, self.line, self.sel, self.last, self.hint, self.choose = nil, nil, nil, nil, nil, nil
    self.win = { t = 0 }
    if not self:mine() then self:think() end
  end

  function V:hinted()
    if self.result or not self:mine() or self.thinking then return end
    local gen, s = self.gen, self.s
    if self.hintjob then self.hintjob:cancel() end
    local deep = G.levels.hard or G.levels.medium or select(2, next(G.levels))
    self.hintjob = zwei.go(function()
      local ok, m = pcall(game.search, { rules = G.module, work = G.work, state = s, depth = deep.depth, budget = 1 })
      if gen ~= self.gen or s ~= self.s then return end
      if not ok or m == nil or not G.legal(G, s, m) then
        return zwei.toast("No hint available. Try again.", { kind = "warn" })
      end
      self.hint = m
      self:redraw()
      zwei.wait(2)
      if self.hint == m then
        self.hint = nil
        self:redraw()
      end
    end)
  end

  function V:status()
    if self.result then
      local why = G.reason and G.reason(self.s)
      local text, icon
      if self.result == 0 then
        text, icon = "Draw", "equal.circle"
      elseif self.two then
        text, icon = (G.side and G.side(self.result) or "Player") .. " wins", "crown"
      elseif self.result == self.human then
        text, icon = "You win", "crown.fill"
      else
        text, icon = "You lose", "flag"
      end
      return why and text .. " · " .. why or text, icon
    end
    if self.thinking then return "Thinking…", "ellipsis" end
    if self.choose then return "Promote to…", "arrow.up.circle" end
    local note = G.status and G.status(self.s)
    local side = G.side and G.side(self.s.turn) or (self.s.turn == 1 and "First" or "Second")
    local text = self.two and side .. " to move" or "Your move"
    return note and text .. " · " .. note or text, self.two and "circle.lefthalf.filled" or "hand.point.up"
  end

  function V:actions()
    local more = { "⌘K", "More", function() return "menu" end }
    if self.result then
      return {
        { "↩", "Play Again", function() self:new() end },
        { "⌘Z", "Undo", function() self:undo() end },
        more,
      }
    end
    return {
      { "⌘N", "New Game", function() self:new() end },
      { "⌘Z", "Undo", function() self:undo() end },
      { "?", "Hint", function() self:hinted() end },
      more,
    }
  end

  function V:tally() return (session.tally(G, self.two)) end

  local fit = { s = 1, x = 0, y = 0 }

  function V:draw(cw, ch)
    ch = ch or H
    local s = math.max(0.5, math.min(1.5, cw / W, ch / H))
    fit.s, fit.x, fit.y = s, (cw - W * s) / 2, (ch - H * s) / 2
    gfx.push()
    gfx.move(fit.x, fit.y)
    gfx.scale(s)
    self:paint()
    gfx.pop()
  end

  local function hit(self, x, y, w, h, fn) self.hits[#self.hits + 1] = { x, y, w, h, fn } end

  function V:paint()
    local L = look()
    gfx.palette(L)
    self.hits = {}

    local text, symbol = self:status()
    local tally = self:tally()
    gfx.color(self.result and self.result ~= 0 and (self.two or self.result == self.human) and "accent" or "dim")
    gfx.symbol(symbol, 23, BAR / 2, 18)
    gfx.color("text")
    gfx.font(14, "semibold")
    gfx.text(text, 38, tally and 18 or BAR / 2, { valign = "middle", w = W - 180, lines = 1 })
    if tally then
      gfx.font(11, "medium", "rounded")
      gfx.color("dim")
      gfx.text(tally, 38, 36, { valign = "middle", w = W - 180, lines = 1 })
    end

    local label = self.result and "Play Again" or "New Game"
    gfx.font(12, "semibold")
    local lw = gfx.measure(label)
    local pw, ph = lw + 26, 26
    local px, py = W - 4 - pw, (BAR - ph) / 2
    local over = gfx.over(px, py, pw, ph)
    gfx.color(self.result and "accent" or "fill", over and 0.85 or 1)
    gfx.rect("fill", px, py, pw, ph, ph / 2)
    gfx.color(self.result and "white" or "text")
    gfx.text(label, px, py + ph / 2, { w = pw, align = "center", valign = "middle" })
    hit(self, px, py, pw, ph, function() self:new() end)

    gfx.push()
    gfx.move(0, BAR - 6)
    self:board(L)
    gfx.pop()
    if G.panel then self:panel(bw + 4, BAR - 6, G.panel - 4, bh) end
    self:footer(BAR - 6 + bh + 6)
  end

  function V:footer(y)
    local list, tw = self:actions(), 0
    for _, a in ipairs(list) do
      gfx.font(11, "semibold")
      a.kw = gfx.measure(a[1])
      gfx.font(11)
      a.w = a.kw + 5 + gfx.measure(a[2])
      tw = tw + a.w + 16
    end
    local x = math.max(12, (W - tw + 16) / 2)
    local mid = y + (FOOT - 6) / 2
    for _, a in ipairs(list) do
      local kw, w = a.kw, a.w
      local over = a[3] and gfx.over(x - 4, mid - 10, w + 8, 20)
      if over then
        gfx.color("fill")
        gfx.rect("fill", x - 4, mid - 10, w + 8, 20, 6)
      end
      gfx.font(11, "semibold")
      gfx.color(self.result and a[2] == "Play Again" and "accent" or "text")
      gfx.text(a[1], x, mid, { valign = "middle" })
      gfx.font(11)
      gfx.color("dim")
      gfx.text(a[2], x + kw + 5, mid, { valign = "middle" })
      if a[3] then hit(self, x - 4, mid - 10, w + 8, 20, a[3]) end
      x = x + w + 16
    end
  end

  function V:panel(x, y, w, h)
    gfx.color("fill")
    gfx.rect("fill", x, y, w, h, 14)
    gfx.font(11, "semibold")
    gfx.color("dim")
    gfx.text("Moves", x + 12, y + 10)
    local row, top = 19, y + 32
    local max = (h - 42) // row
    local n = (#self.log + 1) // 2
    local first = math.max(1, n - max + 1)
    for r = first, n do
      local yy = top + (r - first) * row
      gfx.font(11, "medium", "rounded")
      gfx.color("dim")
      gfx.text(r .. ".", x + 8, yy, { w = 24, align = "right" })
      for k = 0, 1 do
        local i = r * 2 - 1 + k
        local san = self.log[i]
        if san then
          gfx.font(12, i == #self.log and "semibold" or "regular")
          gfx.color(i == #self.log and "accent" or "text")
          gfx.text(san, x + 38 + k * 46, yy - 1, { w = 46, lines = 1 })
        end
      end
    end
    if #self.log == 0 then
      gfx.font(11)
      gfx.color("faint")
      gfx.text("No moves yet", x + 12, top)
    end
  end

  function V:board(L)
    if (L.board or "glass") == "glass" then
      gfx.glass(4, 0, bw - 8, bh, 20)
    elseif L.board ~= "none" then
      gfx.color(L.board)
      gfx.rect("fill", 4, 0, bw - 8, bh, 20)
    end

    local live = self:mine() and not self.result and not self.thinking and not self.choose
    local hover = not self.keys and B:at(gfx.mouse())
    local last = zwei.opt.games.last_move ~= false and self.last
    local targets, hinted = {}, {}
    if self.sel and G.targets then
      for _, t in ipairs(G.targets(self.s, self.sel)) do
        targets[t] = true
      end
    end
    if self.hint then
      for _, c in ipairs(cells(self.hint, self.s)) do
        hinted[c] = true
      end
    end
    local alert = G.alert and G.alert(self.s)
    local ghost
    if G.fall and live then
      local col = hover and B:pos(hover) or (self.keys and B:pos(self.cursor))
      local row = col and G.landing and G.landing(self.s, col)
      if row then ghost = B:index(col, row) end
    end

    for j = 1, total do
      local i = self:d(j)
      local x, y, cw, ch = B:rect(j)
      if G.tile then
        G.tile(i, x, y, cw, ch, L, self.flip)
      else
        gfx.color(L.tile or "fill")
        gfx.rect("fill", x, y, cw, ch, cw * 0.2)
      end
      local r = G.tile and 0 or cw * 0.2
      local function tint(c, a)
        gfx.color(c, a)
        gfx.rect("fill", x, y, cw, ch, r)
      end
      if last and last[i] then tint("accent", 0.18) end
      if alert == i then tint("red", 0.4) end
      if self.sel == i then tint("accent", 0.34) end
      if hinted[i] then tint("green", 0.32) end
      if hover == j and live and not G.fall then tint("text", 0.07) end
      if self.keys and self.cursor == j and not G.fall and live then
        gfx.color("accent")
        gfx.width(2)
        gfx.rect("line", x + 1, y + 1, cw - 2, ch - 2, r)
      end
    end

    for i = 1, total do
      local mark = G.at(self.s, i)
      if mark and mark ~= 0 and not (self.drag and self.drag.moved and self.drag.i == i) then
        local cx, cy = self:center(i)
        local t = self.land[i] and self.land[i].t or 1
        local sl = self.slide[i]
        if sl then
          cx, cy = sl.x, sl.y
        end
        if G.fall and t < 1 then
          local top = -B.cell * 0.6
          cy = top + (cy - top) * t
          t = 1
        end
        G.piece(mark, cx, cy, B.cell, t, L)
      end
    end

    if ghost then
      local cx, cy = self:center(ghost)
      G.piece(self.s.turn, cx, cy, B.cell, 1, L, true)
    end

    for i in pairs(targets) do
      local cx, cy = self:center(i)
      gfx.color("text", 0.22)
      if G.at(self.s, i) ~= 0 then
        gfx.width(3)
        gfx.circle("line", cx, cy, B.cell * 0.44)
      else
        gfx.circle("fill", cx, cy, B.cell * 0.13)
      end
    end

    if self.drag and self.drag.moved then
      local mx, my = gfx.mouse()
      gfx.shadow(14, 0, 6)
      G.piece(G.at(self.s, self.drag.i), mx, my, B.cell * 1.08, 1, L)
      gfx.shadow()
    end

    if self.line and self.win.t > 0 then
      local t = self.win.t
      gfx.color("accent", 0.9)
      gfx.width(3)
      for _, i in ipairs(self.line) do
        local cx, cy = self:center(i)
        gfx.circle("line", cx, cy, B.cell * 0.46 * (0.6 + 0.4 * t))
      end
      local ax, ay = self:center(self.line[1])
      local zx, zy = self:center(self.line[#self.line])
      gfx.width(B.cell * 0.09)
      gfx.cap("round")
      gfx.line(ax, ay, ax + (zx - ax) * t, ay + (zy - ay) * t)
    end

    if self.choose then self:chooser(L) end
  end

  function V:chooser(L)
    local c = self.choose
    local n, size = #c.moves, B.cell * 1.1
    local w, h = n * size + 16, size + 16
    local x, y = (bw - w) / 2, (bh - h) / 2
    gfx.color("bg", 0.55)
    gfx.rect("fill", 4, 0, bw - 8, bh, 20)
    gfx.shadow(18, 0, 6)
    gfx.color("bg")
    gfx.rect("fill", x, y, w, h, 16)
    gfx.shadow()
    for k, m in ipairs(c.moves) do
      local cx = x + 8 + (k - 1) * size
      if k == c.at or gfx.over(cx, y + 8, size, size) then
        gfx.color("accent", 0.25)
        gfx.rect("fill", cx, y + 8, size, size, 10)
      end
      G.choice(self.s, m, cx + size / 2, y + 8 + size / 2, size * 0.9, L)
    end
    c.box = { x = x + 8, y = y + 8 + BAR - 6, size = size }
  end

  local function local_xy(x, y) return (x - fit.x) / fit.s, (y - fit.y) / fit.s end
  local function cell(self, x, y)
    local lx, ly = local_xy(x, y)
    local j = B:at(lx, ly - (BAR - 6))
    return j and self:d(j)
  end

  function V:mousepressed(x, y, button)
    if button ~= 1 then return end
    self.keys = false
    local lx, ly = local_xy(x, y)
    if self.choose then
      local b = self.choose.box
      local k = b and ly >= b.y and ly < b.y + b.size and math.floor((lx - b.x) / b.size) + 1
      local m = k and self.choose.moves[k]
      if m then return self:apply(m) end
      self.choose, self.sel = nil, nil
      return
    end
    for _, h in ipairs(self.hits or {}) do
      if lx >= h[1] and lx < h[1] + h[3] and ly >= h[2] and ly < h[2] + h[4] then return h[5]() end
    end
    local i = cell(self, x, y)
    if not i then
      self.sel = nil
      return
    end
    local before = self.sel
    if self:try(i) and self.sel and self.sel ~= before then
      self.drag = { i = i, moved = false }
    elseif self.sel == i then
      self.drag = { i = i, moved = false }
    end
  end

  function V:mousemoved(_, _, _, e)
    self.keys = false
    if self.drag and e.down then self.drag.moved = true end
  end

  function V:mousereleased(x, y)
    local d = self.drag
    self.drag = nil
    if not d or not d.moved then return end
    local i = cell(self, x, y)
    if i and i ~= d.i then
      local m = G.pick(self.s, i, d.i)
      if type(m) == "table" and m.choose then
        self.choose = { moves = m.choose, at = 1 }
        return
      end
      local legal = m ~= nil and type(m) ~= "table" and G.legal(G, self.s, m) or nil
      if legal then return self:apply(legal, true) end
    end
  end

  local steps <const> = {
    left = { -1, 0 },
    right = { 1, 0 },
    up = { 0, -1 },
    down = { 0, 1 },
    h = { -1, 0 },
    l = { 1, 0 },
    k = { 0, -1 },
    j = { 0, 1 },
  }

  function V:pickkey(k)
    local c = self.choose
    local n = tonumber(k) or (G.choose_keys and G.choose_keys[k])
    if n and c.moves[n] then return self:apply(c.moves[n]) end
    if k == "left" or k == "h" then c.at = math.max(1, c.at - 1) end
    if k == "right" or k == "l" then c.at = math.min(#c.moves, c.at + 1) end
    if k == "enter" or k == "space" then return self:apply(c.moves[c.at]) end
    if k == "escape" then
      self.choose, self.sel = nil, nil
    end
  end

  function V:keypressed(k)
    if k == "cmd+n" or k == "cmd+r" then
      self:new()
      return true
    end
    if self.choose then
      self:pickkey(k)
      return true
    end
    if self.result and (k == "enter" or k == "space") then
      self:new()
      return true
    end
    local d = steps[k]
    if d then
      self.keys = true
      local col, row = B:pos(self.cursor)
      col = math.max(1, math.min(B.cols, col + d[1]))
      row = G.fall and 1 or math.max(1, math.min(B.rows, row + d[2]))
      self.cursor = B:index(col, row)
      return true
    end
    if k == "enter" or k == "space" then
      self.keys = true
      return self:try(self:d(self.cursor)) or true
    end
    local n = tonumber(k)
    if n and n >= 1 then
      self.keys = true
      local i = G.digit and G.digit(n, B) or (total <= 9 and n)
      if i and i <= total then
        self.cursor = i
        self:try(self:d(i))
      end
      return true
    end
    if k == "cmd+z" or k == "u" then
      self:undo()
      return true
    end
    if k == "?" or k == "shift+/" then
      self:hinted()
      return true
    end
    if k == "escape" then
      if self.sel or self.drag then
        self.sel, self.drag = nil, nil
      else
        zwei.pop()
      end
      return true
    end
    return false
  end

  local function choose(name, values, labels)
    local cur = opt(name)
    local items = {}
    for _, v in ipairs(values) do
      items[#items + 1] = {
        labels and labels[v] or zwei.str.title(v),
        checked = v == cur,
        run = function() zwei.option.set(key .. name, v) end,
      }
    end
    return items
  end

  function V:menu()
    local levels, looks = {}, {}
    for k in pairs(G.levels) do
      levels[#levels + 1] = k
    end
    local order = { easy = 1, medium = 2, hard = 3 }
    table.sort(levels, function(a, b) return (order[a] or 9) < (order[b] or 9) end)
    for k in pairs(G.looks) do
      looks[#looks + 1] = k
    end
    table.sort(looks)
    local menu = {
      {
        self.result and "Play Again" or "New Game",
        icon = "symbol:arrow.counterclockwise",
        key = "cmd+n",
        run = function() self:new() end,
      },
      {
        "Undo Move",
        icon = "symbol:arrow.uturn.backward",
        key = "cmd+z",
        disabled = #self.history == 0,
        run = function() self:undo() end,
      },
      {
        "Show Hint",
        icon = "symbol:lightbulb",
        key = "?",
        disabled = not self:mine() or self.result ~= nil,
        run = function() self:hinted() end,
      },
      "-",
      {
        "Two Players",
        icon = "symbol:person.2",
        checked = self.two or false,
        run = function()
          local mode = self.two and "computer" or "friend"
          if self.opponent then
            self.opponent = mode
          else
            zwei.option.set(key .. "opponent", mode)
          end
          self:cancel()
          session.pause(G, self)
          self:load { opponent = self.opponent }
        end,
      },
      { "Difficulty", icon = "symbol:dial.medium", items = choose("difficulty", levels) },
      { G.first or "First Move", icon = "symbol:flag", items = choose("first", firsts) },
      { "Look", icon = "symbol:paintpalette", items = choose("look", looks) },
      "-",
      {
        "Sounds",
        icon = "symbol:speaker.wave.2",
        checked = zwei.opt.games.sound,
        run = function() zwei.option.set("games.sound", not zwei.opt.games.sound) end,
      },
      {
        "Highlight Last Move",
        icon = "symbol:square.dashed",
        checked = zwei.opt.games.last_move,
        run = function() zwei.option.set("games.last_move", not zwei.opt.games.last_move) end,
      },
      { "Game Settings…", icon = "symbol:gearshape", run = function() zwei.settings.open("games") end },
      {
        "Reset Score",
        icon = "symbol:trash",
        run = function()
          local mode = self.two and "two-player" or "computer"
          if not zwei.confirm("Reset " .. G.title .. " " .. mode .. " scores?", { danger = true, ok = "Reset" }) then
            return
          end
          session.reset(G, self)
        end,
      },
    }
    if G.actions then
      menu[#menu + 1] = "-"
      for _, action in ipairs(G.actions(self.s, self.log)) do
        menu[#menu + 1] = action
      end
    end
    return menu
  end

  return V
end
