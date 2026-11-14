-- The side panel's Lua items: the room status; a card per stage, whose
-- tooltip says what the stage's clear waits on and whose badge shows races
-- opened against the stage's target; and the sponsor slot items, whose
-- tooltip names the races each opens. An unlock item the stage's clear needs
-- and is not held is marked "!".

local function panel_item(code, icon, name)
    local item = ScriptHost:CreateLuaItem()
    item.Name = name
    item.Icon = ImageReference:FromPackRelativePath(icon)
    item.IconMods = "@disabled"
    item.CanProvideCodeFunc = function(_, wanted)
        return wanted == code
    end
    item.ProvidesCodeFunc = function()
        return 0
    end
    item.OnLeftClickFunc = function() end
    item.OnRightClickFunc = function() end
    item.SaveFunc = function()
        return {}
    end
    item.LoadFunc = function() end
    return item
end

local STATUS_ITEM = panel_item("status", "images/icons/status_warn.png", "Not connected")

local function set_slot_held(item, held)
    item.ItemState.held = held
    item.IconMods = held and "" or "@disabled"
end

local SLOT_ITEMS = {}
for stage, slots in pairs(TABLES.item_codes.slot) do
    for slot, code in pairs(slots) do
        local item = panel_item(code, "images/icons/slot" .. slot .. ".png",
            TABLES.item_names[TABLES.slot_items[stage][slot]])
        item.ItemState = { held = false, stage = stage, slot = slot }
        item.ProvidesCodeFunc = function(self)
            return self.ItemState.held and 1 or 0
        end
        item.OnLeftClickFunc = function(self)
            set_slot_held(self, not self.ItemState.held)
        end
        item.OnRightClickFunc = function(self)
            set_slot_held(self, false)
        end
        item.SaveFunc = function(self)
            return { held = self.ItemState.held }
        end
        item.LoadFunc = function(self, data)
            set_slot_held(self, type(data) == "table" and data.held == true)
        end
        SLOT_ITEMS[code] = item
    end
end

-- An unlock item lit as received, or dark: a sponsor slot item or a JSON toggle.
function set_item_held(code, held)
    local slot_item = SLOT_ITEMS[code]
    if slot_item then
        set_slot_held(slot_item, held)
        return
    end
    local item = Tracker:FindObjectForCode(code)
    if item then
        item.Active = held
    end
end

local STAGE_ITEMS = {}
for stage = 0, 5 do
    STAGE_ITEMS[stage] = panel_item("stage" .. stage,
        "images/stages/stage" .. stage .. ".png", "Stage " .. stage)
end

function set_status(message)
    if message then
        STATUS_ITEM.Icon = ImageReference:FromPackRelativePath("images/icons/status_warn.png")
        STATUS_ITEM.IconMods = ""
        STATUS_ITEM.Name = message
        STATUS_ITEM:SetOverlay("!")
        print(message)
    else
        STATUS_ITEM.Icon = ImageReference:FromPackRelativePath("images/icons/status_ok.png")
        STATUS_ITEM.IconMods = ""
        STATUS_ITEM.Name = "Tracking (apworld " .. TABLES.world_version .. ")"
        STATUS_ITEM:SetOverlay("")
    end
end

local function race_name(record)
    if record == nil then
        return "not a career race"
    end
    return TABLES.race_places[record] or string.format("race #%d", record)
end

local function sponsor_name(offer)
    return (offer.sponsor:gsub("_", " "))
end

local function stage_label(stage)
    return string.format("Stage %d", stage)
end

-- A sponsor slot item's tooltip: whether its stage's clear needs it, and the
-- races it opens with each sponsor the stage counts.
local function slot_text(item, needed)
    local stage = item.ItemState.stage
    local id = TABLES.slot_items[stage][item.ItemState.slot]
    local name = TABLES.item_names[id]
    if TABLES.signable[stage] == nil then
        return name .. ": no sponsors"
    end
    local needs = LOGIC.ready and LOGIC.stage_needs[stage] or nil
    if needs == nil then
        return name
    end
    local in_clear = false
    for _, slot_id in ipairs(needs.slot_items) do
        in_clear = in_clear or slot_id == id
    end
    local parts = { "the clear does not need it" }
    if needed[id] then
        parts[1] = "the clear needs it, not held: hint it"
    elseif in_clear then
        parts[1] = "the clear needs it"
    end
    for _, offer in ipairs(LOGIC:stage_offers(stage)) do
        local races = {}
        for _, record in ipairs(offer.races) do
            if LOGIC.sponsor[record].item == id then
                races[#races + 1] = race_name(record)
            end
        end
        if #races > 0 then
            parts[#parts + 1] = string.format("%s: %s", sponsor_name(offer), table.concat(races, ", "))
        end
    end
    return name .. ": " .. table.concat(parts, "; ")
end

function refresh_panel()
    local needed = {}
    for stage = 0, 5 do
        local item = STAGE_ITEMS[stage]
        local summary = LOGIC.ready and LOGIC:stage_summary(stage) or nil
        local facts = {}
        if summary == nil then
            local reached = LOGIC.ready and LOGIC:reached(stage)
            item.IconMods = reached and "" or "@disabled"
            if reached then
                facts[1] = "nothing to clear"
            end
            item:SetOverlay("")
        else
            local lines, missing = LOGIC:clear_needs(stage)
            for _, id in ipairs(missing) do
                needed[id] = true
            end
            if summary.cleared then
                facts[#facts + 1] = "cleared"
            elseif summary.cleared_out_of_logic then
                facts[#facts + 1] = "cleared out of logic"
            elseif not summary.reached then
                facts[#facts + 1] = "not reached"
            end
            if #lines > 0 then
                facts[#facts + 1] = "Needs: " .. table.concat(lines, ", ")
            end
            facts[#facts + 1] = string.format("Races won: %d", summary.won)
            -- Orange: every race the target counts is open and something else holds the clear back.
            local waiting = summary.reached and not summary.cleared and summary.opened >= summary.target
            item.IconMods = summary.reached and "" or "@disabled"
            item:SetOverlay(string.format("%d/%d", math.min(summary.opened, summary.target), summary.target))
            item:SetOverlayColor((summary.cleared and "#40ff40") or (waiting and "#ffb040") or "#ffffff")
        end
        item.Name = stage_label(stage) .. (#facts > 0 and ": " .. table.concat(facts, "; ") or "")
    end
    for _, item in pairs(SLOT_ITEMS) do
        item.Name = slot_text(item, needed)
        item:SetOverlay(needed[TABLES.slot_items[item.ItemState.stage][item.ItemState.slot]] and "!" or "")
        item:SetOverlayColor("#ff4040")
    end
    for stage, code in pairs(TABLES.item_codes.finale) do
        local item = Tracker:FindObjectForCode(code)
        if item then
            item:SetOverlay(needed[TABLES.finale_items[stage]] and "!" or "")
            item:SetOverlayColor("#ff4040")
        end
    end
end
