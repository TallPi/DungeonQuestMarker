-- Dungeon Quest Marker: the dungeon quest window.
-- Lists quests by dungeon, in the same style as Turn-In Tracker:
--   * Active      : dungeon quests (and quests leading to one) in your quest log
--   * Not started : dungeon quests you can pick up. If a quest needs earlier
--                   quests first, the first one you can take is listed instead.
--
--   Left-click      : open the map where to go (quest giver, objective or turn-in)
--   Shift-click     : pin it on the map
--   Right-click     : menu (show on map, pin, remove pin, focus)
--   Click a heading : fold / unfold that dungeon
-- Slash: /dqm show | hide | window

local _, ns = ...

local WIDTH      = 290 -- same as Turn-In Tracker
local ROW_HEIGHT = 32
local GROUP_H    = 22
local HEADER_H   = 24
local PAD        = 6

local WIN_DEFAULTS = {
    winPoint = { "RIGHT", "RIGHT", -280, -120 },
    winHidden = false,
    winCollapsed = false,
    winLocked = false,
    winNotStarted = true,  -- list quests you haven't started
    winHideTrivial = true, -- skip dungeons whose quests are grey to you
    winLookAhead = 3,      -- also list quests up to this many levels above you
    winAutoPin = false,    -- pin automatically on left-click
    winMaxHeight = 450,
    winFolded = {},        -- [group key] = true when folded
    winHiddenDungeons = {}, -- [group key] = true when unticked in "Dungeons to show"
}

local db
local groups = {}
local newList        -- cached "not started" entries; nil = work them out again
local sourceCache -- defined below; cleared with the "not started" list
local function MarkDirty() newList = nil; if sourceCache then wipe(sourceCache) end end
local rows, heads = {}, {}

local Print = function(msg) ns.Print(msg) end

---------------------------------------------------------------------------
-- Questie lookups
---------------------------------------------------------------------------
local function Module(name)
    if not QuestieLoader then return end
    local ok, mod = pcall(QuestieLoader.ImportModule, QuestieLoader, name)
    return ok and mod or nil
end

local function QuestName(questID)
    local name = C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(questID)
    if (not name or name == "") and ns.QuestieReady() then name = ns.Field(questID, "name") end
    return name or ("Quest " .. questID)
end

local function IsCompleted(questID)
    if Questie and Questie.db and Questie.db.char and Questie.db.char.complete then
        if Questie.db.char.complete[questID] then return true end
    end
    if C_QuestLog.IsQuestFlaggedCompleted then
        return C_QuestLog.IsQuestFlaggedCompleted(questID) == true
    end
    return false
end

local function IsDoable(questID)
    local ok, doable = pcall(ns.Q.DB.IsDoable, questID)
    return ok and doable == true
end

-- Nearest spawn of an NPC/object list (quest.Starts / quest.Finisher):
-- uiMapID, x, y (0-100), name, areaID
local function NearestOf(list)
    local DU, Zone = Module("DistanceUtils"), ns.Q.Zone
    if not (list and DU and Zone) then return end
    local ok, spawn, area, name = pcall(DU.GetNearestFinisherOrStarter, list)
    if not (ok and spawn and area) then return end
    local okM, mapID = pcall(Zone.GetUiMapIdByAreaId, Zone, area)
    return okM and mapID or nil, spawn[1], spawn[2], name, area
end

-- Nearest objective (or turn-in) of a quest in the log. Objectives inside a
-- dungeon resolve to the dungeon's entrance.
local function NearestForQuest(quest)
    local DU, Zone = Module("DistanceUtils"), ns.Q.Zone
    if not (quest and DU and DU.GetNearestSpawnForQuest and Zone) then return end
    local ok, spawn, area, name = pcall(DU.GetNearestSpawnForQuest, quest)
    if not (ok and spawn and area) then return end
    local okM, mapID = pcall(Zone.GetUiMapIdByAreaId, Zone, area)
    return okM and mapID or nil, spawn[1], spawn[2], name, area
end

local function ZoneName(mapID)
    local info = mapID and C_Map.GetMapInfo(mapID)
    return info and info.name
end

-- Where a quest starts, for quests you haven't picked up. Cached per quest.
--   how   : "giver" (an NPC or object hands it out) or "item" (an item starts it)
--   text  : what the row shows, e.g. "Gryan Stoutmantle - Westfall" or
--           "Item drops from Hakkar - The Temple of Atal'Hakkar"
--   mapID, x, y, label : where to point the map and pin (nil when unknown)
-- Returns nil when Questie knows no way to start the quest.
sourceCache = {}

local function PlaceName(area, spawns)
    -- Prefer the dungeon's name when the spawn is inside one (its map spot is the entrance).
    for zone in pairs(spawns or {}) do
        local okD, isDungeon = pcall(ns.Q.Zone.IsDungeonZone, zone)
        if okD and isDungeon then
            local okN, name = pcall(ns.Q.Zone.GetLocalizedDungeonName, ns.Q.Zone, zone)
            if okN and name then return name end
        end
    end
    return area and C_Map.GetAreaInfo and C_Map.GetAreaInfo(area) or nil
end

