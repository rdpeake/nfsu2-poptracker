-- The seed's logic: the apworld's rules (rules.py) stated as table lookups.
--
-- The static tables (scripts/generated/tables.lua, tools/packgen.py says what
-- each holds) are keyed by location id and retail career record. Slot data's
-- `tracker` block says which record each location is in this seed and what
-- each stage needs. Logic is in items held: the only computed facts are, per
-- stage, how many of its visible races the held items open and whether the
-- stage's league is won and whether it is cleared, refreshed by `update` after
-- items change. `out_of_logic` is the same logic with every stage's drag parts
-- counted as held, the only requirement it relaxes.
--
-- Pure Lua, no PopTracker globals: the tests drive it directly.

local Logic = {}
Logic.__index = Logic

local NO_TRACKER = "No tracker data in this room: pins without logic"

function Logic.new(tables)
    local self = setmetatable({}, Logic)
    self.tables = tables
    self:clear()
    return self
end

function Logic:clear()
    self.ready = false
    self.message = nil
    self.held = {}
    self.checked = {}
    -- Per stage, the win checks sent of each counter.
    self.wins_won = {}
    self.exists = nil
    self.record_of = {}
    self.location_of = {}
    self.race = {}
    self.sponsor = {}
    self.league = {}
    self.url_checks = {}
    self.offers = {}
    -- The sponsor signed at each stage, by hash, from the client's career key.
    self.signed_sponsor = {}
    self.stage_needs = {}
    self.opening_slots = {}
    self.drag_item = {}
    self.drag_held = 0
    self.not_progression = {}
    self.part_stage = {}
    self.part_garage_slot = {}
    self.league_won = { [0] = true }
    self.cleared = { [0] = true }
    self.opened = {}
    self.auto_send = false
    self.suv_rung = nil
    self.waive_parts = false
    -- A view of this logic with its own counts: every other field reads through to this one.
    self.out_of_logic = setmetatable({
        waive_parts = true,
        opened = {},
        league_won = { [0] = true },
        cleared = { [0] = true },
    }, { __index = self })
end

