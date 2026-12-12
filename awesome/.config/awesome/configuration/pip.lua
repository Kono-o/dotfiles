-- ── picture-in-picture, inside the song card ───────────────────────────────────────────────
-- A browser's picture-in-picture window (Chrome: "Picture in picture", Firefox:
-- "Picture-in-Picture") never takes a tile or floats over your windows. It is parked
-- off-screen (still mapped, so it keeps playing and drawing), and the song card shows its
-- live picture at the bottom, under everything else, while the card is open.
--   hover        picture-in-picture style controls (see below)
--   right-click  close picture-in-picture (the video goes back into its tab)
-- X can't put another program's window inside one of awesome's, so the card mirrors it:
-- every frame it reads the window's pixels (picom keeps them for off-screen windows too).
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")

local M = { client = nil }
local MAX_W, MAX_H = 440, 300
-- the video's own shape (height / width): the browser asks for it in the window's size
-- hints (Chrome: 1280:720 for a 16:9 video), else the window's current shape
local function video_aspect(c)
	local h = c.size_hints or {}
	if h.min_aspect_num and h.min_aspect_den and h.min_aspect_num > 0 then return h.min_aspect_den / h.min_aspect_num end
	local g = c:geometry()
	return g.width > 0 and g.height / g.width or 9 / 16
end

local function is_pip(c)
	local n = (c.name or ""):lower()
	return n == "picture in picture" or n == "picture-in-picture" or c.role == "PictureInPicture"
end

-- off-screen, out of every list, never focused, never tiled
local function park(c)
	c.floating, c.ontop, c.sticky, c.skip_taskbar = true, false, true, true
	c.border_width, c.size_hints_honor, c.focusable = 0, false, false
	c.minimized = false
	local w = M.width or MAX_W
	local h = math.floor(w * video_aspect(c) + 0.5)
	c:geometry({ x = -w - 400, y = 0, width = w, height = h })
end

local function changed()
	if M.on_change then M.on_change(M.client ~= nil) end
end

local function adopt(c)
	if M.client == c or not is_pip(c) then return end
	M.client = c
	c.pip = true
	park(c)
	-- (rules / placement may run after manage: park again once things settle)
	gears.timer.start_new(0.2, function() if c.valid and M.client == c then park(c) end return false end)
	changed()
end

client.connect_signal("manage", function(c) gears.timer.delayed_call(function() if c.valid then adopt(c) end end) end)
client.connect_signal("property::name", function(c) if c.valid then adopt(c) end end)
client.connect_signal("unmanage", function(c)
	if c == M.client then M.client = nil; changed() end
end)
-- (anything trying to bring it back on screen — a resize from the browser, a placement —
-- just parks it again)
client.connect_signal("property::geometry", function(c)
	if c == M.client and c.valid and c.x > -100 then gears.timer.delayed_call(function() if c.valid then park(c) end end) end
end)
for _, c in ipairs(client.get()) do adopt(c) end

