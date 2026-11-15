-- The tracked Archipelago room: slot data, the items received and the
-- locations checked, kept in ROOM so logic (LOGIC, scripts/logic.lua) can be
-- rebuilt when an option button changes; the room's hints; and the career as
-- the NFSU2 client publishes it.
--
-- The handlers, registered at the bottom:
--   clear             on_clear        reset the room, subscribe to its keys
--   item              on_item
--   location          on_location
--   retrieved/reply   on_hints        _read_hints_<team>_<slot>
--   retrieved/reply   on_career_key   nfsu2_<team>_<slot>_career, _offers, _live
--   bounced           on_bounce       nfsu2_race, nfsu2_pos
--   frame             on_frame        the redraws the handlers above defer
--   option buttons    on_option       their value, the layouts, logic
--   view buttons      on_view         their value, then what each one shows

for code, badge in pairs(TABLES.part_badges) do
    local item = Tracker:FindObjectForCode(code)
    if item then
        item:SetOverlay(badge)
    end
end

-- ---- state and helpers ------------------------------------------------------

ROOM = { slot_data = nil, items = {}, checked = {} }

-- Set while on_clear writes the room's options onto the buttons: their
-- watches then leave logic to on_clear's own rebuild.
local applying = false

-- What a handler leaves to redraw once per frame: AP delivers items and
-- locations one call each, and a connect delivers hundreds.
local dirty = { panel = false, hints = false }

-- The room's hints, as the hints key last held them.
local hints = {}

-- Re-evaluates every pin's rule (scripts/rules.lua says how).
local function bump_logic()
    local tick = Tracker:FindObjectForCode("logic")
    if tick then
        tick.AcquiredCount = tick.AcquiredCount + 1
    end
end

-- The code of the section a location's check lives on: its career-board
-- section, or a race's pin section.
local function section_code(location)
    local record = LOGIC.record_of[location]
    return TABLES.board_sections[location] or (record ~= nil and TABLES.pins[record]) or nil
end

