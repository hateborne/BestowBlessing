-- Profile.lua - works out whether a hybrid target leans Might (physical) or Wisdom (mana), and
-- whether the target is a tank.

local _, ns = ...

local Profile = {}
ns.Profile = Profile

-- Lean of each talent tree, in tree order, for classes whose talents matter.
local TREE_LEAN = {
    DRUID   = { "WISDOM", "MIGHT", "WISDOM" }, -- Balance, Feral, Restoration
    SHAMAN  = { "WISDOM", "MIGHT", "WISDOM" }, -- Elemental, Enhancement, Restoration
    PALADIN = { "WISDOM", "MIGHT", "MIGHT" },  -- Holy, Protection, Retribution
    WARRIOR = { "MIGHT", "MIGHT", "MIGHT" },   -- Arms, Fury, Protection (read only to spot tanks)
}

-- Talent tree that makes a class a tank when it holds the most points.
local TANK_TREE = { WARRIOR = 3, PALADIN = 2 }

-- Power type a Druid uses in bear form.
local RAGE = (Enum and Enum.PowerType and Enum.PowerType.Rage) or 1
-- From this level, a Druid in bear form whose spec is unknown is assumed to be a tank.
local BEAR_TANK_LEVEL = 20

-- Gear stat weights: positive -> Might, negative -> Wisdom.
local STAT_LEAN = {
    ITEM_MOD_STRENGTH_SHORT = 1,
    ITEM_MOD_AGILITY_SHORT = 1,
    ITEM_MOD_ATTACK_POWER_SHORT = 0.5,
    ITEM_MOD_INTELLECT_SHORT = -1,
    ITEM_MOD_SPIRIT_SHORT = -1,
    ITEM_MOD_SPELL_POWER_SHORT = -1,
    ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = -1,
    ITEM_MOD_SPELL_HEALING_DONE_SHORT = -1,
    ITEM_MOD_MANA_REGENERATION_SHORT = -2,
}

-- Slots read for gear lean: main hand, off hand, chest.
local GEAR_SLOTS = { 16, 17, 5 }

-- GUID -> { lean, source, tank }; cleared on logout (not saved).
local cache = {}
-- GUID we last asked an inspect for, and when.
local pendingGuid, lastInspect = nil, 0
-- Unit token that inspect was asked for ("target" or "focus"), to read the result from.
local pendingUnit = nil

local function IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v)
end

--- Points spent per talent tree, read the way Forever's own talent window does (its trees are
-- groups inside one trait tree; GetSpecializationInfo reports 0 points on Forever).
-- @param isInspect bool read the last inspected player instead of me
-- @return table|nil list of { name, points }, left to right as in the talent window
local function TreePoints(isInspect)
    local configID
    if isInspect then
        configID = Constants.TraitConsts.INSPECT_TRAIT_CONFIG_ID
    else
        -- By active setup first, as Forever's talent window does, so a swap is read correctly.
        configID = C_SpecializationInfo.GetCombatConfigIDForSpecGroup(C_SpecializationInfo.GetActiveSpecGroup())
            or C_ClassTalents.GetActiveConfigID()
    end
    local config = configID and C_Traits.GetConfigInfo(configID)
    local treeID = config and config.treeIDs and config.treeIDs[1]
    if not treeID then return nil end

    local trees, groupIDs, byGroup = {}, {}, {}
    for i, info in ipairs(C_Traits.GetGroupDisplayInfoByTreeID(treeID)) do
        trees[i] = { name = info.displayName, points = 0 }
        groupIDs[i] = info.groupID
        byGroup[info.groupID] = trees[i]
    end
    if #trees == 0 then return nil end
    for _, group in ipairs(C_Traits.GetGroupCurrencyInfo(configID, groupIDs)) do
        local currency = group.currencyInfos[1]
        if byGroup[group.traitNodeGroupID] and currency then
            byGroup[group.traitNodeGroupID].points = currency.spent
        end
    end
    return trees
end

--- Lean from talent points spent per tree, or nil when no points are visible.
-- @return string|nil lean, string|nil tank spec name when the biggest tree is the class's tank tree
local function TalentLean(class, isInspect)
    local trees = TREE_LEAN[class]
    if not trees then return nil end
    -- Sum per lean, so two same-lean trees can outweigh the single biggest tree.
    local sum, best, bestPoints, tank = { MIGHT = 0, WISDOM = 0 }, nil, 0, nil
    for tab, tree in ipairs(TreePoints(isInspect) or {}) do
        local lean, points = trees[tab], tree.points
        if lean then
            sum[lean] = sum[lean] + points
            if points > bestPoints then
                best, bestPoints = lean, points
                tank = TANK_TREE[class] == tab and tree.name or nil
            end
        end
    end
    if sum.MIGHT == sum.WISDOM then
        return best, tank -- nil when no points at all; else the biggest tree breaks the tie
    end
    return sum.MIGHT > sum.WISDOM and "MIGHT" or "WISDOM", tank
end

