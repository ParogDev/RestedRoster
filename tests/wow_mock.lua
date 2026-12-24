-- Minimal WoW client globals so the addon loads under busted, plus a scriptable character: a clock, XP,
-- rested XP, rest state and secret values. Dumb tables, not a client; the real check is the in-game reload.
local M = {}

local function noop() end

local function newFrame()
	local f = { _events = {} }
	function f:RegisterEvent(e)
		self._events[e] = true
	end
	function f:SetScript(k, fn)
		self["_" .. k] = fn
	end
	setmetatable(f, {
		__index = function()
			return noop
		end,
	})
	M.frames[#M.frames + 1] = f
	return f
end

function M.install()
	M.frames = {}
	M.now = 1800000000
	M.secret = {}
	M.chat = {}
	M.name, M.realm, M.class = "Alt", "Realm", "ROGUE"
	M.level, M.xp, M.maxXP, M.rested, M.resting = 20, 1000, 10000, nil, true
	M.maxLevel = 60
	_G.CreateFrame = newFrame
	_G.DEFAULT_CHAT_FRAME = {
		AddMessage = function(_, line)
			M.chat[#M.chat + 1] = line
		end,
	}
	_G.SlashCmdList = {}
	_G.WOW_PROJECT_ID = 18
	_G.GetBuildInfo = function()
		return "1.60.1", "70790", "Nov 4 2026", 16001
	end
	_G.C_AddOns = {
		GetAddOnMetadata = function()
			return "@project-version@"
		end,
	}
	_G.C_ClassColor = {
		GetClassColor = function()
			return nil
		end,
	}
	_G.date = function(fmt)
		return os.date(fmt)
	end
	_G.time = function()
		return M.now
	end
	_G.issecretvalue = function(v)
		return v ~= nil and M.secret[v] == true
	end
	M.guid, M.surname = "Player-1-ALT", nil
	_G.UnitGUID = function()
		return M.guid
	end
	_G.UnitName = function()
		return M.name, M.surname
	end
	_G.GetNormalizedRealmName = function()
		return M.realm
	end
	_G.UnitClass = function()
		return "Class", M.class
	end
	_G.UnitLevel = function()
		return M.level
	end
	_G.UnitXP = function()
		return M.xp
	end
	_G.UnitXPMax = function()
		return M.maxXP
	end
	_G.GetXPExhaustion = function()
		return M.rested
	end
	_G.IsResting = function()
		return M.resting
	end
	_G.GetMaxLevelForPlayerExpansion = function()
		return M.maxLevel
	end
	_G.IsXPUserDisabled = function()
		return false
	end
	M.timers = {}
	_G.C_Timer = {
		After = function(_, fn)
			M.timers[#M.timers + 1] = fn
		end,
	}
	_G.RestedRoster = nil
	_G.RestedRosterDB = nil
	return M
end

-- Loads the addon in TOC order with (ADDON_NAME, namespace) as varargs, then fires the login events the
-- way the client does.
function M.loadAddon(dir, saved)
	local ns = {}
	for _, f in ipairs({ "Logic.lua", "Core.lua", "Window.lua" }) do
		local chunk, err = loadfile(dir .. "/" .. f)
		assert(chunk, err)
		chunk("RestedRoster", ns)
	end
	_G.RestedRosterDB = saved
	M.fire("ADDON_LOADED", "RestedRoster")
	M.fire("PLAYER_LOGIN")
	M.fire("PLAYER_ENTERING_WORLD", true, false)
	M.ns = ns
	return ns
end

function M.runTimers()
	local due = M.timers
	M.timers = {}
	for _, fn in ipairs(due) do
		fn()
	end
end

function M.fire(event, ...)
	for _, f in ipairs(M.frames) do
		if f._OnEvent and f._events[event] then
			f._OnEvent(f, event, ...)
		end
	end
end

return M