local function room_locations()
    if Archipelago == nil then
        return nil
    end
    local ids = {}
    local seen = false
    for _, list in ipairs({ Archipelago.CheckedLocations, Archipelago.MissingLocations }) do
        if list then
            seen = true
            for _, id in ipairs(list) do
                ids[#ids + 1] = id
            end
        end
    end
    if seen then
        return ids
    end
    return nil
end

-- Tick the section a checked location's check lives on.
local function tick_section(location)
    local code = section_code(location)
    if code == nil then
        return
    end
    local section = Tracker:FindObjectForCode(code)
    if section and section.AvailableChestCount > 0 then
        section.AvailableChestCount = section.AvailableChestCount - 1
    end
end

-- A URL league race with no check of its own counts toward its stage's URL
-- win checks: its pin section is cleared once none of them is left.
local function clear_spent_league_pins()
    for record, league in pairs(LOGIC.league) do
        local code = TABLES.pins[record]
        if code ~= nil and LOGIC.race[record] == nil and not LOGIC:url_win_open(league.stage) then
            local section = Tracker:FindObjectForCode(code)
            if section then
                section.AvailableChestCount = 0
            end
        end
    end
end

local CAREER_KEYS = { "career", "offers", "live" }

local function career_key(name)
    return string.format("nfsu2_%d_%d_%s", Archipelago.TeamNumber or 0, Archipelago.PlayerNumber, name)
end

local function hints_key()
    return string.format("_read_hints_%d_%d", Archipelago.TeamNumber or 0, Archipelago.PlayerNumber)
end

-- The sponsors the client reports signed, the only career fact logic reads.
local function apply_signed_sponsors()
    local career = ROOM.career
    LOGIC.signed_sponsor = {}
    if type(career) ~= "table" or type(career.sponsors) ~= "table" then
        return
    end
    for stage_key, hash in pairs(career.sponsors) do
        local stage = tonumber(stage_key)
        if stage ~= nil then
            LOGIC.signed_sponsor[stage] = hash
        end
    end
end

-- ---- connect ----------------------------------------------------------------

-- Logic from the room and the buttons: run at connect and whenever an option
-- button changes.
local function rebuild()
    local message = LOGIC:reset(ROOM.slot_data, room_locations(), option_values())
    apply_signed_sponsors()
    if ROOM.slot_data ~= nil then
        set_status(message)
    end
    for _, id in ipairs(ROOM.items) do
        LOGIC:add_item(id)
    end
    for _, id in ipairs(ROOM.checked) do
        LOGIC:check(id)
    end
    LOGIC:update()
    clear_spent_league_pins()
    dirty.panel = false
    refresh_panel()
    bump_logic()
end

-- A new connection: the room's options onto the buttons, every item and
-- section reset, logic rebuilt from the checked locations; then ask for and
-- watch the hints and career keys.
local function on_clear(slot_data)
    ROOM = { slot_data = slot_data, items = {}, checked = {} }
    applying = true
    Tracker.BulkUpdate = true
    local ok, err = pcall(function()
        if type(slot_data) == "table" and type(slot_data.options) == "table" then
            set_options(slot_data.options)
        end
        for _, code in pairs(TABLES.unlock_item_codes) do
            set_item_held(code, false)
        end
        for _, code in pairs(TABLES.part_item_codes) do
            local item = Tracker:FindObjectForCode(code)
            if item then
                item.Active = false
                item.AcquiredCount = 0
            end
        end
        for _, codes in ipairs({ TABLES.pins, TABLES.board_sections }) do
            for _, code in pairs(codes) do
                local section = Tracker:FindObjectForCode(code)
                if section then
                    section.AvailableChestCount = section.ChestCount
                end
            end
        end
        hints = {}
        dirty.hints = true
        show_layouts()
        local seen = {}
        for _, id in ipairs(Archipelago and Archipelago.CheckedLocations or {}) do
            if not seen[id] then
                seen[id] = true
                ROOM.checked[#ROOM.checked + 1] = id
            end
        end
        rebuild()
        for _, id in ipairs(ROOM.checked) do
            tick_section(id)
        end
    end)
    Tracker.BulkUpdate = false
    applying = false
    if not ok then
        set_status("The tracker could not read this room: " .. tostring(err))
    end
    bump_logic()
    local keys = { hints_key() }
    for _, name in ipairs(CAREER_KEYS) do
        keys[#keys + 1] = career_key(name)
    end
    Archipelago:SetNotify(keys)
    Archipelago:Get(keys)
end

-- ---- items ------------------------------------------------------------------

local function on_item(_, item_id)
    ROOM.items[#ROOM.items + 1] = item_id
    LOGIC:add_item(item_id)
    LOGIC:update()
    local code = TABLES.unlock_item_codes[item_id]
    if code then
        set_item_held(code, true)
    end
    local part = TABLES.part_item_codes[item_id]
    if part ~= nil then
        local item = Tracker:FindObjectForCode(part)
        if item and item.Type == "consumable" then
            if item.AcquiredCount < item.MaxCount then
                item.AcquiredCount = item.AcquiredCount + 1
            end
        elseif item then
            item.Active = true
        end
    end
    dirty.panel = true
    bump_logic()
end

-- ---- locations --------------------------------------------------------------

-- PopTracker replays every checked location after a resync, so a location
-- may arrive again.
local function on_location(location_id)
    if LOGIC.checked[location_id] then
        return
    end
    ROOM.checked[#ROOM.checked + 1] = location_id
    LOGIC:check(location_id)
    tick_section(location_id)
    local win = TABLES.wins[location_id]
    if win ~= nil and win[2] == "url_wins" then
        clear_spent_league_pins()
    end
    dirty.hints = true
    dirty.panel = true
    bump_logic()
end

-- ---- hints ------------------------------------------------------------------

-- Archipelago's HintStatus -> PopTracker's Highlight. A found hint (40) is
-- not drawn.
local HIGHLIGHT_OF_HINT_STATUS = {
    [0] = "Unspecified",
    [10] = "NoPriority",
    [20] = "Avoid",
    [30] = "Priority",
}

local highlighted = {}

-- Draw the stored hints on this slot's unchecked locations, writing only the
-- sections whose highlight changes.
local function redraw_hints()
    local wanted = {}
    if Archipelago ~= nil then
        local slot = Archipelago.PlayerNumber
        for _, hint in ipairs(hints) do
            local name = HIGHLIGHT_OF_HINT_STATUS[hint.status or 0]
            if hint.finding_player == slot and not hint.found and name
                    and not LOGIC.checked[hint.location] then
                local code = section_code(hint.location)
                if code then
                    wanted[code] = Highlight[name]
                end
            end
        end
    end
    for code in pairs(highlighted) do
        if wanted[code] == nil then
            local section = Tracker:FindObjectForCode(code)
            if section then
                section.Highlight = Highlight.None
            end
        end
    end
    for code, highlight in pairs(wanted) do
        local section = Tracker:FindObjectForCode(code)
        if section then
            section.Highlight = highlight
        end
    end
    highlighted = wanted
end

local function on_hints(key, value)
    if key ~= hints_key() then
        return
    end
    hints = type(value) == "table" and value or {}
    dirty.hints = true
end

-- ---- the client's career ----------------------------------------------------

-- The game's offered races as a set, for the pin rules.
local function offered_set(offers)
    if offers == nil then
        return nil
    end
    local offered = {}
    for _, record in ipairs(offers.offered or {}) do
        offered[record] = true
    end
    return offered
end

local function same_set(a, b)
    if a == nil or b == nil then
        return a == b
    end
    for key in pairs(a) do
        if not b[key] then
            return false
        end
    end
    for key in pairs(b) do
        if not a[key] then
            return false
        end
    end
    return true
end

-- The signed sponsors reach logic, the offered races the pin colours under
-- follow_offers, the rest is display (scripts/panel.lua).
local function on_career_key(key, value)
    for _, name in ipairs(CAREER_KEYS) do
        if key == career_key(name) then
            ROOM[name] = type(value) == "table" and value or nil
            if name == "career" then
                apply_signed_sponsors()
                refresh_panel()
                bump_logic()
            elseif name == "offers" then
                local before = ROOM.offered
                ROOM.offered = offered_set(ROOM.offers)
                show_client("offers")
                if view_toggle("follow_offers") and not same_set(before, ROOM.offered) then
                    bump_logic()
                end
            else
                show_client(name)
            end
            return
        end
    end
end

local function on_bounce(packet)
    local data = type(packet) == "table" and packet.data or nil
    if type(data) ~= "table" then
        return
    end
    if data.type == "nfsu2_race" then
        -- Only the start carries the laps, and an end has no field count: keep them from the race's earlier bounces.
        local before = ROOM.race
        if data.phase ~= "start" and before ~= nil and before.race == data.race then
            data.laps = data.laps or before.laps
            data.of = data.of or before.of
        end
        ROOM.race = data
        show_client("race")
    elseif data.type == "nfsu2_pos" and type(data.p) == "table" then
        ROOM.position = { x = data.p[1], y = data.p[2], z = data.p[3], heading = data.h, speed = data.v }
        show_client("position")
    end
end

-- ---- the frame --------------------------------------------------------------

local function on_frame()
    if dirty.hints then
        dirty.hints = false
        redraw_hints()
    end
    if dirty.panel then
        dirty.panel = false
        refresh_panel()
    end
end

-- ---- the buttons ------------------------------------------------------------

-- An option button: its value and text, the layouts it picks, and logic for
-- the same room.
local function on_option(name)
    read_button(name)
    show_layouts()
    if not applying then
        rebuild()
    end
end

-- The view button (follow_offers): its value, then the pins redrawn.
local function on_view(name)
    read_button(name)
    bump_logic()
end

-- ---- registration -----------------------------------------------------------

ScriptHost:AddOnFrameHandler("nfsu2 redraw", on_frame)
for name in pairs(TABLES.options) do
    ScriptHost:AddWatchForCode("nfsu2 option " .. name, name, on_option)
end
for name in pairs(TABLES.view_toggles) do
    ScriptHost:AddWatchForCode("nfsu2 view " .. name, name, on_view)
end

if Archipelago then
    Archipelago:AddClearHandler("nfsu2 clear", on_clear)
    Archipelago:AddItemHandler("nfsu2 item", on_item)
    Archipelago:AddLocationHandler("nfsu2 location", on_location)
    Archipelago:AddRetrievedHandler("nfsu2 hints", on_hints)
    Archipelago:AddSetReplyHandler("nfsu2 hints", on_hints)
    Archipelago:AddRetrievedHandler("nfsu2 career", on_career_key)
    Archipelago:AddSetReplyHandler("nfsu2 career", on_career_key)
    Archipelago:AddBouncedHandler("nfsu2 bounce", on_bounce)
end
