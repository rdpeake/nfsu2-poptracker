-- Runs the pack's scripts against a stand-in for PopTracker's Lua API: the rule
-- functions the locations call.
--
--     lua tests/room_test.lua [pack root]

local root = arg[1] or "."
package.path = root .. "/scripts/?.lua;" .. package.path

local failures = 0
local checks = 0
local function expect(ok, what)
    checks = checks + 1
    if not ok then
        failures = failures + 1
        print("FAIL: " .. what)
    end
end

-- ---- the stand-in -----------------------------------------------------------

AccessibilityLevel = { None = 0, Partial = 1, Inspect = 3, SequenceBreak = 5, Normal = 6, Cleared = 7 }

local objects = {}
local layout_loads = {}
local watches = {}

local JsonItem = {}
JsonItem.__index = JsonItem
function JsonItem:SetOverlay(text) self.overlay = text end
function JsonItem:SetOverlayFontSize(size) self.font = size end
function JsonItem:SetOverlayColor(colour) self.colour = colour end

-- A location section.
local function section_stand_in(code)
    local state = { ChestCount = 1, AvailableChestCount = 1 }
    local section = {}
    setmetatable(section, {
        __index = state,
        __newindex = function(_, key, value)
            if state[key] ~= value then
                state[key] = value
            end
        end,
    })
    return section
end

local function stand_in(code)
    if objects[code] == nil then
        if code:sub(1, 1) == "@" then
            objects[code] = section_stand_in(code)
        else
            objects[code] = setmetatable(
                { Active = false, AcquiredCount = 0, MaxCount = 99, CurrentStage = 0,
                  Type = code:match("^parts_") and "consumable" or "toggle" }, JsonItem)
        end
    end
    return objects[code]
end

-- A player clicking an option button: its state changes, then PopTracker
-- calls the watches for its code.
local function press(name, value)
    local spec = TABLES.options[name]
    local item = Tracker:FindObjectForCode(name)
    if spec.keys then
        for i, key in ipairs(spec.keys) do
            if key == value then
                item.CurrentStage = i - 1
            end
        end
    else
        item.Active = value == 1
    end
    for _, watch in ipairs(watches) do
        if watch.code == name then
            watch.callback(name)
        end
    end
end

Tracker = {
    AddItems = function() return true end,
    AddMaps = function() return true end,
    AddLocations = function() return true end,
    AddLayouts = function(_, file)
        layout_loads[#layout_loads + 1] = file
        return true
    end,
    FindObjectForCode = function(_, code)
        return stand_in(code)
    end,
}

ScriptHost = {
    AddWatchForCode = function(_, _, code, callback)
        watches[#watches + 1] = { code = code, callback = callback }
    end,
}

local real_print = print
print = function() end
dofile(root .. "/scripts/init.lua")
print = real_print

-- ---- no room: the buttons start at the apworld's defaults -----------------

local default_room = dofile(root .. "/tests/fixtures/default.lua")
for name, value in pairs(option_values()) do
    expect(default_room.slot_data.options[name] == value, string.format(
        "with no room, button %s is the default room's %s", name, tostring(value)))
end

-- Each button's text names the option and its value.
expect(Tracker:FindObjectForCode("race_sanity").overlay == "Race Sanity: " .. default_room.slot_data.options.race_sanity,
    "a choice button reads name: value (" .. Tracker:FindObjectForCode("race_sanity").overlay .. ")")
expect(Tracker:FindObjectForCode("per_race_checks").overlay == "Per-Race Checks: Yes",
    "a toggle button reads name: Yes")

local function shown_hidden()
    local n = 0
    for record in pairs(TABLES.pins) do
        if TABLES.hidden[record] and pin(tostring(record)) == 1 then
            n = n + 1
        end
    end
    return n
end
local hidden_total = 0
for record in pairs(TABLES.pins) do
    if TABLES.hidden[record] then
        hidden_total = hidden_total + 1
    end
end
expect(hidden_total > 0 and shown_hidden() == 0,
    "with no room and default buttons (hidden races not in AP), no hidden race shows")
press("hidden_races", "vanilla")
expect(Tracker:FindObjectForCode("hidden_races").overlay == "Hidden Races: vanilla", "a pressed button shows its new value")
expect(shown_hidden() == hidden_total, "hidden races vanilla with per-race checks: every hidden race (a check) shows")
press("per_race_checks", 0)
expect(shown_hidden() == 0, "hidden races vanilla, per-race checks off: no hidden race shows")
press("hidden_races", "unhidden")
expect(shown_hidden() == hidden_total, "hidden races unhidden: every hidden race shows")
press("per_race_checks", 1)
expect(shown_hidden() == hidden_total, "hidden races unhidden with per-race checks: every hidden race shows")
press("hidden_races", "not_ap")

local function parts_loaded()
    local last
    for _, file in ipairs(layout_loads) do
        if file:match("^layouts/part_config/") then
            last = file
        end
    end
    return last
end
local function part_loads()
    local n = 0
    for _, file in ipairs(layout_loads) do
        if file:match("^layouts/part_config/") then
            n = n + 1
        end
    end
    return n
end
-- Every layout load after the init, so a click is seen to reload one file:
-- PopTracker keeps the selected tabs over one reload, not over two.
local function press_loads(name, value)
    local before = #layout_loads
    press(name, value)
    return #layout_loads - before
end

expect(parts_loaded() == TABLES.part_config_files.career_progressive and part_loads() == 1,
    "the init imports the default buttons' part configuration once, and the first swap reloads nothing")
local loads = part_loads()
press("race_sanity", "full")
press("race_sanity", "by_stage_and_type")
expect(part_loads() == loads, "a button that does not change the part configuration reloads nothing")
expect(press_loads("perf_progressive", 0) == 1, "a perf_progressive click reloads one layout file")
expect(parts_loaded() == TABLES.part_config_files.career_each, "individual parts load one item per part")
expect(press_loads("perf_sanity", "per_car") == 1, "a perf_sanity click reloads one layout file")
expect(parts_loaded() == TABLES.part_config_files.per_car_each, "per_car individual parts load the per-car grids")
expect(press_loads("perf_progressive", 1) == 1, "a perf_progressive click reloads one layout file")
expect(parts_loaded() == TABLES.part_config_files.per_car_progressive, "per_car progressive parts load a row per slot")
expect(press_loads("perf_sanity", "off") == 1, "a perf_sanity click reloads one layout file")
expect(parts_loaded() == TABLES.part_config_files.off, "perf_sanity off loads no part items")
expect(press_loads("perf_sanity", "career") == 1, "a perf_sanity click reloads one layout file")
expect(parts_loaded() == TABLES.part_config_files.career_progressive, "back to the defaults")
loads = part_loads()
press("perf_sanity", "career")
expect(part_loads() == loads, "the same configuration again reloads nothing")

if failures > 0 then
    print(string.format("%d room checks failed", failures))
    os.exit(1)
end
print(string.format("%d room checks pass", checks))
