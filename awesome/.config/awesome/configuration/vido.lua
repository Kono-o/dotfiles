-- ── vido: the screen recorder (Print Screen · Mod4+Shift+R · the tray's vido tile) ─────────
-- Like snap, minus the drawing: the live screen dims, drag a region (click a window · space for
-- the whole screen), pick a few options in the dock beside it and hit record (enter).
--   ● record        enter            audio    a   none · mic · system · mic + system
--   fps         f   15 · 24 · 30 · 60                cursor   c   shown / hidden
--   delay       d   off · 3 · 5 · 10 s               format   g   mp4 · mkv · webm · gif
--   codec           h.264 · h.265 · vp9 · av1        quality      max · high · balanced · small
--   size            original · 1080p · 720p · 480p   cap          no limit · 8 … 100 MB
--   streamer        forced on for this recording (default) · or left as the tray has it
-- While recording:
--   · a thin frame sits just outside the region (never in the video)
--   · the bar shows [REC ● 00:42] in place of part of the music widget (it borrows the width,
--     so nothing else on the bar moves); click it or press Print Screen again to stop
--   · click [×] on the badge, then [discard?], to cancel without saving
--   · streamer mode is forced on and locked unless turned off in the dock (addresses, network names, the city, clipboard and
--     notification text stay hidden until the recording ends)
-- When it stops: [✓ saved 00:42] for a few seconds (click: open it), the file's copied to the
-- clipboard as a file (paste it into a chat), and a card with a thumbnail.
-- ffmpeg x11grab → a near-lossless temp mkv; on stop it's encoded to the chosen output (the badge
-- shows the %), or kept raw if that fails. A recording survives an awesome restart.
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local lgi = require("lgi")
local cairo, GLib, Pango, PangoCairo = lgi.cairo, lgi.GLib, lgi.Pango, lgi.PangoCairo
local comp = require("configuration.wibox_components")
local snd = require("configuration.sound")
local tools = require("configuration.tools")
local stm = require("configuration.streamer")
local filter_panel = require("configuration.filter_panel")
local video_filters = require("configuration.video_filters")
local preview_capture = require("configuration.vido_preview")
local C = comp.colors
local lerp = comp.helpers.lerp_hex
local xesc = gears.string.xml_escape

