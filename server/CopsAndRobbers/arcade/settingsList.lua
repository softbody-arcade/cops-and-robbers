local M = {}

local function copyFields(target, source)
  for field, value in pairs(source) do target[field] = value end
  return target
end

function M.build(global, game)
  local groups, own, placed = {}, {}, {}
  local globalShow, gameShow, extras = global.SHOW or {}, game.SHOW or {}, game.SHOW_EXTRA or {}
  for key in pairs(global.OWN_CONTROLS or {}) do own[key] = true end
  for key in pairs(game.OWN_CONTROLS or {}) do own[key] = true end

  local function append(items, key, entry)
    local item = copyFields({}, entry)
    if extras[key] then copyFields(item, extras[key]) end
    item.key = key
    items[#items + 1] = item
  end

  for _, group in ipairs(game.LAYOUT or {}) do
    local items = {}
    for _, key in ipairs(group.keys) do
      local entry = gameShow[key] or globalShow[key]
      if entry and not own[key] then
        append(items, key, entry)
        placed[key] = true
      end
    end
    groups[#groups + 1] = { title = group.title, items = items }
  end

  local unplaced = {}
  for key in pairs(globalShow) do
    if not placed[key] and not own[key] then unplaced[#unplaced + 1] = key end
  end
  if #unplaced > 0 then
    table.sort(unplaced)
    local items = {}
    for _, key in ipairs(unplaced) do append(items, key, globalShow[key]) end
    groups[#groups + 1] = { title = "More settings", items = items }
  end
  return { groups = groups, own = own }
end

function M.holds(condition, valueOf)
  if not condition then return true end
  if condition.any then
    for _, alternative in ipairs(condition.any) do
      if M.holds(alternative, valueOf) then return true end
    end
    return false
  end

  local value = valueOf(condition.key)
  if condition.is ~= nil then return value == condition.is end
  if condition.oneOf then
    for _, option in ipairs(condition.oneOf) do
      if value == option then return true end
    end
    return false
  end
  return type(value) == "number" and value > condition.above
end

function M.live(item, valueOf)
  local vary = item.vary
  if not vary or not M.holds(vary.when, valueOf) then return item end
  local live = copyFields({}, item)
  live.unit = vary.unit or item.unit
  live.help = vary.help or item.help
  return live
end

return M
