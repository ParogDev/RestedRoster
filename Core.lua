-- Addon entry: SavedVariables, the selftest contract, recording this character's rested XP, the login check
-- that teaches the real rate, and /rested.
local ADDON, ns = ...

RestedRoster = ns

local L = ns.Logic

ns.VERSION = "0.1.0"

local function isSecret(v)
	return issecretvalue ~= nil and issecretvalue(v)
end

local function print(line)
	DEFAULT_CHAT_FRAME:AddMessage(line)
end

local selftest = {}
ns.selftest = selftest
ns.secretSkips = 0

local function version()
	local ok, v = pcall(C_AddOns.GetAddOnMetadata, ADDON, "Version")
	if not ok or type(v) ~= "string" or v:find("@", 1, true) then
		return ns.VERSION
	end
	return v
end

function ns.initDB(saved)
	local db = type(saved) == "table" and saved or {}
	db.chars = type(db.chars) == "table" and db.chars or {}
	db.samples = type(db.samples) == "table" and db.samples or {}
	db.selftest = db.selftest or {}
	ns.db = db
	RestedRosterDB = db
	return db
end

function selftest.snapshot(phase)
	local okB, buildVersion, buildNumber, _, interface = pcall(GetBuildInfo)
	local n = 0
	for _ in pairs(ns.db.chars) do
		n = n + 1
	end
	local rr, rrSource, rrN = L.rate(ns.db.samples, true)
	local ro, roSource, roN = L.rate(ns.db.samples, false)
	ns.db.selftest = {
		phase = phase,
		version = version(),
		build = okB and (tostring(buildVersion) .. "." .. tostring(buildNumber)) or "GetBuildInfo failed",
		interface = okB and interface or nil,
		project = WOW_PROJECT_ID,
		loadedAt = selftest.loadedAt,
		savedAt = date("%Y-%m-%d %H:%M:%S"),
		characters = n,
		-- why this character was not recorded, when it was not: secret values, no XP to gain, nothing wrong
		status = ns.status,
		lastRecord = ns.lastRecord,
		secretSkips = ns.secretSkips,
		rates = {
			resting = { bubblesPer8h = L.bubbles(rr), source = rrSource, samples = rrN },
			outside = { bubblesPer8h = L.bubbles(ro), source = roSource, samples = roN },
		},
		lastCheck = ns.lastCheck,
		lastError = selftest.lastError,
	}
	return ns.db.selftest
end

local function guard(where, fn, ...)
	local ok, err = pcall(fn, ...)
	if not ok then
		selftest.lastError = { where = where, error = tostring(err), at = date("%Y-%m-%d %H:%M:%S") }
	end
end

-- ---------------------------------------------------------------------------------------------------------
-- Reading the client
-- ---------------------------------------------------------------------------------------------------------
function ns.charKey()
	local name = UnitName("player")
	local realm = GetNormalizedRealmName and GetNormalizedRealmName() or nil
	if isSecret(name) or isSecret(realm) or type(name) ~= "string" then
		return nil
	end
	return realm and (name .. "-" .. realm) or name
end

local function atMaxLevel(level)
	local ok, max = pcall(GetMaxLevelForPlayerExpansion)
	if ok and type(max) == "number" and level >= max then
		return true
	end
	return IsXPUserDisabled ~= nil and IsXPUserDisabled() == true
end

-- This character as a record, or nil and the reason. A secret answer is "not now", never a zero.
function ns.read()
	local level, xp, maxXP, rested, resting =
		UnitLevel("player"), UnitXP("player"), UnitXPMax("player"), GetXPExhaustion(), IsResting()
	for _, v in ipairs({ level, xp, maxXP, rested, resting }) do
		if isSecret(v) then
			ns.secretSkips = ns.secretSkips + 1
			return nil, "secret values (instance or encounter): kept the last record"
		end
	end
	if type(level) ~= "number" or type(maxXP) ~= "number" then
		return nil, "UnitLevel/UnitXPMax returned no number"
	end
	local _, class = UnitClass("player")
	local rec = {
		level = level,
		xp = xp,
		maxXP = maxXP,
		rested = rested or 0, -- nil means not rested
		resting = resting == true,
		class = not isSecret(class) and class or nil,
		at = time(),
	}
	if atMaxLevel(level) or maxXP <= 0 then
		rec.noXP = true
	end
	return rec
end

function ns.record(why)
	local key = ns.charKey()
	if not key then
		ns.status = "character name was secret or missing: not recorded"
		return
	end
	local rec, reason = ns.read()
	if not rec then
		ns.status = reason
		return
	end
	ns.db.chars[key] = rec
	ns.status = nil
	ns.lastRecord = { why = why, at = date("%Y-%m-%d %H:%M:%S"), resting = rec.resting, rested = rec.rested }
end

