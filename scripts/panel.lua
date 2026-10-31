-- The side panel's Lua items: the room status.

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
