-- Spells.lua - Blessing spell IDs, ranks, and which rank I can cast.

local _, ns = ...

local Spells = {}
ns.Spells = Spells

-- Seed rank lists (Era IDs, lowest rank first; level = level the rank is trained, see MinTargetLevel).
-- Forever may use other IDs: anything not listed is matched by spell name instead.
-- Verify in game with /hbb ranks.
Spells.RANKS = {
    MIGHT = {
        { id = 19740, level = 4 }, { id = 19834, level = 12 }, { id = 19835, level = 22 },
        { id = 19836, level = 32 }, { id = 19837, level = 42 }, { id = 19838, level = 52 },
        { id = 25291, level = 60 },
    },
    WISDOM = {
        { id = 19742, level = 14 }, { id = 19850, level = 24 }, { id = 19852, level = 34 },
        { id = 19853, level = 44 }, { id = 19854, level = 54 }, { id = 25290, level = 60 },
    },
    KINGS = {
        -- Only one rank, and the fallback for low-level targets: always try it. If the game refuses
        -- it, Button.OnGameError remembers that for the player.
        { id = 20217, level = 20, anyTarget = true },
    },
}

-- Greater Blessing IDs per family (only used to recognise them on a target).
Spells.GREATER = {
    MIGHT = { 25782, 25916 },
    WISDOM = { 25894, 25918 },
    KINGS = { 25898 },
}

-- English names (normal, then Greater), last-resort lookup if Forever renumbered every seed ID.
local FALLBACK_NAMES = {
    MIGHT = { "Blessing of Might", "Greater Blessing of Might" },
    WISDOM = { "Blessing of Wisdom", "Greater Blessing of Wisdom" },
    KINGS = { "Blessing of Kings", "Greater Blessing of Kings" },
}

-- key -> localized normal-Blessing name, used for spellbook lookups by name; filled by Spells.Init().
local baseName = {}

-- spellID -> { key, rankIndex, greater }; filled by Spells.Init().
local byId = {}
-- localized spell name -> { key, greater }, for both normal and Greater names; filled by Spells.Init().
local byName = {}

--- Builds the ID and name lookups. Call once the spell data is loaded (PLAYER_LOGIN).
function Spells.Init()
    for key, ranks in pairs(Spells.RANKS) do
        for i, r in ipairs(ranks) do
            byId[r.id] = { key = key, rank = i }
            local name = C_Spell.GetSpellName(r.id)
            if name then byName[name] = { key = key } end
        end
    end
    for key, ids in pairs(Spells.GREATER) do
        for _, id in ipairs(ids) do
            byId[id] = { key = key, greater = true }
            local name = C_Spell.GetSpellName(id)
            if name then byName[name] = { key = key, greater = true } end
        end
    end
    for key, names in pairs(FALLBACK_NAMES) do
        local ranks = Spells.RANKS[key]
        baseName[key] = C_Spell.GetSpellName(ranks[#ranks].id) or C_Spell.GetSpellName(ranks[1].id) or names[1]
        for i, name in ipairs(names) do
            if not byName[name] then byName[name] = { key = key, greater = i == 2 or nil } end
        end
    end
end

--- Identifies a Blessing from an aura's spell ID or name.
-- @return key|nil, info table|nil (greater, and rank when the ID is known)
function Spells.Identify(spellId, name)
    local info = (spellId and byId[spellId]) or (name and byName[name])
    if info then return info.key, info end
    return nil, nil
end

-- A rank lands only on targets at most this many levels below the level it is trained at.
local RANK_LEVEL_SLACK = 10

--- Lowest target level that accepts a rank ("Target is too low level" below it).
local function MinTargetLevel(rankInfo)
    return rankInfo.anyTarget and 1 or math.max(1, rankInfo.level - RANK_LEVEL_SLACK)
end

--- Highest rank of a Blessing I know that a target accepts.
-- @param key string Blessing family
-- @param targetLevel number
-- @param maxRank number|nil rank cap learned from the game refusing a higher one
-- @return table|nil {id, rank} to cast, or nil when there is none
-- @return number|nil highest rank known at all (nil = Blessing not known, or rank not recognised)
function Spells.GetBestFor(key, targetLevel, maxRank)
    local ranks = Spells.RANKS[key]
    local top
    for i = #ranks, 1, -1 do
        -- Ranks are trained in order, so everything below a known rank is known too.
        if not top and C_SpellBook.IsSpellKnown(ranks[i].id) then top = i end
        if top and i <= (maxRank or i) and targetLevel >= MinTargetLevel(ranks[i]) then
            return { id = ranks[i].id, rank = i }, top
        end
    end
    if top then return nil, top end
    -- No seed ID known (Forever may use new IDs): ask the spellbook by name (highest known rank).
    local name = baseName[key]
    local info = name and C_Spell.GetSpellInfo(name)
    if info and info.spellID and C_SpellBook.IsSpellKnown(info.spellID) then
        return { id = info.spellID, rank = byId[info.spellID] and byId[info.spellID].rank }, nil
    end
    return nil, nil
end

--- Prints every Blessing spell the player knows, to check the seed list.
function Spells.PrintKnown()
    local found = false
    for key, ranks in pairs(Spells.RANKS) do
        for i, r in ipairs(ranks) do
            if C_SpellBook.IsSpellKnown(r.id) then
                print(string.format(ns.TAG .. "%s: %d", ns.Decide.Title(key, i), r.id))
                found = true
            end
        end
        local name = baseName[key]
        local info = name and C_Spell.GetSpellInfo(name)
        if info and info.spellID and not byId[info.spellID] then
            print(string.format(ns.TAG .. "%s by name: %d %s (not in seed list)", ns.Decide.LABEL[key], info.spellID, info.name or "?"))
            found = true
        end
    end
    if not found then print(ns.TAG .. "No Blessings known.") end
end