local M = {}
local HOME = os.getenv("HOME")
local CACHE = gears.filesystem.get_cache_dir()
local CFG_FILE = CACHE .. "vido_settings.lua"
local RUN_FILE = CACHE .. "vido_run"
local FONT = "JetBrainsMono Nerd Font SemiBold 9.5"
local BIG = "JetBrainsMono Nerd Font Bold 17" -- (the countdown's block digits)
-- 3×5 block digits for the countdown
local DIGITS = {
	["0"] = { "###", "#.#", "#.#", "#.#", "###" }, ["1"] = { ".#.", "##.", ".#.", ".#.", "###" },
	["2"] = { "###", "..#", "###", "#..", "###" }, ["3"] = { "###", "..#", "###", "..#", "###" },
	["4"] = { "#.#", "#.#", "###", "..#", "..#" }, ["5"] = { "###", "#..", "###", "..#", "###" },
	["6"] = { "###", "#..", "###", "#.#", "###" }, ["7"] = { "###", "..#", "..#", "..#", "..#" },
	["8"] = { "###", "#.#", "###", "#.#", "###" }, ["9"] = { "###", "#.#", "###", "..#", "###" },
}
local RULE = "#3a4252"
local REC = C.red
local function now() return GLib.get_monotonic_time() / 1e6 end
local function clamp(v, a, b) return v < a and a or v > b and b or v end
local function ease(t) t = clamp(t, 0, 1); return 1 - (1 - t) ^ 3 end
local T_IN, T_OUT, T_UI = 0.09, 0.08, 0.1
local function rgb(cr, hex, a)
	local r, g, b = gears.color.parse_color(hex)
	cr:set_source_rgba(r, g, b, a or 1)
end
local function sp(col, s, bold)
	s = "<span foreground='" .. col .. "'>" .. s .. "</span>"
	return bold and "<b>" .. s .. "</b>" or s
end
local function tilde(p) return (p:gsub("^" .. HOME:gsub("%p", "%%%0"), "~")) end
local function path_tail(path, n)
	local start = utf8.offset(path, -n, #path + 1)
	return start and start > 1 and "…" .. path:sub(start) or path
end
local function mmss(sec)
	sec = math.max(0, math.floor(sec))
	if sec >= 3600 then return string.format("%d:%02d:%02d", sec // 3600, sec % 3600 // 60, sec % 60) end
	return string.format("%02d:%02d", sec // 60, sec % 60)
end
local cfg
local function play(n, gap) if cfg.sound then snd.play(n, gap) end end

-- ── settings ──
cfg = {
	dir = HOME .. "/Videos/vido", audio = "none", fps = 30, format = "mp4", cursor = true, delay = 3,
	codec = "h264", quality = "balanced", scale = 0, limit = 0,
	streamer = true, -- (force streamer mode on while this records)
	dim = 0.6, sound = true, outline = true, copy_file = true, notify_saved = true,
	name = "date", filters = "[]",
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
local AUDIO = { "none", "mic", "system", "both" }
local AUDIO_NAME = { none = "no audio", mic = "mic", system = "system", both = "mic + system" }
local AUDIO_ICON = { none = "\u{f075f}", mic = "\u{f130}", system = "\u{f028}", both = "\u{f1de}" }
-- output: what the capture gets turned into once it stops
--   format   mp4 · mkv · webm · gif          codec    h.264 · h.265 · vp9 · av1
--   quality  max (as captured) · high · balanced · small
--   size     original · 1080p · 720p · 480p (height, never upscaled)
--   limit    a file-size cap (for chats): the bitrate's worked out from the length
local OPTS = {
	audio = AUDIO, fps = { 15, 24, 30, 60 }, format = { "mp4", "mkv", "webm", "gif" }, cursor = { true, false }, streamer = { true, false },
	delay = { 0, 3, 5, 10 }, codec = { "h264", "h265", "vp9", "av1" }, quality = { "max", "high", "balanced", "small" },
	scale = { 0, 1080, 720, 480 }, limit = { 0, 8, 10, 25, 50, 100 },
}
local CODEC_NAME = { h264 = "h.264", h265 = "h.265", vp9 = "vp9", av1 = "av1" }
-- webm only holds vp9 / av1; the rest take anything here
local function codec_ok(fmt, c) return fmt ~= "webm" or c == "vp9" or c == "av1" end
local function fix_codec()
	if not codec_ok(cfg.format, cfg.codec) then cfg.codec = "vp9" end
end
local function cycle(key, d)
	local list, i = OPTS[key], 1
	for j, v in ipairs(list) do if v == cfg[key] then i = j end end
	cfg[key] = list[(i - 1 + (d or 1)) % #list + 1]
	if key == "codec" and not codec_ok(cfg.format, cfg.codec) then return cycle(key, d) end
	fix_codec()
	save_cfg()
	play("tick", 0.03)
end
fix_codec()

-- ── text ──
local fonts = {}
local function layout_for(cr, s, font)
	local l = PangoCairo.create_layout(cr)
	fonts[font] = fonts[font] or Pango.FontDescription.from_string(font)
	l:set_font_description(fonts[font])
	l:set_markup(s, -1)
	return l
end
local function text(cr, s, x, y, font)
	local l = layout_for(cr, s, font or FONT)
	cr:move_to(math.floor(x), math.floor(y))
	PangoCairo.show_layout(cr, l)
	cr:new_path()
	return l:get_pixel_size()
end
local function measure(cr, s, font) return layout_for(cr, s, font or FONT):get_pixel_size() end

-- ═══════════════════════════ the selection overlay ═══════════════════════════
-- the screen stays live underneath (the compositor blends this window over it)
local S -- the session while choosing a region; nil otherwise
local R -- the recording, while one runs (and while it's being finished)
awesome.register_xproperty("_KONO_GHOST", "boolean")
awesome.register_xproperty("_KONO_REC_EDGE", "boolean")
local ov = wibox({ ontop = true, visible = false, type = "splash", bg = "#00000000", cursor = "crosshair" })
ov:set_xproperty("_KONO_GHOST", true)
local canvas = wibox.widget.base.make_widget()
ov.widget = canvas
local anim
local function dirty()
	canvas:emit_signal("widget::redraw_needed")
	if anim and not anim.started then anim:start() end
end
local function norm(x0, y0, x1, y1)
	return { x = math.min(x0, x1), y = math.min(y0, y1), w = math.abs(x1 - x0), h = math.abs(y1 - y0) }
end
local function inside(r, x, y) return r and x >= r.x and y >= r.y and x < r.x + r.w and y < r.y + r.h end
-- x264 / yuv420p need even sizes: the region shrinks by a pixel where it has to
local function even(r)
	return { x = r.x, y = r.y, w = math.max(2, r.w - r.w % 2), h = math.max(2, r.h - r.h % 2), name = r.name }
end

-- hit regions, rebuilt each draw
local Rg, Rnext = {}, {}
local CHW, panel_transform
local function reg(x, y, w, h, t)
	t = t or {}
	x, y, w, h = filter_panel.transform(panel_transform, x, y, w, h, t)
	t.x, t.y, t.w, t.h = x, y, w, h
	Rnext[#Rnext + 1] = t
	return S and inside(t, S.mx, S.my)
end
local function region_at(x, y)
	for i = #Rg, 1, -1 do if inside(Rg[i], x, y) then return Rg[i] end end
end
local function hov(key, hot)
	local h = S.hov[key] or 0
	local target = hot and 1 or 0
	h = h + (target - h) * 0.45
	if math.abs(h - target) < 0.03 then h = target else S.busy = now() end
	S.hov[key] = h
	return h
end

-- list rows in the desktop's style: [░ content ░], the shade stepping up with hover
local WC = require("configuration.window_colors")
local SHADES = { "░", "▒", "▓", "█" }
local pal_cache = {}
local function pals(hex)
	if pal_cache[hex] then return pal_cache[hex] end
	local P = WC.palette(hex)
	local d = function(c, k) return lerp(c, "#000000", k) end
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
	for k, v in pairs(a) do o[k] = lerp(v, b[k] or v, t) end
	return o
end
local function row(cr, x, y, w, left, right, on, t)
	local hot = reg(x, y, w, 19, t)
	local hv = hov("row" .. x .. ":" .. y, hot)
	local sv = hov("on" .. x .. ":" .. y, on)
	local P = pals(t.col or REC)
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
end

-- ── the dock: snap's list panel, minus the drawing ──
--   capture   audio ▾ · fps ▾ · cursor · delay ▾
--   output    format ▾ · codec ▾ · quality ▾ · size ▾ · limit ▾
--   ● record · folder | ✕ cancel
-- each ▾ opens a dropdown card beside it (header + choices), like snap's
local DW, DROW, DSEP = 224, 20, 7
local DOCK_H = 8 + 14 * DROW + 3 * DSEP + 6
local function dock_pos()
	local s, g = S.sel, S.g
	local x, side = s.x + s.w + 9, "right"
	if x + DW + 4 > g.width then x, side = s.x - DW - 9, "left" end
	if x < 4 then x, side = s.x + s.w - DW - 6, "inside" end
	return x, clamp(s.y, 4, g.height - DOCK_H - 4), side
end
local function card(cr, x, y, w, h)
	cr:save(); cr:translate(x, y)
	gears.shape.rounded_rect(cr, w, h, 5)
	rgb(cr, "#000000", 0.95); cr:fill()
	cr:restore()
	reg(x, y, w, h, { swallow = true })
end
--  icon  title ──────
local function header(cr, x, y, w, icon, title, col)
	local m = sp(col, icon) .. "  " .. sp(C.bright, xesc(title), true) .. " "
	local tw = text(cr, m, x, y)
	text(cr, sp(RULE, string.rep("─", math.max(0, math.floor((w - tw) / CHW)))), x + tw, y)
	return 20
end
local start_rec, close -- (below)
local function mb(v) return v == 0 and "no limit" or (v .. " MB") end
local function px(v) return v == 0 and "original" or (v .. "p") end
local MENU = {
	audio = { icon = "\u{f130}", col = C.green, title = "audio", list = AUDIO,
		name = function(v) return AUDIO_NAME[v] end, glyph = function(v) return AUDIO_ICON[v] end,
		note = function(v) return cfg.format == "gif" and v ~= "none" and "not in gifs" or nil end },
	fps = { icon = "\u{f0567}", col = C.cyan, title = "frame rate", list = OPTS.fps,
		name = function(v) return v .. " fps" end,
		note = function(v) return v == 60 and "smooth · more cpu" or v == 15 and "light" or nil end },
	delay = { icon = "\u{f051f}", col = C.yellow, title = "countdown", list = OPTS.delay,
		name = function(v) return v == 0 and "off" or (v .. " seconds") end },
	format = { icon = "\u{f0219}", col = C.lavender, title = "format", list = OPTS.format,
		name = function(v) return v end,
		note = function(v) return ({ mp4 = "plays anywhere", mkv = "survives crashes", webm = "vp9 / av1 · web",
			gif = "no audio · ≤ 15 fps" })[v] end },
	codec = { icon = "\u{f1c8}", col = C.pink, title = "codec", list = OPTS.codec,
		name = function(v) return CODEC_NAME[v] end,
		ok = function(v) return codec_ok(cfg.format, v) end,
		note = function(v)
			if not codec_ok(cfg.format, v) then return "not in " .. cfg.format end
			return ({ h264 = "fast · everywhere", h265 = "smaller · slower", vp9 = "web · slower", av1 = "smallest · slowest" })[v]
		end },
	quality = { icon = "\u{f0e4}", col = C.peach, title = "quality", list = OPTS.quality,
		name = function(v) return v end,
		note = function(v) return ({ max = "as captured · no wait", high = "big files", balanced = "good · smaller",
			small = "softer · tiny" })[v] end },
	scale = { icon = "\u{f065}", col = C.cyan, title = "size", list = OPTS.scale,
		name = px, note = function(v) return v == 0 and "as selected" or "max height" end },
	limit = { icon = "\u{f1c0}", col = C.yellow, title = "file size cap", list = OPTS.limit,
		name = mb, note = function(v) return v == 8 and "discord free" or v == 0 and "quality decides" or nil end },
}
local function draw_menu(cr, x, by, side, key)
	local m = MENU[key]
	-- as wide as its widest choice (name + note), so nothing ever overlaps
	local w = 180
	for _, v in ipairs(m.list) do
		local note = m.note and m.note(v)
		local nw = measure(cr, xesc(m.name(v))) + (note and measure(cr, xesc(note)) + 3 * CHW or 0) + (m.glyph and 3 * CHW or 0)
		w = math.max(w, math.ceil(nw + 7 * CHW + 16))
	end
	local h = 30 + #m.list * 20 + 4
	local mx = (side == "left") and x - w - 6 or x + DW + 6
	if mx + w > S.g.width - 4 then mx = x - w - 6 end
	if mx < 4 then mx = x + DW + 6 end
	local my = clamp(by - 6, 4, S.g.height - h - 4)
	card(cr, mx, my, w, h)
	local yy = my + 6 + header(cr, mx + 8, my + 4, w - 16, m.icon, m.title, m.col)
	for _, v in ipairs(m.list) do
		local on = cfg[key] == v
		local ok = not m.ok or m.ok(v)
		local g = m.glyph and (sp(on and m.col or C.muted, m.glyph(v)) .. "  ") or ""
		local note = m.note and m.note(v)
		row(cr, mx + 4, yy, w - 8, g .. sp(on and C.bright or ok and C.text or C.empty, xesc(m.name(v))),
			note and sp(C.empty, xesc(note)) or nil, on,
			{ col = m.col, press = function()
				if not ok then play("error"); return end
				cfg[key] = v; fix_codec(); save_cfg(); S.menu = nil; play("tick", 0.03)
			end })
		yy = yy + 20
	end
end
local function slider(cr, x, y, fraction, change, persist, control)
	local cells = 18
	local n = math.floor(clamp(fraction, 0, 1) * cells + 0.5)
	local label = sp(C.muted, "[") .. sp(C.lavender, string.rep("█", n)) .. sp(C.faint, string.rep("░", cells - n)) .. sp(C.muted, "]")
	local w = text(cr, label, x, y)
	local function at(px) change(clamp((px - x - CHW) / (w - 2 * CHW), 0, 1)) end
	reg(x, y - 1, w, 20, { press = at, drag = at, up = persist, control = control })
end

local function draw_settings(cr, x, by, side)
	local w, h = 315, 220
	local left = side == "left" and x - w - 6 or x + DW + 6
	if left + w > S.g.width - 4 then left = x - w - 6 end
	left = clamp(left, 4, math.max(4, S.g.width - w - 4))
	local y = clamp(by + DROW - h, 4, math.max(4, S.g.height - h - 4))
	card(cr, left, y, w, h)
	local yy = y + 7 + header(cr, left + 8, y + 4, w - 16, "\u{f013}", "settings", C.lavender)
	local function item(label, value, action, cursor)
		row(cr, left + 4, yy, w - 8, sp(C.text, label), sp(C.muted, value), false,
			{ press = action, cursor = cursor, col = C.lavender })
		yy = yy + DROW
	end
	local function toggle(key, label)
		item(label, cfg[key] and "on" or "off", function() cfg[key] = not cfg[key]; save_cfg() end)
	end
	item("save to", xesc(path_tail(S.edit_dir or tilde(cfg.dir), 19)) .. (S.edit_dir and "▏" or ""), function()
		S.edit_dir = S.edit_dir or tilde(cfg.dir)
	end, "xterm")
	item("filename", cfg.name == "date_region" and "date + region" or "date", function()
		cfg.name = cfg.name == "date_region" and "date" or "date_region"
		save_cfg()
	end)
	item("open folder", "→", function()
		gears.filesystem.make_directories(cfg.dir)
		awful.spawn({ "xdg-open", cfg.dir }, false)
		close()
	end)
	toggle("outline", "recording outline")
	toggle("copy_file", "copy saved file")
	toggle("notify_saved", "saved notification")
	toggle("sound", "sound")
	text(cr, sp(C.text, "dim"), left + 18, yy)
	slider(cr, left + 75, yy, cfg.dim / .95, function(f) cfg.dim = .95 * f end, save_cfg)
	text(cr, sp(C.muted, math.floor(cfg.dim * 100 + .5) .. "%"), left + w - 46, yy)
end

local function update_preview()
	local rect = even(S.sel)
	S.preview:request(rect, video_filters.output_graph(rect.w, rect.h, cfg.format, cfg.scale, cfg.filters))
end

local function close_menu()
	if S.menu == "filters" then S.preview:pause() end
	S.menu = nil
end

local function draw_filters(cr, placed)
	cr:save()
	cr:translate(placed.x, placed.y)
	cr:scale(placed.scale, placed.scale)
	panel_transform = placed
	filter_panel.draw(cr, 0, 0, {
		colors = C, sp = sp, card = card, row = row, text = text, measure = measure,
		header = function(ctx, px, py, w) header(ctx, px, py, w, "\u{f0d0}", "filters", C.lavender) end,
		slider = function(ctx, px, py, fraction, set, id) slider(ctx, px, py, fraction, set, save_cfg, "param_" .. id) end,
	}, {
		label = "Frame preview · effects apply on save", stack = S.effects, index = S.fx_index, tab = S.fx_tab,
		supports = video_filters.supports, params = video_filters.params,
		before = S.preview_before,
		status = S.preview.error or (S.preview.requested ~= S.preview.finished and S.preview.requested and "Applying…" or nil),
		compare = function() S.preview_before = not S.preview_before end,
		close = close_menu, page = function(tab) S.fx_tab = tab end,
		select = function(i) S.fx_index = i end,
		change = function(action, value)
			S.fx_index = filter_panel.change(S.effects, S.fx_index, action, value)
			S.fx_tab = "stack"
			cfg.filters = video_filters.encode(S.effects)
			S.preview_before = false
			update_preview()
			if action ~= "parameter" then save_cfg() end
		end,
	})
	panel_transform = nil
	cr:restore()
end

local function draw_dock(cr)
	local x, y, side = dock_pos()
	card(cr, x, y, DW, DOCK_H)
	local by, w = y + 4, DW - 8
	local function sep() rgb(cr, RULE); cr:rectangle(x + 10, by + 3, DW - 20, 1); cr:fill(); by = by + DSEP end
	local function tick(id) return sp(S.menu == id and (MENU[id] and MENU[id].col or C.lavender) or "#5b6298", "▾") end
	local menu_y
	local function opt(key, glyph, gcol, label)
		if S.menu == key then menu_y = by end
		row(cr, x + 4, by, w, sp(gcol, glyph) .. "  " .. label, tick(key), S.menu == key,
			{ col = MENU[key].col, press = function()
				S.menu = S.menu ~= key and key or nil; S.menu_t = now(); play("tick", 0.03)
			end, back = function() cycle(key, -1) end, fwd = function() cycle(key, 1) end })
		by = by + DROW
	end
	local gif = cfg.format == "gif"
	local function lab(k, v, dim) return sp(C.muted, k .. " ") .. sp(dim and C.empty or C.text, v) end
	-- capture
	local a = cfg.audio
	opt("audio", AUDIO_ICON[a], (a == "none" or gif) and C.muted or C.green,
		sp((a == "none" or gif) and C.muted or C.text, gif and "no audio (gif)" or AUDIO_NAME[a]))
	opt("fps", "\u{f0567}", C.cyan, lab("fps", gif and math.min(cfg.fps, 15) or cfg.fps))
	row(cr, x + 4, by, w, sp(cfg.cursor and C.peach or C.muted, "\u{f01bf}") .. "  "
		.. lab("cursor", cfg.cursor and "shown" or "hidden", not cfg.cursor), nil, false,
		{ col = C.peach, press = function() cycle("cursor") end })
	by = by + DROW
	-- streamer mode for this recording: on hides addresses / names / clipboard / notifications
	-- until it ends (and can't be turned off meanwhile); off leaves the tray toggle as it is
	row(cr, x + 4, by, w, sp(cfg.streamer and C.lavender or C.muted, cfg.streamer and "\u{f033e}" or "\u{f05f9}") .. "  "
		.. lab("streamer", cfg.streamer and "forced on" or (stm.on and "on (tray)" or "off"), not cfg.streamer and not stm.on), nil, false,
		{ col = C.lavender, press = function() cycle("streamer") end })
	by = by + DROW
	opt("delay", "\u{f051f}", cfg.delay == 0 and C.muted or C.yellow, lab("delay", cfg.delay == 0 and "off" or (cfg.delay .. " s"), cfg.delay == 0))
	sep()
	-- output
	opt("format", "\u{f0219}", C.lavender, lab("format", cfg.format))
	opt("codec", "\u{f1c8}", gif and C.muted or C.pink, lab("codec", gif and "—" or CODEC_NAME[cfg.codec], gif))
	opt("quality", "\u{f0e4}", C.peach, lab("quality", cfg.quality))
	opt("scale", "\u{f065}", C.cyan, lab("size", px(cfg.scale), cfg.scale == 0))
	opt("limit", "\u{f1c0}", cfg.limit == 0 and C.muted or C.yellow, lab("cap", mb(cfg.limit), cfg.limit == 0 or gif))
	sep()
	for _, item in ipairs({
		{ "filters", "\u{f0d0}", #S.effects > 0 and ("filters · " .. #S.effects) or "filters" },
		{ "settings", "\u{f013}", "settings" },
	}) do
		local key = item[1]
		if S.menu == key then menu_y = by end
		row(cr, x + 4, by, w, sp(C.lavender, item[2]) .. "  " .. sp(C.text, item[3]), tick(key), S.menu == key, {
			control = key, col = C.lavender, press = function()
				if S.menu == key then close_menu(); return end
				S.menu, S.menu_t = key, now()
				if key == "filters" then S.preview_before = false; update_preview() end
			end,
		})
		by = by + DROW
	end
	sep()
	row(cr, x + 4, by, w, sp(REC, "●") .. "  " .. sp(C.bright, "record", true), nil, true,
		{ col = REC, press = function() start_rec() end })
	by = by + DROW
	row(cr, x + 4, by, w, sp(C.red, "✕") .. "  " .. sp(C.text, "cancel"), nil, false, { col = C.red, press = function() close() end })
	if S.menu == "settings" then draw_settings(cr, x, menu_y, side)
	elseif S.menu and menu_y then
		local k = ease((now() - (S.menu_t or 0)) / 0.08)
		if k < 1 then
			S.busy = now()
			cr:push_group(); cr:translate((1 - k) * (side == "left" and 6 or -6), 0)
			draw_menu(cr, x, menu_y, side, S.menu)
			cr:pop_group_to_source(); cr:paint_with_alpha(k)
		else draw_menu(cr, x, menu_y, side, S.menu) end
	end
end

-- the size above the region's corner:  1280 × 720 · firefox
local function draw_size(cr, r, extra)
	local m = sp(C.bright, r.w .. " × " .. r.h) .. (extra and sp(C.muted, " · " .. xesc(extra)) or "")
	local tw, th = measure(cr, m)
	local x = clamp(r.x - 2, 4, S.g.width - tw - 14)
	local y = r.y - th - 10
	if y < 4 then y = r.y + 6 end
	rgb(cr, "#000000", 0.95); cr:rectangle(x, y, tw + 10, th + 4); cr:fill()
	rgb(cr, REC); cr:rectangle(x, y + th + 3, tw + 10, 1); cr:fill()
	text(cr, m, x + 5, y + 2)
end
-- the region's frame: hairline + corner brackets (red: it's a recorder)
local function frame(cr, r, live)
	local col = live and REC or lerp(REC, "#000000", 0.3)
	rgb(cr, col, live and 0.6 or 0.45); cr:set_line_width(1)
	cr:rectangle(r.x - 0.5, r.y - 0.5, r.w + 1, r.h + 1); cr:stroke()
	local L, o = math.min(18, r.w / 2, r.h / 2), 2
	rgb(cr, col); cr:set_line_width(3)
	cr:set_line_cap(cairo.LineCap.SQUARE)
	local x0, y0, x1, y1 = r.x - o, r.y - o, r.x + r.w + o, r.y + r.h + o
	for _, c in ipairs({ { x0, y0, 1, 1 }, { x1, y0, -1, 1 }, { x1, y1, -1, -1 }, { x0, y1, 1, -1 } }) do
		cr:move_to(c[1] + c[3] * L, c[2]); cr:line_to(c[1], c[2]); cr:line_to(c[1], c[2] + c[4] * L)
	end
	cr:stroke()
	cr:set_line_cap(cairo.LineCap.BUTT)
end

-- resize handles (corners and edge midpoints)
local function handle_at(x, y)
	if S.mode ~= "edit" then return nil end
	local r = S.sel
	local x0, y0, x1, y1, xm, ym = r.x, r.y, r.x + r.w, r.y + r.h, r.x + r.w / 2, r.y + r.h / 2
	for _, h in ipairs({ { x0, y0, "l", "t" }, { xm, y0, nil, "t" }, { x1, y0, "r", "t" }, { x1, ym, "r", nil },
		{ x1, y1, "r", "b" }, { xm, y1, nil, "b" }, { x0, y1, "l", "b" }, { x0, ym, "l", nil } }) do
		if math.abs(x - h[1]) <= 7 and math.abs(y - h[2]) <= 7 then return h end
	end
end

-- the dimmed area gets snap's dot-matrix texture: one faint dot every 5 px
local DOTS
do
	local d = cairo.ImageSurface.create(cairo.Format.ARGB32, 5, 5)
	local dc = cairo.Context.create(d)
	local r, g, b = gears.color.parse_color(REC)
	dc:set_source_rgba(r, g, b, 0.11)
	dc:rectangle(0, 0, 1, 1); dc:fill()
	DOTS = cairo.SurfacePattern.create(d)
	DOTS:set_extend(cairo.Extend.REPEAT)
end
function canvas:fit(_, w, h) return w, h end
function canvas:draw(_, cr, W, H)
	if not S then return end
	Rnext = {}
	CHW = CHW or measure(cr, "x")
	local t = now()
	local k = ease((t - S.t0) / T_IN) * (S.closing and (1 - ease((t - S.closing) / T_OUT)) or 1)
	local hi = S.sel or S.hover
	if S.menu == "filters" and S.sel and not S.closing then
		local placed, area = filter_panel.layout(S.sel, W, H)
		cr:set_source_rgba(0, 0, 0, area == S.sel and cfg.dim or 1)
		cr:paint()
		local image = not S.preview_before and S.preview.filtered or S.preview.original
		if image then
			cr:save()
			cr:translate(area.x, area.y)
			cr:scale(area.w / image:get_width(), area.h / image:get_height())
			cr:set_source_surface(image, 0, 0)
			cr:rectangle(0, 0, image:get_width(), image:get_height())
			cr:fill()
			cr:restore()
		end
		frame(cr, area, false)
		draw_filters(cr, placed)
		Rg = Rnext
		return
	end
	-- dim around the region
	cr:set_fill_rule(cairo.FillRule.EVEN_ODD)
	cr:rectangle(0, 0, W, H)
	if hi then cr:rectangle(hi.x, hi.y, hi.w, hi.h) end
	cr:set_source_rgba(0, 0, 0, cfg.dim * k)
	cr:fill_preserve()
	cr:save(); cr:clip(); cr:set_source(DOTS); cr:paint_with_alpha(k); cr:restore()
	cr:new_path()
	cr:set_fill_rule(cairo.FillRule.WINDING)
	local fading = k < 1
	if fading then cr:push_group() end
	if S.mode == "count" then
		-- the countdown, in ascii: a card in the middle of the region with the number in block
		-- pixels (██ lit, ░░ unlit; a ▓ flicker as each number lands) and a bar draining under it
		local left = math.max(0, S.count_end - t)
		local n = math.max(1, math.ceil(left))
		local since = math.ceil(left) - left -- 0 → 1 through each second
		frame(cr, S.sel, true)
		local str = tostring(n)
		local rows = {}
		local landing = since < 0.12
		for r = 1, 5 do
			local out = {}
			for i = 1, #str do
				local bm = DIGITS[str:sub(i, i)][r]
				for c = 1, 3 do
					local on = bm:sub(c, c) == "#"
					out[#out + 1] = on and sp(landing and lerp(REC, C.bright, 0.5) or C.bright, landing and "▓▓" or "██")
						or sp(lerp(REC, "#000000", 0.72), "░░")
				end
				if i < #str then out[#out + 1] = sp(lerp(REC, "#000000", 0.72), "░░") end
			end
			rows[r] = table.concat(out)
		end
		local big = table.concat(rows, "\n")
		local bw, bh = measure(cr, big, BIG)
		local CELLS = 18
		local cw = math.max(bw + 40, (CELLS + 2) * CHW + 40)
		local ch = 30 + bh + 14 + 20 + 12
		local x, y = math.floor(S.sel.x + S.sel.w / 2 - cw / 2), math.floor(S.sel.y + S.sel.h / 2 - ch / 2)
		card(cr, x, y, cw, ch)
		rgb(cr, "#000000"); cr:rectangle(x + 4, y + 4, cw - 8, ch - 8); cr:fill() -- (solid: the region behind isn't dimmed)
		header(cr, x + 12, y + 8, cw - 24, "●", "rec in", REC)
		text(cr, big, x + (cw - bw) / 2, y + 32, BIG)
		-- the drain: [██████▓░░░░] 2.4 s (the edge cell fades ░▒▓, like the mic meter)
		local frac = left / math.max(0.001, S.count_total or 1)
		local exact = frac * CELLS
		local full = math.floor(exact)
		local part = full < CELLS and ({ "░", "▒", "▓" })[math.floor((exact - full) * 3) + 1] or nil
		local bar = sp(lerp(REC, "#000000", 0.45), "[", true) .. sp(REC, string.rep("█", full) .. (part or ""))
			.. sp(lerp(REC, "#000000", 0.75), string.rep("░", CELLS - full - (part and 1 or 0))) .. sp(lerp(REC, "#000000", 0.45), "]", true)
		local secs = sp(C.muted, string.format(" %.1f s", left))
		local tw2 = measure(cr, bar .. secs)
		text(cr, bar .. secs, x + (cw - tw2) / 2, y + 32 + bh + 12)
	else
		if S.mode == "select" and not S.drag then
			rgb(cr, REC, 0.25)
			cr:rectangle(0, math.floor(S.my), W, 1); cr:rectangle(math.floor(S.mx), 0, 1, H); cr:fill()
		end
		if hi then
			frame(cr, hi, S.sel ~= nil)
			local e = even(hi)
			draw_size(cr, e, not S.sel and S.hover and S.hover.name or S.sel and S.label or nil)
		end
		if S.mode == "edit" and not S.closing then
			S.rec_sel = even(S.sel)
			local a = ease((t - (S.sel_t or 0)) / T_UI)
			if a < 1 then
				cr:push_group(); cr:translate(0, (1 - a) * 6); draw_dock(cr); cr:pop_group_to_source(); cr:paint_with_alpha(a)
			else draw_dock(cr) end
		end
	end
	if fading then cr:pop_group_to_source(); cr:paint_with_alpha(k) end
	Rg = S.closing and {} or Rnext
end

-- ── input ──
local function full_rect() return { x = 0, y = 0, w = S.g.width, h = S.g.height } end
local function window_at(x, y)
	for _, wn in ipairs(S.wins) do if inside(wn, x, y) then return wn end end
end
local function select_rect(r, label)
	S.sel = { x = r.x, y = r.y, w = r.w, h = r.h }
	S.sel_t, S.label, S.mode, S.hover = now(), label, "edit", nil
	S.rec_sel = even(S.sel)
	play("tick", 0.03)
end
local function set_cursor()
	if S.drag then return end
	local c = "crosshair"
	local r = region_at(S.mx, S.my)
	if r then c = r.cursor or "left_ptr"
	elseif S.mode == "edit" then
		local h = handle_at(S.mx, S.my)
		if h then
			c = (h[3] and h[4]) and ((h[3] == "l") == (h[4] == "t") and "top_left_corner" or "top_right_corner")
				or h[3] and "sb_h_double_arrow" or "sb_v_double_arrow"
		elseif inside(S.sel, S.mx, S.my) then c = "fleur" end
	end
	if ov.cursor ~= c then ov.cursor = c end
end

local function accept_directory()
	if not S.edit_dir then return end
	local dir = S.edit_dir:gsub("^~", HOME)
	if dir ~= "" then cfg.dir = dir; save_cfg() end
	S.edit_dir = nil
end

local function press(b, x, y)
	if S.mode == "count" then return end
	if b == 3 then
		if S.edit_dir then S.edit_dir = nil; return end
		local r = region_at(x, y)
		if S.menu then close_menu(); return end
		if r and r.back then r.back(); return end
		if S.mode == "edit" then S.mode, S.sel, S.label = "select", nil, nil; S.hover = window_at(x, y)
		else close() end
		return
	end
	if b == 4 or b == 5 then
		local r = region_at(x, y)
		if r and r.back then if b == 4 then r.back() else (r.fwd or r.press)() end end
		return
	end
	if b ~= 1 then return end
	local r = region_at(x, y)
	if S.edit_dir and not (r and r.cursor == "xterm") then accept_directory() end
	if r then
		if r.press then r.press(x, y) end
		if r.drag then S.drag = { kind = "ui", fn = r.drag, up = r.up } end
		return
	end
	if S.menu then close_menu(); return end
	if S.mode == "select" then S.drag = { kind = "new", x0 = x, y0 = y }; return end
	local h = handle_at(x, y)
	if h then S.drag = { kind = "resize", h = h, r0 = S.sel }; return end
	if inside(S.sel, x, y) then S.drag = { kind = "move", x0 = x, y0 = y, r0 = S.sel }; return end
	S.mode, S.sel = "select", nil -- a click outside: pick again
	S.drag = { kind = "new", x0 = x, y0 = y }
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
		if math.abs(x - d.x0) > 3 or math.abs(y - d.y0) > 3 then d.moved = true end
		if d.moved then S.hover = norm(d.x0, d.y0, clamp(x, 0, S.g.width), clamp(y, 0, S.g.height)) end
	elseif d.kind == "resize" then
		local r0, h = d.r0, d.h
		local x0, y0, x1, y1 = r0.x, r0.y, r0.x + r0.w, r0.y + r0.h
		if h[3] == "l" then x0 = x elseif h[3] == "r" then x1 = x end
		if h[4] == "t" then y0 = y elseif h[4] == "b" then y1 = y end
		local r = norm(clamp(x0, 0, S.g.width), clamp(y0, 0, S.g.height), clamp(x1, 0, S.g.width), clamp(y1, 0, S.g.height))
		S.sel = { x = r.x, y = r.y, w = math.max(16, r.w), h = math.max(16, r.h) }
		S.label = "region"
	elseif d.kind == "move" then
		S.sel = { x = clamp(d.r0.x + x - d.x0, 0, S.g.width - d.r0.w), y = clamp(d.r0.y + y - d.y0, 0, S.g.height - d.r0.h), w = d.r0.w, h = d.r0.h }
		S.label = "region"
	end
end
local function release(b, x, y)
	if b ~= 1 then return end
	local d = S.drag
	S.drag = nil
	if not d then return end
	if d.kind == "ui" then
		if d.up then d.up(x, y) end
	elseif d.kind == "new" then
		if d.moved and S.hover and S.hover.w >= 16 and S.hover.h >= 16 then select_rect(S.hover, "region")
		else
			local wn = window_at(x, y)
			if wn then select_rect(wn, wn.name) else select_rect(full_rect(), "screen") end
		end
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
	if not S or event ~= "press" then return end
	if S.edit_dir then
		if key == "Escape" then S.edit_dir = nil
		elseif key == "Return" or key == "KP_Enter" then
			accept_directory()
		elseif key == "BackSpace" then
			local last = utf8.offset(S.edit_dir, -1)
			if last then S.edit_dir = S.edit_dir:sub(1, last - 1) end
		else
			S.edit_dir = S.edit_dir .. (path_keys[key] or (key == "space" and " ") or (utf8.len(key) == 1 and key) or "")
		end
		dirty()
		return
	end
	if key == "Escape" then if S.menu then close_menu(); dirty() else close() end; return end
	if S.mode == "count" then
		if key == "Return" or key == "KP_Enter" then S.count_end = now() end
		return
	end
	if S.menu == "filters" or S.menu == "settings" then return end
	local shift = false
	for _, m in ipairs(mods) do if m == "Shift" then shift = true end end
	if key == "space" and S.mode == "select" then select_rect(full_rect(), "screen")
	elseif key == "Return" or key == "KP_Enter" then
		if S.mode == "edit" then start_rec() else select_rect(full_rect(), "screen") end
	elseif key == "a" then cycle("audio", shift and -1 or 1)
	elseif key == "f" then cycle("fps")
	elseif key == "g" then cycle("format")
	elseif key == "c" then cycle("cursor")
	elseif key == "d" then cycle("delay", shift and -1 or 1)
	elseif S.mode == "edit" and (key == "Left" or key == "Right" or key == "Up" or key == "Down") then
		local k = shift and 10 or 1
		local dx = key == "Left" and -k or key == "Right" and k or 0
		local dy = key == "Up" and -k or key == "Down" and k or 0
		S.sel.x = clamp(S.sel.x + dx, 0, S.g.width - S.sel.w)
		S.sel.y = clamp(S.sel.y + dy, 0, S.g.height - S.sel.h)
	end
	dirty()
end

-- frames only while something moves
anim = gears.timer({ timeout = 1 / 60, callback = function()
	if not S then return end
	local t = now()
	if S.closing then
		if t - S.closing > T_OUT + 0.02 then
			local after = S.after
			S = nil
			prev, Rg, Rnext = {}, {}, {}
			ov.visible = false
			M._anim_stop()
			if after then gears.timer.start_new(0.12, function() after(); return false end) end -- (off screen first)
		else dirty() end
		return
	end
	if S.mode == "count" then
		if t >= S.count_end then
			local sel = S.rec_sel
			close(true, true)
			S.after = function() start_rec(sel) end
			S.closing = t - T_OUT -- (gone at once: nothing of it may end up in the video)
		end
		dirty(); return
	end
	if t - S.t0 < T_IN + 0.05 or t - (S.sel_t or 0) < T_UI + 0.05 or t - (S.busy or 0) < 0.05 then dirty()
	else anim:stop() end
end })
function M._anim_stop() anim:stop() end

local function ungrab()
	if mousegrabber.isrunning() then mousegrabber.stop() end
	if keygrab then awful.keygrabber.stop(keygrab); keygrab = nil end
end
close = function(keep_lock, quiet)
	tools.release("vido")
	if not S or S.closing then return end
	if not keep_lock and not R then stm.lock(false) end
	if not quiet then play("close") end
	S.closing, S.drag = now(), nil
	S.preview:close()
	ungrab()
	ov.cursor = "left_ptr"
	anim:again()
end

-- ═══════════════════════════ the frame round a recording ═══════════════════════════
-- four slim windows just outside the region (so they're never in the video), clicks pass through
local edges = {}
local function edge_box()
	local w = wibox({ ontop = true, visible = false, type = "dock", bg = REC, input_passthrough = true })
	w:set_xproperty("_KONO_GHOST", true)
	w:set_xproperty("_KONO_REC_EDGE", true)
	return w
end
local function show_edges(scr, r)
	local g = scr.geometry
	local T = 2
	local sides = {
		{ x = r.x - T - 1, y = r.y - T - 1, w = r.w + 2 * T + 2, h = T },
		{ x = r.x - T - 1, y = r.y + r.h + 1, w = r.w + 2 * T + 2, h = T },
		{ x = r.x - T - 1, y = r.y - T - 1, w = T, h = r.h + 2 * T + 2 },
		{ x = r.x + r.w + 1, y = r.y - T - 1, w = T, h = r.h + 2 * T + 2 },
	}
	for i, s in ipairs(sides) do
		edges[i] = edges[i] or edge_box()
		local e = edges[i]
		-- Clip each side to this monitor without drawing inside the capture.
		local x, y = math.max(0, s.x), math.max(0, s.y)
		local width, height = math.min(g.width, s.x + s.w) - x, math.min(g.height, s.y + s.h) - y
		local ok = width > 0 and height > 0
		if ok then
			e.screen = scr
			e:geometry({ x = g.x + x, y = g.y + y, width = width, height = height })
		end
		e.visible = ok
	end
end
local function hide_edges() for _, e in ipairs(edges) do e.visible = false end end

-- ═══════════════════════════ the bar badge ═══════════════════════════
--  [REC ● 00:42]  → [⠋ saving] → [✓ saved 00:42] → gone
-- it lives inside the music widget: it grows from 0 while the scrolling title shrinks by the
-- same amount, so the bar's total never changes
local TW = comp.TW
local B = { w = 0, target = 0, phase = nil, t0 = 0, shown = false }
local badge = wibox.widget.base.make_widget()
local BAR_FONT = comp.font
local GLYPHS = { "#", "%", "&", "@", "$", "*", "+", "=", "/", "\\", "|", "<", ">", "?", "!", "~" }
local SPIN = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }
local function badge_cells()
	local t = now()
	local cells = {} -- { char, colour, bold }
	local function add(s, col, bold) for _, ch in utf8.codes(s) do cells[#cells + 1] = { utf8.char(ch), col or C.text, bold } end end
	local dim = lerp(REC, "#000000", 0.45)
	if B.phase == "rec" then
		-- full-saturation red: it has to be impossible to miss
		local el = R and (R.frames and R.frames / R.fps or os.time() - R.wall0) or 0
		local starting = R and R.started and (R.frames or 0) == 0
		local blink = (t - B.t0) % 1 < 0.6
		add("[", dim, true); add("REC", REC, true); add(" ")
		add("●", blink and REC or dim); add(" ")
		add(starting and "starting" or mmss(el), "#ffffff", true); add("]", dim, true)
	elseif B.phase == "enc" then
		local Y = C.yellow
		add("[", lerp(Y, "#000000", 0.45), true); add(SPIN[math.floor(t * 12) % #SPIN + 1], Y); add(" ")
		add(B.pct and string.format("%s %02d%%", B.what or "encoding", B.pct) or (B.what or "saving"), C.text)
		add("]", lerp(Y, "#000000", 0.45), true)
	elseif B.phase == "done" or B.phase == "raw" then
		local G = B.phase == "raw" and C.yellow or C.green
		add("[", lerp(G, "#000000", 0.45), true); add("✓", G, true); add(" saved ", C.text)
		add(B.dur or "", C.bright, true); add("]", lerp(G, "#000000", 0.45), true)
	elseif B.phase == "err" then
		add("[", dim, true); add("✕", REC, true); add(" failed", C.text); add("]", dim, true)
	elseif B.phase == "cancel" or B.phase == "cancelled" then
		add("[", dim, true); add("×", REC, true)
		add(B.phase == "cancel" and " discarding" or " discarded", C.text)
		add("]", dim, true)
	end
	-- the decode as it changes state: each character scrambles, then locks in left to right
	if B.phase == "cancelled" then return cells, false end
	local d = t - (B.phase_t or 0)
	for i, c in ipairs(cells) do
		if c[1] ~= " " and d < 0.06 + i * 0.025 then
			cells[i] = { GLYPHS[math.random(#GLYPHS)], lerp(c[2], "#000000", 0.35), false }
		end
	end
	return cells, d < 0.06 + #cells * 0.025 + 0.05
end
local function badge_markup()
	local cells, decoding = badge_cells()
	local out = {}
	for _, c in ipairs(cells) do
		local s = "<span foreground='" .. c[2] .. "'>" .. xesc(c[1]) .. "</span>"
		out[#out + 1] = c[3] and "<b>" .. s .. "</b>" or s
	end
	return table.concat(out), decoding
end
local badge_layout, cancel_layout
local CANCEL_GAP = 4
local function cancel_markup()
	return B.phase == "rec" and sp(REC, B.arm_until and "[discard?]" or "[×]", true) or nil
end
function badge:fit(_, _, h) return math.floor(B.w + 0.5), h end
function badge:draw(_, cr, w, h)
	if w <= 0 then return end
	badge_layout = badge_layout or PangoCairo.create_layout(cr)
	badge_layout:set_font_description(Pango.FontDescription.from_string(BAR_FONT))
	badge_layout:set_markup(B.markup or "", -1)
	local tw, th = badge_layout:get_pixel_size()
	cr:rectangle(0, 0, w, h); cr:clip()
	if B.phase == "rec" then -- a deep red plate behind it, pulsing with the dot
		cr:set_source(gears.color((now() - B.t0) % 1 < 0.6 and "#46000b" or "#280005"))
		cr:rectangle(0, 3, w, h - 6); cr:fill()
	end
	cr:move_to(0, math.floor((h - th) / 2))
	PangoCairo.show_layout(cr, badge_layout)
	local cancel = cancel_markup()
	B.cancel_x = nil
	if cancel then
		cancel_layout = cancel_layout or PangoCairo.create_layout(cr)
		cancel_layout:set_font_description(Pango.FontDescription.from_string(BAR_FONT))
		cancel_layout:set_markup(cancel, -1)
		local cw, ch = cancel_layout:get_pixel_size()
		local x = tw + CANCEL_GAP
		cr:move_to(x, math.floor((h - ch) / 2))
		PangoCairo.show_layout(cr, cancel_layout)
		if x + math.min(cw, 8) <= w then B.cancel_x = x end
	end
end
local measure_l
local function measure_bar(m)
	if not measure_l then
		measure_l = PangoCairo.create_layout(cairo.Context.create(cairo.ImageSurface.create(cairo.Format.ARGB32, 1, 1)))
		measure_l:set_font_description(Pango.FontDescription.from_string(BAR_FONT))
	end
	local l = measure_l
	l:set_markup(m, -1)
	return (l:get_pixel_size())
end
-- the width it takes: the badge, plus the layout's spacing it adds by being there
local function apply_width()
	local sc, base, lay = TW.np_scroller, TW.np_base_w, TW.np_layout
	if not (sc and base and lay) then return end
	local inserted = B.shown
	local want = B.w > 0.5 or B.target > 0
	if want and not inserted then
		lay:insert(2, badge); B.shown = true
	elseif not want and inserted then
		lay:remove_widgets(badge); B.shown = false
	end
	local spacing = lay.spacing or 6
	local take = B.shown and (math.floor(B.w + 0.5) + spacing) or 0
	local nw = math.max(0, base - take)
	if sc.forced_width ~= nw then sc.forced_width = nw end
	badge:emit_signal("widget::layout_changed")
	badge:emit_signal("widget::redraw_needed")
end
local badge_clock
local function badge_tick()
	local t = now()
	if B.arm_until and t >= B.arm_until then B.arm_until = nil end
	if B.until_t and t >= B.until_t then B.until_t = nil; B.phase = nil end
	local m, decoding = badge_markup()
	local cancel = cancel_markup()
	local changed = m ~= B.markup or cancel ~= B.cancel_markup
	if changed or decoding ~= B.decoding then
		local target = B.phase and measure_bar(decoding and (m:gsub("</?b>", "")) or m) + 2 or 0
		if cancel then target = target + CANCEL_GAP + measure_bar(cancel) end
		B.target, B.decoding, B.cancel_markup = target, decoding, cancel
	end
	local target = B.target
	B.markup = m
	local moving = math.abs(B.w - target) > 0.5
	if moving then
		B.w = B.w + (target - B.w) * 0.22
		if math.abs(B.w - target) <= 0.5 then B.w = target end
		apply_width()
	elseif changed then badge:emit_signal("widget::redraw_needed") end
	if not B.phase and B.w <= 0.5 then B.w = 0; apply_width(); badge_clock:stop(); return end
	-- fast while something animates; a slow tick for the clock / blink otherwise
	local fast = moving or decoding or B.phase == "cancelled"
	local want = fast and 1 / 30 or B.phase == "enc" and 1 / 12 or 0.25
	if badge_clock.timeout ~= want then badge_clock.timeout = want; badge_clock:again() end
end
badge_clock = gears.timer({ timeout = 1 / 30, callback = badge_tick })
local function badge_set(phase, extra)
	B.phase, B.phase_t = phase, now()
	B.arm_until, B.cancel_x, B.pct = nil, nil, nil
	if phase == "rec" then B.t0 = now() end
	B.until_t = phase == "cancelled" and now() + 0.7
		or (phase == "done" or phase == "raw") and now() + 2.5
		or phase == "err" and now() + 4 or nil
	for k, v in pairs(extra or {}) do B[k] = v end
	badge_clock.timeout = 1 / 30
	badge_clock:again()
end
badge:connect_signal("button::release", function(_, x, _, button)
	if button == 1 and B.phase == "rec" then
		if B.cancel_x and x >= B.cancel_x then
			if B.arm_until and now() < B.arm_until then
				M.cancel()
			else
				B.arm_until = now() + 4
				badge_tick()
			end
		else
			M.stop()
		end
	elseif (B.phase == "done" or B.phase == "raw") and B.file then
		local path = button == 1 and B.file or button == 3 and B.file:match("^(.*)/")
		if path then awful.spawn({ "xdg-open", path }, false); B.until_t = now() end
	end
end)
badge:connect_signal("mouse::enter", function()
	local wb = mouse.current_wibox
	if wb then B.cw, B.oc = wb, wb.cursor; wb.cursor = "hand2" end
end)
badge:connect_signal("mouse::leave", function() if B.cw then B.cw.cursor = B.oc or "left_ptr"; B.cw = nil end end)

-- ═══════════════════════════ recording ═══════════════════════════
-- capture → a temp mkv (x264 ultrafast, near-lossless: nothing drops frames, and an mkv is still
-- playable if ffmpeg dies) · stop → encoded to the chosen format / codec / quality / size / cap,
-- with the progress on the badge · anything failing keeps the raw capture instead of losing it
local FIELDS = { "pid", "identity", "wall0", "cap", "w", "h", "x", "y", "screen_x", "screen_y",
	"fmt", "codec", "quality", "scale", "limit", "fps", "base", "dir", "audio", "streamer", "cancelled", "filters", "outline", "copy_file", "notify_saved" }
local function save_run()
	local out = { "return {" }
	for _, k in ipairs(FIELDS) do
		local v = R[k]
		if v ~= nil then out[#out + 1] = string.format("  %s = %s,", k, type(v) == "string" and string.format("%q", v) or tostring(v)) end
	end
	out[#out + 1] = "}"
	local tmp = RUN_FILE .. ".tmp"
	local f = io.open(tmp, "w")
	if not f then return end
	local written = f:write(table.concat(out, "\n"))
	local closed = f:close()
	if written and closed then os.rename(tmp, RUN_FILE) end
end
local function forget_run() os.remove(RUN_FILE) end
local function fsize(path)
	local f = io.open(path, "rb")
	if not f then return 0 end
	local n = f:seek("end"); f:close()
	return n or 0
end
local function human(n) return n >= 1e6 and string.format("%.1f MB", n / 1e6) or string.format("%d KB", math.floor(n / 1e3)) end

-- is this ffmpeg still running? (a zombie counts as gone)
local function ffmpeg_start(pid)
	local f = io.open("/proc/" .. pid .. "/stat")
	if not f then return nil end
	local st = f:read("*l") or ""
	f:close()
	local fields = st:match("^%d+ %(ffmpeg%) ([^Z]%s.+)$")
	if not fields then return nil end
	local i = 0
	for field in fields:gmatch("%S+") do
		i = i + 1
		if i == 20 then return field end
	end
end
local function alive(pid, expected)
	local start = ffmpeg_start(pid)
	return start ~= nil and (not expected or start == expected)
end
-- run ffmpeg; done(ok) is called exactly once: on its exit, or when a poll finds it gone (in case
-- the exit never gets reported), or after `timeout` s (it's killed then)
local function job(args, o)
	o = o or {}
	local fired, t0 = false, now()
	local poll, identity
	local function fin(ok)
		if fired then return end
		fired = true
		if poll then poll:stop() end
		o.done(ok)
	end
	local total = o.total and o.total > 0 and o.total * 1e6 or nil
	local pid = awful.spawn.with_line_callback(args, {
		stdout = function(line)
			local us = total and line:match("^out_time_us=(%d+)")
			if us and o.progress then o.progress(math.min(99, math.floor(tonumber(us) / total * 100))) end
		end,
		stderr = function(line) if o.err and #o.err.s < 600 then o.err.s = o.err.s .. line .. "\n" end end,
		exit = function(reason, code) fin(reason == "exit" and code == 0) end,
	})
	if type(pid) ~= "number" then gears.timer.delayed_call(function() fin(false) end); return end
	identity = ffmpeg_start(pid)
	poll = gears.timer({ timeout = 1, autostart = true, callback = function()
		if fired then poll:stop(); return end
		if o.timeout and now() - t0 > o.timeout then
			if alive(pid, identity) then awesome.kill(pid, 9) end
			fin(false); return
		end
		-- gone without an exit report: judge by the output file
		if not alive(pid, identity) then
			poll:stop()
			gears.timer.start_new(0.5, function() fin(o.check and o.check() or false); return false end)
		end
	end })
	return pid
end

local function finish_card(file, info, secs, thumb)
	local ok, ui = pcall(require, "configuration.clip_ui")
	if not (ok and ui.card) then return end
	local img = thumb and gears.surface.load_uncached_silently(thumb, false) or nil
	ui.card({ col = REC, icon = "\u{f03d}", app = "vido", title = info.raw and "Recording saved (raw)" or "Recording saved",
		body = sp(C.text, info.w .. " × " .. info.h) .. sp(C.muted, " · " .. mmss(secs) .. " · " .. info.what .. " · " .. human(fsize(file))) .. "\n"
			.. sp(C.muted, "→ " .. xesc(tilde((file:match("^(.*)/") or file))) .. (info.copied and " · copied as a file" or "")),
		right = os.date("%H:%M"), img = img or nil })
end
local function notify_fail(why)
	local ok, naughty = pcall(require, "naughty")
	if ok then naughty.notify({ appname = "vido", title = "Recording failed", text = why, urgency = "critical" }) end
end

-- the encode: ffmpeg arguments for the chosen output
local CRF = {
	h264 = { max = 16, high = 18, balanced = 23, small = 28 },
	h265 = { max = 18, high = 21, balanced = 26, small = 31 },
	vp9 = { max = 18, high = 24, balanced = 33, small = 41 },
	av1 = { max = 20, high = 26, balanced = 34, small = 42 },
}
local ABR = { max = 192, high = 160, balanced = 128, small = 96 }
local function background_ffmpeg(input)
	return { "nice", "-n", "5", "ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin", "-y",
		"-filter_threads", "2", "-filter_complex_threads", "2", "-threads", "2", "-i", input }
end
local function gif_filter(rec)
	local fps = math.min(rec.fps or 15, 15)
	local chain = video_filters.output_graph(rec.w, rec.h, rec.fmt, rec.scale, rec.filters)
	return "fps=" .. fps .. "," .. (chain ~= "" and chain .. "," or "")
end
local function encode_args(rec, secs, file, palette)
	local a = background_ffmpeg(rec.cap)
	local function add(...) for _, v in ipairs({ ... }) do a[#a + 1] = v end end
	if rec.fmt == "gif" then
		add("-i", palette, "-filter_complex", "[0:v]" .. gif_filter(rec) .. "null[v];[v][1:v]paletteuse=dither="
			.. (rec.quality == "small" and "bayer:bayer_scale=4" or "sierra2_4a"))
		add("-progress", "pipe:1", "-nostats", file)
		return a
	end
	add("-map", "0")
	local chain = video_filters.output_graph(rec.w, rec.h, rec.fmt, rec.scale, rec.filters)
	if chain ~= "" then add("-vf", chain) end
	local c, q = rec.codec, rec.quality
	local abr = ABR[q] or 128
	local vb
	if (rec.limit or 0) > 0 then
		if rec.audio ~= "none" then abr = math.min(abr, 96) end
		vb = math.max(120, math.floor(rec.limit * 8e3 * 0.92 / math.max(1, secs) - (rec.audio ~= "none" and abr or 0))) -- kbit/s
	end
	local crf = tostring(CRF[c][q])
	local rate = vb and { "-b:v", vb .. "k", "-maxrate", math.floor(vb * 1.4) .. "k", "-bufsize", (vb * 2) .. "k" } or nil
	if c == "h264" then
		local preset = q == "small" and "slow" or q == "balanced" and not rate and "veryfast" or "medium"
		add("-c:v", "libx264", "-preset", preset, "-pix_fmt", "yuv420p")
		if rate then add(table.unpack(rate)) else add("-crf", crf) end
	elseif c == "h265" then
		add("-c:v", "libx265", "-preset", "fast", "-pix_fmt", "yuv420p", "-x265-params", "log-level=error:pools=4:frame-threads=2")
		if rec.fmt == "mp4" then add("-tag:v", "hvc1") end
		if rate then add(table.unpack(rate)) else add("-crf", crf) end
	elseif c == "vp9" then
		add("-c:v", "libvpx-vp9", "-deadline", "good", "-cpu-used", "4", "-row-mt", "1", "-pix_fmt", "yuv420p")
		if rate then add("-b:v", vb .. "k") else add("-b:v", "0", "-crf", crf) end
	elseif c == "av1" then
		add("-c:v", "libaom-av1", "-cpu-used", "8", "-row-mt", "1", "-pix_fmt", "yuv420p")
		if rate then add("-b:v", vb .. "k") else add("-b:v", "0", "-crf", crf) end
	end
	if rec.audio ~= "none" then
		add("-c:a", rec.fmt == "webm" and "libopus" or "aac", "-b:a", abr .. "k")
	end
	if rec.fmt == "mp4" then add("-movflags", "+faststart") end
	add("-threads", "4", "-progress", "pipe:1", "-nostats", file)
	return a
end

-- Process one saved capture at a time, including its thumbnail.
local latest, encoding, encode_queue
encode_queue = {}
local function process_capture(rec, complete)
	local secs = rec.seconds
	local dir = (rec.dir or cfg.dir):gsub("/+$", "")
	gears.filesystem.make_directories(dir)
	local file = dir .. "/" .. rec.base .. "." .. rec.fmt
	local sc = rec.scale or 0
	local oh = (sc > 0 and sc < rec.h) and sc or rec.h
	local ow = oh == rec.h and rec.w or math.floor(rec.w * oh / rec.h / 2 + 0.5) * 2
	if rec.fmt == "gif" and oh == rec.h and ow > 960 then
		ow, oh = 960, math.floor(rec.h * 960 / rec.w / 2 + 0.5) * 2
	end
	local info = { w = ow, h = oh, what = rec.fmt == "gif" and "gif" or (rec.fmt .. " · " .. CODEC_NAME[rec.codec]) }
	local thumb, palette = rec.cap .. ".png", rec.cap .. ".palette.png"
	local function done(path)
		local thumbnail = background_ffmpeg(path)
		for _, arg in ipairs({ "-frames:v", "1", "-vf", "scale='min(320,iw)':-2", "-threads", "1", thumb }) do
			thumbnail[#thumbnail + 1] = arg
		end
		local function saved()
			if path ~= rec.cap then os.remove(rec.cap) end
			-- the file onto the clipboard, as a file (chats / file managers paste it)
			if latest == rec then
				local uri = "file://" .. path:gsub("[^%w%-%._~/]", function(c) return string.format("%%%02X", c:byte()) end)
				local clipboard = rec.cap .. ".uri"
				local uf = rec.copy_file ~= false and io.open(clipboard, "w")
				if uf then
					local ok, ui = pcall(require, "configuration.clip_ui")
					if ok and ui.hush then ui.hush(3) end
					uf:write(uri .. "\n")
					uf:close()
					info.copied = type(awful.spawn({ "sh", "-c",
						'xclip -selection clipboard -t text/uri-list -i "$1"; rm -- "$1"', "vido", clipboard }, false)) == "number"
				end
				badge_set(info.raw and "raw" or "done", { file = path, dur = mmss(secs) })
				play("screenshot")
			end
			if rec.notify_saved ~= false then finish_card(path, info, secs, fsize(thumb) > 0 and thumb or nil) end
			os.remove(thumb)
			complete()
		end
		if rec.notify_saved == false then saved()
		else job(thumbnail, { timeout = 10, done = saved }) end
	end
	-- the encode failed: keep what was captured rather than lose it
	local function keep_raw(why)
		local raw = dir .. "/" .. rec.base .. ".mkv"
		if not os.rename(rec.cap, raw) then raw = rec.cap end
		info.raw, info.w, info.h, info.what = true, rec.w, rec.h, "mkv · raw"
		notify_fail((why or "the encode failed") .. " · kept the raw capture")
		done(raw)
	end
	local copy = rec.fmt ~= "gif" and rec.fmt ~= "webm" and rec.codec == "h264" and rec.quality == "max"
		and (rec.limit or 0) == 0 and sc == 0 and video_filters.graph(rec.filters) == ""
	local err = { s = "" }
	local args = encode_args(rec, secs, file, palette)
	if copy then -- nothing to change: just into the container
		if rec.fmt == "mkv" and os.rename(rec.cap, file) then
			if latest == rec then badge_set("enc", { what = "saving" }) end
			done(file)
			return
		end
		args = background_ffmpeg(rec.cap)
		for _, arg in ipairs({ "-map", "0", "-c", "copy" }) do args[#args + 1] = arg end
		if rec.fmt == "mp4" then args[#args + 1] = "-movflags"; args[#args + 1] = "+faststart" end
		args[#args + 1] = file
		if latest == rec then badge_set("enc", { what = "saving" }) end
	else
		if latest == rec then badge_set("enc", { pct = 0, what = rec.fmt == "gif" and "gif" or CODEC_NAME[rec.codec] }) end
	end
	local function encode()
		job(args, {
			total = secs, err = err,
			progress = function(pct) if latest == rec then B.pct = pct end end,
			check = function() return fsize(file) > 0 end,
			timeout = math.max(120, secs * 30),
			done = function(ok)
				os.remove(palette)
				if latest == rec then B.pct = nil end
				if ok and fsize(file) > 0 then done(file)
				else os.remove(file); keep_raw(err.s:match("[^\n]+")) end
			end,
		})
	end
	if rec.fmt == "gif" then
		-- Two passes keep paletteuse from buffering every frame while palettegen runs.
		local colors = rec.quality == "small" and 64 or rec.quality == "balanced" and 128 or 256
		local generate = background_ffmpeg(rec.cap)
		for _, arg in ipairs({ "-vf", gif_filter(rec) .. "palettegen=max_colors=" .. colors .. ":stats_mode=diff",
			"-frames:v", "1", "-threads", "1", palette }) do generate[#generate + 1] = arg end
		job(generate, { err = err, timeout = math.max(60, secs * 10), check = function() return fsize(palette) > 0 end,
			done = function(ok)
				if ok and fsize(palette) > 0 then encode()
				else os.remove(palette); keep_raw(err.s:match("[^\n]+")) end
			end })
	else encode() end
end
local function process_next()
	if encoding or #encode_queue == 0 then return end
	encoding = true
	process_capture(table.remove(encode_queue, 1), function()
		encoding = false
		process_next()
	end)
end

local function finished(rec)
	if R ~= rec then return end
	hide_edges()
	stm.lock(false)
	forget_run()
	R = nil
	if rec.cancelled then
		local ok, err, code = os.remove(rec.cap)
		if ok or code == 2 then badge_set("cancelled")
		else badge_set("err"); notify_fail(err or "could not discard the temporary capture") end
		return
	end
	local size = fsize(rec.cap)
	if size == 0 or (size < 2048 and (rec.frames or 0) == 0) then
		os.remove(rec.cap)
		badge_set("err"); play("error")
		notify_fail((rec.err and rec.err.s ~= "" and rec.err.s) or "ffmpeg wrote nothing")
		return
	end
	rec.seconds = math.max(1, rec.frames and rec.frames / rec.fps
		or rec.started and now() - rec.started or os.time() - rec.wall0)
	encode_queue[#encode_queue + 1] = rec
	if encoding then badge_set("enc", { what = "queued" }) end
	process_next()
end

local function watch(rec)
	rec.poll = gears.timer({ timeout = 0.5, autostart = true, callback = function()
		if R ~= rec then rec.poll:stop(); return end
		if not alive(rec.pid, rec.identity) then rec.poll:stop(); finished(rec) end
	end })
end

local DISPLAY = os.getenv("DISPLAY") or ":0"
start_rec = function(sel)
	if R then return end
	-- the countdown first (on the overlay), unless it's off or done
	if not sel and S then
		if S.mode ~= "edit" then return end
		S.rec_sel = even(S.sel)
		S.rec_sel.screen, S.rec_sel.label = ov.screen, S.label
		S.preview:close()
		if cfg.streamer then stm.lock(true) end -- (now: everything sensitive re-renders hidden before the first frame)
		hide_edges()
		if cfg.delay > 0 then
			S.mode, S.count_end, S.count_total = "count", now() + cfg.delay, cfg.delay
			play("tick")
			anim:again()
			return
		end
		local r = S.rec_sel
		close(true, true)
		S.after = function() start_rec(r) end
		S.closing = now() - T_OUT
		return
	end
	if not sel then return end
	local lock = package.loaded["configuration.lock"]
	if lock and lock.locked then stm.lock(false); return end
	local scr = sel.screen or awful.screen.focused()
	if not scr.valid then stm.lock(false); return end
	local g = scr.geometry
	local base = os.date("%Y-%m-%d_%H-%M-%S") .. string.format("-%06d", GLib.get_real_time() % 1000000)
	if cfg.name == "date_region" then base = base .. "_" .. (sel.label or "region"):lower():gsub("[^%w%-]+", "-"):sub(1, 48) end
	local gif = cfg.format == "gif"
	local cap = CACHE .. "vido_" .. base .. ".mkv"
	local fps = gif and math.min(cfg.fps, 15) or cfg.fps
	-- x11grab queues uncompressed frames. Keep enough headroom for a brief scheduling
	-- delay without letting encoder backpressure retain hundreds of desktop images.
	local queue_size = math.max(2, math.min(8, math.floor(48 * 1024 * 1024 / (sel.w * sel.h * 4))))
	local pixels_per_second = sel.w * sel.h * fps
	local capture_threads = pixels_per_second <= 80e6 and "1" or pixels_per_second <= 155e6 and "2" or "4"
	local args = { "ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin", "-y",
		"-filter_threads", "2", "-filter_complex_threads", "2" }
	local audio = gif and "none" or cfg.audio
	local srcs = {}
	if audio == "mic" or audio == "both" then srcs[#srcs + 1] = "default" end
	if audio == "system" or audio == "both" then srcs[#srcs + 1] = "@DEFAULT_MONITOR@" end
	-- Open audio first so Pulse reconnects and source negotiation cannot stall a live X11 input.
	for _, s in ipairs(srcs) do
		for _, a in ipairs({ "-probesize", "32", "-analyzeduration", "0", "-thread_queue_size", "32", "-f", "pulse",
			"-fragment_size", "9600", "-i", s }) do
			args[#args + 1] = a
		end
	end
	for _, a in ipairs({ "-probesize", "32", "-analyzeduration", "0",
		"-thread_queue_size", tostring(queue_size), "-f", "x11grab", "-framerate", tostring(fps),
		"-draw_mouse", cfg.cursor and "1" or "0", "-video_size", sel.w .. "x" .. sel.h,
		"-i", string.format("%s+%d,%d", DISPLAY, g.x + sel.x, g.y + sel.y) }) do
		args[#args + 1] = a
	end
	local tail = { "-map", #srcs .. ":v" }
	if #srcs == 2 then
		for _, a in ipairs({ "-filter_complex", "[0:a][1:a]amix=inputs=2:duration=longest[a]", "-map", "[a]" }) do tail[#tail + 1] = a end
	elseif #srcs == 1 then
		tail[#tail + 1] = "-map"; tail[#tail + 1] = "0:a"
	end
	for _, a in ipairs({ "-c:v", "libx264", "-preset", "ultrafast", "-crf", "16", "-pix_fmt", "yuv420p", "-threads", capture_threads }) do
		tail[#tail + 1] = a
	end
	if #srcs > 0 then for _, a in ipairs({ "-c:a", "aac", "-b:a", "192k" }) do tail[#tail + 1] = a end end
	for _, a in ipairs({ "-stats_period", "0.25", "-progress", "pipe:1", "-nostats", cap }) do tail[#tail + 1] = a end
	for _, a in ipairs(tail) do args[#args + 1] = a end
	local rec = {
		cap = cap, base = base, dir = cfg.dir, w = sel.w, h = sel.h, x = sel.x, y = sel.y, wall0 = os.time(),
		screen_x = g.x, screen_y = g.y, started = now(),
		fmt = cfg.format, codec = cfg.codec, quality = cfg.quality, scale = cfg.scale, limit = gif and 0 or cfg.limit,
		fps = fps, audio = #srcs > 0 and audio or "none", err = { s = "" }, streamer = cfg.streamer,
		filters = cfg.filters, outline = cfg.outline, copy_file = cfg.copy_file, notify_saved = cfg.notify_saved,
	}
	if cfg.streamer then stm.lock(true) end
	local pid = awful.spawn.with_line_callback(args, {
		stdout = function(line)
			local frames = tonumber(line:match("^frame=%s*(%d+)"))
			if frames then rec.frames = frames end
		end,
		stderr = function(line) if #rec.err.s < 600 then rec.err.s = rec.err.s .. line .. "\n" end end,
		exit = function() if R == rec then if rec.poll then rec.poll:stop() end; finished(rec) end end,
	})
	if type(pid) ~= "number" then
		stm.lock(false)
		badge_set("err")
		play("error")
		notify_fail(tostring(pid or "could not start FFmpeg"))
		return
	end
	rec.pid, rec.identity = pid, ffmpeg_start(pid)
	R, latest = rec, rec
	save_run()
	if rec.outline then show_edges(scr, sel) end
	badge_set("rec")
	play("toggle_on")
	watch(rec)
end

-- ── the public bits ──
function M.stop()
	if not R or R.stopping then return end
	local rec = R
	rec.stopping = true
	hide_edges()
	play("pause")
	badge_set("enc", { pct = nil, what = "saving" })
	-- A header can exist before x264 writes any frames, especially while audio initializes.
	-- Give a quick stop time to capture a frame before interrupting the muxer.
	local t0 = now()
	local function interrupt()
		if R ~= rec then return false end
		if now() - t0 < 3 and (rec.frames or 0) == 0
			and (rec.started or fsize(rec.cap) < 2048) then return true end
		if not alive(rec.pid, rec.identity) then return false end
		awesome.kill(rec.pid, 2) -- SIGINT: ffmpeg finishes the file properly
		local pid = rec.pid
		-- (a stuck ffmpeg gets the hard way after a while)
		gears.timer.start_new(8, function()
			if R == rec and alive(pid, rec.identity) then awesome.kill(pid, 9) end
			return false
		end)
		return false
	end
	if interrupt() then gears.timer.start_new(0.1, interrupt) end
end
local function discard_capture(rec)
	if not alive(rec.pid, rec.identity) then finished(rec); return end
	awesome.kill(rec.pid, 2)
	gears.timer.start_new(3, function()
		if R == rec and alive(rec.pid, rec.identity) then awesome.kill(rec.pid, 9) end
		return false
	end)
end
function M.cancel()
	if not R or R.stopping then return end
	local rec = R
	rec.stopping, rec.cancelled = true, true
	save_run()
	hide_edges()
	badge_set("cancel")
	play("dismiss")
	discard_capture(rec)
end
function M.recording() return R ~= nil end

function M.start()
	if R then M.stop(); return end
	if S and S.closing then return end
	if S then return end
	local lock = package.loaded["configuration.lock"]
	if lock and lock.locked then return end
	if tools.claim("vido", function() close() end) then
		gears.timer.start_new(0.07, function() M.start(); return false end)
		return
	end
	local scr = awful.screen.focused()
	local g = scr.geometry
	local wins = {}
	for _, c in ipairs(client.get(scr, true)) do
		if c:isvisible() and not c.minimized then
			local cg = c:geometry()
			local bw = c.border_width or 0
			local r = { x = cg.x - g.x, y = cg.y - g.y, w = cg.width + 2 * bw, h = cg.height + 2 * bw }
			r.x, r.y = math.max(0, r.x), math.max(0, r.y)
			r.w, r.h = math.min(r.w, g.width - r.x), math.min(r.h, g.height - r.y)
			r.name = (c.class or c.name or "window"):lower()
			if r.w > 16 and r.h > 16 then wins[#wins + 1] = r end
		end
	end
	local m = mouse.coords()
	S = { g = g, wins = wins, mode = "select", t0 = now(), mx = m.x - g.x, my = m.y - g.y, hov = {},
		effects = video_filters.decode(cfg.filters), fx_tab = "add", fx_index = 1,
		preview = preview_capture.capture(g, dirty) }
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
-- Print Screen, Mod4+Shift+R, or the tray tile: start choosing or stop recording
function M.toggle()
	if R then M.stop() elseif S then close() else M.start() end
end
M.close = function() close() end

-- picked up again after an awesome restart, if ffmpeg's still going
do
	local f = loadfile(RUN_FILE)
	local ok, t = pcall(f or function() end)
	if ok and type(t) == "table" and t.pid and (t.cancelled or alive(t.pid, t.identity)) then
		R, latest = t, t
		R.err = { s = "" }
		if t.streamer ~= false then stm.lock(true) end
		gears.timer.delayed_call(function()
			if R ~= t then return end
			if t.cancelled then
				t.stopping = true
				badge_set("cancel")
				watch(t)
				discard_capture(t)
				return
			end
			local scr = awful.screen.focused()
			for candidate in screen do
				local g = candidate.geometry
				if g.x == t.screen_x and g.y == t.screen_y then scr = candidate; break end
			end
			if t.outline ~= false then show_edges(scr, { x = t.x, y = t.y, w = t.w, h = t.h }) end
			badge_set("rec")
			watch(R)
		end)
	elseif ok and type(t) == "table" then
		forget_run()
	end
end
-- awesome quitting for good (not a restart): finish the file first
awesome.connect_signal("exit", function(restarting)
	if S then S.preview:close() end
	if R and not restarting and alive(R.pid, R.identity) then awesome.kill(R.pid, 2) end
end)

M._state = function() return S, R, B end -- (testing)
M._sim = function(kind, a, b, c) -- (testing) "press"/"release", button, x, y · "motion", x, y · "key", key
	if not S then return end
	if kind == "press" then press(a, b, c) elseif kind == "release" then release(a, b, c)
	elseif kind == "motion" then S.mx, S.my = a, b; motion(a, b) elseif kind == "key" then on_key({}, a, "press") end
	dirty()
end
M._badge = badge_set
M._cfg = function() return cfg end -- (testing)
return M