-- Nearest spawn among NPC or object IDs, hostile ones included:
-- name, place, mapID, x, y, number of candidates with spawns
local function NearestSpawnOf(kind, ids)
    local DU, DB, Zone = Module("DistanceUtils"), ns.Q.DB, ns.Q.Zone
    if not (DU and DB and Zone and type(ids) == "table") then return end
    local best, count
    count = 0
    for _, id in ipairs(ids) do
        local getter = kind == "object" and DB.GetObject or DB.GetNPC
        local okE, entry = pcall(getter, DB, id)
        if okE and entry and entry.spawns and next(entry.spawns) then
            count = count + 1
            local okS, spawn, area, dist = pcall(DU.GetNearestSpawn, entry.spawns)
            if okS and spawn and (not best or dist < best.dist) then
                best = { name = entry.name, spawn = spawn, area = area, dist = dist, spawns = entry.spawns }
            end
        end
    end
    if not best then return end
    local okM, mapID = pcall(Zone.GetUiMapIdByAreaId, Zone, best.area)
    return best.name, PlaceName(best.area, best.spawns), okM and mapID or nil, best.spawn[1], best.spawn[2], count
end

local function FirstName(kind, ids)
    if type(ids) ~= "table" or not ids[1] then return end
    local q = kind == "object" and ns.Q.DB.QueryObjectSingle or ns.Q.DB.QueryNPCSingle
    local ok, name = pcall(q, ids[1], "name")
    return ok and type(name) == "string" and name or nil
end

