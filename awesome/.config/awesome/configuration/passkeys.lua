-- ── screenshot / recording keys keep working while something is capturing the keyboard ──
-- (a search box, the launcher, a password field…). Typing grabbers call
--   if passkeys(mods, key, event) then return end
-- first thing: Print / Pause (with any modifiers) run their global binding instead of being
-- typed, so snap / vido / pick can always be started. Everything else goes on as before.
local PASS = { Print = true, Pause = true, Sys_Req = true }
local IGNORE = { Lock = true, Mod2 = true, Mod5 = true } -- caps / num lock and friends
local function modset(list)
	local s = {}
	for _, m in ipairs(list or {}) do
		m = m == "Mod4" and "Mod4" or m
		if not IGNORE[m] then s[m] = true end
	end
	return s
end
return function(mods, key, event)
	if not PASS[key] then return false end
	if event ~= "press" then return true end
	local want = modset(mods)
	for _, k in ipairs(root.keys()) do
		if k.key == key then
			local have = modset(k.modifiers)
			local same = true
			for m in pairs(want) do if not have[m] then same = false end end
			for m in pairs(have) do if not want[m] then same = false end end
			if same then
				-- after the grabber's callback returns, so a tool that starts its own grabber
				-- stacks on top cleanly
				require("gears").timer.delayed_call(function() k:emit_signal("press") end)
				return true
			end
		end
	end
	return true
end