-- ── the picture in the card ──
-- ctl: { toggle(), seek_by(seconds), seek_to(fraction), state() → pos, len, playing, font }
-- Hovering the video fades in the desktop's ascii tiles over it:
--   [░ x ░]                                          top right: close (back to the tab)
--   [░ «10 ░]   [▓ | | ▓]   [░ 10» ░]                middle: back 10 s · play / pause · forward 10 s
--   02:23 [██████████▓▒░░░░░░░░░░░] 03:05            bottom: seek (click / drag)
-- clicking anywhere else on the video plays / pauses.
-- Letterboxed videos (black bars baked into the picture) are cropped to the picture itself,
-- so the card holds just the video, with no dead bands.
return function(C, ctl)
	local lgi = require("lgi")
	local lcairo, Pango, PangoCairo = lgi.cairo, lgi.Pango, lgi.PangoCairo
	local GLib = lgi.GLib
	local CU = require("configuration.color_util")
	local okg, Gdk = pcall(lgi.require, "Gdk", "3.0")
	local fd = Pango.FontDescription.from_string(ctl.font or "monospace 9")
	local function now() return GLib.get_monotonic_time() / 1e6 end
	local function lerp(a, b, t)
		local ar, ag, ab = gears.color.parse_color(a)
		local br, bg, bb = gears.color.parse_color(b)
		return string.format("#%02x%02x%02x", math.floor((ar + (br - ar) * t) * 255 + .5),
			math.floor((ag + (bg - ag) * t) * 255 + .5), math.floor((ab + (bb - ab) * t) * 255 + .5))
	end
	local function fg(c, s) return "<span foreground='" .. c .. "'>" .. s .. "</span>" end
	local view = wibox.widget.base.make_widget(nil, nil, { enable_properties = true })
	local ui = { hover = false, a = 0, t = now(), hit = {}, mx = nil, my = nil, scrub = nil }
	local crop = { t = 0, b = 0, cand = nil, at = 0 } -- black bars, as fractions of the height
	M.crop = crop -- (testing)
	local function mmss(s)
		s = math.max(0, math.floor(s or 0))
		return s >= 3600 and string.format("%d:%02d:%02d", s // 3600, s % 3600 // 60, s % 60) or string.format("%02d:%02d", s // 60, s % 60)
	end
	-- black bars: every second (in the background, card open or not, so the box is already
	-- the right shape when it opens), shrink the frame to 32×48 and find the first / last
	-- rows with anything brighter than near-black. Dark scenes look like bars for a while, so
	-- a bigger crop needs 10 agreeing looks in a row; a smaller one (picture appearing where
	-- the bars were) is taken after 2.
	local function measure(surf, sw, sh)
		if not okg then return end
		local W, H = 32, 48
		local small = lcairo.ImageSurface.create(lcairo.Format.RGB24, W, H)
		local sc = lcairo.Context(small)
		sc:scale(W / sw, H / sh); sc:set_source_surface(surf, 0, 0); sc:paint()
		small:flush()
		local pb = Gdk.pixbuf_get_from_surface(small, 0, 0, W, H)
		if not pb then return end
		local px, stride, nch = pb:get_pixels(), pb:get_rowstride(), pb:get_n_channels()
		local function lit(row)
			local base = row * stride
			for x = 0, W - 1 do
				local i = base + x * nch + 1
				if (px:byte(i) or 0) + (px:byte(i + 1) or 0) + (px:byte(i + 2) or 0) > 30 then return true end -- (real bars are pure black; dim picture counts as picture)
			end
			return false
		end
		local top, bot = 0, H - 1
		while top < H / 2 and not lit(top) do top = top + 1 end
		while bot > H / 2 and not lit(bot) do bot = bot - 1 end
		if top >= H / 2 then return end -- a black frame (a fade): keep what we have
		local t, b = top / H, (H - 1 - bot) / H
		local m = math.min(t, b) -- bars come in pairs; take the smaller so nothing's cut
		if m < 0.04 then m = 0 end
		crop.hist = crop.hist or {}
		table.insert(crop.hist, m)
		if #crop.hist > 10 then table.remove(crop.hist, 1) end
		if #crop.hist >= 2 then crop.settled_soon = true end
		if math.abs(m - crop.t) <= 0.02 then crop.settled = crop.settled or crop.settled_soon; return end
		-- (a new picture-in-picture settles its first crop quickly; later changes go slowly)
		local need = (m < crop.t or not crop.settled) and 2 or 10
		if #crop.hist < need then return end
		for i = #crop.hist - need + 1, #crop.hist do
			if math.abs(crop.hist[i] - m) > 0.03 then return end
		end
		crop.t, crop.b, crop.settled = m, m, true
		view:emit_signal("widget::layout_changed")
		if M.on_change then M.on_change(true) end
	end
	function view:fit(_, width)
		local c = M.client
		if not (c and c.valid) then return 0, 0 end
		-- the box takes the video's shape exactly (minus any baked-in black bars); a tall
		-- video gets narrower instead of taller than MAX_H
		local aspect = video_aspect(c) * (1 - crop.t - crop.b)
		M.aspect = aspect
		local w = math.min(width, MAX_W)
		local h = w * aspect
		if h > MAX_H then h = MAX_H; w = h / aspect end
		return math.floor(w + 0.5), math.floor(h + 0.5)
	end
	-- text at (x, y) anchored left / centre / right, vertically centred; returns its box
	local function text(cr, markup, x, y, anchor)
		local l = PangoCairo.create_layout(cr)
		l:set_font_description(fd)
		l:set_markup(markup, -1)
		local _, lg = l:get_pixel_extents()
		local tx = anchor == "center" and x - lg.width / 2 or anchor == "right" and x - lg.width or x
		local ty = y - lg.height / 2
		cr:move_to(tx, ty)
		PangoCairo.show_layout(cr, l)
		return { tx, ty, lg.width, lg.height }
	end
	-- a tile in the desktop's style, on a square dark plate so it reads over any picture
	local function tile(cr, key, label, col, x, y, anchor, chosen)
		local box = ui.hit[key]
		local hot = box and ui.mx and ui.mx >= box[1] and ui.mx <= box[1] + box[3] and ui.my >= box[2] and ui.my <= box[2] + box[4]
		local rich, hotc = CU.rich(col), CU.hot(col)
		local cur = (hot or chosen) and hotc or rich
		local sh = chosen and "▓" or hot and "▒" or "░"
		local m = fg(lerp(cur, "#000000", hot and 0 or .3), "<b>[</b>") .. fg(lerp(cur, "#000000", .4), sh) .. " "
			.. fg(chosen and lerp(hotc, "#ffffff", .3) or cur, "<b>" .. label .. "</b>") .. " "
			.. fg(lerp(cur, "#000000", .4), sh) .. fg(lerp(cur, "#000000", hot and 0 or .3), "<b>]</b>")
		-- measure, plate, then text
		local l = PangoCairo.create_layout(cr); l:set_font_description(fd); l:set_markup(m, -1)
		local _, lg = l:get_pixel_extents()
		local tx = anchor == "center" and x - lg.width / 2 or anchor == "right" and x - lg.width or x
		local r = { tx - 2, y - lg.height / 2 - 1, lg.width + 4, lg.height + 2 }
		cr:set_source(gears.color(lerp("#000000", cur, (hot or chosen) and CU.FILL_HOVER or CU.FILL_REST) .. "e0"))
		cr:rectangle(r[1], r[2], r[3], r[4]); cr:fill()
		if hot or chosen then
			cr:set_source(gears.color(cur .. "90")); cr:rectangle(r[1] + 2, r[2] + r[4] - 1, r[3] - 4, 1); cr:fill()
		end
		cr:move_to(tx, y - lg.height / 2); PangoCairo.show_layout(cr, l)
		ui.hit[key] = r
	end
	local function inside(key, x, y)
		local r = ui.hit[key]
		return r and x and x >= r[1] and x <= r[1] + r[3] and y >= r[2] and y <= r[2] + r[4]
	end
	function view:draw(_, cr, w, h)
		local c = M.client
		if not (c and c.valid) or w < 4 or h < 4 then return end
		if M.width ~= w then M.width = w; park(c) end -- the real window matches, so it's crisp
		local t = now()
		local dt = math.min(0.1, t - ui.t); ui.t = t
		ui.a = math.max(0, math.min(1, ui.a + (ui.hover and 1 or -1) * dt / 0.16))
		cr:save()
		gears.shape.rounded_rect(cr, w, h, 6); cr:clip()
		cr:set_source_rgb(0, 0, 0); cr:paint()
		local ok, surf = pcall(gears.surface, c.content)
		if ok and surf then
			local sw, sh = gears.surface.get_size(surf)
			if sw > 0 and sh > 0 then

				-- the picture without its bars, filling the box
				local vh = sh * (1 - crop.t - crop.b)
				local k = math.max(w / sw, h / vh)
				cr:save()
				cr:translate((w - sw * k) / 2, (h - vh * k) / 2 - sh * crop.t * k)
				cr:scale(k, k)
				cr:set_source_surface(surf, 0, 0)
				cr:get_source():set_filter(lcairo.Filter.GOOD)
				cr:paint()
				cr:restore()
			end
			surf:finish()
		end
		local a = ui.a
		if a > 0.01 then
			cr:push_group()
			-- a dark wash at the foot for the seek line
			local g = lcairo.LinearPattern(0, h * 0.55, 0, h)
			g:add_color_stop_rgba(0, 0, 0, 0, 0)
			g:add_color_stop_rgba(1, 0, 0, 0, 0.75)
			cr:set_source(g); cr:paint()
			local pos, len, playing = ctl.state()
			if ui.scrub then pos = ui.scrub * len end
			local cy = h / 2 - 4
			tile(cr, "play", playing and "| |" or " > ", playing and C.green or C.yellow, w / 2, cy, "center", true)
			local pw = ui.hit.play and ui.hit.play[3] or 60
			tile(cr, "back", "«10", C.text, w / 2 - pw / 2 - 6, cy, "right")
			tile(cr, "fwd", "10»", C.text, w / 2 + pw / 2 + 6, cy, "left")
			tile(cr, "close", "x", C.red, w - 6, 12, "right")
			-- seek: 02:23 [██████▓▒░░░░] 03:05 — as many cells as fit
			local by = h - 11
			local left = text(cr, fg("#ffffff", mmss(pos)), 8, by, "left")
			local right = text(cr, fg(C.muted, len > 0 and mmss(len) or "--:--"), w - 8, by, "right")
			local cw = ui.cw
			if not cw then
				local l = PangoCairo.create_layout(cr); l:set_font_description(fd); l:set_text("█", -1)
				local _, lg = l:get_pixel_extents(); cw = math.max(4, lg.width); ui.cw = cw
			end
			local x0, x1 = left[1] + left[3] + 6, right[1] - 6
			local cells = math.max(4, math.floor((x1 - x0) / cw) - 2)
			local frac = len > 0 and math.max(0, math.min(1, pos / len)) or 0
			local hot = ui.scrub or (ui.mx and ui.my > by - 10 and ui.mx >= x0 and ui.mx <= x1)
			local col = hot and CU.hot(C.accent) or CU.rich(C.accent)
			local fill = frac * cells
			local o = { fg(lerp(col, "#000000", .3), "[") }
			for i = 1, cells do
				local k = fill - (i - 1)
				o[#o + 1] = k >= 1 and fg(col, "█") or k >= .5 and fg(col, "▓") or k > 0 and fg(lerp(col, "#000000", .3), "▒")
					or fg(lerp(col, "#000000", .62), "░")
			end
			o[#o + 1] = fg(lerp(col, "#000000", .3), "]")
			local bx = x0 + ((x1 - x0) - (cells + 2) * cw) / 2
			text(cr, table.concat(o), bx, by, "left")
			ui.hit.bar = { bx + cw, by - 9, cells * cw, 18 }
			cr:pop_group_to_source()
			cr:paint_with_alpha(a)
		end
		cr:restore()
		-- a hairline frame, accent while hovered
		cr:translate(0.5, 0.5)
		gears.shape.rounded_rect(cr, w - 1, h - 1, 6)
		cr:set_source(gears.color(ui.hover and C.accent or "#3a4252"))
		cr:set_line_width(1); cr:stroke()
	end
	local function redraw() view:emit_signal("widget::redraw_needed") end
	view:connect_signal("mouse::enter", function() ui.hover = true; redraw() end)
	view:connect_signal("mouse::leave", function() ui.hover, ui.mx, ui.my = false, nil, nil; redraw() end)
	view:connect_signal("mouse::move", function(_, x, y) ui.mx, ui.my = x, y end)
	view:connect_signal("button::press", function(_, x, y, button)
		if button == 3 then if M.client and M.client.valid then M.client:kill() end return end
		if button ~= 1 then return end
		ui.mx, ui.my = x, y
		if inside("close", x, y) then if M.client and M.client.valid then M.client:kill() end return end
		if inside("back", x, y) then ctl.seek_by(-10); return end
		if inside("fwd", x, y) then ctl.seek_by(10); return end
		local b = ui.hit.bar
		if b and inside("bar", x, y) then
			-- scrub: follow the pointer, seek on release
			local origin = mouse.coords().x - x
			local function frac(mx) return math.max(0, math.min(1, (mx - origin - b[1]) / math.max(1, b[3]))) end
			ui.scrub = frac(mouse.coords().x)
			mousegrabber.run(function(m)
				ui.scrub = frac(m.x)
				if m.buttons[1] then return true end
				ctl.seek_to(ui.scrub)
				ui.scrub = nil
				return false
			end, "sb_h_double_arrow")
			return
		end
		ctl.toggle()
	end)
	-- the background look: crop, and a new video's shape (the box follows)
	gears.timer({ timeout = 1, autostart = true, callback = function()
		local c = M.client
		if not (c and c.valid) then crop.hist, crop.settled, crop.settled_soon, crop.t, crop.b = {}, false, false, 0, 0; return end
		local ok, surf = pcall(gears.surface, c.content)
		if ok and surf then
			local sw, sh = gears.surface.get_size(surf)
			if sw > 0 and sh > 0 then pcall(measure, surf, sw, sh) end
			surf:finish()
		end
		local asp = video_aspect(c) * (1 - crop.t - crop.b)
		if M.aspect and math.abs(asp - M.aspect) > 0.01 then
			M.aspect = asp
			view:emit_signal("widget::layout_changed")
			if M.on_change then M.on_change(true) end
		end
	end })
	-- redraw while something's showing it
	local timer = gears.timer({ timeout = 1 / 30, callback = function()
		if not M.client then return end
		redraw()
	end })
	local slot = wibox.widget({ { view, halign = "center", widget = wibox.container.place }, top = 8, widget = wibox.container.margin })
	slot.visible = M.client ~= nil
	return {
		widget = slot,
		module = M,
		set_shown = function(on)
			if on and M.client then timer:again() else timer:stop() end
		end,
		refresh = function()
			slot.visible = M.client ~= nil
			view:emit_signal("widget::layout_changed")
		end,
	}
end
