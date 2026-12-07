-- ── power: lock / sleep / log out / restart / shut down ───────────────────
-- power.ask("poweroff") opens a centred confirm window that counts down and then acts:
--   ⏎ or [now] acts immediately · esc or [cancel] (or the notification's cancel) stops it.
-- Lock acts at once. Every step also posts a notification.
-- Set power.dry_run = true to log instead of acting (used for testing).
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local naughty = require("naughty")
local GLib = require("lgi").GLib
local comp = require("configuration.wibox_components")
local C, fg, esc, ic, FONT = comp.colors, comp.fg, comp.esc, comp.ic, comp.font
local hover_fx = comp.hover_fx

local M = { dry_run = false, log = {} }

M.actions = {
	lock     = { label = "lock",      verb = "locking",       icon = "\u{f033e}", col = C.accent,   secs = 0,
		cmd = { "dm-tool", "lock" } },
	suspend  = { label = "sleep",     verb = "going to sleep", icon = "\u{f04b2}", col = C.lavender, secs = 5,
		cmd = { "systemctl", "suspend" } },
	logout   = { label = "log out",   verb = "logging out",    icon = "\u{f0343}", col = C.yellow,   secs = 10,
		fn = function() awesome.quit() end },
	reboot   = { label = "restart",   verb = "restarting",     icon = "\u{f0709}", col = C.peach,    secs = 15,
		cmd = { "systemctl", "reboot" } },
	poweroff = { label = "shut down", verb = "shutting down",  icon = "\u{f0425}", col = C.red,      secs = 15,
		cmd = { "systemctl", "poweroff" } },
}
M.order = { "lock", "suspend", "logout", "reboot", "poweroff" }

local function now() return GLib.get_monotonic_time() / 1e6 end
local function hexmix(a, b, t)
	local function c(h, i) return tonumber(h:sub(i, i + 1), 16) end
	local o = {}
	for i = 2, 6, 2 do o[#o + 1] = string.format("%02x", math.floor(c(a, i) + (c(b, i) - c(a, i)) * t + 0.5)) end
	return "#" .. table.concat(o)
end

-- richer version of a pastel (same hue, a little deeper and more saturated)
-- used for the countdown bar so the fill reads vividly against the black window
local function vivid(hex)
	local r, g, b = tonumber(hex:sub(2, 3), 16) / 255, tonumber(hex:sub(4, 5), 16) / 255, tonumber(hex:sub(6, 7), 16) / 255
	local mx, mn = math.max(r, g, b), math.min(r, g, b)
	local l = (mx + mn) / 2
	local d = mx - mn
	local s = d == 0 and 0 or d / (1 - math.abs(2 * l - 1))
	local h
	if d == 0 then h = 0
	elseif mx == r then h = ((g - b) / d) % 6
	elseif mx == g then h = (b - r) / d + 2
	else h = (r - g) / d + 4 end
	h = h * 60
	s, l = math.min(1, s + 0.25), math.max(0.40, l - 0.09)
	local c = (1 - math.abs(2 * l - 1)) * s
	local x = c * (1 - math.abs((h / 60) % 2 - 1))
	local m = l - c / 2
	local rr, gg, bb
	if h < 60 then rr, gg, bb = c, x, 0
	elseif h < 120 then rr, gg, bb = x, c, 0
	elseif h < 180 then rr, gg, bb = 0, c, x
	elseif h < 240 then rr, gg, bb = 0, x, c
	elseif h < 300 then rr, gg, bb = x, 0, c
	else rr, gg, bb = c, 0, x end
	local function out(v) return math.floor((v + m) * 255 + 0.5) end
	return string.format("#%02x%02x%02x", out(rr), out(gg), out(bb))
end

local function run(key)
	local a = M.actions[key]
	if M.dry_run then
		M.log[#M.log + 1] = key
		naughty.notify({ appname = "power", title = "dry run: " .. a.label, text = "would run " .. (a.cmd and table.concat(a.cmd, " ") or "awesome.quit()"), timeout = 3 })
		return
	end
	if a.fn then a.fn() else awful.spawn(a.cmd, false) end
end

-- ── the confirm window ──
local CW = 40
local W = {}
W.head, W.line, W.bar, W.note = wibox.widget.textbox(), wibox.widget.textbox(), wibox.widget.textbox(), wibox.widget.textbox()
for _, t in pairs(W) do t.font = FONT end
local function btn()
	local t = wibox.widget({ font = FONT, widget = wibox.widget.textbox })
	local b = hover_fx(wibox.widget({ { t, left = 2, right = 2, widget = wibox.container.margin }, widget = wibox.container.background }))
	b._tb = t
	return b
end
W.now, W.cancel = btn(), btn()
local box = wibox({ type = "dialog", ontop = true, visible = false, bg = "#000000", width = 10, height = 10,
	shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 10) end })
box:setup({
	{
		W.head,
		{ W.line, top = 6, widget = wibox.container.margin },
		W.bar,
		W.note,
		{ { W.now, W.cancel, spacing = 10, layout = wibox.layout.fixed.horizontal }, top = 6, widget = wibox.container.margin },
		spacing = 4,
		layout = wibox.layout.fixed.vertical,
	},
	left = 20, right = 20, top = 16, bottom = 16,
	widget = wibox.container.margin,
})

local state = nil -- { key, deadline, grabber }
local tick
local closer -- pending "close the window after showing the outcome"
local function close_window()
	if closer then closer:stop(); closer = nil end
	box.visible = false
	if tick then tick:stop() end
end
local function stop_input()
	if state and state.grabber then awful.keygrabber.stop(state.grabber); state.grabber = nil end
end
-- the outcome is shown in the same window (no separate notification), then it closes
local function outcome(a, line, note, bar_col, hold, after)
	tick:stop()
	local br = hexmix(a.col, "#000000", 0.35)
	W.line:set_markup(line)
	W.bar:set_markup(fg(br, "<b>[</b>") .. fg(bar_col, string.rep(bar_col == "#262c38" and "·" or "█", CW - 2)) .. fg(br, "<b>]</b>"))
	W.note:set_markup(fg(C.faint, note))
	W.now._tb:set_markup(" ")
	W.cancel._tb:set_markup(" ")
	closer = gears.timer.start_new(hold, function()
		closer = nil
		box.visible = false
		if after then after() end
		return false
	end)
end
function M.cancel()
	if not state then return end
	local a = M.actions[state.key]
	stop_input()
	state = nil
	outcome(a, ic("\u{f0156}", C.muted) .. "  " .. fg(C.bright, "<b>" .. a.label .. "</b>") .. fg(C.muted, " cancelled"),
		"nothing happened", "#262c38", 1.3)
end
local function fire()
	if not state then return end
	local key, a = state.key, M.actions[state.key]
	stop_input()
	state = nil
	-- a beat so it's seen before the screen goes
	outcome(a, ic(a.icon, a.col) .. "  " .. fg(C.bright, "<b>" .. a.verb .. "…</b>"),
		"now", a.col, M.dry_run and 0.6 or 0.8, function() run(key) end)
end

local function render()
	if not state then return end
	local a = M.actions[state.key]
	local left = math.max(0, state.deadline - now())
	local frac = left / a.secs
	local urgent = left <= 3.2
	local pulse = urgent and ((math.sin(now() * 9) + 1) / 2) or 0
	local col = urgent and hexmix(a.col, C.bright, pulse * 0.5) or a.col
	local br = hexmix(a.col, "#000000", 0.35)
	local fill = CW - #a.label - 7
	W.head:set_markup(fg(br, "<b>[</b>") .. fg(a.col, "<b>!! " .. a.label .. "</b>") .. fg(br, "<b>]</b>")
		.. fg("#1f2532", string.rep("─", fill)))
	W.line:set_markup(ic(a.icon, col) .. "  " .. fg(C.bright, "<b>" .. a.verb .. "</b>") .. fg(C.muted, " in ")
		.. fg(col, "<b>" .. string.format("%02d", math.ceil(left)) .. "</b>") .. fg(C.muted, " s"))
	local cells = CW - 2
	local exact = frac * cells
	local full = math.floor(exact)
	local tip = (full < cells and exact - full > 0.33) and "▓" or ""
	local bcol = vivid(col)
	W.bar:set_markup(fg(br, "<b>[</b>") .. fg(bcol, string.rep("█", full)) .. fg(hexmix(bcol, "#000000", 0.25), tip)
		.. fg("#262c38", string.rep("·", cells - full - #tip / 3)) .. fg(br, "<b>]</b>"))
	W.note:set_markup(fg(C.faint, state.key == "suspend" and "everything stays open while asleep"
		or "unsaved work in open apps may be lost"))
	W.now._tb:set_markup(fg(br, "<b>[</b> ") .. fg(a.col, "⏎ " .. a.label .. " now") .. fg(br, " <b>]</b>"))
	W.cancel._tb:set_markup(fg(C.empty, "<b>[</b> ") .. fg(C.text, "Esc cancel") .. fg(C.empty, " <b>]</b>"))
	if left <= 0 then fire() end
end
tick = gears.timer({ timeout = 1 / 20, callback = render })

W.now:buttons(awful.button({}, 1, function() fire() end))
W.cancel:buttons(awful.button({}, 1, function() M.cancel() end))

function M.ask(key)
	local a = M.actions[key]
	if not a then return end
	comp.close_popups()
	if a.secs <= 0 then run(key); return end
	if state then stop_input(); state = nil end
	close_window()
	state = { key = key, deadline = now() + a.secs }
	-- size + centre on the focused screen
	local s = awful.screen.focused()
	local _, h = wibox.widget.base.fit_widget(wibox.widget.base.no_parent_I_know_what_I_am_doing,
		{ dpi = s.dpi }, box.widget, 2000, 2000)
	local cw = wibox.widget({ font = FONT, text = string.rep("x", 10), widget = wibox.widget.textbox })
		:get_preferred_size(s) / 10
	box.width = math.ceil(CW * cw) + 42
	render()
	_, h = wibox.widget.base.fit_widget(wibox.widget.base.no_parent_I_know_what_I_am_doing, { dpi = s.dpi }, box.widget, box.width, 2000)
	box.height = math.ceil(h)
	box.x = s.geometry.x + math.floor((s.geometry.width - box.width) / 2)
	box.y = s.geometry.y + math.floor((s.geometry.height - box.height) / 2.4)
	box.visible = true
	tick:again()
	state.grabber = awful.keygrabber.run(function(_, k, event)
		if event ~= "press" then return end
		if k == "Escape" then M.cancel()
		elseif k == "Return" or k == "KP_Enter" then fire() end
	end)
end

return M
