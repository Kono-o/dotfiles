-- ── one tool at a time ──
-- runr / windows, clip, snap, pick, updt (and later tools) claim the screen when they open;
-- whatever was open closes at once. claim() returns true when it had to close something, so a
-- tool that freezes the screen can wait a frame before grabbing (or it would capture the old one).
-- While a tool is open, Esc closes it even if its own keyboard grab is gone (a global binding
-- that only exists while something's open, so Esc reaches apps normally the rest of the time).
local awful = require("awful")
local gears = require("gears")
local M = { cur = nil }

local esc_keys
local function arm()
	if esc_keys then return end
	esc_keys = awful.key({}, "Escape", function()
		local c = M.cur
		M.cur = nil
		if c then pcall(c.close) end
		M._disarm()
	end)
	root.keys(gears.table.join(root.keys(), esc_keys))
end
function M._disarm()
	if not esc_keys then return end
	local drop = {}
	for _, k in ipairs(esc_keys) do drop[k] = true end
	local keep = {}
	for _, k in ipairs(root.keys()) do if not drop[k] then keep[#keep + 1] = k end end
	root.keys(keep)
	esc_keys = nil
end

function M.claim(name, close_now)
	local prev = M.cur
	M.cur = { name = name, close = close_now }
	arm()
	if prev and prev.name ~= name then
		pcall(prev.close)
		M.cur = { name = name, close = close_now } -- (the old one's close released; we're still open)
		arm()
		return true
	end
	return false
end

function M.release(name)
	if M.cur and M.cur.name == name then
		M.cur = nil
		-- (after this event: the binding may be what's running right now)
		gears.timer.delayed_call(function() if not M.cur then M._disarm() end end)
	end
end

function M.current() return M.cur and M.cur.name end

return M
