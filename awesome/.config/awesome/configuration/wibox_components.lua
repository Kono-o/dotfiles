-- Status bar widgets: flat, ASCII-style, with colour as a context clue.
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local beautiful = require("beautiful")
local vars = require("configuration.variables")
local lain = require("lain")
local modkey = vars.modkey

-- easy_async_with_shell uses $SHELL (fish here), which rejects POSIX syntax like $(...); use sh
awful.util.shell = "sh"

-- ── palette (bluish pastel) ──────────────────────────────────
local C = {
	bg       = "#000000",
	text     = "#dadaf8",
	bright   = "#f2f5fb",
	muted    = "#9fa2ce",
	faint    = "#222a38", -- greyed-out zeros, separators
	empty    = "#5b6298", -- empty bar cells
	accent   = "#b0a0ff", -- pastel periwinkle
	deep     = "#231a46",
	blue     = "#b0a0ff", -- the accent (kept as "blue" for older code)
	cyan     = "#7be6ff",
	green    = "#93ffc7",
	yellow   = "#ffdc87",
	peach    = "#ffb88d",
	red      = require("configuration.color_util").RED,
	pink     = "#ff9bda",
	lavender = "#cdb8ff",
	grey     = "#b6bfea",
}
local FONT = "JetBrainsMono Nerd Font SemiBold 9.5"
local ICON_FONT = "JetBrainsMono Nerd Font 10.5"
local BAR_CELLS = 6

local IC = {
	cpu = "\u{f2db}", mem = "\u{f035b}",
	down = "\u{f063}", up = "\u{f062}",
	music = "\u{f001}", pause = "\u{f04c}",
	vol_hi = "\u{f028}", vol_lo = "\u{f027}", vol_mute = "\u{f0581}",
	wifi = "\u{f1eb}", clock = "\u{f0150}",
}
local W = { -- nerd weather glyphs
	cloud = "\u{f0597}", sun = "\u{f0599}", rain = "\u{f0596}", snow = "\u{f0598}",
	storm = "\u{f0593}", fog = "\u{f0591}", partly = "\u{f0595}",
}

-- ── helpers ──────────────────────────────────────────────────
local function esc(s) return gears.string.xml_escape(tostring(s or "")) end
local lerp_hex -- defined below
-- fg also renders dimz()'s leading-zero markers as a very dark shade of the same colour
local function fg(col, txt)
	txt = tostring(txt) -- numbers are fine too
	if txt:find("\2", 1, true) then
		local dark = lerp_hex(col, "#000000", 0.8)
		txt = txt:gsub("\2(.-)\3", function(z) return "<span foreground='" .. dark .. "'>" .. z .. "</span>" end)
	end
	return "<span foreground='" .. col .. "'>" .. txt .. "</span>"
end
local function ic(glyph, col)
	return "<span font_desc='" .. ICON_FONT .. "' foreground='" .. col .. "'>" .. glyph .. "</span>"
end

-- grey out leading zeros so numbers keep a fixed width
local function dimz(str)
	local z, rest = str:match("^(0+)(.*)$")
	if not z then return str end
	if rest == "" or rest:match("^[%%%.KMG°]") then
		z, rest = z:sub(1, -2), "0" .. rest
		if z == "" then return str end
	end
	return "\2" .. z .. "\3" .. rest -- coloured by the surrounding fg()
end

-- context colours
local function load_color(p)   -- usage %
	p = tonumber(p) or 0
	if p >= 90 then return C.red end
	if p >= 70 then return C.peach end
	if p >= 40 then return C.yellow end
	return C.green
end
local function chip_temp_color(t) -- cpu °C
	t = tonumber(t) or 0
	if t >= 85 then return C.red end
	if t >= 75 then return C.peach end
	if t >= 60 then return C.yellow end
	return C.green
end
local function air_temp_color(t) -- outside °C
	t = tonumber(t) or 0
	if t < 5 then return C.lavender end
	if t < 15 then return C.blue end
	if t < 22 then return C.cyan end
	if t < 29 then return C.green end
	if t < 34 then return C.yellow end
	if t < 39 then return C.peach end
	return C.red
end

lerp_hex = function(a, b, t)
	t = math.max(0, math.min(1, t))
	a, b = tonumber(a:sub(2, 7), 16), tonumber(b:sub(2, 7), 16)
	local ar, ag, ab = a >> 16, (a >> 8) & 255, a & 255
	local br, bg, bb = b >> 16, (b >> 8) & 255, b & 255
	return string.format("#%02x%02x%02x", math.floor(ar + (br - ar) * t + 0.5),
		math.floor(ag + (bg - ag) * t + 0.5), math.floor(ab + (bb - ab) * t + 0.5))
end

-- [████░░] style bar; brackets are a dimmer shade of the fill colour.
-- `warn` swaps the middle cell for a warning sign (used for volume > 100%).
-- `sweep`: index of one filled cell drawn a touch dimmer; moving it left → right over a few
-- frames gives the CPU/GPU bars a faint scan-line shimmer
-- the cell where the fill ends fades (░▒▓, like the mic meter), so small values still show

local EIGHTHS = { "░", "▒", "▒", "▒", "▒", "▓", "▓" } -- (the edge cell fades ░▒▓, like the mic meter; no ▏▎▍ slivers)
local function bar(pct, col, cells, warn, sweep)
	cells = cells or BAR_CELLS
	pct = math.max(0, math.min(100, tonumber(pct) or 0))
	local exact = pct / 100 * cells
	local full = math.floor(exact)
	local part = "" -- the transitional cell, if any
	local rem = exact - full
	if full < cells and rem > 0 then
		local k = math.floor(rem * 8 + 0.5)
		if k >= 8 then full = full + 1 -- rounds up to a whole block
		else part = EIGHTHS[math.max(1, k)] end -- anything above zero shows at least a sliver
	end
	local bracket = lerp_hex(col, "#000000", 0.45)
	local filled
	if warn and full == cells then
		-- one solid strip with black "!" marks knocked out of it, spread evenly
		local n = math.max(1, math.min(cells, warn == true and 1 or warn))
		local marks = {}
		for i = 1, n do marks[math.floor(i * cells / (n + 1) + 0.5)] = true end
		local cs = {}
		for i = 1, cells do cs[i] = marks[i] and "<b>!</b>" or " " end
		filled = "<span background='" .. col .. "' foreground='#000000'>" .. table.concat(cs) .. "</span>"
	elseif sweep and sweep >= 1 and sweep <= full then
		local dim = lerp_hex(col, "#000000", 0.22)
		filled = fg(col, string.rep("█", sweep - 1)) .. fg(dim, "█") .. fg(col, string.rep("█", full - sweep))
	else
		filled = fg(col, string.rep("█", full))
	end
	if warn and full == cells then part = "" end
	local empty = lerp_hex(col, "#000000", 0.66) -- same hue as the fill, dimmed
	local rest = cells - full - (part ~= "" and 1 or 0)
	return fg(bracket, "[") .. filled .. (part ~= "" and fg(col, part) or "")
		.. fg(empty, string.rep("░", rest)) .. fg(bracket, "]")
end

local function textbox()
	local t = wibox.widget({ font = FONT, valign = "center", align = "left", widget = wibox.widget.textbox })
	-- skip redraws when the text hasn't actually changed (animations call this every frame)
	local set = t.set_markup
	function t:set_markup(m)
		if m == self._last_markup then return true end
		self._last_markup = m
		return set(self, m)
	end
	return t
