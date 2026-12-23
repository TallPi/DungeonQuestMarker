-- Dungeon Quest Marker
-- Puts a small icon in front of dungeon quests, and quests that are part of a
-- dungeon quest chain, wherever quest names show up:
--   * the quest log (the map's quest list), with a tooltip line on hover
--   * Questie's tracker
--   * Questie's tooltips, map icons and Journey (journal)
--
-- Which quests count:
--   Dungeon quest : the quest is tagged Dungeon (Questie's corrected tag, or the
--                   game's own tag without Questie), or its quest log category
--                   is a dungeon.
--   Chain quest   : (needs Questie) a quest before it or after it in its chain
--                   is a dungeon quest.
--   Raid quest    : tagged Raid, or categorised under a raid. Marked with its
--                   own icon; can be turned off.

local ADDON, ns = ...
local MEDIA = "Interface\\AddOns\\" .. ADDON .. "\\Media\\"

local DEFAULTS = {
    log = true,      -- mark the quest log
    questie = true,  -- mark Questie's tracker, tooltips and Journey
    chain = true,    -- mark quests that lead to / follow a dungeon quest
    raid = true,     -- mark raid quests (and their chains)
    pvp = true,      -- mark battleground quests with the PvP icon
}

-- How far to look along a chain. Forward is capped lower because early quests
-- can branch into many follow-ups; backward chains are narrow.
local MAX_FORWARD = 6
local MAX_BACKWARD = 12
local MAX_VISITED = 250

local db

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cffd9a54aDungeon Quest Marker:|r " .. msg)
end

---------------------------------------------------------------------------
-- Icons (inline texture escapes, sized to the text they sit in)
---------------------------------------------------------------------------
local function Icon(file)
    return ("|T%s%s:0|t "):format(MEDIA, file)
end

-- Full colour for the dungeon/raid quest itself, a faded silver version for
-- quests that lead to or follow one.
local ICONS = {
    dungeon      = Icon("Dungeon.png"),
    dungeonChain = Icon("DungeonChain.png"),
    raid         = Icon("Raid.png"),
    raidChain    = Icon("RaidChain.png"),
    pvp          = Icon("Pvp.png"),
    pvpChain     = Icon("PvpChain.png"),
}

-- Used to spot (and not repeat) our own icons in text.
local MARK_PATTERN = "|T" .. MEDIA:gsub("%p", "%%%0")

local function HasMark(text)
    return type(text) == "string" and text:find(MARK_PATTERN) ~= nil
end

---------------------------------------------------------------------------
-- Questie access (all optional and pcall'd)
---------------------------------------------------------------------------
local Q = {} -- Questie modules, filled in once Questie is ready

local function QuestieReady()
    return Q.DB ~= nil and Questie and Questie.started
end

local function LoadQuestie()
    if Q.DB or not QuestieLoader then return end
    local function import(name)
        local ok, mod = pcall(QuestieLoader.ImportModule, QuestieLoader, name)
        return ok and mod or nil
    end
    Q.DB = import("QuestieDB")
    Q.Zone = import("ZoneDB")
    Q.Lib = import("QuestieLib")
    Q.Tracker = import("TrackerData")
end

local function Field(questID, key)
    local ok, v = pcall(Q.DB.QueryQuestSingle, questID, key)
    if ok then return v end
end

-- Quest tag id for Dungeon / Raid, without Questie.
local TAG_DUNGEON = 81
local TAG_RAID = { [62] = true, [88] = true, [89] = true }
local TAG_PVP = 41

-- Questie counts these areas as instances, but they aren't dungeons:
-- battlegrounds get the PvP mark, and the Deeprun Tram isn't marked at all.
local BATTLEGROUNDS = { [2597] = true, [3277] = true, [3358] = true } -- Alterac Valley, Warsong Gulch, Arathi Basin
local NOT_INSTANCES = { [2257] = true } -- Deeprun Tram

local function GameTag(questID)
    local api = (C_QuestLog and C_QuestLog.GetQuestTagInfo) or GetQuestTagInfo
    if not api then return end
    local ok, a = pcall(api, questID)
    if not ok then return end
    if type(a) == "table" then return a.tagID end
    return a
end

---------------------------------------------------------------------------
-- Classifying one quest on its own: "dungeon", "raid" or nil, plus the
-- dungeon's name when known.
---------------------------------------------------------------------------
local ownCache = {}

local function DungeonName(areaID)
    if not (areaID and areaID > 0 and Q.Zone) then return end
    local ok, name = pcall(Q.Zone.GetLocalizedDungeonName, Q.Zone, areaID)
    if ok then return name end
end

local function ClassifyOwn(questID)
    local c = ownCache[questID]
    if c ~= nil then return c.kind, c.where, c.area end
    local kind, where, area

    if QuestieReady() then
        local okD, isDungeon = pcall(Q.DB.IsDungeonQuest, questID)
        local okR, isRaid = pcall(Q.DB.IsRaidQuest, questID)
        local okP, isPvP = pcall(Q.DB.IsPvPQuest, questID)
        local zone = Field(questID, "zoneOrSort")
        local zoneIsInstance = zone and zone > 0 and not NOT_INSTANCES[zone] and not BATTLEGROUNDS[zone]
            and Q.Zone and Q.Zone.IsDungeonZone
            and select(2, pcall(Q.Zone.IsDungeonZone, zone)) == true
        if (zone and BATTLEGROUNDS[zone]) or (okP and isPvP) then
            kind = "pvp"
            if zone and BATTLEGROUNDS[zone] then
                area = zone
                where = DungeonName(zone) or (C_Map.GetAreaInfo and C_Map.GetAreaInfo(zone))
            end
        elseif zone and NOT_INSTANCES[zone] and not (okD and isDungeon) then
            kind = nil
        elseif okR and isRaid then
            kind = "raid"
        elseif (okD and isDungeon) or zoneIsInstance then
            kind = "dungeon"
        end
        if kind and zoneIsInstance then
            -- Alternative areas of a dungeon (wings, etc.) count as the dungeon itself.
            local okP, parent = pcall(Q.Zone.GetParentZoneId, Q.Zone, zone)
            area = (okP and parent and select(2, pcall(Q.Zone.IsDungeonZone, parent)) == true) and parent or zone
            where = DungeonName(area)
        end
    else
        local tag = GameTag(questID)
        if tag == TAG_DUNGEON then kind = "dungeon"
        elseif TAG_RAID[tag] then kind = "raid"
        elseif tag == TAG_PVP then kind = "pvp" end
    end

    ownCache[questID] = { kind = kind or false, where = where, area = area }
    return kind, where, area
end

---------------------------------------------------------------------------
-- Chains (Questie only). Questie stores links backwards (a quest names the
-- quests it needs), so a reverse index is built once, a little per frame.
---------------------------------------------------------------------------
local nextOf = {}      -- [questID] = { follow-up questIDs }
local instanceQuests = {} -- every dungeon and raid quest in Questie's database
local indexState = "none" -- none | building | done

local function AddLink(from, to)
    if not (from and to) or from == to or from <= 0 then return end
    local t = nextOf[from]
    if not t then t = {}; nextOf[from] = t end
    t[#t + 1] = to
end

local function ForEach(list, fn)
    if type(list) == "number" then fn(list)
    elseif type(list) == "table" then
        for _, v in ipairs(list) do
            if type(v) == "table" then ForEach(v, fn) else fn(v) end
        end
    end
end

local function Predecessors(questID, fn)
    ForEach(Field(questID, "preQuestSingle"), fn)
    ForEach(Field(questID, "preQuestGroup"), fn)
    local parent = Field(questID, "parentQuest")
    if parent and parent ~= 0 then fn(parent) end
end

local function Successors(questID, fn)
    local n = Field(questID, "nextQuestInChain")
    if n and n ~= 0 then fn(n) end
    ForEach(Field(questID, "childQuests"), fn)
    local list = nextOf[questID]
    if list then for i = 1, #list do fn(list[i]) end end
end

local chainCache = {}
local OnIndexBuilt -- set further down

local function BuildIndex()
    if indexState ~= "none" or not QuestieReady() then return end
    local ids = Q.DB.QuestPointers
    if type(ids) ~= "table" then return end
    indexState = "building"
    -- Quests Questie hides for this server: on WoW Forever that includes every
    -- quest from content (raids etc.) that Forever hasn't released yet.
    local okC, corrections = pcall(QuestieLoader.ImportModule, QuestieLoader, "QuestieCorrections")
    local hidden = okC and type(corrections) == "table" and type(corrections.hiddenQuests) == "table"
        and corrections.hiddenQuests or {}
    local list = {}
    for id in pairs(ids) do list[#list + 1] = id end
    local i = 1
    local ticker
    ticker = C_Timer.NewTicker(0, function()
        local stop = math.min(i + 400, #list)
        for k = i, stop do
            local id = list[k]
            Predecessors(id, function(pre) AddLink(pre, id) end)
            if not hidden[id] and ClassifyOwn(id) then instanceQuests[#instanceQuests + 1] = id end
        end
        i = stop + 1
        if i > #list then
            ticker:Cancel()
            indexState = "done"
            wipe(chainCache)
            if OnIndexBuilt then OnIndexBuilt() end
        end
    end)
end

-- Walks one direction from questID; returns the first marked quest found
-- (kind, where, questID) or nil.
local function Walk(start, step, maxDepth, wanted)
    local seen, frontier, count = { [start] = true }, { start }, 0
    for _ = 1, maxDepth do
        local nextFrontier = {}
        for _, id in ipairs(frontier) do
            local hit
            step(id, function(other)
                if hit or seen[other] or count >= MAX_VISITED then return end
                seen[other] = true
                count = count + 1
                local kind, where = ClassifyOwn(other)
                if kind and wanted[kind] then
                    hit = { kind, where, other }
                else
                    nextFrontier[#nextFrontier + 1] = other
                end
            end)
            if hit then return hit[1], hit[2], hit[3] end
        end
        if #nextFrontier == 0 then return end
        frontier = nextFrontier
    end
end

-- Final answer for a quest: kind ("dungeon"/"raid"), isChain, where, linked
-- questID, direction ("next"/"prev") -- or nil if it isn't marked.
local function Classify(questID)
    if not questID or questID == 0 then return end
    local kind, where = ClassifyOwn(questID)
    if (kind == "raid" and not db.raid) or (kind == "pvp" and not db.pvp) then kind = nil end
    if kind then return kind, false, where end

    if not (db.chain and QuestieReady() and indexState == "done") then return end
    local c = chainCache[questID]
    if c == nil then
        local wanted = { dungeon = true, raid = db.raid, pvp = db.pvp }
        local k, w, other = Walk(questID, Successors, MAX_FORWARD, wanted)
        local dir = "next"
        if not k then
            k, w, other = Walk(questID, Predecessors, MAX_BACKWARD, wanted)
            dir = "prev"
        end
        c = k and { k, w, other, dir } or false
        chainCache[questID] = c
    end
    if c then return c[1], true, c[2], c[3], c[4] end
end

local function IconFor(questID)
    local kind, isChain = Classify(questID)
    if not kind then return "" end
    return ICONS[kind .. (isChain and "Chain" or "")]
end

---------------------------------------------------------------------------
-- Quest log (the map's quest list)
---------------------------------------------------------------------------
local function MarkLog()
    if not db.log then return end
    local pool = QuestScrollFrame and QuestScrollFrame.titleFramePool
    if not (pool and pool.EnumerateActive) then return end
    for k, v in pool:EnumerateActive() do
        local b = type(k) == "table" and k or v
        local text = b.Text
        local plain = text and text.GetText and text:GetText()
        if plain and plain ~= "" and not HasMark(plain) then
            local icon = IconFor(b.questID)
            if icon ~= "" then
                local before = text:GetHeight() or 0
                text:SetText(icon .. plain)
                -- Blizzard sized the row for its own text; re-laying out the
                -- list from addon code could taint it, so if the icon would
                -- push the title onto another line, leave it unmarked.
                if (text:GetHeight() or 0) - before > 0.5 then text:SetText(plain) end
            end
        end
    end
end

local function DescribeLine(questID)
    local kind, isChain, where, other, dir = Classify(questID)
    if not kind then return end
    local what = (kind == "raid" and "Raid") or (kind == "pvp" and "PvP") or "Dungeon"
    if not isChain then
        return ("%s%s quest%s"):format(ICONS[kind], what, where and (": " .. where) or "")
    end
    local otherName = other and C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(other)
    if not otherName and other and QuestieReady() then otherName = Field(other, "name") end
    local verb = dir == "next" and "Leads to" or "Follows"
    return ("%s%s %s quest%s%s"):format(ICONS[kind .. "Chain"], verb, kind == "pvp" and what or what:lower(),
        otherName and (" \"" .. otherName .. "\"") or "",
        where and (" (" .. where .. ")") or "")
end

local function AddTooltipLine(questID)
    if not db.log then return end
    local line = DescribeLine(questID)
    if line and GameTooltip:IsShown() then
        GameTooltip:AddLine(line, 0.85, 0.65, 0.29)
        GameTooltip:Show()
    end
end

local hooked = {}

local function HookLog()
    if not hooked.log and type(QuestLogQuests_Update) == "function" then
        hooked.log = true
        hooksecurefunc("QuestLogQuests_Update", function() pcall(MarkLog) end)
    end
    if not hooked.tip and EventRegistry and EventRegistry.RegisterCallback then
        hooked.tip = true
        EventRegistry:RegisterCallback("QuestMapLogTitleButton.OnEnter", function(_, button, questID)
            pcall(AddTooltipLine, questID or (button and button.questID))
        end, ADDON)
    end
end

---------------------------------------------------------------------------
-- Questie: wrap the two functions that build coloured quest names.
-- QuestieLib:GetColoredQuestName -> tooltips, map icons, Journey
-- TrackerData.GetColoredQuestName -> the tracker
---------------------------------------------------------------------------
local function HookQuestie()
    if hooked.questie or not QuestieReady() then return end
    hooked.questie = true

    -- Questie also builds chat links from GetColoredQuestName. A texture in a
    -- chat message gets it blocked, so no icons while a link is being built.
    local buildingLink = false
    local Link = select(2, pcall(QuestieLoader.ImportModule, QuestieLoader, "QuestieLink"))
    if type(Link) == "table" and type(Link.GetQuestHyperLink) == "function" then
        local orig = Link.GetQuestHyperLink
        Link.GetQuestHyperLink = function(...)
            buildingLink = true
            local ok, result = pcall(orig, ...)
            buildingLink = false
            if not ok then error(result, 0) end
            return result
        end
    end

    if Q.Lib and type(Q.Lib.GetColoredQuestName) == "function" then
        local orig = Q.Lib.GetColoredQuestName
        Q.Lib.GetColoredQuestName = function(self, questId, ...)
            local name = orig(self, questId, ...)
            if db.questie and not buildingLink and type(name) == "string" and not HasMark(name) then
                local ok, icon = pcall(IconFor, questId)
                if ok and icon ~= "" then name = icon .. name end
            end
            return name
        end
    end

    if Q.Tracker and type(Q.Tracker.GetColoredQuestName) == "function" then
        local orig = Q.Tracker.GetColoredQuestName
        Q.Tracker.GetColoredQuestName = function(quest, ...)
            local name = orig(quest, ...)
            if db.questie and type(name) == "string" and type(quest) == "table" and not HasMark(name) then
                local ok, icon = pcall(IconFor, quest.Id)
                if ok and icon ~= "" then name = icon .. name end
            end
            return name
        end
    end
end

---------------------------------------------------------------------------
-- Redraw what we can after settings or the chain index change
---------------------------------------------------------------------------
local function Redraw()
    if QuestMapFrame and QuestMapFrame:IsShown() and type(QuestLogQuests_Update) == "function" then
        pcall(QuestLogQuests_Update)
    end
    local tracker = QuestieLoader and select(2, pcall(QuestieLoader.ImportModule, QuestieLoader, "QuestieTracker"))
    if type(tracker) == "table" and type(tracker.Update) == "function" then
        pcall(tracker.Update, tracker)
    end
end

local function RedrawAll()
    Redraw()
    if ns.OnDataChanged then pcall(ns.OnDataChanged) end
end
OnIndexBuilt = RedrawAll

---------------------------------------------------------------------------
-- Shared with DungeonQuestWindow.lua
---------------------------------------------------------------------------
ns.Q = Q
ns.Print = Print
ns.ICONS = ICONS
ns.Field = Field
ns.QuestieReady = QuestieReady
ns.ClassifyOwn = ClassifyOwn
ns.Classify = Classify
ns.Predecessors = Predecessors
ns.InstanceQuests = function() return instanceQuests end
ns.IndexState = function() return indexState end

---------------------------------------------------------------------------
-- Start-up: Questie loads its database a while after login, so poll until
-- it says it has started (for up to two minutes).
---------------------------------------------------------------------------
local function WaitForQuestie()
    if not (C_AddOns and C_AddOns.IsAddOnLoaded("Questie")) then return end
    local tries = 0
    local ticker
    ticker = C_Timer.NewTicker(1, function()
        tries = tries + 1
        LoadQuestie()
        if QuestieReady() then
            ticker:Cancel()
            wipe(ownCache) -- earlier answers came from the game's tags only
            HookQuestie()
            BuildIndex()
            RedrawAll()
        elseif tries >= 120 then
            ticker:Cancel()
        end
    end)
end

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(_, event, name)
    if event == "ADDON_LOADED" and name == ADDON then
        DungeonQuestMarkerDB = DungeonQuestMarkerDB or {}
        db = DungeonQuestMarkerDB
        for k, v in pairs(DEFAULTS) do
            if db[k] == nil then db[k] = v end
        end
        ns.db = db
        if ns.OnDBReady then ns.OnDBReady(db) end
    elseif event == "PLAYER_LOGIN" then
        HookLog()
        WaitForQuestie()
    end
end)

---------------------------------------------------------------------------
-- Slash commands: /dqm
---------------------------------------------------------------------------
local TOGGLES = {
    log     = "quest log icons and tooltip",
    questie = "Questie tracker, tooltip and Journey icons",
    chain   = "marking quests in a dungeon chain",
    raid    = "marking raid quests",
    pvp     = "marking battleground (PvP) quests",
}

local function OnOff(v) return v and "|cff33ff33on|r" or "|cffff5555off|r" end

SLASH_DUNGEONQUESTMARKER1 = "/dqm"
SLASH_DUNGEONQUESTMARKER2 = "/dungeonquest"
SlashCmdList.DUNGEONQUESTMARKER = function(msg)
    local cmd = (msg or ""):lower():match("^%s*(%S*)")
    if TOGGLES[cmd] then
        db[cmd] = not db[cmd]
        wipe(chainCache)
        Print(("%s: %s"):format(TOGGLES[cmd], OnOff(db[cmd])))
        if cmd ~= "log" or db.log then RedrawAll() else Print("Reopen the quest log to clear its icons.") end
    elseif ns.HandleSlash and ns.HandleSlash(cmd) then
        -- handled by the dungeon quest window
    elseif cmd == "status" then
        local questie = QuestieReady() and ("loaded, chain index " .. indexState) or "not loaded (dungeon tags only, no chains)"
        Print("Questie: " .. questie)
    else
        Print("commands:")
        for _, k in ipairs({ "log", "questie", "chain", "raid", "pvp" }) do
            Print(("  /dqm %s - toggle %s (%s)"):format(k, TOGGLES[k], OnOff(db[k])))
        end
        Print("  /dqm status - show whether Questie data is in use")
        for _, line in ipairs(ns.SlashHelp or {}) do Print(line) end
        Print(("  %sdungeon quest   %sleads to / follows one   %sraid quest"):format(
            ICONS.dungeon, ICONS.dungeonChain, ICONS.raid))
    end
end
