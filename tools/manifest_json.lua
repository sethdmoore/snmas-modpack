-- Prints a mod's names.lua, and the config.lua fields that names.lua marks as holding game names, as JSON.
-- Usage: lua5.4 tools/manifest_json.lua <names.lua> [config.lua]

local function encode(v)
    local t = type(v)
    if t == "string" then
        return '"' .. v:gsub('[%c"\\]', function(c)
            return string.format("\\u%04x", c:byte())
        end) .. '"'
    elseif t == "number" or t == "boolean" then
        return tostring(v)
    elseif t == "table" then
        local n = #v
        local count = 0
        for _ in pairs(v) do count = count + 1 end
        if count == n then
            local parts = {}
            for i = 1, n do parts[i] = encode(v[i]) end
            return "[" .. table.concat(parts, ",") .. "]"
        end
        local keys = {}
        for k in pairs(v) do keys[#keys + 1] = tostring(k) end
        table.sort(keys)
        local parts = {}
        for _, k in ipairs(keys) do
            local val = v[k]
            if val == nil then val = v[tonumber(k)] end
            parts[#parts + 1] = encode(k) .. ":" .. encode(val)
        end
        return "{" .. table.concat(parts, ",") .. "}"
    end
    return "null"
end

local names = dofile(arg[1])
local out = { names = names, config = {} }
if arg[2] and names._config then
    local ok, config = pcall(dofile, arg[2])
    if ok then
        for field in pairs(names._config) do out.config[field] = config[field] end
    end
end
print(encode(out))
