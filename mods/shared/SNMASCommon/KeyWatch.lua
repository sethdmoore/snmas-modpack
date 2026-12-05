-- Key state for the mods, without a Lua poll when SNMAS_Native is loaded. A mod binds a list of chords to an
-- edge callback with Bind. Native reads the keys once per frame for every mod and calls SNMAS_OnKey on a press or
-- release. Without the native module, or for a key native cannot read (gamepad, mouse), the chord is polled instead:
-- the mod calls Poll from its own loop, and NeedsPoll says whether that loop has anything to do.
--
-- A chord is a table { key, shift, ctrl, alt } whose modifiers must match exactly, or a key name string that ignores
-- the modifiers.
--
-- Native sees the OS key state, not the game's. A press therefore counts only when the game's PlayerInput also has the
-- key down, so keys typed into a text box or a UI only menu are ignored as the poll ignored them. PlayerInput can lag
-- the OS by a frame, so an unconfirmed press is checked again for up to three frames. A press shorter than that is lost.
-- A key held while the game window loses the focus is released when the focus goes.
return function(C)
local log = C.log
local W = {}
local subs, handles = {}, {}

local function ModName() return rawget(_G, "SNMAS_ModName") end

function W.Native() return type(SNMAS_KeyWatch) == "function" and type(ModName()) == "string" end

local function KeyOf(chord) return type(chord) == "table" and chord.key or chord end

local function Flags(chord)
    if type(chord) ~= "table" then return 8 end
    return (chord.shift and 1 or 0) + (chord.ctrl and 2 or 0) + (chord.alt and 4 or 0)
end

local function Signature(chords)
    local parts = {}
    for i, c in ipairs(chords) do parts[i] = KeyOf(c) .. ":" .. Flags(c) end
    return table.concat(parts, ",")
end

local function Settle(sub)
    local down = sub.native > 0 or sub.polledDown
    if down == sub.down then return end
    sub.down = down
    local ok, err = pcall(sub.onEdge, down)
    if not ok then log("key callback error: %s", tostring(err)) end
end

local function Release(sub)
    for _, h in ipairs(sub.handles) do
        handles[h] = nil
        pcall(SNMAS_KeyUnwatch, ModName(), h)
    end
    sub.handles, sub.native, sub.polledDown = {}, 0, false
    Settle(sub)
end

-- Replaces the chords of the subscription id, such as "keys:Mod:Action". The part before the first colon is its group. The same chords keep the subscription, so a held key is not lost.
-- onEdge(down) runs when the subscription goes down or up, down while any of its chords is held.
function W.Bind(id, chords, onEdge)
    local sig = Signature(chords)
    local old = subs[id]
    if old and old.sig == sig then old.onEdge = onEdge return old end
    if old then Release(old) end
    local sub = { id = id, group = id:match("^[^:]+"), sig = sig, onEdge = onEdge, down = false, native = 0, polledDown = false, polled = {}, handles = {} }
    subs[id] = sub
    for _, chord in ipairs(chords) do
        local ok, h = false, 0
        if W.Native() then ok, h = pcall(SNMAS_KeyWatch, ModName(), KeyOf(chord), Flags(chord)) end
        if ok and type(h) == "number" and h > 0 then
            sub.handles[#sub.handles + 1] = h
            handles[h] = { sub = sub, key = KeyOf(chord), handle = h, held = false, down = false }
        else
            sub.polled[#sub.polled + 1] = chord
        end
    end
    return sub
end

function W.Unbind(id)
    local sub = subs[id]
    if sub then Release(sub) subs[id] = nil end
end

-- A group is the text of an id before its first colon. Each mod loop polls only its own group.
function W.NeedsPoll(group)
    for _, sub in pairs(subs) do if sub.group == group and #sub.polled > 0 then return true end end
    return false
end

-- Polls the chords native does not watch. Call it with the player controller, from the mod's own loop.
function W.Poll(pc, group)
    for _, sub in pairs(subs) do
        if sub.group == group and #sub.polled > 0 then
            sub.polledDown = C.AnyDown(pc, sub.polled)
            Settle(sub)
        end
    end
end

local function Confirm(w, tries)
    if handles[w.handle] ~= w or not w.held or w.down then return end
    local pc = C.UEHelpers.GetPlayerController()
    if pc and C.Valid(pc) and C.KeyDown(pc, w.key) then
        w.down = true
        w.sub.native = w.sub.native + 1
        Settle(w.sub)
    elseif tries < 3 and type(ExecuteInGameThreadAfterFrames) == "function" then
        ExecuteInGameThreadAfterFrames(1, function() Confirm(w, tries + 1) end)
    end
end

-- Called by SNMAS_Native on the game thread. It is a global because native runs a line of code in this state.
function SNMAS_OnKey(handle, down)
    local w = handles[handle]
    if not w then return end
    if down == 1 then
        w.held = true
        Confirm(w, 0)
    else
        w.held = false
        if w.down then
            w.down = false
            w.sub.native = w.sub.native - 1
            Settle(w.sub)
        end
    end
end

-- For tests: forgets every subscription of this Lua state.
function W.Reset() for id in pairs(subs) do W.Unbind(id) end subs, handles = {}, {} end

return W
end
