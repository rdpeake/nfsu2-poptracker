-- The option buttons: a toggle per on/off option, a staged item per choice
-- (items/options.json). They start at the apworld's defaults and take the
-- room's values at connect; a player may flip them, which changes only what
-- the pack draws. Beside them the pack's view button, never set from slot
-- data: follow_offers colours the pins by the game's offer list
-- (scripts/rules.lua).
--
-- Rules read the buttons from `values`, which read_button keeps current, so
-- a rule pass makes no item lookup.

local values = {}

-- The button's value as slot data spells it: a choice's key, a toggle's 0/1.
local function read_option(name)
    local spec = TABLES.options[name]
    local item = Tracker:FindObjectForCode(name)
    if item == nil then
        return nil
    end
    if spec.keys then
        return spec.keys[(item.CurrentStage or 0) + 1]
    end
    return item.Active and 1 or 0
end

function option(name)
    return values[name]
end

function view_toggle(name)
    return values[name]
end

function option_values()
    local out = {}
    for name in pairs(TABLES.options) do
        out[name] = values[name]
    end
    return out
end

-- A button's text: its name and value, as Archipelago's option names spell
-- them; a toggle that is off in grey.
local function show_option(name)
    local item = Tracker:FindObjectForCode(name)
    if item == nil then
        return
    end
    local value = values[name]
    local spec = TABLES.options[name]
    local text
    if spec and spec.keys then
        text = spec.display .. ": " .. tostring(value)
    else
        local on = value == 1 or value == true
        text = (spec and spec.display or TABLES.view_toggles[name]) .. ": " .. (on and "Yes" or "No")
        item:SetOverlayColor(on and "#ffffff" or "#a0a0a0")
    end
    item:SetOverlay(text)
    item:SetOverlayFontSize(12)
end

-- Set the buttons from slot data's options; a value a button does not know
-- leaves it as it is.
function set_options(slot_options)
    for name, spec in pairs(TABLES.options) do
        local item = Tracker:FindObjectForCode(name)
        local value = slot_options[name]
        if item ~= nil and value ~= nil then
            if spec.keys then
                for i, key in ipairs(spec.keys) do
                    if key == value then
                        item.CurrentStage = i - 1
                    end
                end
            else
                item.Active = value == 1 or value == true
            end
        end
        values[name] = read_option(name)
        show_option(name)
    end
end

local defaults = {}
for name, spec in pairs(TABLES.options) do
    defaults[name] = spec.default
end
set_options(defaults)

for name in pairs(TABLES.view_toggles) do
    local item = Tracker:FindObjectForCode(name)
    values[name] = item ~= nil and item.Active == true
    show_option(name)
end

-- A button changed: its value and its text. The watches that call this, and
-- what each button changes after it, are in scripts/autotracking/archipelago.lua.
function read_button(name)
    if TABLES.options[name] then
        values[name] = read_option(name)
    else
        values[name] = Tracker:FindObjectForCode(name).Active == true
    end
    show_option(name)
end

-- The side panel and the career tab follow perf_sanity and perf_progressive:
-- one file per part configuration (layouts/part_config/) defines both.
-- PopTracker has no visibility rule for a tab, so the layout is swapped
-- whole: the files define the same keys and whichever loads last wins. One
-- AddLayouts per change keeps the selected tabs (a second reload before the
-- next draw resets them). A swap that changes nothing is skipped; `showing`
-- starts at what init.lua loads.
local showing = TABLES.default_part_config

function show_layouts()
    local sanity = values.perf_sanity
    local config = "off"
    if sanity == "career" or sanity == "per_car" then
        config = sanity .. (values.perf_progressive == 1 and "_progressive" or "_each")
    end
    if config ~= showing then
        showing = config
        Tracker:AddLayouts(TABLES.part_config_files[config])
    end
end
