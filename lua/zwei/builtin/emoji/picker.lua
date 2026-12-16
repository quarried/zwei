local M = {}
local SOURCE <const> = "emoji.picker"
local function store() return zwei.store("emoji", { recent = {}, favorites = {} }) end

local common <const> = {
  { "😂", "Face With Tears of Joy", "lol laugh laughing funny haha cry" },
  { "❤️", "Red Heart", "love heart like" },
  { "👍", "Thumbs Up", "thumbsup yes like approve good ok +1", true },
  { "🎉", "Party Popper", "tada celebrate congratulations birthday" },
  { "🙏", "Folded Hands", "please thank you thanks pray high five", true },
  { "😊", "Smiling Face", "smile blush happy" },
  { "😭", "Loudly Crying Face", "sob tears sad crying" },
  { "🔥", "Fire", "hot lit flame" },
  { "👋", "Waving Hand", "wave hello goodbye hi", true },
  { "✅", "Check Mark", "done tick complete yes green" },
  { "🚀", "Rocket", "launch ship space" },
  { "✨", "Sparkles", "magic stars shine" },
  { "👀", "Eyes", "look see watch" },
  { "💯", "Hundred Points", "100 perfect score" },
  { "👏", "Clapping Hands", "applause clap bravo", true },
  { "🤔", "Thinking Face", "hmm think wonder" },
  { "😍", "Heart Eyes", "love crush" },
  { "😅", "Grinning Face With Sweat", "phew relief nervous" },
  { "🤣", "Rolling on the Floor Laughing", "rofl lol lmao" },
  { "😎", "Smiling Face With Sunglasses", "cool shades" },
  { "🙌", "Raising Hands", "hooray celebrate praise", true },
  { "😀", "Grinning Face", "grin happy" },
  { "🤗", "Hugging Face", "hug hugs" },
  { "😘", "Face Blowing a Kiss", "kiss love" },
  { "😢", "Crying Face", "tear sad cry" },
  { "🥹", "Face Holding Back Tears", "moved emotional happy" },
  { "🥲", "Smiling Face With Tear", "bittersweet" },
  { "😬", "Grimacing Face", "awkward grimace" },
  { "😱", "Screaming Face", "shock scared scream" },
  { "😡", "Angry Face", "mad rage angry" },
  { "🤯", "Exploding Head", "mind blown" },
  { "😴", "Sleeping Face", "sleep tired zzz" },
  { "🤦", "Facepalm", "oops smh", true },
  { "🤷", "Shrug", "idk dunno whatever", true },
  { "😇", "Smiling Face With Halo", "angel innocent" },
  { "💀", "Skull", "dead dying" },
  { "💔", "Broken Heart", "heartbreak" },
  { "❤️‍🔥", "Heart on Fire", "passion love" },
  { "❤️‍🩹", "Mending Heart", "healing love" },
  { "💕", "Two Hearts", "love" },
  { "👎", "Thumbs Down", "thumbsdown no dislike -1", true },
  { "👌", "OK Hand", "okay perfect", true },
  { "✌️", "Victory Hand", "peace", true },
  { "🤞", "Crossed Fingers", "luck hope fingers crossed", true },
  { "🤝", "Handshake", "deal agree", true },
  { "💪", "Flexed Biceps", "strong muscle gym", true },
  { "👊", "Fist Bump", "punch", true },
  { "🫶", "Heart Hands", "love", true },
  { "⭐", "Star", "favorite" },
  { "❌", "Cross Mark", "wrong cancel no error x" },
  { "⚠️", "Warning", "danger alert caution" },
  { "🔴", "Red Circle", "stop status" },
  { "🟢", "Green Circle", "go status" },
  { "💡", "Light Bulb", "idea tip" },
  { "🐛", "Bug", "debug problem" },
  { "🐱", "Cat Face", "kitten kitty" },
  { "🐶", "Dog Face", "puppy" },
  { "🐾", "Paw Prints", "pet animal" },
  { "☕", "Coffee", "cafe tea mug hot beverage" },
  { "🍕", "Pizza", "slice food" },
  { "🍻", "Clinking Beer Mugs", "cheers drinks" },
  { "🎂", "Birthday Cake", "party" },
  { "🏳️‍🌈", "Rainbow Flag", "pride lgbtq" },
  { "🏳️‍⚧️", "Transgender Flag", "pride trans" },
  { "🏴‍☠️", "Pirate Flag", "skull crossbones" },
  { "🇺🇸", "United States Flag", "usa us america" },
  { "🇬🇧", "United Kingdom Flag", "uk gb britain" },
}