local function Source(questID)
    local c = sourceCache[questID]
    if c ~= nil then return c or nil end
    local ok, quest = pcall(ns.Q.DB.GetQuest, questID)
    local starts = ok and quest and quest.Starts
    local src
    if starts then
        local npcs, objects = starts.NPC, starts.GameObject
        if (npcs and next(npcs)) or (objects and next(objects)) then
            -- A quest giver: friendly ones first (Questie's own choice), then any spawn.
            local mapID, x, y, name = NearestOf(starts)
            local place
            if not mapID then
                local n2, p2, m2, x2, y2 = NearestSpawnOf("npc", npcs)
                if not n2 then n2, p2, m2, x2, y2 = NearestSpawnOf("object", objects) end
                name, place, mapID, x, y = n2, p2, m2, x2, y2
            else
                place = ZoneName(mapID)
            end
            name = name or FirstName("npc", npcs) or FirstName("object", objects) or "Unknown quest giver"
            src = { how = "giver", mapID = mapID, x = x, y = y, label = name,
                    text = name .. (place and (" - " .. place) or (mapID and "" or " - location unknown")) }
        elseif starts.Item and next(starts.Item) then
            local itemID = starts.Item[1]
            local okI, itemName = pcall(ns.Q.DB.QueryItemSingle, itemID, "name")
            itemName = okI and type(itemName) == "string" and itemName
                or (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(itemID)) or nil
            local function field(f)
                local okF, v = pcall(ns.Q.DB.QueryItemSingle, itemID, f)
                return okF and type(v) == "table" and v or nil
            end
            src = { how = "item", itemName = itemName }
            local name, place, mapID, x, y, count
            local verb
            name, place, mapID, x, y, count = NearestSpawnOf("npc", field("npcDrops"))
            verb = "drops from"
            if not name then
                name, place, mapID, x, y, count = NearestSpawnOf("object", field("objectDrops"))
                verb = "found in"
            end
            if not name then
                name, place, mapID, x, y, count = NearestSpawnOf("npc", field("vendors"))
                verb = "sold by"
            end
            if name then
                local more = (count and count > 1) and (" (+" .. (count - 1) .. " more)") or ""
                src.text = ("Item %s %s%s%s"):format(verb, name, place and (" - " .. place) or "", more)
                src.mapID, src.x, src.y = mapID, x, y
                src.label = (itemName or "item") .. ", " .. name
                src.dropper = name
            else
                src.text = "Starts from an item" .. (itemName and (": " .. itemName) or "")
            end
        end
    end
    sourceCache[questID] = src or false
    return src
end

---------------------------------------------------------------------------
-- Finding the first quest you can take in a dungeon quest's chain
---------------------------------------------------------------------------
-- Returns startID, or nil plus a reason: "active" (the chain is already in
-- your log) or "none" (nothing you can take, e.g. wrong faction).
local function FindStart(questID, inLog)
    if IsDoable(questID) then return questID end
    local seen, frontier = { [questID] = true }, { questID }
    for _ = 1, 12 do
        local nextFrontier, found, active = {}, nil, false
        for _, id in ipairs(frontier) do
            ns.Predecessors(id, function(pre)
                if seen[pre] or found or active then return end
                seen[pre] = true
                if inLog[pre] then
                    active = true
                elseif not IsCompleted(pre) then
                    if IsDoable(pre) then found = pre
                    else nextFrontier[#nextFrontier + 1] = pre end
                end
            end)
        end
        if active then return nil, "active" end
        if found then return found end
        if #nextFrontier == 0 then break end
        frontier = nextFrontier
    end
    return nil, "none"
end

---------------------------------------------------------------------------
-- Collecting
---------------------------------------------------------------------------
local function TrivialBelow()
    local range = UnitQuestTrivialLevelRange and UnitQuestTrivialLevelRange("player")
    return UnitLevel("player") - (range or 8)
end

local function GroupKey(area, name)
    return area and ("a" .. area) or ("n" .. (name or "?"))
end

local function GetGroup(index, area, name, kind)
    local key = GroupKey(area, name)
    local g = index[key]
    if not g then
        g = { key = key, name = name or "Other dungeon quests", kind = kind,
              other = not area and not name, -- quests not placed in a dungeon
              active = {}, new = {}, minLvl = 999, maxLvl = 0 }
        index[key] = g
        groups[#groups + 1] = g
    end
    return g
end

local function NoteLevel(g, lvl)
    if lvl and lvl > 0 then
        if lvl < g.minLvl then g.minLvl = lvl end
        if lvl > g.maxLvl then g.maxLvl = lvl end
    end
end

-- The dungeon a quest belongs to: area, name, kind ("dungeon"/"raid"), the
-- linked dungeon quest (for chain quests) and whether it's a chain quest.
local function DungeonOf(questID)
    local kind, isChain, _, other = ns.Classify(questID)
    if not kind then return end
    local _, where, area = ns.ClassifyOwn(isChain and other or questID)
    return area, where, kind, isChain, other
end

local function Collect()
    wipe(groups)
    local index = {}
    local inLog = {}
    local playerLevel = UnitLevel("player")

    -- Active quests, straight from the quest log.
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        if info and not info.isHeader and info.questID and info.questID > 0 then
            inLog[info.questID] = true
            local area, where, kind, isChain, other = DungeonOf(info.questID)
            if kind then
                local g = GetGroup(index, area, where, kind)
                local complete = C_QuestLog.IsComplete(info.questID)
                g.active[#g.active + 1] = {
                    id = info.questID, state = "active", complete = complete,
                    title = info.title or QuestName(info.questID), level = info.level,
                    chain = isChain, target = other, kind = kind,
                }
                NoteLevel(g, isChain and other and ns.Field(other, "questLevel") or info.level)
            end
        end
    end

    -- Quests you haven't started (needs Questie's database). Working these
    -- out is the slow part, so it's cached until something can change them.
    if db.winNotStarted and ns.QuestieReady() and ns.IndexState() == "done" and not newList then
        newList = {}
        local trivial = TrivialBelow()
        local listed = {}
        for _, id in ipairs(ns.InstanceQuests()) do
            local kind, where, area = ns.ClassifyOwn(id)
            local level = ns.Field(id, "questLevel") or 0
            if kind and (kind ~= "raid" or db.raid) and (kind ~= "pvp" or db.pvp) and not inLog[id] and not IsCompleted(id)
                and not (db.winHideTrivial and level > 0 and level <= trivial) then
                local start = FindStart(id, inLog)
                local req = start and (ns.Field(start, "requiredLevel") or 0) or 0
                local key = start and ((area or where or "?") .. ":" .. start)
                local src
                if start and req <= playerLevel + db.winLookAhead and not listed[key] then
                    src = Source(start)
                end
                -- Quests with no known starter can't be picked up, so leave them out.
                if src then
                    listed[key] = true
                    newList[#newList + 1] = {
                        area = area, where = where, kind = kind, groupLevel = level,
                        row = {
                            id = start, state = "new", target = id, chain = start ~= id, kind = kind,
                            title = QuestName(start), level = ns.Field(start, "questLevel"),
                            reqLevel = req, locked = req > playerLevel,
                            fromItem = src.how == "item", itemName = src.itemName,
                        },
                    }
                end
            end
        end
    end
    if db.winNotStarted and newList then
        for _, e in ipairs(newList) do
            -- Skip one you've accepted since the list was made.
            if not inLog[e.row.id] then
                local g = GetGroup(index, e.area, e.where, e.kind)
                g.new[#g.new + 1] = e.row
                NoteLevel(g, e.groupLevel)
            end
        end
    end

    -- Drop the dungeons unticked in "Dungeons to show".
    for i = #groups, 1, -1 do
        if db.winHiddenDungeons[groups[i].key] then table.remove(groups, i) end
    end

    -- Dungeons in level order; inside one, finished quests first, then the
    -- rest of the active ones, then what you can pick up.
    for _, g in ipairs(groups) do
        table.sort(g.active, function(a, b)
            if a.complete ~= b.complete then return a.complete end
            return (a.level or 0) < (b.level or 0)
        end)
        table.sort(g.new, function(a, b)
            if a.locked ~= b.locked then return not a.locked end
            if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) < (b.level or 0) end
            return a.title < b.title
        end)
    end
    local order = { dungeon = 1, raid = 2, pvp = 3 }
    table.sort(groups, function(a, b)
        -- "Other dungeon quests" always goes at the bottom.
        if a.other ~= b.other then return b.other end
        if a.kind ~= b.kind then return (order[a.kind] or 9) < (order[b.kind] or 9) end
        if a.minLvl ~= b.minLvl then return a.minLvl < b.minLvl end
        return a.name < b.name
    end)
end

---------------------------------------------------------------------------
-- Where a row points: uiMapID, x, y, label (and the Questie quest object)
---------------------------------------------------------------------------
local function Target(r)
    if not ns.QuestieReady() then return end
    local ok, quest = pcall(ns.Q.DB.GetQuest, r.id)
    if not (ok and quest) then return end
    local mapID, x, y, name
    if r.state == "new" then
        local src = Source(r.id)
        if src then mapID, x, y, name = src.mapID, src.x, src.y, src.label end
    elseif r.complete then
        mapID, x, y, name = NearestOf(quest.Finisher)
    else
        mapID, x, y, name = NearestForQuest(quest)
    end
    return mapID, x, y, name, quest
end

local function SubText(r)
    if r.state == "active" then
        if r.complete then
            local mapID, _, _, name = Target(r)
            local zone = ZoneName(mapID)
            return "|cff4dff66Ready to turn in|r" .. (name and (" - " .. name) or "") .. (zone and (", " .. zone) or "")
        end
        if r.chain and r.target then return "Leads to: " .. QuestName(r.target) end
        return "In your quest log"
    end
    local src = Source(r.id)
    local from = src and src.text or "Quest giver unknown"
    if r.locked then return ("|cffff7070Level %d|r - %s"):format(r.reqLevel, from) end
    return from
end

---------------------------------------------------------------------------
-- Map and pin actions
---------------------------------------------------------------------------
local function Pin(r)
    local mapID, x, y, name = Target(r)
    if not (mapID and x and y) or x < 0 or y < 0 then
        Print("No map position known for " .. r.title .. ".")
        return
    end
    local label = r.title .. (name and (" (" .. name .. ")") or "")
    if TomTom and TomTom.AddWaypoint then
        if db.tomtomPin and TomTom.RemoveWaypoint then pcall(TomTom.RemoveWaypoint, TomTom, db.tomtomPin) end
        local ok, uid = pcall(TomTom.AddWaypoint, TomTom, mapID, x / 100, y / 100,
            { title = label, crazy = true, from = "Dungeon Quest Marker" })
        if ok then db.tomtomPin = uid; Print("Pinned " .. label .. " (TomTom).") return end
    end
    if C_Map.SetUserWaypoint and UiMapPoint
        and (not C_Map.CanSetUserWaypointOnMap or C_Map.CanSetUserWaypointOnMap(mapID)) then
        C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, x / 100, y / 100))
        if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
            C_SuperTrack.SetSuperTrackedUserWaypoint(true)
        end
        Print(("Pinned %s on the map (%s %.0f, %.0f)."):format(label, ZoneName(mapID) or "?", x, y))
    else
        Print("This map doesn't allow pins here.")
    end