-- The first look after a login: how good was the estimate? Teaches the rate when it can.
function ns.checkLogin()
	local key = ns.charKey()
	local before = key and ns.db.chars[key]
	if not before then
		ns.lastCheck = { note = "first time on this character" }
		return
	end
	local now = ns.read()
	if not now then
		return
	end
	local check, sample = L.observe(before, now.at, now.rested, now.level, ns.db.samples)
	if not check then
		ns.lastCheck = { note = sample }
		return
	end
	ns.lastCheck = check
	if sample then
		L.addSample(ns.db.samples, sample)
	end
	local off = math.abs(check.actual - check.predicted) / check.maxXP
	if off >= 0.05 and not check.capped then
		print(
			("RestedRoster: the estimate was %.2f levels, the real pool is %.2f (%s away, %s). Learning the rate."):format(
				check.predicted / check.maxXP,
				check.actual / check.maxXP,
				L.duration(check.away),
				check.resting and "logged out resting" or "logged out outside"
			)
		)
	end
	if check.overCap then
		print(("RestedRoster: rested pool is %.2f levels, above the 1.5 cap this addon assumes."):format(check.overCap))
	end
end

-- ---------------------------------------------------------------------------------------------------------
-- /rested
-- ---------------------------------------------------------------------------------------------------------
local function colorName(key, class)
	local name = key:match("^([^-]+)") or key
	local ok, c = pcall(C_ClassColor.GetClassColor, class or "")
	if ok and c and c.WrapTextInColorCode then
		return c:WrapTextInColorCode(name)
	end
	return name
end

function ns.rosterLines(now)
	local liveKey = ns.charKey()
	local rows = L.sorted(ns.db.chars, now, ns.db.samples, liveKey)
	local out = {}
	if #rows == 0 then
		out[1] = "RestedRoster: no characters yet. Each one is added the first time it logs in."
		return out
	end
	out[1] = "RestedRoster: rested XP (cap 1.5 levels)"
	for _, r in ipairs(rows) do
		local rec, e = r.rec, r.est
		local who = ("%s %d"):format(colorName(r.key, rec.class), rec.level or 0)
		if not e then
			out[#out + 1] = ("  %s  no XP to gain"):format(who)
		else
			local full = e.capped and "|cff40ff40full|r" or ("full in %s"):format(L.duration(e.fullIn))
			local where = rec.resting and "rested area" or "|cffff9020outside|r"
			local seen = r.key == liveKey and "you" or (L.duration(now - (rec.at or now)) .. " ago")
			out[#out + 1] = ("  %s  %s%.2f lvl (%d%%)  %s  %s, %s"):format(
				who,
				e.estimated and "~" or "",
				e.levels,
				math.floor(e.pct * 100 + 0.5),
				full,
				where,
				seen
			)
		end
	end
	local rr, src = L.rate(ns.db.samples, true)
	out[#out + 1] = ("  ~ = estimated. Rate in a rested area: %.2f bubbles per 8 h (%s)."):format(
		L.bubbles(rr),
		src == "measured" and "measured from your logins" or "Classic rule until a login measures it"
	)
	return out
end

SLASH_RESTEDROSTER1 = "/rested"
SlashCmdList.RESTEDROSTER = function(msg)
	msg = type(msg) == "string" and msg:lower() or ""
	local cmd, arg = msg:match("^(%S*)%s*(.-)%s*$")
	if cmd == "forget" and arg ~= "" then
		local hit
		for key in pairs(ns.db.chars) do
			if key:lower() == arg or (key:match("^([^-]+)") or ""):lower() == arg then
				hit = key
			end
		end
		if hit then
			ns.db.chars[hit] = nil
			print("RestedRoster: forgot " .. hit)
		else
			print("RestedRoster: no character called " .. arg)
		end
		return
	end
	guard("record", ns.record, "slash")
	for _, line in ipairs(ns.rosterLines(time())) do
		print(line)
	end
	if cmd ~= "" then
		print("  /rested | /rested forget <name>")
	end
end

-- ---------------------------------------------------------------------------------------------------------
-- Wiring
-- ---------------------------------------------------------------------------------------------------------
local RECORD_ON = {
	PLAYER_UPDATE_RESTING = true,
	UPDATE_EXHAUSTION = true,
	PLAYER_LEVEL_UP = true,
	PLAYER_XP_UPDATE = true,
}

local frame = CreateFrame("Frame")
ns.frame = frame
frame:RegisterEvent("ADDON_LOADED")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("PLAYER_ENTERING_WORLD")
frame:RegisterEvent("PLAYER_LOGOUT")
for e in pairs(RECORD_ON) do
	frame:RegisterEvent(e)
end
frame:SetScript("OnEvent", function(_, event, ...)
	if event == "ADDON_LOADED" then
		if ... == ADDON then
			ns.initDB(RestedRosterDB)
		end
	elseif not ns.db then
		return
	elseif event == "PLAYER_LOGIN" then
		selftest.loadedAt = date("%Y-%m-%d %H:%M:%S")
		guard("snapshot", selftest.snapshot, "login")
	elseif event == "PLAYER_ENTERING_WORLD" then
		local isLogin, isReload = ...
		if (isLogin or isReload) and not ns.checked then
			-- before the first record of this session overwrites the logout record
			ns.checked = true
			guard("checkLogin", ns.checkLogin)
		end
		guard("record", ns.record, event)
	elseif event == "PLAYER_LOGOUT" then
		guard("record", ns.record, event)
		guard("snapshot", selftest.snapshot, "logout")
	elseif RECORD_ON[event] and ns.checked then
		guard("record", ns.record, event)
	end
end)
