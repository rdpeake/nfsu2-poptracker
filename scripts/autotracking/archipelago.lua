-- The handlers, registered at the bottom:
--   option buttons    on_option       their value, the layouts

for code, badge in pairs(TABLES.part_badges) do
    local item = Tracker:FindObjectForCode(code)
    if item then
        item:SetOverlay(badge)
    end
end

-- ---- the buttons ------------------------------------------------------------

-- An option button: its value and text, the layouts it picks.
local function on_option(name)
    read_button(name)
    show_layouts()
end

-- ---- registration -----------------------------------------------------------

for name in pairs(TABLES.options) do
    ScriptHost:AddWatchForCode("nfsu2 option " .. name, name, on_option)
end
