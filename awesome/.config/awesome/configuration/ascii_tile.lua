-- ── ascii tiles: the desktop's button look, for tabs and pickers ───────────────────────────
--   [░ label ░]   at rest: dim brackets / shading, grey text, a faint fill of the colour
--   [▒ label ▒]   hovered: richer colour, deeper fill, a 1px underline
--   [▓ label ▓]   chosen:  hot colour, deepest fill, the underline stays
-- Square (no rounded corners), so they sit with the power / tray / wifi tiles.
--   local tile = require("configuration.ascii_tile")
--   local t = tile(C, font, { col = C.lavender, compact = false, sub = false })
--   t:set_label("today") ; t:set_active(true) ; t:set_sub(markup) ; t:buttons(...)
-- compact = no spaces between the shading and the label (narrow tiles); sub = a second,
-- free-form line under the label (e.g. a price change), centred.
local gears = require("gears")
local wibox = require("wibox")
local GLib = require("lgi").GLib
local CU = require("configuration.color_util")

local function now() return GLib.get_monotonic_time() / 1e6 end
local function lerp(a, b, t)
	local ar, ag, ab = gears.color.parse_color(a)
	local br, bg, bb = gears.color.parse_color(b)
	return string.format("#%02x%02x%02x", math.floor((ar + (br - ar) * t) * 255 + .5),
		math.floor((ag + (bg - ag) * t) * 255 + .5), math.floor((ab + (bb - ab) * t) * 255 + .5))
end
local function fg(c, s) return "<span foreground='" .. c .. "'>" .. s .. "</span>" end

return function(C, font, opts)
	opts = opts or {}
	local col = opts.col or C.lavender
	local function tb()
		local t = wibox.widget({ font = font, align = "center", valign = "center", ellipsize = "none", widget = wibox.widget.textbox })
		local _, h = t:get_preferred_size(screen.primary)
		local probe = wibox.widget({ font = font, text = "x", widget = wibox.widget.textbox })
		local _, lh = probe:get_preferred_size(screen.primary)
		t.forced_height = lh or h
		return t
	end
	local main, sub = tb(), opts.sub and tb() or nil
	local inner = sub and wibox.layout.fixed.vertical(main, sub) or main
	local w = wibox.container.background(wibox.container.margin(inner, 0, 0, 2, 2))
	local st = { label = "", active = false, level = 0, from = 0, to = 0, t0 = 0 }
	local timer
	local function paint()
		local k = math.min(1, (now() - st.t0) / (st.to > st.from and .16 or .22))
		k = 1 - (1 - k) ^ 3
		st.level = st.from + (st.to - st.from) * k
		local lv = st.active and 1 or st.level -- 0 rest · 1 hover · (active = hot)
		local rich, hot = CU.rich(col), CU.hot(col)
		local cur = st.active and hot or lerp(lerp(C.muted, rich, .35), rich, lv)
		w.bg = lerp(C.bg, st.active and hot or rich, st.active and CU.FILL_HOVER or (CU.FILL_DIM + (CU.FILL_REST - CU.FILL_DIM) * lv))
		local sh = st.active and "▓" or (lv > .5 and "▒" or "░")
		local sc = st.active and lerp(hot, "#000000", .35) or lerp(lerp(rich, "#000000", .75), lerp(rich, "#000000", CU.SHADE_DIM), lv)
		local bc = st.active and lerp(hot, "#000000", .15) or lerp(lerp(rich, "#000000", .6), lerp(rich, "#000000", CU.BRACKET_DIM), lv)
		local sp = opts.compact and "" or " "
		local text = st.active and ("<b>" .. fg(lerp(hot, "#ffffff", .35), st.label) .. "</b>") or fg(cur, st.label)
		main:set_markup(fg(bc, "<b>[</b>") .. fg(sc, sh) .. sp .. text .. sp .. fg(sc, sh) .. fg(bc, "<b>]</b>"))
		st.line = (st.active or lv > .02) and (st.active and hot or rich) or nil
		st.line_a = st.active and 1 or lv
		w:emit_signal("widget::redraw_needed")
		return k >= 1
	end
	w:set_bgimage(function(_, cr, width, height)
		if not st.line or width <= 4 then return end
		local r, g, b = gears.color.parse_color(st.line)
		cr:set_source_rgba(r, g, b, .45 * st.line_a)
		cr:rectangle(2, height - 1, width - 4, 1)
		cr:fill()
	end)
	local function go(to)
		st.from, st.to, st.t0 = st.level, to, now()
		if not timer then
			timer = gears.timer({ timeout = 1 / 60, callback = function() if paint() then timer:stop() end end })
		end
		timer:again()
	end
	w:connect_signal("mouse::enter", function()
		go(1)
		local wb = mouse.current_wibox
		if wb then w._wb, w._oc = wb, wb.cursor; wb.cursor = "hand2" end
	end)
	w:connect_signal("mouse::leave", function()
		go(0)
		if w._wb then w._wb.cursor = w._oc or "left_ptr" end
	end)
	function w:set_label(s) if s ~= st.label then st.label = s; paint() end end
	function w:set_active(a) if a ~= st.active then st.active = a; paint() end end
	function w:set_color(c) if c ~= col then col = c; paint() end end
	function w:set_sub(m) if sub then sub:set_markup(m) end end
	w.main = main
	paint()
	return w
end
