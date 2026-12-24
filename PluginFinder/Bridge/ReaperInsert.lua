-- Runs inside REAPER. ReaperScript puts `local request = {...}` in front of this file:
--   reply     file to write the outcome to
--   deadline  don't touch the project after this time (os.time)
--   title     name of the undo step
--   items     the plugins in signal order, each a list of its formats, best first:
--             { prefix, ident, name }
-- The outcome is "no-track", "error", or "done" and a line for each item left out:
-- "not-found <number>" or "not-loaded <number>".

local function reply(status)
  local file = io.open(request.reply .. ".part", "w")
  if not file then return end
  file:write(status)
  file:close()
  os.rename(request.reply .. ".part", request.reply) -- never seen half written
end

-- REAPER runs a waiting script once it is free again, by which time the user has moved on.
if os.time() > request.deadline then return end

local function installed()
  local list, index = {}, 0
  while true do
    local ok, name, ident = reaper.EnumInstalledFX(index)
    if not ok then return list end
    list[#list + 1] = { name = name, ident = ident }
    index = index + 1
  end
end

local function starts(text, prefix) return text:sub(1, #prefix) == prefix end

-- "VST3: Pro-Q 4 (FabFilter)" and "VST3i: Kontakt 8 (Native Instruments)"
local function isNamed(fx, choice)
  return starts(fx.name, choice.prefix .. ": " .. choice.name .. " (")
    or starts(fx.name, choice.prefix .. "i: " .. choice.name .. " (")
end

local function find(list, choice)
  local matches = {}
  for _, fx in ipairs(list) do
    -- A bundle holding several plugins is listed as "path<id" for each of them.
    if choice.ident and (fx.ident == choice.ident or starts(fx.ident, choice.ident .. "<")) then
      matches[#matches + 1] = fx
    elseif not choice.ident and isNamed(fx, choice) then
      matches[#matches + 1] = fx
    end
  end
  if #matches == 1 then return matches[1] end
  for _, fx in ipairs(matches) do
    if isNamed(fx, choice) then return fx end
  end
end

-- Adds the item to the end of every selected track. Returns its position on the first one,
-- or nil and what went wrong.
local function add(list, choices, count)
  local found = false
  for _, choice in ipairs(choices) do
    local fx = find(list, choice)
    if fx then
      found = true
      local position = reaper.TrackFX_AddByName(reaper.GetSelectedTrack2(0, 0, true), fx.ident, false, -1)
      if position >= 0 then
        for index = 1, count - 1 do
          reaper.TrackFX_AddByName(reaper.GetSelectedTrack2(0, index, true), fx.ident, false, -1)
        end
        return position
      end
    end
  end
  return nil, found and "not-loaded" or "not-found"
end

local inserted = false

local function insert()
  local count = reaper.CountSelectedTracks2(0, true)
  if count == 0 then return "no-track" end

  local list, status, first = installed(), "done", nil
  for number, choices in ipairs(request.items) do
    local position, problem = add(list, choices, count)
    if position then
      inserted = true
      first = first or position
    else
      status = status .. "\n" .. problem .. " " .. number
    end
  end
  if first and count == 1 then
    -- 3 opens the plugin's own window; for a chain, 1 opens the track's FX list instead.
    reaper.TrackFX_Show(reaper.GetSelectedTrack2(0, 0, true), first, #request.items == 1 and 3 or 1)
  end
  return status
end

reaper.Undo_BeginBlock2(0)
local ran, status = pcall(insert)
reaper.Undo_EndBlock2(0, request.title, inserted and 2 or 0) -- 2: only track FX changed
reply(ran and status or "error")
