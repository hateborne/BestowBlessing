-- Prefs.lua - preferred Blessings: my own, and other players' over hidden addon messages.
--
-- A Paladin's addon asks the player it targets (or focuses) with a hidden whisper, "Q". That
-- player's addon answers "P:KINGS", "P:MIGHT", "P:WISDOM" or "P:NONE". Players without the addon
-- never see or answer anything. A changed preference is also announced to the party or raid.

local _, ns = ...

local Prefs = {}
ns.Prefs = Prefs

-- Addon message prefix (at most 16 characters).
local PREFIX = "BestowBlessing"
-- Seconds before asking the same player again (they may have changed it), or after a failed send.
local ASK_AGAIN, RETRY_AFTER = 60, 5

-- "Name-Realm" -> "MIGHT"/"WISDOM"/"KINGS", or false for no preference; forgotten on logout.
local prefs = {}
-- "Name-Realm" -> time from which they may be asked again.
local askAfter = {}

local function IsSecret(v)
    return issecretvalue ~= nil and issecretvalue(v)
end

--- "Name-Realm", adding my own realm when there is none.
local function FullName(name, realm)
    if not name or name:find("-", 1, true) then return name end
    if not realm or realm == "" then realm = GetNormalizedRealmName() end
    return realm and (name .. "-" .. realm) or name
end

--- Sends one hidden message.
-- @return bool whether the game accepted it
local function Send(message, channel, target)
    if C_ChatInfo.InChatMessagingLockdown and C_ChatInfo.InChatMessagingLockdown() then return false end
    return C_ChatInfo.SendAddonMessage(PREFIX, message, channel, target) == Enum.SendAddonMessageResult.Success
end

local function MyAnswer()
    return "P:" .. (Prefs.GetMine() or "NONE")
end

--- Starts listening. Call at PLAYER_LOGIN, on every class.
function Prefs.Init()
    BestowBlessingCharDB = BestowBlessingCharDB or {}
    C_ChatInfo.RegisterAddonMessagePrefix(PREFIX)
end

--- @return string|nil this character's own preferred Blessing key
function Prefs.GetMine()
    local key = BestowBlessingCharDB.preferred
    return ns.Decide.LABEL[key or ""] and key or nil
end

--- Saves this character's preferred Blessing and tells the group.
-- @param key string|nil Blessing key, nil for no preference
function Prefs.SetMine(key)
    if key == Prefs.GetMine() then return end
    BestowBlessingCharDB.preferred = key
    if IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
        Send(MyAnswer(), "INSTANCE_CHAT")
    elseif IsInRaid() then
        Send(MyAnswer(), "RAID")
    elseif IsInGroup() then
        Send(MyAnswer(), "PARTY")
    end
    if ns.isPaladin then ns.Button.RequestRefresh() end
end

--- A unit's preferred Blessing as far as known now. Asks another player when it's time to; the
-- answer arrives later as CHAT_MSG_ADDON and makes the button decide again.
-- @param unit string unit token
-- @return string|nil Blessing key
function Prefs.Get(unit)
    local isMe, isPlayer = UnitIsUnit(unit, "player"), UnitIsPlayer(unit)
    if IsSecret(isMe) or IsSecret(isPlayer) then return nil end
    if isMe then return Prefs.GetMine() end
    if not isPlayer then return nil end
    local name, realm = UnitName(unit)
    if IsSecret(name) or IsSecret(realm) then return nil end
    local full = FullName(name, realm)
    if not full then return nil end
    local now = GetTime()
    if now >= (askAfter[full] or 0) then
        askAfter[full] = now + (Send("Q", "WHISPER", full) and ASK_AGAIN or RETRY_AFTER)
    end
    return prefs[full] or nil
end

--- Handles CHAT_MSG_ADDON: answers questions and stores other players' preferences.
-- A sender can only set their own preference, and anything unexpected is ignored.
function Prefs.OnMessage(prefix, text, sender)
    if IsSecret(prefix) or IsSecret(text) or IsSecret(sender) or prefix ~= PREFIX then return end
    sender = FullName(sender)
    if text == "Q" then
        Send(MyAnswer(), "WHISPER", sender)
        return
    end
    local key = text:match("^P:(%u+)$")
    if not ns.isPaladin or not key or not (key == "NONE" or ns.Decide.LABEL[key]) then return end
    local value = key ~= "NONE" and key or false
    if prefs[sender] ~= value then
        prefs[sender] = value
        ns.Button.RequestRefresh()
    end
end
