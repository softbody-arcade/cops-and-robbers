local settings = require("arcade.settings")

local GAME = require("cnr.settingsGame")

local declaration = settings.combine(settings.GLOBAL, GAME)
local M = {
  GAME = GAME,
  declaration = declaration,
  DEFAULTS = declaration.DEFAULTS,
  CHOICES = declaration.CHOICES,
  TIMING_RANGES = declaration.TIMING_RANGES,
}

function M.merge(raw)
  return settings.merge(raw, declaration)
end

function M.setValue(raw, key, text)
  return settings.setValue(raw, key, text, declaration)
end

return M
