-- Run the addon against real QuestieDB with mocked WoW UI/API. args: questiedbDir toolsDir addonLua uiMapId
io.stdout:setvbuf("no")
dofile(arg[2] .. "/encoding.lua")
LibQuestieDB = dofile(arg[2] .. "/harness.lua")
local MAP = tonumber(arg[4] or 1454)
bit = require("bit"); loadstring = loadstring
local timers, frames, texts = {}, {}, {}
C_Timer = { After = function(_, f) timers[#timers+1] = f end }
InCombatLockdown = function() return COMBAT end
local function stub(kind)
  local o = { scripts = {}, shown = kind ~= "toplevel", kind = kind }
  return setmetatable(o, { __index = function(t, k)
    if k == "row" then return nil end
    if k == "SetScript" then return function(self, n, f) self.scripts[n] = f end end
    if k == "GetHeight" then return function() return 440 end end
    if k == "GetFrameLevel" then return function() return 1 end end
    if k == "GetScript" then return function(self, n) return self.scripts[n] end end
    if k == "GetSize" then return function() return 380, 440 end end
    if k == "IsShown" then return function(self) return self.shown end end
    if k == "Show" then return function(self) self.shown = true if self.scripts.OnShow then self.scripts.OnShow(self) end end end
    if k == "Hide" then return function(self) self.shown = false end end
    if k == "SetShown" then return function(self, v) self.shown = v and true or false end end
    if k == "SetText" then return function(self, v) self.text = v end end
    if k == "CreateFontString" then return function() local f = stub("fs") texts[#texts+1] = f return f end end
    if k == "CreateTexture" then return function() return stub("tex") end end
    if k == "CreateAnimationGroup" or k == "CreateAnimation" then return function() return stub("anim") end end
    if k == "GetPoint" then return function() return "RIGHT", nil, "RIGHT", 0, 0 end end
    if k == "RegisterEvent" then return function() end end
    if k == "GetEffectiveScale" then return function() return 1 end end
    if k == "GetTop" or k == "GetRight" then return function() return 500 end end
    if k == "GetLeft" or k == "GetBottom" then return function() return 100 end end
    if k == "GetRect" then return function() return 10, 20, 300, 30 end end
    if k == "IsMouseOver" then return function(self) return rawget(self, "mouse") end end
    if k == "SetAttribute" then return function(self, n, v) rawset(self, "attr_" .. n, v) end end
    if k == "IsOwned" then return function() return true end end
    return function() end
  end })
end
CreateFrame = function(_, name, parent) local f = stub(name and "toplevel" or "frame") frames[#frames+1] = f if name then _G[name] = f end return f end
UIParent = stub("ui"); UISpecialFrames = {}; GameTooltip = stub("tt"); GameTooltip_Hide = function() end
DEFAULT_CHAT_FRAME = { AddMessage = function(_, m) print("CHAT", m) end }
geterrorhandler = function() return function(e) print("ERROR", e) end end
GetTime = function() return os.clock() end
UnitFactionGroup = function() return "Horde" end
ITEM_SPELL_KNOWN = "Already known"
GetProfessions = function() if os.getenv("COOK") then return 1, 2, nil, nil, 5 end return 1, 2 end
GetProfessionInfo = function(i) if i == 5 then return "Cooking", 0, tonumber(os.getenv("COOK")), 300, 0, 0, 185 end if i == 1 then return "Leatherworking", 0, LW_RANK, 150, 0, 0, 165 elseif os.getenv("ALCH") then return "Alchemy", 0, tonumber(os.getenv("ALCH")), 225, 0, 0, 171 else return "Skinning", 0, 110, 150, 0, 0, 393 end end
IsPlayerSpell = function(id) return id < 5000 end
C_Spell = { GetSpellName = function(id) return "Spell" .. id end }
GetCoinTextureString = function(c) return c .. "c" end
C_Item = { IsUsableItem = function(id) if os.getenv("USABLE") then return os.getenv("USABLE") == "1" end return id % 2 == 0 end, GetItemNameByID = function() return nil end, RequestLoadItemDataByID = function() end }
CreateVector2D = function(x, y) return { GetXY = function() return x, y end } end
C_Map = {
  GetBestMapForUnit = function() return MAP end,
  GetMapInfo = function(id) return { name = "Map" .. id, mapType = 3, parentMapID = 1411 } end,
  GetPlayerMapPosition = function() return CreateVector2D(0.5, 0.5) end,
  GetWorldPosFromMapPos = function(ui, v) local x, y = v:GetXY() local o = os.getenv("SPREAD") and (ui % 50) * 3000 or 0 return 1, CreateVector2D(x * 1000 + o, y * 1000) end,
  CanSetUserWaypointOnMap = function() return true end, SetUserWaypoint = function(p) print("WAYPOINT", p.map, p.x, p.y) end,
}
UiMapPoint = { CreateFromCoordinates = function(m, x, y) return { map = m, x = x, y = y } end }
C_SuperTrack = { SetSuperTrackedUserWaypoint = function() end }
GetQuestDifficultyColor = function() return { r = 1, g = 1, b = 0 } end
local log = { { questID = 783, title = "A Threat Within", level = 1 }, { questID = 4641, title = "Your Place In The World", level = 1 }, { questID = 840, title = "Conscript of the Horde", level = 10 },
  { questID = 817, title = "Practical Prey", level = 8 }, { questID = 790, title = "Sarkoth", level = 4 }, { questID = 5441, title = "Lazy Peons", level = 4 } }
local objectives = { [840] = { {} }, [817] = { { text = "Durotar Tiger Fur: 2/4", finished = false } },
  [790] = { { text = "Sarkoth's Mangled Claw: 1/1", finished = os.getenv("SARKOTH_DONE") == "1" } }, [5441] = { { text = "Peons Awoken: 1/5", finished = false } } }
C_QuestLog = {
  GetNumQuestLogEntries = function() return #log end, GetInfo = function(i) return log[i] end,
  IsComplete = function(q) return q == 783 end, IsFailed = function() return false end,
  GetQuestObjectives = function(q) return objectives[q] or {} end,
}
SlashCmdList = {}
UnitLevel = function() return tonumber(os.getenv("LEVEL") or 30) end
GetItemCount = function(id) return id == 3030 and 1200 or 0 end
debugprofilestop = function() return os.clock() * 1000 end
NaowhForever = {}
do -- Naowh 1.9.7 moved RecipeData into NaowhForever_ProfessionsData (load on demand)
  local d = os.getenv("NAOWH")
  local f = io.open(d .. "/Data/RecipeData.lua") or io.open(d .. "/RecipeData.lua")
  if f then f:close() end
  dofile(io.open(d .. "/Data/RecipeData.lua") and (d .. "/Data/RecipeData.lua") or (d .. "/RecipeData.lua"))
end
LW_RANK = tonumber(os.getenv("LW") or 120)
local S = { Shell = function() print("SKIN Shell") end, Font = function() end, GetAccentColor = function() return 0.05, 0.82, 0.62 end, OnLooksChanged = function() end }
EllesmereUI = { RegisterSkin = function(n, f) print("SKIN register", n) f(S) end }
if os.getenv("PRESET_CHAR") then WhatsHereCharDB = loadstring("return " .. os.getenv("PRESET_CHAR"))() end
if os.getenv("PRESET_DB") then WhatsHereDB = loadstring("return " .. os.getenv("PRESET_DB"))() end -- PRESET_DB
local chunk = assert(loadfile(arg[3]))
chunk("WhatsHere", {})
local ev = frames[1]
ev.scripts.OnEvent(ev, "ADDON_LOADED", "WhatsHere")
ev.scripts.OnEvent(ev, "PLAYER_LOGIN")
print("after login: frame shown =", WhatsHereFrame.shown, "db.shown =", WhatsHereDB.shown)
for _, f in ipairs(timers) do f() end timers = {}
local t0 = os.clock()
for _, f in ipairs(frames) do while f.scripts.OnUpdate and f.kind == "frame" do f.scripts.OnUpdate(f, 0.016) end end
print(("index built in %.1fs"):format(os.clock() - t0))
SlashCmdList.WHATSHERE("status")
WhatsHereFrame:Show()
-- print visible rows: row fontstrings are created in groups of 5 per row (line1, line2, right, header)
local rows = {}
for _, f in ipairs(frames) do if f.kind == "frame" and rawget(f, "entry") then rows[#rows+1] = f end end
for _, r in ipairs(rows) do
  local e = rawget(r, "entry")
  if e.header then print(("== %s (%s)"):format(e.text, tostring(e.count)))
  else print(("  %s | %s | %s | loc=%s"):format(e.kind, e.title or e.name, e.who or e.sub or e.what and (tostring(e.progress) .. " / " .. e.what) or "", e.loc and (e.loc.ui .. " " .. e.loc.x .. "," .. e.loc.y .. (e.loc.here and " here" or "")) or "nil")) end
end
for _, r in ipairs(rows) do local e = rawget(r, "entry") if e and not e.header then r.scripts.OnClick(r, "LeftButton") break end end
for _, r in ipairs(rows) do local e = rawget(r, "entry") if e and e.kind == "vendor" then for _, x in ipairs(e.recipes) do print("    recipe", x.id, x.name) end end end
for _, r in ipairs(rows) do local e = rawget(r, "entry") if e and e.kind == "trainer" then local o = e.offer
  print("    trainer", e.name, o and ("rank=" .. tostring(o.rank and o.rank.name) .. " recipes=" .. #o.recipes .. " cost=" .. o.cost) or "no data") end end
-- fold / unfold through the title bar click
local bar for _, f in ipairs(frames) do if rawget(f, "scripts").OnMouseUp and rawget(f, "scripts").OnDragStart then bar = f end end
bar.scripts.OnMouseUp(bar, "LeftButton") print("folded:", WhatsHereDB.windowCollapsed, "sub:", WhatsHereFrame.sub.text)
bar.scripts.OnMouseUp(bar, "LeftButton") print("unfolded:", WhatsHereDB.windowCollapsed)
print("expanded sub:", WhatsHereFrame.sub.text, "icon shown:", WhatsHereFrame.questIcon.shown)
bar.scripts.OnMouseUp(bar, "LeftButton") print("folded sub:", WhatsHereFrame.sub.text)
-- right-click save toggle on the first goal row
for _, r in ipairs(rows) do local e = rawget(r, "entry") if e and e.kind == "goal" then r.IsMouseOver = function() return false end r.scripts.OnClick(r, "RightButton") print("saved after right-click:", WhatsHereCharDB.saved[e.quest]) break end end

-- SHOP=1: vendor search and shopping list
if os.getenv("SHOP") then
  local function dump(label)
    for _, f in ipairs(timers) do f() end timers = {}
    print("---- " .. label)
    for _, f in ipairs(frames) do
      local e = rawget(f, "entry")
      if e and f.shown then
        if e.header then print(("== %s (%s)"):format(e.text, tostring(e.count)))
        else print(("  %s | %s | %s | %s | %s"):format(e.kind, tostring(e.name), tostring(e.who), e.loc and (e.loc.zoneName or "?") .. " " .. tostring(e.loc.dist and math.floor(e.loc.dist)) or "nil",
          (e.cat and ("cat=" .. e.cat.key) or "") .. (e.fav and " fav" or "") .. " count=" .. tostring(e.count))) end
      end
    end
  end
  local t = os.clock()
  SlashCmdList.WHATSHERE(os.getenv("Q") or "find arrow")
  for _, f in ipairs(timers) do f() end timers = {}
  dump("search " .. ("%.1f ms"):format((os.clock() - t) * 1000))
  -- right-click the category row and the first plain item → favourites
  WhatsHereFrame.GetTop = function() return 500 end
  GameTooltip.AddLine = function(_, t) print("TT", t) end
  GameTooltip.AddDoubleLine = function(_, a, b) print("TT", a, "|", b) end
  GameTooltip.SetItemByID = function(_, id) print("TT item", id) end
  for _, f in ipairs(frames) do local e = rawget(f, "entry") if e and f.shown and e.kind == "item" then f.GetTop = function() return 400 end f.scripts.OnEnter(f) break end end
  for _, f in ipairs(frames) do local e = rawget(f, "entry") if e and f.shown and e.kind == "item" and e.cat then f.IsMouseOver = function() return false end f.scripts.OnClick(f, "RightButton") break end end
  for _, f in ipairs(frames) do local e = rawget(f, "entry") if e and f.shown and e.kind == "item" and not e.cat then f.IsMouseOver = function() return false end f.scripts.OnClick(f, "RightButton") break end end
  SlashCmdList.WHATSHERE("find water")
  dump("water")
  SlashCmdList.WHATSHERE("find")
  for _, f in ipairs(timers) do f() end timers = {}
  if WhatsHereDB.windowCollapsed then SlashCmdList.WHATSHERE("find") end
  dump("cleared; favs=" .. #WhatsHereCharDB.favs)
  for _, f in ipairs(frames) do local e = rawget(f, "entry") if e and f.shown and e.kind == "item" then f.scripts.OnClick(f, "LeftButton") break end end
  local t2 = os.clock() for _ = 1, 20 do WhatsHereFrame.scripts.OnShow() end print(("20 refreshes: %.1f ms each"):format((os.clock() - t2) * 50))
end

-- STOCK=1: expand an item's vendors, then visit a merchant that doesn't sell it (Undercity 1458: Crystal Vial)
if os.getenv("STOCK") then
  local function run() for _, f in ipairs(timers) do f() end timers = {} end
  local function dump(label)
    run()
    print("---- " .. label)
    local list = {}
    for _, f in ipairs(frames) do local e = rawget(f, "entry") if e and f.shown then list[#list + 1] = { f = f, e = e } end end
    for _, r in ipairs(list) do local e = r.e
      if e.header then print("== " .. e.text) else print(("  %s | %s | %s | %s | here=%s %s"):format(e.kind, e.name, tostring(e.who), e.loc and (e.loc.here and math.floor(e.loc.dist or -1) or e.loc.zoneName) or "nil", tostring(e.hereCount), e.checked and "CHECKED" or "")) end
      print("      line2: " .. tostring(r.f.line2.text))
    end
    return list
  end
  strsplit = function(sep, str) local t = {} for p in (str .. sep):gmatch("(.-)%" .. sep) do t[#t + 1] = p end return unpack(t) end
  SlashCmdList.WHATSHERE("find crystal vial")
  local list = dump("search")
  for _, r in ipairs(list) do if r.e.kind == "item" then r.f.scripts.OnClick(r.f, "LeftButton") break end end
  list = dump("expanded")
  -- open Daniel Bartlett (4561): sells Empty/Leaded Vial and a made-up 2nd item, not Crystal Vial
  UnitGUID = function() return "Creature-0-1-0-1-4561-0000000001" end
  local items = { 3371, 3372, 2320 }
  GetMerchantNumItems = function() return #items end
  GetMerchantItemID = function(i) return items[i] end
  C_Item.GetItemInfoInstant = function() return nil, nil, nil, nil, nil, 7 end
  local ev = frames[1]
  ev.scripts.OnEvent(ev, "MERCHANT_SHOW")
  SlashCmdList.WHATSHERE("find")
  SlashCmdList.WHATSHERE("find crystal vial")
  dump("after visiting Bartlett")
  print("stock saved:", WhatsHereDB.stock[4561] and WhatsHereDB.stock[4561][3371])
  SlashCmdList.WHATSHERE("find leaded vial")
  list = dump("leaded vial")
  for _, r in ipairs(list) do if r.e.kind == "item" then r.f.scripts.OnClick(r.f, "LeftButton") break end end
  dump("leaded expanded")
end

-- MARK=1: secure marker button over a nearby NPC row (Undercity 1458: stable master)
if os.getenv("MARK") then
  local function run() for _, f in ipairs(timers) do f() end timers = {} end
  SlashCmdList.WHATSHERE("find stable")
  run()
  WhatsHereFrame.list.mouse = true
  local row
  for _, f in ipairs(frames) do local e = rawget(f, "entry") if e and f.shown and e.kind == "npc" and e.loc then row = f break end end
  local ui = row.entry.loc.ui
  C_Map.GetBestMapForUnit = function() return ui end -- stand in the stable master's zone
  SlashCmdList.WHATSHERE("find")
  SlashCmdList.WHATSHERE("find stable")
  run()
  for _, f in ipairs(frames) do local e = rawget(f, "entry") if e and f.shown and e.kind == "npc" and e.loc then row = f break end end
  local e = row.entry
  print("row:", e.kind, e.who, e.loc.ui, e.loc.x, e.loc.y, "here", e.loc.here)
  local function at(dx) C_Map.GetPlayerMapPosition = function() return CreateVector2D(e.loc.x / 100 + dx, e.loc.y / 100) end end
  local function hover()
    row.mouse = true
    row.scripts.OnEnter(row)
    local b = _G.WhatsHereMarkButton
    return b and b.shown, b and rawget(b, "attr_macrotext1")
  end
  at(0.003) -- 3 yd in the mock world
  print("near:", hover())
  local b = WhatsHereMarkButton
  print("type1:", rawget(b, "attr_type1"))
  b.scripts.PostClick(b, "LeftButton", true)
  print("down click ignored (no waypoint above)")
  b.scripts.PostClick(b, "LeftButton", false)
  b.scripts.OnLeave(b)
  print("after leave shown:", b.shown)
  at(0.2) -- 200 yd
  print("far:", hover())
  at(0.003)
  print("near again:", hover())
  COMBAT = true
  print("combat hover keeps:", hover())
  local ev = frames[1]
  COMBAT = false
  ev.scripts.OnEvent(ev, "PLAYER_REGEN_DISABLED")
  print("after REGEN_DISABLED shown:", b.shown)
  WhatsHereDB.noMark = true
  print("disabled:", hover())
  WhatsHereDB.noMark = nil
  -- seller rows (Crystal Vial vendors in Undercity) get it too
  C_Map.GetBestMapForUnit = function() return 1458 end
  SlashCmdList.WHATSHERE("find")
  SlashCmdList.WHATSHERE("find crystal vial")
  run()
  for _, f in ipairs(frames) do local x = rawget(f, "entry") if x and f.shown and x.kind == "item" then x.loc.dist = 0 f.scripts.OnClick(f, "LeftButton") break end end
  run()
  for _, f in ipairs(frames) do local x = rawget(f, "entry") if x and f.shown and not x.header then print("  row", x.kind, x.name, x.who, x.loc and x.loc.ui, x.loc and x.loc.here) end end
  for _, f in ipairs(frames) do local x = rawget(f, "entry") if x and f.shown and x.kind == "seller" and x.loc.here then
    row, e = f, x
    at(0.002)
    print("seller", x.name, hover())
    break end end
end

-- REWARD=1: quest rewards on turn-in rows (quest 783 is complete in the mock log)
if os.getenv("REWARD") then
  local function run() for _, f in ipairs(timers) do f() end timers = {} end
  local loaded = os.getenv("REWARD") ~= "loading"
  local choices = { { "Rugged Boots", 132539, 1, 2, true, 1001 }, { "Cloth Robe", 132644, 1, 1, false, 1002 }, { "Leather Gloves", 132952, 1, 2, true, 1003 } }
  GetNumQuestLogChoices = function(q) return q == 783 and #choices or 0 end
  GetQuestLogChoiceInfo = function(i, q) local c = choices[i] return loaded and c[1] or nil, c[2], c[3], c[4], c[5], c[6] end
  GetNumQuestLogRewards = function(q) return q == 783 and 1 or 0 end
  GetQuestLogRewardInfo = function(i, q) return "Healing Potion", 134830, 3, 1, true, 929 end
  GetQuestLogRewardMoney = function(q) return q == 783 and 12345 or q == 4641 and 655 or 0 end
  GetQuestLogRewardXP = function(q) return q == 783 and 450 or q == 4641 and 2100 or 0 end
  BreakUpLargeNumbers = function(n) return tostring(n):reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "") end
  ITEM_QUALITY_COLORS = { [1] = { hex = "|cffffffff" }, [2] = { hex = "|cff1eff00" } }
  local lines = {}
  GameTooltip.AddLine = function(_, t) lines[#lines + 1] = t end
  GameTooltip.AddDoubleLine = function(_, a, b) lines[#lines + 1] = a .. " | " .. b end
  SlashCmdList.WHATSHERE("find")
  run()
  WhatsHereFrame.scripts.OnShow(WhatsHereFrame)
  run()
  for _, f in ipairs(frames) do local e = rawget(f, "entry") if e and f.shown and e.kind == "quest" then
    print("ROW", e.quest, e.title, "| line2:", f.line2.text)
    if e.quest == 783 then f.scripts.OnEnter(f) end
  end end
  for _, f in ipairs(frames) do local e = rawget(f, "entry") if e and f.shown and e.header then print("HDR", f.header.text) end end
  for _, l in ipairs(lines) do print("TT", l) end
  WhatsHereDB.hidden.rewards = true
  WhatsHereFrame.scripts.OnShow(WhatsHereFrame)
  for _, f in ipairs(frames) do local e = rawget(f, "entry") if e and f.shown and e.quest == 783 and e.kind == "quest" then print("HIDDEN line2:", f.line2.text) end end
end
