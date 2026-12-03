-- Update check for the mod pack. Lua has no HTTP client, so SNMAS_Native fetches the releases list with WinHTTP
-- and writes it to update-check.json in this mod's folder. The caller reads that file later, on UE4SS's async thread.
local M = {}

-- The first tag_name in a releases response, or nil.
function M.TagName(text)
    return text and text:match('"tag_name"%s*:%s*"([^"]+)"') or nil
end

local function Parts(v)
    local a, b, c = tostring(v):match("^v?(%d+)%.(%d+)%.(%d+)$")
    if not a then return nil end
    return { tonumber(a), tonumber(b), tonumber(c) }
end

-- true when tag is a higher version than current. Compared number by number, so 0.1.10 is newer than 0.1.9.
function M.Newer(tag, current)
    local t, c = Parts(tag), Parts(current)
    if not (t and c) then return false end
    for i = 1, 3 do
        if t[i] ~= c[i] then return t[i] > c[i] end
    end
    return false
end

function M.Read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

return M