end

local function HasPin()
    return C_Map.HasUserWaypoint and C_Map.HasUserWaypoint()
end

local function RemovePin()
    if C_Map.ClearUserWaypoint then C_Map.ClearUserWaypoint() end
    if db.tomtomPin and TomTom and TomTom.RemoveWaypoint then
        pcall(TomTom.RemoveWaypoint, TomTom, db.tomtomPin)
        db.tomtomPin = nil
    end
end

local function OpenMap(mapID)
    local Compat = Module("QuestieCompat")
    if Compat and Compat.OpenWorldMap then
        local ok, opened = pcall(Compat.OpenWorldMap, mapID)
        return ok and opened
    end
    if C_Map.OpenWorldMap then C_Map.OpenWorldMap(mapID) return true end
    if not WorldMapFrame:IsShown() then ShowUIPanel(WorldMapFrame) end
    WorldMapFrame:SetMapID(mapID)
    return true
end

local function ShowOnMap(r)
    if InCombatLockdown() then Print("Can't open the map in combat.") return end
    local mapID, _, _, _, quest = Target(r)
    if not mapID then
        Print("No map position known for " .. r.title .. ".")
        return
    end
    if OpenMap(mapID) then
        -- Flash Questie's icons for the quest (its "!" for quests you can take).
        local TU = Module("TrackerUtils")
        if TU and TU.FlashFinisher and quest then pcall(TU.FlashFinisher, TU, quest) end
    end
    if db.winAutoPin then Pin(r) end
end

local function ToggleFocus(questID)
    if not (C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID) then return end
    local cur = C_SuperTrack.GetSuperTrackedQuestID()
    C_SuperTrack.SetSuperTrackedQuestID(cur == questID and 0 or questID)
end

---------------------------------------------------------------------------
-- Window (same build as Turn-In Tracker, in the dungeon icon's gold)
---------------------------------------------------------------------------
local frame = CreateFrame("Frame", "DungeonQuestMarkerWindow", UIParent, "BackdropTemplate")
frame:SetSize(WIDTH, HEADER_H + PAD)
frame:SetFrameStrata("MEDIUM")
frame:SetClampedToScreen(true)
frame:SetMovable(true)
frame:Hide()
frame:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
frame:SetBackdropColor(0.05, 0.05, 0.07, 0.85)
frame:SetBackdropBorderColor(0.85, 0.65, 0.29, 0.6)

local titleBar = CreateFrame("Button", nil, frame)
titleBar:SetPoint("TOPLEFT")
titleBar:SetPoint("TOPRIGHT")
titleBar:SetHeight(HEADER_H)
titleBar:RegisterForDrag("LeftButton")
titleBar:RegisterForClicks("RightButtonUp")
local titleBg = titleBar:CreateTexture(nil, "BACKGROUND")
titleBg:SetAllPoints()
titleBg:SetColorTexture(0.6, 0.42, 0.15, 0.35)
local titleText = titleBar:CreateFontString(nil, "OVERLAY", "GameFontNormal")
titleText:SetPoint("LEFT", 8, 0)

local closeBtn = CreateFrame("Button", nil, titleBar, "UIPanelCloseButton")
closeBtn:SetSize(22, 22)
closeBtn:SetPoint("RIGHT", 0, 0)

local collapseBtn = CreateFrame("Button", nil, titleBar)
collapseBtn:SetSize(16, 16)
collapseBtn:SetPoint("RIGHT", closeBtn, "LEFT", -2, 0)
local collapseText = collapseBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
collapseText:SetPoint("CENTER")

local filterBtn = CreateFrame("Button", nil, titleBar)
filterBtn:SetHeight(18)
filterBtn:SetPoint("RIGHT", collapseBtn, "LEFT", -4, 0)
local filterBg = filterBtn:CreateTexture(nil, "BACKGROUND")
filterBg:SetAllPoints()
filterBg:SetColorTexture(0, 0, 0, 0.35)
filterBtn:SetHighlightTexture("Interface\\Buttons\\WHITE8x8")
filterBtn:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.1)
local filterText = filterBtn:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
filterText:SetPoint("CENTER")

