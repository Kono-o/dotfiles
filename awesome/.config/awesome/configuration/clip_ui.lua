-- ── clipboard window (Mod4+X) ─────────────────────────────────────────────────
-- What you've copied (configuration/clipboard.lua), built like the app launcher: same size,
-- same place, same Gengar rail, same rows and animations.
--
--   / █search history…                               pinned 3   history 12
--   ───────────────━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━
--   [█ 󰆒 some copied text that is long and gets cut…                   5m █]
--   [░ ▒▒▒▒▒ image 1920×1080                                             1h ░]   ← images: 3 rows
--
-- Two panels share the list: history (purple, clips from the last 4 hours of this session)
-- and pinned (pink, kept for good). A pinned clip that's also recent shows in both.
--   type              search the panel        ⏎ / left-click paste · right-click copy
--   ↑↓ / ctrl+j k n   move                     tab / ← →         switch panel (slides)
--   swipe / ctrl+p    pin ↔ unpin             del / middle-click  delete
--   esc / Mod4+X      close
-- Whatever doesn't fit in its row (long or multi-line text, images) is shown in full in a
-- box under the window: the row under the mouse, else the selected one.
-- Copying (from here or anywhere) shows a small card at the top centre of the screen.
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local lgi = require("lgi")
local GLib, cairo = lgi.GLib, lgi.cairo
local comp = require("configuration.wibox_components")
local WC = require("configuration.window_colors")
local CU = require("configuration.color_util")
local snd = require("configuration.sound")
local clip = require("configuration.clipboard")
local tools = require("configuration.tools")
local launcher = require("configuration.launcher")
local swipe = require("configuration.swipe")
local C, fg, esc, FONT = comp.colors, comp.fg, comp.esc, comp.font
local H = comp.helpers
local lerp = H.lerp_hex
local base = wibox.widget.base

local M = {}
local function now() return GLib.get_monotonic_time() / 1e6 end
local function clamp01(x) return x < 0 and 0 or x > 1 and 1 or x end
local function ease(t) return t * t * (3 - 2 * t) end
local function ease_out(t) return 1 - (1 - t) ^ 3 end
local function out_back(t) local c = 1.9; t = t - 1; return 1 + (c + 1) * t * t * t + c * t * t end
local function chars(s)
	local t = {}
	for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do t[#t + 1] = ch end
	return t
end

-- ── geometry: the launcher's ──
local probe = wibox.widget({ font = FONT, text = string.rep("x", 20), widget = wibox.widget.textbox })
local PW, LH = probe:get_preferred_size(screen.primary)
local CHW = PW / 20
local ROW_H = LH + 2         -- one launcher row
local IMG_H = 3 * ROW_H      -- images are three rows tall
local BOX_W, BOX_H = launcher.window_size()
local mascot, show_mascot, hide_mascot = launcher.clipboard_mascot()
local RAIL_W = mascot:fit()
local CW = BOX_W - 28 - RAIL_W - 10 -- the list's width
local VIEW_H = BOX_H - 30 - 2 * LH  -- prompt + tabs (+10px air) above it
local CELLS = math.floor(CW / CHW)
local ICON_W = math.max(math.floor(LH * 0.95), math.ceil(2 * CHW))
-- what fits in a row's name, measured: row margins + the selected nudge, [░ + icon, text
-- margins, pin + age + ░], and the two quotes — so names are cut by us (closing quote kept)
local NAME_CELLS = math.floor((CW - 8 - 12 - 6 - ICON_W - 12 - 4) / CHW) - 2 - 3 - 2 - 2 + 2
local RULE = "#3a4252"
local HISTORY, PINNED, KILL = "#b9a6f2", "#ff9cd8", CU.KILL -- (history: a pastel purple)
local ACCENT = { hist = HISTORY, pin = PINNED }
local NAMES = { hist = "history", pin = "pinned" }
local SEL_IN, SEL_OUT, HOV_DUR = 0.16, 0.34, 0.12
local DECODE, SHIMMER_EVERY, SHIMMER_DUR = 0.22, 6, 1.2 -- (quiet: a short decode, a rare faint sweep)
local SLIDE_SEL, SLIDE_HOV = 12, 5
local SWITCH_DUR = 0.28
local POP = "#ffd36b"
local GLITCH = { "!", "<", ">", "/", "\\", "=", "+", "*", "^", "?", "#", "%", "&", "~", "░", "▒", "▓" }

-- per-panel tones, like a launcher app's (dim at rest, bright fill when selected)
local function pals(hex)
	local P = WC.palette(hex)
	local d = function(c, k) return lerp(c, "#000000", k) end
	return {
		r = { fill = d(P.rest.fill, 0.5), shade = d(P.rest.shade, 0.45), edge = d(P.rest.edge, 0.4),
			text = lerp(P.hover.edge, P.hover.text, 0.35), sub = d(P.rest.sub, 0.4) },
		h = P.hover, f = P.focus,
	}
end
local PAL = { hist = pals(HISTORY), pin = pals(PINNED) }
local function mixp(a, b, t)
	if t <= 0 then return a elseif t >= 1 then return b end
	local o = {}
	for k, v in pairs(a) do o[k] = lerp(v, b[k], t) end
	return o
end

local state = { q = "", qt = {}, col = "hist", sel = { hist = 1, pin = 1 }, top = { hist = 1, pin = 1 },
	lists = { hist = {}, pin = {} } }
local rows = { hist = setmetatable({}, { __mode = "k" }), pin = setmetatable({}, { __mode = "k" }) }
local kick, switch, viewport, render
local cursor_on = true

-- ── text helpers ──
local function compact(text)
	return (text:gsub("\226\128\168", " "):gsub("\226\128\169", " ")
		:gsub("[%z\1-\31\127]+", " "):gsub("%s+", " "):match("^%s*(.-)%s*$"))
end
-- ── colours: a clip that is just a colour (any common notation) gets painted in it ──
--   #rgb #rgba #rrggbb #rrggbbaa 0xrrggbb · rgb()/rgba() (0–255 or %) · hsl()/hsla() · hsv()/hsb()
--   cmyk() · "0.91, 0.67, 0.54" (floats 0–1) · "232, 171, 138" (three 0–255 numbers)
local function hexc(r, g, b)
	local function c(v) return math.max(0, math.min(255, math.floor(v + 0.5))) end
	return string.format("#%02x%02x%02x", c(r), c(g), c(b))
end
local function hsl_hex(h, s, l)
	h = (h % 360) / 360
	local function f(n)
		local k = (n + h * 12) % 12
		return l - s * math.min(l, 1 - l) * math.max(-1, math.min(k - 3, 9 - k, 1))
	end
	return hexc(f(0) * 255, f(8) * 255, f(4) * 255)
end
local function hsv_hex(h, s, v)
	local function f(n) local k = (n + h / 60) % 6; return v - v * s * math.max(0, math.min(k, 4 - k, 1)) end
	return hexc(f(5) * 255, f(3) * 255, f(1) * 255)
