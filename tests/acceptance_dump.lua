-- Appended by hand to a test copy's scripts/init.lua for tests/acceptance.py: prints
-- what the running pack shows, as "ACC" lines in log.txt, every 150 frames.
-- Each block is whole between "ACC begin n" and "ACC end n".

local frames = 0
local blocks = 0

local function dump()
    blocks = blocks + 1
    print("ACC begin " .. blocks)
    print("ACC ready " .. tostring(LOGIC.ready))
    for location, record in pairs(LOGIC.record_of) do
        local code = TABLES.pins[record]
        local section = code and Tracker:FindObjectForCode(code)
        local open = section and section.AvailableChestCount or -1
        print(string.format("ACC race %d %d %d %d %d", location, record,
            check(tostring(location)), race(tostring(record)), open))
    end
    for location in pairs(TABLES.board_sections) do
        if LOGIC:board_stage(location) ~= nil and LOGIC:location_exists(location) then
            print(string.format("ACC board %d %d", location, check(tostring(location))))
        end
    end
    for stage = 1, 5 do
        local summary = LOGIC:stage_summary(stage)
        if summary then
            print(string.format("ACC stage %d %d %d %d %d %d %d %s", stage, summary.opened, summary.target,
                summary.slots_held, summary.slot_items, math.min(summary.drag_held, summary.drag_parts),
                summary.drag_parts, tostring(summary.cleared)))
        end
    end
    print("ACC end " .. blocks)
end

ScriptHost:AddOnFrameHandler("acceptance dump", function()
    frames = frames + 1
    if frames % 150 == 0 then
        dump()
    end
end)