-- The list scrolls (mouse wheel) once it's taller than winMaxHeight.
local scroll = CreateFrame("ScrollFrame", nil, frame)
scroll:SetPoint("TOPLEFT", 0, -HEADER_H)
scroll:SetPoint("BOTTOMRIGHT", 0, 0)
local content = CreateFrame("Frame", nil, scroll)
content:SetSize(WIDTH, 1)
scroll:SetScrollChild(content)
scroll:EnableMouseWheel(true)
scroll:SetScript("OnMouseWheel", function(self, delta)
    local max = self:GetVerticalScrollRange()
    self:SetVerticalScroll(math.max(0, math.min(max, self:GetVerticalScroll() - delta * ROW_HEIGHT * 2)))
end)

local emptyText = content:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
emptyText:SetPoint("TOPLEFT", PAD + 4, -PAD)
emptyText:SetWidth(WIDTH - PAD * 2 - 8)
emptyText:SetJustifyH("LEFT")

local Refresh -- forward

local function SavePosition()
    local point, _, relPoint, x, y = frame:GetPoint(1)
    db.winPoint = { point, relPoint, x, y }
end

local function ApplyPosition()
    local p = db.winPoint
    frame:ClearAllPoints()
    frame:SetPoint(p[1], UIParent, p[2], p[3], p[4])
end

---------------------------------------------------------------------------
-- Every dungeon (and raid) that has quests, for the "Dungeons to show" list.
-- Built once from Questie's database; level = lowest quest level in it.
---------------------------------------------------------------------------
local catalogue

-- Section order and titles: dungeons, then raids, then battlegrounds.
local KIND_ORDER = { dungeon = 1, raid = 2, pvp = 3 }
local KIND_TITLE = { dungeon = "Dungeons", raid = "Raids", pvp = "Battlegrounds (PvP)" }

