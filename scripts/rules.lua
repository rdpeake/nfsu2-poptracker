-- The functions the locations' rules call: "^$race|61" and "$pin|61" on the
-- map, "^$check|<id>" with "$at|<id>", "$rung|<id>" or "$part_shown|<id>" on
-- the career board. Each is a few table lookups into LOGIC and the option
-- buttons (scripts/options.lua), so a room and no room take one path.
--
-- A pin's look:
--   colour     its access rule; the "^" in "^$race|61" means the rule returns
--              an AccessibilityLevel (race and check below)
--   grey       its section's chest count at 0: the room checked the location
--              (tick_section), or a league pin is spent (clear_spent_league_pins)
--   highlight  a hint on it (redraw_hints), all in scripts/autotracking/archipelago.lua
-- PopTracker re-evaluates rules when an item changes, not a Lua table, so the
-- autotracker brings LOGIC's changes here by incrementing the "logic" counter
-- item (bump_logic).

-- In logic, out of logic (only drag parts short), or neither, by one of
-- Logic's tests; the out-of-logic view is asked only when logic says no.
-- race() adds the other way to a SequenceBreak.
local function accessibility(test, argument)
    if test(LOGIC, argument) then
        return AccessibilityLevel.Normal
    end
    if test(LOGIC.out_of_logic, argument) then
        return AccessibilityLevel.SequenceBreak
    end
    return AccessibilityLevel.None
end

local function race_checks()
    return option("per_race_checks") == 1
end

-- A hidden race is on the map when it is a race of the seed: a check of its
-- own (hidden_races: vanilla with per-race checks) or an ordinary gated race
-- (hidden_races: unhidden).
local function hidden_shown()
    local hidden_races = option("hidden_races")
    return hidden_races == "unhidden" or (hidden_races == "vanilla" and race_checks())
end

-- A race's colour by logic: its race check in logic, or for a race with no
-- check of its own whether it can be driven.
local function race_level(record)
    local location = LOGIC.location_of[record]
    if location ~= nil and race_checks() and LOGIC:location_exists(location) then
        return accessibility(LOGIC.race_in_logic, record)
    end
    if LOGIC.league[record] ~= nil and LOGIC.race[record] == nil then
        return accessibility(LOGIC.league_race_open, record)
    end
    if LOGIC.sponsor[record] ~= nil then
        return accessibility(LOGIC.sponsor_race_open, record)
    end
    if location ~= nil then
        return accessibility(LOGIC.race_in_logic, record)
    end
    return AccessibilityLevel.None
end

-- A map pin's colour: its logic colour (race_level), or with the
-- follow-offers button on and the game's offer list known:
--   offered, in logic          Normal
--   offered, not in logic      SequenceBreak, whatever logic says
--   not offered, in logic      Inspect
--   not offered, otherwise     its logic colour (SequenceBreak or None)
-- So SequenceBreak is out_of_logic's (accessibility) or the game's offer.
function race(record_text)
    if not LOGIC.ready then
        return AccessibilityLevel.Inspect
    end
    local record = tonumber(record_text)
    local colour = race_level(record)
    local offered = ROOM.offered
    if offered == nil or not view_toggle("follow_offers") then
        return colour
    end
    if offered[record] then
        if colour == AccessibilityLevel.Normal then
            return colour
        end
        return AccessibilityLevel.SequenceBreak
    end
    if colour == AccessibilityLevel.Normal then
        return AccessibilityLevel.Inspect
    end
    return colour
end

-- A visibility rule (a count, 0 or 1). With a seed tracked a pin shows only
-- the seed's races: records slot data names as races, sponsor races or URL
-- league races. Without one it shows every race. Either way a hidden race
-- shows only while the buttons make it a race of the seed. A marker shared by
-- several records shows while any of them does.
function pin(...)
    for _, record_text in ipairs({ ... }) do
        local record = tonumber(record_text)
        local shown
        if TABLES.hidden[record] and not hidden_shown() then
            shown = false
        elseif LOGIC.ready then
            shown = LOGIC.race[record] ~= nil or LOGIC.sponsor[record] ~= nil or LOGIC.league[record] ~= nil
        else
            shown = true
        end
        if shown then
            return 1
        end
    end
    return 0
