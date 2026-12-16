local nl = zwei.nl
local opt = nl.opt
local N <const> = _zwei_native

local agenda <const> = require "zwei.builtin.agenda.day"
local draft <const> = require "zwei.builtin.agenda.draft"
local recipient <const> = require "zwei.builtin.nl.recipient"

local TASK_ICON <const> = {
  reminders = "bundle:com.apple.reminders",
  todoist = "bundle:com.todoist.mac.Todoist",
  things = "bundle:com.culturedcode.ThingsMac",
}

local function taskapp() return draft.provider(false) end
local function calapp() return draft.provider(true) end

local function read_tasks(S, m)
  local app = m.text:lower():find("reminder", 1, true) and "reminders" or taskapp()
  local date = S.d and os.date("%Y-%m-%d", S.d.t)
  local source, params = "reminders", { date = S.d and S.d.t }
  if app == "todoist" then
    source, params = "tasks", { filter = date and ("due on: " .. date) or "all" }
  elseif app == "things" then
    source, params = "todos", { list = "anytime", date = S.d and S.d.t }
  end
  return { app = app, source = source, params = params }
end

local function problem(S, text)
  S.problem = text
  return true
end

local function writing(S, m)
  local event = m.spec.id == "event"
  if event and not S.title then S.title = "" end
  local title, d = S.title or S.task, S.when
  local text = table.concat(nl.tokens(m.text), " ")
  if
    text:match("^reminders ")
    or text:match("^tasks ")
    or text:match("^todos ")
    or text:match("^to%-dos ")
    or text:match("^events ")
    or text:match("^meetings ")
  then
    return false
  end
  local verb, rest = text:match("^(%S+) (.+)$")
  if event and verb == "date" and title:lower() == "date" then return false end
  if verb == "calendar" or verb == "schedule" then
    local period = rest:gsub("^events ", ""):gsub("^meetings ", ""):gsub("^for ", "")
    if verb == "calendar" then period = period:gsub("^event ", ""):gsub("^meeting ", "") end
    if agenda.parse(period) or verb == "calendar" and rest:find("^for ") then return false end
  elseif
    (verb == "reminder" or verb == "task" or verb == "todo" or verb == "to-do")
    and nl.date(rest:gsub("^for ", ""), { native = false })
  then
    return false
  end
  if not d and not event then
    local date = nl.date(title, { native = false })
    if date then
      S.task, S.when, title, d = "", date, "", date
    end
  end
  if event and verb == "add" then
    local cut = title:lower():find(" to my calendar$") or title:lower():find(" to calendar$")
    if cut then
      title = title:sub(1, cut - 1)
      S.title = title
    end
  end
  local l = title:lower()
  if
    not draft.supports(event and calapp() or taskapp(), d)
    or l:find("%f[%a]every%f[%A]")
    or l:find("%f[%a]each%f[%A]")
  then
    return problem(S, "Set repeating dates in " .. draft.name(event and calapp() or taskapp()))
  end
  if nl._date_fragment(l, d ~= nil) or l:match(" to$") and d then
    return problem(S, "Check the date, time or time zone")
  end
  if d and d.finish and (not event or S.length) then return problem(S, "Use one start and end time") end
  if S.length and (not d.time or S.length <= 0) then return problem(S, "Include a start time and positive duration") end
  return true
end

local function review(S, m)
  if S.problem then
    local edit = zwei.ask(S.problem, { title = "Edit Request", default = m.text, ok = "Preview", verbatim = true })
    if edit then zwei.query(edit) end
    return false
  end
  return draft.edit(m.plan, S.when)
end

local function write_plan(S, m)
  if S.problem then return { query = m.text } end
  return draft.plan(S.title and calapp() or taskapp(), S.title or S.task, S.when, S.length, S.location)
end

local function date_actions(S) return agenda.actions(S.d, true) end

local function names(list)
  local out = {}
  for i, a in ipairs(list or {}) do
    out[i] = a.name
  end
  return out
end

