-- The tracked Archipelago room: slot data, the items received and the
-- locations checked, kept in ROOM so logic (LOGIC, scripts/logic.lua) can be
-- rebuilt when an option button changes.
--
-- The handlers, registered at the bottom:
--   clear             on_clear        reset the room
--   item              on_item
--   location          on_location
--   frame             on_frame        the redraws the handlers above defer
--   option buttons    on_option       their value, the layouts, logic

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
local dirty = { panel = false }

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

-- ---- connect ----------------------------------------------------------------

-- Logic from the room and the buttons: run at connect and whenever an option
-- button changes.
local function rebuild()
    local message = LOGIC:reset(ROOM.slot_data, room_locations(), option_values())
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
    dirty.panel = false
    refresh_panel()
    bump_logic()
end

-- A new connection: the room's options onto the buttons, every item and
-- section reset, logic rebuilt from the checked locations.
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
    dirty.panel = true
    bump_logic()
end

-- ---- the frame --------------------------------------------------------------

local function on_frame()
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

-- ---- registration -----------------------------------------------------------

ScriptHost:AddOnFrameHandler("nfsu2 redraw", on_frame)
for name in pairs(TABLES.options) do
    ScriptHost:AddWatchForCode("nfsu2 option " .. name, name, on_option)
end

if Archipelago then
    Archipelago:AddClearHandler("nfsu2 clear", on_clear)
    Archipelago:AddItemHandler("nfsu2 item", on_item)
    Archipelago:AddLocationHandler("nfsu2 location", on_location)
end
