-- Button.lua - the hidden secure button that casts the chosen Blessing.
--
-- Who it casts on is decided live by a secure state driver, in combat too:
--   "self"   - the Self Cast key is held (needs a Self Cast key set in Settings > Combat), or you
--              have no target and the game's Auto Self Cast is on
--   "focus"  - the Focus Cast key is held and you have a friendly, living focus
--   "target" - your target is friendly and alive
--   "none"   - nothing valid; the button casts nothing
-- Which Blessing each of those gets is decided out of combat and kept in "spell-<state>".

local _, ns = ...

local Button = {}
ns.Button = Button

-- Last decision per state ("target", "self", "focus"): { key, reason, spellId }. Shown by /hbb why.
Button.decisions = {}

-- Set when a refresh was asked for during combat; run on PLAYER_REGEN_ENABLED.
local pendingAfterCombat = false
-- True while a coalesced refresh is queued.
local queued = false

-- State -> unit token it casts on.
local STATE_UNIT = { target = "target", self = "player", focus = "focus" }

local function IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v)
end

local btn = CreateFrame("Button", "BestowBlessingButton", UIParent, "SecureActionButtonTemplate, SecureHandlerStateTemplate")
btn:Hide()
-- The macro's /click sends a key-up click; acting on key-up here keeps it independent of
-- the "cast on key press" option (ActionButtonUseKeyDown), which this attribute overrides.
btn:SetAttribute("useOnKeyDown", false)
btn:RegisterForClicks("AnyUp")
btn:SetAttribute("type", "none")

-- Runs in the secure environment whenever the state changes, so it works in combat.
btn:SetAttribute("_onstate-cast", [[
    if newstate == "none" then
        self:SetAttribute("type", "none")
        return
    end
    local unit = (newstate == "self") and "player" or newstate
    self:SetAttribute("unit", unit)
    self:SetAttribute("spell", self:GetAttribute("spell-" .. newstate))
    self:SetAttribute("type", "spell")
]])

