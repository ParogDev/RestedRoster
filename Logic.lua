-- Pure rested-XP model: what a character logged out at a given time has now, and what each login teaches
-- about the real rate. No client calls here, so busted can drive it.
local _, ns = ...

local L = {}
ns.Logic = L

local HOUR = 3600
-- Classic rules, the starting guess until this client's own logins say otherwise: one "bubble" is 5% of
-- the current level's XP, earned every 8 hours logged out in an inn or city, a quarter as fast elsewhere.
-- The pool stops at one and a half levels.
L.BUBBLE = 0.05
L.RATE_RESTED = L.BUBBLE / (8 * HOUR) -- fraction of a level per second
L.RATE_OUT = L.RATE_RESTED / 4
L.CAP = 1.5 -- levels
-- A login teaches the rate only after this long away, and only while the pool was below the cap.
L.MIN_LEARN = HOUR
L.MAX_SAMPLES = 20

local function median(list)
	if #list == 0 then
		return nil
	end
	local t = {}
	for i, v in ipairs(list) do
		t[i] = v
	end
	table.sort(t)
	local m = math.floor((#t + 1) / 2)
	if #t % 2 == 1 then
		return t[m]
	end
	return (t[m] + t[m + 1]) / 2
end

-- The rate per second (fraction of a level) for a logout place, and where it came from: the median of
-- this account's measured logins of that kind, else the Classic guess.
function L.rate(samples, resting)
	local seen = {}
	for _, s in ipairs(samples or {}) do
		if s.resting == resting and type(s.rate) == "number" then
			seen[#seen + 1] = s.rate
		end
	end
	local m = median(seen)
	if m then
		return m, "measured", #seen
	end
	return resting and L.RATE_RESTED or L.RATE_OUT, "guess", 0
end

-- What a saved record has now. Returns nil for a character with no XP to gain (max level, XP off).
-- Fields: rested (XP), levels (rested / XP of the level), pct (of the cap), capped, fullIn (seconds, 0 when
-- full), estimated (false when the record is live or fresh), source ("measured" or "guess").
function L.estimate(rec, now, samples, live)
	if type(rec) ~= "table" or rec.noXP or type(rec.maxXP) ~= "number" or rec.maxXP <= 0 then
		return nil
	end
	local capXP = L.CAP * rec.maxXP
	local rested = math.min(rec.rested or 0, capXP)
	local rate, source = L.rate(samples, rec.resting == true)
	local away = live and 0 or math.max(0, (now or 0) - (rec.at or now or 0))
	rested = math.min(capXP, rested + rate * rec.maxXP * away)
	local left = capXP - rested
	return {
		rested = rested,
		levels = rested / rec.maxXP,
		pct = rested / capXP,
		capped = left <= 0.5,
		fullIn = left <= 0.5 and 0 or left / (rate * rec.maxXP),
		estimated = away > 0,
		source = source,
	}
end

-- At login: compare the saved record with what the client now says. Returns a check (always, when the
-- record can be judged) and a sample (only when it can teach the rate), or nil and the reason it cannot.
function L.observe(rec, now, actualRested, level, samples)
	if type(rec) ~= "table" or type(rec.at) ~= "number" or type(rec.maxXP) ~= "number" or rec.maxXP <= 0 then
		return nil, "no earlier record"
	end
	if rec.noXP then
		return nil, "no XP to gain"
	end
	local away = now - rec.at
	if away < L.MIN_LEARN then
		return nil, "away under an hour"
	end
	if level ~= rec.level then
		return nil, "level changed while away"
	end
	local predicted = L.estimate(rec, now, samples)
	local check = {
		away = away,
		resting = rec.resting == true,
		predicted = predicted.rested,
		actual = actualRested,
		maxXP = rec.maxXP,
		source = predicted.source,
	}
	local gained = actualRested - (rec.rested or 0)
	local capXP = L.CAP * rec.maxXP
	-- at or near the cap the gain says nothing about the rate, only that the cap was reached
	if actualRested >= capXP * 0.99 then
		check.capped = true
		if actualRested > capXP * 1.01 then
			check.overCap = actualRested / rec.maxXP
		end
		return check, nil
	end
	if gained < 0 then
		check.negative = true
		return check, nil
	end
	local sample = {
		resting = rec.resting == true,
		rate = gained / rec.maxXP / away,
		hours = away / HOUR,
		at = now,
	}
	return check, sample
end

function L.addSample(samples, sample)
	samples[#samples + 1] = sample
	while #samples > L.MAX_SAMPLES do
		table.remove(samples, 1)
	end
end

-- "2d 4h", "5h", "40m"
function L.duration(sec)
	sec = math.max(0, math.floor(sec + 0.5))
	local d, h, m = math.floor(sec / 86400), math.floor(sec % 86400 / 3600), math.floor(sec % 3600 / 60)
	if d > 0 then
		return h > 0 and ("%dd %dh"):format(d, h) or ("%dd"):format(d)
	elseif h > 0 then
		return ("%dh"):format(h)
	end
	return ("%dm"):format(m)
end

-- Rates as bubbles (5% of a level) per 8 hours, the unit players use.
function L.bubbles(rate)
	return rate * 8 * HOUR / L.BUBBLE
end

-- The roster, best rested first; characters with nothing to gain last.
function L.sorted(chars, now, samples, liveKey)
	local rows = {}
	for key, rec in pairs(chars or {}) do
		rows[#rows + 1] = { key = key, rec = rec, est = L.estimate(rec, now, samples, key == liveKey) }
	end
	table.sort(rows, function(a, b)
		if (a.est ~= nil) ~= (b.est ~= nil) then
			return a.est ~= nil
		end
		if a.est and b.est and a.est.levels ~= b.est.levels then
			return a.est.levels > b.est.levels
		end
		return a.key < b.key
	end)
	return rows
end

-- A record's display name: the saved name when there is one, else the part of a "Name-Realm" key before the
-- dash. A key that is a GUID ("Player-...") says nothing a player reads.
function L.displayName(key, rec)
	if type(rec) == "table" and type(rec.name) == "string" and rec.name ~= "" then
		return rec.name
	end
	if type(key) ~= "string" or key:sub(1, 7) == "Player-" then
		return "?"
	end
	return key:match("^([^-]+)") or key
end

-- One roster row as the window draws it: the bar's value out of L.CAP levels and the words beside it.
function L.view(row, now, liveKey)
	local rec, e = row.rec, row.est
	local v = {
		key = row.key,
		name = L.displayName(row.key, rec),
		level = rec.level or 0,
		class = rec.class,
		live = row.key == liveKey,
		max = L.CAP,
	}
	if not e then
		v.value, v.noXP = 0, true
		v.bar = "no XP to gain"
		v.status = ""
		return v
	end
	v.value = e.levels
	v.full = e.capped
	v.estimated = e.estimated
	v.resting = rec.resting == true
	v.bar = ("%s%.2f lvl  (%d%%)"):format(e.estimated and "~" or "", e.levels, math.floor(e.pct * 100 + 0.5))
	local full = e.capped and "full" or ("full in " .. L.duration(e.fullIn))
	local seen = v.live and "you" or (L.duration(now - (rec.at or now)) .. " ago")
	local where = v.resting and "rested area" or "|cffff9020outside|r"
	v.status = ("%s  ·  %s, %s"):format(full, where, seen)
	return v
end

return L
