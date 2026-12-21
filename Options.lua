-- Options.lua - the Settings > AddOns panel and the /hbb slash command.

local _, ns = ...

local Options = {}
ns.Options = Options

-- Settings category, set by Options.Init(); used by /hbb to open the panel.
local category

--- Adds a labelled slider bound to ns.db[key].
local function AddSlider(parent, anchor, key, label, minV, maxV, step, toText)
    local title = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    title:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -20)

    local slider = CreateFrame("Frame", nil, parent, "MinimalSliderWithSteppersTemplate")
    slider:SetSize(250, 20)
    slider:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
    slider:Init(ns.db[key] / step, minV / step, maxV / step, (maxV - minV) / step)

    local function Show(v)
        title:SetText(label .. ": " .. toText(v))
    end
    Show(ns.db[key])
    slider:RegisterCallback(MinimalSliderWithSteppersMixin.Event.OnValueChanged, function(_, value)
        ns.db[key] = math.floor(value + 0.5) * step
        Show(ns.db[key])
        ns.Button.RequestRefresh()
    end)
    return slider
end

--- Adds the "Disable in-combat Blessings" checkbox, saved in ns.db.disableInCombat.
-- @return CheckButton
local function AddCombatCheck(parent, anchor)
    local check = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    check:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", -4, -16)
    check.text:SetText("Disable in-combat Blessings")
    check:SetHitRectInsets(0, -check.text:GetStringWidth() - 4, 0, 0) -- the label reacts too
    check:SetChecked(ns.db.disableInCombat)
    check:HookScript("OnClick", function(self)
        ns.db.disableInCombat = self:GetChecked() and true or false
        ns.Button.RequestRefresh() -- in combat, this waits until combat ends
    end)
    check:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Disables BestowBlessing from defaulting to Blessing of Kings in Combat due to WoW "
            .. "'secure code' restrictions", nil, nil, nil, nil, true)
        GameTooltip:Show()
    end)
    check:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return check
end

--- "icon Blessing of Kings", for the preference dropdown.
local function BlessingText(key)
    local id = ns.Spells.RANKS[key][1].id
    local icon = C_Spell.GetSpellTexture(id)
    local name = C_Spell.GetSpellName(id) or "Blessing of " .. key:sub(1, 1) .. key:sub(2):lower()
    return (icon and string.format("|T%s:18:18:0:0:64:64:5:59:5:59|t ", icon) or "") .. name
end

--- Adds the "Preferred Blessing" section (every class).
local function AddPreference(panel, anchor, x, y)
    local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    title:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", x, y)
    title:SetText("My preferred blessing")

    local note = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    note:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -6)
    note:SetWidth(560)
    note:SetJustifyH("LEFT")
    note:SetText("Paladins who use BestowBlessing will cast this on you when they can. "
        .. "With no preference, their addon chooses for you.")

    local dropdown = CreateFrame("DropdownButton", nil, panel, "WowStyle1DropdownTemplate")
    dropdown:SetPoint("TOPLEFT", note, "BOTTOMLEFT", 0, -10)
    dropdown:SetWidth(250)
    dropdown:SetupMenu(function(_, root)
        local function IsSelected(key) return (ns.Prefs.GetMine() or "NONE") == key end
        local function Select(key) ns.Prefs.SetMine(key ~= "NONE" and key or nil) end
        root:CreateRadio("No preference", IsSelected, Select, "NONE")
        for _, key in ipairs({ ns.Decide.MIGHT, ns.Decide.WISDOM, ns.Decide.KINGS }) do
            root:CreateRadio(BlessingText(key), IsSelected, Select, key)
        end
    end)
end

--- Registers the panel under Settings > AddOns.
local function Register(panel)
    category = Settings.RegisterCanvasLayoutCategory(panel, "BestowBlessing")
    Settings.RegisterAddOnCategory(category)
end

--- Builds the canvas panel. Other classes only get the preference, as the rest is for casting.
function Options.Init()
    local panel = CreateFrame("Frame")

    local header = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    header:SetPoint("TOPLEFT", 16, -16)
    header:SetText("BestowBlessing")

    if not ns.isPaladin then
        AddPreference(panel, header, 0, -16)
        Register(panel)
        return
    end

    local desc = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    desc:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -8)
    desc:SetWidth(560)
    desc:SetJustifyH("LEFT")
    desc:SetText("One button intelligent Blessing based on configurable settings and class defaults. "
        .. "Bestow Blessing respects Self Cast and Focus Cast keys (if configured).")

    local add = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    add:SetSize(180, 26)
    add:SetPoint("TOPLEFT", desc, "BOTTOMLEFT", 0, -16)
    add:SetText("Add Hotbar Button")
    add:SetScript("OnClick", ns.Hotbar.AddButton)

    local minutes = function(v) return string.format("%d min", v / 60) end
    local levels = function(v) return string.format("%d levels", v) end
    local s1 = AddSlider(panel, add, "threshold", "Skip a Blessing another Paladin cast with more than",
        5 * 60, 55 * 60, 60, minutes)
    local s2 = AddSlider(panel, s1, "upGap", "Prefer Kings when the target is above you by", 1, 30, 1, levels)
    local s3 = AddSlider(panel, s2, "downGap", "Prefer Might/Wisdom when target is below you by", 1, 30, 1, levels)

    local combat = AddCombatCheck(panel, s3)
    local announce = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    announce:SetPoint("LEFT", combat.text, "RIGHT", 24, 0)
    announce.text:SetText("Show addon logic in chat")
    announce:SetChecked(false) -- not saved: off again after every login or reload
    announce:HookScript("OnClick", function(self) ns.showLogic = self:GetChecked() end)

    local divider = panel:CreateTexture(nil, "ARTWORK")
    divider:SetAtlas("Options_HorizontalDivider")
    divider:SetSize(600, 2)
    divider:SetPoint("TOPLEFT", combat, "BOTTOMLEFT", 4, -14)
    AddPreference(panel, divider, 0, -16)

    Register(panel)
end

SLASH_BESTOWBLESSING1 = "/hbb"
SlashCmdList.BESTOWBLESSING = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if not ns.isPaladin and msg ~= "" then
        print(ns.TAG .. ns.NOT_PALADIN)
    elseif msg == "why" then
        ns.Button.PrintWhy()
    elseif msg == "ranks" then
        ns.Spells.PrintKnown()
    elseif msg == "add" then
        ns.Hotbar.AddButton()
    elseif category then
        Settings.OpenToCategory(category:GetID())
    end
end