--- Converts a modified-click key ("ALT", "CTRL", "SHIFT", "ALT-CTRL", "NONE") to a macro condition.
-- @return string|nil e.g. "mod:alt", or nil when no key is set
local function ModCondition(key)
    if not key or key == "NONE" then return nil end
    local parts = {}
    for part in key:gmatch("[^-]+") do
        parts[#parts + 1] = "mod:" .. part:lower()
    end
    return table.concat(parts, ",")
end

--- The state driver's rules, built from the current Self Cast / Focus Cast settings.
local function BuildDriver()
    local rules = {}
    if ns.db.disableInCombat then
        -- First, so it beats every other rule. Self Cast is off too: secure code can't tell when my
        -- target is me, so allowing only the key would look like a bug.
        rules[1] = "[combat] none"
    end
    local selfMod = ModCondition(GetModifiedClick("SELFCAST"))
    local focusMod = ModCondition(GetModifiedClick("FOCUSCAST"))
    if selfMod then
        -- Checked first, like Blizzard's own buttons. @player: without it, nodead tests the target.
        rules[#rules + 1] = "[" .. selfMod .. ",@player,nodead] self"
    end
    if focusMod then
        rules[#rules + 1] = "[" .. focusMod .. ",@focus,exists,help,nodead] focus"
        rules[#rules + 1] = "[" .. focusMod .. ",@focus,exists] none" -- focus set but not a valid ally
    end
    rules[#rules + 1] = "[help,nodead] target"
    if GetCVarBool("autoSelfCast") then
        -- Only with no target at all: a hostile or dead target still casts nothing. The unit is
        -- spelled out because a bare "[noexists]" never matches on Forever (tested in game).
        rules[#rules + 1] = "[@player,dead] none"
        rules[#rules + 1] = "[@target,noexists] self"
    end
    rules[#rules + 1] = "none"
    return table.concat(rules, "; ")
end

-- Driver rules currently registered, to skip needless re-registration.
local currentDriver

--- (Re)registers the state driver from the current key settings. Out of combat only.
function Button.UpdateDriver()
    if InCombatLockdown() then
        pendingAfterCombat = true
        return
    end
    local rules = BuildDriver()
    if rules ~= currentDriver then
        currentDriver = rules
        RegisterStateDriver(btn, "cast", rules)
    end
end

--- Brings the state up to date before a press. The game applies a target change on the next frame,
-- so a macro that targets and presses at once would still act on the old target. Out of combat only.
local function SyncState()
    if InCombatLockdown() or not currentDriver then return end
    local state = SecureCmdOptionParse(currentDriver)
    if state and state ~= btn:GetAttribute("state-cast") then
        btn:SetAttribute("state-cast", state) -- runs the _onstate-cast snippet
    end
end

--- Current state: "target", "self", "focus" or "none".
function Button.GetState()
    return btn:GetAttribute("state-cast") or "none"
end

--- Unit the button would cast on right now, or nil.
function Button.GetUnit()
    return STATE_UNIT[Button.GetState()]
end

--- Spell the button would cast right now, or nil.
function Button.GetSpell()
    local state = Button.GetState()
    return STATE_UNIT[state] and btn:GetAttribute("spell-" .. state)
end

-- Re-tint the hotbar button whenever the state changes (modifier pressed, target changed...).
btn:HookScript("OnAttributeChanged", function(_, name)
    if name == "state-cast" then
        ns.Hotbar.WatchRange(Button.GetSpell())
    end
end)

-- GUID -> { level, max = { KEY = rank } }: ranks the game refused as too high for that player.
-- Forgotten when their level changes, and on logout.
local rankCaps = {}
-- Last press: { guid, name, level, key, rank, spellId, time }, to match a refusal from the game to it.
local lastPress = nil
-- Seconds after a press in which an error message is taken to be about it.
local ERROR_WINDOW = 1

--- Prints why one decision was made.
local function PrintDecision(prefix, d)
    print(ns.TAG .. prefix .. d.reason)
end

-- True while handling a press whose unit is out of range.
local outOfRange = false
-- In combat, a press on a unit the button had no choice for: { note = text or nil, reason = text or nil }.
local combatPress = nil

--- Whether a decision was made for a different unit than the one the button would cast on now.
local function IsStale(d, unit)
    if not d or d.invalid then return true end
    local guid = UnitGUID(unit)
    if not d.guid or not guid or IsSecret(guid) then return false end -- can't tell; trust it
    return guid ~= d.guid
end

-- My spec as of the last decision ("MIGHT", "WISDOM/Protection"...), to notice a talent change.
local mySpec = nil
-- True from a change of spec until my next cast on myself: my current Blessing was picked for the
-- old talents, so it must not simply be refreshed.
local reconsiderSelf = false

--- Whether my own Blessing on this unit should be chosen anew, because the unit is me and my
-- talents now point elsewhere.
-- @param guid string|nil the unit's GUID
local function ShouldReconsider(guid, lean, leanSource, tank)
    if not guid or guid ~= UnitGUID("player") then return false end
    if leanSource == "Talents" then -- no points spent (mid-respec) says nothing yet
        local spec = lean .. (tank and "/" .. tank or "")
        if mySpec and spec ~= mySpec then reconsiderSelf = true end
        mySpec = spec
    end
    return reconsiderSelf
end

-- Forward declaration; defined below with the other decision code.
local DecideFor

--- Works out, in combat, what this unit should have had. The spell can't change in combat, so
-- this only explains what the press does.
-- @return table { note, reason }: note when the cast differs from the choice, reason for "Show addon logic"
local function ExplainCombatPress(d, unit)
    local fresh = DecideFor(unit, --[[ignoreHiddenBuffs=]] true)
    if not fresh then return {} end -- even the class or level is hidden: no choice to report
    local out = { reason = fresh.reason }
    local castKey = d and d.castId and d.castKey
    if fresh.key and fresh.key ~= castKey then
        out.note = string.format("Combat lock prevented applying %s to %s", ns.Decide.FULL_LABEL[fresh.key],
            ns.Decide.PlayerText(fresh.name))
        out.note = out.note .. (castKey and string.format(", casting %s instead.", ns.Decide.FULL_LABEL[castKey])
            or "; nothing was cast.")
    end
    return out
end

-- Before the cast, because the game can refuse it while the click is still being handled.
btn:SetScript("PreClick", function()
    lastPress, outOfRange, combatPress = nil, false, nil
    SyncState()
    local state = Button.GetState()
    local unit = STATE_UNIT[state]
    if not unit then return end
    local d = Button.decisions[state]
    local stale = IsStale(d, unit)
    if stale and not InCombatLockdown() then
        -- The unit changed since the last decision (a refresh is still queued): decide now,
        -- before the click casts.
        Button.Refresh()
        d, stale = Button.decisions[state], false
    end
    if not d or not d.castId then
        -- Nothing ready to cast. In combat, say what this unit should have had instead of an old reason.
        if stale then combatPress = ExplainCombatPress(d, unit) end
        return
    end
    -- Out of range (checked now, not from the last tint): stop here. Attributes are locked in
    -- combat, so there the cast goes ahead and the game refuses it itself.
    if ns.Hotbar.RangeTo(Button.GetSpell(), Button.GetUnit()) == false then
        outOfRange = true
        if not InCombatLockdown() then
            btn:SetAttribute("type", "none") -- PostClick turns it back on
            UIErrorsFrame:AddMessage(ERR_SPELL_OUT_OF_RANGE or "Out of range.", 1.0, 0.1, 0.1, 1.0)
        end
        return
    end
    if stale then
        -- Combat lock: the button casts what it had ready. No lastPress, so a refusal of that spell
        -- doesn't lower a rank for this unit.
        combatPress = ExplainCombatPress(d, unit)
        return
    end
    lastPress = { guid = d.guid, name = d.name, level = d.level, key = d.castKey, rank = d.castRank,
        spellId = d.castId, time = GetTime() }
end)

--- Handles UNIT_SPELLCAST_SUCCEEDED: our Blessing went through, so a later error isn't about it.
function Button.OnCastSucceeded(spellId)
    if lastPress and not IsSecret(spellId) and spellId == lastPress.spellId then
        if lastPress.guid and lastPress.guid == UnitGUID("player") and reconsiderSelf then
            reconsiderSelf = false
            Button.RequestRefresh()
        end
        lastPress = nil
    end
end

--- Handles UI_ERROR_MESSAGE right after a press: when the target is too low level for the rank,
-- caps it one rank lower for that player, so the next press casts the lower rank.
-- The event's error code is the same for most failed casts; only the message says why, so it is
-- compared with the game's own localized text.
-- @param message string localized reason
function Button.OnGameError(message)
    local p = lastPress
    if not p or IsSecret(message) or GetTime() - p.time > ERROR_WINDOW then return end
    local tooLow = message == (SPELL_FAILED_LOWLEVEL or "Target is too low level")
    if not tooLow and not ns.showLogic then return end
    lastPress = nil -- one message per press
    print(string.format(ns.TAG .. "Game refused %s on %s (level %d): %s",
        ns.Decide.Title(p.key, p.rank), ns.Decide.PlayerText(p.name), p.level, message))
    if tooLow and p.guid and p.rank then
        local caps = rankCaps[p.guid]
        if not caps or caps.level ~= p.level then
            caps = { level = p.level, max = {} }
            rankCaps[p.guid] = caps
        end
        caps.max[p.key] = p.rank - 1
        Button.RequestRefresh()
    end
end

btn:SetScript("PostClick", function()
    if not ns.isPaladin then
        print(ns.TAG .. ns.NOT_PALADIN)
        return
    end
    local state = Button.GetState()
    if outOfRange then
        outOfRange = false
        if not InCombatLockdown() and STATE_UNIT[state] then
            btn:SetAttribute("type", "spell")
        end
        return
    end
    if combatPress then
        local note, reason = combatPress.note, combatPress.reason
        combatPress = nil
        if note then print(ns.TAG .. note) end
        if ns.showLogic and reason then print(ns.TAG .. reason) end
        return
    end
    local d = Button.decisions[state]
    if not d or not STATE_UNIT[state] then return end
    if ns.showLogic then
        PrintDecision("", d)
    elseif not d.key then
        print(ns.TAG .. d.reason) -- nothing was cast: always say why
    end
end)

--- Whether a unit can receive a Blessing (exists, friendly, alive).
local function UnitIsValid(unit)
    if not UnitExists(unit) then return false end
    local ok = UnitCanAssist("player", unit) and not UnitIsDeadOrGhost(unit)
    if IsSecret(ok) then return true end -- can't tell; let the cast decide
    return ok and true or false
end

--- Decides the Blessing for one unit. Out of combat it sets the button's spell; in combat it only
-- explains a press, since the spell can't change then.
-- @param ignoreHiddenBuffs bool decide as if the unit had no Blessings when its buffs can't be read
-- @return table decision { key, reason, spellId, rank, guid, name, level }, or nil when the data is hidden right now
function DecideFor(unit, ignoreHiddenBuffs)
    if not UnitIsValid(unit) then
        return { reason = "No valid unit.", invalid = true }
    end
    local myLevel = UnitLevel("player")
    local targetLevel = UnitLevel(unit)
    local targetClass = UnitClassBase(unit)
    if IsSecret(targetLevel) or IsSecret(targetClass) then
        return nil
    end
    if not targetLevel or targetLevel <= 0 then
        targetLevel = myLevel + 99 -- "??" level: far above us
    end

    local Spells, Decide = ns.Spells, ns.Decide
    local guid, name = UnitGUID(unit), UnitName(unit)
    if IsSecret(guid) then guid = nil end
    if IsSecret(name) or not name then name = unit end
    local caps = guid and rankCaps[guid]
    if caps and caps.level ~= targetLevel then caps = nil end

    local known, best, tooLow, ranks = {}, {}, {}, {}
    for _, key in ipairs({ Decide.MIGHT, Decide.WISDOM, Decide.KINGS }) do
        local pick, top = Spells.GetBestFor(key, targetLevel, caps and caps.max[key])
        if pick then
            known[key], best[key], ranks[key] = true, pick, pick.rank
        elseif top then
            tooLow[key] = true
        end
    end

    local auras, secret = ns.Auras.Snapshot(unit, best)
    if secret and not ignoreHiddenBuffs then
        return nil
    end

    local lean, leanSource, tank = ns.Profile.Get(unit)
    local key, reason = Decide.Choose({
        myLevel = myLevel,
        targetLevel = targetLevel,
        targetClass = targetClass,
        lean = lean,
        leanSource = leanSource,
        tank = tank,
        preferred = ns.Prefs.Get(unit),
        reconsider = ShouldReconsider(guid, lean, leanSource, tank),
        known = known,
        tooLow = tooLow,
        ranks = ranks,
        targetName = name,
        auras = auras,
        settings = ns.db,
    })
    if secret then reason = reason .. " Existing buffs are hidden right now and were not checked." end
    return { key = key, reason = reason, spellId = key and best[key].id, rank = key and best[key].rank,
        guid = guid, name = name, level = targetLevel }
end

--- Blessing kept ready for a unit picked in combat: Kings, or Might before Kings is trained.
-- @return string|nil key, table|nil pick { id, rank }
local function Fallback()
    local level = UnitLevel("player")
    for _, key in ipairs({ ns.Decide.KINGS, ns.Decide.MIGHT }) do
        local pick = ns.Spells.GetBestFor(key, level)
        if pick then return key, pick end
    end
end

--- Re-decides for target, self and focus and updates the button. Out of combat only
-- (secure attributes and hidden buff data); range and tint still update in combat.
function Button.Refresh()
    queued = false
    ns.Hotbar.WatchRange(Button.GetSpell())
    if InCombatLockdown() then
        pendingAfterCombat = true
        return
    end
    pendingAfterCombat = false
    Button.UpdateDriver()

    -- Target first, so its talent inspect is asked for before the focus's.
    for _, state in ipairs({ "target", "focus", "self" }) do
        local d = DecideFor(STATE_UNIT[state])
        if state == "self" then
            -- Always keep a choice for myself, so Self Cast works in any fight.
            local last = Button.decisions.self
            if last and last.key and d and d.invalid then
                d = nil -- dead right now: keep the last choice for after a resurrection
            elseif not d and not (last and last.key) then
                d = DecideFor("player", --[[ignoreHiddenBuffs=]] true)
            end
        end
        if d then -- nil: data hidden right now; keep the last choice
            if d.invalid then
                -- Nothing to decide for, but a friendly unit picked in combat still needs a spell:
                -- the button's spell can't change then.
                local key, pick = Fallback()
                d.castKey, d.castId, d.castRank = key, pick and pick.id, pick and pick.rank
            else
                d.castKey, d.castId, d.castRank = d.key, d.spellId, d.rank
            end
            Button.decisions[state] = d
            btn:SetAttribute("spell-" .. state, d.castId)
        end
    end
    -- The snippet only runs on a state change, so copy the current state's spell in now.
    local state = Button.GetState()
    if STATE_UNIT[state] then
        btn:SetAttribute("spell", btn:GetAttribute("spell-" .. state))
    end
    ns.Hotbar.WatchRange(Button.GetSpell())
end

--- Queues one refresh shortly, so bursts of buff events cost one decision.
function Button.RequestRefresh()
    if queued then return end
    queued = true
    C_Timer.After(0.1, Button.Refresh)
end

--- Runs a refresh that was skipped during combat.
function Button.OnCombatEnded()
    if pendingAfterCombat then
        Button.Refresh()
    end
end

--- Prints the decision for each unit the button can cast on, and why.
function Button.PrintWhy()
    Button.Refresh()
    print(ns.TAG .. "Self Cast key: " .. GetModifiedClick("SELFCAST")
        .. ", Focus Cast key: " .. GetModifiedClick("FOCUSCAST") .. ", now: " .. Button.GetState())
    for _, state in ipairs({ "target", "self", "focus" }) do
        local d = Button.decisions[state]
        PrintDecision(string.format("[%s] ", state), d or { reason = "No decision yet." })
    end
end
