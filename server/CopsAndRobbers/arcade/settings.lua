local store = require("arcade.store")

local M = {}

M.GLOBAL = require("arcade.settingsGlobal")

local function copyList(t)
  local c = {}
  for i, v in ipairs(t) do c[i] = v end
  return c
end

local function validList(v, allowNumbers)
  if type(v) ~= "table" then return false end
  local n = 0
  for key, item in pairs(v) do
    if type(key) ~= "number" or key < 1 or key % 1 ~= 0 then return false end
    if type(item) ~= "string" and not (allowNumbers and type(item) == "number") then return false end
    n = n + 1
  end
  for i = 1, n do
    if v[i] == nil then return false end
  end
  return true
end

local function validNumber(key, v, decl)
  if type(v) ~= "number" or v ~= v or v == math.huge or v == -math.huge then return false end
  if decl.MAXIMA[key] and v > decl.MAXIMA[key] then return false end
  if decl.WHOLE[key] and v % 1 ~= 0 then return false end
  if decl.POSITIVE[key] then return v > 0 end
  return v >= 0
end

local function validValue(key, v, decl)
  local kind = type(decl.DEFAULTS[key])
  if type(v) ~= kind then return false end
  if decl.CHOICES[key] and not decl.CHOICES[key][v] then return false end
  if kind == "number" or decl.POSITIVE[key] or decl.MAXIMA[key] or decl.WHOLE[key] then
    return validNumber(key, v, decl)
  end
  if kind == "table" then return validList(v) end
  return kind == "boolean" or kind == "string"
end

local function assertDisplayKey(key, decl)
  assert(decl.DEFAULTS[key] ~= nil, "Unknown display setting " .. key)
end

local function assertCondition(condition, decl)
  if not condition then return end
  if condition.any then
    for _, alternative in ipairs(condition.any) do assertCondition(alternative, decl) end
  else
    assertDisplayKey(condition.key, decl)
  end
end

local function assertEntryConditions(entry, decl)
  assertCondition(entry.when, decl)
  if entry.vary then assertCondition(entry.vary.when, decl) end
end

local function assertDisplay(declaration, combined, otherShow)
  local defaults, show = declaration.DEFAULTS or {}, declaration.SHOW or {}
  for key, entry in pairs(show) do
    assertDisplayKey(key, combined)
    assert(defaults[key] ~= nil, "Display setting " .. key .. " belongs to another declaration")
    assertEntryConditions(entry, combined)
    local choices, options = combined.CHOICES[key], entry.options
    if choices or entry.kind == "choice" then
      assert(options ~= nil, "Missing options for " .. key)
    end
    if options ~= nil then
      local mismatch = "Choices differ for " .. key
      assert(type(options) == "table", mismatch)
      local displayed, count, size = {}, 0, #options
      choices = choices or {}
      for index, option in pairs(options) do
        assert(type(index) == "number" and index % 1 == 0 and index >= 1 and index <= size, mismatch)
        local value = type(option) == "table" and option[1]
        assert(type(option) == "table" and choices[value], mismatch)
        assert(not displayed[value], "Duplicate option " .. tostring(value) .. " for " .. key)
        displayed[value] = true
        count = count + 1
      end
      assert(count == size, mismatch)
      for choice in pairs(choices) do
        assert(displayed[choice], mismatch)
      end
    end
  end
  for key, extra in pairs(declaration.SHOW_EXTRA or {}) do
    assertDisplayKey(key, combined)
    assert(show[key] or otherShow[key], "Display extra without a setting " .. key)
    for field in pairs(extra) do
      assert(field == "help" or field == "vary" or field == "note", "Invalid display extra " .. field .. " for " .. key)
    end
    assertEntryConditions(extra, combined)
  end
  for key in pairs(declaration.OWN_CONTROLS or {}) do assertDisplayKey(key, combined) end
  for _, group in ipairs(declaration.LAYOUT or {}) do
    for _, key in ipairs(group.keys) do assertDisplayKey(key, combined) end
  end
end

