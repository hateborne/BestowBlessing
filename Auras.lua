-- Auras.lua - reads Might / Wisdom / Kings buffs on a unit (Blizzard's API calls every buff an "aura").

local _, ns = ...

local Auras = {}
ns.Auras = Auras

local function IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v)
end

--- Whether another Paladin's buff is stronger than the rank I would cast.
-- Compares effect values (aura points) when both are known, else rank order.
local function IsStronger(other, myId, myRank)
    if not myId then return true end
    local myPoints = ns.db and ns.db.myPoints and ns.db.myPoints[myId]
    if other.points and myPoints then
        return other.points > myPoints
    end
    if other.info and other.info.rank and myRank then
        return other.info.rank > myRank
    end
    return false -- unknown (e.g. Greater without readable points): do not block on strength
end

--- Ownership when an aura's source can't be read: asks the game's own "cast by me" buff filter.
local function MineByFilter(unit, a)
    if not a.auraInstanceID or IsSecret(a.auraInstanceID) then return false end
    local out = C_UnitAuras.IsAuraFilteredOutByInstanceID(unit, a.auraInstanceID, "HELPFUL|PLAYER")
    return not IsSecret(out) and out == false
end

--- Whether an aura was cast by me. Same test as Blizzard's AuraUtil (sourceUnit is "player").
-- Note: isFromPlayerOrPlayerPet is true for ANY player's aura, so it can't be used here.
-- @return bool
local function CastByMe(unit, a)
    local src = a.sourceUnit
    if src == nil or IsSecret(src) then return MineByFilter(unit, a) end
    local same = UnitIsUnit("player", src)
    if IsSecret(same) then return MineByFilter(unit, a) end
    return same and true or false
end

--- One buff on a unit. While buffs are secret (in combat, for example) the game raises an error on
-- the read instead of returning hidden values, so ask first and guard the read as well.
-- @return bool allowed, table|nil aura data (nil past the last buff)
local function ReadBuff(unit, index)
    if C_Secrets.ShouldAurasBeSecret() then return false end
    return pcall(C_UnitAuras.GetAuraDataByIndex, unit, index, "HELPFUL")
end

--- Snapshot of the three Blessings on a unit.
-- @param unit string unit token
-- @param myBest table key -> {id, rank} of what I would cast
-- @return table auras (key -> {present, remaining, mine, greater, stronger}), bool secret (data was hidden)
function Auras.Snapshot(unit, myBest)
    local mine, others = {}, {}
    local now = GetTime()
    for i = 1, 40 do
        local allowed, a = ReadBuff(unit, i)
        if not allowed then return {}, true end
        if not a then break end
        if IsSecret(a.spellId) or IsSecret(a.expirationTime) then
            return {}, true
        end
        local key, info = ns.Spells.Identify(a.spellId, not IsSecret(a.name) and a.name or nil)
        if key then
            local remaining = (a.expirationTime and a.expirationTime > 0) and (a.expirationTime - now) or math.huge
            local points = a.points and a.points[1]
            if IsSecret(points) then points = nil end
            local entry = { remaining = remaining, points = points, info = info, spellId = a.spellId }
            if CastByMe(unit, a) then
                mine[key] = entry
                if points and ns.db then
                    ns.db.myPoints[a.spellId] = points -- learn my own rank's value
                end
            elseif not others[key] or remaining > others[key].remaining then
                others[key] = entry
            end
        end
    end

    local result = {}
    for _, key in ipairs({ "MIGHT", "WISDOM", "KINGS" }) do
        local best = myBest[key] or {}
        -- Mine first: the target keeps re-getting my own single Blessing (see Decide step 1b).
        if mine[key] then
            result[key] = { present = true, remaining = mine[key].remaining, mine = true,
                greater = mine[key].info.greater or false, stronger = false }
        elseif others[key] then
            local o = others[key]
            result[key] = { present = true, remaining = o.remaining, mine = false,
                stronger = IsStronger(o, best.id, best.rank) }
        end
    end
    return result, false
end
