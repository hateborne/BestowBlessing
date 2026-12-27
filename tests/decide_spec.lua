-- tests/decide_spec.lua - plain Lua 5.1 tests for Decide.lua.
-- Run from the addon folder: lua tests/decide_spec.lua

local ns = {}
local chunk = assert(loadfile("Decide.lua"))
chunk("BestowBlessing", ns)
local D = ns.Decide

local ALL = { MIGHT = true, WISDOM = true, KINGS = true }
local fails, passes = 0, 0

local function snap(t)
    t.known = t.known or ALL
    t.auras = t.auras or {}
    return t
end

local function check(name, s, want)
    local got, reason = D.Choose(snap(s))
    if got == want then
        passes = passes + 1
    else
        fails = fails + 1
        print(string.format("FAIL %s: want %s, got %s (%s)", name, tostring(want), tostring(got), tostring(reason)))
    end
end

local OTHER_LONG = { present = true, remaining = 50 * 60, mine = false, stronger = false }
local OTHER_SHORT = { present = true, remaining = 10 * 60, mine = false, stronger = false }
local OTHER_STRONG = { present = true, remaining = 5 * 60, mine = false, stronger = true }
local MINE_LONG = { present = true, remaining = 55 * 60, mine = true, stronger = false }

-- Brackets
check("1-20 warrior -> Might", { myLevel = 20, targetLevel = 15, targetClass = "WARRIOR" }, "MIGHT")
check("1-20 mage -> Wisdom", { myLevel = 20, targetLevel = 15, targetClass = "MAGE" }, "WISDOM")
check("1-20 druid feral -> Might", { myLevel = 20, targetLevel = 15, targetClass = "DRUID", lean = "MIGHT" }, "MIGHT")
check("1-20 druid unknown -> Wisdom", { myLevel = 20, targetLevel = 15, targetClass = "DRUID" }, "WISDOM")
check("21-30 same level -> Kings", { myLevel = 25, targetLevel = 25, targetClass = "WARRIOR" }, "KINGS")
check("21-30 down gap -> Might", { myLevel = 40, targetLevel = 25, targetClass = "WARRIOR" }, "MIGHT")
check("21-30 small down gap -> Kings", { myLevel = 30, targetLevel = 25, targetClass = "WARRIOR" }, "KINGS")
check("31+ -> Kings", { myLevel = 50, targetLevel = 45, targetClass = "ROGUE" }, "KINGS")
check("31+ with down gap -> Might", { myLevel = 60, targetLevel = 45, targetClass = "ROGUE" }, "MIGHT")
check("31+ with down gap, mage -> Wisdom", { myLevel = 60, targetLevel = 40, targetClass = "MAGE" }, "WISDOM")
check("up gap at 1-20 -> Kings", { myLevel = 5, targetLevel = 20, targetClass = "WARRIOR" }, "KINGS")
check("hunter -> Wisdom", { myLevel = 20, targetLevel = 15, targetClass = "HUNTER", lean = "MIGHT" }, "WISDOM")

-- Kings not known yet (below 20)
check("no Kings, up gap -> Might", { myLevel = 10, targetLevel = 30, targetClass = "WARRIOR",
    known = { MIGHT = true, WISDOM = true } }, "MIGHT")

-- Fallbacks
check("Might blocked -> Kings", { myLevel = 20, targetLevel = 15, targetClass = "WARRIOR",
    auras = { MIGHT = OTHER_LONG } }, "KINGS")
check("Might short -> Might", { myLevel = 20, targetLevel = 15, targetClass = "WARRIOR",
    auras = { MIGHT = OTHER_SHORT } }, "MIGHT")
check("Might stronger -> Kings", { myLevel = 20, targetLevel = 15, targetClass = "WARRIOR",
    auras = { MIGHT = OTHER_STRONG } }, "KINGS")
check("my own Might never blocks", { myLevel = 20, targetLevel = 15, targetClass = "WARRIOR",
    auras = { MIGHT = MINE_LONG } }, "MIGHT")
check("re-cast my own Might even where Kings is preferred", { myLevel = 60, targetLevel = 60, targetClass = "WARRIOR",
    auras = { MIGHT = MINE_LONG } }, "MIGHT")
check("re-cast my own Might when another Kings is expiring", { myLevel = 60, targetLevel = 60, targetClass = "WARRIOR",
    auras = { MIGHT = MINE_LONG, KINGS = OTHER_SHORT } }, "MIGHT")
check("re-cast my own Wisdom on a hybrid", { myLevel = 60, targetLevel = 60, targetClass = "DRUID", lean = "MIGHT",
    auras = { WISDOM = { present = true, remaining = 5 * 60, mine = true } } }, "WISDOM")
check("my Blessing replaced by another's: fresh choice", { myLevel = 60, targetLevel = 60, targetClass = "WARRIOR",
    auras = { MIGHT = OTHER_STRONG } }, "KINGS")
check("Kings blocked -> primary", { myLevel = 60, targetLevel = 60, targetClass = "MAGE",
    auras = { KINGS = OTHER_LONG } }, "WISDOM")
check("Kings+Wisdom blocked on mage, no Might -> refresh lowest", { myLevel = 60, targetLevel = 60, targetClass = "MAGE",
    auras = { KINGS = { present = true, remaining = 40 * 60, mine = false },
              WISDOM = { present = true, remaining = 20 * 60, mine = false } } }, "WISDOM")
check("Kings+Might blocked on druid -> Wisdom", { myLevel = 60, targetLevel = 60, targetClass = "DRUID", lean = "MIGHT",
    auras = { KINGS = OTHER_LONG, MIGHT = OTHER_LONG } }, "WISDOM")
check("all stronger -> Kings last resort", { myLevel = 60, targetLevel = 60, targetClass = "DRUID",
    auras = { KINGS = OTHER_STRONG, MIGHT = OTHER_STRONG, WISDOM = OTHER_STRONG } }, "KINGS")
check("refresh skips stronger", { myLevel = 60, targetLevel = 60, targetClass = "DRUID",
    auras = { KINGS = { present = true, remaining = 50 * 60, mine = false },
              MIGHT = { present = true, remaining = 2 * 60, mine = false, stronger = true },
              WISDOM = { present = true, remaining = 30 * 60, mine = false } } }, "WISDOM")
check("custom threshold", { myLevel = 20, targetLevel = 15, targetClass = "WARRIOR",
    settings = { threshold = 5 * 60, upGap = 10, downGap = 10 },
    auras = { MIGHT = OTHER_SHORT } }, "KINGS")