local function quit_all(keep)
  local skip = { ["Zwei"] = true, ["Finder"] = true }
  for _, n in ipairs(keep) do
    skip[n] = true
  end
  local failed = {}
  for _, a in ipairs(zwei.app.running()) do
    if a.regular ~= false and not skip[a.name] and not a:quit() then failed[#failed + 1] = a.name end
  end
  if #failed > 0 then zwei.fail("Could not quit " .. table.concat(failed, ", ")) end
end

local function appop(op)
  return function(_, m)
    local running = op ~= "open" and zwei.app.running()
    local failed = {}
    for _, a in ipairs(m.plan.apps) do
      if op == "open" then
        local opened, err = zwei.app.open(a.path or a.id or a.name)
        if not opened then failed[#failed + 1] = err or a.name end
      else
        for _, r in ipairs(running) do
          if (a.path and r.path == a.path or not a.path and a.id and r.id == a.id) and not r[op](r) then
            failed[#failed + 1] = a.name
          end
        end
      end
    end
    if #failed > 0 then zwei.fail("Could not " .. op .. " " .. table.concat(failed, ", ")) end
  end
end

local translate <const> = require "zwei.builtin.nl.translate"

local function lookup(word) return zwei.open("dict://" .. zwei.url.encode(word)) end

local function dictionary(word) return { dictionary = word, title = word, icon = "symbol:book" } end

local function word_actions(word)
  return {
    { "Copy", key = "cmd+c", icon = "symbol:doc.on.doc", run = function() zwei.clip.copy(word) end },
    {
      "Copy Definition",
      key = "cmd+shift+c",
      icon = "symbol:book",
      run = function() return require("zwei.builtin.text.dictionary").copy(word) end,
    },
    { "Speak", icon = "symbol:speaker.wave.2", run = function() zwei.audio.say(word) end },
    { "Translate…", icon = "symbol:character.bubble", run = function() translate.choose(word) end },
  }
end

local clock <const> = require "zwei.builtin.worldclock.clock"
local SPAN <const> = {
  days = 86400,
  day = 86400,
  weeks = 604800,
  week = 604800,
  hours = 3600,
  hour = 3600,
  minutes = 60,
  mins = 60,
  months = "month",
  month = "month",
}

local function num(x)
  if x ~= x or math.abs(x) == math.huge then return "∞" end
  if math.abs(x) < 1e15 and x == math.floor(x) then return string.format("%d", x) end
  return (string.format("%.6f", x):gsub("0+$", ""):gsub("%.$", ""))
end

local function copied(_, m) zwei.clip.copy(m.plan.copy) end

local function long(t) return zwei.time.stamp(t, "long") end

local function noon(t)
  local x = os.date("*t", t)
  x.hour, x.min, x.sec, x.isdst = 12, 0, 0, nil
  return os.time(x)
end

local function away(t)
  local n = math.floor((noon(t) - noon(os.time())) / 86400 + 0.5)
  if n == 0 then return "Today" end
  if n == 1 then return "Tomorrow" end
  if n == -1 then return "Yesterday" end
  return n > 0 and ("In " .. n .. " days") or (-n .. " days ago")
end

local function plural(n, unit)
  unit = unit:gsub("s$", ""):gsub("^min$", "minute")
  return num(n) .. " " .. unit .. (n == 1 and "" or "s")
end

local function span(S)
  local name = (S.unit or "days"):lower()
  local u, d, now = SPAN[name], S.d, os.time()
  if not S.unit and d.time then return zwei.time.fmt(math.abs(d.t - now), "long") end
  local n
  if name == "workdays" or name == "weekdays" then
    local start, finish = math.min(noon(now), noon(d.t)), math.max(noon(now), noon(d.t))
    local days = math.floor((finish - start) / 86400 + 0.5)
    local first = os.date("*t", start).wday
    n = (days // 7) * 5
    for i = 1, days % 7 do
      if (first + i - 2) % 7 < 5 then n = n + 1 end
    end
  elseif u == "month" then
    local a, b = os.date("*t", now), os.date("*t", d.t)
    n = (b.year - a.year) * 12 + (b.month - a.month) + (b.day - a.day) / 30.44
    n = math.floor(math.abs(n) * 10 + 0.5) / 10
  elseif u >= 86400 then
    n = math.abs(math.floor((noon(d.t) - noon(now)) / 86400 + 0.5)) * 86400 / u
    n = math.floor(n * 10 + 0.5) / 10
  else
    local at = d.t
    if not d.time then
      local x = os.date("*t", at)
      x.hour, x.min, x.sec, x.isdst = 0, 0, 0, nil
      at = os.time(x)
    end
    n = math.abs(at - now) / u
    n = u == 60 and math.floor(n + 0.5) or math.floor(n * 10 + 0.5) / 10
  end
  return plural(n, name)
end

local intents = {
  {
    "{d:date}",
    "what (day|date) (is it|will it be) {d:date}",
    "what date is {d:date}",
    "(what is|what's) the date {d:date}",
    "date [on] {d:date}",
    "{d:date} date",
    "[(current|local)] (date|time|date and time)",
    "(what is|what's|whats) [the] [current] (date|time)",
    "what (day|date|time) is it [today]",
    "[(what is|what's|whats)] today's date",
    id = "date",
    icon = function(S) return S.clock and "symbol:clock" or "symbol:calendar" end,
    score = -10,
    badge = "Date",
    check = function(S, m)
      if m.text:lower():match("^date night ") then return false end
      if not S.d then
        local text = m.text:lower()
        S.clock = text:find("time", 1, true) ~= nil
        S.both = S.clock and text:find("date", 1, true) ~= nil
        S.d = nl.date(S.clock and "now" or "today", { native = false })
        S.current = true
      end
      return S.d
    end,
    title = function(S)
      if S.both then return nl.clock(S.d.t) .. " · " .. long(S.d.t) end
      if S.clock then return nl.clock(S.d.t) end
      if not S.d.time and not S.d.recur then return long(S.d.t) end
      return S.d.label
    end,
    action = "Open Agenda",
    keep_open = true,
    subtitle = function(S)
      local d = S.d
      if S.both then return "Local time" end
      if S.current then return S.clock and long(d.t) or "Today · " .. nl.clock(os.time()) end
      if not d.time and not d.recur then return away(d.t) .. " · Open Agenda" end
      return long(d.t) .. (d.time and " · " .. nl.clock(d.t) .. " · " .. zwei.time.ago(d.t) or " · " .. away(d.t))
    end,
    act = function(S) return { agenda = S.d.t } end,
    run = function(S) return agenda.open(S.d) end,
    actions = function(S) return agenda.actions(S.d) end,
  },

  {
    "[(show|list|view)] [me] [my] (agenda|calendar|events|meetings|appointments|schedule) [(events|meetings)] [for] {d:date}",
    "[show me] (what's|whats|what is) on [my] [(calendar|agenda|schedule)] [for] {d:date}",
    "(what's|whats|what is) on [my] (calendar|agenda|schedule)",
    "what (events|meetings|appointments) do i have {d:date}",
    "what am i doing {d:date}",
    "what do i have [on my (calendar|agenda|schedule)] {d:date}",
    "do i have [any] (events|meetings|appointments) {d:date}",
    "what does [my] (calendar|schedule|agenda) look like {d:date}",
    "{d:date} (events|meetings|agenda|appointments)",
    "{d:possessive} (events|meetings|agenda|appointments)",
    "calendar (event|meeting) [for] {d:date}",
    "calendar (events|meetings)",
    "[(show|list)] [my] [upcoming] (agenda|calendar|events|meetings|appointments)",
    "[(what is|what's|when is|when's|what time is|show)] [my] next (meeting|event|appointment)",
    "[(show|list)] [my] (calendar|agenda|events|meetings) [for] [the] next {days:number} days",
    id = "agenda",
    score = 18,
    badge = "Calendar",
    icon = "symbol:calendar",
    action = "Open Agenda",
    keep_open = true,
    check = function(S, m)
      if m.text:lower():match("^schedule event ") or nl.tokens(m.text)[1] == "appointment" then return false end
      if S.days then
        S.d = agenda.upcoming(S.days)
        if not S.d then return false end
      elseif S.d then
        S.d = agenda.period(m.raw.d, S.d)
      end
      S.upcoming = not S.d and m.text:lower():find("next ", 1, true)
      return not S.d or not S.d.recur
    end,
    title = function(S) return S.d and "Agenda · " .. S.d.label or S.upcoming and "Next Event" or "Upcoming Events" end,
    subtitle = function(S) return S.d and agenda.subtitle(S.d) or "Open Agenda" end,
    act = function(S) return { agenda = S.d and S.d.t or true } end,
    run = function(S)
      if S.d then return agenda.open(S.d) end
      zwei.push { title = "Agenda", items = function() return agenda.items(nil, S.upcoming) end }
      return false
    end,
    actions = function(S) return S.d and not S.d.days and agenda.actions(S.d) end,
  },

  {
    "[(show|list|view)] [me] [my] (tasks|reminders|todos|to-dos) [(due|for)] [{d:date}]",
    "what (tasks|reminders) [are] [due] {d:date}",
    "what (tasks|reminders) do i have [due] {d:date}",
    "{d:date} (tasks|reminders)",
    "{d:possessive} (tasks|reminders)",
    id = "tasks",
    score = 18,
    icon = "symbol:checklist",
    action = "Show Tasks",
    keep_open = true,
    check = function(S) return not S.d or not S.d.recur end,
    title = function(S, m) return draft.name(read_tasks(S, m).app) .. (S.d and " · " .. S.d.label or " · Open Tasks") end,
    act = read_tasks,
    run = function(S, m)
      local p = m.plan
      return zwei.kit.browse(p.app, p.source, p.params, { title = m.title })
    end,
  },

  {
    "remind me (to|that|about) {task} [{when:appointment}]",
    "remind me {when:appointment} (to|that|about) {task}",
    "{when:appointment} remind me (to|that|about) {task}",
    "(set|add|create) [a] reminder [for] {when:appointment} (to|that|about) {task}",
    "(set|add|create) [a] reminder (to|that|about) {task} [{when:appointment}]",
    "(todo|to-do|task|reminder) {when:appointment} {task}",
    "(todo|to-do|task|reminder) {task} [{when:appointment}]",
    "(add|new|create) (task|todo|to-do|reminder) [to] {task} [{when:appointment}]",
    "add {task} to [my] (todo|todos|todo list|tasks|reminders|list) [{when:appointment}]",
    "(dont|don't) (forget|let me forget) [to] {task} [{when:appointment}]",
    id = "task",
    score = 8,
    action = "Review",
    check = writing,
    title = function(S, m)
      return S.problem and m.text
        or (S.task ~= "" and S.task or "New Reminder") .. (S.when and " · " .. S.when.label or "")
    end,
    subtitle = function(S)
      return S.problem or "New task in " .. draft.name(taskapp()) .. (S.when and S.when.zone or "")
    end,
    icon = function() return TASK_ICON[taskapp()] end,
    act = write_plan,
    run = review,
  },

  {
    "(schedule|book|event|calendar|meeting) {title} [for] {when:appointment} [for {length:duration}] [at {location:venue}]",
    "(schedule|book) [a] {length:eventlength} {title} [for] {when:appointment}",
    "(add|new|create) [an] [a] [calendar] event [(called|named|for)] {title} [for] {when:appointment} [for {length:duration}] [at {location:venue}]",
    "(add|new|create) [an] [a] [calendar] event [for] {when:appointment}",
    "add {title} to [my] calendar [for] {when:appointment} [for {length:duration}]",
    "[add] {title:eventish} [for] {when:appointment} [for {length:duration}] [at {location:venue}]",
    id = "event",
    score = 4,
    check = writing,
    action = "Review",
    title = function(S, m)
      if S.problem then return m.text end
      local d = S.when
      local when = d.time
          and not d.finish
          and not d.recur
          and nl.label { t = d.t, time = true, finish = d.t + (S.length or 3600) }
        or d.label
      return (S.title == "" and "New Event" or S.title) .. " · " .. when
    end,
    subtitle = function(S)
      if S.problem then return S.problem end
      local duration = S.when.recur and S.when.time and " · " .. zwei.time.fmt(S.length or 3600, "long") or ""
      return "New event in "
        .. draft.name(calapp())
        .. (not S.when.time and " · All day" or duration)
        .. (S.when.zone or "")
        .. (S.location and " · " .. S.location or "")
    end,
    icon = function()
      return calapp() == "fantastical" and "bundle:com.flexibits.fantastical2.mac" or "bundle:com.apple.iCal"
    end,
    act = write_plan,
    run = review,
  },

  {
    "(email|mail|e-mail|write to) {to:contact} (about|re|regarding|subject) {subject}",
    "(email|mail|e-mail|write to) {to:recipient} {subject}",
    "(email|mail|e-mail|write to) {to:contact} (saying|that) {body}",
    "(email|mail|e-mail|write to) {to:contact}",
    "(write|send) [an] email to {to:contact} [(about|re|regarding|subject) {subject}]",
    "(write|send) [an] email to {to:contact} (saying|that) {body}",
    id = "email",
    score = 6,
    check = recipient.parse,
    action = "Draft",
    title = function(S)
      return "Email "
        .. S.to
        .. (S.subject and (" · " .. S.subject) or "")
        .. (S.body and (" · “" .. S.body .. "”") or "")
    end,
    subtitle = "Opens a draft in Mail · never sends",
    icon = "bundle:com.apple.mail",
    act = function(S)
      return { kit = "mail", action = "compose", params = { to = S.to, subject = S.subject, body = S.body } }
    end,
    run = recipient.draft,
  },

  {
    "(message|text|imessage|msg|sms|tell) {to:contact} [(that|saying) {text}]",
    "(message|text|imessage|msg|sms|tell) {to:recipient} {text}",
    "send [a] (message|text|sms) to {to:contact} [(saying|that) {text}]",
    id = "message",
    score = 6,
    check = recipient.parse,
    action = "Draft",
    title = function(S) return "Message " .. S.to .. (S.text and (" · “" .. S.text .. "”") or "") end,
    subtitle = "Opens a draft in Messages · never sends",
    icon = "bundle:com.apple.MobileSMS",
    act = function(S) return { kit = "messages", action = "compose", params = { to = S.to, text = S.text } } end,
    run = recipient.draft,
  },

  {
    "(open|launch|start|run) {apps:apps}",
    id = "open",
    score = -20,
    title = function(S) return "Open " .. nl.fmt(S.apps) end,
    icon = function(S) return "app:" .. (S.apps[1].path or "") end,
    act = function(S) return { op = "open", apps = S.apps, names = names(S.apps) } end,
    run = appop("open"),
  },
  {
    "(quit|close|exit|kill) {apps:apps}",
    id = "quit",
    later = true,
    title = function(S) return "Quit " .. nl.fmt(S.apps) end,
    icon = "symbol:xmark.circle",
    act = function(S) return { op = "quit", apps = S.apps, names = names(S.apps) } end,
    run = appop("quit"),
  },
  {
    "(quit|close) (all|everything) [apps] (but|except|apart from|other than|besides) {keep:apps}",
    "(quit|close) (all|everything) [apps]",
    "(quit|close) (everything|all apps)",
    id = "quit_all",
    later = true,
    title = function(S) return S.keep and ("Quit All Apps Except " .. nl.fmt(S.keep)) or "Quit All Apps" end,
    icon = "symbol:xmark.rectangle",
    act = function(S) return { op = "quit_all", keep = names(S.keep) } end,
    run = function(_, m)
      if
        not m.scheduled and not zwei.confirm(m.title .. "?", { ok = "Quit Apps", default = "cancel", danger = true })
      then
        return false
      end
      quit_all(m.plan.keep)
    end,
  },
  {
    "hide {apps:apps}",
    id = "hide",
    later = true,
    title = function(S) return "Hide " .. nl.fmt(S.apps) end,
    icon = "symbol:eye.slash",
    act = function(S) return { op = "hide", apps = S.apps, names = names(S.apps) } end,
    run = appop("hide"),
  },
  {
    "hide (all|everything|others|other apps) [(but|except) {keep:apps}]",
    id = "hide_others",
    title = function(S) return "Hide Others" .. (S.keep and (" · Keep " .. nl.fmt(S.keep)) or "") end,
    icon = "symbol:eye.slash",
    act = function(S) return { op = "hide_others", keep = names(S.keep) } end,
    run = function(_, m)
      local keep = {}
      for _, n in ipairs(m.plan.keep) do
        keep[n] = true
      end
      for _, a in ipairs(zwei.app.running()) do
        if not keep[a.name] and a.name ~= "Zwei" and not a.active then a:hide() end
      end
    end,
  },
  {
    "(switch to|focus|go to|bring up|show) {app}",
    id = "focus",
    score = -15,
    title = function(S) return "Switch to " .. S.app.name end,
    icon = function(S) return "app:" .. (S.app.path or "") end,
    act = function(S) return { op = "focus", apps = { S.app }, names = { S.app.name } } end,
    run = appop("open"),
  },

  translate.intent,

  {
    "(define|definition of|meaning of|look up) {what}",
    "what does {what} mean",
    "what (is|is the) (meaning|definition) of {what}",
    id = "define",
    package = "text",
    score = 10,
    icon = "symbol:book",
    action = "Look Up",
    title = "Define “{what}”",
    subtitle = "Open Dictionary",
    check = function(S) return #S.what <= 512 end,
    preview = function(S) return dictionary(S.what) end,
    run = function(S) return lookup(S.what) end,
    actions = function(S) return word_actions(S.what) end,
  },
  {
    "(spell|spelling of|how do you spell|how to spell|check spelling of) {what}",
    id = "spell",
    package = "text",
    icon = "symbol:textformat.abc",
    action = "Check Spelling",
    title = "Check Spelling of “{what}”",
    score = 10,
    check = function(S) return #S.what <= 256 end,
    run = function(S)
      local fix = nl.spell(S.what)
      local word = fix or S.what
      zwei.push {
        title = "Spelling",
        items = {
          {
            title = word,
            subtitle = fix and "Suggested spelling" or "No correction suggested",
            action = "Copy",
            icon = "symbol:textformat.abc",
            preview = dictionary(word),
            run = function() zwei.clip.copy(word) end,
            actions = word_actions(word),
          },
          {
            title = "Look Up in Dictionary",
            subtitle = word,
            icon = "symbol:book",
            preview = dictionary(word),
            run = function() lookup(word) end,
          },
        },
      }
      return false
    end,
  },

  {
    "{unit:word} (until|till|to|before|since) {d:date}",
    "how (many|long) [{unit:word}] (until|till|to|before|since) {d:date}",
    "how many business days (until|till|since) {d:date}",
    "business days (until|till|since) {d:date}",
    id = "until",
    score = 12,
    badge = "Date",
    icon = "symbol:calendar.badge.clock",
    check = function(S, m)
      if not S.unit and m.text:lower():find("business days ", 1, true) then S.unit = "workdays" end
      local unit = (S.unit or "days"):lower()
      if not SPAN[unit] and unit ~= "workdays" and unit ~= "weekdays" then return false end
      if m.text:lower():find("since", 1, true) then
        S.d = nl.date(m.raw.d, { past = true, native = false })
        if not S.d or S.d.time and S.d.t > os.time() or noon(S.d.t) > noon(os.time()) then return false end
      end
      return not S.d.recur
    end,
    title = function(S) return span(S) end,
    subtitle = function(S) return (S.d.t >= os.time() and "Until " or "Since ") .. S.d.label end,
    act = function(S) return { copy = span(S) } end,
    run = copied,
    actions = date_actions,
  },
  {
    "what [day|weekday] (is|was|will be|does) {d:date} [fall on]",
    "(which|what) (day|weekday) [of the week] (is|was) {d:date}",
    id = "weekday",
    score = 12,
    badge = "Date",
    icon = "symbol:calendar",
    check = function(S, m)
      if m.text:lower():find(" was ", 1, true) then S.d = nl.date(m.raw.d, { past = true, native = false }) end
      return S.d and not S.d.recur
    end,
    title = function(S) return os.date("%A", S.d.t) end,
    subtitle = function(S) return long(S.d.t) .. " · " .. away(S.d.t) end,
    act = function(S) return { copy = os.date("%A", S.d.t) } end,
    run = copied,
    actions = date_actions,
  },

  clock.intent {
    "[what] time [is it] (in|at) {place}",
    "what time is it (in|at) {place}",
    "(current|local) time (in|at) {place}",
    "what is the time in {place}",
    "whats the time in {place}",
    "time (diff|difference) [(to|with|in)] {place}",
    "time (diff|difference) [between] {place} (and|to) {place2}",
    id = "clock",
    score = 12,
  },
  clock.intent { "{place} time", id = "clock_short", score = 6 },
  clock.intent {
    "{t:walltime} [in] {place} [time] (in|to|into) {place2} [time]",
    "{t:walltime} [in] {place} time",
    "{t:walltime} in {place}",
    "{t:walltime} (to|into) {place2}",
    id = "clock_convert",
    score = 24,
  },

  {
    "[convert] {a:number} {u1:unit} (in|to|into|as) {u2:unit}",
    "[convert] {a:qty} (in|to|into|as) {u2:unit}",
    "(calculate|calc|compute|what is|whats) {expr:math}",
    "{expr:math}",
    "[what is] {x:pct} of {y:number}",
    "[what is] {x:number} percent of {y:number}",
    "what (percent|percentage) of {y:number} is {x:number}",
    "{x:number} is what (percent|percentage) of {y:number}",
    "{x:number} (as|in) [a] (percent|percentage) of {y:number}",
    "(sqrt|square root [of]) {x:number}",
    "cube root [of] {x:number}",
    id = "calc",
    show = false,
  },
}

nl.slot("recipient", function(l, orig)
  if l:sub(-1) == ":" then return orig:sub(1, -2) end
end, { max = 8, lazy = true })

nl.slot("appointment", function(l, orig, w, i, j)
  local d = nl.slots.date.parse(l, orig, w, i, j)
  if d or j <= i or not w[j]:match("^%a") then return d end
  local W = zwei.time.zone
  for k = j, math.max(i + 1, j - 2), -1 do
    local prev = w[k - 1]
    if prev:find("%d") or prev == "am" or prev == "pm" or prev == "noon" or prev == "midnight" then
      local ids = W.find(table.concat(w, " ", k, j))
      if #ids == 1 then
        local id, now = ids[1], os.time()
        local off = W.offset(id, now)
        if not off then return end
        local there = os.date("!*t", now + off)
        there.isdst = nil
        local phrase = table.concat(w, " ", i, k - 1)
        d = nl.date(phrase, { now = os.time(there), native = false, civil = true })
        if not d or not d.time or not d.civil then return end
        local times = W._resolve(id, d.t)
        if #times ~= 1 then return end
        if d.finish then
          local ends = W._resolve(id, d.finish)
          if #ends ~= 1 or ends[1] <= times[1] then return end
          d.finish = ends[1]
        end
        d.t, d.civil = times[1], nil
        d.label, d.zone = nl.label(d), " · Local time for " .. orig:gsub("^at ", "")
        return d
      end
    end
  end
end, { max = 12, fmt = function(d) return d.label end })

nl.slot("possessive", function(l)
  local date = l:match("^(.+)'s$")
  if date then return nl.date(date, { native = false }) end
end, { max = 3 })

nl.slot("eventlength", function(l)
  if l:find("%a") then return nl.duration(l) end
end, { max = 5 })

nl.slot("venue", function(l, orig)
  if
    not l:match("^%d")
    and not l:find("^%a+%s+%d[ap]m")
    and not nl._date_fragment(l)
    and not nl.date(l, { native = false })
  then
    return orig
  end
end, { max = 8, free = true })

nl.slot("eventish", function(l, orig, w, i)
  if l == "date" and w[i + 1] == "night" then return nil end
  local EV = {
    lunch = 1,
    dinner = 1,
    breakfast = 1,
    brunch = 1,
    coffee = 1,
    meeting = 1,
    meet = 1,
    call = 1,
    drinks = 1,
    appointment = 1,
    appt = 1,
    standup = 1,
    sync = 1,
    ["1:1"] = 1,
    interview = 1,
    party = 1,
    date = 1,
    gym = 1,
    workout = 1,
    class = 1,
    lecture = 1,
    flight = 1,
    doctor = 1,
    dentist = 1,
    haircut = 1,
    review = 1,
    demo = 1,
    birthday = 1,
    dinner_ = 1,
    game = 1,
    concert = 1,
    movie = 1,
    yoga = 1,
    run = 1,
    session = 1,
  }
  if EV[w[i]] then return orig end
end, { max = 8, lazy = true })

nl.slot("pct", function(l) return tonumber(l:match("^([%d.]+)%%$")) end, { max = 1 })
nl.slot("qty", function(l) return l:match("^%$?[%d.,]+%a+$") or l:match("^%$[%d.,]+$") end, { max = 1 })
nl.slot("unit", function(l) return #l <= 12 and l:match("^[%a/°$€£¥%.]+$") end, { max = 2 })
nl.slot("math", function(l)
  if l:find("^[%d%s%.%+%-%*/%^%%()]+$") and l:find("%d%s*[%+%-%*/%^]") then return l end
  if l:find("^sqrt") or l:find("^%a+%(") then return l end
end, { max = 12 })

for _, spec in ipairs(require "zwei.builtin.nl.controls") do
  intents[#intents + 1] = spec
end

local SCHED = {
  "{what} {when:date}",
  id = "later",
  score = -6,
  icon = "symbol:clock.badge",
  action = "Schedule",
  check = function(S, m)
    local d = S.when
    if nl._schedule_error(d) or d.finish then return false end
    local inner = nl.parse(S.what, { later = true, limit = 1 })[1]
    if m.raw.when:lower():find("^on%s") then
      local explicit = nl.parse(S.what .. " on", { later = true, limit = 1 })[1]
      if explicit then
        inner, m.raw.when = explicit, m.raw.when:match("^%S+%s+(.+)$")
      end
    end
    if not inner then return false end
    local owner = inner.spec.package
    if owner and N.source_eligible and not N.source_eligible(owner .. ":commands", m.text) then return false end
    S.inner = inner
    return true
  end,
  title = function(S) return S.inner.title .. " · " .. S.when.label end,
  subtitle = function(S)
    return S.when.recur and "Repeats · Scheduled Actions lists it" or ("Runs " .. zwei.time.ago(S.when.t))
  end,
  act = function(S, m) return { later = S.inner.text, when = m.raw.when, t = S.when.t, plan = S.inner.plan } end,
  run = function(S, m)
    if
      S.inner.id == "nl.quit_all"
      and not zwei.confirm("Schedule " .. m.title .. "?", { ok = "Schedule", danger = true, default = "cancel" })
    then
      return false
    end
    local d = S.when
    if d.rel or d.recur and d.recur.freq == "interval" then d = nl.date(m.raw.when, { native = false }) end
    local ok, err = nl._later(m.plan.later, d, S.inner.id)
    if not ok then zwei.fail(err) end
    zwei.toast("Scheduled · " .. d.label)
  end,
}
intents[#intents + 1] = SCHED

local corpus_ready = false

local function index()
  local pkg = require("zwei.pkg")
  local items = {}
  for id, e in pairs(pkg.commands()) do
    if not e.item.disabled and e.pkg.enabled then
      local kw = e.item.keywords
      if type(kw) == "table" then kw = table.concat(kw, " ") end
      items[#items + 1] = { id = id, text = e.item.title .. " " .. (kw or "") }
    end
  end
  nl._index("commands", items, false)
  corpus_ready = true
end

local function proxy(hit, q)
  local e = require("zwei.pkg").commands()[hit.id]
  if not e or not e.pkg.enabled or e.item.disabled or (N.source_eligible and not N.source_eligible(e.source, q)) then
    return nil
  end
  if e.spec.when then
    local ok, visible = pcall(e.spec.when)
    if not ok or not visible then return nil end
  end
  local it = zwei.tbl.copy(e.item)
  it.alias = nil
  it.subtitle = it.subtitle or ("Matches “" .. q .. "”")
  it.score, it.badge = -30 + 50 * math.min(1, hit.score), "Suggested"
  return it
end

local function field(m, key)
  local f = m.spec[key]
  if type(f) ~= "function" then return f end
  local ok, value = pcall(f, m.slots, m)
  if ok then return value end
  N.report("nl " .. key .. " " .. m.id, tostring(value))
end

local function item(m)
  local spec = m.spec
  local package = spec.package and zwei.pkg.get(spec.package)
  return {
    id = "nl:" .. m.id,
    title = m.title,
    subtitle = m.subtitle,
    icon = m.icon or "symbol:sparkles",
    score = 30 + m.score,
    badge = spec.badge,
    keep_open = spec.keep_open,
    action = spec.action,
    actions = field(m, "actions"),
    preview = field(m, "preview"),
    disabled = package and package.reason,
    run = function()
      local ok, err = nl.run(m)
      if not ok and err then zwei.fail(err) end
      return ok
    end,
  }
end

local function query(text, ctx)
  if not opt("enabled", true) or #text > 16384 then return {} end
  local out, strong = {}, false
  local ms = nl.parse(text, { limit = 4 })
  for _, m in ipairs(ms) do
    if
      m.spec.show ~= false
      and (not m.spec.package or not N.source_eligible or N.source_eligible(m.spec.package .. ":commands", text))
    then
      out[#out + 1] = item(m)
      if m.score >= 60 then strong = true end
    elseif m.score >= 60 then
      strong = true
    end
  end
  if #out > 0 or strong or #text < 3 or #text > 256 or not text:find("%a") then return ctx.set(out) end
  local lower = text:lower()
  if
    lower:find("%f[%a]not%f[%A]")
    or lower:find("don't", 1, true)
    or lower:find("don’t", 1, true)
    or lower:find("%f[%a]never%f[%A]")
  then
    return ctx.set(out)
  end
  local semantic = opt("semantic", true)
  local lexical
  if semantic then
    if not corpus_ready then index() end
    lexical = nl._lexical(text, "commands")
    for _, h in ipairs(lexical) do
      if h.score < 0.5 or #out == 4 then break end
      out[#out + 1] = proxy(h, text)
    end
  end
  ctx.set(out)
  if zwei.headless then return end
  local deep = semantic and opt("embeddings", true) and text:find("%s%S")
  local spell = #out == 0 and opt("spell", true) and #text >= 4 and #text <= 96
  if not deep and not spell then return end
  zwei.wait(0.08)
  if deep and corpus_ready then
    nl._embed("commands")
    local hits = nl.similar(text, "commands", { k = 6, deep = true, _lexical = lexical })
    local seen = {}
    for _, o in ipairs(out) do
      seen[o.id] = o
    end
    local add = false
    for _, h in ipairs(hits) do
      if h.score >= 0.45 then
        local p = proxy(h, text)
        if p and not seen[p.id] and #out < 4 then
          out[#out + 1] = p
          add = true
        elseif p and seen[p.id] then
          seen[p.id].score = math.max(seen[p.id].score, p.score)
          add = true
        end
      end
    end
    if add then ctx.set(out) end
  end
  if #out == 0 and spell then
    local fix = nl.spell(text)
    if fix and fix:lower() ~= text:lower() then
      ctx.set {
        {
          id = "nl:spell",
          title = "Did you mean “" .. fix .. "”?",
          icon = "symbol:text.magnifyingglass",
          subtitle = "Search for “" .. fix .. "” instead",
          score = -65,
          keep_open = true,
          run = function()
            zwei.query(fix)
            return false
          end,
        },
      }
    end
  end
end

local function scheduled()
  local items = {}
  for _, e in ipairs(nl.scheduled()) do
    items[#items + 1] = {
      id = "scheduled:" .. e.id,
      title = e.text,
      subtitle = (e.missed and "Missed · " or e.recur and "Repeats · " or "")
        .. nl.label(e.t)
        .. " · "
        .. zwei.time.ago(e.t),
      icon = "symbol:clock.badge",
      action = e.missed and "Dismiss" or "Cancel",
      keep_open = true,
      run = function()
        if nl.cancel(e.id) then zwei.toast((e.missed and "Dismissed " or "Cancelled ") .. e.text) end
        zwei.refresh()
        return false
      end,
      actions = {
        {
          "Reschedule…",
          key = "cmd+e",
          icon = "symbol:clock.arrow.circlepath",
          keep_open = true,
          run = function()
            local when = zwei.ask("New date, time or repeat schedule", {
              title = e.text,
              placeholder = "Tomorrow at 5pm or every weekday at 8",
              ok = "Reschedule",
            })
            if not when then return false end
            local changed, err = nl.reschedule(e.id, when)
            if not changed then zwei.fail(err) end
            zwei.toast("Scheduled · " .. changed.label)
            zwei.refresh()
            return false
          end,
        },
        {
          "Run Now",
          key = "cmd+enter",
          icon = "symbol:play.fill",
          run = function()
            if
              e.intent == "nl.quit_all"
              and not zwei.confirm("Quit apps now?", { ok = "Quit Apps", danger = true, default = "cancel" })
            then
              return false
            end
            nl._run_scheduled(e)
            if e.missed then nl.cancel(e.id) end
          end,
        },
      },
    }
  end
  return items
end

return {
  name = "nl",
  title = "Natural Language",
  icon = "symbol:text.bubble",
  order = 21,
  summary = "Plain English commands, dates, paraphrase matching and spelling hints",
  options = {
    { "enabled", true, title = "Understand Plain English", group = "Intents" },
    {
      "tasks",
      "auto",
      choices = { "auto", "reminders", "todoist", "things" },
      title = "Tasks Go To",
      group = "Intents",
    },
    { "calendar", "auto", choices = { "auto", "fantastical", "calendar" }, title = "Events Go To", group = "Intents" },
    { "native", true, title = "Use macOS Date Detection", group = "Intents" },
    { "semantic", true, title = "Match Paraphrases", group = "Matching" },
    { "embeddings", true, title = "Use On-Device Embeddings", group = "Matching" },
    { "spell", true, title = "Suggest Spelling Fixes", group = "Matching" },
    { "location", "", title = "Location for Sunrise and Sunset", group = "Schedule", type = "string" },
    { "languages", {}, type = "multiselect", choices = nl._languages(), title = "Show First", group = "Translation" },
  },
  intents = intents,
  spans = function(text) return opt("enabled", true) and nl.spans(text) or nil end,
  sources = {
    {
      name = "nl",
      title = "Natural Language",
      icon = "symbol:text.bubble",
      min_query = 2,
      query = query,
      frecency = false,
    },
  },
  commands = {
    translate.command("clipboard"),
    translate.command("selection"),
    translate.command("text"),
    {
      "Scheduled Actions",
      icon = "symbol:clock.badge",
      keywords = { "later", "schedule", "timer" },
      view = function()
        return {
          title = "Scheduled Actions",
          icon = "symbol:clock.badge",
          placeholder = "Search scheduled actions",
          items = scheduled,
          empty = {
            icon = "clock.badge",
            title = "Nothing Scheduled",
            subtitle = "Type an action and a time, such as “dark mode on at sunset”.",
          },
        }
      end,
    },
  },
  events = {
    ["pkg.change"] = function() corpus_ready = false end,
  },
  setup = nl.rearm,
}