end
local function nums(body)
	local out, pc = {}, {}
	for n, p in body:gmatch("(%-?%d*%.?%d+)%s*(%%?)") do out[#out + 1] = tonumber(n); pc[#pc + 1] = p == "%" end
	return out, pc
end
local function color_of(it)
	if it._col ~= nil then return it._col or nil end
	it._col = false
	if it.kind ~= "text" or it.secret or #it.text > 64 then return nil end
	local t = it.text:lower():match("^%s*(.-)%s*;?%s*$")
	local col
	local hx = t:match("^#(%x+)$") or t:match("^0x(%x+)$")
	if hx and (#hx == 3 or #hx == 4) and t:sub(1, 1) == "#" then
		col = "#" .. hx:sub(1, 1):rep(2) .. hx:sub(2, 2):rep(2) .. hx:sub(3, 3):rep(2)
	elseif hx and (#hx == 6 or #hx == 8) then
		col = "#" .. hx:sub(1, 6)
	else
		local fn, body = t:match("^(%a+)%s*%((.-)%)$")
		local v, pc = nums(body or t)
		if fn == "rgb" or fn == "rgba" then
			if #v >= 3 then
				local function ch(i) return pc[i] and v[i] * 2.55 or v[i] end
				if ch(1) <= 255 and ch(2) <= 255 and ch(3) <= 255 then col = hexc(ch(1), ch(2), ch(3)) end
			end
		elseif fn == "hsl" or fn == "hsla" then
			if #v >= 3 and v[2] <= 100 and v[3] <= 100 then col = hsl_hex(v[1], v[2] / 100, v[3] / 100) end
		elseif fn == "hsv" or fn == "hsb" then
			if #v >= 3 and v[2] <= 100 and v[3] <= 100 then col = hsv_hex(v[1] % 360, v[2] / 100, v[3] / 100) end
		elseif fn == "cmyk" then
			if #v == 4 then
				local k = v[4] / 100
				col = hexc(255 * (1 - v[1] / 100) * (1 - k), 255 * (1 - v[2] / 100) * (1 - k), 255 * (1 - v[3] / 100) * (1 - k))
			end
		elseif not fn and t:match("^[%d%.%s,]+$") and #v == 3 then
			local _, commas = t:gsub(",", "")
			if commas == 2 then
				if t:find("%.") and v[1] <= 1 and v[2] <= 1 and v[3] <= 1 then col = hexc(v[1] * 255, v[2] * 255, v[3] * 255)
				elseif not t:find("%.") and v[1] <= 255 and v[2] <= 255 and v[3] <= 255 then col = hexc(v[1], v[2], v[3]) end
			end
		end
	end
	it._col = col or false
	return col
end
M.color_of = color_of
local function readable(hex) -- a text colour that reads on top of hex
	local r, g, b = tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16), tonumber(hex:sub(6, 7), 16)
	return (0.299 * r + 0.587 * g + 0.114 * b) > 150 and "#000000" or "#ffffff"
end

local MASK = "••••••••••••"
-- streamer mode: every text entry is shown like a secret (and can't be revealed), images hide
local STM = require("configuration.streamer")
local function sec(it) return it.secret or (STM.on and it.kind ~= "image" and "streamer mode") or nil end
local function label(it)
	if it.kind == "image" then return "image " .. math.floor(it.w or 0) .. "×" .. math.floor(it.h or 0) end
	if sec(it) then it._long = true; return MASK end
	if not it._label then
		local cs = chars(compact(it.text))
		it._long = #cs > NAME_CELLS or it.text:find("\n%s*%S") ~= nil
		it._label = table.concat(cs, "", 1, math.min(#cs, NAME_CELLS + 1)) -- (cut per row in paint_row)
	end
	return it._label
end
-- doesn't fit in its row: gets the box underneath
local function long(it)
	if it.kind == "image" then return true end
	label(it)
	return it._long
end
local function ago(t)
	local d = os.time() - (t or 0)
	if d < 60 then return "now" elseif d < 3600 then return math.floor(d / 60) .. "m"
	elseif d < 86400 then return math.floor(d / 3600) .. "h" else return math.floor(d / 86400) .. "d" end
end
local function cutc(s, n)
	local cs = chars(s)
	if #cs <= n then return s end
	return table.concat(cs, "", 1, math.max(1, n - 1)) .. "…"
end
local function len_age(it) return #ago(it.t) end
local function source(it) return it.src ~= "" and compact(it.src):lower() or nil end

-- ── images ──
local images = setmetatable({}, { __mode = "k" })
local function image(it)
	if images[it] == nil then
		local ok, img = pcall(gears.surface.load_silently, it.path, false)
		images[it] = ok and img or false
	end
	return images[it] or nil
end
-- img scaled to fit inside w×h (small ones up to 2×), in a square-cornered 1 px border
local function fitted(img, w, h, border)
	local iw, ih = gears.surface.get_size(img)
	if iw <= 0 or ih <= 0 then return nil end
	local k = math.min((w - 2) / iw, (h - 2) / ih, 2)
	local ow, oh = math.max(3, math.floor(iw * k) + 2), math.max(3, math.floor(ih * k) + 2)
	local out = cairo.ImageSurface.create(cairo.Format.ARGB32, ow, oh)
	local cr = cairo.Context.create(out)
	-- a checkerboard behind the picture (greyed purple / dark purple) shows its transparent parts
	local CHECK = 6
	cr:set_source(gears.color("#1b1820")); cr:paint()
	cr:set_source(gears.color("#2b2733"))
	for y = 0, oh, CHECK do
		for x = (y // CHECK) % 2 * CHECK, ow, CHECK * 2 do cr:rectangle(x, y, CHECK, CHECK) end
	end
	cr:fill()
	cr:save()
	cr:translate(1, 1)
	cr:scale((ow - 2) / iw, (oh - 2) / ih)
	cr:set_source_surface(img, 0, 0)
	cr:get_source():set_filter(k < 1 and cairo.Filter.GOOD or cairo.Filter.NEAREST)
	cr:paint()
	cr:restore()
	cr:set_source(gears.color(border or C.muted))
	cr:set_line_width(1)
	cr:rectangle(0.5, 0.5, ow - 1, oh - 1)
	cr:stroke()
	return out
end
local THUMB_H = IMG_H - 4
local THUMB_W = math.floor(THUMB_H * 1.3)
local thumbs = { hist = setmetatable({}, { __mode = "k" }), pin = setmetatable({}, { __mode = "k" }) }
local function thumb(it, key)
	if STM.on then return nil end
	local cache = thumbs[key or "hist"]
	if cache[it] == nil then
		local img = image(it)
		cache[it] = img and fitted(img, THUMB_W, THUMB_H, key == "pin" and PINNED or HISTORY) or false
	end
	return cache[it] or nil
end
local app_icons = {}
local function app_icon(it)
	local src = source(it)
	if not src then return nil end
	if app_icons[src] == nil then
		local ok, s = pcall(launcher.icon_surface, src)
		app_icons[src] = ok and s or false
	end
	return app_icons[src] or nil
end

-- name markup: decode (letters resolve out of glitch, just selected), band (a light sweep),
-- query matches bright
local function lit(cs, hits, base_col, hi, decode, band, band_col, glitch_col)
	local out = {}
	local bp = band and (band * (#cs + 8) - 4)
	local front = decode and decode * (math.min(#cs, 40) + 4)
	for i, ch in ipairs(cs) do
		local m = hits[i]
		local col = m and hi or base_col
		local glyph = ch
		if front and i > front and i <= front + 3 and ch ~= " " then -- only a few letters scramble, dimly
			glyph, col = GLITCH[math.random(#GLITCH)], lerp(col, glitch_col, 0.6)
		elseif front and i > front then col = lerp(col, glitch_col, 0.55)
		elseif bp then -- the sweep: narrow and faint
			local dist = math.abs(i - bp)
			if dist < 2.5 then col = lerp(col, band_col, (1 - dist / 2.5) * 0.16) end
		end
		out[#out + 1] = m and ("<b>" .. fg(col, esc(glyph)) .. "</b>") or fg(col, esc(glyph))
	end
	return table.concat(out)
end
local function hits_of(cs)
	local hits = {}
	if state.q == "" then return hits end
	local text = table.concat(cs):lower()
	local q = state.q:lower()
	local i = text:find(q, 1, true)
	if not i then return hits end
	-- byte range → character positions
	local byte = 0
	for k, ch in ipairs(cs) do
		local b = byte + 1
		byte = byte + #ch
		if b >= i and b < i + #q then hits[k] = true end
	end
	return hits
end

-- ── a row (launcher style): [░ icon name …                       age ░] ──
local function tb()
	return wibox.widget({ font = FONT, valign = "center", ellipsize = "none", forced_height = LH,
		widget = wibox.widget.textbox })
end
local function line()
	local t = tb()
	t.ellipsize, t.wrap = "end", "char"
	return t
end
local function new_row(it, key)
	local r = { it = it, key = key, sv = 0, st = 0, hv = 0, ht = 0, k = 1, x = 0, op = 1 }
	r.lb, r.rb, r.age, r.name, r.sub = tb(), tb(), tb(), line(), line()
	r.h = it.kind == "image" and IMG_H or ROW_H
	local icon
	if it.kind == "image" then
		r.icon = wibox.widget({ resize = false, image = thumb(it, key), widget = wibox.widget.imagebox })
		icon = { r.icon, forced_width = THUMB_W, forced_height = THUMB_H, valign = "center", halign = "center",
			widget = wibox.container.place }
	elseif app_icon(it) and not color_of(it) then -- (a colour shows its own square instead)
		local size = math.floor(LH * 0.95)
		r.icon = wibox.widget({ resize = true, image = app_icon(it), forced_width = size, forced_height = size,
			widget = wibox.widget.imagebox })
		icon = { r.icon, forced_width = ICON_W, valign = "center", halign = "center", widget = wibox.container.place }
	else
		-- a glyph: Nerd Font icons are drawn wider than a cell, so give them room
		r.glyph = tb()
		r.glyph.align, r.glyph.forced_width = "center", ICON_W
		icon = r.glyph
	end
	local text = it.kind == "image"
		and { { r.name, r.sub, layout = wibox.layout.fixed.vertical }, valign = "center", halign = "left",
			content_fill_horizontal = true, widget = wibox.container.place }
		or r.name
	r.marg = wibox.widget({
		{
			{ r.lb, icon, spacing = 6, layout = wibox.layout.fixed.horizontal },
			{ text, left = 6, right = 6, widget = wibox.container.margin },
			{ r.age, r.rb, spacing = 4, layout = wibox.layout.fixed.horizontal },
			expand = "inside",
			layout = wibox.layout.align.horizontal,
		},
		left = 4, right = 4, top = 1, bottom = 1, widget = wibox.container.margin,
	})
	r.box = wibox.widget({ r.marg, forced_height = r.h, widget = wibox.container.background })
	r.sw = swipe.row(r.box, function()
		if it.pinned then return PINNED, "󰐃 unpin", "release to unpin" end
		return HISTORY, "󰐃 pin", "release to pin"
	end)
	-- the slot: grows / collapses (height) and lets the row slide (x) inside the viewport
	r.wrap = base.make_widget()
	function r.wrap:fit(_, width) return width, r.height or r.h end
	function r.wrap:layout(_, width)
		return { base.place_widget_at(r.sw.widget, r.offset or 0, 0, width, r.h) }
	end
	function r.wrap:before_draw_children(_, cr, width, height)
		cr:rectangle(0, 0, width, math.min(height, r.h)); cr:clip()
	end
	r.box:connect_signal("mouse::enter", function() r.ht = 1; state.hover = r; kick() end)
	r.box:connect_signal("mouse::leave", function()
		r.ht = 0
		if state.hover == r then state.hover = nil end
		kick()
	end)
	local function on_row()
		if r.gone or key ~= state.col or not state.opening or state.slide then return false end
		for _, hit in ipairs(mouse.current_widget_geometries or {}) do
			if hit.widget == r.wrap then return true end
		end
		return false
	end
	local function action(fn) return function() if on_row() then fn() end end end
	r.sw.attach(r.box, {
		enabled = on_row,
		width = function() return CW end,
		click = function() if on_row() then M.choose(it, key) end end,
		release = function() if state.opening and key == state.col then M.toggle_pin(it, key) end end,
	})
	r.box:buttons(gears.table.join(
		awful.button({}, 2, action(function() M.delete(it, key) end)),
		awful.button({}, 3, action(function() M.choose(it, key, true) end)),
		awful.button({}, 4, function() M.move(-1) end),
		awful.button({}, 5, function() M.move(1) end)))
	rows[key][it] = r
	return r
end
local function row_of(it, key) return rows[key][it] or new_row(it, key) end

-- ── the window: Gengar's rail │ prompt, rule, list ──
local prompt = line()
prompt.ellipsize = "start"
local wipe_btn = tb()
wipe_btn.forced_width = math.ceil(3 * CHW)
wipe_btn.align = "right"
local wipe_hot = false
local open_menu -- forward
wipe_btn:connect_signal("mouse::enter", function() wipe_hot = true; render() end)
wipe_btn:connect_signal("mouse::leave", function() wipe_hot = false; render() end)
wipe_btn:buttons(awful.button({}, 1, nil, function() open_menu() end))
local prompt_line = prompt -- (the wipe menu: ctrl+delete)
-- the title line: [▓] icon clip ──────── 32 max
local title_line = wibox.widget({ font = FONT, valign = "center", ellipsize = "end", forced_height = LH, widget = wibox.widget.textbox })
do
	local col = HISTORY
	local edge = lerp(col, "#000000", 0.4)
	local right = "history"
	local left = comp.ic("\u{f0ea}", col) .. "  " .. fg(C.bright, "<b>clip</b>") .. " "
	title_line:set_markup(left .. fg(RULE, string.rep("─", math.max(2, CELLS - (2 + 2 + 4 + 1 + 1 + #right) - 1)))
		.. " " .. fg(C.muted, right))
end
-- the panel tabs: tiles like the network card's [░ disconnect ░] buttons — a dark fill of
-- the panel's colour, ░▒▓ shading and full colour as it lights up, an underline when active;
-- a rule runs on to the right, glowing in the active panel's colour
local TAB_ICON = { hist = "\u{f02da}", pin = "\u{f0403}" }
local tabs = {}
local function tab_tile(key)
	local t = { key = key, level = 0, hover = 0, on = 0, cur = ACCENT[key], anim = { _fps = 60 } }
	t.tb = wibox.widget({ font = FONT, align = "center", valign = "center", forced_height = LH,
		widget = wibox.widget.textbox })
	t.w = wibox.widget({ t.tb, widget = wibox.container.background })
	local col = ACCENT[key]
	-- (history stays soft and grey-lavender; pinned may glow)
	local rich, hot = CU.rich(col), CU.hot(col)
	if key == "hist" then rich, hot = lerp("#bfa8ff", "#000000", 0.12), "#bfa8ff" end
	function t.paint(on)
		t.on = on or t.on or 0
		local p = math.max(t.on, t.hover * 0.55)
		t.level = p
		local cur = lerp(rich, hot, p)
		t.cur = cur
		t.w.bg = lerp(C.bg, cur, CU.FILL_REST + (CU.FILL_HOVER - CU.FILL_REST) * p)
		-- [▒ icon name n ▒] — the wifi card's tile buttons
		local sh = ({ "░", "▒", "▓" })[math.min(3, 1 + math.floor(p * 2.999))]
		local sc = lerp(lerp(rich, "#000000", CU.SHADE_DIM), hot, p)
		local bc = lerp(lerp(rich, "#000000", CU.BRACKET_DIM), hot, p)
		local text = lerp(lerp(rich, "#000000", 0.25), cur, p)
		t.tb:set_markup(fg(bc, "<b>[</b>") .. fg(sc, sh) .. " " .. comp.ic(TAB_ICON[key], text) .. " "
			.. fg(text, "<b>" .. NAMES[key] .. "</b>")
			.. " " .. fg(sc, sh) .. fg(bc, "<b>]</b>"))
		t.w:emit_signal("widget::redraw_needed")
	end
	t.w:set_bgimage(function(_, cr, width, height)
		if t.on < 0.02 or width <= 4 then return end
		cr:set_source(gears.color(string.format("%s%02x", t.cur, math.floor(160 * t.on + 0.5))))
		cr:rectangle(2, height - 1, width - 4, 1)
		cr:fill()
	end)
	t.w:connect_signal("mouse::enter", function()
		comp.animate(t.anim, t.hover, 1, 0.16, function(v) t.hover = v; t.paint() end)
		local wb = mouse.current_wibox
		if wb then t.cw, t.oc = wb, wb.cursor; wb.cursor = "hand2" end
	end)
	t.w:connect_signal("mouse::leave", function()
		comp.animate(t.anim, t.hover, 0, 0.22, function(v) t.hover = v; t.paint() end)
		if t.cw then t.cw.cursor = t.oc or "left_ptr" end
	end)
	t.w:buttons(awful.button({}, 1, nil, function() switch(key) end))
	tabs[key] = t
	return t.w
end
local rule_line = base.make_widget()
function rule_line:fit(_, w) return w, LH end
function rule_line:draw(_, cr, w, h)
	if w < 16 then return end -- (only a stub left beside the tabs: no rule)
	local col = lerp(PINNED, HISTORY, self.pos or 1)
	local pat = cairo.Pattern.create_linear(0, 0, w, 0)
	local r1, g1, b1 = gears.color.parse_color(lerp(RULE, col, 0.7))
	local r2, g2, b2 = gears.color.parse_color(RULE)
	pat:add_color_stop_rgb(0, r1, g1, b1)
	pat:add_color_stop_rgb(1, r2, g2, b2)
	cr:set_source(pat)
	cr:rectangle(0, math.floor(h / 2), w, 1)
	cr:fill()
end
-- the two tabs split the row evenly, labels centred (symmetric)
local rule = wibox.widget({ tab_tile("hist"), tab_tile("pin"), spacing = 6, layout = wibox.layout.flex.horizontal })
local lists = { hist = wibox.layout.fixed.vertical(), pin = wibox.layout.fixed.vertical() }
local empties = { hist = line(), pin = line() }
local panels = {}
for _, key in ipairs({ "hist", "pin" }) do
	empties[key].valign = "top"
	panels[key] = wibox.widget({ lists[key], { empties[key], valign = "top", widget = wibox.container.place },
		layout = wibox.layout.stack })
end
-- the wipe menu: rows like the list's, red; ⏎ arms a row, ⏎ again wipes
local WIPES = {
	{ kind = "history", name = "history" },
	{ kind = "hour", name = "older than 1h" },
	{ kind = "secrets", name = "secrets" },
	{ kind = "pinned", name = "unpin all" },
	{ kind = "all", name = "everything" },
	{ name = "cancel" },
}
local menu_rows = wibox.layout.fixed.vertical()
for i, wdef in ipairs(WIPES) do
	local left, right = line(), tb()
	right.align, right.forced_width = "right", math.ceil(11 * CHW)
	local m = wibox.widget({ { nil, left, right, expand = "inside", layout = wibox.layout.align.horizontal },
		left = 4, right = 4, top = 1, bottom = 1, widget = wibox.container.margin })
	local bgw = wibox.widget({ m, forced_height = ROW_H, widget = wibox.container.background })
	wdef.left, wdef.right, wdef.bg, wdef.m, wdef.v = left, right, bgw, m, 0
	bgw:connect_signal("mouse::enter", function()
		if state.menu and state.menu.sel ~= i then state.menu.sel, state.menu.armed = i, nil; render(); kick() end
	end)
	bgw:buttons(awful.button({}, 1, nil, function() if state.menu then state.menu.sel = i; M.menu_enter() end end))
	menu_rows:add(bgw)
end
panels.menu = wibox.widget({ menu_rows, valign = "top", widget = wibox.container.place })
-- both panels live side by side; switching slides one out and the other in
viewport = base.make_widget()
function viewport:fit(_, width) return width, VIEW_H end
function viewport:layout(_, width, height)
	local sl = state.slide
	if sl then
		local p = ease_out(clamp01(sl.p or 0))
		local dir = sl.dir or (sl.to == "hist" and 1 or -1) -- history sits to the right of pinned
		return {
			base.place_widget_at(panels[sl.from], math.floor(-dir * p * width), 0, width, height),
			base.place_widget_at(panels[sl.to], math.floor(dir * (1 - p) * width), 0, width, height),
		}
	end
	return { base.place_widget_at(panels[state.menu and "menu" or state.col], 0, 0, width, height) }
end
function viewport:before_draw_children(_, cr, width, height) cr:rectangle(0, 0, width, height); cr:clip() end

local body = wibox.widget({
	mascot,
	{ prompt_line, { rule, top = 2, bottom = 8, widget = wibox.container.margin }, viewport, forced_width = CW, layout = wibox.layout.fixed.vertical },
	spacing = 10, layout = wibox.layout.fixed.horizontal,
})
local box = wibox({ type = "dialog", ontop = true, visible = false, bg = C.bg, width = BOX_W, height = BOX_H,
	shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 6) end })
box:setup({ body, left = 14, right = 14, top = 10, bottom = 10, widget = wibox.container.margin })
local backdrop = wibox({ type = "dock", ontop = true, visible = false, bg = "#00000055" })
backdrop:buttons(gears.table.join(
	awful.button({}, 1, function() M.close() end),
	awful.button({}, 3, function() M.close() end),
	awful.button({}, 4, function() M.move(-1) end),
	awful.button({}, 5, function() M.move(1) end)))

-- ── the box underneath: the full clip ──
local peek_mark, peek_meta = tb(), tb()
local peek_body = wibox.widget({ font = FONT, valign = "top", wrap = "word_char", ellipsize = "end",
	widget = wibox.widget.textbox })
local PEEK_LINES = 16
local PEEK_IMG_W, PEEK_IMG_H = BOX_W - 28, 300
local peek_img = wibox.widget({ resize = false, widget = wibox.widget.imagebox })
local peek_sep = wibox.widget({ orientation = "horizontal", thickness = 1, forced_height = LH, color = C.faint,
	widget = wibox.widget.separator })
local peek_content = wibox.widget({
	{ peek_mark, { peek_sep, left = 8, right = 8, widget = wibox.container.margin }, peek_meta,
		expand = "inside", layout = wibox.layout.align.horizontal },
	{ wibox.container.constraint(peek_body, "max", nil, LH * PEEK_LINES),
		{ peek_img, halign = "center", widget = wibox.container.place },
		layout = wibox.layout.fixed.vertical },
	spacing = 6, layout = wibox.layout.fixed.vertical,
})
local peek = wibox({ type = "utility", ontop = true, visible = false, bg = C.bg, width = BOX_W, height = 10,
	shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 6) end })
peek:setup({ peek_content, left = 14, right = 14, top = 10, bottom = 10, widget = wibox.container.margin })
peek:buttons(gears.table.join(awful.button({}, 4, function() M.move(-1) end), awful.button({}, 5, function() M.move(1) end)))
local PK = { it = nil, t = 0, show = 0 } -- what's shown; when it changed; visibility 0..1
local function fill_peek(it, key)
	local col = ACCENT[key]
	local src = source(it)
	local meta = {}
	if it.kind == "image" then
		peek_mark:set_markup(comp.ic("\u{f03e}", col)
			.. "  " .. fg(C.bright, "<b>" .. esc(label(it)) .. "</b>"))
		peek_body.visible = false
		local img = not STM.on and image(it) or nil
		local w, h = 0, 0
		if img then w, h = gears.surface.get_size(img) end
		if w > 0 and h > 0 then
			it._peek = it._peek or {}
			it._peek[key] = it._peek[key] or fitted(img, math.min(PEEK_IMG_W, w + 2), math.min(PEEK_IMG_H, h + 2), col)
			peek_img.image = it._peek[key]
		else
			peek_img.image = nil
		end
		peek_img.visible = true
	else
		local text = it.text:gsub("\t", "    "):gsub("\r\n?", "\n")
		local n_lines = select(2, text:gsub("\n", "")) + 1
		local n_chars = utf8.len(it.text) or #it.text
		local ccol = color_of(it)
		peek_mark:set_markup(comp.ic(ccol and "\u{f53f}" or "\u{f15c}", ccol or col)
			.. "  " .. fg(C.bright, "<b>" .. (sec(it) and "secret" or ccol and "colour" or "text") .. "</b>"))
		if ccol then meta[#meta + 1] = fg(ccol, ccol) end
		meta[#meta + 1] = n_chars .. " chars"
		if n_lines > 1 then meta[#meta + 1] = n_lines .. " lines" end
		local cs = chars(text:sub(1, 6000))
		local shown = table.concat(cs, "", 1, math.min(#cs, 3000))
		if sec(it) and (state.reveal ~= it or STM.on) then
			meta[#meta + 1] = fg(C.yellow, esc(sec(it)))
			local left = it.secret and not it.pinned and math.max(0, 90 - (os.time() - (it.t or 0))) or nil
			peek_body:set_markup(fg(C.yellow, "\u{f033e} ") .. fg(C.text, string.rep("•", math.min(n_chars, 40)))
				.. "\n" .. fg(C.muted, "hidden · ") .. (STM.on and fg(C.muted, STM.locked and "recording" or "streamer mode")
					or fg(C.text, "ctrl+r") .. fg(C.muted, " to reveal"))
				.. (left and (fg(C.muted, " · leaves history in ") .. fg(C.yellow, left .. "s")) or "")
				.. "\n" .. fg(C.empty, "kept in memory only, never written to disk"))
		else
			local ccol2 = color_of(it)
			peek_body:set_markup((ccol2 and ("<span background='" .. ccol2 .. "'>" .. string.rep(" ", 12) .. "</span>  ") or "")
				.. fg(C.text, '"' .. esc(shown) .. '"'))
		end
		peek_body.visible = true
		peek_img.visible, peek_img.image = false, nil
	end
	if src then meta[#meta + 1] = src end
	meta[#meta + 1] = ago(it.t)
	if it.pinned then meta[#meta + 1] = fg(PINNED, "pinned") end
	peek_meta:set_markup(fg(C.grey, table.concat(meta, fg(C.faint, " · "))))
	local _, h = base.fit_widget(base.no_parent_I_know_what_I_am_doing, { dpi = box.screen.dpi }, peek_content,
		BOX_W - 28, 2000)
	local s = box.screen
	local room = s.geometry.y + s.geometry.height - (box.y + box.height + 8) - 10
	peek.height = math.max(LH + 20, math.min(math.ceil(h) + 20, room))
end
local function peek_target()
	if not state.opening or state.closing or state.menu then return nil end
	local h = state.hover
	if h and not h.gone and h.key == state.col and not state.slide then return h.it, h.key end
	local it = state.lists[state.col][state.sel[state.col]]
	local r = it and rows[state.col][it]
	if it and r and not r.gone and long(it) then return it, state.col end
	return nil
end
-- returns true while it's animating
local function update_peek(t)
	local it, key = peek_target()
	if it ~= PK.it or key ~= PK.key then
		PK.it, PK.key, PK.t = it, key, t
		if it then fill_peek(it, key) end
	end
	local target = it and 1 or 0
	local moving = false
	if PK.show ~= target then
		PK.show = target > PK.show and math.min(1, PK.show + (t - (PK.last or t)) / 0.16)
			or math.max(0, PK.show - (t - (PK.last or t)) / 0.12)
		moving = true
	end
	PK.last = t
	local swap = clamp01((t - PK.t) / 0.14) -- content changed: a quick settle
	if swap < 1 then moving = true end
	if PK.show <= 0 then
		peek.visible = false
	else
		local e = ease_out(PK.show)
		peek.screen = box.screen
		peek.x = box.x
		peek.y = box.y + box.height + 8 - math.floor((1 - e) * 10 + (1 - ease_out(swap)) * 4)
		peek.opacity = e * (0.55 + 0.45 * swap)
		peek.visible = true
	end
	return moving
end

-- ── lists ──
local function matches(it, q)
	if q == "" then return true end
	local hay = it._hay
	if STM.on and it.kind ~= "image" then hay = "secret" -- (searching can't probe hidden text)
	elseif not hay then
		hay = (it.secret and ("secret " .. it.secret) or it.kind == "text" and it.text
			or label(it) .. " image " .. (it.src or "")):lower()
		it._hay = hay
	end
	if hay:find(q, 1, true) then return true end
	local k = 1 -- in order, not necessarily together
	for c = 1, #hay do if hay:sub(c, c) == q:sub(k, k) then k = k + 1; if k > #q then return true end end end
	return false
end
local function rebuild()
	local q = state.q:lower()
	local L = { hist = {}, pin = {} }
	for _, it in ipairs(clip.items) do
		if matches(it, q) then
			for _, key in ipairs({ "hist", "pin" }) do
				local r = rows[key][it]
				local belongs = (key == "hist" and not it.archived) or (key == "pin" and it.pinned)
				if belongs and not (r and r.gone) then L[key][#L[key] + 1] = it end
			end
		end
	end
	for key, group in pairs(rows) do -- rows still flying out keep their place until they're gone
		local list = L[key]
		for it, r in pairs(group) do
			if r.gone then table.insert(list, math.min(#list + 1, r.at or 1), it) end
		end
	end
	state.lists = L
	for _, key in ipairs({ "hist", "pin" }) do
		state.sel[key] = math.max(1, math.min(state.sel[key], math.max(1, #L[key])))
	end
end
-- rows on screen: from the top, as many as fit (images take three)
local shown = {}
local function layout_list(key)
	local L = state.lists[key]
	local sel = state.sel[key]
	if state.top[key] > sel then state.top[key] = sel end
	local function fits(from)
		local h = 0
		for i = from, #L do
			h = h + row_of(L[i], key).h
			if h > VIEW_H then return i - 1 end
		end
		return #L
	end
	while fits(state.top[key]) < sel and state.top[key] < sel do state.top[key] = state.top[key] + 1 end
	local last = fits(state.top[key])
	local kids = {}
	for i = state.top[key], math.max(state.top[key], last + 1) do
		if L[i] then kids[#kids + 1] = row_of(L[i], key).wrap end
	end
	local previous = shown[key] or {}
	local changed = #previous ~= #kids
	for i, kid in ipairs(kids) do if previous[i] ~= kid then changed = true; break end end
	if changed then lists[key]:set_children(kids); shown[key] = kids end
	return last + 1
end

-- ── drawing ──
-- where the panel indicator sits: 0 = pinned (left), 1 = history (right)
local function side()
	local sl = state.slide
	local to = state.col == "hist" and 1 or 0
	if not sl then return to end
	return (1 - to) + (to - (1 - to)) * ease_out(clamp01(sl.p or 0))
end
local function prompt_markup(t, pos)
	local col = lerp(PINNED, HISTORY, pos)
	local caret = cursor_on and fg(col, "█") or " "
	local live = false
	if state.q == "" then
		-- the placeholder names the panel; on a switch it decodes into the new name
		local cs = chars("search " .. NAMES[state.col] .. "…")
		local a = clamp01((t - (state.ph_t or 0)) / 0.3)
		local front = a * (#cs + 2)
		local out = {}
		local dim = lerp(C.faint, col, 0.45)
		for i, ch in ipairs(cs) do
			if a < 1 and i > front then out[#out + 1] = fg(lerp(C.bg, dim, 0.35), esc(ch))
			else out[#out + 1] = fg(dim, esc(ch)) end
		end
		-- the caret sits on the placeholder's "s" (a blinking block with the letter in it)
		if cursor_on then out[1] = "<span background='" .. col .. "' foreground='" .. C.bg .. "'>" .. esc(cs[1]) .. "</span>" end
		return comp.ic("\u{f0ea}", col) .. "  " .. table.concat(out), a < 1
	end
	local out = {}
	for i, ch in ipairs(chars(state.q)) do
		local age = t - (state.qt[i] or 0)
		local c = C.bright
		if age < 0.35 then live = true; c = lerp(POP, C.bright, ease(clamp01(age / 0.35))) end
		out[#out + 1] = fg(c, "<b>" .. esc(ch) .. "</b>")
	end
	return comp.ic("\u{f0ea}", col) .. "  " .. table.concat(out) .. caret, live
end
-- the rule under the prompt doubles as the panel switch: pinned on the left half, history on
-- the right; the active half is lit, and the light slides across when you switch
local SHADES = { "░", "▒", "▓", "█" }
local ICONS = { url = "\u{f0337}", lines = "\u{f0219}", text = "\u{f0192}" }
local function paint_row(r, key, idx, t)
	local it = r.it
	local P = PAL[key]
	local selected = state.col == key and idx == state.sel[key] and not r.gone and not state.closing
	local st = selected and 1 or 0
	if st == 1 and r.st ~= 1 then
		-- (a selection that lands there because of typing doesn't play the decode)
		r.selt = (t - (state.typed or 0) < 0.15) and t - DECODE or t
	end
	if st == 0 then r.selt = nil end
	r.st = st
	local moving = false
	local sv, hv = ease(r.sv), ease(r.hv)
	local p = mixp(mixp(P.r, P.h, hv), P.f, sv)
	-- flashes: gold (new copy), white (chosen), red (deleted), pink / purple (pinned / unpinned)
	local fill = p.fill
	local fl = r.flash and (t - r.flash.t) / r.flash.d
	if fl and fl < 1 then
		fill = lerp(fill, r.flash.col, math.sin(clamp01(fl) * math.pi) ^ 0.6 * r.flash.k)
		moving = true
	end
	local ccol = color_of(it)
	if ccol then -- a colour: the row is washed in it (more when hovered / selected)
		fill = lerp(fill, lerp(C.bg, ccol, 0.5), 0.45 + 0.2 * hv + 0.3 * sv)
	end
	r.box.bg = fill
	local lvl = sv + hv * 0.45 * (1 - sv)
	local sh = SHADES[lvl < 0.2 and 1 or lvl < 0.5 and 2 or lvl < 0.85 and 3 or 4]
	r.lb:set_markup(fg(p.edge, "<b>[</b>") .. fg(p.shade, sh))
	r.rb:set_markup(fg(p.shade, sh) .. fg(p.edge, "<b>]</b>"))
	local cs = chars(it.kind == "image" and label(it):sub(7) or label(it))
	local decode, band
	if r.selt then -- (selected: a short, quiet decode, then now and then a faint sweep)
		local a = t - r.selt
		if a < DECODE then decode = a / DECODE; moving = true
		else
			local ph = (a - DECODE) % SHIMMER_EVERY
			if a - DECODE < SHIMMER_DUR or ph < SHIMMER_DUR then
				band = ((a - DECODE) < SHIMMER_DUR and (a - DECODE) or ph) / SHIMMER_DUR
				moving = true
			end
		end
	end
	local hi = lerp(C.bright, p.text, sv)
	if it.kind ~= "image" and not sec(it) then
		local room = NAME_CELLS - (it.pinned and 2 or 0) - (len_age(it) - 3)
		if #cs > room then cs = { table.unpack(cs, 1, room - 1) }; cs[#cs + 1] = "…" end
	end
	local name = "<b>" .. lit(cs, sec(it) and {} or hits_of(cs), p.text, hi, decode, band, "#ffffff", P.f.shade) .. "</b>"
	if it.kind ~= "image" then
		local q = fg(p.sub, '"')
		name = q .. name .. q
		if sec(it) then
			name = fg(lerp(C.yellow, p.text, sv), "\u{f033e} ") .. name .. fg(p.sub, " " .. esc(sec(it)))
		end
	end
	if it.pinned then name = fg(lerp(PINNED, p.text, sv * 0.6), "\u{f0403} ") .. name end -- (pinned: the pin leads)
	r.name:set_markup(name)
	if it.kind == "image" then
		-- (cut by us, so nothing is clipped mid-glyph)
		local room = math.floor((CW - 8 - 6 - THUMB_W - 12 - 4) / CHW) - 2 - 2 - len_age(it) - 1
		r.sub:set_markup(fg(p.sub, esc(cutc(source(it) or "image", room))))
	elseif r.glyph and ccol then
		r.glyph:set_markup("<span background='" .. ccol .. "' foreground='" .. readable(ccol) .. "'>  </span>")
	elseif r.glyph then
		local icon = it.text:match("^%s*https?://") and ICONS.url or it.text:find("\n%s*%S") and ICONS.lines or ICONS.text
		r.glyph:set_markup(fg(lerp(p.shade, p.text, math.max(sv, hv * 0.6)), icon))
	end
	if r.icon then r.icon.opacity = 0.55 + 0.3 * hv + 0.45 * sv end
	r.age:set_markup(fg(p.sub, ago(it.t)))
	-- motion: selected / hovered rows nudge right; enter / exit slide; grow / collapse
	r.marg.left = math.floor(4 + SLIDE_SEL * sv + SLIDE_HOV * hv * (1 - sv) + 0.5)
	local height = math.max(0, math.floor(r.h * r.k + 0.5))
	local offset = math.floor(r.x + 0.5)
	if height ~= r.height or offset ~= r.offset then
		r.height, r.offset = height, offset
		r.wrap:emit_signal("widget::layout_changed")
	end
	-- choosing: the other rows fall away, nearest first
	local leave = 0
	if state.closing and key == state.col then
		local dist = math.abs(idx - state.sel[key])
		leave = dist == 0 and 0 or clamp01((t - state.closing - (dist - 1) * 0.02) / 0.12)
		moving = true
	end
	r.sw.widget.opacity = clamp01(r.op) * (1 - leave)
	return moving
end
render = function()
	local t = now()
	local pos = side()
	local pm, moving = prompt_markup(t, pos)
	prompt:set_markup(pm)
	tabs.hist.paint(pos); tabs.pin.paint(1 - pos)
	if rule_line.pos ~= pos then rule_line.pos = pos; rule_line:emit_signal("widget::redraw_needed") end
	for _, key in ipairs({ "hist", "pin" }) do
		local last = layout_list(key)
		local n = #state.lists[key]
		empties[key]:set_markup(n == 0 and fg(C.muted, state.q ~= "" and "· no matches ·"
			or key == "pin" and "· nothing pinned · swipe a clip to pin it ·" or "· nothing copied yet ·") or "")
		if key == state.col or state.slide then
			for i = state.top[key], math.min(n, last) do
				local it = state.lists[key][i]
				if it and paint_row(row_of(it, key), key, i, t) then moving = true end
			end
		end
	end
	wipe_btn:set_markup(fg((wipe_hot or state.menu) and KILL or C.empty, "\u{f0a7a}"))
	if state.menu or (state.slide and (state.slide.to == "menu" or state.slide.from == "menu")) then
		if M.paint_menu(t) then moving = true end
	end
	if update_peek(t) then moving = true end
	return moving
end

-- ── animation: one clock while anything moves ──
local function step(dt, t)
	local moving = false
	local sl = state.slide
	if sl then
		sl.p = (t - sl.t) / SWITCH_DUR
		if sl.p >= 1 then state.slide = nil end
		viewport:emit_signal("widget::layout_changed")
		moving = true
	end
	for _, key in ipairs({ "hist", "pin" }) do
		for _, it in ipairs(state.lists[key]) do
			local r = rows[key][it]
			if r then
				if r.sv ~= r.st then
					r.sv = r.sv < r.st and math.min(r.st, r.sv + dt / SEL_IN) or math.max(r.st, r.sv - dt / SEL_OUT)
					moving = true
				end
				if r.hv ~= r.ht then
					r.hv = r.hv < r.ht and math.min(r.ht, r.hv + dt / HOV_DUR) or math.max(r.ht, r.hv - dt / HOV_DUR)
					moving = true
				end
				if r.enter then -- slide in from the right with a little overshoot (and grow, for new ones)
					local a = clamp01((t - r.enter.t) / r.enter.d)
					r.k = r.enter.grow and ease_out(clamp01((t - r.enter.t) / (r.enter.d * 0.7))) or 1
					r.x = (1 - out_back(a)) * r.enter.dx
					r.op = clamp01(a * 1.4)
					if a >= 1 and r.k >= 1 then r.enter = nil else moving = true end
				end
				if r.exit then -- fly out, then the gap closes
					local a = clamp01((t - r.exit.t) / 0.2)
					r.x = r.exit.dx * ease_out(a)
					r.op = 1 - a
					if a >= 1 then
						local b = clamp01((t - r.exit.t - 0.2) / 0.16)
						r.k = 1 - ease(b)
						if b >= 1 and not r.exit.done then r.exit.done = true; gears.timer.delayed_call(r.exit.fn) end
					end
					moving = true
				end
			end
		end
	end
	return moving
end
local anim, last_t
anim = gears.timer({ timeout = 1 / 60, callback = function()
	local t = now()
	local dt = math.min(0.05, t - (last_t or t))
	last_t = t
	local moving = step(dt, t)
	if render() then moving = true end
	if not moving then anim:stop(); last_t = nil end
end })
kick = function() if state.opening and box.visible and not anim.started then last_t = now(); anim:start() end end
local blink = gears.timer({ timeout = 0.53, callback = function()
	cursor_on = not cursor_on
	if box.visible and render() then kick() end
end })

-- open: rows cascade in; typing: a quick ripple
local function cascade(big)
	local t = now()
	for _, key in ipairs({ "hist", "pin" }) do
		for i, it in ipairs(state.lists[key]) do
			if i > 14 then break end
			local r = row_of(it, key)
			if big then r.gone, r.exit, r.flash, r.hv, r.ht = nil, nil, nil, 0, 0 end
			r.enter = { t = t + (i - 1) * (big and 0.035 or 0.016), d = big and 0.22 or 0.12, dx = big and 26 or 10 }
			r.k, r.op, r.x = 1, 0, r.enter.dx
		end
	end
end

-- ── actions ──
local function selected()
	local it = state.lists[state.col][state.sel[state.col]]
	return it and not row_of(it, state.col).gone and it or nil
end
function M.move(d)
	if state.closing then return end
	local n = #state.lists[state.col]
	if n == 0 then return end
	local was = state.sel[state.col]
	state.sel[state.col] = math.max(1, math.min(n, was + d))
	if state.sel[state.col] ~= was then snd.play("tick", 0.03) end
	render(); kick()
end
switch = function(to)
	to = to or (state.col == "hist" and "pin" or "hist")
	if to == state.col or state.closing then return end
	state.slide = { from = state.col, to = to, t = now(), p = 0 }
	state.col, state.ph_t = to, now()
	state.hover = nil
	-- the incoming panel's rows trail in behind the slide
	local t = now()
	for i, it in ipairs(state.lists[to]) do
		if i > 12 then break end
		local r = row_of(it, to)
		if not r.gone then
			r.enter = { t = t + 0.05 + (i - 1) * 0.02, d = 0.2, dx = (to == "hist" and 1 or -1) * 18 }
			r.op, r.x = 0, r.enter.dx
		end
	end
	snd.play("tick", 0.03)
	render(); kick()
end
local terminals = {
	kitty = true, alacritty = true, wezterm = true, ["org.wezfurlong.wezterm"] = true,
	["gnome-terminal"] = true, ["gnome-terminal-server"] = true, xfce4_terminal = true,
	["xfce4-terminal"] = true, konsole = true, tilix = true, ghostty = true,
	["com.mitchellh.ghostty"] = true,
}
local function paste_into(target)
	local lock = package.loaded["configuration.lock"]
	if not target or not target.valid or client.focus ~= target or state.opening or tools.current()
		or keygrabber.isrunning() or (lock and lock.locked) then return end
	local key = terminals[(target.class or ""):lower()] and "ctrl+shift+v" or "ctrl+v"
	awful.spawn({ "/usr/bin/xdotool", "key", "--clearmodifiers", key }, false)
end
function M.choose(it, key, copy_only)
	key = key or state.col
	it = it or selected()
	if not it or state.closing then return end
	local r = row_of(it, key)
	if r.gone then return end
	for i, x in ipairs(state.lists[key]) do if x == it then state.sel[key] = i end end
	state.col = key
	local opening = state.opening
	local target = not copy_only and opening and opening.target
	local copied, closed
	local function try_paste()
		if copied and closed then paste_into(target) end
	end
	if not clip.copy(it, target and function(success)
		copied = success
		try_paste()
	end or nil, not copy_only) then
		snd.play("error")
		r.flash = { t = now(), d = 0.45, col = KILL, k = 0.28 }
		kick()
		return
	end
	r.flash = { t = now(), d = 0.3, col = "#ffffff", k = 0.28 }
	state.closing = now() + 0.06
	snd.play("click")
	render(); kick()
	gears.timer.start_new(0.3, function()
		if state.opening == opening then
			M.close(true)
			closed = true
			try_paste()
		end
		return false
	end)
end
local function failed(r)
	r.gone, r.exit = nil, nil
	r.k, r.op, r.x = 1, 1, 0
	r.flash = { t = now(), d = 0.5, col = KILL, k = 0.28 }
	snd.play("error")
	rebuild(); render(); kick()
end
local function remove_row(r)
	local it, key, opening = r.it, r.key, state.opening
	for i, entry in ipairs(state.lists[key]) do if entry == it then r.at = i; break end end
	r.gone = true
	if state.hover == r then state.hover = nil end
	r.exit = { t = now(), dx = 70, fn = function()
		if opening ~= state.opening then return end
		rows[key][it] = nil
		rebuild(); render(); kick()
	end }
end
function M.delete(it, key)
	it, key = it or selected(), key or state.col
	if not it or state.closing then return end
	local r = row_of(it, key)
	if r.gone then return end
	remove_row(r)
	r.flash = { t = now(), d = 0.3, col = KILL, k = 0.28 }
	if not clip.remove(it) then failed(r); return end
	local other = rows[key == "hist" and "pin" or "hist"][it]
	if other then remove_row(other) end
	snd.play("dismiss")
	kick()
end
function M.toggle_pin(it, key)
	it, key = it or selected(), key or state.col
	if not it or state.closing then return end
	local r = row_of(it, key)
	if r.gone then return end
	local pinning = not it.pinned
	local other_key = key == "hist" and "pin" or "hist"
	-- unpinning: the pinned row flies out (and if it had left history, it's gone for good)
	local pin_row = rows.pin[it]
	if not pinning and pin_row then remove_row(pin_row) end
	if not clip.pin(it, pinning) then if pin_row then failed(pin_row) end; return end
	local flash = { t = now(), d = 0.55, col = pinning and PINNED or HISTORY, k = 0.28 }
	r.flash = flash
	if pinning then
		local new = row_of(it, "pin")
		new.gone, new.exit, new.flash = nil, nil, flash
		new.enter = { t = now() + 0.05, d = 0.3, dx = -24, grow = true }
		new.k, new.op, new.x = 0, 0, -24
	elseif key == "pin" then
		local hist_row = rows.hist[it]
		if hist_row then hist_row.flash = flash end
	end
	rebuild()
	snd.play(pinning and "pin" or "unpin")
	render(); kick()
	return other_key
end

-- ── the wipe menu ──
local PAL_KILL, PAL_CANCEL = pals(KILL), pals(C.muted)
local function counts()
	local c = { history = 0, hour = 0, secrets = 0, pinned = 0, all = #clip.items }
	local hour = os.time() - 3600
	for _, it in ipairs(clip.items) do
		if not it.archived then
			c.history = c.history + 1
			if (it.t or 0) < hour then c.hour = c.hour + 1 end
		end
		if it.secret then c.secrets = c.secrets + 1 end
		if it.pinned then c.pinned = c.pinned + 1 end
	end
	return c
end
local NOTES = {
	history = function(c) return c.history .. " clips" end,
	hour = function(c) return c.hour .. " clips" end,
	secrets = function(c) return c.secrets .. " masked" end,
	pinned = function(c) return c.pinned .. " pinned" end,
	all = function(c) return c.all .. " + clip" end,
}
local MENU_ICON = { history = "\u{f02da}", hour = "\u{f0954}", secrets = "\u{f033e}", pinned = "\u{f0931}",
	all = "\u{f0a7a}" }
function M.paint_menu(t)
	local m = state.menu
	local c = counts()
	local moving = false
	for i, w in ipairs(WIPES) do
		local target = (m and m.sel == i) and 1 or 0
		if w.v ~= target then
			w.v = target > w.v and math.min(1, w.v + 0.12) or math.max(0, w.v - 0.07)
			moving = true
		end
		local v = ease(w.v)
		local P = w.kind and PAL_KILL or PAL_CANCEL
		local p = mixp(P.r, P.f, v)
		local armed = m and m.armed == i
		local fill = p.fill
		if armed then
			fill = lerp(fill, "#ffffff", 0.12 + 0.12 * math.sin((t - m.armed_t) * 9))
			moving = true
		end
		w.bg.bg = fill
		local sh = v < 0.2 and "░" or v < 0.5 and "▒" or v < 0.85 and "▓" or "█"
		local icon = w.kind and MENU_ICON[w.kind] or "\u{f0156}"
		w.left:set_markup(fg(p.edge, "<b>[</b>") .. fg(p.shade, sh) .. " " .. fg(p.text, icon .. "  <b>" .. w.name .. "</b>"))
		local note = armed and ("<b>⏎ confirm</b>")
			or (w.kind and NOTES[w.kind](c) or "esc")
		w.right:set_markup(fg(armed and p.text or p.sub, note) .. " " .. fg(p.shade, sh) .. fg(p.edge, "<b>]</b>"))
		w.m.left = math.floor(4 + SLIDE_SEL * v + 0.5)
	end
	return moving
end
local function close_menu()
	if not state.menu then return end
	state.menu = nil
	state.slide = { from = "menu", to = state.col, dir = -1, t = now(), p = 0 }
	render(); kick()
end
open_menu = function()
	if state.menu or state.closing or not state.opening then return end
	state.menu = { sel = 1 }
	state.hover = nil
	for _, w in ipairs(WIPES) do w.v = 0 end
	state.slide = { from = state.col, to = "menu", dir = 1, t = now(), p = 0 }
	snd.play("tick", 0.03)
	render(); kick()
end
function M.menu_enter()
	local m = state.menu
	if not m then return end
	local w = WIPES[m.sel]
	if not w.kind then close_menu(); snd.play("tick", 0.03); return end
	if m.armed ~= m.sel then
		m.armed, m.armed_t = m.sel, now()
		snd.play("click_soft")
		render(); kick()
		return
	end
	local n = clip.wipe(w.kind)
	snd.play("dismiss")
	state.sel, state.top = { hist = 1, pin = 1 }, { hist = 1, pin = 1 }
	close_menu()
	rebuild()
	cascade(false)
	render(); kick()
	M._wiped(w.kind, n)
end
local function menu_key(key, ctrl)
	local m = state.menu
	if key == "Escape" or (ctrl and key == "Delete") then close_menu(); snd.play("tick", 0.03)
	elseif key == "Up" or (ctrl and key == "k") then m.sel, m.armed = math.max(1, m.sel - 1), nil; snd.play("tick", 0.03)
	elseif key == "Down" or (ctrl and key == "j") or key == "Tab" then m.sel, m.armed = math.min(#WIPES, m.sel + 1), nil; snd.play("tick", 0.03)
	elseif key == "Return" or key == "KP_Enter" then M.menu_enter() end
	render(); kick()
end

-- ── the copy card: like a notification, at the top centre ──
local TOAST_W, TOAST_SECS = 384, 2.4
local function margin(w, l, r, t, b) return wibox.container.margin(w, l, r, t, b, nil, false) end
local T = { mark = tb(), app = tb(), age = tb(), title = line(), body = line(), bar = tb(),
	icon = wibox.widget({ resize = false, widget = wibox.widget.imagebox }) }
T.body.forced_height = nil
T.body.wrap = "word_char"
local function sep() return margin(wibox.widget({ orientation = "horizontal", thickness = 1, forced_height = LH,
	color = C.faint, widget = wibox.widget.separator }), 8, 8, 0, 0) end
T.icon_box = wibox.widget({ T.icon, valign = "top", widget = wibox.container.place })
T.content = wibox.widget({ T.icon_box,
	{ T.title, wibox.container.constraint(T.body, "max", nil, LH * 2), layout = wibox.layout.fixed.vertical },
	spacing = 10, layout = wibox.layout.fixed.horizontal })
local toast = wibox({ type = "notification", ontop = true, visible = false, bg = C.bg, width = TOAST_W, height = 40,
	shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 6) end, input_passthrough = true })
toast:setup({
	{
		{ { T.mark, margin(T.app, 6, 0, 0, 0), layout = wibox.layout.fixed.horizontal }, sep(), T.age,
			expand = "inside", layout = wibox.layout.align.horizontal },
		margin(T.content, 0, 0, 7, 7),
		{ T.bar, sep(), nil, expand = "inside", layout = wibox.layout.align.horizontal },
		layout = wibox.layout.fixed.vertical,
	},
	left = 12, right = 12, top = 8, bottom = 8, widget = wibox.container.margin,
})
local toast_t, toast_col
local function top_y(s)
	local bar = s.mywibox
	if bar and bar.visible then return bar.y + bar.height + 10 end
	return s.geometry.y + 10
end
local toast_anim = gears.timer({ timeout = 1 / 60, callback = function(self)
	local a = now() - toast_t
	local s = toast.screen
	local inn = clamp01(a / 0.26)
	local outk = clamp01((a - TOAST_SECS) / 0.2)
	toast.y = top_y(s) - math.floor((1 - out_back(inn)) * 16 + ease(outk) * 12)
	toast.opacity = clamp01(inn * 1.6) * (1 - outk)
	T.bar:set_markup(H.bar(100 * (1 - clamp01(a / TOAST_SECS)), lerp(toast_col, C.bg, 0.3), 14))
	if outk >= 1 then toast.visible = false; self:stop() end
end })
local present
-- a plain card (wipes, cleared secrets)
local function show_note(col, title, body, right)
	local edge = lerp(col, C.bg, 0.32)
	T.mark:set_markup(comp.ic("\u{f0ea}", col))
	T.app:set_markup(fg(C.text, "<b>Clip</b>"))
	T.age:set_markup(fg(C.grey, right or "now"))
	T.title:set_markup(fg(C.bright, "<b>" .. title .. "</b>"))
	T.body:set_markup(fg(C.text, body))
	T.icon.image, T._pic = nil, nil
	present(col)
end
function M._wiped(kind, n)
	local what = { history = "History wiped", hour = "Older clips wiped", secrets = "Secrets wiped",
		pinned = "Everything unpinned", all = "Everything wiped" }
	show_note(KILL, "\u{f0a7a} " .. what[kind], n .. (kind == "pinned" and " clips unpinned" or " clips removed")
		.. ((kind == "all" or kind == "history") and " · the clipboard was cleared too" or ""), "wipe")
end
local function show_toast(it, from_here)
	local lock = package.loaded["configuration.lock"]
	if lock and lock.locked then return end
	local s = awful.screen.focused()
	local col = it.pinned and PINNED or HISTORY
	toast_col = col
	local pic
	local edge = lerp(col, C.bg, 0.32)
	T.mark:set_markup(comp.ic("\u{f0ea}", col))
	T.app:set_markup(fg(C.text, "<b>Clip</b>"))
	T.age:set_markup(fg(C.grey, from_here and "from history" or (source(it) or "now")))
	T.title:set_markup(fg(C.bright, "<b>" .. (it.kind == "image" and "Image copied" or "Copied") .. "</b>")
		.. (it.pinned and fg(PINNED, "  󰐃 pinned") or ""))
	if it.kind == "image" then
		T.body:set_markup(fg(C.text, esc(label(it))))
		local img = image(it)
		it._toast = it._toast or (img and fitted(img, 72, 44, col)) or nil
		pic = not STM.on and it._toast or nil
	else
		local cs = chars(compact(it.text))
		local ccol = color_of(it)
		if ccol then -- a colour: a swatch in the card, in its frame colour
			local img = cairo.ImageSurface.create(cairo.Format.RGB24, 60, 36)
			local c2 = cairo.Context.create(img)
			c2:set_source(gears.color(ccol)); c2:paint()
			pic = fitted(img, 72, 44, ccol)
			col, toast_col = ccol, ccol
			T.mark:set_markup(comp.ic("\u{f53f}", ccol))
			T.title:set_markup(fg(C.bright, "<b>Colour copied</b>") .. fg(ccol, "  " .. ccol))
		end
		if sec(it) then
			T.body:set_markup(fg(C.yellow, "\u{f033e} ") .. fg(C.text, '"' .. MASK .. '"') .. fg(C.muted, "  " .. esc(sec(it)) .. " · hidden"))
		else
			local body = table.concat(cs, "", 1, math.min(#cs, 150)) .. (#cs > 150 and "…" or "")
			T.body:set_markup(fg(C.muted, '"') .. fg(C.text, esc(body)) .. fg(C.muted, '"'))
		end
	end
	T.icon.image, T._pic = pic, pic
	present(col)
end
present = function(col)
	local s = awful.screen.focused()
	toast_col = col
	T.icon_box.visible = T._pic ~= nil
	T.content.spacing = T.icon_box.visible and 10 or 0
	T.bar:set_markup(H.bar(100, lerp(col, C.bg, 0.3), 14))
	local _, h = base.fit_widget(base.no_parent_I_know_what_I_am_doing, { dpi = s.dpi }, toast.widget, TOAST_W, 400)
	toast.screen = s
	toast.width, toast.height = TOAST_W, math.ceil(h)
	toast.x = s.geometry.x + math.floor((s.geometry.width - TOAST_W) / 2)
	if not toast.visible then toast.opacity, toast.y = 0, top_y(s) - 16 end
	toast.visible = true
	toast_t = now()
	toast_anim:again()
end

-- a card for other tools (the screenshot tool): o = { col, app, title, body, right, img }
function M.card(o)
	local lock = package.loaded["configuration.lock"]
	if lock and lock.locked then return end
	local col = o.col or C.accent
	local edge = lerp(col, C.bg, 0.32)
	T.mark:set_markup(comp.ic(o.icon or "\u{f0ea}", col))
	T.app:set_markup(fg(C.text, "<b>" .. esc(o.app or "") .. "</b>"))
	T.age:set_markup(fg(C.grey, esc(o.right or "now")))
	T.title:set_markup(fg(C.bright, "<b>" .. o.title .. "</b>"))
	T.body:set_markup(o.body or "")
	T._pic = o.img and fitted(o.img, 96, 60, col) or nil
	T.icon.image = T._pic
	present(col)
end
-- skip the "Image copied" card for the next few seconds (a tool shows its own)
function M.hush(secs) state.hush = now() + (secs or 3) end

-- ── clipboard events ──
table.insert(clip.listeners, function(event, it)
	if event == "choose" and it then
		if box.visible then state.toast_after = it else show_toast(it, true) end
		return
	end
	if (event == "add" or event == "move") and it and not box.visible and now() >= (state.hush or 0) then show_toast(it) end
	if event == "cleared" then
		show_note(C.yellow, "\u{f033e} Secret cleared", "a " .. esc(it and it.secret or "secret")
			.. " was wiped from the clipboard after 45 s", "security")
	end
	if not state.opening or not box.visible then return end
	if event == "add" or event == "move" then
		it._label, it._hay = nil, nil
		local r = row_of(it, "hist")
		r.gone, r.exit = nil, nil
		r.enter = { t = now(), d = 0.32, dx = 30, grow = event == "add" or not r.height }
		r.k, r.op = r.enter.grow and 0 or 1, 0
		r.flash = { t = now(), d = 0.65, col = POP, k = 0.28 }
	end
	rebuild(); render(); kick()
end)

-- ── open / close (instant, like the launcher) ──
local grabber
function M.close(chosen)
	tools.release("clip")
	if not box.visible then return end
	if not chosen then snd.play("close") end
	if grabber then awful.keygrabber.stop(grabber); grabber = nil end
	state.opening, state.closing, state.slide, state.hover = nil, nil, nil, nil
	for _, timer in ipairs({ blink, anim }) do if timer.started then timer:stop() end end
	for _, group in pairs(rows) do -- forget finished exits
		for it, r in pairs(group) do if r.gone then group[it] = nil end end
	end
	hide_mascot()
	box.visible, backdrop.visible, peek.visible = false, false, false
	PK.it, PK.key, PK.show = nil, nil, 0
	local after = state.toast_after
	state.toast_after = nil
	if after then show_toast(after, true) end
end
function M.open()
	if box.visible then return end
	local lock = package.loaded["configuration.lock"]
	if lock and lock.locked then return end
	local focused = client.focus
	tools.claim("clip", function() M.close() end)
	state.opening = { target = focused }
	snd.play("open")
	state.q, state.qt, state.hover, state.closing, state.slide = "", {}, nil, nil, nil
	state.sel, state.top = { hist = 1, pin = 1 }, { hist = 1, pin = 1 }
	state.col, state.ph_t = "hist", now()
	rebuild()
	if #state.lists.hist == 0 and #state.lists.pin > 0 then state.col = "pin" end
	for _, group in pairs(rows) do for _, r in pairs(group) do r.sv, r.st, r.selt = 0, 0, nil end end
	cascade(true)
	local s = awful.screen.focused()
	backdrop.bg = awesome.composite_manager_running and "#00000055" or "#000000"
	backdrop.screen, backdrop.x, backdrop.y = s, s.geometry.x, s.geometry.y
	backdrop.width, backdrop.height = s.geometry.width, s.geometry.height
	backdrop.visible = true
	box.screen = s
	box.x, box.y = launcher.window_position(s)
	box.opacity = 1
	cursor_on = true
	render()
	box.visible = true
	show_mascot(box)
	blink:again()
	kick()
	local function on_key(mods, key, event)
		if require("configuration.passkeys")(mods, key, event) then return end
		if event ~= "press" or state.closing then return end
		local ctrl, super = false, false
		for _, m in ipairs(mods) do if m == "Control" then ctrl = true elseif m == "Mod4" then super = true end end
		if super then if key == "x" then M.close() end; return end
		cursor_on = true
		if state.menu then menu_key(key, ctrl); return end
		if ctrl and key == "Delete" then open_menu(); return end
		if ctrl and key == "r" then
			local it = selected()
			state.reveal = (it and it.secret and not STM.on and state.reveal ~= it) and it or nil
			PK.it = nil
			render(); kick()
			return
		end
		if key == "Escape" then M.close(); return end
		if key == "Return" or key == "KP_Enter" then M.choose(); return end
		if key == "Up" or (ctrl and (key == "k")) then M.move(-1); return end
		if key == "Down" or (ctrl and (key == "j" or key == "n")) then M.move(1); return end
		if key == "Page_Up" then M.move(-8); return end
		if key == "Page_Down" then M.move(8); return end
		if key == "Home" then M.move(-#state.lists[state.col]); return end
		if key == "End" then M.move(#state.lists[state.col]); return end
		if key == "Tab" or key == "ISO_Left_Tab" then switch(); return end
		if key == "Left" then switch("pin"); return end
		if key == "Right" then switch("hist"); return end
		if key == "Delete" then M.delete(); return end
		if ctrl and (key == "p" or key == "s") then M.toggle_pin(); return end
		if key == "BackSpace" then
			if ctrl then state.q = state.q:gsub("%s*[^%s]*$", "")
			else state.q = state.q:sub(1, (utf8.offset(state.q, -1) or 1) - 1) end
		elseif ctrl and key == "u" then state.q = ""
		elseif ctrl and key == "w" then state.q = state.q:gsub("%s*[^%s]*$", "")
		elseif key == "space" then state.q = state.q .. " "
		elseif not ctrl and utf8.len(key) == 1 then state.q = state.q .. key
		else return end
		local n = #chars(state.q)
		for k = #state.qt + 1, n do state.qt[k] = now() end
		for k = n + 1, #state.qt do state.qt[k] = nil end
		if n == 0 then state.ph_t = now() end
		state.sel, state.top = { hist = 1, pin = 1 }, { hist = 1, pin = 1 }
		state.typed = now()
		rebuild()
		render(); kick()
	end
	M._key = on_key -- (testing)
	grabber = awful.keygrabber.run(on_key)
end
function M.switch(to) switch(to) end
function M.open_menu() open_menu() end
function M.toggle() if box.visible then M.close() else M.open() end end

return M
