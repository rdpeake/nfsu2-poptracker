-- The functions the locations' rules call: "^$race|61" and "$pin|61" on the
-- map. Each is a few table lookups into LOGIC and the option
-- buttons (scripts/options.lua), so a room and no room take one path.
--
-- A pin's look:
--   colour     its access rule; the "^" in "^$race|61" means the rule returns
--              an AccessibilityLevel (race below)
--   grey       its section's chest count at 0: the room checked the location
--              (tick_section)
-- PopTracker re-evaluates rules when an item changes, not a Lua table, so the
-- autotracker brings LOGIC's changes here by incrementing the "logic" counter
-- item (bump_logic).

-- In logic, out of logic (only drag parts short), or neither, by one of
-- Logic's tests; the out-of-logic view is asked only when logic says no.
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
    if location ~= nil then
        return accessibility(LOGIC.race_in_logic, record)
    end
    return AccessibilityLevel.None
end

-- A map pin's colour: its logic colour (race_level).
function race(record_text)
    if not LOGIC.ready then
        return AccessibilityLevel.Inspect
    end
    local record = tonumber(record_text)
    local colour = race_level(record)
    return colour
end

-- A visibility rule (a count, 0 or 1). With a seed tracked a pin shows only
-- the seed's races: records slot data names as races. Without one it shows every race. Either way a hidden race
-- shows only while the buttons make it a race of the seed. A marker shared by
-- several records shows while any of them does.
function pin(...)
    for _, record_text in ipairs({ ... }) do
        local record = tonumber(record_text)
        local shown
        if TABLES.hidden[record] and not hidden_shown() then
            shown = false
        elseif LOGIC.ready then
            shown = LOGIC.race[record] ~= nil
        else
            shown = true
        end
        if shown then
            return 1
        end
    end
    return 0
end
