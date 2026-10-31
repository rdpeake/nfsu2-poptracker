-- Runs the pack's scripts against a stand-in for PopTracker's Lua API: the
-- room checks at connect, the item and location handlers, and the rule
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
local lua_items = {}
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
        for _, item in ipairs(lua_items) do
            if item.CanProvideCodeFunc and item.CanProvideCodeFunc(item, code) then
                return item
            end
        end
        return stand_in(code)
    end,
}

ScriptHost = {
    AddWatchForCode = function(_, _, code, callback)
        watches[#watches + 1] = { code = code, callback = callback }
    end,
    -- A Lua item counts its change events: like PopTracker's, a write of the
    -- value it already has (Name, Icon, IconMods, the overlay) emits none.
    CreateLuaItem = function()
        local state = { overlay = "", changes = 0 }
        local item = {}
        local function set(key, value)
            if state[key] ~= value then
                state[key] = value
                state.changes = state.changes + 1
            end
        end
        function state.SetOverlay(_, text) set("overlay", text) end
        function state.SetOverlayColor(_, colour) set("colour", colour) end
        function state.SetOverlayAlign(_, align) set("align", align) end
        function state.SetOverlayFontSize(_, size) set("font", size) end
        setmetatable(item, {
            __index = state,
            __newindex = function(_, key, value)
                if key == "Name" or key == "Icon" or key == "IconMods" then
                    set(key, value)
                else
                    state[key] = value
                end
            end,
        })
        lua_items[#lua_items + 1] = item
        return item
    end,
}

ImageReference = {
    FromPackRelativePath = function(_, path) return path end,
}

local handlers = {}
Archipelago = {
    AddClearHandler = function(_, _, f) handlers.clear = f end,
    AddItemHandler = function(_, _, f) handlers.item = f end,
    AddLocationHandler = function(_, _, f) handlers.location = f end,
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

-- ---- a room without tracker support ---------------------------------------

Archipelago.CheckedLocations = {}
Archipelago.MissingLocations = {}
handlers.clear({ version = 3, race_order = "shuffled" })
expect(Tracker:FindObjectForCode("status").Name:find("No tracker data", 1, true) ~= nil,
    "a room without `tracker` says it has no tracker data")
expect(race("70") == AccessibilityLevel.Inspect, "without tracker data a pin has no logic")
for record in pairs(TABLES.pins) do
    local want = TABLES.hidden[record] and 0 or 1
    expect(pin(tostring(record)) == want, string.format(
        "without tracker data and default buttons record %d is %s", record, want == 1 and "shown" or "hidden"))
end

-- ---- which pins a tracked room shows -------------------------------------

local no_hidden = 0
for location in pairs(default_room.slot_data.tracker.races) do
    if TABLES.race_locations[tonumber(location)].hidden then
        no_hidden = no_hidden + 1
    end
end
expect(no_hidden == 0, "hidden_races: not_ap gives the default fixture no hidden-race checks")

local fixture = dofile(root .. "/tests/fixtures/hidden_vanilla.lua")

-- The records slot data names, and whether each shown pin is one of them.
local function shown_matches(slot_data, label)
    local named = {}
    for _, record in pairs(slot_data.tracker.races) do
        named[record] = true
    end
    local hidden_shown = 0
    for record in pairs(TABLES.pins) do
        local want = named[record] and 1 or 0
        expect(pin(tostring(record)) == want, string.format(
            "%s: record %d is %s", label, record, want == 1 and "shown" or "hidden"))
        if want == 1 and TABLES.hidden[record] then
            hidden_shown = hidden_shown + 1
        end
    end
    return hidden_shown
end

Archipelago.CheckedLocations = {}
Archipelago.MissingLocations = fixture.locations
handlers.clear(fixture.slot_data)
local hidden_checks = 0
for location in pairs(fixture.slot_data.tracker.races) do
    if TABLES.race_locations[tonumber(location)].hidden then
        hidden_checks = hidden_checks + 1
    end
end
expect(hidden_checks > 0, "hidden_races: vanilla gives the fixture hidden-race checks")
expect(shown_matches(fixture.slot_data, "hidden checks") == hidden_checks,
    "a room with hidden-race checks shows exactly those hidden races")

-- The same room without its hidden-race checks shows no hidden race.
local plain = {}
for k, v in pairs(fixture.slot_data) do
    plain[k] = v
end
plain.tracker = {}
for k, v in pairs(fixture.slot_data.tracker) do
    plain.tracker[k] = v
end
plain.tracker.races = {}
for location, record in pairs(fixture.slot_data.tracker.races) do
    if not TABLES.race_locations[tonumber(location)].hidden then
        plain.tracker.races[location] = record
    end
end
handlers.clear(plain)
expect(shown_matches(plain, "no hidden checks") == 0,
    "a room without hidden-race checks shows no hidden race")

-- A shared marker shows while any of its records does.
local marker = {}
for record, code in pairs(TABLES.pins) do
    local name = code:match("^@(.-)/")
    marker[name] = marker[name] or {}
    table.insert(marker[name], tostring(record))
end
local shared = 0
for _, records in pairs(marker) do
    if #records > 1 then
        shared = shared + 1
        local any = 0
        for _, record in ipairs(records) do
            if pin(record) == 1 then
                any = 1
            end
        end
        expect(pin(table.unpack(records)) == any, "a shared marker shows while any record does")
    end
end
expect(shared > 0, "the map has shared markers")

-- ---- a room whose id scheme differs ----------------------------------------

local other = {}
for k, v in pairs(fixture.slot_data) do
    other[k] = v
end
other.id_scheme = { version = 1, hash = "0000000000000000" }
handlers.clear(other)
expect(Tracker:FindObjectForCode("status").Name:find("0000000000000000", 1, true) ~= nil
    and Tracker:FindObjectForCode("status").Name:find(TABLES.id_scheme.hash, 1, true) ~= nil,
    "an id scheme mismatch names both schemes")
expect(not LOGIC.ready, "an id scheme mismatch tracks no logic")

-- ---- a tracked room --------------------------------------------------------

Archipelago.CheckedLocations = {}
Archipelago.MissingLocations = fixture.locations
handlers.clear(fixture.slot_data)
expect(LOGIC.ready, "a room with tracker data is tracked")
expect(Tracker:FindObjectForCode("status").Name:find("Tracking", 1, true) ~= nil, "the status says the room is tracked")

local point = fixture.points[#fixture.points]
local index = 0
for id, count in pairs(point.items) do
    for _ = 1, count do
        index = index + 1
        handlers.item(index, id, "")
    end
end
local expected = {}
for _, id in ipairs(point.out_of_logic) do
    expected[id] = AccessibilityLevel.SequenceBreak
end
for _, id in ipairs(point.in_logic) do
    expected[id] = AccessibilityLevel.Normal
end

local races = 0
for _, id in ipairs(fixture.locations) do
    local record = LOGIC.record_of[id]
    if record ~= nil and TABLES.pins[record] then
        races = races + 1
        local want = expected[id] or AccessibilityLevel.None
        expect(race(tostring(record)) == want,
            string.format("pin of record %d (location %d) has the apworld's colour", record, id))
        expect(pin(tostring(record)), string.format("record %d's pin is shown", record))
    end
end
expect(races > 0, "the fixture reaches pins")

-- Flipping a button redraws logic for the same room and items.
local function colours()
    local out = {}
    for _, id in ipairs(fixture.locations) do
        local record = LOGIC.record_of[id]
        if record ~= nil and TABLES.pins[record] then
            out[id] = race(tostring(record))
        end
    end
    return out
end
local function changed(before, after)
    local n = 0
    for id, value in pairs(before) do
        if after[id] ~= value then
            n = n + 1
        end
    end
    return n
end
local base = colours()
press("race_sanity", "full")
expect(changed(base, colours()) > 0, "race_sanity full changes which races are in logic")
press("race_sanity", "by_stage_and_type")
expect(changed(base, colours()) == 0, "race_sanity back restores the room's logic")
press("stage_exit_checks", "missable")
expect(changed(base, colours()) > 0, "stage_exit_checks missable changes the hidden and late win checks")
press("stage_exit_checks", "auto_send")
expect(changed(base, colours()) == 0, "stage_exit_checks back restores the room's logic")

-- ---- part items ----------------------------------------------------------

local item_of = {}
for id, code in pairs(TABLES.part_item_codes) do
    item_of[code] = id
end
local function count(code)
    return objects[code] and objects[code].AcquiredCount or 0
end
local function active(code)
    return objects[code] ~= nil and objects[code].Active == true
end

-- career, progressive (default room): a copy advances its category only.
local before = {}
for category = 0, 8 do
    before[category] = count("parts_" .. category)
end
handlers.item(9001, item_of["parts_3"], "")
expect(count("parts_3") == before[3] + 1, "a progressive copy advances its category")
for category = 0, 8 do
    if category ~= 3 then
        expect(count("parts_" .. category) == before[category], "other categories stay")
    end
    expect(count("parts_2_" .. category) == 0, "a career item lights no garage slot")
end

-- per_car, progressive: a slot-2 copy advances slot 2's category only.
local per_car_progressive = dofile(root .. "/tests/fixtures/per_car_progressive.lua")
Archipelago.MissingLocations = per_car_progressive.locations
handlers.clear(per_car_progressive.slot_data)
expect(parts_loaded() == TABLES.part_config_files.per_car_progressive, "a per_car progressive room loads its part items")
handlers.item(1, item_of["parts_2_3"], "")
expect(count("parts_2_3") == 1, "a slot-2 progressive copy advances slot 2's category")
expect(count("parts_1_3") == 0 and count("parts_3_3") == 0 and count("parts_3") == 0,
    "a slot-2 progressive copy advances no other slot")

-- per_car, individual: a slot-2 part lights only slot 2's.
local per_car = dofile(root .. "/tests/fixtures/per_car.lua")
Archipelago.MissingLocations = per_car.locations
handlers.clear(per_car.slot_data)
expect(parts_loaded() == TABLES.part_config_files.per_car_each, "a per_car individual room loads its part items")
local slot_code
for code in pairs(item_of) do
    if code:match("^part_2_") then
        slot_code = code
        break
    end
end
local part_id = slot_code:match("^part_2_(%d+)$")
handlers.item(1, item_of[slot_code], "")
expect(active(slot_code), "a slot-2 part lights slot 2's item")
for slot = 1, 5 do
    if slot ~= 2 then
        expect(not active("part_" .. slot .. "_" .. part_id), "a slot-2 part lights no other slot")
    end
end
expect(not active("part_" .. part_id), "a slot-2 part lights no career item")

Archipelago.MissingLocations = fixture.locations
handlers.clear(fixture.slot_data)

-- a checked location clears its section
local some_race
for location, record in pairs(LOGIC.record_of) do
    if TABLES.pins[record] then
        some_race = location
        break
    end
end
handlers.location(some_race, "")
local code = TABLES.pins[LOGIC.record_of[some_race]]
expect(objects[code].AvailableChestCount == 0, "a checked race clears its pin section")

if failures > 0 then
    print(string.format("%d room checks failed", failures))
    os.exit(1)
end
print(string.format("%d room checks pass (%d pins)", checks, races))
