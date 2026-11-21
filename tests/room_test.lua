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
Highlight = { Avoid = -1, None = 0, NoPriority = 1, Unspecified = 2, Priority = 3 }

local objects = {}
local layout_loads = {}
local lua_items = {}
local watches = {}

local JsonItem = {}
JsonItem.__index = JsonItem
function JsonItem:SetOverlay(text) self.overlay = text end
function JsonItem:SetOverlayFontSize(size) self.font = size end
function JsonItem:SetOverlayColor(colour) self.colour = colour end

local frame_handlers = {}
local section_handlers = {}

-- A location section: a write that changes it calls the section-changed handlers.
local function section_stand_in(code)
    local state = { ChestCount = 1, AvailableChestCount = 1, Highlight = Highlight.None, FullID = code:sub(2) }
    local section = {}
    setmetatable(section, {
        __index = state,
        __newindex = function(_, key, value)
            if state[key] ~= value then
                state[key] = value
                for _, handler in ipairs(section_handlers) do
                    handler(section)
                end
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
    AddOnFrameHandler = function(_, _, handler)
        frame_handlers[#frame_handlers + 1] = handler
    end,
    AddOnLocationSectionChangedHandler = function(_, _, handler)
        section_handlers[#section_handlers + 1] = handler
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

-- PopTracker calls every handler registered for an event, in order.
local handlers = {}
local function each_handler(list)
    return function(...)
        for _, f in ipairs(list) do
            f(...)
        end
    end
end
local retrieved_handlers, set_reply_handlers, bounced_handlers = {}, {}, {}
handlers.retrieved = each_handler(retrieved_handlers)
handlers.set_reply = each_handler(set_reply_handlers)
handlers.bounced = each_handler(bounced_handlers)
Archipelago = {
    AddClearHandler = function(_, _, f) handlers.clear = f end,
    AddItemHandler = function(_, _, f) handlers.item = f end,
    AddLocationHandler = function(_, _, f) handlers.location = f end,
    AddRetrievedHandler = function(_, _, f) table.insert(retrieved_handlers, f) end,
    AddSetReplyHandler = function(_, _, f) table.insert(set_reply_handlers, f) end,
    AddBouncedHandler = function(_, _, f) table.insert(bounced_handlers, f) end,
    SetNotify = function(_, keys) handlers.notified = keys end,
    Get = function(_, keys) handlers.asked = keys end,
    PlayerNumber = 1,
    TeamNumber = 0,
}

local real_print = print
print = function() end
dofile(root .. "/scripts/init.lua")
print = real_print

-- PopTracker draws a frame: the frame handlers run.
local function frame()
    for _, handler in ipairs(frame_handlers) do
        handler(0)
    end
end

-- The sponsor slot items, by code.
local function slot_items()
    local out = {}
    for _, codes in pairs(TABLES.item_codes.slot) do
        for _, code in pairs(codes) do
            out[code] = Tracker:FindObjectForCode(code)
        end
    end
    return out
end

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
expect(Tracker:FindObjectForCode("follow_offers").overlay == "Follow the Game's Offers: No", "a view button reads name: No")

-- Each part check's kind: a career check, or one garage slot's.
local part_kind = {}
for _, part in pairs(TABLES.parts) do
    if part.location then
        part_kind[part.location] = "career"
    end
    for _, location in pairs(part.cars or {}) do
        part_kind[location] = "per_car"
    end
end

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
local sponsor_slot = next(TABLES.sponsor_locations)
local slot_stage = TABLES.sponsor_locations[sponsor_slot][1]
expect(at(tostring(sponsor_slot)), "sponsor slots show under per_slot")
press("sponsor_races", "all_plain")
expect(not at(tostring(sponsor_slot)), "all_plain hides the sponsor slots")
press("sponsor_races", "per_slot")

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
    for _, stage_offers in pairs(slot_data.tracker.sponsor_offers or {}) do
        for _, offer in ipairs(stage_offers) do
            for _, record in ipairs(offer.races) do
                named[record] = true
            end
        end
    end
    for _, seed_stage in pairs(slot_data.tracker.stages) do
        for _, league_race in ipairs(seed_stage.league) do
            named[league_race[1]] = true
        end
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

local races, board = 0, 0
for _, id in ipairs(fixture.locations) do
    local record = LOGIC.record_of[id]
    if record ~= nil and TABLES.pins[record] then
        races = races + 1
        local want = expected[id] or AccessibilityLevel.None
        expect(race(tostring(record)) == want,
            string.format("pin of record %d (location %d) has the apworld's colour", record, id))
        expect(pin(tostring(record)), string.format("record %d's pin is shown", record))
    elseif part_kind[id] then
        board = board + 1
        local want = expected[id] or AccessibilityLevel.None
        expect(check(tostring(id)) == want,
            string.format("part check %d has the apworld's colour", id))
        expect(part_shown(tostring(id)), string.format("part check %d is shown", id))
    elseif TABLES.board_sections[id] then
        board = board + 1
        local want = expected[id] or AccessibilityLevel.None
        expect(check(tostring(id)) == want,
            string.format("board check %d has the apworld's colour", id))
        expect(at(tostring(id)), string.format("board check %d is shown", id))
    end
end
expect(races > 0 and board > 0, "the fixture reaches both pins and board checks")

-- Flipping a button redraws logic for the same room and items.
local function colours()
    local out = {}
    for _, id in ipairs(fixture.locations) do
        local record = LOGIC.record_of[id]
        if record ~= nil and TABLES.pins[record] then
            out[id] = race(tostring(record))
        elseif TABLES.board_sections[id] then
            out[id] = check(tostring(id))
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

-- ---- hints ---------------------------------------------------------------

expect(handlers.notified and handlers.notified[1] == "_read_hints_0_1"
    and handlers.asked and handlers.asked[1] == "_read_hints_0_1",
    "connecting asks for and watches the slot's hints")

local function highlight(code)
    return objects[code] and objects[code].Highlight or Highlight.None
end

-- An unchecked race on a marker shared with other records.
local shared_race, shared_code
for location, record in pairs(LOGIC.record_of) do
    local code = TABLES.pins[record]
    local name = code and code:match("^@(.-)/")
    if name and #(marker[name] or {}) > 1 and not LOGIC.checked[location] then
        shared_race, shared_code = location, code
        break
    end
end
local found_race
for location, record in pairs(LOGIC.record_of) do
    if location ~= shared_race and TABLES.pins[record] and not LOGIC.checked[location] then
        found_race = location
        break
    end
end
local win_location
for location in pairs(TABLES.wins) do
    if LOGIC:location_exists(location) and not LOGIC.checked[location] then
        win_location = location
        break
    end
end
handlers.retrieved("_read_hints_0_1", {
    { receiving_player = 1, finding_player = 1, location = shared_race, item = 1,
      found = false, status = 30 },
    { receiving_player = 1, finding_player = 1, location = found_race, item = 1,
      found = true, status = 40 },
    { receiving_player = 1, finding_player = 1, location = win_location, item = 1,
      found = false, status = 20 },
    { receiving_player = 1, finding_player = 2, location = found_race, item = 1,
      found = false, status = 30 },
})
expect(highlight(shared_code) == Highlight.None, "hints are drawn on the next frame")
frame()
expect(highlight(shared_code) == Highlight.Priority, "a priority hint highlights its race's section")
local name = shared_code:match("^@(.-)/")
for _, record in ipairs(marker[name]) do
    local code = TABLES.pins[tonumber(record)]
    if code ~= shared_code then
        expect(highlight(code) == Highlight.None, "the other races on a shared marker stay plain")
    end
end
expect(highlight(TABLES.pins[LOGIC.record_of[found_race]]) == Highlight.None,
    "a found hint, or one on another slot's location, is not drawn")
local win_code = TABLES.board_sections[win_location]
expect(highlight(win_code) == Highlight.Avoid, "an avoid hint highlights its board section")
handlers.location(shared_race, "")
frame()
expect(highlight(shared_code) == Highlight.None, "checking a hinted location clears its highlight")
handlers.set_reply("_read_hints_0_1", {}, nil)
frame()
expect(highlight(win_code) == Highlight.None, "a hint that disappears clears its highlight")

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
for location, kind in pairs(part_kind) do
    local per_slot = TABLES.board_sections[location]:match("%(Slot %d%)$") ~= nil
    expect(per_slot == (kind == "per_car"), string.format("part check %d's section names its slot", location))
    expect(part_shown(tostring(location)) == LOGIC:location_exists(location),
        "a part check's section shows exactly while the room has it")
end

Archipelago.MissingLocations = fixture.locations
handlers.clear(fixture.slot_data)

local card = Tracker:FindObjectForCode("stage1")
expect(card.overlay:match("^%d+/%d+$") ~= nil and card.Name:find("Races won", 1, true) ~= nil,
    "a stage card's badge counts the races open, its tooltip the races won: " .. card.overlay)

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

-- ---- the career board ----------------------------------------------------

-- The career tab's map in the part configuration loaded last.
local board_map_of = {}
for config, file in pairs(TABLES.part_config_files) do
    board_map_of[file] = io.open(root .. "/" .. file):read("a"):match('"career_board": {[^}]-"maps": %[%s*"([^"]+)"')
end
local function board_loaded()
    return board_map_of[parts_loaded()], part_loads()
end

-- The board is what keeps one part configuration's pins off screen under
-- another: each perf_sanity value loads its own board, from a button or from
-- a room's slot data, and each board's map holds only that value's part pins.
local part_pin_maps = {}
local career_json = io.open(root .. "/locations/career.json"):read("a")
for name, map in career_json:gmatch('"name": "(Performance parts: [^"]+)",%s*"map_locations": %[%s*{%s*"map": "([^"]+)"') do
    local variant = name:match("%(Car %d%)$") and "per_car" or "career"
    part_pin_maps[map] = part_pin_maps[map] or {}
    part_pin_maps[map][variant] = (part_pin_maps[map][variant] or 0) + 1
end
local function board_holds(variant)
    local pins = part_pin_maps[board_loaded()]
    if variant == "off" then
        return pins == nil
    end
    local other = variant == "career" and "per_car" or "career"
    local want = variant == "career" and 9 or 45
    return pins ~= nil and pins[variant] == want and pins[other] == nil
end
for config, file in pairs(TABLES.part_config_files) do
    expect(board_map_of[file] ~= nil, "part configuration " .. config .. " defines the career board")
end

press("perf_progressive", 0)
expect(board_holds("career"), "perf_progressive keeps the per-category board")
press("perf_sanity", "per_car")
expect(board_holds("per_car"), "perf_sanity per_car loads the per-car board, its 45 per-car pins only")
press("perf_progressive", 1)
expect(board_holds("per_car"), "perf_progressive keeps the per-car board")
press("perf_sanity", "off")
expect(board_holds("off"), "perf_sanity off loads the board without part pins")
press("perf_sanity", "career")
expect(board_holds("career"), "perf_sanity career loads the per-category board, its 9 category pins only")
for _, sanity in ipairs(TABLES.options.perf_sanity.keys) do
    local variant = (sanity == "career" or sanity == "per_car") and sanity or "off"
    press("perf_sanity", sanity)
    expect(board_holds(variant), "the perf_sanity button " .. sanity .. " loads its board")
    local room = {}
    for k, v in pairs(per_car.slot_data) do
        room[k] = v
    end
    room.options = {}
    for k, v in pairs(per_car.slot_data.options) do
        room.options[k] = v
    end
    room.options.perf_sanity = sanity
    press("perf_sanity", sanity == "off" and "career" or "off")
    Archipelago.MissingLocations = per_car.locations
    local before = #layout_loads
    handlers.clear(room)
    expect(board_holds(variant), "a room with perf_sanity " .. sanity .. " loads its board")
    expect(#layout_loads - before <= 1, "a room's slot data reloads at most one layout file")
end
press("perf_sanity", "career")

Archipelago.MissingLocations = per_car.locations
handlers.clear(per_car.slot_data)
expect(board_holds("per_car"), "a per_car room loads the per-car board")
local board_loads = select(2, board_loaded())
handlers.clear(per_car.slot_data)
expect(select(2, board_loaded()) == board_loads, "reconnecting to the same room reloads no board")

-- Under per_car each part pin is one garage slot's one category: every part
-- check of that slot and category, and nothing else.
local pin_of = {}
local pin_checks = {}
local parts_in = {}
for _, part in pairs(TABLES.parts) do
    parts_in[part.category] = (parts_in[part.category] or 0) + 1
    for slot, location in pairs(part.cars or {}) do
        local pin_name = TABLES.board_sections[location]:match("^@(.-)/")
        local key = part.category .. "/" .. slot
        expect(pin_name:match(string.format("%%(Car %d%%)$", slot + 1)) and (pin_of[key] == nil or pin_of[key] == pin_name),
            string.format("part check %d is on its slot and category's pin (%s)", location, pin_name))
        pin_of[key] = pin_name
        pin_checks[pin_name] = pin_checks[pin_name] or { n = 0, category = part.category }
        expect(pin_checks[pin_name].category == part.category, pin_name .. " holds one category")
        pin_checks[pin_name].n = pin_checks[pin_name].n + 1
    end
end
local car_pins = 0
for pin_name, held in pairs(pin_checks) do
    car_pins = car_pins + 1
    expect(held.n == parts_in[held.category], string.format("%s holds each of its category's %d parts once", pin_name,
        parts_in[held.category]))
end
expect(car_pins == 45, string.format("the per-car board has 5 x 9 part pins (%d)", car_pins))

-- Win sections are listed in rung order.
local board_json = io.open(root .. "/locations/career.json"):read("a")
local last_win, ordered, win_sections = 0, true, 0
for name in board_json:gmatch('"name": "([^"]+)"') do
    local n = tonumber(name:match("^Win (%d+)$"))
    if n then
        win_sections = win_sections + 1
        ordered = ordered and n == last_win + 1
        last_win = n
    else
        last_win = 0
    end
end
expect(win_sections > 0 and ordered, "every win pin lists Win 1, Win 2, ... in order")

-- A ladder mid-stage: wins 1..k sent, the rest open.
Archipelago.MissingLocations = fixture.locations
handlers.clear(fixture.slot_data)
index = 0
for id, n in pairs(point.items) do
    for _ = 1, n do
        index = index + 1
        handlers.item(index, id, "")
    end
end
local ladder = {}
for location, win in pairs(TABLES.wins) do
    if win[1] == 3 and win[2] == "regular_wins" and TABLES.board_sections[location] then
        ladder[win[3]] = location
    end
end
local function rung_shown(n)
    return rung(tostring(ladder[n]))
end
local function shown_rungs()
    local out = {}
    for n = 1, #ladder do
        if rung_shown(n) then
            out[#out + 1] = n
        end
    end
    return table.concat(out, ",")
end
expect(#ladder == 35, "stage 3 has 35 race-win rungs")
expect(shown_rungs():match("^1,?") ~= nil, "nothing sent: Win 1 is the next rung")
for n = 1, 12 do
    handlers.location(ladder[n], "")
end
local next_in_logic = LOGIC:in_logic(ladder[13])
local shown = shown_rungs()
if next_in_logic then
    expect(shown == "12,13", "12 wins sent, 13 in logic: Win 12 (ticked) and Win 13 show (" .. shown .. ")")
else
    local first
    for n = 14, 35 do
        if first == nil and LOGIC:in_logic(ladder[n]) then
            first = n
        end
    end
    local want = "12,13" .. (first and ("," .. first) or "")
    expect(shown == want, "12 wins sent: Win 12, Win 13 and the first in logic show (" .. shown .. ")")
end
handlers.location(ladder[20], "")
expect(shown_rungs() == shown, "a rung sent out of order moves nothing")
local in_logic = LOGIC.in_logic
LOGIC.in_logic = function(self, location)
    local n = TABLES.wins[location] and TABLES.wins[location][3]
    if TABLES.wins[location] and TABLES.wins[location][1] == 3 then
        return n == 15 or n == 16
    end
    return in_logic(self, location)
end
expect(shown_rungs() == "12,13,15", "the next rung out of logic: the first in logic shows too ("
    .. shown_rungs() .. ")")
LOGIC.in_logic = in_logic
handlers.retrieved("_read_hints_0_1", {
    { receiving_player = 1, finding_player = 1, location = ladder[30], item = 1,
      found = false, status = 30 },
})
frame()
expect(rung_shown(30), "a hinted win rung is shown")
expect(highlight(TABLES.board_sections[ladder[30]])
    == Highlight.Priority,
    "the hinted rung's section is highlighted")
handlers.set_reply("_read_hints_0_1", {}, nil)
frame()
expect(not rung_shown(30), "a rung whose hint is gone hides again")
for n = 1, 35 do
    handlers.location(ladder[n], "")
end
local top = 0
for n = 1, 35 do
    if LOGIC:location_exists(ladder[n]) then
        top = n
    end
end
expect(shown_rungs() == tostring(top), "every win sent: only the room's top rung shows, ticked ("
    .. shown_rungs() .. ")")

-- ---- what blocks a stage's clear ---------------------------------------

-- Connect to a fixture's room with every item of a point but those `left_out`.
local function connect(room, items, left_out)
    Archipelago.CheckedLocations = {}
    Archipelago.MissingLocations = room.locations
    handlers.clear(room.slot_data)
    local n = 0
    for id, copies in pairs(items) do
        if not left_out[id] then
            for _ = 1, copies do
                n = n + 1
                handlers.item(n, id, "")
            end
        end
    end
    frame()
end

local function marked_slot_items()
    local out = {}
    for code, item in pairs(slot_items()) do
        if item.overlay == "!" then
            out[code] = true
        end
    end
    return out
end

local default_last = default_room.points[#default_room.points]
connect(default_room, default_last.items, {})
local marked_before = marked_slot_items()
local blocked_stage, slot_id
for stage = 1, 5 do
    local needs = LOGIC.stage_needs[stage]
    if blocked_stage == nil and LOGIC.cleared[stage] and needs and #needs.slot_items > 0 then
        blocked_stage, slot_id = stage, needs.slot_items[#needs.slot_items]
    end
end
expect(blocked_stage ~= nil, "the default room's last point clears a stage that needs sponsor slot items")
connect(default_room, default_last.items, { [slot_id] = true })
local slot_name = TABLES.item_names[slot_id]
local slot_code = TABLES.item_codes.slot[blocked_stage][#LOGIC.stage_needs[blocked_stage].slot_items]
local lines, missing = LOGIC:clear_needs(blocked_stage)
expect(not LOGIC.cleared[blocked_stage] and #missing == 1 and missing[1] == slot_id and #lines == 1
    and lines[1] == slot_name,
    string.format("stage %d's clear waits only on %s (%s)", blocked_stage, slot_name, table.concat(lines, "; ")))
local stage_card = Tracker:FindObjectForCode("stage" .. blocked_stage)
local blocked_target = LOGIC.stage_needs[blocked_stage].target
expect(stage_card.Name:find("Needs: " .. slot_name, 1, true) ~= nil
    and stage_card.overlay == string.format("%d/%d", blocked_target, blocked_target) and stage_card.colour == "#ffb040",
    "the stage card names the missing slot item and its badge is a full, orange count: " .. stage_card.overlay)
local slot_item = Tracker:FindObjectForCode(slot_code)
expect(slot_item.ItemState ~= nil and slot_item.overlay == "!"
    and slot_item.Name:find("hint it", 1, true) ~= nil,
    "the missing slot item is marked \"!\" and its tooltip says to hint it: " .. slot_item.Name)
local newly_marked = {}
for code in pairs(marked_slot_items()) do
    if not marked_before[code] then
        newly_marked[#newly_marked + 1] = code
    end
end
expect(#newly_marked == 1 and newly_marked[1] == slot_code, string.format(
    "leaving it out marks it and no other slot item (%s)", table.concat(newly_marked, ", ")))
handlers.item(9999, slot_id, "")
frame()
expect(LOGIC.cleared[blocked_stage] and slot_item.overlay == "" and slot_item.ItemState.held
    and stage_card.colour == "#40ff40",
    "receiving it clears the stage, lights the item and drops the mark")

-- ---- URL league pins -------------------------------------------------------

local function league_pins(room)
    local open_seen, short_seen, spent_seen = 0, 0, 0
    for _, step in ipairs(room.points) do
        connect(room, step.items, {})
        for record, league in pairs(LOGIC.league) do
            if LOGIC.race[record] == nil and league.wins ~= nil and LOGIC:reached(league.stage)
                    and LOGIC:region_open(record) then
                local want = AccessibilityLevel.None
                if LOGIC.opened[league.stage] >= league.wins then
                    want = AccessibilityLevel.Normal
                elseif LOGIC.out_of_logic.opened[league.stage] >= league.wins then
                    want = AccessibilityLevel.SequenceBreak
                end
                expect(race(tostring(record)) == want and pin(tostring(record)) == 1, string.format(
                    "%s: league race %d at %d wins, %d races open: %d", room.case, record, league.wins,
                    LOGIC.opened[league.stage], race(tostring(record))))
                if want == AccessibilityLevel.Normal then
                    open_seen = open_seen + 1
                elseif want == AccessibilityLevel.None then
                    short_seen = short_seen + 1
                end
            end
        end
    end
    for record, league in pairs(LOGIC.league) do
        if LOGIC.race[record] == nil and league.wins ~= nil and race(tostring(record)) == AccessibilityLevel.Normal then
            for _, location in ipairs(LOGIC.url_checks[league.stage]) do
                handlers.location(location, "")
            end
            expect(Tracker:FindObjectForCode(TABLES.pins[record]).AvailableChestCount == 0,
                "every URL win of its stage sent: a league race's pin is cleared")
            spent_seen = spent_seen + 1
            break
        end
    end
    expect(open_seen > 0 and short_seen > 0 and spent_seen > 0, string.format(
        "%s: league pins open past their threshold (%d) and not before it (%d)", room.case, open_seen, short_seen))
end
league_pins(default_room)
league_pins(dofile(root .. "/tests/fixtures/full_missable.lua"))

-- The league races of a stage that have no check of their own.
local function league_only(stage)
    local out = {}
    for record, league in pairs(LOGIC.league) do
        if league.stage == stage and LOGIC.race[record] == nil and TABLES.pins[record] then
            out[#out + 1] = record
        end
    end
    return out
end

local function url_wins_of(room, stage)
    local out = {}
    local exists = {}
    for _, id in ipairs(room.locations) do
        exists[id] = true
    end
    for location, win in pairs(TABLES.wins) do
        if win[1] == stage and win[2] == "url_wins" and exists[location] then
            out[#out + 1] = location
        end
    end
    return out
end

-- Reconnecting to a room whose stage 2 URL wins are all sent, with a race and
-- a race win sent too: the room's checked locations come back cleared.
local reconnect_checked = url_wins_of(default_room, 2)
local reconnect_race
for location, record in pairs(default_room.slot_data.tracker.races) do
    if TABLES.pins[record] and reconnect_race == nil then
        reconnect_race = tonumber(location)
        reconnect_checked[#reconnect_checked + 1] = reconnect_race
    end
end
local reconnect_win
for location, win in pairs(TABLES.wins) do
    if win[1] == 3 and win[2] == "regular_wins" and win[3] == 1 then
        reconnect_win = location
    end
end
reconnect_checked[#reconnect_checked + 1] = reconnect_win
Archipelago.CheckedLocations = reconnect_checked
local reconnect_missing = {}
local in_reconnect = {}
for _, id in ipairs(reconnect_checked) do
    in_reconnect[id] = true
end
for _, id in ipairs(default_room.locations) do
    if not in_reconnect[id] then
        reconnect_missing[#reconnect_missing + 1] = id
    end
end
Archipelago.MissingLocations = reconnect_missing
local connect_refreshes = 0
local counted_refresh = refresh_panel
refresh_panel = function()
    connect_refreshes = connect_refreshes + 1
    counted_refresh()
end
handlers.clear(default_room.slot_data)
frame()
refresh_panel = counted_refresh
expect(connect_refreshes == 1, string.format("a connect refreshes the panel once (%d)", connect_refreshes))
local spent = league_only(2)
expect(#reconnect_checked > 3 and #spent > 0, "the reconnect scenario sends stage 2's URL wins")
for _, record in ipairs(spent) do
    expect(Tracker:FindObjectForCode(TABLES.pins[record]).AvailableChestCount == 0, string.format(
        "reconnecting with every stage 2 URL win sent: league race %d's pin is cleared", record))
end
for _, record in ipairs(league_only(3)) do
    expect(Tracker:FindObjectForCode(TABLES.pins[record]).AvailableChestCount == 1, string.format(
        "reconnecting: stage 3's league race %d keeps its pin while its URL wins are open", record))
end
expect(Tracker:FindObjectForCode(TABLES.pins[LOGIC.record_of[reconnect_race]]).AvailableChestCount == 0,
    "reconnecting: a sent race's pin is cleared")
local reconnect_win_code = TABLES.board_sections[reconnect_win]
expect(Tracker:FindObjectForCode(reconnect_win_code).AvailableChestCount == 0,
    "reconnecting: a sent win's board section is cleared")
for _, id in ipairs(reconnect_checked) do
    expect(LOGIC.checked[id], string.format("reconnecting: location %d is checked in logic", id))
end
-- PopTracker's resync: the clear, then every checked location again.
handlers.clear(default_room.slot_data)
for _, id in ipairs(reconnect_checked) do
    handlers.location(id, "")
end
expect(#ROOM.checked == #reconnect_checked, string.format(
    "a resync keeps each checked location once (%d of %d)", #ROOM.checked, #reconnect_checked))

-- A room with no URL win check at a stage: its league pins are cleared from connect.
local without_url = {}
local stage3_url = {}
for _, id in ipairs(url_wins_of(default_room, 3)) do
    stage3_url[id] = true
end
for _, id in ipairs(default_room.locations) do
    if not stage3_url[id] then
        without_url[#without_url + 1] = id
    end
end
Archipelago.CheckedLocations = {}
Archipelago.MissingLocations = without_url
handlers.clear(default_room.slot_data)
local no_url_pins = league_only(3)
expect(#no_url_pins > 0, "the scenario has stage 3 league races")
for _, record in ipairs(no_url_pins) do
    expect(Tracker:FindObjectForCode(TABLES.pins[record]).AvailableChestCount == 0, string.format(
        "a stage with no URL win checks: league race %d's pin is cleared at connect", record))
end

-- ---- the sponsor table -----------------------------------------------------

-- The lowest slot a race has over every sponsor of its stage.
local function lowest_slot(stage_offers, record)
    local lowest
    for _, offer in ipairs(stage_offers) do
        for k, offered in ipairs(offer.races) do
            if offered == record and (lowest == nil or k < lowest) then
                lowest = k
            end
        end
    end
    return lowest
end

local sponsor_rows, sponsors = 0, 0
for _, name in ipairs(dofile(root .. "/tests/fixtures/index.lua")) do
    local room = dofile(root .. "/tests/fixtures/" .. name .. ".lua")
    connect(room, {}, {})
    local offers = room.slot_data.tracker.sponsor_offers
    expect((offers ~= nil) == (room.slot_data.options.sponsor_races == "per_slot"),
        name .. ": the room has a sponsor table exactly under per_slot")
    for stage_key, stage_offers in pairs(offers or {}) do
        local stage = tonumber(stage_key)
        local lowest = {}
        for _, offer in ipairs(stage_offers) do
            for k, record in ipairs(offer.races) do
                lowest[record] = math.min(k, lowest[record] or k)
            end
        end
        for record, slot in pairs(lowest) do
            sponsor_rows = sponsor_rows + 1
            expect(LOGIC.sponsor[record].item == TABLES.slot_items[stage][slot], string.format(
                "%s: sponsor race %d opens with its lowest slot's item, slot %d", name, record, slot))
        end
    end
    for stage_key, stage_offers in pairs(offers or {}) do
        local stage = tonumber(stage_key)
        for _, offer in ipairs(stage_offers) do
            sponsors = sponsors + 1
            for k, record in ipairs(offer.races) do
                expect(LOGIC.sponsor[record] ~= nil and LOGIC.sponsor[record].stage == stage,
                    string.format("%s: %s's slot %d race %d is a stage %d sponsor race", name, offer.sponsor, k,
                        record, stage))
                local slot = lowest_slot(stage_offers, record)
                local item = Tracker:FindObjectForCode(TABLES.item_codes.slot[stage][slot])
                expect(item.Name:find(TABLES.race_places[record], 1, true) ~= nil, string.format(
                    "%s: the slot %d item, %s's race %d's lowest, names %s in its tooltip", name, slot,
                    offer.sponsor, k, TABLES.race_places[record]))
            end
        end
        local signed = stage_offers[1]
        LOGIC.signed_sponsor[stage] = signed.hash
        for record, sponsor in pairs(LOGIC.sponsor) do
            if sponsor.stage == stage then
                local listed = false
                for _, offered in ipairs(signed.races) do
                    listed = listed or offered == record
                end
                expect(LOGIC:sponsor_offers(record) == listed, string.format(
                    "%s: signed with %s, race %d counts as offered exactly when %s offers it",
                    name, signed.sponsor, record, signed.sponsor))
            end
        end
        LOGIC.signed_sponsor[stage] = nil
    end
end
expect(sponsor_rows > 0 and sponsors > 0, string.format("the sponsor table covers %d sponsor races, %d sponsors",
    sponsor_rows, sponsors))

-- ---- the client's career keys and bounces --------------------------------

local function contains(text, part, what)
    expect(text:find(part, 1, true) ~= nil, string.format("%s: %q in %q", what, part, text))
end

connect(default_room, {}, {})
local career_keys_wanted = { "nfsu2_0_1_career", "nfsu2_0_1_offers", "nfsu2_0_1_live" }
for _, key in ipairs(career_keys_wanted) do
    local notified, asked = false, false
    for _, watched in ipairs(handlers.notified) do
        notified = notified or watched == key
    end
    for _, wanted in ipairs(handlers.asked) do
        asked = asked or wanted == key
    end
    expect(notified and asked, "connecting asks for and watches " .. key)
end
contains(Tracker:FindObjectForCode("career_live").Name, "no client data", "before the keys arrive the career item says so")

local offers_by_stage = default_room.slot_data.tracker.sponsor_offers
local signed_stage = 2
local signed = offers_by_stage[tostring(signed_stage)][2]
handlers.retrieved("nfsu2_0_1_career", {
    stage = 2,
    sponsors = { [tostring(signed_stage)] = signed.hash },
    dvds = { ["2"] = { 0, 1 } },
    covers = { ["2"] = { 1, 5 } },
})
expect(ROOM.career ~= nil and ROOM.career.stage == 2, "the career key is kept in ROOM")
expect(LOGIC.signed_sponsor[signed_stage] == signed.hash, "the career key sets the signed sponsor")
local counted = LOGIC:stage_offers(signed_stage)
expect(#counted == 1 and counted[1].sponsor == signed.sponsor, "the signed sponsor's offer alone counts")
press("race_sanity", "full")
press("race_sanity", "by_stage_and_type")
expect(LOGIC.signed_sponsor[signed_stage] == signed.hash, "the signed sponsor survives a rebuild")
contains(Tracker:FindObjectForCode("career_live").Name, "Stage: 2", "the career item names the current stage")
expect(Tracker:FindObjectForCode("career_live").overlay == "S2", "the career item's badge is the current stage")
contains(Tracker:FindObjectForCode("stage2").Name, "Stage 2 (current)", "the current stage's card says so")
contains(Tracker:FindObjectForCode("stage2").Name, "DVDs: 0/1", "the stage card shows its DVDs")
contains(Tracker:FindObjectForCode("stage2").Name, "Covers: 1/5", "the stage card shows its covers")
expect(Tracker:FindObjectForCode("stage3").Name:find("current", 1, true) == nil, "another stage's card is not current")

handlers.set_reply("nfsu2_0_1_career", { stage = 2, sponsors = {}, dvds = {}, covers = {} }, nil)
expect(LOGIC.signed_sponsor[signed_stage] == nil, "a career key without the sponsor clears it")
handlers.set_reply("nfsu2_0_1_career", { stage = 2, sponsors = { [tostring(signed_stage)] = signed.hash } }, nil)

local offered = { 12, 40 }
handlers.retrieved("nfsu2_0_1_offers", { offered = offered, unoffered = { 33 }, blocked = "dday-gate1-unset" })
contains(Tracker:FindObjectForCode("career_offers").Name, "Offered: 2 (" .. TABLES.race_places[12], "the offers item lists the offered races")
contains(Tracker:FindObjectForCode("career_offers").Name, "Unoffered: 1 (" .. TABLES.race_places[33] .. ")", "the offers item lists the unoffered races")
contains(Tracker:FindObjectForCode("career_offers").Name, "Quota: 2 per race type, SUV 3, hidden 4",
    "the offers item shows the stage's quota")
contains(Tracker:FindObjectForCode("career_offers").Name, "Blocked: prologue not started", "the offers item says what blocks the offer list")
expect(Tracker:FindObjectForCode("career_offers").overlay == "2" and Tracker:FindObjectForCode("career_offers").colour == "#ff4040", "a blocked offer list has a red count")

handlers.set_reply("nfsu2_0_1_live",
    { act = "free_roam", nbh = 1111178195, race = nil, car = 763140957, stars = 3.25, suv = true, cash = 12000 }, nil)
contains(Tracker:FindObjectForCode("career_live").Name, "Activity: free roam", "the career item shows the activity")
contains(Tracker:FindObjectForCode("career_live").Name, "Area: Jackson Heights", "the career item names the neighbourhood")
contains(Tracker:FindObjectForCode("career_live").Name, "Car: 3000GT", "the career item names the car")
contains(Tracker:FindObjectForCode("career_live").Name, "Stars: 3.25", "the career item shows the car's stars")
contains(Tracker:FindObjectForCode("career_live").Name, "SUV: yes", "the career item says the car is an SUV")
contains(Tracker:FindObjectForCode("career_live").Name, "Cash: $12,000", "the career item shows the cash")
handlers.set_reply("nfsu2_0_1_live", { act = "race", nbh = 1111178195, race = 51, car = 763140957 }, nil)
contains(Tracker:FindObjectForCode("career_live").Name, "Activity: race", "the career item shows a race")
expect(not Tracker:FindObjectForCode("career_live").Name:find("Stars", 1, true)
    and not Tracker:FindObjectForCode("career_live").Name:find("SUV", 1, true),
    "the career item leaves out null stars and SUV")
handlers.set_reply("nfsu2_0_2_live", { act = "menu" }, nil)
contains(Tracker:FindObjectForCode("career_live").Name, "Activity: race", "another slot's key is ignored")

handlers.bounced({ cmd = "Bounced", data = { type = "nfsu2_race", phase = "start", race = 51, leg = 1, legs = 1, laps = 2 } })
handlers.bounced({ cmd = "Bounced", data = { type = "nfsu2_race", phase = "split", race = 51, leg = 1, legs = 1,
    lap = 1, line = 0, t_ms = 61000, place = 2, of = 4, lap_ms = 61000 } })
expect(ROOM.race.phase == "split" and ROOM.race.lap == 1 and ROOM.race.laps == 2 and ROOM.race.place == 2
    and ROOM.race.of == 4, "a split keeps the phase, lap, laps and place")
expect(Tracker:FindObjectForCode("career_race").Name == "Race: " .. TABLES.race_places[51] .. "; Phase: Running; Leg: 1/1",
    "the race item shows the race, phase and leg, no per-split field: " .. Tracker:FindObjectForCode("career_race").Name)
handlers.bounced({ cmd = "Bounced", data = { type = "nfsu2_race", phase = "finish", race = 51, leg = 1, legs = 1,
    place = 1, t_ms = 125000 } })
expect(ROOM.race.phase == "finish" and ROOM.race.of == 4, "a finish keeps the field count from the race's splits")
contains(Tracker:FindObjectForCode("career_race").Name, "Phase: Finished; Leg: 1/1", "the race item shows the finish")
expect(Tracker:FindObjectForCode("career_race").overlay == "", "a one-leg race has no badge")
handlers.bounced({ cmd = "Bounced", data = { type = "nfsu2_race", phase = "ended", race = 159, leg = 1, legs = 2,
    reason = "drag_totalled" } })
contains(Tracker:FindObjectForCode("career_race").Name, "Phase: Ended: car wrecked; Leg: 1/2", "the race item says why a race ended")
expect(Tracker:FindObjectForCode("career_race").overlay == "L1", "a multi-leg race's badge is the leg")
handlers.bounced({ cmd = "Bounced", data = { type = "nfsu2_pos", p = { 1520, -340, 12 }, h = 270, v = 254 } })
expect(ROOM.position and ROOM.position.x == 1520 and ROOM.position.y == -340 and ROOM.position.heading == 270
    and ROOM.position.speed == 254, "a position bounce is kept")
handlers.bounced({ cmd = "Bounced", data = { type = "other_game" } })
handlers.bounced({ cmd = "Bounced" })
expect(ROOM.race.race == 159, "a bounce of another stream changes nothing")

connect(default_room, {}, {})
expect(ROOM.career == nil and ROOM.race == nil and next(LOGIC.signed_sponsor) == nil,
    "a new connection forgets the career until the keys arrive again")

-- ---- the view buttons ------------------------------------------------------

-- A player clicking a view button: its state changes, then PopTracker calls
-- the watches for its code.
local function flip(code, active)
    Tracker:FindObjectForCode(code).Active = active
    for _, watch in ipairs(watches) do
        if watch.code == code then
            watch.callback(code)
        end
    end
end

-- ---- the Stats tab ---------------------------------------------------------

-- The stats fields: every value item stats_panel in layouts/tracker.json lists.
local tracker_json = io.open(root .. "/layouts/tracker.json"):read("a")
expect(tracker_json:find('"key": "stats_panel"', 1, true) ~= nil, "a tab shows the stats panel")
local stats_codes = {}
for code in tracker_json:gmatch('"stats_([%w_]+)"') do
    if code ~= "panel" and not code:match("_label$") then
        stats_codes[#stats_codes + 1] = code
    end
end
local function is_lua_item(code)
    for _, item in ipairs(lua_items) do
        if item.CanProvideCodeFunc(item, code) then
            return true
        end
    end
    return false
end
expect(#stats_codes >= 16, "stats_panel lists the stats fields")
for _, code in ipairs(stats_codes) do
    expect(is_lua_item("stats_" .. code) and is_lua_item("stats_" .. code .. "_label"),
        "the stats panel's field " .. code .. " has a label and a value item")
    -- PopTracker shows no hover text for a nameless item, so a value never
    -- takes over the status line.
    expect(Tracker:FindObjectForCode("stats_" .. code).Name == ""
        and Tracker:FindObjectForCode("stats_" .. code .. "_label").Name ~= "",
        "the stats field " .. code .. "'s value item has no name, its label has one")
end

local function stat(code)
    return Tracker:FindObjectForCode("stats_" .. code)
end
-- Every Lua item's change count, and which items changed since.
local function all_changes()
    local out = {}
    for i, item in ipairs(lua_items) do
        out[i] = item.changes
    end
    return out
end
local function items_changed(before)
    local n = 0
    for i, item in ipairs(lua_items) do
        if item.changes ~= before[i] then
            n = n + 1
        end
    end
    return n
end
local function stat_writes()
    local out = {}
    for _, code in ipairs(stats_codes) do
        out[code] = stat(code).changes
    end
    return out
end
local function rewritten(before)
    local out = {}
    for _, code in ipairs(stats_codes) do
        if stat(code).changes ~= before[code] then
            out[#out + 1] = code
        end
    end
    table.sort(out)
    return table.concat(out, ",")
end

connect(default_room, {}, {})
local empty = true
for _, code in ipairs(stats_codes) do
    empty = empty and stat(code).overlay == "-"
end
expect(empty, "with no client data every stats field shows -")

local panel_runs = 0
local full_refresh = refresh_panel
refresh_panel = function()
    panel_runs = panel_runs + 1
    full_refresh()
end
local stats_offers = default_room.slot_data.tracker.sponsor_offers["2"]
handlers.retrieved("nfsu2_0_1_career", { stage = 2, sponsors = { ["2"] = stats_offers[3].hash },
    dvds = { ["2"] = { 0, 1 } }, covers = {} })
expect(panel_runs == 1, "the career key refreshes the whole panel")
expect(stat("stage").overlay == "2", "stats: the stage")
expect(stat("sponsor").overlay == stats_offers[3].sponsor:gsub("_", " "), "stats: the signed sponsor's name")
expect(stat("quota").overlay == "2 per race type, SUV 3, hidden 4", "stats: the stage's quota")
expect(stat("offered").overlay == "-" and stat("car").overlay == "-", "stats: fields of a key not yet read show -")

local before = stat_writes()
handlers.set_reply("nfsu2_0_1_live",
    { act = "free_roam", nbh = 1111178195, car = 763140957, stars = 3.25, suv = true, cash = 12000 }, nil)
expect(stat("activity").overlay == "free roam" and stat("area").overlay == "Jackson Heights"
    and stat("car").overlay == "3000GT" and stat("cash").overlay == "$12,000", "stats: the live key's fields")
expect(stat("stars").overlay == "3.25" and stat("suv").overlay == "yes", "stats: the car's stars and SUV")
expect(rewritten(before) == "activity,area,car,cash,stars,suv",
    "a live key writes only the live fields: " .. rewritten(before))
before = stat_writes()
handlers.set_reply("nfsu2_0_1_live",
    { act = "free_roam", nbh = 1111178195, car = 763140957, stars = 3.25, suv = true, cash = 12000 }, nil)
expect(rewritten(before) == "", "an unchanged live key writes nothing")
handlers.set_reply("nfsu2_0_1_live", { act = "free_roam", nbh = 1111178195, car = 763140957, stars = 0, suv = false,
    cash = 12000 }, nil)
expect(stat("stars").overlay == "0.00" and stat("suv").overlay == "no", "stats: 0 stars, not an SUV")
handlers.set_reply("nfsu2_0_1_live", { act = "free_roam", nbh = 1111178195, car = 763140957, stars = 10, suv = false,
    cash = 12000 }, nil)
expect(stat("stars").overlay == "10.00", "stats: 10 stars")
handlers.set_reply("nfsu2_0_1_live", { act = "free_roam", nbh = 1111178195, car = 763140957, stars = 1.39, suv = false,
    cash = 12000 }, nil)
expect(stat("stars").overlay == "1.39", "stats: stars to two decimals")
handlers.set_reply("nfsu2_0_1_live", { act = "menu", cash = 12000 }, nil)
expect(stat("stars").overlay == "-" and stat("suv").overlay == "-", "stats: null stars and SUV show -")
handlers.set_reply("nfsu2_0_1_live", { act = "free_roam", nbh = 1111178195, car = 763140957, cash = 12000 }, nil)
before = stat_writes()
local every_item = all_changes()
handlers.set_reply("nfsu2_0_1_live", { act = "free_roam", nbh = 1111178195, car = 763140957, cash = 1250 }, nil)
expect(rewritten(before) == "cash" and stat("cash").overlay == "$1,250", "a changed cash writes only the cash")
expect(items_changed(every_item) == 2, string.format(
    "a changed cash changes two Lua items, the career item and the cash (%d)", items_changed(every_item)))

before = stat_writes()
handlers.retrieved("nfsu2_0_1_offers", { offered = { 12, 40, 51 }, unoffered = {}, blocked = nil })
expect(stat("offered").overlay == "3" and stat("unoffered").overlay == "0" and stat("blocked").overlay == "no",
    "stats: the offered and unoffered counts, not blocked")
expect(rewritten(before) == "blocked,offered,unoffered", "an offers key writes only the offers fields")

handlers.bounced({ cmd = "Bounced", data = { type = "nfsu2_race", phase = "start", race = 51, leg = 1, legs = 1,
    laps = 2 } })
handlers.bounced({ cmd = "Bounced", data = { type = "nfsu2_race", phase = "split", race = 51, leg = 1, legs = 1,
    lap = 1, line = 0, t_ms = 61000, place = 2, of = 4 } })
expect(stat("race").overlay == TABLES.race_places[51] and stat("phase").overlay == "Running"
    and stat("leg").overlay == "1/1" and stat("lap").overlay == "2/2" and stat("place").overlay == "2/4"
    and stat("time").overlay == "1:01.000", "stats: a split's race fields")
before = stat_writes()
handlers.bounced({ cmd = "Bounced", data = { type = "nfsu2_race", phase = "split", race = 51, leg = 1, legs = 1,
    lap = 1, line = 1, t_ms = 64500, place = 2, of = 4 } })
expect(rewritten(before) == "time", "a split that moves only the time writes only the time")
every_item = all_changes()
handlers.bounced({ cmd = "Bounced", data = { type = "nfsu2_race", phase = "split", race = 51, leg = 1, legs = 1,
    lap = 1, line = 2, t_ms = 66000, place = 2, of = 4 } })
expect(items_changed(every_item) == 1, string.format(
    "a split changes one Lua item, the time (%d)", items_changed(every_item)))
handlers.bounced({ cmd = "Bounced", data = { type = "nfsu2_race", phase = "ended", race = 51, leg = 1, legs = 1,
    reason = "abandoned" } })
expect(stat("phase").overlay == "Ended: abandoned" and stat("place").overlay == "-", "stats: why a race ended")
handlers.bounced({ cmd = "Bounced", data = { type = "nfsu2_race", phase = "ended", race = 51, leg = 1, legs = 1,
    reason = "knocked_out" } })
expect(stat("phase").overlay == "Ended: knocked out", "stats: an end reason in words")
handlers.bounced({ cmd = "Bounced", data = { type = "nfsu2_race", phase = "ended", race = 51, leg = 1, legs = 1,
    reason = "new_reason" } })
expect(stat("phase").overlay == "Ended: new_reason", "stats: an end reason the pack does not know shows as sent")
handlers.set_reply("nfsu2_0_1_offers", { offered = {}, unoffered = {}, blocked = "dday-race-b-current" }, nil)
expect(stat("blocked").overlay == "prologue: garage next", "stats: what blocks the offer list, in words")
handlers.set_reply("nfsu2_0_1_offers", { offered = {}, unoffered = {}, blocked = "new-block" }, nil)
expect(stat("blocked").overlay == "new-block", "stats: a block the pack does not know shows as sent")
handlers.bounced({ cmd = "Bounced", data = { type = "nfsu2_pos", p = { 1520, -340, 12 }, h = 270, v = 254 } })
expect(stat("position").overlay == "1520, -340, 12, 270°, 91 km/h", "stats: the position, heading and speed")
expect(panel_runs == 1, string.format("live, offers, race and position updates run no full refresh (%d)", panel_runs))
refresh_panel = full_refresh

connect(default_room, {}, {})
expect(stat("stage").overlay == "-" and stat("position").overlay == "-" and stat("race").overlay == "-",
    "a new connection empties the stats panel")
handlers.retrieved("nfsu2_0_1_career", { stage = 2, sponsors = {} })
expect(stat("sponsor").overlay == "none", "stats: no sponsor signed yet at a sponsor stage")
handlers.retrieved("nfsu2_0_1_career", { stage = 6, sponsors = {} })
expect(stat("stage").overlay == "finished", "stats: a finished career")
contains(Tracker:FindObjectForCode("career_live").Name, "Stage: finished", "the career item says the career is finished")
expect(stat("sponsor").overlay == "-", "stats: nothing to sign after the career")
handlers.retrieved("nfsu2_0_1_career", { stage = 1, sponsors = {} })
expect(stat("sponsor").overlay == "-", "stats: nothing to sign at a stage with no sponsors")

-- ---- sponsor race pins -----------------------------------------------------

local function sponsor_records(stage)
    local out = {}
    for record, sponsor in pairs(LOGIC.sponsor) do
        if sponsor.stage == stage then
            out[#out + 1] = record
        end
    end
    table.sort(out)
    return out
end

connect(default_room, default_last.items, {})
local sponsor_stage = 2
local open_races, inspect_races = 0, 0
local unsigned_colour = {}
for _, record in ipairs(sponsor_records(sponsor_stage)) do
    local colour = race(tostring(record))
    unsigned_colour[record] = colour
    if colour == AccessibilityLevel.Normal then
        open_races = open_races + 1
    elseif colour == AccessibilityLevel.Inspect then
        inspect_races = inspect_races + 1
    end
end
expect(open_races > 0 and inspect_races == 0, string.format(
    "before signing, sponsor races in logic are green, none blue (%d green, %d blue)", open_races, inspect_races))

local stage_offers = default_room.slot_data.tracker.sponsor_offers[tostring(sponsor_stage)]
local signed_offer = stage_offers[1]
handlers.retrieved("nfsu2_0_1_career", { stage = sponsor_stage,
    sponsors = { [tostring(sponsor_stage)] = signed_offer.hash } })
local signed_races = {}
for _, record in ipairs(signed_offer.races) do
    signed_races[record] = true
end
local followed, closed, followed_open = 0, 0, 0
for _, record in ipairs(sponsor_records(sponsor_stage)) do
    local colour = race(tostring(record))
    if signed_races[record] then
        expect(colour == unsigned_colour[record], string.format(
            "signed sponsor's race %d keeps the colour it had before signing", record))
        followed = followed + 1
        if colour == AccessibilityLevel.Normal then
            followed_open = followed_open + 1
        end
    else
        expect(colour == AccessibilityLevel.None, string.format("another sponsor's race %d is out of logic", record))
        closed = closed + 1
    end
end
expect(followed == 3 and followed_open > 0 and closed > 0, string.format(
    "signed: %d races follow logic (%d green), %d are out of logic", followed, followed_open, closed))

-- A1: a sponsor race needs a sponsor signable, as its slot checks do.
local groups_left_out = {}
for _, id in pairs(TABLES.group_items[sponsor_stage]) do
    groups_left_out[id] = true
end
connect(default_room, default_last.items, groups_left_out)
for _, id in pairs(TABLES.slot_items[sponsor_stage]) do
    if not LOGIC:has(id) then
        handlers.item(9000 + id % 1000, id, "")
    end
end
expect(LOGIC:reached(sponsor_stage) and not LOGIC:signable(sponsor_stage),
    "A1 scenario: the stage reached, no sponsor signable")
for _, record in ipairs(sponsor_records(sponsor_stage)) do
    expect(race(tostring(record)) == AccessibilityLevel.None, string.format(
        "A1: sponsor race %d with no sponsor signable is out of logic", record))
end

-- A2: once signed, a race still opens with its lowest slot over every sponsor.
local a2_stage = 3
local a2_slots = TABLES.slot_items[a2_stage]
connect(default_room, default_last.items, { [a2_slots[2]] = true, [a2_slots[3]] = true })
if not LOGIC:has(a2_slots[1]) then
    handlers.item(9999, a2_slots[1], "")
end
local a2_seen = 0
for _, offer in ipairs(default_room.slot_data.tracker.sponsor_offers[tostring(a2_stage)]) do
    handlers.set_reply("nfsu2_0_1_career", { stage = a2_stage, sponsors = { [tostring(a2_stage)] = offer.hash } }, nil)
    for k, record in ipairs(offer.races) do
        if k > 1 and LOGIC.sponsor[record].item == a2_slots[1] then
            a2_seen = a2_seen + 1
            expect(race(tostring(record)) == AccessibilityLevel.Normal, string.format(
                "A2: %s's slot %d race %d opens with Sponsor Race 1 and is green", offer.sponsor, k, record))
        end
    end
end
expect(a2_seen > 0, "A2 scenario: some sponsor's later slot race opens with slot 1's item")

-- Stages with no sponsors: their slot items say so and nothing else.
for code, item in pairs(slot_items()) do
    if TABLES.signable[item.ItemState.stage] == nil then
        expect(item.Name == TABLES.item_names[TABLES.slot_items[item.ItemState.stage][item.ItemState.slot]] .. ": no sponsors"
            and item.Name:find("opens", 1, true) == nil and item.overlay == "",
            code .. ": a slot item of a stage with no sponsors says only that")
    end
end

-- ---- following the game's offers -------------------------------------------

connect(default_room, default_last.items, groups_left_out)
local plain_colours = {}
local in_logic_record, out_of_logic_record
for record in pairs(TABLES.pins) do
    local colour = race(tostring(record))
    plain_colours[record] = colour
    if colour == AccessibilityLevel.Normal and in_logic_record == nil then
        in_logic_record = record
    elseif colour == AccessibilityLevel.None and LOGIC.race[record] and out_of_logic_record == nil then
        out_of_logic_record = record
    end
end
expect(in_logic_record ~= nil and out_of_logic_record ~= nil, "the scenario has pins in and out of logic")
local function same_as_plain(what)
    local moved = 0
    for record, colour in pairs(plain_colours) do
        if race(tostring(record)) ~= colour then
            moved = moved + 1
        end
    end
    expect(moved == 0, string.format("%s: pins keep their logic colours (%d moved)", what, moved))
end
flip("follow_offers", true)
same_as_plain("follow offers on, no offers data")
local tick = Tracker:FindObjectForCode("logic").AcquiredCount
handlers.retrieved("nfsu2_0_1_offers", { offered = { out_of_logic_record }, unoffered = {} })
expect(Tracker:FindObjectForCode("logic").AcquiredCount > tick, "with follow offers on an offers key redraws logic")
expect(race(tostring(in_logic_record)) == AccessibilityLevel.Inspect, "in logic, not offered: Inspect")
expect(race(tostring(out_of_logic_record)) == AccessibilityLevel.SequenceBreak,
    "offered, out of logic: a sequence break")
handlers.set_reply("nfsu2_0_1_offers", { offered = { in_logic_record }, unoffered = {} }, nil)
expect(race(tostring(in_logic_record)) == AccessibilityLevel.Normal, "in logic and offered: Normal")
tick = Tracker:FindObjectForCode("logic").AcquiredCount
handlers.set_reply("nfsu2_0_1_offers", { offered = { in_logic_record }, unoffered = { 33 } }, nil)
expect(Tracker:FindObjectForCode("logic").AcquiredCount == tick, "an offers key with the same offered races redraws no logic")
expect(race(tostring(out_of_logic_record)) == plain_colours[out_of_logic_record],
    "out of logic, not offered: its logic colour")
flip("follow_offers", false)
same_as_plain("follow offers off")
connect(default_room, default_last.items, groups_left_out)
flip("follow_offers", true)
same_as_plain("follow offers on after a new connection")
connect(default_room, default_last.items, {})
local sponsor_green = {}
for _, record in ipairs(sponsor_records(sponsor_stage)) do
    sponsor_green[record] = race(tostring(record)) == AccessibilityLevel.Normal
end
handlers.retrieved("nfsu2_0_1_offers", { offered = { in_logic_record }, unoffered = {} })
local sponsor_blue = 0
for _, record in ipairs(sponsor_records(sponsor_stage)) do
    if sponsor_green[record] then
        expect(race(tostring(record)) == AccessibilityLevel.Inspect, string.format(
            "follow offers before signing: sponsor race %d in logic, not offered, is Inspect", record))
        sponsor_blue = sponsor_blue + 1
    end
end
expect(sponsor_blue > 0, "the scenario has sponsor races in logic before signing")
flip("follow_offers", false)

-- A drag race without its parts (SequenceBreak by logic) under follow
-- offers: offered it stays yellow, not offered it is not blue.
local drag_point, drag_record
for _, point in ipairs(default_room.points) do
    connect(default_room, point.items, {})
    for record in pairs(TABLES.pins) do
        if drag_record == nil and race(tostring(record)) == AccessibilityLevel.SequenceBreak then
            drag_point, drag_record = point, record
        end
    end
end
expect(drag_record ~= nil, "the default fixture has a point with a pin out of logic only for drag parts")
connect(default_room, drag_point.items, {})
flip("follow_offers", true)
handlers.retrieved("nfsu2_0_1_offers", { offered = { drag_record }, unoffered = {} })
expect(race(tostring(drag_record)) == AccessibilityLevel.SequenceBreak,
    "follow offers: offered, out of logic only for drag parts, stays SequenceBreak")
handlers.set_reply("nfsu2_0_1_offers", { offered = {}, unoffered = {} }, nil)
expect(race(tostring(drag_record)) == AccessibilityLevel.SequenceBreak,
    "follow offers: not offered, out of logic only for drag parts, keeps SequenceBreak, not Inspect")
flip("follow_offers", false)

if failures > 0 then
    print(string.format("%d room checks failed", failures))
    os.exit(1)
end
print(string.format("%d room checks pass (%d pins, %d board checks)", checks, races, board))
