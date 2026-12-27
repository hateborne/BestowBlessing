-- Core.lua - SavedVariables and events. Loaded last.

local _, ns = ...

local frame = CreateFrame("Frame")

-- Shown when a non-Paladin uses the macro, keybinding or a Paladin-only /hbb command.
ns.NOT_PALADIN = "Bestow Blessing only works for Paladin characters."

-- Label for the optional key in Settings > Keybindings > AddOns (binding defined in Bindings.xml).
_G["BINDING_NAME_CLICK BestowBlessingButton:LeftButton"] = "Bestow Blessing"

--- Fills missing SavedVariables with defaults.
local function InitDB()
    BestowBlessingDB = BestowBlessingDB or {}
    local db = BestowBlessingDB
    for k, v in pairs(ns.Decide.DEFAULTS) do
        if db[k] == nil then db[k] = v end
    end
    db.announce = nil -- saved by earlier builds; now ns.showLogic, which is never saved
    -- Version 2: earlier builds also learned other Paladins' values as mine, so start the table over.
    if db.myPointsVersion ~= 2 then
        db.myPoints, db.myPointsVersion = {}, 2
    end
    db.myPoints = db.myPoints or {} -- my own Blessing spellID -> effect value, learned from my buffs
    ns.db = db
end

local handlers = {}

local function Refresh()
    ns.Button.RequestRefresh()
end

function handlers.PLAYER_LOGIN()
    InitDB()
    ns.isPaladin = UnitClassBase("player") == "PALADIN"
    -- Every class can set a preferred Blessing and answer Paladins who ask for it.
    ns.Prefs.Init()
    frame:RegisterEvent("CHAT_MSG_ADDON")
    ns.Options.Init()
    if not ns.isPaladin then
        -- The button never gets a spell (it stays "none"), so the macro and keybinding cast
        -- nothing and print ns.NOT_PALADIN. Only keep the macro's icon grey.
        ns.Hotbar.HookButtons()
        frame:RegisterEvent("ACTIONBAR_SLOT_CHANGED")
        ns.Hotbar.UpdateTint()
        return
    end
    ns.Spells.Init()
    ns.Hotbar.HookButtons()
    ns.Hotbar.UpdateMacroText()
    -- The button keeps a choice for your target, yourself (Self Cast key) and your focus
    -- (Focus Cast key), so changes to any of the three re-decide.
    frame:RegisterEvent("PLAYER_TARGET_CHANGED")
    frame:RegisterEvent("PLAYER_FOCUS_CHANGED")
    frame:RegisterUnitEvent("UNIT_AURA", "target", "player", "focus")
    frame:RegisterUnitEvent("UNIT_DISPLAYPOWER", "target", "focus") -- Druid changed form
    frame:RegisterUnitEvent("UNIT_LEVEL", "target", "focus")
    frame:RegisterUnitEvent("UNIT_FACTION", "target", "focus")
    frame:RegisterUnitEvent("UNIT_FLAGS", "target", "focus")
    -- Your own talents and gear decide Might vs Wisdom for a Self Cast.
    frame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
    frame:RegisterEvent("PLAYER_TALENT_UPDATE")
    frame:RegisterEvent("CHARACTER_POINTS_CHANGED")
    frame:RegisterEvent("TRAIT_CONFIG_UPDATED") -- talents applied
    frame:RegisterEvent("ACTIVE_TALENT_GROUP_CHANGED") -- swapped to the other talent setup
    frame:RegisterEvent("ACTIVE_COMBAT_CONFIG_CHANGED")
    -- Self Cast / Focus Cast keys changed in Settings.
    frame:RegisterEvent("UPDATE_BINDINGS")
    frame:RegisterEvent("CVAR_UPDATE") -- Auto Self Cast
    frame:RegisterEvent("INSPECT_READY")
    frame:RegisterEvent("PLAYER_REGEN_ENABLED")
    frame:RegisterEvent("SPELLS_CHANGED")
    frame:RegisterEvent("PLAYER_LEVEL_UP")
    frame:RegisterEvent("SPELL_RANGE_CHECK_UPDATE")
    frame:RegisterEvent("ACTIONBAR_SLOT_CHANGED")
    -- The game's answer to a press: refused (with the reason) or cast.
    frame:RegisterEvent("UI_ERROR_MESSAGE")
    frame:RegisterUnitEvent("UNIT_SPELLCAST_SUCCEEDED", "player")
    Refresh()
end

handlers.PLAYER_TARGET_CHANGED = Refresh
handlers.PLAYER_FOCUS_CHANGED = Refresh
handlers.UNIT_AURA = Refresh
handlers.PLAYER_EQUIPMENT_CHANGED = Refresh
handlers.PLAYER_TALENT_UPDATE = Refresh
handlers.CHARACTER_POINTS_CHANGED = Refresh
handlers.TRAIT_CONFIG_UPDATED = Refresh
handlers.ACTIVE_TALENT_GROUP_CHANGED = Refresh
handlers.ACTIVE_COMBAT_CONFIG_CHANGED = Refresh
handlers.UPDATE_BINDINGS = Refresh -- also rebuilds the Self/Focus Cast rules
handlers.UNIT_LEVEL = Refresh
handlers.UNIT_DISPLAYPOWER = Refresh
handlers.UNIT_FACTION = Refresh
handlers.UNIT_FLAGS = Refresh -- also fires when the target dies
handlers.SPELLS_CHANGED = Refresh
handlers.PLAYER_LEVEL_UP = Refresh

function handlers.CVAR_UPDATE(name)
    if name == "autoSelfCast" then Refresh() end -- rebuilds the rules
end

function handlers.CHAT_MSG_ADDON(prefix, text, _, sender)
    ns.Prefs.OnMessage(prefix, text, sender)
end

function handlers.INSPECT_READY(guid)
    ns.Profile.OnInspectReady(guid)
end

function handlers.PLAYER_REGEN_ENABLED()
    ns.Button.OnCombatEnded()
    ns.Hotbar.UpdateMacroText()
end

function handlers.SPELL_RANGE_CHECK_UPDATE(spellId, isInRange, checksRange)
    ns.Hotbar.OnRangeUpdate(spellId, isInRange, checksRange)
end

function handlers.UI_ERROR_MESSAGE(_, message)
    ns.Button.OnGameError(message)
end

function handlers.UNIT_SPELLCAST_SUCCEEDED(_, _, spellId)
    ns.Button.OnCastSucceeded(spellId)
end

function handlers.ACTIONBAR_SLOT_CHANGED()
    ns.Hotbar.HookButtons() -- bars created late (e.g. bar 6-8 enabled) get hooked too
    ns.Hotbar.UpdateTint()
end

frame:SetScript("OnEvent", function(_, event, ...)
    handlers[event](...)
end)
frame:RegisterEvent("PLAYER_LOGIN")
