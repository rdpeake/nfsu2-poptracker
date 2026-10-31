-- Replays every fixture in tests/fixtures/: at each point of a played seed the
-- pack's logic must put exactly the locations in logic that Archipelago's own
-- rules do (`tests/make_fixtures.py`), and out of logic exactly those the
-- world's Universal Tracker glitches item adds.
--
--     lua tests/logic_test.lua [pack root]

local root = arg[1] or "."
package.path = root .. "/scripts/?.lua;" .. package.path

local Logic = require("logic")
local tables = dofile(root .. "/scripts/generated/tables.lua")
local fixtures = dofile(root .. "/tests/fixtures/index.lua")

local failures = 0
local checked = 0

local function fail(fmt, ...)
    failures = failures + 1
    if failures <= 40 then
        print(string.format(fmt, ...))
    end
end

-- How many stages hold a different number of races than the retail career:
-- the replay must cover seeds whose stage sizes moved.
local function moved_stages(logic, retail_stage)
    local seed = {}
    local retail = {}
    for record, race in pairs(logic.race) do
        if not race.hidden then
            seed[race.stage] = (seed[race.stage] or 0) + 1
            local stage = retail_stage[record]
            retail[stage] = (retail[stage] or 0) + 1
        end
    end
    local moved = 0
    for stage = 0, 5 do
        if (seed[stage] or 0) ~= (retail[stage] or 0) then
            moved = moved + 1
        end
    end
    return moved
end

local resized = 0
-- Points where a stage is cleared only out of logic, and a location of the
-- next stage is a sequence break rather than out of reach.
local parts_short = 0

for _, name in ipairs(fixtures) do
    local fixture = dofile(root .. "/tests/fixtures/" .. name .. ".lua")
    local logic = Logic.new(tables)
    if logic:reset(fixture.slot_data, fixture.locations) == nil
            and moved_stages(logic, fixture.retail_stage) > 0 then
        resized = resized + 1
    end
    for point_number, point in ipairs(fixture.points) do
        local message = logic:reset(fixture.slot_data, fixture.locations)
        if message then
            fail("%s: the room was refused: %s", name, message)
            break
        end
        for id, count in pairs(point.items) do
            for _ = 1, count do
                logic:add_item(id)
            end
        end
        logic:update()
        local expected = {}
        for _, id in ipairs(point.in_logic) do
            expected[id] = "in logic"
        end
        for _, id in ipairs(point.out_of_logic) do
            expected[id] = "out of logic"
        end
        local sequence_break_stages = {}
        for _, id in ipairs(fixture.locations) do
            local got = logic:in_logic(id)
            local got_out = logic.out_of_logic:in_logic(id)
            local got_text = (got and "in logic") or (got_out and "out of logic") or "unreachable"
            checked = checked + 1
            if got == nil then
                fail("%s point %d: location %d is not placed by the pack", name, point_number, id)
            elseif got_text ~= (expected[id] or "unreachable") then
                fail("%s point %d: location %d is %s in the pack, %s in the apworld",
                    name, point_number, id, got_text, expected[id] or "unreachable")
            elseif got_text == "out of logic" and logic:board_stage(id) then
                sequence_break_stages[logic:board_stage(id)] = true
            end
        end
        for stage = 1, 4 do
            if not logic.cleared[stage] and logic.out_of_logic.cleared[stage]
                    and sequence_break_stages[stage + 1] then
                parts_short = parts_short + 1
            end
        end
    end
end

if parts_short == 0 then
    fail("no fixture point has a stage short only of drag parts with the next stage's checks out of logic")
end

if resized == 0 then
    fail("no fixture moves a stage's race count away from the retail career")
end

if failures > 0 then
    print(string.format("%d of %d location checks disagree", failures, checked))
    os.exit(1)
end
print(string.format("%d location checks over %d fixtures agree (%d with resized stages, "
    .. "%d points with a stage cleared only out of logic)", checked, #fixtures, resized, parts_short))
