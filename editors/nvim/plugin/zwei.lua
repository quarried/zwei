if vim.g.loaded_zwei then return end
vim.g.loaded_zwei = true

local function zwei(args, cb)
  local ok, err = pcall(vim.system, vim.list_extend({ "zwei" }, args), { text = true }, function(r)
    if cb then vim.schedule(function() cb(r) end) end
  end)
  if not ok then vim.notify("zwei: " .. tostring(err), vim.log.levels.WARN) end
end

local function absolute(path) return vim.fs.normalize(vim.fn.fnamemodify(path, ":p"), { expand_env = false }) end

local function dirs()
  local function env(key)
    local v = vim.env[key]
    return v ~= "" and v or nil
  end
  local home = env("HOME") or vim.uv.os_homedir()
  local cfg = env("ZWEI_CONFIG_DIR") or ((env("XDG_CONFIG_HOME") or (home .. "/.config")) .. "/zwei")
  local data = env("ZWEI_DATA_DIR") or ((env("XDG_DATA_HOME") or (home .. "/.local/share")) .. "/zwei")
  return absolute(cfg), absolute(data)
end

local function inside(dir, path) return dir and (dir == path or vim.startswith(path, dir .. "/")) end

local function ours(path, source)
  if path == "" then return false end
  local cfg, data = dirs()
  local plugins = data .. "/plugins"
  local roots = source and { cfg, plugins, data .. "/source" } or { cfg, plugins }
  path = absolute(path)
  local real = vim.uv.fs_realpath(path)
  for _, dir in ipairs(roots) do
    if inside(dir, path) or (real and inside(vim.uv.fs_realpath(dir), real)) then return true end
  end
  if not real or not vim.uv.fs_stat(plugins) then return false end
  for name, kind in vim.fs.dir(plugins) do
    if kind == "link" and inside(vim.uv.fs_realpath(plugins .. "/" .. name), real) then return true end
  end
  return false
end

local function report(r)
  local msg = vim.trim((r.stderr ~= "" and r.stderr) or r.stdout or "")
  if r.code ~= 0 then
    vim.notify(msg ~= "" and msg or "zwei failed", vim.log.levels.ERROR, { title = "Zwei" })
  elseif msg ~= "" then
    vim.notify(msg, vim.log.levels.INFO, { title = "Zwei" })
  end
end

local group = vim.api.nvim_create_augroup("zwei", { clear = true })

vim.api.nvim_create_autocmd("BufWritePost", {
  group = group,
  pattern = "*.lua",
  callback = function(ev)
    if ours(vim.api.nvim_buf_get_name(ev.buf)) then zwei({ "reload" }, report) end
  end,
})

if vim.lsp.enable and vim.fn.executable("lua-language-server") == 1 then
  vim.lsp.config("zwei_lua_ls", {
    cmd = { "lua-language-server" },
    filetypes = { "lua" },
    root_dir = function(buf, on_dir)
      if vim.lsp.is_enabled and vim.lsp.is_enabled("lua_ls") then return end
      local file = vim.api.nvim_buf_get_name(buf)
      local root = vim.fs.root(buf, { ".luarc.json", ".luarc.jsonc" })
      if not root then return end
      if ours(file, true) then return on_dir(root) end
      local rc = root .. "/.luarc.json"
      if not vim.uv.fs_stat(rc) then return end
      local ok, cfg = pcall(function() return vim.json.decode(table.concat(vim.fn.readfile(rc), "\n")) end)
      local _, data = dirs()
      local lib = ok and type(cfg) == "table" and cfg["workspace.library"]
      if type(lib) == "table" and vim.tbl_contains(lib, data .. "/types") then on_dir(root) end
    end,
  })
  vim.lsp.enable("zwei_lua_ls")
end

vim.api.nvim_create_user_command("ZweiReload", function() zwei({ "reload" }, report) end, {})
vim.api.nvim_create_user_command("ZweiEval", function(o)
  local lines = vim.api.nvim_buf_get_lines(0, o.line1 - 1, o.line2, false)
  zwei({ "eval", "--", table.concat(lines, "\n") }, report)
end, { range = "%" })
vim.api.nvim_create_user_command(
  "ZweiShow",
  function(o) zwei(o.args ~= "" and { "show", "--", o.args } or { "show" }, report) end,
  { nargs = "?" }
)
vim.api.nvim_create_user_command("ZweiLog", function()
  local _, data = dirs()
  vim.cmd("split " .. vim.fn.fnameescape(data .. "/zwei.log"))
  vim.cmd("normal! G")
end, {})
vim.api.nvim_create_user_command("ZweiConfig", function()
  local cfg = dirs()
  vim.cmd("edit " .. vim.fn.fnameescape(cfg .. "/init.lua"))
end, {})