local function Catalogue()
    if catalogue then return catalogue end
    if not (ns.QuestieReady() and ns.IndexState() == "done") then
        -- Without Questie's data, offer the dungeons currently in the list.
        local list = {}
        for _, g in ipairs(groups) do
            list[#list + 1] = { key = g.key, name = g.name, kind = g.kind, level = g.minLvl }
        end
        return list
    end
    local byKey, list = {}, {}
    for _, id in ipairs(ns.InstanceQuests()) do
        local kind, where, area = ns.ClassifyOwn(id)
        if kind and (area or where) and (kind ~= "raid" or db.raid) and (kind ~= "pvp" or db.pvp) then
            local key = GroupKey(area, where)
            local e = byKey[key]
            if not e then
                e = { key = key, name = where or "?", kind = kind, level = 999 }
                byKey[key] = e
                list[#list + 1] = e
            end
            local lvl = ns.Field(id, "questLevel")
            if lvl and lvl > 0 and lvl < e.level then e.level = lvl end
        end
    end
    table.sort(list, function(a, b)
        if a.kind ~= b.kind then return (KIND_ORDER[a.kind] or 9) < (KIND_ORDER[b.kind] or 9) end
        if a.level ~= b.level then return a.level < b.level end
        return a.name < b.name
    end)
    catalogue = list
    return list
end

---------------------------------------------------------------------------
-- Menus
---------------------------------------------------------------------------
local KEEP_OPEN = MenuResponse and MenuResponse.Refresh

local function AddDungeonList(root)
    local sub = root:CreateButton("Dungeons to show")
    if sub.SetScrollMode then sub:SetScrollMode(400) end
    local list = Catalogue()
    if not (ns.QuestieReady() and ns.IndexState() == "done") then
        -- Questie's quest data is still being read (it takes a little while
        -- after logging in); until then only the dungeons in the window are known.
        sub:CreateTitle("|cffff9933Still reading Questie's quest data.|r")
        sub:CreateTitle("|cffff9933Reopen this menu in a moment for every dungeon.|r")
        sub:CreateDivider()
    end
    sub:CreateButton("Show all", function()
        wipe(db.winHiddenDungeons); Refresh(); return KEEP_OPEN
    end)
    sub:CreateButton("Hide all", function()
        for _, e in ipairs(list) do db.winHiddenDungeons[e.key] = true end
        Refresh(); return KEEP_OPEN
    end)
    sub:CreateDivider()
    local lastKind
    for _, e in ipairs(list) do
        if e.kind ~= lastKind then
            lastKind = e.kind
            sub:CreateTitle(KIND_TITLE[e.kind] or "Dungeons")
        end
        local key = e.key
        local label = e.name .. ((e.level and e.level < 999) and ("  |cff999999" .. e.level .. "|r") or "")
        sub:CreateCheckbox(label, function() return not db.winHiddenDungeons[key] end, function()
            db.winHiddenDungeons[key] = (not db.winHiddenDungeons[key]) or nil
            Refresh()
            return KEEP_OPEN
        end)
    end
    if #list == 0 then sub:CreateTitle("No dungeons known yet") end
end
local function HasMenus()
    if MenuUtil and MenuUtil.CreateContextMenu then return true end
    Print("Type /dqm for options.")
end

local function OpenOptionsMenu(owner)
    if not HasMenus() then return end
    MenuUtil.CreateContextMenu(owner, function(_, root)
        root:CreateTitle("Dungeon Quests")
        root:CreateCheckbox("Show quests not started", function() return db.winNotStarted end,
            function() db.winNotStarted = not db.winNotStarted; MarkDirty(); Refresh() end)
        root:CreateCheckbox("Hide grey (too low) dungeons", function() return db.winHideTrivial end,
            function() db.winHideTrivial = not db.winHideTrivial; MarkDirty(); Refresh() end)
        root:CreateCheckbox("Show raid quests", function() return db.raid end,
            function() db.raid = not db.raid; MarkDirty(); catalogue = nil; Refresh() end)
        root:CreateCheckbox("Show battleground (PvP) quests", function() return db.pvp end,
            function() db.pvp = not db.pvp; MarkDirty(); catalogue = nil; Refresh() end)
        local ahead = root:CreateButton("Quests above your level")
        for _, n in ipairs({ 0, 3, 5, 10 }) do
            ahead:CreateRadio(n == 0 and "None" or ("Up to " .. n .. " levels"),
                function() return db.winLookAhead == n end,
                function() db.winLookAhead = n; MarkDirty(); Refresh() end)
        end
        root:CreateDivider()
        root:CreateCheckbox("Pin on the map when clicking", function() return db.winAutoPin end,
            function() db.winAutoPin = not db.winAutoPin end)
        if HasPin() or db.tomtomPin then
            root:CreateButton("Remove pin", RemovePin)
        end
        root:CreateDivider()
        AddDungeonList(root)
        root:CreateButton("Unfold all dungeons", function() wipe(db.winFolded); Refresh() end)
        root:CreateCheckbox("Lock position", function() return db.winLocked end,
            function() db.winLocked = not db.winLocked end)
        root:CreateCheckbox("Collapsed", function() return db.winCollapsed end,
            function() db.winCollapsed = not db.winCollapsed; Refresh() end)
    end)
end

local function OpenRowMenu(owner, r)
    if not HasMenus() then return end
    MenuUtil.CreateContextMenu(owner, function(_, root)
        root:CreateTitle(r.title)
        root:CreateButton(r.state == "new" and "Show quest giver on map"
            or (r.complete and "Show turn-in on map" or "Show on map"), function() ShowOnMap(r) end)
        root:CreateButton("Pin on map", function() Pin(r) end)
        if HasPin() or db.tomtomPin then root:CreateButton("Remove pin", RemovePin) end
        if r.state == "active" then
            root:CreateButton("Focus / unfocus quest", function() ToggleFocus(r.id) end)
        end
    end)
end

---------------------------------------------------------------------------
-- Title bar
---------------------------------------------------------------------------
titleBar:SetScript("OnDragStart", function() if not db.winLocked then frame:StartMoving() end end)
titleBar:SetScript("OnDragStop", function() frame:StopMovingOrSizing(); SavePosition() end)
titleBar:SetScript("OnClick", function(self) OpenOptionsMenu(self) end)
titleBar:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Dungeon Quests")
    GameTooltip:AddLine(db.winLocked and "Locked" or "Drag to move", 1, 1, 1)
    GameTooltip:AddLine("Right-click for options", 1, 1, 1)
    GameTooltip:Show()
end)
titleBar:SetScript("OnLeave", GameTooltip_Hide)

closeBtn:SetScript("OnClick", function()
    db.winHidden = true
    frame:Hide()
    Print("Window hidden. Type /dqm show to bring it back.")
end)
collapseBtn:SetScript("OnClick", function() db.winCollapsed = not db.winCollapsed; Refresh() end)

filterBtn:SetScript("OnClick", function() db.winNotStarted = not db.winNotStarted; MarkDirty(); Refresh() end)
filterBtn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine(db.winNotStarted and "Showing active and not started quests" or "Showing active quests only")
    GameTooltip:AddLine("Click to switch", 1, 1, 1)
    GameTooltip:Show()
end)
filterBtn:SetScript("OnLeave", GameTooltip_Hide)

---------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------
local function Row_OnClick(self, button)
    local r = self.data
    if not r then return end
    if button == "RightButton" then OpenRowMenu(self, r)
    elseif IsShiftKeyDown() then Pin(r)
    else ShowOnMap(r) end
end

