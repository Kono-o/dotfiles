-- ── pick: the colour picker (super+shift+p · ctrl+Print · the tray's button) ────────────
-- Freezes the screen and follows the pointer with a pixel-grid magnifier; click a pixel and a
-- card offers it in every format: click a row (or press 1–6) to copy it. Enter copies hex.
--   scroll: zoom · arrows: move 1 px (shift 10) · right click / esc: back · esc: close
--   recent picks sit at the card's bottom (click one to bring it back)
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local lgi = require("lgi")
local cairo, GLib, Pango, PangoCairo = lgi.cairo, lgi.GLib, lgi.Pango, lgi.PangoCairo
local Gdk = lgi.require("Gdk", "3.0")
local comp = require("configuration.wibox_components")
local snd = require("configuration.sound")
local C = comp.colors
local lerp = comp.helpers.lerp_hex
local xesc = gears.string.xml_escape

local M = {}
local FONT = "JetBrainsMono Nerd Font SemiBold 9.5"
local BIG = "JetBrainsMono Nerd Font Bold 13"
local RULE = "#3a4252"
local RECENT_FILE = gears.filesystem.get_cache_dir() .. "picker_recent"
local TMP = gears.filesystem.get_cache_dir() .. ".picker.out"
local LOUPE = 176           -- the magnifier's size in px
local ZOOMS = { 1, 2, 3, 4, 6, 8, 10, 12, 16, 20, 25 } -- magnification (× per pixel)
local ZOOM0 = 1 -- starts at ×1
local T_IN, T_OUT = 0.08, 0.07
local function now() return GLib.get_monotonic_time() / 1e6 end
local function clamp(v, a, b) return v < a and a or v > b and b or v end
local function ease(t) t = clamp(t, 0, 1); return 1 - (1 - t) ^ 3 end
local function rgb(cr, hex, a)
	local r, g, b = gears.color.parse_color(hex)
	cr:set_source_rgba(r, g, b, a or 1)
end
local function sp(col, s, bold)
	s = "<span foreground='" .. col .. "'>" .. s .. "</span>"
	return bold and "<b>" .. s .. "</b>" or s
end
awesome.register_xproperty("_KONO_GHOST", "boolean")

-- ── formats ──
local function to_rgb(hex) return tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16), tonumber(hex:sub(6, 7), 16) end
local function hsx(r, g, b)
	r, g, b = r / 255, g / 255, b / 255
	local mx, mn = math.max(r, g, b), math.min(r, g, b)
	local d = mx - mn
	local h = 0
	if d > 0 then
		if mx == r then h = ((g - b) / d) % 6 elseif mx == g then h = (b - r) / d + 2 else h = (r - g) / d + 4 end
		h = h * 60
	end
	local l = (mx + mn) / 2
	local sl = d == 0 and 0 or d / (1 - math.abs(2 * l - 1))
	local sv = mx == 0 and 0 or d / mx
	return h, sl, l, sv, mx
end
local function pct(v) return string.format("%d%%", math.floor(v * 100 + 0.5)) end
local function formats(hex)
	local r, g, b = to_rgb(hex)
	local h, sl, l, sv, v = hsx(r, g, b)
	local k = 1 - math.max(r, g, b) / 255
	local function cm(c) return k >= 1 and 0 or (1 - c / 255 - k) / (1 - k) end
	h = math.floor(h + 0.5) % 360
	return {
		{ "hex", hex },
		{ "rgb", string.format("rgb(%d, %d, %d)", r, g, b) },
		{ "hsl", string.format("hsl(%d, %s, %s)", h, pct(sl), pct(l)) },
		{ "hsv", string.format("hsv(%d, %s, %s)", h, pct(sv), pct(v)) },
		{ "cmyk", string.format("cmyk(%d, %d, %d, %d)", math.floor(cm(r) * 100 + 0.5), math.floor(cm(g) * 100 + 0.5), math.floor(cm(b) * 100 + 0.5), math.floor(k * 100 + 0.5)) },
		{ "float", string.format("%.3f, %.3f, %.3f", r / 255, g / 255, b / 255) },
	}
end
local function contrast(hex)
	local r, g, b = to_rgb(hex)
	return (0.299 * r + 0.587 * g + 0.114 * b) > 150 and "#000000" or "#ffffff"
end