-- Prepare for one room. `location_ids` lists every location of the slot
-- (checked and missing), or is nil when unknown. `options` holds the option
-- values logic reads (race_sanity, stage_exit_checks, suv_races), by key as
-- slot data's `options` spells them; the room's own when omitted. Returns
-- nil when the room is tracked, else the sentence to show.
function Logic:reset(slot_data, location_ids, options)
    self:clear()
    local tables = self.tables
    if type(slot_data) ~= "table" or type(slot_data.tracker) ~= "table" then
        self.message = NO_TRACKER
        return self.message
    end
    local scheme = slot_data.id_scheme or {}
    if scheme.hash ~= tables.id_scheme.hash then
        self.message = string.format("Room's id scheme %s, pack's %s (apworld %s): pins without logic",
            tostring(scheme.hash), tables.id_scheme.hash, tables.world_version)
        return self.message
    end
    local tracker = slot_data.tracker
    options = options or slot_data.options or {}
    local full = options.race_sanity == "full"
    self.auto_send = options.stage_exit_checks == "auto_send"
    if options.suv_races ~= "any_car" then
        self.suv_rung = tracker.suv_rung
    end

    if location_ids then
        self.exists = {}
        for _, id in ipairs(location_ids) do
            self.exists[id] = true
        end
    end

    for location_key, record in pairs(tracker.races or {}) do
        local location = tonumber(location_key)
        local info = tables.race_locations[location]
        if info == nil then
            local message = string.format("Race location %s unknown to apworld %s: pins without logic",
                location_key, tables.world_version)
            self:clear()
            self.message = message
            return message
        end
        local item = nil
        if info.finale or full then
            item = info.item
        elseif not info.hidden and not info.grand_final then
            local groups = tables.group_items[info.stage] or {}
            item = groups[tables.race_type[record]]
        end
        self.record_of[location] = record
        self.location_of[record] = location
        self.race[record] = {
            stage = info.stage,
            item = item,
            finale = info.finale,
            hidden = info.hidden,
            grand_final = info.grand_final,
            drag = tables.race_type[record] == "DRAG" and not info.hidden,
            suv = tables.suv[record],
        }
    end

    -- A sponsor race is offered at its stage, opened by the item of its lowest slot over the stage's sponsors.
    for stage_key, offers in pairs(tracker.sponsor_offers or {}) do
        local stage = tonumber(stage_key)
        self.offers[stage] = offers
        local lowest = {}
        for _, offer in ipairs(offers) do
            for slot, record in ipairs(offer.races) do
                if lowest[record] == nil or slot < lowest[record] then
                    lowest[record] = slot
                end
            end
        end
        self.opening_slots[stage] = {}
        for record, slot in pairs(lowest) do
            self.opening_slots[stage][slot] = true
            self.sponsor[record] = { stage = stage, item = (tables.slot_items[stage] or {})[slot] }
        end
    end

    for stage_key, seed_stage in pairs(tracker.stages or {}) do
        local stage = tonumber(stage_key)
        local slots = seed_stage.sponsor_slots or 0
        local url_rungs = {}
        for _, league_race in ipairs(seed_stage.league or {}) do
            local record = league_race[1]
            local wins = league_race[2]
            if wins ~= nil then
                url_rungs[#url_rungs + 1] = wins
            end
            self.league[record] = { stage = stage, wins = wins }
        end
        local slot_items = {}
        local exists = self.opening_slots[stage] or {}
        for slot = 1, slots do
            if exists[slot] then
                slot_items[#slot_items + 1] = tables.slot_items[stage][slot]
            end
        end
        self.stage_needs[stage] = {
            target = seed_stage.regular[1],
            hidden = seed_stage.regular[3],
            visible = seed_stage.visible or {},
            url = url_rungs,
            slots = slots,
            slot_items = slot_items,
            drag_parts = seed_stage.drag_parts or 0,
        }
    end
    for _, race in pairs(self.race) do
        if race.finale and self.stage_needs[race.stage] then
            self.stage_needs[race.stage].finale_item = race.item
        end
    end

    for location, win in pairs(tables.wins) do
        if win[2] == "url_wins" and self:location_exists(location) then
            self.url_checks[win[1]] = self.url_checks[win[1]] or {}
            table.insert(self.url_checks[win[1]], location)
        end
    end

    for _, id in ipairs(tracker.drag_items or {}) do
        self.drag_item[id] = true
    end
    -- Race unlocks and drag part items that are not progression in this seed
    -- never satisfy a rule.
    for _, id in ipairs(tracker.not_progression or {}) do
        self.not_progression[id] = true
    end

    for part_key, planned in pairs(tracker.parts or {}) do
        local part = tables.parts[tonumber(part_key)]
        if part then
            local floor = planned[1]
            if part.location then
                self.part_stage[part.location] = floor
                self.part_garage_slot[part.location] = 0
            end
            for slot, location in pairs(part.cars or {}) do
                self.part_stage[location] = math.max(floor, tables.car_slot_stage[slot])
                self.part_garage_slot[location] = slot
            end
        end
    end

    self.ready = true
    return nil
end

function Logic:add_item(id)
    self.held[id] = (self.held[id] or 0) + 1
    if self.drag_item[id] and not self.not_progression[id] then
        self.drag_held = self.drag_held + 1
    end
end

function Logic:check(location)
    if self.checked[location] then
        return
    end
    self.checked[location] = true
    local win = self.tables.wins[location]
    if win ~= nil then
        local by_counter = self.wins_won[win[1]] or {}
        by_counter[win[2]] = (by_counter[win[2]] or 0) + 1
        self.wins_won[win[1]] = by_counter
    end
end

function Logic:has(id)
    return id ~= nil and not self.not_progression[id] and (self.held[id] or 0) > 0
end

function Logic:parts_ok(stage)
    if self.waive_parts then
        return true
    end
    local needs = self.stage_needs[stage]
    return needs == nil or needs.drag_parts <= 0 or self.drag_held >= needs.drag_parts
end

-- One race counted toward a stage's opened races: its unlock held, and for a
-- drag race at a stage that requires parts, the parts.
function Logic:open(record)
    local race = self.race[record]
    if race == nil or not self:has(race.item) then
        return false
    end
    return not race.drag or self:parts_ok(race.stage)
end

function Logic:update()
    self:settle()
    self.out_of_logic:settle()
end

function Logic:settle()
    for stage = 1, 5 do
        local needs = self.stage_needs[stage]
        local before = self.cleared[stage - 1]
        if needs == nil then
            self.opened[stage] = 0
            self.league_won[stage] = before
            self.cleared[stage] = before
        else
            local opened = 0
            for _, record in ipairs(needs.visible) do
                if self:open(record) then
                    opened = opened + 1
                end
            end
            self.opened[stage] = opened
            local ok = before and opened >= needs.target
            if ok and needs.finale_item and not self:has(needs.finale_item) then
                ok = false
            end
            if ok then
                for _, item in ipairs(needs.slot_items) do
                    if not self:has(item) then
                        ok = false
                    end
                end
            end
            if ok and needs.slots > 0 and not self:signable(stage) then
                ok = false
            end
            self.league_won[stage] = ok
            self.cleared[stage] = ok and self:advanced(stage)
        end
    end
end

-- The grand final's stage advances on the grand final, offered once its
-- league is won; every other stage on its league's last race.
function Logic:advanced(stage)
    local grand_final = self.tables.grand_final
    return stage ~= grand_final.stage or self:region_open(grand_final.record)
end

function Logic:reached(stage)
    return stage <= 0 or self.cleared[stage - 1] == true
end

function Logic:region_open(record)
    local opens = self.tables.region_opens_at[record]
    return opens == nil or opens <= 0 or self.cleared[opens - 1] == true
end

function Logic:signable(stage)
    local need = self.tables.signable[stage] or 0
    return need <= 0 or (self.opened[stage] or 0) >= need
end

function Logic:suv_ok(race)
    if self.suv_rung == nil or not race.suv or race.stage > self.tables.suv_stage then
        return true
    end
    return (self.opened[self.tables.suv_stage] or 0) >= self.suv_rung
end

-- Is the race check of `record` in logic? nil when the record has no check.
function Logic:race_in_logic(record)
    local race = self.race[record]
    if race == nil then
        return nil
    end
    local stage = race.stage
    if not self:reached(stage) then
        return false
    end
    if race.grand_final then
        return self.league_won[stage] == true and self:region_open(record)
    end
    if race.hidden then
        if self.auto_send then
            return self.cleared[stage] == true
        end
        return self:region_open(record)
    end
    if not self:has(race.item) then
        return false
    end
    if race.finale and not self.league_won[stage] then
        return false
    end
    if race.drag and not self:parts_ok(stage) then
        return false
    end
    return self:suv_ok(race) and self:region_open(record)
end

-- Can the league race be driven: its stage reached, its region open, and the
-- regular wins it opens at, or for the league's last race the league won.
function Logic:league_race_open(record)
    local league = self.league[record]
    local stage = league.stage
    if not self:reached(stage) or not self:region_open(record) then
        return false
    end
    if league.wins == nil then
        return self.league_won[stage] == true
    end
    return (self.opened[stage] or 0) >= league.wins
end

-- Whether a "Stage S URL Win n" check of the stage is still to be sent.
function Logic:url_win_open(stage)
    for _, location in ipairs(self.url_checks[stage] or {}) do
        if not self.checked[location] then
            return true
        end
    end
    return false
end

-- The sponsors whose offers count at the stage: the signed one once known, every one until then.
function Logic:stage_offers(stage)
    local offers = self.offers[stage] or {}
    local signed = self.signed_sponsor[stage]
    if signed == nil then
        return offers
    end
    for _, offer in ipairs(offers) do
        if offer.hash == signed then
            return { offer }
        end
    end
    return offers
end

-- Whether the sponsors counted at the race's stage offer it.
function Logic:sponsor_offers(record)
    for _, offer in ipairs(self:stage_offers(self.sponsor[record].stage)) do
        for _, offered in ipairs(offer.races) do
            if offered == record then
                return true
            end
        end
    end
    return false
end

-- Can the sponsor race be driven: the item of its lowest slot over every
-- sponsor of its stage held (the game keeps that one), its stage reached, its
-- region open, a sponsor signable and the signed sponsor offering it.
function Logic:sponsor_race_open(record)
    local sponsor = self.sponsor[record]
    local stage = sponsor.stage
    return self:has(sponsor.item) and self:reached(stage) and self:region_open(record) and self:signable(stage)
        and self:sponsor_offers(record)
end

function Logic:win_in_logic(stage, counter, n)
    local needs = self.stage_needs[stage]
    if needs == nil or not self:reached(stage) then
        return false
    end
    local opened = self.opened[stage] or 0
    local ok
    if counter == "regular_wins" then
        local need = n
        if n > needs.target then
            need = math.max(0, n - needs.hidden)
        end
        ok = need <= 0 or opened >= need
        if n > needs.target and self.auto_send and need > 0 then
            ok = ok or self.cleared[stage] == true
        end
    else
        local rung = needs.url[n]
        if rung == nil then
            ok = self.league_won[stage] == true
        else
            ok = rung <= 0 or opened >= rung
            if self.auto_send and rung > 0 then
                ok = ok or self.cleared[stage] == true
            end
        end
    end
    return ok
end

function Logic:sponsor_slot_in_logic(stage, slot)
    if not self:reached(stage) then
        return false
    end
    local exists = self.opening_slots[stage] or {}
    local items = self.tables.slot_items[stage] or {}
    for i = 1, slot do
        if exists[i] and not self:has(items[i]) then
            return false
        end
    end
    return self:signable(stage)
end

function Logic:garage(slot)
    for i = 1, slot do
        local stage = self.tables.sponsor_stages[i]
        if stage == nil or not self:signable(stage) then
            return false
        end
    end
    return true
end

function Logic:part_in_logic(location)
    local stage = self.part_stage[location]
    if stage == nil or not self:reached(stage) then
        return false
    end
    local slot = self.part_garage_slot[location]
    return slot == 0 or self:garage(slot)
end

function Logic:location_exists(location)
    return self.exists == nil or self.exists[location] == true
end

-- Is the location in logic? nil for an id this logic does not place.
function Logic:in_logic(location)
    local record = self.record_of[location]
    if record ~= nil then
        return self:race_in_logic(record)
    end
    local win = self.tables.wins[location]
    if win ~= nil then
        return self:win_in_logic(win[1], win[2], win[3])
    end
    local slot = self.tables.sponsor_locations[location]
    if slot ~= nil then
        return self:sponsor_slot_in_logic(slot[1], slot[2])
    end
    if self.part_stage[location] ~= nil then
        return self:part_in_logic(location)
    end
    return nil
end

-- The stage a board location id is filed under: its own stage for a win or
-- sponsor check, the planned one for a part.
function Logic:board_stage(location)
    local win = self.tables.wins[location]
    if win ~= nil then
        return win[1]
    end
    local slot = self.tables.sponsor_locations[location]
    if slot ~= nil then
        return slot[1]
    end
    return self.part_stage[location]
end

-- What the stage's clear still waits on, terse, and the unlock items among it
-- not held; nothing once it is cleared in logic.
function Logic:clear_needs(stage)
    local needs = self.stage_needs[stage]
    local lines = {}
    local missing = {}
    if needs == nil or self.cleared[stage] then
        return lines, missing
    end
    local names = self.tables.item_names
    local opened = self.opened[stage] or 0
    if not self:reached(stage) then
        lines[#lines + 1] = string.format("Stage %d cleared", stage - 1)
    end
    if opened < needs.target then
        lines[#lines + 1] = string.format("races open %d/%d", opened, needs.target)
    end
    if needs.drag_parts > 0 and self.drag_held < needs.drag_parts then
        lines[#lines + 1] = string.format("drag parts %d/%d", self.drag_held, needs.drag_parts)
    end
    if needs.slots > 0 and not self:signable(stage) then
        lines[#lines + 1] = string.format("races open to sign a sponsor %d/%d", opened, self.tables.signable[stage])
    end
    for _, item in ipairs(needs.slot_items) do
        if not self:has(item) then
            lines[#lines + 1] = names[item]
            missing[#missing + 1] = item
        end
    end
    if needs.finale_item and not self:has(needs.finale_item) then
        lines[#lines + 1] = names[needs.finale_item]
        missing[#missing + 1] = needs.finale_item
    end
    if self.league_won[stage] then
        lines[#lines + 1] = "the grand final's region"
    end
    return lines, missing
end

-- A stage's counts, for the panel and the acceptance dump.
function Logic:stage_summary(stage)
    local needs = self.stage_needs[stage]
    if needs == nil then
        return nil
    end
    local slots_held = 0
    for _, item in ipairs(needs.slot_items) do
        if self:has(item) then
            slots_held = slots_held + 1
        end
    end
    return {
        reached = self:reached(stage),
        cleared = self.cleared[stage] == true,
        cleared_out_of_logic = self.out_of_logic.cleared[stage] == true,
        opened = self.opened[stage] or 0,
        target = needs.target,
        slot_items = #needs.slot_items,
        slots_held = slots_held,
        drag_parts = needs.drag_parts,
        drag_held = self.drag_held,
        won = (self.wins_won[stage] or {}).regular_wins or 0,
    }
end

return Logic