local function Row_OnEnter(self)
    local r = self.data
    if not r then return end
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine(r.title, 1, 0.82, 0)
    if r.state == "new" and r.fromItem then
        local src = Source(r.id)
        GameTooltip:AddLine("Starts from an item" .. (r.itemName and (": " .. r.itemName) or ""), 1, 1, 1, true)
        if src and src.dropper then
            GameTooltip:AddLine(src.text, 0.85, 0.85, 0.85, true)
            GameTooltip:AddLine("Get the item, then use it to start the quest. Click to show where it comes from.", 0.7, 0.7, 0.7, true)
        else
            GameTooltip:AddLine("Questie doesn't know where the item comes from.", 0.7, 0.7, 0.7, true)
        end
        if r.chain then
            GameTooltip:AddLine("Starts the chain to " .. QuestName(r.target), 0.85, 0.65, 0.29, true)
        end
        if r.locked then GameTooltip:AddLine("Requires level " .. r.reqLevel, 1, 0.44, 0.44) end
    elseif r.state == "new" then
        local src = Source(r.id)
        GameTooltip:AddLine("Quest giver: " .. (src and src.text or "unknown"), 1, 1, 1, true)
        if r.chain then
            GameTooltip:AddLine("Starts the chain to " .. QuestName(r.target), 0.85, 0.65, 0.29, true)
        end
        if r.locked then GameTooltip:AddLine("Requires level " .. r.reqLevel, 1, 0.44, 0.44) end
    else
        GameTooltip:AddLine(SubText(r), 1, 1, 1, true)
    end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine("Left-click: show on map" .. (db.winAutoPin and " and pin" or ""), 0.7, 0.7, 0.7)
    GameTooltip:AddLine("Shift-click: pin on map", 0.7, 0.7, 0.7)
    GameTooltip:AddLine("Right-click: more", 0.7, 0.7, 0.7)
    GameTooltip:Show()
end

local function GetRow(i)
    local row = rows[i]
    if row then return row end
    row = CreateFrame("Button", nil, content)
    row:SetHeight(ROW_HEIGHT)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row:SetHighlightTexture("Interface\\Buttons\\WHITE8x8")
    row:GetHighlightTexture():SetVertexColor(1, 1, 1, 0.08)

    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetSize(14, 14)
    row.icon:SetPoint("LEFT", 4, 0)

    row.right = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.right:SetPoint("TOPRIGHT", -4, -4)

    row.title = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    row.title:SetPoint("TOPLEFT", 22, -3)
    row.title:SetPoint("RIGHT", row.right, "LEFT", -6, 0)
    row.title:SetJustifyH("LEFT")
    row.title:SetWordWrap(false)

    row.sub = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    row.sub:SetPoint("TOPLEFT", row.title, "BOTTOMLEFT", 0, -2)
    row.sub:SetPoint("RIGHT", -4, 0)
    row.sub:SetJustifyH("LEFT")
    row.sub:SetWordWrap(false)
    row.sub:SetTextColor(0.7, 0.7, 0.7)

    row:SetScript("OnClick", Row_OnClick)
    row:SetScript("OnEnter", Row_OnEnter)
    row:SetScript("OnLeave", GameTooltip_Hide)
    rows[i] = row
    return row
end

-- Dungeon heading: icon, name, level range and counts, with a rule. Click to fold.
local function GetHead(i)
    local h = heads[i]
    if h then return h end
    h = CreateFrame("Button", nil, content)
    h:SetHeight(GROUP_H)
    h.fold = h:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    h.fold:SetPoint("LEFT", 2, 0)
    h.fold:SetWidth(10)
    h.text = h:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    h.text:SetPoint("LEFT", h.fold, "RIGHT", 2, 0)
    h.info = h:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    h.info:SetPoint("RIGHT", -2, 0)
    h.line = h:CreateTexture(nil, "ARTWORK")
    h.line:SetColorTexture(0.85, 0.65, 0.29, 0.45)
    h.line:SetHeight(1)
    h.line:SetPoint("LEFT", h.text, "RIGHT", 6, 0)
    h.line:SetPoint("RIGHT", h.info, "LEFT", -6, 0)
    h:SetScript("OnClick", function(self)
        db.winFolded[self.key] = not db.winFolded[self.key] or nil
        Refresh()
    end)
    heads[i] = h
    return h
end

local ICON_ACTIVE = "Interface\\GossipFrame\\ActiveQuestIcon"
local ICON_NEW = "Interface\\GossipFrame\\AvailableQuestIcon"

local function DrawRow(i, r, y)
    local row = GetRow(i)
    row.data = r
    row:ClearAllPoints()
    row:SetPoint("TOPLEFT", PAD, -y)
    row:SetPoint("RIGHT", content, "RIGHT", -PAD, 0)
    row.icon:SetTexture(r.state == "new" and ICON_NEW or ICON_ACTIVE)
    row.icon:SetDesaturated(r.locked or (r.state == "active" and not r.complete) or false)
    local mark = r.chain and (ns.ICONS[r.kind .. "Chain"] or "") or ""
    local lvl = r.level and r.level > 0 and ("[" .. r.level .. "] ") or ""
    row.title:SetText(mark .. lvl .. r.title)
    if r.state == "active" then
        row.title:SetTextColor(r.complete and 0.3 or 1, r.complete and 1 or 1, r.complete and 0.4 or 1)
        row.right:SetText("")
    else
        if r.locked then row.title:SetTextColor(0.6, 0.6, 0.6) else row.title:SetTextColor(1, 0.82, 0) end
        row.right:SetText(r.locked and "" or "|cffd9a54anew|r")
    end
    row.sub:SetText(SubText(r))
    row:Show()
end

