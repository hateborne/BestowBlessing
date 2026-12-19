-- Options.lua - the Settings > AddOns panel and the /hbb slash command.

local addonName, ns = ...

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

--- Builds the canvas panel and registers it under Settings > AddOns.
function Options.Init()
    local panel = CreateFrame("Frame")

    local header = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
    header:SetPoint("TOPLEFT", 16, -16)
    header:SetText("BestowBlessing")

    local desc = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
    desc:SetPoint("TOPLEFT", header, "BOTTOMLEFT", 0, -8)
    desc:SetWidth(560)
    desc:SetJustifyH("LEFT")
    desc:SetText("One button that casts the best of Blessing of Might, Wisdom or Kings on your friendly target. "
        .. "Hold your Self Cast key to bless yourself, or your Focus Cast key to bless your focus "
        .. "(set both under Settings > Gameplay > Combat). "
        .. "It is greyed out when there is no valid unit and red when out of range. "
        .. "The choice updates out of combat; in combat the button casts the last choice.")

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

    local announce = CreateFrame("CheckButton", nil, panel, "UICheckButtonTemplate")
    announce:SetPoint("TOPLEFT", s3, "BOTTOMLEFT", -4, -16)
    announce.text:SetText("Print the reason in chat after each cast")
    announce:SetChecked(ns.db.announce)
    announce:HookScript("OnClick", function(self) ns.db.announce = self:GetChecked() end)

    category = Settings.RegisterCanvasLayoutCategory(panel, "BestowBlessing")
    Settings.RegisterAddOnCategory(category)
end

SLASH_BESTOWBLESSING1 = "/hbb"
SlashCmdList.BESTOWBLESSING = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if not ns.isPaladin then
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
