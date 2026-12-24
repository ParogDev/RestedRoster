-- The roster window: one bar per character, filled to its rested pool out of the 1.5-level cap, with a mark
-- at one full level. Opened by /rested or the minimap's addon menu; /rested chat prints the old list.
local _, ns = ...

local L = ns.Logic

local W = {}
ns.Window = W

local WIDTH, ROW_H, BAR_W = 670, 24, 210
local NAME_W, STATUS_W = 170, 240
local TOP, BOTTOM = 32, 30
local BAR_TEX = "Interface\\TargetingFrame\\UI-StatusBar"
-- the XP bar's rested blue; green once the pool is full and waiting
local COLOR_RESTED = { 0.0, 0.39, 0.88 }
local COLOR_FULL = { 0.25, 0.8, 0.25 }
local REFRESH = 30 -- seconds, while the window is open

local function classColor(class)
	local ok, c = pcall(C_ClassColor.GetClassColor, class or "")
	if ok and c and c.r then
		return c.r, c.g, c.b
	end
	return 1, 0.82, 0
end

local function savePosition(f)
	local point, _, relPoint, x, y = f:GetPoint(1)
	ns.db.window = { point = point, relPoint = relPoint, x = x, y = y }
end

local function newRow(parent, i)
	local row = CreateFrame("Frame", nil, parent)
	row:SetSize(WIDTH - 24, ROW_H)
	row:SetPoint("TOPLEFT", parent, "TOPLEFT", 12, -TOP - (i - 1) * ROW_H)

	row.name = row:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	row.name:SetPoint("LEFT", row, "LEFT", 4, 0)
	row.name:SetWidth(NAME_W)
	row.name:SetJustifyH("LEFT")
	row.name:SetWordWrap(false)

	local bar = CreateFrame("StatusBar", nil, row)
	bar:SetSize(BAR_W, ROW_H - 8)
	bar:SetPoint("LEFT", row, "LEFT", NAME_W + 8, 0)
	bar:SetStatusBarTexture(BAR_TEX)
	bar.bg = bar:CreateTexture(nil, "BACKGROUND")
	bar.bg:SetAllPoints()
	bar.bg:SetColorTexture(0, 0, 0, 0.5)
	-- the end of one level: everything right of it is rested XP the normal bar cannot show
	bar.tick = bar:CreateTexture(nil, "OVERLAY")
	bar.tick:SetColorTexture(1, 1, 1, 0.6)
	bar.tick:SetSize(1, ROW_H - 8)
	bar.tick:SetPoint("LEFT", bar, "LEFT", BAR_W / L.CAP, 0)
	bar.text = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	bar.text:SetPoint("CENTER")
	row.bar = bar

	row.status = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	row.status:SetPoint("LEFT", bar, "RIGHT", 8, 0)
	row.status:SetWidth(STATUS_W)
	row.status:SetJustifyH("LEFT")
	row.status:SetWordWrap(false)

	row.hl = row:CreateTexture(nil, "BACKGROUND")
	row.hl:SetAllPoints()
	row.hl:SetColorTexture(1, 1, 1, 0.06)
	return row
end

local function paint(row, v)
	row.name:SetText(("%s %d"):format(v.name, v.level))
	row.name:SetTextColor(classColor(v.class))
	row.bar:SetMinMaxValues(0, v.max)
	row.bar:SetValue(v.value)
	local c = v.full and COLOR_FULL or COLOR_RESTED
	-- an estimate is drawn a little paler than a value the client gave
	row.bar:SetStatusBarColor(c[1], c[2], c[3], v.estimated and 0.75 or 1)
	row.bar.text:SetText(v.bar)
	row.bar.text:SetTextColor(v.noXP and 0.6 or 1, v.noXP and 0.6 or 1, v.noXP and 0.6 or 1)
	row.status:SetText(v.status)
	row.hl:SetShown(v.live)
	row:Show()
end

local function build()
	local f = CreateFrame("Frame", "RestedRosterWindow", UIParent, "BasicFrameTemplateWithInset")
	f:SetSize(WIDTH, TOP + ROW_H + BOTTOM)
	f:SetFrameStrata("DIALOG")
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		savePosition(self)
	end)
	local pos = ns.db.window
	if type(pos) == "table" and pos.point then
		f:SetPoint(pos.point, UIParent, pos.relPoint or pos.point, pos.x or 0, pos.y or 0)
	else
		f:SetPoint("CENTER")
	end
	f.TitleText:SetText("RestedRoster")
	f.footer = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	f.footer:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 10)
	f.footer:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 10)
	f.footer:SetJustifyH("LEFT")
	f.empty = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	f.empty:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -TOP - 4)
	f.empty:SetText("No characters yet. Each one is added the first time it logs in.")
	f.rows = {}
	f:SetScript("OnShow", function()
		W.refresh()
		f.ticker = C_Timer.NewTicker(REFRESH, W.refresh)
	end)
	f:SetScript("OnHide", function()
		if f.ticker then
			f.ticker:Cancel()
			f.ticker = nil
		end
	end)
	-- Escape closes it, as it does Blizzard's panels
	tinsert(UISpecialFrames, "RestedRosterWindow")
	f:Hide()
	return f
end

function W.refresh()
	local f = W.frame
	if not f or not ns.db then
		return
	end
	local now = time()
	local liveKey = ns.charKey()
	local rows = L.sorted(ns.db.chars, now, ns.db.samples, liveKey)
	for i, r in ipairs(rows) do
		f.rows[i] = f.rows[i] or newRow(f, i)
		paint(f.rows[i], L.view(r, now, liveKey))
	end
	for i = #rows + 1, #f.rows do
		f.rows[i]:Hide()
	end
	f.empty:SetShown(#rows == 0)
	f:SetHeight(TOP + math.max(1, #rows) * ROW_H + BOTTOM)
	local rr, src = L.rate(ns.db.samples, true)
	f.footer:SetText(
		("Bar = 1.5 levels, line = 1 level.  ~ estimated.  %.2f bubbles per 8 h rested (%s)."):format(
			L.bubbles(rr),
			src == "measured" and "measured" or "Classic rule"
		)
	)
	W.shown = #rows
end

function W.toggle()
	if not ns.db then
		return
	end
	W.frame = W.frame or build()
	if not W.frame:IsShown() then
		-- the character you are on, read fresh before it is drawn
		pcall(ns.record, "window")
	end
	W.frame:SetShown(not W.frame:IsShown())
end

-- The minimap's addon menu (## AddonCompartmentFunc in the .toc)
function RestedRoster_OnCompartmentClick()
	W.toggle()
end
