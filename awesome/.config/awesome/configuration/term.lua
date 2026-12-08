-- ── instant terminals ─────────────────────────────────────────────────────────
-- A new kitty takes ~0.6 s to put up a window (process start + OpenGL), so one is kept
-- ready in the background: started hidden (no tag, not in any list), and shown when asked
-- for, which is instant. A fresh spare is then started for next time. Each kind has its own:
--   term    → Mod4+Return: a normal tiled terminal on the current workspace
--   scratch → Mod4+E: the floating throwaway terminal (configuration/scratch.lua)
-- On show, the shell gets SIGUSR1 so the prompt redraws with the current time / git state
-- (fish/conf.d/kono_repaint.fish).
local awful = require("awful")
local gears = require("gears")

local M = {}
local KINDS = {
	term = { "kitty", "--name", "kono-spare-term" },
	scratch = { "kitty", "--class", "kono-scratch", "--name", "kono-spare-scratch",
		"-o", "window_padding_width=10" },
}
local spare, starting = {}, {}

local function kind_of(c)
	local inst = c.instance or ""
	return inst:match("^kono%-spare%-(%a+)$")
end
M.is_spare = function(c) return c.valid and kind_of(c) ~= nil and spare[kind_of(c)] == c end

-- start a spare for kind (if there isn't one already)
function M.prime(kind)
	if (spare[kind] and spare[kind].valid) or starting[kind] then return end
	starting[kind] = true
	gears.timer.start_new(10, function() starting[kind] = nil; return false end) -- (if it never shows up)
	awful.spawn(KINDS[kind], false)
end

-- spares never appear: hidden, untagged, unfocused, out of the taskbar
table.insert(awful.rules.rules, {
	rule_any = { instance = { "kono-spare-term", "kono-spare-scratch" } },
	properties = { hidden = true, focus = false, skip_taskbar = true, floating = true,
		titlebars_enabled = false },
	callback = function(c)
		local kind = kind_of(c)
		if not kind then return end
		if spare[kind] and spare[kind].valid then
			-- a second hidden spare (e.g. after an awesome restart, one already re-adopted): close it,
			-- or it sits there unused; a revealed one being re-managed is left alone
			if c.hidden then c:kill() end
			return
		end
		-- no workspace (so it's in no count or list); after the rules, which tag every new client
		gears.timer.delayed_call(function() if c.valid and c.hidden then c:tags({}) end end)
		-- the scratch spare starts at its real size (no resize when shown, so the prompt's right
		-- side lines up); the tiled one gets its size from the layout, and is repainted after
		local ok, sc = false, nil
		if kind == "scratch" then ok, sc = pcall(require, "configuration.scratch") end
		sc = ok and sc or nil
		if sc and sc.size then
			local w, h = sc.size()
			c:geometry({ width = w, height = h })
		else
			c:geometry({ width = 400, height = 240 })
		end
		spare[kind] = c
		starting[kind] = nil
	end,
})
client.connect_signal("unmanage", function(c)
	for k, s in pairs(spare) do
		if s == c then spare[k] = nil; gears.timer.start_new(1, function() M.prime(k); return false end) end
	end
end)

-- the shell inside: tell it to redraw its prompt
local function repaint(c)
	if not c.pid then return end
	awful.spawn.easy_async({ "pgrep", "-P", tostring(c.pid) }, function(out)
		for pid in out:gmatch("%d+") do awful.spawn({ "kill", "-USR1", pid }, false) end
	end)
end

-- take the spare of kind (nil if there's none yet); the caller places it, it's shown here
function M.take(kind)
	local c = spare[kind]
	if not (c and c.valid) then M.prime(kind); return nil end
	spare[kind] = nil
	gears.timer.start_new(0.5, function() M.prime(kind); return false end) -- the next one
	return c, function()
		c.hidden = false
		client.focus = c
		c:raise()
		-- redraw the prompt once the window has its final size (kitty reports a resize a little
		-- later): early for the fresh time, again after the resize has landed for the layout
		gears.timer.start_new(0.05, function() if c.valid then repaint(c) end; return false end)
		gears.timer.start_new(0.35, function() if c.valid then repaint(c) end; return false end)
	end
end

-- Mod4+Return: a normal terminal on this workspace, from the spare when there is one
function M.open()
	local c, show = M.take("term")
	if not c then awful.spawn("kitty"); return end
	local s = awful.screen.focused()
	c:move_to_screen(s)
	c.skip_taskbar = false
	c.floating = false
	c:tags({ s.selected_tag })
	show()
	require("configuration.sound").play("win_open", 0.1)
end

-- first spares a moment after startup (not while the desktop is still loading)
gears.timer.start_new(3, function() M.prime("term"); M.prime("scratch"); return false end)

return M
