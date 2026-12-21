local mock = require("tests.wow_mock")

local HOUR = 3600

describe("Logic.estimate", function()
	local L
	before_each(function()
		mock.install()
		L = mock.loadAddon(".").Logic
	end)

	it("earns one bubble (5% of a level) per 8 hours in a rested area", function()
		local rec = { level = 20, maxXP = 10000, rested = 0, resting = true, at = 0 }
		local e = L.estimate(rec, 8 * HOUR, {})
		assert.near(500, e.rested, 1e-6)
		assert.near(0.05, e.levels, 1e-9)
		assert.is_true(e.estimated)
		assert.equal("guess", e.source)
	end)

	it("earns a quarter as fast outside", function()
		local rec = { level = 20, maxXP = 10000, rested = 0, resting = false, at = 0 }
		assert.near(125, L.estimate(rec, 8 * HOUR, {}).rested, 1e-6)
	end)

	it("counts past the end of the level and stops at 1.5 levels", function()
		local rec = { level = 20, maxXP = 10000, rested = 14000, resting = true, at = 0 }
		local e = L.estimate(rec, 30 * 24 * HOUR, {})
		assert.near(15000, e.rested, 1e-6)
		assert.near(1.5, e.levels, 1e-9)
		assert.is_true(e.capped)
		assert.equal(0, e.fullIn)
	end)

	it("says how long until full", function()
		local rec = { level = 20, maxXP = 10000, rested = 14500, resting = true, at = 0 }
		-- 500 XP left = one bubble = 8 hours
		assert.near(8 * HOUR, L.estimate(rec, 0, {}).fullIn, 1e-6)
	end)

	it("has nothing for a character with no XP to gain", function()
		assert.is_nil(L.estimate({ level = 60, maxXP = 0, noXP = true, at = 0 }, 100, {}))
	end)

	it("uses the measured rate once logins have taught one", function()
		local samples = { { resting = true, rate = 2 * L.RATE_RESTED } }
		local rec = { level = 20, maxXP = 10000, rested = 0, resting = true, at = 0 }
		local e = L.estimate(rec, 8 * HOUR, samples)
		assert.near(1000, e.rested, 1e-6)
		assert.equal("measured", e.source)
		-- an outside logout still uses the guess: no outside sample yet
		rec.resting = false
		assert.equal("guess", L.estimate(rec, 8 * HOUR, samples).source)
	end)
end)

