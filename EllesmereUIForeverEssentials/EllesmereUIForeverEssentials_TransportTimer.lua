if EUI_CLIENT_BLOCKED then return end -- pre-12.1 client failsafe (EllesmereUI_ClientGate.lua)
if not (EllesmereUI and EllesmereUI.IS_FOREVER) then return end
-------------------------------------------------------------------------------
--  EllesmereUIForeverEssentials_TransportTimer.lua  (WoW Forever only)
--  Transport Timer: a panel at each dock with the time to the next departures.
--
--  Every transport's place in its loop is the server's millisecond clock, kept
--  in 32 bits (it wraps every 2^32 ms, about 49.7 days), modulo the loop
--  length, so the times follow from the clock alone. Where they are off, Tune
--  Departure Times adds a button to each row that corrects its route.
-------------------------------------------------------------------------------
local _, module = ...

-- Settings live in EllesmereUIDB.transportTimer; unset keys read these.
--   enabled  the timer is on
--   tune     the rows have their tuning buttons
--   offsets  [line key] = seconds added to that line's departures (negative:
--            earlier); a line without one runs as the data has it
--   pos      the panel's place, from unlock mode
local F = module.Feature("transportTimer", { enabled = false, tune = false },
    { point = "TOP", relPoint = "TOP", x = 0, y = -180 })

local floor = math.floor

-- The server's millisecond clock wraps at 2^32 ms.
local WRAP = 4294967.296

-- How near a dock the panel shows, in yards.
local RANGE = 200

-- Every line: its key in the saved offsets (never rename one), its loop
-- length, and its docks in travel order with the departure (seconds into the
-- loop), the dock's zone map and the area that names it (as the map pins in
-- EllesmereUIForeverEssentials_MapTravelData.lua have it). The times are from
-- the game's TaxiPathNode data, client build 1.60.1.70790, as Azeroth Tripview
-- (GPL-3.0) lists them; it gives the trams' times separately.
local TRAM = "tram"  -- the Deeprun Tram, known by its instance
local TRAM_INSTANCE = 369
local LINES = {
    -- Boats
    { key = "MenethilTheramore", period = 329.31492,
      { dock = "Menethil Harbor", map = 1437, area = 150, at = 114.307 },
      { dock = "Theramore", map = 1445, area = 513, at = 277.990 } },
    { key = "MenethilSouthshoreAuberdine", period = 486.20714,
      { dock = "Menethil Harbor", map = 1437, area = 150, at = 103.526 },
      { dock = "Southshore", map = 1424, area = 271, at = 305.665 },
      { dock = "Auberdine", map = 1439, area = 442, at = 450.266 } },
    { key = "RuttheranAuberdine", period = 316.10283,
      { dock = "Rut'theran Village", map = 1438, area = 702, at = 102.033 },
      { dock = "Auberdine", map = 1439, area = 442, at = 266.286 } },
    { key = "StormwindAuberdine", period = 246.63489,
      { dock = "Auberdine", map = 1439, area = 442, at = 94.394 },
      { dock = "Stormwind Harbor", map = 1453, area = 17203, at = 221.662 } },
    { key = "FeathermoonForgottenCoast", period = 317.04420,
      { dock = "Feathermoon Stronghold", map = 1444, area = 1116, at = 30.000 },
      { dock = "The Forgotten Coast", map = 1444, area = 1108, at = 150.108 } },
    { key = "RatchetBootyBay", period = 350.82235,
      { dock = "Ratchet", map = 1413, area = 392, at = 126.858 },
      { dock = "Booty Bay", map = 1434, area = 35, at = 293.731 } },
    { key = "TanarisRiverglades", period = 271.03630,
      { dock = "Steamwheedle Port", map = 1446, area = 977, at = 97.910 },
      { dock = "Powderfuse Port", map = 2548, area = 16727, at = 234.382 } },
    -- Zeppelins and skycutters
    { key = "OrgrimmarUndercity", period = 356.28720,
      { dock = "Orgrimmar", map = 1411, area = 1637, at = 109.775 },
      { dock = "Undercity", map = 1420, area = 1497, at = 300.694 } },
    { key = "OrgrimmarGromgol", period = 303.46620,
      { dock = "Grom'gol", map = 1434, area = 117, at = 98.559 },
      { dock = "Orgrimmar", map = 1411, area = 1637, at = 263.577 } },
    { key = "UndercityGromgol", period = 335.29720,
      { dock = "Grom'gol", map = 1434, area = 117, at = 113.877 },
      { dock = "Undercity", map = 1420, area = 1497, at = 293.155 } },
    { key = "MulgoreZephras", period = 346.75970,
      { dock = "Skywatch Plateau", map = 1412, area = 17045, at = 138.518 },
      { dock = "Windshapers Dock", map = 2521, area = 16628, at = 271.910 } },
    { key = "DalaranZephras", period = 358.81310,
      { dock = "Dalaran", map = 1416, area = 279, at = 145.155 },
      { dock = "High Order Dock", map = 2521, area = 16628, at = 312.768 } },
    -- Deeprun Tram
    { key = "TramNorth", track = "N", period = 143.33300,
      { dock = "Stormwind", map = TRAM, area = 1519, at = 71.167 },
      { dock = "Ironforge", map = TRAM, area = 1537, at = 0 } },
    { key = "TramSouth", track = "S", period = 143.33300,
      { dock = "Ironforge", map = TRAM, area = 1537, at = 71.167 },
      { dock = "Stormwind", map = TRAM, area = 1519, at = 0 } },
}

