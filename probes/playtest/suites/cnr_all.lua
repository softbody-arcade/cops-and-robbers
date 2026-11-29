package.loaded["arcadePlaytest/suites/cnr_lib"] = nil
local lib = require("arcadePlaytest/suites/cnr_lib")

return function(helpers)
  return lib(helpers, {"weather", "reload", "rig", "throttle", "helicopter", "howtoplay", "sight", "mapchange"})
end
