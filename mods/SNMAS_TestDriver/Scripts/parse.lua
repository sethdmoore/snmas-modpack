-- Pure text handling for the command file, so the mock test can run it without the game.
local P = {}

-- A batch is an "id <id>" line, then one command per line. Returns id, commands or nil.
function P.ParseBatch(text)
    local id
    local cmds = {}
    for raw in (text or ""):gmatch("[^\r\n]+") do
        local line = raw:match("^%s*(.-)%s*$")
        if line ~= "" then
            local i = line:match("^id%s+(%S+)$")
            if i and not id then id = i else cmds[#cmds + 1] = line end
        end
    end
    if not id then return nil end
    return id, cmds
end

-- Splits "verb rest of the line" into verb, rest and the rest's words.
function P.ParseCommand(line)
    local verb, rest = line:match("^(%S+)%s*(.-)$")
    local words = {}
    for w in rest:gmatch("%S+") do words[#words + 1] = w end
    return verb, rest, words
end

-- A flat table literal such as {} or {X=1,Y=2.5,Z=-3} or {Name=abc,On=true}. Values are numbers, true, false or a
-- bare word. Nothing is evaluated. Returns the table, or nil and a reason.
-- A value written n:Text is passed to fname(Text), so name and tag fields get an FName instead of a string.
function P.ParseTable(text, fname)
    local body = text:match("^{(.*)}$")
    if not body then return nil, "not a table literal" end
    local t = {}
    for item in body:gmatch("[^,]+") do
        local k, v = item:match("^%s*([%a_][%w_]*)%s*=%s*([%w_%.%-:]+)%s*$")
        if not k then return nil, "bad field '" .. item .. "'" end
        if v == "true" then t[k] = true
        elseif v == "false" then t[k] = false
        elseif fname and v:sub(1, 2) == "n:" then t[k] = fname(v:sub(3))
        else t[k] = tonumber(v) or v end
    end
    return t
end

local function Scalar(v)
    if type(v) ~= "number" then return tostring(v) end
    return (string.format("%.2f", v):gsub("(%.%d-)0+$", "%1"):gsub("%.$", ""))
end

-- One result string for an out parameter or struct: its get() or Value if it has one, else its fields sorted by name.
function P.FormatOut(t)
    if type(t) ~= "table" then return Scalar(t) end
    local ok, v = false, nil
    if type(t.get) == "function" then ok, v = pcall(t.get, t) end
    if not ok and t.Value ~= nil then ok, v = true, t.Value end
    if ok and v ~= nil then return Scalar(v) end
    local names = {}
    for k in pairs(t) do names[#names + 1] = tostring(k) end
    table.sort(names)
    local parts = {}
    for _, k in ipairs(names) do parts[#parts + 1] = k .. "=" .. Scalar(t[k] ~= nil and t[k] or t[tonumber(k)]) end
    return "{" .. table.concat(parts, ",") .. "}"
end

-- UProperty flag bits from Engine, as words. Parms without out or return are plain inputs.
function P.FormatFlags(flags)
    local out = {}
    if flags & 0x400 ~= 0 then out[#out + 1] = "return" end
    if flags & 0x100 ~= 0 then out[#out + 1] = "out" end
    if flags & 0x2 ~= 0 then out[#out + 1] = "const" end
    if flags & 0x8 ~= 0 then out[#out + 1] = "ref" end
    return table.concat(out, ",")
end

function P.FormatParam(name, class, flags)
    local f = P.FormatFlags(flags or 0)
    return name .. ":" .. class .. (f ~= "" and ("[" .. f .. "]") or "")
end

function P.FormatResult(id, lines)
    local out = {}
    for _, l in ipairs(lines) do out[#out + 1] = "result " .. id .. " " .. l end
    out[#out + 1] = "done " .. id
    return table.concat(out, "\n") .. "\n"
end

-- Fake key state is a comma separated string such as "G,B".
function P.EncodeKeys(set)
    local names = {}
    for k in pairs(set) do names[#names + 1] = k end
    table.sort(names)
    return table.concat(names, ",")
end

-- SNMAS_ProfilerStats text to one line: the Lua callback rows ("loop" lines, key is "<mod> <file>:<line>"), highest ms/s first.
function P.FormatProfLoops(text)
    local rows = {}
    for key, ms, calls in text:gmatch("\nloop\t([^\t\n]*)\t([%d.]+)\t([%d.]+)") do
        rows[#rows + 1] = { key = key, ms = tonumber(ms), calls = tonumber(calls) }
    end
    table.sort(rows, function(a, b) return a.ms > b.ms end)
    local out = {}
    for i, r in ipairs(rows) do out[i] = string.format("%d. %s %.3f ms/s %.1f calls/s", i, r.key, r.ms, r.calls) end
    if #out == 0 then return "no Lua callback rows yet (profiling needs a second of running, mods need callbacks registered)" end
    return table.concat(out, " | ")
end

return P
