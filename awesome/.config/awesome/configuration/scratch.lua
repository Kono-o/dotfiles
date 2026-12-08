-- ── scratch terminal (Mod4+E) ─────────────────────────────────────────────────
-- A small throwaway kitty in the middle of the screen, floating above everything like
-- the launcher: for one-off commands. The hotkey again or Esc quits it (and whatever ran
-- in it); exiting the shell closes it too. Every open is a fresh shell.
-- While it's open it holds the input: a dimmed backdrop with a hole cut where the terminal
-- is swallows clicks elsewhere (they don't close it), focus can't leave it, and the
-- desktop's hotkeys are off except Mod4+E.
local awful = require("awful")
local gears = require("gears")
local snd = require("configuration.sound")

local M = {}
local CLASS = "kono-scratch"
local W, H = 0.42, 0.40 -- of the screen's work area
local pending = false   -- spawned, not managed yet (a second press during startup does nothing)
local term              -- the open scratch client
local saved_keys        -- the desktop's hotkeys, put back on close

-- ── the backdrop: full screen, dimmed, with a rounded hole where the terminal sits ──
local wibox = require("wibox")
local hole = { x = 0, y = 0, w = 0, h = 0 }
local backdrop = wibox({ ontop = true, visible = false, type = "utility",
	bg = awesome.composite_manager_running and "#00000055" or "#00000000", cursor = "left_ptr" })
backdrop:buttons(gears.table.join(awful.button({}, 1, function() end), awful.button({}, 3, function() end)))
local function cut()
	local x, y, w, h = hole.x - backdrop.x, hole.y - backdrop.y, hole.w, hole.h
	backdrop.shape = function(cr, bw, bh)
		cr:rectangle(0, 0, bw, bh)
		cr:new_sub_path()
		gears.shape.transform(gears.shape.rounded_rect):translate(x, y)(cr, w, h, 6)
		cr:set_fill_rule(require("lgi").cairo.FillRule.EVEN_ODD)
	end
end
local function follow(c)
	local g = c:geometry()
	local bw = c.border_width or 0
	hole.x, hole.y, hole.w, hole.h = g.x, g.y, g.width + 2 * bw, g.height + 2 * bw
	cut()
end

-- ── holding the input ──
local function on_focus(c)
	if term and term.valid and c ~= term then
		gears.timer.delayed_call(function() if term and term.valid then client.focus = term; term:raise() end end)
	end
end
local function grab(c)
	term = c
	local s = c.screen
	backdrop.screen = s
	backdrop:geometry(s.geometry)
	follow(c)
	backdrop.visible = true
	c:connect_signal("property::geometry", follow)
	client.connect_signal("focus", on_focus)
	-- hotkeys: only Mod4+E stays (closes it)
	saved_keys = root.keys()
	root.keys(awful.key({ "Mod4" }, "e", function() M.toggle() end))
end
local function release()
	if not term then return end
	term = nil
	backdrop.visible = false
	client.disconnect_signal("focus", on_focus)
	if saved_keys then root.keys(saved_keys); saved_keys = nil end
end
client.connect_signal("unmanage", function(c) if c == term then release() end end)

local term_mod = require("configuration.term") -- (the hidden spare kept ready: instant open)
local function find()
	for _, c in ipairs(client.get()) do
		if c.valid and c.class == CLASS and not c.hidden and not term_mod.is_spare(c) then return c end
	end
end

-- its size on screen (the hidden spare is started at this size too, so showing it doesn't resize
-- it: starship's $fill lays the prompt out for the width it's drawn at)
function M.size(s)
	local wa = (s or awful.screen.focused()).workarea
	return math.floor(wa.width * W), math.floor(wa.height * H)
end
local function place(c)
	local wa = (c.screen or awful.screen.focused()).workarea
	local w, h = M.size(c.screen)
	c:geometry({ x = wa.x + math.floor((wa.width - w) / 2), y = wa.y + math.floor((wa.height - h) / 2.3), width = w, height = h })
end

local function setup(c)
	pending = false
	c.floating, c.ontop, c.sticky = true, true, true
	c.skip_taskbar = true
	c.titlebars_enabled = false
	awful.titlebar.hide(c)
	c.border_width = 0
	c.shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 6) end
	c:move_to_screen(awful.screen.focused())
	place(c)
	-- Esc quits it (the terminal's own keys; the desktop's are off while it's open)
	c:keys(gears.table.join(c:keys(), awful.key({}, "Escape", function() M.toggle() end)))
	grab(c)
end
-- a cold start (no spare was ready): set it up as it appears
client.connect_signal("manage", function(c)
	if c.class ~= CLASS or c.hidden or term_mod.is_spare(c) then return end
	setup(c)
	client.focus = c
	c:raise()
end)

function M.toggle()
	local c = find()
	if c then
		snd.play("launcher_close")
		release()
		require("configuration.closer").close(c)
		return
	end
	if pending then return end
	-- the spare: shown instantly
	local sc, show = term_mod.take("scratch")
	if sc then
		snd.play("launcher_open")
		sc.skip_taskbar = true
		setup(sc)
		show()
		return
	end
	pending = true
	gears.timer.start_new(5, function() pending = false; return false end) -- (in case it never appears)
	snd.play("launcher_open")
	awful.spawn({ "kitty", "--class", CLASS, "--name", "kono-scratch", "--title", "scratch",
		"-o", "confirm_os_window_close=0", -- quitting never asks
		"-o", "remember_window_size=no",
		"-o", "window_padding_width=10" }, false)
end

return M
