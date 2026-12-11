-- ── snap: the screenshot tool (Print) ───────────────────────────────────────────────────
-- Freezes the screen, then: drag a region (or click a window · space for the whole screen),
-- draw on it, and Enter copies it to the clipboard and saves it (see settings).
-- One slim vertical strip beside the selection; each button opens an ASCII dropdown:
--   ✎ tool     v move · p pen · m marker · l line · a arrow · r rect · e ellipse · t text
--              n numbered marker · x pixelate       (shift: 45° lines / squares / circles)
--   ● style    colours (1–9, 0 = custom), a custom picker (+ eyedropper), thickness (scroll / [ ])
--   ↶ ↷        undo / redo (ctrl+z / ctrl+shift+z)
--   ✓ output   copy + save (enter) · copy (ctrl+c) · save (ctrl+s) · open folder
--   ⚙ settings save location, what enter does, file name, format, dim, magnifier, sound
--   ✕          cancel (esc) · right click: back to selecting
--   M.start() · M.full() (whole screen, no overlay)
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local lgi = require("lgi")
local cairo, GLib, Pango, PangoCairo = lgi.cairo, lgi.GLib, lgi.Pango, lgi.PangoCairo
local Gdk = lgi.require("Gdk", "3.0")
local GdkPixbuf = lgi.GdkPixbuf
local comp = require("configuration.wibox_components")
local snd = require("configuration.sound")
local filters = require("configuration.shot_filters")
local layers = require("configuration.shot_layers")
local filter_panel = require("configuration.filter_panel")
local C = comp.colors
local lerp = comp.helpers.lerp_hex
local xesc = gears.string.xml_escape

local M = {}
local HOME = os.getenv("HOME")
local TMP = gears.filesystem.get_cache_dir() .. "shot.png"
local CFG_FILE = gears.filesystem.get_cache_dir() .. "shot_settings.lua"
local FONT = "JetBrainsMono Nerd Font SemiBold 9.5"
local BIG = "JetBrainsMono Nerd Font Bold "
local RULE = "#3a4252"
local function now() return GLib.get_monotonic_time() / 1e6 end
local function clamp(v, a, b) return v < a and a or v > b and b or v end
local function ease(t) t = clamp(t, 0, 1); return 1 - (1 - t) ^ 3 end
-- transitions: all short enough to never be in the way
local T_IN, T_OUT, T_UI, T_MENU = 0.09, 0.08, 0.1, 0.08
local function rgb(cr, hex, a)
	local r, g, b = gears.color.parse_color(hex)
	cr:set_source_rgba(r, g, b, a or 1)
end
local function sp(col, s, bold)
	s = "<span foreground='" .. col .. "'>" .. s .. "</span>"
	return bold and "<b>" .. s .. "</b>" or s
end

awesome.register_xproperty("_KONO_GHOST", "boolean")

-- ── settings (kept in ~/.cache/awesome/shot_settings.lua) ──
local PALETTE = { C.red, "#ff8a00", "#ffd400", "#22e36b", "#00c8ff", "#3d6bff", "#9b4dff", "#ff3ec8", "#ffffff" }
local cfg = {
	dir = HOME .. "/Pictures/shots", enter = "both", name = "date_window", format = "png",
	dim = 0.78, loupe = true, sound = true, font = "JetBrainsMono Nerd Font Bold",
	tool = "arrow", col = PALETTE[1], size = 4, custom = "#ff6a00", fill = false,
}
do
	local f = loadfile(CFG_FILE)
	local ok, t = pcall(f or function() end)
	if ok and type(t) == "table" then for k, v in pairs(t) do if cfg[k] ~= nil and type(v) == type(cfg[k]) then cfg[k] = v end end end
