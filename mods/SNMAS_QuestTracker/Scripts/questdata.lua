-- Where each tracked quest's marker belongs, read from the quest data, not from actors.
return function(S)
    local N, ROOT = S.N, S.ROOT
    local try, valid = S.try, S.valid
    local NpcPos = dofile(ROOT .. "/Scripts/npcpos.lua")

    local rows = {}

    local function Vec(l)
        if not l then return nil end
        local v = { X = l.X, Y = l.Y, Z = l.Z }
        return (v.X ~= 0 or v.Y ~= 0 or v.Z ~= 0) and v or nil
    end

    local function NameOf(v) return v and try(function() return v:ToString() end) or "None" end

    -- Quest rows are static data, so they read the same on a host and a client.
    local function Row(comp, quest, id)
        if rows[id] then return rows[id] end
        local lib = StaticFindObject(N("QuestLibPath"))
        if not valid(lib) then return nil end
        local data = {}
        if not pcall(function() lib[N("GetQuestData")](lib, quest, comp, data) end) then return nil end
        local row = { turnIn = NameOf(data[N("QuestTurnIn")]), parts = {} }
        pcall(function()
            for k, v in pairs(data[N("QuestParts")]) do
                local part = v:get()
                row.parts[k:get():ToString()] = {
                    npc = NameOf(part[N("PartTurnIn")]), loc = Vec(part[N("PartLocation")]),
                }
            end
        end)
        rows[id] = row
        return row
    end

    local function NpcAt(id)
        local p = id ~= "None" and NpcPos[id]
        return p and { X = p[1], Y = p[2], Z = p[3] } or nil
    end

    -- A part with a location or a turn-in NPC points there, as the game does. A part with neither is a quest that is
    -- done and waits for its turn-in, so it points at the quest's turn-in NPC, or at the NPC that gave it.
    local function QuestTarget(comp, q)
        local row = Row(comp, q.quest, q.id)
        if not row then return nil end
        local part = row.parts[NameOf(q.part)]
        if part and (part.loc or part.npc ~= "None") then return part.loc or NpcAt(part.npc) end
        local start = row.parts.Start
        return NpcAt(row.turnIn) or (start and (NpcAt(start.npc) or start.loc)) or nil
    end

    S.QuestTarget = QuestTarget
end