function M.combine(global, game)
  local decl = {}
  for _, field in ipairs({ "DEFAULTS", "CHOICES", "POSITIVE", "MAXIMA", "WHOLE", "RANGES", "TIMING_RANGES", "RETIRED_KEYS", "RETIRED_VALUES" }) do
    local combined = {}
    for key, value in pairs(global[field] or {}) do combined[key] = value end
    for key, value in pairs(game[field] or {}) do
      assert(combined[key] == nil, "Duplicate setting " .. key .. " in " .. field)
      combined[key] = value
    end
    decl[field] = combined
  end
  for minKey, maxKey in pairs(decl.TIMING_RANGES) do
    decl.WHOLE[minKey], decl.WHOLE[maxKey] = true, true
    decl.POSITIVE[minKey], decl.POSITIVE[maxKey] = true, true
  end
  for key, default in pairs(game.OVERRIDES or {}) do
    assert(global.DEFAULTS[key] ~= nil, "Cannot override unknown global setting " .. key)
    assert(type(default) == type(global.DEFAULTS[key]), "Invalid override type for " .. key)
    decl.DEFAULTS[key] = default
  end
  for key, value in pairs(decl.DEFAULTS) do
    assert(validValue(key, value, decl), "Invalid default for " .. key)
  end
  for _, ranges in ipairs({ decl.RANGES or {}, decl.TIMING_RANGES }) do
    for minKey, maxKey in pairs(ranges) do
      local min, max = decl.DEFAULTS[minKey], decl.DEFAULTS[maxKey]
      assert(type(min) == "number", "Expected numeric default for " .. minKey)
      assert(type(max) == "number", "Expected numeric default for " .. maxKey)
      assert(max >= min, maxKey .. " default is below " .. minKey)
    end
  end
  assertDisplay(global, decl, game.SHOW or {})
  assertDisplay(game, decl, global.SHOW or {})
  return decl
end

