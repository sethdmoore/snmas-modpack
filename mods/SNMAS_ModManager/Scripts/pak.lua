-- Finds the quest limit pak and switches it by renaming it. UE4SS has no setting for pak mounting, and the
-- engine only mounts files that end in .pak, so "SNMAS_QuestLimit_P.pak.off" is not loaded at the next start.
local M = {}

M.FILE = "SNMAS_QuestLimit_P.pak"
local SUFFIX = ".off"

local function Exists(path)
    local f = io.open(path, "rb")
    if f then f:close() return true end
    return false
end

-- Returns the folder of Content/Paks/~mods from IterateGameDirectories(), or nil. UE4SS names the game's own
-- folder "Game", so the lookup does not depend on the folder's real name or on the drive.
function M.Folder(dirs)
    if type(dirs) ~= "table" and type(dirs) ~= "userdata" then return nil end
    local ok, path = pcall(function()
        local game = dirs.Game
        if not game then
            for _, d in pairs(dirs) do
                if d.Content and d.Content.Paks then game = d break end
            end
        end
        local mods = game and game.Content and game.Content.Paks and game.Content.Paks["~mods"]
        return mods and mods.__absolute_path
    end)
    if ok and type(path) == "string" and path ~= "" then return path end
    return nil
end

local function Join(folder, name)
    local sep = folder:find("\\", 1, true) and "\\" or "/"
    return folder:gsub("[/\\]$", "") .. sep .. name
end

-- { on = path, off = path, state = true/false } when either file exists, nil when neither does.
function M.Find(folder)
    if not folder then return nil end
    local on, off = Join(folder, M.FILE), Join(folder, M.FILE .. SUFFIX)
    local hasOn, hasOff = Exists(on), Exists(off)
    if not (hasOn or hasOff) then return nil end
    return { on = on, off = off, state = hasOn }
end

-- Renames the pak to the wanted state. Returns true, or nil and a message. It never overwrites a file, so a
-- leftover copy under the target name stops the rename.
function M.Set(info, on)
    if info.state == on then return true end
    local from, to = info.off, info.on
    if not on then from, to = info.on, info.off end
    if Exists(to) then return nil, to .. " already exists" end
    local ok, err = os.rename(from, to)
    if not ok then return nil, "cannot rename " .. from .. ": " .. tostring(err) end
    info.state = on
    return true
end

return M
