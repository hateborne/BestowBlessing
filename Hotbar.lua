-- Hotbar.lua - creates the "BestowBless" macro, places it on a visible action bar, and greys it out
-- when the target can't receive a Blessing.

local _, ns = ...

local Hotbar = {}
ns.Hotbar = Hotbar

local MACRO_NAME = "BestowBless"
-- No conditions here: the button itself picks target, self or focus (see Button.lua).
local MACRO_BODY = "/click BestowBlessingButton"
local MACRO_ICON = "INV_Misc_Ticket_Tarot_Blessing"

-- Action slot ranges to try, in order, each with a check that its bar is shown.
local SLOT_RANGES = {
    { 1, 12, function() return true end },                                  -- main bar, page 1
    { 61, 72, function() return MultiBar1_IsVisible and MultiBar1_IsVisible() end }, -- bottom left
    { 49, 60, function() return MultiBar2_IsVisible and MultiBar2_IsVisible() end }, -- bottom right
    { 25, 36, function() return MultiBar3_IsVisible and MultiBar3_IsVisible() end }, -- right
    { 37, 48, function() return MultiBar4_IsVisible and MultiBar4_IsVisible() end }, -- left
    { 145, 156, function() return MultiBar5_IsVisible and MultiBar5_IsVisible() end }, -- bar 6
    { 157, 168, function() return MultiBar6_IsVisible and MultiBar6_IsVisible() end }, -- bar 7
    { 169, 180, function() return MultiBar7_IsVisible and MultiBar7_IsVisible() end }, -- bar 8
}

-- Blizzard action buttons we have hooked, so each is hooked once.
local hooked = {}

local function Say(msg)
    print(ns.TAG .. msg)
end

--- Index of our macro, or 0. Scans by name with GetMacroInfo (used by Blizzard's macro UI).
local function FindMacro()
    local maxAccount = (Constants and Constants.MacroConsts and Constants.MacroConsts.MAX_ACCOUNT_MACROS) or 120
    local maxChar = (Constants and Constants.MacroConsts and Constants.MacroConsts.MAX_CHARACTER_MACROS) or 30
    for i = 1, maxAccount + maxChar do
        if GetMacroInfo(i) == MACRO_NAME then
            return i
        end
    end
    return 0
end

--- Index of our macro, creating or fixing it as needed. 0 on failure.
local function EnsureMacro()
    local index = FindMacro()
    if index > 0 then
        return EditMacro(index, MACRO_NAME, MACRO_ICON, MACRO_BODY) or index
    end
    local _, numChar = GetNumMacros()
    local maxChar = (Constants and Constants.MacroConsts and Constants.MacroConsts.MAX_CHARACTER_MACROS) or 18
    if numChar >= maxChar then
        Say("no free character macro slot; delete one and try again.")
        return 0
    end
    return CreateMacro(MACRO_NAME, MACRO_ICON, MACRO_BODY, --[[perCharacter=]] true) or 0
end

--- Brings an existing macro's text up to date (older versions had other text). Out of combat only.
function Hotbar.UpdateMacroText()
    if InCombatLockdown() then return end
    local index = FindMacro()
    if index > 0 and select(3, GetMacroInfo(index)) ~= MACRO_BODY then
        EditMacro(index, MACRO_NAME, MACRO_ICON, MACRO_BODY)
    end
end

--- Slot already holding our macro, if any.
local function FindPlacedSlot(index)
    for _, range in ipairs(SLOT_RANGES) do
        for slot = range[1], range[2] do
            local kind, id = GetActionInfo(slot)
            if kind == "macro" and id == index then
                return slot
            end
        end
    end
end

--- First empty slot on a visible bar, if any.
local function FindEmptySlot()
    for _, range in ipairs(SLOT_RANGES) do
        if range[3]() then
            for slot = range[1], range[2] do
                if not C_ActionBar.HasAction(slot) then
                    return slot
                end
            end
        end
    end
end

--- Handles the "Add Hotbar Button" click: creates the macro and places it on a visible bar.
function Hotbar.AddButton()
    if InCombatLockdown() then
        Say("can't change action bars in combat.")
        return
    end
    local index = EnsureMacro()
    if index == 0 then return end
    ns.Button.Refresh()

    local placed = FindPlacedSlot(index)
    if placed then
        Say(string.format("already on action slot %d.", placed))
        Hotbar.UpdateTint()
        return
    end
    local slot = FindEmptySlot()
    if not slot then
        Say("no empty slot on a visible action bar. The macro 'BestowBless' is in your macros (/macro); drag it to a bar.")
        return
    end
    ClearCursor()
    PickupMacro(index)
    if PlaceAction then
        PlaceAction(slot)
    else
        C_ActionBar.PutActionInSlot(slot)
    end
    ClearCursor()
    Say(string.format("added to action slot %d.", slot))
    Hotbar.UpdateTint()
end

--- Whether a Blizzard action button currently shows our macro.
local function IsOurs(button, index)
    if not button.action or index == 0 then return false end
    local kind, id = GetActionInfo(button.action)
    return kind == "macro" and id == index
end

-- Spell whose range is being watched (SPELL_RANGE_CHECK_UPDATE), and its last result.
local rangeSpell, inRange = nil, nil

--- Greys our macro's icon when the button would cast nothing (hostile or dead target, no target
-- without Auto Self Cast, an invalid focus with the Focus Cast key held, or a target too low level),
-- reddens it when out of range, and restores it otherwise.
local function Tint(button, index)
    if not IsOurs(button, index or FindMacro()) or not button.icon then return end
    if not ns.isPaladin or not ns.Button.GetSpell() then
        button.icon:SetVertexColor(0.4, 0.4, 0.4) -- Blizzard's own "unusable" grey
    elseif inRange == false then
        button.icon:SetVertexColor(0.8, 0.1, 0.1) -- out of range
    else
        button.icon:SetVertexColor(1.0, 1.0, 1.0)
    end