function M.merge(raw, decl)
  local cfg, warnings = {}, {}
  local panelWarning
  raw = type(raw) == "table" and raw or {}
  for key, default in pairs(decl.DEFAULTS) do
    local v = raw[key]
    if v == nil or not validValue(key, v, decl) then
      cfg[key] = type(default) == "table" and copyList(default) or default
      if v ~= nil then
        local warning
        if type(default) == "table" then
          warning = string.format("%s must be a list of names, using the default", key)
        elseif type(default) == "boolean" then
          warning = string.format("%s must be true or false, using %s", key, tostring(default))
        else
          warning = string.format("%s has invalid value %s, using %s", key, tostring(v), tostring(default))
        end
        if not panelWarning then
          panelWarning = key .. " uses its default"
          if type(default) ~= "table" then panelWarning = panelWarning .. " (" .. tostring(default) .. ")" end
        end
        warnings[#warnings + 1] = warning
      end
    else
      cfg[key] = type(v) == "table" and copyList(v) or v
    end
  end
  local unknown = {}
  for key in pairs(raw) do
    if decl.DEFAULTS[key] == nil then unknown[#unknown + 1] = tostring(key) end
  end
  table.sort(unknown)
  for _, key in ipairs(unknown) do
    panelWarning = panelWarning or "An unknown setting was ignored"
    warnings[#warnings + 1] = string.format("unknown setting %s ignored", key)
  end
  for _, ranges in ipairs({ decl.RANGES or {}, decl.TIMING_RANGES }) do
    for minKey, maxKey in pairs(ranges) do
      if cfg[maxKey] < cfg[minKey] then
        warnings[#warnings + 1] = string.format("%s (%s) is below %s, using %s", maxKey, tostring(cfg[maxKey]), minKey, tostring(cfg[minKey]))
        panelWarning = panelWarning or (maxKey .. " was raised to match " .. minKey)
        cfg[maxKey] = cfg[minKey]
      end
    end
  end
  return cfg, warnings, panelWarning
end

local function parseValue(default, text)
  if type(default) == "boolean" then
    local t = text:lower()
    if t == "true" or t == "on" or t == "yes" then return true end
    if t == "false" or t == "off" or t == "no" then return false end
    return nil
  elseif type(default) == "string" then
    return text
  elseif type(default) == "table" then
    local list = {}
    for item in text:gmatch("[^,%s]+") do list[#list + 1] = item end
    return list
  end
  return tonumber(text)
end

function M.setValue(raw, key, text, decl)
  local default = decl.DEFAULTS[key]
  if default == nil then return nil, "Unknown setting " .. tostring(key) end
  local value = parseValue(default, tostring(text or ""))
  local invalid = "Invalid value for " .. key .. ": " .. tostring(text)
  if value == nil then return nil, invalid end
  local updated = {}
  for k, v in pairs(raw or {}) do
    if not decl.RETIRED_KEYS[k] and decl.RETIRED_VALUES[k] ~= v then updated[k] = v end
  end
  updated[key] = value
  for minKey, maxKey in pairs(decl.TIMING_RANGES) do
    if key == minKey or key == maxKey then
      if not validNumber(key, value, decl) then return nil, invalid end
      local minV = updated[minKey]
      local maxV = updated[maxKey]
      if not validNumber(minKey, minV, decl) then minV = decl.DEFAULTS[minKey] end
      if not validNumber(maxKey, maxV, decl) then maxV = decl.DEFAULTS[maxKey] end
      if maxV < minV then updated[maxKey] = minV end
    end
  end
  local _, warnings = M.merge(updated, decl)
  for _, w in ipairs(warnings) do
    if w:find(key .. " ", 1, true) == 1 then return nil, invalid end
  end
  return updated
end

local function toText(v)
  if type(v) == "number" then return string.format("%.10g", v) end
  if type(v) == "table" then
    local items = {}
    for _, item in ipairs(v) do items[#items + 1] = tostring(item) end
    return table.concat(items, ", ")
  end
  return tostring(v)
end

function M.applyValues(raw, values, decl)
  if type(values) ~= "table" then return nil, "Nothing to save" end
  local keys = {}
  for k in pairs(values) do
    if type(k) ~= "string" then return nil, "Nothing to save" end
    keys[#keys + 1] = k
  end
  if #keys == 0 then return nil, "Nothing to save" end
  table.sort(keys, function(a, b)
    local am, bm = decl.TIMING_RANGES[a] ~= nil, decl.TIMING_RANGES[b] ~= nil
    if am ~= bm then return am end
    return a < b
  end)
  for _, key in ipairs(keys) do
    if type(decl.DEFAULTS[key]) == "table" and type(values[key]) ~= "string" and not validList(values[key], true) then
      return nil, "Invalid value for " .. key
    end
  end
  local updated, pending = raw or {}, keys
  while #pending > 0 do
    local failed, firstErr = {}, nil
    for _, key in ipairs(pending) do
      local nextCfg, err = M.setValue(updated, key, toText(values[key]), decl)
      if nextCfg then
        updated = nextCfg
      else
        failed[#failed + 1] = key
        firstErr = firstErr or err
      end
    end
    if #failed == #pending then return nil, firstErr end
    pending = failed
  end
  local _, warnings = M.merge(updated, decl)
  for _, w in ipairs(warnings) do
    for _, key in ipairs(keys) do
      if w:find(key .. " ", 1, true) == 1 then return nil, "Invalid value for " .. key .. ": " .. toText(values[key]) end
    end
  end
  return updated, keys
end

local archiveTimestamp = string.rep("%d", 8) .. "%-" .. string.rep("%d", 6)

local function posixPath(path)
  if path:sub(1, 1) ~= "/" then path = "./" .. path end
  return "'" .. path:gsub("'", "'\\''") .. "'", path
end

local function isIndependentArchive(path)
  if package.config:sub(1, 1) == "\\" then
    local bytes = {}
    for i = 1, #path do bytes[i] = path:byte(i) end
    local command = '""%SystemRoot%\\System32\\WindowsPowerShell\\v1.0\\powershell.exe" -NoProfile -NonInteractive -Command "'
      .. '$path = [Text.Encoding]::Default.GetString([byte[]](' .. table.concat(bytes, ",") .. ')); '
      .. '$item = Get-Item -LiteralPath $path -Force -ErrorAction Stop; '
      .. 'if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) '
      .. '-or $item.LinkType) { exit 1 }; exit 0""'
    return os.execute(command) == true
  end
  local quoted, literal = posixPath(path)
  local probe = io.popen("find " .. quoted .. " -prune -type f -links 1 -print")
  if not probe then return false end
  local found = probe:read("*a")
  return probe:close() and found == literal .. "\n"
end

local function nextArchiveIndex(index)
  local head, nines = index:match("^(.-)(9*)$")
  local digit = (tonumber(head:sub(-1)) or 0) + 1
  return head:sub(1, -2) .. digit .. string.rep("0", #nines)
end

local function laterArchiveIndex(index, previous)
  return #index > #previous or (#index == #previous and index > previous)
end

local function publishArchiveAt(stage, dest)
  if package.config:sub(1, 1) == "\\" then
    return os.rename(stage, dest)
  end
  return os.execute("link " .. posixPath(stage) .. " " .. posixPath(dest) .. " 2>/dev/null")
end

local function publishArchive(stage, prefix, index)
  while true do
    local dest = index == "1" and prefix or prefix .. "-" .. index
    if not FS.Exists(dest) then
      if publishArchiveAt(stage, dest) then return dest end
      if not FS.Exists(dest) then return nil, "could not publish the staged archive without overwriting" end
    end
    index = nextArchiveIndex(index)
  end
end

local function saveArchive(path, bytes, prefix, index)
  local stagePrefix = path .. ".corrupt-staging"
  local stage, stageIndex = stagePrefix, "1"
  while FS.Exists(stage) do
    stageIndex = nextArchiveIndex(stageIndex)
    stage = stagePrefix .. "-" .. stageIndex
  end
  if store.read(path) ~= bytes then return nil, "config changed before archival" end
  local copied, copyErr = FS.Copy(path, stage)
  if not copied then return nil, copyErr end
  if store.read(stage) ~= bytes then return nil, "staged copy does not contain the config bytes" end

  local dest, err = publishArchive(stage, prefix, index)
  if dest and package.config:sub(1, 1) ~= "\\" then os.remove(stage) end
  return dest, err
end

local function keepBrokenFile(path, basename, bytes)
  local directory = path:sub(1, #path - #basename)
  local listed, names = pcall(FS.ListFiles, directory ~= "" and directory or ".")
  if not listed or type(names) ~= "table" then names = {} end

  local archivePrefix = basename .. ".corrupt-"
  local newest, newestStamp, newestIndex
  for _, name in ipairs(names) do
    if name:sub(1, #archivePrefix) == archivePrefix then
      local stamp, suffix = name:sub(#archivePrefix + 1):match("^(" .. archiveTimestamp .. ")(.*)$")
      if stamp then
        local index = suffix == "" and "1" or suffix:match("^%-([1-9]%d*)$")
        if index and suffix ~= "-1" and (not newest or stamp > newestStamp
          or (stamp == newestStamp and laterArchiveIndex(index, newestIndex))) then
          newest, newestStamp, newestIndex = directory .. name, stamp, index
        end
      end
    end
  end

  if newest then
    local checked, independent = pcall(isIndependentArchive, newest)
    if checked and independent and store.read(newest) == bytes then return newest end
  end
  local stamp = os.date("%Y%m%d-%H%M%S")
  if newestStamp and newestStamp > stamp then stamp = newestStamp end
  local index = stamp == newestStamp and nextArchiveIndex(newestIndex) or "1"
  return saveArchive(path, bytes, directory .. archivePrefix .. stamp, index)
end

function M.new(path, decl, log)
  local s = {}
  local live, warnings, raw, panelWarning
  local basename = path:match("[^/\\]+$")
  log = log or print

  local function use(values)
    raw = values
    live, warnings, panelWarning = M.merge(raw, decl)
  end

  local function failed(err, reply)
    log("could not save " .. basename .. ": " .. err)
    return nil, reply or ("Could not save " .. basename)
  end

  function s:load()
    local values, corrupt, bytes, readErr, code = store.decode(path, log)
    local fallback
    if readErr and code ~= 2 then
      fallback = basename .. " could not be read, using defaults"
      log(fallback .. ": " .. tostring(readErr))
    elseif corrupt or bytes == "" then
      fallback = basename .. " is not valid JSON, using defaults"
      local ok, copy, err = pcall(keepBrokenFile, path, basename, bytes)
      if ok and copy then
        log(fallback .. "; kept a copy as " .. copy:match("[^/\\]+$"))
      else
        if not ok then err = copy end
        log(fallback .. "; could not keep a copy: " .. tostring(err))
      end
    end
    use(values or {})
    for _, w in ipairs(warnings) do log("config: " .. w) end
    return live, warnings, raw, fallback, panelWarning
  end

  function s:effective()
    return live
  end

  function s:get(key)
    return live[key]
  end

  function s:snapshot()
    local snapshot = {}
    for key, value in pairs(live) do
      snapshot[key] = type(value) == "table" and copyList(value) or value
    end
    return snapshot
  end

  function s:save(values)
    local ok, err = store.writeJson(path, values)
    if not ok then return failed(err) end
    use(values)
    return true
  end

  function s:apply(values)
    local disk, corrupt, bytes, err, code = store.decode(path)
    if not disk and code ~= 2 then
      if corrupt or bytes == "" then
        local reason = basename .. " is not valid JSON"
        return failed(reason, reason)
      end
      return failed(err or ("could not read " .. basename))
    end
    local updated, keys = M.applyValues(disk or {}, values, decl)
    if not updated then return nil, keys end
    local ok, saveErr = self:save(updated)
    if not ok then return nil, saveErr end
    return keys
  end

  function s:set(key, text)
    local keys, err = self:apply({ [key] = text })
    if not keys then return nil, err end
    return true
  end

  return s
end

return M