check("last resort uses only an allowed Blessing", { myLevel = 12, targetLevel = 12, targetClass = "DRUID",
    known = { MIGHT = true }, auras = { MIGHT = OTHER_STRONG } }, "MIGHT")
check("last resort never picks a forbidden Blessing", { myLevel = 60, targetLevel = 60, targetClass = "MAGE",
    known = { WISDOM = true, MIGHT = true }, auras = { WISDOM = OTHER_STRONG } }, "WISDOM")
-- Self target: same rules, level gaps are always 0.
check("self level 15, Holy -> Wisdom", { myLevel = 15, targetLevel = 15, targetClass = "PALADIN", lean = "WISDOM" }, "WISDOM")
check("self level 15, Ret -> Might", { myLevel = 15, targetLevel = 15, targetClass = "PALADIN", lean = "MIGHT" }, "MIGHT")
check("self level 25 -> Kings", { myLevel = 25, targetLevel = 25, targetClass = "PALADIN", lean = "MIGHT" }, "KINGS")
check("self level 60 -> Kings", { myLevel = 60, targetLevel = 60, targetClass = "PALADIN", lean = "WISDOM" }, "KINGS")
check("self, Kings from another Paladin -> Might", { myLevel = 60, targetLevel = 60, targetClass = "PALADIN", lean = "MIGHT",
    auras = { KINGS = OTHER_LONG } }, "MIGHT")
check("self, my own Wisdom up -> Wisdom", { myLevel = 60, targetLevel = 60, targetClass = "PALADIN", lean = "MIGHT",
    auras = { WISDOM = MINE_LONG } }, "WISDOM")
check("nothing known", { myLevel = 1, targetLevel = 1, targetClass = "WARRIOR", known = {} }, nil)

-- Target too low level for every rank of a Blessing.
check("Wisdom and Kings too low on druid -> Might", { myLevel = 27, targetLevel = 2, targetClass = "DRUID",
    known = { MIGHT = true }, tooLow = { WISDOM = true, KINGS = true } }, "MIGHT")
check("mage too low for Wisdom -> Kings", { myLevel = 27, targetLevel = 2, targetClass = "MAGE",
    known = { MIGHT = true, KINGS = true }, tooLow = { WISDOM = true } }, "KINGS")
check("druid too low for Wisdom -> Kings before Might", { myLevel = 27, targetLevel = 2, targetClass = "DRUID",
    known = { MIGHT = true, KINGS = true }, tooLow = { WISDOM = true } }, "KINGS")
check("mage too low for Wisdom, no Kings known -> nothing", { myLevel = 18, targetLevel = 2, targetClass = "MAGE",
    known = { MIGHT = true }, tooLow = { WISDOM = true } }, nil)
check("mage too low for everything -> nothing", { myLevel = 27, targetLevel = 2, targetClass = "MAGE",
    known = { MIGHT = true }, tooLow = { WISDOM = true, KINGS = true } }, nil)

-- Reason text.
local function checkText(name, s, want)
    local _, got = D.Choose(snap(s))
    got = got:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") -- colours are checked separately
    if got == want then
        passes = passes + 1
    else
        fails = fails + 1
        print(string.format("FAIL %s:\n  want %s\n  got  %s", name, want, tostring(got)))
    end
end
local RANKS = { MIGHT = 3, WISDOM = 1, KINGS = 1 }

-- Colours: Blessing names gold (g), player names green (p), the rest plain.
local function checkColours(name, s, want)
    local _, got = D.Choose(snap(s))
    want = want:gsub("<g>", "|cffffd100"):gsub("<p>", "|cff00ff00"):gsub("</>", "|r")
    if got == want then
        passes = passes + 1
    else
        fails = fails + 1
        print(string.format("FAIL %s:\n  want %s\n  got  %s", name, want, tostring(got)))
    end
end
checkColours("colours: refresh keeps the plain word Blessing", { myLevel = 60, targetLevel = 60, targetClass = "MAGE",
    targetName = "Bob", ranks = RANKS, auras = { WISDOM = { present = true, remaining = 2460, mine = true } } },
    "<g>Wisdom</> (Rank 1) on <p>Bob</>: Refreshing your own Blessing (41 minutes remaining).")
checkColours("colours: replacing my Greater", { myLevel = 60, targetLevel = 60, targetClass = "MAGE", targetName = "Bob", ranks = RANKS,
    auras = { MIGHT = { present = true, remaining = 3000, mine = true, greater = true } } },
    "<g>Wisdom</> (Rank 1) on <p>Bob</>: Class Default (<g>Wisdom</>). Replacing your <g>Greater Blessing of Might</>.")
checkColours("colours: tank replacing my single", { myLevel = 60, targetLevel = 60, targetClass = "WARRIOR", tank = "Protection",
    targetName = "Bob", ranks = RANKS, auras = { MIGHT = { present = true, remaining = 3000, mine = true } } },
    "<g>Kings</> on <p>Bob</>: Tank Spec (Protection) prefers <g>Kings</>. Backup: <g>Might</>. Replacing your <g>Blessing of Might</>.")
checkText("text: level gap", { myLevel = 27, targetLevel = 8, targetClass = "MAGE", targetName = "Bob", ranks = RANKS },
    "Wisdom (Rank 1) on Bob: Level Difference (19 below) prefers Might/Wisdom. Class Default (Wisdom).")
checkText("text: pending inspect is class default", { myLevel = 27, targetLevel = 8, targetClass = "DRUID",
    leanSource = "Class Default", targetName = "Bob", ranks = RANKS },
    "Wisdom (Rank 1) on Bob: Level Difference (19 below) prefers Might/Wisdom. Class Default (Wisdom).")
checkText("text: bracket prefers Kings", { myLevel = 26, targetLevel = 29, targetClass = "MAGE", targetName = "Bob", ranks = RANKS },
    "Kings on Bob: Level Bracket (21-30) prefers Kings. Backup: Wisdom, Class Default.")
checkText("text: Kings not known yet", { myLevel = 18, targetLevel = 25, targetClass = "MAGE", targetName = "Bob", ranks = RANKS,
    known = { MIGHT = true, WISDOM = true } },
    "Wisdom (Rank 1) on Bob: Level Bracket (21-30) prefers Kings. Backup: Wisdom, Class Default. "
    .. "Fell back to Wisdom as you don't know Kings yet.")