local short <const> = {
  ["❤️"] = "heart",
  ["😊"] = "smile",
  ["😂"] = "joy",
  ["👍"] = "thumbsup",
  ["👎"] = "thumbsdown",
  ["👋"] = "wave",
  ["🙏"] = "pray",
  ["🎉"] = "tada",
  ["✅"] = "check",
  ["😭"] = "sob",
}

local function catalog()
  local out, seen = {}, {}
  local function add(base, name, words, tone)
    if seen[base] then return end
    seen[base] = true
    out[#out + 1] = { base = base, title = name, words = words, tone = tone }
  end
  for _, row in ipairs(common) do
    add(table.unpack(row))
  end
  for _, role in ipairs {
    { "💻", "Technologist", "coder developer programmer" },
    { "⚕️", "Health Worker", "doctor nurse" },
    { "🔬", "Scientist", "research" },
    { "🍳", "Cook", "chef" },
    { "🚀", "Astronaut", "space" },
    { "🎨", "Artist", "painter" },
    { "🎓", "Student", "school graduate" },
    { "🏫", "Teacher", "school" },
    { "🔧", "Mechanic", "repair" },
    { "💼", "Office Worker", "business" },
    { "🎤", "Singer", "music" },
    { "🚒", "Firefighter", "rescue" },
    { "✈️", "Pilot", "plane" },
    { "🌾", "Farmer", "garden" },
  } do
    for _, face in ipairs { { "🧑", "" }, { "👩", "Woman " }, { "👨", "Man " } } do
      add(face[1] .. "‍" .. role[1], face[2] .. role[2], role[3], true)
    end
  end
  if not zwei.headless then
    local data = zwei._task.call(function(done) _zwei_native.host_async("emoji.list", {}, done) end)
    for base, tone, name, words in (data or ""):gmatch("([^\t\n]+)\t([01])\t([^\t\n]+)\t?([^\n]*)\n") do
      add(base, name, words, tone == "1")
    end
  end
  return out
end

local function glyph(base, tone)
  if not tone or tone <= 1 then return base end
  local rest = utf8.offset(base, 2)
  return base:sub(1, rest - 1) .. utf8.char(0x1F3F9 + tone) .. base:sub(rest):gsub("^️", "")
end

local function refresh() zwei.refresh(SOURCE) end

function M.trim()
  local st = store()
  local limit = math.floor(zwei.opt.emoji.recent)
  if #st.recent <= limit then return end
  st.recent = { table.unpack(st.recent, 1, limit) }
end

function M.clear()
  if not zwei.confirm("Clear recent emoji?", { ok = "Clear", danger = true }) then return end
  store().recent = {}
  refresh()
end

function M.tone(tones)
  local rows = {}
  for i, name in ipairs(tones) do
    local icon = "emoji:" .. glyph("👋", i)
    local sample = glyph("👍", i) .. "  " .. glyph("🧑‍💻", i) .. "  " .. glyph("🙌", i)
    rows[i] = {
      title = name,
      icon = icon,
      subtitle = sample,
      action = "Set Skin Tone",
      preview = { title = name, image = icon, subtitle = sample },
      badge = name == zwei.opt.emoji.tone and "Current" or nil,
    }
  end
  local row = zwei.pick(rows, { title = "Skin Tone", placeholder = "Choose a default skin tone" })
  if row then zwei.option.set("emoji.tone", row.title) end
end

local function favorite(item)
  local list = store().favorites
  local i = zwei.tbl.index(list, item.base)
  if i then
    table.remove(list, i)
  else
    table.insert(list, 1, item.base)
  end
  store().favorites = list
  zwei.toast(i and "Removed from favorite emoji" or "Added to favorite emoji")
  refresh()
end

function M.use(item, paste, tone)
  if paste == nil then paste = zwei.opt.emoji.action == "Paste" end
  local text = tone and glyph(item.base, tone) or item.text
  if not zwei.clip.copy(text, { paste = paste, icon = "emoji:" .. text, toast = "emoji" }) then
    zwei.fail(paste and "Couldn’t paste. Use ⌘C to copy the emoji." or "Couldn’t copy the emoji")
  end
  local limit = math.floor(zwei.opt.emoji.recent)
  if limit == 0 then return end
  local st = store()
  if st.recent[1] == item.base then return end
  local recent = { item.base }
  for _, base in ipairs(st.recent) do
    if base ~= item.base and #recent < limit then recent[#recent + 1] = base end
  end
  st.recent = recent
  refresh()
end

function M.preview(item)
  local codes = {}
  for _, code in utf8.codes(item.text) do
    codes[#codes + 1] = ("U+%04X"):format(code)
  end
  return { title = item.title, subtitle = table.concat(codes, " "), image = item.icon }
end

local function actions(tones, star, modified)
  local out = {
    { "Copy Emoji", icon = "symbol:doc.on.doc", key = "cmd+c", run = function(it) M.use(it, false) end },
    { "Paste Emoji", icon = "symbol:doc.on.clipboard", key = "cmd+enter", run = function(it) M.use(it, true) end },
    {
      star and "Remove from Favorite Emoji" or "Add to Favorite Emoji",
      icon = "symbol:star",
      key = "cmd+f",
      keep_open = true,
      run = favorite,
    },
  }
  if modified then
    local choices = {}
    for i, name in ipairs(tones) do
      choices[i] = { name, icon = "emoji:" .. glyph("👋", i), run = function(it) M.use(it, nil, i) end }
    end
    out[#out + 1] = { "Use Skin Tone", icon = "symbol:hand.raised", items = choices }
  end
  return out
end

local all
function M.items(tones)
  if not all then all = catalog() end
  local tone = zwei.tbl.index(tones, zwei.opt.emoji.tone)
  local out, by, st = {}, {}, store()
  local action = zwei.opt.emoji.action
  local menus = { actions(tones), actions(tones, false, true), actions(tones, true), actions(tones, true, true) }
  for _, v in ipairs(all) do
    local value = glyph(v.base, v.tone and tone)
    local code = short[v.base]
    by[v.base] = {
      title = v.title,
      alias = code and { code, code .. ":" } or nil,
      id = "emoji:" .. v.base,
      base = v.base,
      text = value,
      icon = "emoji:" .. value,
      keywords = { v.words, v.base, ":" .. zwei.str.slug(v.title):gsub("-", "_") .. ":" },
      action = action,
      actions = menus[v.tone and 2 or 1],
    }
  end
  local function append(base, section)
    local row = by[base]
    if not row then return end
    if section == "Favorites" then row.actions = row.actions == menus[2] and menus[4] or menus[3] end
    row.section = section
    by[base] = nil
    out[#out + 1] = row
  end
  for _, base in ipairs(st.favorites) do
    append(base, "Favorites")
  end
  for i = 1, math.min(#st.recent, zwei.opt.emoji.recent) do
    append(st.recent[i], "Recent")
  end
  for _, v in ipairs(all) do
    append(v.base, "Emoji")
  end
  return out
end

return M
