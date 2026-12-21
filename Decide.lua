-- Decide.lua - pure decision logic. No WoW API calls here, so plain Lua tests can run it.

local _, ns = ...
ns = ns or {}

local Decide = {}
ns.Decide = Decide

local MIGHT, WISDOM, KINGS = "MIGHT", "WISDOM", "KINGS"
Decide.MIGHT, Decide.WISDOM, Decide.KINGS = MIGHT, WISDOM, KINGS

-- Start of every chat line.
ns.TAG = "|cff88ccff[BestowBlessing]|r "

--- A Blessing name in gold, for chat.
local function Gold(text)
    return "|cffffd100" .. text .. "|r"
end

--- A player name in green, for chat.
function Decide.PlayerText(name)
    return "|cff00ff00" .. name .. "|r"
end

-- Display names for reason strings, already coloured.
Decide.LABEL = { MIGHT = Gold("Might"), WISDOM = Gold("Wisdom"), KINGS = Gold("Kings") }
-- The same for "Blessing of ..." and "Greater Blessing of ...".
local FULL_LABEL = { MIGHT = Gold("Blessing of Might"), WISDOM = Gold("Blessing of Wisdom"), KINGS = Gold("Blessing of Kings") }
Decide.FULL_LABEL = FULL_LABEL
local GREATER_LABEL = { MIGHT = Gold("Greater Blessing of Might"), WISDOM = Gold("Greater Blessing of Wisdom"),
    KINGS = Gold("Greater Blessing of Kings") }

--- "Wisdom (Rank 2)", or just "Kings", which has no ranks.
function Decide.Title(key, rank)
    if key == KINGS then return Decide.LABEL[key] end
    return string.format("%s (Rank %s)", Decide.LABEL[key], tostring(rank or "?"))
end

-- Per-class limits. "never" removes that Blessing; "lean" fixes the Might/Wisdom choice.
Decide.CLASS_RULES = {
    WARRIOR = { never = WISDOM, lean = MIGHT },
    ROGUE   = { never = WISDOM, lean = MIGHT },
    PRIEST  = { never = MIGHT,  lean = WISDOM },
    MAGE    = { never = MIGHT,  lean = WISDOM },
    WARLOCK = { never = MIGHT,  lean = WISDOM },
    HUNTER  = { never = MIGHT,  lean = WISDOM }, -- Might is melee AP only on Forever
}

-- Default settings, also used by Core.lua for SavedVariables.
Decide.DEFAULTS = {
    threshold = 15 * 60, -- seconds; another Paladin's buff with more left than this blocks it
    upGap = 10,          -- target this many levels above me -> prefer Kings
    downGap = 10,        -- target this many levels below me (any level) -> prefer Might/Wisdom
    disableInCombat = false, -- the button casts nothing in combat (used by Button.lua)
}

local function Other(key)
    return key == MIGHT and WISDOM or MIGHT
end

--- Whether the target's existing buff stops us from choosing this Blessing.
local function IsBlocked(aura, threshold)
    if not aura or not aura.present or aura.mine then
        return false
    end
    return (aura.remaining or 0) > threshold or aura.stronger == true
end

--- Whether casting this Blessing would actually land (not overwritten by a stronger one).
local function CanOverwrite(aura)
    return not (aura and aura.present and not aura.mine and aura.stronger)
end

--- Whether Kings is preferred over Might/Wisdom, plus a short reason. Tanks prefer it at any
-- level, for the extra health and mitigation.
local function PrefersKings(s, settings)
    if s.tank then
        return true, string.format("Tank Spec (%s)", s.tank)
    end
    local up = s.targetLevel - s.myLevel
    if up >= settings.upGap then
        return true, string.format("Level Difference (%d above)", up)
    end
    local down = s.myLevel - s.targetLevel
    if down >= settings.downGap then
        return false, string.format("Level Difference (%d below)", down)
    end
    local t = s.targetLevel
    if t <= 20 then
        return false, "Level Bracket (1-20)"
    elseif t <= 30 then
        return true, "Level Bracket (21-30)"
    end
    return true, "Level Bracket (31+)"
end

--- Remaining time as text; buffs without an expiry have math.huge left.
local function MinutesText(seconds)
    if not seconds or seconds == math.huge then return "no expiry" end
    return string.format("%d minutes remaining", math.floor(seconds / 60))
end