end
-- ── tiny animation engine ────────────────────────────────────
local GLib = require("lgi").GLib
local function now() return GLib.get_monotonic_time() / 1e6 end
-- animate(owner, from, to, seconds, apply): ease-out cubic, ~60fps, one animation per owner
-- All animations of one frame rate share one clock: frames that used to land a few ms
-- apart on separate timers now land in the same tick, so the bar repaints once for all
-- of them (same rates, same curves). Draws queued with defer_draw run once per tick,
-- after every animation has advanced (paired tweens → one redraw, not two).
local TW = {} -- (declared here so the shared clock can hang defer_draw on it)
TW.snd = require("configuration.sound") -- UI sounds (a field, not a local: this chunk is at the local limit)
TW.stm = require("configuration.streamer") -- streamer mode: masks addresses / names / places
local animate
do
local CLOCKS = {}
local function clock_for(fps)
	local c = CLOCKS[fps]
	if c then return c end
	c = { jobs = {}, n = 0, draws = {}, ticking = false }
	c.timer = gears.timer({ timeout = 1 / fps, callback = function()
		local t = now()
		local list = {}
		for owner, j in pairs(c.jobs) do list[#list + 1] = j end
		c.ticking = true
		for _, j in ipairs(list) do
			if c.jobs[j.owner] == j then -- (not stopped / replaced by an earlier apply)
				local p = math.min(1, (t - j.t0) / j.dur)
				if p >= 1 then c.jobs[j.owner] = nil; c.n = c.n - 1; j.handle.started = false end
				j.apply(j.from + (j.to - j.from) * (1 - (1 - p) ^ 3))
			end
		end
		c.ticking = false
		if next(c.draws) then
			local d = c.draws
			c.draws = {}
			for f in pairs(d) do f() end
		end
		if c.n == 0 then c.timer:stop() end
	end })
	CLOCKS[fps] = c
	return c
end
-- inside a clock tick: run `f` once at the end of the tick; otherwise run it now
function TW.defer_draw(f, fps)
	local c = CLOCKS[fps or 60]
	if c and c.ticking then c.draws[f] = true else f() end
end
function animate(owner, from, to, dur, apply)
	if owner._anim and owner._anim.started then owner._anim:stop() end
	local c = clock_for(owner._fps or 60)
	local handle = { started = true }
	local job = { owner = owner, t0 = now(), dur = dur, from = from, to = to, apply = apply, handle = handle }
	function handle.stop()
		if c.jobs[owner] == job then c.jobs[owner] = nil; c.n = c.n - 1 end
		handle.started = false
	end
	owner._anim = handle
	c.jobs[owner] = job
	c.n = c.n + 1
	-- first frame right away (as before)
	local p = dur > 0 and math.min(1, (now() - job.t0) / dur) or 1
	if p >= 1 then c.jobs[owner] = nil; c.n = c.n - 1; handle.started = false end
	apply(from + (to - from) * (1 - (1 - p) ^ 3))
	if c.n > 0 and not c.timer.started then c.timer:start() end
end
end

-- Title changes: when a title's text changes, the characters that changed scramble through
-- a few glyphs and lock in left to right (~0.25 s); the ones that stayed the same don't move.
-- TW.title_fx(textbox) patches its set_markup; the first text shows as-is.
do
	local GL = { "#", "%", "@", "*", "+", "=", "-", ":", "/", "|", "?", "!", "~", "$" }
	local function split(m) -- the markup as tokens: tags kept whole, each visible char its own token
		local toks, vis, pos = {}, {}, 1
		while pos <= #m do
			local c = m:sub(pos, pos)
			local e
			if c == "<" then e = m:find(">", pos, true) or #m; toks[#toks + 1] = { m:sub(pos, e), tag = true }
			else
				if c == "&" then e = m:find(";", pos, true) or pos
				else e = pos + #(m:match("^[%z\1-\127\194-\244][\128-\191]*", pos) or c) - 1 end
				local tok = { m:sub(pos, e) }
				toks[#toks + 1] = tok
				vis[#vis + 1] = tok
			end
			pos = e + 1
		end
		return toks, vis
	end
	function TW.title_fx(tb)
		local set = tb.set_markup
		local st = { _fps = 40 }
		function tb:set_markup(m)
			if m == st.target then return true end
			local toks, vis = split(m)
			local old = st.vis
			st.target = m
			if not old then st.vis = vis; return set(self, m) end
			-- which characters actually changed (by position)
			local changed, n = {}, 0
			for i, tok in ipairs(vis) do
				-- only letters scramble: names change, while spinners / counters / bars just update
				if (not old[i] or old[i][1] ~= tok[1]) and tok[1]:match("^%a$") then
					n = n + 1; changed[#changed + 1] = tok
				end
			end
			st.vis = vis
			if n == 0 then return set(self, m) end
			local step = math.min(0.022, 0.26 / n)
			animate(st, 0, 1, step * n + 0.06, function(p)
				local lit = p * (n + 2)
				for i, tok in ipairs(changed) do
					tok.show = i > lit and GL[math.random(#GL)] or nil
				end
				local out = {}
				for _, tok in ipairs(toks) do out[#out + 1] = tok.show or tok[1] end
				set(self, p >= 1 and m or table.concat(out))
			end)
			return true
		end
		return tb
	end
end

-- Tweened numbers: the shown value eases to each new target (~0.3 s) and, while it
-- travels, its text is drawn a little dimmer so the new digits fade in as they land.
function TW.new(draw, dur, fps)
	local t = { fade = 0, _fps = fps or 15 } -- a few frames is enough for digits; each one relayouts the bar
	function t.set(v, instant, speed)
		v = tonumber(v) or 0
		if t.value == nil or instant then
			if t._anim and t._anim.started then t._anim:stop() end
			t.value, t.target, t.fade = v, v, 0
			draw()
			return
		end
		if v == t.target then return end
		t.target = v
		local from = t.value
		animate(t, 0, 1, speed or dur or 0.25, function(p)
			t.value, t.fade = from + (v - from) * p, 1 - p
			TW.defer_draw(draw, t._fps) -- tweens sharing a draw function redraw once per tick
		end)
	end
	return t
end
-- a muted bar: MUTE in the middle, the rest hatched like "disabled" tape
function TW.muted_bar(cells)
	local br, hatch = lerp_hex(C.red, "#000000", 0.45), lerp_hex(C.red, "#000000", 0.55)
	local left = (cells - 4) // 2
	return fg(br, "[") .. fg(hatch, string.rep("╱", left)) .. fg(C.red, "MUTE")
		.. fg(hatch, string.rep("╱", cells - 4 - left)) .. fg(br, "]")
end
-- colour for a number mid-glide: dimmer the further it still has to go, so the new
-- digits flicker in as they land
function TW.col(col, t) return (t and t.fade > 0) and lerp_hex(col, "#000000", 0.2 * t.fade) or col end
-- lain keys its timers by interval; nudge the next tick ±25 % so readings land unevenly
function TW.jitter(base)
	local tm = require("lain.helpers").timer_table[base]
	if tm then tm.timeout = base * (0.75 + math.random() * 0.5); tm:again() end
end
function TW.follow(args, on_line, interval)
	local pid, exiting
	local function start()
		if exiting then return false end
		local child = awful.spawn.with_line_callback(args, {
			stdout = on_line,
			exit = function()
				pid = nil
				if not exiting then gears.timer.start_new(interval, start) end
			end,
		})
		if type(child) == "number" then pid = child; return false end
		return true
	end
	if start() then gears.timer.start_new(interval, start) end
	awesome.connect_signal("exit", function()
		exiting = true
		if pid then awesome.kill(pid, 15) end
	end)
end
function TW.int(t) return math.floor((t.value or 0) + 0.5) end
-- loading placeholders shared by the hover windows: a run of ░ with a soft band of light
-- sweeping across it, and a braille spinner (both driven by the clock, so any redraw animates)
function TW.shimmer(n, offset)
	local band = (now() * 14 + (offset or 0)) % (n + 16) - 8
	local o, run, rc = {}, 0, nil
	local function flush() if run > 0 then o[#o + 1] = fg(rc, string.rep("░", run)) end; run = 0 end
	for k = 1, n do
		local d = math.abs(k - band)
		local col = d < 1.5 and "#4a5468" or d < 3 and "#343c4c" or "#232936"
		if col ~= rc then flush(); rc = col end
		run = run + 1
	end
	flush()
	return table.concat(o)
end
TW.SPIN = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }
function TW.spin() return TW.SPIN[math.floor(now() * 12) % #TW.SPIN + 1] end

-- Accent underline and hand cursor for interactive widgets.
local HOVER_A, PRESS_A = 115, 210
local function hover_fx(bgw, base)
	base = base or C.accent
	local level = 0
	local function set(a)
		level = a
		bgw:emit_signal("widget::redraw_needed")
	end
	bgw:set_bgimage(function(_, cr, width, height)
		if level <= 0 or width <= 4 then return end
		cr:set_source(gears.color(string.format("%s%02x", base, math.floor(level + 0.5))))
		cr:rectangle(2, height - 1, width - 4, 1)
		cr:fill()
	end)
	bgw:connect_signal("mouse::enter", function()
		animate(bgw, level, HOVER_A, 0.16, set)
		local wb = mouse.current_wibox
		if wb then bgw._cursor_wibox, bgw._old_cursor = wb, wb.cursor; wb.cursor = "hand2" end
	end)
	bgw:connect_signal("mouse::leave", function()
		animate(bgw, level, 0, 0.22, set)
		if bgw._cursor_wibox then bgw._cursor_wibox.cursor = bgw._old_cursor or "left_ptr" end
	end)
	bgw:connect_signal("button::press", function(_, _, _, b)
		set(PRESS_A)
		animate(bgw, PRESS_A, HOVER_A, 0.35, set)
		if b and b <= 3 then TW.snd.tap() end -- (skipped if the click makes its own sound)
	end)
	return bgw
end
local function interactive(w, pad)
	local box = hover_fx(wibox.widget({
		{ w, left = pad or 5, right = pad or 5, widget = wibox.container.margin },
		shape = function(cr, ww, hh) gears.shape.rounded_rect(cr, ww, hh, 4) end,
		widget = wibox.container.background,
	}))
	return box
end

local function read_file(path)
	local f = io.open(path, "r")
	if not f then return nil end
	local s = f:read("*l")
	f:close()
	return s
end
local function chars(s)
	local t = {}
	for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do t[#t + 1] = ch end
	return t
end
local function pad(str, n)
	local len = #chars(str)
	if len >= n then return str end
	return str .. string.rep(" ", n - len)
end

-- ── tooltip formatting ───────────────────────────────────────
local function tip_title(icon_markup, title, right)
	local t = icon_markup .. "  " .. "<b>" .. fg(C.bright, esc(title)) .. "</b>"
	if right then t = t .. "  " .. right end
	return t
end
local RULE = "\1RULE\1" -- placeholder, replaced in tip() by a rule as wide as the window
local function tip_rule() return RULE end
-- visible width of a markup line (tags stripped, entities collapsed, utf-8 aware)
local function visible_len(m)
	local plain = m:gsub("<[^>]*>", ""):gsub("&%a+;", "x"):gsub("&#%d+;", "x")
	local n = 0
	for _ in plain:gmatch("[%z\1-\127\194-\244][\128-\191]*") do n = n + 1 end
	return n
end
local function tip_row(label, value)
	return fg(C.muted, pad(label, 9)) .. value
end
local function tip(lines)
	local out, width = {}, 0
	local n = 0
	for k in pairs(lines) do if type(k) == "number" and k > n then n = k end end
	for k = 1, n do
		local l = lines[k]
		if l ~= nil then
			out[#out + 1] = l
			if l ~= RULE then width = math.max(width, visible_len(l)) end
		end
	end
	local rule = fg("#3a4252", string.rep("─", width))
	for k, l in ipairs(out) do if l == RULE then out[k] = rule end end
	return table.concat(out, "\n")
end
local TIP_GAP = 10 -- px between the bar and a hover window
-- Shared hover-window behaviour: placed once under the pointer (never re-centred, so no
-- jitter), short grace period so the pointer can travel into the window, live refresh while
-- open, and it stays open while something inside it is being dragged.
local _all_popups = {}
local function attach_popup(objects, pop, opts)
	opts = opts or {}
	_all_popups[#_all_popups + 1] = pop
	local function clamp()
		local scr = awful.screen.focused()
		local max_x = scr.geometry.x + scr.geometry.width - pop.width - 6
		if pop.x > max_x then pop.x = max_x end
	end
	local refresh = gears.timer({
		timeout = opts.interval or 1,
		callback = function() if opts.refresh then opts.refresh() end; clamp() end,
	})
	local hide_timer
	local function close()
		if not pop.visible then return end
		if opts.click_only then TW.snd.play("close") end
		pop.visible = false
		if refresh.started then refresh:stop() end
		if opts.on_hide then opts.on_hide() end
	end
	pop._close = close
	hide_timer = gears.timer({
		timeout = 0.12, single_shot = true,
		callback = function()
			if pop._dragging then hide_timer:again(); return end
			if pop._pinned then return end -- opened by a click: stays until clicked shut
			-- after a drag the pointer grab ends without a fresh mouse::enter, so check by hand
			local m = mouse.coords()
			if m.x >= pop.x and m.x < pop.x + pop.width and m.y >= pop.y and m.y < pop.y + pop.height then hide_timer:again(); return end
			close()
		end,
	})
	local function show(obj)
		if hide_timer.started then hide_timer:stop() end
		if pop.visible then return end
		for _, other in ipairs(_all_popups) do -- never two hover windows at once
			if other ~= pop and other.visible and not other._dragging and other._close then other._close() end
		end
		if opts.on_show then opts.on_show() end
		if opts.refresh then opts.refresh() end
		-- size it now, before it's mapped: awful.popup otherwise only learns its size after
		-- the first draw, so the first open showed a resize/re-centre slide later ones didn't
		if pop._apply_size_now then pop:_apply_size_now(true) end
		local scr = awful.screen.focused()
		local bar = scr.mywibox
		-- centre under the widget itself (not the pointer), so it always opens in one spot
		local mx = mouse.coords().x
		local wb = mouse.current_wibox
		if obj and wb then
			for _, g in ipairs(mouse.current_widget_geometries or {}) do
				if g.widget == obj then mx = wb.x + g.x + math.floor(g.width / 2); break end
			end
		end
		local function place()
			local w = pop.width
			pop.x = math.max(scr.geometry.x + 6, math.min(mx - math.floor(w / 2), scr.geometry.x + scr.geometry.width - w - 6))
		end
		place()
		-- the first layout can land after this call: re-centre on width changes, but only
		-- right after opening so later content changes never make it jump
		pop._place, pop._place_until = place, GLib.get_monotonic_time() + 300000
		pop.y = bar and (bar.y + bar.height + TIP_GAP) or (scr.geometry.y + 40)
		if pop._lock then pop._lock:reveal() end
		pop.visible = true
		TW.snd.play(opts.click_only and "open" or "peek", opts.click_only and 0.03 or 0.25)
		gears.timer.delayed_call(place) -- real width is known once it has been laid out
		refresh:again()
	end
	local function hide() if pop.visible then hide_timer:again() end end
	if not opts.click_only then -- click-only windows ignore the pointer entirely
		for _, o in ipairs(objects) do
			o:connect_signal("mouse::enter", function() show(o) end)
			o:connect_signal("mouse::leave", hide)
		end
		pop:connect_signal("mouse::enter", function() if hide_timer.started then hide_timer:stop() end end)
		pop:connect_signal("mouse::leave", hide)
	end
	pop._refresh = function() if opts.refresh then opts.refresh() end end
	pop._show = show
	-- guard: hover windows close on mouse::leave, but X/awesome don't always send one (the
	-- bar relayouts under a still pointer, a fast exit…). While a hover window is open, check
	-- where the pointer really is; after ~0.5 s away from both the window and its widget, close.
	if not opts.click_only then
		local objset = {}
		for _, o in ipairs(objects) do objset[o] = true end
		local misses = 0
		local guard
		guard = gears.timer({ timeout = 0.25, callback = function()
			if not pop.visible then guard:stop(); return end
			if pop._pinned or pop._dragging then misses = 0; return end
			local m = mouse.coords()
			for _, down in pairs(m.buttons or {}) do if down then misses = 0; return end end
			local over = m.x >= pop.x and m.x < pop.x + pop.width and m.y >= pop.y and m.y < pop.y + pop.height
			if not over then
				for _, g in ipairs(mouse.current_widget_geometries or {}) do
					if objset[g.widget] then over = true; break end
				end
			end
			misses = over and 0 or misses + 1
			if misses >= 2 then misses = 0; close() end
		end })
		pop:connect_signal("property::visible", function() if pop.visible then misses = 0; guard:again() end end)
	end
	pop:connect_signal("property::visible", function() if not pop.visible then pop._pinned = false end end)
	pop:connect_signal("property::width", function()
		if pop.visible and pop._place and GLib.get_monotonic_time() < (pop._place_until or 0) then pop._place() end
	end)
	return pop
end
-- Every card sits in a size lock: it reports the largest size its content has ever needed,
-- so nothing done inside a card (refresh, fetch, find, a row appearing / leaving, a shorter
-- label) can ever shrink it or make it jump; the content just lays out in the space it has.
-- opts.relock: forget that size each time the card closes (cards whose content really does
-- change between openings, like the tray's history) — it still never changes while open.
--
-- It also plays the cards' opening: every line first shows a placeholder, its own text as dim
-- character-sized blocks (a skeleton of exactly what's coming), then the real content wipes
-- in over it left to right, line after line. Drawn from the card's own pixels each frame, so
-- it works for any card and content that changes mid-reveal is simply revealed as it is.
local function size_lock(child)
	local RV_CELL_W, RV_TOTAL = 8, 0.42 -- placeholder cell width; the sweep down the card
	local lgi = { cairo = require("lgi").cairo }
	local w = wibox.widget.base.make_widget(nil, nil, { enable_properties = true })
	local mw, mh = 0, 0
	function w:fit(ctx, width, height)
		local nw, nh = wibox.widget.base.fit_widget(self, ctx, child, width, height)
		mw, mh = math.max(mw, nw), math.max(mh, nh)
		return math.min(width, mw), math.min(height, mh)
	end
	function w:layout(_, width, height) return { wibox.widget.base.place_widget_at(child, 0, 0, width, height) } end
	function w:relock() mw, mh = 0, 0; self:emit_signal("widget::layout_changed") end
	local ticker
	function w:reveal()
		self._rv = now()
		if not ticker then
			ticker = gears.timer({ timeout = 1 / 60, callback = function()
				if not self._rv or now() - self._rv > RV_TOTAL + 0.05 then self._rv = nil; ticker:stop() end
				self:emit_signal("widget::redraw_needed")
			end })
		end
		ticker:again()
	end
	function w:before_draw_children(_, cr)
		if self._rv then cr:push_group() end
	end
	function w:after_draw_children(_, cr, width, height)
		if not self._rv then return end
		local pat = cr:pop_group()
		local LH_ = 17
		-- one soft horizontal edge sweeping down the card: the real content above it, the
		-- placeholder (each text cell as a dim block) below it, a short blend between
		local k = math.min(1, (now() - self._rv) / RV_TOTAL)
		k = 1 - (1 - k) ^ 3
		local band = 28
		local y = k * (height + band)
		local grad = lgi.cairo.LinearPattern.create(0, y - band, 0, y)
		grad:add_color_stop_rgba(0, 0, 0, 0, 1)
		grad:add_color_stop_rgba(1, 0, 0, 0, 0)
		cr:set_source(pat)
		cr:mask(grad)
		if y - band >= height then return end
		local rows = math.max(1, math.ceil(height / LH_))
		local sw = math.max(1, math.ceil(width / RV_CELL_W))
		local small = lgi.cairo.ImageSurface.create(lgi.cairo.Format.ARGB32, sw, rows)
		local sc = lgi.cairo.Context.create(small)
		sc:scale(sw / width, rows / (rows * LH_))
		sc:set_source(pat)
		sc:paint()
		local ph = lgi.cairo.SurfacePattern.create(small)
		ph:set_filter(lgi.cairo.Filter.NEAREST)
		cr:push_group()
		for r = 0, rows - 1 do -- blocks a little shorter than the line, so rows read apart
			cr:save()
			cr:rectangle(0, r * LH_ + 4, width, LH_ - 8); cr:clip()
			cr:scale(width / sw, LH_)
			cr:set_source_rgba(0.30, 0.33, 0.45, 0.4)
			cr:mask(ph); cr:mask(ph)
			cr:restore()
		end
		local skel = cr:pop_group()
		local inv = lgi.cairo.LinearPattern.create(0, y - band, 0, y)
		inv:add_color_stop_rgba(0, 0, 0, 0, 0)
		inv:add_color_stop_rgba(1, 0, 0, 0, 1)
		cr:set_source(skel)
		cr:mask(inv)
	end
	return w
end
TW.size_lock = size_lock
-- Two (or more) views sharing one spot, e.g. a list and its search results: always as big as
-- the biggest of them, whichever is showing, so switching never resizes anything; :show(i)
-- crossfades to view i.
function TW.swap(kids)
	local w = wibox.widget.base.make_widget(nil, nil, { enable_properties = true })
	local active, prev, fade = 1, nil, { _fps = 60 }
	function w:fit(ctx, width, height)
		local mw, mh = 0, 0
		for _, c in ipairs(kids) do
			local cw, ch = wibox.widget.base.fit_widget(self, ctx, c, width, height)
			mw, mh = math.max(mw, cw), math.max(mh, ch)
		end
		return mw, mh
	end
	function w:layout(_, width, height)
		local out = {}
		if prev then out[1] = wibox.widget.base.place_widget_at(kids[prev], 0, 0, width, height) end
		out[#out + 1] = wibox.widget.base.place_widget_at(kids[active], 0, 0, width, height)
		return out
	end
	function w:show(i)
		if i == active then return end
		prev, active = active, i
		local a, b = kids[prev], kids[active]
		self:emit_signal("widget::layout_changed")
		animate(fade, 0, 1, 0.16, function(v)
			a.opacity, b.opacity = 1 - v, v
			if v >= 1 then prev = nil; a.opacity = 1; self:emit_signal("widget::layout_changed") end
			self:emit_signal("widget::redraw_needed")
		end)
	end
	function w:active() return active end
	return w
end
local function new_popup(widget, opts)
	local lock = size_lock(widget)
	local pop = awful.popup({
		visible = false, ontop = true, type = "tooltip", bg = C.bg, border_width = 0,
		shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 6) end,
		widget = { lock, left = 14, right = 14, top = 10, bottom = 10, widget = wibox.container.margin },
	})
	pop._lock = lock
	if opts and opts.relock then
		pop:connect_signal("property::visible", function() if not pop.visible then lock:relock() end end)
	end
	return pop
end
-- text-only hover window driven by a markup function
local function tooltip(objects, fn, opts)
	opts = opts or {}
	local tb = wibox.widget({ font = FONT, widget = wibox.widget.textbox })
	return attach_popup(objects, new_popup(tb, { relock = true }), {
		interval = opts.interval, on_show = opts.on_show, on_hide = opts.on_hide,
		refresh = function() tb:set_markup(fn()) end,
	})
end

-- click or drag along a "[████░░]" textbox (exactly cells+2 characters) to pick 0..1
local function make_draggable(tb, cells, on_frac, pop)
	tb:connect_signal("button::press", function(_, lx, _, button, _, res)
		if button ~= 1 or not res then return end
		local width = res.widget_width or res.width
		local origin = mouse.coords().x - lx
		local cw = width / (cells + 2)
		local function frac(x) return math.max(0, math.min(1, (x - origin - cw) / (cells * cw))) end
		if pop then pop._dragging = true end
		on_frac(frac(mouse.coords().x), false)
		mousegrabber.run(function(m)
			if m.buttons[1] then on_frac(frac(m.x), false); return true end
			if pop then pop._dragging = false end
			on_frac(frac(m.x), true)
			return false
		end, "sb_h_double_arrow")
	end)
	local wb_cursor
	tb:connect_signal("mouse::enter", function()
		local wb = mouse.current_wibox
		if wb then wb_cursor = { wb, wb.cursor }; wb.cursor = "sb_h_double_arrow" end
	end)
	tb:connect_signal("mouse::leave", function()
		if wb_cursor then wb_cursor[1].cursor = wb_cursor[2] or "left_ptr" end
	end)
end

-- ── clock (hover: date, time, uptime and a month calendar) ───
local _clocktb = textbox()
-- hh, mm, ss: strings to show (pass a scrambled one to glitch just that part)
local function update_clock(hh, mm, ss)
	_clocktb:set_markup(fg(C.bright, (hh or os.date("%I")) .. ":" .. (mm or os.date("%M")))
		.. fg(C.muted, ":") .. fg(C.bright, ss or os.date("%S")) .. " " .. fg(C.bright, os.date("%p"))
		.. " " .. fg(C.muted, os.date("%a %d %b")))
end
-- every second, on the second: the seconds scramble through a few random numbers for a
-- split second before landing; the minutes and hours do the same whenever they change
;(function()
	local GLITCH_FRAMES, FRAME = 3, 0.045
	local last_h, last_m
	local function rnd(max) return string.format("%02d", math.random(0, max)) end
	local function tick()
		local h, m = os.date("%I"), os.date("%M")
		local glitch_h, glitch_m = last_h and h ~= last_h, last_m and m ~= last_m
		last_h, last_m = h, m
		local left = GLITCH_FRAMES
		local function frame()
			if left > 0 then
				left = left - 1
				update_clock(glitch_h and rnd(12) or nil, glitch_m and rnd(59) or nil, rnd(59))
				gears.timer.start_new(FRAME, function() frame(); return false end)
			else
				update_clock()
			end
		end
		frame()
		-- schedule the next tick for just after the next whole second (no drift)
		local us = GLib.get_real_time() % 1000000
		gears.timer.start_new((1000000 - us) / 1e6 + 0.01, function() tick(); return false end)
	end
	tick()
end)()
local mytextclock = _clocktb
local _uptime = ""
gears.timer({ timeout = 60, call_now = true, autostart = true, callback = function()
	awful.spawn.easy_async({ "uptime", "-p" }, function(out) _uptime = out:gsub("^up ", ""):gsub("%s+$", "") end)
end })

local _cal_offset = 0 -- months from the current one (scroll in the window to change)
local function calendar_lines(offset)
	local t = os.date("*t")
	local y, m = t.year, t.month + offset
	while m > 12 do m = m - 12; y = y + 1 end
	while m < 1 do m = m + 12; y = y - 1 end
	local first = os.time({ year = y, month = m, day = 1, hour = 12 })
	local days = os.date("*t", os.time({ year = y, month = m + 1, day = 0, hour = 12 })).day
	local lead = (os.date("*t", first).wday + 5) % 7 -- Monday first
	local lines = {}
	local title = os.date("%B %Y", first)
	local nav = fg(C.muted, "‹ ") .. "<b>" .. fg(offset == 0 and C.accent or C.lavender, title) .. "</b>" .. fg(C.muted, " ›")
	lines[#lines + 1] = string.rep(" ", math.max(0, math.floor((20 - #title - 4) / 2))) .. nav
	local hdr = {}
	for i, d in ipairs({ "Mo", "Tu", "We", "Th", "Fr", "Sa", "Su" }) do
		hdr[#hdr + 1] = fg(i >= 6 and lerp_hex(C.peach, "#000000", 0.3) or C.muted, d)
	end
	lines[#lines + 1] = table.concat(hdr, " ")
	local row, col = {}, 0
	for _ = 1, lead do row[#row + 1] = "  "; col = col + 1 end
	for d = 1, days do
		local s = string.format("%2d", d)
		local cell
		if offset == 0 and d == t.day then
			cell = fg(C.accent, "<b><u>" .. s .. "</u></b>")
		elseif col >= 5 then
			cell = fg(C.peach, s)
		elseif offset == 0 and d < t.day then
			cell = fg(C.muted, s)
		else
			cell = fg(C.text, s)
		end
		row[#row + 1] = cell
		col = col + 1
		if col == 7 then lines[#lines + 1] = table.concat(row, " "); row, col = {}, 0 end
	end
	if #row > 0 then lines[#lines + 1] = table.concat(row, " ") end
	return lines
end
-- ── weather (wttr.in JSON: current, hourly, 3-day, sun & moon) ──
local json = require("lain.util.dkjson")
local WX_CITY = "Kolkata"
local _weathertb = textbox()
local _wx = nil
local function weather_glyph(cond)
	local c = (cond or ""):lower()
	if c:find("thunder") or c:find("storm") then return W.storm end
	if c:find("snow") or c:find("sleet") or c:find("blizzard") or c:find("hail") or c:find("ice") then return W.snow end
	if c:find("rain") or c:find("drizzle") or c:find("shower") then return W.rain end
	if c:find("fog") or c:find("mist") or c:find("haze") or c:find("smoke") then return W.fog end
	if c:find("partly") then return W.partly end
	if c:find("cloud") or c:find("overcast") then return W.cloud end
	return W.sun
end
local function fmt_temp(tn)
	if tn < 0 then return string.format("-%02d", math.min(99, -tn)) .. "°" end
	return dimz(string.format("%03d", math.min(999, tn))) .. "°"
end
local function desc(t) return t and t.weatherDesc and t.weatherDesc[1] and t.weatherDesc[1].value or "" end
-- Fallback when wttr.in is down: Open-Meteo (free, no key), reshaped into wttr's j1 layout
-- so the Today card reads both the same way.
W.LAT, W.LON = "22.5726", "88.3639" -- Kolkata
W.OM_URL = "https://api.open-meteo.com/v1/forecast?latitude=" .. W.LAT .. "&longitude=" .. W.LON
	.. "&current=temperature_2m,apparent_temperature,relative_humidity_2m,weather_code,cloud_cover,"
	.. "pressure_msl,wind_speed_10m,wind_direction_10m,uv_index,visibility"
	.. "&hourly=temperature_2m,precipitation_probability,weather_code"
	.. "&daily=temperature_2m_max,temperature_2m_min,sunrise,sunset&timezone=auto&forecast_days=3"
function W.wmo(code)
	code = tonumber(code) or 0
	if code == 0 then return "Clear" elseif code == 1 then return "Mainly clear"
	elseif code == 2 then return "Partly cloudy" elseif code == 3 then return "Overcast"
	elseif code == 45 or code == 48 then return "Fog"
	elseif code >= 51 and code <= 57 then return "Drizzle"
	elseif code >= 61 and code <= 67 then return "Rain"
	elseif code >= 71 and code <= 77 then return "Snow"
	elseif code >= 80 and code <= 82 then return "Rain showers"
	elseif code == 85 or code == 86 then return "Snow showers"
	elseif code >= 95 then return "Thunderstorm" end
	return "Cloudy"
end
-- moon phase from the date (mean synodic month since a known new moon)
function W.moon(date)
	local y, m, d = date:match("(%d+)-(%d+)-(%d+)")
	local t = os.time({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 12 })
	local age = ((t - 947182440) / 86400) % 29.530588
	local illum = math.floor((1 - math.cos(2 * math.pi * age / 29.530588)) / 2 * 100 + 0.5)
	local names = { "New Moon", "Waxing Crescent", "First Quarter", "Waxing Gibbous",
		"Full Moon", "Waning Gibbous", "Last Quarter", "Waning Crescent" }
	return names[math.floor(age / 29.530588 * 8 + 0.5) % 8 + 1], illum
end
function W.from_open_meteo(d)
	local c = d and d.current
	if not c then return nil end
	local function r(x) return tostring(math.floor((tonumber(x) or 0) + 0.5)) end
	local dirs = { "N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW" }
	local cur = {
		temp_C = r(c.temperature_2m), FeelsLikeC = r(c.apparent_temperature), humidity = r(c.relative_humidity_2m),
		uvIndex = r(c.uv_index), windspeedKmph = r(c.wind_speed_10m),
		winddir16Point = dirs[math.floor(((tonumber(c.wind_direction_10m) or 0) / 22.5) + 0.5) % 16 + 1],
		cloudcover = r(c.cloud_cover), pressure = r(c.pressure_msl), visibility = r((tonumber(c.visibility) or 0) / 1000),
		weatherDesc = { { value = W.wmo(c.weather_code) } },
	}
	local days, dl, hl = {}, d.daily or {}, d.hourly or {}
	for i, date in ipairs(dl.time or {}) do
		local phase, illum = W.moon(date)
		local day = {
			date = date, mintempC = r(dl.temperature_2m_min[i]), maxtempC = r(dl.temperature_2m_max[i]),
			astronomy = { { sunrise = (dl.sunrise[i] or ""):match("T(.*)"), sunset = (dl.sunset[i] or ""):match("T(.*)"),
				moon_phase = phase, moon_illumination = tostring(illum) } },
			hourly = {},
		}
		-- 3-hourly slots like wttr (00:00, 03:00, …)
		for j, ts in ipairs(hl.time or {}) do
			local hd, hh = ts:match("^(.-)T(%d+):")
			if hd == date and tonumber(hh) % 3 == 0 then
				day.hourly[#day.hourly + 1] = { time = tostring(tonumber(hh) * 100), tempC = r(hl.temperature_2m[j]),
					chanceofrain = r(hl.precipitation_probability[j]), weatherDesc = { { value = W.wmo(hl.weather_code[j]) } } }
			end
		end
		days[#days + 1] = day
	end
	return { current_condition = { cur }, weather = days }
end
-- fetch state: on boot the network usually isn't up yet, so a failed fetch retries with
-- backoff (15 s, 30 s, 60 s … up to 5 min) and the network watcher below asks again the
-- moment a connection appears. While there's no weather yet the bar shows a spinner.
TW.wx = { fetching = false, fails = 0, retry_at = nil }
local update_weather -- forward (the retry timer calls it)
local _wx_spin = gears.timer({ timeout = 1 / 10, callback = function()
	if _wx or not TW.wx.fetching then return end
	_weathertb:set_markup(ic(W.cloud, C.faint) .. " " .. fg(C.muted, TW.spin()) .. fg(C.faint, "--°"))
end })
local _wx_retry
update_weather = function()
	if TW.wx.fetching then return end
	TW.wx.fetching, TW.wx.retry_at = true, nil
	if not _wx then _wx_spin:again() end
	local function apply(d)
		TW.wx.fetching = false
		_wx_spin:stop()
		local cur = d and d.current_condition and d.current_condition[1]
		if not cur then
			TW.wx.fails = TW.wx.fails + 1
			local wait = math.min(300, 15 * 2 ^ (TW.wx.fails - 1))
			TW.wx.retry_at = os.time() + wait
			if _wx_retry then _wx_retry:stop() end
			_wx_retry = gears.timer.start_new(wait, function() update_weather(); return false end)
			if not _wx then _weathertb:set_markup(ic(W.cloud, C.faint) .. " " .. fg(C.faint, "---°")) end
			return
		end
		TW.wx.fails = 0
		local tn = tonumber(cur.temp_C) or 0
		_wx = { cur = cur, days = d.weather or {}, temp = tn, cond = desc(cur), fetched = os.time() }
		local col = air_temp_color(tn)
		_weathertb:set_markup(ic(weather_glyph(_wx.cond), col) .. " " .. fg(col, fmt_temp(tn)))
	end
	awful.spawn.easy_async({ "curl", "-sf", "-m", "15", "wttr.in/" .. WX_CITY .. "?format=j1" }, function(out)
		local ok, d = pcall(json.decode, out or "")
		if ok and type(d) == "table" and d.current_condition then return apply(d) end
		-- wttr.in failed (it's been returning 500s): ask Open-Meteo instead
		awful.spawn.easy_async({ "curl", "-sf", "-m", "15", W.OM_URL }, function(out2)
			local ok2, d2 = pcall(json.decode, out2 or "")
			apply(ok2 and type(d2) == "table" and W.from_open_meteo(d2) or nil)
		end)
	end)
end
_weathertb:set_markup(ic(W.cloud, C.faint) .. " " .. fg(C.faint, "---°"))
gears.timer({ timeout = 900, call_now = true, autostart = true, callback = function() update_weather() end })
local weatherwidget = _weathertb

local function hhmm(s) -- "06:03 AM" → "06:03"
	local h, m, ap = (s or ""):match("(%d+):(%d+)%s*(%a*)")
	if not h then return s or "?" end
	h = tonumber(h)
	if ap == "PM" and h < 12 then h = h + 12 elseif ap == "AM" and h == 12 then h = 0 end
	return string.format("%02d:%s", h, m), h * 60 + tonumber(m)
end
-- ── one "Today" hover window for both the clock and the weather ──
-- header: big clock + big temperature · middle: calendar beside weather details ·
-- bottom: the next hours and the next three days as columns
local BIG_FONT = "JetBrainsMono Nerd Font SemiBold 20"
local function big(col, txt) return "<span font_desc='" .. BIG_FONT .. "' foreground='" .. col .. "'>" .. txt .. "</span>" end
local function tb(align) return wibox.widget({ font = FONT, align = align or "left", valign = "top", widget = wibox.widget.textbox }) end
-- divider lines that ask for no length of their own, so they never stretch the window:
-- they just span whatever room the surrounding layout gives them
local function divider(vertical)
	local w = wibox.widget.base.make_widget()
	function w:fit() if vertical then return 25, 0 end return 0, 17 end
	function w:draw(_, cr, width, height)
		-- same colour and weight as the "─" text rules used in the other hover windows
		cr:set_source(gears.color("#3a4252"))
		if vertical then cr:rectangle(math.floor(width / 2), 2, 1.5, height - 4)
		else cr:rectangle(0, math.floor(height / 2), width, 1.5) end
		cr:fill()
	end
	return w
end
local function hline() return divider(false) end
local function vline() return divider(true) end

-- ascii "today" card: one fixed-width text grid (W cells), no chips or rounded boxes.
--   [ today ]──────────────────────────────────[ city ]
--   big block-digit clock  · date        ascii weather art · temp
--   ──────────────────────────────────────────────────────
--   calendar (wipes in, today pulses)  │  weather details
--   next hours ───────────── │ next days ─────────
--   15h  18h  21h  …             tue   wed   thu
-- animated while open: colon blink, digit glitch on change, seconds bar, drifting weather art,
-- calendar reveal on open / month change, a pulse on today
local _td = {}
do
	local CU = require("configuration.color_util")
	local W = 54                   -- card width in cells
	local LEFT_W, ART_W = 25, 13   -- clock block, weather art
	local CAL_W = 24 -- wk + 7 days of 3 cells + the closing gap
	local RULE = "#3a4252"
	local probe = wibox.widget({ font = FONT, text = string.rep("x", 20), widget = wibox.widget.textbox })
	local CHW = probe:get_preferred_size(screen.primary) / 20
	local function box(align)
		return wibox.widget({ font = FONT, align = align or "left", valign = "top", ellipsize = "none", wrap = "char", widget = wibox.widget.textbox })
	end
	local function padv(m, n) return m .. string.rep(" ", math.max(0, n - visible_len(m))) end
	local function rule(n) return fg(RULE, string.rep("─", math.max(0, n))) end
	local function t() return now() end

	-- ── segment-display digits (3×3 cells, heavy box lines) ──
	local DIG = {
		["0"] = { "┏━┓", "┃ ┃", "┗━┛" }, ["1"] = { "╺┓ ", " ┃ ", "╺┻╸" }, ["2"] = { "╺━┓", "┏━┛", "┗━╸" },
		["3"] = { "╺━┓", " ━┫", "╺━┛" }, ["4"] = { "╻ ╻", "┗━┫", "  ╹" }, ["5"] = { "┏━╸", "┗━┓", "╺━┛" },
		["6"] = { "┏━╸", "┣━┓", "┗━┛" }, ["7"] = { "╺━┓", "  ┃", "  ╹" }, ["8"] = { "┏━┓", "┣━┫", "┗━┛" },
		["9"] = { "┏━┓", "┗━┫", "╺━┛" },
	}
	-- neon gradient down the digits: bright top → accent → deep bottom
	local CLOCK_ROWS = { lerp_hex(C.accent, C.bright, 0.45), C.accent, CU.rich(C.accent) }
	local GLITCH = { "▓", "▒", "░" }
	local digit_changed = {} -- position → time it last changed
	local last_digits = ""

	-- ── weather icon: a big nerd-font glyph, coloured by the kind of weather ──
	local function art_kind(cond)
		local c = (cond or ""):lower()
		if c:find("thunder") or c:find("storm") then return "storm" end
		if c:find("snow") or c:find("sleet") or c:find("blizzard") or c:find("hail") or c:find("ice") then return "snow" end
		if c:find("rain") or c:find("drizzle") or c:find("shower") then return "rain" end
		if c:find("fog") or c:find("mist") or c:find("haze") or c:find("smoke") then return "fog" end
		if c:find("partly") then return "partly" end
		if c:find("cloud") or c:find("overcast") then return "cloud" end
		return "sun"
	end
	local KIND_COL = { sun = C.yellow, partly = C.peach, cloud = lerp_hex(C.text, C.bg, 0.1), rain = C.cyan,
		storm = C.yellow, snow = C.bright, fog = C.muted }
	local ICON_FONT_BIG = "JetBrainsMono Nerd Font 30"

	-- ── section headers:  title ──────┬──  title ─── (an icon, then the title) ──
	local TAG_ICON = { outside = "\u{f0c2}", ["next hours"] = "\u{f017}", ["next days"] = "\u{f274}" }
	local function tag(title, col, extra, icon)
		return ic(icon or TAG_ICON[title] or "\u{f111}", col) .. "  " .. fg(C.bright, "<b>" .. title .. "</b>") .. (extra or "") .. " "
	end
	-- parts: { m = markup } adds text · { upto = col, j = "┬" } fills ─ up to a column, then a joint
	local function sec(parts)
		local out, x = {}, 0
		for _, q in ipairs(parts) do
			if q.m then out[#out + 1] = q.m; x = x + visible_len(q.m) end
			if q.upto then
				local n = math.max(0, q.upto - x)
				out[#out + 1] = fg(RULE, string.rep("─", n)); x = x + n
			end
			if q.j then out[#out + 1] = fg(RULE, q.j); x = x + 1 end
		end
		return table.concat(out)
	end

	-- ── calendar: week numbers, the neighbouring months' days, this week lit, today [bracketed] ──
	local cal_t0 = 0 -- reveal start
	local cal_cache
	local function month_of(offset)
		local now_t = os.date("*t")
		local y, m = now_t.year, now_t.month + offset
		while m > 12 do m = m - 12; y = y + 1 end
		while m < 1 do m = m + 12; y = y - 1 end
		return y, m
	end
	local function cal_title(offset)
		local y, m = month_of(offset)
		local title = os.date("%B %Y", os.time({ year = y, month = m, day = 1, hour = 12 })):lower()
		local shown = math.min(#title, math.floor((t() - cal_t0) / 0.02)) -- types itself in
		local col = offset == 0 and C.accent or C.lavender
		return tag(title:sub(1, shown) .. fg(C.faint, string.rep("░", #title - shown)), col,
			fg(C.muted, "  ‹ ›"), "\u{f073}")
	end
	local function cal_lines(offset)
		local now_t = os.date("*t")
		if not cal_cache or cal_cache.offset ~= offset or cal_cache.day ~= now_t.yday or cal_cache.year ~= now_t.year then
			local y, m = month_of(offset)
			local first = os.time({ year = y, month = m, day = 1, hour = 12 })
			cal_cache = {
				offset = offset, day = now_t.yday, year = now_t.year, y = y, m = m, rows = {},
				days = os.date("*t", os.time({ year = y, month = m + 1, day = 0, hour = 12 })).day,
				prev_days = os.date("*t", first - 86400).day,
				lead = (os.date("*t", first).wday + 5) % 7,
			}
		end
		local y, m, days, prev_days, lead = cal_cache.y, cal_cache.m, cal_cache.days, cal_cache.prev_days, cal_cache.lead
		local el = t() - cal_t0
		local settled = el >= 0.31
		local cur = offset == 0
		local pulse = 0.5 + 0.5 * math.sin(t() * 4)
		local WEEKEND = lerp_hex(C.peach, "#000000", 0.25)
		local lines = {}
		local hdr = { fg(C.empty, "wk") }
		for i, d in ipairs({ "mo", "tu", "we", "th", "fr", "sa", "su" }) do
			hdr[#hdr + 1] = " " .. fg(i >= 6 and WEEKEND or C.muted, d)
		end
		lines[1] = table.concat(hdr)
		for r = 0, 5 do
			if settled and cal_cache.rows[r] then
				lines[#lines + 1] = cal_cache.rows[r]
				goto continue
			end
			local d0 = r * 7 - lead + 1 -- the day number in monday's column (may spill into the next / last month)
			local wk = os.date("%V", os.time({ year = y, month = m, day = d0, hour = 12 }))
			local cells, today_c = {}, nil
			for c = 0, 6 do
				local d = d0 + c
				local s, col
				if d < 1 then s, col = string.format("%2d", prev_days + d), "#2e3446"
				elseif d > days then s, col = string.format("%2d", d - days), "#2e3446"
				else
					s = string.format("%2d", d)
					if cur and d == now_t.day then
						today_c = c
						local bgc = lerp_hex(C.accent, C.bright, 0.3 * pulse)
						s = "<span background='" .. bgc .. "' foreground='#000000'><b>" .. s .. "</b></span>"
					elseif cur and d < now_t.day then col = c >= 5 and lerp_hex(WEEKEND, "#000000", 0.4) or C.empty
					else col = c >= 5 and C.peach or C.text end
				end
				-- diagonal wipe: each cell lands (row + col) × 22 ms after the reveal starts
				local at = (r + c) * 0.022
				if el < at then cells[c] = fg(C.faint, "░░")
				elseif el < at + 0.06 then cells[c] = fg(C.accent, "▒▒")
				else cells[c] = col and fg(col, s) or s end
			end
			local edge = lerp_hex(C.accent, "#000000", 0.2)
			local row = {}
			for c = 0, 7 do -- the gaps between cells; today's become [ ]
				row[#row + 1] = today_c == c and fg(edge, "<b>[</b>") or (today_c and today_c + 1 == c) and fg(edge, "<b>]</b>") or " "
				if c < 7 then row[#row + 1] = cells[c] end
			end
			local body = table.concat(row)
			if today_c then body = "<span background='#141026'>" .. body .. "</span>" end
			lines[#lines + 1] = fg(today_c and C.accent or "#3a4258", wk) .. body
			if settled and not today_c then cal_cache.rows[r] = lines[#lines] end
			::continue::
		end
		-- footer: how far through the month / which month you've scrolled to
		if cur then
			local left = days - now_t.day
			lines[#lines + 1] = fg(C.muted, "day ") .. fg(C.text, (os.date("%j"):gsub("^0+", "")))
				.. fg(C.muted, " · ") .. fg(C.lavender, tostring(left)) .. fg(C.muted, left == 1 and " day left" or " days left")
		else
			lines[#lines + 1] = fg(C.lavender, (offset > 0 and "+" or "") .. offset .. (math.abs(offset) == 1 and " month" or " months"))
				.. fg(C.muted, " · click → today")
		end
		return lines
	end

	-- ── widgets ──
	local title_tb, mid_tb, fc_head = box(), box(), box()
	TW.title_fx(title_tb)
	-- top row: clock block · weather icon (centred in the old art slot) · temperature details
	local left_tb, info_tb = box(), box()
	local pclock
	local function _td_clock_widget()
		pclock = require("configuration.pixel_clock")(7, { format = "%I:%M" })
		return pclock
	end
	local icon_tb = wibox.widget({ font = ICON_FONT_BIG, align = "center", valign = "center", widget = wibox.widget.textbox })
	-- the weather as dot-matrix art, like the clock's digits (configuration/pixel_art.lua)
	local wx_art = require("configuration.pixel_art").weather(6)
	local top_tb = wibox.widget({
		{
			{
				-- the lock screen's pixel clock (configuration/pixel_clock.lua), seconds bar under it
				{ _td_clock_widget(), left = math.ceil(CHW), top = 2, bottom = 6, widget = wibox.container.margin },
				left_tb, layout = wibox.layout.fixed.vertical,
			},
			strategy = "exact", width = math.ceil((LEFT_W + 2) * CHW), widget = wibox.container.constraint,
		},
		{ { wx_art, halign = "center", valign = "center", widget = wibox.container.place },
			strategy = "exact", width = math.ceil(ART_W * CHW), widget = wibox.container.constraint },
		{ info_tb, left = math.ceil(CHW), widget = wibox.container.margin },
		layout = wibox.layout.fixed.horizontal,
	})
	local hours, days = {}, {}
	local fc_row = wibox.widget({ layout = wibox.layout.fixed.horizontal })
	for i = 1, 6 do
		hours[i] = box("center")
		fc_row:add(wibox.widget({ hours[i], strategy = "exact", width = math.ceil(5 * CHW), widget = wibox.container.constraint }))
	end
	local sep = box()
	sep:set_markup(table.concat({ fg(RULE, " │ "), fg(RULE, " │ "), fg(RULE, " │ "), fg(RULE, " │ ") }, "\n"))
	fc_row:add(sep)
	for i = 1, 3 do
		days[i] = box("center")
		fc_row:add(wibox.widget({ days[i], strategy = "exact", width = math.ceil(7 * CHW), widget = wibox.container.constraint }))
	end
	-- section headers carry their own rules ([▒] title ───┬───), so no bare dividers
	local mid_head = box()
	local function gap(w) return wibox.widget({ w, top = 6, widget = wibox.container.margin }) end
	local bottom = wibox.widget({ fc_head, fc_row, layout = wibox.layout.fixed.vertical })
	_td.layout = wibox.widget({
		{ title_tb, gap(top_tb), gap(mid_head), mid_tb, bottom, layout = wibox.layout.fixed.vertical },
		strategy = "exact", width = math.ceil((W + 1) * CHW) + 2, -- one spare cell so nothing wraps
		widget = wibox.container.constraint,
	})
	_td.calendar = _td.layout
	_td.market = require("configuration.market_panel")(C, FONT)
	_td.tabs = wibox.layout.flex.horizontal()
	_td.tabs.spacing = 6
	-- today / markets share one spot (as tall as the taller page): switching pages crossfades
	-- instead of resizing the card
	_td.pages = TW.swap({ _td.calendar, _td.market.widget })
	_td.layout = wibox.widget({
		{ _td.tabs, _td.pages, spacing = 7, layout = wibox.layout.fixed.vertical },
		strategy = "exact", width = math.ceil((W + 1) * CHW) + 2,
		widget = wibox.container.constraint,
	})

	-- ── render: `full` also rebuilds the weather details / forecast (once a second) ──
	local details = {}
	local function render_top()
		-- big clock
		local hh, mm, ss = os.date("%I"), os.date("%M"), tonumber(os.date("%S"))
		local digits = hh .. mm
		for i = 1, 4 do
			if digits:sub(i, i) ~= last_digits:sub(i, i) and last_digits ~= "" then digit_changed[i] = t() end
		end
		last_digits = digits
		local colon_on = (t() % 1) < 0.5
		local clock = { "", "", "" }
		local glyphs = { digits:sub(1, 1), digits:sub(2, 2), ":", digits:sub(3, 3), digits:sub(4, 4) }
		local di = 0
		for gi, g in ipairs(glyphs) do
			if g == ":" then
				local cc = colon_on and C.lavender or lerp_hex(C.lavender, C.bg, 0.75)
				clock[1] = clock[1] .. fg(cc, "╻") .. " "
				clock[2] = clock[2] .. "  "
				clock[3] = clock[3] .. fg(cc, "╹") .. " "
			else
				di = di + 1
				local age = digit_changed[di] and (t() - digit_changed[di]) or 9
				for r = 1, 3 do
					local seg = DIG[g][r]
					if age < 0.3 then -- glitch: blocks dissolve into shades, then settle
						local k = GLITCH[math.min(3, 1 + math.floor(age / 0.1))]
						seg = seg:gsub("[%z\1-\31\33-\127\194-\244][\128-\191]*", k)
						clock[r] = clock[r] .. fg(C.bright, seg)
					else
						clock[r] = clock[r] .. fg(CLOCK_ROWS[r], "<b>" .. seg .. "</b>")
					end
					clock[r] = clock[r] .. (gi < #glyphs and " " or "")
				end
			end
		end
		-- seconds bar: 5 cells filling over the minute, the leading cell shaded
		local fill = ss / 60 * 5
		local sbar = {}
		for i = 1, 5 do
			local v = fill - (i - 1)
			local sc = lerp_hex(CU.rich(C.accent), C.lavender, (i - 1) / 4)
			sbar[i] = v >= 1 and fg(sc, "█") or v > 0.5 and fg(sc, "▓") or v > 0 and fg(sc, "▒") or fg(lerp_hex(RULE, C.bg, 0.3), "░")
		end
		local yday = tonumber(os.date("%j"))
		local L = {
			clock[1] .. " " .. fg(C.muted, os.date("%p"):lower()),
			clock[2] .. " " .. fg(C.lavender, string.format(":%02d", ss)),
			clock[3] .. " " .. table.concat(sbar),
			"<b>" .. fg(C.accent, os.date("%a"):lower()) .. "</b>" .. fg(C.text, os.date(" %d %b %Y"):lower()),
			fg(C.muted, "wk ") .. fg(C.text, os.date("%V")) .. fg(C.muted, " · d ") .. fg(C.text, tostring(yday))
				.. fg(C.muted, " · up ") .. fg(C.green, esc((_uptime:gsub(" days?", "d"):gsub(" hours?", "h"):gsub(" minutes?", "m"):gsub(",", ""):gsub(" ", "")):sub(1, 8))),
		}
		-- weather icon + headline
		local R = {}
		if _wx then
			local kind = art_kind(_wx.cond)
			icon_tb:set_markup(fg(KIND_COL[kind] or C.text, weather_glyph(_wx.cond)))
			wx_art.kind = kind
			local col = air_temp_color(_wx.temp)
			local cur = _wx.cur
			local feels = tonumber(cur.FeelsLikeC) or _wx.temp
			local today = _wx.days[1]
			local cond = (_wx.cond or ""):lower()
			if #cond > 13 then cond = cond:sub(1, 12) .. "…" end
			local ago = math.floor((os.time() - (_wx.fetched or os.time())) / 60)
			local info = {
				"<b>" .. fg(col, _wx.temp .. "°") .. "</b>" .. (today and (fg(C.muted, " ") .. fg(air_temp_color(tonumber(today.mintempC) or 0), (today.mintempC or "?"))
					.. fg(C.muted, "/") .. fg(air_temp_color(tonumber(today.maxtempC) or 0), (today.maxtempC or "?") .. "°")) or ""),
				fg(col, esc(cond)),
				fg(C.muted, "feels ") .. fg(air_temp_color(feels), feels .. "°"),
				fg(C.muted, "hum ") .. fg(C.cyan, (cur.humidity or "?") .. "%"),
				fg(C.faint, ago < 1 and "just now" or (ago .. "m ago")),
			}
			R = info
		else
			-- loading: a dim cloud, gently breathing, with what's going on beside it
			icon_tb:set_markup(fg(lerp_hex(C.faint, C.muted, 0.5 + 0.5 * math.sin(t() * 3)), weather_glyph("cloud")))
			local st
			if TW.wx.fetching then st = fg(C.accent, TW.spin() .. " ") .. fg(C.muted, "fetching…")
			elseif TW.wx.retry_at then
				st = fg(C.peach, "offline") .. fg(C.faint, " · retry " .. math.max(0, TW.wx.retry_at - os.time()) .. "s")
			else st = fg(C.muted, "waiting…") end
			R = { TW.shimmer(8, 0), st, TW.shimmer(10, 4), TW.shimmer(7, 8), "" }
		end
		if pclock then pclock:update(t()) end
		wx_art:update(t())
		-- the seconds as a [ ] bar, its edge cell fading ░▒▓
		local cells, frac = 18, (ss + (t() % 1)) / 60
		local exact = frac * cells
		local full = math.floor(exact)
		local E = { "░", "▒", "▒", "▒", "▒", "▓", "▓" } -- (the edge cell fades ░▒▓, like the mic meter; no ▏▎▍ slivers)
		local part = full < cells and E[math.floor((exact - full) * 8)] or nil
		local br = lerp_hex(C.lavender, "#000000", 0.45)
		local sbar = fg(br, "<b>[</b>") .. fg(C.lavender, string.rep("█", full) .. (part or ""))
			.. fg("#262c38", string.rep("░", cells - full - (part and 1 or 0))) .. fg(br, "<b>]</b>")
			.. fg(C.muted, string.format(" %02ds", ss))
		left_tb:set_markup(" " .. sbar .. "\n " .. L[4] .. fg(C.muted, " " .. os.date("%p"):lower()) .. "\n " .. L[5])
		info_tb:set_markup(table.concat(R, "\n"))
	end
	local function render_mid()
		local cl = cal_lines(_cal_offset)
		local out = {}
		mid_head:set_markup(sec({ { m = cal_title(_cal_offset) }, { upto = CAL_W + 2, j = "┬" },
			{ m = " " .. tag("outside", C.cyan) }, { upto = W } }))
		for i = 1, 8 do
			-- no weather yet: shimmering placeholder rows where the details will land
			local dl = _wx and (details[i] or "") or (i <= 7 and (fg(C.muted, pad(({ "humid", "wind", "uv", "air", "sun", "", "moon" })[i], 6)) .. TW.shimmer(16, i * 3)) or "")
			out[i] = " " .. padv(cl[i] or "", CAL_W) .. fg(RULE, " │ ") .. dl
		end
		for i = 9, #cl do out[i] = " " .. padv(cl[i], CAL_W) .. fg(RULE, " │")
		end
		mid_tb:set_markup(table.concat(out, "\n"))
	end
	local function lbl(s) return fg(C.muted, pad(s, 6)) end
	local function render_static()
		-- house title: icon · bold title · muted context (like System / Volume / Now playing)
		do -- [▓] today ── kolkata, in the lock screen's header style
			local edge = lerp_hex(C.accent, "#000000", 0.4)
			local right = " " .. fg(C.muted, os.date("%A"):lower()) .. fg(C.empty, " · ") .. fg(C.muted, esc(TW.stm.on and "somewhere" or WX_CITY:lower()))
			title_tb:set_markup(sec({ { m = ic("\u{f017}", C.accent) .. "  " .. fg(C.bright, "<b>today</b>") .. " " },
				{ upto = W - visible_len(right) }, { m = right } }))
		end
		details = {}
		if not _wx then
			details[1] = fg(C.muted, "weather loading…")
			-- the forecast keeps its place while loading: same header, each column a
			-- 4-line shimmering placeholder, so the card is its final size from the start
			fc_head:set_markup(sec({ { m = tag("next hours", C.green) }, { upto = CAL_W + 2, j = "┴" }, { upto = 31, j = "┬" },
				{ m = " " .. tag("next days", C.yellow) }, { upto = W } }))
			for i, b in ipairs(hours) do
				b:set_markup(table.concat({ TW.shimmer(3, i * 3), TW.shimmer(2, i * 3 + 2), TW.shimmer(3, i * 3 + 4), TW.shimmer(3, i * 3 + 6) }, "\n"))
			end
			for i, b in ipairs(days) do
				b:set_markup(table.concat({ TW.shimmer(5, i * 4), TW.shimmer(2, i * 4 + 2), TW.shimmer(5, i * 4 + 4), TW.shimmer(3, i * 4 + 6) }, "\n"))
			end
			bottom.visible = true
			return
		end
		local cur = _wx.cur
		local hum = tonumber(cur.humidity) or 0
		local uv = tonumber(cur.uvIndex) or 0
		local uvcol = uv >= 8 and C.red or uv >= 6 and C.peach or uv >= 3 and C.yellow or C.green
		local D = details
		D[#D + 1] = lbl("humid") .. bar(hum, C.cyan, 10) .. " " .. fg(C.cyan, hum .. "%")
		D[#D + 1] = lbl("wind") .. fg(C.text, (cur.windspeedKmph or "?") .. " km/h " .. (cur.winddir16Point or ""):lower())
		D[#D + 1] = lbl("uv") .. fg(uvcol, tostring(uv)) .. fg(C.muted, "   cloud ") .. fg(C.text, (cur.cloudcover or "?") .. "%")
		D[#D + 1] = lbl("air") .. fg(C.text, (cur.pressure or "?")) .. fg(C.muted, " hpa  vis ") .. fg(C.text, (cur.visibility or "?") .. "km")
		local today = _wx.days[1]
		if today and today.astronomy and today.astronomy[1] then
			local a = today.astronomy[1]
			local rise, rm = hhmm(a.sunrise)
			local set, sm = hhmm(a.sunset)
			D[#D + 1] = lbl("sun") .. fg(C.yellow, "↑" .. rise) .. "  " .. fg(C.peach, "↓" .. set)
			if rm and sm then D[#D + 1] = lbl("") .. fg(C.muted, string.format("%dh%02dm daylight", (sm - rm) // 60, (sm - rm) % 60)) end
			D[#D + 1] = lbl("moon") .. fg(C.lavender, esc((a.moon_phase or "?"):lower())) .. fg(C.muted, " " .. (a.moon_illumination or "?") .. "%")
		end
		-- forecast header + columns
		-- section headings in accent, like the System window's "top cpu / top memory"
		fc_head:set_markup(sec({ { m = tag("next hours", C.green) }, { upto = CAL_W + 2, j = "┴" }, { upto = 31, j = "┬" },
			{ m = " " .. tag("next days", C.yellow) }, { upto = W } }))
		local now_min = tonumber(os.date("%H")) * 60 + tonumber(os.date("%M"))
		local slots = {}
		for di = 1, 2 do
			for _, h in ipairs(_wx.days[di] and _wx.days[di].hourly or {}) do
				local hm = math.floor((tonumber(h.time) or 0) / 100) * 60
				if (di == 2 or hm + 180 > now_min) and #slots < #hours then slots[#slots + 1] = h end
			end
		end
		for i, b in ipairs(hours) do
			local h = slots[i]
			if h then
				local tc = tonumber(h.tempC) or 0
				local rain = tonumber(h.chanceofrain) or 0
				b:set_markup(fg(C.muted, string.format("%02dh", math.floor((tonumber(h.time) or 0) / 100))) .. "\n"
					.. fg(air_temp_color(tc), weather_glyph(desc(h))) .. "\n"
					.. fg(air_temp_color(tc), tc .. "°") .. "\n"
					.. fg(rain >= 50 and C.cyan or (rain > 0 and C.blue or C.faint), rain .. "%"))
			else b:set_markup("") end
		end
		for i, b in ipairs(days) do
			local day = _wx.days[i]
			if day then
				local y, m, d = (day.date or ""):match("(%d+)-(%d+)-(%d+)")
				local name = i == 1 and "today" or (y and os.date("%a", os.time({ year = y, month = m, day = d, hour = 12 })):lower() or "?")
				local lo, hi = tonumber(day.mintempC) or 0, tonumber(day.maxtempC) or 0
				local rain = 0
				for _, h in ipairs(day.hourly or {}) do rain = math.max(rain, tonumber(h.chanceofrain) or 0) end
				b:set_markup(fg(i == 1 and C.accent or C.text, name) .. "\n"
					.. fg(air_temp_color(hi), weather_glyph(desc(day.hourly and day.hourly[5]))) .. "\n"
					.. fg(air_temp_color(lo), tostring(lo)) .. fg(C.muted, "/") .. fg(air_temp_color(hi), hi .. "°") .. "\n"
					.. fg(rain >= 50 and C.cyan or (rain > 0 and C.blue or C.faint), rain .. "%"))
			else b:set_markup("") end
		end
		bottom.visible = true
	end
	function _td.render(full)
		if full then render_static() end
		render_top()
		render_mid()
	end
	function _td.reveal() cal_t0 = t() end
end

-- clock + weather share one box on the bar (and one hover target)
_td.group = interactive(wibox.widget({
	mytextclock, weatherwidget, spacing = 8, layout = wibox.layout.fixed.horizontal,
}))
do
	local pop = new_popup(_td.layout)
	_td.pop = pop
	local page, tabs = "today", {}
	local anim = gears.timer({ timeout = 1 / 30, callback = function()
		if not pop.visible then return end
		_td.render(false)
	end })
	local function activity(open)
		_td.market.set_open(open and page == "markets")
		if open and page == "today" then
			if not anim.started then anim:start() end
		elseif anim.started then anim:stop() end
	end
	local function select(next_page)
		page = next_page
		_td.pages:show(page == "today" and 1 or 2)
		for key, tab in pairs(tabs) do tab.bg:set_active(key == page) end
		activity(pop.visible)
		if pop.visible and page == "today" then _td.render(true) end
	end
	for _, key in ipairs({ "today", "markets" }) do
		local bg = require("configuration.ascii_tile")(C, FONT, { col = C.lavender })
		bg:set_label(key)
		local tb = bg.main
		bg:connect_signal("button::press", function(_, _, _, button)
			if button == 1 and page ~= key then TW.snd.play("tick", 0.04); select(key) end
		end)
		_td.tabs:add(bg)
		tabs[key] = { bg = bg, label = tb }
	end
	select("today")
	TW.td_select, TW.td_pop = select, pop -- (testing)
	attach_popup({ _td.group }, pop, {
		-- no calendar wipe on open: it only plays when you scroll to another month
		on_show = function() _cal_offset = 0; activity(true) end,
		on_hide = function() activity(false) end,
		refresh = function() if page == "today" then _td.render(true) end end,
	})
	local function month(d) TW.snd.play("tick", 0.04); _cal_offset = d == 0 and 0 or _cal_offset + d; _td.reveal(); _td.render(true) end
	_td.calendar:buttons(gears.table.join(
		awful.button({}, 1, function() month(0) end),
		awful.button({}, 3, function() update_weather() end),
		awful.button({}, 4, function() month(-1) end),
		awful.button({}, 5, function() month(1) end)
	))
end

-- ── cpu + memory (bar widgets) and the shared "System" hover window ──
local _cpu_usage, _cpu_temp = 0, 0
local _cpu_temp_path
for i = 0, 15 do
	if read_file("/sys/class/hwmon/hwmon" .. i .. "/name") == "k10temp" then
		_cpu_temp_path = "/sys/class/hwmon/hwmon" .. i .. "/temp1_input"
		break
	end
end
local _cpu_model = (function()
	local f = io.open("/proc/cpuinfo")
	if not f then return "CPU" end
	for line in f:lines() do
		local m = line:match("^model name%s*:%s*(.+)")
		if m then f:close(); return (m:gsub("%s+%S+%-Core Processor", ""):gsub("%s+$", "")) end
	end
	f:close()
	return "CPU"
end)()
local _cpu_cores = 0
for line in io.lines("/proc/cpuinfo") do
	if line:match("^processor") then _cpu_cores = _cpu_cores + 1 end
end

local _cputb = textbox()
function TW.cpu_draw(sweep)
	local u, tp = TW.int(TW.cpu_u), TW.int(TW.cpu_t)
	local lc = load_color(u)
	_cputb:set_markup(
		ic(IC.cpu, lc) .. " " .. bar(u, lc, nil, nil, sweep) .. " "
		.. fg(TW.col(lc, TW.cpu_u), dimz(string.format("%03d%%", math.min(100, u)))) .. " "
		.. fg(TW.col(chip_temp_color(tp), TW.cpu_t), dimz(string.format("%03d°", math.min(999, tp))))
	)
end
do local d = function() TW.cpu_draw() end; TW.cpu_u, TW.cpu_t = TW.new(d), TW.new(d) end
-- until the first reading: the same shape, dimmed (no blank gap on the bar after a reload)
_cputb:set_markup(ic(IC.cpu, C.faint) .. " " .. bar(0, C.muted) .. " " .. fg(C.faint, "---% ---°"))
-- every 1.5–4 s (random) a faint dim cell sweeps once across the CPU bar, left to right
;(function()
	local STEP = 0.06
	local function sweep()
		local i = 0
		local function step()
			i = i + 1
			if i <= BAR_CELLS then
				TW.cpu_draw(i)
				gears.timer.start_new(STEP, function() step(); return false end)
			else
				TW.cpu_draw()
			end
		end
		step()
		gears.timer.start_new(1.5 + math.random() * 2.5, function() sweep(); return false end)
	end
	gears.timer.start_new(2, function() sweep(); return false end)
end)()
lain.widget.cpu({
	timeout = 0.7,
	settings = function()
		_cpu_usage = tonumber(cpu_now.usage) or 0
		if _cpu_temp_path then
			local raw = tonumber(read_file(_cpu_temp_path) or "")
			_cpu_temp = raw and math.floor(raw / 1000 + 0.5) or 0
		end
		TW.jitter(0.7)
		TW.cpu_u.set(_cpu_usage)
		TW.cpu_t.set(_cpu_temp)
	end,
})
local cpuwidget = _cputb

local _memtb = textbox()
local _mem = { perc = 0, used = 0, total = 0, swap = 0, swapf = 0 }
function TW.mem_draw()
	if not (TW.mem_p.value and TW.mem_u.value) then return end
	-- ram has its own colour (cyan) so it doesn't read as a second cpu; red only when nearly full
	local lc = TW.mem_p.value >= 90 and C.red or C.cyan
	_memtb:set_markup(
		bar(TW.mem_p.value, lc) .. " "
		.. fg(TW.col(lc, TW.mem_u), dimz(string.format("%04.1fG", math.min(99.9, TW.mem_u.value))))
	)
end
do local d = function() TW.mem_draw() end; TW.mem_p, TW.mem_u = TW.new(d), TW.new(d) end
_memtb:set_markup(bar(0, C.muted) .. " " .. fg(C.faint, "--.-G")) -- until the first reading
lain.widget.mem({
	timeout = 1.1,
	settings = function()
		_mem.perc = tonumber(mem_now.perc) or 0
		_mem.used = tonumber(mem_now.used) or 0
		_mem.total = tonumber(mem_now.total) or 0
		_mem.swap = tonumber(mem_now.swapused) or 0
		_mem.swapf = tonumber(mem_now.swapf) or 0
		TW.jitter(1.1)
		TW.mem_p.set(_mem.perc)
		TW.mem_u.set(_mem.used / 1024)
	end,
})
local memwidget = _memtb

-- details below are only collected while the System window is open
local _sys_open = false
local _gpu = nil
local _top_cpu, _top_mem = {}, {}
-- just-killed processes stay hidden for a moment, so a stale snapshot can't bring them back;
-- one that ignored SIGTERM shows up again once the grace period is over
local KILL_GRACE = 2
TW.killed_pids, TW.killed_names = {}, {} -- pid → hide-until, name → hide-until
function TW.mark_killed(pid) TW.killed_pids[pid] = now() + KILL_GRACE end
function TW.mark_killed_name(name) TW.killed_names[name] = now() + KILL_GRACE end
function TW.is_killed(pid, name)
	local t = now()
	return (TW.killed_pids[pid] or 0) > t or (name ~= nil and (TW.killed_names[name] or 0) > t)
end
-- your uid: the System window only lists processes you're allowed to kill
TW.my_uid = (function()
	local f = io.open("/proc/self/status")
	local uid = f and tonumber((f:read("*a") or ""):match("\nUid:%s+(%d+)"))
	if f then f:close() end
	return uid
end)()
-- awesome's own pid (this Lua runs inside it); it gets its own row, not a place in the lists
TW.awesome_pid = (function()
	local f = io.open("/proc/self/stat")
	local pid = f and tonumber((f:read("*l") or ""):match("^(%d+)"))
	if f then f:close() end
	return pid
end)()
-- One snapshot powers the per-app rankings and the individual process search.
TW.proc_page_size = 4096
awful.spawn.easy_async({ "getconf", "PAGESIZE" }, function(out)
	TW.proc_page_size = tonumber(out) or TW.proc_page_size
end)
function TW.proc_sample(done)
	if TW.proc_reading then
		if done then TW.proc_reading[#TW.proc_reading + 1] = done end
		return
	end
	TW.proc_reading = { done }
	-- stat lines, then "@@", then "<owner uid> /proc/<pid>" (who may signal it)
	awful.spawn.easy_async_with_shell("cat /proc/[0-9]*/stat 2>/dev/null; echo @@; stat -c '%u %n' /proc/[0-9]* 2>/dev/null", function(out)
		local callbacks = TW.proc_reading
		TW.proc_reading = nil
		local ranking = #callbacks > 0
		local t = now()
		local cur = {}
		local stats, owners = out:match("^(.-)@@\n(.*)$")
		stats, owners = stats or out, owners or ""
		local uid_of = {}
		for uid, pid in owners:gmatch("(%d+) /proc/(%d+)") do uid_of[tonumber(pid)] = tonumber(uid) end
		for line in stats:gmatch("[^\n]+") do
			local pid, comm, rest = line:match("^(%d+) %((.*)%) (.*)$")
			if pid then
				local fields = {}
				for value in rest:gmatch("%S+") do
					fields[#fields + 1] = value
					if #fields == 22 then break end
				end
				pid = tonumber(pid)
				cur[pid] = {
					pid = pid, name = comm, state = fields[1], start = fields[20], uid = uid_of[pid],
					-- only processes you can actually kill: yours, not pid 1, not a zombie, not a
					-- kernel thread (child of kthreadd), not awesome itself
					killable = uid_of[pid] == TW.my_uid and pid > 1 and fields[1] ~= "Z"
						and fields[2] ~= "2" and pid ~= 2 and pid ~= TW.awesome_pid,
					ticks = (tonumber(fields[12]) or 0) + (tonumber(fields[13]) or 0),
					rss = math.max(0, tonumber(fields[22]) or 0) * TW.proc_page_size,
				}
			end
		end
		local prev = TW.proc_prev
		local dt = prev and t - prev.t or 0
		local cpu, mem = ranking and {}, ranking and {}
		local cpu_scale = dt * math.max(1, _cpu_cores)
		for pid, proc in pairs(cur) do
			local old = prev and prev.processes[pid]
			if old and old.start == proc.start then
				proc.cpu = dt >= 0.2 and math.max(0, proc.ticks - old.ticks) / cpu_scale or old.cpu
			end
			if pid == TW.awesome_pid then TW.awesome_proc = proc
			elseif ranking and proc.killable and not TW.is_killed(pid, proc.name) then
				if proc.cpu and proc.cpu > 0 then cpu[proc.name] = (cpu[proc.name] or 0) + proc.cpu end
				if proc.rss > 0 then mem[proc.name] = (mem[proc.name] or 0) + proc.rss / 1073741824 end
			end
		end
		if not prev or dt >= 0.2 then TW.proc_prev = { t = t, processes = cur } end
		if not ranking then return end
		local function top(groups)
			local list = {}
			for name, val in pairs(groups) do list[#list + 1] = { name = name, val = val } end
			table.sort(list, function(a, b) return a.val == b.val and a.name < b.name or a.val > b.val end)
			for i = #list, 7, -1 do list[i] = nil end
			return list
		end
		local top_cpu, top_mem = dt >= 0.2 and top(cpu) or nil, top(mem)
		for _, callback in ipairs(callbacks) do gears.protected_call(callback, top_cpu, top_mem, cur) end
	end)
end
-- keep a recent snapshot around while the window is closed (every 10 s; it only has to
-- make the first open show something — the window samples every 1.5 s while open)
gears.timer({ timeout = 10, call_now = true, autostart = true, callback = function()
	if not _sys_open then TW.proc_sample(nil) end
end })
local function poll_details()
	awful.spawn.easy_async(
		"nvidia-smi --query-gpu=name,utilization.gpu,temperature.gpu,memory.used,memory.total,power.draw,fan.speed,clocks.gr --format=csv,noheader,nounits",
		function(out)
			local f = {}
			for part in (out:gsub("\n.*", "") .. ","):gmatch("%s*(.-)%s*,") do f[#f + 1] = part end
			if #f < 8 or not tonumber(f[2]) then _gpu, TW.gpu_none = nil, true; return end
			TW.gpu_none = false
			_gpu = { name = f[1]:gsub("^NVIDIA ", ""):gsub("^GeForce ", ""), util = tonumber(f[2]), temp = tonumber(f[3]) or 0,
				used = tonumber(f[4]) or 0, total = tonumber(f[5]) or 1, power = tonumber(f[6]),
				fan = tonumber(f[7]), clock = tonumber(f[8]) }
		end
	)
	TW.proc_sample(function(cpu, mem, processes)
		_top_cpu, _top_mem = cpu or _top_cpu, mem
		if TW.sys_processes then TW.sys_processes.update(processes) end
	end)
end
local _detail_timer = gears.timer({ timeout = 1.5, callback = poll_details })
-- one early read (after the /proc baseline exists) so the first open isn't empty
gears.timer.start_new(6, function() poll_details(); return false end)

-- where a sweep is at right now: one pass of 0.9 s every 2.6 s, shifted by `offset` seconds
function TW.sweep_pos(cells, offset)
	local t = (now() + (offset or 0)) % 2.6
	if t > 0.9 then return nil end
	return math.floor(t / 0.9 * cells) + 1
end
TW.sys = {
	user = os.getenv("USER") or "?",
	host = (read_file("/proc/sys/kernel/hostname") or "?"):gsub("%s+$", ""),
	kernel = (read_file("/proc/sys/kernel/osrelease") or "?"):gsub("%s+$", ""),
	os = (function()
		local f = io.open("/etc/os-release")
		local txt = f and f:read("*a") or ""
		if f then f:close() end
		return txt:match('PRETTY_NAME="?([^"\n]+)') or "Linux"
	end)(),
}
local function sys_markup()
	local lc = load_color(_cpu_usage)
	local l1, l5, l15 = (read_file("/proc/loadavg") or ""):match("^(%S+)%s+(%S+)%s+(%S+)")
	local mlc = load_color(_mem.perc)
	local swap_total = _mem.swap + _mem.swapf
	local swap_perc = swap_total > 0 and math.floor(_mem.swap / swap_total * 100 + 0.5) or 0
	local L = {
		tip_title(ic(IC.cpu, lc), "System", fg(C.muted, esc(_uptime ~= "" and ("up " .. _uptime) or ""))),
		tip_rule(),
		tip_row("host", fg(C.accent, esc(TW.sys.user)) .. fg(C.muted, "@") .. fg(C.bright, esc(TW.sys.host))),
		tip_row("os", fg(C.text, esc(TW.sys.os)) .. fg(C.muted, " · " .. esc(TW.sys.kernel))),
		tip_rule(),
		tip_row("cpu", bar(_cpu_usage, lc, 16, nil, TW.sweep_pos(16, 0)) .. " " .. fg(lc, string.format("%3d%%", _cpu_usage))
			.. "  " .. fg(chip_temp_color(_cpu_temp), _cpu_temp .. "°C")),
		tip_row("", fg(C.text, esc(_cpu_model)) .. fg(C.muted, " · " .. _cpu_cores .. " threads")),
		tip_row("", fg(C.muted, "load ") .. fg(C.text, (l1 or "?") .. "  " .. (l5 or "?") .. "  " .. (l15 or "?"))),
		tip_rule(),
	}
	if _gpu then
		local gc = load_color(_gpu.util)
		local vp = _gpu.used / _gpu.total * 100
		local extra = {}
		if _gpu.clock then extra[#extra + 1] = _gpu.clock .. " MHz" end
		if _gpu.fan then extra[#extra + 1] = "fan " .. _gpu.fan .. "%" end
		if _gpu.power then extra[#extra + 1] = string.format("%.0f W", _gpu.power) end
		L[#L + 1] = tip_row("gpu", bar(_gpu.util, gc, 16, nil, TW.sweep_pos(16, 1.3)) .. " " .. fg(gc, string.format("%3d%%", _gpu.util))
			.. "  " .. fg(chip_temp_color(_gpu.temp), _gpu.temp .. "°C"))
		L[#L + 1] = tip_row("", fg(C.text, esc(_gpu.name)) .. fg(C.muted, " · " .. table.concat(extra, " · ")))
		L[#L + 1] = tip_row("vram", bar(vp, load_color(vp), 16) .. " " .. fg(load_color(vp),
			string.format("%.1f", _gpu.used / 1024)) .. fg(C.muted, string.format(" / %.1f GB", _gpu.total / 1024)))
	elseif TW.gpu_none then -- nvidia-smi answered with nothing: say so, once, instead of shimmering forever
		L[#L + 1] = tip_row("gpu", fg(C.muted, "no gpu readings") .. fg(C.faint, " · nvidia-smi unavailable"))
	else -- not read yet: hold the same three rows so the window doesn't grow when it lands
		local dim = lerp_hex(C.muted, "#000000", 0.35)
		L[#L + 1] = tip_row("gpu", fg("#232936", "[") .. TW.shimmer(16, 0) .. fg("#232936", "]") .. " " .. fg(C.faint, "---%  --°C"))
		L[#L + 1] = tip_row("", TW.shimmer(28, 6))
		L[#L + 1] = tip_row("vram", fg("#232936", "[") .. TW.shimmer(16, 12) .. fg("#232936", "]") .. " " .. fg(C.faint, "-.-") .. fg(dim, " / -.- GB"))
	end
	L[#L + 1] = tip_rule()
	L[#L + 1] = tip_row("ram", bar(_mem.perc, mlc, 16) .. " " .. fg(mlc, string.format("%3d%%", _mem.perc))
		.. "  " .. fg(C.text, string.format("%.1f", _mem.used / 1024)) .. fg(C.muted, string.format(" / %.1f GB", _mem.total / 1024)))
	L[#L + 1] = tip_row("swap", bar(swap_perc, load_color(swap_perc), 16) .. " " .. fg(load_color(swap_perc),
		string.format("%3d%%", swap_perc)) .. "  " .. fg(C.text, string.format("%.1f GB", _mem.swap / 1024)))
	L[#L + 1] = tip_rule()
	return tip(L)
end
-- cpu and memory live in one box with a single hover target, so moving between them never
-- closes and reopens the System window somewhere else
local syswidget = wibox.widget({
	cpuwidget,
	{ { markup = fg(C.faint, "│"), font = FONT, valign = "center", widget = wibox.widget.textbox },
		left = 3, right = 3, widget = wibox.container.margin },
	memwidget,
	layout = wibox.layout.fixed.horizontal,
})
do
	local details, heading = textbox(), textbox()
	-- ── top cpu / top memory: one cell per entry. Hovering swaps the usage figure for a
	-- red "kill"; click once to arm ("sure?"), again within 3 s to SIGTERM every process
	-- of that name owned by you. The CPU column is 16 name + 7 value cells, memory 16 + 6.
	local CU = require("configuration.color_util")
	local process_row = require("configuration.process_row")
	local PROTECTED = { awesome = true, Xorg = true, X = true, systemd = true }
	local ranks = wibox.layout.fixed.vertical()
	local rank_cells = {}
	local function render_cell(cell)
		local is_cpu = cell.kind == "cpu"
		local list = {}
		for _, x in ipairs(is_cpu and _top_cpu or _top_mem) do
			-- a just-killed name only stays while its own cell plays the effect
			if not TW.is_killed(nil, x.name) or (cell.dying and cell.dying.name == x.name) then list[#list + 1] = x end
		end
		local e = list[cell.k]
		cell.entry = e
		local k = cell.k
		if not e then
			-- nothing sampled yet: shimmer; otherwise (fewer entries than rows) quiet dots
			if #list == 0 then
				cell.tb:set_markup(TW.shimmer(is_cpu and 23 or 22, k * 3 + (is_cpu and 0 or 5)))
			else
				cell.tb:set_markup(fg(C.faint, pad("·", 16) .. (is_cpu and "      ·" or "     ·")))
			end
			cell.bgw.bg = nil
			return
		end
		local value
		local killable = cell.hover and not PROTECTED[e.name] and not cell.dying
		local p = cell.dying and cell.dying.name == e.name and process_row.progress({ kind = "die", t0 = cell.dying.t0 })
		local name = fg((killable or p) and CU.KILL or C.text, (p and "<s>" or "") .. esc(pad(e.name:sub(1, 15), 16)) .. (p and "</s>" or ""))
		if p then
			-- just killed: red flash that fades out, like a dying process row
			cell.tb:set_markup(name .. fg(CU.KILL, "<b>" .. (is_cpu and "      ✕" or "     ✕") .. "</b>"))
			cell.bgw.bg = lerp_hex(C.bg, CU.KILL, 0.55 * (1 - p))
			cell.tb.opacity = 1 - p * p
			return
		end
		cell.tb.opacity = 1
		if killable then
			local armed = cell.armed == e.name and now() < (cell.armed_until or 0)
			value = fg(CU.KILL, "<b>" .. (is_cpu and (armed and "  sure?" or "   kill") or (armed and " sure?" or "  kill")) .. "</b>")
		elseif is_cpu then
			value = fg(load_color(e.val * 2), string.format("%6.1f%%", e.val))
		else
			value = fg(load_color(e.val / math.max(0.1, _mem.total / 1024) * 300), string.format("%5.2fG", e.val))
		end
		cell.tb:set_markup(name .. value)
		cell.bgw.bg = killable and lerp_hex(C.bg, CU.KILL, 0.12) or nil
	end
	local function render_ranks() for _, cell in ipairs(rank_cells) do render_cell(cell) end end
	local tick = process_row.ticker(render_ranks, function()
		for _, cell in ipairs(rank_cells) do if cell.dying then return true end end
		return false
	end)
	local function make_cell(kind, k)
		local cell = { kind = kind, k = k, tb = textbox() }
		cell.bgw = hover_fx(wibox.container.background(cell.tb), CU.KILL)
		cell.bgw:connect_signal("mouse::enter", function() cell.hover = true; render_cell(cell) end)
		cell.bgw:connect_signal("mouse::leave", function() cell.hover, cell.armed = false, nil; render_cell(cell) end)
		cell.bgw:buttons(awful.button({}, 1, function()
			local e = cell.entry
			if not e or PROTECTED[e.name] then return end
			if cell.armed == e.name and now() < (cell.armed_until or 0) then
				cell.armed = nil
				TW.snd.play("kill")
				awful.spawn({ "pkill", "-TERM", "-x", "-U", TW.sys.user, "--", e.name }, false)
				TW.mark_killed_name(e.name)
				cell.dying = { name = e.name, t0 = process_row.now() }
				tick()
				-- refresh the lists once the effect has played
				gears.timer.start_new(process_row.FX.die.dur, function()
					cell.dying = nil
					poll_details()
					render_cell(cell)
					return false
				end)
			else
				cell.armed, cell.armed_until = e.name, now() + 3
				TW.snd.play("click")
				gears.timer.start_new(3.05, function() render_cell(cell); return false end)
			end
			render_cell(cell)
		end))
		rank_cells[#rank_cells + 1] = cell
		return cell.bgw
	end
	for k = 1, 6 do -- (6 lines: as tall as a page of search results, so swapping leaves no gap)
		local gap = textbox()
		gap:set_markup("   ")
		ranks:add(wibox.layout.fixed.horizontal(make_cell("cpu", k), gap, make_cell("mem", k)))
	end
	heading:set_markup(fg(C.accent, pad("top cpu", 26) .. "top memory"))
	local processes = require("configuration.system_processes")({
		C = C, fg = fg, esc = esc, textbox = textbox, hover_fx = hover_fx, lerp_hex = lerp_hex,
		mark_killed = TW.mark_killed, is_killed = TW.is_killed, resample = function() poll_details() end,
	})
	-- heading gets the same 1px/2px vertical margin as the find button so they share a baseline
	-- searching swaps the heading for the query and the rankings for the results, in place:
	-- both pairs share one spot sized to the bigger of the two, so the window never moves
	local head_swap = TW.swap({ wibox.container.margin(heading, 0, 0, 1, 2), wibox.container.margin(processes.title, 0, 0, 1, 2) })
	local body_swap = TW.swap({ ranks, processes.widget })
	processes.on_mode = function(active)
		head_swap:show(active and 2 or 1)
		body_swap:show(active and 2 or 1)
	end
	local header = wibox.layout.align.horizontal(head_swap, nil, processes.find)
	header.expand = "inside"
	-- ── awesome itself: its own row, kept out of every other list ──
	local wm_head = textbox()
	wm_head:set_markup(fg(C.accent, "window manager"))
	local wm_ver = textbox()
	wm_ver:set_markup(fg(C.muted, esc((awesome.version or ""):match("^(v?[%d%.]+)") or "")))
	local wm_row = process_row({ C = C, fg = fg, lerp_hex = lerp_hex }, textbox)
	local function render_wm()
		local p = TW.awesome_proc
		wm_row.paint(true, "awesome" .. (TW.awesome_pid and fg(C.grey, " #" .. TW.awesome_pid) or ""),
			p and p.cpu, p and p.rss, fg(C.accent, "  wm "))
		if not p then -- not sampled yet: shimmer instead of "not up"
			wm_row.cpu:set_markup(TW.shimmer(6, 0))
			wm_row.ram:set_markup(TW.shimmer(5, 4))
		end
	end
	render_wm()
	-- flips: mute UI sound effects / mute notifications (on = muted, knob left, red)
	local function make_flip(label, is_on, on_click)
		local tb_f = textbox()
		local st = { k = is_on() and 1 or 0 }
		-- k: 0 = on (knob right), 1 = muted (knob left, red); three-way flips also stop at
		-- 0.5 (knob in the middle, orange)
		local function paint()
			local k = st.k
			local col = k <= 0.5 and lerp_hex(C.muted, C.peach, k * 2) or lerp_hex(C.peach, CU.KILL, (k - 0.5) * 2)
			local knob = k >= 0.75 and CU.KILL or k >= 0.25 and C.peach or C.bright
			local cells = {}
			local pos = 2 - math.floor(k * 2 + 0.5) -- muted: knob on the left
			for i = 0, 3 do
				cells[#cells + 1] = (i == pos or i == pos + 1) and fg(knob, "█")
					or fg(lerp_hex("#2a3140", col, 0.35), "░")
			end
			tb_f:set_markup(fg(k >= 0.25 and knob or C.muted, label .. " ") .. fg(CU.RULE, "[")
				.. table.concat(cells) .. fg(CU.RULE, "]"))
		end
		paint()
		local box = interactive(tb_f, 3)
		box:buttons(awful.button({}, 1, on_click))
		return box, function(on)
			local to = on == true and 1 or (on == false or on == nil) and 0 or on
			animate(st, st.k, to, 0.18, function(v) st.k = v; paint() end)
		end
	end
	-- notifs: three ways — all (right) · priority only (middle, orange) · do not disturb (left, red)
	local notif_flip, notif_slide = make_flip("notifs",
		function() local nm = package.loaded["configuration.notifications"]; return nm and nm.dnd end,
		function() require("configuration.notifications").cycle() end)
	gears.timer.delayed_call(function() -- (notifications loads after this module)
		local nm = package.loaded["configuration.notifications"]
		if nm and nm.listeners then
			table.insert(nm.listeners, notif_slide)
			notif_slide(nm.LEVEL and nm.LEVEL[nm.mode] or nm.dnd)
		end
	end)
	local sfx_flip
	do
		local slide
		sfx_flip, slide = make_flip("sfx", function() return not TW.snd.enabled end, function() TW.snd.toggle() end)
		table.insert(TW.snd.listeners, function(on) slide(not on) end)
	end
	local wm_block = wibox.layout.fixed.vertical(
		wibox.layout.align.horizontal(wibox.widget({ wm_head, wm_ver, spacing = 6, layout = wibox.layout.fixed.horizontal }), nil,
			wibox.widget({ sfx_flip, notif_flip, spacing = 6, layout = wibox.layout.fixed.horizontal })), wm_row.wrap, hline())
	-- ── the last minute: cpu and ram as two small column graphs along the bottom ──
	--   cpu  avg 14% · peak 48%          ram  57% · 4.4 G
	--   ▁▁▂▂▃▅▃▂▁▁▁▂▂▁ …                 ▆▆▆▆▆▆▆▆▆▆▆▆ …
	local HN = 60
	local hist = { cpu = {}, ram = {} }
	local function graph(series, colour_of)
		local g = wibox.widget.base.make_widget(nil, nil, { enable_properties = true })
		function g:fit() return 1, 22 end -- (takes the width it is laid out in, never asks for more)
		function g:draw(_, cr, width, height)
			local data = hist[series]
			local cw = width / HN
			cr:set_source(gears.color(CU.RULE))
			cr:rectangle(0, height - 1, width, 1); cr:fill()
			for k = 1, HN do -- newest on the right; older columns fade back
				local v = data[#data - HN + k]
				if v then
					local h = math.max(1, math.floor(v / 100 * (height - 2) + 0.5))
					local r, gg, b = gears.color.parse_color(colour_of(v))
					cr:set_source_rgba(r, gg, b, 0.35 + 0.65 * (k / HN) ^ 1.5)
					cr:rectangle(math.floor((k - 1) * cw), height - 1 - h, math.max(1, math.ceil(cw) - 1), h)
					cr:fill()
				end
			end
		end
		return g
	end
	local cpu_g, ram_g = graph("cpu", load_color), graph("ram", function(v) return v >= 90 and C.red or C.cyan end)
	local cpu_l, ram_l = textbox(), textbox()
	local function render_hist()
		local c = hist.cpu
		local sum, peak = 0, 0
		for _, v in ipairs(c) do sum, peak = sum + v, math.max(peak, v) end
		local avg = #c > 0 and sum / #c or 0
		cpu_l:set_markup(fg(C.accent, "cpu ") .. fg(C.muted, "avg ") .. fg(load_color(avg), string.format("%d%%", math.floor(avg + 0.5)))
			.. fg(C.empty, " · ") .. fg(C.muted, "peak ") .. fg(load_color(peak), string.format("%d%%", math.floor(peak + 0.5))))
		ram_l:set_markup(fg(C.accent, "ram ") .. fg(C.cyan, string.format("%d%%", math.floor((_mem.perc or 0) + 0.5)))
			.. fg(C.empty, " · ") .. fg(C.text, string.format("%.1f", (_mem.used or 0) / 1024)) .. fg(C.muted, " G"))
		cpu_g:emit_signal("widget::redraw_needed"); ram_g:emit_signal("widget::redraw_needed")
	end
	gears.timer({ timeout = 1, autostart = true, callback = function()
		table.insert(hist.cpu, _cpu_usage or 0); table.insert(hist.ram, _mem.perc or 0)
		if #hist.cpu > HN then table.remove(hist.cpu, 1); table.remove(hist.ram, 1) end
		if _sys_open then render_hist() end
	end })
	local history = wibox.widget({
		{ cpu_l, { cpu_g, top = 3, widget = wibox.container.margin }, layout = wibox.layout.fixed.vertical },
		{ ram_l, { ram_g, top = 3, widget = wibox.container.margin }, layout = wibox.layout.fixed.vertical },
		spacing = 14, layout = wibox.layout.flex.horizontal,
	})
	local pop = new_popup(wibox.layout.fixed.vertical(details, wm_block, header, body_swap,
		wibox.container.margin(hline(), 0, 0, 2, 4), history))
	TW.sys_processes = processes
	attach_popup({ syswidget }, pop, {
		interval = 0.08,
		on_show = function() _sys_open = true; poll_details(); _detail_timer:again() end,
		on_hide = function()
			_sys_open = false
			_detail_timer:stop()
			processes.close()
		end,
		refresh = function()
			details:set_markup(sys_markup())
			render_hist()
			render_wm()
			render_ranks()
		end,
	})
	processes.popup = pop
end

-- ── disk: system drive on the bar, everything storage-related in its hover window ──
--   bar     icon [██░░░░] 36%   (system drive, re-read every minute)
--   window  drives (each as a bar) · packages per manager (count, size, share of the
--           system drive) · app launchers · the usual space hogs in your home
-- the window's data comes from scripts/disk_scan.sh (a few seconds of du, run at idle
-- priority): once after startup, then again on open if it's more than 10 minutes old
TW.DISK_CACHE = gears.filesystem.get_cache_dir() .. "disk_scan.last"
-- disk_scan.sh's records → { drives, pkgs, home, apps }; feed(line) one at a time, then finish()
function TW.disk_parse()
	local d = { drives = {}, pkgs = {}, home = {}, apps = 0 }
	function d.feed(line)
		local f = {}
		for part in (line .. "|"):gmatch("(.-)|") do f[#f + 1] = part end
		if f[1] == "drive" then
			d.drives[#d.drives + 1] = { source = f[2], fstype = f[3], size = tonumber(f[4]) or 0, used = tonumber(f[5]) or 0, target = f[6] or "?" }
		elseif f[1] == "pkg" then d.pkgs[#d.pkgs + 1] = { name = f[2], count = tonumber(f[3]) or 0, bytes = tonumber(f[4]) or 0 }
		elseif f[1] == "apps" then d.apps = tonumber(f[2]) or 0
		elseif f[1] == "home" then d.home[#d.home + 1] = { label = f[2], bytes = tonumber(f[3]) or 0 } end
		return f
	end
	function d.finish()
		table.sort(d.pkgs, function(a, b) return a.bytes > b.bytes end)
		return { drives = d.drives, pkgs = d.pkgs, home = d.home, apps = d.apps }
	end
	return d
end
local diskwidget = (function()
	local IC_DISK = "\u{f024b}" -- folder
	local DISK_BLUE = "#7aa8ff"
	local SCAN = gears.filesystem.get_configuration_dir() .. "scripts/disk_scan.sh"
	local STALE = 600
	local tbw = textbox()
	local root = { p = nil, used = 0, size = 0 }
	local data, scanned_at, scanning = nil, 0, false
	local pop -- set below

	local function disk_col(p) -- calmer than load_color: a disk at 50% is fine
		return p >= 95 and C.red or p >= 85 and C.peach or p >= 70 and C.yellow or C.green
	end
	local function human(b)
		b = tonumber(b) or 0
		local units = { "B", "K", "M", "G", "T" }
		local i = 1
		while b >= 1000 and i < #units do b, i = b / 1024, i + 1 end
		return (b >= 100 or i == 1) and string.format("%.0f%s", b, units[i]) or string.format("%.1f%s", b, units[i])
	end

	-- bar widget
	-- bar: just the folder icon, blue; peach / red only when the system drive is nearly full.
	-- A dim placeholder shows straight away on reload, until the first reading lands.
	local function icon_col() return not root.p and C.faint or root.p >= 95 and C.red or root.p >= 85 and C.peach or DISK_BLUE end
	local function draw() tbw:set_markup(ic(IC_DISK, icon_col())) end
	-- the folder glyph draws wider than Pango reports (ink 13px vs logical 9px), which clipped it;
	-- size the box to the drawn width instead of adding a space (which left a gap)
	do
		local probe = wibox.widget.textbox()
		probe:set_markup(ic(IC_DISK, C.text))
		probe:get_preferred_size(screen.primary)
		local ink = probe._private.layout and probe._private.layout:get_pixel_extents()
		if ink and ink.width > 0 then tbw.forced_width = ink.x + ink.width + 1 end
	end
	draw()
	local function read_root()
		awful.spawn.easy_async({ "df", "-B1", "--output=size,used", "/" }, function(out)
			local size, used = out:match("\n%s*(%d+)%s+(%d+)")
			if size then
				root.size, root.used = tonumber(size), tonumber(used)
				root.p = math.floor(root.used / math.max(1, root.size) * 100 + 0.5)
			end
			draw()
		end)
	end
	gears.timer({ timeout = 60, call_now = true, autostart = true, callback = read_root })

	-- window
	local function label_for(target)
		if target == "/" then return "system" end
		if target == "/boot/efi" or target == "/boot" then return "boot" end
		return target:match("([^/]+)$") or target
	end
	local PKG_COL = { apt = C.peach, flatpak = C.cyan, snap = C.yellow, brew = C.yellow, pip = C.green, npm = C.green, cargo = C.red }
	-- ── compact layout, System-window style: one line per item ──
	--   name   [bar]  %  size …      names longer than NAME_W are cut ("flatp…") and
	--                                scroll through their cell while hovered
	local NAME_W, CW = 6, 38 -- label cells, card width in cells
	local probe = wibox.widget({ font = FONT, text = string.rep("x", 20), widget = wibox.widget.textbox })
	local pw_, LHc = probe:get_preferred_size(screen.primary)
	local CHW = pw_ / 20
	-- every line exactly one text line tall (block glyphs fall back to a taller font, which
	-- made the scan skeleton and the results disagree by a line)
	local function cells_tb()
		return wibox.widget({ font = FONT, valign = "center", ellipsize = "none", wrap = "char", forced_height = LHc, widget = wibox.widget.textbox })
	end
	-- a label cell: static (cut with …) at rest, a slow marquee while the pointer is on it
	local function name_cell(name, col)
		local tb = cells_tb()
		tb.forced_width = math.ceil(NAME_W * CHW)
		local cs = chars(name)
		local function static()
			local txt = #cs > NAME_W and (table.concat(cs, "", 1, NAME_W - 1) .. "…") or (name .. string.rep(" ", NAME_W - #cs))
			tb:set_markup(fg(col, esc(txt)))
		end
		static()
		if #cs <= NAME_W then return tb end
		local loop = chars(name .. "   ")
		local offset = 0
		local timer = gears.timer({ timeout = 0.16, callback = function()
			offset = offset + 1
			local o = {}
			for k = 1, NAME_W do o[k] = loop[(offset + k - 1) % #loop + 1] end
			tb:set_markup(fg(lerp_hex(col, C.bright, 0.35), esc(table.concat(o))))
		end })
		local w = wibox.container.background(tb)
		w:connect_signal("mouse::enter", function() offset = 0; timer:again() end)
		w:connect_signal("mouse::leave", function() timer:stop(); static() end)
		return w
	end
	local function row(name, col, value_tb)
		return wibox.widget({ name_cell(name, col), value_tb, spacing = math.ceil(CHW), layout = wibox.layout.fixed.horizontal })
	end
	local function rule_tb() local t = cells_tb(); t:set_markup(fg("#3a4252", string.rep("─", CW))); return t end
	local title_tb, total_tb = cells_tb(), cells_tb()
	TW.title_fx(title_tb)
	local drives_l = wibox.layout.fixed.vertical()
	local pkgs_l = wibox.layout.fixed.vertical()
	local home_l = wibox.layout.fixed.vertical()
	-- title row: 󰉋 Disk · 3 drives ──────── 4m [↻ refresh]  (both button faces the same width)
	local age_tb, refresh_tb = cells_tb(), cells_tb()
	age_tb.align, refresh_tb.align = "right", "center"
	age_tb.forced_width, refresh_tb.forced_width = math.ceil(5 * CHW), math.ceil(12 * CHW)
	local refresh_btn = interactive(refresh_tb, 0)
	local head_row = wibox.widget({
		title_tb, wibox.container.margin(hline(), math.ceil(CHW), 0, 0, 0),
		{ age_tb, refresh_btn, spacing = 4, layout = wibox.layout.fixed.horizontal },
		expand = "inside", layout = wibox.layout.align.horizontal,
	})
	local body = wibox.widget({
		head_row, rule_tb(), drives_l, rule_tb(), pkgs_l, total_tb, rule_tb(), home_l,
		layout = wibox.layout.fixed.vertical,
	})
	local built_for -- the scan the rows were built from (rebuilt only when new data lands)
	local value_rows = {} -- { tb, fn } re-rendered every refresh
	local function build()
		built_for = data
		value_rows = {}
		drives_l:reset(); pkgs_l:reset(); home_l:reset()
		local function add(layout, name, col, fn)
			local v = cells_tb()
			value_rows[#value_rows + 1] = { tb = v, fn = fn }
			layout:add(row(name, col, v))
		end
		for _, d in ipairs(data.drives) do
			add(drives_l, label_for(d.target), C.muted, function()
				local p = math.floor(d.used / math.max(1, d.size) * 100 + 0.5)
				local col = disk_col(p)
				return bar(p, col, 10) .. " " .. fg(col, string.format("%3d%%", p)) .. " "
					.. fg(C.text, human(d.used)) .. fg(C.muted, "/" .. human(d.size))
			end)
		end
		local max_b = 1
		for _, k in ipairs(data.pkgs) do max_b = math.max(max_b, k.bytes) end
		for _, k in ipairs(data.pkgs) do
			local col = PKG_COL[k.name] or C.lavender
			add(pkgs_l, k.name, C.muted, function()
				return bar(k.bytes / max_b * 100, col, 8) .. " " .. fg(col, string.format("%5s", human(k.bytes)))
					.. " " .. fg(C.text, string.format("%4d", k.count)) .. fg(C.muted, " pkg")
			end)
		end
		local max_h = 1
		for _, hh in ipairs(data.home) do max_h = math.max(max_h, hh.bytes) end
		for _, hh in ipairs(data.home) do
			add(home_l, hh.label, C.muted, function()
				return bar(hh.bytes / max_h * 100, C.lavender, 8) .. " " .. fg(C.lavender, string.format("%5s", human(hh.bytes)))
			end)
		end
	end
	local function render()
		local n_drives = data and #data.drives or 0
		local spin = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }
		title_tb:set_markup(tip_title(ic(IC_DISK, icon_col()), "Disk", fg(C.muted, n_drives > 0 and (n_drives .. " drives") or "")))
		local age = os.time() - scanned_at
		age_tb:set_markup(fg(C.empty, scanned_at <= 0 and "" or age < 60 and "now" or age < 3600 and (age // 60 .. "m")
			or age < 86400 and (age // 3600 .. "h") or (age // 86400 .. "d")))
		refresh_tb:set_markup(fg(C.lavender, scanning and ("[" .. spin[math.floor(now() * 12) % 10 + 1] .. " scanning]") or "[↻ refresh]"))
		-- no results yet, or a scan running: the skeleton / scan log stands in for every
		-- section, exactly as many lines tall as the results it replaces
		for _, w in ipairs(body.children) do w.visible = true end
		local real = data ~= nil and not scanning
		for k, w in ipairs(body.children) do if k > 3 then w.visible = real end end
		body.children[3].visible = not real -- the skeleton sits at index 3
		if not real then return end
		if built_for ~= data then build() end
		for _, r in ipairs(value_rows) do r.tb:set_markup(r.fn()) end
		local total_n, total_b = 0, 0
		for _, k in ipairs(data.pkgs) do total_n, total_b = total_n + k.count, total_b + k.bytes end
		total_tb:set_markup(fg(C.muted, pad("total", NAME_W)) .. " " .. fg(C.bright, "<b>" .. human(total_b) .. "</b>")
			.. fg(C.muted, " · ") .. fg(C.text, tostring(total_n)) .. fg(C.muted, " pkg · ") .. fg(C.text, tostring(data.apps)) .. fg(C.muted, " apps"))
	end
	-- ── scanning: the script's lines stream in as each item is measured, so the window shows
	-- a live scan log (✓ per finished item, a spinner on the one being sized) over a
	-- shimmering skeleton of the rows to come ──
	local ORDER = { "drives", "apt", "flatpak", "snap", "brew", "pip", "npm", "cargo", "apps", "home" }
	local SPIN = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }
	local scan_log, scan_step = {}, "drives"
	local function next_step(after)
		for k, v in ipairs(ORDER) do if v == after then return ORDER[k + 1] or "home" end end
		return after
	end
	function TW.disk_stage() return scan_step end
	local skel_tb = cells_tb()
	body:insert(3, skel_tb) -- under the title rule
	local function shimmer(n, offset)
		local band = (now() * 14 + (offset or 0)) % (n + 16) - 8
		local o = {}
		for k = 1, n do
			local dd = math.abs(k - band)
			o[k] = fg(dd < 1.5 and "#4a5468" or dd < 3 and "#343c4c" or "#232936", "░")
		end
		return table.concat(o)
	end
	local function render_skeleton()
		local SKEL_ROWS = data and (#data.drives + #data.pkgs + #data.home + 3) or 12
		skel_tb.forced_height = SKEL_ROWS * LHc
		local L = {}
		local first = math.max(1, #scan_log - (SKEL_ROWS - 2))
		for k = first, #scan_log do L[#L + 1] = scan_log[k] end
		local spin = SPIN[math.floor(now() * 12) % #SPIN + 1]
		L[#L + 1] = fg(C.accent, "▸ ") .. fg(C.text, (scan_step == "drives" and "reading " or scan_step == "apps" and "counting " or "sizing ") .. scan_step)
			.. " " .. fg(C.accent, spin)
		-- placeholder rows for what's still to come
		local k = 0
		while #L < SKEL_ROWS do
			k = k + 1
			L[#L + 1] = shimmer(NAME_W, k * 3) .. " " .. fg("#232936", "[") .. shimmer(10, k * 3 - 4) .. fg("#232936", "]") .. " " .. shimmer(CW - NAME_W - 14, k * 3 - 8)
		end
		skel_tb:set_markup(table.concat(L, "\n"))
	end
	-- one line in the log for each record as it arrives
	local function log_line(f)
		local ok = fg(C.green, "✓ ")
		if f[1] == "drive" then
			local size, used = tonumber(f[4]) or 0, tonumber(f[5]) or 0
			local p = math.floor(used / math.max(1, size) * 100 + 0.5)
			return ok .. fg(C.muted, pad("drive", 8)) .. fg(C.text, pad(label_for(f[6] or "?"), 8)) .. fg(disk_col(p), string.format("%3d%%", p))
				.. fg(C.muted, "  " .. human(size))
		elseif f[1] == "pkg" then
			return ok .. fg(C.muted, pad(f[2], 8)) .. fg(C.text, string.format("%5s", f[3])) .. fg(C.muted, " pkg  ")
				.. fg(PKG_COL[f[2]] or C.lavender, human(f[4]))
		elseif f[1] == "apps" then
			return ok .. fg(C.muted, pad("apps", 8)) .. fg(C.text, string.format("%5s", f[2])) .. fg(C.muted, " launchers")
		elseif f[1] == "home" then
			return ok .. fg(C.muted, pad(f[2], 8)) .. fg(C.lavender, human(f[3]))
		end
	end
	local anim
	anim = gears.timer({ timeout = 1 / 12, callback = function()
		if not (pop and pop.visible) or (data and not scanning) then
			render()
			anim:stop() -- nothing left to animate
			return
		end
		if scanning or not data then render_skeleton() end
		render()
	end })
	local function scan()
		if scanning then return end
		scanning, scan_log, scan_step = true, {}, "drives"
		if pop and pop.visible then render_skeleton(); anim:again(); render(); pop._lock:reveal() end
		local d, raw = TW.disk_parse(), {}
		awful.spawn.with_line_callback({ "/usr/bin/nice", "-n", "19", "/usr/bin/ionice", "-c3", "/bin/sh", SCAN }, {
			stdout = function(line)
				raw[#raw + 1] = line
				local f = d.feed(line)
				if f[1] == "drive" then scan_step = "apt"
				elseif f[1] == "pkg" then scan_step = next_step(f[2])
				elseif f[1] == "apps" then scan_step = "home" end
				local l = log_line(f)
				if l then scan_log[#scan_log + 1] = l end
			end,
			exit = function()
				scanning = false
				data, scanned_at = d.finish(), os.time()
				local fh = io.open(TW.DISK_CACHE, "w") -- the last results, shown straight away next session
				if fh then fh:write(table.concat(raw, "\n"), "\n"); fh:close() end
				if pop and pop.visible then render(); pop._lock:reveal() end
			end,
		})
	end
	-- the last scan from a previous session, so the card opens with real numbers at once
	do
		local fh = io.open(TW.DISK_CACHE)
		if fh then
			local d = TW.disk_parse()
			for l in fh:lines() do d.feed(l) end
			fh:close()
			local st = require("lgi").Gio.File.new_for_path(TW.DISK_CACHE):query_info("time::modified", 0, nil)
			data = d.finish()
			scanned_at = st and st:get_attribute_uint64("time::modified") or os.time()
			if #data.drives == 0 then data, scanned_at = nil, 0 end
		end
	end
	refresh_btn:buttons(awful.button({}, 1, function() TW.snd.play("click_soft", 0.05); scan() end))
	gears.timer.start_new(20, function() scan(); return false end) -- first scan once startup has settled

	pop = new_popup(body)
	TW.disk_pop, TW.disk_button, TW.disk_scan = pop, tbw, scan -- (testing)
	attach_popup({ tbw }, pop, {
		click_only = true, -- opens and closes by clicking the icon, never on hover
		on_show = function()
			read_root()
			if os.time() - scanned_at > STALE then scan() end
			if scanning or not data then anim:again() end
		end,
		on_hide = function() anim:stop() end,
		refresh = render,
	})
	pop:buttons(awful.button({}, 1, function() scan() end)) -- click the window to rescan now
	tbw:buttons(awful.button({}, 1, function()
		if pop.visible then pop._close() else pop._show(tbw) end
	end))
	return tbw
end)()

-- ── network: circle arrows light up when traffic flows ───────
local function speed(kb)
	kb = tonumber(kb) or 0
	local units, i = { "K", "M", "G" }, 1
	while kb >= 99.95 and i < #units do
		kb, i = kb / 1024, i + 1
	end
	return dimz(string.format("%04.1f%s", math.min(99.9, kb), units[i]))
end
local function speed_plain(kb)
	kb = tonumber(kb) or 0
	local units, i = { "KB/s", "MB/s", "GB/s" }, 1
	while kb >= 1000 and i < #units do kb, i = kb / 1024, i + 1 end
	return string.format("%.1f %s", kb, units[i])
end
local _nettb = textbox()
local _net = { ssid = "", signal = 0, ip = "", iface = "", dl = 0, ul = 0, rx = 0, tx = 0 }
function TW.net_draw()
	local dl, ul = TW.net_d.value or 0, TW.net_u.value or 0
	-- measure the online layout once so every state takes exactly the same width
	if not TW.net_w then
		local probe = wibox.widget({ font = FONT, widget = wibox.widget.textbox })
		probe:set_markup(ic(IC.down, C.muted) .. " 00.0K  " .. ic(IC.up, C.muted) .. " 00.0K")
		TW.net_w = probe:get_preferred_size(screen.primary)
		probe:set_markup(ic("\u{f05aa}", C.red) .. " ")
		local iw = probe:get_preferred_size(screen.primary)
		probe:set_markup(string.rep("x", 10))
		local chw = probe:get_preferred_size(screen.primary) / 10
		TW.net_cells = math.max(7, math.floor((TW.net_w - iw) / chw) - 2)
		_nettb.forced_width = TW.net_w
	end
	if not _net.loaded then -- first check still running: the live readout's shape, dimmed
		local dim = lerp_hex(C.muted, "#000000", 0.45)
		_nettb:set_markup(ic(IC.down, dim) .. " " .. fg(dim, "--.-K") .. "  " .. ic(IC.up, dim) .. " " .. fg(dim, "--.-K"))
		return
	end
	-- state changes: lost (was online), back online, or any other switch → the word decodes in
	local tn = now()
	local st = _net.online and "online" or _net.state
	if TW.net_prev and TW.net_prev ~= st then
		TW.net_word_t = tn
		if TW.net_prev == "online" then TW.net_lost_t = tn end
		if st == "online" then TW.net_joined_t = tn end
	end
	TW.net_prev = st
	local joined = TW.net_joined_t and tn - TW.net_joined_t < 1.5
	TW.net_anim = TW.net_anim or gears.timer({ timeout = 1 / 15, callback = function() TW.net_draw() end })
	-- (online with traffic: the arrows bob, so keep the clock running too)
	local moving = not _net.online or joined or (_net.online and (dl >= 1 or ul >= 1))
	if moving and not TW.net_anim.started then TW.net_anim:start()
	elseif not moving and TW.net_anim.started then TW.net_anim:stop() end
	local GL = { "░", "▒", "▓", "/", "\\", "#", "%", "?", "!" }
	local function decode(word, col, hatch)
		local a = TW.net_word_t and (tn - TW.net_word_t) / 0.45 or 1
		local out = {}
		for i = 1, #word do
			local ch = word:sub(i, i)
			if a < 1 and i > a * (#word + 2) and ch ~= " " then out[#out + 1] = fg(hatch, GL[math.random(#GL)])
			else out[#out + 1] = fg(type(col) == "function" and col(i) or col, "<b>" .. esc(ch) .. "</b>") end
		end
		return table.concat(out)
	end
	local cells = TW.net_cells
	if joined then -- back online: a green fill sweeps the track, "ONLINE" in the middle
		local k = math.min(1, (tn - TW.net_joined_t) / 0.6)
		local col = C.green
		local br, dim = lerp_hex(col, "#000000", 0.45), lerp_hex(col, "#000000", 0.6)
		local word = "ONLINE"
		local left = (cells - #word) // 2
		local fill = math.floor(k * cells + 0.5)
		local track = {}
		for i = 1, cells do
			local inword = i > left and i <= left + #word
			if not inword then track[#track + 1] = fg(i <= fill and dim or "#262c38", i <= fill and "█" or "·") end
			if i == left + 1 then track[#track + 1] = decode(word, col, dim) end
		end
		_nettb:set_markup(ic(IC.wifi, col) .. " " .. fg(br, "[") .. table.concat(track) .. fg(br, "]"))
		return
	end
	if not _net.online then -- nothing to measure: a hatched bar that says why, like muted volume
		local lost = st ~= "connecting" and TW.net_lost_t and tn - TW.net_lost_t < 1.4
		local col = st == "connecting" and C.yellow or C.red
		local word = lost and "LINK LOST" or st == "connecting" and "JOINING" or st == "off" and "WIFI OFF"
			or st == "nodev" and "NO WIFI" or "OFFLINE"
		if st ~= "connecting" then -- red breathes slowly; a lost link flashes first
			local pulse = 0.5 + 0.5 * math.sin(tn * 2.2)
			col = lerp_hex(C.red, "#000000", 0.25 * pulse)
			if lost and tn - TW.net_lost_t < 0.7 and math.floor(tn * 10) % 2 == 0 then col = C.bright end
		end
		local br, hatch = lerp_hex(col, "#000000", 0.45), lerp_hex(col, "#000000", 0.55)
		local n = #word
		if n > cells then word = word:sub(1, cells); n = cells end
		local left = (cells - n) // 2
		local track = {}
		local shift = math.floor(tn * 5)
		for i = 1, cells do
			local inword = i > left and i <= left + n
			if not inword then
				local g
				if st == "connecting" then -- a comet runs through the track
					local head = (tn * 9) % (cells + 6) - 3
					local d = head - i
					g = (d >= 0 and d < 1) and fg(col, "•") or (d >= 1 and d < 2) and fg(br, "∙") or (d >= 2 and d < 3) and fg(hatch, "·")
						or fg(lerp_hex(hatch, "#000000", 0.4), "·")
				else -- the hatch drifts
					g = fg(hatch, ((i + shift) % 3 == 0) and " " or "╱")
				end
				track[#track + 1] = g
			end
			if i == left + 1 then
				local wcol = col
				if st == "connecting" then -- the word ripples
					wcol = function(k) return lerp_hex(col, C.bright, 0.5 + 0.5 * math.sin(tn * 7 - k * 0.8)) end
				elseif not lost and math.random() < 0.04 then
					TW.net_word_t = tn - 0.2 -- now and then, a glitch
				end
				track[#track + 1] = decode(word, wcol, hatch)
			end
		end
		-- joining: the icon climbs through the signal strengths
		local icon = "\u{f05aa}"
		if st == "connecting" then icon = ({ "\u{f091f}", "\u{f0922}", "\u{f0925}", "\u{f0928}" })[math.floor(tn * 4) % 4 + 1] end
		_nettb:set_markup(ic(icon, col) .. " " .. fg(br, "[") .. table.concat(track) .. fg(br, "]"))
		return
	end
	TW.net_arrows = nil
	local off = false
	-- arrows in saturated colours that light up with traffic: dim when idle, then brighter
	-- the more is moving (log scale: ~1 KB/s is a glow, ~1 MB/s is full)
	-- brighter than before: idle only dims to ~60%, and traffic pushes toward a near-white tint
	local function glow(v, col)
		-- idle (nothing moving): greyed and dark
		local idle = lerp_hex(lerp_hex(col, "#707480", 0.7), "#000000", 0.42)
		if v < 0.3 then return idle end
		local k = math.min(1, 0.45 + math.log(v + 1, 10) / 3 * 0.55)
		return lerp_hex(idle, lerp_hex(col, "#ffffff", 0.2), k)
	end
	-- each number wears its arrow's colour
	local dcol = off and C.red or glow(dl, "#66f2a6")
	local ucol = off and C.red or glow(ul, "#ffbe6b")
	-- nothing moves: the arrows hold still and a light strobes through them instead, down the ↓
	-- while downloading and up the ↑ while uploading, faster with more traffic (drawn by the overlay;
	-- the text keeps the arrows' places with invisible copies)
	local function hid(g) return "<span font_desc='" .. ICON_FONT .. "' foreground='#000000' fgalpha='1'>" .. g .. "</span>" end
	local CUn = require("configuration.color_util")
	local function num(c, v)
		if off then return c end
		if v < 0.3 then return lerp_hex(c, "#000000", 0.3) end -- idle: grey, a step darker than its arrow
		return lerp_hex(CUn.saturate(c, 1.6), "#000000", 0.32)
	end
	local function act(v) return v < 1 and 0 or math.min(1, 0.3 + math.log(v + 1, 10) / 3 * 0.7) end
	local pre = IC.down .. " " .. speed(dl):gsub("[\2\3]", "") .. "  " -- (plain text: pango's indices)
	TW.net_arrows = { dcol = dcol, ucol = ucol, dk = act(dl), uk = act(ul), up_at = #pre,
		-- the numbers: a richer, darker cut of the arrow's colour, so the arrows lead
		markup = hid(IC.down) .. " " .. fg(TW.col(num(dcol, dl), TW.net_d), speed(dl)) .. "  "
			.. hid(IC.up) .. " " .. fg(TW.col(num(ucol, ul), TW.net_u), speed(ul)) }
	_nettb:set_markup(TW.net_arrows.markup)
	if TW.net_overlay then TW.net_overlay:emit_signal("widget::redraw_needed") end
end
do local d = function() TW.net_draw() end; TW.net_d, TW.net_u = TW.new(d), TW.new(d) end
lain.widget.net({
	timeout = 0.9, -- fixed: lain works out speeds from this interval
	settings = function()
		local dl, ul = tonumber(net_now.received) or 0, tonumber(net_now.sent) or 0
		_net.dl, _net.ul = dl, ul
		TW.net_d.set(dl)
		TW.net_u.set(ul)
		-- short history for the card's sparklines
		_net.hd, _net.hu = _net.hd or {}, _net.hu or {}
		_net.ticks = (_net.ticks or 0) + 1
		-- (lain's first readings are counter deltas from zero: skip them, and any impossible spike)
		if _net.ticks > 3 and dl < 2e6 and ul < 2e6 then
			table.insert(_net.hd, dl); table.insert(_net.hu, ul)
			if #_net.hd > 92 then table.remove(_net.hd, 1) end -- (the card's graph: 2 samples per cell)
			if #_net.hu > 92 then table.remove(_net.hu, 1) end
		end
	end,
})
-- _net.state: "connected" | "connecting" | "disconnected" | "off" (radio off) | "nodev" (no wifi adapter)
-- _net.online: there's a route to the internet (wifi, ethernet or anything else)
_net.state, _net.online, _net.dev, _net.wired = "connected", true, "", false
-- split one `nmcli -t` line on its unescaped colons
local function nm_split(line)
	local out, cur, i = {}, {}, 1
	while i <= #line do
		local ch = line:sub(i, i)
		if ch == "\\" and i < #line then cur[#cur + 1] = line:sub(i + 1, i + 1); i = i + 1
		elseif ch == ":" then out[#out + 1] = table.concat(cur); cur = {}
		else cur[#cur + 1] = ch end
		i = i + 1
	end
	out[#out + 1] = table.concat(cur)
	return out
end
local function update_netinfo(done)
	awful.spawn.easy_async_with_shell(
		"nmcli -t -f DEVICE,TYPE,STATE,CONNECTION dev 2>/dev/null; echo @@;"
		.. " nmcli radio wifi 2>/dev/null; echo @@;"
		.. " nmcli -t -f active,ssid,signal dev wifi list --rescan no 2>/dev/null | grep '^yes' | head -1; echo @@;"
		.. " ip -4 -o route get 1.1.1.1 2>/dev/null; echo @@; cat /proc/net/dev",
		function(out)
			local sec = {}
			for part in (out .. "\n@@\n"):gmatch("(.-)\n?@@\n") do sec[#sec + 1] = part end
			local devs, radio, wifi, route, dev = sec[1] or "", sec[2] or "", sec[3] or "", sec[4] or "", sec[5] or ""
			-- wifi device state
			local wdev, wstate, wired = nil, nil, false
			for line in devs:gmatch("[^\n]+") do
				local f = nm_split(line)
				if f[2] == "wifi" and not wdev then wdev, wstate = f[1], f[3] or "" end
				if f[2] == "ethernet" and (f[3] or ""):match("^connected") then wired = true end
			end
			_net.dev, _net.wired = wdev or "", wired
			if not wdev then _net.state = "nodev"
			elseif radio:match("disabled") or (wstate or ""):match("unavailable") then _net.state = "off"
			elseif wstate:match("^connecting") or wstate:match("^deactivating") then _net.state = "connecting"
			elseif wstate:match("^connected") then _net.state = "connected"
			else _net.state = "disconnected" end
			local f = nm_split((wifi:match("^[^\n]*")) or "")
			if f[1] == "yes" and _net.state == "connected" then
				_net.ssid, _net.signal = f[2] or "", tonumber(f[3]) or 0
			else
				_net.ssid, _net.signal = "", 0
			end
			_net.iface = route:match("dev (%S+)") or ""
			_net.ip = route:match("src (%S+)") or ""
			local was_online = _net.online
			_net.online = _net.iface ~= ""
			-- just got a connection (e.g. boot, wifi joined late): fetch weather now if we have
			-- none or it's old, instead of waiting out the retry / 15-minute timer
			if _net.online and not was_online and (not _wx or os.time() - (_wx.fetched or 0) > 900) then
				gears.timer.start_new(2, function() update_weather(); return false end)
			end
			if _net.online then
				local rx, tx = dev:match(_net.iface:gsub("%-", "%%-") .. ":%s*(%d+)%s+%d+%s+%d+%s+%d+%s+%d+%s+%d+%s+%d+%s+%d+%s+(%d+)")
				_net.rx, _net.tx = tonumber(rx) or 0, tonumber(tx) or 0
			end
			_net.loaded = true
			TW.net_draw()
			if _net.on_change then _net.on_change() end
			if done then done() end
		end
	)
end
gears.timer({ timeout = 10, call_now = true, autostart = true, callback = function() update_netinfo() end })
-- NetworkManager tells us the moment anything changes; re-read shortly after (debounced)
do
	local debounce = gears.timer({ timeout = 0.4, single_shot = true, callback = function() update_netinfo() end })
	TW.follow({ "nmcli", "monitor" }, function() debounce:again() end, 5)
end
-- the arrows, drawn over the readout: each lit by a band of light running through it
local netwidget
do
	local lgi = require("lgi")
	local Pango, PangoCairo, lcairo = lgi.Pango, lgi.PangoCairo, lgi.cairo
	local fd_text, fd_icon = Pango.FontDescription.from_string(FONT), Pango.FontDescription.from_string(ICON_FONT)
	local ov = wibox.widget.base.make_widget()
	function ov:fit() return 0, 0 end
	function ov:draw(_, cr, w, h)
		local a = TW.net_arrows
		if not a or not _net.online then return end
		local full = PangoCairo.create_layout(cr)
		full:set_font_description(fd_text)
		full:set_markup(a.markup, -1)
		local _, logical = full:get_pixel_extents()
		local y0 = (h - logical.height) / 2 -- (where the textbox puts the line)
		local base = full:get_baseline() / Pango.SCALE
		local tn = now()
		for _, q in ipairs({ { IC.down, 0, a.dcol, a.dk, 1 }, { IC.up, a.up_at, a.ucol, a.uk, -1 } }) do
			local pos = full:index_to_pos(q[2])
			local l = PangoCairo.create_layout(cr)
			l:set_font_description(fd_icon)
			l:set_text(q[1], -1)
			local _, lg = l:get_pixel_extents()
			local x, y = pos.x / Pango.SCALE, y0 + base - l:get_baseline() / Pango.SCALE
			cr:move_to(x, y)
			PangoCairo.layout_path(cr, l)
			local col, k = q[3], q[4]
			if k <= 0 then
				cr:set_source(gears.color(col))
			else
				-- a repeating vertical band: dim → bright → dim, sliding along the arrow
				local period = lg.height * 1.1
				local off = (tn * (0.7 + 2.3 * k) * period) % period * q[5]
				local pat = lcairo.LinearPattern(0, y + off, 0, y + off + period)
				local r1, g1, b1 = gears.color.parse_color(lerp_hex(col, "#000000", 0.35 * k))
				local r2, g2, b2 = gears.color.parse_color(lerp_hex(col, "#ffffff", 0.55 * k))
				pat:add_color_stop_rgb(0, r1, g1, b1)
				pat:add_color_stop_rgb(0.5, r2, g2, b2)
				pat:add_color_stop_rgb(1, r1, g1, b1)
				pat:set_extend(lcairo.Extend.REPEAT)
				cr:set_source(pat)
			end
			cr:fill()
		end
	end
	TW.net_overlay = ov
	netwidget = wibox.widget({ _nettb, ov, layout = wibox.layout.stack })
end
TW.net_draw() -- placeholder right away

-- ── network hover window: header, [tabs], a fixed-size page, and a one-line footer ──
-- The card is a fixed size (measured from the font), so switching tabs, scanning, or
-- long names never make it grow or shrink.
;(function()
	local CW, ROWS = 44, 9 -- card width in characters; network rows on the networks page
	local IC_OFF, IC_LOCK, IC_SCAN, IC_POWER, IC_LINK, IC_ETH =
		"\u{f05aa}", "\u{f023}", "\u{f021}", "\u{f011}", "\u{f0337}", "\u{f0200}"
	local SPIN = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }
	local probe = wibox.widget({ font = FONT, text = string.rep("x", 20), widget = wibox.widget.textbox })
	local pw20, LH = probe:get_preferred_size(screen.primary)
	local CHW = pw20 / 20
	local CARD_W = math.ceil(CW * CHW) + 2
	local RULE_LINE = fg("#3a4252", string.rep("─", CW))

	local show_ip = false
	local nets, known = {}, {}
	local scanning, reveal = false, 0
	local detail = { loaded = false }
	local ask = { ssid = nil, pw = "", reveal = false, grabber = nil }
	local status = { text = nil, col = C.muted, until_t = 0, spin = false }
	local tab = "overview"
	local phase = 0 -- animation frame counter (placeholders, spinner, cursor blink)
	local pop

	local function gb(b) return string.format("%.2f GB", b / 1073741824) end
	local function sigcol(s) return s >= 70 and C.green or s >= 40 and C.yellow or C.red end
	local function sigbars(s, dimmed)
		local n = s >= 75 and 4 or s >= 50 and 3 or s >= 25 and 2 or 1
		local glyphs, o = { "▂", "▄", "▆", "█" }, {}
		for i = 1, 4 do o[i] = fg((i <= n and not dimmed) and sigcol(s) or C.empty, glyphs[i]) end
		return table.concat(o)
	end
	-- loading placeholder: a run of ░ with a soft highlight sweeping across it
	local function shimmer(n, offset)
		local o, band = {}, (phase * 0.6 + (offset or 0)) % (n + 12) - 6
		for i = 1, n do
			local d = math.abs(i - band)
			o[i] = d < 2 and "#4a5468" or d < 4 and "#343c4c" or "#232936"
		end
		local out, run_col, run = {}, nil, 0
		for i = 1, n + 1 do
			if o[i] ~= run_col then
				if run > 0 then out[#out + 1] = fg(run_col, string.rep("░", run)) end
				run_col, run = o[i], 0
			end
			run = run + 1
		end
		return table.concat(out)
	end
	local kick -- forward: starts the animation clock
	local function set_status(text, col, secs, spin)
		status.text, status.col, status.spin = text, col or C.muted, spin or false
		status.until_t = secs and (now() + secs) or math.huge
		if kick then kick() end
	end
	local function radio_off() return _net.state == "off" or _net.state == "nodev" end
	local refresh -- forward

	-- square button: no rounded corners, highlight on hover
	local function sq_button(on_click)
		local tb = wibox.widget({ font = FONT, valign = "center", widget = wibox.widget.textbox })
		local w = hover_fx(wibox.widget({
			{ tb, left = 2, right = 2, widget = wibox.container.margin },
			widget = wibox.container.background,
		}))
		w._tb = tb
		w:buttons(awful.button({}, 1, function() TW.snd.play("click"); on_click() end))
		return w
	end
	local function label(icon, icol, text, col)
		return fg(C.muted, "[") .. ic(icon, icol) .. " " .. fg(col or C.text, text) .. fg(C.muted, "]")
	end
	local function nm(args, ok_msg, fail_prefix, after)
		awful.spawn.easy_async(args, function(stdout, stderr, _, code)
			if code == 0 then
				if ok_msg then set_status(ok_msg, C.green, 4) end
				TW.snd.play(args[2] == "device" and args[3] == "disconnect" and "disconnect" or "connect")
			else
				TW.snd.play("error")
				local msg = (stderr ~= "" and stderr or stdout):gsub("^Error: ", ""):gsub("%s+$", ""):gsub("\n.*", "")
				set_status((fail_prefix or "failed") .. ": " .. msg, C.red, 8)
			end
			if after then after(code == 0, stderr .. stdout) end
			update_netinfo()
			refresh()
		end)
	end
	local function line_tb()
		return wibox.widget({ font = FONT, valign = "center", ellipsize = "end", forced_height = LH, widget = wibox.widget.textbox })
	end

	-- ── header ──
	local head_tb, footer = line_tb(), line_tb()
	TW.title_fx(head_tb)
	local head_r = line_tb()
	head_r.ellipsize = "none"
	local head_row = wibox.widget({
		head_tb, wibox.container.margin(hline(), math.ceil(CHW), math.ceil(CHW), 0, 0), head_r,
		expand = "inside", layout = wibox.layout.align.horizontal,
	})
	local function render_head()
		local st = _net.state
		local wired = _net.wired and _net.online
		local icon, icol, name, right
		if st == "connected" then
			icon, icol, name = IC.wifi, C.accent, fg(C.bright, "<b>" .. esc(TW.stm.mask(_net.ssid)) .. "</b>")
			right = sigbars(_net.signal) .. " " .. fg(sigcol(_net.signal), dimz(string.format("%03d%%", _net.signal)))
		elseif st == "connecting" then icon, icol, name, right = IC.wifi, C.yellow, fg(C.yellow, "<b>connecting</b>"), fg(C.yellow, SPIN[phase % #SPIN + 1])
		elseif wired then icon, icol, name, right = IC_ETH, C.green, fg(C.bright, "<b>ethernet</b>"), fg(C.green, "online")
		elseif st == "off" then icon, icol, name, right = IC_OFF, C.red, fg(C.red, "<b>wifi off</b>"), fg(C.red, "offline")
		elseif st == "nodev" then icon, icol, name, right = IC_OFF, C.red, fg(C.red, "<b>no wifi adapter</b>"), ""
		else icon, icol, name, right = IC_OFF, C.red, fg(C.red, "<b>not connected</b>"), fg(C.red, "offline") end
		local sub = st == "connected" and detail.loaded and detail.band and fg(C.empty, " · ") .. fg(C.muted, esc((detail.band or ""):match("^[%d%.]+ GHz") or "")) or ""
		head_tb:set_markup(ic(icon, icol) .. "  " .. name .. sub)
		head_r:set_markup(right)
	end

	-- ── tabs: [overview]  networks   details ──
	local TABS = { "overview", "networks", "details" }
	-- (ratio, not equal thirds: "networks 07" needs the most room)
	local tabs_row = wibox.widget({ spacing = 3, layout = wibox.layout.ratio.horizontal })
	local tab_btn = {}
	local content = wibox.widget({ widget = wibox.container.margin })
	local pages = {}
	local fader = { _fps = 60 }
	local function current_page()
		if tab == "networks" and ask.ssid then return pages.password end
		return pages[tab]
	end
	local function show_page(animated)
		local pg = current_page()
		if content.widget == pg then return end
		content.widget = pg
		if animated then
			animate(fader, 0, 1, 0.2, function(v) content.opacity = 0.15 + 0.85 * v; content.left = math.floor((1 - v) * 12 + 0.5) end)
		else content.opacity = 1; content.left = 0 end
	end
	local function switch(name, instant)
		tab = name
		if name ~= "networks" then detail.load() end
		show_page(not instant)
		refresh()
	end
	for _, name in ipairs(TABS) do
		local b = require("configuration.ascii_tile")(C, FONT, { col = C.accent, compact = true })
		b:buttons(awful.button({}, 1, function() if tab ~= name then TW.snd.play("click"); switch(name) end end))
		tab_btn[name] = b
		tabs_row:add(b)
	end
	tabs_row:ajust_ratio(2, 0.31, 0.38, 0.31)
	local function render_tabs()
		for _, name in ipairs(TABS) do
			local b = tab_btn[name]
			local lab = name
			if name == "networks" then lab = lab .. (#nets > 0 and not radio_off() and string.format(" %02d", math.min(99, #nets)) or " --") end
			b:set_label(lab)
			b:set_active(name == tab)
		end
	end

	-- ── overview ──
	-- action tiles in the power-tile style: [░ icon label ░] on a dark fill of their colour;
	-- hover steps the shading up and pushes the colour to full saturation, with an underline
	local CU = require("configuration.color_util")
	local function tile_button(on_click)
		local tb = wibox.widget({ font = FONT, align = "center", valign = "center", widget = wibox.widget.textbox })
		local w = wibox.widget({ { tb, top = 2, bottom = 2, widget = wibox.container.margin }, widget = wibox.container.background })
		local spec, level, anim = { icon = "", col = C.accent, text = "" }, 0, { _fps = 60 }
		local SH = { "░", "▒", "▓" }
		local cur_col = C.accent
		local function paint(p)
			level = p
			local rich, hot = CU.rich(spec.col), CU.hot(spec.col)
			cur_col = lerp_hex(rich, hot, p)
			w.bg = lerp_hex(C.bg, cur_col, CU.FILL_REST + (CU.FILL_HOVER - CU.FILL_REST) * p)
			local sh = SH[math.min(3, 1 + math.floor(p * 2.999))]
			local sc = lerp_hex(lerp_hex(rich, "#000000", CU.SHADE_DIM), hot, p)
			local bc = lerp_hex(lerp_hex(rich, "#000000", CU.BRACKET_DIM), hot, p)
			tb:set_markup(fg(bc, "<b>[</b>") .. fg(sc, sh) .. " " .. ic(spec.icon, cur_col) .. " "
				.. fg(cur_col, "<b>" .. spec.text .. "</b>") .. " " .. fg(sc, sh) .. fg(bc, "<b>]</b>"))
			w:emit_signal("widget::redraw_needed")
		end
		w:set_bgimage(function(_, cr, width, height)
			if level <= 0.01 or width <= 4 then return end
			cr:set_source(gears.color(string.format("%s%02x", cur_col, math.floor(115 * level + 0.5))))
			cr:rectangle(2, height - 1, width - 4, 1)
			cr:fill()
		end)
		w:connect_signal("mouse::enter", function()
			animate(anim, level, 1, 0.16, paint)
			local wb = mouse.current_wibox
			if wb then w._cw, w._oc = wb, wb.cursor; wb.cursor = "hand2" end
		end)
		w:connect_signal("mouse::leave", function()
			animate(anim, level, 0, 0.22, paint)
			if w._cw then w._cw.cursor = w._oc or "left_ptr" end
		end)
		w:buttons(awful.button({}, 1, function() TW.snd.play("click"); on_click() end))
		function w.set(icon, col, text)
			if spec.icon == icon and spec.col == col and spec.text == text then return end
			spec.icon, spec.col, spec.text = icon, col, text
			paint(level)
		end
		return w
	end
	local graph
	local b_disc = tile_button(function()
		if _net.dev == "" then return end
		if _net.state == "connected" or _net.state == "connecting" then
			set_status("disconnecting", C.yellow, nil, true)
			nm({ "nmcli", "device", "disconnect", _net.dev }, "disconnected", "couldn't disconnect")
		else
			set_status("reconnecting", C.yellow, nil, true)
			nm({ "nmcli", "device", "connect", _net.dev }, "connected", "couldn't reconnect")
		end
		refresh()
	end)
	local rescan
	local b_radio = tile_button(function()
		local on = _net.state == "off"
		set_status(on and "turning wifi on" or "turning wifi off", C.yellow, nil, true)
		nm({ "nmcli", "radio", "wifi", on and "on" or "off" }, on and "wifi on" or "wifi off", "couldn't switch wifi",
			function(ok) if ok and on then gears.timer.start_new(3, function() rescan(true); return false end) end end)
		refresh()
	end)
	-- live traffic chart in braille dots (2 samples per character, 4 dots tall per row):
	-- download grows up from the middle in green, upload hangs below it in yellow,
	-- each on its own scale, with dotted baselines meeting in the middle
	graph = wibox.widget({ font = FONT, valign = "top", widget = wibox.widget.textbox })
	local GCOLS = CW - 2
	local UP_COL = lerp_hex(C.yellow, "#000000", 0.15)
	local function peak(h) local m = 0; for _, v in ipairs(h or {}) do if v > m then m = v end end; return m end
	function graph.peaks() return peak(_net.hd), peak(_net.hu) end
	-- bits for filling k dots from the bottom (up) or from the top (down), left / right column
	local UPL, UPR = { 0x40, 0x04, 0x02, 0x01 }, { 0x80, 0x20, 0x10, 0x08 }
	local DNL, DNR = { 0x01, 0x02, 0x04, 0x40 }, { 0x08, 0x10, 0x20, 0x80 }
	local function cell(kl, kr, L, R)
		local bits = 0
		for i = 1, kl do bits = bits + L[i] end
		for i = 1, kr do bits = bits + R[i] end
		return utf8.char(0x2800 + bits)
	end
	local function region(hist, col, rows, upward, grid_ch)
		local mx = math.max(8, peak(hist))
		local levels = rows * 4
		local function lev(i)
			local v = hist[i]
			if not v or v <= 0 or not _net.online then return 0 end
			return math.max(1, math.floor(v / mx * levels + 0.5))
		end
		local out = {}
		for r = 1, rows do
			-- base: how many levels sit below (upward) / above (downward) this row
			local base = upward and (rows - r) * 4 or (r - 1) * 4
			local cells, prev, run = {}, nil, {}
			local function flush() if prev then cells[#cells + 1] = fg(prev, table.concat(run)) end; run = {} end
			for c = 1, GCOLS do
				local i = #hist - (GCOLS - c) * 2
				local kl = math.max(0, math.min(4, lev(i - 1) - base))
				local kr = math.max(0, math.min(4, lev(i) - base))
				local ch, cc
				if kl + kr > 0 then
					ch, cc = cell(kl, kr, upward and UPL or DNL, upward and UPR or DNR), col
				elseif (upward and r == rows) or (not upward and r == 1) then
					ch, cc = grid_ch, "#2a3140" -- dotted baseline
				else
					ch, cc = utf8.char(0x2800), "#2a3140"
				end
				if cc ~= prev then flush(); prev = cc end
				run[#run + 1] = ch
			end
			flush()
			out[r] = table.concat(cells)
		end
		return out
	end
	function graph.render()
		local dn = region(_net.hd or {}, C.green, 2, true, "⣀")
		local up = region(_net.hu or {}, UP_COL, 2, false, "⠉")
		local axis = "#2a3140"
		-- braille in DejaVu Sans Mono: its cells match the text font's width (the default
		-- fallback's are 25% wider, which wrapped every row and pushed the buttons out)
		local function b(s) return '<span font_family="DejaVu Sans Mono">' .. s .. "</span>" end
		graph:set_markup(table.concat({
			fg(axis, "  ") .. b(dn[1]),
			fg(C.green, "↓ ") .. b(dn[2]),
			fg(UP_COL, "↑ ") .. b(up[1]),
			fg(axis, "  ") .. b(up[2]),
		}, "\n"))
	end
	-- layout (36 cells):
	--   ▂▄▆█ [██████████████] 072% good     signal
	--   5 GHz · ch 36 · 866Mb/s       WPA2   link
	--   ↓ 1.2 MB/s              ↑ 34.0 KB/s   live speeds
	--   ⣀⣤⣶ … traffic graph (4 rows)
	--   [░ disconnect ░]   [░ wifi off ░]
	local sig_tb, link_tb, spd_tb, ses_tb = line_tb(), line_tb(), line_tb(), line_tb()
	-- tiles at their natural width, centred: equal halves were 3px too narrow for "disconnect"
	local btn_row = wibox.widget({ spacing = 6, layout = wibox.layout.fixed.horizontal })
	pages.overview = wibox.widget({
		sig_tb,
		link_tb,
		{ spd_tb, top = 4, widget = wibox.container.margin },
		ses_tb,
		{ graph, top = 2, widget = wibox.container.margin },
		{ { btn_row, halign = "center", widget = wibox.container.place }, top = 4, widget = wibox.container.margin },
		spacing = 1,
		layout = wibox.layout.fixed.vertical,
	})
	local function quality(sg) return sg >= 75 and "excellent" or sg >= 55 and "good" or sg >= 35 and "fair" or "weak" end
	-- left … right, padded to the card width
	local function spread(left, right)
		return left .. string.rep(" ", math.max(1, CW - visible_len(left) - visible_len(right))) .. right
	end
	local function render_overview()
		local st = _net.state
		local connected = st == "connected"
		-- signal / state line
		if connected then
			local sg, sc = _net.signal, sigcol(_net.signal)
			sig_tb:set_markup(sigbars(sg) .. " " .. bar(sg, sc, CW - 22) .. " "
				.. fg(sc, "<b>" .. dimz(string.format("%03d%%", sg)) .. "</b>") .. " " .. fg(lerp_hex(sc, C.bg, 0.25), quality(sg)))
		elseif _net.wired and _net.online then sig_tb:set_markup(ic(IC_ETH, C.green) .. "  " .. fg(C.muted, "wifi idle — on ethernet"))
		elseif st == "off" then sig_tb:set_markup(ic(IC_OFF, C.red) .. "  " .. fg(C.muted, "radio switched off"))
		elseif st == "nodev" then sig_tb:set_markup(ic(IC_OFF, C.red) .. "  " .. fg(C.muted, "no wireless device"))
		elseif st == "connecting" then sig_tb:set_markup(fg(C.yellow, SPIN[phase % #SPIN + 1]) .. "  " .. fg(C.yellow, "joining network"))
		else sig_tb:set_markup(ic(IC_OFF, C.muted) .. "  " .. fg(C.muted, "pick one in ") .. fg(C.accent, "networks")) end
		-- link line: band · channel · rate, security on the right
		if not connected then link_tb:set_markup(fg(C.faint, string.rep("·", CW)))
		elseif not detail.loaded then link_tb:set_markup(shimmer(CW, 6))
		else
			link_tb:set_markup(spread(fg(C.muted, esc(detail.band or "—")),
				detail.security and detail.security ~= "" and (ic(IC_LOCK, C.lavender) .. " " .. fg(C.lavender, esc(detail.security)))
				or fg(C.faint, "open")))
		end
		-- live speeds, side by side
		if _net.online then
			spd_tb:set_markup(spread(fg(C.green, "<b>↓ " .. speed_plain(_net.dl) .. "</b>"),
				fg(UP_COL, "<b>↑ " .. speed_plain(_net.ul) .. "</b>")))
		else
			spd_tb:set_markup(spread(fg(C.faint, "↓ —"), fg(C.faint, "↑ —")))
		end
		-- this session's totals, and the address (masked unless shown on the details page)
		ses_tb:set_markup(spread(fg(C.muted, "session ") .. fg(lerp_hex(C.green, "#000000", 0.25), "↓" .. gb(_net.rx))
			.. fg(C.empty, " · ") .. fg(lerp_hex(UP_COL, "#000000", 0.25), "↑" .. gb(_net.tx)),
			fg(C.empty, "ip ") .. ((_net.ip ~= "" and show_ip and not TW.stm.on) and fg(C.muted, esc(_net.ip)) or fg(C.faint, "•••.•••.•••"))))
		graph.render()
		-- action tiles (only the ones that apply, sharing the row)
		local kids = {}
		if st ~= "nodev" and st ~= "off" then
			if st == "connecting" then b_disc.set(IC_OFF, C.yellow, "cancel")
			elseif connected then b_disc.set(IC_OFF, C.red, "disconnect")
			else b_disc.set(IC_LINK, C.green, "reconnect") end
			kids[#kids + 1] = b_disc
		end
		if st ~= "nodev" then
			b_radio.set(IC_POWER, st == "off" and C.green or C.lavender, st == "off" and "wifi on" or "wifi off")
			kids[#kids + 1] = b_radio
		end
		if #kids ~= #btn_row.children or kids[1] ~= btn_row.children[1] then btn_row:set_children(kids) end
	end

	-- ── networks ──
	local nw_head = line_tb()
	local b_scan = sq_button(function() rescan(true) end)
	local list = wibox.widget({ spacing = 0, layout = wibox.layout.fixed.vertical })
	local rows = {}
	local stop_ask, connect
	for i = 1, ROWS do
		local r = sq_button(function() end)
		r._tb.ellipsize = "end"
		r._tb.forced_height = LH
		r:buttons(awful.button({}, 1, function()
			local net = r._net
			if not net then return end
			if net.active then set_status("already on " .. TW.stm.mask(net.ssid), C.muted, 3); refresh(); return end
			if net.secure and not known[net.ssid] then ask.start(net) else stop_ask(); connect(net) end
		end))
		rows[i] = r
		list:add(r)
	end
	pages.networks = wibox.widget({
		{ b_scan, nw_head, spacing = 6, layout = wibox.layout.fixed.horizontal },
		list,
		spacing = 4,
		layout = wibox.layout.fixed.vertical,
	})
	local NAME_W = CW - 16
	local function render_networks()
		b_scan.visible = not radio_off()
		b_scan._tb:set_markup(label(IC_SCAN, scanning and C.yellow or C.accent, scanning and "scanning" or "rescan"))
		local h
		if radio_off() then h = fg(C.faint, "wifi is off")
		elseif scanning then h = fg(C.faint, "looking around " .. SPIN[phase % #SPIN + 1])
		elseif #nets == 0 then h = fg(C.faint, "nothing in range")
		else h = fg(C.muted, dimz(string.format("%02d", #nets))) .. fg(C.faint, " in range") end
		nw_head:set_markup(h)
		local skeleton = scanning and #nets == 0
		for i = 1, ROWS do
			local r, n = rows[i], nets[i]
			if radio_off() then
				r._net = nil; r.visible = i == 1
				r._tb:set_markup(i == 1 and (fg(C.faint, "  turn wifi on in ") .. fg(C.accent, "overview")) or "")
			elseif skeleton then -- placeholder rows while the first scan runs
				r._net = nil; r.visible = true
				r._tb:set_markup("  " .. sigbars(0, true) .. " " .. shimmer(NAME_W - (i * 3 % 7), i * 2) .. "  " .. shimmer(4, i * 2 + 4))
			elseif n and i <= reveal then
				r._net = n; r.visible = true
				local name = TW.stm.mask(n.ssid, NAME_W - 4)
				if #chars(name) > NAME_W then local t = chars(name); name = table.concat(t, "", 1, NAME_W - 1) .. "…" end
				local mark = n.active and fg(C.accent, "▸ ") or (known[n.ssid] and fg(C.muted, "· ") or "  ")
				local namecol = n.active and C.bright or (known[n.ssid] and C.text or C.muted)
				r._tb:set_markup(mark .. sigbars(n.signal) .. " " .. fg(namecol, esc(pad(name, NAME_W)))
					.. " " .. (n.secure and fg(C.muted, IC_LOCK) or " ") .. " "
					.. fg(C.muted, dimz(string.format("%03d%%", n.signal))))
			else
				r._net = nil; r.visible = false
			end
		end
	end

	-- ── password page (takes the list's place while you type) ──
	local pw_tb = wibox.widget({ font = FONT, valign = "top", widget = wibox.widget.textbox })
	local b_back = sq_button(function() stop_ask(); set_status(nil); refresh() end)
	pages.password = wibox.widget({
		{ b_back, widget = wibox.container.place, halign = "left" },
		pw_tb,
		spacing = 6,
		layout = wibox.layout.fixed.vertical,
	})
	local function render_pw()
		if not ask.ssid then return end
		b_back._tb:set_markup(fg(C.muted, "[") .. fg(C.text, "← back") .. fg(C.muted, "]"))
		local tc = chars(ask.pw)
		local shown = ask.reveal and ask.pw or string.rep("•", #tc)
		local sc = chars(shown)
		local maxw = CW - 4
		if #sc > maxw then shown = "…" .. table.concat(sc, "", #sc - maxw + 2) end
		local blink = (phase % 16) < 10
		local cursor = blink and ("<span background='" .. C.accent .. "'> </span>") or " "
		pw_tb:set_markup(fg(C.muted, "join ") .. fg(C.bright, "<b>" .. esc(TW.stm.mask(ask.ssid)) .. "</b>") .. "\n\n"
			.. fg(C.muted, "password") .. "\n"
			.. fg(C.accent, "▸ ") .. fg(C.text, esc(shown)) .. cursor .. "\n"
			.. fg(lerp_hex(C.accent, "#000000", 0.6), string.rep("─", CW - 2)) .. "\n\n"
			.. fg(C.muted, "⏎") .. fg(C.faint, " join   ") .. fg(C.muted, "esc") .. fg(C.faint, " back") .. "\n"
			.. fg(C.muted, "^r") .. fg(C.faint, ask.reveal and " hide   " or " show   ") .. fg(C.muted, "^v") .. fg(C.faint, " paste"))
	end
	stop_ask = function()
		if ask.grabber then awful.keygrabber.stop(ask.grabber); ask.grabber = nil end
		local was_open = ask.ssid ~= nil
		ask.ssid, ask.net, ask.pw, ask.reveal = nil, nil, "", false
		pop._dragging = false
		if was_open then show_page(true) end
		if was_open and pop.visible then pop:emit_signal("mouse::leave") end
	end
	connect = function(n, pw)
		set_status("connecting to " .. TW.stm.mask(n.ssid), C.yellow, nil, true)
		local args
		if pw then args = { "nmcli", "device", "wifi", "connect", n.ssid, "password", pw }
		elseif known[n.ssid] then args = { "nmcli", "connection", "up", "id", known[n.ssid] }
		else args = { "nmcli", "device", "wifi", "connect", n.ssid } end
		if _net.dev ~= "" and not known[n.ssid] then args[#args + 1] = "ifname"; args[#args + 1] = _net.dev end
		pop._dragging = true -- keep the card open until we know how it went
		nm(args, "connected to " .. TW.stm.mask(n.ssid), "couldn't connect", function(ok, out)
			pop._dragging = false
			if pop.visible then pop:emit_signal("mouse::leave") end
			if not ok and n.secure and (out:match("[Ss]ecrets") or out:match("password") or out:match("802%-1X")) then
				if not pw then set_status("needs a password", C.yellow, 6) end
				ask.start(n)
			end
			if ok then rescan(false) end
		end)
		refresh()
	end
	function ask.start(n)
		stop_ask()
		tab = "networks"
		ask.ssid, ask.net, ask.pw = n.ssid, n, ""
		pop._dragging = true -- typing: the card stays open even if the pointer wanders off
		show_page(true)
		kick()
		ask.grabber = awful.keygrabber.run(function(mods, key, event)
			if require("configuration.passkeys")(mods, key, event) then return end
			if event ~= "press" then return end
			local ctrl = false
			for _, m in ipairs(mods) do if m == "Control" then ctrl = true end end
			if key == "Escape" then stop_ask(); set_status(nil)
			elseif key == "Return" or key == "KP_Enter" then
				local pw, net = ask.pw, ask.net
				if #pw < 8 then set_status("wifi passwords are at least 8 characters", C.red, 5)
				else stop_ask(); connect(net, pw) end
			elseif key == "BackSpace" then
				local t = chars(ask.pw); t[#t] = nil; ask.pw = table.concat(t)
			elseif ctrl and key == "u" then ask.pw = ""
			elseif ctrl and key == "r" then ask.reveal = not ask.reveal
			elseif (ctrl and key == "v") or key == "Insert" then
				ask.pw = ask.pw .. (selection() or ""):gsub("[\r\n].*", "")
			elseif not ctrl and #key > 0 and #chars(key) == 1 then
				ask.pw = ask.pw .. key
			end
			phase = 0 -- keep the cursor solid while typing
			refresh()
		end)
		refresh()
	end
	rescan = function(fresh)
		if radio_off() then nets = {}; refresh(); return end
		scanning = true
		kick(); refresh()
		awful.spawn.easy_async_with_shell(
			"nmcli -t -f NAME,TYPE connection show 2>/dev/null; echo @@;"
			.. " nmcli -t -f IN-USE,SSID,SIGNAL,SECURITY device wifi list --rescan " .. (fresh and "yes" or "auto") .. " 2>/dev/null",
			function(out)
				scanning = false
				local cons, wl = out:match("^(.-)\n?@@\n(.*)$")
				known = {}
				for line in (cons or ""):gmatch("[^\n]+") do
					local f = nm_split(line)
					if f[2] == "802-11-wireless" then known[f[1]] = f[1] end
				end
				local seen, found = {}, {}
				for line in (wl or ""):gmatch("[^\n]+") do
					local f = nm_split(line)
					local ssid = f[2] or ""
					if ssid ~= "" then
						local n = { ssid = ssid, active = f[1] == "*", signal = tonumber(f[3]) or 0,
							secure = (f[4] or "") ~= "" and f[4] ~= "--" }
						local prev = seen[ssid]
						if not prev then seen[ssid] = n; found[#found + 1] = n
						else
							prev.active = prev.active or n.active
							if n.signal > prev.signal then prev.signal = n.signal end
						end
					end
				end
				table.sort(found, function(a, b)
					if a.active ~= b.active then return a.active end
					if (known[a.ssid] ~= nil) ~= (known[b.ssid] ~= nil) then return known[a.ssid] ~= nil end
					return a.signal > b.signal
				end)
				local first = #nets == 0
				nets = found
				if first then reveal = 0 else reveal = math.max(reveal, #nets) end -- rows drop in one by one
				kick(); refresh()
			end)
	end

	-- ── details ──
	local dt_tb = wibox.widget({ font = FONT, valign = "top", widget = wibox.widget.textbox })
	pages.details = dt_tb
	function detail.load()
		if _net.dev == "" or detail.loading then return end
		detail.loading = true
		awful.spawn.easy_async_with_shell(
			"nmcli -t -f IP4.GATEWAY,IP4.DNS,GENERAL.HWADDR device show '" .. _net.dev:gsub("'", "") .. "' 2>/dev/null; echo @@;"
			.. " nmcli -t -f ACTIVE,FREQ,CHAN,RATE,SECURITY device wifi list --rescan no 2>/dev/null | grep '^yes' | head -1",
			function(out)
				detail.loading = false
				local a, b = out:match("^(.-)\n?@@\n(.*)$")
				local dns = {}
				detail.gateway, detail.mac = nil, nil
				for line in (a or ""):gmatch("[^\n]+") do
					local k, v = line:match("^([^:]+):(.*)$")
					if k == "IP4.GATEWAY" then detail.gateway = v
					elseif k and k:match("^IP4.DNS") then dns[#dns + 1] = v
					elseif k == "GENERAL.HWADDR" then detail.mac = v:gsub("\\", "") end
				end
				detail.dns = dns[1] and (dns[1] .. (#dns > 1 and (" +" .. (#dns - 1)) or "")) or nil
				local f = nm_split((b or ""):match("^[^\n]*") or "")
				local mhz = tonumber((f[2] or ""):match("%d+"))
				detail.band = mhz and ((mhz >= 5900 and "6 GHz" or mhz >= 4900 and "5 GHz" or "2.4 GHz")
					.. " · ch " .. (f[3] or "?") .. " · " .. (f[4] or ""):gsub(" ", "")) or nil
				detail.security = f[5]
				detail.loaded = true
				refresh()
			end)
	end
	local function render_details()
		local function v(x, n, secret, mask)
			if not detail.loaded then return shimmer(n, n) end
			if not x or x == "" then return fg(C.faint, "—") end
			if secret and (TW.stm.on or not show_ip) then return fg(C.faint, mask) end
			return fg(C.text, esc(x))
		end
		local L = {
			tip_row("ip", _net.ip == "" and fg(C.faint, "—") or (show_ip and not TW.stm.on and fg(C.text, esc(_net.ip)) or fg(C.faint, "•••.•••.•••.•••"))),
			tip_row("gateway", v(detail.gateway, 13, true, "•••.•••.•••.•••")),
			tip_row("dns", v(detail.dns, 11)),
			tip_row("mac", v(detail.mac, 17, true, "••:••:••:••:••:••")),
			tip_row("iface", fg(C.text, esc(_net.iface ~= "" and _net.iface or (_net.dev ~= "" and _net.dev or "—")))),
			tip_row("band", _net.state == "connected" and v(detail.band, 18) or fg(C.faint, "—")),
			tip_row("security", _net.state == "connected" and v(detail.security, 5) or fg(C.faint, "—")),
			tip_row("session", fg(C.green, "↓ " .. gb(_net.rx)) .. "  " .. fg(C.yellow, "↑ " .. gb(_net.tx))),
		}
		dt_tb:set_markup(table.concat(L, "\n"))
	end
	dt_tb:buttons(awful.button({}, 1, function()
		if TW.stm.on then set_status(TW.stm.locked and "hidden while recording" or "streamer mode is on", C.red, 2); refresh(); return end
		show_ip = not show_ip; refresh()
	end))

	-- ── footer: status messages, or a hint for the page ──
	local function render_footer()
		if status.text and now() > status.until_t then status.text = nil end
		if status.text then
			footer:set_markup((status.spin and fg(status.col, SPIN[phase % #SPIN + 1] .. " ") or "") .. fg(status.col, esc(status.text)))
		elseif tab == "networks" and ask.ssid then footer:set_markup(fg(C.faint, "esc or ← back to cancel"))
		elseif tab == "networks" then footer:set_markup(fg(C.faint, "click to join · ") .. fg(C.muted, "· ") .. fg(C.faint, "saved"))
		elseif tab == "details" then footer:set_markup(fg(C.faint, TW.stm.on and "addresses hidden · streamer mode" or show_ip and "click to hide addresses" or "click to show addresses"))
		else
			local pd, pu = graph.peaks()
			footer:set_markup(fg(C.faint, "60 s · peak ") .. fg(C.green, "↓" .. speed_plain(pd)) .. "  " .. fg(lerp_hex(C.yellow, "#000000", 0.15), "↑" .. speed_plain(pu)))
		end
	end

	-- page height: the networks page (scan row + ROWS rows) is the tallest
	local PAGE_H = LH * (ROWS + 1) + 20
	local function rule() return wibox.widget({ markup = RULE_LINE, font = FONT, forced_height = LH, widget = wibox.widget.textbox }) end
	local layout = wibox.widget({
		{
			head_row,
			rule(),
			{ tabs_row, bottom = 6, widget = wibox.container.margin }, -- (room between the tabs and the page)
			{ content, strategy = "exact", height = PAGE_H, widget = wibox.container.constraint },
			rule(),
			footer,
			spacing = 2,
			layout = wibox.layout.fixed.vertical,
		},
		strategy = "exact", width = CARD_W,
		widget = wibox.container.constraint,
	})
	pop = new_popup(layout)
	TW.wifi_pop = pop -- (testing)

	refresh = function()
		if not (pop and pop.visible) then return end
		render_head(); render_tabs(); render_footer()
		show_page(false)
		if tab == "overview" then render_overview()
		elseif ask.ssid then render_pw()
		elseif tab == "networks" then render_networks()
		else render_details() end
	end
	-- one animation clock for placeholders, spinners, the cursor blink and rows dropping in
	local anim
	anim = gears.timer({ timeout = 1 / 20, callback = function()
		if not pop.visible then anim:stop(); return end
		phase = phase + 1
		if reveal < #nets then reveal = reveal + 0.5 end
		local busy = scanning or status.spin or _net.state == "connecting" or ask.ssid ~= nil
			or (not detail.loaded and tab ~= "networks") or reveal < #nets
		refresh()
		if not busy then anim:stop() end
	end })
	kick = function() if not anim.started then anim:start() end end

	attach_popup({ netwidget }, pop, {
		interval = 1,
		on_show = function()
			show_ip = false; set_status(nil)
			detail.loaded = false
			tab = "overview" -- networks stay tucked away until asked for
			content.widget = nil
			gears.timer.delayed_call(function() switch("overview", true) end)
			rescan(false)
		end,
		on_hide = function() stop_ask(); status.text = nil; anim:stop() end,
		refresh = function() refresh() end,
	})
	_net.on_change = function() refresh() end
end)()

-- ── volume ───────────────────────────────────────────────────
--  icon [██████] 074%   · drag/click the bar to set volume (bar and hover window)
--                       · click icon/number to mute · scroll ±2% · right-click slider popup
local _vol_val, _vol_muted = 0, false
local _vol_sink = ""
local _vol_dragging = false
local _vol_hovering, _vol_skip_slider = false, false
local VOL_HOVER_CELLS = 20

local VOL_RED, VOL_WHITE, VOL_ORANGE, VOL_BOOST = C.red, "#f2f5fb", "#f5933d", C.red
-- red (0 / muted) → white (30–60) → orange (80+), smoothly blended in between
-- shared by the volume and mic bars
-- red (0) → white (30–85) → `high` at 100 → redder past 100. Volume's `high` is orange, the mic's green.
local function level_color(v, muted, high)
	high = high or VOL_ORANGE
	if muted or v <= 0 then return VOL_RED end
	if v < 30 then return lerp_hex(VOL_RED, VOL_WHITE, v / 30) end
	if v <= 85 then return VOL_WHITE end
	if v < 100 then return lerp_hex(VOL_WHITE, high, (v - 85) / 15) end
	if v == 100 then return high end
	return lerp_hex(high, VOL_BOOST, (v - 100) / 50)
end
local function vol_shown() return TW.vol and TW.vol.value and TW.int(TW.vol) or _vol_val end
-- stay in "normal" mode until the shown level has drained to zero, then show the muted look
local function vol_silent()
	local v = TW.vol and TW.vol.value
	return (_vol_muted or _vol_val <= 0) and (v == nil or v <= 0.5)
end
local function vol_color() return level_color(vol_shown(), vol_silent()) end
-- how many "!" marks a boosted bar gets: one per 10% over 100, up to half the cells
local function vol_marks(cells, v)
	v = v or vol_shown()
	if v <= 100 then return nil end
	return math.min(math.ceil((v - 100) / 10), math.max(1, cells // 2))
end
-- 0% is silent too, so it looks exactly like muted
local function vol_icon()
	if vol_silent() then return ic(IC.vol_mute, C.red) end
	return ic(vol_shown() >= 50 and IC.vol_hi or IC.vol_lo, vol_color())
end
local function vol_bar(cells)
	if vol_silent() then
		return TW.muted_bar(cells or BAR_CELLS)
	end
	return bar(vol_shown(), vol_color(), cells, vol_marks(cells or BAR_CELLS))
end
local function vol_pct()
	if vol_silent() then return fg(C.red, "---%") end
	return fg(TW.col(vol_color(), TW.vol), dimz(string.format("%03d%%", math.min(999, vol_shown()))))
end

-- status line pieces
local _vol_icon_tb, _vol_bar_tb, _vol_pct_tb = textbox(), textbox(), textbox()
-- mic activity light: grey when quiet, green while you're talking, red when the mic is muted
local MIC = { tb = textbox(), speaking = false, muted = false, vol = 0, desc = "" }
-- the mic glyphs are wider than one character, so they get their own centred slot
MIC.ICON_W = 16
MIC.tb.forced_width, MIC.tb.align = MIC.ICON_W, "center"
-- muted = the very same mic glyph with a slash drawn over it (the font's own mic-slash glyph
-- is wider, which made the mic jump sideways when muting)
MIC.slashes = {}
function MIC.slashed(tb)
	-- wraps the icon; paints a slash over it while muted
	local w = wibox.widget.base.make_widget(tb)
	function w:fit(ctx, width, height) return wibox.widget.base.fit_widget(self, ctx, tb, width, height) end
	function w:layout(_, width, height) return { wibox.widget.base.place_widget_at(tb, 0, 0, width, height) } end
	function w:after_draw_children(_, cr, width, height)
		if not MIC.silent() then return end
		local cx, cy = width / 2, height / 2
		cr:set_line_cap(1) -- round
		cr:move_to(cx - 6, cy - 6.5); cr:line_to(cx + 6, cy + 6.5)
		cr:set_source(gears.color("#000000")); cr:set_line_width(4); cr:stroke_preserve()
		cr:set_source(gears.color(C.red)); cr:set_line_width(1.6); cr:stroke()
	end
	MIC.slashes[#MIC.slashes + 1] = w
	return w
end
MIC.box = wibox.widget({ MIC.slashed(MIC.tb), left = 3, right = 3, widget = wibox.container.margin })
-- 0% looks exactly like muted, but only once the shown level has drained to zero
-- (until the first pactl answer it is neither: a plain faint icon holds its place)
function MIC.silent()
	if not MIC.loaded or not (MIC.muted or MIC.vol <= 0) then return false end
	local v = MIC.tw and MIC.tw.value
	return v == nil or v <= 0.5
end
function MIC.render_icon()
	MIC.tb:set_markup(ic("\u{f130}", MIC.silent() and lerp_hex(C.red, "#000000", 0.35) or (MIC.speaking and C.green or C.empty)))
	for _, sl in ipairs(MIC.slashes) do sl:emit_signal("widget::redraw_needed") end
end
function MIC.render()
	MIC.render_icon()
	if MIC.render_card then MIC.render_card() end
	if MIC.silent() then
		MIC.level = 0
		if MIC.smooth_meter then MIC.smooth_meter() end
	end
	if MIC.draw_meter then MIC.draw_meter() end -- redraw only; smoothing happens per reading
end
function MIC.check_mute() -- reads mute state and level of the default mic
	awful.spawn.easy_async({ "sh", "-c", "LANG=C pactl get-source-mute @DEFAULT_SOURCE@; LANG=C pactl get-source-volume @DEFAULT_SOURCE@" }, function(out)
		if MIC.dragging then return end
		MIC.muted = out:find("Mute: yes") ~= nil
		MIC.vol = tonumber(out:match("(%d+)%%")) or MIC.vol
		MIC.loaded = true
		MIC.render()
	end)
end
function MIC.toggle_mute()
	if MIC.vol <= 0 then -- at 0% there's nothing to unmute: jump back to 100%
		MIC.muted, MIC.vol = false, 100
		MIC.render()
		awful.spawn.with_shell("pactl set-source-mute @DEFAULT_SOURCE@ 0; pactl set-source-volume @DEFAULT_SOURCE@ 100%")
		return
	end
	MIC.muted = not MIC.muted -- flip right away; pactl's change event confirms it
	TW.snd.play(MIC.muted and "mute" or "unmute")
	MIC.render()
	awful.spawn({ "pactl", "set-source-mute", "@DEFAULT_SOURCE@", "toggle" }, false)
end
function MIC.step(d)
	MIC.vol = math.max(0, math.min(150, MIC.vol + d))
	TW.snd.play(MIC.vol > 100 and "vol_boost" or ("vol" .. math.floor(MIC.vol / 10 + 0.5)), 0.04)
	MIC.render()
	awful.spawn({ "pactl", "set-source-volume", "@DEFAULT_SOURCE@", MIC.vol .. "%" }, false)
end
MIC.buttons = gears.table.join(
	awful.button({}, 1, function() MIC.toggle_mute() end),
	awful.button({}, 4, function() MIC.step(2) end),
	awful.button({}, 5, function() MIC.step(-2) end)
)
MIC.tb:buttons(MIC.buttons)
function MIC.follow()
	-- parec streams the default mic at 8 kHz into a tiny level detector that prints 1/0
	local script = gears.filesystem.get_configuration_dir() .. "scripts/mic_activity.py"
	awful.spawn.easy_async({ "pkill", "--full", "--uid", os.getenv("USER"),
		"^(/usr/bin/python3 /.*/scripts/mic_activity\\.py|/usr/bin/parec .*awesome-mic-light)" }, function()
		awful.spawn.with_line_callback({ "sh", "-c", "exec /usr/bin/parec --latency-msec=20 --raw --format=s16le --rate=8000 --channels=1 "
			.. "--client-name=awesome-mic-light -d @DEFAULT_SOURCE@ | exec /usr/bin/python3 " .. script }, {
			stdout = function(line)
				local lv, th, ra, room = line:match("^L (%S+) (%S+) (%S+) ?(%S*)")
				if lv then
					MIC.level, MIC.ratio = tonumber(lv) or 0, tonumber(ra) or MIC.ratio
					MIC.room = tonumber(room) or MIC.room
					-- while dragging, and briefly after dropping (until the detector has applied it),
					-- the marker stays where the pointer put it
					if not MIC.sense_dragging and now() > (MIC.sense_hold or 0) then MIC.thr = tonumber(th) or MIC.thr end
					if MIC.smooth_meter then MIC.smooth_meter() end
					if MIC.draw_meter then MIC.draw_meter() end
					return
				end
				local v = line == "1"
				if v ~= MIC.speaking then MIC.speaking = v; MIC.render() end
			end,
			exit = function()
				MIC.speaking = false; MIC.render()
				gears.timer.start_new(3, function() MIC.follow(); return false end)
			end,
		})
	end)
end
MIC.render()
MIC.check_mute()
MIC.follow()
local volwidget = wibox.widget({
	_vol_icon_tb, _vol_bar_tb, _vol_pct_tb,
	spacing = 6,
	layout = wibox.layout.fixed.horizontal,
})
-- key-press overlay + right-click slider popup
local _vol_overlay_tb, _vol_popup_tb = textbox(), textbox()
local function vol_line(cells) return vol_icon() .. " " .. vol_bar(cells) .. " " .. vol_pct() end
-- hover window pieces
local _vh_top, _vh_bar, _vh_pct, _vh_bottom = textbox(), textbox(), textbox(), textbox()

-- draws every volume piece from the tweened level (called each animation frame)
function TW.vol_draw()
	_vol_icon_tb:set_markup(vol_icon())
	_vol_bar_tb:set_markup(vol_bar(BAR_CELLS))
	_vol_pct_tb:set_markup(vol_pct())
	_vol_overlay_tb:set_markup(vol_line(16))
	_vol_popup_tb:set_markup(vol_line(16))
	_vh_bar:set_markup(vol_bar(VOL_HOVER_CELLS))
	_vh_pct:set_markup(vol_pct())
end
TW.vol = TW.new(function()
	TW.vol_draw()
	if MIC.on_vol_change then MIC.on_vol_change() end -- keep an open hover window in step with the drain
end, nil, 30)
-- placeholder until pactl answers (it can take a few seconds after a restart), so the
-- widget holds its place on the bar instead of popping in and shoving its neighbours
_vol_icon_tb:set_markup(ic(IC.vol_hi, C.faint))
_vol_bar_tb:set_markup(bar(0, C.muted, BAR_CELLS))
_vol_pct_tb:set_markup(fg(C.faint, "---%"))
local function update_vol_ui()
	-- mute drains the shown level to zero (and unmute fills it back to the real value),
	-- so the muted look only appears once the bar is actually empty
	local target = (_vol_muted or _vol_val <= 0) and 0 or _vol_val
	TW.vol.set(target, _vol_dragging, 0.18) -- fast for mute/unmute, normal ease otherwise
	TW.vol_draw()
	if MIC.on_vol_change then MIC.on_vol_change() end
end

-- set volume from a 0..1 fraction (drag/click on a bar); pactl only when the value changes
local _vol_last_sent = nil
local function vol_from_frac(f, final)
	local v = math.floor(f * 100 + 0.5)
	if _vol_muted then awful.spawn({ "pactl", "set-sink-mute", "@DEFAULT_SINK@", "0" }, false) end
	_vol_val, _vol_muted = v, false
	_vol_dragging = not final
	update_vol_ui()
	if v ~= _vol_last_sent then
		_vol_last_sent = v
		awful.spawn({ "pactl", "set-sink-volume", "@DEFAULT_SINK@", v .. "%" }, false)
	end
	if final then _vol_last_sent = nil end
end
make_draggable(_vol_bar_tb, BAR_CELLS, vol_from_frac)

local _vol_slider = wibox.widget({
	value = 0, maximum = 100,
	bar_height = 2,
	bar_color = C.faint, bar_active_color = C.pink,
	handle_color = C.bright, handle_shape = gears.shape.rectangle, handle_width = 6,
	forced_height = 14,
	widget = wibox.widget.slider,
})
local function popup_place(right)
	return function(p)
		local scr = awful.screen.focused()
		if scr and scr.mywibox then
			local bar_geo = scr.mywibox:geometry()
			local w = p.width or 260
			p.x = right and (bar_geo.x + bar_geo.width - w - 6) or (bar_geo.x + (bar_geo.width - w) / 2)
			p.y = bar_geo.y + bar_geo.height + 6
		end
	end
end
local _vol_overlay = awful.popup({
	visible = false, ontop = true, bg = C.bg, border_width = 0,
	shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 6) end,
	placement = popup_place(false),
	widget = { _vol_overlay_tb, margins = 10, widget = wibox.container.margin },
})
local _vol_overlay_timer = gears.timer({
	timeout = 1.6, single_shot = true,
	callback = function() _vol_overlay.visible = false end,
})
local _vol_popup = awful.popup({
	visible = false, ontop = true, bg = C.bg, border_width = 0,
	shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 6) end,
	placement = popup_place(true),
	widget = {
		{ _vol_popup_tb, _vol_slider, spacing = 6, layout = wibox.layout.fixed.vertical },
		margins = 10, widget = wibox.container.margin,
	},
})
_vol_slider:connect_signal("mouse::enter", function() _vol_hovering = true end)
_vol_slider:connect_signal("mouse::leave", function() _vol_hovering = false end)
_vol_slider:connect_signal("property::value", function()
	if _vol_skip_slider then _vol_skip_slider = false; return end
	TW.snd.play("vol" .. math.floor(_vol_slider.value / 10 + 0.5), 0.05)
	awful.spawn("pactl set-sink-volume @DEFAULT_SINK@ " .. math.floor(_vol_slider.value) .. "%", false)
	awful.spawn("pactl set-sink-mute @DEFAULT_SINK@ 0", false)
end)
_vol_popup:connect_signal("mouse::leave", function() _vol_popup.visible = false end)

function toggle_vol_popup()
	_vol_popup.visible = not _vol_popup.visible
end
function show_vol_overlay()
	if _vol_popup.visible then return end
	_vol_overlay.visible = true
	_vol_overlay_timer:again()
end
-- one read in flight at a time (a burst of events → one more read after it, not one each);
-- two plain pactl calls parsed here instead of a sh | head | awk | tr pipeline
local _vol_busy, _vol_again = false, false
function emit_volume()
	if _vol_busy then _vol_again = true; return end
	_vol_busy = true
	local vol_out, mute_out
	local function done()
		if not (vol_out and mute_out) then return end
		-- "Volume: front-left: 55705 /  85% / ..." → the first channel's percentage
		local vol = tonumber(vol_out:match("(%d+)%%")) or 0
		local muted = mute_out:find("yes") ~= nil
		awesome.emit_signal("signal::volume", vol, muted)
		_vol_busy = false
		if _vol_again then _vol_again = false; emit_volume() end
	end
	awful.spawn.easy_async({ "pactl", "get-sink-volume", "@DEFAULT_SINK@" }, function(out) vol_out = out; done() end)
	awful.spawn.easy_async({ "pactl", "get-sink-mute", "@DEFAULT_SINK@" }, function(out) mute_out = out; done() end)
end
local function update_sink_name()
	awful.spawn.easy_async_with_shell(
		"pactl list sinks | awk -v s=\"$(pactl get-default-sink)\" '$1==\"Name:\"{n=$2} $1==\"Description:\" && n==s{sub(/^[ \\t]*Description: /,\"\");print;exit}'",
		function(out) _vol_sink = out:gsub("%s+$", "") end
	)
end

awesome.connect_signal("signal::volume", function(vol, muted)
	-- sounds for real changes only (not the first reading, not the drag: that ticks itself)
	if TW.vol_seen and not _vol_dragging then
		if muted ~= TW.vol_seen.muted then TW.snd.play(muted and "mute" or "unmute")
		elseif vol ~= TW.vol_seen.vol and not muted then
			TW.snd.play(vol > 100 and "vol_boost" or ("vol" .. math.floor(math.min(vol, 100) / 10 + 0.5)), 0.04)
		end
	end
	TW.vol_seen = { vol = vol, muted = muted }
	if _vol_dragging then return end -- don't fight the pointer while dragging
	_vol_val, _vol_muted = vol, muted
	update_vol_ui()
	if not _vol_hovering and _vol_slider.value ~= vol then
		_vol_skip_slider = true
		_vol_slider.value = math.min(vol, 100)
	end
end)
awesome.connect_signal("widget::volume", function()
	gears.timer.start_new(0.12, function() emit_volume(); return false end)
	show_vol_overlay()
end)

do
	local sink_changed = gears.timer({ timeout = 0.04, single_shot = true, callback = emit_volume })
	local source_changed = gears.timer({ timeout = 0.04, single_shot = true, callback = MIC.check_mute })
	TW.follow({ "env", "LC_ALL=C", "/usr/bin/pactl", "subscribe" }, function(line)
		if line:find("on source #", 1, true) then source_changed:again()
		elseif line:find("on sink #", 1, true) then sink_changed:again()
		elseif line:find("on server", 1, true) then
			update_sink_name()
			sink_changed:again()
			source_changed:again()
		end
	end, 3)
end

local vol_buttons = gears.table.join(
	awful.button({}, 1, function()
		if _vol_val <= 0 then -- at 0% there's nothing to unmute: jump back to a sane default
			awful.spawn.with_shell("pactl set-sink-mute @DEFAULT_SINK@ 0; pactl set-sink-volume @DEFAULT_SINK@ 85%")
		else
			awful.spawn("pactl set-sink-mute @DEFAULT_SINK@ toggle", false)
		end
	end),
	awful.button({}, 3, function() toggle_vol_popup() end),
	awful.button({}, 4, function() awful.spawn("pactl set-sink-volume @DEFAULT_SINK@ +2%", false) end),
	awful.button({}, 5, function() awful.spawn("pactl set-sink-volume @DEFAULT_SINK@ -2%", false) end)
)
_vol_icon_tb:buttons(vol_buttons)
_vol_pct_tb:buttons(vol_buttons)
_vol_bar_tb:buttons(gears.table.join(
	awful.button({}, 4, function() awful.spawn("pactl set-sink-volume @DEFAULT_SINK@ +2%", false) end),
	awful.button({}, 5, function() awful.spawn("pactl set-sink-volume @DEFAULT_SINK@ -2%", false) end)
))
emit_volume()
update_sink_name()

-- volume + mic share one hover target on the bar
MIC.volgroup = wibox.widget({ interactive(volwidget), interactive(MIC.box, 0), layout = wibox.layout.fixed.horizontal })
-- mic row in the hover window: click "mic" to mute, drag/scroll the bar for the level
MIC.card_icon, MIC.card_bar, MIC.card_pct, MIC.card_name = textbox(), textbox(), textbox(), textbox()
MIC.card_icon.forced_width, MIC.card_icon.align = MIC.ICON_W, "center"
do
	local probe = wibox.widget({ font = FONT, text = string.rep("0", 20), widget = wibox.widget.textbox })
	local cw = (probe:get_preferred_size(screen.primary) or 140) / 20
	MIC.card_label = wibox.widget({
		MIC.slashed(MIC.card_icon),
		{ markup = fg(C.muted, " mic"), font = FONT, widget = wibox.widget.textbox },
		forced_width = math.floor(cw * 9 + 0.5),
		layout = wibox.layout.fixed.horizontal,
	})
end
MIC.card_label:buttons(MIC.buttons)
MIC.card_pct:buttons(MIC.buttons)
MIC.card_bar:buttons(gears.table.join(
	awful.button({}, 4, function() MIC.step(2) end),
	awful.button({}, 5, function() MIC.step(-2) end)
))
function MIC.render_card()
	if not MIC.tw then MIC.tw = TW.new(function() MIC.draw_level() end, nil, 30) end
	-- mute drains the shown level to zero and unmute fills it back to the real value;
	-- the muted bar/---% only appear once it lands at zero
	local target = (MIC.muted or MIC.vol <= 0) and 0 or MIC.vol
	MIC.tw.set(target, MIC.dragging, 0.18)
	MIC.draw_level()
end
function MIC.draw_level()
	local v = MIC.tw.value and TW.int(MIC.tw) or MIC.vol
	local col = level_color(v, MIC.silent(), C.green) -- volume's scale, with green instead of orange
	local icol = MIC.silent() and C.red or (MIC.speaking and C.green or C.muted)
	MIC.card_icon:set_markup(ic("\u{f130}", icol))
	if MIC.silent() then
		MIC.card_bar:set_markup(TW.muted_bar(VOL_HOVER_CELLS))
		MIC.card_pct:set_markup(fg(C.red, "---%"))
	else
		MIC.card_bar:set_markup(bar(v, col, VOL_HOVER_CELLS, vol_marks(VOL_HOVER_CELLS, v)))
		MIC.card_pct:set_markup(fg(TW.col(col, MIC.tw), dimz(string.format("%03d%%", math.min(999, v)))))
	end
	MIC.card_name:set_markup(fg(C.muted, pad("", 9) .. esc(MIC.desc)))
	MIC.render_icon() -- follow the drain frame by frame (slash/red only once silent)
	if MIC.draw_meter then MIC.draw_meter() end
end
MIC.render_card()

-- live input meter with the speech threshold marked "│"; drag to move the threshold
-- (the light turns green when your voice goes past it)
MIC.level, MIC.thr, MIC.ratio = 0, 0.65, 1.8
MIC.sense_label, MIC.sense_bar, MIC.sense_pct = textbox(), textbox(), textbox()
MIC.sense_label:set_markup(fg(C.muted, pad("", 3) .. "sense" .. pad("", 1)))
MIC.sense_label.forced_width = MIC.card_label.forced_width
-- sensitivity is yellow, turning orange when it's set very high (> 75 %)
-- sensitivity in %: how close the threshold sits to your room's noise level
-- (right on top of it = 100 %, at the very top of the meter = 0 %)
function MIC.sens()
	local room, thr = MIC.room or 0.5, MIC.thr_s or MIC.thr or 0.65
	if room >= 1 then return 0 end
	return math.max(0, math.min(100, math.floor((1 - (thr - room) / (1 - room)) * 100 + 0.5)))
end
function MIC.sense_col(sens)
	return (sens or MIC.sens()) > 75 and VOL_ORANGE or C.yellow
end
function MIC.meter_cell(exact, i, col, track)
	local amount = exact - i + 1
	if amount >= 0.92 then return fg(col, "█") end
	if amount >= 0.25 then return fg(col, amount >= 0.64 and "▓" or "▒") end
	return fg(track, "░")
end
-- smoothed like a VU meter (jumps up quickly, falls back gently); the threshold marker
-- glides instead of jumping when the room level is re-measured
function MIC.smooth_meter()
	if not MIC.level_tween then
		MIC.level_tween = TW.new(function() MIC.lv_s = MIC.level_tween.value; MIC.draw_meter() end, nil, 60)
		MIC.threshold_tween = TW.new(function() MIC.thr_s = MIC.threshold_tween.value; MIC.draw_meter() end, nil, 60)
	end
	local lv = MIC.silent() and 0 or MIC.level or 0
	MIC.level_tween.set(lv, not (MIC.pop and MIC.pop.visible), lv > (MIC.lv_s or 0) and 0.12 or 0.25)
	MIC.threshold_tween.set(MIC.thr or 0.65, MIC.sense_dragging or not (MIC.pop and MIC.pop.visible), 0.25)
end
function MIC.draw_meter()
	if not (MIC.pop and MIC.pop.visible) then return end
	local cells = VOL_HOVER_CELLS
	local sens = MIC.sens()
	if MIC.silent() then -- nothing to measure while muted: same hatched bar and ---% as the level
		MIC.lv_s = 0
		MIC.sense_pct:set_markup(fg(C.red, "---%"))
		MIC.sense_bar:set_markup(TW.muted_bar(cells))
		return
	end
	MIC.sense_pct:set_markup(fg(MIC.sense_col(sens), dimz(string.format("%03d%%", sens))))
	local fill = (MIC.lv_s or 0) * cells
	local mark = math.max(1, math.min(cells, math.floor((MIC.thr_s or MIC.thr) * cells + 0.5)))
	local col = MIC.speaking and C.green or C.lavender
	local dim, br = lerp_hex(col, "#000000", 0.66), lerp_hex(col, "#000000", 0.45)
	local out = {}
	for i = 1, cells do
		if i == mark then out[i] = fg(MIC.sense_dragging and C.bright or MIC.sense_col(sens), "│")
		else out[i] = MIC.meter_cell(fill, i, col, dim) end
	end
	MIC.sense_bar:set_markup(fg(br, "[") .. table.concat(out) .. fg(br, "]"))
end

-- Read-only system output meter. The capture runs while the volume card is open.
MIC.output = { label = textbox(), bar = textbox(), pct = textbox(), level = 0, peak = 0 }
do
	local sound = MIC.output
	local Gio = require("lgi").Gio
	local script = gears.filesystem.get_configuration_dir() .. "scripts/system_sound.py"
	sound.label:set_markup(fg(C.muted, pad("system", 9)))
	sound.label.forced_width = MIC.card_label.forced_width
	function sound.draw()
		local cells = VOL_HOVER_CELLS
		if vol_silent() then
			sound.bar:set_markup(TW.muted_bar(cells))
			sound.pct:set_markup(fg(C.red, "---%"))
			return
		end
		local col = sound.peak > 0.92 and C.yellow or C.cyan
		local fill = sound.level * cells
		local marker = math.floor(sound.peak * cells + 0.5)
		local dim = lerp_hex(col, C.bg, 0.66)
		local edge = lerp_hex(col, C.bg, 0.45)
		local out = { fg(edge, "[") }
		for i = 1, cells do
			if i == marker and marker > fill + 0.25 then out[#out + 1] = fg(C.grey, "│")
			else out[#out + 1] = MIC.meter_cell(fill, i, col, dim) end
		end
		out[#out + 1] = fg(edge, "]")
		sound.bar:set_markup(table.concat(out))
		sound.pct:set_markup(sound.ready and fg(col, dimz(string.format("%03d%%", math.floor(sound.level * 100 + 0.5)))) or fg(C.muted, "---%"))
	end
	local tween
	tween = TW.new(function()
		sound.level = tween.value
		sound.draw()
	end, nil, 60)
	local retry = gears.timer({ timeout = 2, single_shot = true, callback = function() sound.start() end })
	function sound.start()
		if sound.child then return end
		sound.open = true
		local pid, _, stdin, stdout = awesome.spawn({ "/usr/bin/python3", script }, false, true, true, false)
		if type(pid) ~= "number" then retry:again(); return end
		local control = Gio.UnixOutputStream.new(stdin, true)
		sound.child = control
		awful.spawn.read_lines(Gio.UnixInputStream.new(stdout, true), function(line)
			if sound.child ~= control then return end
			local value = tonumber(line)
			if not value then return end
			value = math.max(0, math.min(1, value))
			if _vol_muted or _vol_val <= 0 then value = 0 end
			sound.ready = true
			sound.peak = math.max(value, sound.peak - 0.018)
			tween.set(value, false, value > sound.level and 0.11 or 0.23)
			sound.draw()
		end, function()
			if sound.child ~= control then return end
			control:close()
			sound.child, sound.ready, sound.level, sound.peak = nil, false, 0, 0
			tween.set(0, true)
			sound.draw()
			if sound.open then retry:again() end
		end, true)
	end
	function sound.stop()
		sound.open = false
		if retry.started then retry:stop() end
		local child = sound.child
		sound.child, sound.ready, sound.level, sound.peak = nil, false, 0, 0
		tween.set(0, true)
		if child then child:close() end
		sound.draw()
	end
	awesome.connect_signal("exit", sound.stop)
	sound.draw()
end

-- hover window: title, the draggable level bar, then device / format / per-app / mic details
local _vol_hover = new_popup(wibox.widget({ wibox.widget({
	_vh_top,
	{
		{ markup = fg(C.muted, pad("level", 9)), font = FONT, widget = wibox.widget.textbox },
		_vh_bar,
		_vh_pct,
		spacing = 6,
		layout = wibox.layout.fixed.horizontal,
	},
	{ MIC.output.label, MIC.output.bar, MIC.output.pct, spacing = 6, layout = wibox.layout.fixed.horizontal },
	_vh_bottom,
	{ MIC.card_label, MIC.card_bar, MIC.card_pct, spacing = 6, layout = wibox.layout.fixed.horizontal },
	{ MIC.sense_label, MIC.sense_bar, MIC.sense_pct, spacing = 6, layout = wibox.layout.fixed.horizontal },
	MIC.card_name,
	spacing = 2,
	layout = wibox.layout.fixed.vertical,
	-- a fixed width (the bar row's 36 cells): long device / port names are cut, never widen it
}), strategy = "exact", widget = wibox.container.constraint,
	width = math.ceil((9 + VOL_HOVER_CELLS + 2 + 1 + 4) * wibox.widget({ font = FONT, text = string.rep("x", 20),
		widget = wibox.widget.textbox }):get_preferred_size(screen.primary) / 20) + 8 }))
make_draggable(MIC.card_bar, VOL_HOVER_CELLS, function(f, final)
	local v = math.floor(f * 100 + 0.5)
	MIC.dragging = not final
	if MIC.muted then MIC.muted = false; awful.spawn({ "pactl", "set-source-mute", "@DEFAULT_SOURCE@", "0" }, false) end
	if v ~= MIC.vol or final then
		MIC.vol = v
		awful.spawn({ "pactl", "set-source-volume", "@DEFAULT_SOURCE@", v .. "%" }, false)
	end
	MIC.render()
end, _vol_hover)
MIC.pop = _vol_hover
make_draggable(MIC.sense_bar, VOL_HOVER_CELLS, function(f, final)
	MIC.sense_dragging = not final
	MIC.thr, MIC.thr_s = f, f
	MIC.smooth_meter()
	MIC.draw_meter()
	if final then -- the detector converts this position into its sensitivity and saves it
		MIC.sense_hold = now() + 0.8
		local fh = io.open(gears.filesystem.get_cache_dir() .. "mic_sensitivity", "w")
		if fh then fh:write(string.format("pos %.3f\n", f)); fh:close() end
	end
end, _vol_hover)

make_draggable(_vh_bar, VOL_HOVER_CELLS, vol_from_frac, _vol_hover)
_vh_bar:buttons(gears.table.join(
	awful.button({}, 4, function() awful.spawn("pactl set-sink-volume @DEFAULT_SINK@ +2%", false) end),
	awful.button({}, 5, function() awful.spawn("pactl set-sink-volume @DEFAULT_SINK@ -2%", false) end)
))
do
	local VH_WIDTH = 9 + VOL_HOVER_CELLS + 2 + 1 + 4 -- characters in the bar row, to size rules
	local VD = nil -- latest details from pactl (json)
	local function fit(str, n) -- utf-8 safe truncate with an ellipsis
		local t = chars(str or "")
		if #t <= n then return str or "" end
		return table.concat(t, "", 1, n - 1) .. "…"
	end
	local function pct_of(vol) -- first channel's percentage from a pactl json volume table
		for _, ch in pairs(vol or {}) do return tonumber((ch.value_percent or ""):match("%d+")) or 0, ch.db end
		return 0
	end
	-- device details: the output's JSON every few seconds; the mic's (a big list) only when
	-- the window opens. Decoding JSON in Lua is slow, so this is kept to a minimum.
	local function poll(with_sources)
		awful.spawn.easy_async({ "sh", "-c", "pactl get-default-sink; pactl get-default-source; pactl -f json list sinks; echo; "
			.. (with_sources and "pactl -f json list sources; echo" or "echo") },
			function(out)
				local l = {}
				for line in out:gmatch("[^\n]+") do l[#l + 1] = line end
				local d = { sink = l[1], source = l[2] }
				d.sinks = json.decode(l[3] or "") or {}
				d.sources = with_sources and (json.decode(l[4] or "") or {}) or (VD and VD.sources or {})
				local changed = VD and VD.sink ~= d.sink
				VD = d
				if changed and MIC.output.open then MIC.output.stop(); MIC.output.start() end
				if _vol_hover.visible and _vol_hover._refresh then _vol_hover._refresh() end
			end)
	end
	local function details()
		local L = {}
		if not VD then
			-- not read yet: the same rows as the real thing, shimmering, so the window is its
			-- final size from the first open after a restart
			local sh = TW.shimmer
			MIC.card_name:set_markup(pad("", 9) .. sh(20, 9))
			return { tip_row("channels", sh(24, 0)), tip_row("gain", sh(9, 3)), RULE,
				tip_row("output", sh(VH_WIDTH - 12, 5)), tip_row("port", sh(22, 7)),
				tip_row("format", sh(VH_WIDTH - 14, 9)), RULE }
		end
		local sink
		for _, s in ipairs(VD.sinks) do if s.name == VD.sink then sink = s end end
		if sink then
			-- channels and balance
			local chs = {}
			for name, ch in pairs(sink.volume or {}) do
				local short = name:gsub("front%-", ""):gsub("left", "L"):gsub("right", "R"):gsub("mono", "M")
				chs[#chs + 1] = { short, tonumber((ch.value_percent or ""):match("%d+")) or 0 }
			end
			table.sort(chs, function(a, b) return a[1] < b[1] end)
			local bal = tonumber(sink.balance) or 0
			-- a centred sink has every channel at the master level, so use the live value
			-- (it changes instantly while scrolling/dragging; pactl's copy lags behind)
			if math.abs(bal) < 0.01 then for _, c in ipairs(chs) do c[2] = _vol_val end end
			local parts = {}
			for _, c in ipairs(chs) do parts[#parts + 1] = fg(C.muted, c[1] .. " ") .. fg(C.text, c[2] .. "%") end
			local baltxt = math.abs(bal) < 0.01 and fg(C.green, "centred")
				or fg(C.yellow, string.format("%d%% %s", math.floor(math.abs(bal) * 100 + 0.5), bal < 0 and "left" or "right"))
			L[#L + 1] = tip_row("channels", table.concat(parts, fg(C.faint, " · ")) .. fg(C.faint, " · ") .. baltxt)
			-- PulseAudio's software volume is cubic: gain = 60·log10(level)
			local db = _vol_val > 0 and string.format("%.2f dB", 60 * math.log(_vol_val / 100, 10)) or "-∞ dB"
			L[#L + 1] = tip_row("gain", fg(C.text, db) .. fg(C.muted, _vol_muted and " · muted" or ""))
			L[#L + 1] = tip_rule()
			local desc_ = (sink.description or ""):gsub("%b()", ""):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
			L[#L + 1] = tip_row("output", fg(C.text, esc(fit(desc_, VH_WIDTH - 9))))
			local active, others = nil, {}
			for _, port in ipairs(sink.ports or {}) do
				if port.name == sink.active_port then active = port.description
				else others[#others + 1] = port.description end
			end
			if active then
				local also = #others > 0 and ("  (also " .. table.concat(others, ", ") .. ")") or ""
				also = fit(also, math.max(0, VH_WIDTH - 9 - utf8.len(active)))
				L[#L + 1] = tip_row("port", fg(C.accent, esc(fit(active, VH_WIDTH - 9))) .. fg(C.muted, esc(also)))
			end
			local fmt, chn, rate = (sink.sample_specification or ""):match("(%S+)%s+(%d+)ch%s+(%d+)Hz")
			if fmt then
				L[#L + 1] = tip_row("format", fg(C.text, fmt) .. fg(C.faint, " · ") .. fg(C.text, chn .. "ch")
					.. fg(C.faint, " · ") .. fg(C.text, string.format("%g kHz", tonumber(rate) / 1000))
					) -- (no latency: PulseAudio's figure is its timer-based buffer — up to ~2 s while
					--  something plays — not the delay you hear; each app asks for, and gets, its own)
			end
		end
		L[#L + 1] = tip_rule()
		for _, src in ipairs(VD.sources) do
			if src.name == VD.source then
				MIC.desc = (src.description or ""):gsub("%s+Mono$", ""):gsub("%s+Analog.*$", "")
				MIC.card_name:set_markup(fg(C.muted, pad("", 9) .. esc(MIC.desc)))
			end
		end
		return L
	end
	local function render_rules(lines)
		local rule = fg("#3a4252", string.rep("─", VH_WIDTH))
		for k, l in ipairs(lines) do if l == RULE then lines[k] = rule end end
		return table.concat(lines, "\n")
	end
	local poll_timer = gears.timer({ timeout = 4, callback = function() poll(false) end })
	_vh_top:buttons(vol_buttons) -- the icon/title row mutes and unmutes, same as on the bar
	local function render_text()
		_vh_top:set_markup(render_rules({ tip_title(vol_icon(), "Volume",
			vol_silent() and fg(C.red, "muted") or fg(vol_color(), vol_shown() .. "%")), RULE }))
		local L = details()
		table.insert(L, 1, RULE)
		_vh_bottom:set_markup(render_rules(L))
	end
	-- called from update_vol_ui on every level/mute change, so the open window is always live
	-- (gain and channels are computed from the live level; no pactl round trip needed)
	function MIC.on_vol_change()
		if not _vol_hover.visible then return end
		render_text()
		MIC.output.draw()
	end
	TW.vol_hover = _vol_hover -- (testing)
	attach_popup({ MIC.volgroup }, _vol_hover, {
		on_show = function() poll(true); poll_timer:again(); MIC.check_mute(); MIC.output.start() end,
		on_hide = function() poll_timer:stop(); MIC.output.stop() end,
		refresh = function()
			render_text()
			update_vol_ui()
		end,
	})
end

-- ── now playing ──────────────────────────────────────────────
--  ⏮ ⏯ ⏭  artist – title (scrolls)
--  * event driven (playerctl --follow), position polled once a second while playing
--  * fixed width, never hides; hover shows a card with album art
local NP_WIDTH = 24   -- characters of artist/title shown (exactly fits "nothing is playing rn...")
local NP_BAR = 5      -- progress bar cells
local MI = {
	prev = "\u{f048}", play = "\u{f040a}", pause = "\u{f04c}", next = "\u{f051}",
	note = "\u{f001}", spotify = "\u{f1bc}", firefox = "\u{f269}", chrome = "\u{f268}",
}
local function player_style(name)
	local n = (name or ""):lower()
	if n:find("spotify") then return MI.spotify, C.green end
	if n:find("firefox") or n:find("zen") or n:find("librewolf") then return MI.firefox, C.peach end
	if n:find("chrom") or n:find("brave") or n:find("vivaldi") or n:find("edge") then return MI.chrome, C.yellow end
	return MI.note, C.lavender
end
local function mmss(sec)
	sec = math.max(0, math.floor(tonumber(sec) or 0))
	local m = math.min(99, math.floor(sec / 60))
	return string.format("%02d:%02d", m, sec % 60)
end

local _np = {
	status = "", player = "", instance = "", artist = "", title = "", album = "", art = "",
	len = 0, pos = 0, cells = {}, key = "",
}

local _seeking = false -- true while dragging the card's progress bar
local _np_player = textbox()
-- the transport controls are drawn, not font glyphs: the icon fonts' play / pause / skip come
-- from different sets (different sizes, baselines, and the play one overflows its box), so these
-- share one height and one centre line, pixel-snapped
function TW.np_icon(kind)
	local w = wibox.widget.base.make_widget()
	w._kind, w._col = kind, C.faint
	local main = kind == "play" -- (the toggle: play / pause)
	function w:fit(_, _, h) return main and 13 or 11, h end
	function w:set(k, col)
		if self._kind == k and self._col == col then return end
		self._kind, self._col = k, col
		self:emit_signal("widget::redraw_needed")
	end
	-- a triangle with softly rounded corners: the path, filled and stroked with a round join
	local function tri(cr, x, y, tw, th, dir)
		local x1 = dir > 0 and x or x + tw
		cr:move_to(x1, y); cr:line_to(x1 + dir * tw, y + th / 2); cr:line_to(x1, y + th); cr:close_path()
	end
	function w:draw(_, cr, width, height)
		local k, col = self._kind, self._col
		cr:set_source(gears.color(main and lerp_hex(col, C.bright, 0.35) or col))
		cr:set_line_join("ROUND")
		cr:set_line_width(1.6)
		local cy = math.floor(height / 2) + 0.5
		if k == "play" then -- 10 tall, 9 wide (incl. the rounding), optically nudged right
			tri(cr, math.floor((width - 8) / 2) + 1.3, cy - 4.5, 7.2, 9, 1)
			cr:fill_preserve(); cr:stroke()
		elseif k == "pause" then -- two rounded bars, the play's height
			local x = math.floor((width - 8) / 2)
			for _, bx in ipairs({ x, x + 5 }) do
				cr:save(); cr:translate(bx, cy - 5); gears.shape.rounded_rect(cr, 3, 10, 1); cr:fill(); cr:restore()
			end
		else -- prev / next: a smaller triangle against a bar, 8 tall
			local x = math.floor((width - 8) / 2)
			if k == "prev" then
				cr:rectangle(x, cy - 4, 2, 8); cr:fill()
				tri(cr, x + 2.8, cy - 3.3, 4.4, 6.6, -1); cr:fill_preserve(); cr:stroke()
			else
				tri(cr, x + 0.8, cy - 3.3, 4.4, 6.6, 1); cr:fill_preserve(); cr:stroke()
				cr:rectangle(x + 6, cy - 4, 2, 8); cr:fill()
			end
		end
	end
	return w
end
local _np_prev, _np_toggle, _np_next = TW.np_icon("prev"), TW.np_icon("play"), TW.np_icon("next")
local _np_text = textbox()
local _np_prog = textbox()
-- fixed width in pixels for NP_WIDTH characters of the bar font
local _np_char_w = (function()
	local probe = wibox.widget({ font = FONT, text = string.rep("0", 20), widget = wibox.widget.textbox })
	local w = probe:get_preferred_size(screen.primary)
	return (w or 140) / 20
end)()
-- smooth, continuous pixel scrolling (only scrolls when the text doesn't fit)
local _np_scroller = wibox.widget({
	_np_text,
	forced_width = math.floor(_np_char_w * NP_WIDTH + 0.5),
	-- 1px per frame: as smooth as it gets, and the bar only redraws 20x/s while scrolling
	fps = 20,
	speed = 20,
	extra_space = 0, -- the separator is part of the text itself
	step_function = wibox.container.scroll.step_functions.linear_increase,
	layout = wibox.container.scroll.horizontal,
})
-- paints the bar background over the edges as a gradient, so scrolling text fades in/out
local lgi_cairo = require("lgi").cairo
local FADE_PX = 14
local _np_faded = wibox.widget.base.make_widget(_np_scroller)
function _np_faded:fit(ctx, w, h) return wibox.widget.base.fit_widget(self, ctx, _np_scroller, w, h) end
function _np_faded:layout(_, w, h) return { wibox.widget.base.place_widget_at(_np_scroller, 0, 0, w, h) } end
-- the text width and the gradient are cached: this runs on every scroll frame
_np_text:connect_signal("widget::layout_changed", function() _np_faded._tw = nil end)
function _np_faded:after_draw_children(_, cr, w, h)
	if not self._tw then self._tw = _np_text:get_preferred_size(screen.primary) or 0 end
	if self._tw <= w then return end -- fits: nothing scrolls, nothing to fade
	if self._pat_w ~= w then
		local pat = lgi_cairo.LinearPattern(0, 0, w, 0)
		local e = FADE_PX / w
		pat:add_color_stop_rgba(0, 0, 0, 0, 1)
		pat:add_color_stop_rgba(e, 0, 0, 0, 0)
		pat:add_color_stop_rgba(1 - e, 0, 0, 0, 0)
		pat:add_color_stop_rgba(1, 0, 0, 0, 1)
		self._pat, self._pat_w = pat, w
	end
	cr:set_source(self._pat)
	cr:rectangle(0, 0, w, h)
	cr:fill()
end
-- on the bar: controls + scrolling text only (player, progress and length live in the hover card)
_np.controls = wibox.widget({
	interactive(_np_prev, 3), interactive(_np_toggle, 3), interactive(_np_next, 3),
	spacing = 1, layout = wibox.layout.fixed.horizontal,
})
local nowplaying = wibox.widget({
	_np.controls,
	_np_faded,
	spacing = 6,
	layout = wibox.layout.fixed.horizontal,
})
-- (for vido's REC badge: it borrows width from the scroller, so nothing else on the bar moves)
TW.np_layout, TW.np_scroller, TW.np_base_w = nowplaying, _np_scroller, _np_scroller.forced_width

-- coloured characters: artist in pink, title bright, separator muted
local function np_build_cells()
	local cells, playing = {}, _np.status == "Playing"
	local acol = playing and C.blue or lerp_hex(C.blue, "#000000", 0.4)
	local tcol = playing and C.bright or C.muted
	local function add(str, col)
		for _, ch in ipairs(chars(str)) do
			local u = #cells + 1
			-- u: position in one loop unit (copies share it); lock: when the decode settles here
			cells[u] = { ch, col, u = u, lock = math.min(0.9, (u - 1) * 0.028) + math.random() * 0.14 }
		end
	end
	if _np.artist ~= "" then add(_np.artist, acol); add(" – ", C.muted) end
	add(_np.title, tcol)
	-- one loop unit = text + separator; repeat it until it overflows the widget so the
	-- scroller always has something to move, and the wrap-around always looks the same
	add("  ·  ", C.faint)
	local unit, n = #cells, #cells
	_np.unit = unit
	while n > 0 and n <= NP_WIDTH do
		for i = 1, unit do cells[#cells + 1] = cells[i] end
		n = #cells
	end
	_np.cells = cells
end
-- text effects, all in ascii: a "decode" when the track changes (each character cycles
-- through glyphs and locks in, left to right), and while playing an occasional soft
-- ripple of light running along the text with a one-character glitch riding on it
_np.fx = { t_decode = nil, t_ripple = nil, glitch = nil }
_np.fx.glyphs = chars("#%&@$*+=-:;/\\|<>?!~^")
-- while playing, two more effects run on the scrolling title:
--   strobe   evenly spaced characters light up bright + bold, and the light travels the
--            opposite way to the scroll (left→right while the text drifts right→left)
--   glitch   now and then 1–2 characters flicker through glyphs for a few frames,
--            bold accent on a dark cell so they actually catch the eye
_np.fx.STROBE_GAP, _np.fx.STROBE_SPEED = 11, 9 -- cells between lights, cells per second
_np.fx.glitches = {}
local function np_render_text()
	if _np.status == "" then return end -- idle: the plain "nothing playing" stays as it is
	local fx, t = _np.fx, now()
	local decoding = fx.t_decode and (t - fx.t_decode) < 1.2
	local band = fx.t_ripple and ((t - fx.t_ripple) * 26 - 6) or nil
	local playing = _np.status == "Playing"
	local gap, head = fx.STROBE_GAP, t * fx.STROBE_SPEED
	local glitched = {}
	for _, g in ipairs(fx.glitches) do glitched[g.pos] = true end
	-- runs of identical style become one span
	local out, run_key, run, run_attr = {}, nil, {}, nil
	local function flush()
		if run_key then out[#out + 1] = "<span " .. run_attr .. ">" .. esc(table.concat(run)) .. "</span>" end
	end
	for i, c in ipairs(_np.cells) do
		local ch, col = c[1], c[2]
		local bold, bgc = false, nil
		if ch ~= " " then
			if decoding and c.lock and (t - fx.t_decode) < c.lock then
				ch = _np.fx.glyphs[math.random(#_np.fx.glyphs)]
				col = lerp_hex(C.accent, "#000000", 0.35)
			else
				if playing then
					local d = (i - head) % gap
					local k = math.max(0, 1 - math.min(d, gap - d) / 2)
					-- the rest sits a touch dimmer so the travelling lights read clearly
					col = lerp_hex(lerp_hex(col, "#000000", 0.3), "#ffffff", k * 0.95)
					bold = k > 0.4
				end
				if band then
					local d = math.abs((c.u or i) - band)
					if d < 3.5 then col = lerp_hex(col, C.bright, (1 - d / 3.5) * 0.55) end
					if fx.glitch and (c.u or i) == fx.glitch then glitched[i] = true end
				end
				if glitched[i] then
					ch = _np.fx.glyphs[math.random(#_np.fx.glyphs)]
					col, bold, bgc = lerp_hex(C.accent, C.bright, 0.35), true, C.deep
				end
			end
		end
		local key = col .. (bold and "b" or "") .. (bgc or "")
		if key ~= run_key then
			flush()
			run_key, run = key, {}
			run_attr = "foreground='" .. col .. "'" .. (bold and " weight='heavy'" or "") .. (bgc and (" background='" .. bgc .. "'") or "")
		end
		run[#run + 1] = ch
	end
	flush()
	_np_text:set_markup(table.concat(out))
	if playing then _np_scroller:continue() else _np_scroller:pause() end
end
-- one 15 fps clock: runs while playing (strobe + glitches) or while an effect finishes
_np.fx.clock = gears.timer({ timeout = 1 / 15, callback = function()
	local fx, t = _np.fx, now()
	local playing = _np.status == "Playing"
	local busy = playing
	if fx.t_decode and t - fx.t_decode < 1.2 then busy = true else fx.t_decode = nil end
	if fx.t_ripple then
		local band = (t - fx.t_ripple) * 26 - 6
		if band > (_np.unit or 0) + 6 then fx.t_ripple, fx.glitch = nil, nil else busy = true end
		if fx.glitch and math.random() < 0.2 then fx.glitch = nil end
	end
	-- age out glitches; spawn new ones now and then
	for k = #fx.glitches, 1, -1 do if fx.glitches[k].till < t then table.remove(fx.glitches, k) end end
	if playing and _np.cells and #_np.cells > 0 and math.random() < 0.09 then
		for _ = 1, math.random(1, 2) do
			local pos = math.random(#_np.cells)
			if _np.cells[pos][1] ~= " " then
				fx.glitches[#fx.glitches + 1] = { pos = pos, till = t + 0.15 + math.random() * 0.25 }
			end
		end
	end
	if #fx.glitches > 0 then busy = true end
	if _np.cells then np_render_text() end
	if not busy then _np.fx.clock:stop() end
end })
function _np.fx.decode()
	if _np.status == "" then return end
	_np.fx.t_decode = now()
	if not _np.fx.clock.started then _np.fx.clock:start() end
end
function _np.fx.ripple()
	if _np.status ~= "Playing" or _np.fx.t_decode then return end
	_np.fx.t_ripple = now()
	-- sometimes one character near the start of the wave flickers into a glyph
	if math.random() < 0.6 and (_np.unit or 0) > 4 then _np.fx.glitch = math.random(2, (_np.unit or 3) - 1) end
	if not _np.fx.clock.started then _np.fx.clock:start() end
end
-- a ripple every 6–11 s while playing
;(function()
	local tm
	tm = gears.timer({ timeout = 8, autostart = true, callback = function()
		_np.fx.ripple()
		tm.timeout = 6 + math.random() * 5
		tm:again()
	end })
end)()
local function np_render_progress()
	if _np.status == "" then
		_np_prog:set_markup(bar(0, C.muted, NP_BAR) .. " " .. fg(C.faint, "--:--"))
		return
	end
	local playing = _np.status == "Playing"
	local col = playing and C.green or C.yellow
	local pct = _np.len > 0 and (_np.pos / _np.len * 100) or 0
	-- some players (browsers) report neither length nor position
	local t = (_np.len > 0 or _np.pos >= 1) and fg(playing and C.text or C.muted, mmss(_np.pos)) or fg(C.faint, "--:--")
	_np_prog:set_markup(bar(pct, col, NP_BAR) .. " " .. t)
end
-- idle: a still "nothing is playing rn...", with only a faint band of light passing over it now and then
local IDLE_TXT = chars("nothing is playing rn...")
_np.idle_plain = fg(C.faint, "nothing is playing rn...")
local function np_render_idle()
	if _np.status ~= "" then if _np.idle_timer.started then _np.idle_timer:stop() end; return end
	local band = (now() * 3) % (#IDLE_TXT + 24) - 6 -- light crosses at 3 cells/s, then rests off the text
	if band >= #IDLE_TXT + 3 or band <= -2 then
		_np_text:set_markup(_np.idle_plain)
		local cells_until_visible = band <= -2 and (-2 - band) or (#IDLE_TXT + 22 - band)
		_np.idle_timer.timeout = math.max(0.25, cells_until_visible / 3)
		_np.idle_timer:again()
		return
	elseif _np.idle_timer.timeout ~= 0.25 then
		_np.idle_timer.timeout = 0.25
		_np.idle_timer:again()
	end
	local base, lit = C.faint, lerp_hex(C.faint, C.muted, 0.55)
	local out, run, rc = {}, {}, nil
	local function flush() if #run > 0 then out[#out + 1] = fg(rc, esc(table.concat(run))) end; run = {} end
	for i, ch in ipairs(IDLE_TXT) do
		local d = math.abs(i - band)
		local col = d < 1.5 and lit or d < 3 and lerp_hex(base, lit, 0.5) or base
		if col ~= rc then flush(); rc = col end
		run[#run + 1] = ch
	end
	flush()
	_np_text:set_markup(table.concat(out))
end
_np.idle_timer = gears.timer({ timeout = 0.25, callback = np_render_idle })
local function np_render_all()
	if _np.status == "" then
		_np_player:set_markup(ic(MI.note, C.muted))
		_np_prev:set("prev", C.faint)
		_np_toggle:set("play", C.faint)
		_np_next:set("next", C.faint)
		-- no effects on the idle text: drop any decode/ripple in flight
		_np.fx.t_decode, _np.fx.t_ripple, _np.fx.glitch = nil, nil, nil
		if _np.fx.clock.started then _np.fx.clock:stop() end
		np_render_idle()
		if not _np.idle_timer.started then _np.idle_timer:start() end
		_np_scroller:pause()
		_np_scroller:reset_scrolling()
		np_render_progress()
		if _np.on_change then _np.on_change() end
		return
	end
	if _np.idle_timer.started then _np.idle_timer:stop() end
	local playing = _np.status == "Playing"
	local pglyph, pcol = player_style(_np.player)
	_np_player:set_markup(ic(pglyph, playing and pcol or lerp_hex(pcol, "#000000", 0.4)))
	_np_prev:set("prev", C.muted)
	_np_toggle:set(playing and "pause" or "play", C.grey)
	if playing and not _np.fx.clock.started then _np.fx.clock:start() end -- strobe + glitches
	_np_next:set("next", C.muted)
	np_build_cells()
	np_render_text()
	np_render_progress()
	if _np.on_change then _np.on_change() end
end


-- position polling (only while something is loaded)
local _np_pos_timer = gears.timer({
	timeout = 1,
	callback = function()
		if _np.status == "" then _np.tick = nil; return end
		-- count elapsed time ourselves while playing: some players (Zen/Firefox) report
		-- nonsense positions like 0.00002 s, so their reading only wins when it's plausible
		local t = now()
		if _np.status == "Playing" and _np.tick and not _seeking then
			_np.pos = _np.pos + (t - _np.tick)
			if _np.len > 0 then _np.pos = math.min(_np.pos, _np.len) end
		end
		_np.tick = t
		np_render_progress()
		-- readings under 0.5 s are junk from such players (a new track starts our count at 0 anyway)
		local instance, track = _np.instance, _np.key
		awful.spawn.easy_async({ "playerctl", "-p", instance, "position" }, function(out)
			local p = tonumber(out)
			if p and not _seeking and p >= 0.5 and _np.instance == instance and _np.key == track then
				_np.pos = p
				np_render_progress()
			end
		end)
	end,
})

-- players sometimes drop mpris:length mid-track; keep the last known one, on disk so it
-- survives restarts
local _np_len_cache = { file = gears.filesystem.get_cache_dir() .. "np-lengths.json", map = {} }
do
	local f = io.open(_np_len_cache.file, "r")
	if f then _np_len_cache.map = json.decode(f:read("*a") or "") or {}; f:close() end
end
function _np_len_cache.get(key) return _np_len_cache.map[key] end
function _np_len_cache.put(key, len)
	if _np_len_cache.map[key] == len then return end
	_np_len_cache.map[key] = len
	local f = io.open(_np_len_cache.file, "w")
	if f then f:write(json.encode(_np_len_cache.map)); f:close() end
end
local NP_FORMAT = "{{status}}\t{{playerInstance}}\t{{artist}}\t{{title}}\t{{album}}\t{{mpris:length}}\t{{mpris:artUrl}}"
local function np_apply(line)
	local f = {}
	for part in ((line or "") .. "\t"):gmatch("(.-)\t") do f[#f + 1] = part end
	local status = f[1] or ""
	if status == "" or status == "Stopped" or (f[4] or "") == "" then
		if _np_pos_timer.started then _np_pos_timer:stop() end
		_np.tick = nil
		_np.status, _np.key = "", ""
		_np.art, _np.instance, _np.pos, _np.len = "", "", 0, 0
		np_render_all()
		return
	end
	local key = (f[2] or "") .. (f[3] or "") .. (f[4] or "")
	if not _np_pos_timer.started then _np_pos_timer:start() end
	if key ~= _np.key then -- new track: restart scroll from the beginning
		local first = _np.key == nil
		_np.key, _np.pos = key, 0
		_np_scroller:reset_scrolling()
		if not first and _np.fx then _np.fx.decode() end -- new name decodes in
	end
	_np.instance = f[2] or ""
	_np.player = _np.instance:gsub("%.instance.*$", "")
	_np.status, _np.artist, _np.title = status, f[3] or "", f[4] or ""
	local len = (tonumber(f[6]) or 0) / 1e6
	if len > 0 then _np_len_cache.put(key, len) else len = _np_len_cache.get(key) or 0 end
	_np.album, _np.len, _np.art = f[5] or "", len, f[7] or ""
	np_render_all()
end
local function np_query()
	local args = { "playerctl", "metadata", "--format", NP_FORMAT }
	if _np.instance ~= "" then table.insert(args, 2, "-p"); table.insert(args, 3, _np.instance) end
	awful.spawn.easy_async(args, function(out)
		np_apply((out:gsub("\n.*", "")))
	end)
end
np_render_all()
np_query()
TW.follow({ "playerctl", "--follow", "metadata", "--format", NP_FORMAT }, np_apply, 3)

local function pctl(...)
	local args = { "playerctl" }
	if _np.instance ~= "" then args[#args + 1] = "-p"; args[#args + 1] = _np.instance end
	for _, a in ipairs({ ... }) do args[#args + 1] = a end
	awful.spawn(args, false)
end
local function np_cmd(cmd)
	return function()
		TW.snd.play(cmd == "next" and "next" or cmd == "previous" and "prev"
			or (_np.status == "Playing" and "pause" or "play"))
		pctl(cmd)
		if cmd == "play-pause" and _np.status ~= "" then
			-- flip right away; the player's own update confirms it a moment later
			_np.status = _np.status == "Playing" and "Paused" or "Playing"
			np_render_all()
		end
		gears.timer.start_new(0.12, function() np_query(); return false end)
		gears.timer.start_new(0.6, function() np_query(); return false end)
	end
end
_np_prev:buttons(gears.table.join(awful.button({}, 1, np_cmd("previous"))))
_np_toggle:buttons(gears.table.join(awful.button({}, 1, np_cmd("play-pause"))))
_np_next:buttons(gears.table.join(awful.button({}, 1, np_cmd("next"))))
for _, w in ipairs({ _np_player, _np_text, _np_prog }) do
	w:buttons(gears.table.join(
		awful.button({}, 1, np_cmd("play-pause")),
		awful.button({}, 3, np_cmd("next")),
		awful.button({}, 2, np_cmd("previous")),
		awful.button({}, 4, function() TW.snd.play("drag", 0.05); pctl("position", "5+") end),
		awful.button({}, 5, function() TW.snd.play("drag", 0.05); pctl("position", "5-") end)
	))
end

-- hover card with album art
local ART_SIZE = 128
local ART_CACHE = gears.filesystem.get_cache_dir() .. "np-art/"
gears.filesystem.make_directories(ART_CACHE)
-- album art drawn as a CD: round cover, white hub ring, black spindle hole; spins while playing
local _cd = wibox.widget.base.make_widget()
_cd.forced_width, _cd.forced_height = ART_SIZE, ART_SIZE
_cd._angle, _cd._surf = 0, nil
function _cd:fit() return ART_SIZE, ART_SIZE end
function _cd:draw(_, cr, w, h)
	local r = math.min(w, h) / 2
	-- where the disc's centre is inside the card (the tilt timer turns it into screen coords)
	self._cx, self._cy = cr:user_to_device(w / 2, h / 2)
	cr:translate(w / 2, h / 2)
	-- lean toward the pointer: the disc is foreshortened along the pointer's direction
	-- (like turning a coin toward you), nudged a touch that way, and shaded light→dark
	local tx, ty = self._tx or 0, self._ty or 0
	local amt = math.sqrt(tx * tx + ty * ty)
	local theta = math.atan(ty, tx)
	if amt > 0.002 then
		cr:translate(tx * 3, ty * 3)
		cr:rotate(theta)
		cr:scale(1 - 0.16 * amt, 1)
		cr:rotate(-theta)
	end
	-- ── the disc ──
	-- front: the cover printed on the label side, with fine grooves, a clear polycarbonate
	-- edge and hub, a metal stacking ring, and a light iridescent sheen.
	-- back (seen mid-flip, when the cover changes): the silver data side — brushed metal,
	-- track rings and the full diffraction rainbow.
	-- The light sits up-left and swings with the lean, so the anisotropic streaks (two
	-- opposite radial lobes, like a real CD under one lamp) stay put while the disc spins
	-- and slide when you tilt it.
	local face, back = self._surf, false
	if self._flip then -- a full turn: old face → silver back → new face
		local p = self._flip
		cr:scale(math.max(0.03, math.abs(math.cos(2 * math.pi * p))), 1)
		if p < 0.25 then face = self._old elseif p < 0.75 then back = true end
	end
	local L = TW.cd_cairo or require("lgi").cairo
	TW.cd_cairo = L
	local TAU = 2 * math.pi
	local phi = -2.3 + (tx - ty) * 0.9 -- light direction
	-- tilting slides the rainbow along a little (like turning a real disc under a lamp) and,
	-- while it moves, the sheen brightens a touch, settling once the disc holds still
	local tnow = now()
	local dtt = math.max(1 / 120, tnow - (self._tilt_t or tnow))
	local spd = math.sqrt((tx - (self._ptx or tx)) ^ 2 + (ty - (self._pty or ty)) ^ 2) / dtt
	self._ptx, self._pty, self._tilt_t = tx, ty, tnow
	self._strobe = math.min(1, (self._strobe or 0) * 0.88 + spd * 0.1)
	local strobe = self._strobe
	local hue_shift = tx * 0.95 + ty * 0.7
	local bands = 1.25 + 0.8 * amt + 0.3 * strobe
	local function hsv(hh, sat, v)
		local i = math.floor(hh * 6); local f = hh * 6 - i
		local p_, q, t_ = v * (1 - sat), v * (1 - f * sat), v * (1 - (1 - f) * sat)
		i = i % 6
		if i == 0 then return v, t_, p_ elseif i == 1 then return q, v, p_ elseif i == 2 then return p_, v, t_
		elseif i == 3 then return p_, q, v elseif i == 4 then return t_, p_, v end
		return v, p_, q
	end
	local function ring_path(r0, r1, a0, a1)
		cr:new_path()
		cr:arc(0, 0, r1, a0, a1)
		cr:arc_negative(0, 0, r0, a1, a0)
		cr:close_path()
	end
	-- the anisotropic sheen: thin wedges, bright where they line up with the light, each a
	-- radial rainbow (hue shifting with radius and angle), added on top as light
	local function sheen(r0, r1, strength, sat, width)
		cr:save()
		cr:set_operator(L.Operator.ADD)
		local N = 90
		for i = 0, N - 1 do
			local a0, a1 = i / N * TAU, (i + 1) / N * TAU
			local am = (a0 + a1) / 2
			local d = math.abs((am - phi + math.pi) % TAU - math.pi)
			d = math.min(d, math.pi - d) -- two lobes, opposite each other
			local I = math.exp(-(d / width) ^ 2)
			if I > 0.03 then
				local g = L.RadialPattern(0, 0, r0, 0, 0, r1)
				for k = 0, 5 do
					local t = k / 5
					local R, G, B = hsv((t * bands + d * 1.6 + hue_shift + (am > phi and 0.5 or 0)) % 1, sat, 1)
					g:add_color_stop_rgba(t, R, G, B, strength * I * (0.35 + 0.65 * t))
				end
				ring_path(r0, r1, a0, a1 + 0.004)
				cr:set_source(g); cr:fill()
			end
		end
		-- a tighter white core in each lobe: the specular streak
		for i = 0, N - 1 do
			local a0, a1 = i / N * TAU, (i + 1) / N * TAU
			local am = (a0 + a1) / 2
			local d = math.abs((am - phi + math.pi) % TAU - math.pi)
			d = math.min(d, math.pi - d)
			local I = math.exp(-(d / (width * 0.28)) ^ 2)
			if I > 0.03 then
				local g = L.RadialPattern(0, 0, r0, 0, 0, r1)
				g:add_color_stop_rgba(0, 1, 1, 1, 0.15 * strength * I)
				g:add_color_stop_rgba(0.55, 1, 1, 1, 0.55 * strength * I)
				g:add_color_stop_rgba(1, 1, 1, 1, 0.2 * strength * I)
				ring_path(r0, r1, a0, a1 + 0.004)
				cr:set_source(g); cr:fill()
			end
		end
		cr:restore()
	end
	local HOLE, CLEAR, METAL, ART = r * 0.115, r * 0.17, r * 0.235, r * 0.965
	-- leaning shows the disc's edge: a sliver of plastic behind it, on the far side
	if amt > 0.01 then
		local ox, oy = -math.cos(theta) * 2.6 * amt, -math.sin(theta) * 2.6 * amt
		for k = 3, 1, -1 do
			local f = k / 3
			cr:set_source_rgba(0.45 + 0.1 * f, 0.5 + 0.1 * f, 0.58 + 0.1 * f, 0.55)
			cr:arc(ox * f, oy * f, r * 0.995, 0, TAU); cr:fill()
		end
	end
	cr:save()
	cr:arc(0, 0, r, 0, TAU)
	cr:clip()
	if back then
		-- brushed silver: a soft radial base, darker quarters across the light
		local base = L.RadialPattern(0, 0, METAL, 0, 0, r)
		base:add_color_stop_rgb(0, 0.66, 0.69, 0.74)
		base:add_color_stop_rgb(0.55, 0.80, 0.83, 0.87)
		base:add_color_stop_rgb(1, 0.62, 0.65, 0.70)
		cr:set_source(base); cr:paint()
		for i = 0, 1 do -- the two dim quarters at right angles to the light
			local a = phi + math.pi / 2 + i * math.pi
			local g = L.LinearPattern(0, 0, math.cos(a) * r, math.sin(a) * r)
			g:add_color_stop_rgba(0, 0, 0, 0, 0)
			g:add_color_stop_rgba(1, 0, 0, 0, 0.32)
			cr:set_source(g); cr:paint()
		end
		cr:save(); cr:rotate(self._angle)
		-- data tracks: fine rings, and the edge of the written area a little darker
		cr:set_line_width(0.6)
		for gr = METAL + 2, r * 0.86, 1.6 do
			cr:set_source_rgba(0, 0, 0, 0.05 + 0.03 * math.sin(gr * 1.7))
			cr:arc(0, 0, gr, 0, TAU); cr:stroke()
		end
		cr:set_source_rgba(0.1, 0.12, 0.16, 0.18); cr:set_line_width(r * 0.1)
		cr:arc(0, 0, r * 0.91, 0, TAU); cr:stroke()
		cr:restore()
		sheen(METAL, ART, 0.85, 0.95, 0.42)
	else
		cr:save(); cr:rotate(self._angle)
		if face then
			cr:set_source_surface(face, -ART_SIZE / 2, -ART_SIZE / 2)
			cr:paint()
		else -- no cover: a dark disc with a light streak so the spin is still visible
			cr:set_source(gears.color("#11151f")); cr:paint()
			cr:set_source(gears.color("#1f2636"))
			cr:move_to(0, 0); cr:arc(0, 0, r, -0.35, 0.35); cr:close_path(); cr:fill()
		end
		-- grooves: a fine pattern of very faint rings, and a few that catch the eye
		cr:set_line_width(0.5)
		for gr = METAL + 1, ART, 1.5 do
			cr:set_source_rgba(0, 0, 0, 0.05); cr:arc(0, 0, gr, 0, TAU); cr:stroke()
		end
		cr:set_line_width(1)
		for _, gr in ipairs({ r * 0.5, r * 0.71, r * 0.86 }) do
			cr:set_source_rgba(0, 0, 0, 0.14); cr:arc(0, 0, gr, 0, TAU); cr:stroke()
			cr:set_source_rgba(1, 1, 1, 0.05); cr:arc(0, 0, gr + 1, 0, TAU); cr:stroke()
		end
		cr:restore()
		-- a soft rounding toward the edge, then the sheen, light enough to keep the cover clear
		local v = L.RadialPattern(0, 0, r * 0.55, 0, 0, ART)
		v:add_color_stop_rgba(0, 0, 0, 0, 0)
		v:add_color_stop_rgba(1, 0, 0, 0, 0.22)
		cr:set_source(v); cr:paint()
		sheen(METAL, ART, 0.17 + 0.12 * amt + 0.12 * strobe, 0.8, 0.34 + 0.07 * amt)
	end
	-- the clear outer edge: polycarbonate, lit on the side facing the light
	ring_path(ART, r, 0, TAU)
	cr:set_source_rgba(0.75, 0.8, 0.88, back and 0.55 or 0.28); cr:fill()
	sheen(ART, r, back and 0.9 or 0.55, 1, 0.5) -- the rim splits light into a rainbow fringe
	-- a soft glint that drifts round with the spin, just inside the rim
	do
		local ga = (self._angle or 0) * 0.5 + phi
		local gx, gy = math.cos(ga) * r * 0.8, math.sin(ga) * r * 0.8
		local g = L.RadialPattern(gx, gy, 0, gx, gy, r * 0.22)
		g:add_color_stop_rgba(0, 1, 1, 1, back and 0.35 or 0.12)
		g:add_color_stop_rgba(1, 1, 1, 1, 0)
		cr:set_source(g); cr:paint()
	end
	cr:restore()
	-- clear hub (with a faint stacking ring) and the metal ring around it
	ring_path(HOLE, CLEAR, 0, TAU)
	cr:set_source_rgba(0.78, 0.82, 0.9, 0.38); cr:fill()
	cr:set_source_rgba(1, 1, 1, 0.18); cr:set_line_width(0.8)
	cr:arc(0, 0, (HOLE + CLEAR) / 2, 0, TAU); cr:stroke()
	do
		local lx, ly = math.cos(phi) * METAL, math.sin(phi) * METAL
		local g = L.LinearPattern(lx, ly, -lx, -ly)
		g:add_color_stop_rgb(0, 0.95, 0.97, 1)
		g:add_color_stop_rgb(0.35, 0.55, 0.58, 0.64)
		g:add_color_stop_rgb(0.5, 0.86, 0.88, 0.92)
		g:add_color_stop_rgb(0.65, 0.5, 0.53, 0.6)
		g:add_color_stop_rgb(1, 0.92, 0.94, 0.98)
		ring_path(CLEAR, METAL, 0, TAU)
		cr:set_source(g); cr:fill()
		cr:set_source_rgba(0, 0, 0, 0.35); cr:set_line_width(0.8)
		cr:arc(0, 0, METAL, 0, TAU); cr:stroke()
	end
	cr:set_source(gears.color("#000000"))
	cr:arc(0, 0, HOLE, 0, TAU); cr:fill()
	-- rim and hole edges catch the light on one side
	for _, rr in ipairs({ { r - 0.5, 0.5 }, { HOLE + 0.4, 0.35 } }) do
		local lx, ly = math.cos(phi) * rr[1], math.sin(phi) * rr[1]
		local g = L.LinearPattern(lx, ly, -lx, -ly)
		g:add_color_stop_rgba(0, 1, 1, 1, rr[2])
		g:add_color_stop_rgba(0.5, 1, 1, 1, 0.04)
		g:add_color_stop_rgba(1, 1, 1, 1, rr[2] * 0.4)
		cr:set_source(g); cr:set_line_width(1)
		cr:arc(0, 0, rr[1], 0, TAU); cr:stroke()
	end
	-- tilt shading: the side facing the pointer catches light, the far side falls into shade
	if amt > 0.002 then
		local dx, dy = math.cos(theta) * r, math.sin(theta) * r
		local pat = L.LinearPattern(dx, dy, -dx, -dy)
		pat:add_color_stop_rgba(0, 1, 1, 1, 0.14 * amt)
		pat:add_color_stop_rgba(0.5, 1, 1, 1, 0)
		pat:add_color_stop_rgba(1, 0, 0, 0, 0.28 * amt)
		cr:set_source(pat)
		cr:arc(0, 0, r, 0, TAU); cr:fill()
	end
	local fx = self.fx
	-- tick ring around the rim (48 ticks, lit ones longer): scrub position / hold charge
	if fx.ring and fx.ring > 0.01 then
		local a = fx.ring
		cr:set_source_rgba(0, 0, 0, 0.6 * a)
		cr:set_line_width(r * 0.13)
		cr:arc(0, 0, r * 0.925, 0, 2 * math.pi); cr:stroke()
		local N = 48
		local lit = math.floor((fx.ring_frac or 0) * N + 0.5)
		local R, G, B = self.rgb(fx.ring_col or "#ffffff")
		cr:set_line_width(2)
		for i = 0, N - 1 do
			local ang = -math.pi / 2 + i / N * 2 * math.pi
			local on = i < lit
			local r1 = r * (on and 0.87 or 0.92)
			if on then cr:set_source_rgba(R, G, B, a) else cr:set_source_rgba(1, 1, 1, 0.14 * a) end
			cr:move_to(math.cos(ang) * r1, math.sin(ang) * r1)
			cr:line_to(math.cos(ang) * r * 0.975, math.sin(ang) * r * 0.975)
			cr:stroke()
		end
	end
	-- click / skip pulse: a ring ripples out from the hub and the action's glyph flashes on it
	if fx.pulse then
		local p = fx.pulse
		local e = 1 - (1 - p) ^ 3
		local R, G, B = 1, 1, 1 -- white ring
		cr:set_source_rgba(R, G, B, (1 - p) * 0.9)
		cr:set_line_width(1 + 2.5 * (1 - p))
		cr:arc(0, 0, r * (0.22 + 0.76 * e), 0, 2 * math.pi); cr:stroke()
		local ia = math.min(1, (1 - p) * 1.7)
		cr:set_source_rgba(0, 0, 0, 0.8 * ia)
		cr:arc(0, 0, r * 0.30, 0, 2 * math.pi); cr:fill()
		cr:set_source_rgba(1, 1, 1, ia)
		local u = r * 0.12 * (0.85 + 0.15 * e)
		if fx.icon == "pause" then
			cr:rectangle(-u * 0.85, -u, u * 0.6, 2 * u); cr:rectangle(u * 0.25, -u, u * 0.6, 2 * u); cr:fill()
		elseif fx.icon == "play" then
			cr:move_to(-u * 0.6, -u); cr:line_to(u, 0); cr:line_to(-u * 0.6, u); cr:close_path(); cr:fill()
		else -- next
			for _, o in ipairs({ -u * 1.0, -u * 0.1 }) do
				cr:move_to(o, -u * 0.8); cr:line_to(o + u * 0.9, 0); cr:line_to(o, u * 0.8); cr:close_path()
			end
			cr:fill()
			cr:rectangle(u * 0.8, -u * 0.8, u * 0.25, u * 1.6); cr:fill()
		end
	end
end
-- new cover: if the card is open, flip the disc over like a coin (old face shrinks to
-- an edge, new face grows back out); otherwise just swap
_cd.flipper = { _fps = 60 }
local function cd_set_image(path)
	local surf = path and gears.surface.load_uncached_silently(path) or nil
	if _cd.card and _cd.card.visible and (_cd._surf or surf) then
		_cd._old, _cd._surf, _cd._flip = _cd._surf, surf, 0
		animate(_cd.flipper, 0, 1, 0.9, function(p)
			_cd._flip = p < 1 and p or nil
			if not _cd._flip then _cd._old = nil end
			_cd:emit_signal("widget::redraw_needed")
		end)
	else
		_cd._surf, _cd._old, _cd._flip = surf, nil, nil
		_cd:emit_signal("widget::redraw_needed")
	end
end
-- spin: a velocity (turns/s) that eases toward cruise while playing and to 0 when paused,
-- so pausing brakes the disc and playing spins it back up. The same clock animates the
-- click pulse, the hold charge ring and the scrub ring, and stops itself when all is still.
_cd.FPS, _cd.RPS, _cd.SCRUB = 30, 0.08, 20 -- frames/s, cruise turns/s, seconds of music per full turn
_cd._vel = 0
_cd.fx = {}
function _cd.rgb(h) return tonumber(h:sub(2, 3), 16) / 255, tonumber(h:sub(4, 5), 16) / 255, tonumber(h:sub(6, 7), 16) / 255 end
local _cd_timer
_cd_timer = gears.timer({
	timeout = 1 / _cd.FPS,
	callback = function()
		local t, fx, g = now(), _cd.fx, _cd.grab
		local dt = math.min(0.1, t - (_cd._t_spin or t))
		_cd._t_spin = t
		-- holding still on the disc: after a beat it starts charging
		if g and g.mode == "press" and t - g.t0 > 0.22 then g.mode = "hold" end
		if g and g.mode == "hold" then
			fx.hold = math.min(1, (t - g.t0 - 0.22) / 0.85)
		elseif fx.hold then -- let go early: the charge drains away
			fx.hold = fx.hold - dt * 2.5
			if fx.hold <= 0 then fx.hold = nil end
		end
		if not (g and (g.mode == "scrub" or g.mode == "fidget")) then
			local target = _np.status == "Playing" and _cd.RPS or 0
			if fx.hold then target = -0.35 * fx.hold end -- charging winds the disc backwards
			if _np.status == "" and not fx.hold then
				-- The idle disc loses momentum gradually in either direction.
				_cd._vel = _cd._vel * math.exp(-dt * 0.15)
				if math.abs(_cd._vel) < 0.008 then _cd._vel = 0 end
			elseif target == 0 and not fx.hold and _cd._vel > 0 then
				-- paused: wind down like a turntable — steady friction, ~1.8s from full speed to rest
				_cd._vel = math.max(0, _cd._vel - _cd.RPS / 1.8 * dt)
			else
				local k = 1 - math.exp(-dt * (math.abs(_cd._vel) > math.abs(target) and 2.2 or 3))
				_cd._vel = _cd._vel + (target - _cd._vel) * k
				if math.abs(_cd._vel - target) < 0.002 then _cd._vel = target end
			end
			_cd._angle = (_cd._angle + 2 * math.pi * _cd._vel * dt) % (2 * math.pi)
		end
		if fx.hold and fx.hold >= 1 and g and g.mode == "hold" then _cd.hold_fire() end
		-- tick ring: song position while scrubbing, charge while holding
		local want = 0
		if g and g.mode == "scrub" then
			want, fx.ring_frac, fx.ring_col = 1, _np.len > 0 and _np.pos / _np.len or 0, "#ffffff"
		elseif fx.hold then
			want, fx.ring_frac = math.min(1, fx.hold * 5), fx.hold
			fx.ring_col = lerp_hex(C.grey, "#ffffff", fx.hold * fx.hold)
		end
		if want > 0 or fx.ring then
			fx.ring = (fx.ring or 0) + (want - (fx.ring or 0)) * (1 - math.exp(-dt * 14))
			if want == 0 and fx.ring < 0.02 then fx.ring = nil end
		end
		if fx.pulse then
			fx.pulse = fx.pulse + dt / 0.65
			if fx.pulse >= 1 then fx.pulse = nil end
		end
		_cd:emit_signal("widget::redraw_needed")
		if _cd._vel == 0 and not fx.pulse and not fx.hold and not fx.ring and not g then _cd_timer:stop() end
	end,
})
function _cd.wake()
	-- stamp the clock on start: the first tick then has a real dt, otherwise it sees dt=0,
	-- leaves the velocity at 0, and the timer immediately stops itself again (no spin)
	if _cd.card and _cd.card.visible and not _cd_timer.started then _cd._t_spin = now(); _cd_timer:start() end
end
-- pointer tilt: while the card is open, ease toward a lean that follows the pointer.
-- Over the disc the lean grows with distance from the centre; past the edge it fades out
-- smoothly by ~1.3 radii further, so moving in and out of range never snaps.
_cd._tx, _cd._ty, _cd._t_last = 0, 0, nil
_cd.tilt_timer = gears.timer({
	timeout = 1 / 45,
	callback = function()
		local t = now()
		local dt = math.min(0.1, t - (_cd._t_last or t))
		_cd._t_last = t
		local gx, gy = 0, 0
		-- Playback gestures flatten the disc. The idle disc keeps following the pointer.
		if (not _cd.grab or _cd.grab.mode == "fidget") and _cd._cx and _cd.card and _cd.card.visible then
			local r = ART_SIZE / 2
			local m = mouse.coords()
			local vx, vy = (m.x - (_cd.card.x + _cd._cx)) / r, (m.y - (_cd.card.y + _cd._cy)) / r
			local d = math.sqrt(vx * vx + vy * vy)
			if d > 0.0001 then
				local amount
				if d <= 1 then amount = d
				else
					local f = math.min(1, (d - 1) / 1.3)
					amount = 1 - f * f * (3 - 2 * f) -- smoothstep fade-out
				end
				gx, gy = -vx / d * amount, -vy / d * amount -- lean away from the pointer
			end
		end
		-- exponential ease: same feel at any frame rate
		local k = 1 - math.exp(-dt * 7)
		local nx, ny = _cd._tx + (gx - _cd._tx) * k, _cd._ty + (gy - _cd._ty) * k
		if math.abs(nx - _cd._tx) + math.abs(ny - _cd._ty) > 0.0004 or math.abs(gx) + math.abs(gy) > 0 then
			_cd._tx, _cd._ty = nx, ny
			if not _cd_timer.started then _cd:emit_signal("widget::redraw_needed") end
		end
	end,
})
local CARD_CELLS = 20
-- "▶ Now playing                   playing · firefox" (the player name focuses its window)
local _card_head = (function()
	local left, status, player = textbox(), textbox(), textbox()
	local w = wibox.widget({
		{ left, nil, { status, player, spacing = 0, layout = wibox.layout.fixed.horizontal },
			expand = "inside", layout = wibox.layout.align.horizontal },
		layout = wibox.layout.fixed.horizontal,
	})
	w.left, w.status, w.player = left, status, player
	player:buttons(awful.button({}, 1, function() if _np.focus_player then _np.focus_player() end end))
	player:connect_signal("mouse::enter", function()
		_np.player_hover = true
		player:set_markup(fg(C.accent, " · " .. esc(_np.player)))
		local wb = mouse.current_wibox
		if wb then _np._ph_cursor = { wb, wb.cursor }; wb.cursor = "hand2" end
	end)
	player:connect_signal("mouse::leave", function()
		_np.player_hover = false
		player:set_markup(fg(C.muted, " · " .. esc(_np.player)))
		if _np._ph_cursor then
			_np._ph_cursor[1].cursor = _np._ph_cursor[2] or "left_ptr"
			_np._ph_cursor = nil
		end
	end)
	return w
end)()
-- find the app that owns the current MPRIS player and bring its window forward
-- (players report a short name like "firefox"/"spotify"; match it against the client)
function _np.focus_player()
	local want = (_np.player or ""):lower()
	if want == "" then return end
	local best, best_score
	for _, c in ipairs(client.get()) do
		local cls = (c.class or ""):lower()
		local inst = (c.instance or ""):lower()
		local name = (c.name or ""):lower()
		local s = 0
		if cls ~= "" and (cls == want or inst == want) then s = 3
		elseif (cls ~= "" and want:find(cls, 1, true)) or (inst ~= "" and want:find(inst, 1, true)) then s = 2
		elseif (cls ~= "" and cls:find(want, 1, true)) or (name ~= "" and name:find(want, 1, true)) then s = 1 end
		if s > 0 and (not best_score or s > best_score) then best, best_score = c, s end
	end
	if not best then return end
	best.minimized = false
	local tags = best:tags()
	if tags[1] then tags[1]:view_only() end
	best:emit_signal("request::activate", "nowplaying", { raise = true })
	client.focus = best
	awful.screen.focus(best.screen)
end
local _card_title = TW.title_fx(wibox.widget({ font = FONT, valign = "center", widget = wibox.widget.textbox }))
local _card_text = textbox()              -- artist / album
local _card_pos, _card_seek, _card_time = textbox(), textbox(), textbox() -- elapsed · draggable bar · length
-- ascii transport tiles, power-tile style: [░ |<< ░]  [░  >  ░]  [░ >>| ░]
-- rest: rich colour, dim brackets/shading; hover: ▒, fully saturated, faint fill
local _card_ctl = { col = C.accent, playing = false, items = {} }
local _card_controls = wibox.widget({ spacing = 6, layout = wibox.layout.fixed.horizontal })
function _card_ctl.paint()
	local CU = require("configuration.color_util")
	for _, e in ipairs(_card_ctl.items) do
		local base = e.cmd == "play-pause" and _card_ctl.col or C.text
		local rich, hot = CU.rich(base), CU.hot(base)
		local label = e.cmd == "previous" and "|<<" or e.cmd == "next" and ">>|" or (_card_ctl.playing and "| |" or " > ") -- 3 cells like |<< and >>|, so all tiles match
		local c = e.hover and hot or rich
		local bc = e.hover and hot or lerp_hex(rich, "#000000", CU.BRACKET_DIM)
		local sc = e.hover and hot or lerp_hex(rich, "#000000", CU.SHADE_DIM)
		local sh = e.hover and "▒" or "░"
		e.tb:set_markup(fg(bc, "<b>[</b>") .. fg(sc, sh) .. " " .. fg(c, "<b>" .. esc(label) .. "</b>") .. " " .. fg(sc, sh) .. fg(bc, "<b>]</b>"))
		e.box.bg = e.hover and lerp_hex(C.bg, hot, CU.FILL_REST) or nil
	end
end
for _, cmd in ipairs({ "previous", "play-pause", "next" }) do
	local e = { cmd = cmd, tb = textbox() }
	e.box = wibox.container.background(e.tb)
	e.box:buttons(gears.table.join(awful.button({}, 1, np_cmd(cmd))))
	e.box:connect_signal("mouse::enter", function() e.hover = true; _card_ctl.paint() end)
	e.box:connect_signal("mouse::leave", function() e.hover = false; _card_ctl.paint() end)
	_card_ctl.items[#_card_ctl.items + 1] = e
	_card_controls:add(interactive(e.box, 0))
end
_card_ctl.paint()
-- ── the player's own volume (not the system's) ──
--   a one-column ascii fader down the card's right edge: a dim 󰕾 on top (click: mute),
--   ╎ empty · ◇ level · ┃ filled; the number shows only on hover · drag / click · scroll ±5
-- Browsers report a volume over MPRIS but ignore changes to it, so the player's audio
-- stream in PulseAudio is what gets turned: the sink inputs whose process descends from the
-- player (the MPRIS name carries its pid: chromium.instance228696), or failing that, whose
-- app / binary name matches the player. Players with no stream found fall back to MPRIS.
TW.MV_CELLS = 6
TW.mv = { pct = nil, muted = false, targets = {}, mode = nil, t_read = 0, busy = false,
	label = textbox(), bar = textbox(), num = textbox() }
function TW.mv.read(force)
	local mv = TW.mv
	if mv.busy or mv.dragging or (not force and now() - mv.t_read < 1.5) then return end
	if _np.status == "" or _np.instance == "" then mv.targets, mv.pct, mv.mode = {}, nil, nil; TW.mv.render(); return end
	mv.busy, mv.t_read = true, now()
	local inst = _np.instance
	awful.spawn.easy_async({ "pactl", "list", "sink-inputs" }, function(out)
		local pid = tonumber(inst:match("instance_?(%d+)"))
		local base = inst:match("^([%w%-]+)"):lower()
		local function ancestors(p0)
			local set, p, n = {}, tonumber(p0), 0
			while p and p > 1 and n < 12 do
				set[p] = true
				local f = io.open("/proc/" .. p .. "/stat")
				if not f then break end
				local line = f:read("*l") or ""; f:close()
				p = tonumber(line:match("^%d+ %b() %S+ (%d+)")); n = n + 1
			end
			return set
		end
		local found, by_name = {}, {}
		for idx, body in (out .. "\n\n"):gmatch("Sink Input #(%d+)(.-)\n\n") do
			local e = { idx = idx, vol = tonumber(body:match("Volume:[^\n]-(%d+)%%")),
				mute = body:match("Mute: (%a+)") == "yes",
				ppid = body:match('application.process.id = "(%d+)"'),
				names = ((body:match('application.name = "([^"]*)"') or "") .. " " .. (body:match('application.process.binary = "([^"]*)"') or "")):lower() }
			if pid and e.ppid and ancestors(e.ppid)[pid] then found[#found + 1] = e
			elseif base ~= "" and (e.names:find(base, 1, true) or (base == "chromium" and e.names:find("chrom", 1, true))) then by_name[#by_name + 1] = e end
		end
		if #found == 0 then found = by_name end
		if #found > 0 then
			mv.targets, mv.mode, mv.pct, mv.muted = found, "pulse", found[1].vol or 100, found[1].mute
			mv.busy = false
			TW.mv.render()
		else
			awful.spawn.easy_async({ "playerctl", "-p", inst, "volume" }, function(o)
				local v = tonumber(o:match("[%d%.]+"))
				mv.targets, mv.mode, mv.pct, mv.muted = {}, v and "mpris" or nil, v and v * 100 or nil, false
				mv.busy = false
				TW.mv.render()
			end)
		end
	end)
end
function TW.mv.set(pct, final)
	local mv = TW.mv
	pct = math.max(0, math.min(150, math.floor(pct + 0.5)))
	mv.pct = pct
	TW.mv.render()
	if not final and now() - (mv.t_set or 0) < 0.05 then return end -- (dragging: ~20 updates a second)
	mv.t_set = now()
	if mv.mode == "pulse" then
		for _, e in ipairs(mv.targets) do awful.spawn({ "pactl", "set-sink-input-volume", e.idx, pct .. "%" }, false) end
		if mv.muted then
			for _, e in ipairs(mv.targets) do awful.spawn({ "pactl", "set-sink-input-mute", e.idx, "0" }, false) end
			mv.muted = false
		end
	elseif mv.mode == "mpris" then
		awful.spawn({ "playerctl", "-p", _np.instance, "volume", string.format("%.2f", pct / 100) }, false)
	end
	if final then mv.t_read = now() end
end
function TW.mv.toggle_mute()
	local mv = TW.mv
	if mv.mode ~= "pulse" then return end
	mv.muted = not mv.muted
	for _, e in ipairs(mv.targets) do awful.spawn({ "pactl", "set-sink-input-mute", e.idx, mv.muted and "1" or "0" }, false) end
	TW.snd.play(mv.muted and "mute" or "unmute", 0.05)
	TW.mv.render()
end
function TW.mv.render()
	local mv = TW.mv
	local off = mv.pct == nil
	local col = off and C.faint or mv.muted and C.red or C.blue
	-- discreet ascii: a dim speaker, then one column of text —  ╎ empty (faint dashes),
	-- ◆ the level, ┃ filled below it — and the number only while hovered
	local glyph = (off or mv.muted) and "\u{f075f}" or mv.pct < 34 and "\u{f057f}" or mv.pct < 67 and "\u{f0580}" or "\u{f057e}"
	mv.label:set_markup(ic(glyph, off and C.faint or mv.muted and C.red or (mv.hover and col or C.empty)))
	local N = TW.MV_CELLS
	local knob = off and 0 or math.floor(math.min(100, mv.pct) / 100 * (N - 1) + 0.5) + 1 -- row from the bottom
	local rows = {}
	for i = N, 1, -1 do
		if off then rows[#rows + 1] = fg(lerp_hex(C.faint, "#000000", 0.3), "╎")
		elseif i == knob then rows[#rows + 1] = fg(mv.hover and C.bright or col, mv.hover and "◆" or "◇")
		elseif i < knob then rows[#rows + 1] = fg(lerp_hex(col, C.bg, mv.hover and 0.1 or 0.45), "┃")
		else rows[#rows + 1] = fg(lerp_hex(col, C.bg, mv.hover and 0.6 or 0.78), "╎") end
	end
	mv.bar:set_markup(table.concat(rows, "\n"))
	mv.num:set_markup((mv.hover and not off) and ("<span size='small'>" .. fg(col, string.format("%d", math.min(999, mv.pct))) .. "</span>") or " ")
end
TW.mv.render()
for _, t in ipairs({ TW.mv.label, TW.mv.bar, TW.mv.num }) do t.align = "center" end
-- speaker on top, the column, the number (on hover) at the foot; centred down the card
TW.mv.num.forced_width = 24
TW.mv.row = wibox.widget({ { TW.mv.label, TW.mv.bar, TW.mv.num, layout = wibox.layout.fixed.vertical },
	valign = "center", widget = wibox.container.place })
TW.mv.label:buttons(awful.button({}, 1, function() TW.mv.toggle_mute() end))
TW.mv.row:connect_signal("mouse::enter", function() TW.mv.hover = true; TW.mv.render() end)
TW.mv.row:connect_signal("mouse::leave", function() if not TW.mv.dragging then TW.mv.hover = false; TW.mv.render() end end)
TW.mv.row:buttons(gears.table.join(
	awful.button({}, 4, function() if TW.mv.pct then TW.snd.play("drag", 0.05); TW.mv.set(TW.mv.pct + 5, true) end end),
	awful.button({}, 5, function() if TW.mv.pct then TW.snd.play("drag", 0.05); TW.mv.set(TW.mv.pct - 5, true) end end)))
-- the card's title: same font as everything else, scrolling (with faded edges) when long
_np.card_title_box = (function()
	local W = math.floor(_np_char_w * 34 + 0.5)
	local sc = wibox.widget({
		_card_title,
		forced_width = W,
		fps = 20, speed = 20, extra_space = 40,
		step_function = wibox.container.scroll.step_functions.linear_increase,
		layout = wibox.container.scroll.horizontal,
	})
	local box = wibox.widget.base.make_widget(sc)
	function box:fit(ctx, w, h) return wibox.widget.base.fit_widget(self, ctx, sc, w, h) end
	function box:layout(_, w, h) return { wibox.widget.base.place_widget_at(sc, 0, 0, w, h) } end
	_card_title:connect_signal("widget::layout_changed", function() box._tw = nil end)
	function box:after_draw_children(_, cr, w, h)
		if not self._tw then self._tw = _card_title:get_preferred_size(screen.primary) or 0 end
		if self._tw <= w then return end
		if self._pat_w ~= w then
			local pat = lgi_cairo.LinearPattern(0, 0, w, 0)
			local e = FADE_PX / w
			pat:add_color_stop_rgba(0, 0, 0, 0, 1)
			pat:add_color_stop_rgba(e, 0, 0, 0, 0)
			pat:add_color_stop_rgba(1 - e, 0, 0, 0, 0)
			pat:add_color_stop_rgba(1, 0, 0, 0, 1)
			self._pat, self._pat_w = pat, w
		end
		cr:set_source(self._pat)
		cr:rectangle(0, 0, w, h)
		cr:fill()
	end
	box.scroller = sc
	return box
end)()
-- a browser's picture-in-picture video plays at the bottom of the card (see pip.lua)
TW.pip = require("configuration.pip")(C, {
	toggle = np_cmd("play-pause"),
	seek_by = function(d)
		TW.snd.play("drag", 0.05)
		pctl("position", math.abs(d) .. (d < 0 and "-" or "+"))
		gears.timer.start_new(0.15, function() np_query(); return false end)
	end,
	seek_to = function(f)
		if _np.len <= 0 then return end
		_np.pos = f * _np.len
		pctl("position", string.format("%.2f", _np.pos))
		gears.timer.start_new(0.15, function() np_query(); return false end)
	end,
	state = function() return _np.pos or 0, _np.len or 0, _np.status == "Playing" end,
	font = FONT,
})
local _np_card = awful.popup({
	visible = false, ontop = true, type = "tooltip", bg = C.bg, border_width = 0,
	shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 6) end, -- same as every hover window
	widget = {
		TW.size_lock(wibox.widget({ {
			{ _cd, valign = "center", widget = wibox.container.place },
			{
				_card_head,
				hline(),
				_np.card_title_box,
				_card_text,
				{
					{ _card_pos, _card_seek, _card_time, spacing = 6, layout = wibox.layout.fixed.horizontal },
					top = 8, widget = wibox.container.margin,
				},
				{ -- transport tiles centred under the seek bar
					{ _card_controls, halign = "center", widget = wibox.container.place },
					top = 4, widget = wibox.container.margin,
				},
				layout = wibox.layout.fixed.vertical,
			},
			TW.mv.row, -- the player's volume: a slim vertical fader down the right edge
			spacing = 18,
			layout = wibox.layout.fixed.horizontal,
		}, TW.pip.widget, layout = wibox.layout.fixed.vertical })),
		left = 14, right = 18, top = 14, bottom = 14, widget = wibox.container.margin,
	},
})
_np_card._lock = _np_card.widget.widget -- (the size lock inside its margin)
_cd.card = _np_card -- for the tilt timer, defined above the card
TW.np_card, TW.cd = _np_card, _cd -- (testing)
-- picture-in-picture opening / closing: the card takes / gives back the room for it (the
-- one time it's allowed to change size: there's a video in it now, or there isn't)
TW.pip.module.on_change = function(has)
	TW.pip.refresh()
	_np_card._lock:relock()
	TW.pip.set_shown(has and _np_card.visible)
end
local _art_request
-- centre-crop to a square (drops the grey bars browsers add) and scale to the card size, once per cover
-- local files (browsers) are re-converted every time: the same path holds each new cover
local function show_square(src, url, request, fresh)
	local out = ART_CACHE .. url:gsub("[^%w]", "_"):sub(-80) .. "." .. ART_SIZE .. ".sq.png"
	if not fresh and gears.filesystem.file_readable(out) then
		cd_set_image(out)
		return
	end
	local tmp = out .. "." .. GLib.uuid_string_random() .. ".tmp.png"
	awful.spawn.easy_async({ "convert", src, "-resize", ART_SIZE .. "x" .. ART_SIZE .. "^",
		"-gravity", "center", "-extent", ART_SIZE .. "x" .. ART_SIZE, tmp }, function(_, _, _, code)
		if _art_request ~= request or code ~= 0 or not os.rename(tmp, out) then
			os.remove(tmp)
			return
		end
		-- Some players publish the same file again just after a track change.
		local f = io.open(out, "rb")
		if not f then return end
		local contents = f:read("*a")
		f:close()
		if request.contents == contents then return end
		request.contents = contents
		cd_set_image(out)
	end)
end
local function card_load_art()
	-- paused keeps its cover (no flip to blank and back); only a stopped / gone player clears it
	local url = (_np.status == "Playing" or _np.status == "Paused") and _np.art or ""
	if url == "" or not url:match("^file://") and not url:match("^https?://") then
		_art_request = nil
		if _cd._surf then cd_set_image(nil) end
		return
	end
	if not _np_card.visible then return end
	local id = url .. "|" .. (_np.key or "")
	if _art_request and _art_request.id == id then return end
	local request = { id = id }
	_art_request = request
	if url:match("^file://") then
		local path = url:gsub("^file://", ""):gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)
		show_square(path, url, request, true)
		-- browsers sometimes write the new cover just after announcing the track
		gears.timer.start_new(1.2, function()
			if _art_request == request then show_square(path, url, request, true) end
			return false
		end)
	else
		local path = ART_CACHE .. url:gsub("[^%w]", "_"):sub(-80)
		if gears.filesystem.file_readable(path) then
			show_square(path, url, request)
		else
			local tmp = path .. "." .. GLib.uuid_string_random() .. ".tmp"
			awful.spawn.easy_async({ "curl", "-sfL", "-m", "8", "-o", tmp, url }, function(_, _, _, code)
				if _art_request == request and code == 0 and os.rename(tmp, path) then
					show_square(path, url, request)
				else
					os.remove(tmp)
				end
			end)
		end
	end
end
_np.load_art = card_load_art
local function card_render()
	local function cut(str, n) -- utf-8 safe truncate with an ellipsis
		local t = chars(str or "")
		if #t <= n then return str or "" end
		return table.concat(t, "", 1, n - 1) .. "…"
	end
	if _np.status == "" then
		_card_head.left:set_markup(tip_title(ic(MI.note, C.muted), "Now playing"))
		-- same lines, same places as a playing song — just placeholders in them
		_card_head.status:set_markup(fg(C.muted, " idle   "))
		_card_head.player:set_markup(fg(C.faint, " · —"))
		_card_title:set_markup(fg(C.muted, "<b>nothing is playing rn...</b>"))
		_card_text:set_markup(fg(C.faint, "no artist") .. "\n" .. fg(C.faint, "<i>no album</i>"))
		_card_pos:set_markup(fg(C.muted, "--:--"))
		_card_seek:set_markup(bar(0, C.lavender, CARD_CELLS))
		_card_time:set_markup(fg(C.muted, "--:--"))
		_card_ctl.col, _card_ctl.playing = C.accent, false; _card_ctl.paint()
		return
	end
	_card_text.visible, _card_pos.visible, _card_seek.visible, _card_time.visible, _card_controls.visible = true, true, true, true, true
	local playing = _np.status == "Playing"
	if _np_card.visible then _cd.wake() end
	local pglyph, pcol = player_style(_np.player)
	local col = playing and C.green or C.yellow
	_card_head.left:set_markup(tip_title(ic(pglyph, pcol), "Now playing"))
	_card_head.status:set_markup(fg(col, playing and " playing" or " paused "))
	_card_head.player:set_markup(fg(_np.player_hover and C.accent or C.muted, " · " .. esc(_np.player)))
	if _np.card_title_key ~= _np.title then -- new song: scroll from the start
		_np.card_title_key = _np.title
		_np.card_title_box.scroller:reset_scrolling()
	end
	_card_title:set_markup("<b>" .. fg(C.bright, esc(_np.title)) .. "</b>")
	local sub = fg(C.blue, esc(cut(_np.artist ~= "" and _np.artist or "unknown artist", 40)))
	-- always two lines (artist, album), so a song without an album doesn't shrink the card
	sub = sub .. "\n" .. (_np.album ~= "" and fg(C.lavender, "<i>" .. esc(cut(_np.album, 40)) .. "</i>") or fg(C.faint, "<i>no album</i>"))
	_card_text:set_markup(sub)
	local known = _np.len > 0
	local pct = known and (_np.pos / _np.len * 100) or 0
	_card_pos:set_markup(fg(_seeking and C.bright or C.text, mmss(_np.pos)))
	_card_seek:set_markup(bar(pct, _seeking and C.bright or col, CARD_CELLS))
	_card_time:set_markup(fg(C.muted, known and mmss(_np.len) or "--:--"))
	_card_ctl.col, _card_ctl.playing = col, playing; _card_ctl.paint()
end
-- any player change re-renders an open card right away (not on its next 1 s tick)
_np.on_change = function()
	card_load_art()
	if _np_card.visible then card_render() end
end
-- drag/click on the card's progress bar to seek (preview while dragging, seek on release)
make_draggable(_card_seek, CARD_CELLS, function(f, final)
	if _np.len <= 0 then return end
	_seeking = not final
	_np.pos = f * _np.len
	card_render()
	np_render_progress()
	if final then pctl("position", string.format("%.2f", _np.pos)) end
end, _np_card)
-- the fader: press / drag up and down the column
TW.mv.bar:connect_signal("button::press", function(_, _, ly, button, _, res)
	if button ~= 1 or not res or not TW.mv.pct then return end
	local h = res.widget_height or res.height
	local origin = mouse.coords().y - ly
	local function frac(y) return math.max(0, math.min(1, 1 - (y - origin) / math.max(1, h))) end
	_np_card._dragging = true
	TW.mv.dragging = true
	TW.mv.set(frac(mouse.coords().y) * 100, false)
	mousegrabber.run(function(m)
		if m.buttons[1] then TW.mv.set(frac(m.y) * 100, false); return true end
		_np_card._dragging, TW.mv.dragging = false, false
		TW.mv.set(frac(m.y) * 100, true)
		local mw = mouse.current_widget
		if mw ~= TW.mv.bar then TW.mv.hover = false; TW.mv.render() end
		return false
	end, "sb_v_double_arrow")
end)
do
	local wbc
	TW.mv.bar:connect_signal("mouse::enter", function() local wb = mouse.current_wibox; if wb then wbc = { wb, wb.cursor }; wb.cursor = "sb_v_double_arrow" end end)
	TW.mv.bar:connect_signal("mouse::leave", function() if wbc then wbc[1].cursor = wbc[2] or "left_ptr" end end)
end
attach_popup({ _np.controls, _np_faded }, _np_card, {
	on_show = function()
		_cd._t_last = nil
		_cd.tilt_timer:again()
		gears.timer.delayed_call(_np.on_change) -- the card is visible by the time artwork loads
		TW.mv.read(true)
		TW.pip.refresh(); TW.pip.set_shown(true)
	end,
	on_hide = function()
		if _cd_timer.started then _cd_timer:stop() end
		if _np.status == "" then _cd._vel = 0 end
		_cd.tilt_timer:stop(); _cd._tx, _cd._ty, _cd._t_last = 0, 0, nil
		TW.pip.set_shown(false)
	end,
	refresh = function() card_render(); TW.mv.read() end,
})

-- the CD as a control:
--   click         play / pause (a pulse ripples out; pausing brakes the disc, playing spins it up)
--   drag around   scrub: the disc turns with the pointer, clockwise = forward, ~20 s per turn;
--                 a tick ring shows the position; let go to seek (a quick flick keeps it spinning)
--   hold          the disc winds back while a tick ring charges; when full it whips forward
--                 into the next track. Let go early to cancel.
--   idle drag     spin the disc by hand and flick it to coast.
function _cd.click()
	local was = _np.status == "Playing"
	np_cmd("play-pause")()
	_cd.fx.pulse, _cd.fx.icon = 0, was and "pause" or "play"
	if not was then _cd._vel = 0.9 end -- kick, then eases back to cruise
	_cd.wake()
end
function _cd.hold_fire()
	if _cd.grab then _cd.grab.mode = "done" end
	_cd.fx.hold = nil
	_cd._vel = 2.4
	_cd.fx.pulse, _cd.fx.icon = 0, "next"
	np_cmd("next")()
end
function _cd.fidget(g, dx, dy, held)
	if held then
		local t = now()
		if dx * dx + dy * dy <= 81 then
			g.a, g.vel, g.t_move = nil, 0, nil
			return true
		end
		local a = math.atan(dy, dx)
		if g.a then
			local d = (a - g.a + math.pi) % (2 * math.pi) - math.pi
			if d ~= 0 then
				g.vel = 0.4 * g.vel + 0.6 * d / (2 * math.pi * math.max(0.008, t - g.t))
				_cd._angle = (_cd._angle + d) % (2 * math.pi)
				g.t_move = t
			end
		end
		g.a, g.t = a, t
		return true
	end
	local since_move = g.t_move and now() - g.t_move or math.huge
	local momentum = math.max(0, math.min(1, (0.30 - since_move) / 0.18))
	_cd._vel = math.max(-3, math.min(3, g.vel * 1.25)) * momentum
	return false
end
_cd:connect_signal("button::press", function(_, _, _, button)
	if button ~= 1 or not _cd._cx or _cd.grab or mousegrabber.isrunning() then return end
	local cx, cy = _cd.card.x + _cd._cx, _cd.card.y + _cd._cy
	local m = mouse.coords()
	local g = { t0 = now(), t = now(), mode = "press", x0 = m.x, y0 = m.y, cx = cx, cy = cy, vel = 0,
		a = math.atan(m.y - cy, m.x - cx) }
	if _np.status == "" then
		g.mode = "fidget"
		if (m.x - cx) ^ 2 + (m.y - cy) ^ 2 <= 81 then g.a = nil end
	end
	_cd.grab = g
	_cd.card._dragging = true
	_cd.wake()
	mousegrabber.run(function(mm)
		local dx, dy = mm.x - g.cx, mm.y - g.cy
		if g.mode == "fidget" then
			if _cd.fidget(g, dx, dy, mm.buttons[1]) then return true end
		elseif mm.buttons[1] then
			if g.mode == "done" then return true end
			local a = math.atan(dy, dx)
			if (g.mode == "press" or g.mode == "hold") and (mm.x - g.x0) ^ 2 + (mm.y - g.y0) ^ 2 > 49 and dx * dx + dy * dy > 81 then
				g.mode, g.a, g.t = "scrub", a, now() -- moved: it's a scrub (a charge in progress is dropped)
				_seeking = true
			end
			if g.mode == "scrub" then
				local d = a - g.a
				if d > math.pi then d = d - 2 * math.pi elseif d < -math.pi then d = d + 2 * math.pi end
				g.a = a
				local t = now()
				local dtt = math.max(0.005, t - g.t)
				g.t = t
				g.vel = g.vel * 0.5 + (d / (2 * math.pi) / dtt) * 0.5
				_cd._angle = (_cd._angle + d) % (2 * math.pi)
				if _np.len > 0 then
					_np.pos = math.max(0, math.min(_np.len - 1, _np.pos + d / (2 * math.pi) * _cd.SCRUB))
					card_render(); np_render_progress()
				end
			end
			return true
		end
		-- released
		if g.mode == "scrub" then
			_seeking = false
			if _np.len > 0 then pctl("position", string.format("%.2f", _np.pos)) end
			-- a flick keeps spinning and eases back to cruise; a slow release just settles
			_cd._vel = (now() - g.t < 0.08) and math.max(-3, math.min(3, g.vel)) or 0
			card_render()
		elseif g.mode == "press" then
			_cd.click()
		end
		_cd.grab = nil
		_cd.card._dragging = false
		_cd.wake()
		return false
	end, "fleur")
end)
_cd:connect_signal("mouse::enter", function()
	local wb = mouse.current_wibox
	if wb then _cd._cursor = { wb, wb.cursor }; wb.cursor = "hand2" end
end)
_cd:connect_signal("mouse::leave", function()
	if _cd._cursor then _cd._cursor[1].cursor = _cd._cursor[2] or "left_ptr"; _cd._cursor = nil end
end)

-- ── systray: collapsed to a small button; the tray icons live in its hover window ──
local systray = (function() -- own function scope, so its locals don't count toward the file's limit
	local S = 18 -- icon size
	local SLOTS = 8
	-- the strip spans the tray window (the [ tray ] line): the window is the pinned-process
	-- list's width (40 chars + 2px, see tray_procs.lua); take off the strip's padding and its
	-- "[░" / "░]" ends, then share what's left between the slot gaps. The native tray uses the
	-- same gap, so its icons land exactly on the slots.
	local SP
	do
		local probe = wibox.widget({ font = FONT, text = string.rep("x", 20), widget = wibox.widget.textbox })
		local pw = probe:get_preferred_size(screen.primary)
		local chw = pw / 20
		local window_w = math.ceil(40 * chw) + 2
		local inner = window_w - 3 * 2 - math.ceil(2 * chw) * 2 - 8 * 2
		SP = math.max(4, math.floor((inner - SLOTS * S) / (SLOTS - 1)))
	end
	beautiful.systray_icon_spacing = SP
	-- the icons sit straight on the strip: no tile of their own (non-ARGB icons are painted on this)
	beautiful.bg_systray = "#0f0e14"
	local tray = wibox.widget.systray()
	tray:set_base_size(S)
	local pop -- set below
	-- bar button: a chevron (down closed, up open), accent while open
	local btn = textbox()
	local function update_btn()
		local n = awesome.systray() or 0
		local open = pop and pop.visible
		-- nerd-font caret (the text ▾ was a speck; the chevron too big)
		btn:set_markup("<span font_desc='JetBrainsMono Nerd Font 9.5' foreground='"
			.. (open and C.accent or (n == 0 and C.empty or C.text)) .. "'>" .. (open and "\u{f0d8}" or "\u{f0d7}") .. "</span>")
	end
	awesome.connect_signal("systray::update", update_btn)
	update_btn()
	local button = interactive(wibox.widget({ btn, left = 2, right = 2, widget = wibox.container.margin }), 2)

	-- One bracketed strip: SLOTS empty placeholder wells, with the native tray drawn over
	-- them from the left, so each app fills the next slot (grows past SLOTS if needed)
	local holder = wibox.widget({ tray, strategy = "exact", width = S, height = S, widget = wibox.container.constraint })
	local slot_row = wibox.widget({ spacing = SP, layout = wibox.layout.fixed.horizontal })
	-- near-black strip with only a hint of violet
	local TRAY_BG = "#0f0e14"
	-- empty slots: a small dim dot centred where an icon would go; filled slots go blank
	local SHADE_COL = lerp_hex(TRAY_BG, C.accent, 0.45)
	local slot_marks = {}
	local function add_slot()
		local mark = wibox.widget({ markup = fg(SHADE_COL, "·"), font = FONT, align = "center", valign = "center",
			ellipsize = "none", widget = wibox.widget.textbox })
		slot_marks[#slot_marks + 1] = mark
		slot_row:add(wibox.widget({ mark, strategy = "exact", width = S, height = S, widget = wibox.container.constraint }))
	end
	for _ = 1, SLOTS do add_slot() end
	local slots = wibox.widget({
		slot_row,
		{ holder, halign = "left", valign = "center", widget = wibox.container.place },
		layout = wibox.layout.stack,
	})
	local left, right = textbox(), textbox()
	left:set_markup(fg(C.accent, "[░"))
	right:set_markup(fg(C.accent, "░]"))
	local strip = wibox.widget({
		{ left, slots, right, spacing = 8, layout = wibox.layout.fixed.horizontal },
		left = 3, right = 3, top = 2, bottom = 2, widget = wibox.container.margin,
	})
	-- full window width; the slot row is centred inside it (absorbs rounding)
	local ink = wibox.container.background(wibox.container.place(strip, "center"), TRAY_BG, gears.shape.rectangle)
	local icons = ink
	local function size_tray()
		local n = awesome.systray() or 0
		holder.width = math.max(1, n * (S + SP) - SP)
		while #slot_row.children < n do add_slot() end -- more apps than slots: grow
		while #slot_row.children > math.max(SLOTS, n) do
			slot_row:remove(#slot_row.children)
			slot_marks[#slot_marks] = nil
		end
		for i, mark in ipairs(slot_marks) do mark.visible = i > n end -- only empty slots show the shade
	end

	local title, count = TW.title_fx(textbox()), textbox()
	title:set_markup(tip_title(ic("\u{f009}", C.accent), "Tray")) -- same title style as every window
	local procs = require("configuration.tray_procs")({
		C = C, fg = fg, esc = esc, ic = ic, font = FONT, lerp_hex = lerp_hex, hover_fx = hover_fx,
	})
	-- notification history lives below the pinned processes; filled in on first open
	-- (notifications.lua loads after this file, so look it up at runtime)
	local hist_slot = wibox.widget({ layout = wibox.layout.fixed.vertical })
	local hist_wrap = wibox.widget({ hist_slot, top = 8, widget = wibox.container.margin })
	hist_wrap.visible = false
	local hist_attached = false
	local function notif_mod() return package.loaded["configuration.notifications"] end
	-- tools under the tray icons: runr · clip · snap · pick (the wifi panel's tile style)
	local CU = require("configuration.color_util")
	-- (label may be a function returning label, colour, icon: for tiles that show a state)
	local function tool_tile(icon, col, label, run, keep_open)
		local tb = wibox.widget({ font = FONT, align = "center", valign = "center", widget = wibox.widget.textbox })
		local w = wibox.widget({ { tb, top = 2, bottom = 2, widget = wibox.container.margin }, widget = wibox.container.background })
		local level, anim, cur = 0, { _fps = 60 }, col
		local SH = { "░", "▒", "▓" }
		local function paint(p)
			level = p
			local label, col, icon = label, col, icon
			if type(label) == "function" then label, col, icon = label() end
			local rich, hot = CU.rich(col), CU.hot(col)
			cur = lerp_hex(rich, hot, p)
			w.bg = lerp_hex(C.bg, cur, CU.FILL_REST + (CU.FILL_HOVER - CU.FILL_REST) * p)
			local sh = SH[math.min(3, 1 + math.floor(p * 2.999))]
			local sc = lerp_hex(lerp_hex(rich, "#000000", CU.SHADE_DIM), hot, p)
			local bc = lerp_hex(lerp_hex(rich, "#000000", CU.BRACKET_DIM), hot, p)
			tb:set_markup(fg(bc, "<b>[</b>") .. fg(sc, sh) .. " " .. ic(icon, cur) .. " " .. fg(cur, "<b>" .. label .. "</b>")
				.. " " .. fg(sc, sh) .. fg(bc, "<b>]</b>"))
			w:emit_signal("widget::redraw_needed")
		end
		w:set_bgimage(function(_, cr, width, height)
			if level <= 0.01 or width <= 4 then return end
			cr:set_source(gears.color(string.format("%s%02x", cur, math.floor(115 * level + 0.5))))
			cr:rectangle(2, height - 1, width - 4, 1)
			cr:fill()
		end)
		w:connect_signal("mouse::enter", function()
			animate(anim, level, 1, 0.16, paint)
			local wb = mouse.current_wibox
			if wb then w._cw, w._oc = wb, wb.cursor; wb.cursor = "hand2" end
		end)
		w:connect_signal("mouse::leave", function()
			animate(anim, level, 0, 0.22, paint)
			if w._cw then w._cw.cursor = w._oc or "left_ptr" end
		end)
		-- close the tray first, so the tool freezes a clean screen
		w:buttons(awful.button({}, 1, function()
			TW.snd.play("click")
			if keep_open then run(); paint(level); return end
			if pop.visible then pop._close() end
			gears.timer.start_new(0.18, function() run(); return false end)
		end))
		paint(0)
		w._paint = function() paint(level) end
		return w
	end
	-- streamer mode: hides addresses, network names, the city, clipboard and notification text;
	-- forced on (and locked) while vido records
	TW.streamer_tile = tool_tile("\u{f05f9}", C.muted, function()
		if TW.stm.locked then return "streamer · locked while recording", C.red, "\u{f033e}" end
		if TW.stm.on then return "streamer · on", C.lavender, "\u{f05f9}" end
		return "streamer · off", C.muted, "\u{f05f9}"
	end, function() TW.stm.toggle() end, true)
	awesome.connect_signal("streamer::changed", function() TW.streamer_tile._paint() end)
	-- 3 × 2: runr · clip · snap / pick · updt · vido, each row splitting the width evenly
	local tools_row = wibox.widget({
		{
			tool_tile("\u{f135}", C.cyan, "runr", function() require("configuration.launcher").open() end),
			tool_tile("\u{f0ea}", C.lavender, "clip", function() require("configuration.clip_ui").open() end),
			tool_tile("\u{f030}", C.accent, "snap", function() require("configuration.shot").start() end),
			spacing = 6, layout = wibox.layout.flex.horizontal,
		},
		{
			tool_tile("\u{f1fb}", C.pink, "pick", function() require("configuration.picker").start() end),
			tool_tile("\u{f01da}", C.green, "updt", function() require("configuration.updt").open() end),
			tool_tile("\u{f03d}", C.red, "vido", function() require("configuration.vido").toggle() end),
			spacing = 6, layout = wibox.layout.flex.horizontal,
		},
		TW.streamer_tile,
		spacing = 5, layout = wibox.layout.fixed.vertical,
	})
	pop = new_popup(wibox.widget({
		{ title, hline(), count, expand = "inside", layout = wibox.layout.align.horizontal },
		{ icons, top = 4, draw_empty = false, widget = wibox.container.margin },
		{ tools_row, top = 6, widget = wibox.container.margin },
		{ procs.widget, top = 6, widget = wibox.container.margin },
		hist_wrap,
		layout = wibox.layout.fixed.vertical,
	}), { relock = true }) -- (history / processes differ between openings; never resized while open)
	attach_popup({ button }, pop, {
		click_only = true,
		on_show = function()
			procs.show()
			local N = notif_mod()
			if N and N.history_widget then
				if not hist_attached then
					hist_slot:add(N.history_widget)
					hist_attached, hist_wrap.visible = true, true
				end
				if N.history_show then N.history_show() end
			end
		end,
		on_hide = function()
			procs.hide()
			local N = notif_mod()
			if N and N.history_hide then N.history_hide() end
		end,
		refresh = function()
			local n = awesome.systray() or 0
			count:set_markup(fg(n == 0 and C.muted or C.cyan, n == 0 and " [no apps]" or (" [" .. n .. (n == 1 and " app]" or " apps]"))))
			size_tray() -- the slots always show, empty or not
			update_btn()
		end,
	})
	pop:connect_signal("property::visible", update_btn) -- flip the arrow as it opens/closes
	button:buttons(gears.table.join(awful.button({}, 1, function()
		if pop.visible then pop._close() else pop._show(button) end
	end)))
	TW.tray_pop, TW.tray_button, TW.tray_procs = pop, button, procs
	return button
end)()

-- ── buttons ──────────────────────────────────────────────────
local taglist_buttons = gears.table.join(
	awful.button({}, 1, function(t) t:view_only() end),
	awful.button({ modkey }, 1, function(t)
		if client.focus then client.focus:move_to_tag(t) end
	end),
	awful.button({}, 3, awful.tag.viewtoggle),
	awful.button({ modkey }, 3, function(t)
		if client.focus then client.focus:toggle_tag(t) end
	end),
	awful.button({}, 4, function(t) awful.tag.viewnext(t.screen) end),
	awful.button({}, 5, function(t) awful.tag.viewprev(t.screen) end)
)

local tasklist_buttons = gears.table.join(
	awful.button({}, 1, function(c)
		TW.snd.tap() -- (minimising plays its own sound instead)
		if c == client.focus then
			c.minimized = true
		else
			c:emit_signal("request::activate", "tasklist", { raise = true })
		end
	end),
	awful.button({}, 2, function(c) require("configuration.closer").close(c) end),
	-- right click: minimise, but only a window that's open (already minimised → nothing)
	awful.button({}, 3, function(c) if c.valid and not c.minimized then c.minimized = true end end),
	awful.button({}, 4, function() TW.snd.play("tick", 0.04); awful.client.focus.byidx(1) end),
	awful.button({}, 5, function() TW.snd.play("tick", 0.04); awful.client.focus.byidx(-1) end)
)

return {
	TW = TW,
	colors = C,
	font = FONT,
	esc = esc,
	fg = fg,
	ic = ic,
	interactive = interactive,
	hover_fx = hover_fx,
	animate = animate,
	-- building blocks for cards defined in other files
	helpers = { make_draggable = make_draggable, bar = bar, hline = hline, tip_title = tip_title, pad = pad,
		dimz = dimz, lerp_hex = lerp_hex, new_popup = new_popup, title_fx = TW.title_fx, attach_popup = attach_popup, textbox = textbox },
	close_popups = function() for _, p in ipairs(_all_popups) do if p.visible and p._close then p._close() end end end,
	mytextclock = mytextclock,
	weatherwidget = weatherwidget,
	weather = function() return _wx end, -- (the last fetched weather, for the lock screen)
	weather_glyph = weather_glyph,
	volwidget = volwidget,
	volgroup = MIC.volgroup,
	todaygroup = _td.group,
	today = _td, -- (.pop, .render: for testing)
	-- (testing: show a wifi state on the bar until the next real check)
	net_test = function(state) _net.online = state == "online"; if state ~= "online" then _net.state = state end; TW.net_draw() end,
	micwidget = MIC.box,
	toggle_vol_popup = toggle_vol_popup,
	show_vol_overlay = show_vol_overlay,
	emit_volume = emit_volume,
	nowplaying = nowplaying,
	np = _np, -- now-playing state (for debugging and other modules)
	taglist_buttons = taglist_buttons,
	tasklist_buttons = tasklist_buttons,
	netwidget = netwidget,
	_net = _net,
	_net_draw = function() TW.net_draw() end,
	cpuwidget = cpuwidget,
	memwidget = memwidget,
	syswidget = syswidget,
	diskwidget = diskwidget,
	systray = systray,
}
