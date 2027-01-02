-- Checklist.lua
-- The boss checklist: a panel for the minute before a pull.
--
--   the next boss, what kind of creature it is and the terrain it stands in
--   the consumables you still have to use, or carry none of
--   the trinkets your rules want for it
--   items of your own for that boss (a resistance potion, say): drop one on
--     the panel
--   your own note for that boss
--
-- In raids only to start with, and never in a fight: your buffs can't be read
-- in one, and there's nothing left to prepare.
--
-- Where it comes from: the boss, the terrain and the trinkets from
-- TrinketSwapper (its rules, its list of bosses); the consumables from
-- your class HUD's sets (ArchDruid, WarLord). Without one it looks for a
-- flask and food only;
-- without TrinketSwapper there are no bosses or trinkets, and one note.
--
-- Click the boss's name to pick another: in the raid that becomes the next
-- one, elsewhere it's only a look at it. /ep checklist shows it anywhere.

local _, ns = ...
local K, W = ns.K, ns.W

local WIDTH = 264
local PAD = 9
local TOP_HEIGHT = 40         -- the boss's name, the line under it and the rule
local ROW, ICON = 17, 14
local EVERY = 2               -- seconds between looks while it shows
local DEFAULT_SPOT = { "LEFT", "LEFT", 24, 60 }
local UNKNOWN_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"
local LABEL, DIM = { 0.90, 0.87, 0.80 }, { 0.58, 0.55, 0.50 }
local GREEN, GOLD, AMBER, RED = { 0.45, 0.90, 0.40 }, { 1.00, 0.82, 0.25 }, { 1.00, 0.62, 0.15 }, { 1.00, 0.30, 0.24 }

local panel, noteWindow
local rows = {}
local peek                    -- /ep checklist: true shows it anywhere, false puts it away
local looking                 -- the boss looked at outside a raid
local status = { now = "not shown yet" }

local function Settings()
    local db = ns.db
    db.checklist = type(db.checklist) == "table" and db.checklist or {}
    local settings = db.checklist
    settings.chars = type(settings.chars) == "table" and settings.chars or {}
    return settings
end
ns.ChecklistSettings = Settings

-- This character's notes and items, by boss (0: no boss).
local function Mine()
    local get = rawget(_G, "UnitGUID")
    local ok, id = pcall(get or error, "player")
    id = ok and ns.Str(id) or "?"
    local chars = Settings().chars
    chars[id] = type(chars[id]) == "table" and chars[id] or {}
    local mine = chars[id]
    mine.notes = mine.notes or {}
    mine.items = mine.items or {}
    return mine
end

local function Swapper()
    local api = rawget(_G, "TrinketSwapperAPI")
    return type(api) == "table" and api or nil
end

-- The class HUD with a list of consumables (each only speaks up on a
-- character of its class).
local function HUD()
    for _, name in ipairs({ "ArchDruidAPI", "WarLordAPI" }) do
        local api = rawget(_G, name)
        if type(api) == "table" and type(api.Consumes) == "function" then
            return api
        end
    end
    return nil
end

-- The boss it's about, and whether that's really the next one.
local function Boss()
    local api = Swapper()
    if not api then
        return nil, false
    end
    local ok, boss = pcall(api.NextBoss)
    if ok and boss then
        return boss, true
    end
    return looking and api.Boss(looking) or nil, false
end

------------------------------------------------------------------------------
-- The rows
------------------------------------------------------------------------------

local function Clock(seconds)
    seconds = math.max(0, math.floor(seconds + 0.5))
    return string.format("%d:%02d", math.floor(seconds / 60), seconds % 60)
end

local function ItemCount(itemID)
    local get = C_Item and C_Item.GetItemCount or rawget(_G, "GetItemCount")
    local ok, count = pcall(get or error, itemID)
    return ok and ns.Num(count) or 0
end

local function ItemIcon(itemID)
    local ok, icon = pcall(C_Item and C_Item.GetItemIconByID or error, itemID)
    return ok and icon or nil
end