-- The zeppelin towers stand outside these cities; in the city, count as there.
local CITY_ZONE = {
    [1454] = 1411,  -- Orgrimmar: Durotar
    [1458] = 1420,  -- Undercity: Tirisfal Glades
}

-------------------------------------------------------------------------------
--  The clock. Within one wrap every loop runs from the wrap itself; at the
--  next wrap it starts over, which moves every ship (49.7 days is no whole
--  number of loops).
-------------------------------------------------------------------------------
-- Seconds from server time t to a dock's next departure.
local function Wait(line, dock, t)
    local offsets = F.Read().offsets
    local sinceWrap = (t - (offsets and offsets[line.key] or 0)) % WRAP
    local wait = (dock.at - sinceWrap) % line.period
    local toWrap = WRAP - sinceWrap
    if wait >= toWrap then return toWrap + dock.at end
    return wait
end

-- The line's transport is leaving this station (a dock name in LINES) right
-- now: sets the line's offset to match and returns it, or nil for an unknown
-- line or station.
local function Tune(key, station)
    for _, line in ipairs(LINES) do
        if line.key == key then
            for _, dock in ipairs(line) do
                if dock.dock == station then
                    -- GetServerTime() has dropped 0 to 1 s: half a second is the middle
                    local sinceWrap = (GetServerTime() + 0.5) % WRAP
                    local offset = (sinceWrap - dock.at) % line.period
                    -- the shorter way round the loop
                    if offset > line.period / 2 then offset = offset - line.period end
                    local cfg = F.Cfg()
                    if not cfg.offsets then cfg.offsets = {} end
                    cfg.offsets[key] = offset
                    return offset
                end
            end
        end
    end
end

-------------------------------------------------------------------------------
--  The docks near you
-------------------------------------------------------------------------------
local pins         -- the map pins' transports: [zone map] = { { x, y, kind, map, area }, ... }
local near = {}    -- { line, dock, to }, reused

-- The dock's map pin is the one that leads to its next stop.
local function Pin(dock, to)
    if not pins then pins = module.MapTravelData().transports end
    for _, pin in ipairs(pins[dock.map] or {}) do
        if pin[5] == to.area then return pin end
    end
end