-- recent picks (kept across sessions)
local recent = {}
do
	local f = io.open(RECENT_FILE)
	if f then
		for l in f:lines() do if l:match("^#%x%x%x%x%x%x$") then recent[#recent + 1] = l end end
		f:close()
	end
end
local function remember(hex)
	for i, c in ipairs(recent) do if c == hex then table.remove(recent, i); break end end
	table.insert(recent, 1, hex)
	while #recent > 8 do table.remove(recent) end
	local f = io.open(RECENT_FILE, "w")
	if f then f:write(table.concat(recent, "\n")); f:close() end
end

-- ── text ──
local fonts = {}
local function layout_for(cr, s, font)
	local l = PangoCairo.create_layout(cr)
	fonts[font] = fonts[font] or Pango.FontDescription.from_string(font)
	l:set_font_description(fonts[font])
	l:set_markup(s, -1)
	return l
end
local function text(cr, m, x, y, font)
	local l = layout_for(cr, m, font or FONT)
	cr:move_to(math.floor(x), math.floor(y))
	PangoCairo.show_layout(cr, l)
	cr:new_path()
	return l:get_pixel_size()
end
local function measure(cr, m, font) return layout_for(cr, m, font or FONT):get_pixel_size() end

-- ── session ──
local S
local ov = wibox({ ontop = true, visible = false, type = "splash", bg = "#000000", cursor = "crosshair" })
ov:set_xproperty("_KONO_GHOST", true)
local canvas = wibox.widget.base.make_widget()
ov.widget = canvas
local function dirty() canvas:emit_signal("widget::redraw_needed") end
local R = {}
local function inside(r, x, y) return x >= r.x and y >= r.y and x < r.x + r.w and y < r.y + r.h end
local function region_at(x, y) for i = #R, 1, -1 do if inside(R[i], x, y) then return R[i] end end end

local function pixel(x, y)
	if not S or x < 0 or y < 0 or x >= S.g.width or y >= S.g.height then return "#000000" end
	local pb = Gdk.pixbuf_get_from_surface(S.img, x, y, 1, 1)
	local px = pb and pb:get_pixels()
	return (px and #px >= 3) and string.format("#%02x%02x%02x", px:byte(1, 3)) or "#000000"
end

-- ── colour helpers for the card ──
local function hex_of(r, g, b)
	return string.format("#%02x%02x%02x", clamp(math.floor(r + 0.5), 0, 255), clamp(math.floor(g + 0.5), 0, 255), clamp(math.floor(b + 0.5), 0, 255))
end
local function hsl2hex(h, s, l)
	h = (h % 360) / 360
	local function f(n)
		local k = (n + h * 12) % 12
		return l - s * math.min(l, 1 - l) * math.max(-1, math.min(k - 3, 9 - k, 1))
	end
	return hex_of(f(0) * 255, f(8) * 255, f(4) * 255)
end
local function lum(hex)
	local function ch(c) c = c / 255; return c <= 0.03928 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4 end
	local r, g, b = to_rgb(hex)
	return 0.2126 * ch(r) + 0.7152 * ch(g) + 0.0722 * ch(b)
end
local function ratio(a, b)
	local la, lb = lum(a), lum(b)
	return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05)
end
-- the nearest of a few dozen everyday colour names
local NAMES = {
	{ "black", "#000000" }, { "white", "#ffffff" }, { "grey", "#808080" }, { "silver", "#c0c0c0" }, { "charcoal", "#36454f" },
	{ "red", "#ff0000" }, { "crimson", "#dc143c" }, { "maroon", "#800000" }, { "coral", "#ff7f50" }, { "salmon", "#fa8072" },
	{ "orange", "#ffa500" }, { "amber", "#ffbf00" }, { "gold", "#ffd700" }, { "yellow", "#ffff00" }, { "cream", "#fffdd0" },
	{ "beige", "#f5f5dc" }, { "tan", "#d2b48c" }, { "brown", "#8b4513" }, { "chocolate", "#7b3f00" }, { "peach", "#ffcba4" },
	{ "lime", "#00ff00" }, { "green", "#008000" }, { "olive", "#808000" }, { "mint", "#98ff98" }, { "forest", "#228b22" },
	{ "teal", "#008080" }, { "cyan", "#00ffff" }, { "turquoise", "#40e0d0" }, { "sky", "#87ceeb" }, { "azure", "#007fff" },
	{ "blue", "#0000ff" }, { "navy", "#000080" }, { "cobalt", "#0047ab" }, { "indigo", "#4b0082" }, { "periwinkle", "#ccccff" },
	{ "lavender", "#e6e6fa" }, { "violet", "#8f00ff" }, { "purple", "#800080" }, { "plum", "#dda0dd" }, { "magenta", "#ff00ff" },
	{ "pink", "#ffc0cb" }, { "hot pink", "#ff69b4" }, { "rose", "#ff007f" }, { "skin", "#e8b89a" }, { "slate", "#708090" },
}
local name_cache = {}
local function name_of(hex)
	if name_cache[hex] then return name_cache[hex] end
	local r, g, b = to_rgb(hex)
	local best, bd = "?", math.huge
	for _, n in ipairs(NAMES) do
		local r2, g2, b2 = to_rgb(n[2])
		local rm = (r + r2) / 2 -- a cheap perceptual weighting ("redmean")
		local d = (2 + rm / 256) * (r - r2) ^ 2 + 4 * (g - g2) ^ 2 + (2 + (255 - rm) / 256) * (b - b2) ^ 2
		if d < bd then best, bd = n[1], d end
	end
	name_cache[hex] = best
	return best
end

-- the magnifier: a square of big pixels with a faint grid, the centre pixel boxed,
-- crosshair bands, a frame in the colour under the pointer, and a readout underneath.
-- zoom eases between steps; the box glides when it flips sides at the screen's edges.
local RO_H = 62 -- the readout under the loupe
local function fit(cr, s, maxw) -- cut plain text with … so it stays inside maxw
	if measure(cr, xesc(s)) <= maxw then return xesc(s) end
	local cs = {}
	for _, c in utf8.codes(s) do cs[#cs + 1] = utf8.char(c) end
	while #cs > 1 and measure(cr, xesc(table.concat(cs)) .. "…") > maxw do cs[#cs] = nil end
	return xesc(table.concat(cs)) .. "…"
end
local function draw_loupe(cr, mx, my, k)
	local Z = S.zf
	local tx, ty = mx + 28, my + 28
	if tx + LOUPE + 8 > S.g.width then tx = mx - 28 - LOUPE end
	if ty + LOUPE + RO_H + 6 > S.g.height then ty = my - 28 - LOUPE - RO_H end
	S.lx = S.lx and (S.lx + (tx - S.lx) * 0.35) or tx
	S.ly = S.ly and (S.ly + (ty - S.ly) * 0.35) or ty
	local x, y = S.lx, S.ly
	local col = S.dhex -- (eased colour)
	cr:save()
	local sc = 0.86 + 0.14 * k
	cr:translate(mx + (x - mx) * sc, my + (y - my) * sc)
	cr:scale(sc, sc)
	cr:push_group()
	-- a soft glow of the colour behind it
	local r, g, b = gears.color.parse_color(col)
	local glow = cairo.RadialPattern(LOUPE / 2, LOUPE / 2, LOUPE * 0.3, LOUPE / 2, LOUPE / 2, LOUPE * 0.85)
	glow:add_color_stop_rgba(0, r, g, b, 0.22); glow:add_color_stop_rgba(1, r, g, b, 0)
	cr:set_source(glow); cr:rectangle(-LOUPE * 0.4, -LOUPE * 0.4, LOUPE * 1.8, LOUPE * 1.8); cr:fill()
	rgb(cr, "#000000"); cr:rectangle(-3, -3, LOUPE + 6, LOUPE + RO_H + 3); cr:fill()
	-- the pixels: the one under the pointer sits exactly in the middle
	local c0 = LOUPE / 2 - Z / 2
	cr:save()
	cr:rectangle(0, 0, LOUPE, LOUPE); cr:clip()
	cr:translate(c0, c0)
	cr:scale(Z, Z)
	cr:set_source_surface(S.img, -mx, -my)
	cr:get_source():set_filter(cairo.Filter.NEAREST)
	cr:paint()
	cr:restore()
	cr:set_source_rgba(1, 1, 1, 0.07)
	cr:rectangle(0, c0, LOUPE, Z); cr:rectangle(c0, 0, Z, LOUPE); cr:fill()
	-- the centre pixel: a dark and a light ring so it shows on any colour
	cr:set_line_width(2); rgb(cr, "#000000"); cr:rectangle(c0 - 1, c0 - 1, Z + 2, Z + 2); cr:stroke()
	cr:set_line_width(1); rgb(cr, "#ffffff"); cr:rectangle(c0 - 2.5, c0 - 2.5, Z + 5, Z + 5); cr:stroke()
	-- zoom level: shows for a moment after it changes
	local za = S.zoom_t and (1 - ease((now() - S.zoom_t - 0.6) / 0.3)) or 0
	if za > 0 then
		local cells = {}
		for i = 1, #ZOOMS do cells[i] = i <= S.zoom and "▮" or "▯" end
		local m = sp(C.bright, "×" .. math.floor(Z + 0.5)) .. " " .. sp(col, table.concat(cells))
		local tw, th = measure(cr, m)
		cr:push_group()
		rgb(cr, "#000000", 0.85); cr:rectangle(LOUPE - tw - 14, 6, tw + 8, th + 2); cr:fill()
		text(cr, m, LOUPE - tw - 10, 7)
		cr:pop_group_to_source(); cr:paint_with_alpha(za)
	end
	-- readout, ascii and kept inside the box:
	--   ░▒▓████  #823f71        ×8
	--   purple
	--   r 130  g  63  b 113
	local ry, inner = LOUPE + 6, LOUPE - 8
	rgb(cr, lerp(col, "#000000", 0.6)); cr:rectangle(0, ry - 2, LOUPE, 1); cr:fill()
	local zl = sp(C.muted, "×" .. ZOOMS[S.zoom])
	local zw = measure(cr, zl)
	local sw = text(cr, sp(lerp(col, "#000000", 0.5), "░") .. sp(lerp(col, "#000000", 0.25), "▒") .. sp(col, "▓████"), 4, ry + 1)
	text(cr, sp(C.bright, S.hex, true), 4 + sw + 8, ry + 1)
	text(cr, zl, LOUPE - 4 - zw, ry + 1)
	text(cr, sp(lerp(col, C.bright, 0.45), fit(cr, name_of(S.hex), inner)), 4, ry + 19)
	local rr, gg, bb = to_rgb(S.hex)
	text(cr, sp(C.empty, "r ") .. sp(C.text, string.format("%3d", rr)) .. sp(C.empty, "  g ") .. sp(C.text, string.format("%3d", gg))
		.. sp(C.empty, "  b ") .. sp(C.text, string.format("%3d", bb)), 4, ry + 37)
	rgb(cr, col); cr:rectangle(-3, LOUPE + RO_H - 2, LOUPE + 6, 2); cr:fill()
	cr:pop_group_to_source()
	cr:paint_with_alpha(k)
	cr:restore()
end

-- ── the card, in the launcher / clipboard list style ──
--   [▓] colour ───────────── name
--   ░▒▓██████ swatch ██████▓▒░          (wipes in; pulses on copy)
--   [░ 1  hex    #e8ab8a        ░]     rows: shade steps up ░▒▓█ on hover / selection,
--   …                                    the selected one slides right and decodes in
--   [▒] channels ──  r [████░░] 232   h [██░░░░] 21°
--   [▒] related ───  shades / harmony / recent as [██ ██ ██] strips
--   [▒] contrast ──  on white [██░░░░] 2.0 fail · on black [█████░] 10.6 AAA
local WC = require("configuration.window_colors")
local SHADES = { "░", "▒", "▓", "█" }
local GLITCH = { "!", "<", ">", "/", "\\", "=", "+", "*", "^", "?", "#", "%", "&", "~", "░", "▒", "▓" }
local E8 = { "░", "▒", "▒", "▒", "▒", "▓", "▓" } -- (the edge cell fades ░▒▓, like the mic meter; no ▏▎▍ slivers)
local function ebar(frac, cells, col)
	local exact = clamp(frac, 0, 1) * cells
	local full = math.floor(exact)
	local part = full < cells and E8[math.floor((exact - full) * 8)] or nil
	local br = lerp(col, "#000000", 0.45)
	return sp(br, "[") .. sp(col, string.rep("█", full) .. (part or ""))
		.. sp(lerp(col, "#000000", 0.72), string.rep("░", cells - full - (part and 1 or 0))) .. sp(br, "]")
end
local pal_cache = {}
local function pals(hex)
	if pal_cache[hex] then return pal_cache[hex] end
	local P = WC.palette(hex)
	local d = function(c, k) return lerp(c, "#000000", k) end
	local out = {
		r = { fill = d(P.rest.fill, 0.5), shade = d(P.rest.shade, 0.45), edge = d(P.rest.edge, 0.4),
			text = lerp(P.hover.edge, P.hover.text, 0.35), sub = d(P.rest.sub, 0.4) },
		h = P.hover, f = P.focus,
	}
	pal_cache[hex] = out
	return out
end
local function mixp(a, b, t)
	if t <= 0 then return a elseif t >= 1 then return b end
	local o = {}
	for k2, v in pairs(a) do o[k2] = lerp(v, b[k2] or v, t) end
	return o
end
local function chars(str)
	local out = {}
	for c in str:gmatch("[%z\1-\127\194-\244][\128-\191]*") do out[#out + 1] = c end
	return out
end

local function draw_card(cr, k)
	local p = S.picked
	local t = now()
	local age = t - p.t
	local hex = S.preview or p.hex
	S.chex = S.chex and lerp(S.chex, hex, 0.35) or hex -- the swatch eases between colours
	local shown = S.chex
	local rows = formats(p.hex)
	local CHW = measure(cr, "x")
	local CELLS = 36
	local w = math.floor(CHW * CELLS) + 20
	local RH, LH2, HD, GAP = 20, 16, 19, 4 -- row, line, header, gap heights
	local h = 24 + 38 + #rows * RH + GAP + HD + 3 * LH2 + GAP + HD + 3 * 18 + GAP + HD + 2 * 17 + 8
	local x, y = p.x + 22, p.y + 22
	if x + w > S.g.width - 6 then x = p.x - 22 - w end
	if y + h > S.g.height - 6 then y = math.max(6, p.y - 22 - h) end
	R = {}
	local function reg(rx, ry, rw, rh, t2) t2.x, t2.y, t2.w, t2.h = rx, ry, rw, rh; R[#R + 1] = t2; return inside(t2, S.mx, S.my) end
	local function ease_to(key, on, rate)
		local v = (S.hov[key] or 0) + ((on and 1 or 0) - (S.hov[key] or 0)) * (rate or 0.4)
		S.hov[key] = v
		return v
	end
	local function stagger(i) return ease((age - 0.018 * i) / 0.14) end
	--  title ──── (right)
	local HI = { channels = "\u{f1de}", related = "\u{f53f}", contrast = "\u{f042}" }
	local function head(yy, title, col, right)
		local hw = text(cr, sp(col, HI[title] or "\u{f111}") .. "  " .. sp(C.bright, title, true) .. " ", x + 10, yy)
		local rw = right and measure(cr, right) or 0
		text(cr, sp(RULE, string.rep("─", math.max(0, math.floor((w - 26 - hw - rw) / CHW)))), x + 10 + hw, yy)
		if right then text(cr, right, x + w - 10 - rw, yy) end
	end
	cr:save()
	cr:translate(0, (1 - k) * 8)
	cr:push_group()
	cr:save(); cr:translate(x, y)
	gears.shape.rounded_rect(cr, w, h, 5)
	rgb(cr, "#000000"); cr:fill()
	cr:restore()
	reg(x, y, w, h, {})
	-- header
	local edge = lerp(shown, "#000000", 0.4)
	local name = sp(lerp(shown, C.bright, 0.4), name_of(hex))
	-- the colour's name, then a rule
	local hw = text(cr, "<b>" .. name .. "</b> ", x + 10, y + 4)
	text(cr, sp(RULE, string.rep("─", math.max(0, math.floor((w - 20 - hw) / CHW)))), x + 10 + hw, y + 4)
	-- the swatch: ░▒▓ ramps into a solid block of the colour; wipes in, pulses on copy
	local sy = y + 24
	local wipe = ease(age / 0.2)
	local pulse = S.copied_t and math.max(0, 1 - (t - S.copied_t) / 0.35) or 0
	local sc = lerp(shown, "#ffffff", 0.35 * pulse)
	local ramp = sp(sc, "░▒▓")
	local rmw = measure(cr, ramp)
	cr:save(); cr:rectangle(x + 10, sy, (w - 20) * wipe, 32); cr:clip()
	for ry2 = 0, 1 do
		text(cr, ramp, x + 10, sy + ry2 * 16)
		text(cr, sp(sc, "▓▒░"), x + w - 10 - rmw, sy + ry2 * 16)
	end
	rgb(cr, sc); cr:rectangle(x + 10 + rmw, sy, w - 20 - 2 * rmw, 32); cr:fill()
	cr:restore()
	local ct = contrast(shown)
	local tw, th = measure(cr, sp(ct, hex, true), BIG)
	text(cr, sp(ct, hex, true), x + w - 12 - rmw - tw, sy + 16 - th / 2, BIG)
	text(cr, sp(ct, S.preview and "preview" or string.format("%d, %d", p.x, p.y)), x + 16 + rmw, sy + 16 - th / 2 + 3)
	-- format rows, list style, tinted by the colour itself
	local P = pals(p.hex)
	local ry = sy + 38
	for i, f in ipairs(rows) do
		local a = stagger(i)
		local hot = reg(x + 6, ry, w - 12, RH - 1, { copy = f[2], row = i })
		if hot then S.sel = i end
		local sel = S.sel == i
		local hv, sv = ease_to("h" .. i, hot), ease_to("s" .. i, sel, 0.35)
		if sel and S.sel_t_row ~= i then S.sel_t_row, S.sel_t = i, t end
		local copied = S.copied == f[2] and t - (S.copied_t or 0) < 0.9
		local pp = mixp(mixp(P.r, P.h, hv), P.f, sv)
		cr:push_group()
		rgb(cr, copied and lerp("#000000", C.green, 0.3) or pp.fill); cr:rectangle(x + 6, ry, w - 12, RH - 1); cr:fill()
		local lvl = copied and 1 or sv + hv * 0.45 * (1 - sv)
		local shade = SHADES[lvl < 0.2 and 1 or lvl < 0.5 and 2 or lvl < 0.85 and 3 or 4]
		local ec, scol = copied and C.green or pp.edge, copied and C.green or pp.shade
		text(cr, sp(ec, "[", true) .. sp(scol, shade), x + 10, ry + 1)
		local rb = sp(scol, shade) .. sp(ec, "]", true)
		text(cr, rb, x + w - 10 - measure(cr, rb), ry + 1)
		-- the value: decodes in when the row becomes selected; cut with … if it can't fit
		local cs = chars(f[2])
		local room = CELLS - 2.5 - 2.5 - 2 - 8 - 2
		if #cs > room then cs = { table.unpack(cs, 1, math.floor(room) - 1) }; cs[#cs + 1] = "…" end
		local front = sel and S.sel_t and (t - S.sel_t) / 0.16 * (#cs + 4) or nil
		local out = {}
		for j, ch in ipairs(cs) do
			if front and j > front and ch ~= " " then out[#out + 1] = sp(pp.shade, xesc(GLITCH[math.random(#GLITCH)]))
			else out[#out + 1] = sp(copied and C.bright or pp.text, xesc(ch)) end
		end
		local nudge = math.floor(12 * sv + 5 * hv * (1 - sv) + 0.5)
		text(cr, sp(pp.sub, tostring(i)) .. " " .. sp(sel and pp.text or pp.sub, f[1] .. string.rep(" ", 6 - #f[1])) .. "<b>" .. table.concat(out) .. "</b>",
			x + 10 + 2.5 * CHW + nudge, ry + 1)
		local tag = copied and sp(C.green, "copied") or (sel and sp(pp.sub, "⏎") or "")
		local tgw = measure(cr, tag)
		text(cr, tag, x + w - 14 - 2 * CHW - tgw, ry + 1)
		cr:pop_group_to_source(); cr:paint_with_alpha(a)
		ry = ry + RH
	end
	-- channels: rgb and hsl as bars, two columns
	ry = ry + GAP
	head(ry, "channels", C.cyan)
	ry = ry + HD
	local r0, g0, b0 = to_rgb(p.hex)
	local hh, hs, hl = hsx(r0, g0, b0)
	local grow = ease((age - 0.12) / 0.3) -- the bars fill in
	local left = { { "r", r0 / 255, "#ff5f7a", tostring(r0) }, { "g", g0 / 255, "#5fef9a", tostring(g0) }, { "b", b0 / 255, "#5fb4ff", tostring(b0) } }
	local right = { { "h", hh / 360, hsl2hex(hh, 1, 0.65), math.floor(hh + 0.5) .. "°" }, { "s", hs, lerp("#8a8a8a", p.hex, 0.8), math.floor(hs * 100 + 0.5) .. "%" },
		{ "l", hl, lerp("#444444", "#eeeeee", hl), math.floor(hl * 100 + 0.5) .. "%" } }
	for i = 1, 3 do
		local a = stagger(#rows + i)
		cr:push_group()
		for c, set in ipairs({ left, right }) do
			local q = set[i]
			local cx = x + 10 + (c - 1) * CHW * 18
			text(cr, sp(C.muted, q[1]) .. " " .. ebar(q[2] * grow, 9, q[3]) .. " " .. sp(C.text, string.format("%-4s", q[4])), cx, ry)
		end
		cr:pop_group_to_source(); cr:paint_with_alpha(a)
		ry = ry + LH2
	end
	-- related: [██ ██ ██] strips; hover previews, click selects
	ry = ry + GAP
	head(ry, "related", C.pink)
	ry = ry + HD
	local shades, harmony = {}, {}
	for i = 1, 9 do shades[i] = hsl2hex(hh, hs, 0.08 + (i - 1) * 0.105) end
	for i, d in ipairs({ 180, 150, 210, 120, 240, 30, -30 }) do harmony[i] = hsl2hex(hh + d, hs, hl) end
	for si, set in ipairs({ shades, harmony, recent }) do
		local a = stagger(#rows + 3 + si)
		cr:push_group()
		text(cr, sp(C.muted, ({ "shades", "harmony", "recent" })[si]), x + 10, ry)
		local cx = x + 10 + CHW * 9
		local br = lerp(C.muted, "#000000", 0.35)
		text(cr, sp(br, "["), cx, ry)
		cx = cx + CHW
		if #set == 0 then text(cr, sp(C.empty, " nothing yet "), cx, ry); cx = cx + CHW * 13 end
		for j, c in ipairs(set) do -- two cells each; the hovered one lifts, the current one is underlined
			local hot = reg(cx, ry - 1, CHW * 2, 19, { pick = c })
			local hv = ease_to("w" .. si .. "." .. j, hot)
			if hot then S.hover_pick = c end
			local cur = c == p.hex
			text(cr, sp(c, "██"), cx, ry - hv * 3)
			if cur or hv > 0.05 then rgb(cr, cur and C.bright or c, cur and 1 or hv); cr:rectangle(cx + 1, ry + 17, CHW * 2 - 2, 1); cr:fill() end
			cx = cx + CHW * 2
		end
		text(cr, sp(br, "]"), cx, ry)
		cr:pop_group_to_source(); cr:paint_with_alpha(a)
		ry = ry + 18
	end
	-- contrast: WCAG ratios as bars (1 → 21)
	ry = ry + GAP
	head(ry, "contrast", C.yellow)
	ry = ry + HD
	for i, bg in ipairs({ "#ffffff", "#000000" }) do
		local a = stagger(#rows + 7 + i)
		local rt = ratio(p.hex, bg)
		local grade = rt >= 7 and "AAA" or rt >= 4.5 and "AA" or rt >= 3 and "AA+" or "fail"
		local gc = grade == "fail" and C.red or grade == "AAA" and C.green or C.yellow
		cr:push_group()
		local sample = "<span background='" .. bg .. "' foreground='" .. p.hex .. "'><b> Aa </b></span>"
		text(cr, sp(C.muted, i == 1 and "on white" or "on black") .. " " .. sample .. " " .. ebar((rt - 1) / 20 * grow, 9, gc)
			.. " " .. sp(C.text, string.format("%4.1f", rt)) .. " " .. sp(gc, grade, true), x + 10, ry)
		cr:pop_group_to_source(); cr:paint_with_alpha(a)
		ry = ry + 17
	end
	cr:pop_group_to_source()
	cr:paint_with_alpha(k)
	cr:restore()
	-- a ring on the picked pixel, in its colour
	local ring = 6 + 4 * (1 - ease(age / 0.25))
	cr:new_path()
	rgb(cr, "#000000", 0.7 * k); cr:set_line_width(3); cr:arc(p.x + 0.5, p.y + 0.5, ring, 0, 2 * math.pi); cr:stroke()
	rgb(cr, p.hex, k); cr:set_line_width(1.5); cr:arc(p.x + 0.5, p.y + 0.5, ring, 0, 2 * math.pi); cr:stroke()
end

function canvas:fit(_, w, h) return w, h end
function canvas:draw(_, cr, W, H)
	if not S then return end
	local t = now()
	local k = ease((t - S.t0) / T_IN) * (S.closing and (1 - ease((t - S.closing) / T_OUT)) or 1)
	-- eased state: zoom level and the colour the chrome is drawn in
	S.zf = S.zf + (ZOOMS[S.zoom] - S.zf) * 0.3
	S.dhex = S.dhex and lerp(S.dhex, S.hex, 0.3) or S.hex
	cr:set_source_surface(S.img, 0, 0)
	cr:paint()
	-- a very light veil, so it reads as a mode (the magnifier shows true colours)
	cr:set_source_rgba(0, 0, 0, 0.12 * k); cr:paint()
	if S.picked then
		S.hover_pick = nil
		draw_card(cr, k * ease((t - S.picked.t) / 0.09))
		S.preview = S.hover_pick
	else
		R = {}
		draw_loupe(cr, S.mx, S.my, k)
	end
end

-- ── actions ──
local close
local function copy(value, hex)
	local f = io.open(TMP, "w")
	if not f then return end
	f:write(value); f:close()
	local ok, ui = pcall(require, "configuration.clip_ui")
	if ok and ui.hush then ui.hush(2) end
	awful.spawn({ "xclip", "-selection", "clipboard", "-i", TMP }, false)
	snd.play("click", 0.03)
	remember(hex)
	if ok and ui.card then
		local img = cairo.ImageSurface.create(cairo.Format.RGB24, 60, 36)
		local c2 = cairo.Context.create(img)
		rgb(c2, hex); c2:paint()
		ui.card({ col = hex, app = "Pick", title = "Copied " .. xesc(value),
			body = sp(C.muted, "from ") .. sp(C.text, hex) .. sp(C.muted, " · on the clipboard"), right = os.date("%H:%M"), img = img })
	end
end
local function pick(x, y)
	S.picked = { hex = pixel(x, y), x = x, y = y, t = now() }
	S.hov, S.chex, S.preview, S.copied, S.sel, S.sel_t_row = {}, nil, nil, nil, 1, nil
	ov.cursor = "left_ptr"
	snd.play("tick", 0.03)
end

local anim = gears.timer({ timeout = 1 / 60, callback = function()
	if not S then return end
	if S.closing and now() - S.closing > T_OUT + 0.02 then close(true); return end
	dirty()
end })

local keygrab
local prev = {}
close = function(final)
	require("configuration.tools").release("pick")
	if not S then return end
	if not final then
		if S.closing then return end
		S.closing = now()
		if mousegrabber.isrunning() then mousegrabber.stop() end
		if keygrab then awful.keygrabber.stop(keygrab); keygrab = nil end
		return
	end
	S, R, prev = nil, {}, {}
	ov.visible = false
	anim:stop()
	if mousegrabber.isrunning() then mousegrabber.stop() end
	if keygrab then awful.keygrabber.stop(keygrab); keygrab = nil end
	gears.timer.delayed_call(function() collectgarbage("collect") end)
end

local function press(b, x, y)
	if b == 4 or b == 5 then
		if not S.picked then
			local z = clamp(S.zoom + (b == 4 and 1 or -1), 1, #ZOOMS)
			if z ~= S.zoom then S.zoom, S.zoom_t = z, now(); snd.play("tick", 0.02) end
		end
		return
	end
	if b == 3 then
		if S.picked then S.picked = nil; ov.cursor = "crosshair" else close() end
		return
	end
	if b ~= 1 then return end
	if S.picked then
		local r = region_at(x, y)
		if r and r.copy then
			S.copied, S.copied_t = r.copy, now()
			copy(r.copy, S.picked.hex)
			gears.timer.start_new(0.35, function() close(); return false end)
		elseif r and r.pick then
			S.picked.hex, S.preview = r.pick, nil
			S.picked.t = now() - 0.3 -- (re-run the wipe briefly, not the whole entrance)
			snd.play("tick", 0.02)
		elseif not r then
			pick(x, y) -- clicking elsewhere picks again
		end
		return
	end
	pick(x, y)
end
local function on_mouse(m)
	if not S or S.closing then return false end
	local x, y = m.x - S.g.x, m.y - S.g.y
	if not S.picked then
		-- the closer the zoom, the slower the pointer: moves are scaled down (sub-pixel, accumulated)
		-- and the real pointer is put back where the loupe says it is
		local f = 1 / (1 + (S.zf - 1) * 0.13) -- ×1: 1 · ×8: ~0.5 · ×25: ~0.24
		if S.vx and f < 0.99 then
			S.vx = clamp(S.vx + (x - S.wx) * f, 0, S.g.width - 1)
			S.vy = clamp(S.vy + (y - S.wy) * f, 0, S.g.height - 1)
			local nx, ny = math.floor(S.vx + 0.5), math.floor(S.vy + 0.5)
			if nx ~= x or ny ~= y then mouse.coords({ x = S.g.x + nx, y = S.g.y + ny }, true) end
			x, y = nx, ny
		else
			S.vx, S.vy = x, y
		end
		S.wx, S.wy = x, y
	end
	S.mx, S.my = x, y
	if not S.picked then S.hex = pixel(x, y) end
	for b = 1, 5 do
		local down = m.buttons[b]
		if down and not prev[b] then press(b, x, y) end
		prev[b] = down
		if not S or S.closing then return false end
	end
	return true
end
local function on_key(mods, key, event)
	if not S or event ~= "press" then return end
	local shift = false
	for _, m in ipairs(mods) do if m == "Shift" then shift = true end end
	if key == "Escape" then
		if S.picked then S.picked = nil; ov.cursor = "crosshair" else close() end
		return
	end
	if S.picked then
		local n = tonumber(key)
		local rows = formats(S.picked.hex)
		local mv = (key == "Up" or key == "k" or key == "ISO_Left_Tab") and -1 or (key == "Down" or key == "j" or key == "Tab") and 1 or nil
		if mv then S.sel = (S.sel - 1 + mv) % #rows + 1; snd.play("tick", 0.02); return end
		local v = (key == "Return" or key == "KP_Enter") and rows[S.sel][2] or key == "c" and rows[1][2] or (n and rows[n] and rows[n][2])
		if v then
			S.copied, S.copied_t = v, now()
			copy(v, S.picked.hex)
			gears.timer.start_new(0.35, function() close(); return false end)
		end
		return
	end
	if key == "Return" or key == "KP_Enter" or key == "space" then
		local hex = pixel(S.mx, S.my)
		copy(hex, hex)
		close()
		return
	end
	local d = ({ Left = { -1, 0 }, Right = { 1, 0 }, Up = { 0, -1 }, Down = { 0, 1 } })[key]
	if d then
		local k = shift and 10 or 1
		local mx, my = S.mx + d[1] * k, S.my + d[2] * k
		mouse.coords({ x = S.g.x + mx, y = S.g.y + my }, true)
		S.mx, S.my = mx, my
		S.vx, S.vy, S.wx, S.wy = mx, my, mx, my
		S.hex = pixel(mx, my)
	elseif key == "plus" or key == "equal" then S.zoom, S.zoom_t = clamp(S.zoom + 1, 1, #ZOOMS), now()
	elseif key == "minus" then S.zoom, S.zoom_t = clamp(S.zoom - 1, 1, #ZOOMS), now() end
end

function M.start()
	if S and S.closing then close(true) end
	if S then return end
	-- one tool at a time: close whatever's open; if something was, let it leave the screen first
	if require("configuration.tools").claim("pick", function() close(); close(true) end) then
		gears.timer.start_new(0.07, function() M.start(); return false end)
		return
	end
	local lock = package.loaded["configuration.lock"]
	if lock and lock.locked then return end
	local scr = awful.screen.focused()
	local g = scr.geometry
	local root = Gdk.get_default_root_window()
	local pb = Gdk.pixbuf_get_from_window(root, g.x, g.y, g.width, g.height)
	if not pb then return end
	local img = cairo.ImageSurface.create(cairo.Format.RGB24, g.width, g.height)
	local cr = cairo.Context.create(img)
	Gdk.cairo_set_source_pixbuf(cr, pb, 0, 0)
	cr:paint()
	local m = mouse.coords()
	S = { g = g, img = img, t0 = now(), zoom = ZOOM0, zf = ZOOMS[ZOOM0], mx = m.x - g.x, my = m.y - g.y, hov = {} }
	S.hex = pixel(S.mx, S.my)
	ov.screen = scr
	ov.x, ov.y, ov.width, ov.height = g.x, g.y, g.width, g.height
	ov.cursor = "crosshair"
	ov.visible = true
	dirty()
	anim:again()
	snd.play("peek", 0.1)
	prev = {}
	mousegrabber.run(on_mouse, "crosshair")
	keygrab = awful.keygrabber.run(on_key)
end

M._state = function() return S end -- (testing)
M._sim = function(kind, a, b, c)
	if not S then return end
	if kind == "press" then press(a, b, c)
	elseif kind == "motion" then S.mx, S.my = a, b; if not S.picked then S.hex = pixel(a, b) end
	elseif kind == "key" then on_key(a, b, "press") end
end
M.close = function() close() end
return M
