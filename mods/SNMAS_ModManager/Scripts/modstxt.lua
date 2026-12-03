-- Reads and rewrites UE4SS's mods.txt without disturbing it. The file uses CRLF, and one line (PerfProbe) may
-- not, so every line keeps its own ending and only the digit of the line being changed is touched.
local M = {}

local function Escape(s) return (s:gsub("%p", "%%%0")) end

-- Splits text into { body, ending } pairs, ending being "\r\n", "\n" or "" for a last line without one.
local function Lines(text)
    local out, pos = {}, 1
    while pos <= #text do
        local nl = text:find("\n", pos, true)
        if not nl then out[#out + 1] = { text:sub(pos), "" } break end
        local body = text:sub(pos, nl - 1)
        local ending = "\n"
        if body:sub(-1) == "\r" then body, ending = body:sub(1, -2), "\r\n" end
        out[#out + 1] = { body, ending }
        pos = nl + 1
    end
    return out
end

-- true or false for a mod's line, nil when the file has none.
function M.State(text, name)
    for _, l in ipairs(Lines(text)) do
        local v = l[1]:match("^%s*" .. Escape(name) .. "%s*:%s*([01])")
        if v then return v == "1" end
    end
    return nil
end

-- Returns the text with the mod switched on or off. A missing line is added before "; Built-in keybinds", or
-- before the Keybinds line, or at the end.
function M.Set(text, name, on)
    local digit = on and "1" or "0"
    local lines = Lines(text)
    for _, l in ipairs(lines) do
        local head, tail = l[1]:match("^(%s*" .. Escape(name) .. "%s*:%s*)[01](.*)$")
        if head then
            l[1] = head .. digit .. tail
            local out = {}
            for _, x in ipairs(lines) do out[#out + 1] = x[1] .. x[2] end
            return table.concat(out)
        end
    end
    local at
    for i, l in ipairs(lines) do
        if l[1]:match("^;%s*Built%-in keybinds") then at = i break end
    end
    if not at then
        for i, l in ipairs(lines) do
            if l[1]:match("^%s*Keybinds%s*:") then at = i break end
        end
    end
    at = at or (#lines + 1)
    if at == #lines + 1 and #lines > 0 and lines[#lines][2] == "" then lines[#lines][2] = "\r\n" end
    table.insert(lines, at, { name .. " : " .. digit, "\r\n" })
    local out = {}
    for _, x in ipairs(lines) do out[#out + 1] = x[1] .. x[2] end
    return table.concat(out)
end

-- The mods the page lists, in order: entries of the config table, without the dev-only and manager folders.
function M.List(mods, hidden)
    local skip = {}
    for _, h in ipairs(hidden) do skip[h] = true end
    local out = {}
    for _, m in ipairs(mods) do
        if m.name:match("^SNMAS_") and not skip[m.name] then out[#out + 1] = m end
    end
    return out
end

function M.Read(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local s = f:read("*a")
    f:close()
    return s
end

-- Writes the file, after copying the original once to path .. ".bak". Returns true or nil and a message.
function M.Write(path, text)
    local bak = path .. ".bak"
    local existing = M.Read(path)
    if existing and not M.Read(bak) then
        local b, err = io.open(bak, "wb")
        if not b then return nil, "cannot write " .. bak .. ": " .. tostring(err) end
        b:write(existing)
        b:close()
    end
    local f, err = io.open(path, "wb")
    if not f then return nil, "cannot write " .. path .. ": " .. tostring(err) end
    f:write(text)
    f:close()
    return true
end

return M