end

--- Range of a spell to a unit: true, false, or nil when it can't be told.
function Hotbar.RangeTo(spellId, unit)
    if not spellId or not unit or unit == "player" or not UnitExists(unit) then return nil end
    local r = C_Spell.IsSpellInRange(spellId, unit)
    if issecretvalue and issecretvalue(r) then return nil end
    return r
end

--- Watches range for the spell the button will cast; called whenever the choice or the
-- unit it goes on (target, self, focus) may have changed.
function Hotbar.WatchRange(spellId)
    if spellId ~= rangeSpell then
        if rangeSpell then C_Spell.EnableSpellRangeCheck(rangeSpell, false) end
        rangeSpell = spellId
        if spellId then C_Spell.EnableSpellRangeCheck(spellId, true) end
    end
    inRange = Hotbar.RangeTo(spellId, ns.Button.GetUnit())
    Hotbar.UpdateTint()
end

--- Handles SPELL_RANGE_CHECK_UPDATE for the watched spell. The event is about your target, so
-- it only applies while the button is aimed at your target.
function Hotbar.OnRangeUpdate(spellId, isInRange, checksRange)
    if spellId ~= rangeSpell and C_Spell.GetSpellName(spellId) ~= (rangeSpell and C_Spell.GetSpellName(rangeSpell)) then
        return
    end
    if ns.Button.GetUnit() ~= "target" then return end
    if issecretvalue and (issecretvalue(isInRange) or issecretvalue(checksRange)) then return end
    if checksRange then inRange = isInRange else inRange = nil end
    Hotbar.UpdateTint()
end

--- Hooks Blizzard's action buttons once, so their own usable-colour updates keep our grey.
function Hotbar.HookButtons()
    local names = (ActionButtonUtil and ActionButtonUtil.ActionBarButtonNames) or { "ActionButton" }
    for _, prefix in ipairs(names) do
        for i = 1, 12 do
            local b = _G[prefix .. i]
            if b and not hooked[b] and b.UpdateUsable then
                hooked[b] = true
                hooksecurefunc(b, "UpdateUsable", function(self) Tint(self) end)
            end
        end
    end
end

--- Re-applies the grey/normal tint to every button showing our macro. Safe in combat (cosmetic only).
function Hotbar.UpdateTint()
    local index = FindMacro()
    if index == 0 then return end
    for b in pairs(hooked) do
        Tint(b, index)
    end
end