end
local function save_cfg()
	local out = { "return {" }
	for k, v in pairs(cfg) do out[#out + 1] = string.format("  %s = %s,", k, type(v) == "string" and string.format("%q", v) or tostring(v)) end
	out[#out + 1] = "}"
	local f = io.open(CFG_FILE, "w")
	if f then f:write(table.concat(out, "\n")); f:close() end
end
local function play(n, gap) if cfg.sound then snd.play(n, gap) end end
local function tilde(p) return (p:gsub("^" .. HOME:gsub("%p", "%%%0"), "~")) end

-- ── colour maths ──
local function hsv2hex(h, s, v)
	local i = math.floor(h * 6) % 6
	local f = h * 6 - math.floor(h * 6)
	local p, q, t = v * (1 - s), v * (1 - f * s), v * (1 - (1 - f) * s)
	local r, g, b = table.unpack(({ { v, t, p }, { q, v, p }, { p, v, t }, { p, q, v }, { t, p, v }, { v, p, q } })[i + 1])
	return string.format("#%02x%02x%02x", math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5))
end
local function hex2hsv(hex)
	local r, g, b = gears.color.parse_color(hex)
	local mx, mn = math.max(r, g, b), math.min(r, g, b)
	local d = mx - mn
	local h = 0
	if d > 0 then
		if mx == r then h = ((g - b) / d) % 6 elseif mx == g then h = (b - r) / d + 2 else h = (r - g) / d + 4 end
		h = h / 6
	end
	return h, mx > 0 and d / mx or 0, mx
end

-- ── tools ──
local TOOLS = {
	{ id = "move", g = "✥", name = "move / resize", key = "v" },
	{ id = "pen", g = "✎", name = "pen", key = "p" },
	{ id = "marker", g = "▌", name = "marker", key = "m" },
	{ id = "line", g = "╱", name = "line", key = "l" },
	{ id = "arrow", g = "↗", name = "arrow", key = "a" },
	{ id = "rect", g = "□", name = "rectangle", key = "r" },
	{ id = "ellipse", g = "○", name = "ellipse", key = "e" },
	{ id = "text", g = "T", name = "text", key = "t" },
	{ id = "number", g = "①", name = "number", key = "n" },
	{ id = "pixelate", g = "▦", name = "pixelate", key = "x" },
}
local TOOL = {}
for _, t in ipairs(TOOLS) do TOOL[t.id] = t end
local MAX_SIZE = 16

-- ── text ──
local fonts = {}
local function layout_for(cr, s, font, markup)
	local l = PangoCairo.create_layout(cr)
	fonts[font] = fonts[font] or Pango.FontDescription.from_string(font)
	l:set_font_description(fonts[font])
	if markup then l:set_markup(s, -1) else l:set_text(s, -1) end
	return l
end
local function text(cr, s, x, y, col, font)
	local l = layout_for(cr, s, font or FONT, col == nil)
	local w, h = l:get_pixel_size()
	if col ~= false then
		if col then rgb(cr, col) end
		cr:move_to(math.floor(x), math.floor(y))
		PangoCairo.show_layout(cr, l)
		cr:new_path() -- (no current point left behind: an arc drawn next would get a line from it)
	end
	return w, h
end
local function measure(cr, s, font) return layout_for(cr, s, font or FONT, true):get_pixel_size() end

-- ── one session ──
local S -- nil while closed
local checkpoint, add_shape, draw_selected, draw_layers, draw_shape -- (the editing code, defined further down)
local finish, anim
local ov = wibox({ ontop = true, visible = false, type = "splash", bg = "#000000", cursor = "crosshair" })
ov:set_xproperty("_KONO_GHOST", true)
local canvas = wibox.widget.base.make_widget()
ov.widget = canvas
local function dirty()
	canvas:emit_signal("widget::redraw_needed")
	if anim and not anim.started then anim.timeout = 1 / 60; anim:start() end
end

local function filter_rect()
	local r = S.sel
	return r and r.w >= 2 and r.h >= 2 and table.concat({ r.x, r.y, r.w, r.h }, ":") or nil
end
local function has_filters()
	return filters.active(S.background.fx) or layers.active(S.shapes)
end
local function current_filter()
	local result = S.filtered
	if result and result.revision == S.revision and result.rect == filter_rect() then return result.surface end
end
local filter_timer
local function render_filter()
	if not S or S.closing or S.filter_running or current_filter() or not filter_rect() then return end
	if not has_filters() then S.filtered = nil; return end
	if S.drag and S.drag.kind ~= "ui" then return end
	local session, revision, key = S, S.revision, filter_rect()
	local function valid() return S == session and not S.closing and S.revision == revision and filter_rect() == key end
	S.filter_running = true
	layers.render(gears.table.clone(S.sel, false), S.img, gears.table.clone(S.background.fx, true),
		gears.table.clone(S.shapes, true), draw_shape, valid, function(surface, err)
			if S ~= session or S.closing then return end
			S.filter_running = false
			if not valid() then
				filter_timer:again()
			elseif surface then
				S.filtered = { revision = revision, rect = key, surface = surface }
				local output = S.filter_output
				S.filter_output = nil
				if output then finish(output) end
			else
				if S.filter_output then S.menu, S.fx_tab, S.fx_index = "filters", "stack", 1 end
				S.filter_error, S.filter_output = err, nil
			end
			dirty()
		end)
end
filter_timer = gears.timer({ timeout = 0.12, single_shot = true, callback = render_filter })
local function refresh_filter()
	S.revision = (S.revision or 0) + 1
	S.filter_error = nil
	if S.sel and (has_filters() or S.filtered or S.filter_running) then filter_timer:again() end
end

local function filter_target()
	return S.target or S.ss or S.background
end
local function edit_filter(action, value)
	local target = filter_target()
	target.fx = target.fx or {}
	if action == "parameter" then
		local effect = target.fx[S.fx_index]
		if not effect or filters.values(effect)[value.id] == value.value then return end
	end
	checkpoint(action == "parameter" and ("filter:" .. value.id) or nil)
	S.fx_index = filter_panel.change(target.fx, S.fx_index, action, value)
	S.fx_tab, S.filter_before, S.filter_output = "stack", nil, nil
	refresh_filter()
end

local function norm(x0, y0, x1, y1)
	return { x = math.min(x0, x1), y = math.min(y0, y1), w = math.abs(x1 - x0), h = math.abs(y1 - y0) }
end
local function inside(r, x, y) return r and x >= r.x and y >= r.y and x < r.x + r.w and y < r.y + r.h end

-- ── shapes (screen-local coordinates; drawn the same on the overlay and in the output) ──
local function pixelate(cr, sh)
	local r = norm(sh.p[1][1], sh.p[1][2], sh.p[2][1], sh.p[2][2])
	if r.w < 2 or r.h < 2 then return end
	local blk = 5 + sh.size
	local sw, shh = math.max(1, math.ceil(r.w / blk)), math.max(1, math.ceil(r.h / blk))
	local small = cairo.ImageSurface.create(cairo.Format.RGB24, sw, shh)
	local sc = cairo.Context.create(small)
	sc:scale(sw / r.w, shh / r.h)
	sc:set_source_surface(S.img, -r.x, -r.y)
	sc:get_source():set_filter(cairo.Filter.GOOD)
	sc:paint()
	cr:save()
	cr:rectangle(r.x, r.y, r.w, r.h)
	cr:clip()
	cr:translate(r.x, r.y)
	cr:scale(r.w / sw, r.h / shh)
	cr:set_source_surface(small, 0, 0)
	cr:get_source():set_filter(cairo.Filter.NEAREST)
	cr:paint()
	cr:restore()
end
draw_shape = function(cr, sh, caret)
	local p, w = sh.p, sh.size
	cr:new_path()
	cr:set_line_cap(cairo.LineCap.ROUND)
	cr:set_line_join(cairo.LineJoin.ROUND)
	cr:set_line_width(w)
	rgb(cr, sh.col)
	local k = sh.kind
	if k == "pen" or k == "marker" then
		if k == "marker" then
			rgb(cr, sh.col, 0.4)
			cr:set_line_width(w * 3 + 8)
			cr:set_line_cap(cairo.LineCap.SQUARE)
		end
		cr:move_to(p[1][1], p[1][2])
		for i = 2, #p do cr:line_to(p[i][1], p[i][2]) end
		if #p == 1 then cr:line_to(p[1][1] + 0.1, p[1][2]) end
		cr:stroke()
	elseif k == "line" then
		cr:move_to(p[1][1], p[1][2]); cr:line_to(p[2][1], p[2][2]); cr:stroke()
	elseif k == "arrow" then
		local x0, y0, x1, y1 = p[1][1], p[1][2], p[2][1], p[2][2]
		local len = math.sqrt((x1 - x0) ^ 2 + (y1 - y0) ^ 2)
		if len < 1 then return end
		local ux, uy = (x1 - x0) / len, (y1 - y0) / len
		local hl, hw = math.min(len, 9 + w * 2.6), 5 + w * 1.5
		local bx, by = x1 - ux * hl, y1 - uy * hl
		cr:move_to(x0, y0); cr:line_to(bx + ux, by + uy); cr:stroke()
		cr:move_to(x1, y1)
		cr:line_to(bx - uy * hw, by + ux * hw)
		cr:line_to(bx + uy * hw, by - ux * hw)
		cr:close_path()
		cr:fill()
	elseif k == "rect" then
		local r = norm(p[1][1], p[1][2], p[2][1], p[2][2])
		cr:set_line_join(cairo.LineJoin.MITER)
		cr:rectangle(r.x, r.y, r.w, r.h)
		if sh.fill then rgb(cr, sh.col, 0.28); cr:fill_preserve(); rgb(cr, sh.col) end
		cr:stroke()
	elseif k == "ellipse" then
		local r = norm(p[1][1], p[1][2], p[2][1], p[2][2])
		if r.w < 1 or r.h < 1 then return end
		cr:save()
		cr:translate(r.x + r.w / 2, r.y + r.h / 2)
		cr:scale(r.w / 2, r.h / 2)
		cr:arc(0, 0, 1, 0, 2 * math.pi)
		cr:restore()
		if sh.fill then rgb(cr, sh.col, 0.28); cr:fill_preserve(); rgb(cr, sh.col) end
		cr:stroke()
	elseif k == "pixelate" then
		pixelate(cr, sh)
	elseif k == "number" then
		local rad = (9 + w * 1.1) * (sh.t and (0.55 + 0.45 * ease((now() - sh.t) / 0.12)) or 1)
		cr:arc(p[1][1], p[1][2], rad, 0, 2 * math.pi)
		cr:fill()
		local font = BIG .. math.floor(7 + w * 0.9)
		local tw, th = measure(cr, tostring(sh.n), font)
		local r, g, b = gears.color.parse_color(sh.col)
		text(cr, tostring(sh.n), p[1][1] - tw / 2, p[1][2] - th / 2, (r + g + b) > 1.6 and "#000000" or "#ffffff", font)
	elseif k == "text" then
		local font = (sh.font or "JetBrainsMono Nerd Font Bold") .. " " .. math.floor(9 + w * 1.6)
		local s = sh.s .. (caret and "▏" or "")
		if s == "" then s = " " end
		local l = layout_for(cr, xesc(s), font, true)
		sh._bw, sh._bh = l:get_pixel_size()
		if sh.fill then -- a label: a solid box in the colour, dark text
			local tw, th = l:get_pixel_size()
			local pad = 3 + w * 0.4
			rgb(cr, sh.col); cr:rectangle(p[1][1] - pad, p[1][2] - pad * 0.4, tw + 2 * pad, th + pad * 0.8); cr:fill()
			local r, g, b = gears.color.parse_color(sh.col)
			rgb(cr, (r + g + b) > 1.6 and "#000000" or "#ffffff")
			cr:move_to(p[1][1], p[1][2]); PangoCairo.show_layout(cr, l)
			cr:new_path()
			return
		end
		cr:move_to(p[1][1], p[1][2])
		PangoCairo.layout_path(cr, l)
		cr:set_source_rgba(0, 0, 0, 0.85)
		cr:set_line_width(3)
		cr:stroke_preserve()
		rgb(cr, sh.col)
		cr:fill()
	end
	cr:new_path()
end

-- ── hit regions: rebuilt on every draw, used by the next press / hover ──
local R, Rnext = {}, {}
local panel_transform
local function reg(x, y, w, h, t)
	t = t or {}
	x, y, w, h = filter_panel.transform(panel_transform, x, y, w, h, t)
	t.x, t.y, t.w, t.h = x, y, w, h
	Rnext[#Rnext + 1] = t
	return S and inside(t, S.mx, S.my)
end
-- hover lights ease in / out instead of blinking
local function hov(key, hot)
	local h = S.hov[key] or 0
	local target = hot and 1 or 0
	h = h + (target - h) * 0.45
	if math.abs(h - target) < 0.03 then h = target else S.busy = now() end
	S.hov[key] = h
	return h
end
local function region_at(x, y)
	for i = #R, 1, -1 do if inside(R[i], x, y) then return R[i] end end
end

-- ── ascii cards ──
local function card(cr, x, y, w, h)
	cr:save(); cr:translate(x, y)
	gears.shape.rounded_rect(cr, w, h, 5)
	rgb(cr, "#000000", 0.95); cr:fill()
	cr:restore()
	reg(x, y, w, h, { swallow = true })
end
local CHW
--  title ──────  (an icon, then the title)
local HEAD_ICON = { layers = "\u{f5fd}", font = "\u{f031}", tool = "\u{f0ad}", colour = "\u{f53f}", brush = "\u{f1fc}", output = "\u{f0c7}", settings = "\u{f013}", filters = "\u{f0d0}" }
local function header(cr, x, y, w, title, col)
	local m = sp(col, HEAD_ICON[title] or "\u{f111}") .. "  " .. sp(C.bright, xesc(title), true) .. " "
	local tw = text(cr, m, x, y)
	local n = math.max(0, math.floor((w - tw) / CHW))
	text(cr, string.rep("─", n), x + tw, y, RULE)
	return 20
end
-- a menu row: hover lights it, `on` puts a ▌ marker and brightens it
-- the launcher / clipboard list row: [░ content ░] on a fill tinted by the brush colour;
-- the shade steps up ░▒▓█ with hover / selection and the content slides right a little
local WC = require("configuration.window_colors")
local SHADES = { "░", "▒", "▓", "█" }
local pal_cache = {}
local function pals(hex)
	if pal_cache[hex] then return pal_cache[hex] end
	local P = WC.palette(hex)
	local d = function(c, k) return lerp(c, "#000000", k) end
	-- kept dark enough that any text colour reads on it
	local out = {
		r = { fill = "#000000", shade = d(P.rest.shade, 0.45), edge = d(P.rest.edge, 0.4) },
		h = { fill = d(P.hover.fill, 0.55), shade = P.hover.shade, edge = P.hover.edge },
		f = { fill = d(P.focus.fill, 0.62), shade = P.focus.shade, edge = P.focus.edge },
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
local function row(cr, x, y, w, left, right, on, t)
	local hot = reg(x, y, w, 19, t)
	local hv = hov("row" .. x .. ":" .. y, hot)
	local sv = hov("rowon" .. x .. ":" .. y, on)
	local P = pals(t and t.col or S.col)
	local pp = mixp(mixp(P.r, P.h, hv), P.f, sv)
	if hv > 0.02 or sv > 0.02 then rgb(cr, pp.fill); cr:rectangle(x, y, w, 19); cr:fill() end
	local lvl = sv + hv * 0.45 * (1 - sv)
	local sh = SHADES[lvl < 0.2 and 1 or lvl < 0.5 and 2 or lvl < 0.85 and 3 or 4]
	text(cr, sp(pp.edge, "[", true) .. sp(pp.shade, sh), x + 4, y + 1)
	local rb = sp(pp.shade, sh) .. sp(pp.edge, "]", true)
	local rbw = measure(cr, rb)
	text(cr, rb, x + w - 4 - rbw, y + 1)
	text(cr, left, x + 4 + 2.5 * CHW + math.floor(8 * sv + 4 * hv * (1 - sv) + 0.5), y + 1)
	if right then
		local rw = measure(cr, right)
		text(cr, right, x + w - 8 - rbw - rw, y + 1)
	end
	return 20
end
-- [██████░░░░] as text; the region sets the value from the pointer's x while dragged
local EIGHTHS = { "░", "▒", "▒", "▒", "▒", "▓", "▓" } -- (the edge cell fades ░▒▓, like the mic meter; no ▏▎▍ slivers)
local function slider(cr, x, y, cells, frac, col, set, region)
	local exact = clamp(frac, 0, 1) * cells
	local full = math.floor(exact)
	local part = full < cells and EIGHTHS[math.floor((exact - full) * 8)] or nil
	local m = sp(lerp(col, "#000000", 0.45), "[") .. sp(col, string.rep("█", full) .. (part or ""))
		.. sp(lerp(col, "#000000", 0.7), string.rep("░", cells - full - (part and 1 or 0))) .. sp(lerp(col, "#000000", 0.45), "]")
	local w = text(cr, m, x, y)
	local x0, x1 = x + CHW, x + w - CHW
	local function at(mx) set(clamp((mx - x0) / (x1 - x0), 0, 1)) end
	region = region or {}
	region.press, region.drag = at, at
	reg(x, y - 2, w, 20, region)
	return w
end

-- ── the dock: one slim column beside the selection ──
--   [▓ ✕]  header: the mark, close
--   ↗      tool   (click: the list · scroll: cycle)
--   ●      brush  (click: colour, custom, size, fill · scroll: size)
--   T      text
--   ↶ ↷    undo | redo
--   ✓      done   (enter's action) · ··· underneath: output + settings
-- the dock: a list panel in the desktop's row style, beside the selection
local DW = 184 -- its width
local DROW, DSEP = 20, 7
local DOCK_ROWS = 13
local DOCK_H = 8 + DOCK_ROWS * DROW + 3 * DSEP + 6
local BW = DW -- (older code: the dock's width)
-- fonts for the text tool: what's installed and worth offering
local FONTS = {
	{ name = "jetbrains mono", desc = "JetBrainsMono Nerd Font Bold" },
	{ name = "product sans", desc = "Product Sans Bold" },
	{ name = "ubuntu", desc = "Ubuntu Bold" },
	{ name = "quicksand", desc = "Quicksand Bold" },
	{ name = "lato", desc = "Lato Black" },
	{ name = "eb garamond", desc = "EB Garamond Bold" },
	{ name = "cascadia code", desc = "Cascadia Code Bold" },
	{ name = "gohu (pixel)", desc = "Gohu GohuFont" },
}
local function font_of(desc)
	for _, f in ipairs(FONTS) do if f.desc == desc then return f end end
	return FONTS[1]
end
local function dock_pos()
	local s, g = S.sel, S.g
	local x, side = s.x + s.w + 9, "right"
	if x + BW + 4 > g.width then x, side = s.x - BW - 9, "left" end
	if x < 4 then x, side = s.x + s.w - BW - 6, "inside" end
	local y = clamp(s.y, 4, g.height - DOCK_H - 4)
	return x, y, side
end

local menu_draw = {}
local function set_col(c)
	S.col, cfg.col = c, c
	if S.text then S.text.col = c end
	if S.ss and S.ss.col ~= c then checkpoint("col"); S.ss.col = c end -- recolours the selected element too
	save_cfg()
end
local function set_size(v)
	S.size = clamp(math.floor(v + 0.5), 1, MAX_SIZE); cfg.size = S.size
	if S.text then S.text.size = S.size end
	if S.ss and S.ss.kind ~= "pixelate" then checkpoint("size"); S.ss.size = S.size end
	S.ring_t = now() -- flash the size ring at the pointer
end
local function set_tool(id) S.tool, cfg.tool = id, id; save_cfg() end
local function cycle_tool(d)
	local i = 1
	for j, t in ipairs(TOOLS) do if t.id == S.tool then i = j end end
	set_tool(TOOLS[(i - 1 + d) % #TOOLS + 1].id)
end

-- one dock cell: hover eases in, `on` gets the colour stripe on the selection's side
local function cell(cr, x, y, w, h, id, on, side, t)
	t = t or {}
	t.strip = id
	local hot = reg(x, y, w, h, t)
	local k = hov("dock" .. id, hot)
	if on or k > 0 then
		rgb(cr, lerp(on and lerp(S.col, "#000000", 0.82) or "#000000", "#24243c", k * (on and 0.5 or 1)))
		cr:rectangle(x, y, w, h); cr:fill()
	end
	if on then rgb(cr, S.col); cr:rectangle(side == "left" and x + w - 2 or x, y + 4, 2, h - 8); cr:fill() end
	return hot, k
end
local function glyph(cr, g, cx, cy, col)
	local tw, th = measure(cr, g)
	text(cr, g, cx - tw / 2, cy - th / 2, col)
end
local function tick(cr, x, y, col) -- a corner tick: opens a dropdown
	rgb(cr, col)
	cr:move_to(x, y); cr:line_to(x, y - 4); cr:line_to(x - 4, y); cr:close_path(); cr:fill()
end

local function draw_dock(cr)
	local x, y, side = dock_pos()
	card(cr, x, y, DW, DOCK_H)
	local by = y + 4
	local w = DW - 8
	local key = function(k, on) return sp(on and S.col or C.empty, k) end
	local tick = function(id) return sp(S.menu == id and S.col or "#5b6298", "▾") end
	local function sep() rgb(cr, RULE); cr:rectangle(x + 10, by + 3, DW - 20, 1); cr:fill(); by = by + DSEP end
	-- what you draw with
	local t = TOOL[S.tool]
	row(cr, x + 4, by, w, sp(S.col, t.g) .. "  " .. sp(C.text, t.name), tick("tool"), S.menu == "tool", { strip = "tool" })
	menu_draw.tool_y = by; by = by + DROW
	local dot = cfg.fill and "■" or "●"
	row(cr, x + 4, by, w, sp(S.col, dot) .. "  " .. sp(C.text, S.col) .. sp(C.empty, " · ") .. sp(C.muted, S.size .. "px"), tick("style"),
		S.menu == "style", { strip = "style" })
	menu_draw.style_y = by; by = by + DROW
	local f = font_of(cfg.font)
	row(cr, x + 4, by, w, "<span font_desc='" .. f.desc .. " 10' foreground='" .. S.col .. "'>Aa</span>  " .. sp(C.text, xesc((f.name:gsub("^eb ", ""):match("^%S+")))),
		tick("font"), S.menu == "font", { strip = "font" })
	menu_draw.font_y = by; by = by + DROW
	row(cr, x + 4, by, w, sp(S.tool == "text" and S.col or C.text, "T") .. "  " .. sp(C.text, "text"), nil,
		S.tool == "text", { strip = "text" })
	by = by + DROW
	local color = has_filters() and C.lavender or C.muted
	row(cr, x + 4, by, w, sp(color, "◐") .. "  " .. sp(C.text, "filters"), tick("filters"),
		S.menu == "filters", { strip = "filters" })
	by = by + DROW
	row(cr, x + 4, by, w, sp(C.lavender, "▤") .. "  " .. sp(C.text, "layers"), nil,
		S.layers_open == true, { strip = "layers" })
	by = by + DROW
	sep()
	-- undo | redo
	local hw = math.floor(w / 2)
	local can_u, can_r = #S.undo > 0 or S.text, #S.redo > 0
	row(cr, x + 4, by, hw, sp(can_u and C.text or "#3a4252", "↶ undo"), nil, false, { strip = "undo" })
	row(cr, x + 4 + hw, by, w - hw, sp(can_r and C.text or "#3a4252", "↷ redo"), nil, false, { strip = "redo" })
	by = by + DROW
	sep()
	-- out: the default (⏎), copy only, save only
	local enter = ({ both = "copy + save", copy = "copy", save = "save" })[cfg.enter]
	row(cr, x + 4, by, w, sp(C.green, "\u{f00c}") .. "  " .. sp(C.bright, enter, true), nil, true, { strip = "done", col = C.green })
	by = by + DROW
	row(cr, x + 4, by, w, sp(C.cyan, "\u{f0c5}") .. "  " .. sp(C.text, "copy"), nil, false, { strip = "copy", col = C.cyan })
	by = by + DROW
	row(cr, x + 4, by, w, sp(C.yellow, "\u{f0c7}") .. "  " .. sp(C.text, "save"), nil, false, { strip = "save", col = C.yellow })
	by = by + DROW
	sep()
	row(cr, x + 4, by, w, sp(C.muted, "\u{f013}") .. "  " .. sp(C.text, "settings"), tick("out"), S.menu == "out", { strip = "out" })
	menu_draw.out_y = by; by = by + DROW
	row(cr, x + 4, by, w, sp(C.red, "✕") .. "  " .. sp(C.text, "cancel"), nil, false, { strip = "close", col = C.red })
	if S.menu and menu_draw[S.menu] then
		local a = ease((now() - (S.menu_t or 0)) / T_MENU)
		if a < 1 then
			S.busy = now()
			cr:push_group()
			cr:translate((1 - a) * (side == "left" and 6 or -6), 0)
			menu_draw[S.menu](cr, x, menu_draw[S.menu .. "_y"], side)
			cr:pop_group_to_source()
			cr:paint_with_alpha(a)
		else menu_draw[S.menu](cr, x, menu_draw[S.menu .. "_y"], side) end
	end
end

-- a dropdown beside the dock, on the outer side when there's room
local function menu_box(x, by, side, w, h)
	local mx = (side == "left") and x - w - 6 or x + BW + 6
	if mx + w > S.g.width - 4 then mx = x - w - 6 end
	if mx < 4 then mx = x + BW + 6 end
	local my = clamp(by - 6, 4, S.g.height - h - 4)
	return mx, my
end

local function draw_filters(cr, panel)
	panel_transform = panel
	cr:save()
	cr:translate(panel.x, panel.y)
	cr:scale(panel.scale, panel.scale)
	local target = filter_target()
	local name = target.kind == "background" and "background" or target.name or (TOOL[target.kind] and TOOL[target.kind].name) or target.kind
	filter_panel.draw(cr, 0, 0, {
		colors = C, sp = sp, card = card, row = row, text = text, measure = measure,
		header = function(ctx, x, y, w) header(ctx, x, y, w, "filters", C.lavender) end,
		slider = function(ctx, x, y, fraction, set, id)
			slider(ctx, x, y, 18, fraction, C.lavender, set, { filter_param = id, up = function() S.cp_kind = nil end })
		end,
	}, {
		label = "Target · " .. xesc(name), stack = target.fx or {}, index = S.fx_index,
		tab = S.fx_tab, before = S.filter_before,
		close = function() S.menu = nil; S.filter_before = nil end,
		page = function(tab) S.fx_tab = tab end,
		select = function(i) S.fx_index = i end,
		change = edit_filter,
		compare = function() S.filter_before = not S.filter_before end,
		status = S.filter_error or (has_filters() and not current_filter() and "Applying…" or nil),
	})
	cr:restore()
	panel_transform = nil
end

-- tools as a 2-column grid of glyph + name
menu_draw.font = function(cr, x, by, side)
	local w, h = 210, 30 + #FONTS * 20 + 4
	local mx, my = menu_box(x, by, side, w, h)
	card(cr, mx, my, w, h)
	local yy = my + 6 + header(cr, mx + 8, my + 4, w - 16, "font", C.lavender)
	local cur = font_of(cfg.font)
	for _, f in ipairs(FONTS) do
		yy = yy + row(cr, mx + 4, yy, w - 8,
			"<span font_desc='" .. f.desc .. " 10' foreground='" .. (cur == f and S.col or C.bright) .. "'>Aa</span>  " .. sp(C.text, xesc(f.name)),
			nil, cur == f, { press = function()
				cfg.font = f.desc; save_cfg()
				if S.ss and S.ss.kind == "text" then checkpoint("font"); S.ss.font = f.desc end
				if S.text then S.text.font = f.desc end
				S.menu = nil; play("tick", 0.03)
			end })
	end
end
menu_draw.tool = function(cr, x, by, side)
	local w, h = 186, 30 + #TOOLS * 20 + 4
	local mx, my = menu_box(x, by, side, w, h)
	card(cr, mx, my, w, h)
	local yy = my + 6 + header(cr, mx + 8, my + 4, w - 16, "tool", C.accent)
	for _, t in ipairs(TOOLS) do
		local on = S.tool == t.id
		local g = sp(on and S.col or C.text, t.g)
		local gw = measure(cr, g)
		-- glyphs differ in width: pad each to two cells so the names line up
		local pad = string.rep(" ", math.max(1, math.floor((2 * CHW - gw) / CHW + 0.5) + 1))
		yy = yy + row(cr, mx + 4, yy, w - 8, g .. pad .. sp(on and C.bright or C.text, (t.name:gsub(" / resize", ""))),
			sp(C.empty, t.key), on, { press = function() set_tool(t.id); S.menu = nil; play("tick", 0.03) end })
	end
end

-- brush: colours, a custom colour, thickness, fill
menu_draw.style = function(cr, x, by, side)
	local w, h = 186, 304
	local mx, my = menu_box(x, by, side, w, h)
	card(cr, mx, my, w, h)
	local ix = mx + 10
	local yy = my + 4 + header(cr, mx + 8, my + 4, w - 16, "colour", C.pink)
	-- the palette: 5 × 2, the 10th is the custom colour
	local cells = {}
	for i, c in ipairs(PALETTE) do cells[i] = c end
	cells[10] = cfg.custom
	-- [ ██ ██ ██ ██ ██ ] strips (as in pick): the current one ▐█▌, hovered ones lift
	local br = lerp(C.muted, "#000000", 0.35)
	for rr = 0, 1 do
		local cy = yy + rr * 20
		text(cr, sp(br, "["), ix, cy)
		text(cr, sp(br, "]"), ix + CHW * 16, cy)
		for j = 1, 5 do
			local i = rr * 5 + j
			local c = cells[i]
			local cx = ix + CHW * (1 + (j - 1) * 3)
			local hot = reg(cx, cy - 1, CHW * 3, 19, { press = function() set_col(c); play("tick", 0.03) end })
			local k = hov("sw" .. i, hot)
			local cur = S.col == c
			text(cr, sp(c, (k > 0.5 or cur) and "▐█▌" or " ██"), cx, cy - k * 2)
			if cur then rgb(cr, C.bright); cr:rectangle(cx + CHW * 0.5, cy + 17, CHW * 2, 1); cr:fill() end
		end
	end
	text(cr, sp(C.empty, "1–5"), ix + CHW * 18, yy)
	text(cr, sp(C.empty, "6–0"), ix + CHW * 18, yy + 20)
	yy = yy + 46
	-- custom: saturation / value square + a hue bar, both draggable
	local sw, shh = w - 20, 64
	local hsv = S.hsv
	cr:save()
	rgb(cr, hsv2hex(hsv[1], 1, 1)); cr:rectangle(ix, yy, sw, shh); cr:fill()
	local gx = cairo.LinearPattern(ix, 0, ix + sw, 0)
	gx:add_color_stop_rgba(0, 1, 1, 1, 1); gx:add_color_stop_rgba(1, 1, 1, 1, 0)
	cr:set_source(gx); cr:rectangle(ix, yy, sw, shh); cr:fill()
	local gy = cairo.LinearPattern(0, yy, 0, yy + shh)
	gy:add_color_stop_rgba(0, 0, 0, 0, 0); gy:add_color_stop_rgba(1, 0, 0, 0, 1)
	cr:set_source(gy); cr:rectangle(ix, yy, sw, shh); cr:fill()
	cr:restore()
	local function apply() cfg.custom = hsv2hex(hsv[1], hsv[2], hsv[3]); set_col(cfg.custom) end
	local function sv(px, py) hsv[2] = clamp((px - ix) / sw, 0, 1); hsv[3] = 1 - clamp((py - yy) / shh, 0, 1); apply() end
	reg(ix, yy, sw, shh, { press = sv, drag = sv, cursor = "crosshair" })
	local kx, ky = ix + hsv[2] * sw, yy + (1 - hsv[3]) * shh
	rgb(cr, "#000000"); cr:set_line_width(3); cr:arc(kx, ky, 4, 0, 2 * math.pi); cr:stroke()
	rgb(cr, "#ffffff"); cr:set_line_width(1.5); cr:arc(kx, ky, 4, 0, 2 * math.pi); cr:stroke()
	yy = yy + shh + 6
	local hue = cairo.LinearPattern(ix, 0, ix + sw, 0)
	for i = 0, 6 do
		local r, g, b = gears.color.parse_color(hsv2hex((i / 6) % 1, 1, 1))
		hue:add_color_stop_rgb(i / 6, r, g, b)
	end
	cr:set_source(hue); cr:rectangle(ix, yy, sw, 8); cr:fill()
	local function hset(px) hsv[1] = clamp((px - ix) / sw, 0, 0.999); apply() end
	reg(ix, yy - 3, sw, 14, { press = hset, drag = hset })
	rgb(cr, "#ffffff"); cr:rectangle(ix + hsv[1] * sw - 1, yy - 2, 2, 12); cr:fill()
	yy = yy + 14
	-- hex (click to type) · eyedropper
	local editing = S.edit and S.edit.field == "hex"
	local hexm = editing and (sp(C.bright, "#" .. xesc(S.edit.s)) .. sp(S.col, (now() * 2) % 2 < 1.2 and "█" or " "))
		or sp(C.text, cfg.custom)
	yy = yy + row(cr, mx + 4, yy, w - 8, sp(C.muted, "hex  ") .. hexm, editing and nil or sp(C.empty, "✎"), editing,
		{ press = function() S.edit = { field = "hex", s = "" } end, cursor = "xterm" })
	yy = yy + row(cr, mx + 4, yy, w - 8, sp(C.muted, "pick ") .. sp(S.pick and S.col or C.text, "\u{f1fb}  from screen"), nil, S.pick,
		{ press = function() S.pick = true; S.menu = nil end })
	yy = yy + 4
	yy = yy + header(cr, mx + 8, yy, w - 16, "brush", C.yellow)
	local sw2 = slider(cr, ix, yy + 2, 14, (S.size - 1) / (MAX_SIZE - 1), S.col, function(f) set_size(1 + f * (MAX_SIZE - 1)) end)
	text(cr, sp(C.text, S.size .. "px"), ix + sw2 + 6, yy + 2)
	yy = yy + 22
	row(cr, mx + 4, yy, w - 8, sp(C.muted, "fill ") .. sp(cfg.fill and C.green or C.empty, cfg.fill and "on" or "off"), sp(C.empty, "↻"), cfg.fill,
		{ press = function() cfg.fill = not cfg.fill; save_cfg(); play("tick", 0.03) end })
	yy = yy + 24
	-- a live sample of the current tool with this brush
	local sx0, sx1, sy = ix + 6, ix + sw - 6, yy + 6
	local sample = { kind = S.tool, col = S.col, size = S.size, fill = cfg.fill }
	if S.tool == "rect" or S.tool == "ellipse" or S.tool == "pixelate" then sample.p = { { sx0, sy - 4 }, { sx1, sy + 12 } }; if S.tool == "pixelate" then sample.kind = "rect" end
	elseif S.tool == "text" then sample.p = { { sx0, sy - 8 } }; sample.s = "Aa · hello"; sample.size = math.min(S.size, 6)
	elseif S.tool == "number" then sample.p = { { sx0 + 10, sy + 4 } }; sample.n = 1
	elseif S.tool == "pen" or S.tool == "marker" then
		sample.p = {}
		for i = 0, 20 do sample.p[#sample.p + 1] = { sx0 + (sx1 - sx0) * i / 20, sy + 4 + math.sin(i / 3) * 6 } end
	else sample.kind = S.tool == "move" and "line" or S.tool; sample.p = { { sx0, sy + 10 }, { sx1, sy - 2 } } end
	cr:save(); cr:rectangle(mx, yy - 10, w, 34); cr:clip(); draw_shape(cr, sample); cr:restore()
end

local ENTER = { both = "copy + save", copy = "copy", save = "save" }
local close
local function cycle(list, cur)
	for i, v in ipairs(list) do if v == cur then return list[i % #list + 1] end end
	return list[1]
end
-- output + settings in one menu
menu_draw.out = function(cr, x, by, side)
	local w = 262
	local h = 32 + 4 * 20 + 26 + 7 * 20 + 18
	local mx, my = menu_box(x, by, side, w, h)
	my = clamp(by + DROW - h + 6, 4, math.max(4, S.g.height - h - 4))
	card(cr, mx, my, w, h)
	local yy = my + 6 + header(cr, mx + 8, my + 4, w - 16, "output", C.green)
	local keys = { both = "⏎", copy = "ctrl c", save = "ctrl s" }
	for _, k in ipairs({ "both", "copy", "save" }) do
		yy = yy + row(cr, mx + 2, yy, w - 4, sp(C.text, ENTER[k]), sp(C.empty, cfg.enter == k and "⏎" or keys[k]), false,
			{ press = function() finish(k) end })
	end
	yy = yy + row(cr, mx + 2, yy, w - 4, sp(C.text, "open folder"), sp(C.empty, "→"), false,
		{ press = function() local d = cfg.dir; close(); awful.spawn({ "xdg-open", d }, false) end })
	yy = yy + 6
	yy = yy + header(cr, mx + 8, yy, w - 16, "settings", C.cyan)
	local function lab(s) return sp(C.muted, s .. string.rep(" ", 8 - #s)) end
	local function set(k, v) cfg[k] = v; save_cfg(); play("tick", 0.03) end
	local editing = S.edit and S.edit.field == "dir"
	local dir = editing and (sp(C.bright, xesc(S.edit.s)) .. sp(S.col, (now() * 2) % 2 < 1.2 and "█" or " "))
		or sp(C.text, xesc(tilde(cfg.dir)))
	yy = yy + row(cr, mx + 2, yy, w - 4, lab("save to") .. dir, editing and nil or sp(C.empty, "✎"), editing,
		{ press = function() S.edit = { field = "dir", s = tilde(cfg.dir) } end, cursor = "xterm" })
	yy = yy + row(cr, mx + 2, yy, w - 4, lab("enter") .. sp(C.text, ENTER[cfg.enter]), sp(C.empty, "↻"), false,
		{ press = function() set("enter", cycle({ "both", "copy", "save" }, cfg.enter)) end })
	yy = yy + row(cr, mx + 2, yy, w - 4, lab("name") .. sp(C.text, cfg.name == "date" and "date" or "date + window"), sp(C.empty, "↻"), false,
		{ press = function() set("name", cycle({ "date_window", "date" }, cfg.name)) end })
	yy = yy + row(cr, mx + 2, yy, w - 4, lab("format") .. sp(C.text, cfg.format), sp(C.empty, "↻"), false,
		{ press = function() set("format", cycle({ "png", "jpg" }, cfg.format)) end })
	local lx = mx + 6 + 2.5 * CHW -- (lined up with the rows' content)
	text(cr, lab("dim"), lx, yy + 1)
	local sw = slider(cr, lx + 8 * CHW, yy + 1, 12, (cfg.dim - 0.3) / 0.65, C.lavender,
		function(f) cfg.dim = 0.3 + f * 0.65 end)
	text(cr, sp(C.text, math.floor(cfg.dim * 100 + 0.5) .. "%"), lx + 8 * CHW + sw + 6, yy + 1)
	yy = yy + 20
	yy = yy + row(cr, mx + 2, yy, w - 4, lab("loupe") .. sp(cfg.loupe and C.green or C.empty, cfg.loupe and "on" or "off"), sp(C.empty, "↻"), false,
		{ press = function() set("loupe", not cfg.loupe) end })
	yy = yy + row(cr, mx + 2, yy, w - 4, lab("sound") .. sp(cfg.sound and C.green or C.empty, cfg.sound and "on" or "off"), sp(C.empty, "↻"), false,
		{ press = function() cfg.sound = not cfg.sound; save_cfg() end })
	text(cr, sp(C.empty, editing and "enter keeps it · esc drops it" or "kept between sessions"), lx, yy + 4)
end

-- [ 812 × 430 ] above the selection's corner
local function draw_size(cr, r, extra)
	local edge = lerp(C.accent, "#000000", 0.4)
	-- the selection's size above its top-left corner:  700 × 400 · firefox
	local m = sp(C.bright, r.w .. " × " .. r.h) .. (extra and sp(C.muted, " · " .. xesc(extra)) or "")
	local tw, th = measure(cr, m)
	local x = clamp(r.x - 2, 4, S.g.width - tw - 14)
	local y = r.y - th - 10
	if y < 4 then y = r.y + 6 end
	rgb(cr, "#000000", 0.95); cr:rectangle(x, y, tw + 10, th + 4); cr:fill()
	rgb(cr, C.accent); cr:rectangle(x, y + th + 3, tw + 10, 1); cr:fill()
	text(cr, m, x + 5, y + 2)
end

-- magnifier: 11×11 pixels ×9, a crosshair on the centre pixel, its position and colour
local function draw_loupe(cr)
	local mx, my = math.floor(S.mx), math.floor(S.my)
	local N, Z = 11, 9
	local bw = N * Z
	local x, y = mx + 24, my + 24
	if x + bw + 4 > S.g.width then x = mx - 24 - bw end
	local rh = S.pick and 38 or 20 -- (the colour only matters to the eyedropper)
	if y + bw + rh + 2 > S.g.height then y = my - 24 - bw - rh + 2 end
	rgb(cr, "#000000"); cr:rectangle(x - 2, y - 2, bw + 4, bw + rh); cr:fill()
	cr:save()
	cr:rectangle(x, y, bw, bw); cr:clip()
	cr:translate(x, y); cr:scale(Z, Z)
	cr:set_source_surface(S.img, -(mx - 5), -(my - 5))
	cr:get_source():set_filter(cairo.Filter.NEAREST)
	cr:paint()
	cr:restore()
	rgb(cr, C.accent, 0.35)
	cr:rectangle(x, y + 5 * Z, bw, Z); cr:rectangle(x + 5 * Z, y, Z, bw); cr:fill()
	rgb(cr, C.bright); cr:set_line_width(1)
	cr:rectangle(x + 5 * Z + 0.5, y + 5 * Z + 0.5, Z - 1, Z - 1); cr:stroke()
	text(cr, string.format("%d, %d", mx, my), x + 4, y + bw + 2, C.muted)
	if S.pick then
		local hex = M._pixel(mx, my)
		rgb(cr, hex); cr:rectangle(x + 4, y + bw + 21, 10, 10); cr:fill()
		text(cr, hex, x + 20, y + bw + 18, C.text)
	end
end
function M._pixel(x, y) -- (one pixel at a time: cheap)
	if S and S.img and x >= 0 and y >= 0 and x < S.g.width and y < S.g.height then
		local pb = Gdk.pixbuf_get_from_surface(S.img, x, y, 1, 1)
		local px = pb and pb:get_pixels()
		if px and #px >= 3 then return string.format("#%02x%02x%02x", px:byte(1, 3)) end
	end
	return "#000000"
end

local function draw_hint(cr, msg)
	local edge = lerp(C.accent, "#000000", 0.45)
	local m = sp(C.muted, msg)
	local tw, th = measure(cr, m)
	local x, y = (S.g.width - tw) / 2 - 10, S.g.height - th - 40
	cr:save(); cr:translate(x, y)
	gears.shape.rounded_rect(cr, tw + 20, th + 12, 5)
	rgb(cr, "#000000", 0.95); cr:fill()
	cr:restore()
	text(cr, m, x + 10, y + 6)
end

-- resize handles: the 4 corners and 4 edge midpoints
local function handles(r)
	local x0, y0, x1, y1, xm, ym = r.x, r.y, r.x + r.w, r.y + r.h, r.x + r.w / 2, r.y + r.h / 2
	return { { x0, y0, "l", "t" }, { xm, y0, nil, "t" }, { x1, y0, "r", "t" }, { x1, ym, "r", nil },
		{ x1, y1, "r", "b" }, { xm, y1, nil, "b" }, { x0, y1, "l", "b" }, { x0, ym, "l", nil } }
end
local function handle_at(x, y)
	if S.mode ~= "edit" then return nil end
	for _, h in ipairs(handles(S.sel)) do
		if math.abs(x - h[1]) <= 7 and math.abs(y - h[2]) <= 7 then return h end
	end
end

-- the selection's frame: 2 px, with a slow light running round it
-- the dimmed area gets the config's dot-matrix texture: one faint dot every 5 px
local DOTS
do
	local d = cairo.ImageSurface.create(cairo.Format.ARGB32, 5, 5)
	local dc = cairo.Context.create(d)
	local r, g, b = gears.color.parse_color(C.accent)
	dc:set_source_rgba(r, g, b, 0.11)
	dc:rectangle(0, 0, 1, 1); dc:fill()
	DOTS = cairo.SurfacePattern.create(d)
	DOTS:set_extend(cairo.Extend.REPEAT)
end

-- the selection's frame: a hairline edge, thick corner brackets that breathe a little, and a
-- soft light gliding round the edge
local function perim_point(r, d)
	local P = 2 * (r.w + r.h)
	d = d % P
	if d < r.w then return r.x + d, r.y end
	d = d - r.w
	if d < r.h then return r.x + r.w, r.y + d end
	d = d - r.h
	if d < r.w then return r.x + r.w - d, r.y + r.h end
	return r.x, r.y + r.h - (d - r.w)
end
local function frame(cr, r, live)
	local t = now()
	local col = live and C.accent or lerp(C.accent, "#000000", 0.25)
	-- hairline
	rgb(cr, col, live and 0.55 or 0.45); cr:set_line_width(1)
	cr:rectangle(r.x - 0.5, r.y - 0.5, r.w + 1, r.h + 1); cr:stroke()
	-- corner brackets (the resize grips), breathing a few px
	local L = math.min(18, r.w / 2, r.h / 2)
	local o = 2
	rgb(cr, live and lerp(col, C.bright, 0.25) or col)
	cr:set_line_width(3)
	cr:set_line_cap(cairo.LineCap.SQUARE)
	cr:set_line_join(cairo.LineJoin.MITER)
	local x0, y0, x1, y1 = r.x - o, r.y - o, r.x + r.w + o, r.y + r.h + o
	for _, c in ipairs({ { x0, y0, 1, 1 }, { x1, y0, -1, 1 }, { x1, y1, -1, -1 }, { x0, y1, 1, -1 } }) do
		cr:move_to(c[1] + c[3] * L, c[2]); cr:line_to(c[1], c[2]); cr:line_to(c[1], c[2] + c[4] * L)
	end
	cr:stroke()
	-- edge-midpoint grips: short ticks just outside the edge
	if live then
		cr:set_line_width(3)
		local mx, my = r.x + r.w / 2, r.y + r.h / 2
		if r.w > 60 then cr:move_to(mx - 6, y0); cr:line_to(mx + 6, y0); cr:move_to(mx - 6, y1); cr:line_to(mx + 6, y1) end
		if r.h > 60 then cr:move_to(x0, my - 6); cr:line_to(x0, my + 6); cr:move_to(x1, my - 6); cr:line_to(x1, my + 6) end
		cr:stroke()
	end
	cr:set_line_cap(cairo.LineCap.BUTT)
end

local function draw_capture(cr, t, paint_image)
	local s = S.sel
	cr:save()
	cr:rectangle(s.x, s.y, s.w, s.h); cr:clip()
	if paint_image then
		cr:set_source_surface(S.img, 0, 0)
		cr:paint()
	end
	local result = not S.filter_before and has_filters() and (current_filter()
		or S.menu == "filters" and S.filtered and S.filtered.rect == filter_rect() and S.filtered.surface)
	if result then
		cr:set_source_surface(result, s.x, s.y)
		cr:paint()
	else
		for _, node in ipairs(S.shapes) do layers.paint(node, function(sh) draw_shape(cr, sh) end) end
	end
	if S.live then draw_shape(cr, S.live) end
	if S.ghost then
		local a = 1 - ease((t - S.ghost.t) / 0.16)
		if a > 0 then
			S.busy = t
			cr:push_group(); draw_shape(cr, S.ghost.sh); cr:pop_group_to_source(); cr:paint_with_alpha(a)
		else S.ghost = nil end
	end
	if S.text then draw_shape(cr, S.text, (t * 2) % 2 < 1.2) end
	cr:restore()
end

function canvas:fit(_, w, h) return w, h end
function canvas:draw(_, cr, W, H)
	if not S then return end
	Rnext = {}
	CHW = CHW or measure(cr, "x")
	local t = now()
	cr:set_source_surface(S.img, 0, 0)
	cr:paint()
	if S.menu == "filters" and S.sel and not S.closing then
		local panel, preview = filter_panel.layout(S.sel, W, H)
		rgb(cr, "#000000", preview == S.sel and cfg.dim or 1); cr:paint()
		cr:save()
		cr:translate(preview.x, preview.y)
		cr:scale(preview.w / S.sel.w, preview.h / S.sel.h)
		cr:translate(-S.sel.x, -S.sel.y)
		draw_capture(cr, t, true)
		cr:restore()
		frame(cr, preview, false)
		draw_filters(cr, panel)
		R = Rnext
		return
	end
	-- The frozen desktop stays visible while the overlay opens and closes.
	local k = ease((t - S.t0) / T_IN) * (S.closing and (1 - ease((t - S.closing) / T_OUT)) or 1)
	local hi = S.sel or S.hover
	if S.sel then draw_capture(cr, t) end
	-- dim everything but the selection (or the window under the pointer)
	cr:new_path()
	cr:set_fill_rule(cairo.FillRule.EVEN_ODD)
	cr:rectangle(0, 0, W, H)
	if hi then cr:rectangle(hi.x, hi.y, hi.w, hi.h) end
	cr:set_source_rgba(0, 0, 0, cfg.dim * k)
	cr:fill_preserve()
	cr:save(); cr:clip(); cr:set_source(DOTS); cr:paint_with_alpha(k); cr:restore()
	cr:new_path()
	cr:set_fill_rule(cairo.FillRule.WINDING)
	-- the capture flash: the selection blinks white for a moment
	if S.flash and S.sel then
		local f = 1 - ease((t - S.flash) / 0.12)
		if f > 0 then rgb(cr, "#ffffff", 0.32 * f); cr:rectangle(S.sel.x, S.sel.y, S.sel.w, S.sel.h); cr:fill() end
	end
	-- everything drawn from here on (frame, labels, dock, hints) fades with k (a layer only while fading)
	local fading = k < 1
	if fading then cr:push_group() end
	if S.mode == "select" and not S.drag then
		rgb(cr, C.accent, 0.22)
		cr:rectangle(0, math.floor(S.my), W, 1); cr:rectangle(math.floor(S.mx), 0, 1, H); cr:fill()
	end
	if hi then
		frame(cr, hi, S.sel ~= nil)
		if S.mode == "edit" and not S.closing then draw_selected(cr) end
		if S.mode == "edit" then
		end
		draw_size(cr, hi, not S.sel and S.hover and S.hover.name or nil)
	end
	if S.mode == "edit" and not S.closing then
		local over_ui = region_at(S.mx, S.my)
		-- the brush size ring at the pointer (after a scroll / size change)
		local ra = S.ring_t and (1 - ease((t - S.ring_t - 0.35) / 0.25)) or 0
		if ra > 0 and not over_ui then
			S.busy = t
			local rr = math.max(2, S.size / 2 + (S.tool == "marker" and S.size + 4 or 0))
			cr:new_path()
			rgb(cr, "#000000", 0.6 * ra); cr:set_line_width(3); cr:arc(S.mx, S.my, rr, 0, 2 * math.pi); cr:stroke()
			rgb(cr, S.col, ra); cr:set_line_width(1.5); cr:arc(S.mx, S.my, rr, 0, 2 * math.pi); cr:stroke()
			text(cr, sp(S.col, S.size .. "px"), S.mx + rr + 6, S.my - 8)
		elseif inside(S.sel, S.mx, S.my) and not over_ui and not S.menu and not S.text and S.tool ~= "move" and not handle_at(S.mx, S.my) then
			-- a badge by the crosshair: the tool, in its colour
			local m = sp(S.col, TOOL[S.tool].g)
			local tw, th = measure(cr, m)
			local bx, by = S.mx + 12, S.my + 12
			rgb(cr, "#000000", 0.85); cr:rectangle(bx, by, tw + 8, th + 2); cr:fill()
			rgb(cr, S.col); cr:rectangle(bx, by + th + 1, tw + 8, 1); cr:fill()
			text(cr, m, bx + 4, by + 1)
		end
	end
	if S.mode == "edit" then
		-- the dock pops in beside the selection
		local a = ease((t - (S.sel_t or 0)) / T_UI)
		if a < 1 then
			cr:push_group()
			cr:translate(0, (1 - a) * 6)
			draw_layers(cr)
			draw_dock(cr)
			cr:pop_group_to_source()
			cr:paint_with_alpha(a)
		else draw_layers(cr); draw_dock(cr) end
	else
		cr:save()
		cr:translate(0, (1 - k) * 8)
		draw_hint(cr, "drag a region · click a window · space whole screen · esc cancel")
		cr:restore()
	end
	if S.pick then draw_hint(cr, "click to pick a colour · esc stops") end
	if cfg.loupe and not S.closing and (S.pick or S.mode == "select" or (S.drag and (S.drag.kind == "resize" or S.drag.kind == "new"))) then draw_loupe(cr) end
	if fading then cr:pop_group_to_source(); cr:paint_with_alpha(k) end
	R = S.closing and {} or Rnext
end

-- ── output ──
local function render_out()
	local s = S.sel
	local out = cairo.ImageSurface.create(cairo.Format.RGB24, s.w, s.h)
	local cr = cairo.Context.create(out)
	cr:translate(-s.x, -s.y)
	cr:set_source_surface(S.img, 0, 0)
	cr:paint()
	local result = current_filter()
	if result and has_filters() then
		cr:set_source_surface(result, s.x, s.y)
		cr:paint()
	else
		for _, node in ipairs(S.shapes) do layers.paint(node, function(sh) draw_shape(cr, sh) end) end
	end
	return out
end

local function commit_text()
	if S.text then
		local t = S.text
		S.text = nil
		local slot = S.text_slot
		S.text_slot = nil
		if slot then
			if t.s ~= "" and slot.parent then
				table.insert(slot.parent, slot.index, t)
				S.ss, S.target = t, t
			end
			refresh_filter()
		elseif t.s ~= "" then add_shape(t) end
	end
end
local function cancel_text()
	local slot = S.text_slot
	S.text, S.text_slot = nil, nil
	if slot and slot.parent then
		table.insert(slot.parent, slot.index, slot.original)
		S.ss, S.target = slot.original, slot.original
		refresh_filter()
	end
end

finish = function(what)
	if not S or not S.sel or S.sel.w < 2 or S.sel.h < 2 then return end
	commit_text()
	if has_filters() and not current_filter() then
		S.filter_output, S.filter_error = what, nil
		if filter_timer.started then filter_timer:stop() end
		render_filter()
		return
	end
	local out = render_out()
	local w, h, label = S.sel.w, S.sel.h, S.label or "region"
	S.flash = now()
	close(true)
	local save = what ~= "copy"
	local path
	if save then
		local dir = cfg.dir:gsub("/+$", "") .. "/"
		gears.filesystem.make_directories(dir)
		local name = os.date("%Y-%m-%d_%H-%M-%S") .. (cfg.name == "date" and "" or ("_" .. label:gsub("[^%w%-]+", "-"):lower()))
		path = dir .. name .. "." .. cfg.format
		if cfg.format == "jpg" then
			local pb = Gdk.pixbuf_get_from_surface(out, 0, 0, w, h)
			pcall(function() pb:savev(path, "jpeg", { "quality" }, { "92" }) end)
		else
			out:write_to_png(path)
		end
	end
	if what ~= "save" then
		local src = path
		if not save or cfg.format ~= "png" then out:write_to_png(TMP); src = TMP end
		local ok, ui = pcall(require, "configuration.clip_ui")
		if ok and ui.hush then ui.hush(3) end
		awful.spawn({ "xclip", "-selection", "clipboard", "-t", "image/png", "-i", src }, false)
	end
	play("screenshot")
	local ok, ui = pcall(require, "configuration.clip_ui")
	if ok and ui.card then
		local title = what == "copy" and "Snap copied" or what == "save" and "Snap saved" or "Snap copied &amp; saved"
		local body = sp(C.text, w .. " × " .. h) .. sp(C.muted, " · " .. xesc(label)) .. "\n"
			.. sp(C.muted, save and ("→ " .. xesc(tilde(cfg.dir))) or "not saved")
		ui.card({ col = C.accent, app = "Snap", title = title, body = body, right = os.date("%H:%M"), img = out })
	end
end

-- ── editing drawn elements ──
-- history: snapshots of the element list (cheap: a few tables), so moves / resizes / deletes /
-- recolours all undo the same way as drawing does
local function deep(t)
	if type(t) ~= "table" then return t end
	local o = {}
	for k, v in pairs(t) do o[k] = deep(v) end
	return o
end
local function snapshot()
	local target
	for i, row in ipairs(layers.rows(S.shapes)) do
		if row.node == filter_target() then target = i; break end
	end
	return { shapes = deep(S.shapes), background = deep(S.background), num = S.num, target = target }
end
-- `kind` coalesces a burst of the same change (a slider drag, scrolling the size) into one step
checkpoint = function(kind)
	refresh_filter()
	local t = now()
	if kind and S.cp_kind == kind and t - (S.cp_t or 0) < 0.8 then S.cp_t = t; return end
	S.cp_kind, S.cp_t = kind, t
	S.undo[#S.undo + 1] = snapshot()
	if #S.undo > 200 then table.remove(S.undo, 1) end
	S.redo = {}
end
local function restore(snap)
	S.shapes, S.num, S.background = snap.shapes, snap.num, snap.background
	local row = snap.target and layers.rows(S.shapes)[snap.target]
	S.target = row and row.node or nil
	S.ss = S.target and S.target.p and not S.target.hidden and S.target or nil
	S.layer_marks, S.ghost, S.filter_before = {}, nil, nil
	S.fx_index, S.fx_tab = 1, "stack"
	refresh_filter()
end
local function undo()
	commit_text()
	local snap = table.remove(S.undo)
	if not snap then return end
	S.redo[#S.redo + 1] = snapshot()
	restore(snap)
	S.cp_kind = nil
	play("tick", 0.03)
end
local function redo()
	local snap = table.remove(S.redo)
	if not snap then return end
	S.undo[#S.undo + 1] = snapshot()
	restore(snap)
	S.cp_kind = nil
	play("tick", 0.03)
end
add_shape = function(sh)
	checkpoint()
	local target = S.target
	local parent = target and (target.children or layers.find(S.shapes, target)) or S.shapes
	table.insert(parent or S.shapes, sh)
	S.ss, S.target, S.layer_marks = sh, sh, {}
end

local function num_r(sh) return 9 + sh.size * 1.1 end
local function bbox(sh)
	local p, k = sh.p, sh.kind
	if k == "number" then local r = num_r(sh); return { x = p[1][1] - r, y = p[1][2] - r, w = 2 * r, h = 2 * r } end
	if k == "text" then return { x = p[1][1], y = p[1][2], w = sh._bw or 20, h = sh._bh or 16 } end
	local x0, y0, x1, y1 = math.huge, math.huge, -math.huge, -math.huge
	for _, q in ipairs(p) do
		x0, y0, x1, y1 = math.min(x0, q[1]), math.min(y0, q[2]), math.max(x1, q[1]), math.max(y1, q[2])
	end
	return { x = x0, y = y0, w = x1 - x0, h = y1 - y0 }
end
local function seg_dist(px, py, ax, ay, bx, by)
	local dx, dy = bx - ax, by - ay
	local l2 = dx * dx + dy * dy
	local t = l2 > 0 and clamp(((px - ax) * dx + (py - ay) * dy) / l2, 0, 1) or 0
	return math.sqrt((px - ax - t * dx) ^ 2 + (py - ay - t * dy) ^ 2)
end
-- the topmost element under a point
local function shape_at(x, y)
	local hidden_depth
	for _, layer in ipairs(layers.rows(S.shapes)) do
		local sh = layer.node
		if hidden_depth and layer.depth > hidden_depth then goto next_layer end
		hidden_depth = sh.hidden and layer.depth or nil
		if sh.hidden then goto next_layer end
		if not sh.p then goto next_layer end
		local k, p = sh.kind, sh.p
		local tol = sh.size / 2 + 6
		if k == "line" or k == "arrow" then
			if seg_dist(x, y, p[1][1], p[1][2], p[2][1], p[2][2]) <= tol then return sh end
		elseif k == "pen" or k == "marker" then
			if k == "marker" then tol = tol + sh.size + 4 end
			for j = 2, #p do if seg_dist(x, y, p[j - 1][1], p[j - 1][2], p[j][1], p[j][2]) <= tol then return sh end end
			if #p == 1 and math.abs(x - p[1][1]) + math.abs(y - p[1][2]) <= tol then return sh end
		elseif (k == "rect" or k == "ellipse") and not sh.fill then
			local b = bbox(sh)
			local inner = { x = b.x + tol, y = b.y + tol, w = b.w - 2 * tol, h = b.h - 2 * tol }
			if inside({ x = b.x - tol, y = b.y - tol, w = b.w + 2 * tol, h = b.h + 2 * tol }, x, y)
				and not (inner.w > 0 and inner.h > 0 and inside(inner, x, y)) then return sh end
		else
			local b = bbox(sh)
			if inside({ x = b.x - 4, y = b.y - 4, w = b.w + 8, h = b.h + 8 }, x, y) then return sh end
		end
		::next_layer::
	end
end
-- grips of the selected element: lines / arrows get their two ends, text and numbers their
-- corners (they scale evenly), everything else corners + edge midpoints
local function grips(sh)
	if sh.kind == "line" or sh.kind == "arrow" then
		return { { sh.p[1][1], sh.p[1][2], ["end"] = 1 }, { sh.p[2][1], sh.p[2][2], ["end"] = 2 } }
	end
	local b = bbox(sh)
	local pad = (sh.kind == "pen" or sh.kind == "marker") and sh.size / 2 + 3 or 3
	local r = { x = b.x - pad, y = b.y - pad, w = b.w + 2 * pad, h = b.h + 2 * pad }
	local hs = handles(r)
	if sh.kind == "text" or sh.kind == "number" then return { hs[1], hs[3], hs[5], hs[7] } end
	return hs
end
local function grip_at(x, y)
	if not S.ss then return nil end
	for _, g in ipairs(grips(S.ss)) do
		if math.abs(x - g[1]) <= 7 and math.abs(y - g[2]) <= 7 then return g end
	end
end
-- map an element from one box onto another
local function refit(sh, orig, ob, nb)
	local sx, sy = nb.w / math.max(1, ob.w), nb.h / math.max(1, ob.h)
	if sh.kind == "text" then
		local f0 = 9 + orig.size * 1.6
		sh.size = clamp((f0 * sy - 9) / 1.6, 0.5, 60)
		sh.p[1] = { nb.x, nb.y }
	elseif sh.kind == "number" then
		local r = num_r(orig) * math.min(sx, sy)
		sh.size = clamp((r - 9) / 1.1, 0, 40)
		sh.p[1] = { nb.x + nb.w / 2, nb.y + nb.h / 2 }
	else
		for i, q in ipairs(orig.p) do
			sh.p[i] = { nb.x + (q[1] - ob.x) * sx, nb.y + (q[2] - ob.y) * sy }
		end
	end
end
local function delete_selected()
	if not S.ss then return end
	checkpoint()
	local parent, at = layers.find(S.shapes, S.ss)
	if parent then table.remove(parent, at) end
	S.ghost = { sh = S.ss, t = now() }
	S.ss, S.target, S.layer_marks = nil, nil, {}
	play("tick", 0.03)
end
local function nudge_selected(dx, dy)
	checkpoint("nudge")
	for _, q in ipairs(S.ss.p) do q[1], q[2] = q[1] + dx, q[2] + dy end
end

-- the selected element: a faint box, round grips, and a tiny inspector chip above it
local KIND_G = { line = "╱", arrow = "↗", rect = "□", ellipse = "○", pen = "✎", marker = "▌", text = "T", number = "①", pixelate = "▦" }
-- ── layers: everything drawn, newest on top, opposite the dock ──
--   click a row: select it (the inspector edits it) · drag it: move it in the stack · ✕ / del: delete
--   hovering a row outlines that element on the picture
local LW, LMAX = 244, 10
local function layer_label(node)
	if node.name then return node.name end
	if node.kind == "text" then return '"' .. node.s:gsub("\n", " ") .. '"' end
	if node.kind == "number" then return "#" .. tostring(node.n) end
	return (TOOL[node.kind] and TOOL[node.kind].name) or node.kind
end
local function select_layer(node)
	S.target, S.ss = node, node.p and not node.hidden and node or nil
end
local function open_effects(node)
	commit_text()
	select_layer(node)
	S.menu, S.fx_index = "filters", 1
	S.fx_tab = #(node.fx or {}) > 0 and "stack" or "add"
end
local function group_layers()
	local target = filter_target()
	local parent, index = layers.find(S.shapes, target)
	if not parent then return end
	if target.children and not next(S.layer_marks) then
		-- Ungrouping a filtered composite would change the effect's scope.
		if #(target.fx or {}) > 0 then play("error"); return end
		for _, child in ipairs(target.children) do
			if child.kind == "adjustment" and #(child.fx or {}) > 0 then play("error"); return end
		end
		checkpoint()
		table.remove(parent, index)
		for i, child in ipairs(target.children) do table.insert(parent, index + i - 1, child) end
		select_layer(target.children[#target.children] or S.background)
		return
	end
	checkpoint()
	local group = { kind = "group", name = "group", children = {} }
	for i = #parent, 1, -1 do
		local node = parent[i]
		if node == target or S.layer_marks[node] then
			table.insert(group.children, 1, table.remove(parent, i))
			index = i
		end
	end
	table.insert(parent, index, group)
	S.layer_marks = {}
	select_layer(group)
end
local function adjust_layer()
	commit_text()
	local target = filter_target()
	local parent, index = layers.find(S.shapes, target)
	if target.children then parent, index = target.children, #target.children end
	parent, index = parent or S.shapes, index or 0
	checkpoint()
	local node = { kind = "adjustment", name = "adjustment" }
	table.insert(parent, index + 1, node)
	open_effects(node)
end
local function remove_layer(node)
	local parent, index = layers.find(S.shapes, node)
	if not parent then return end
	checkpoint()
	table.remove(parent, index)
	S.target, S.ss, S.layer_marks = nil, nil, {}
end
draw_layers = function(cr)
	S.lhover = nil
	if S.layers_open == false or (not S.layers_open and #S.shapes == 0) then return end
	local entries = layers.rows(S.shapes)
	entries[#entries + 1] = { node = S.background, depth = 0 }
	local dx, _, side = dock_pos()
	local shown = math.min(#entries, LMAX)
	local h = 113 + shown * 20
	local x = side == "right" and S.sel.x - LW - 9 or S.sel.x + S.sel.w + 9
	if x < 4 or x + LW > S.g.width - 4 then
		x = dx - LW - 6 >= 4 and dx - LW - 6 or dx + DW + 6
	end
	x = clamp(x, 4, math.max(4, S.g.width - LW - 4))
	local y = clamp(S.sel.y, 4, math.max(4, S.g.height - h - 4))
	card(cr, x, y, LW, h)
	reg(x, y, LW, h, { layer_panel = true })
	local yy = y + 6 + header(cr, x + 8, y + 4, LW - 16, "layers", C.lavender)
	local hw = (LW - 8) / 2
	local current = filter_target()
	local label = current.children and not next(S.layer_marks) and "ungroup" or "group"
	row(cr, x + 4, yy, hw, sp(C.lavender, label), nil, false, { press = group_layers, control = "layer_group" })
	row(cr, x + 4 + hw, yy, hw, sp(C.lavender, "+ adjustment"), nil, false, { press = adjust_layer, control = "layer_adjust" })
	yy = yy + 20
	row(cr, x + 4, yy, hw, sp(C.cyan, "filters"), nil, false,
		{ press = function() open_effects(filter_target()) end, control = "layer_filters" })
	row(cr, x + 4 + hw, yy, hw, sp(C.muted, current.hidden and "show" or "hide"), nil, current.hidden, { press = function()
		local node = filter_target()
		if node == S.background then return end
		checkpoint()
		node.hidden = not node.hidden
		if node.hidden then S.ss = nil elseif node.p then S.ss = node end
	end, control = "layer_visibility" })
	yy = yy + 20
	local renaming = S.edit and S.edit.field == "layer"
	local rename = renaming and S.edit.s or "rename"
	local tail = utf8.offset(rename, -8, #rename + 1)
	if tail and tail > 1 then rename = "…" .. rename:sub(tail) end
	row(cr, x + 4, yy, hw, sp(C.muted, xesc(rename) .. (renaming and "▏" or "")), nil, renaming, {
		cursor = "xterm", press = function()
			local node = filter_target()
			if node ~= S.background and not S.edit then S.edit = { field = "layer", node = node, s = layer_label(node) } end
		end, control = "layer_rename",
	})
	row(cr, x + 4 + hw, yy, hw, sp(C.red, "delete"), nil, false,
		{ press = function() remove_layer(filter_target()) end, control = "layer_delete" })
	yy = yy + 20
	local first = clamp(S.layer_scroll or 1, 1, math.max(1, #entries - shown + 1))
	local top = yy
	for i = first, first + shown - 1 do
		local entry = entries[i]
		local node = entry.node
		local on = current == node or S.layer_marks[node]
		local icon = node.children and "▣" or node.kind == "adjustment" and "◐" or KIND_G[node.kind] or "▧"
		local suffix = node.hidden and sp(C.muted, "hide") or #(node.fx or {}) > 0 and sp(C.lavender, tostring(#node.fx) .. " fx") or nil
		local label_text = layer_label(node)
		local width = math.max(5, 14 - 2 * entry.depth)
		local trim = utf8.offset(label_text, width + 1)
		if trim then label_text = label_text:sub(1, trim - 1) .. "…" end
		local indent = string.rep(" ", math.min(3, entry.depth) * 2)
		if inside({ x = x + 4, y = yy, w = LW - 8, h = 19 }, S.mx, S.my) and node.p then S.lhover = node end
		row(cr, x + 4, yy, LW - 8, sp(node.col or C.lavender, indent .. icon) .. " " .. sp(node.hidden and C.muted or C.text, xesc(label_text)),
			suffix, on, {
				layer_panel = true, layer_node = node,
				press = function(_, py)
					commit_text()
					if S.shift and entry.parent then
						if current ~= S.background and not next(S.layer_marks) then S.layer_marks[current] = true end
						S.layer_marks[node] = not S.layer_marks[node] or nil
					else S.layer_marks = {} end
					select_layer(node)
					S.ldrag = not S.shift and entry.parent and { y = py, start = py } or nil
					S.menu = nil
				end,
				drag = function(_, py) if S.ldrag then S.ldrag.y = py end end,
				up = function(_, py)
					local drag = S.ldrag
					S.ldrag = nil
					if not drag or math.abs(py - drag.start) < 5 then return end
					local slot = entries[clamp(first + math.floor((py - top) / 20), first, first + shown - 1)]
					if slot.parent == entry.parent and slot.node ~= node then
						checkpoint()
						table.remove(entry.parent, entry.index)
						table.insert(entry.parent, slot.index, node)
					end
				end,
			})
		yy = yy + 20
	end
	local hint = #entries > shown and "scroll · shift-click to group" or "shift-click to group · drag to order"
	text(cr, sp(C.muted, hint), x + 10, yy + 5)
	if S.lhover and S.lhover ~= S.ss then
		local b = bbox(S.lhover)
		rgb(cr, C.bright, 0.55); cr:set_line_width(1)
		cr:rectangle(math.floor(b.x - 4) + 0.5, math.floor(b.y - 4) + 0.5, math.floor(b.w + 8), math.floor(b.h + 8)); cr:stroke()
	end
end
draw_selected = function(cr)
	local sh = S.ss
	if not sh then return end
	local b = bbox(sh)
	if sh.kind ~= "line" and sh.kind ~= "arrow" then
		rgb(cr, C.bright, 0.35); cr:set_line_width(1)
		local pad = (sh.kind == "pen" or sh.kind == "marker") and sh.size / 2 + 3 or 3
		cr:rectangle(math.floor(b.x - pad) + 0.5, math.floor(b.y - pad) + 0.5, math.floor(b.w + 2 * pad), math.floor(b.h + 2 * pad)); cr:stroke()
	end
	for _, g in ipairs(grips(sh)) do
		rgb(cr, "#000000", 0.8); cr:arc(g[1], g[2], 5, 0, 2 * math.pi); cr:fill()
		rgb(cr, C.bright); cr:arc(g[1], g[2], 3.2, 0, 2 * math.pi); cr:fill()
	end
	if S.drag and (S.drag.kind == "sedit") then return end
	-- inspector: kind · colour · ‹ size › · ✕
	local edge = lerp(sh.col, "#000000", 0.4)
	local parts = {
		{ m = sp(sh.col, KIND_G[sh.kind] or "·"), w = 22 },
		{ m = "", w = 20, dot = true, press = function() S.menu = "style"; S.menu_t = now(); S.hsv = { hex2hsv(cfg.custom) } end },
		{ m = sp(C.muted, "‹"), w = 14, press = function() checkpoint("size"); sh.size = math.max(0.5, sh.size - 1); S.ring_t = now() end },
		{ m = sp(C.text, (math.floor(sh.size + 0.5)) .. "px"), w = 34 },
		{ m = sp(C.muted, "›"), w = 14, press = function() checkpoint("size"); sh.size = math.min(60, sh.size + 1); S.ring_t = now() end },
		{ m = sp(lerp(C.red, "#000000", 0.1), "✕"), w = 22, press = delete_selected },
	}
	if sh.kind == "pixelate" then table.remove(parts, 5); table.remove(parts, 4); table.remove(parts, 3); table.remove(parts, 2) end
	local w = 8
	for _, q in ipairs(parts) do w = w + q.w end
	local x = clamp(b.x + b.w / 2 - w / 2, S.sel.x, S.sel.x + S.sel.w - w)
	local y = b.y - 34
	if y < S.sel.y + 2 then y = b.y + b.h + 12 end
	card(cr, x, y, w, 22)
	rgb(cr, sh.col); cr:rectangle(x, y + 21, w, 1); cr:fill()
	local cx = x + 4
	for i, q in ipairs(parts) do
		local hot = q.press and reg(cx, y + 1, q.w, 20, { press = q.press, inspector = true })
		local k = q.press and hov("insp" .. i, hot) or 0
		if k > 0 then rgb(cr, "#24243c", k); cr:rectangle(cx, y + 2, q.w, 18); cr:fill() end
		if q.dot then
			rgb(cr, sh.col); cr:arc(cx + q.w / 2, y + 11, 5, 0, 2 * math.pi); cr:fill()
			rgb(cr, edge); cr:set_line_width(1); cr:arc(cx + q.w / 2, y + 11, 5.5, 0, 2 * math.pi); cr:stroke()
		else
			local tw, th = measure(cr, q.m)
			text(cr, q.m, cx + (q.w - tw) / 2, y + 11 - th / 2)
		end
		cx = cx + q.w
	end
end

-- ── input ──
local function select_rect(r, label)
	S.sel = { x = r.x, y = r.y, w = r.w, h = r.h }
	S.sel_t = now()
	S.label = label
	S.mode, S.hover = "edit", nil
	refresh_filter()
	play("tick", 0.03)
end
local function full_rect() return { x = 0, y = 0, w = S.g.width, h = S.g.height } end
local function window_at(x, y)
	for _, wn in ipairs(S.wins) do if inside(wn, x, y) then return wn end end
end
local function constrain(kind, x0, y0, x, y)
	if not S.shift then return x, y end
	local dx, dy = x - x0, y - y0
	if kind == "line" or kind == "arrow" then
		local a = math.floor(math.atan(dy, dx) / (math.pi / 4) + 0.5) * (math.pi / 4)
		local len = math.sqrt(dx * dx + dy * dy)
		return x0 + math.cos(a) * len, y0 + math.sin(a) * len
	elseif kind == "rect" or kind == "ellipse" or kind == "pixelate" then
		local m = math.max(math.abs(dx), math.abs(dy))
		return x0 + (dx < 0 and -m or m), y0 + (dy < 0 and -m or m)
	end
	return x, y
end
local function set_cursor()
	if S.drag then return end
	local c = "crosshair"
	local r = region_at(S.mx, S.my)
	local g = S.mode == "edit" and grip_at(S.mx, S.my)
	if r then c = r.cursor or "left_ptr"
	elseif S.menu == "filters" then c = "left_ptr"
	elseif g then
		c = g["end"] and "fleur" or ((g[3] and g[4]) and ((g[3] == "l") == (g[4] == "t") and "top_left_corner" or "top_right_corner")
			or g[3] and "sb_h_double_arrow" or "sb_v_double_arrow")
	elseif S.mode == "edit" and (S.tool == "move" or S.ctrl) and inside(S.sel, S.mx, S.my) and shape_at(S.mx, S.my) then c = "fleur"
	elseif S.mode == "edit" then
		local h = handle_at(S.mx, S.my)
		if h then
			c = (h[3] and h[4]) and ((h[3] == "l") == (h[4] == "t") and "top_left_corner" or "top_right_corner")
				or h[3] and "sb_h_double_arrow" or "sb_v_double_arrow"
		elseif S.tool == "move" and inside(S.sel, S.mx, S.my) then c = "fleur"
		elseif S.tool == "text" and inside(S.sel, S.mx, S.my) then c = "xterm" end
	end
	if ov.cursor ~= c then ov.cursor = c end
end
local function end_edit(keep)
	local e = S.edit
	S.edit = nil
	if not e or not keep then return end
	if e.field == "hex" then
		local h = e.s:lower():gsub("[^%x]", "")
		if #h == 3 then h = h:gsub(".", "%0%0") end
		if #h == 6 then cfg.custom = "#" .. h; S.hsv = { hex2hsv(cfg.custom) }; set_col(cfg.custom) end
	elseif e.field == "dir" then
		local d = e.s:gsub("^~", HOME):gsub("/+$", "")
		if d ~= "" then cfg.dir = d; save_cfg() end
	elseif e.field == "layer" then
		local name = e.s:match("^%s*(.-)%s*$")
		if name ~= "" and name ~= e.node.name then checkpoint(); e.node.name = name end
	end
end

local function press(b, x, y)
	if S.pick then
		if b == 1 then
			cfg.custom = M._pixel(math.floor(x), math.floor(y)); S.hsv = { hex2hsv(cfg.custom) }; set_col(cfg.custom)
			play("tick", 0.03)
		end
		S.pick, S.menu = false, "style"
		return
	end
	if b == 3 then
		if S.edit then end_edit(false)
		elseif S.menu then S.menu, S.filter_before = nil, nil
		elseif S.text then cancel_text()
		elseif S.mode == "edit" then
			S.mode, S.sel, S.shapes, S.undo, S.redo, S.num, S.label, S.ss = "select", nil, {}, {}, {}, 1, nil, nil
			S.background, S.filter_output = { kind = "background", fx = {} }, nil
			S.target, S.layer_marks = nil, {}
			refresh_filter()
			S.hover = window_at(x, y)
		else close() end
		return
	end
	if b == 4 or b == 5 then
		if S.menu == "filters" then return end
		local r = region_at(x, y)
		if r and r.layer_panel then
			S.layer_scroll = clamp((S.layer_scroll or 1) + (b == 4 and -1 or 1), 1, math.max(1, #layers.rows(S.shapes) + 2 - LMAX))
		elseif r and r.strip == "tool" then cycle_tool(b == 4 and -1 or 1); play("tick", 0.02)
		elseif S.ss and (r and r.inspector or (not r and shape_at(x, y) == S.ss)) then -- resize the selected element
			checkpoint("size"); S.ss.size = clamp(S.ss.size + (b == 4 and 1 or -1), 0.5, 60); S.ring_t = now()
		elseif S.mode == "edit" then set_size(S.size + (b == 4 and 1 or -1)); save_cfg() end
		return
	end
	if b ~= 1 then return end
	local r = region_at(x, y)
	if S.edit and not (r and r.cursor == "xterm") then end_edit(true) end
	if r then
		if r.strip then
			local id = r.strip
			if id == "undo" then undo() elseif id == "redo" then redo()
			elseif id == "close" then close()
			elseif id == "done" then finish(cfg.enter)
			elseif id == "copy" then finish("copy")
			elseif id == "save" then finish("save")
			elseif id == "layers" then
				S.layers_open = not (S.layers_open == true or S.layers_open == nil and #S.shapes > 0)
				S.menu = nil
			elseif id == "text" then commit_text(); set_tool(S.tool == "text" and "arrow" or "text"); S.menu = nil; play("tick", 0.03)
			else
				if id == "filters" then
					commit_text()
					S.fx_index = 1
					S.fx_tab = #(filter_target().fx or {}) > 0 and "stack" or "add"
				end
				S.menu = S.menu ~= id and id or nil
				S.menu_t = now()
				if S.menu == "style" then S.hsv = { hex2hsv(cfg.custom) } end
				play("tick", 0.03)
			end
		elseif r.press then
			r.press(x, y)
			if r.drag then S.drag = { kind = "ui", fn = r.drag, up = r.up, transient = r.filter_param or r.layer_panel } end
		end
		return
	end
	if S.menu then S.menu, S.filter_before = nil, nil; return end -- a click outside a dropdown just closes it
	if S.mode == "select" then
		S.drag = { kind = "new", x0 = x, y0 = y, moved = false }
		return
	end
	-- the selected element's grips come first
	local g = grip_at(x, y)
	if g then
		commit_text()
		checkpoint()
		local sh = S.ss
		S.drag = { kind = "sedit", mode = g["end"] and "end" or "resize", g = g, sh = sh, orig = deep(sh), ob = bbox(sh), ax = 0, ay = 0, lx = x, ly = y }
		return
	end
	local h = handle_at(x, y)
	if h then
		commit_text()
		S.drag = { kind = "resize", h = h, r0 = { x = S.sel.x, y = S.sel.y, w = S.sel.w, h = S.sel.h } }
		return
	end
	-- move tool, or ctrl + click with any tool: pick up an element
	local hit = inside(S.sel, x, y) and shape_at(x, y)
	if hit and (S.tool == "move" or S.ctrl or (S.tool == "text" and hit.kind == "text")) then
		commit_text()
		if S.tool == "text" and hit.kind == "text" and not S.ctrl then -- edit that text again
			checkpoint()
			local parent, at = layers.find(S.shapes, hit)
			S.text_slot = { parent = parent, index = at, original = deep(hit) }
			if parent then table.remove(parent, at) end
			S.text, S.ss, S.target = hit, nil, nil
			return
		end
		S.ss, S.target, S.layer_marks = hit, hit, {}
		checkpoint()
		S.drag = { kind = "sedit", mode = "move", sh = hit, orig = deep(hit), ob = bbox(hit), ax = 0, ay = 0, lx = x, ly = y }
		play("tick", 0.02)
		return
	end
	S.ss = nil
	if not inside(S.sel, x, y) then
		commit_text()
		if #S.shapes == 0 then
			S.mode, S.sel, S.label = "select", nil, nil
			S.drag = { kind = "new", x0 = x, y0 = y, moved = false }
		end
		return
	end
	local col, size = S.col, S.size
	if S.tool == "move" then
		S.drag = { kind = "move", x0 = x, y0 = y, r0 = { x = S.sel.x, y = S.sel.y } }
	elseif S.tool == "text" then
		commit_text()
		S.text = { kind = "text", p = { { x, y - (9 + size * 1.6) * 0.8 } }, s = "", col = col, size = size, fill = cfg.fill, font = cfg.font }
	elseif S.tool == "number" then
		commit_text()
		add_shape({ kind = "number", p = { { x, y } }, n = S.num, col = col, size = size, t = now() })
		S.num = S.num + 1
		play("tick", 0.03)
	else
		commit_text()
		S.live = { kind = S.tool, p = { { x, y }, { x, y } }, col = col, size = size, fill = cfg.fill }
		if S.tool == "pen" or S.tool == "marker" then S.live.p = { { x, y } } end
		S.drag = { kind = "shape" }
	end
end

local function motion(x, y)
	local d = S.drag
	if not d then
		if S.mode == "select" then S.hover = window_at(x, y) end
		set_cursor()
		return
	end
	if d.kind == "ui" then d.fn(x, y)
	elseif d.kind == "new" then
		if S.space and d.lx then d.x0, d.y0 = d.x0 + x - d.lx, d.y0 + y - d.ly end -- space held: move it instead
		d.lx, d.ly = x, y
		if math.abs(x - d.x0) > 3 or math.abs(y - d.y0) > 3 then d.moved = true end
		if d.moved then S.hover = norm(d.x0, d.y0, clamp(x, 0, S.g.width), clamp(y, 0, S.g.height)) end
	elseif d.kind == "resize" then
		local r0, h = d.r0, d.h
		local x0, y0, x1, y1 = r0.x, r0.y, r0.x + r0.w, r0.y + r0.h
		if h[3] == "l" then x0 = x elseif h[3] == "r" then x1 = x end
		if h[4] == "t" then y0 = y elseif h[4] == "b" then y1 = y end
		local r = norm(clamp(x0, 0, S.g.width), clamp(y0, 0, S.g.height), clamp(x1, 0, S.g.width), clamp(y1, 0, S.g.height))
		S.sel = { x = r.x, y = r.y, w = math.max(1, r.w), h = math.max(1, r.h) }
	elseif d.kind == "move" then
		S.sel.x = clamp(d.r0.x + x - d.x0, 0, S.g.width - S.sel.w)
		S.sel.y = clamp(d.r0.y + y - d.y0, 0, S.g.height - S.sel.h)
	elseif d.kind == "sedit" then
		-- ctrl: a quarter of the pointer's movement (fine control) · shift: keep proportions /
		-- lock to one axis / snap ends to 45°
		local f = S.ctrl and 0.25 or 1
		d.ax, d.ay = d.ax + (x - d.lx) * f, d.ay + (y - d.ly) * f
		d.lx, d.ly = x, y
		local sh, orig, ob = d.sh, d.orig, d.ob
		if d.mode == "move" then
			local dx, dy = d.ax, d.ay
			if S.shift then if math.abs(dx) > math.abs(dy) then dy = 0 else dx = 0 end end
			for i, q in ipairs(orig.p) do sh.p[i] = { q[1] + dx, q[2] + dy } end
		elseif d.mode == "end" then
			local i, o = d.g["end"], d.g["end"] == 1 and 2 or 1
			local nx, ny = orig.p[i][1] + d.ax, orig.p[i][2] + d.ay
			if S.shift then nx, ny = constrain("line", sh.p[o][1], sh.p[o][2], nx, ny) end
			sh.p[i] = { nx, ny }
		else
			local g = d.g
			local x0, y0, x1, y1 = ob.x, ob.y, ob.x + ob.w, ob.y + ob.h
			if g[3] == "l" then x0 = x0 + d.ax elseif g[3] == "r" then x1 = x1 + d.ax end
			if g[4] == "t" then y0 = y0 + d.ay elseif g[4] == "b" then y1 = y1 + d.ay end
			local even = sh.kind == "text" or sh.kind == "number"
			if (S.shift or even) and g[3] and g[4] and ob.w > 0 and ob.h > 0 then
				local k = math.max(math.abs(x1 - x0) / ob.w, math.abs(y1 - y0) / ob.h)
				if g[3] == "l" then x0 = x1 - ob.w * k else x1 = x0 + ob.w * k end
				if g[4] == "t" then y0 = y1 - ob.h * k else y1 = y0 + ob.h * k end
			end
			if x1 - x0 < 4 then if g[3] == "l" then x0 = x1 - 4 else x1 = x0 + 4 end end
			if y1 - y0 < 4 then if g[4] == "t" then y0 = y1 - 4 else y1 = y0 + 4 end end
			refit(sh, orig, ob, { x = x0, y = y0, w = x1 - x0, h = y1 - y0 })
		end
	elseif d.kind == "shape" then
		local p = S.live.p
		if S.live.kind == "pen" or S.live.kind == "marker" then
			local l = p[#p]
			if math.abs(l[1] - x) + math.abs(l[2] - y) >= 2 then p[#p + 1] = { x, y } end
		else
			p[2] = { constrain(S.live.kind, p[1][1], p[1][2], x, y) }
		end
	end
end

local function release(b, x, y)
	if b ~= 1 then return end
	local d = S.drag
	S.drag = nil
	if not d then return end
	if d.kind == "ui" then
		if d.up then d.up(x, y) end
		if not d.transient then save_cfg() end
	elseif d.kind == "new" then
		if d.moved and S.hover and S.hover.w >= 2 and S.hover.h >= 2 then select_rect(S.hover, "region")
		else
			local wn = window_at(x, y)
			if wn then select_rect(wn, wn.name) else select_rect(full_rect(), "screen") end
		end
	elseif d.kind == "shape" then
		local sh, p = S.live, S.live.p
		S.live = nil
		local big = #p > 1 and (math.abs(p[#p][1] - p[1][1]) + math.abs(p[#p][2] - p[1][2]) > 3)
		if big or sh.kind == "pen" or sh.kind == "marker" then add_shape(sh) end
	elseif d.kind == "sedit" then
		refresh_filter()
	elseif d.kind == "move" or d.kind == "resize" then
		if S.label == "screen" then S.label = "region" end
		refresh_filter()
	end
	set_cursor()
end

local prev = {}
local function on_mouse(m)
	if not S then return false end
	local x, y = m.x - S.g.x, m.y - S.g.y
	S.mx, S.my = x, y
	for b = 1, 5 do
		local down = m.buttons[b]
		if down and not prev[b] then press(b, x, y)
		elseif not down and prev[b] then release(b, x, y) end
		prev[b] = down
		if not S then return false end
	end
	motion(x, y)
	dirty()
	return true
end

local keygrab
local path_keys = { slash = "/", period = ".", minus = "-", underscore = "_", asciitilde = "~" }
local function on_key(mods, key, event)
	if not S then return end
	if key == "Shift_L" or key == "Shift_R" then S.shift = event == "press"; return end
	if key == "Control_L" or key == "Control_R" then S.ctrl = event == "press"; set_cursor(); return end
	if key == "space" and S.drag and S.drag.kind == "new" then S.space = event == "press"; return end
	if key == "space" and event == "release" then S.space = false end
	if event ~= "press" then return end
	local ctrl, shift = false, false
	for _, m in ipairs(mods) do
		if m == "Control" then ctrl = true elseif m == "Shift" then shift = true end
	end
	-- typing into a settings field / the hex box
	if S.edit then
		if key == "Escape" then end_edit(false)
		elseif key == "Return" or key == "KP_Enter" then end_edit(true)
		elseif key == "BackSpace" then
			local o = utf8.offset(S.edit.s, -1)
			if o then S.edit.s = S.edit.s:sub(1, o - 1) end
		elseif key == "space" then S.edit.s = S.edit.s .. " "
		elseif S.edit.field == "dir" and not ctrl and path_keys[key] then S.edit.s = S.edit.s .. path_keys[key]
		elseif utf8.len(key) == 1 and not ctrl then S.edit.s = S.edit.s .. key end
		dirty()
		return
	end
	-- typing into a text shape
	if S.text and not ctrl then
		if key == "Escape" then if S.text.s == "" then cancel_text() else commit_text() end
		elseif key == "Return" or key == "KP_Enter" then
			if shift then S.text.s = S.text.s .. "\n" else commit_text() end
		elseif key == "BackSpace" then
			local o = utf8.offset(S.text.s, -1)
			if o then S.text.s = S.text.s:sub(1, o - 1) end
		elseif key == "space" then S.text.s = S.text.s .. " "
		elseif utf8.len(key) == 1 then S.text.s = S.text.s .. key end
		dirty()
		return
	end
	if key == "Escape" then
		if S.pick then S.pick = false elseif S.menu then S.menu, S.filter_before = nil, nil elseif S.target or S.ss then S.target, S.ss = nil, nil else close(); return end
		dirty(); return
	end
	if key == "Return" or key == "KP_Enter" then
		if S.mode == "select" then select_rect(S.hover or full_rect(), S.hover and S.hover.name or "screen") else finish(cfg.enter) end
		dirty(); return
	end
	if S.mode == "select" then
		if key == "space" then select_rect(full_rect(), "screen"); dirty() end
		return
	end
	if ctrl then
		key = key:lower()
		if key == "c" then finish("copy")
		elseif key == "s" then finish("save")
		elseif key == "z" and shift then redo()
		elseif key == "z" then undo()
		elseif key == "y" then redo()
		elseif key == "g" and S.menu ~= "filters" then group_layers() end
		dirty()
		return
	end
	if S.menu == "filters" then return end
	local nudge = { Left = { -1, 0 }, Right = { 1, 0 }, Up = { 0, -1 }, Down = { 0, 1 } }
	local n = tonumber(key)
	if S.ss and (key == "Delete" or key == "BackSpace") then delete_selected()
	elseif (key == "Delete" or key == "BackSpace") and S.target then remove_layer(S.target)
	elseif S.ss and nudge[key] then
		local k = shift and 10 or 1
		nudge_selected(nudge[key][1] * k, nudge[key][2] * k)
	elseif nudge[key] then
		local k = shift and 10 or 1
		S.sel.x = clamp(S.sel.x + nudge[key][1] * k, 0, S.g.width - S.sel.w)
		S.sel.y = clamp(S.sel.y + nudge[key][2] * k, 0, S.g.height - S.sel.h)
		refresh_filter()
	elseif n then set_col(n == 0 and cfg.custom or PALETTE[n] or S.col)
	elseif key == "bracketleft" then set_size(S.size - 1); save_cfg()
	elseif key == "bracketright" then set_size(S.size + 1); save_cfg()
	else
		for _, t in ipairs(TOOLS) do if t.key == key then set_tool(t.id); play("tick", 0.03) end end
	end
	dirty()
end

-- Repaint transitions at 60 fps. A settled editor only needs input or caret redraws.
local teardown
anim = gears.timer({ timeout = 1 / 60, callback = function()
	if not S then return end
	local t = now()
	if S.closing and t - S.closing > T_OUT + 0.02 then teardown(); return end
	local busy = S.closing or t - S.t0 < T_IN + 0.05 or t - (S.sel_t or 0) < T_UI + 0.05
		or t - (S.menu_t or 0) < T_MENU + 0.05 or t - (S.busy or 0) < 0.05 or (S.flash and t - S.flash < 0.15)
	if busy then
		if anim.timeout ~= 1 / 60 then anim.timeout = 1 / 60; anim:again() end
		dirty()
	elseif S.text or S.edit then
		if anim.timeout ~= 0.2 then anim.timeout = 0.2; anim:again() end
		dirty()
	else
		anim:stop()
	end
end })

-- closing: input is released at once; the dim fades out over T_OUT, then the overlay goes
teardown = function()
	-- Release the native image buffers without a full Lua collection on the UI thread.
	if S then
		S.img:finish()
		if S.filtered then S.filtered.surface:finish() end
	end
	S = nil
	if filter_timer.started then filter_timer:stop() end
	prev, R, Rnext = {}, {}, {}
	ov.visible = false
	anim:stop()
end
close = function(done)
	require("configuration.tools").release("snap")
	if not S or S.closing then return end
	if not done then play("close") end
	S.closing, S.menu, S.drag = now(), nil, nil
	if mousegrabber.isrunning() then mousegrabber.stop() end
	if keygrab then awful.keygrabber.stop(keygrab); keygrab = nil end
	ov.cursor = "left_ptr"
	anim.timeout = 1 / 60
	anim:again()
end

-- grab the screen as it is right now (composited, so it includes every window)
local function grab(scr)
	local g = scr.geometry
	local root = Gdk.get_default_root_window()
	local pb = Gdk.pixbuf_get_from_window(root, g.x, g.y, g.width, g.height)
	if not pb then return nil end
	local img = cairo.ImageSurface.create(cairo.Format.RGB24, g.width, g.height)
	local cr = cairo.Context.create(img)
	Gdk.cairo_set_source_pixbuf(cr, pb, 0, 0)
	cr:paint()
	return img
end

local function valid_col(c) return type(c) == "string" and c:match("^#%x%x%x%x%x%x$") and c or PALETTE[1] end
function M.start()
	if S and S.closing then teardown() end
	if S then return end
	local lock = package.loaded["configuration.lock"]
	if lock and lock.locked then return end
	-- one tool at a time: close whatever's open; if something was, let it leave the screen first
	if require("configuration.tools").claim("snap", function() close(); teardown() end) then
		gears.timer.start_new(0.07, function() M.start(); return false end)
		return
	end
	local scr = awful.screen.focused()
	local img = grab(scr)
	if not img then return end
	local g = scr.geometry
	-- windows (top to bottom) and the bar, for click-to-snap
	local wins = {}
	for _, c in ipairs(client.get(scr, true)) do
		if c:isvisible() and not c.minimized then
			local cg = c:geometry()
			local bw = c.border_width or 0
			local r = { x = cg.x - g.x, y = cg.y - g.y, w = cg.width + 2 * bw, h = cg.height + 2 * bw }
			r.x, r.y = math.max(0, r.x), math.max(0, r.y)
			r.w, r.h = math.min(r.w, g.width - r.x), math.min(r.h, g.height - r.y)
			r.name = (c.class or c.name or "window"):lower()
			if r.w > 4 and r.h > 4 then wins[#wins + 1] = r end
		end
	end
	if scr.mywibox and scr.mywibox.visible then
		local b = scr.mywibox
		table.insert(wins, 1, { x = b.x - g.x, y = b.y - g.y, w = b.width, h = b.height, name = "bar" })
	end
	local m = mouse.coords()
	S = {
		g = g, img = img,
		wins = wins, mode = "select", shapes = {}, undo = {}, redo = {}, num = 1,
		background = { kind = "background", fx = {} }, layer_marks = {},
		tool = TOOL[cfg.tool] and cfg.tool or "arrow", col = valid_col(cfg.col), size = clamp(cfg.size, 1, MAX_SIZE),
		t0 = now(), mx = m.x - g.x, my = m.y - g.y, hov = {},
	}
	S.hsv = { hex2hsv(valid_col(cfg.custom)) }
	S.hover = window_at(S.mx, S.my)
	ov.screen = scr
	ov.x, ov.y, ov.width, ov.height = g.x, g.y, g.width, g.height
	ov.cursor = "crosshair"
	ov.visible = true
	dirty()
	anim:again()
	play("peek", 0.1)
	prev = {}
	mousegrabber.run(on_mouse, "crosshair")
	keygrab = awful.keygrabber.run(on_key)
end

-- the whole screen, straight to the clipboard + a file
function M.full()
	if S and S.closing then teardown() end
	if S then return end
	if require("configuration.tools").claim("snap", function() close(); teardown() end) then
		gears.timer.start_new(0.07, function() M.full(); return false end)
		return
	end
	local scr = awful.screen.focused()
	local img = grab(scr)
	if not img then return end
	S = { g = scr.geometry, img = img, shapes = {}, undo = {}, redo = {},
		background = { kind = "background", fx = {} }, layer_marks = {}, sel = { x = 0, y = 0, w = scr.geometry.width, h = scr.geometry.height },
		label = "screen", t0 = now(), hov = {} }
	finish("both")
end

M._state = function() return S end -- (testing)
M._sim = function(kind, a, b, c) -- (testing) "press"/"motion"/"release", b, x, y · "key", mods, key
	if not S then return end
	if kind == "press" then press(a, b, c) elseif kind == "release" then release(a, b, c)
	elseif kind == "motion" then S.mx, S.my = a, b; motion(a, b) elseif kind == "key" then on_key(a, b, "press") end
	dirty()
end
M.finish, M.close = function(w) finish(w) end, function() close() end
return M