-- A flask and food, by their buffs: for a class with no list of consumables.
local function Basics()
    local auras = rawget(_G, "C_UnitAuras")
    if not (auras and auras.GetAuraDataByIndex) then
        return nil
    end
    local found = {}
    for index = 1, 80 do
        local ok, data = pcall(auras.GetAuraDataByIndex, "player", index, "HELPFUL")
        if not ok or ns.IsSecret(data) then
            return nil
        end
        if data == nil then
            break
        end
        local name, till = ns.Str(data.name), ns.Num(data.expirationTime)
        local key = name and (name == "Well Fed" and "food" or name:find("^Flask of") and "flask" or name == "Supreme Power" and "flask"
            or name == "Distilled Wisdom" and "flask") or nil
        if key then
            found[key] = { icon = data.icon, left = till and till > 0 and (till - GetTime()) or nil }
        end
    end
    local list = {}
    for _, one in ipairs({ { "flask", "Flask", "Interface\\Icons\\INV_Potion_62" }, { "food", "Food", "Interface\\Icons\\INV_Misc_Food_15" } }) do
        local up = found[one[1]]
        local soon = up and up.left and up.left < 120
        list[#list + 1] = { name = one[2], icon = up and up.icon or one[3], state = up and (soon and "soon" or "ready") or "missing",
            left = up and up.left or nil }
    end
    return list
end