function Refresh()
    if not db then return end
    if db.winHidden then frame:Hide() return end

    Collect()

    local total = 0
    for _, g in ipairs(groups) do total = total + #g.active + #g.new end
    titleText:SetText(("Dungeon Quests |cffffffff(%d)|r"):format(total))
    collapseText:SetText(db.winCollapsed and "+" or "-")
    filterText:SetText(db.winNotStarted and "All" or "Active")
    filterBtn:SetWidth(filterText:GetStringWidth() + 12)

    local y = PAD
    local usedRow, usedHead = 0, 0
    if not db.winCollapsed then
        for _, g in ipairs(groups) do
            usedHead = usedHead + 1
            local h = GetHead(usedHead)
            local folded = db.winFolded[g.key]
            h.key = g.key
            h:ClearAllPoints()
            h:SetPoint("TOPLEFT", PAD + 2, -(y + (usedHead > 1 and 4 or 0)))
            h:SetPoint("RIGHT", content, "RIGHT", -PAD, 0)
            h.fold:SetText(folded and "+" or "-")
            h.text:SetText((ns.ICONS[g.kind] or ns.ICONS.dungeon) .. g.name)
            local range = g.maxLvl > 0 and (g.minLvl == g.maxLvl and tostring(g.minLvl)
                or (g.minLvl .. "-" .. g.maxLvl)) or ""
            local counts = {}
            if #g.active > 0 then counts[#counts + 1] = #g.active .. " active" end
            if #g.new > 0 then counts[#counts + 1] = #g.new .. " new" end
            h.info:SetText(range .. (range ~= "" and "  " or "") .. table.concat(counts, ", "))
            h:Show()
            y = y + GROUP_H + (usedHead > 1 and 4 or 0)

            if not folded then
                for _, list in ipairs({ g.active, g.new }) do
                    for _, r in ipairs(list) do
                        usedRow = usedRow + 1
                        DrawRow(usedRow, r, y)
                        y = y + ROW_HEIGHT
                    end
                end
            end
        end
    end

    for i = usedRow + 1, #rows do rows[i]:Hide(); rows[i].data = nil end
    for i = usedHead + 1, #heads do heads[i]:Hide() end

    local empty = not db.winCollapsed and #groups == 0
    if empty then
        if not ns.QuestieReady() then
            emptyText:SetText("No dungeon quests in your log. Install Questie to also see dungeon quests you haven't started.")
        elseif db.winNotStarted and ns.IndexState() ~= "done" then
            emptyText:SetText("Reading Questie's quest data...")
        else
            emptyText:SetText("No dungeon quests to show.")
        end
    end
    emptyText:SetShown(empty)

    local contentH = empty and (PAD * 2 + emptyText:GetStringHeight()) or (y + PAD)
    content:SetHeight(contentH)
    local height = db.winCollapsed and HEADER_H or (HEADER_H + math.min(contentH, db.winMaxHeight))
    scroll:SetShown(not db.winCollapsed)
    frame:SetHeight(height)
    scroll:SetVerticalScroll(math.min(scroll:GetVerticalScroll(), scroll:GetVerticalScrollRange()))
    frame:Show()
end

---------------------------------------------------------------------------
-- Events (throttled; working out quests you can pick up isn't free)
---------------------------------------------------------------------------
local pending = false
local function QueueRefresh(delay)
    if pending or not db then return end
    pending = true
    C_Timer.After(delay or 0.5, function()
        pending = false
        Refresh()
    end)
end

ns.OnDataChanged = function() MarkDirty(); catalogue = nil; QueueRefresh(0.1) end

ns.OnDBReady = function(saved)
    db = saved
    for k, v in pairs(WIN_DEFAULTS) do
        if db[k] == nil then db[k] = type(v) == "table" and CopyTable(v) or v end
    end
    ApplyPosition()
end

local events = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "QUEST_LOG_UPDATE", "QUEST_ACCEPTED", "QUEST_REMOVED",
                     "PLAYER_LEVEL_UP" }) do
    events:RegisterEvent(e)
end
events:RegisterEvent("QUEST_TURNED_IN")
events:SetScript("OnEvent", function(_, event)
    -- Progress on objectives (QUEST_LOG_UPDATE) can't change what you can pick up.
    if event ~= "QUEST_LOG_UPDATE" then MarkDirty() end
    -- Questie records a turn-in a moment after the event.
    QueueRefresh(event == "QUEST_TURNED_IN" and 1.5 or 0.5)
end)

---------------------------------------------------------------------------
-- Slash commands, picked up by /dqm in DungeonQuestMarker.lua
---------------------------------------------------------------------------
ns.HandleSlash = function(cmd)
    if cmd == "show" then db.winHidden = false
    elseif cmd == "hide" then db.winHidden = true
    elseif cmd == "window" then db.winHidden = not db.winHidden
    elseif cmd == "unpin" then RemovePin(); Print("Pin removed.")
    elseif cmd == "reset" then
        db.winPoint = CopyTable(WIN_DEFAULTS.winPoint)
        db.winHidden, db.winCollapsed = false, false
        ApplyPosition()
        Print("Window position reset.")
    else
        return false
    end
    Refresh()
    return true
end

ns.SlashHelp = {
    "  /dqm window - show or hide the dungeon quest window (also: show, hide)",
    "  /dqm unpin - remove the map pin",
    "  /dqm reset - move the window back to its starting place",
}
