-- What's Here: quests you can turn in (all zones), profession trainers and recipe vendors
-- in the current zone, with a click-to-waypoint list. Data comes from QuestieDB.

local ADDON = ...
local LQ = _G.LibQuestieDB
local band = bit.band
local huge = math.huge

local TRAINER_FLAG = 16 -- QuestieDB npcFlags.TRAINER (Forever)
local RECIPE_CLASS = 9  -- item class "Recipe"
local MICRO_MAP = (Enum and Enum.UIMapType and Enum.UIMapType.Micro) or 5
local ROW_H = 32
local PAD = 10
local BAR_H = 25 -- matches the EllesmereUI shell title strip
local BOTTOM = 22

-- skillLine -> English trainer-subName stems (enUS client), recipe subclass, fallback label
local SKILLS = {
    [171] = { label = "Alchemy",        sub = 6,  stems = { "alchem" } },
    [164] = { label = "Blacksmithing",  sub = 4,  stems = { "blacksmith", "armorsmith", "weaponsmith" } },
    [333] = { label = "Enchanting",     sub = 8,  stems = { "enchant" } },
    [202] = { label = "Engineering",    sub = 3,  stems = { "engineer" } },
    [165] = { label = "Leatherworking", sub = 1,  stems = { "leatherwork", "leathercraft" } },
    [197] = { label = "Tailoring",      sub = 2,  stems = { "tailor" } },
    [755] = { label = "Jewelcrafting",  sub = 10, stems = { "jewelcraft" } },
    [185] = { label = "Cooking",        sub = 5,  stems = { "cook", "chef" } },
    [129] = { label = "First Aid",      sub = 7,  stems = { "first aid", "physician", "medic", "surgeon" } },
    [356] = { label = "Fishing",        sub = 9,  stems = { "fishing", "fisher" } },
    [182] = { label = "Herbalism",                stems = { "herbalis" } },
    [186] = { label = "Mining",                   stems = { "mining", "miner" } },
    [393] = { label = "Skinning",                 stems = { "skinn" } },
}
local SUB_TO_SKILL = {}
for line, s in pairs(SKILLS) do
    if s.sub then SUB_TO_SKILL[s.sub] = line end
end

-- Shopping categories: a favourite that always means "the best one I can use at my level".
-- Ammo is told apart by item class; QuestieDB has no food/drink type, so those are listed by id
-- (the standard vendor food and water, one item per kind and level band).
local PROJECTILE_CLASS = 6
local CATEGORIES = {
    { key = "arrows", label = "Arrows", words = { "arrows", "ammo", "ammunition", "quiver" }, class = PROJECTILE_CLASS, sub = 2 },
    { key = "bullets", label = "Bullets", words = { "bullets", "shots", "ammo", "ammunition" }, class = PROJECTILE_CLASS, sub = 3 },
    { key = "drink", label = "Drink", words = { "drink", "water", "mana" },
        ids = { 159, 1179, 1205, 1708, 1645, 8766 } },
    { key = "food", label = "Food", words = { "food", "bread", "meat", "cheese", "fruit", "fish", "mushroom" },
        ids = { 4540, 4541, 4542, 4544, 4601, 8950, 117, 2287, 3770, 3771, 4599, 8952, 2070, 414, 422, 1707, 3927,
            8932, 4536, 4537, 4538, 4539, 4602, 8953, 787, 4592, 4593, 4594, 21552, 8957, 4604, 4605, 4606, 4607, 4608, 8948 } },
}
local CATEGORY = {}
for _, c in ipairs(CATEGORIES) do CATEGORY[c.key] = c end
local STAR = "|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_1:13|t"

-- NPC services you can search for ("stable", "inn", …): QuestieDB npcFlags (classic values).
local TRACK = "Interface\\Minimap\\Tracking\\"
local SERVICES = {
    { key = "stable", label = "Stable Master", flag = 8192, icon = TRACK .. "StableMaster",
        words = { "stable master", "stablemaster", "pet stable" } },
    { key = "inn", label = "Innkeeper", flag = 128, icon = TRACK .. "Innkeeper", words = { "innkeeper", "hearthstone" } },
    { key = "flight", label = "Flight Master", flag = 8, icon = TRACK .. "FlightMaster",
        words = { "flight master", "flightmaster", "taxi", "gryphon", "wind rider", "hippogryph" } },
    { key = "repair", label = "Repair", flag = 16384, icon = TRACK .. "Repair", words = { "repair" } },
    { key = "bank", label = "Banker", flag = 256, icon = TRACK .. "Banker", words = { "banker" } },
    { key = "auction", label = "Auctioneer", flag = 4096, icon = TRACK .. "Auctioneer", words = { "auctioneer", "auction house" } },
}
local SERVICE = {}
for _, sv in ipairs(SERVICES) do SERVICE[sv.key] = sv end
-- Short words that must be typed in full ("inn" would otherwise match "innkeeper" only as a prefix anyway).
local SERVICE_EXACT = { inn = "inn", ah = "auction", bank = "bank", fly = "flight", stable = "stable", stables = "stable" }
local MAX_RESULTS = 30

local db
local charDb = { saved = {}, favs = {} } -- per character (WhatsHereCharDB)
-- /wh perf: where the time goes (cheap counters, always on)
local perf = { n = 0, total = 0, max = 0, t = {}, c = {}, ev = {} }
local function PerfAdd(key, ms) perf.t[key] = (perf.t[key] or 0) + ms end
local function PerfCount(key) perf.c[key] = (perf.c[key] or 0) + 1 end
local playerFaction = "A"
local zones = { areaToUi = {}, uiToArea = {}, parent = {} }
local index = { state = "waiting", trainers = {}, vendors = {}, goods = {}, goodsById = {}, services = {},
    recipeById = {} }
local query = "" -- search text, lower case
local mySkills = {}
local npcCache, objCache, knownCache = {}, {}, {}
local zoneCache = {}
local rows, model, offset = {}, {}, 0
local frame
local Refresh
local LearnStock, ApplyAllStock -- vendor stock seen at merchants, defined with the search
local ApplyNaowhVendors -- recipe vendors QuestieDB lacks, from NaowhForever's RecipeData
local naowhNpcs = {} -- npcId -> Naowh's { id, name, faction, uiMap, x, y } for NPCs QuestieDB lacks
local PlaceTitle, IsSide -- window layout helpers, defined with the window

local function Print(msg)
    DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99What's Here|r: " .. msg)
end

----------------------------------------------------------------------------------------------
-- Data
----------------------------------------------------------------------------------------------

local function Decode(src)
    if type(src) == "table" then return src end
    if type(src) ~= "string" then return {} end
    local chunk = loadstring(src)
    if not chunk then return {} end
    local ok, t = pcall(chunk)
    return (ok and type(t) == "table") and t or {}
end

local function LoadZones()
    local z = LQ.Support and LQ.Support.Get and LQ.Support.Get("ZoneDB")
    local p = z and z.private or {}
    local function merged(base, override)
        local t = Decode(p[base])
        for k, v in pairs(Decode(p[override])) do t[k] = v end
        return t
    end
    zones.areaToUi = merged("areaIdToUiMapId", "areaIdToUiMapIdOverride")
    zones.uiToArea = merged("uiMapIdToAreaId", "uiMapIdToAreaIdOverride")
    zones.parent = merged("subZoneToParentZone", "subZoneToParentZoneOverride")
end

local function AreaUi(area)
    local ui = zones.areaToUi[area]
    if ui and ui > 0 then return ui end
end

local function NpcInfo(id)
    local c = npcCache[id]
    if not c then
        local N = LQ.Npc
        c = {
            id = id,
            name = N.name(id) or ("NPC " .. id),
            sub = N.subName(id),
            spawns = N.spawns(id),
            zone = N.zoneID(id),
            faction = N.friendlyToFaction(id),
        }
        -- New Forever NPCs that QuestieDB doesn't have yet: Naowh's name, faction and spot.
        local nw = naowhNpcs[id]
        local area = nw and nw[4] and zones.uiToArea[nw[4]]
        if area and type(c.spawns) ~= "table" then
            c.name = N.name(id) or nw[2] or c.name
            c.faction = c.faction or nw[3]
            c.spawns = { [area] = { { nw[5], nw[6] } } }
            c.zone = c.zone or area
        end
        npcCache[id] = c
    end
    return c
end

local function ObjInfo(id)
    local c = objCache[id]
    if not c then
        local O = LQ.Object
        c = { id = id, name = O.name(id) or ("Object " .. id), spawns = O.spawns(id), zone = O.zoneID(id) }
        objCache[id] = c
    end
    return c
end

local function Friendly(info)
    return not info.faction or info.faction:find(playerFaction, 1, true) ~= nil
end

local function MatchSkill(subName)
    local s = subName:lower()
    for line, def in pairs(SKILLS) do
        for _, stem in ipairs(def.stems) do
            if s:find(stem, 1, true) then return line end
        end
    end
end

local function ScanProfessions()
    wipe(mySkills)
    if GetProfessions and GetProfessionInfo then
        for _, idx in pairs({ GetProfessions() }) do
            local name, _, rank, maxRank, _, _, line = GetProfessionInfo(idx)
            if line then mySkills[line] = { name = name, rank = rank, max = maxRank } end
        end
    end
    if not next(mySkills) and GetNumSkillLines and GetSkillLineInfo then
        for i = 1, GetNumSkillLines() do
            local name, header, _, rank, _, _, maxRank = GetSkillLineInfo(i)
            if name and not header then
                for line, def in pairs(SKILLS) do
                    if def.label == name then mySkills[line] = { name = name, rank = rank, max = maxRank } end
                end
            end
        end
    end
    wipe(zoneCache)
end

local function SkillName(line)
    return (mySkills[line] and mySkills[line].name) or (SKILLS[line] and SKILLS[line].label) or "?"
end