checkText("text: fallback on time", { myLevel = 27, targetLevel = 12, targetClass = "WARRIOR", targetName = "Bob", ranks = RANKS,
    auras = { MIGHT = OTHER_LONG } },
    "Kings on Bob: Level Difference (15 below) prefers Might/Wisdom. Class Default (Might). "
    .. "Fell back to Kings as Might existed with more than 15 minutes remaining.")
checkText("text: fallback on strength, talents", { myLevel = 60, targetLevel = 60, targetClass = "DRUID", lean = "MIGHT",
    leanSource = "Talents", targetName = "Bob", ranks = RANKS, auras = { KINGS = OTHER_LONG, MIGHT = OTHER_STRONG } },
    "Wisdom (Rank 1) on Bob: Level Bracket (31+) prefers Kings. Backup: Might, Talents. "
    .. "Fell back to Wisdom as Kings existed with more than 15 minutes remaining and a stronger Might existed.")
checkText("text: buff without expiry", { myLevel = 60, targetLevel = 60, targetClass = "MAGE", targetName = "Bob", ranks = RANKS,
    auras = { WISDOM = { present = true, remaining = math.huge, mine = true } } },
    "Wisdom (Rank 1) on Bob: Refreshing your own Blessing (no expiry).")
checkText("text: too low for Wisdom", { myLevel = 27, targetLevel = 2, targetClass = "MAGE", targetName = "Bob",
    ranks = { KINGS = 1 }, known = { MIGHT = true, KINGS = true }, tooLow = { WISDOM = true } },
    "Kings on Bob: Level Difference (25 below) prefers Might/Wisdom. Class Default (Wisdom). "
    .. "Fell back to Kings as the target is too low level for Wisdom.")
checkText("text: nothing castable", { myLevel = 27, targetLevel = 2, targetClass = "MAGE", targetName = "Bob",
    known = { MIGHT = true }, tooLow = { WISDOM = true, KINGS = true } },
    "Nothing to cast on Bob: level 2 is too low for Wisdom and Kings.")

-- My own Greater Blessing does not stick; another Paladin's still follows the normal rules.
local MY_GREATER = { present = true, remaining = 55 * 60, mine = true, greater = true, stronger = false }
check("my Greater Might on a mage, another's Kings -> Wisdom", { myLevel = 60, targetLevel = 60, targetClass = "MAGE",
    auras = { MIGHT = MY_GREATER, KINGS = OTHER_LONG } }, "WISDOM")
check("my Greater Might on a low priest -> Wisdom", { myLevel = 60, targetLevel = 45, targetClass = "PRIEST",
    auras = { MIGHT = MY_GREATER } }, "WISDOM")
check("my Greater Might on a Holy Paladin 1-20 -> Wisdom", { myLevel = 20, targetLevel = 20, targetClass = "PALADIN", lean = "WISDOM",
    auras = { MIGHT = MY_GREATER } }, "WISDOM")
check("my Greater Might on a 60 mage -> Wisdom", { myLevel = 60, targetLevel = 60, targetClass = "MAGE",
    auras = { MIGHT = MY_GREATER } }, "WISDOM")
check("my Greater Might on a 60 rogue stays Might", { myLevel = 60, targetLevel = 60, targetClass = "ROGUE",
    auras = { MIGHT = MY_GREATER } }, "MIGHT")
check("my Greater Kings on a 60 mage -> Wisdom", { myLevel = 60, targetLevel = 60, targetClass = "MAGE",
    auras = { KINGS = MY_GREATER } }, "WISDOM")
check("my Greater Might on a tank -> Kings", { myLevel = 60, targetLevel = 60, targetClass = "WARRIOR", tank = "Protection",
    auras = { MIGHT = MY_GREATER } }, "KINGS")
check("my Greater Might, another's Wisdom blocks -> Kings", { myLevel = 60, targetLevel = 60, targetClass = "MAGE",
    auras = { MIGHT = MY_GREATER, WISDOM = OTHER_LONG } }, "KINGS")
check("my Greater Might, up gap -> Wisdom", { myLevel = 30, targetLevel = 60, targetClass = "PRIEST",
    auras = { MIGHT = MY_GREATER } }, "WISDOM")
check("another's Greater Wisdom still blocks", { myLevel = 60, targetLevel = 45, targetClass = "PRIEST",
    auras = { WISDOM = { present = true, remaining = 50 * 60, mine = false, greater = true } } }, "KINGS")
checkText("text: replacing my Greater", { myLevel = 60, targetLevel = 45, targetClass = "PRIEST", targetName = "Bob", ranks = RANKS,
    auras = { MIGHT = MY_GREATER } },
    "Wisdom (Rank 1) on Bob: Class Default (Wisdom). Replacing your Greater Blessing of Might.")

-- Tanks prefer Kings at any level.
check("tank warrior 1-20 -> Kings", { myLevel = 20, targetLevel = 15, targetClass = "WARRIOR", tank = "Protection" }, "KINGS")
check("tank far below -> Kings", { myLevel = 60, targetLevel = 15, targetClass = "PALADIN", lean = "MIGHT", tank = "Protection" }, "KINGS")
check("tank, Kings blocked -> Might", { myLevel = 60, targetLevel = 60, targetClass = "WARRIOR", tank = "Protection",
    auras = { KINGS = OTHER_LONG } }, "MIGHT")
check("uninspected bear -> Kings", { myLevel = 60, targetLevel = 25, targetClass = "DRUID", tank = "Bear Form" }, "KINGS")
check("uninspected bear, Kings blocked -> Might", { myLevel = 60, targetLevel = 60, targetClass = "DRUID", tank = "Bear Form",
    auras = { KINGS = OTHER_LONG } }, "MIGHT")
check("tank with my Wisdom -> Kings", { myLevel = 26, targetLevel = 26, targetClass = "PALADIN", lean = "MIGHT", tank = "Protection",
    auras = { WISDOM = MINE_LONG } }, "KINGS")
check("tank with my Kings -> Kings", { myLevel = 26, targetLevel = 26, targetClass = "PALADIN", lean = "MIGHT", tank = "Protection",
    auras = { KINGS = MINE_LONG } }, "KINGS")
check("tank with my Wisdom, another's Kings -> keeps Wisdom", { myLevel = 60, targetLevel = 60, targetClass = "PALADIN", lean = "MIGHT",
    tank = "Protection", auras = { WISDOM = MINE_LONG, KINGS = OTHER_LONG } }, "WISDOM")