--- Explains why the Blessings ahead of the chosen one were passed over.
-- @param chosen string key that was picked
-- @param skipped table {key, why = "level" / "stronger" / "time" / "unknown"} in the order tried
local function FallbackText(chosen, skipped, threshold)
    local byWhy = { time = {}, stronger = {}, level = {}, unknown = {} }
    for _, e in ipairs(skipped) do
        table.insert(byWhy[e.why], Decide.LABEL[e.key])
    end
    local parts = {}
    if #byWhy.time > 0 then
        parts[#parts + 1] = string.format("%s existed with more than %d minutes remaining",
            table.concat(byWhy.time, " and "), threshold / 60)
    end
    if #byWhy.stronger > 0 then
        parts[#parts + 1] = "a stronger " .. table.concat(byWhy.stronger, " and ") .. " existed"
    end
    if #byWhy.level > 0 then
        parts[#parts + 1] = "the target is too low level for " .. table.concat(byWhy.level, " and ")
    end
    if #byWhy.unknown > 0 then
        parts[#parts + 1] = "you don't know " .. table.concat(byWhy.unknown, " and ") .. " yet"
    end
    return string.format(" Fell back to %s as %s.", Decide.LABEL[chosen], table.concat(parts, " and "))
end

--- Might or Wisdom for a target, ignoring Kings, and what decided it.
-- @param s table the same snapshot as Choose
-- @return string key, string source ("Class Default", "Talents" or "Gear")
function Decide.Primary(s)
    local rule = Decide.CLASS_RULES[s.targetClass or ""]
    local primary = (rule and rule.lean) or s.lean or (s.tank and MIGHT) or WISDOM
    return primary, (not rule and s.lean and s.leanSource) or "Class Default"
end

--- Picks the best Blessing by the normal rules, ignoring any player preference.
-- @param s table: myLevel, targetLevel, targetClass, lean ("MIGHT"/"WISDOM"/nil), leanSource,
--   known = {MIGHT=bool, WISDOM=bool, KINGS=bool}, auras = {KEY = {present, remaining, mine, greater, stronger}},
--   settings = {threshold, upGap, downGap} (optional, falls back to DEFAULTS).
--   tank = spec name when the target is a tank (optional),
--   reconsider = true to choose anew even when the target has my Blessing (optional),
--   tooLow = {KEY=true} for Blessings I know but no rank of which the target's level accepts,
--   targetName and ranks = {KEY=number} for the reason text.
-- @return string|nil key, string reason
local function ChooseByRules(s)
    local settings = s.settings or Decide.DEFAULTS
    local threshold = settings.threshold or Decide.DEFAULTS.threshold
    local known = s.known or {}
    local auras = s.auras or {}
    local rule = Decide.CLASS_RULES[s.targetClass or ""]

    -- 1. Allowed set.
    local tooLow = s.tooLow or {}
    local allowed = {}
    for _, key in ipairs({ MIGHT, WISDOM, KINGS }) do
        allowed[key] = known[key] and not (rule and rule.never == key) or false
    end
    local name = s.targetName and Decide.PlayerText(s.targetName) or "target"
    if not (allowed[MIGHT] or allowed[WISDOM] or allowed[KINGS]) then
        local low = {}
        for _, key in ipairs({ MIGHT, WISDOM, KINGS }) do
            if tooLow[key] and not (rule and rule.never == key) then low[#low + 1] = Decide.LABEL[key] end
        end
        if #low > 0 then
            return nil, string.format("Nothing to cast on %s: level %d is too low for %s.", name, s.targetLevel,
                table.concat(low, " and "))
        end
        return nil, "No usable Blessing known."
    end

    -- "Wisdom (Rank 2) on Name: " or "Kings on Name: "
    local function Heading(key)
        return string.format("%s on %s: ", Decide.Title(key, s.ranks and s.ranks[key]), name)
    end

    -- 1b. The target already has one of my single Blessings: re-cast that one. Choosing another would
    -- replace it (one Blessing per Paladin per target). If another Paladin's stronger version
    -- replaced mine, it is no longer mine, so the normal choice below runs instead.
    -- My own Greater Blessing was cast for a whole class, not picked for this target, so it does
    -- not stick: the normal choice runs and may replace it.
    -- A tank's Might or Wisdom doesn't stick either while Kings can be cast, and nothing sticks when
    -- the target's talents changed since (s.reconsider).
    local myGreater, myOther
    local tankKings = s.tank and allowed[KINGS] and not IsBlocked(auras[KINGS], threshold)
    for _, key in ipairs({ MIGHT, WISDOM, KINGS }) do
        local a = auras[key]
        if a and a.present and a.mine and a.greater then
            myGreater = key
        elseif a and a.present and a.mine and (s.reconsider or (tankKings and key ~= KINGS)) then
            myOther = key
        elseif allowed[key] and a and a.present and a.mine then
            return key, string.format("%sRefreshing your own Blessing (%s).", Heading(key), MinutesText(a.remaining))
        end
    end

    -- 2. Primary Might/Wisdom.
    local primary, leanWhy = Decide.Primary(s)

    -- 3. Prefer Kings?
    local kingsFirst, levelWhy = PrefersKings(s, settings)
    local why
    if myGreater and not s.tank then
        -- Overriding my own Greater Blessing is about what suits this target: skip the level rules.
        kingsFirst = false
        why = string.format("%s (%s).", leanWhy, Decide.LABEL[primary])
    elseif kingsFirst then
        why = levelWhy .. " prefers " .. Decide.LABEL[KINGS] .. "."
        if allowed[primary] then
            why = string.format("%s Backup: %s%s.", why, Decide.LABEL[primary], s.tank and "" or ", " .. leanWhy)
        end
    else
        why = string.format("%s prefers %s/%s. %s (%s).", levelWhy, Decide.LABEL[MIGHT], Decide.LABEL[WISDOM],
            leanWhy, Decide.LABEL[primary])
    end

    -- 4. Candidate order.
    local order = kingsFirst and { KINGS, primary, Other(primary) } or { primary, KINGS, Other(primary) }

    -- 5. First unblocked candidate.
    local skipped = {}
    for _, key in ipairs(order) do
        if allowed[key] then
            if not IsBlocked(auras[key], threshold) then
                local reason = Heading(key) .. why
                if #skipped > 0 then
                    reason = reason .. FallbackText(key, skipped, threshold)
                end
                if myOther then
                    reason = string.format("%s %s your %s.", reason, myOther == key and "Refreshing" or "Replacing",
                        FULL_LABEL[myOther])
                end
                if myGreater then
                    reason = string.format("%s %s your %s.", reason,
                        myGreater == key and "Renewing" or "Replacing", GREATER_LABEL[myGreater])
                end
                return key, reason
            end
            skipped[#skipped + 1] = { key = key, why = auras[key].stronger and "stronger" or "time" }
        elseif tooLow[key] and not (rule and rule.never == key) then
            skipped[#skipped + 1] = { key = key, why = "level" }
        elseif key == KINGS and kingsFirst then
            skipped[#skipped + 1] = { key = key, why = "unknown" }
        end
    end

    -- 6. All blocked: refresh the lowest-duration one we can overwrite.
    local best, bestLeft
    for _, key in ipairs(order) do
        if allowed[key] and CanOverwrite(auras[key]) then
            local left = (auras[key] and auras[key].present) and (auras[key].remaining or 0) or 0
            if not best or left < bestLeft then
                best, bestLeft = key, left
            end
        end
    end
    if best then
        return best, string.format("%s%s Everything usable was already covered; refreshing %s as it had the least time left (%s).",
            Heading(best), why, Decide.LABEL[best], MinutesText(bestLeft))
    end
    if allowed[KINGS] then
        return KINGS, string.format("%s%s Everything usable was covered by stronger buffs; %s is the last resort.",
            Heading(KINGS), why, Decide.LABEL[KINGS])
    end
    for _, key in ipairs(order) do
        if allowed[key] then
            return key, string.format("%s%s Everything usable was covered by stronger buffs; %s is the last resort.",
                Heading(key), why, Decide.LABEL[key])
        end
    end
end

--- Picks the best Blessing for a snapshot: the target's own preference when it can be cast,
-- else the normal rules. A preference is the player's own choice, so it beats the class, tank and
-- level rules and replaces another Blessing of mine.
-- @param s table see ChooseByRules, plus preferred = KEY (optional)
-- @return string|nil key, string reason
function Decide.Choose(s)
    local want = s.preferred
    if not want or not Decide.LABEL[want] then return ChooseByRules(s) end

    local auras = s.auras or {}
    local aura = auras[want]
    local threshold = (s.settings or Decide.DEFAULTS).threshold or Decide.DEFAULTS.threshold
    local skip
    if not (s.known and s.known[want]) then
        skip = s.tooLow and s.tooLow[want] and "the target is too low level for it" or "you don't know it yet"
    elseif IsBlocked(aura, threshold) then
        skip = aura.stronger and "a stronger one existed"
            or string.format("it existed with more than %d minutes remaining", threshold / 60)
    end
    if skip then
        local key, reason = ChooseByRules(s)
        return key, string.format("%s Player Preference (%s) was skipped as %s.", reason, Decide.LABEL[want], skip)
    end

    local reason = string.format("%s on %s: Player Preference.", Decide.Title(want, s.ranks and s.ranks[want]),
        s.targetName and Decide.PlayerText(s.targetName) or "target")
    for _, key in ipairs({ MIGHT, WISDOM, KINGS }) do
        local a = auras[key]
        if a and a.present and a.mine then
            if key == want and not a.greater then
                reason = string.format("%s Refreshing your own Blessing (%s).", reason, MinutesText(a.remaining))
            else
                reason = string.format("%s %s your %s.", reason, key == want and "Renewing" or "Replacing",
                    (a.greater and GREATER_LABEL or FULL_LABEL)[key])
            end
        end
    end
    return want, reason
end

return Decide
