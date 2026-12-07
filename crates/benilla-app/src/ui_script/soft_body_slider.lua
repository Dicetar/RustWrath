-- RustWrath's chest slider on the character select screen. Our own script, run in the glue VM
-- once its CharacterSelect frame exists (ui_script/soft_body_slider.rs); no part of GlueXML.
--
-- One value per race, kept in a CVar the client saves (rwChestHuman, rwChestNightElf, ...): how
-- much of that race's chest shape every female body of the race takes, 1 the whole of it and 0
-- the stock chest. A body takes it when its model next loads. The slider shows the value of the
-- selected character's race, and hides for a male or an empty roster.

if RustWrathChestSlider or not CharacterSelect then
    return
end

-- The whole of the race's chest shape.
local DEFAULT = "1.00"
-- The playable races, by the ChrRaces file string GetCharacterInfo returns.
local RACES = {
    "Human", "Orc", "Dwarf", "NightElf", "Scourge", "Tauren", "Gnome", "Troll", "BloodElf", "Draenei",
}
local PLAYABLE = {}
-- Registered here for every race, so each has its saved value from the first frame in the world,
-- whichever character was looked at.
for _, name in ipairs(RACES) do
    PLAYABLE[name] = true
    RegisterCVar("rwChest" .. name, DEFAULT)
end

local slider = CreateFrame("Slider", "RustWrathChestSlider", CharacterSelect)
slider:SetOrientation("HORIZONTAL")
slider:SetWidth(180)
slider:SetHeight(17)
slider:SetPoint("BOTTOMLEFT", CharacterSelect, "BOTTOMLEFT", 36, 190)
slider:SetBackdrop({
    bgFile = "Interface\\Buttons\\UI-SliderBar-Background",
    edgeFile = "Interface\\Buttons\\UI-SliderBar-Border",
    tile = true,
    tileSize = 8,
    edgeSize = 8,
    insets = { left = 3, right = 3, top = 6, bottom = 6 },
})
slider:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
slider:SetMinMaxValues(0, 1.6)
slider:SetValueStep(0.05)
slider:EnableMouse(true)
slider:Hide()

-- GlueXML's small font; a VM without GlueXML has none to inherit.
local label = slider:CreateFontString(
    "RustWrathChestSliderText",
    "ARTWORK",
    GlueFontNormalSmall and "GlueFontNormalSmall" or nil
)
label:SetPoint("BOTTOM", slider, "TOP", 0, 2)

-- The race the slider shows, and whether a value is being loaded into it (no write then).
local race
local loading

slider:SetScript("OnValueChanged", function(self, value)
    value = math.floor(value * 20 + 0.5) / 20
    label:SetText(string.format("Chest  %.2f", value))
    if race and not loading then
        SetCVar("rwChest" .. race, string.format("%.2f", value))
    end
end)

-- Show the slider at `name`'s value, or hide it for nil.
function RustWrathSoftBodyRace(name)
    race = name
    if not race then
        slider:Hide()
        return
    end
    loading = true
    slider:SetValue(tonumber(GetCVar("rwChest" .. race)) or tonumber(DEFAULT))
    loading = nil
    slider:Show()
end

-- The selected character's race when she is a playable female. GetCharacterInfo's sixth value is
-- the race's file string; the gender follows the class file name where the client returns one.
local function selected()
    local index = CharacterSelect.selectedIndex
    if not index or index < 1 then
        return nil
    end
    local _, _, _, _, _, file, seventh, eighth = GetCharacterInfo(index)
    local gender = seventh
    if type(seventh) == "string" then
        gender = eighth
    end
    if gender == 1 and file and PLAYABLE[file] then
        return file
    end
    return nil
end

-- Its own frame, since a hidden slider gets no OnUpdate.
local watcher = CreateFrame("Frame", "RustWrathChestWatcher", CharacterSelect)
watcher:SetScript("OnUpdate", function()
    local now = selected()
    if now ~= race then
        RustWrathSoftBodyRace(now)
    end
end)
