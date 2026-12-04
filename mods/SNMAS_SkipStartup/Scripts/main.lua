-- SNMAS_SkipStartup: presses Continue on the screens the game shows before the title menu, so a player or a test
-- driver lands on the menu without clicks. The click calls the screen's own button handler, so the game's state
-- advances as if a player had clicked. The hook runs when a screen is created, nothing polls.
local C = require("SNMASCommon")
local _, Config, N = C.Init("SNMAS_SkipStartup")
local log = C.log

local SCREENS = {
    { setting = "NewsPopup", class = N.NewsPopupClass.name, button = N.NewsPopupContinue.name },
}

local function Hook(screen)
    local ok = C.Widgets.OnLive(screen.class, Config.DelayMs, function(w)
        if C.Widgets.PressButton(w, screen.button) then
            log("skipped %s", screen.setting)
        else
            log("%s has no button %s", screen.setting, screen.button)
        end
    end)
    return ok
end

local pending = {}
ExecuteInGameThread(function()
    for _, screen in ipairs(SCREENS) do
        if Config[screen.setting] then
            if Hook(screen) then log("watching %s", screen.setting) else pending[#pending + 1] = screen end
        end
    end
end)

-- A class that is not loadable at game start is tried again at each map load, which is an event.
RegisterLoadMapPostHook(function()
    if #pending == 0 then return end
    ExecuteInGameThread(function()
        local still = {}
        for _, screen in ipairs(pending) do
            if Hook(screen) then log("watching %s", screen.setting) else still[#still + 1] = screen end
        end
        pending = still
    end)
end)
