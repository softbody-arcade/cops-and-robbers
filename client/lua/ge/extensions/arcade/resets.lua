local M = {}
local services = {}
local order = {
  tags = 1,
  cars = 2,
  spectate = 3,
  world = 4,
  lights = 5,
  traffic = 6,
  locks = 7,
  apps = 8,
}

function M.add(name, service)
  for _, entry in ipairs(services) do
    if entry.name == name then
      entry.service = service
      return
    end
  end
  local priority = order[name] or math.huge
  local index = #services + 1
  while index > 1 and services[index - 1].priority > priority do
    index = index - 1
  end
  table.insert(services, index, { name = name, service = service, priority = priority })
end

local function run(level)
  for _, entry in ipairs(services) do
    local ok, err = pcall(entry.service[level])
    if not ok then
      local converted, message = pcall(tostring, err)
      if not converted or type(message) ~= "string" then message = "(error object could not be converted)" end
      log("E", "arcade", entry.name .. "." .. level .. " failed: " .. message)
    end
  end
end

function M.leave()
  run("leave")
end

function M.reset()
  run("reset")
end

return M
