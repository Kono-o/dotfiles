-- ── lock screen ───────────────────────────────────────────────────────────────
-- The desktop, blurred, behind a bento grid of pure black cards in the desktop's own
-- language: [▓] headers with a rule, [ ] brackets, ░▒▓█ shading, eighth-block bars,
-- braille graphs, pastel colours, and Gengar on his matrix-rain stage.
--
--   ┌ gengar ───┐┌ time: block digits · date · day / week / month / year progress ─────────┐
--   │ rain      │└───────────────────────────────────────────────────────────────────────┘
--   │ floor     │┌ unlock ───────────────────────────┐┌ now playing (equaliser) ──────────┐
--   └───────────┘└───────────────────────────────────┘└───────────────────────────────────┘
--   ┌ system ───┐┌ calendar + sky ───────────────────┐┌ network (braille graphs) ─────────┐
--   ┌ weather ──┐┌ while you were away ──────────────┐┌ session + disks ──────────────────┐
--
-- Locks only when asked (the power menu's lock tile counts down first); no idle timer.
--   · smooth in and out: the blur is its own window whose opacity the compositor fades,
--     the cards ride on a transparent window above it; nothing full-screen is redrawn per frame
--   · keyboard grabbed (no hotkeys, nothing reaches apps); the cover takes the mouse
--   · the password is checked by unix_chkpwd (reads it from a pipe, answers by exit code)
--   · locked state is kept in a file: if awesome restarts while locked, it comes back locked
--   · notifications are held back (to history) and listed in "while you were away"
-- Emergency exit from a text console: DISPLAY=:0 awesome-client 'require("configuration.lock").unlock()'
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local lgi = require("lgi")
local GLib, Gio, cairo = lgi.GLib, lgi.Gio, lgi.cairo
local Gdk = lgi.require("Gdk", "3.0") -- (3.0 explicitly: whichever module loads Gdk first picks the version)
local comp = require("configuration.wibox_components")
local snd = require("configuration.sound")
local CU = require("configuration.color_util")
local C, fg, esc = comp.colors, comp.fg, comp.esc
local lerp = comp.helpers.lerp_hex
local base = wibox.widget.base

local M = { locked = false }
local STATE = gears.filesystem.get_cache_dir() .. "locked"
local CHKPWD = gears.filesystem.file_executable("/sbin/unix_chkpwd") and "/sbin/unix_chkpwd" or "/usr/sbin/unix_chkpwd"
local USER = os.getenv("USER") or "user"
local HOST = awesome.hostname or "localhost"
local SPRITE_DIR = gears.filesystem.get_configuration_dir() .. "assets/gengar/"
local FONT = comp.font
local KILL, RULE, TRACK = CU.KILL, CU.RULE, CU.TRACK
local POP = "#ffd36b" -- freshly typed / changed things flash warm, then settle (as in the launcher)
local GAP = 12
local INTRO_VEIL, SUCCESS_BEAT, OUTRO = 0.42, 0.5, 0.62
awesome.register_xproperty("_KONO_GHOST", "boolean")

local function now() return GLib.get_monotonic_time() / 1e6 end
local function clamp01(x) return x < 0 and 0 or x > 1 and 1 or x end
local function ease(t) return 1 - (1 - t) ^ 3 end
local function smooth(t) return t * t * (3 - 2 * t) end
local function out_back(t) local c = 1.5; return 1 + (c + 1) * (t - 1) ^ 3 + c * (t - 1) ^ 2 end
local function chars(s)
	local t = {}
	for ch in (s or ""):gmatch("[%z\1-\127\194-\244][\128-\191]*") do t[#t + 1] = ch end
	return t
end
local function len(s) return utf8.len(s or "") or #(s or "") end
local function cut(s, n)
	s = s or ""
	if len(s) <= n then return s end
	return s:sub(1, (utf8.offset(s, n) or n + 1) - 1) .. "…"
end
local function pad(s, n) local l = len(s); return l >= n and s or s .. string.rep(" ", n - l) end
local function lpad(s, n) local l = len(s); return l >= n and s or string.rep(" ", n - l) .. s end
local function read(path)
	local f = io.open(path); if not f then return nil end
	local s = f:read("*a"); f:close(); return s
end

local probe = wibox.widget({ font = FONT, text = string.rep("x", 20), widget = wibox.widget.textbox })
local PW, LH = probe:get_preferred_size(screen.primary)
local CHW = PW / 20

local st = { pw = "", typed = {}, status = "idle", shake = 0, fails = 0, since = os.time(), caret = true, busy = false }
local G = { y = 0, vy = 0 } -- Gengar's bob (a spring); .flash on unlock, .red after a wrong password
local covers, main, panels = {}, nil, {}
local anim, grabber, poll_timer, fast_timer
local frames, frame_i, frame_t = {}, 1, 0

local function tb(align, font)
	return wibox.widget({ font = font or FONT, align = align or "left", valign = "top", wrap = "char", ellipsize = "none",
		widget = wibox.widget.textbox })
end

-- ── small ASCII instruments ─────────────────────────────────────────────────
local EIGHTHS = { "░", "▒", "▒", "▒", "▒", "▓", "▓" } -- (the edge cell fades ░▒▓, like the mic meter; no ▏▎▍ slivers)
local function ebar(frac, cells, col)
	frac = clamp01(frac or 0)
	local exact = frac * cells
	local full = math.floor(exact)
	local part = ""
	if full < cells then
		local k = math.floor((exact - full) * 8 + 0.5)
		if k >= 8 then full = full + 1 elseif k > 0 then part = EIGHTHS[k] end
	end
	local rest = cells - full - (part ~= "" and 1 or 0)
	local br = lerp(col, "#000000", 0.45)
	return fg(br, "<b>[</b>") .. fg(col, string.rep("█", full) .. part) .. fg(TRACK, string.rep("░", rest)) .. fg(br, "<b>]</b>")
end
local VERT = { " ", "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }
local function vert(frac) return VERT[1 + math.floor(clamp01(frac) * 8 + 0.5)] end
-- a braille area graph: values (0..1, oldest first) → `rows` lines, two samples per cell
local BRAILLE_L, BRAILLE_R = { 0x40, 0x04, 0x02, 0x01 }, { 0x80, 0x20, 0x10, 0x08 } -- bottom → top
local function braille(values, cells, rows, col, dim)
	local lines = {}
	local levels = rows * 4
	local n = #values
	for r = 1, rows do
		local out = {}
		for c = 1, cells do
			local bits = 0
			for side = 0, 1 do
				local v = values[n - (cells - c) * 2 - (1 - side)] or 0
				local lv = math.floor(clamp01(v) * levels + 0.5)
				if v > 0 and lv == 0 then lv = 1 end
				local below = (rows - r) * 4 -- dot levels under this text row
				local here = math.max(0, math.min(4, lv - below))
				local map = side == 0 and BRAILLE_L or BRAILLE_R
				for d = 1, here do bits = bits + map[d] end
			end
			out[#out + 1] = bits == 0 and (r == rows and fg(dim, "⣀") or " ") or utf8.char(0x2800 + bits)
		end
		lines[r] = fg(col, table.concat(out))
	end
	return lines
end
local function human(b, per)
	b = b or 0
	local u = per and "/s" or ""
	if b >= 1099511627776 then return string.format("%.1fT", b / 1099511627776) .. u end
	if b >= 1073741824 then return string.format("%.1fG", b / 1073741824) .. u end
	if b >= 1048576 then return string.format("%.1fM", b / 1048576) .. u end
	if b >= 1024 then return string.format("%.0fK", b / 1024) .. u end
	return string.format("%dB", math.floor(b)) .. u
end
local function mmss(s) s = math.max(0, math.floor(s or 0)); return string.format("%d:%02d", s // 60, s % 60) end
local function dur(s)
	s = math.max(0, math.floor(s or 0))
	if s < 60 then return s .. "s" elseif s < 3600 then return string.format("%dm %02ds", s // 60, s % 60) end
	if s < 86400 then return string.format("%dh %02dm", s // 3600, (s % 3600) // 60) end
	return string.format("%dd %02dh", s // 86400, (s % 86400) // 3600)
end
local function sep(cells) return fg(RULE, string.rep("─", cells)) end
local function kv(k, v, kw) return fg(C.muted, pad(k, kw or 6)) .. v end
local DOT = fg(RULE, " · ")

-- displayed values glide toward the real ones (and fill up from zero as the cards arrive)
local TW = {}
local function tween(key, target, dt)
	local v = TW[key] or 0
	v = v + (target - v) * math.min(1, (dt or 0.05) * 7)
	if math.abs(v - target) < 0.002 then v = target end
	TW[key] = v
	return v, v ~= target
end

-- ── the background: the desktop as it was, blurred and dimmed ─────────────────
local function blurred(s)
	local g = s.geometry
	local ok, pb = pcall(Gdk.pixbuf_get_from_window, Gdk.get_default_root_window(), g.x, g.y, g.width, g.height)
	if not ok or not pb then return nil end
	local sharp = Gdk.cairo_surface_create_from_pixbuf(pb, 1, nil)
	local function scaled(src, sw, sh, dw, dh)
		local out = cairo.ImageSurface.create(cairo.Format.RGB24, math.max(1, dw), math.max(1, dh))
		local cr = cairo.Context.create(out)
		cr:scale(dw / sw, dh / sh)
		cr:set_source_surface(src, 0, 0)
		cr:get_source():set_filter(cairo.Filter.GOOD)
		cr:paint()
		return out
	end
	local w, h = g.width, g.height
	local a = scaled(sharp, w, h, w // 4, h // 4)
	local b = scaled(a, w // 4, h // 4, w // 24, h // 24)
	local c = scaled(b, w // 24, h // 24, w // 4, h // 4)
	local out = scaled(c, w // 4, h // 4, w, h)
	local cr = cairo.Context.create(out)
	cr:set_source_rgba(0.015, 0.01, 0.035, 0.58) -- dim, with a hint of violet
	cr:paint()
	local vig = cairo.Pattern.create_radial(w / 2, h / 2, h * 0.25, w / 2, h / 2, h * 0.95)
	vig:add_color_stop_rgba(0, 0, 0, 0, 0)
	vig:add_color_stop_rgba(1, 0, 0, 0, 0.6)
	cr:set_source(vig)
	cr:paint()
	cr:set_source_rgba(0, 0, 0, 0.18) -- faint scanlines
	for y = 0, h, 3 do cr:rectangle(0, y, w, 1) end
	cr:fill()
	return out
end
local function picture(surface)
	local wdg = base.make_widget()
	function wdg:fit(_, w, h) return w, h end
	function wdg:draw(_, cr)
		if surface then cr:set_source_surface(surface, 0, 0) else cr:set_source_rgb(0, 0, 0) end
		cr:paint()
	end
	return wdg
end

-- ── a card: [▓] title ───────────── hint, on pure black, no border ───────────
-- the header rule draws itself across as the card arrives; the title decodes out of glitch
local GLITCH = { "!", "<", ">", "/", "\\", "=", "+", "*", "^", "?", "#", "%", "&", "~", "░", "▒", "▓" }
local function rule_widget(p)
	local wdg = base.make_widget()
	function wdg:fit(_, w) return w, LH end
	function wdg:draw(_, cr, w, h)
		local k = p.rule or 0
		if k <= 0 then return end
		cr:set_source(gears.color(lerp(RULE, p.col, (p.glow or 0) * 0.6)))
		cr:rectangle(8, math.floor(h / 2), math.floor((w - 16) * k), 1)
		cr:fill()
	end
	return wdg
end
local function panel(title, col, body, w, h)
	local p = { title = title, col = col, w = w, h = h, k = 0, rule = 0 }
	p.mark, p.name, p.hint = tb(), tb(), tb("right")
	for _, t in ipairs({ p.mark, p.name, p.hint }) do t.forced_height, t.valign = LH, "center" end
	p.rule_w = rule_widget(p)
	-- the ASCII wipe: a band of ▓▒░ sweeps down the card, hiding what it hasn't reached yet
	-- (p.wipe 0 → 1 on the way in; on the way out it runs back up)
	p.veil = base.make_widget()
	function p.veil:fit(_, ww, hh) return ww, hh end
	function p.veil:draw(_, cr, ww, hh)
		local k = p.wipe
		if not k or k >= 1 then return end
		local cw, rh = math.ceil(CHW), LH
		local band = 3 * rh
		local y0 = math.floor(k * (hh + band)) - band -- top of the band
		cr:set_source_rgb(0, 0, 0)
		cr:rectangle(0, math.max(0, y0 + band), ww, hh)
		cr:fill()
		cr:select_font_face("JetBrainsMono Nerd Font", 0, 1)
		cr:set_font_size(LH * 0.78)
		local r, g, b = gears.color.parse_color(p.col)
		local seed = math.floor(now() * 24)
		for row = 0, 2 do
			local y = y0 + row * rh
			if y + rh > 0 and y < hh then
				cr:set_source_rgb(0, 0, 0)
				cr:rectangle(0, y, ww, rh)
				cr:fill()
				for x = 0, ww, cw do
					local h = ((x // cw) * 73 + row * 151 + seed * 37) % 100
					local glyph = row == 2 and (h < 70 and "▓" or "█") or row == 1 and (h < 50 and "▒" or "▓") or (h < 55 and "░" or h < 80 and "▒" or " ")
					cr:set_source_rgba(r, g, b, 0.25 + 0.25 * row + (h % 7) * 0.03)
					cr:move_to(x, y + rh - 4)
					cr:show_text(glyph)
				end
			end
		end
	end
	local inner = {
		{
			{
				{
					{ p.mark, p.name, spacing = 6, layout = wibox.layout.fixed.horizontal },
					p.rule_w, p.hint, expand = "inside", layout = wibox.layout.align.horizontal,
				},
				{ body, top = 8, widget = wibox.container.margin },
				layout = wibox.layout.fixed.vertical,
			},
			left = 14, right = 14, top = 10, bottom = 10, widget = wibox.container.margin,
		},
		p.veil, layout = wibox.layout.stack,
	}
	p.bg = wibox.widget({
		inner,
		bg = "#000000", shape = function(cr, ww, hh) gears.shape.rounded_rect(cr, ww, hh, 6) end, shape_clip = true,
		forced_width = w, forced_height = h,
		widget = wibox.container.background,
	})
	-- the slot holds the card's place in the grid; the card slides inside it
	p.slot = base.make_widget()
	function p.slot:fit() return w, h end
	function p.slot:layout() return { base.place_widget_at(p.bg, 0, p.dy or 0, w, h) } end
	p.cells = math.floor((w - 28) / CHW)
	panels[#panels + 1] = p
	return p
end
local function paint_head(p, t)
	local a = p.k
	-- title decodes left → right as the card lands
	local cs = chars(p.title)
	local front = clamp01(((p.wipe or a) - 0.2) / 0.6) * (#cs + 3)
	local out = {}
	for i, ch in ipairs(cs) do
		if i > front and ch ~= " " then out[#out + 1] = fg(lerp(p.col, "#000000", 0.4), esc(GLITCH[math.random(#GLITCH)]))
		elseif i > front - 2 then out[#out + 1] = fg(POP, esc(ch))
		else out[#out + 1] = fg(C.bright, "<b>" .. esc(ch) .. "</b>") end
	end
	p.name:set_markup(table.concat(out))
	local col = p.col
	if p.tint then col = p.tint end
	local edge = lerp(col, "#000000", 0.4)
	local wv = p.wipe or a
	local sh = wv < 0.35 and "░" or wv < 0.7 and "▒" or "▓"
	if p.pulse then sh = ({ "▓", "█", "▓", "▒" })[1 + math.floor(t * 8) % 4] end
	p.mark:set_markup(fg(edge, "[") .. fg(col, sh) .. fg(edge, "]"))
end

-- ── the clock: big digits from half blocks (a 5×7 pixel font), a drop shadow, a vertical
-- gradient, a light sweeping across now and then, a decode flicker when a digit changes
local clock_widget = require("configuration.pixel_clock")
local ART = require("configuration.pixel_art")

-- ── Gengar's stage: matrix rain, an aura, a floor ───────────────────────────
local RAIN_GLYPHS = {}
for g in ("ｱｲｳｴｵｶｷｸｹｺｻｼｽｾｿﾀﾁﾂﾃﾄﾅﾆﾇﾈﾊﾋﾌﾍﾎﾏﾐﾑﾒﾓﾔﾕﾖﾗﾘﾙﾚﾛﾜﾝ0123456789<>=+*#%&@$"):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
	RAIN_GLYPHS[#RAIN_GLYPHS + 1] = g
end
local CELL_W, CELL_H, FLOOR_H = 12, 16, 40
local drops = {}
local function new_drop(d, fresh)
	d.y = fresh and math.random() * 24 - 2 or -math.random() * 10
	d.speed = 4 + math.random() * 8
	d.len = math.random(6, 16)
	d.g = d.g or {}
	return d
end
local function stage_widget()
	local wdg = base.make_widget()
	function wdg:fit(_, w, h) return w, h end
	function wdg:draw(_, cr, w, h)
		local cols = math.floor(w / CELL_W)
		for c = #drops + 1, cols do drops[c] = new_drop({}, true) end
		local fy = h - FLOOR_H
		cr:save()
		gears.shape.rounded_rect(cr, w, fy, 4); cr:clip()
		cr:set_source_rgb(0.03, 0.025, 0.055)
		cr:paint()
		cr:set_font_size(13)
		local rows = math.ceil(fy / CELL_H)
		self._rows = rows
		local red = G.red and clamp01(1 - (now() - G.red) / 0.8) or 0
		local green = G.flash and clamp01(1 - (now() - G.flash) / 1.2) or 0
		for c = 1, cols do
			local d = drops[c]
			local head = math.floor(d.y)
			local x = (c - 1) * CELL_W + (w - cols * CELL_W) / 2
			for k = 0, d.len - 1 do
				local row = head - k
				if row >= 0 and row < rows then
					d.g[row] = d.g[row] or RAIN_GLYPHS[math.random(#RAIN_GLYPHS)]
					local a = (1 - k / d.len) ^ 1.7
					if k == 0 then cr:set_source_rgba(0.95, 0.92 - 0.6 * red, 1 - 0.6 * red - 0.3 * green, 0.8)
					else cr:set_source_rgba(0.65 + 0.35 * red - 0.2 * green, 0.48 - 0.3 * red + 0.45 * green, 1 - 0.55 * red - 0.4 * green, 0.42 * a) end
					local g = d.g[row]
					cr:select_font_face(#g > 1 and "Noto Sans Mono CJK JP" or "JetBrainsMono Nerd Font", 0, 1)
					cr:move_to(x, (row + 1) * CELL_H - 3)
					cr:show_text(g)
				end
			end
		end
		local pulse = 0.5 + 0.5 * math.sin(now() * 2.1)
		local cx, ay = w / 2, fy - 80 + G.y
		local aura = cairo.Pattern.create_radial(cx, ay, 6, cx, ay, 120)
		aura:add_color_stop_rgba(0, 0.62 + 0.38 * red, 0.38 - 0.2 * red + 0.4 * green, 1.0 - 0.6 * red - 0.3 * green, 0.30 + 0.14 * pulse)
		aura:add_color_stop_rgba(0.55, 0.45 + 0.4 * red, 0.22 + 0.3 * green, 0.85 - 0.5 * red, 0.10 + 0.06 * pulse)
		aura:add_color_stop_rgba(1, 0.30, 0.10, 0.60, 0)
		cr:rectangle(0, 0, w, fy)
		cr:set_source(aura)
		cr:fill()
		cr:restore()
		-- the floor: slab, glowing edge, perspective grid
		local pat = cairo.Pattern.create_linear(0, fy, 0, h)
		pat:add_color_stop_rgba(0, 0.16, 0.10, 0.28, 1)
		pat:add_color_stop_rgba(1, 0.02, 0.015, 0.04, 1)
		cr:rectangle(0, fy, w, h - fy)
		cr:set_source(pat)
		cr:fill()
		cr:set_line_width(1)
		cr:set_source_rgba(0.65, 0.48, 1, 0.26)
		for k = 1, 5 do
			local y = fy + FLOOR_H * (k / 5.6) ^ 1.6
			cr:move_to(0, math.floor(y) + 0.5); cr:line_to(w, math.floor(y) + 0.5)
		end
		local vx, vy = w / 2, fy - 70
		for k = -8, 8 do
			local bx = w / 2 + k * 30
			local t0 = (fy - vy) / (h - vy)
			cr:move_to(vx + (bx - vx) * t0, fy); cr:line_to(bx, h)
		end
		cr:stroke()
		cr:set_source_rgba(0.95, 0.92, 1, 0.5)
		cr:move_to(0, fy + 0.5); cr:line_to(w, fy + 0.5)
		cr:stroke()
		local lift = math.max(0, -G.y) -- his shadow shrinks as he bobs up
		cr:save()
		cr:translate(w / 2, fy + 12)
		cr:scale(math.max(24, 66 - lift * 2), 5)
		cr:arc(0, 0, 1, 0, 2 * math.pi)
		cr:restore()
		cr:set_source_rgba(0, 0, 0, math.max(0.15, 0.6 - lift * 0.03))
		cr:fill()
	end
	return wdg
end

-- ── data ────────────────────────────────────────────────────────────────────
local D = { cpu = 0, cores = {}, mem = 0, swap = 0, rx = 0, tx = 0, rxh = {}, txh = {}, seen = {}, disks = {} }
local cpu_last, core_last, net_last = nil, {}, nil
local TEMP_PATH
for i = 0, 12 do
	local n = read("/sys/class/hwmon/hwmon" .. i .. "/name") or ""
	if n:match("k10temp") or n:match("coretemp") then TEMP_PATH = "/sys/class/hwmon/hwmon" .. i .. "/temp1_input" end
end
local KERNEL = (read("/proc/sys/kernel/osrelease") or "?"):gsub("%s+$", "")
local AWESOME_V = (awesome.version or ""):match("v?[%d%.]+") or "?"
local function sample()
	local stat = read("/proc/stat") or ""
	for name, rest in stat:gmatch("(cpu%d*)%s+([^\n]+)") do
		local v = {}
		for n in rest:gmatch("%d+") do v[#v + 1] = tonumber(n) end
		local idle, total = (v[4] or 0) + (v[5] or 0), 0
		for _, n in ipairs(v) do total = total + n end
		local last = name == "cpu" and cpu_last or core_last[name]
		local use = last and total > last[2] and 100 * (1 - (idle - last[1]) / (total - last[2])) or nil
		if name == "cpu" then cpu_last = { idle, total }; if use then D.cpu = use end
		else core_last[name] = { idle, total }; if use then D.cores[tonumber(name:sub(4)) + 1] = use end end
	end
	local procs = stat:match("procs_running%s+(%d+)")
	D.running = tonumber(procs)
	local mi = read("/proc/meminfo") or ""
	local function kb(k) return tonumber(mi:match(k .. ":%s+(%d+)")) end
	local tot, av, st_, sf = kb("MemTotal"), kb("MemAvailable"), kb("SwapTotal"), kb("SwapFree")
	if tot and av then D.mem, D.memused, D.memtot = 100 * (1 - av / tot), (tot - av) / 1048576, tot / 1048576 end
	if st_ and sf and st_ > 0 then D.swap, D.swapused, D.swaptot = 100 * (1 - sf / st_), (st_ - sf) / 1048576, st_ / 1048576 end
	local tr = TEMP_PATH and tonumber(read(TEMP_PATH) or "")
	D.temp = tr and tr / 1000
	local rx, tx = 0, 0
	for name, r, t in (read("/proc/net/dev") or ""):gmatch("([%w%-]+):%s*(%d+)%s+%d+%s+%d+%s+%d+%s+%d+%s+%d+%s+%d+%s+%d+%s+(%d+)") do
		if name ~= "lo" and not name:match("^docker") and not name:match("^veth") and not name:match("^br%-") then
			rx, tx = rx + tonumber(r), tx + tonumber(t)
		end
	end
	local t = now()
	if net_last and t > net_last[3] then
		D.rx, D.tx = (rx - net_last[1]) / (t - net_last[3]), (tx - net_last[2]) / (t - net_last[3])
		table.insert(D.rxh, D.rx); table.insert(D.txh, D.tx)
		while #D.rxh > 120 do table.remove(D.rxh, 1) end
		while #D.txh > 120 do table.remove(D.txh, 1) end
	end
	net_last = { rx, tx, t }
	D.rxtot, D.txtot = rx, tx
	D.up = tonumber((read("/proc/uptime") or ""):match("^([%d%.]+)"))
	D.load = (read("/proc/loadavg") or ""):match("^(%S+ %S+ %S+)")
	D.tasks = (read("/proc/loadavg") or ""):match("%d+/(%d+)")
	awful.spawn.easy_async({ "playerctl", "metadata", "--format",
		"{{status}}\t{{artist}}\t{{title}}\t{{position}}\t{{mpris:length}}\t{{playerName}}\t{{album}}" }, function(out)
		local s, ar, ti, pos, ln, pl, al = out:match("^([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t]*)\t([^\t\n]*)")
		if s and s ~= "" and s ~= "Stopped" then
			D.np = { status = s, artist = ar, title = ti, pos = (tonumber(pos) or 0) / 1e6, len = (tonumber(ln) or 0) / 1e6,
				player = pl, album = al, at = now() }
		else D.np = nil end
	end)
end
local slow_n = 0
local function sample_slow()
	slow_n = slow_n + 1
	awful.spawn.easy_async({ "nmcli", "-t", "-f", "TYPE,STATE,CONNECTION,DEVICE", "dev" }, function(out)
		D.ssid, D.ntype = nil, nil
		for ty, state, con in out:gmatch("([^:\n]*):([^:\n]*):([^:\n]*):[^\n]*") do
			if state == "connected" and ty ~= "loopback" and ty ~= "bridge" and ty ~= "tun" and not D.ssid then
				D.ssid, D.ntype = con, ty
			end
		end
	end)
	awful.spawn.easy_async({ "nvidia-smi", "--query-gpu=utilization.gpu,temperature.gpu,memory.used,memory.total,name",
		"--format=csv,noheader,nounits" }, function(out)
		local u, tmp, mu, mt, name = out:match("(%d+),%s*(%d+),%s*(%d+),%s*(%d+),%s*([^\n]+)")
		if u then D.gpu = { util = tonumber(u), temp = tonumber(tmp), used = tonumber(mu), total = tonumber(mt),
			name = name:gsub("NVIDIA ", ""):gsub("GeForce ", "") } end
	end)
	if slow_n % 10 == 1 then
		awful.spawn.easy_async({ "df", "-B1", "--output=target,used,size", "-x", "tmpfs", "-x", "devtmpfs", "-x", "squashfs",
			"-x", "overlay", "-x", "efivarfs", "-x", "vfat" }, function(out)
			local seen, list = {}, {}
			for target, used, size in out:gmatch("\n(%S+)%s+(%d+)%s+(%d+)") do
				if not seen[target] and (target == "/" or target:match("^/media/") or target:match("^/mnt/") or target == "/home") then
					seen[target] = true
					list[#list + 1] = { target = target, used = tonumber(used), size = tonumber(size) }
				end
			end
			D.disks = list
		end)
	end
end

-- ── grid ────────────────────────────────────────────────────────────────────
-- widths in text cells, so every line is laid out to fit exactly
local C1, C2, C3 = 36, 52, 44
local function cw(cells) return math.ceil(cells * CHW) + 28 end
local W1, W2, W3 = cw(C1), cw(C2), cw(C3)
local function ch(lines) return 10 + LH + 8 + lines * LH + 10 end
local H1, H2, H3, H4 = ch(7), ch(7), ch(9), ch(5)
-- the field: in a larger face; its width in that face's cells
local FIELD_FONT, WHO_FONT = "JetBrainsMono Nerd Font SemiBold 12", "JetBrainsMono Nerd Font ExtraBold 12"
local LOCK_COL = 11 * 5 + 3 + 10 + 16
local FIELD
do
	local pr = wibox.widget({ font = FIELD_FONT, text = string.rep("x", 20), widget = wibox.widget.textbox })
	local fw = pr:get_preferred_size(screen.primary) / 20
	FIELD = math.floor((W2 - 28 - LOCK_COL - 14 - 22) / fw) - 7 -- ("sudo: ")
end
local RIGHT_CELLS = math.floor((W2 - 28 - LOCK_COL - 14) / CHW)
-- the time card's right column fills what the pixel clock (25 × 10 px) leaves
local WHEN = math.floor((W2 + GAP + W3 - 28 - 36 * CHW - 30) / CHW) - 3

local function cover(s, bg)
	local c = wibox({ screen = s, x = s.geometry.x, y = s.geometry.y, width = s.geometry.width, height = s.geometry.height,
		ontop = true, visible = false, type = "splash", bg = bg, cursor = "left_ptr" })
	c:set_xproperty("_KONO_GHOST", true)
	c:buttons(gears.table.join(awful.button({}, 1, function() end), awful.button({}, 3, function() end)))
	return c
end

local function build_main(s, soft)
	panels = {}
	local w = {}
	-- gengar
	w.stage = stage_widget()
	w.sprite = wibox.widget({ resize = false, forced_width = 222, forced_height = 189, widget = wibox.widget.imagebox })
	w.sprite_m = wibox.container.margin(w.sprite, 0, 0, 0, FLOOR_H - 14)
	w.caption = tb("center")
	w.caption.forced_height = LH
	w.p_gengar = panel("gengar", C.accent, wibox.widget({
		{ { w.stage, { w.sprite_m, halign = "center", valign = "bottom", widget = wibox.container.place }, layout = wibox.layout.stack },
			strategy = "exact", height = H1 + GAP + H2 - 46 - LH - 8 - 8, widget = wibox.container.constraint },
		w.caption, spacing = 8, layout = wibox.layout.fixed.vertical }), W1, H1 + GAP + H2)
	-- time: digits (with a shadow) │ date + progress
	w.clock = clock_widget(10, { format = "%H:%M" })
	w.secs = tb()
	w.secs.forced_height = LH
	w.when = tb()
	w.p_clock = panel("time", C.lavender, wibox.widget({
		{
			{
				{ w.clock, halign = "left", widget = wibox.container.place },
				{ w.secs, top = 10, widget = wibox.container.margin },
				layout = wibox.layout.fixed.vertical,
			},
			valign = "center", widget = wibox.container.place,
		},
		{ w.when, left = 30, widget = wibox.container.margin },
		layout = wibox.layout.fixed.horizontal,
	}), W2 + GAP + W3, H1)
	-- unlock
	-- the focal card: a dot-matrix padlock on a soft glow │ who · the field (its own lit box) · status
	w.lock_art = ART.padlock(8)
	w.who, w.field, w.unlock = tb(), tb("left", FIELD_FONT), tb()
	w.who.font = WHO_FONT
	w.field.valign = "center"
	w.fieldbox = wibox.widget({
		{ w.field, left = 12, right = 10, top = 7, bottom = 7, widget = wibox.container.margin },
		widget = wibox.container.background,
	})
	w.fieldbox:set_bgimage(function(_, cr, ww, hh)
		local f = w.fieldbox
		gears.shape.rounded_rect(cr, ww, hh, 4)
		cr:set_source(gears.color(f.fill or "#100c1c"))
		cr:fill()
		cr:set_source(gears.color(f.col or C.accent)) -- a stripe on the left…
		cr:rectangle(0, 3, 3, hh - 6)
		cr:fill()
		local r, g, b = gears.color.parse_color(f.col or C.accent) -- …and a glowing underline
		cr:set_source_rgba(r, g, b, f.line or 0.5)
		cr:rectangle(4, hh - 2, ww - 8, 2)
		cr:fill()
	end)
	w.field_m = wibox.container.margin(w.fieldbox, 0, 0)
	w.p_unlock = panel("unlock", C.accent, wibox.widget({
		{
			{ w.lock_art, halign = "center", valign = "center", widget = wibox.container.place },
			forced_width = LOCK_COL, widget = wibox.container.constraint, strategy = "exact", width = LOCK_COL,
		},
		{
			w.who,
			{ w.field_m, top = 4, bottom = 6, widget = wibox.container.margin },
			w.unlock,
			layout = wibox.layout.fixed.vertical,
		},
		spacing = 14, layout = wibox.layout.fixed.horizontal,
	}), W2, H2)
	-- now playing
	w.np = tb()
	w.p_np = panel("now playing", C.pink, w.np, W3, H2)
	-- system / calendar + sky / network
	w.sys = tb()
	w.p_sys = panel("system", C.green, w.sys, W1, H3)
	w.cal, w.sky = tb(), tb()
	w.p_cal = panel(os.date("%B %Y"):lower(), C.cyan, wibox.widget({ w.cal, { w.sky, left = 18, widget = wibox.container.margin },
		layout = wibox.layout.fixed.horizontal }), W2, H3)
	w.net = tb()
	w.p_net = panel("network", C.peach, w.net, W3, H3)
	-- weather / away / session
	w.wx = tb()
	w.p_wx = panel("weather", C.yellow, w.wx, W1, H4)
	w.away = tb()
	w.p_away = panel("while you were away", C.red, w.away, W2, H4)
	w.sess = tb()
	w.p_sess = panel("session", C.lavender, w.sess, W3, H4)

	local function row(...) return wibox.widget({ spacing = GAP, layout = wibox.layout.fixed.horizontal, ... }) end
	local function col(...) return wibox.widget({ spacing = GAP, layout = wibox.layout.fixed.vertical, ... }) end
	local grid = col(
		row(w.p_gengar.slot, col(w.p_clock.slot, row(w.p_unlock.slot, w.p_np.slot))),
		row(w.p_sys.slot, w.p_cal.slot, w.p_net.slot),
		row(w.p_wx.slot, w.p_away.slot, w.p_sess.slot))
	-- the order cards arrive in (and leave in, reversed): from the unlock card outwards
	w.order = { w.p_unlock, w.p_clock, w.p_np, w.p_gengar, w.p_cal, w.p_sys, w.p_net, w.p_away, w.p_wx, w.p_sess }
	w.ui = cover(s, awesome.composite_manager_running and "#00000000" or "#000000")
	local layers = { { grid, halign = "center", valign = "center", widget = wibox.container.place }, layout = wibox.layout.stack }
	if not awesome.composite_manager_running then table.insert(layers, 1, picture(soft)) end
	w.ui:setup(layers)
	return w
end
local function build_side(s, soft)
	local w = { side = true, order = {} }
	w.clock = clock_widget(16, { format = "%H:%M" })
	w.ui = cover(s, awesome.composite_manager_running and "#00000000" or "#000000")
	local layers = { { w.clock, halign = "center", valign = "center", widget = wibox.container.place }, layout = wibox.layout.stack }
	if not awesome.composite_manager_running then table.insert(layers, 1, picture(soft)) end
	w.ui:setup(layers)
	return w
end

-- ── rendering ───────────────────────────────────────────────────────────────
local function clock_tint(t)
	if st.status == "wrong" then
		local a = t - (st.status_t or t)
		if a < 0.7 then return { col = KILL, k = 1 - a / 0.7 } end
	elseif st.status == "ok" then
		return { col = C.green, k = clamp01((t - st.status_t) / 0.3) }
	end
end
local function render_clock(w, t)
	w.clock.tint = clock_tint(t)
	if st.glitch_at and w.clock.glitched ~= st.glitch_at then w.clock.glitched = st.glitch_at; w.clock:glitch(st.glitch_at) end
	w.clock:update(t)
	if not w.secs then return end
	local sec = tonumber(os.date("%S"))
	w.secs:set_markup(ebar((sec + (t % 1)) / 60, 30, C.lavender) .. fg(C.muted, string.format(" %02ds", sec)))
end
local function render_when(w, dt)
	local tm = os.date("*t")
	local secs_day = tm.hour * 3600 + tm.min * 60 + tm.sec
	local wd = (tm.wday + 5) % 7 -- monday = 0
	local days_month = tonumber(os.date("%d", os.time({ year = tm.year, month = tm.month + 1, day = 0, hour = 12 })))
	local leap = (tm.year % 4 == 0 and tm.year % 100 ~= 0) or tm.year % 400 == 0
	local frac = {
		{ "day", secs_day / 86400, C.lavender },
		{ "week", (wd * 86400 + secs_day) / (7 * 86400), C.cyan },
		{ "month", ((tm.day - 1) * 86400 + secs_day) / (days_month * 86400), C.pink },
		{ "year", ((tm.yday - 1) * 86400 + secs_day) / ((leap and 366 or 365) * 86400), C.yellow },
	}
	local moving = false
	local out = {
		fg(C.bright, "<b>" .. os.date("%A"):lower() .. "</b>") .. fg(C.text, os.date("  %d %B %Y"):lower()),
		fg(C.muted, "week " .. os.date("%V")) .. DOT .. fg(C.muted, "day " .. tm.yday) .. DOT
			.. fg(C.muted, "q" .. ((tm.month - 1) // 3 + 1)) .. DOT .. fg(C.muted, os.date("%Z")),
		sep(WHEN),
	}
	for _, f in ipairs(frac) do
		local v, mv = tween("when_" .. f[1], f[2], dt)
		if mv then moving = true end
		out[#out + 1] = fg(C.muted, pad(f[1], 6)) .. ebar(v, WHEN - 13, f[3]) .. fg(f[3], lpad(math.floor(v * 100) .. "%", 5))
	end
	w.when:set_markup(table.concat(out, "\n"))
	return moving
end
local function since_text()
	return dur(os.time() - st.since)
end
local SORRY = { "Sorry, try again.", "Sorry, try again.", "Nope. Try again.", "Still no. Breathe.", "Sorry, try again." }
local function render_unlock(w, t)
	local status, col = st.status, C.accent
	local age = math.max(0, t - (st.status_t or t))
	if status == "checking" then col = C.yellow elseif status == "wrong" then col = KILL elseif status == "ok" then col = C.green end
	local n = #st.typed
	local typing = n > 0 and st.typed[n] and (t - st.typed[n]) < 0.25
	local edge = lerp(col, "#000000", typing and 0.15 or 0.42)
	local caret = (status ~= "checking" and st.caret) and fg(col, "█") or " "
	local inner
	if status == "checking" then
		local pos = math.floor((age * 30) % FIELD)
		local cs = {}
		for i = 0, FIELD - 1 do
			local d = math.abs(i - pos)
			cs[#cs + 1] = d == 0 and fg(col, "█") or d == 1 and fg(lerp(col, "#000000", 0.3), "▓")
				or d == 2 and fg(lerp(col, "#000000", 0.55), "▒") or fg(TRACK, "░")
		end
		inner = table.concat(cs)
	elseif status == "ok" then
		local k = math.floor(ease(clamp01(age / 0.36)) * FIELD)
		inner = fg(col, string.rep("█", k)) .. fg(TRACK, string.rep("░", FIELD - k))
	elseif status == "wrong" and age < 0.35 then -- the dots crumble away, right to left
		local k = math.ceil((1 - ease(clamp01(age / 0.35))) * FIELD)
		inner = fg(TRACK, string.rep("░", FIELD - k)) .. fg(KILL, string.rep("▓", k))
	elseif status == "wrong" then -- then sudo's reply decodes in out of block noise, and stays until you type
		local text = SORRY[(st.fails - 1) % #SORRY + 1]
		local cs, a = {}, age - 0.35
		for i = 1, #text do
			local at = (i - 1) * 0.022
			if a >= at + 0.09 then
				cs[#cs + 1] = fg(lerp(POP, KILL, clamp01((a - at - 0.09) / 0.3)), esc(text:sub(i, i)))
			elseif a >= at then
				cs[#cs + 1] = fg(lerp(KILL, "#000000", 0.3), ({ "░", "▒", "▓" })[math.random(3)])
			else cs[#cs + 1] = " " end
		end
		inner = table.concat(cs) .. " " .. caret .. string.rep(" ", math.max(0, FIELD - #text - 2))
	elseif n == 0 then
		inner = caret .. fg(C.empty, "password") .. string.rep(" ", FIELD - 9)
	else
		local shown = math.min(n, FIELD - 1)
		local cs = {}
		for i = 1, shown do
			local key_age = t - (st.typed[n - shown + i] or 0)
			local k = clamp01(key_age / 0.2)
			local glyph = key_age < 0.04 and "░" or key_age < 0.08 and "▒" or key_age < 0.12 and "▓" or "•"
			cs[#cs + 1] = fg(lerp(POP, C.bright, ease(k)), glyph)
		end
		inner = table.concat(cs) .. caret .. string.rep(" ", FIELD - 1 - shown)
	end
	w.field:set_markup(fg(col, "<b>sudo:</b> ") .. inner) -- (a sudo-style prompt)
	w.who:set_markup(fg(C.bright, esc(USER)) .. fg(C.empty, " @ ") .. fg(lerp(C.muted, col, 0.4), esc(HOST)))
	-- the field's box: tinted by state, brighter while typing, the underline breathing
	local last_key = n > 0 and st.typed[n] or nil
	local key_k = last_key and (1 - clamp01((t - last_key) / 0.35)) or 0
	local fb = w.fieldbox
	fb.col = col
	fb.fill = lerp("#0d0a17", col, 0.07 + 0.08 * key_k + (status ~= "idle" and 0.06 or 0))
	fb.line = 0.35 + 0.25 * (0.5 + 0.5 * math.sin(t * 2.4)) + 0.4 * key_k
	if status == "wrong" and age < 0.9 then fb.line = (age * 3.4) % 1 < 0.5 and 1 or 0.2 end -- blinks with the keyhole
	fb:emit_signal("widget::redraw_needed")
	-- the padlock: shackle lifts on success, shakes on a wrong password, a scan while checking
	local la = w.lock_art
	la.col = col
	la.open = status == "ok" and ease(clamp01(age / 0.3)) or 0
	-- the keyhole blinks while checking, and flashes three times on a wrong password
	la.blink = status == "checking" and ((age * 4) % 1 < 0.5 and 1 or 0)
		or status == "wrong" and age < 0.9 and ((age * 3.4) % 1 < 0.5 and 1 or 0) or 0
	-- status · tries · locked for · user
	local msg
	if status == "checking" then msg = fg(C.yellow, "checking" .. string.rep(".", 1 + math.floor(age * 4) % 3))
	elseif status == "wrong" then
		msg = fg(KILL, "<b>✕ access denied</b>")
		if st.wait and t < st.wait_until then -- (the strike count is in the tries row)
			msg = msg .. fg(C.muted, " · wait ") .. ebar((st.wait_until - t) / st.retry_delay, 10, KILL)
		else msg = msg .. fg(lerp(KILL, C.muted, 0.5), " · attempt " .. st.fails) end
	elseif status == "ok" then msg = fg(C.green, "<b>✓ welcome back, " .. esc(USER) .. "</b>")
	elseif status == "locking" then msg = fg(C.muted, "locking…")
	else msg = fg(C.text, "type your password") .. fg(C.empty, " · ⏎ unlock") end
	local tr = {}
	local fresh = status == "wrong" and age < 1.2 and (age * 5) % 1 < 0.5 -- the newest strike blinks
	for i = 1, math.max(3, math.min(6, st.fails)) do
		tr[#tr + 1] = i <= st.fails and fg(KILL, (fresh and i == math.min(6, st.fails)) and "◉" or "●") or fg(TRACK, "○")
	end
	if st.fails > 6 then tr[#tr + 1] = fg(KILL, "+" .. (st.fails - 6)) end
	local caps = st.caps and fg(C.yellow, "<b>⇪ caps lock on</b>") or fg(C.empty, "caps off")
	local typed = n > 0 and fg(C.muted, n .. " typed") or fg(C.empty, "0 typed")
	w.unlock:set_markup(table.concat({
		msg,
		fg(C.muted, "tries ") .. table.concat(tr, " ") .. DOT .. caps .. DOT .. typed,
		fg(C.muted, "locked ") .. fg(C.text, os.date("%H:%M", st.since)) .. DOT .. fg(C.muted, "for ")
			.. fg(C.lavender, since_text()),
	}, "\n"))
	local p = w.p_unlock
	p.hint:set_markup(fg(status == "ok" and C.green or status == "wrong" and KILL or C.empty,
		status == "ok" and "\u{f09c} open" or status == "wrong" and "\u{f023} denied" or "\u{f023} locked"))
	p.pulse = typing or status == "checking"
	p.tint = status == "wrong" and KILL or status == "ok" and C.green or status == "checking" and C.yellow or nil
	-- shake after a wrong password; the card flushes red (or green) and fades back to black
	local dx = 0
	if st.shake > 0 then
		local a = t - st.shake
		if a < 0.5 then dx = math.floor(math.sin(a * 58) * 16 * (1 - a / 0.5) ^ 2 + 0.5) else st.shake = 0 end
	end
	w.field_m.left, w.field_m.right = math.max(0, dx), math.max(0, -dx)
	la.shake = dx > 3 and 1 or dx < -3 and -1 or 0
	la:update(t)
	local flush = status == "wrong" and (1 - clamp01(age / 0.8)) * 0.22 or status == "ok" and clamp01(age / 0.3) * 0.16 or 0
	p.bg.bg = flush > 0 and lerp("#000000", status == "ok" and C.green or KILL, flush) or "#000000"
end

-- the equaliser: 1 row of vertical bars that dance while playing, settle when paused
local EQ = {}
local function render_np(w, t)
	local np = D.np
	local cells = C3
	local playing = np and np.status == "Playing"
	local bars = {}
	for i = 1, cells do
		local target = not np and 0 or (not playing) and (0.1 + 0.08 * math.abs(math.sin(i * 0.7))) or playing and (0.25 + 0.75 * math.abs(math.sin(t * (2.1 + (i % 7) * 0.37) + i * 1.3))
			* (0.55 + 0.45 * math.sin(t * 0.9 + i * 0.21) ^ 2)) or 0.06
		EQ[i] = (EQ[i] or 0) + (target - (EQ[i] or 0)) * 0.35
	end
	-- three rows tall: each bar is 24 eighths
	local eq_rows = {}
	for r = 1, 3 do
		local row = {}
		for i = 1, cells do
			local c = lerp(C.pink, C.lavender, i / cells)
			local total = np and math.max(1, math.floor(EQ[i] * 24 + 0.5)) or (r == 3 and 1 or 0)
			local f = math.max(0, math.min(8, total - (3 - r) * 8))
			row[#row + 1] = f == 0 and " " or fg(np and lerp(c, "#ffffff", (3 - r) * 0.12) or TRACK, VERT[f + 1])
		end
		eq_rows[r] = table.concat(row)
	end
	bars = eq_rows
	local lines
	if np then
		local pos = np.pos + (playing and (t - np.at) or 0)
		local frac = np.len > 0 and pos / np.len or 0
		lines = {
			fg(C.bright, "<b>" .. esc(cut(np.title ~= "" and np.title or "untitled", cells - 3)) .. "</b>"),
			fg(C.muted, esc(cut((np.artist ~= "" and np.artist or "unknown artist") .. (np.album ~= "" and (" · " .. np.album) or ""), cells))),
			bars[1], bars[2], bars[3],
			fg(C.pink, playing and "▶ " or "‖ ") .. ebar(frac, cells - 7 - len(mmss(pos)) - len(mmss(np.len)), C.pink)
				.. fg(C.muted, " " .. mmss(pos)) .. fg(C.empty, "/" .. mmss(np.len)),
			fg(C.empty, "via ") .. fg(C.muted, esc((np.player or ""):lower())) .. DOT .. fg(playing and C.green or C.yellow, np.status:lower()),
		}
		w.p_np.hint:set_markup(fg(playing and C.pink or C.empty, playing and "♪" or "‖"))
	else
		lines = {
			fg(C.empty, "· nothing playing ·"),
			fg(C.empty, "start something and it shows up here"),
			bars[1], bars[2], bars[3],
			fg(TRACK, "‖ [" .. string.rep("░", cells - 14) .. "]") .. fg(C.empty, " -:--/-:--"),
			"",
		}
		w.p_np.hint:set_markup(fg(C.empty, "idle"))
	end
	w.np:set_markup(table.concat(lines, "\n"))
end

local function render_sys(w, dt)
	local moving = false
	local function tv(k, v) local x, m = tween(k, v, dt); if m then moving = true end; return x end
	local cells = C1 - 5 - 2 - 6
	local function row(label, frac, col, val) return fg(C.muted, pad(label, 5)) .. ebar(frac, cells, col) .. fg(col, lpad(val, 6)) end
	local cpu = tv("cpu", D.cpu / 100)
	local mem = tv("mem", D.mem / 100)
	local lines = {
		row("cpu", cpu, cpu > 0.8 and KILL or C.green, math.floor(cpu * 100 + 0.5) .. "%"),
	}
	-- every core as a vertical eighth
	local cs = {}
	for i, v in ipairs(D.cores) do
		local x = tv("core" .. i, v / 100)
		cs[#cs + 1] = fg(lerp(C.green, x > 0.8 and KILL or C.cyan, x), vert(math.max(0.06, x)))
	end
	lines[#lines + 1] = fg(C.muted, pad("cores", 6)) .. table.concat(cs) .. fg(C.empty, "  " .. #D.cores .. " threads")
	lines[#lines + 1] = row("mem", mem, mem > 0.85 and KILL or C.cyan, math.floor(mem * 100 + 0.5) .. "%")
	if D.swaptot then
		local sw = tv("swap", D.swap / 100)
		lines[#lines + 1] = row("swap", sw, C.lavender, math.floor(sw * 100 + 0.5) .. "%")
	end
	if D.temp then
		local tp = tv("temp", (D.temp - 25) / 70)
		lines[#lines + 1] = row("temp", tp, D.temp > 80 and KILL or C.yellow, math.floor(D.temp + 0.5) .. "°")
	end
	if D.gpu then
		local g = tv("gpu", D.gpu.util / 100)
		lines[#lines + 1] = row("gpu", g, C.peach, math.floor(g * 100 + 0.5) .. "%")
		local vr = tv("vram", D.gpu.used / math.max(1, D.gpu.total))
		lines[#lines + 1] = row("vram", vr, C.pink, string.format("%.1fG", D.gpu.used / 1024))
	end
	lines[#lines + 1] = sep(C1)
	lines[#lines + 1] = kv("load", fg(C.text, D.load or "?"), 5) .. DOT .. fg(C.muted, (D.tasks or "?") .. " tasks")
	if D.memused then
		lines[#lines + 1] = kv("ram", fg(C.text, string.format("%.1f", D.memused)) .. fg(C.empty, string.format(" / %.1f GB", D.memtot or 0)), 5)
			.. (D.gpu and (DOT .. fg(C.muted, D.gpu.temp .. "° gpu")) or "")
	end
	while #lines > 9 do table.remove(lines, #lines - 2) end
	w.sys:set_markup(table.concat(lines, "\n"))
	w.p_sys.hint:set_markup(fg(C.empty, D.gpu and esc(cut(D.gpu.name, 14)) or esc(HOST)))
	return moving
end

-- calendar (monday first, week numbers, today in a solid tile) + the sky beside it
local MOONS = { "🌑", "🌒", "🌓", "🌔", "🌕", "🌖", "🌗", "🌘" }
local MOON_ASCII = { "( )", "(|)", "(◐", "(◑", "(●)", "◐)", "◑)", "|)" }
local function render_cal(w)
	local y, m, today = tonumber(os.date("%Y")), tonumber(os.date("%m")), tonumber(os.date("%d"))
	local wd = (tonumber(os.date("%w", os.time({ year = y, month = m, day = 1, hour = 12 }))) + 6) % 7
	local days = tonumber(os.date("%d", os.time({ year = y, month = m + 1, day = 0, hour = 12 })))
	local out = { fg(C.empty, "wk  ") .. fg(C.muted, "mo tu we th fr ") .. fg(lerp(C.cyan, "#000000", 0.25), "sa su") }
	local d = 1 - wd
	while d <= days do
		local wk = tonumber(os.date("%V", os.time({ year = y, month = m, day = math.max(1, math.min(days, d + 3)), hour = 12 })))
		local line = { fg(RULE, string.format("%2d", wk)) .. "  " }
		local this_week = today >= d and today < d + 7
		for col = 0, 6 do
			local day = d + col
			local cell
			if day < 1 or day > days then cell = fg(TRACK, "··")
			else
				local ds = string.format("%2d", day)
				local weekend = col >= 5
				if day == today then cell = "<span background='" .. C.cyan .. "' foreground='#000000'><b>" .. ds .. "</b></span>"
				elseif day < today then cell = fg(weekend and lerp(C.cyan, "#000000", 0.55) or C.empty, ds)
				else cell = fg(weekend and C.cyan or (this_week and C.bright or C.text), ds) end
			end
			line[#line + 1] = cell .. (col < 6 and " " or "")
		end
		out[#out + 1] = table.concat(line)
		d = d + 7
	end
	while #out < 7 do out[#out + 1] = "" end
	local left = days - today
	out[#out + 1] = fg(C.muted, left .. " days left in " .. os.date("%B"):lower())
	w.cal:set_markup(table.concat(out, "\n"))
	-- the sky: sun track, moon, year
	local wx = comp.weather and comp.weather()
	local astro = wx and wx.days and wx.days[1] and wx.days[1].astronomy and wx.days[1].astronomy[1]
	local function mins(s)
		if not s then return nil end
		local h, mi, ap = s:match("(%d+):(%d+)%s*(%a*)")
		if not h then return nil end
		h, mi = tonumber(h), tonumber(mi)
		if ap == "PM" and h < 12 then h = h + 12 elseif ap == "AM" and h == 12 then h = 0 end
		return h * 60 + mi
	end
	local rise, set = mins(astro and astro.sunrise), mins(astro and astro.sunset)
	local nowm = tonumber(os.date("%H")) * 60 + tonumber(os.date("%M"))
	local sky = { fg(C.yellow, "<b>sky</b>") }
	local TRACK_W = 20
	if rise and set then
		local f = (nowm - rise) / (set - rise)
		local up = f >= 0 and f <= 1
		local pos = math.floor(clamp01(f) * (TRACK_W - 1) + 0.5)
		local tr = {}
		for i = 0, TRACK_W - 1 do
			tr[#tr + 1] = i == pos and fg(up and C.yellow or C.muted, up and "●" or "○")
				or fg(i < pos and lerp(C.yellow, "#000000", 0.5) or TRACK, "─")
		end
		sky[#sky + 1] = fg(C.peach, "☀ ") .. table.concat(tr)
		sky[#sky + 1] = fg(C.muted, string.format("%02d:%02d", rise // 60, rise % 60)) .. string.rep(" ", TRACK_W - 8)
			.. fg(C.muted, string.format("%02d:%02d", set // 60, set % 60))
		local day = set - rise
		sky[#sky + 1] = fg(C.empty, "daylight ") .. fg(C.text, string.format("%dh %02dm", day // 60, day % 60))
		local to = up and (set - nowm) or ((rise - nowm) % 1440)
		sky[#sky + 1] = fg(C.empty, up and "sunset in " or "sunrise in ") .. fg(C.yellow, string.format("%dh %02dm", to // 60, to % 60))
	else
		sky[#sky + 1] = fg(C.empty, "· no sun data yet ·")
		for _ = 1, 3 do sky[#sky + 1] = "" end
	end
	-- moon phase from the date (synodic month from a known new moon)
	local phase = ((os.time() - 947182440) / 86400 / 29.530588853) % 1
	local idx = math.floor(phase * 8 + 0.5) % 8 + 1
	local names = { "new", "waxing crescent", "first quarter", "waxing gibbous", "full", "waning gibbous", "last quarter", "waning crescent" }
	sky[#sky + 1] = fg(C.lavender, MOON_ASCII[idx]) .. " " .. fg(C.text, names[idx]) .. fg(C.empty, string.format(" %d%%", math.floor((1 - math.cos(phase * 2 * math.pi)) / 2 * 100 + 0.5)))
	local tm = os.date("*t")
	local leap = (tm.year % 4 == 0 and tm.year % 100 ~= 0) or tm.year % 400 == 0
	sky[#sky + 1] = fg(C.empty, "year ") .. fg(C.text, ((leap and 366 or 365) - tm.yday) .. " days left")
	local to_weekend = (6 - ((tm.wday + 5) % 7)) - 1
	sky[#sky + 1] = fg(C.empty, "weekend ") .. fg(C.cyan, to_weekend <= 0 and "now ✦" or ("in " .. to_weekend .. "d"))
	w.sky:set_markup(table.concat(sky, "\n"))
	w.p_cal.hint:set_markup(fg(C.empty, "wk " .. os.date("%V")))
end

local function render_net(w)
	local cells = C3
	local peak = 1024
	for _, v in ipairs(D.rxh) do peak = math.max(peak, v) end
	for _, v in ipairs(D.txh) do peak = math.max(peak, v) end
	local function norm(list)
		local o = {}
		for i, v in ipairs(list) do o[i] = (math.log(1 + v) / math.log(1 + peak)) ^ 1.6 end
		return o
	end
	local rx = braille(norm(D.rxh), cells, 3, C.green, lerp(C.green, "#000000", 0.75))
	local tx = braille(norm(D.txh), cells, 2, C.peach, lerp(C.peach, "#000000", 0.75))
	local icon = D.ntype == "wifi" and "\u{f05a9}" or D.ntype == "ethernet" and "\u{f0200}" or "\u{f0319}"
	local lines = {
		fg(D.ssid and C.peach or KILL, icon .. " ") .. fg(C.text, esc(cut(D.ssid and require("configuration.streamer").mask(D.ssid) or "offline", 30)))
			.. DOT .. fg(C.muted, D.ntype or "—"), -- (no ip address on the lock screen)
		rx[1], rx[2], rx[3], tx[1], tx[2],
		fg(C.green, "↓ " .. lpad(human(D.rx, true), 8)) .. "  " .. fg(C.peach, "↑ " .. lpad(human(D.tx, true), 8))
			.. fg(C.empty, "  peak ") .. fg(C.muted, human(peak, true)),
		sep(cells),
		fg(C.empty, "since boot ") .. fg(C.green, "↓" .. human(D.rxtot)) .. " " .. fg(C.peach, "↑" .. human(D.txtot)),
	}
	w.net:set_markup(table.concat(lines, "\n"))
	w.p_net.hint:set_markup(fg(C.empty, "2 min"))
end

local function render_wx(w)
	local wx = comp.weather and comp.weather()
	if not wx then
		w.wx:set_markup(fg(C.empty, "· no weather yet ·") .. "\n\n\n\n")
		w.p_wx.hint:set_markup("")
		return
	end
	local cur = wx.cur or {}
	local today = wx.days and wx.days[1] or {}
	local glyph = comp.weather_glyph and comp.weather_glyph(wx.cond) or "☁"
	local tcol = wx.temp >= 33 and C.peach or wx.temp >= 24 and C.yellow or wx.temp >= 14 and C.green or C.cyan
	local lines = {
		fg(tcol, glyph .. " ") .. fg(tcol, "<b>" .. wx.temp .. "°</b>") .. fg(C.text, " " .. esc(cut((wx.cond or ""):lower(), C1 - 8))),
		fg(C.muted, "feels ") .. fg(C.text, (cur.FeelsLikeC or "?") .. "°") .. DOT .. fg(C.muted, "hum ") .. fg(C.cyan, (cur.humidity or "?") .. "%")
			.. DOT .. fg(C.muted, "uv ") .. fg(C.yellow, cur.uvIndex or "?"),
		fg(C.muted, "wind ") .. fg(C.text, (cur.windspeedKmph or "?") .. " km/h " .. (cur.winddir16Point or ""))
			.. DOT .. fg(C.muted, "low ") .. fg(C.cyan, (today.mintempC or "?") .. "°") .. fg(C.muted, " hi ") .. fg(C.peach, (today.maxtempC or "?") .. "°"),
	}
	-- today, every 3 hours: temperature as bars, rain chance under it
	local hourly = today.hourly or {}
	local lo, hi = 99, -99
	for _, hr in ipairs(hourly) do local v = tonumber(hr.tempC); if v then lo, hi = math.min(lo, v), math.max(hi, v) end end
	local temps, rains = {}, {}
	for i, hr in ipairs(hourly) do
		if i > 8 then break end
		local v = tonumber(hr.tempC) or lo
		local r = tonumber(hr.chanceofrain) or 0
		local f = hi > lo and (v - lo) / (hi - lo) or 0.5
		local hh = math.floor((tonumber(hr.time) or 0) / 100)
		local current = tonumber(os.date("%H")) >= hh and tonumber(os.date("%H")) < hh + 3
		temps[#temps + 1] = fg(current and C.bright or lerp(C.cyan, C.peach, f), vert(0.15 + 0.85 * f):rep(3)) .. " "
		rains[#rains + 1] = fg(r > 50 and C.cyan or C.empty, lpad(math.floor(r) .. "%", 3)) .. " "
	end
	lines[#lines + 1] = table.concat(temps)
	lines[#lines + 1] = table.concat(rains)
	w.wx:set_markup(table.concat(lines, "\n"))
	local ago = math.floor((os.time() - (wx.fetched or os.time())) / 60)
	w.p_wx.hint:set_markup(fg(C.empty, "today · rain · " .. (ago < 1 and "now" or ago .. "m ago")))
end

local function render_away(w)
	local held = {}
	local N = package.loaded["configuration.notifications"]
	if N and N.history then for _, e in ipairs(N.history) do if not D.seen[e] then held[#held + 1] = e end end end
	local cells = C2
	local out = {}
	if #held == 0 then
		out = { fg(C.empty, "· all quiet ·"), fg(C.empty, "notifications that arrive while locked wait here,"),
			fg(C.empty, "and stay in the notification history afterwards"), "", "" }
	else
		for i = 1, math.min(4, #held) do
			local e = held[i]
			local app = (e.appname or ""):lower()
			local title = e.title ~= "" and e.title or e.text or ""
			local when = e.time and os.date("%H:%M", e.time) or ""
			local room = cells - 4 - 12 - 7
			out[#out + 1] = fg(i == 1 and C.red or C.muted, "● ") .. fg(C.bright, esc(pad(cut(title, room), room)))
				.. fg(C.empty, " " .. esc(lpad(cut(app, 10), 10))) .. fg(RULE, " " .. when)
		end
		while #out < 4 do out[#out + 1] = "" end
		out[5] = #held > 4 and fg(C.muted, "+ " .. (#held - 4) .. " more") or ""
	end
	w.away:set_markup(table.concat(out, "\n"))
	w.p_away.hint:set_markup(#held > 0 and fg(C.red, "<b>" .. #held .. " new</b>") or fg(C.empty, "0"))
end

local function render_sess(w)
	local cells = C3
	local clients, tags_used = 0, {}
	for _, c in ipairs(client.get()) do
		if c.valid and not c.skip_taskbar then
			clients = clients + 1
			if c.first_tag then tags_used[c.first_tag] = true end
		end
	end
	local nt = 0
	for _ in pairs(tags_used) do nt = nt + 1 end
	local clip = package.loaded["configuration.clipboard"]
	local hist, pinned = 0, 0
	if clip then for _, it in ipairs(clip.items) do if not it.archived then hist = hist + 1 end; if it.pinned then pinned = pinned + 1 end end end
	local lines = {
		fg(C.muted, "up ") .. fg(C.text, dur(D.up or 0)) .. DOT .. fg(C.text, esc(cut(KERNEL:match("^[%d%.]+%-?%d*") or KERNEL, 12)))
			.. DOT .. fg(C.muted, "awesome ") .. fg(C.text, esc(AWESOME_V)),
		fg(C.lavender, clients .. "") .. fg(C.muted, " windows · ") .. fg(C.lavender, nt .. "") .. fg(C.muted, " ws · ")
			.. fg(C.accent, hist .. "") .. fg(C.muted, " clips · ") .. fg(C.pink, pinned .. "") .. fg(C.muted, " pinned"),
	}
	local dcells = cells - 9 - 2 - 12
	for i = 1, 2 do
		local d = D.disks[i]
		if d then
			local f = d.used / math.max(1, d.size)
			local name = d.target == "/" and "/" or d.target:match("[^/]+$")
			lines[#lines + 1] = fg(C.muted, pad(cut(name, 8), 9)) .. ebar(f, dcells, f > 0.9 and KILL or C.lavender)
				.. fg(C.text, lpad(human(d.size - d.used), 7)) .. fg(C.empty, " free")
		else
			lines[#lines + 1] = ""
		end
	end
	local N = package.loaded["configuration.notifications"]
	local function flag(name, on) return fg(C.muted, name .. " ") .. fg(on and C.green or C.empty, on and "on" or "off") end
	local mode = N and N.mode or "all"
	lines[#lines + 1] = flag("sounds", snd.enabled) .. DOT .. fg(C.muted, "notifs ")
		.. fg(mode == "all" and C.green or mode == "priority" and C.peach or KILL, mode) .. DOT .. fg(C.muted, "procs ")
		.. fg(C.text, (D.running or "?") .. "") .. fg(C.empty, " running")
	w.sess:set_markup(table.concat(lines, "\n"))
	w.p_sess.hint:set_markup(fg(C.empty, esc(USER)))
end

local function render_info(w, dt)
	local moving = render_sys(w, dt)
	if render_when(w, dt) then moving = true end
	render_cal(w); render_net(w); render_wx(w); render_away(w); render_sess(w)
	return moving
end
local CAPTIONS = { "gengar is keeping watch", "gengar is guarding your desktop", "shhh… gengar is listening",
	"gengar ate your windows (temporarily)", "gengar won't tell anyone", "back soon? gengar waits" }

-- ── the password ────────────────────────────────────────────────────────────
local function check(pw, done)
	local pid, _, stdin = awesome.spawn({ CHKPWD, USER, "nullok" }, false, true, false, false, function(reason, code)
		done(reason == "exit" and code == 0)
	end)
	if type(pid) == "string" or not stdin then done(false); return end
	local out = Gio.UnixOutputStream.new(stdin, true)
	out:write_all(pw .. "\0")
	out:close()
end
M._check = function(pw, done) check(pw, done) end -- (for testing the helper)

-- ── motion ──────────────────────────────────────────────────────────────────
-- in:  the blur window fades up (compositor), then cards rise into place one after another,
--      headers drawing their rules and decoding their titles, bars filling from zero
-- out: cards sink and fade (reverse order), then the blur fades away to the live desktop
local lock_t, outro_t
local session = 0
local function motion(t)
	local busy = false
	for _, w in pairs(covers) do
		local veil
		if outro_t then
			veil = 1 - smooth(clamp01((t - outro_t - 0.16) / (OUTRO - 0.16)))
		else
			veil = smooth(clamp01((t - lock_t) / INTRO_VEIL))
		end
		if w.veil and w.veil.opacity ~= veil then w.veil.opacity = veil end
		if w.side then
			local o = outro_t and 1 - smooth(clamp01((t - outro_t) / 0.3)) or smooth(clamp01((t - lock_t - 0.1) / 0.4))
			w.clock.opacity = o
			if not awesome.composite_manager_running and outro_t then w.ui.opacity = veil end
		end
		if veil > 0 and veil < 1 then busy = true end
	end
	if not main then return busy end
	local n = #main.order
	for i, p in ipairs(main.order) do
		local k, dy, wipe
		if outro_t then
			-- out: the ▓▒░ band runs back up each card (the last to arrive goes first), then it fades
			local a = clamp01((t - outro_t - (n - i) * 0.025) / 0.3)
			wipe = 1 - smooth(a)
			k = 1 - clamp01((a - 0.75) / 0.25)
			dy = math.floor(ease(a) * 10 + 0.5)
		else
			-- in: each card pops up (a little rise) and resolves top → bottom through the band
			local a = clamp01((t - lock_t - 0.08 - (i - 1) * 0.045) / 0.5)
			k = clamp01(a * 5)
			wipe = smooth(a)
			dy = math.floor((1 - out_back(clamp01(a * 1.4))) * 14 + 0.5)
			p.rule = ease(clamp01((t - lock_t - 0.2 - (i - 1) * 0.045) / 0.45))
		end
		if p.k ~= k or p.dy ~= dy or p.wipe ~= wipe then
			busy = true
			if p.dy ~= dy then p.dy = dy; p.slot:emit_signal("widget::layout_changed") end
			p.k, p.wipe = k, wipe
			p.bg.opacity = k
			p.veil:emit_signal("widget::redraw_needed")
			p.rule_w:emit_signal("widget::redraw_needed")
		end
		if not outro_t and (p.k < 1 or wipe < 1) then paint_head(p, t) end
	end
	if not awesome.composite_manager_running and outro_t then main.ui.opacity = 1 end
	return busy
end

local function teardown()
	if anim then anim:stop() end
	if poll_timer then poll_timer:stop() end
	for _, w in pairs(covers) do
		w.ui.visible = false
		if w.veil then w.veil.visible = false end
	end
	covers, main, panels = {}, nil, {}
	st.pw, st.typed = "", {}
	gears.timer.delayed_call(collectgarbage, "collect") -- (the screenshots)
end
local function unlock()
	if not M.locked then return end
	session = session + 1
	M.locked = false
	os.remove(STATE)
	if grabber then awful.keygrabber.stop(grabber); grabber = nil end
	teardown()
	local N = package.loaded["configuration.notifications"]
	if N then N.locked = false end
end
M.unlock = unlock
-- (testing: play the success + outro without a password)
M._fail = function() -- (testing)
	if not M.locked then return end
	st.fails, st.status, st.status_t, st.pw, st.typed, st.shake = st.fails + 1, "wrong", now(), "", {}, now()
	G.red, G.vy, st.glitch_at = now(), 180, now()
	st.wait = st.fails >= 3; st.retry_delay = st.wait and 2 or 0.5; st.wait_until = st.status_t + st.retry_delay
end
M._succeed = function() if M.locked then st.status, st.status_t, st.typed = "ok", now(), {} end end

local function submit()
	if st.busy or st.status ~= "idle" or st.pw == "" then return end
	local attempt, pw = session, st.pw
	st.busy, st.status, st.status_t, st.pw = true, "checking", now(), ""
	check(pw, function(ok)
		if session ~= attempt or not M.locked then return end
		st.status_t, st.typed = now(), {}
		if ok then
			st.status = "ok"
			G.vy, G.flash = -520, now()
			snd.play("unmute")
		else
			st.fails = st.fails + 1
			snd.play("error")
			st.status, st.pw, st.typed, st.shake = "wrong", "", {}, now()
			G.red, G.vy = now(), 180
			st.glitch_at = now() -- the clock glitches
			st.wait = st.fails >= 3
			st.retry_delay = st.wait and 2 or 0.5
			st.wait_until = st.status_t + st.retry_delay
		end
	end)
end

local function grab()
	if grabber then awful.keygrabber.stop(grabber) end
	grabber = awful.keygrabber.run(function(mods, key, event)
		if event ~= "press" then return end
		st.caret_t = now()
		local ctrl = false
		st.caps = false
		for _, m in ipairs(mods) do
			if m == "Control" then ctrl = true elseif m == "Lock" then st.caps = true end
		end
		if key == "Caps_Lock" then st.caps = not st.caps end
		if key == "Return" or key == "KP_Enter" then submit(); return end
		if st.busy then return end
		if st.status == "wrong" then st.status = "idle" end
		if key == "Escape" or (ctrl and key == "u") then st.pw, st.typed = "", {}
		elseif key == "BackSpace" then
			st.pw = st.pw:sub(1, (utf8.offset(st.pw, -1) or 1) - 1)
			st.typed[#st.typed] = nil
		elseif not ctrl and (key == "space" or utf8.len(key) == 1) then
			st.pw = st.pw .. (key == "space" and " " or key)
			st.typed[#st.typed + 1] = now()
			G.vy = G.vy - 60 -- he perks up as you type
		end
	end)
end

function M.lock()
	if M.locked then return end
	session = session + 1
	M.locked = true
	local resumed = gears.filesystem.file_readable(STATE)
	if not resumed then
		local f = io.open(STATE, "w"); if f then f:write(os.time()); f:close() end
	end
	st.since = tonumber(read(STATE) or "") or os.time()
	st.pw, st.typed, st.status, st.fails, st.busy, st.wait = "", {}, "idle", 0, false, false
	st.wait_until, st.status_t, st.shake, st.caps = nil, now(), 0, false
	G.y, G.vy, G.flash, G.red = 0, -200, nil, nil
	TW = {}
	comp.close_popups()
	pcall(function() require("configuration.launcher").close() end)
	local clipboard = package.loaded["configuration.clip_ui"]
	if clipboard then clipboard.close(true) end
	grab()
	local N = package.loaded["configuration.notifications"]
	if N then N.locked = true end
	D.seen = {}
	if N and N.history then for _, e in ipairs(N.history) do D.seen[e] = true end end
	-- photograph every screen first, before anything is shown
	local shots = {}
	for s in screen do shots[s] = blurred(s) end
	covers, main = {}, nil
	local composited = awesome.composite_manager_running
	for s in screen do
		local w = s == screen.primary and build_main(s, shots[s]) or build_side(s, shots[s])
		if composited then
			w.veil = cover(s, "#000000")
			w.veil:setup({ picture(shots[s]), layout = wibox.layout.stack })
			w.veil.opacity = 0
		end
		if not w.side then main = w end
		covers[s] = w
	end
	if #frames == 0 then
		for k = 0, 99 do
			local path = string.format("%sframe-%02d.png", SPRITE_DIR, k)
			if not gears.filesystem.file_readable(path) then break end
			frames[#frames + 1] = gears.surface.load_uncached_silently(path, false) or nil
		end
	end
	if main and #frames > 0 then main.sprite.image = frames[frame_i] end
	if main then main.caption:set_markup(fg(C.empty, CAPTIONS[math.random(#CAPTIONS)])) end
	lock_t, outro_t = now(), nil
	sample(); sample_slow()
	local t = now()
	for _, p in ipairs(panels) do p.k, p.dy, p.rule, p.wipe, p.bg.opacity = 0, 14, 0, 0, 0; paint_head(p, t) end
	for _, w in pairs(covers) do
		render_clock(w, t)
		if not w.side then render_unlock(w, t); render_np(w, t); render_info(w, 0) end
		-- the blur first (opacity 0, it fades up), the cards' window above it
		if w.veil then w.veil.visible = true end
		w.ui.visible = true
	end
	motion(t)
	snd.play("toggle_off")
	-- one clock for all motion while locked: 60 fps while things move, 30 when idle
	local last = now()
	local info_due = 0
	anim = gears.timer({ timeout = 1 / 60, callback = function()
		local t2 = now()
		local dt = math.min(0.1, t2 - last)
		last = t2
		if st.status == "ok" then
			if not outro_t and t2 - st.status_t >= SUCCESS_BEAT then outro_t = t2; snd.play("toggle_on") end
			if outro_t and t2 - outro_t >= OUTRO then unlock(); return end
		elseif st.wait_until and t2 >= st.wait_until then
			st.busy, st.wait, st.wait_until = false, false, nil
		end
		local busy = motion(t2)
		if main then
			G.vy = G.vy + (-180 * G.y - 11 * G.vy) * dt
			G.y = G.y + G.vy * dt
			local gy = math.floor(G.y + 0.5)
			main.sprite_m.bottom = math.max(0, FLOOR_H - 14 - gy)
			main.sprite_m.top = math.max(0, gy)
			frame_t = frame_t + dt
			if frame_t > 0.1 and #frames > 0 then frame_t = 0; frame_i = frame_i % #frames + 1; main.sprite.image = frames[frame_i] end
			local fl = G.flash and (t2 - G.flash) / 0.4
			main.sprite.opacity = (fl and fl < 1) and (0.5 + 0.5 * math.abs(math.cos(fl * math.pi * 2))) or 1
			local rows = main.stage._rows or 20
			for _, d in ipairs(drops) do
				d.y = d.y + d.speed * dt * (1 + (#st.typed > 0 and 0.7 or 0))
				if d.y - d.len > rows then new_drop(d) end
				if math.random() < 0.08 then d.g[math.random(0, rows)] = RAIN_GLYPHS[math.random(#RAIN_GLYPHS)] end
			end
			main.stage:emit_signal("widget::redraw_needed")
			st.caret = ((t2 - (st.caret_t or 0)) % 1.06) < 0.53
			render_unlock(main, t2)
			render_np(main, t2)
			for _, p in ipairs(panels) do if p.pulse or p.tint or p.k < 1 then paint_head(p, t2) end end
			-- the info cards: redrawn while their bars glide, else once a second
			if t2 >= info_due then
				if render_info(main, dt) then info_due = t2 else info_due = t2 + 1 end
			end
		end
		for _, w in pairs(covers) do render_clock(w, t2) end
		-- when nothing is moving, drop to 30 fps
		local want = (busy or #st.typed > 0 or st.status ~= "idle") and 1 / 60 or 1 / 30
		if anim.timeout ~= want then anim.timeout = want; anim:again() end
	end })
	anim:start()
	poll_timer = gears.timer({ timeout = 1, autostart = true, callback = function()
		sample()
		if math.floor(now()) % 4 == 0 then sample_slow() end
		if M.locked and not keygrabber.isrunning() then grab() end -- (something took the keyboard: take it back)
	end })
end

-- awesome restarted while locked: lock again straight away
if gears.filesystem.file_readable(STATE) then gears.timer.delayed_call(M.lock) end

return M