local STATE_ORDER = { "have", "missing", "soon", "none", "ready" }
local function Consumables(into)
    local list
    local hud = HUD()
    if hud then
        local ok, got = pcall(hud.Consumes)
        list = ok and got or nil
    else
        list = Basics()
    end
    if not list then
        return 0
    end
    local ready, showReady = 0, Settings().ready == true
    for _, state in ipairs(STATE_ORDER) do
        for _, one in ipairs(list) do
            if one.state == state then
                local value, color
                if state == "ready" then
                    ready = ready + 1
                    value, color = one.kind == "carry" and ("x" .. one.count) or "OK", GREEN
                elseif state == "have" then
                    value, color = "use it (" .. one.count .. ")", GOLD
                elseif state == "soon" then
                    value, color = Clock(one.left or 0) .. " left", AMBER
                else
                    value, color = state == "missing" and "NO" or "none left", RED
                end
                if state ~= "ready" or showReady then
                    into[#into + 1] = { icon = one.icon, name = one.name, value = value, color = color, itemID = one.item }
                end
            end
        end
    end
    return ready, #list
end

local TRINKET = { on = { "OK", GREEN }, bags = { "put it on", GOLD }, away = { "not with you", RED } }
local function Trinkets(into, boss, isNext)
    local api = Swapper()
    if not api then
        return
    end
    local ok, list = pcall(api.Trinkets, boss and not isNext and boss.id or nil)
    for _, one in ipairs(ok and list or {}) do
        local say = TRINKET[one.state]
        local name = one.name:match("%[(.-)%]") or one.name
        into[#into + 1] = { icon = one.icon, name = name, value = say[1], color = say[2], itemID = one.itemID,
            tip = "For: " .. one.why .. (one.state == "bags" and (isNext or not boss) and ". Click to put it on." or "."),
            click = one.state == "bags" and (isNext or not boss) and api.Swap or nil }
    end
end

local function Extras(into, id)
    for index, itemID in ipairs(Mine().items[id] or {}) do
        local count = ItemCount(itemID)
        local ok, name = pcall(C_Item and C_Item.GetItemNameByID or error, itemID)
        into[#into + 1] = { icon = ItemIcon(itemID), name = ok and ns.Str(name) or ("Item " .. itemID), itemID = itemID,
            value = count > 0 and ("x" .. count) or "none", color = count > 0 and GREEN or RED,
            tip = "Yours, for this boss. Right-click to take it off.", extra = index }
    end
end

local function Word(text)
    return text:sub(1, 1):upper() .. text:sub(2)
end

-- "Dragonkin . Forest . Mountain"
local function About(boss)
    if not boss then
        return Swapper() and "" or "Bosses need the TrinketSwapper addon"
    end
    local words = {}
    for _, list in ipairs({ boss.types, boss.kinds, boss.terrain }) do
        for _, word in ipairs(list) do
            words[#words + 1] = Word(word)
        end
    end
    return table.concat(words, " |cff6a655c\194\183|r ")
end

------------------------------------------------------------------------------
-- Picking a boss, items and notes
------------------------------------------------------------------------------

local function BossMenu(owner)
    local api, menu = Swapper(), rawget(_G, "MenuUtil")
    if not api or type(menu) ~= "table" or type(menu.CreateContextMenu) ~= "function" then
        return
    end
    local boss, isNext = Boss()
    menu.CreateContextMenu(owner, function(_, root)
        local function List(under, raid)
            for _, one in ipairs(raid.bosses) do
                under:CreateRadio(api.Dead(one.id) and isNext and ("|cff777777" .. one.name .. " (dead)|r") or one.name,
                    function() return (Boss()) == one end,
                    function()
                        if not api.PickBoss(one.id) then
                            looking = one.id
                        end
                        ns.UpdateChecklist()
                    end)
            end
        end
        if isNext then
            root:CreateTitle("Next boss")
            List(root, boss.raid)
        else
            root:CreateTitle("Look at a boss")
            for _, raid in ipairs(api.Raids()) do
                List(root:CreateButton(raid.name), raid)
            end
            if boss then
                root:CreateButton("None", function() looking = nil ns.UpdateChecklist() end)
            end
        end
    end)
end

-- An item held on the mouse, dropped on the panel: on the list for this boss.
local function Drop()
    local kind, itemID = GetCursorInfo()
    itemID = ns.Str(kind) == "item" and ns.Num(itemID) or nil
    if not itemID then
        return false
    end
    ClearCursor()
    local id = panel.bossID
    local items = Mine().items
    items[id] = items[id] or {}
    for _, have in ipairs(items[id]) do
        if have == itemID then
            return true
        end
    end
    table.insert(items[id], itemID)
    ns.UpdateChecklist()
    return true
end

local function EditNote()
    if not noteWindow then
        noteWindow = W.Window("ElipsPanelsCheckNote", "Note", 420, 112)
        local box = W.TextBox(noteWindow, "ElipsPanelsCheckNoteBox", "Nature potion 2 min before, then...", 388)
        box:SetPoint("TOPLEFT", 16, -44)
        box:SetMaxLetters(300)
        local function Save()
            local text = (box:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
            Mine().notes[noteWindow.bossID] = text ~= "" and text or nil
            noteWindow:Hide()
            ns.UpdateChecklist()
        end
        box:SetScript("OnEnterPressed", Save)
        box:SetScript("OnEscapePressed", function() noteWindow:Hide() end)
        noteWindow.box = box
        local save = W.Button(noteWindow, "Save", 80, Save)
        save:SetPoint("TOPLEFT", 16, -76)
    end
    local boss = Boss()
    noteWindow.bossID = panel.bossID
    noteWindow.heading:SetText(boss and ("Note for " .. boss.name) or "Note")
    noteWindow.box:SetText(Mine().notes[panel.bossID] or "")
    noteWindow:Show()
    noteWindow.box:SetFocus()
end

------------------------------------------------------------------------------
-- The panel
------------------------------------------------------------------------------

local function HideTip()
    GameTooltip:Hide()
end

local function RowEnter(row)
    local entry = row.entry
    if not entry then
        return
    end
    GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
    local set = entry.itemID and GameTooltip.SetItemByID and pcall(GameTooltip.SetItemByID, GameTooltip, entry.itemID)
    if not set then
        GameTooltip:SetText(entry.name, 1, 1, 1)
    end
    if entry.tip then
        GameTooltip:AddLine(entry.tip, 0.6, 0.85, 1, true)
    end
    GameTooltip:Show()
end

local function RowClick(row, button)
    local entry = row.entry
    if Drop() or not entry then
        return
    end
    if button == "RightButton" and entry.extra then
        table.remove(Mine().items[panel.bossID], entry.extra)
        HideTip()
        ns.UpdateChecklist()
    elseif button == "LeftButton" and entry.click then
        entry.click()
    end
end

local function Row(index)
    local row = rows[index]
    if row then
        return row
    end
    row = CreateFrame("Button", nil, panel)
    row:SetSize(WIDTH - 2 * PAD + 6, ROW)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(ICON, ICON)
    row.icon:SetPoint("LEFT", 3, 0)
    row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    row.value = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.value:SetPoint("RIGHT", -3, 0)
    row.value:SetJustifyH("RIGHT")
    row.label = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.label:SetPoint("LEFT", row.icon, "RIGHT", 5, 0)
    row.label:SetPoint("RIGHT", row.value, "LEFT", -6, 0)
    row.label:SetJustifyH("LEFT")
    row.label:SetWordWrap(false)
    row.label:SetTextColor(LABEL[1], LABEL[2], LABEL[3])
    local lit = row:CreateTexture(nil, "HIGHLIGHT")
    lit:SetAllPoints()
    lit:SetColorTexture(1, 0.82, 0.3, 0.10)
    row:SetScript("OnEnter", RowEnter)
    row:SetScript("OnLeave", HideTip)
    row:SetScript("OnClick", RowClick)
    row:SetScript("OnReceiveDrag", Drop)
    rows[index] = row
    return row
end

local function Create()
    panel = CreateFrame("Frame", "ElipsPanelsChecklist", UIParent)
    panel:SetSize(WIDTH, 100)
    panel:SetFrameStrata("MEDIUM")
    panel:SetClampedToScreen(true)
    panel:EnableMouse(true)
    panel:SetScript("OnReceiveDrag", Drop)
    panel:SetScript("OnMouseUp", Drop)
    panel.bossID = 0
    W.PanelBackdrop(panel, 0.9)
    W.ThemePanel(panel)
    local name = CreateFrame("Button", nil, panel)
    name:SetPoint("TOPLEFT", PAD, -5)
    name:SetSize(WIDTH - 2 * PAD - 18, 17)
    name.text = name:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    name.text:SetAllPoints()
    name.text:SetJustifyH("LEFT")
    name.text:SetWordWrap(false)
    name:SetScript("OnClick", BossMenu)
    name:SetScript("OnEnter", function(self)
        name.text:SetTextColor(1, 1, 1)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText(Swapper() and "Click to pick the boss" or "Install TrinketSwapper to pick a boss", 1, 1, 1)
        GameTooltip:Show()
    end)
    name:SetScript("OnLeave", function()
        name.text:SetTextColor(W.GOLD[1], W.GOLD[2], W.GOLD[3])
        HideTip()
    end)
    name.text:SetTextColor(W.GOLD[1], W.GOLD[2], W.GOLD[3])
    panel.name = name
    local close = CreateFrame("Button", nil, panel)
    close:SetSize(16, 16)
    close:SetPoint("TOPRIGHT", -5, -5)
    K.AccentFill(K.RoundedFill(close, 5, "HIGHLIGHT"), 0.22)
    local cross = close:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    cross:SetPoint("CENTER", 0, 1)
    cross:SetText("x")
    close:SetScript("OnClick", function()
        peek = false
        ns.UpdateChecklist()
        ns.Print("checklist put away until you next go in somewhere. /ep checklist brings it back.")
    end)
    panel.about = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.about:SetPoint("TOPLEFT", PAD, -23)
    panel.about:SetWidth(WIDTH - 2 * PAD)
    panel.about:SetJustifyH("LEFT")
    panel.about:SetWordWrap(false)
    panel.about:SetTextColor(LABEL[1], LABEL[2], LABEL[3])
    local line = panel:CreateTexture(nil, "ARTWORK")
    line:SetHeight(1)
    line:SetPoint("TOPLEFT", PAD - 1, -TOP_HEIGHT + 1)
    line:SetPoint("TOPRIGHT", -PAD + 1, -TOP_HEIGHT + 1)
    W.AccentLine(line, W.NATURE)
    panel.ready = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.ready:SetJustifyH("LEFT")
    local note = CreateFrame("Button", nil, panel)
    note.text = note:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    note.text:SetPoint("TOPLEFT")
    note.text:SetWidth(WIDTH - 2 * PAD)
    note.text:SetJustifyH("LEFT")
    note:SetScript("OnClick", function()
        if not Drop() then
            EditNote()
        end
    end)
    note:SetScript("OnReceiveDrag", Drop)
    note:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:SetText("Click to write a note for this boss", 1, 1, 1)
        GameTooltip:AddLine("Drop an item from your bags on the panel to have it checked for this boss too.", 0.7, 0.7, 0.7, true)
        GameTooltip:Show()
    end)
    note:SetScript("OnLeave", HideTip)
    panel.note = note
    panel.since = 0
    panel:SetScript("OnUpdate", function(self, elapsed)
        self.since = self.since + elapsed
        if self.since >= EVERY then
            ns.UpdateChecklist()
        end
    end)
    W.PlacePanel(panel, Settings().pos, DEFAULT_SPOT)
    panel:Hide()
end

-- Should it be up? And why not.
local function Wanted()
    local settings = Settings()
    if ns.inCombat then
        return false, "put away for the fight"
    elseif ns.PanelsHidden() then
        return false, "hidden in a battleground"
    elseif peek ~= nil then
        return peek, "closed"
    elseif settings.show == false then
        return false, "off"
    end
    local ok, inside, kind = pcall(IsInInstance)
    kind = ok and inside and ns.Str(kind) or nil
    if settings.where == "always" or kind == "raid" or (settings.where == "instance" and kind == "party") then
        return true
    end
    return false, "not in a raid"
end

function ns.UpdateChecklist()
    if not panel then
        return
    end
    panel.since = 0
    local wanted, why = Wanted()
    status.now = wanted and "shown" or why
    if not wanted then
        panel:Hide()
        return
    end
    local boss, isNext = Boss()
    panel.bossID = boss and boss.id or 0
    panel.name.text:SetText(boss and boss.name or "Checklist")
    panel.about:SetText(About(boss))
    local list = {}
    local ready, all = Consumables(list)
    local after = #list                  -- the "ready" line goes under the consumables
    Trinkets(list, boss, isNext)
    Extras(list, panel.bossID)
    local y = -TOP_HEIGHT - 4
    local function Ready()
        if all and all > 0 and Settings().ready ~= true then
            panel.ready:ClearAllPoints()
            panel.ready:SetPoint("TOPLEFT", PAD, y - 3)
            panel.ready:SetText(ready == all and "All your consumables are ready" or (ready .. " of " .. all .. " consumables ready"))
            local color = ready == all and GREEN or DIM
            panel.ready:SetTextColor(color[1], color[2], color[3])
            panel.ready:Show()
            y = y - ROW
        else
            panel.ready:Hide()
        end
    end
    if after == 0 then
        Ready()
    end
    for index, entry in ipairs(list) do
        local row = Row(index)
        row.entry = entry
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", PAD - 3, y)
        row.icon:SetTexture(entry.icon or UNKNOWN_ICON)
        row.label:SetText(entry.name)
        row.value:SetText(entry.value)
        row.value:SetTextColor(entry.color[1], entry.color[2], entry.color[3])
        row:Show()
        y = y - ROW
        if index == after then
            Ready()
        end
    end
    for index = #list + 1, #rows do
        rows[index].entry = nil
        rows[index]:Hide()
    end
    y = y - 4
    local text = Mine().notes[panel.bossID]
    panel.note.text:SetText(text or "Click to add a note")
    local color = text and LABEL or DIM
    panel.note.text:SetTextColor(color[1], color[2], color[3])
    panel.note:ClearAllPoints()
    panel.note:SetPoint("TOPLEFT", PAD, y)
    local height = math.max(12, ns.Num(panel.note.text:GetStringHeight()) or 12)
    panel.note:SetSize(WIDTH - 2 * PAD, height)
    y = y - height - 8
    panel:SetHeight(-y)
    panel:Show()
end

local soon = false
local function Soon()
    if soon or not panel then
        return
    end
    soon = true
    C_Timer.After(0.4, function()
        soon = false
        ns.UpdateChecklist()
    end)
end

ns.Hook("INIT", function()
    Create()
    ns.RegisterMover({
        key = "checklist", label = "Boss checklist", width = WIDTH, height = 150, default = DEFAULT_SPOT,
        get = function() return Settings().pos end,
        set = function(pos)
            Settings().pos = pos
            W.PlacePanel(panel, pos, DEFAULT_SPOT)
        end,
    })
    ns.On("PLAYER_ENTERING_WORLD", function()
        peek = nil
        Soon()
    end)
    for _, event in ipairs({ "BAG_UPDATE_DELAYED", "PLAYER_EQUIPMENT_CHANGED", "ZONE_CHANGED_NEW_AREA", "ENCOUNTER_END" }) do
        ns.On(event, Soon)
    end
    ns.On("UNIT_AURA", function(unit)
        if panel:IsShown() and ns.Str(unit) == "player" then
            Soon()
        end
    end)
    ns.Hook("BATTLEGROUND", function() ns.UpdateChecklist() end)
end)
ns.Hook("COMBAT", function(now)
    if now then
        ns.UpdateChecklist()
        if noteWindow then
            noteWindow:Hide()
        end
    else
        Soon()
    end
end)

-- /ep checklist: up now, wherever you are; again puts it away.
ns.commands.checklist = function()
    if ns.inCombat then
        ns.Print("the checklist is for before the fight; it comes back after it.")
        return
    end
    peek = not panel:IsShown()
    ns.UpdateChecklist()
end
ns.commands.check = ns.commands.checklist

ns.statusParts[#ns.statusParts + 1] = function()
    local boss, isNext = Boss()
    return string.format("Boss checklist: %s | now: %s | boss: %s%s | TrinketSwapper: %s, class HUD's consumables: %s",
        Settings().show == false and "off" or "on", tostring(status.now), boss and boss.name or "none",
        boss and not isNext and " (just looking)" or "", Swapper() and "found" or "not found", HUD() and "found" or "not found")
end

ns.ChecklistInternals = { Panel = function() return panel end, Rows = rows, Note = function() return noteWindow end }
