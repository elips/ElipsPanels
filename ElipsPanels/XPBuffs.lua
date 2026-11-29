local _, ns = ...

------------------------------------------------------------------------------
-- XP buffs: the food and camp reminders while leveling
------------------------------------------------------------------------------
-- On WoW Forever, cooked food's Well Fed buff gives 5% more XP from kills,
-- and a camp's Camp Benefits buff carries the camp's bonuses for an hour.
-- While you level (under the level cap), two rows on the Leveling panel say
-- how long each has left, or "Eat!" / "Camp!" in red when it's not on you
-- (each row can be unticked on the Leveling tab); and a notice in the middle of the screen says so when one runs out, and
-- again every few minutes while it's missing (a setting). No notice in a
-- fight, while resting (an inn or a city), in a dungeon or raid (Forever's
-- dungeons pay their XP through quests), on a flight or while dead.
-- Buffs are read out of combat (the game hides them in a fight); in a fight
-- the time left keeps counting down from what was last read.
-- Any Well Fed counts (the game doesn't say which ones carry the XP: most
-- cooked food does).

local FOOD_NAMES = { ["Well Fed"] = true }
-- Well Fed's spell IDs on Forever (in case its name ever reads differently).
local FOOD_IDS = {}
for _, id in ipairs({ 19705, 19706, 19708, 19709, 19710, 19711, 24799, 24870, 25694, 25941, 1225778, 1225779, 1225780,
    1225782, 1248406, 1248420, 1248421, 1248422, 1248688, 1249519, 1249520, 1249521, 1249523, 1249907, 1249926, 1249927,
    1283082, 1294007, 1302064, 1319310 }) do
    FOOD_IDS[id] = true
end
local CAMP_NAMES = { ["Camp Benefits"] = true }
local CAMP_IDS = { [1229741] = true }

local START_GRACE = 15      -- seconds after logging in before the first notice
local SOON = 60             -- a buff with less than this left shows its seconds

local GREEN, ORANGE, RED = { 0.55, 0.9, 0.45 }, { 1, 0.62, 0.2 }, { 1, 0.3, 0.25 }

local KINDS = {
    food = { names = FOOD_NAMES, ids = FOOD_IDS, label = "Food XP", missing = "Eat!",
        notice = "No Well Fed: eat your XP food (5% more XP from kills)" },
    camp = { names = CAMP_NAMES, ids = CAMP_IDS, label = "Camp", missing = "Camp!",
        notice = "No Camp Benefits: stop at a campfire and sit a minute" },
}

-- For each kind: until = when it runs out (GetTime terms; math.huge for one
-- with no end), false = not on you, nil = not read yet.
local state = { food = nil, camp = nil, reads = 0, hidden = 0, notices = 0, lastNotice = {}, names = {} }
local loginAt = 0

local function Settings()
    local db = ns.db
    if type(db.xpbuffs) ~= "table" then
        db.xpbuffs = {}
    end
    return db.xpbuffs
end
ns.XPBuffSettings = Settings

local function Now()
    return GetTime()
end

local function Call(name, ...)
    local fn = rawget(_G, name)
    if not fn then
        return nil
    end
    local ok, a, b = pcall(fn, ...)
    if ok then
        return a, b
    end
    return nil
end

local function InFight()
    return ns.Bool(Call("InCombatLockdown"), true) or ns.Bool(Call("UnitAffectingCombat", "player"), true)
end

-- The player's buffs, read now (out of combat): sets each kind's time.
local function Scan()
    if InFight() then
        return false
    end
    local found = { food = false, camp = false }
    local auras = rawget(_G, "C_UnitAuras")
    local get = auras and auras.GetAuraDataByIndex
    local now = Now()
    for index = 1, 40 do
        local name, id, expires
        if get then
            local ok, aura = pcall(get, "player", index, "HELPFUL")
            if not ok then
                state.hidden = state.hidden + 1
                return false
            end
            if type(aura) ~= "table" then
                break
            end
            name, id, expires = aura.name, aura.spellId, aura.expirationTime
        else
            local values = { pcall(UnitBuff, "player", index) }
            if not values[1] or values[2] == nil then
                break
            end
            name, expires, id = values[2], values[7], values[11]
        end
        if ns.IsSecret(name) or ns.IsSecret(id) or ns.IsSecret(expires) then
            state.hidden = state.hidden + 1
            return false
        end
        for key, kind in pairs(KINDS) do
            if (name and kind.names[name]) or (id and kind.ids[id]) then
                local untilAt = (type(expires) == "number" and expires > 0) and expires or math.huge
                if not found[key] or untilAt > found[key] then
                    found[key] = untilAt
                    state.names[key] = string.format("%s (%s)", tostring(name), tostring(id))
                end
            end
        end
    end
    state.reads = state.reads + 1
    for key in pairs(KINDS) do
        local was = state[key]
        state[key] = found[key]
        -- It just ran out (or came off): the notice may say so at once.
        if was and not found[key] then
            state.lastNotice[key] = nil
        end
    end
    state.readAt = now
    return true