-- One pass over every NPC and item, spread over frames: trainer list + vendor -> recipes.
local function BuildIndex()
    index.state = "building"
    local co = coroutine.create(function()
        local N, I = LQ.Npc, LQ.Item
        local ids = N.GetAllIds()
        for i = 1, #ids do
            local id = ids[i]
            local flags = N.npcFlags(id)
            if flags and flags > 0 then
                for _, sv in ipairs(SERVICES) do
                    if band(flags, sv.flag) ~= 0 then
                        local list = index.services[sv.key]
                        if not list then
                            list = {}
                            index.services[sv.key] = list
                        end
                        list[#list + 1] = id
                    end
                end
            end
            if flags and band(flags, TRAINER_FLAG) ~= 0 then
                local sub = N.subName(id)
                local line = sub and MatchSkill(sub)
                if line then index.trainers[#index.trainers + 1] = { id = id, skill = line } end
            end
            if i % 250 == 0 then coroutine.yield() end
        end
        ids = I.GetAllIds()
        for i = 1, #ids do
            local id = ids[i]
            local class = I.class(id)
            local vendors = I.vendors(id)
            if vendors and #vendors > 0 then
                -- Everything an NPC sells, for the search and the shopping list.
                local name = I.name(id)
                if name then
                    local g = { id = id, name = name, lname = name:lower(), class = class, sub = I.subClass(id),
                        req = I.requiredLevel(id) or 0, ilvl = I.itemLevel(id) or 0, v = vendors }
                    index.goods[#index.goods + 1] = g
                    index.goodsById[id] = g
                end
            end
            if class == RECIPE_CLASS then
                local line = SUB_TO_SKILL[I.subClass(id) or -1]
                if not line then vendors = nil end
                if vendors and #vendors > 0 then
                    local spell = I.teachesSpell(id)
                    local rec = { id = id, skill = line, spell = (spell and spell > 0) and spell or nil, name = I.name(id) }
                    index.recipeById[id] = rec
                    for _, v in ipairs(vendors) do
                        local list = index.vendors[v]
                        if not list then
                            list = {}
                            index.vendors[v] = list
                        end
                        list[#list + 1] = rec
                    end
                end
            end
            if i % 250 == 0 then coroutine.yield() end
        end
    end)
    local driver = CreateFrame("Frame")
    driver:SetScript("OnUpdate", function(self)
        local start = debugprofilestop()
        while debugprofilestop() - start < 6 do
            local ok, err = coroutine.resume(co)
            if not ok then
                index.state = "error"
                self:SetScript("OnUpdate", nil)
                geterrorhandler()(err)
                Refresh()
                return
            end
            if coroutine.status(co) == "dead" then
                index.state = "ready"
                ApplyNaowhVendors()
                ApplyAllStock()
                self:SetScript("OnUpdate", nil)
                wipe(zoneCache)
                Refresh()
                return
            end
        end
    end)
end

----------------------------------------------------------------------------------------------
-- Positions
----------------------------------------------------------------------------------------------

local function WorldPos(ui, x, y) -- x, y in 0..1
    if not (C_Map.GetWorldPosFromMapPos and CreateVector2D) then return end
    PerfCount("worldPos")
    local ok, inst, pos = pcall(C_Map.GetWorldPosFromMapPos, ui, CreateVector2D(x, y))
    if ok and inst and pos then
        local wx, wy = pos:GetXY()
        return inst, wx, wy
    end
end

local function ZoneName(ui)
    local info = ui and C_Map.GetMapInfo(ui)
    return info and info.name or "?"
end

local function CurrentZone()
    local ui = C_Map.GetBestMapForUnit("player")
    if not ui then return nil end
    local info = C_Map.GetMapInfo(ui)
    while info and info.mapType == MICRO_MAP and info.parentMapID and info.parentMapID > 0 do
        ui = info.parentMapID
        info = C_Map.GetMapInfo(ui)
    end
    local cur = { ui = ui, area = zones.uiToArea[ui], name = (info and info.name) or GetRealZoneText() }
    local pos = C_Map.GetPlayerMapPosition(ui, "player")
    if pos then
        local px, py = pos:GetXY()
        cur.inst, cur.wx, cur.wy = WorldPos(ui, px, py)
    end
    return cur
end

local function InZone(area, cur)
    if not cur then return false end
    return area == cur.area or (cur.area and zones.parent[area] == cur.area) or AreaUi(area) == cur.ui
end

-- NPC spawn points never move, so their world positions are looked up once.
local worldCache = {}
local function SpawnWorldPos(ui, x, y) -- x, y in 0..100
    local key = (ui * 10001 + math.floor(x * 100 + 0.5)) * 10001 + math.floor(y * 100 + 0.5)
    local c = worldCache[key]
    if c == nil then
        local inst, wx, wy = WorldPos(ui, x / 100, y / 100)
        c = inst and { inst, wx, wy } or false
        worldCache[key] = c
    end
    if c then return c[1], c[2], c[3] end
end

local function Distance(cur, ui, x, y)
    if not (cur and cur.wx) then return nil end
    local inst, wx, wy = SpawnWorldPos(ui, x, y)
    if not inst or inst ~= cur.inst then return nil end
    local dx, dy = wx - cur.wx, wy - cur.wy
    return math.sqrt(dx * dx + dy * dy)
end

local function Better(a, b)
    if not b then return true end
    if a.here ~= b.here then return a.here end
    return (a.dist or huge) < (b.dist or huge)
end

-- Closest spawn in the current zone; otherwise (unless onlyHere) one in the NPC's main zone.
local function BestSpawn(spawns, cur, preferArea, onlyHere)
    if type(spawns) ~= "table" then return nil end
    local best, fallback
    for area, coords in pairs(spawns) do
        local ui = AreaUi(area)
        if ui and type(coords) == "table" then
            local here = InZone(area, cur)
            for _, c in ipairs(coords) do
                local x, y = c[1], c[2]
                if x and y and x >= 0 and y >= 0 then
                    if here then
                        local cand = { area = area, ui = ui, x = x, y = y, here = true, dist = Distance(cur, ui, x, y) }
                        if Better(cand, best) then best = cand end
                    elseif not onlyHere and (not fallback or (area == preferArea and fallback.area ~= preferArea)) then
                        fallback = { area = area, ui = ui, x = x, y = y }
                    end
                end
            end
        end
    end
    return best or fallback
end

----------------------------------------------------------------------------------------------
-- Lists
----------------------------------------------------------------------------------------------

local function HasDbObjectives(q)
    local o = LQ.Quest.objectives(q)
    if type(o) == "table" then
        for _, v in pairs(o) do
            if type(v) == "table" and next(v) then return true end
        end
    end
    return LQ.Quest.triggerEnd(q) ~= nil
end

local function ReadyForTurnIn(q)
    if C_QuestLog.IsFailed and C_QuestLog.IsFailed(q) then return false end
    if C_QuestLog.ReadyForTurnIn and C_QuestLog.ReadyForTurnIn(q) then return true end
    if C_QuestLog.IsComplete and C_QuestLog.IsComplete(q) then return true end
    -- "Deliver / talk to" quests have nothing to complete.
    local objs = C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(q)
    if (not objs or #objs == 0) and LQ.Quest.Exists(q) and not HasDbObjectives(q) then return true end
    return false
end

local function CollectTurnIns(cur)
    local out = {}
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        local q = info and not info.isHeader and info.questID
        if q and q > 0 and ReadyForTurnIn(q) then
            local e = { kind = "quest", quest = q, title = info.title or ("Quest " .. q), level = info.level }
            local fb = LQ.Quest.finishedBy(q)
            if type(fb) == "table" then
                local function consider(target, npc)
                    local s = BestSpawn(target.spawns, cur, target.zone)
                    if s and Better(s, e.loc) then e.loc, e.who, e.whoNpc = s, target.name, npc end
                    if not e.who then e.who, e.whoNpc = target.name, npc end
                end
                for _, id in ipairs(fb[1] or {}) do consider(NpcInfo(id), true) end
                for _, id in ipairs(fb[2] or {}) do consider(ObjInfo(id), false) end
            end
            if e.loc then e.loc.zoneName = ZoneName(e.loc.ui) end
            out[#out + 1] = e
        end
    end
    table.sort(out, function(a, b)
        local ah, bh = a.loc and a.loc.here or false, b.loc and b.loc.here or false
        if ah ~= bh then return ah end
        if ah then return (a.loc.dist or huge) < (b.loc.dist or huge) end
        local az = a.loc and a.loc.zoneName or "~"
        local bz = b.loc and b.loc.zoneName or "~"
        if az ~= bz then return az < bz end
        return a.title < b.title
    end)
    return out
end

-- Trainers and recipe vendors with a spawn in this zone (cached per map; distances recomputed).
-- Quest goals: where to do the unfinished parts of the quests in your log.
-- Targets come from QuestieDB (mobs to kill, objects to use, item drop sources, explore spots);
-- progress comes from the game's own objective lines, matched by name.
local MAX_SOURCES = 30 -- item drop sources considered per item
local targetCache, goalPoints = {}, {}

local function QuestTargets(q)
    local list = targetCache[q]
    if list then return list end
    list = {}
    local function add(name, spawns, match)
        if type(spawns) == "table" and next(spawns) then
            local m = {}
            for _, s in ipairs(match) do
                if type(s) == "string" and s ~= "" then m[#m + 1] = s:lower() end
            end
            list[#list + 1] = { name = name, spawns = spawns, match = m }
        end
    end
    local o = LQ.Quest.objectives(q)
    if type(o) == "table" then
        for _, t in ipairs(o[1] or {}) do
            local n = NpcInfo(t[1])
            add(n.name, n.spawns, { n.name, t[2] })
        end
        for _, t in ipairs(o[2] or {}) do
            local n = ObjInfo(t[1])
            add(t[2] or n.name, n.spawns, { n.name, t[2] })
        end
        for _, t in ipairs(o[3] or {}) do
            local item = LQ.Item.name(t[1]) or ("Item " .. t[1])
            local match = { item, t[2] }
            local count = 0
            for _, id in ipairs(LQ.Item.npcDrops(t[1]) or {}) do
                count = count + 1
                if count > MAX_SOURCES then break end
                local n = NpcInfo(id)
                add(n.name, n.spawns, match)
            end
            for _, id in ipairs(LQ.Item.objectDrops(t[1]) or {}) do
                count = count + 1
                if count > MAX_SOURCES then break end
                local n = ObjInfo(id)
                add(n.name, n.spawns, match)
            end
        end
        for _, t in ipairs(o[5] or {}) do
            local base = NpcInfo(t[2])
            for _, id in ipairs(t[1] or {}) do
                local n = NpcInfo(id)
                add(n.name, n.spawns, { base.name, t[3], n.name })
            end
        end
    end
    local trig = LQ.Quest.triggerEnd(q)
    if type(trig) == "table" then add(trig[1] or "Explore", trig[2], { trig[1] }) end
    targetCache[q] = list
    return list
end

-- The game objective line a target belongs to ("Durotar Tiger Fur: 2/4"), if any.
local function MatchObjective(objs, target)
    for _, ob in ipairs(objs) do
        local text = ob.text and ob.text:lower()
        if text then
            for _, m in ipairs(target.match) do
                if text:find(m, 1, true) then return ob end
            end
        end
    end
end

-- Every target spawn point inside the current zone, per quest (static data, cached per map).
local function PointsHere(q, cur)
    local zc = goalPoints[cur.ui]
    if not zc then
        zc = {}
        goalPoints[cur.ui] = zc
    end
    local pts = zc[q]
    if pts then return pts end
    pts = {}
    for _, t in ipairs(QuestTargets(q)) do
        for area, coords in pairs(t.spawns) do
            local ui = AreaUi(area)
            if ui and type(coords) == "table" and InZone(area, cur) then
                for _, c in ipairs(coords) do
                    local x, y = c[1], c[2]
                    if x and y and x >= 0 and y >= 0 then pts[#pts + 1] = { t = t, area = area, ui = ui, x = x, y = y } end
                end
            end
        end
    end
    zc[q] = pts
    return pts
end

-- Nearest unfinished goal of quest q: in this zone, or (anywhere = true) wherever it is.
local function NearestGoal(q, cur, anywhere)
    local objs = (C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(q)) or {}
    local open = {}
    for _, t in ipairs(QuestTargets(q)) do
        local ob = MatchObjective(objs, t)
        if not (ob and ob.finished) then open[t] = ob or false end
    end
    if not next(open) then return nil end
    local best, bestD
    if cur then
        for _, p in ipairs(PointsHere(q, cur)) do
            if open[p.t] ~= nil then
                local d = Distance(cur, p.ui, p.x, p.y) or huge
                if not best or d < bestD then best, bestD = p, d end
            end
        end
    end
    local loc, target
    if best then
        target = best.t
        loc = { area = best.area, ui = best.ui, x = best.x, y = best.y, here = true, dist = bestD < huge and bestD or nil }
    elseif anywhere then
        -- Not in this zone: point at the target with the most spawns (the main mob, not a rare drop).
        local most = -1
        for t in pairs(open) do
            if not t.count then
                t.count = 0
                for _, coords in pairs(t.spawns) do
                    if type(coords) == "table" then t.count = t.count + #coords end
                end
            end
            if t.count > most then
                local s = BestSpawn(t.spawns, cur, nil, false)
                if s then loc, target, most = s, t, t.count end
            end
        end
    end
    if not loc then return nil end
    loc.zoneName = ZoneName(loc.ui)
    local ob = open[target]
    return { loc = loc, what = target.name, progress = ob and ob.text or nil, objectives = objs }
end

local function CollectGoals(cur, skip)
    local out = {}
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        local q = info and not info.isHeader and info.questID
        if q and q > 0 and not skip[q] and not ReadyForTurnIn(q)
            and not (C_QuestLog.IsFailed and C_QuestLog.IsFailed(q)) then
            local g = NearestGoal(q, cur, false)
            if g then
                g.kind, g.quest, g.title, g.level = "goal", q, info.title or ("Quest " .. q), info.level
                out[#out + 1] = g
            end
        end
    end
    table.sort(out, function(a, b) return (a.loc.dist or huge) < (b.loc.dist or huge) end)
    return out
end

local function ZoneCandidates(cur)
    local key = cur.ui
    local c = zoneCache[key]
    if c then return c end
    PerfCount("zoneScan")
    c = { trainers = {}, vendors = {} }
    if index.state ~= "ready" then return c end
    for _, t in ipairs(index.trainers) do
        if mySkills[t.skill] then
            local n = NpcInfo(t.id)
            if Friendly(n) and BestSpawn(n.spawns, cur, nil, true) then
                c.trainers[#c.trainers + 1] = { npc = n, skill = t.skill }
            end
        end
    end
    for vid, recs in pairs(index.vendors) do
        local relevant
        for _, r in ipairs(recs) do
            if mySkills[r.skill] then
                relevant = relevant or {}
                relevant[#relevant + 1] = r
            end
        end
        if relevant then
            local n = NpcInfo(vid)
            if Friendly(n) and BestSpawn(n.spawns, cur, nil, true) then
                c.vendors[#c.vendors + 1] = { npc = n, recipes = relevant }
            end
        end
    end
    zoneCache[key] = c
    return c
end

local KNOWN_TEXT = ITEM_SPELL_KNOWN
local function RecipeKnown(r)
    local cached = knownCache[r.id]
    if cached == true then return true end
    if cached and GetTime() - cached < 30 then return false end -- re-check unknown ones now and then
    local known = (r.spell and IsPlayerSpell and IsPlayerSpell(r.spell)) or false
    if not known and C_TooltipInfo and C_TooltipInfo.GetItemByID and KNOWN_TEXT then
        PerfCount("tooltipScan")
        local data = C_TooltipInfo.GetItemByID(r.id)
        if data and data.lines then
            for _, l in ipairs(data.lines) do
                if l.leftText == KNOWN_TEXT then
                    known = true
                    break
                end
            end
        end
    end
    knownCache[r.id] = known or GetTime()
    return known
end

local function Learnable(id)
    if C_Item and C_Item.IsUsableItem then return C_Item.IsUsableItem(id) and true or false end
    return IsUsableItem and IsUsableItem(id) and true or false
end

local function ItemName(r)
    local n = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(r.id)
    if not n and C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(r.id) end
    return n or r.name or ("Item " .. r.id)
end

local function ItemIcon(id)
    if C_Item and C_Item.GetItemIconByID then return C_Item.GetItemIconByID(id) end
    return GetItemIcon and GetItemIcon(id)
end

local function ItemColor(id)
    local q = id and C_Item and C_Item.GetItemQualityByID and C_Item.GetItemQualityByID(id)
    local c = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
    if c and c.hex then return c.hex end
    return "|cffffffff"
end

local function ByDistance(a, b)
    if (a.loc.dist or huge) ~= (b.loc.dist or huge) then return (a.loc.dist or huge) < (b.loc.dist or huge) end
    return a.name < b.name
end

-- What a trainer can teach you right now, from NaowhForever_Professions' RecipeData
-- (per-trainer recipe and rank lists with skill/level requirements). nil = cannot tell.
local RANK_LEVEL = { [150] = 10, [225] = 20, [300] = 35 }
local GATHERING = { [182] = true, [393] = true } -- no own data; ranks follow Mining's
local trainerIdx, spellKnown = {}, {}

local function NaowhData(line)
    local ns = _G.NaowhForever
    local rd = ns and ns.RecipeData
    if type(rd) ~= "table" then return nil end
    if rd[line] then return rd[line] end
    if GATHERING[line] and rd[186] then return { ranks = rd[186].ranks, gathering = true } end
end

local function TrainerIndex(data, line, npcId)
    local m = trainerIdx[line]
    if not m then
        m = {}
        for i, t in ipairs(data.trainers or {}) do m[t[1]] = i end
        trainerIdx[line] = m
    end
    return m[npcId]
end

local function Teaches(list, idx)
    if not list then return true end
    for _, v in ipairs(list) do
        if v == idx then return true end
    end
    return false
end

local function SpellKnown(spell)
    local c = spellKnown[spell]
    if c == true then return true end
    if c and GetTime() - c < 10 then return false end
    local known = (IsPlayerSpell and IsPlayerSpell(spell))
        or (C_SpellBook and C_SpellBook.IsSpellKnown and C_SpellBook.IsSpellKnown(spell)) or false
    PerfCount("spellCheck")
    if not known and C_TradeSkillUI and C_TradeSkillUI.GetRecipeInfo then
        local ok, info = pcall(C_TradeSkillUI.GetRecipeInfo, spell)
        known = (ok and info and info.learned) and true or false
    end
    spellKnown[spell] = known or GetTime()
    return known
end

local function TrainerOffer(line, npcId)
    local data, sk = NaowhData(line), mySkills[line]
    if not (data and sk) then return nil end
    local idx = not data.gathering and TrainerIndex(data, line, npcId)
    if not data.gathering and not idx then return nil end
    local rank_, maxRank = sk.rank or 0, sk.max or 0
    local offer = { recipes = {}, cost = 0 }
    for _, r in ipairs(data.ranks or {}) do
        if r.cap > maxRank then
            if not r.item and not r.quest and rank_ >= r.skill
                and UnitLevel("player") >= (r.level or RANK_LEVEL[r.cap] or 0)
                and (data.gathering or Teaches(r.t, idx)) then
                offer.rank = r
                offer.cost = offer.cost + (r.cost or 0)
            end
            break
        end
    end
    if not data.gathering then
        for _, r in ipairs(data.recipes or {}) do
            if r.source == "trainer" and r.spell and (r.skill or 0) <= rank_ and Teaches(r.t, idx)
                and not SpellKnown(r.spell) then
                offer.recipes[#offer.recipes + 1] = r
                offer.cost = offer.cost + (r.cost or 0)
            end
        end
    end
    return offer
end

-- Recipe item -> Naowh recipe entry (exact skill requirement, craft spell, vendor prices).
local naowhRecipes
local function NaowhRecipe(itemId)
    if not naowhRecipes then
        local ns = _G.NaowhForever
        if not (ns and type(ns.RecipeData) == "table") then return nil end
        naowhRecipes = {}
        for _, data in pairs(ns.RecipeData) do
            for _, r in ipairs(data.recipes or {}) do
                if r.recipe then naowhRecipes[r.recipe] = r end
            end
        end
    end
    return naowhRecipes[itemId]
end

local function VendorPrice(nr, vendorId)
    local any
    for _, v in ipairs(nr and nr.vendors or {}) do
        if v[1] == vendorId then return v[7] end
        any = any or v[7]
    end
    return any -- recipes cost the same at every vendor that sells them
end

-- Recipe price: exact when seen at a merchant (saved account-wide) or listed by Naowh;
-- otherwise estimated from the item's sell price (vendors charge four times it).
local function RecipePrice(itemId, nr, vendorId)
    local seen = db.prices and db.prices[itemId]
    if seen then return seen, false end
    local listed = VendorPrice(nr, vendorId)
    if listed then return listed, false end
    local sell = C_Item and C_Item.GetItemInfo and select(11, C_Item.GetItemInfo(itemId))
    if not sell and GetItemInfo then sell = select(11, GetItemInfo(itemId)) end
    if sell and sell > 0 then return sell * 4, true end
end

-- Remember what the open merchant charges for recipes (exact, incl. reputation discount).
local function MerchantNpcId()
    local guid = UnitGUID and UnitGUID("npc")
    if not guid then return nil end
    local kind, _, _, _, _, id = strsplit("-", guid)
    if kind == "Creature" then return tonumber(id) end
end

local function ScanMerchant()
    local n = GetMerchantNumItems and GetMerchantNumItems() or 0
    local stock = {}
    for i = 1, n do
        local id = GetMerchantItemID and GetMerchantItemID(i)
        if id then stock[id] = true end
        local instant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
        local classID = id and instant and select(6, instant(id))
        if classID == RECIPE_CLASS then
            local price, quantity
            if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
                local info = C_MerchantFrame.GetItemInfo(i)
                price, quantity = info and info.price, info and info.stackCount
            elseif GetMerchantItemInfo then
                local _, _, p, q = GetMerchantItemInfo(i)
                price, quantity = p, q
            end
            if price and price > 0 then db.prices[id] = math.floor(price / math.max(quantity or 1, 1) + 0.5) end
        end
    end
    -- What this vendor really sells overrides QuestieDB (which lists some vendors wrongly).
    local npc = MerchantNpcId()
    if npc and n > 0 and next(stock) then
        local st = db.stock[npc] or {} -- merged: a sold-out limited item may be missing on one visit
        for id in pairs(stock) do st[id] = true end
        db.stock[npc] = st
        LearnStock(npc, st)
    end
end

local function Money(copper)
    if GetCoinTextureString then return GetCoinTextureString(copper) end
    return ("%dg %ds %dc"):format(copper / 10000, (copper / 100) % 100, copper % 100)
end

-- Compact coloured price for list rows: "1g 50s", "75s", "40c".
local function ShortMoney(copper)
    local g, sv, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
    local parts = {}
    if g > 0 then parts[#parts + 1] = "|cffffd700" .. g .. "g|r" end
    if sv > 0 then parts[#parts + 1] = "|cffc7c7cf" .. sv .. "s|r" end
    if c > 0 or #parts == 0 then parts[#parts + 1] = "|cffeda55f" .. c .. "c|r" end
    return table.concat(parts, " ")
end

local function RankTitle(line, r)
    return r.name or ((({ [150] = "Journeyman", [225] = "Expert", [300] = "Artisan" })[r.cap] or "New rank") .. " " .. SkillName(line))
end

local function CollectZone(cur)
    local cand = ZoneCandidates(cur)
    local trainers, vendors = {}, {}
    for _, t in ipairs(cand.trainers) do
        local offer = TrainerOffer(t.skill, t.npc.id)
        local worthIt = not offer or offer.rank or #offer.recipes > 0 -- unknown data: keep showing
        local loc = worthIt and BestSpawn(t.npc.spawns, cur, nil, true)
        if loc then
            trainers[#trainers + 1] = { kind = "trainer", name = t.npc.name, sub = t.npc.sub, skill = t.skill,
                offer = offer, loc = loc }
        end
    end
    for _, v in ipairs(cand.vendors) do
        local recipes = {}
        for _, r in ipairs(v.recipes) do
            -- Only recipes you do not know yet and can learn right now (skill high enough).
            -- Naowh's data gives the exact requirement; the game's IsUsableItem is only a fallback
            -- (it says "no" for recipes whose item data is not loaded yet).
            local name, nr = ItemName(r), NaowhRecipe(r.id)
            local learnable, known
            if nr then
                local sk = mySkills[r.skill]
                learnable = sk ~= nil and (sk.rank or 0) >= (nr.skill or 0)
                known = learnable and ((nr.spell and SpellKnown(nr.spell)) or RecipeKnown(r))
            else
                learnable = Learnable(r.id)
                known = learnable and RecipeKnown(r)
            end
            if learnable and not known then
                recipes[#recipes + 1] = { id = r.id, skill = r.skill, name = name, req = nr and nr.skill,
                    price = nil, approx = nil }
                local rec = recipes[#recipes]
                rec.price, rec.approx = RecipePrice(r.id, nr, v.npc.id)
            end
        end
        local loc = #recipes > 0 and BestSpawn(v.npc.spawns, cur, nil, true)
        if loc then
            table.sort(recipes, function(a, b) return a.name < b.name end)
            vendors[#vendors + 1] = { kind = "vendor", name = v.npc.name, sub = v.npc.sub, recipes = recipes, loc = loc }
        end
    end
    table.sort(trainers, ByDistance)
    table.sort(vendors, ByDistance)
    return trainers, vendors
end

----------------------------------------------------------------------------------------------
-- Vendor search and shopping list
----------------------------------------------------------------------------------------------

-- a before b: a known distance (same continent) first, then the current zone, then anything.
local function Closer(a, b)
    if not b then return true end
    if not a then return false end
    if (a.dist ~= nil) ~= (b.dist ~= nil) then return a.dist ~= nil end
    if a.dist then return a.dist < b.dist end
    if a.here ~= b.here then return a.here and true or false end
    return false
end

-- Nearest spawn of an NPC, measured across zone borders on the same continent.
local function NearSpawn(spawns, cur)
    if type(spawns) ~= "table" then return nil end
    local best
    for area, coords in pairs(spawns) do
        local ui = AreaUi(area)
        if ui and type(coords) == "table" then
            for _, c in ipairs(coords) do
                local x, y = c[1], c[2]
                if x and y and x >= 0 and y >= 0 then
                    local d = Distance(cur, ui, x, y)
                    local here = InZone(area, cur)
                    if not best or (d and (not best.dist or d < best.dist)) or (not d and not best.dist and here and not best.here) then
                        best = { area = area, ui = ui, x = x, y = y, dist = d, here = here }
                    end
                end
            end
        end
    end
    return best
end

-- Seen at the merchant: true = sells it, false = doesn't, nil = never opened that vendor.
local function SeenSelling(vid, itemId)
    local st = itemId and db.stock[vid]
    if not st then return nil end
    return st[itemId] == true
end

-- Friendly vendors of an item with their nearest spawn, nearest first (limit = how many).
local function VendorsOf(g, cur, limit)
    local out = {}
    for _, vid in ipairs(g.v) do
        local n = NpcInfo(vid)
        if Friendly(n) and SeenSelling(vid, g.id) ~= false then
            local loc = NearSpawn(n.spawns, cur)
            if loc then out[#out + 1] = { npc = n, loc = loc } end
        end
    end
    table.sort(out, function(a, b)
        if Closer(a.loc, b.loc) and not Closer(b.loc, a.loc) then return true end
        if Closer(b.loc, a.loc) and not Closer(a.loc, b.loc) then return false end
        return a.npc.name < b.npc.name
    end)
    if limit then
        for i = #out, limit + 1, -1 do out[i] = nil end
    end
    return out
end

local function HereCount(list)
    local c = 0
    for _, v in ipairs(list) do
        if v.loc.here then c = c + 1 end
    end
    return c
end

local function NearestVendor(g, cur)
    local best, bestLoc
    for _, vid in ipairs(g.v) do
        local n = NpcInfo(vid)
        if Friendly(n) and SeenSelling(vid, g.id) ~= false then
            local loc = NearSpawn(n.spawns, cur)
            if loc and Closer(loc, bestLoc) and not Closer(bestLoc, loc) then best, bestLoc = n, loc end
        end
    end
    return best, bestLoc
end

local catItems = {}
local searchCache = { text = nil, list = nil, more = 0 }

do -- stock and Naowh vendor merging (own block: the main chunk is near Lua's 200-local limit)
-- Credit `npc` with selling `itemId` in the vendor search (a new item entry if needed).
local function AddSeller(itemId, npc)
    local g = index.goodsById[itemId]
    if not g then
        local name = LQ.Item.name(itemId)
        if not name then return false end
        g = { id = itemId, name = name, lname = name:lower(), class = LQ.Item.class(itemId),
            sub = LQ.Item.subClass(itemId), req = LQ.Item.requiredLevel(itemId) or 0,
            ilvl = LQ.Item.itemLevel(itemId) or 0, v = {} }
        index.goods[#index.goods + 1] = g
        index.goodsById[itemId] = g
    end
    for _, v in ipairs(g.v) do
        if v == npc then return false end
    end
    local v = { unpack(g.v) } -- QuestieDB's own table stays untouched
    v[#v + 1] = npc
    g.v = v
    return true
end

-- Credit `npc` with selling the recipe `itemId` in the Recipes section.
local function AddRecipeVendor(npc, itemId, line, spell)
    local rec = index.recipeById[itemId]
    if not rec then
        local I = LQ.Item
        line = line or (I.class(itemId) == RECIPE_CLASS and SUB_TO_SKILL[I.subClass(itemId) or -1])
        if not line then return false end
        local ts = I.teachesSpell(itemId)
        rec = { id = itemId, skill = line, spell = (ts and ts > 0) and ts or nil, name = I.name(itemId) }
        index.recipeById[itemId] = rec
    end
    rec.spell = rec.spell or spell
    local list = index.vendors[npc]
    if not list then
        list = {}
        index.vendors[npc] = list
    end
    for _, r in ipairs(list) do
        if r == rec then return false end
    end
    list[#list + 1] = rec
    return true
end

local function StockChanged()
    wipe(catItems)
    wipe(zoneCache)
    searchCache.text = nil
end

-- Add a vendor seen selling items QuestieDB doesn't credit it with.
LearnStock = function(npc, stock)
    if index.state ~= "ready" then return end
    local changed = false
    for itemId in pairs(stock) do
        if AddSeller(itemId, npc) then changed = true end
        if AddRecipeVendor(npc, itemId) then changed = true end
    end
    if changed then StockChanged() end
end

-- NaowhForever_Professions lists where each recipe is sold, including new Forever recipes that
-- QuestieDB has no vendor for (Qia's Recipe: Savory Stag Sliders). Reading RecipeData makes
-- Naowh load its load-on-demand data addon.
ApplyNaowhVendors = function()
    local ns = _G.NaowhForever
    local ok, rd = pcall(function() return ns and ns.RecipeData end)
    if not ok or type(rd) ~= "table" then return end
    local changed = false
    for line, data in pairs(rd) do
        if SKILLS[line] and type(data) == "table" then
            for _, r in ipairs(data.recipes or {}) do
                if r.recipe and type(r.vendors) == "table" then
                    for _, v in ipairs(r.vendors) do
                        local npc = v[1]
                        if npc then
                            if not naowhNpcs[npc] then
                                naowhNpcs[npc] = v
                                npcCache[npc] = nil
                            end
                            if AddRecipeVendor(npc, r.recipe, line, r.spell) then changed = true end
                            if AddSeller(r.recipe, npc) then changed = true end
                        end
                    end
                end
            end
        end
    end
    if changed then StockChanged() end
end
end

ApplyAllStock = function()
    for npc, stock in pairs(db.stock) do LearnStock(npc, stock) end
end
local function CategoryItems(cat)
    local list = catItems[cat.key]
    if list then return list end
    list = {}
    if cat.ids then
        for _, id in ipairs(cat.ids) do
            if index.goodsById[id] then list[#list + 1] = index.goodsById[id] end
        end
    else
        for _, g in ipairs(index.goods) do
            if g.class == cat.class and g.sub == cat.sub then list[#list + 1] = g end
        end
    end
    table.sort(list, function(a, b)
        if a.req ~= b.req then return a.req > b.req end
        return a.ilvl > b.ilvl
    end)
    catItems[cat.key] = list
    return list
end

-- Best item of a category for your level, bought at the nearest vendor. Level bands go from the
-- best down; a band only sold far away (another continent) gives way to the next one that is
-- sold on this continent, so the pick stays practical.
local function BestInCategory(cat, cur)
    local level = UnitLevel and UnitLevel("player") or 60
    local list = CategoryItems(cat)
    local first
    local i = 1
    while i <= #list do
        local band_ = list[i].req
        local bestG, bestN, bestLoc
        while i <= #list and list[i].req == band_ do
            local g = list[i]
            if g.req <= level then
                local n, loc = NearestVendor(g, cur)
                if n and Closer(loc, bestLoc) and not Closer(bestLoc, loc) then bestG, bestN, bestLoc = g, n, loc end
            end
            i = i + 1
        end
        if bestG then
            if bestLoc.dist or bestLoc.here then return bestG, bestN, bestLoc end
            first = first or { bestG, bestN, bestLoc }
        end
    end
    if first then return first[1], first[2], first[3] end
end

local function FavIndex(kind, key)
    for i, f in ipairs(charDb.favs) do
        if f[kind] == key then return i end
    end
end

local function FavKey(e)
    if e.svc then return "svc", e.svc.key end
    if e.cat then return "cat", e.cat.key end
    return "item", e.id
end

local function ToggleFav(e)
    local kind, key = FavKey(e)
    local i = FavIndex(kind, key)
    local label = (e.svc and ("nearest " .. e.svc.label:lower())) or (e.cat and ("best " .. e.cat.label:lower() .. " for your level")) or e.name
    if i then
        table.remove(charDb.favs, i)
        Print("removed from Shopping: " .. label)
    else
        charDb.favs[#charDb.favs + 1] = { [kind] = key }
        Print("added to Shopping: " .. label)
    end
end

-- Nearest friendly NPC offering a service; `good` lets the tooltip list the others.
local function ServiceEntry(sv, cur)
    local good = { v = index.services[sv.key] or {} }
    local list = VendorsOf(good, cur)
    local first = list[1]
    local n, loc = first and first.npc, first and first.loc
    if loc then loc.zoneName = ZoneName(loc.ui) end
    return { kind = "npc", svc = sv, name = n and n.name or sv.label, who = n and n.name, sub = n and n.sub,
        loc = loc, good = good, fav = FavIndex("svc", sv.key) ~= nil, sellers = list, hereCount = HereCount(list) }
end

-- Clicked item/service rows fold out every vendor in this zone (or the nearest few elsewhere).
local expanded = {}
local MAX_SELLERS = 20
local function ExpandKey(e)
    if e.svc then return "svc:" .. e.svc.key end
    if e.cat then return "cat:" .. e.cat.key end
    return "item:" .. tostring(e.id)
end

local function AddWithSellers(e)
    model[#model + 1] = e
    if not (e.sellers and expanded[ExpandKey(e)]) then return end
    local n = 0
    for _, v in ipairs(e.sellers) do
        if e.hereCount > 0 and not v.loc.here then break end -- sorted nearest first: here ones come first
        if n >= (e.hereCount > 0 and MAX_SELLERS or 5) then break end
        n = n + 1
        v.loc.zoneName = v.loc.zoneName or ZoneName(v.loc.ui)
        model[#model + 1] = { kind = "seller", name = v.npc.name, sub = v.npc.sub, who = v.npc.name, loc = v.loc,
            checked = e.id and SeenSelling(v.npc.id, e.id) == true, first = n == 1 }
    end
end

local function MatchServices(text)
    local out, seen = {}, {}
    local exact = SERVICE_EXACT[text]
    if exact then
        out[1], seen[exact] = SERVICE[exact], true
    end
    if #text >= 3 then
        for _, sv in ipairs(SERVICES) do
            if not seen[sv.key] then
                for _, w in ipairs(sv.words) do
                    if w:sub(1, #text) == text or text:sub(1, #w) == w then
                        out[#out + 1], seen[sv.key] = sv, true
                        break
                    end
                end
            end
        end
    end
    return out
end

local function ItemCount(id)
    if C_Item and C_Item.GetItemCount then return C_Item.GetItemCount(id) or 0 end
    return GetItemCount and GetItemCount(id) or 0
end

local function ItemEntry(g, cur, cat)
    local list = VendorsOf(g, cur)
    local first = list[1]
    local n, loc = first and first.npc, first and first.loc
    if loc then loc.zoneName = ZoneName(loc.ui) end
    local e = { kind = "item", id = g.id, name = ItemName(g), req = g.req, who = n and n.name, sub = n and n.sub,
        loc = loc, good = g, cat = cat, count = ItemCount(g.id), sellers = list, hereCount = HereCount(list) }
    e.fav = FavIndex(cat and "cat" or "item", cat and cat.key or g.id) ~= nil
    return e
end

local function CategoryEntry(cat, cur)
    local g = BestInCategory(cat, cur)
    if not g then return { kind = "item", cat = cat, name = cat.label, fav = FavIndex("cat", cat.key) ~= nil } end
    return ItemEntry(g, cur, cat)
end

local function CollectShopping(cur)
    local out = {}
    for _, f in ipairs(charDb.favs) do
        if f.svc and SERVICE[f.svc] then
            out[#out + 1] = ServiceEntry(SERVICE[f.svc], cur)
        elseif f.cat and CATEGORY[f.cat] then
            out[#out + 1] = CategoryEntry(CATEGORY[f.cat], cur)
        elseif f.item and index.goodsById[f.item] then
            out[#out + 1] = ItemEntry(index.goodsById[f.item], cur)
        end
    end
    return out
end

-- Item matches for the search text, best names first (cached per text; vendors looked up live).
local function SearchItems(text)
    if searchCache.text == text then return searchCache.list, searchCache.more end
    local words = {}
    for w in text:gmatch("%S+") do words[#words + 1] = w end
    if #words == 0 then return {}, 0 end
    local wordStart = "%f[%w]" .. words[1]:gsub("%p", "%%%0")
    local hits, names = {}, {}
    for _, g in ipairs(index.goods) do
        local ok = not names[g.lname] -- one row per name (some items exist under several ids)
        for _, w in ipairs(words) do
            if not g.lname:find(w, 1, true) then
                ok = false
                break
            end
        end
        if ok then
            local rank = 2
            if g.lname:sub(1, #text) == text then
                rank = 0
            elseif g.lname:find(wordStart) then
                rank = 1
            end
            hits[#hits + 1] = { g = g, rank = rank }
            names[g.lname] = true
        end
    end
    table.sort(hits, function(a, b)
        if a.rank ~= b.rank then return a.rank < b.rank end
        local ar, br = a.g.class == RECIPE_CLASS, b.g.class == RECIPE_CLASS
        if ar ~= br then return br end -- the thing itself before recipes for it
        if a.g.req ~= b.g.req then return a.g.req < b.g.req end
        return a.g.name < b.g.name
    end)
    -- Only items a vendor of your faction sells (checked in name order until the list is full).
    local list, shown = {}, 0
    for i = 1, #hits do
        local g = hits[i].g
        local friendly = false
        for _, vid in ipairs(g.v) do
            if Friendly(NpcInfo(vid)) and SeenSelling(vid, g.id) ~= false then
                friendly = true
                break
            end
        end
        if friendly then
            shown = shown + 1
            if #list < MAX_RESULTS then list[#list + 1] = g end
        end
    end
    searchCache.text, searchCache.list, searchCache.more = text, list, shown - #list
    return list, searchCache.more
end

local function MatchCategories(text)
    local out = {}
    for _, cat in ipairs(CATEGORIES) do
        for _, w in ipairs(cat.words) do
            if w:sub(1, #text) == text or (#text > #w - 2 and text:sub(1, #w - 1) == w:sub(1, #w - 1)) then
                out[#out + 1] = cat
                break
            end
        end
    end
    return out
end

----------------------------------------------------------------------------------------------
-- Waypoint
----------------------------------------------------------------------------------------------

local function SetWaypoint(e)
    local loc = e.loc
    if not loc then
        Print("no known location for " .. (e.who or e.name or "?") .. ".")
        return
    end
    local label = e.who or e.name
    local mapID, x, y = loc.ui, loc.x / 100, loc.y / 100
    -- Some maps (cities, sub-maps) do not take user waypoints: project onto the parent.
    for _ = 1, 4 do
        if not mapID or C_Map.CanSetUserWaypointOnMap(mapID) then break end
        local info = C_Map.GetMapInfo(mapID)
        local parent = info and info.parentMapID
        local minX, maxX, minY, maxY
        if parent and parent > 0 then minX, maxX, minY, maxY = C_Map.GetMapRectOnMap(mapID, parent) end
        if not minX then
            mapID = nil
            break
        end
        x, y = minX + x * (maxX - minX), minY + y * (maxY - minY)
        mapID = parent
    end
    local where = ("%s (%.1f, %.1f)"):format(ZoneName(loc.ui), loc.x, loc.y)
    if mapID and C_Map.CanSetUserWaypointOnMap(mapID) then
        C_Map.SetUserWaypoint(UiMapPoint.CreateFromCoordinates(mapID, x, y))
        if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
            C_SuperTrack.SetSuperTrackedUserWaypoint(true)
        end
        Print("waypoint → " .. label .. ", " .. where)
    elseif TomTom and TomTom.AddWaypoint then
        TomTom:AddWaypoint(loc.ui, loc.x / 100, loc.y / 100, { title = label, from = ADDON })
        Print("TomTom-waypoint → " .. label .. ", " .. where)
    else
        Print("can't set a waypoint here. " .. label .. ": " .. where)
    end
end

----------------------------------------------------------------------------------------------
-- UI
----------------------------------------------------------------------------------------------

local function FormatDist(loc)
    if loc.dist then return ("%d yd"):format(loc.dist + 0.5) end
    return ("%.0f, %.0f"):format(loc.x, loc.y)
end

local function QuestColor(level)
    local c = level and GetQuestDifficultyColor and GetQuestDifficultyColor(level)
    if c then return ("|cff%02x%02x%02x"):format(c.r * 255, c.g * 255, c.b * 255) end
    return "|cffffd100"
end

-- Header key -> section the user can switch off in the settings.
local SECTION = { saved = "saved", questsHere = "turnins", quests = "turnins", goals = "goals",
    trainers = "trainers", vendors = "vendors", shopping = "shopping" }
local function Hidden(section) return db.hidden and db.hidden[section] end

-- Quest rewards, read from the quest log by quest ID: items to choose from, fixed items,
-- money and XP. Cached a few seconds; not cached while item data is still loading.
local Rewards = {} -- Read(questID), Icons(r), Tooltip(r); one table: the main chunk is at Lua's 200-local limit
do
    local cache = {}
    local function pub(v) -- values the client marks secret are treated as unknown
        if issecretvalue and issecretvalue(v) then return nil end
        return v
    end
    local function item(name, icon, count, quality, usable, itemID)
        name, itemID = pub(name), pub(itemID)
        if itemID and not name and C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(itemID) end
        return { name = name, icon = pub(icon) or 134400, count = pub(count) or 1, quality = pub(quality),
            usable = pub(usable) ~= false, id = itemID }
    end

    Rewards.Read = function(q)
        local c = cache[q]
        if c and GetTime() - c.at < 5 then return c.r end
        if not (GetNumQuestLogChoices and GetQuestLogChoiceInfo) then return nil end
        local r = { choices = {}, items = {} }
        local complete = true
        local ok, n = pcall(GetNumQuestLogChoices, q, true)
        for i = 1, (ok and pub(n) or 0) do
            local it = item(GetQuestLogChoiceInfo(i, q))
            if not it.name then complete = false end
            r.choices[#r.choices + 1] = it
        end
        ok, n = pcall(GetNumQuestLogRewards or function() return 0 end, q)
        for i = 1, (ok and pub(n) or 0) do
            local it = item(GetQuestLogRewardInfo(i, q))
            if not it.name then complete = false end
            r.items[#r.items + 1] = it
        end
        r.money = GetQuestLogRewardMoney and pub(GetQuestLogRewardMoney(q)) or 0
        r.xp = GetQuestLogRewardXP and pub(GetQuestLogRewardXP(q)) or 0
        r.any = #r.choices > 0 or #r.items > 0 or (r.money or 0) > 0 or (r.xp or 0) > 0
        if complete then cache[q] = { at = GetTime(), r = r } end
        return r
    end

    local function icon(it)
        local tint = it.usable and "255:255:255" or "110:110:110" -- greyed: you can't use it
        return ("|T%s:14:14:0:0:64:64:5:59:5:59:%s|t"):format(it.icon, tint)
    end

    -- Short reward text for a list row: item icons, "1 of 3" for a choice, and the money.
    Rewards.Icons = function(r)
        if not (r and r.any) then return nil end
        local parts = {}
        if #r.choices > 0 then
            local icons = {}
            for i = 1, math.min(#r.choices, 4) do icons[i] = icon(r.choices[i]) end
            parts[#parts + 1] = table.concat(icons)
                .. (#r.choices > 1 and ("|cff888888 1 of " .. #r.choices .. "|r") or "")
        end
        if #r.items > 0 then
            local icons = {}
            for i = 1, math.min(#r.items, 3) do icons[i] = icon(r.items[i]) end
            parts[#parts + 1] = table.concat(icons)
        end
        if (r.money or 0) > 0 then parts[#parts + 1] = ShortMoney(r.money) end
        if #parts == 0 then return nil end
        return table.concat(parts, "  ")
    end

    Rewards.Tooltip = function(r)
        if not (r and r.any) then return end
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Rewards", 1, 0.82, 0)
        local function line(it)
            local q = it.quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[it.quality]
            local hex = (q and q.hex) or "|cffffffff"
            local text = ("|T%s:16:16:0:0:64:64:5:59:5:59|t %s%s|r"):format(it.icon, hex, it.name or RETRIEVING_ITEM_INFO or "…")
            if it.count and it.count > 1 then text = text .. " x" .. it.count end
            if not it.usable then text = text .. "  |cffff5555can't use|r" end
            GameTooltip:AddLine(text, 1, 1, 1)
        end
        if #r.choices > 0 then
            if #r.choices > 1 then GameTooltip:AddLine("Choose one:", 0.7, 0.7, 0.7) end
            for _, it in ipairs(r.choices) do line(it) end
        end
        if #r.items > 0 then
            if #r.choices > 0 then GameTooltip:AddLine("You also get:", 0.7, 0.7, 0.7) end
            for _, it in ipairs(r.items) do line(it) end
        end
        if (r.money or 0) > 0 then GameTooltip:AddLine(Money(r.money), 1, 1, 1) end
        if (r.xp or 0) > 0 then GameTooltip:AddLine(("%d XP"):format(r.xp), 0.6, 0.6, 1) end
    end

    -- Money and XP for every quest in `list` together, for a section header.
    Rewards.Totals = function(list)
        local money, xp = 0, 0
        for _, e in ipairs(list) do
            local r = e.kind == "quest" and Rewards.Read(e.quest)
            if r then money, xp = money + (r.money or 0), xp + (r.xp or 0) end
        end
        local parts = {}
        if money > 0 then parts[#parts + 1] = ShortMoney(money) end
        if xp > 0 then
            parts[#parts + 1] = "|cff9999ff" .. (BreakUpLargeNumbers and BreakUpLargeNumbers(xp) or xp) .. " XP|r"
        end
        if #parts > 0 then return table.concat(parts, "  ") end
    end
end

local function Header(key, text, count, extra)
    if SECTION[key] and Hidden(SECTION[key]) then return false end
    model[#model + 1] = { header = true, key = key, text = text, count = count, extra = extra }
    return not db.collapsed[key]
end

local TURNIN_ICON = "Interface\\GossipFrame\\ActiveQuestIcon" -- yellow "?"
local summary = { here = 0, other = 0, goals = 0, trainers = 0, vendors = 0, shopping = 0 }

local function Note(text) model[#model + 1] = { header = true, key = "note", text = "|cff999999" .. text .. "|r" } end

-- While there is search text the list shows only the matches.
local function BuildSearch(cur)
    if index.state ~= "ready" then
        Note(index.state == "error" and "|cffff5555Could not read QuestieDB|r" or "Loading vendor items…")
        return
    end
    if #query < 2 then
        Note("Type at least two letters of an item name")
        return
    end
    local svcs = MatchServices(query)
    local cats = #query >= 3 and MatchCategories(query) or {}
    local items, more = SearchItems(query)
    if #svcs > 0 then
        model[#model + 1] = { header = true, key = "search", text = "Nearest" }
        for _, sv in ipairs(svcs) do AddWithSellers(ServiceEntry(sv, cur)) end
    end
    if #cats + #items > 0 or #svcs == 0 then
        model[#model + 1] = { header = true, key = "search",
            text = "Sold by vendors: \"" .. query:gsub("|", "||") .. "\"  |cff888888" .. (#cats + #items + more) .. "|r" }
    end
    for _, cat in ipairs(cats) do AddWithSellers(CategoryEntry(cat, cur)) end
    for _, g in ipairs(items) do AddWithSellers(ItemEntry(g, cur)) end
    if more > 0 then Note(("… %d more, type more of the name"):format(more)) end
    if #cats + #items + #svcs == 0 then Note("No vendor sells anything by that name") end
end

local function BuildModel(cur)
    wipe(model)
    if query ~= "" then
        local t = debugprofilestop()
        BuildSearch(cur)
        PerfAdd("search", debugprofilestop() - t)
        return
    end
    local t0 = debugprofilestop()
    local quests = CollectTurnIns(cur)
    PerfAdd("turnIns", debugprofilestop() - t0)
    local here, other, saved, savedSet = {}, {}, {}, {}
    local hereCount = 0
    for _, q in ipairs(quests) do
        if q.loc and q.loc.here then hereCount = hereCount + 1 end
        if charDb.saved[q.quest] then
            q.saved = true
            saved[#saved + 1] = q
            savedSet[q.quest] = true
        elseif q.loc and q.loc.here then
            here[#here + 1] = q
        else
            other[#other + 1] = q
        end
    end
    -- Saved quests still in progress follow you to every zone, pointing at their nearest goal.
    for i = 1, C_QuestLog.GetNumQuestLogEntries() do
        local info = C_QuestLog.GetInfo(i)
        local q = info and not info.isHeader and info.questID
        if q and charDb.saved[q] and not savedSet[q] then
            local g = NearestGoal(q, cur, true) or {}
            g.kind, g.quest, g.title, g.level, g.saved = "goal", q, info.title or ("Quest " .. q), info.level, true
            g.failed = C_QuestLog.IsFailed and C_QuestLog.IsFailed(q) or nil
            saved[#saved + 1] = g
            savedSet[q] = true
        end
    end
    summary.here, summary.other, summary.goals, summary.trainers, summary.vendors, summary.shopping = hereCount, #other, 0, 0, 0, 0
    if #saved > 0 and Header("saved", "Saved", #saved) then
        for _, e in ipairs(saved) do model[#model + 1] = e end
    end
    -- Shopping list: favourite vendor items, each with the nearest place to buy it.
    if #charDb.favs > 0 and not Hidden("shopping") then
        if index.state == "ready" then
            local list = CollectShopping(cur)
            summary.shopping = #list
            if Header("shopping", "Shopping", #list) then
                for _, e in ipairs(list) do AddWithSellers(e) end
            end
        end
    end
    -- Turn-ins in this zone get their own section on top, so they are impossible to miss.
    local function totals(list) return not Hidden("rewards") and Rewards.Totals(list) or nil end
    if #here > 0 and Header("questsHere", "|T" .. TURNIN_ICON .. ":14|t  Turn in here: " .. cur.name, #here,
        totals(here)) then
        for _, q in ipairs(here) do model[#model + 1] = q end
    end
    if cur and not Hidden("goals") then
        t0 = debugprofilestop()
        local goals = CollectGoals(cur, savedSet)
        PerfAdd("goals", debugprofilestop() - t0)
        summary.goals = #goals
        if Header("goals", "Quest goals in " .. cur.name, #goals) then
            for _, g in ipairs(goals) do model[#model + 1] = g end
        end
    end
    if Header("quests", #here > 0 and "Turn in elsewhere" or "Turn in", #other, totals(other)) then
        for _, q in ipairs(other) do model[#model + 1] = q end
    end
    if not cur or (Hidden("trainers") and Hidden("vendors")) then return end
    if index.state ~= "ready" then
        model[#model + 1] = { header = true, key = "loading",
            text = index.state == "error" and "|cffff5555Could not read QuestieDB|r" or "|cff999999Loading trainers and recipes…|r" }
        return
    end
    t0 = debugprofilestop()
    local trainers, vendors = CollectZone(cur)
    PerfAdd("zone", debugprofilestop() - t0)
    summary.trainers, summary.vendors = #trainers, #vendors
    if Header("trainers", "Trainers in " .. cur.name, #trainers) then
        for _, t in ipairs(trainers) do model[#model + 1] = t end
    end
    if Header("vendors", "Recipes in " .. cur.name, #vendors) then
        for _, v in ipairs(vendors) do model[#model + 1] = v end
    end
end

local function RowTooltip(row)
    local e = row.entry
    if not e or e.header then return end
    -- Beside the window, level with the row, on the side away from a standing tab;
    -- flips to the other side near the screen edge.
    local dy = row:GetTop() - frame:GetTop()
    local leftSide = db.direction == "left"
    GameTooltip:SetOwner(row, "ANCHOR_NONE")
    GameTooltip:ClearAllPoints()
    if leftSide then
        GameTooltip:SetPoint("TOPRIGHT", frame, "TOPLEFT", -8, dy)
    else
        GameTooltip:SetPoint("TOPLEFT", frame, "TOPRIGHT", 8, dy)
    end
    if e.kind == "npc" then
        GameTooltip:AddLine(e.svc.label)
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine("Nearest", 1, 0.82, 0)
        local list = VendorsOf(e.good, CurrentZone(), 8)
        for _, v in ipairs(list) do
            local where = v.loc.here and FormatDist(v.loc) or ZoneName(v.loc.ui)
            GameTooltip:AddDoubleLine(v.npc.name .. (v.npc.sub and ("  |cff888888" .. v.npc.sub .. "|r") or ""), where,
                1, 1, 1, 0.7, 0.7, 0.7)
        end
        if #list == 0 then GameTooltip:AddLine("None for your faction", 0.7, 0.7, 0.7) end
        GameTooltip:AddLine(" ")
        if e.loc then GameTooltip:AddLine("Click: waypoint to the nearest one and list all of them here", 0.4, 0.8, 1) end
        GameTooltip:AddLine(e.fav and "Right-click: remove from Shopping"
            or "Right-click: add to Shopping (shown in every zone)", 0.4, 0.8, 1)
    elseif e.kind == "item" then
        local hasItem = e.id and GameTooltip.SetItemByID
        if hasItem then GameTooltip:SetItemByID(e.id) else GameTooltip:AddLine(e.name) end
        if e.cat then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Best " .. e.cat.label:lower() .. " for your level", 1, 0.82, 0)
            GameTooltip:AddLine("Switches to a better one as you level up.", 0.7, 0.7, 0.7, true)
        end
        if e.count and e.count > 0 then GameTooltip:AddLine(("You have %d"):format(e.count), 1, 1, 1) end
        if e.good then
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Sold by", 1, 0.82, 0)
            local list = VendorsOf(e.good, CurrentZone(), 8)
            for _, v in ipairs(list) do
                local where = v.loc.here and FormatDist(v.loc) or ZoneName(v.loc.ui)
                GameTooltip:AddDoubleLine(v.npc.name .. (v.npc.sub and ("  |cff888888" .. v.npc.sub .. "|r") or ""), where,
                    1, 1, 1, 0.7, 0.7, 0.7)
            end
            if #e.good.v > #list and #list == 8 then GameTooltip:AddLine("…", 0.7, 0.7, 0.7) end
            if #list == 0 then GameTooltip:AddLine("No vendor for your faction", 0.7, 0.7, 0.7) end
        end
        GameTooltip:AddLine(" ")
        if e.loc then GameTooltip:AddLine("Click: waypoint to the nearest vendor and list every vendor here", 0.4, 0.8, 1) end
        GameTooltip:AddLine(e.fav and "Right-click: remove from Shopping"
            or "Right-click: add to Shopping (shown in every zone)", 0.4, 0.8, 1)
    elseif e.kind == "quest" then
        GameTooltip:AddLine(e.title)
        GameTooltip:AddLine("Turn in to " .. (e.who or "unknown"), 1, 1, 1)
        if not Hidden("rewards") then Rewards.Tooltip(Rewards.Read(e.quest)) end
    elseif e.kind == "goal" then
        GameTooltip:AddLine(e.title)
        for _, ob in ipairs(e.objectives or {}) do
            if ob.text and ob.text ~= "" then
                if ob.finished then GameTooltip:AddLine(ob.text, 0.4, 0.8, 0.4) else GameTooltip:AddLine(ob.text, 1, 1, 1) end
            end
        end
        if e.what then GameTooltip:AddLine("Nearest: " .. e.what, 1, 0.82, 0) end
    else
        GameTooltip:AddLine(e.name)
        if e.sub then GameTooltip:AddLine(e.sub, 1, 1, 1) end
    end
    if e.loc and e.kind ~= "item" and e.kind ~= "npc" then
        GameTooltip:AddLine(("%s  %.1f, %.1f"):format(ZoneName(e.loc.ui), e.loc.x, e.loc.y), 0.7, 0.7, 0.7)
    end
    if e.kind == "trainer" and e.offer then
        GameTooltip:AddLine(" ")
        if e.offer.rank then
            GameTooltip:AddDoubleLine(RankTitle(e.skill, e.offer.rank), Money(e.offer.rank.cost or 0), 1, 0.82, 0, 1, 1, 1)
        end
        for k, r in ipairs(e.offer.recipes) do
            if k > 25 then
                GameTooltip:AddLine(("… and %d more"):format(#e.offer.recipes - 25), 0.7, 0.7, 0.7)
                break
            end
            local name = (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(r.spell))
                or (GetSpellInfo and GetSpellInfo(r.spell)) or ("Spell " .. r.spell)
            GameTooltip:AddDoubleLine(name .. "  |cffaaaaaa(" .. (r.skill or 0) .. ")|r", Money(r.cost or 0), 0.2, 1, 0.2, 1, 1, 1)
        end
        GameTooltip:AddDoubleLine("Total", Money(e.offer.cost), 1, 1, 1, 1, 1, 1)
    elseif e.kind == "trainer" then
        GameTooltip:AddLine("No training data (NaowhForever Professions) for this trainer.", 0.7, 0.7, 0.7, true)
    end
    if e.kind == "vendor" then
        GameTooltip:AddLine(" ")
        for _, r in ipairs(e.recipes) do
            local label = r.name .. "  |cffaaaaaa" .. SkillName(r.skill) .. (r.req and (" " .. r.req) or "") .. "|r"
            GameTooltip:AddDoubleLine(label, r.price and ((r.approx and "~" or "") .. Money(r.price)) or "", 0.2, 1, 0.2, 1, 1, 1)
        end
    end
    if e.kind ~= "item" and e.kind ~= "npc" then
        GameTooltip:AddLine(" ")
        GameTooltip:AddLine(e.loc and "Click: set waypoint" or "Location missing from the database", 0.4, 0.8, 1)
    end
    if e.quest then
        GameTooltip:AddLine(charDb.saved[e.quest] and "Right-click: remove from Saved"
            or "Right-click: save (stays on top in every zone)", 0.4, 0.8, 1)
    end
    GameTooltip:Show()
    local ts, us = GameTooltip:GetEffectiveScale(), UIParent:GetEffectiveScale()
    if leftSide then
        local left = GameTooltip:GetLeft()
        if left and left * ts < 0 then
            GameTooltip:ClearAllPoints()
            GameTooltip:SetPoint("TOPLEFT", frame, "TOPRIGHT", 8, dy)
        end
    else
        local right, screen = GameTooltip:GetRight(), UIParent:GetRight()
        if right and screen and right * ts > screen * us then
            GameTooltip:ClearAllPoints()
            GameTooltip:SetPoint("TOPRIGHT", frame, "TOPLEFT", -8, dy)
        end
    end
end

-- Look: EllesmereUI's skinning API paints the window in the user's EUI theme (fonts, backdrop,
-- border, accent). Without EUI a flat fallback in the same spirit is drawn.
local EUI_ICONS = "Interface\\AddOns\\EllesmereUI\\media\\icons\\"
local hasEUI = C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("EllesmereUI")
local ICON = {
    close = hasEUI and EUI_ICONS .. "eui-close.png" or "Interface\\Buttons\\UI-StopButton",
    up = hasEUI and EUI_ICONS .. "eui-arrow-up3.png" or "Interface\\Buttons\\Arrow-Up-Up",
    down = hasEUI and EUI_ICONS .. "eui-arrow-down3.png" or "Interface\\Buttons\\Arrow-Down-Up",
    left = hasEUI and EUI_ICONS .. "eui-arrow-left.png" or "Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Up",
    right = hasEUI and EUI_ICONS .. "eui-arrow-right.png" or "Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up",
    eye = hasEUI and EUI_ICONS .. "eui-visible.png" or "Interface\\Icons\\Spell_Shadow_Teleport",
    gear = hasEUI and EUI_ICONS .. "settings.png" or "Interface\\Buttons\\UI-OptionsButton", -- same as RollLog
    resize = hasEUI and EUI_ICONS .. "eui-resize-5.png" or "Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up",
}
local OPACITY_STEPS = { 1, 0.75, 0.5, 0.25, 0 }
local skin -- EllesmereUI skin facade, when skinning is on
local fonts = {} -- every FontString we own, re-fonted by the skin

local function Accent()
    if skin and skin.GetAccentColor then return skin.GetAccentColor() end
    return 0.05, 0.82, 0.62 -- EllesmereUI's default teal
end

local function Hex(r, g, b)
    return ("|cff%02x%02x%02x"):format(r * 255, g * 255, b * 255)
end

local function Text(parent, template)
    local fs = parent:CreateFontString(nil, "OVERLAY", template)
    fonts[#fonts + 1] = fs
    if skin then skin.Font(fs) end
    return fs
end

local function IconButton(parent, texture, size, tooltip)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(size, size)
    b.icon = b:CreateTexture(nil, "ARTWORK")
    b.icon:SetAllPoints()
    b.icon:SetTexture(texture)
    b.icon:SetVertexColor(0.75, 0.75, 0.75)
    b:SetScript("OnEnter", function(self)
        self.icon:SetVertexColor(1, 1, 1)
        if tooltip then
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            tooltip(GameTooltip)
            GameTooltip:Show()
        end
    end)
    b:SetScript("OnLeave", function(self)
        self.icon:SetVertexColor(0.75, 0.75, 0.75)
        GameTooltip:Hide()
    end)
    return b
end

local RowClick, PlaceMark -- below: row clicks and the raid-marker button

local function CreateRow(i)
    local body, list = frame.body, frame.list
    local row = CreateFrame("Button", nil, body)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", list, "TOPLEFT", PAD, -(i - 1) * ROW_H)
    row:SetPoint("RIGHT", list, "RIGHT", -PAD, 0)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    local hl = row:CreateTexture(nil, "HIGHLIGHT")
    hl:SetAllPoints()
    hl:SetColorTexture(1, 1, 1, 0.06)
    row.line1 = Text(row, "GameFontHighlight")
    row.line1:SetPoint("TOPLEFT", 4, -3)
    row.line1:SetPoint("RIGHT", -70, 0)
    row.line1:SetJustifyH("LEFT")
    row.line1:SetWordWrap(false)
    row.line2 = Text(row, "GameFontHighlightSmall")
    row.line2:SetPoint("TOPLEFT", row.line1, "BOTTOMLEFT", 0, -2)
    row.line2:SetPoint("RIGHT", -4, 0)
    row.line2:SetJustifyH("LEFT")
    row.line2:SetWordWrap(false)
    row.line2:SetTextColor(0.62, 0.62, 0.62)
    row.right = Text(row, "GameFontHighlightSmall")
    row.right:SetPoint("TOPRIGHT", -4, -4)
    row.right:SetJustifyH("RIGHT")
    row.right:SetTextColor(0.8, 0.8, 0.8)
    row.header = Text(row, "GameFontNormal")
    row.header:SetPoint("BOTTOMLEFT", 2, 6)
    row.header:SetPoint("RIGHT", -4, 0) -- long headers (reward totals) are cut, not drawn past the window
    row.header:SetJustifyH("LEFT")
    row.header:SetWordWrap(false)
    row.rule = row:CreateTexture(nil, "ARTWORK")
    row.rule:SetHeight(1)
    row.rule:SetPoint("BOTTOMLEFT", 0, 3)
    row.rule:SetPoint("BOTTOMRIGHT", 0, 3)
    row:SetScript("OnClick", RowClick)
    row:SetScript("OnEnter", function(self)
        RowTooltip(self)
        PlaceMark(self)
    end)
    row:SetScript("OnLeave", GameTooltip_Hide)
    rows[i] = row
    return row
end

-- Left-click: waypoint (+ fold out the vendors); right-click: favourite / Saved.
function RowClick(self, button)
    local e = self.entry
    if not e then return end
    if button == "RightButton" then
        if e.kind == "item" or e.kind == "npc" then
            ToggleFav(e)
        elseif e.quest then
            local now = not charDb.saved[e.quest] or nil
            charDb.saved[e.quest] = now
            Print((now and "saved: " or "removed from Saved: ") .. e.title)
        else
            return
        end
        Refresh()
        if self:IsMouseOver() and self.entry then RowTooltip(self) end
        return
    end
    if e.header then
        if not e.count then return end -- notes and the search title don't fold
        db.collapsed[e.key] = not db.collapsed[e.key] or nil
        Refresh()
    else
        SetWaypoint(e)
        if e.sellers then
            local k = ExpandKey(e)
            expanded[k] = not expanded[k] or nil
            Refresh()
        end
    end
end

-- Raid marker on click. Forever does not let addons call SetRaidTarget, so a secure macro button
-- lies over the hovered NPC row while that NPC is close, and the click itself runs
-- /targetexact + /tm (out of combat only; secure frames can't move in combat).
local MARK_RANGE = 60 -- yards from the NPC's known spawn
local MARK_ICON = 1 -- star; "!" below keeps a second click from taking it off again
local markBtn

local function MarkName(e)
    if not e or e.header or not e.loc then return end
    local k = e.kind
    if k == "trainer" or k == "vendor" or k == "seller" then return e.name end
    if k == "npc" or k == "item" or (k == "quest" and e.whoNpc) then return e.who end
end

local function MarkMacro(e)
    if db.noMark then return end
    local name, loc = MarkName(e), e and e.loc
    if not (name and loc.here) then return end
    local d = Distance(CurrentZone(), loc.ui, loc.x, loc.y)
    if not d or d > MARK_RANGE then return end
    return ("/cleartarget\n/targetexact %s\n/tm !%d"):format(name, MARK_ICON)
end

local function HideMark()
    if not (markBtn and markBtn:IsShown()) or InCombatLockdown() then return end
    if markBtn.row then markBtn.row:UnlockHighlight() end
    markBtn.row = nil
    markBtn:Hide()
end

local function CreateMarkButton()
    -- Parented to UIParent and placed by absolute coordinates: anchoring it to our rows would
    -- make the whole window protected in combat.
    local b = CreateFrame("Button", "WhatsHereMarkButton", UIParent, "SecureActionButtonTemplate")
    markBtn = b
    b:RegisterForClicks("AnyUp", "AnyDown") -- the template fires on up or down by ActionButtonUseKeyDown
    b:SetAttribute("type1", "macro")
    b:SetScript("PostClick", function(self, button, down)
        if down or not self.row then return end
        RowClick(self.row, button)
    end)
    b:SetScript("OnEnter", function(self)
        if not self.row then return end
        RowTooltip(self.row)
        if GameTooltip:IsOwned(self.row) then
            GameTooltip:AddLine("Click also targets it and puts a star on it", 0.5, 0.8, 1)
            GameTooltip:Show()
        end
    end)
    b:SetScript("OnLeave", function()
        GameTooltip_Hide()
        HideMark()
    end)
    b:EnableMouseWheel(true)
    b:SetScript("OnMouseWheel", function(_, delta)
        local f = frame.body:GetScript("OnMouseWheel")
        if f then f(frame.body, delta) end
    end)
    b:Hide()
end

-- Puts the marker button over `row` when its NPC is close enough; otherwise takes it away.
PlaceMark = function(row)
    if InCombatLockdown() then return end
    local macro = row and row:IsShown() and row:IsMouseOver() and MarkMacro(row.entry)
    if not macro then
        HideMark()
        return
    end
    if not markBtn then CreateMarkButton() end
    if markBtn.row and markBtn.row ~= row then markBtn.row:UnlockHighlight() end
    markBtn.row = row
    markBtn:SetAttribute("macrotext1", macro)
    local s = row:GetEffectiveScale() / markBtn:GetEffectiveScale()
    local l, b, w, h = row:GetRect()
    markBtn:ClearAllPoints()
    markBtn:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", l * s, b * s)
    markBtn:SetSize(w * s, h * s)
    markBtn:SetFrameStrata(frame:GetFrameStrata())
    markBtn:SetFrameLevel(row:GetFrameLevel() + 10)
    row:LockHighlight()
    markBtn:Show()
end

-- After a render the hovered row may hold another entry, or its NPC may have come in range.
local function UpdateMark()
    if InCombatLockdown() then return end
    if frame.list:IsMouseOver() then
        for _, row in ipairs(rows) do
            if row:IsShown() and row:IsMouseOver() then
                PlaceMark(row)
                return
            end
        end
    end
    HideMark()
end

local function VisibleRows()
    return math.max(1, math.floor((frame.list:GetHeight() - BOTTOM) / ROW_H))
end

local function MoreHere(e)
    local open = expanded[ExpandKey(e)]
    return "|cff888888" .. (open and "–" or "+") .. (e.hereCount - 1) .. " more here|r"
end

local function Render()
    if not frame.body:IsShown() then return end
    local visible = VisibleRows()
    offset = math.max(0, math.min(offset, #model - visible))
    local ar, ag, ab = Accent()
    for i = 1, math.max(visible, #rows) do
        local row = rows[i] or (i <= visible and CreateRow(i))
        local e = i <= visible and model[i + offset]
        if row then
            row.entry = e or nil
            row:SetShown(e and true or false)
            if e then
                local isHeader = e.header and true or false
                row.header:SetShown(isHeader)
                row.rule:SetShown(isHeader)
                row.line1:SetShown(not isHeader)
                row.line2:SetShown(not isHeader)
                row.right:SetShown(not isHeader)
                if isHeader then
                    local arrow = e.count and (db.collapsed[e.key] and "+  " or "–  ") or ""
                    if e.key == "questsHere" then
                        row.header:SetTextColor(1, 0.82, 0)
                        row.rule:SetColorTexture(1, 0.82, 0, 0.6)
                    else
                        row.header:SetTextColor(ar, ag, ab)
                        row.rule:SetColorTexture(ar, ag, ab, 0.35)
                    end
                    row.header:SetText(arrow .. e.text .. (e.count and ("  |cff888888" .. e.count .. "|r") or "")
                        .. (e.extra and ("  |cff666666·|r  " .. e.extra) or ""))
                elseif e.kind == "quest" then
                    local mark = (e.loc and e.loc.here) and ("|T" .. TURNIN_ICON .. ":14|t ") or ""
                    row.line1:SetText(mark .. QuestColor(e.level) .. "[" .. (e.level or "?") .. "]|r " .. e.title)
                    local rw = not Hidden("rewards") and Rewards.Icons(Rewards.Read(e.quest))
                    rw = rw and ("  " .. rw) or ""
                    if e.loc then
                        row.line2:SetText((e.who or "?") .. " · " .. e.loc.zoneName .. rw)
                        row.right:SetText(e.loc.here and FormatDist(e.loc) or ("|cff888888" .. e.loc.zoneName .. "|r"))
                    else
                        row.line2:SetText((e.who or "Unknown NPC") .. " · location unknown" .. rw)
                        row.right:SetText("")
                    end
                elseif e.kind == "goal" then
                    row.line1:SetText(QuestColor(e.level) .. "[" .. (e.level or "?") .. "]|r " .. e.title
                        .. (e.failed and "  |cffff5555failed|r" or ""))
                    if e.loc then
                        local parts = {}
                        if e.progress then parts[#parts + 1] = "|cffdddddd" .. e.progress .. "|r" end
                        if e.what and not (e.progress and e.progress:lower():find(e.what:lower(), 1, true)) then parts[#parts + 1] = e.what end
                        if not e.loc.here then parts[#parts + 1] = e.loc.zoneName end
                        row.line2:SetText(table.concat(parts, " · "))
                        row.right:SetText(e.loc.here and FormatDist(e.loc) or ("|cff888888" .. e.loc.zoneName .. "|r"))
                    else
                        row.line2:SetText("no goal location in the database")
                        row.right:SetText("")
                    end
                elseif e.kind == "seller" then
                    row.line1:SetText("      " .. e.name)
                    local parts = {}
                    if e.sub then parts[1] = e.sub end
                    if not e.loc.here then parts[#parts + 1] = e.loc.zoneName end
                    if e.checked then parts[#parts + 1] = "|cff33ff33seen selling it|r" end
                    row.line2:SetText("      " .. table.concat(parts, " · "))
                    row.right:SetText(e.loc.here and FormatDist(e.loc) or ("|cff888888" .. e.loc.zoneName .. "|r"))
                elseif e.kind == "npc" then
                    row.line1:SetText((e.fav and (STAR .. " ") or "") .. "|T" .. e.svc.icon .. ":14|t " .. e.svc.label
                        .. (e.who and ("  |cff888888" .. e.who .. "|r") or ""))
                    if e.loc then
                        row.line2:SetText((e.sub or e.svc.label) .. (e.loc.here and "" or (" · " .. e.loc.zoneName))
                            .. ((e.hereCount or 0) > 1 and (" · " .. MoreHere(e)) or ""))
                        row.right:SetText(e.loc.here and FormatDist(e.loc) or ("|cff888888" .. e.loc.zoneName .. "|r"))
                    else
                        row.line2:SetText("none for your faction")
                        row.right:SetText("")
                    end
                elseif e.kind == "item" then
                    local icon = e.id and ItemIcon(e.id)
                    local level = UnitLevel and UnitLevel("player") or 60
                    local text = (e.fav and (STAR .. " ") or "") .. (icon and ("|T" .. icon .. ":14|t ") or "")
                    if e.cat then
                        text = text .. (e.id and (ItemColor(e.id) .. e.name .. "|r  |cff888888best " .. e.cat.label:lower() .. "|r")
                            or (e.cat.label .. "  |cff888888nothing for your level|r"))
                    else
                        text = text .. ItemColor(e.id) .. e.name .. "|r"
                        if e.req and e.req > level then text = text .. "  |cffff5555level " .. e.req .. "|r" end
                    end
                    row.line1:SetText(text)
                    local parts = {}
                    if e.who then
                        parts[1] = e.who
                        if e.loc and not e.loc.here then parts[2] = e.loc.zoneName end
                    elseif e.id then
                        parts[1] = "no vendor for your faction"
                    end
                    if e.hereCount and e.hereCount > 1 then parts[#parts + 1] = MoreHere(e) end
                    if e.count and e.count > 0 then parts[#parts + 1] = "|cffddddddhave " .. e.count .. "|r" end
                    row.line2:SetText(table.concat(parts, " · "))
                    if e.loc then
                        row.right:SetText(e.loc.here and FormatDist(e.loc) or ("|cff888888" .. e.loc.zoneName .. "|r"))
                    else
                        row.right:SetText("")
                    end
                elseif e.kind == "trainer" then
                    row.line1:SetText(e.name .. "  |cff888888" .. (e.sub or "") .. "|r")
                    local o, parts = e.offer, {}
                    if o then
                        if o.rank then parts[#parts + 1] = Hex(ar, ag, ab) .. RankTitle(e.skill, o.rank) .. "|r" end
                        if #o.recipes > 0 then parts[#parts + 1] = "|cff33ff33" .. #o.recipes .. (#o.recipes == 1 and " new recipe|r" or " new recipes|r") end
                        parts[#parts + 1] = Money(o.cost)
                    else
                        parts[1] = SkillName(e.skill) .. " · can't tell what is trainable"
                    end
                    row.line2:SetText(table.concat(parts, " · "))
                    row.right:SetText(FormatDist(e.loc))
                else
                    local names, total, priced, approx = {}, 0, 0, false
                    for k, r in ipairs(e.recipes) do
                        if r.price then total, priced = total + r.price, priced + 1 end
                        if r.approx then approx = true end
                        if k <= 4 then
                            names[#names + 1] = "|cff33ff33" .. r.name:gsub("^[^:]+: ", "") .. "|r"
                                .. (r.price and (" " .. (r.approx and "|cff888888~|r" or "") .. ShortMoney(r.price)) or "")
                        end
                    end
                    local count = #e.recipes .. (#e.recipes == 1 and " recipe" or " recipes")
                    if #e.recipes > 1 and priced == #e.recipes then
                        count = count .. " · " .. (approx and "~" or "") .. "|r" .. ShortMoney(total) .. "|cff888888"
                    end
                    row.line1:SetText(e.name .. "  |cff888888" .. count .. "|r")
                    row.line2:SetText(table.concat(names, ", ") .. (#e.recipes > 4 and " …" or ""))
                    row.right:SetText(FormatDist(e.loc))
                end
            end
        end
    end
    -- Thin scroll thumb on the right edge, EUI-style.
    local total, thumb = #model, frame.thumb
    if total > visible then
        local track = visible * ROW_H
        local h = math.max(12, track * visible / total)
        thumb:SetHeight(h)
        thumb:ClearAllPoints()
        thumb:SetPoint("TOPRIGHT", frame.list, "TOPRIGHT", -3, -(track - h) * offset / (total - visible))
        thumb:Show()
        frame.status:SetText(("%d–%d of %d · scroll"):format(offset + 1, math.min(total, offset + visible), total))
    else
        thumb:Hide()
        frame.status:SetText(query ~= "" and "Click: waypoint · Right-click: Shopping" or "Click a row for a waypoint")
    end    UpdateMark()
end

function Refresh()
    if not (frame and frame:IsShown()) then return end
    local start = debugprofilestop()
    local cur = CurrentZone()
    BuildModel(cur)
    local hereText = summary.here > 0 and not Hidden("turnins") and ("|cffffd100" .. summary.here .. " to turn in here|r") or nil
    if db.windowCollapsed then
        local ar, ag, ab = Accent()
        local function part(label, n) return label .. " " .. Hex(ar, ag, ab) .. n .. "|r" end
        local parts = {}
        if hereText then parts[#parts + 1] = hereText end
        if summary.other > 0 and not Hidden("turnins") then
            parts[#parts + 1] = part(hereText and "Elsewhere" or "Turn in", summary.other)
        end
        if not Hidden("goals") then parts[#parts + 1] = part("Goals", summary.goals) end
        if not Hidden("trainers") then parts[#parts + 1] = part("Trainers", summary.trainers) end
        if not Hidden("vendors") then parts[#parts + 1] = part("Recipes", summary.vendors) end
        frame.sub:SetText(table.concat(parts, "   "))
        frame.summaryText = table.concat(parts, "   ")
    else
        frame.sub:SetText((cur and cur.name or "") .. (hereText and ("  ·  " .. hereText) or ""))
    end
    -- Pulsing quest icon in the title bar while something can be turned in in this zone.
    local show = summary.here > 0 and not Hidden("turnins")
    if show ~= frame.questIcon:IsShown() then
        frame.questIcon:SetShown(show)
        PlaceTitle()
        if show then frame.questPulse:Play() else frame.questPulse:Stop() end
    end
    frame.hereCount:SetText(show and summary.here or "")
    frame.hereCount:SetShown(show and IsSide())
    local r0 = debugprofilestop()
    Render()
    local now = debugprofilestop()
    PerfAdd("render", now - r0)
    local d = now - start
    perf.n, perf.total = perf.n + 1, perf.total + d
    if d > perf.max then perf.max = d end
end

local pending
local function RequestRefresh()
    if pending then return end
    pending = true
    C_Timer.After(0.3, function()
        pending = false
        Refresh()
    end)
end

-- Which way the list opens from the title bar. Down/up keep a horizontal title bar on top/bottom;
-- left/right turn it into a standing tab, and the list slides out beside it.
-- `point` is the corner that stays put (saved position), `grip` the corner you resize from.
local DIRS = {
    down = { point = "TOPLEFT", grip = "BOTTOMRIGHT", label = "Down" },
    up = { point = "BOTTOMLEFT", grip = "TOPRIGHT", label = "Up" },
    right = { point = "TOPLEFT", grip = "BOTTOMRIGHT", label = "To the right" },
    left = { point = "TOPRIGHT", grip = "BOTTOMLEFT", label = "To the left" },
}
local DIR_ORDER = { "down", "up", "right", "left" }
local ToggleConfig -- the settings window, defined after the main frame
local OPPOSITE = { down = "up", up = "down", left = "right", right = "left" }
local TAB_H = 134 -- folded height of the standing tab

local function Dir() return DIRS[db.direction] and db.direction or "down" end
IsSide = function() local d = Dir() return d == "left" or d == "right" end

local function ApplyOpacity()
    local a = db.opacity or 1
    frame.bg:SetAlpha(a)
    frame.bar.strip:SetAlpha(a)
    frame.head.strip:SetAlpha(a)
end

local function ApplyPosition()
    frame:ClearAllPoints()
    local p = db.pos
    if p then
        frame:SetPoint(p[1], UIParent, "BOTTOMLEFT", p[2], p[3])
    else
        frame:SetPoint("TOPRIGHT", UIParent, "RIGHT", -120, 260)
    end
end

-- Save the fixed corner of the current direction, so folding and resizing grow away from it.
local function SavePosition()
    local pt = DIRS[Dir()].point
    local x = pt:find("RIGHT") and frame:GetRight() or frame:GetLeft()
    local y = pt:find("TOP") and frame:GetTop() or frame:GetBottom()
    if x and y then db.pos = { pt, x, y } end
end

PlaceTitle = function()
    local t = frame.title
    t:ClearAllPoints()
    if IsSide() then
        t:SetPoint("LEFT", frame.head, "LEFT", PAD + 2, 0)
    else
        t:SetPoint("LEFT", frame.bar, "LEFT", frame.questIcon:IsShown() and (PAD + 22) or (PAD + 2), 0)
    end
end

local function Layout()
    local d, c, side = Dir(), db.windowCollapsed and true or false, IsSide()
    local bar, head, body = frame.bar, frame.head, frame.body
    local W, H = db.width or 380, db.height or 440
    if c then
        frame:SetSize(side and BAR_H or W, side and TAB_H or BAR_H)
    else
        frame:SetSize(W, H)
    end
    if frame.SetResizeBounds then
        if c then
            local w, h = frame:GetSize()
            frame:SetResizeBounds(w, h, w, h)
        else
            frame:SetResizeBounds(300, 200, 900, 1200)
        end
    end

    bar:ClearAllPoints()
    if d == "down" then
        bar:SetPoint("TOPLEFT"); bar:SetPoint("TOPRIGHT"); bar:SetHeight(BAR_H)
    elseif d == "up" then
        bar:SetPoint("BOTTOMLEFT"); bar:SetPoint("BOTTOMRIGHT"); bar:SetHeight(BAR_H)
    elseif d == "right" then
        bar:SetPoint("TOPLEFT"); bar:SetPoint("BOTTOMLEFT"); bar:SetWidth(BAR_H)
    else
        bar:SetPoint("TOPRIGHT"); bar:SetPoint("BOTTOMRIGHT"); bar:SetWidth(BAR_H)
    end

    -- Side modes: the panel beside the tab gets its own title strip (head).
    head:ClearAllPoints()
    head:SetHeight(BAR_H)
    if d == "right" then
        head:SetPoint("TOPLEFT", BAR_H, 0); head:SetPoint("TOPRIGHT")
    elseif d == "left" then
        head:SetPoint("TOPLEFT"); head:SetPoint("TOPRIGHT", -BAR_H, 0)
    end
    head:SetShown(side and not c)

    body:ClearAllPoints()
    if d == "down" then
        body:SetPoint("TOPLEFT", 0, -(BAR_H + 6)); body:SetPoint("BOTTOMRIGHT")
    elseif d == "up" then
        body:SetPoint("TOPLEFT", 0, -6); body:SetPoint("BOTTOMRIGHT", 0, BAR_H)
    elseif d == "right" then
        body:SetPoint("TOPLEFT", BAR_H, -(BAR_H + 6)); body:SetPoint("BOTTOMRIGHT")
    else
        body:SetPoint("TOPLEFT", 0, -(BAR_H + 6)); body:SetPoint("BOTTOMRIGHT", -BAR_H, 0)
    end
    body:SetShown(not c)

    -- Title and zone/summary text: in the bar, or in the head strip beside a standing tab.
    frame.title:SetParent(side and head or bar)
    frame.sub:SetParent(side and head or bar)
    frame.sub:SetShown(not side or not c)
    frame.sub:ClearAllPoints()
    frame.sub:SetPoint("LEFT", frame.title, "RIGHT", 8, 0)
    frame.sub:SetPoint("RIGHT", side and head or bar, "RIGHT", side and -8 or -92, 0)
    frame.title:SetShown(not side or not c)

    -- Buttons: a row on the right of a horizontal bar, a column down a standing tab.
    local close, fold, eye, gear, icon, count = frame.close, frame.fold, frame.eye, frame.gear, frame.questIcon, frame.hereCount
    for _, w in ipairs({ close, fold, eye, gear, icon, count }) do w:ClearAllPoints() end
    if side then
        close:SetPoint("TOP", bar, "TOP", 0, -8)
        fold:SetPoint("TOP", close, "BOTTOM", 0, -10)
        eye:SetPoint("TOP", fold, "BOTTOM", 0, -9)
        gear:SetPoint("TOP", eye, "BOTTOM", 0, -8)
        icon:SetPoint("TOP", gear, "BOTTOM", 0, -10)
        count:SetPoint("TOP", icon, "BOTTOM", 0, -2)
    else
        close:SetPoint("RIGHT", bar, "RIGHT", -8, 0)
        fold:SetPoint("RIGHT", close, "LEFT", -8, 0)
        eye:SetPoint("RIGHT", fold, "LEFT", -8, 0)
        gear:SetPoint("RIGHT", eye, "LEFT", -8, 0)
        icon:SetPoint("LEFT", bar, "LEFT", PAD, 0)
    end
    count:SetShown(side and icon:IsShown())
    fold.icon:SetTexture(ICON[c and d or OPPOSITE[d]])
    PlaceTitle()

    -- Resize grip in the corner opposite the fixed one; the texture is flipped to match.
    local g = DIRS[d].grip
    frame.grip:ClearAllPoints()
    frame.grip:SetPoint(g, body, g, g:find("LEFT") and 4 or -4, g:find("TOP") and -4 or 4)
    local l, r = 0, 1
    local t, b = 0, 1
    if g:find("LEFT") then l, r = 1, 0 end
    if g:find("TOP") then t, b = 1, 0 end
    frame.grip.icon:SetTexCoord(l, r, t, b)
    frame.status:ClearAllPoints()
    if g:find("LEFT") then
        frame.status:SetPoint("BOTTOMRIGHT", body, "BOTTOMRIGHT", -(PAD + 2), 7)
    else
        frame.status:SetPoint("BOTTOMLEFT", body, "BOTTOMLEFT", PAD + 2, 7)
    end
    ApplyPosition()
end

local function ApplyCollapsed()
    Layout()
    Refresh()
end

local function ToggleCollapsed()
    db.windowCollapsed = not db.windowCollapsed or nil
    ApplyCollapsed()
end

local function SetDirection(d)
    if not DIRS[d] then return end
    local old = Dir()
    db.direction = d ~= "down" and d or nil
    if d ~= old then
        SavePosition() -- the new direction's fixed corner, measured where the window is now
        Layout()
        Refresh()
    end
end

local function PaintFallback(bg)
    local fill = bg:CreateTexture(nil, "BACKGROUND", nil, -8)
    fill:SetAllPoints()
    fill:SetColorTexture(0.06, 0.06, 0.07, 0.88)
    for _, side in ipairs({ { "TOPLEFT", "TOPRIGHT", 0, 1 }, { "BOTTOMLEFT", "BOTTOMRIGHT", 0, 1 },
        { "TOPLEFT", "BOTTOMLEFT", 1, 0 }, { "TOPRIGHT", "BOTTOMRIGHT", 1, 0 } }) do
        local t = bg:CreateTexture(nil, "BORDER")
        t:SetColorTexture(0, 0, 0, 1)
        t:SetPoint(side[1])
        t:SetPoint(side[2])
        if side[3] == 1 then t:SetWidth(1) else t:SetHeight(1) end
    end
end

-- Title bar and head strip: drag to move, click to fold, right-click for the open direction.
local function MakeHandle(parent, level)
    local h = CreateFrame("Frame", nil, parent)
    h:SetFrameLevel(level)
    h:EnableMouse(true)
    h:RegisterForDrag("LeftButton")
    h.strip = h:CreateTexture(nil, "BACKGROUND", nil, -5) -- the dark title band (EUI style)
    h.strip:SetAllPoints()
    h.strip:SetColorTexture(0, 0, 0, 0.5)
    local dragged
    h:SetScript("OnDragStart", function()
        dragged = true
        GameTooltip:Hide()
        frame:StartMoving()
    end)
    h:SetScript("OnDragStop", function()
        frame:StopMovingOrSizing()
        SavePosition()
        ApplyPosition()
    end)
    h:SetScript("OnMouseUp", function(self, button)
        if button == "LeftButton" and not dragged then
            ToggleCollapsed()
        elseif button == "RightButton" then
            ToggleConfig()
        end
        dragged = false
    end)
    return h
end

-- Search box at the top of the list: typing switches the list to vendor items matching the text.
local SEARCH_H = 26
local searchPending
local function SetQuery(text)
    text = (text or ""):lower():match("^%s*(.-)%s*$")
    if text == query then return end
    query = text
    offset = 0
    if searchPending then return end -- one refresh per burst of typing, with the latest text
    searchPending = true
    C_Timer.After(0.15, function()
        searchPending = nil
        Refresh()
    end)
end

local function CreateSearchBox(body)
    local ok, box = pcall(CreateFrame, "EditBox", "WhatsHereSearch", body, "SearchBoxTemplate")
    if not ok or not box then box = CreateFrame("EditBox", "WhatsHereSearch", body, "InputBoxTemplate") end
    box:SetAutoFocus(false)
    box:SetHeight(20)
    box:SetPoint("TOPLEFT", body, "TOPLEFT", PAD + 6, -2)
    box:SetPoint("RIGHT", body, "RIGHT", -PAD, 0)
    box:SetMaxLetters(40)
    if type(box.Instructions) == "table" then box.Instructions:SetText("Search: arrows, water, stable, flux…") end
    box:HookScript("OnTextChanged", function(self) SetQuery(self:GetText()) end)
    box:HookScript("OnEnterPressed", function(self) self:ClearFocus() end)
    box:HookScript("OnEscapePressed", function(self)
        self:SetText("")
        self:ClearFocus()
    end)
    frame.search = box
end

local function ApplySearchBox()
    local show = not Hidden("search")
    frame.search:SetShown(show)
    if not show and frame.search:GetText() ~= "" then frame.search:SetText("") end
    frame.list:ClearAllPoints()
    frame.list:SetPoint("TOPLEFT", frame.body, "TOPLEFT", 0, show and -SEARCH_H or 0)
    frame.list:SetPoint("BOTTOMRIGHT", frame.body, "BOTTOMRIGHT")
end

local function CreateMainFrame()
    if db.left and db.top and not db.pos then db.pos = { "TOPLEFT", db.left, db.top } end -- 0.2.x position
    db.left, db.top = nil, nil

    frame = CreateFrame("Frame", "WhatsHereFrame", UIParent)
    frame:SetFrameStrata("MEDIUM")
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:SetResizable(true)
    if frame.SetDontSavePosition then frame:SetDontSavePosition(true) end
    if not frame.SetResizeBounds and frame.SetMinResize then frame:SetMinResize(300, BAR_H) end
    local level = frame:GetFrameLevel()

    -- Backdrop on its own child so the opacity setting fades only the background, never the text.
    frame.bg = CreateFrame("Frame", nil, frame)
    frame.bg:SetAllPoints()
    frame.bg:SetFrameLevel(level)
    PaintFallback(frame.bg)

    local bar = MakeHandle(frame, level + 3)
    frame.bar = bar
    local head = MakeHandle(frame, level + 3)
    frame.head = head
    bar:SetScript("OnEnter", function(self)
        if not (IsSide() and db.windowCollapsed) then return end
        GameTooltip:SetOwner(self, Dir() == "left" and "ANCHOR_LEFT" or "ANCHOR_RIGHT")
        GameTooltip:AddLine("What's Here")
        if frame.summaryText then GameTooltip:AddLine(frame.summaryText, 1, 1, 1) end
        GameTooltip:AddLine("Click: open the list · Right-click: settings", 0.4, 0.8, 1)
        GameTooltip:Show()
    end)
    bar:SetScript("OnLeave", GameTooltip_Hide)

    local title = Text(bar, "GameFontNormal")
    title:SetText("What's Here")
    frame.title = title
    frame.questIcon = bar:CreateTexture(nil, "OVERLAY")
    frame.questIcon:SetSize(16, 16)
    frame.questIcon:SetTexture(TURNIN_ICON)
    frame.questIcon:Hide()
    frame.questPulse = frame.questIcon:CreateAnimationGroup()
    frame.questPulse:SetLooping("BOUNCE")
    local fade = frame.questPulse:CreateAnimation("Alpha")
    fade:SetFromAlpha(1)
    fade:SetToAlpha(0.35)
    fade:SetDuration(0.8)
    frame.hereCount = Text(bar, "GameFontNormalSmall")
    frame.hereCount:SetTextColor(1, 0.82, 0)
    frame.sub = Text(bar, "GameFontHighlightSmall")
    frame.sub:SetJustifyH("LEFT")
    frame.sub:SetWordWrap(false)
    frame.sub:SetTextColor(0.7, 0.7, 0.7)

    frame.close = IconButton(bar, ICON.close, 12, function(tt) tt:AddLine("Hide the list  (/wh brings it back)") end)
    frame.close:SetScript("OnClick", function()
        db.shown = false
        frame:Hide()
    end)

    frame.fold = IconButton(bar, ICON.up, 12, function(tt)
        tt:AddLine(db.windowCollapsed and "Open the list" or "Fold the list")
        tt:AddLine("You can also click the title bar", 0.7, 0.7, 0.7)
        tt:AddLine("Which way it opens: Settings (gear or right-click the title bar)", 0.7, 0.7, 0.7)
    end)
    frame.fold:SetScript("OnClick", ToggleCollapsed)

    local eye = IconButton(bar, ICON.eye, 14, function(tt)
        tt:AddLine(("Background: %d %%"):format((db.opacity or 1) * 100 + 0.5))
        tt:AddLine("Click: change transparency", 0.7, 0.7, 0.7)
        tt:AddLine("Mouse wheel: fine-tune", 0.7, 0.7, 0.7)
    end)
    frame.eye = eye
    frame.gear = IconButton(bar, ICON.gear, 13, function(tt) tt:AddLine("Settings") end)
    frame.gear:SetScript("OnClick", function() ToggleConfig() end)
    eye:SetScript("OnClick", function(self)
        local cur, nextStep = db.opacity or 1, OPACITY_STEPS[1]
        for i, v in ipairs(OPACITY_STEPS) do
            if cur > v + 0.01 then
                nextStep = v
                break
            end
            if i == #OPACITY_STEPS then nextStep = OPACITY_STEPS[1] end
        end
        db.opacity = nextStep
        ApplyOpacity()
        self:GetScript("OnEnter")(self)
    end)
    eye:EnableMouseWheel(true)
    eye:SetScript("OnMouseWheel", function(self, delta)
        db.opacity = math.max(0, math.min(1, (db.opacity or 1) + delta * 0.05))
        ApplyOpacity()
        self:GetScript("OnEnter")(self)
    end)

    -- Body: rows, footer, scroll thumb and resize grip; hidden when folded.
    local body = CreateFrame("Frame", nil, frame)
    body:SetFrameLevel(level + 2)
    frame.body = body
    body:EnableMouse(true) -- clicks between rows must not fall through to the world

    frame.status = Text(body, "GameFontHighlightSmall")
    frame.status:SetTextColor(0.5, 0.5, 0.5)

    -- The rows live in `list`, which starts below the search box when that is shown.
    frame.list = CreateFrame("Frame", nil, body)
    CreateSearchBox(body)
    ApplySearchBox()

    frame.thumb = body:CreateTexture(nil, "OVERLAY")
    frame.thumb:SetWidth(2)
    frame.thumb:SetColorTexture(1, 1, 1, 0.45)
    frame.thumb:Hide()

    local grip = IconButton(body, ICON.resize, 12)
    frame.grip = grip
    grip:SetScript("OnMouseDown", function() frame:StartSizing(DIRS[Dir()].grip) end)
    grip:SetScript("OnMouseUp", function()
        frame:StopMovingOrSizing()
        db.width, db.height = frame:GetSize()
        SavePosition()
        ApplyPosition()
        Render()
    end)
    frame:SetScript("OnSizeChanged", function() if #model > 0 then Render() end end)

    body:EnableMouseWheel(true)
    body:SetScript("OnMouseWheel", function(_, delta)
        offset = offset - delta * 2
        Render()
    end)

    local elapsed = 0
    frame:SetScript("OnUpdate", function(_, dt)
        elapsed = elapsed + dt
        if elapsed > 3 then -- keep distances fresh while open
            elapsed = 0
            Refresh()
        end
    end)
    frame:SetScript("OnShow", Refresh)

    Layout()
    ApplyOpacity()
    frame:Hide()

    if EllesmereUI and EllesmereUI.RegisterSkin then
        EllesmereUI.RegisterSkin(ADDON, function(S)
            skin = S
            -- EUI backdrop and border; we draw the title band ourselves, since it moves with the direction.
            S.Shell(frame.bg, { noTopBar = true })
            if S.EditBox and frame.search then S.EditBox(frame.search) end
            for _, fs in ipairs(fonts) do S.Font(fs) end
            if S.OnLooksChanged then S.OnLooksChanged(Refresh) end
            Refresh()
        end)
    end
end

-- Settings: a small window beside the list (gear button, right-click on the title bar, /wh config).
local config
local configUpdating -- true while UpdateConfig sets the slider, so it doesn't write back
local SECTIONS = {
    { key = "search", label = "Search box" },
    { key = "saved", label = "Saved quests" },
    { key = "shopping", label = "Shopping list" },
    { key = "turnins", label = "Quests to turn in" },
    { key = "rewards", label = "Quest rewards" },
    { key = "goals", label = "Quest goals" },
    { key = "trainers", label = "Trainers" },
    { key = "vendors", label = "Recipes" },
}
local CFG_W = 264

local function UpdateConfig()
    if not config then return end
    local ar, ag, ab = Accent()
    for d, b in pairs(config.dirButtons) do
        local on = Dir() == d
        b.fill:SetColorTexture(ar, ag, ab, on and 0.35 or 0)
        b.label:SetTextColor(on and 1 or 0.75, on and 1 or 0.75, on and 1 or 0.75)
        b.icon:SetVertexColor(on and 1 or 0.7, on and 1 or 0.7, on and 1 or 0.7)
    end
    config.thumb:SetColorTexture(ar, ag, ab, 1)
    configUpdating = true
    config.slider:SetValue(math.floor((db.opacity or 1) * 100 + 0.5))
    configUpdating = nil
    config.opacityValue:SetText(("%d %%"):format((db.opacity or 1) * 100 + 0.5))
    for _, cb in ipairs(config.checks) do cb:SetChecked(not db.hidden[cb.key]) end
    config.markCheck:SetChecked(not db.noMark)
end

local function PlaceConfig()
    config:ClearAllPoints()
    if frame:IsShown() then
        if Dir() == "left" then
            config:SetPoint("TOPRIGHT", frame, "TOPLEFT", -8, 0)
        else
            config:SetPoint("TOPLEFT", frame, "TOPRIGHT", 8, 0)
        end
    else
        config:SetPoint("CENTER")
    end
end

local function CreateConfig()
    local c = CreateFrame("Frame", "WhatsHereConfig", UIParent)
    config = c
    c:SetSize(CFG_W, 330)
    c:SetFrameStrata("DIALOG")
    c:SetClampedToScreen(true)
    c:SetMovable(true)
    c:EnableMouse(true)
    c:RegisterForDrag("LeftButton")
    c:SetScript("OnDragStart", c.StartMoving)
    c:SetScript("OnDragStop", c.StopMovingOrSizing)
    tinsert(UISpecialFrames, "WhatsHereConfig") -- Esc closes it
    c.bg = CreateFrame("Frame", nil, c)
    c.bg:SetAllPoints()
    c.bg:SetFrameLevel(c:GetFrameLevel())
    PaintFallback(c.bg)
    local strip = c.bg:CreateTexture(nil, "BACKGROUND", nil, -5)
    strip:SetPoint("TOPLEFT"); strip:SetPoint("TOPRIGHT"); strip:SetHeight(BAR_H)
    strip:SetColorTexture(0, 0, 0, 0.5)

    local title = Text(c, "GameFontNormal")
    title:SetPoint("TOPLEFT", PAD + 2, -6)
    title:SetText("What's Here – Settings")
    local close = IconButton(c, ICON.close, 12)
    close:SetPoint("TOPRIGHT", -8, -6)
    close:SetScript("OnClick", function() c:Hide() end)

    local y = -(BAR_H + 12)
    local function Heading(text)
        local h = Text(c, "GameFontNormalSmall")
        h:SetPoint("TOPLEFT", PAD + 2, y)
        h:SetText(text)
        y = y - 18
        return h
    end

    -- Which way the list opens: four toggle buttons.
    Heading("Open the list")
    c.dirButtons = {}
    local bw = (CFG_W - 2 * PAD - 3 * 4) / 4
    for i, d in ipairs(DIR_ORDER) do
        local b = CreateFrame("Button", nil, c)
        b:SetSize(bw, 40)
        b:SetPoint("TOPLEFT", PAD + (i - 1) * (bw + 4), y)
        local edge = b:CreateTexture(nil, "BACKGROUND")
        edge:SetAllPoints()
        edge:SetColorTexture(1, 1, 1, 0.06)
        b.fill = b:CreateTexture(nil, "BORDER")
        b.fill:SetAllPoints()
        local hl = b:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.08)
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetSize(12, 12)
        b.icon:SetPoint("TOP", 0, -6)
        b.icon:SetTexture(ICON[d])
        b.label = Text(b, "GameFontHighlightSmall")
        b.label:SetPoint("BOTTOM", 0, 5)
        b.label:SetText(({ down = "Down", up = "Up", right = "Right", left = "Left" })[d])
        b:SetScript("OnClick", function()
            SetDirection(d)
            PlaceConfig()
            UpdateConfig()
        end)
        c.dirButtons[d] = b
    end
    y = y - 40 - 14

    -- Background opacity: a plain slider with an accent thumb (EUI has no slider skin).
    Heading("Background")
    c.opacityValue = Text(c, "GameFontHighlightSmall")
    c.opacityValue:SetPoint("TOPRIGHT", -(PAD + 2), y + 18)
    local s = CreateFrame("Slider", nil, c)
    c.slider = s
    s:SetOrientation("HORIZONTAL")
    s:SetSize(CFG_W - 2 * PAD - 8, 16)
    s:SetPoint("TOPLEFT", PAD + 4, y)
    s:SetMinMaxValues(0, 100)
    s:SetValueStep(5)
    if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
    local track = s:CreateTexture(nil, "BACKGROUND")
    track:SetHeight(4)
    track:SetPoint("LEFT"); track:SetPoint("RIGHT")
    track:SetColorTexture(1, 1, 1, 0.15)
    c.thumb = s:CreateTexture(nil, "OVERLAY")
    c.thumb:SetSize(8, 16)
    s:SetThumbTexture(c.thumb)
    s:EnableMouseWheel(true)
    s:SetScript("OnMouseWheel", function(self, delta) self:SetValue(self:GetValue() + delta * 5) end)
    s:SetScript("OnValueChanged", function(_, v)
        if configUpdating then return end
        db.opacity = math.floor(v + 0.5) / 100
        ApplyOpacity()
        c.opacityValue:SetText(("%d %%"):format(db.opacity * 100 + 0.5))
    end)
    y = y - 16 - 14

    -- Sections to show.
    Heading("Show")
    c.checks = {}
    for _, sec in ipairs(SECTIONS) do
        local cb = CreateFrame("CheckButton", nil, c, "UICheckButtonTemplate")
        cb:SetSize(20, 20)
        cb:SetPoint("TOPLEFT", PAD, y + 2)
        cb.key = sec.key
        local tpl = type(cb.Text) == "table" and cb.Text or (type(cb.text) == "table" and cb.text)
        if tpl then tpl:SetText("") end -- we draw our own label (skinned font)
        local label = Text(c, "GameFontHighlightSmall")
        label:SetPoint("LEFT", cb, "RIGHT", 4, 0)
        label:SetText(sec.label)
        cb:SetScript("OnClick", function(self)
            db.hidden[self.key] = not self:GetChecked() or nil
            if self.key == "search" then ApplySearchBox() end
            Refresh()
        end)
        if skin and skin.Checkbox then skin.Checkbox(cb) end
        c.checks[#c.checks + 1] = cb
        y = y - 22
    end
    y = y - 8

    Heading("Click")
    local mc = CreateFrame("CheckButton", nil, c, "UICheckButtonTemplate")
    c.markCheck = mc
    mc:SetSize(20, 20)
    mc:SetPoint("TOPLEFT", PAD, y + 2)
    local mtpl = type(mc.Text) == "table" and mc.Text or (type(mc.text) == "table" and mc.text)
    if mtpl then mtpl:SetText("") end
    local mlabel = Text(c, "GameFontHighlightSmall")
    mlabel:SetPoint("LEFT", mc, "RIGHT", 4, 0)
    mlabel:SetText("Target and star a nearby NPC")
    mc:SetScript("OnClick", function(self)
        db.noMark = not self:GetChecked() or nil
        Refresh()
    end)
    if skin and skin.Checkbox then skin.Checkbox(mc) end
    y = y - 22 - 8

    local reset = CreateFrame("Button", nil, c, "UIPanelButtonTemplate")
    reset:SetSize(CFG_W - 2 * PAD, 22)
    reset:SetPoint("TOPLEFT", PAD, y)
    reset:SetText("Reset window position and size")
    reset:SetScript("OnClick", function()
        db.pos, db.width, db.height = nil, nil, nil
        Layout()
        PlaceConfig()
        Refresh()
    end)
    if skin and skin.Button then skin.Button(reset) end
    y = y - 22 - PAD
    c:SetHeight(-y)

    if skin then skin.Shell(c.bg) end -- EUI backdrop, title strip and border
    c:SetScript("OnShow", UpdateConfig)
    c:Hide()
end

ToggleConfig = function()
    if not config then CreateConfig() end
    if config:IsShown() then
        config:Hide()
    else
        PlaceConfig()
        config:Show()
    end
end

function WhatsHere_Toggle()
    if not frame then return end
    db.shown = not frame:IsShown()
    frame:SetShown(db.shown)
end

BINDING_HEADER_WHATSHERE = "What's Here"
BINDING_NAME_WHATSHERE_TOGGLE = "Show/hide What's Here"

local function RegisterLauncher()
    local LDB = LibStub and LibStub("LibDataBroker-1.1", true)
    if not LDB then return end
    local obj = LDB:NewDataObject("WhatsHere", {
        type = "launcher",
        icon = "Interface\\Icons\\INV_Misc_Note_01",
        OnClick = WhatsHere_Toggle,
        OnTooltipShow = function(tt)
            tt:AddLine("What's Here")
            tt:AddLine("Click: show/hide the list", 1, 1, 1)
        end,
    })
    local icon = LibStub("LibDBIcon-1.0", true)
    if icon and obj then
        db.minimap = db.minimap or {}
        icon:Register("WhatsHere", obj, db.minimap)
    end
end

----------------------------------------------------------------------------------------------
-- Events
----------------------------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
events:SetScript("OnEvent", function(_, event, arg1)
    if event == "ADDON_LOADED" then
        if arg1 == ADDON then
            WhatsHereDB = WhatsHereDB or {}
            db = WhatsHereDB
            if db.shown == nil then db.shown = true end -- first install: open straight away
            db.collapsed = db.collapsed or {}
            db.prices = db.prices or {}
            db.stock = db.stock or {} -- npcId -> { [itemId] = true } as seen at the merchant
            db.hidden = db.hidden or {}
            db.allProfessions, db.point = nil, nil -- removed options
            WhatsHereCharDB = WhatsHereCharDB or {}
            charDb = WhatsHereCharDB
            charDb.saved = charDb.saved or {}
            charDb.favs = charDb.favs or {}
        end
        return
    end
    if event == "PLAYER_LOGIN" then
        if not (LQ and LQ.Npc and LQ.Item and LQ.Quest) then
            Print("QuestieDB is missing or too old – addon disabled.")
            return
        end
        playerFaction = UnitFactionGroup("player") == "Horde" and "H" or "A"
        LoadZones()
        ScanProfessions()
        CreateMainFrame()
        RegisterLauncher()
        for _, ev in ipairs({ "ZONE_CHANGED_NEW_AREA", "ZONE_CHANGED", "ZONE_CHANGED_INDOORS", "PLAYER_ENTERING_WORLD",
            "QUEST_LOG_UPDATE", "QUEST_TURNED_IN", "QUEST_ACCEPTED", "SKILL_LINES_CHANGED", "LEARNED_SPELL_IN_TAB",
            "NEW_RECIPE_LEARNED", "TRADE_SKILL_LIST_UPDATE", "GET_ITEM_INFO_RECEIVED", "TRAINER_CLOSED",
            "PLAYER_LEVEL_UP", "QUEST_REMOVED", "MERCHANT_SHOW", "MERCHANT_UPDATE", "BAG_UPDATE_DELAYED",
            "PLAYER_REGEN_DISABLED" }) do
            pcall(events.RegisterEvent, events, ev)
        end
        perf.since = GetTime()
        C_Timer.After(5, BuildIndex) -- let Questie finish its own startup first
        if db.shown then frame:Show() end
        return
    end
    if event == "PLAYER_REGEN_DISABLED" then -- last moment the secure marker button may be hidden
        HideMark()
        return
    end
    if event == "MERCHANT_SHOW" or event == "MERCHANT_UPDATE" then ScanMerchant() end
    if event == "SKILL_LINES_CHANGED" or event == "LEARNED_SPELL_IN_TAB" or event == "NEW_RECIPE_LEARNED"
        or event == "TRAINER_CLOSED" or event == "TRADE_SKILL_LIST_UPDATE" then
        ScanProfessions()
        for k, v in pairs(spellKnown) do
            if v ~= true then spellKnown[k] = nil end
        end
    end
    perf.ev[event] = (perf.ev[event] or 0) + 1
    if (event == "QUEST_TURNED_IN" or event == "QUEST_REMOVED") and arg1 and charDb.saved[arg1] then
        charDb.saved[arg1] = nil
    end
    RequestRefresh()
end)

SLASH_WHATSHERE1 = "/whatshere"
SLASH_WHATSHERE2 = "/wh"
SlashCmdList.WHATSHERE = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    if not frame then return end
    if msg == "reset" then
        db.pos, db.width, db.height, db.opacity, db.windowCollapsed, db.direction = nil, nil, nil, nil, nil, nil
        Layout()
        ApplyOpacity()
        db.shown = true
        frame:Show()
        Refresh()
    elseif msg == "config" or msg == "settings" or msg == "options" then
        ToggleConfig()
    elseif msg:match("^open") then
        local d = msg:match("^open%s+(%a+)")
        if d and DIRS[d] then
            SetDirection(d)
            Print("opens " .. DIRS[d].label:lower() .. ".")
        else
            Print("usage: /wh open down | up | left | right")
        end
    elseif msg == "perf" then
        local secs = GetTime() - (perf.since or GetTime())
        local n = math.max(perf.n, 1)
        Print(("perf over %.0f s: %d refreshes, avg %.2f ms, worst %.2f ms."):format(secs, perf.n, perf.total / n, perf.max))
        local parts = {}
        for k, v in pairs(perf.t) do parts[#parts + 1] = ("%s %.2f"):format(k, v / n) end
        table.sort(parts)
        Print("avg ms per refresh: " .. table.concat(parts, ", "))
        local calls = {}
        for k, v in pairs(perf.c) do calls[#calls + 1] = k .. " " .. v end
        table.sort(calls)
        Print("calls: " .. (#calls > 0 and table.concat(calls, ", ") or "none"))
        local evs = {}
        for k, v in pairs(perf.ev) do evs[#evs + 1] = { k, v } end
        table.sort(evs, function(a, b) return a[2] > b[2] end)
        for i = 1, #evs do evs[i] = evs[i][1] .. " " .. evs[i][2] end
        Print("events: " .. (#evs > 0 and table.concat(evs, ", ", 1, math.min(#evs, 6)) or "none"))
        perf.n, perf.total, perf.max, perf.t, perf.c, perf.ev, perf.since = 0, 0, 0, {}, {}, {}, GetTime()
    elseif msg == "find" or msg:match("^find%s") or msg == "search" or msg:match("^search%s") then
        local text = msg:match("^%a+%s+(.+)$") or ""
        db.shown = true
        frame:Show()
        if db.windowCollapsed then ToggleCollapsed() end
        if frame.search:IsShown() then frame.search:SetText(text) end
        SetQuery(text)
    elseif msg == "status" then
        local nv = 0
        for _ in pairs(index.vendors) do nv = nv + 1 end
        Print(("index: %s, %d trainers, %d recipe vendors, %d vendor items."):format(index.state, #index.trainers, nv, #index.goods))
    else
        WhatsHere_Toggle()
    end
end
