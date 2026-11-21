-- The side panel's Lua items: the room status; the room row and the Stats
-- tab, which show the game client's values; a card per stage, whose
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

-- ---- the game client's values ---------------------------------------------

local ACTIVITY = {
    menu = "menu",
    front_end = "career menus",
    free_roam = "free roam",
    race = "race",
    loading = "loading",
}

local PHASE = {
    start = "Started",
    split = "Running",
    leg_finish = "Leg finished",
    finish = "Finished",
    ended = "Ended",
}

-- Why a race ended: the racer's finish status, or the player leaving.
local END_REASON = {
    knocked_out = "knocked out",
    drag_blown_engine = "engine blown",
    drag_totalled = "car wrecked",
    timeup = "time up",
    online_disconnect = "disconnected",
    unknown = "out",
    abandoned = "abandoned",
}

-- What holds the game's offer rebuild back: the prologue's state, or a
-- career step the game has pending.
local OFFERS_BLOCKED = {
    ["dday-gate1-unset"] = "prologue not started",
    ["dday-step-active"] = "career step pending",
    ["dday-race-b-current"] = "prologue: garage next",
    ["dday-gate2-set"] = "prologue running",
}

-- A client token as the player reads it; a token the table lacks as sent.
local function words(table_of_words, token)
    return table_of_words[token] or tostring(token)
end

local function race_name(record)
    if record == nil then
        return "not a career race"
    end
    return TABLES.race_places[record] or string.format("race #%d", record)
end

