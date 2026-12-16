local GAMES <const> = {
  {
    "tictactoe",
    "Tic-Tac-Toe",
    "symbol:number",
    guide = "Make three in a row. Use **1–9** in reading order to mark a square.",
    looks = { "glass", "candy", "ink" },
  },
  {
    "connect4",
    "Connect Four",
    "symbol:circle.grid.3x3.fill",
    guide = "Make four in a row. Use **1–7** to drop a disc in a column, or move with ← and → and press Return.",
    looks = { "glass", "classic", "mono" },
  },
  {
    "chess",
    "Chess",
    "symbol:crown",
    guide = "Select a piece, then its destination. Drag to move. Promote with **Q**, **R**, **B** or **N**. Use ⌘K to copy moves or the position as FEN.",
    looks = { "glass", "night", "slate", "wood" },
    firsts = { "white", "black", "alternate" },
    first = "Play As",
  },
}
local LEVELS <const> = { "easy", "medium", "hard" }

local options, commands =
  {
    { "sound", true, group = "General" },
    { "resume", true, title = "Resume Unfinished Games", group = "General" },
    { "last_move", true, title = "Highlight Last Move", group = "General" },
    { "scale", 1, title = "Board Size", type = "number", min = 0.75, max = 1.5, step = 0.05, unit = "×", group = "General" },
  }, {}

local function play(id, opponent)
  local rules = require("zwei.builtin.games." .. id)
  rules.resume = true
  zwei.game.play(rules, opponent and { opponent = opponent })
end

local function settings() zwei.settings.open("games") end

local function details(g)
  local id = g[1]
  local session = require "zwei.game.session"
  local rules = package.loaded["zwei.builtin.games." .. id]
  local score, best = session.tally(rules or { id = id }, false)
  local two = zwei.option.get("games." .. id .. ".opponent") == "friend"
  local saved = session.saved(rules, two)
  local other = session.saved(rules, not two)
  local function mode(friend)
    return friend and "Two players"
      or "Computer · " .. zwei.str.title(zwei.option.get("games." .. id .. ".difficulty") or "medium")
  end
  local summary = mode(two)
  if saved then
    summary = summary .. " · Resume after " .. #saved.history .. (#saved.history == 1 and " move" or " moves")
  end
  local body = { g.guide, "**Computer**  \n" .. (score or "No games completed") }
  if best and best > 0 then body[#body] = body[#body] .. " · Best streak " .. best end
  if rules then body[#body + 1] = "**Two players this session**  \n" .. session.tally(rules, true) end
  if other then body[#body + 1] = "Also in progress · " .. mode(not two) end
  body[#body + 1] = "↑ ↓ ← → Move · ↩ Choose · ? Hint · ⌘Z Undo · ⌘N New game"
  return summary,
    saved and "Resume" or "Play",
    zwei.preview.markdown(table.concat(body, "\n\n"), { title = g[2], icon = g[3] })
end

local function actions(g)
  return {
    {
      "Play Against Computer",
      icon = "symbol:desktopcomputer",
      key = "cmd+enter",
      run = function() play(g[1], "computer") end,
    },
    {
      "Play with a Friend",
      icon = "symbol:person.2",
      key = "shift+cmd+enter",
      run = function() play(g[1], "friend") end,
    },
    { "Game Settings…", icon = "symbol:gearshape", run = settings },
  }
end

local function gallery()
  local out = {}
  for i, g in ipairs(GAMES) do
    local summary, action, preview = details(g)
    out[i] = {
      id = g[1],
      title = g[2],
      subtitle = summary,
      icon = g[3],
      keywords = { g[1], "computer", "friend", "two players" },
      action = action,
      actions = actions(g),
      preview = preview,
      run = function() play(g[1]) end,
    }
  end
  return out
end

commands[1] = {
  "Play a Game",
  icon = "symbol:gamecontroller",
  alias = "games",
  keywords = { "scores", "board games", "two players" },
  view = { title = "Play a Game", placeholder = "Find a game", source = "games.play", icon = "symbol:gamecontroller" },
}

for _, g in ipairs(GAMES) do
  local id, title = g[1], g[2]
  local firsts = g.firsts or { "you", "computer", "alternate" }
  options[#options + 1] = {
    id .. ".opponent",
    "computer",
    choices = { "computer", "friend" },
    title = "Opponent",
    group = title,
  }
  options[#options + 1] = { id .. ".difficulty", "medium", choices = LEVELS, title = "Difficulty", group = title }
  options[#options + 1] =
    { id .. ".first", firsts[1], choices = firsts, title = g.first or "First Move", group = title }
  options[#options + 1] = { id .. ".look", g.looks[1], choices = g.looks, title = "Look", group = title }
  commands[#commands + 1] = {
    title,
    icon = g[3],
    keywords = { "game", "play", id },
    actions = actions(g),
    preview = function()
      local _, _, preview = details(g)
      return preview
    end,
    run = function() play(id) end,
  }
end

return {
  name = "games",
  title = "Games",
  icon = "symbol:gamecontroller",
  order = 90,
  summary = "Play against the computer or a friend, resume a board and check your scores",
  needs = { "host" },
  options = options,
  commands = commands,
  sources = { { name = "games.play", root = false, frecency = false, items = gallery } },
}