end

function check(location_text)
    if not LOGIC.ready then
        return AccessibilityLevel.Inspect
    end
    return accessibility(LOGIC.in_logic, tonumber(location_text))
end

-- A part check's board section shows while the room has the check. Which
-- part pins are on screen at all is the board the perf_sanity button loads
-- (scripts/options.lua): each variant is its own map, holding only its pins.
function part_shown(location_text)
    return not LOGIC.ready or LOGIC:location_exists(tonumber(location_text))
end

-- A sponsor slot's board section shows while its slots are checks.
function at(location_text)
    local location = tonumber(location_text)
    if TABLES.sponsor_locations[location] and option("sponsor_races") ~= "per_slot" then
        return false
    end
    return not LOGIC.ready or LOGIC:location_exists(location)
end

-- Win checks are ladders: a stage's race wins and its URL wins, sent as the
-- wins come in. A ladder's pin lists only where the player is on it:
--
--   the lowest rung not done           what the next win sends
--   the lowest rung not done in logic  when that is not the one above
--   the done rung just below them      ticked; a hidden section cannot be
--                                      unticked from the map, so a mis-click
--                                      is undone here
--   every rung done                    the top one, ticked
--   a hinted rung not done             a highlight on a hidden section
--                                      would light nothing
--
-- Rungs done out of order (a collect) change nothing: the lowest not done is
-- still the next. A rung's state is its section's, so a click and the
-- room's check move the ladder alike. Pins and stage cards follow the room:
-- a manual tick does not count as sent for logic, and a reconnect resets it.

local ladder_of = {}
local rung_number = {}
for _, by_counter in pairs(TABLES.ladders) do
    for _, ladder in pairs(by_counter) do
        for number, location in ipairs(ladder) do
            ladder_of[location] = ladder
            rung_number[location] = number
        end
    end
end

-- Each rung's section state, kept from PopTracker's section-changed events
-- so a rung rule looks up no section: PopTracker caches a rule only while it
-- reads no section, and drops every cached result when any section changes.
local rung_done = {}
local rung_hinted = {}
local rung_of_section = {}
for location in pairs(ladder_of) do
    rung_of_section[TABLES.board_sections[location]:sub(2)] = location
end
ScriptHost:AddOnLocationSectionChangedHandler("nfsu2 rungs", function(section)
    local location = rung_of_section[section.FullID]
    if location ~= nil then
        rung_done[location] = section.AvailableChestCount < section.ChestCount
        rung_hinted[location] = section.Highlight ~= Highlight.None
    end
end)

local function rung_exists(location)
    return not LOGIC.ready or LOGIC:location_exists(location)
end

local function rung_in_logic(location)
    return LOGIC.ready and LOGIC:in_logic(location) == true
end

-- Whether every existing rung below the number-th is done.
local function done_below(ladder, number)
    for i = number - 1, 1, -1 do
        if rung_exists(ladder[i]) and not rung_done[ladder[i]] then
            return false
        end
    end
    return true
end

-- A visibility rule for a win section: whether it is where the player is on
-- its ladder.
function rung(location_text)
    local location = tonumber(location_text)
    if not rung_exists(location) then
        return false
    end
    local ladder = ladder_of[location]
    local number = rung_number[location]
    if not rung_done[location] then
        if rung_hinted[location] or done_below(ladder, number) then
            return true
        end
        if not rung_in_logic(location) then
            return false
        end
        for i = number - 1, 1, -1 do
            local below = ladder[i]
            if rung_exists(below) and not rung_done[below] and rung_in_logic(below) then
                return false
            end
        end
        return true
    end
    for i = number + 1, #ladder do
        if rung_exists(ladder[i]) then
            if rung_done[ladder[i]] then
                return false
            end
            break
        end
    end
    return done_below(ladder, number)
end