local function race_list(records)
    local names = {}
    for _, record in ipairs(records or {}) do
        names[#names + 1] = race_name(record)
    end
    return table.concat(names, "; ")
end

local function sponsor_name(offer)
    return (offer.sponsor:gsub("_", " "))
end

-- The client's per-stage pair {done, total} for a stage, or nil.
local function stage_pair(field, stage)
    local by_stage = ROOM.career and ROOM.career[field]
    local pair = type(by_stage) == "table" and by_stage[tostring(stage)] or nil
    return type(pair) == "table" and pair or nil
end

-- The client's fields, each read from one client value (`key`): the Stats
-- tab shows one per row (stats_panel in layouts/tracker.json lists their
-- items), the room row's tooltips join them. `value` is nil while the client has not
-- sent it; `detail` is the longer form a tooltip shows.
local FIELDS = {
    { code = "stage", label = "Stage", key = "career", value = function(career)
        return career.stage == 6 and "finished" or tostring(career.stage)
    end },
    { code = "sponsor", label = "Sponsor", key = "career", value = function(career)
        if TABLES.signable[career.stage] == nil then
            return nil
        end
        local signed = LOGIC.signed_sponsor[career.stage]
        if signed == nil then
            return "none"
        end
        for _, offer in ipairs(LOGIC.offers[career.stage] or {}) do
            if offer.hash == signed then
                return sponsor_name(offer)
            end
        end
        return "unknown"
    end },
    { code = "activity", label = "Activity", key = "live", value = function(live)
        return words(ACTIVITY, live.act)
    end },
    { code = "area", label = "Area", key = "live", value = function(live)
        return live.nbh and (TABLES.neighbourhood_names[live.nbh] or "unknown")
    end },
    { code = "car", label = "Car", key = "live", value = function(live)
        return live.car and (TABLES.car_names[live.car] or "unknown")
    end },
    { code = "stars", label = "Stars", key = "live", value = function(live)
        return type(live.stars) == "number" and string.format("%.2f", live.stars) or nil
    end },
    { code = "suv", label = "SUV", key = "live", value = function(live)
        if type(live.suv) ~= "boolean" then
            return nil
        end
        return live.suv and "yes" or "no"
    end },
    { code = "cash", label = "Cash", key = "live", value = function(live)
        if live.cash == nil then
            return nil
        end
        local digits = tostring(math.abs(live.cash))
        local grouped = digits:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
        return (live.cash < 0 and "-$" or "$") .. grouped
    end },
    { code = "offered", label = "Offered", key = "offers", value = function(offers)
        return tostring(#(offers.offered or {}))
    end, detail = function(offers)
        return race_list(offers.offered)
    end },
    { code = "unoffered", label = "Unoffered", key = "offers", value = function(offers)
        return tostring(#(offers.unoffered or {}))
    end, detail = function(offers)
        return race_list(offers.unoffered)
    end },
    { code = "quota", label = "Quota", key = "career", value = function(career)
        local quota = TABLES.offer_quotas[career.stage]
        if quota == nil then
            return nil
        end
        local text = string.format("%d per race type, SUV %d", quota.race_type, quota.suv)
        if quota.hidden then
            text = text .. string.format(", hidden %d", quota.hidden)
        end
        return text
    end },
    { code = "blocked", label = "Blocked", key = "offers", value = function(offers)
        return offers.blocked ~= nil and words(OFFERS_BLOCKED, offers.blocked) or "no"
    end },
    { code = "race", label = "Race", key = "race", value = function(race)
        return race_name(race.race)
    end },
    { code = "phase", label = "Phase", key = "race", value = function(race)
        local phase = words(PHASE, race.phase)
        return race.reason and (phase .. ": " .. words(END_REASON, race.reason)) or phase
    end },
    { code = "leg", label = "Leg", key = "race", value = function(race)
        return race.leg and race.legs and string.format("%d/%d", race.leg, race.legs)
    end },
    { code = "lap", label = "Lap", key = "race", value = function(race)
        return race.lap and race.laps and string.format("%d/%d", math.min(race.lap + 1, race.laps), race.laps)
    end },
    { code = "place", label = "Place", key = "race", value = function(race)
        if race.place == nil then
            return nil
        end
        return race.of and string.format("%d/%d", race.place, race.of) or tostring(race.place)
    end },
    { code = "time", label = "Time", key = "race", value = function(race)
        if race.t_ms then
            local seconds = race.t_ms / 1000
            return string.format("%d:%06.3f", seconds // 60, seconds % 60)
        end
        return race.drift_points and string.format("%d points", race.drift_points)
    end },
    { code = "position", label = "Position", key = "position", value = function(position)
        if position.x == nil then
            return nil
        end
        local text = string.format("%d, %d, %d", position.x, position.y or 0, position.z or 0)
        if position.heading then
            text = text .. string.format(", %d°", position.heading)
        end
        if position.speed then
            text = text .. string.format(", %d km/h", math.floor(position.speed * 0.36 + 0.5))
        end
        return text
    end },
}

local FIELD = {}
for _, field in ipairs(FIELDS) do
    FIELD[field.code] = field
    local label = panel_item("stats_" .. field.code .. "_label", "images/icons/blank.png", field.label)
    label.IconMods = ""
    label:SetOverlay(field.label)
    label:SetOverlayAlign("left")
    label:SetOverlayFontSize(12)
    label:SetOverlayColor("#a0a0a0")
    -- No name: PopTracker gives a nameless item no hover text, so a value
    -- that changes every split never takes over the status line.
    field.item = panel_item("stats_" .. field.code, "images/icons/blank.png", "")
    field.item.IconMods = ""
    field.item:SetOverlayAlign("left")
    field.item:SetOverlayFontSize(12)
    field.item:SetOverlay("-")
end

local function field_value(field, long)
    local data = ROOM[field.key]
    if data == nil then
        return nil
    end
    if long and field.detail then
        local value = field.value(data)
        local detail = field.detail(data)
        return detail ~= "" and string.format("%s (%s)", value, detail) or value
    end
    return field.value(data)
end

-- The room row: one item per group of fields, its tooltip the fields that
-- have a value, its badge one of them. No field that changes every split:
-- a hovered item rewrites the status line on each change.
local ROOM_ITEMS = {
    {
        item = panel_item("career_live", "images/icons/career_live.png", "Career: no client data"),
        title = "Career",
        fields = { "stage", "sponsor", "activity", "area", "car", "stars", "suv", "cash" },
        badge = function()
            local career = ROOM.career
            return career and (career.stage == 6 and "END" or string.format("S%d", career.stage)) or "", "#ffffff"
        end,
    },
    {
        item = panel_item("career_offers", "images/icons/career_offers.png", "Offers: no client data"),
        title = "Offers",
        fields = { "offered", "unoffered", "quota", "blocked" },
        badge = function()
            local offers = ROOM.offers
            if offers == nil then
                return "", "#ffffff"
            end
            return tostring(#(offers.offered or {})), offers.blocked ~= nil and "#ff4040" or "#ffffff"
        end,
    },
    {
        item = panel_item("career_race", "images/icons/career_race.png", "Race: no client data"),
        title = "Race",
        fields = { "race", "phase", "leg" },
        badge = function()
            local race = ROOM.race
            return race and race.leg and race.legs and race.legs > 1 and string.format("L%d", race.leg) or "", "#ffffff"
        end,
    },
}

-- Write the room row and stats items that read the client value `key`, or
-- every one when `key` is nil.
function show_client(key)
    for _, room_item in ipairs(ROOM_ITEMS) do
        local reads_key = key == nil
        for _, code in ipairs(room_item.fields) do
            reads_key = reads_key or FIELD[code].key == key
        end
        if reads_key then
            local parts = {}
            for _, code in ipairs(room_item.fields) do
                local value = field_value(FIELD[code], true)
                if value ~= nil then
                    parts[#parts + 1] = FIELD[code].label .. ": " .. value
                end
            end
            local item = room_item.item
            item.Name = #parts > 0 and table.concat(parts, "; ") or room_item.title .. ": no client data"
            item.IconMods = #parts > 0 and "" or "@disabled"
            local badge, colour = room_item.badge()
            item:SetOverlay(badge)
            item:SetOverlayColor(colour)
        end
    end
    for _, field in ipairs(FIELDS) do
        if key == nil or field.key == key then
            field.item:SetOverlay(field_value(field, false) or "-")
        end
    end
end

-- What the game reports about a stage: its DVDs and covers.
local function career_stage_facts(stage)
    local facts = {}
    local dvds = stage_pair("dvds", stage)
    if dvds then
        facts[#facts + 1] = string.format("DVDs: %d/%d", dvds[1], dvds[2])
    end
    local covers = stage_pair("covers", stage)
    if covers then
        facts[#facts + 1] = string.format("Covers: %d/%d", covers[1], covers[2])
    end
    return facts
end

local function stage_label(stage)
    local career = ROOM.career
    if career and career.stage == stage then
        return string.format("Stage %d (current)", stage)
    end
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
    show_client(nil)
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
        for _, fact in ipairs(career_stage_facts(stage)) do
            facts[#facts + 1] = fact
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