end
ns.XPBuffScan = Scan

-- Seconds left on a kind: a number, math.huge, false (not on you), or nil (not read).
local function Left(key)
    local untilAt = state[key]
    if untilAt == nil or untilAt == false then
        return untilAt
    end
    if untilAt == math.huge then
        return math.huge
    end
    local left = untilAt - Now()
    if left <= 0 then
        return false
    end
    return left
end

local function Leveling()
    return not ns.Session.AtLevelCap()
end

-- The Leveling panel's rows: { text, color } for each kind that's switched on.
function ns.XPBuffRows()
    if not Leveling() then
        return {}
    end
    local rows = {}
    for key, kind in pairs(KINDS) do
        do
            local left = Left(key)
            if left == nil then
                rows[key] = "-"
            elseif left == false then
                rows[key] = { kind.missing, RED }
            elseif left == math.huge then
                rows[key] = { "on", GREEN }
            elseif left < SOON then
                rows[key] = { string.format("%ds", left), ORANGE }
            elseif left < 3600 then
                rows[key] = { string.format("%dm", math.ceil(left / 60)), left < 180 and ORANGE or GREEN }
            else
                rows[key] = { string.format("%dh %02dm", math.floor(left / 3600), math.floor(left / 60) % 60), GREEN }
            end
        end
    end
    return rows
end

-- Why no notice now (nil: it may show).
local function Quiet()
    if not Leveling() then
        return "at the level cap"
    end
    if InFight() then
        return "in a fight"
    end
    if ns.Bool(Call("IsResting"), false) then
        return "resting (an inn or a city)"
    end
    local inside, kind = Call("IsInInstance")
    if ns.Bool(inside, false) and (kind == "party" or kind == "raid") then
        return "in a dungeon or raid"
    end
    if ns.Bool(Call("UnitOnTaxi", "player"), false) then
        return "on a flight"
    end
    if ns.Bool(Call("UnitIsDeadOrGhost", "player"), false) then
        return "dead"
    end
    if ns.PanelsHidden and ns.PanelsHidden() then
        return "in a battleground"
    end
    if Now() - loginAt < START_GRACE then
        return "just logged in"
    end
    return nil
end

local function Notice(text)
    local notice, frame = rawget(_G, "RaidNotice_AddMessage"), rawget(_G, "RaidWarningFrame")
    if notice and frame then
        pcall(notice, frame, text, { r = 1, g = 0.82, b = 0.3 })
    end
    state.notices = state.notices + 1
    state.lastText = text
end

local function Remind()
    local settings = Settings()
    if settings.notice == false then
        state.quiet = "notices off"
        return
    end
    local why = Quiet()
    state.quiet = why or "may show"
    if why then
        return
    end
    local every = (tonumber(settings.every) or 5) * 60
    local now = Now()
    for key, kind in pairs(KINDS) do
        if settings[key] ~= false and Left(key) == false then
            local last = state.lastNotice[key]
            if not last or (every > 0 and now - last >= every) then
                state.lastNotice[key] = now
                Notice(kind.notice)
            end
        end
    end
end
ns.XPBuffRemind = Remind

ns.Hook("INIT", function()
    Settings()
    loginAt = Now()
    ns.On("UNIT_AURA", function(unit)
        if unit == "player" and Scan() then
            ns.UpdateLeveling()
        end
    end)
    ns.On("PLAYER_REGEN_ENABLED", function()
        Scan()
        ns.UpdateLeveling()
    end)
    ns.On("PLAYER_ENTERING_WORLD", function()
        Scan()
    end)
    -- Every 5 seconds: the notices.
    local clock = CreateFrame("Frame")
    clock.since = 0
    clock:SetScript("OnUpdate", function(self, elapsed)
        self.since = self.since + elapsed
        if self.since >= 5 then
            self.since = 0
            if not state.readAt then
                Scan()
            end
            Remind()
        end
    end)
end)

ns.statusParts[#ns.statusParts + 1] = function()
    local settings = Settings()
    local function Show(key)
        local left = Left(key)
        if left == nil then return "not read yet" end
        if left == false then return "not on you" end
        if left == math.huge then return "on (no end) " .. tostring(state.names[key]) end
        return string.format("%dm left %s", math.ceil(left / 60), tostring(state.names[key]))
    end
    return string.format("XP buffs: food %s%s | camp %s%s | notices %s, every %s min (%d shown; now: %s) | reads %d, hidden %d",
        Show("food"), settings.food == false and " (no notice)" or "", Show("camp"), settings.camp == false and " (no notice)" or "",
        settings.notice == false and "off" or "on", tostring(settings.every or 5), state.notices, tostring(state.quiet or "-"),
        state.reads, state.hidden)
end

ns.XPBuffInternals = { State = state, Left = Left, Quiet = Quiet, KINDS = KINDS,
    SetLogin = function(at) loginAt = at end }