--- Lean from main hand, off hand and chest stats, or nil when no stats are readable.
local function GearLean(unit)
    local score, seen = 0, false
    for _, slot in ipairs(GEAR_SLOTS) do
        local link = GetInventoryItemLink(unit, slot)
        local stats = link and C_Item.GetItemStats(link)
        if stats then
            for stat, value in pairs(stats) do
                if STAT_LEAN[stat] then
                    score = score + STAT_LEAN[stat] * value
                    seen = true
                end
            end
        end
    end
    if not seen or score == 0 then return nil end
    return score > 0 and "MIGHT" or "WISDOM"
end

--- Computes the lean, its source and the tank spec name (or nil) for a unit whose talents/gear are readable now.
local function Compute(unit, class, isInspect)
    local lean, tank = TalentLean(class, isInspect)
    if lean then return lean, "Talents", tank end
    lean = GearLean(unit)
    if lean then return lean, "Gear" end
    return nil, nil
end

--- Whether a unit is in my party or raid.
local function InMyGroup(unit)
    local party, raid = UnitInParty(unit), UnitInRaid(unit)
    if IsSecret(party) or IsSecret(raid) then return false end
    return (party or raid) and true or false
end

--- Tank label for a unit: its tank spec, or a Druid in bear form right now. The form needs no
-- inspect; a Druid whose spec is known counts only when Feral.
-- @param lean string|nil known lean, nil when the spec is unknown
-- @param tank string|nil tank spec name from talents
local function TankLabel(unit, class, lean, tank)
    if tank then return tank end
    if class ~= "DRUID" or lean == "WISDOM" then return nil end
    local power = UnitPowerType(unit)
    if IsSecret(power) or power ~= RAGE then return nil end
    if lean then return "Feral, Bear Form" end
    local level = UnitLevel(unit)
    if IsSecret(level) or not level then return nil end
    -- Level is -1 for "??" targets, which are far above us.
    return (level < 0 or level >= BEAR_TANK_LEVEL) and "Bear Form" or nil
end

--- Lean for a unit. Only party and raid members are inspected, to keep server requests low;
-- other hybrids get the class default.
-- @param unit string unit token
-- @return string|nil lean ("MIGHT"/"WISDOM"), string source (for the reason text),
--   string|nil tank label when the unit is a tank
function Profile.Get(unit)
    local class = UnitClassBase(unit)
    if IsSecret(class) or not TREE_LEAN[class] then
        return nil, "class" -- pure classes are handled by Decide.CLASS_RULES
    end
    local isMe = UnitIsUnit(unit, "player")
    if not IsSecret(isMe) and isMe then
        local lean, source, tank = Compute("player", class, false)
        return lean, source or "Class Default", TankLabel(unit, class, lean, tank)
    end
    local guid = UnitGUID(unit)
    local unknownTank = TankLabel(unit, class, nil, nil)
    if not guid or IsSecret(guid) then return nil, "Class Default", unknownTank end
    local c = cache[guid]
    if c then return c.lean, c.source, TankLabel(unit, class, c.lean, c.tank) end
    if not InMyGroup(unit) then return nil, "Class Default", unknownTank end
    Profile.RequestInspect(unit, guid)
    return nil, "Class Default", unknownTank
end

--- Whether the player (or Blizzard's UI) is inspecting someone right now.
local function UserIsInspecting()
    if InspectFrame and InspectFrame:IsShown() then return true end
    if PlayerSpellsFrame and PlayerSpellsFrame.IsInspecting and PlayerSpellsFrame:IsInspecting() then return true end
    return false
end

-- GUID -> time of the last inspect that gave no usable talents/gear, to retry later.
local failedAt = {}
-- Seconds before retrying a target whose inspect gave nothing usable (item data often loads late).
local RETRY_AFTER = 10

--- Asks the server for a unit's talents and gear when in range. Result arrives as INSPECT_READY.
function Profile.RequestInspect(unit, guid)
    if InCombatLockdown() or not UnitIsPlayer(unit) then return end
    if UserIsInspecting() then return end -- don't disturb the player's own inspect
    if failedAt[guid] and GetTime() - failedAt[guid] < RETRY_AFTER then return end
    if not CanInspect(unit) or not CheckInteractDistance(unit, 1) then return end
    -- One inspect at a time: wait for the pending one (any unit) unless it is stale.
    if pendingGuid and GetTime() - lastInspect < 3 then return end
    pendingGuid, pendingUnit, lastInspect = guid, unit, GetTime()
    NotifyInspect(unit)
end

--- Handles INSPECT_READY: caches the inspected unit's lean (only when found) and asks the button
-- to re-decide.
function Profile.OnInspectReady(guid)
    if guid ~= pendingGuid then return end -- someone else's inspect; leave it alone
    local unit = pendingUnit
    pendingGuid, pendingUnit = nil, nil
    if unit and UnitGUID(unit) == guid then
        local lean, source, tank = Compute(unit, UnitClassBase(unit), true)
        if lean then
            cache[guid] = { lean = lean, source = source, tank = tank }
            failedAt[guid] = nil
        else
            failedAt[guid] = GetTime()
        end
    end
    -- Only clear our own inspect, and never one the player has open.
    if not UserIsInspecting() then
        ClearInspectPlayer()
    end
    ns.Button.RequestRefresh()
end
