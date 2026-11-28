local helpers = {}
local helperSteps = {}
for _, key in ipairs({"wait", "action", "ask"}) do
  helpers[key] = function(name)
    local step = {name = name}
    helperSteps[step] = true
    return step
  end
end

for _, name in ipairs({"cnr_step3", "cnr_71"}) do
  local chunk = assert(loadfile("probes/playtest/suites/" .. name .. ".lua"))
  local function unexpected(_, key)
    error(name .. " accessed global " .. key .. " while loading")
  end
  setfenv(chunk, setmetatable({}, {__index = unexpected, __newindex = unexpected}))
  local factory = chunk()
  assert(type(factory) == "function", name .. " needs a factory")
  local steps = factory(helpers)
  assert(type(steps) == "table" and #steps > 0, name .. " needs steps")
  assert(type(steps.cleanup) == "function", name .. " needs cleanup")
  local seen = {}
  for _, step in ipairs(steps) do
    assert(type(step.name) == "string" and step.name:match("%S") and not seen[step.name], name .. " needs unique step names")
    seen[step.name] = true
    assert(helperSteps[step] or (type(step.timeout) == "number" and step.timeout > 0), step.name .. " needs a positive timeout")
    for _, field in ipairs({"enter", "poll", "onTimeout"}) do
      assert(step[field] == nil or type(step[field]) == "function", step.name .. " has invalid " .. field)
    end
  end
end
print("playtest suite shapes passed")
