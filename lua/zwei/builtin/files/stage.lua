local N <const> = _zwei_native
local M = {}

function M.publish(source, target)
  for name in zwei.fs.names(target) do
    local ok, err, occupied = N.fs_move_exclusive(source, name)
    if ok then return name end
    if not occupied then error(err, 0) end
  end
end

function M.new(dir) return assert(zwei.fs._stage(dir)) end

function M.create(target, write)
  local stage <close> = M.new(zwei.path.dir(target))
  local tmp = zwei.path.join(stage.path, zwei.path.base(target))
  write(tmp)
  return M.publish(tmp, target)
end

function M.empty(target)
  local stage <close> = M.new(zwei.path.dir(target))
  local tmp = stage.path .. "/empty"
  assert(zwei.fs.write(tmp, ""))
  local ok, err, occupied = N.fs_move_exclusive(tmp, target)
  if not ok then error(occupied and (zwei.path.base(target) .. " already exists") or err, 0) end
end

return M
