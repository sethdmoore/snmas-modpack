-- state.txt: the mod's remembered choices, one key=value per line.
local St = {}

function St.Parse(text)
    local t = {}
    for k, v in (text or ""):gmatch("([%w_]+)=([^\r\n]*)") do t[k] = v end
    return t
end

function St.Format(t)
    local keys = {}
    for k in pairs(t) do keys[#keys + 1] = k end
    table.sort(keys)
    local out = {}
    for _, k in ipairs(keys) do out[#out + 1] = k .. "=" .. tostring(t[k]):gsub("[\r\n]", " ") end
    return table.concat(out, "\n") .. "\n"
end

return St