describe("Logic.observe", function()
	local L
	before_each(function()
		mock.install()
		L = mock.loadAddon(".").Logic
	end)

	local function rec(t)
		local r = { level = 20, maxXP = 10000, rested = 0, resting = true, at = 0 }
		for k, v in pairs(t or {}) do
			r[k] = v
		end
		return r
	end

	it("learns the rate from a login under the cap", function()
		local check, sample = L.observe(rec(), 16 * HOUR, 1500, 20, {})
		assert.near(1000, check.predicted, 1e-6)
		assert.equal(1500, check.actual)
		assert.near(1.5, L.bubbles(sample.rate), 1e-9)
		assert.is_true(sample.resting)
	end)

	it("does not learn from a capped pool, and reports one above the assumed cap", function()
		local check, sample = L.observe(rec(), 30 * 24 * HOUR, 20000, 20, {})
		assert.is_nil(sample)
		assert.is_true(check.capped)
		assert.near(2.0, check.overCap, 1e-9)
	end)

	it("names why a login cannot be judged", function()
		assert.same({ nil, "away under an hour" }, { L.observe(rec(), 600, 0, 20, {}) })
		assert.same({ nil, "level changed while away" }, { L.observe(rec(), 2 * HOUR, 0, 21, {}) })
		assert.same({ nil, "no earlier record" }, { L.observe(nil, 2 * HOUR, 0, 20, {}) })
	end)

	it("keeps at most MAX_SAMPLES, dropping the oldest", function()
		local s = {}
		for i = 1, L.MAX_SAMPLES + 3 do
			L.addSample(s, { resting = true, rate = i })
		end
		assert.equal(L.MAX_SAMPLES, #s)
		assert.equal(4, s[1].rate)
	end)

	it("takes the median of the measured rates", function()
		local s = { { resting = true, rate = 1 }, { resting = true, rate = 9 }, { resting = true, rate = 2 } }
		assert.equal(2, (L.rate(s, true)))
	end)
end)

describe("Core", function()
	it("records the character at login with nil rested as zero", function()
		local m = mock.install()
		local ns = mock.loadAddon(".")
		local r = ns.db.chars["Player-1-ALT"]
		assert.equal(20, r.level)
		assert.equal(0, r.rested)
		assert.is_true(r.resting)
		assert.equal(m.now, r.at)
		assert.equal("first time on this character", ns.lastCheck.note)
	end)

	it("checks the estimate at the next login and learns from it", function()
		local m = mock.install()
		local saved = {
			chars = {
				["Player-1-ALT"] = { level = 20, maxXP = 10000, rested = 0, resting = true, at = m.now - 16 * HOUR },
			},
		}
		m.rested = 1000
		local ns = mock.loadAddon(".", saved)
		assert.near(1000, ns.lastCheck.predicted, 1e-6)
		assert.equal(1, #ns.db.samples)
		assert.equal(1000, ns.db.chars["Player-1-ALT"].rested)
		-- right on: nothing printed
		assert.equal(0, #m.chat)
	end)

	it("says so when the estimate was off", function()
		local m = mock.install()
		local saved = {
			chars = {
				["Player-1-ALT"] = { level = 20, maxXP = 10000, rested = 0, resting = true, at = m.now - 16 * HOUR },
			},
		}
		m.rested = 3000
		mock.loadAddon(".", saved)
		assert.truthy(m.chat[1]:find("estimate was 0.10 levels, the real pool is 0.30", 1, true))
	end)

	it("keeps the last record when the client answers with secret values", function()
		local m = mock.install()
		local ns = mock.loadAddon(".")
		m.level = 21
		m.secret[m.level] = true
		m.fire("PLAYER_XP_UPDATE")
		assert.equal(20, ns.db.chars["Player-1-ALT"].level)
		assert.truthy(ns.status:find("secret", 1, true))
		assert.equal(1, ns.secretSkips)
	end)

	it("marks a max-level character as having nothing to gain", function()
		local m = mock.install()
		m.level = 60
		local ns = mock.loadAddon(".")
		assert.is_true(ns.db.chars["Player-1-ALT"].noXP)
	end)

	it("/rested chat lists the best rested first, estimated ones with ~", function()
		local m = mock.install()
		local saved = {
			chars = {
				["Player-1-LOW"] = {
					name = "Low",
					level = 10,
					maxXP = 5000,
					rested = 500,
					resting = true,
					at = m.now - HOUR * 2,
				},
				["Player-1-HIGH"] = {
					name = "High",
					level = 30,
					maxXP = 20000,
					rested = 30000,
					resting = true,
					at = m.now - HOUR,
				},
				["Player-1-MAX"] = { name = "Max", level = 60, maxXP = 0, noXP = true, at = m.now },
				-- a record from before 0.1.2, keyed by first name: dropped
				["Agent-"] = { level = 21, maxXP = 0, noXP = true, at = m.now },
			},
		}
		m.rested = 2000 -- Alt: 0.2 levels, live
		local ns = mock.loadAddon(".", saved)
		m.chat = {}
		_G.SlashCmdList.RESTEDROSTER("chat")
		assert.truthy(m.chat[2]:find("High 30  ~1.50 lvl (100%)", 1, true))
		assert.truthy(m.chat[3]:find("Alt 20  0.20 lvl", 1, true))
		assert.truthy(m.chat[3]:find("you", 1, true))
		assert.truthy(m.chat[4]:find("Low 10  ~0.11 lvl", 1, true))
		assert.truthy(m.chat[5]:find("Max 60  no XP to gain", 1, true))
		assert.truthy(ns.selftest.snapshot("test").characters == 4)
	end)

	it("keeps the session's record when logout reads 0 / 0, and stamps the logout time", function()
		local m = mock.install()
		m.rested = 2000
		local ns = mock.loadAddon(".")
		m.now = m.now + 2 * HOUR
		m.xp, m.maxXP, m.rested, m.resting = 0, 0, nil, false
		mock.fire("PLAYER_LOGOUT")
		local r = ns.db.chars["Player-1-ALT"]
		assert.equal(10000, r.maxXP)
		assert.equal(2000, r.rested)
		assert.is_true(r.resting)
		assert.is_nil(r.noXP)
		assert.equal(m.now, r.at)
		assert.truthy(ns.db.selftest.status:find("UnitXPMax returned 0", 1, true))
	end)

	it("keeps characters that share a first name apart, and shows the surname", function()
		local m = mock.install()
		m.name, m.surname, m.guid = "Agent", "Smith", "Player-1-SMITH"
		local saved = {
			chars = {
				["Player-1-JONES"] = {
					name = "Agent Jones",
					level = 21,
					maxXP = 8000,
					rested = 0,
					resting = true,
					at = m.now - HOUR,
				},
			},
		}
		local ns = mock.loadAddon(".", saved)
		assert.equal("Agent Smith", ns.db.chars["Player-1-SMITH"].name)
		assert.equal(21, ns.db.chars["Player-1-JONES"].level)
		mock.runTimers()
		local all = table.concat(m.chat, "\n")
		assert.truthy(all:find("Agent Smith 20", 1, true))
		assert.truthy(all:find("Agent Jones 21", 1, true))
	end)

	it("leaves an older record's time alone when no read of this session succeeded", function()
		local m = mock.install()
		local old = m.now - 5 * HOUR
		local saved = {
			chars = {
				["Player-1-ALT"] = { name = "Alt", level = 20, maxXP = 10000, rested = 100, resting = true, at = old },
			},
		}
		m.xp, m.maxXP = 0, 0
		local ns = mock.loadAddon(".", saved)
		mock.fire("PLAYER_LOGOUT")
		assert.equal(old, ns.db.chars["Player-1-ALT"].at)
	end)

	it("/rested forget takes the full name over a longer name that contains it", function()
		local m = mock.install()
		local saved = {
			chars = {
				["Player-1-ANN"] = { name = "Agent Ann", level = 20, maxXP = 10000, rested = 0, at = m.now },
				["Player-1-ANNA"] = { name = "Agent Anna", level = 20, maxXP = 10000, rested = 0, at = m.now },
			},
		}
		local ns = mock.loadAddon(".", saved)
		_G.SlashCmdList.RESTEDROSTER("forget agent an")
		assert.truthy(m.chat[#m.chat]:find("more than one character", 1, true))
		_G.SlashCmdList.RESTEDROSTER("forget agent ann")
		assert.is_nil(ns.db.chars["Player-1-ANN"])
		assert.is_table(ns.db.chars["Player-1-ANNA"])
	end)

	it("records when leaving the world, before logout", function()
		local m = mock.install()
		local ns = mock.loadAddon(".")
		m.rested = 700
		mock.fire("PLAYER_LEAVING_WORLD")
		assert.equal(700, ns.db.chars["Player-1-ALT"].rested)
	end)

	it("prints the roster once at login, unless /rested quiet", function()
		local m = mock.install()
		mock.loadAddon(".")
		assert.equal(0, #m.chat)
		mock.runTimers()
		assert.truthy(m.chat[1]:find("rested XP (cap 1.5 levels)", 1, true))
		assert.truthy(m.chat[2]:find("Alt 20", 1, true))

		m = mock.install()
		mock.loadAddon(".", { quiet = true })
		mock.runTimers()
		assert.equal(0, #m.chat)
		_G.SlashCmdList.RESTEDROSTER("quiet")
		assert.truthy(m.chat[1]:find("roster at login is on", 1, true))
	end)

	it("/rested forget removes a character by name", function()
		local m = mock.install()
		local ns = mock.loadAddon(".")
		_G.SlashCmdList.RESTEDROSTER("forget alt")
		assert.is_nil(ns.db.chars["Player-1-ALT"])
		assert.truthy(m.chat[#m.chat]:find("forgot Alt", 1, true))
	end)

	it("/rested with no argument opens the window, not the chat list", function()
		local m = mock.install()
		local ns = mock.loadAddon(".")
		local toggled = 0
		ns.Window.toggle = function()
			toggled = toggled + 1
		end
		m.chat = {}
		_G.SlashCmdList.RESTEDROSTER("")
		assert.equal(1, toggled)
		assert.equal(0, #m.chat)
	end)

	it("writes the selftest at logout", function()
		mock.install()
		local ns = mock.loadAddon(".")
		mock.fire("PLAYER_LOGOUT")
		local st = ns.db.selftest
		assert.equal("logout", st.phase)
		assert.equal(ns.VERSION, st.version)
		assert.equal("guess", st.rates.resting.source)
		assert.near(1, st.rates.resting.bubblesPer8h, 1e-9)
	end)
end)

describe("Logic.view (the window's rows)", function()
	local L
	before_each(function()
		mock.install()
		L = mock.loadAddon(".").Logic
	end)

	it("fills the bar in levels out of the 1.5 cap", function()
		local rec = { level = 22, maxXP = 10000, rested = 4100, resting = true, at = 0 }
		local row = { key = "Alt-Realm", rec = rec, est = L.estimate(rec, 0, {}, true) }
		local v = L.view(row, 0, "Alt-Realm")
		assert.equal("Alt", v.name)
		assert.equal(22, v.level)
		assert.near(0.41, v.value, 1e-9)
		assert.equal(1.5, v.max)
		assert.equal("0.41 lvl  (27%)", v.bar)
		assert.is_true(v.live)
		assert.truthy(v.status:find("rested area, you", 1, true))
	end)

	it("marks an estimate, a full pool and a logout outside", function()
		local rec = { level = 30, maxXP = 10000, rested = 15000, resting = false, at = 0 }
		local row = { key = "Far-Realm", rec = rec, est = L.estimate(rec, 3 * 86400, {}) }
		local v = L.view(row, 3 * 86400, "Alt-Realm")
		assert.is_true(v.full)
		assert.is_true(v.estimated)
		assert.equal("~1.50 lvl  (100%)", v.bar)
		assert.truthy(v.status:find("^full  ·  "))
		assert.truthy(v.status:find("outside", 1, true))
		assert.truthy(v.status:find("3d ago", 1, true))
	end)

	it("shows nothing to gain at max level", function()
		local v = L.view({ key = "Max-Realm", rec = { level = 60, noXP = true } }, 0)
		assert.is_true(v.noXP)
		assert.equal(0, v.value)
		assert.equal("no XP to gain", v.bar)
	end)

	it("names a record by its saved name, else by its key, never by a GUID", function()
		assert.equal("Ann Smith", L.displayName("Player-1-0A", { name = "Ann Smith" }))
		assert.equal("Bob", L.displayName("Bob-Realm", {}))
		assert.equal("?", L.displayName("Player-1-0B", {}))
	end)
end)
