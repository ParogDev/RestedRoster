-- Addon entry: SavedVariables, the selftest contract, recording this character's rested XP, the login check
-- that teaches the real rate, and /rested.
local ADDON, ns = ...

RestedRoster = ns

local L = ns.Logic

ns.VERSION = "0.2.0"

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
	-- 0.1.0 and 0.1.1 keyed records by first name, so every character overwrote the same one: drop those
	for key in pairs(db.chars) do
		if type(key) ~= "string" or key:sub(1, 7) ~= "Player-" then
			db.chars[key] = nil
		end
	end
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
		quiet = ns.db.quiet,
		-- characters drawn at the window's last refresh; nil when it was not opened this session
		windowRows = ns.Window and ns.Window.shown,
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
-- The GUID, not the name: on Forever UnitName returns a first name and a surname apart, and characters that
-- share a first name would land on one record.
function ns.charKey()
	local guid = UnitGUID("player")
	if isSecret(guid) or type(guid) ~= "string" or guid:sub(1, 7) ~= "Player-" then
		return nil
	end
	return guid
end

-- "First Surname" on Forever, the plain name elsewhere; nil when the client will not say.
function ns.playerName()
	local name, surname = UnitName("player")
	if isSecret(name) or isSecret(surname) or type(name) ~= "string" then
		return nil
	end
	if type(surname) == "string" and surname ~= "" then
		local consts = Constants and Constants.CharacterNameSeparatorConsts
		return name .. (consts and consts.CHARACTERNAME_SURNAME_SEPARATOR or " ") .. surname
	end
	return name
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
	if atMaxLevel(level) then
		rec.noXP = true
	elseif type(xp) ~= "number" or maxXP <= 0 then
		-- seen at PLAYER_LOGOUT: the client has already dropped the player's XP and answers 0 / 0
		return nil, "UnitXPMax returned 0 below max level (player data gone, as at logout): kept the last record"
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
		local last = ns.db.chars[key]
		if why == "PLAYER_LOGOUT" and last and ns.recordedKey == key then
			-- the pool starts growing now, from the last values this session read. A record no read of
			-- this session refreshed keeps its own time: its values are from then.
			last.at = time()
		end
		return
	end
	local last = ns.db.chars[key]
	rec.name = ns.playerName() or (last and last.name) or nil
	ns.db.chars[key] = rec
	ns.recordedKey = key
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
local function colorName(name, class)
	name = name or "?"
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
		local who = ("%s %d"):format(colorName(rec.name, rec.class), rec.level or 0)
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

function ns.printRoster()
	for _, line in ipairs(ns.rosterLines(time())) do
		print(line)
	end
end

-- The roster once per login, a few seconds in so it lands under the login chatter. /rested quiet turns it off.
function ns.loginRoster()
	if ns.db.quiet then
		return
	end
	local function show()
		guard("loginRoster", ns.printRoster)
	end
	if C_Timer and C_Timer.After then
		C_Timer.After(8, show)
	else
		show()
	end
end

SLASH_RESTEDROSTER1 = "/rested"
SlashCmdList.RESTEDROSTER = function(msg)
	msg = type(msg) == "string" and msg:lower() or ""
	local cmd, arg = msg:match("^(%S*)%s*(.-)%s*$")
	if cmd == "forget" and arg ~= "" then
		-- the full name wins; a part of a name counts only when no full name matches
		local hit, hits, exact = nil, 0, nil
		for key, rec in pairs(ns.db.chars) do
			local name = type(rec.name) == "string" and rec.name:lower() or nil
			if name == arg then
				exact = key
			elseif name and name:find(arg, 1, true) then
				hit, hits = key, hits + 1
			end
		end
		if exact then
			hit, hits = exact, 1
		end
		if hits > 1 then
			print("RestedRoster: more than one character matches " .. arg .. ": give the full name")
		elseif hit then
			print("RestedRoster: forgot " .. ns.db.chars[hit].name)
			ns.db.chars[hit] = nil
		else
			print("RestedRoster: no character called " .. arg)
		end
		return
	end
	if cmd == "quiet" then
		ns.db.quiet = not ns.db.quiet or nil
		print("RestedRoster: the roster at login is " .. (ns.db.quiet and "off" or "on"))
		return
	end
	if cmd == "" then
		ns.Window.toggle()
		return
	end
	guard("record", ns.record, "slash")
	ns.printRoster()
	if cmd ~= "chat" then
		print("  /rested | /rested chat | /rested quiet (roster at login on/off) | /rested forget <name>")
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
	-- the last moment before a logout at which the client still has the player's XP
	PLAYER_LEAVING_WORLD = true,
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
		if isLogin then
			ns.loginRoster()
		end
	elseif event == "PLAYER_LOGOUT" then
		guard("record", ns.record, event)
		guard("snapshot", selftest.snapshot, "logout")
	elseif RECORD_ON[event] and ns.checked then
		guard("record", ns.record, event)
	end
end)