checkText("text: tank replacing my Wisdom", { myLevel = 26, targetLevel = 26, targetClass = "PALADIN", lean = "MIGHT", tank = "Protection",
    targetName = "Bob", ranks = RANKS, auras = { WISDOM = MINE_LONG } },
    "Kings on Bob: Tank Spec (Protection) prefers Kings. Backup: Might. Replacing your Blessing of Wisdom.")
checkText("text: tank too low for Kings", { myLevel = 27, targetLevel = 8, targetClass = "WARRIOR", tank = "Protection",
    targetName = "Bob", ranks = { MIGHT = 1 }, known = { MIGHT = true, WISDOM = true }, tooLow = { KINGS = true } },
    "Might (Rank 1) on Bob: Tank Spec (Protection) prefers Kings. Backup: Might. Fell back to Might as the target is too low level for Kings.")

-- Spec detection (Profile.lua with stubbed talents, group and power type).
do
    local class, points, power, grouped, level = nil, nil, 0, true, 60
    UnitLevel = function() return level end
    UnitClassBase = function() return class end
    UnitIsUnit = function() return false end
    UnitGUID = function() return class .. table.concat(points, "-") end
    UnitInParty = function() return grouped end
    UnitInRaid = function() return nil end
    UnitIsPlayer = function() return true end
    UnitPowerType = function() return power end
    InCombatLockdown = function() return false end
    CanInspect = function() return true end
    CheckInteractDistance = function() return true end
    GetTime = function() return 0 end
    GetInventoryItemLink = function() return nil end
    ClearInspectPlayer = function() end
    local inspects = 0
    NotifyInspect = function() inspects = inspects + 1 end
    -- Shaped like Forever's talent window data: groups in display order, currency per group.
    local TREE_NAMES = { PALADIN = { "Holy", "Protection", "Retribution" }, WARRIOR = { "Arms", "Fury", "Protection" },
        DRUID = { "Balance", "Feral Combat", "Restoration" } }
    local readConfig
    Constants = { TraitConsts = { INSPECT_TRAIT_CONFIG_ID = -1 } }
    C_ClassTalents = { GetActiveConfigID = function() return nil end }
    C_SpecializationInfo = { GetActiveSpecGroup = function() return 1 end,
        GetCombatConfigIDForSpecGroup = function() return 77 end }
    C_Traits = {
        GetConfigInfo = function(id) readConfig = id; return { treeIDs = { 900 } } end,
        GetGroupDisplayInfoByTreeID = function()
            local out = {}
            for i, name in ipairs(TREE_NAMES[class]) do out[i] = { groupID = 10 * i, displayName = name } end
            return out
        end,
        GetGroupCurrencyInfo = function(_, ids)
            local out = {} -- reversed on purpose: results must be matched by group, not by position
            for i = #ids, 1, -1 do
                out[#out + 1] = { traitNodeGroupID = ids[i], currencyInfos = { { spent = points[ids[i] / 10] } } }
            end
            return out
        end,
    }
    local pns = { Button = { RequestRefresh = function() end } }
    assert(loadfile("Profile.lua"))("BestowBlessing", pns)
    local function spec(name, c, p, pw, wantLean, wantTank)
        class, points, power = c, p, pw
        pns.Profile.Get("target")
        pns.Profile.OnInspectReady(UnitGUID())
        local lean, _, tank = pns.Profile.Get("target")
        if lean == wantLean and tank == wantTank then
            passes = passes + 1
        else
            fails = fails + 1
            print(string.format("FAIL %s: want %s/%s, got %s/%s", name, tostring(wantLean), tostring(wantTank), tostring(lean), tostring(tank)))
        end
    end
    spec("Prot Paladin", "PALADIN", { 5, 31, 10 }, 0, "MIGHT", "Protection")
    spec("Ret Paladin", "PALADIN", { 5, 10, 31 }, 0, "MIGHT", nil)
    spec("Holy Paladin", "PALADIN", { 31, 10, 5 }, 0, "WISDOM", nil)
    spec("Prot Warrior", "WARRIOR", { 5, 5, 31 }, 1, "MIGHT", "Protection")
    spec("Fury Warrior", "WARRIOR", { 10, 31, 5 }, 1, "MIGHT", nil)
    spec("Feral in bear form", "DRUID", { 0, 31, 5 }, 1, "MIGHT", "Feral, Bear Form")
    spec("same Feral in cat form", "DRUID", { 0, 31, 5 }, 3, "MIGHT", nil)
    spec("Resto in bear form", "DRUID", { 5, 5, 31 }, 1, "WISDOM", nil)
    if readConfig == -1 then passes = passes + 1 else fails = fails + 1; print("FAIL inspect config not used") end
    -- Myself: 0/17/0, the user's own Paladin.
    UnitIsUnit = function() return true end
    class, points = "PALADIN", { 0, 17, 0 }
    local lean, source, tank = pns.Profile.Get("player")
    if lean == "MIGHT" and source == "Talents" and tank == "Protection" and readConfig == 77 then
        passes = passes + 1
    else
        fails = fails + 1
        print("FAIL own talents: " .. tostring(lean) .. "/" .. tostring(source) .. "/" .. tostring(tank))
    end
    UnitIsUnit = function() return false end
    local before = inspects
    grouped = false
    spec("stranger is not inspected", "WARRIOR", { 1, 2, 30 }, 1, nil, nil)
    spec("stranger bear 20+ -> tank", "DRUID", { 5, 4, 31 }, 1, nil, "Bear Form")
    spec("stranger Druid in caster form", "DRUID", { 5, 3, 31 }, 0, nil, nil)
    spec("stranger Druid in cat form", "DRUID", { 5, 2, 31 }, 3, nil, nil)
    level = 20
    spec("stranger bear at 20 -> tank", "DRUID", { 4, 4, 31 }, 1, nil, "Bear Form")
    level = 19
    spec("stranger bear at 19 -> not assumed", "DRUID", { 3, 4, 31 }, 1, nil, nil)
    if inspects == before then passes = passes + 1 else fails = fails + 1; print("FAIL stranger was inspected") end
end

-- Rank choice by target level (Spells.lua with a stubbed spellbook: Might 1-3, Wisdom 1, Kings).
do
    local knownIds = { [19740] = true, [19834] = true, [19835] = true, [19742] = true, [20217] = true }
    C_SpellBook = { IsSpellKnown = function(id) return knownIds[id] or false end }
    C_Spell = { GetSpellName = function() return nil end, GetSpellInfo = function() return nil end }
    local sns = {}
    assert(loadfile("Spells.lua"))("BestowBlessing", sns)
    sns.Spells.Init()
    local function rank(name, key, level, cap, want)
        local pick = sns.Spells.GetBestFor(key, level, cap)
        local got = pick and pick.rank
        if got == want then
            passes = passes + 1
        else
            fails = fails + 1
            print(string.format("FAIL %s: want %s, got %s", name, tostring(want), tostring(got)))
        end
    end
    local function greater(name, id, spellName, wantKey, wantGreater)
        local key, info = sns.Spells.Identify(id, spellName)
        if key == wantKey and (info and info.greater or false) == wantGreater then
            passes = passes + 1
        else
            fails = fails + 1
            print("FAIL " .. name)
        end
    end
    greater("Greater Might by ID", 25782, nil, "MIGHT", true)
    greater("Greater Might by name", 999999, "Greater Blessing of Might", "MIGHT", true)
    greater("single Might by name", 999999, "Blessing of Might", "MIGHT", false)
    greater("single Might by ID", 19740, nil, "MIGHT", false)
    rank("Might rank 3 lands at 12", "MIGHT", 12, nil, 3)
    rank("Might rank 2 at 11", "MIGHT", 11, nil, 2)
    rank("Might rank 1 at 1", "MIGHT", 1, nil, 1)
    rank("Wisdom rank 1 at 4", "WISDOM", 4, nil, 1)
    rank("no Wisdom at 3", "WISDOM", 3, nil, nil)
    rank("Kings is tried at any level", "KINGS", 1, nil, 1)
    rank("Kings refused by the game", "KINGS", 1, 0, nil)
    rank("cap steps down", "MIGHT", 20, 2, 2)
    rank("cap below rank 1", "WISDOM", 20, 0, nil)
end

-- Player preference.
check("preference beats tank and level rules", { myLevel = 60, targetLevel = 60, targetClass = "WARRIOR", tank = "Protection",
    preferred = "MIGHT" }, "MIGHT")
check("preference beats the class rule", { myLevel = 60, targetLevel = 60, targetClass = "HUNTER", preferred = "MIGHT" }, "MIGHT")
check("preference blocked by another's -> normal rules", { myLevel = 60, targetLevel = 60, targetClass = "MAGE", preferred = "KINGS",
    auras = { KINGS = OTHER_LONG } }, "WISDOM")
check("another's preferred one is running out -> refresh it", { myLevel = 60, targetLevel = 60, targetClass = "MAGE",
    preferred = "KINGS", auras = { KINGS = OTHER_SHORT } }, "KINGS")
check("unknown preference value is ignored", { myLevel = 60, targetLevel = 60, targetClass = "MAGE", preferred = "SALVATION" }, "KINGS")
checkText("text: preference replaces my other Blessing", { myLevel = 60, targetLevel = 60, targetClass = "MAGE", targetName = "Bob",
    ranks = RANKS, preferred = "KINGS", auras = { WISDOM = MINE_LONG } },
    "Kings on Bob: Player Preference. Replacing your Blessing of Wisdom.")
checkText("text: preference refreshed", { myLevel = 60, targetLevel = 60, targetClass = "MAGE", targetName = "Bob",
    ranks = RANKS, preferred = "KINGS", auras = { KINGS = MINE_LONG } },
    "Kings on Bob: Player Preference. Refreshing your own Blessing (55 minutes remaining).")
checkText("text: preference not known yet", { myLevel = 15, targetLevel = 15, targetClass = "MAGE", targetName = "Bob",
    ranks = RANKS, known = { MIGHT = true, WISDOM = true }, preferred = "KINGS" },
    "Wisdom (Rank 1) on Bob: Level Bracket (1-20) prefers Might/Wisdom. Class Default (Wisdom). "
        .. "Player Preference (Kings) was skipped as you don't know it yet.")

-- Preferences between two clients (Prefs.lua): a Paladin "Pal" and a Mage "Bob".
do
    local now, result, sent, refreshes = 0, 0, {}, 0
    local lockdown, grouped = false, false
    Enum = { SendAddonMessageResult = { Success = 0 } }
    LE_PARTY_CATEGORY_INSTANCE = 2
    GetTime = function() return now end
    GetNormalizedRealmName = function() return "Realm" end
    IsInRaid = function() return false end
    IsInGroup = function(category) return grouped and category == nil end
    UnitIsUnit = function(u) return u == "player" end
    UnitIsPlayer = function(u) return u ~= "npc" end
    UnitName = function() return "Bob", nil end
    C_ChatInfo = {
        RegisterAddonMessagePrefix = function() end,
        InChatMessagingLockdown = function() return lockdown end,
        SendAddonMessage = function(prefix, text, channel, target)
            sent[#sent + 1] = { prefix = prefix, text = text, channel = channel, target = target }
            return result
        end,
    }
    local function client(isPaladin)
        local c = { isPaladin = isPaladin, Decide = D, Button = { RequestRefresh = function() refreshes = refreshes + 1 end } }
        assert(loadfile("Prefs.lua"))("BestowBlessing", c)
        c.saved = {}
        c.run = function(fn, ...) BestowBlessingCharDB = c.saved; return c.Prefs[fn](...) end
        c.run("Init")
        return c
    end
    local function is(name, got, want)
        if got == want then passes = passes + 1 else
            fails = fails + 1
            print(string.format("FAIL prefs %s: want %s, got %s", name, tostring(want), tostring(got)))
        end
    end
    local pal, bob = client(true), client(false)
    bob.run("SetMine", "KINGS")
    is("nothing is announced outside a group", #sent, 0)
    is("unknown before asking", pal.run("Get", "target"), nil)
    is("question", sent[1].text .. " " .. sent[1].channel .. " " .. sent[1].target, "Q WHISPER Bob-Realm")
    bob.run("OnMessage", sent[1].prefix, sent[1].text, "Pal-Realm")
    is("answer", sent[2].text .. " " .. sent[2].channel .. " " .. sent[2].target, "P:KINGS WHISPER Pal-Realm")
    pal.run("OnMessage", sent[2].prefix, sent[2].text, "Bob-Realm")
    is("answer re-decides", refreshes, 1)
    is("preference known", pal.run("Get", "target"), "KINGS")
    is("not asked again right away", #sent, 2)
    pal.run("OnMessage", sent[2].prefix, "P:KINGS", "Bob-Realm")
    is("same answer does not re-decide", refreshes, 1)
    pal.run("OnMessage", sent[2].prefix, "P:JUNK", "Bob-Realm")
    pal.run("OnMessage", "Other", "P:MIGHT", "Bob-Realm")
    is("bad messages are ignored", pal.run("Get", "target"), "KINGS")
    grouped = true
    bob.run("SetMine", nil)
    is("change is announced to the group", sent[3].text .. " " .. sent[3].channel, "P:NONE PARTY")
    pal.run("OnMessage", sent[3].prefix, sent[3].text, "Bob")
    is("preference cleared", pal.run("Get", "target"), nil)
    now, result = 61, 3
    pal.run("Get", "target")
    is("asked again after a minute", #sent, 4)
    now, result = 67, 0
    pal.run("Get", "target")
    is("throttled question is retried", #sent, 5)
    now, lockdown = 200, true
    pal.run("Get", "target")
    is("nothing is sent during a messaging lockdown", #sent, 5)
    lockdown = false
    is("NPCs are not asked", pal.run("Get", "npc"), nil)
    is("NPC question not sent", #sent, 5)
    pal.run("SetMine", "WISDOM")
    is("my own preference applies to me", pal.run("Get", "player"), "WISDOM")
end

-- Ownership (Auras.lua): the source unit when readable, else the game's "cast by me" filter.
do
    local source, filteredOut
    UnitIsUnit = function(_, u) return u == "player" end
    UnitName = function() return "Bob" end
    GetTime = function() return 0 end
    C_Secrets = { ShouldAurasBeSecret = function() return false end }
    C_UnitAuras = {
        GetAuraDataByIndex = function(_, i)
            return i == 1 and { spellId = 20217, name = "Blessing of Kings", expirationTime = 3000, auraInstanceID = 5, sourceUnit = source } or nil
        end,
        IsAuraFilteredOutByInstanceID = function() return filteredOut end,
    }
    local ans = { db = { myPoints = {} }, Spells = { Identify = function() return "KINGS", {} end } }
    assert(loadfile("Auras.lua"))("BestowBlessing", ans)
    local function owner(name, src, out, want)
        source, filteredOut = src, out
        local auras = ans.Auras.Snapshot("target", { KINGS = { id = 20217, rank = 1 } })
        if auras.KINGS.mine == want then passes = passes + 1 else fails = fails + 1; print("FAIL " .. name) end
    end
    owner("my Kings by source", "player", true, true)
    owner("another's Kings by source", "party1", false, false)
    owner("my Kings, source unknown", nil, false, true)
    owner("another's Kings, source unknown", nil, true, false)

    -- Buffs can't be read in combat: the game raises an error, which must not escape.
    local reads = 0
    C_UnitAuras.GetAuraDataByIndex = function()
        reads = reads + 1
        error("Auras cannot be accessed when secret")
    end
    local function hidden(name, wantReads)
        reads = 0
        local ok, auras, secret = pcall(ans.Auras.Snapshot, "target", {})
        if ok and secret == true and next(auras) == nil and reads == wantReads then
            passes = passes + 1
        else
            fails = fails + 1
            print("FAIL " .. name)
        end
    end
    hidden("a refused buff read is reported as hidden", 1)
    C_Secrets.ShouldAurasBeSecret = function() return true end
    hidden("secret buffs are not read at all", 0)
end

-- Game refusal (Button.lua with a stubbed secure button): a refused rank steps down on the next press.
do
    local inRange, combat, errors = true, false, 0
    UIErrorsFrame = { AddMessage = function() errors = errors + 1 end }
    local attrs, scripts, printed, now = { ["state-cast"] = "target" }, {}, {}, 0
    local realPrint = print
    local fake = {
        Hide = function() end, RegisterForClicks = function() end, HookScript = function() end,
        SetAttribute = function(_, k, v) attrs[k] = v end,
        GetAttribute = function(_, k) return attrs[k] end,
        SetScript = function(_, k, fn) scripts[k] = fn end,
    }
    CreateFrame = function() return fake end
    local driver, keys, autoSelf = nil, {}, false
    GetCVarBool = function(name) return name == "autoSelfCast" and autoSelf end
    RegisterStateDriver = function(_, _, rules) driver = rules end
    GetModifiedClick = function(action) return keys[action] or "NONE" end
    InCombatLockdown = function() return combat end
    SecureCmdOptionParse = function() return attrs["state-cast"] end -- already up to date
    GetTime = function() return now end
    SPELL_FAILED_LOWLEVEL = "Target is too low level"
    UnitExists = function(u) return u == "target" end
    UnitCanAssist = function() return true end
    UnitIsDeadOrGhost = function() return false end
    UnitLevel = function(u) return u == "player" and 27 or 12 end
    UnitClassBase = function() return "WARRIOR" end
    UnitGUID = function() return "guid-bob" end
    UnitName = function() return "Bob" end
    C_Timer = { After = function(_, fn) fn() end }
    local knownIds = { [19740] = true, [19834] = true, [19835] = true, [20217] = true }
    C_SpellBook = { IsSpellKnown = function(id) return knownIds[id] or false end }

    local bns = { isPaladin = true, db = { threshold = 900, upGap = 10, downGap = 10 },
        Hotbar = { WatchRange = function() end, RangeTo = function() return inRange end },
        Auras = { Snapshot = function() return {}, combat end }, -- buffs are hidden in combat
        Profile = { Get = function() return nil, "class" end },
        Prefs = { Get = function() return nil end } }
    for _, file in ipairs({ "Decide.lua", "Spells.lua", "Button.lua" }) do
        assert(loadfile(file))("BestowBlessing", bns)
    end
    local function expect(name, got, want)
        if got == want then
            passes = passes + 1
        else
            fails = fails + 1
            realPrint(string.format("FAIL %s: want %s, got %s", name, tostring(want), tostring(got)))
        end
    end
    print = function(line) printed[#printed + 1] = line end

    bns.Button.Refresh()
    expect("casts Might rank 3", attrs.spell, 19835)
    expect("no modifier keys set: target only", driver, "[help,nodead] target; none")
    autoSelf = true
    bns.Button.UpdateDriver()
    expect("Auto Self Cast: no target means me", driver, "[help,nodead] target; "
        .. "[@player,dead] none; [@target,noexists] self; none")
    autoSelf = false
    keys = { SELFCAST = "ALT", FOCUSCAST = "CTRL" }
    bns.Button.UpdateDriver()
    expect("Self Cast checks me, Focus Cast checks the focus", driver, "[mod:alt,@player,nodead] self; "
        .. "[mod:ctrl,@focus,exists,help,nodead] focus; [mod:ctrl,@focus,exists] none; [help,nodead] target; none")
    bns.db.disableInCombat = true
    bns.Button.UpdateDriver()
    expect("in-combat Blessings off: combat beats every rule", driver, "[combat] none; [mod:alt,@player,nodead] self; "
        .. "[mod:ctrl,@focus,exists,help,nodead] focus; [mod:ctrl,@focus,exists] none; [help,nodead] target; none")
    attrs["state-cast"] = "none"
    local before = #printed
    scripts.PreClick()
    scripts.PostClick()
    expect("in-combat Blessings off: a press prints nothing", #printed, before)
    attrs["state-cast"] = "target"
    bns.db.disableInCombat = false
    bns.Button.UpdateDriver()
    expect("in-combat Blessings on again", driver:find("[combat]", 1, true), nil)
    scripts.PreClick()
    bns.Button.OnGameError("Out of range.")
    expect("other errors don't step down", attrs.spell, 19835)
    bns.Button.OnGameError(SPELL_FAILED_LOWLEVEL)
    expect("refusal steps down to rank 2", attrs.spell, 19834)
    expect("refusal is printed", printed[#printed],
        "|cff88ccff[BestowBlessing]|r Game refused |cffffd100Might|r (Rank 3) on |cff00ff00Bob|r (level 12): Target is too low level")
    scripts.PreClick()
    bns.Button.OnCastSucceeded(19834)
    bns.Button.OnGameError(SPELL_FAILED_LOWLEVEL)
    expect("error after a successful cast is ignored", attrs.spell, 19834)
    scripts.PreClick()
    now = 5
    bns.Button.OnGameError(SPELL_FAILED_LOWLEVEL)
    expect("late error is ignored", attrs.spell, 19834)

    -- Out of range: nothing is cast or printed, and the button works again afterwards.
    bns.showLogic, inRange, attrs.type = true, false, "spell"
    local lines = #printed
    scripts.PreClick()
    expect("out of range blocks the cast", attrs.type, "none")
    scripts.PostClick()
    expect("cast is enabled again after the press", attrs.type, "spell")
    expect("out of range prints no reason", #printed, lines)
    expect("out of range shows the game's error once", errors, 1)
    combat = true
    scripts.PreClick()
    expect("attributes are untouched in combat", attrs.type, "spell")
    scripts.PostClick()
    expect("in combat the game shows its own error", errors, 1)
    combat, inRange = false, nil
    scripts.PreClick()
    expect("unknown range still casts", attrs.type, "spell")
    scripts.PostClick()
    expect("a normal press prints the reason", #printed > lines, true)

    -- Combat lock: a friendly unit targeted in combat gets the spell the button had ready.
    bns.showLogic, inRange, combat = false, true, false
    knownIds[19742] = true -- Wisdom rank 1
    local friendly, who = false, { guid = "guid-amy", name = "Amy", class = "MAGE", level = 15 }
    UnitCanAssist = function() return friendly end
    UnitGUID = function(u) return u == "player" and "guid-me" or who.guid end
    UnitName = function(u) return u == "player" and "Me" or who.name end
    UnitClassBase = function(u) return u == "player" and "PALADIN" or who.class end
    UnitLevel = function(u) return u == "player" and 27 or who.level end
    bns.Button.Refresh()
    expect("no friendly target: Kings is kept ready", attrs["spell-target"], 20217)
    combat, friendly = true, true
    attrs.spell = attrs["spell-target"] -- what the secure snippet does when the state turns to "target"
    lines = #printed
    scripts.PreClick()
    scripts.PostClick()
    expect("combat lock explains the swap", printed[#printed], "|cff88ccff[BestowBlessing]|r Combat lock prevented "
        .. "applying |cffffd100Blessing of Wisdom|r to |cff00ff00Amy|r, casting |cffffd100Blessing of Kings|r instead.")
    expect("combat lock prints one line", #printed, lines + 1)
    expect("combat lock leaves the spell alone", attrs["spell-target"], 20217)
    for _, line in ipairs(printed) do
        if line:find("No valid unit", 1, true) and lines > 0 then lines = -1 end
    end
    expect("the stale reason is never printed", lines >= 0, true)
    lines = #printed
    inRange = false
    scripts.PreClick()
    scripts.PostClick()
    expect("out of range in combat prints nothing", #printed, lines)
    inRange, who.level = true, 40 -- 13 levels above me: Kings is the choice anyway
    scripts.PreClick()
    scripts.PostClick()
    expect("no message when the choice is Kings", #printed, lines)
    bns.showLogic = true
    scripts.PreClick()
    scripts.PostClick()
    expect("Show addon logic says buffs were not checked", printed[#printed]:find("were not checked", 1, true) ~= nil, true)
    expect("Show addon logic prints the fresh reason", printed[#printed]:find("Level Difference (13 above)", 1, true) ~= nil, true)
    bns.showLogic = false

    -- Out of combat, a press before the queued refresh decides for the new unit first.
    combat, who.level = false, 15
    bns.Button.decisions.target = { reason = "No valid unit.", invalid = true, castKey = "KINGS", castId = 20217 }
    lines = #printed
    scripts.PreClick()
    scripts.PostClick()
    expect("out of combat the press decides first", attrs.spell, 19742)
    expect("out of combat no combat note", #printed, lines)

    -- My own choice is always kept ready for the Self Cast key.
    local dead, hiddenBuffs = false, true
    UnitExists = function() return true end
    UnitCanAssist = function() return true end
    UnitIsDeadOrGhost = function(u) return u == "player" and dead end
    bns.Auras.Snapshot = function() return {}, hiddenBuffs end
    bns.Prefs.Get = function(u) return u == "player" and "WISDOM" or nil end
    bns.Button.decisions.self, attrs["spell-self"] = nil, nil
    bns.Button.Refresh()
    expect("self: chosen even while buffs are hidden", attrs["spell-self"], 19742)
    dead, hiddenBuffs = true, false
    bns.Button.Refresh()
    expect("self: choice is kept while dead", attrs["spell-self"], 19742)
    dead, combat, attrs["state-cast"] = false, true, "self"
    lines = #printed
    scripts.PreClick()
    scripts.PostClick()
    expect("self: no combat lock message", #printed, lines)
    expect("self: my choice is cast in combat", bns.Button.GetSpell(), 19742)

    -- Talents changed: my own Blessing no longer sticks on me until I cast the new choice.
    combat = false
    bns.Prefs.Get = function() return nil end
    UnitLevel = function() return 15 end
    local lean, source, tank, own = "WISDOM", "Talents", nil, "WISDOM"
    bns.Profile.Get = function() return lean, source, tank end
    bns.Auras.Snapshot = function()
        return { [own] = { present = true, remaining = 3000, mine = true, greater = false, stronger = false } }, false
    end
    bns.Button.Refresh()
    expect("talents: own Wisdom sticks before a change", attrs["spell-self"], 19742)
    lean, source = nil, "Class Default"
    bns.Button.Refresh()
    expect("talents: mid-respec changes nothing", attrs["spell-self"], 19742)
    lean, source = "MIGHT", "Talents"
    bns.Button.Refresh()
    expect("talents: new spec replaces own Wisdom", attrs["spell-self"] ~= 19742 and bns.Button.decisions.self.key, "MIGHT")
    expect("talents: the reason says so", bns.Button.decisions.self.reason:find("Replacing your", 1, true) ~= nil, true)
    bns.Button.Refresh()
    expect("talents: still replaced on later refreshes", bns.Button.decisions.self.key, "MIGHT")
    scripts.PreClick()
    own = "MIGHT"
    bns.Button.OnCastSucceeded(bns.Button.decisions.self.spellId)
    expect("talents: after the cast it sticks again", bns.Button.decisions.self.reason:find("Refreshing your own", 1, true) ~= nil, true)
    tank = "Protection"
    bns.Button.Refresh()
    expect("talents: becoming a tank prefers Kings", bns.Button.decisions.self.key, "KINGS")

    -- The rules and the secure snippet run for real here, against stand-in units.
    local units, held = {}, nil -- unit -> "ally", "enemy", "deadally" or nil; held modifier key
    local function holds(cond, unit)
        local kind = units[unit]
        if cond == "combat" then return combat end
        if cond == "exists" then return kind ~= nil end
        if cond == "noexists" then return kind == nil end
        if cond == "help" then return kind == "ally" or kind == "deadally" end
        if cond == "dead" then return kind == "deadally" end
        if cond == "nodead" then return kind ~= "deadally" end
        if cond:find("^mod:") then return held == cond:sub(5) end
        error("unknown condition " .. cond)
    end
    SecureCmdOptionParse = function(rules)
        for rule in (rules .. ";"):gmatch("%s*(.-);") do
            local conds, value = rule:match("^%[(.-)%]%s*(.*)$")
            local unit, ok = "target", true
            for cond in (conds or ""):gmatch("[^,]+") do
                if cond:sub(1, 1) == "@" then unit = cond:sub(2) end
            end
            for cond in (conds or ""):gmatch("[^,]+") do
                if cond:sub(1, 1) ~= "@" and not holds(cond, unit) then ok = false end
            end
            if ok then return value or rule end
        end
    end
    local snippet = assert(loadstring("local self, newstate = ... " .. attrs["_onstate-cast"]))
    fake.SetAttribute = function(self, k, v)
        attrs[k] = v
        if k == "state-cast" then snippet(self, v) end
    end
    UnitExists = function(u) return units[u] ~= nil end
    UnitCanAssist = function(_, u) return units[u] == "ally" or units[u] == "deadally" end
    UnitIsDeadOrGhost = function(u) return units[u] == "deadally" end
    bns.Auras.Snapshot = function() return {}, false end

    local function stateIs(name, want)
        expect("Auto Self Cast: " .. name, (SecureCmdOptionParse(driver)), want)
    end
    autoSelf, keys, units = true, { SELFCAST = "ALT", FOCUSCAST = "CTRL" }, { player = "ally" }
    bns.Button.UpdateDriver()
    stateIs("no target is me", "self")
    held = "ctrl"
    stateIs("Focus Cast key without a focus is me", "self")
    held, units.target = nil, "ally"
    stateIs("a friendly target is the target", "target")
    units.target = "enemy"
    stateIs("a hostile target gets nothing", "none")
    held = "alt"
    stateIs("the Self Cast key still beats a hostile target", "self")
    held, units.target = nil, "deadally"
    stateIs("a dead target gets nothing", "none")
    units.target, units.player = nil, "deadally"
    stateIs("nothing while I am dead", "none")
    units.player, combat = "ally", true
    stateIs("works in combat", "self")
    combat, bns.db.disableInCombat = false, true
    bns.Button.UpdateDriver()
    stateIs("in-combat Blessings off, out of combat", "self")
    combat = true
    stateIs("in-combat Blessings off, in combat", "none")
    combat, bns.db.disableInCombat, autoSelf = false, false, false
    bns.Button.UpdateDriver()
    stateIs("off: no target gets nothing", "none")

    -- "/target Bob" and the press in one macro: the game hasn't updated the state yet.
    autoSelf = true
    bns.Button.Refresh()
    fake:SetAttribute("state-cast", "self")
    units.target = "ally"
    scripts.PreClick()
    expect("same-frame target: cast on the target", attrs.unit, "target")
    expect("same-frame target: with the target's spell", attrs.spell == attrs["spell-target"]
        and bns.Button.decisions.target.guid, who.guid)
    units.target = "enemy"
    scripts.PreClick()
    expect("same-frame hostile target: nothing is cast", attrs.type, "none")
    units.target = nil
    scripts.PreClick()
    expect("same-frame target cleared: cast on me", attrs.type == "spell" and attrs.unit, "player")
    combat, units.target = true, "ally"
    scripts.PreClick()
    expect("same-frame target in combat: attributes are untouched", attrs.unit, "player")
    combat = false

    -- Core.lua rebuilds the rules when the setting changes.
    local onEvent, refreshes = nil, 0
    CreateFrame = function()
        return { RegisterEvent = function() end, SetScript = function(_, _, fn) onEvent = fn end }
    end
    assert(loadfile("Core.lua"))("BestowBlessing",
        { Button = { RequestRefresh = function() refreshes = refreshes + 1 end } })
    onEvent(nil, "CVAR_UPDATE", "autoSelfCast", "0")
    expect("Auto Self Cast changed: re-decides", refreshes, 1)
    onEvent(nil, "CVAR_UPDATE", "someOtherSetting", "0")
    expect("another setting changed: ignored", refreshes, 1)
    print = realPrint
end

print(string.format("%d passed, %d failed", passes, fails))
if fails > 0 then os.exit(1) end