-- Fills near; returns the place's name, or nil with no dock around.
local function FindNear()
    wipe(near)
    local name, instanceType, _, _, _, _, _, instanceID = GetInstanceInfo()
    local zone, x, y, w, h
    if instanceID == TRAM_INSTANCE then
        zone = TRAM
    elseif instanceType == "none" then
        zone = C_Map.GetBestMapForUnit("player")
        zone = CITY_ZONE[zone] or zone
    end
    if not zone then return nil end

    local best
    for _, line in ipairs(LINES) do
        for i, dock in ipairs(line) do
            if dock.map == zone then
                local to = line[i + 1] or line[1]
                if zone == TRAM then
                    near[#near + 1] = { line = line, dock = dock, to = to }
                else
                    if not x then
                        local pos = C_Map.GetPlayerMapPosition(zone, "player")
                        if not pos then return nil end
                        x, y = pos.x, pos.y
                        w, h = C_Map.GetMapWorldSize(zone)
                    end
                    local pin = Pin(dock, to)
                    if pin then
                        local dx, dy = (pin[1] / 100 - x) * w, (pin[2] / 100 - y) * h
                        local dist = math.sqrt(dx * dx + dy * dy)
                        if dist <= RANGE then
                            near[#near + 1] = { line = line, dock = dock, to = to }
                            if not best or dist < best then best, name = dist, C_Map.GetAreaInfo(dock.area) end
                        end
                    end
                end
            end
        end
    end
    return #near > 0 and name or nil
end

-------------------------------------------------------------------------------
--  The panel. The anchor keeps the size of a full panel, so unlock mode has a
--  fixed box to move; the panel hangs from its top and fits its rows.
-------------------------------------------------------------------------------
local WIDTH, HEADER_H, ROW_H, PAD, MAX_ROWS = 260, 24, 22, 8, 4
local TUNE_W = 58
local FULL_H = HEADER_H + MAX_ROWS * ROW_H + PAD
local anchor, panel, title
local rows = {}

local function Font(fs, size)
    EllesmereUI.ApplyModuleFont(fs, EllesmereUI.GetFontPath("essentials"), size, "essentials")
end

local Update

local function BuildRow(i)
    local row = CreateFrame("Frame", nil, panel)
    row:SetHeight(ROW_H)
    row:SetPoint("TOPLEFT", panel, "TOPLEFT", PAD, -HEADER_H - (i - 1) * ROW_H)
    row:SetPoint("RIGHT", panel, "RIGHT", -PAD, 0)

    row.time = row:CreateFontString(nil, "OVERLAY")
    Font(row.time, 12)
    row.time:SetJustifyH("RIGHT")
    row.label = row:CreateFontString(nil, "OVERLAY")
    Font(row.label, 12)
    row.label:SetPoint("LEFT", row, "LEFT")
    row.label:SetPoint("RIGHT", row.time, "LEFT", -6, 0)
    row.label:SetJustifyH("LEFT")
    row.label:SetWordWrap(false)

    local btn = CreateFrame("Button", nil, row)
    btn:SetSize(TUNE_W, ROW_H - 4)
    btn:SetPoint("RIGHT", row, "RIGHT")
    EllesmereUI.MakeStyledButton(btn, "Leaving", 10, EllesmereUI.RB_COLOURS, function()
        Tune(row.key, row.station)
        Update()
    end)
    btn:HookScript("OnEnter", function(self)
        EllesmereUI.ShowWidgetTooltip(self,
            EllesmereUI.L("Click the moment this transport leaves to correct its times."))
    end)
    btn:HookScript("OnLeave", function() EllesmereUI.HideWidgetTooltip() end)
    row.tune = btn
    rows[i] = row
    return row
end

local function Build()
    if anchor then return end
    anchor = CreateFrame("Frame", nil, UIParent)
    anchor:SetSize(WIDTH, FULL_H)
    F.Place(anchor)
    panel = CreateFrame("Frame", nil, anchor)
    panel:SetPoint("TOP", anchor, "TOP")
    panel:SetWidth(WIDTH)
    panel:Hide()
    EllesmereUI.SolidTex(panel, "BACKGROUND", 0.05, 0.05, 0.05, 0.85):SetAllPoints()
    EllesmereUI.MakeBorder(panel, 0, 0, 0, 1)
    title = panel:CreateFontString(nil, "OVERLAY")
    Font(title, 13)
    title:SetPoint("LEFT", panel, "TOPLEFT", PAD, -HEADER_H / 2)
end

function Update()
    local place = FindNear()
    if not place then
        panel:Hide()
        return
    end
    local now, tune = GetServerTime(), F.Get("tune")
    title:SetText(place)
    for i, n in ipairs(near) do
        local row = rows[i] or BuildRow(i)
        row.key, row.station = n.line.key, n.dock.dock
        local label = C_Map.GetAreaInfo(n.to.area)
        if n.line.track then
            label = ("%s > %s (%s)"):format(C_Map.GetAreaInfo(n.dock.area), label, n.line.track)
        end
        row.label:SetText(label)
        local wait = floor(Wait(n.line, n.dock, now) + 0.5)
        row.time:SetText(("%d:%02d"):format(floor(wait / 60), wait % 60))
        row.time:SetPoint("RIGHT", row, "RIGHT", tune and -TUNE_W - 6 or 0, 0)
        row.tune:SetShown(tune)
        row:Show()
    end
    for i = #near + 1, #rows do rows[i]:Hide() end
    panel:SetHeight(HEADER_H + #near * ROW_H + PAD)
    panel:Show()
end

local ticker, lastSecond

local function Tick()
    local now = GetServerTime()
    if now == lastSecond then return end
    lastSecond = now
    Update()
end

local function Apply()
    if ticker then ticker:Cancel(); ticker = nil end
    if not F.Enabled() then
        if panel then panel:Hide() end
        return
    end
    Build()
    Update()
    ticker = C_Timer.NewTicker(0.5, Tick)
end

EllesmereUI._TransportTimer = {
    Get = F.Get,
    Cfg = F.Cfg,
    Apply = Apply,
    Tune = Tune,
}

F.Start(Apply, {
    key = "EUI_TransportTimer", label = "Transport Timer", order = 731,
    frame = function(build)
        if build then Build() end
        return anchor
    end,
    size = function() return WIDTH, FULL_H end,
    noSizeMatchTarget = true,
})
