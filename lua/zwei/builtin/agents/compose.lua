local ui <const> = zwei.ui

return function(agents, folder, id, dir, text)
  local choices, titles = {}, {}
  for _, t in ipairs(agents.targets()) do
    if t.ok then
      choices[#choices + 1], titles[t.id] = t.id, t.title
    end
  end
  if not titles[id] then return zwei.toast("Choose an installed agent in Agent Harnesses", { kind = "warn" }) end

  local V = { title = "Ask an Agent", icon = "symbol:text.bubble", size = { 620, 390 }, shortcuts = { "cmd+enter" } }

  function V:load()
    self.agent, self.dir, self.text = id, dir, text
  end

  function V:submit()
    if self.busy or not self.text:find("%S") then return end
    self.busy = true
    self:redraw()
    local job = zwei.go(function()
      local ok, sent = pcall(agents.launch, self.agent, self.dir, self.text)
      self.busy, self.job = false, nil
      if ok and sent then return zwei.hide() end
      self:redraw()
      if not ok then zwei.fail(sent) end
    end)
    if self.busy then self.job = job end
  end

  function V:close()
    if self.job then self.job:cancel() end
  end

  function V:keypressed(key, e)
    if key ~= "cmd+enter" then return false end
    if not e["repeat"] then self:submit() end
    return true
  end

  function V:ui()
    local h = agents.harness(self.agent)
    return ui.col {
      gap = 10,
      pad = 16,
      align = "fill",
      ui.row {
        gap = 10,
        align = "center",
        ui.picker {
          label = "Agent",
          choices = choices,
          choice_titles = titles,
          bind = { self, "agent" },
          disabled = self.busy,
        },
        ui.text { zwei.path.short(self.dir), size = 12, grow = true, lines = 1, tip = self.dir, color = "dim" },
        ui.button {
          "Change Folder…",
          icon = "symbol:folder",
          disabled = self.busy,
          on = function() self.dir = folder() or self.dir end,
        },
      },
      ui.card {
        grow = true,
        align = "fill",
        pad = 4,
        ui.editor { bind = { self, "text" }, label = "Prompt", focus = true, grow = true, editable = not self.busy },
      },
      ui.row {
        gap = 8,
        align = "center",
        ui.text {
          h.paste and "Paste the prompt in the terminal" or "Prompt may appear in shell history",
          color = "dim",
          style = "caption",
          grow = true,
        },
        ui.button { "Cancel", on = function() zwei.pop() end },
        ui.button {
          self.busy and "Launching…" or "Launch " .. h.title,
          style = "primary",
          tip = "Launch with ⌘Return",
          enabled = not self.busy and self.text:find("%S") ~= nil,
          on = function() self:submit() end,
        },
      },
    }
  end

  zwei.push(V)
end
