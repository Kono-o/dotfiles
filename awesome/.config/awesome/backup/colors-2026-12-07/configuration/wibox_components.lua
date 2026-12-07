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
	text     = "#dfdff8",
	bright   = "#f2f5fb",
	muted    = "#a7a9ce",
	faint    = "#262c38", -- greyed-out zeros, separators
	empty    = "#656b98", -- empty bar cells
	accent   = "#bdb0ff", -- pastel periwinkle
	deep     = "#292146",
	blue     = "#bdb0ff", -- the accent (kept as "blue" for older code)
	cyan     = "#91eaff",
	green    = "#a5ffd0",
	yellow   = "#ffe29b",
	peach    = "#ffc4a0",
	red      = "#ff9bac",
	pink     = "#fface0",
	lavender = "#d5c4ff",
	grey     = "#bfc6ea",
}
local FONT = "ObelMono Nerd Font SemiBold 9.5"
local ICON_FONT = "ObelMono Nerd Font 10.5"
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
	local function ch(hex, i) return tonumber(hex:sub(i, i + 1), 16) end
	local out = "#"
	for i = 2, 6, 2 do
		out = out .. string.format("%02x", math.floor(ch(a, i) + (ch(b, i) - ch(a, i)) * t + 0.5))
	end
	return out
end

-- [████░░] style bar; brackets are a dimmer shade of the fill colour.
-- `warn` swaps the middle cell for a warning sign (used for volume > 100%).
-- `sweep`: index of one filled cell drawn a touch dimmer; moving it left → right over a few
-- frames gives the CPU/GPU bars a faint scan-line shimmer
local function bar(pct, col, cells, warn, sweep)
	cells = cells or BAR_CELLS
	pct = math.max(0, math.min(100, tonumber(pct) or 0))
	local full = math.floor(pct / 100 * cells + 0.5)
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
	local empty = lerp_hex(col, "#000000", 0.66) -- same hue as the fill, dimmed
	return fg(bracket, "[") .. filled .. fg(empty, string.rep("░", cells - full)) .. fg(bracket, "]")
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
local function animate(owner, from, to, dur, apply)
	if owner._anim and owner._anim.started then owner._anim:stop() end
	local t0 = now()
	local tm
	tm = gears.timer({
		timeout = 1 / (owner._fps or 60), autostart = true, call_now = true,
		callback = function()
			local p = math.min(1, (now() - t0) / dur)
			local e = 1 - (1 - p) ^ 3
			apply(from + (to - from) * e)
			if p >= 1 then tm:stop() end
		end,
	})
	owner._anim = tm
end

-- Tweened numbers: the shown value eases to each new target (~0.3 s) and, while it
-- travels, its text is drawn a little dimmer so the new digits fade in as they land.
local TW = {}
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
			draw()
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
function TW.int(t) return math.floor((t.value or 0) + 0.5) end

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
		animate(bgw, level, HOVER_A, 0.14, set)
		local wb = mouse.current_wibox
		if wb then bgw._cursor_wibox, bgw._old_cursor = wb, wb.cursor; wb.cursor = "hand2" end
	end)
	bgw:connect_signal("mouse::leave", function()
		animate(bgw, level, 0, 0.22, set)
		if bgw._cursor_wibox then bgw._cursor_wibox.cursor = bgw._old_cursor or "left_ptr" end
	end)
	bgw:connect_signal("button::press", function()
		set(PRESS_A)
		animate(bgw, PRESS_A, HOVER_A, 0.35, set)
	end)
	return bgw
end
local function interactive(w, pad)
	return hover_fx(wibox.widget({
		{ w, left = pad or 5, right = pad or 5, widget = wibox.container.margin },
		shape = function(cr, ww, hh) gears.shape.rounded_rect(cr, ww, hh, 4) end,
		widget = wibox.container.background,
	}))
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
		pop.visible = true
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
	pop:connect_signal("property::visible", function() if not pop.visible then pop._pinned = false end end)
	pop:connect_signal("property::width", function()
		if pop.visible and pop._place and GLib.get_monotonic_time() < (pop._place_until or 0) then pop._place() end
	end)
	return pop
end
local function new_popup(widget)
	return awful.popup({
		visible = false, ontop = true, type = "tooltip", bg = C.bg, border_width = 0,
		shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 6) end,
		widget = { widget, left = 14, right = 14, top = 10, bottom = 10, widget = wibox.container.margin },
	})
end
-- text-only hover window driven by a markup function
local function tooltip(objects, fn, opts)
	opts = opts or {}
	local tb = wibox.widget({ font = FONT, widget = wibox.widget.textbox })
	return attach_popup(objects, new_popup(tb), {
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
local function update_weather()
	local function apply(d)
		local cur = d and d.current_condition and d.current_condition[1]
		if not cur then
			if not _wx then _weathertb:set_markup(ic(W.cloud, C.muted) .. " " .. fg(C.muted, "---°")) end
			return
		end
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
gears.timer({ timeout = 900, call_now = true, autostart = true, callback = update_weather })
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
local BIG_FONT = "ObelMono Nerd Font SemiBold 20"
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

local _td = { clock = tb(), date = tb(), wxhead = tb("right"), conditions = tb("right"),
	cal = tb(), details = tb(), hours = {}, days = {}, location = tb() }
function _td.chip(box, color, pad_x)
	return wibox.widget {
		{ box, left = pad_x or 7, right = pad_x or 7, top = 4, bottom = 4, widget = wibox.container.margin },
		bg = lerp_hex(C.bg, color, 0.2),
		shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 4) end,
		widget = wibox.container.background,
	}
end
function _td.forecast(count, items, title, color)
	local heading = tb()
	heading:set_markup(fg(color, "[" .. title .. "]"))
	local row = wibox.layout.fixed.horizontal()
	row.spacing = 4
	for i = 1, count do
		items[i] = tb("center")
		local chip = _td.chip(items[i], color, 4)
		items[i]:connect_signal("widget::layout_changed", function() chip.visible = items[i].text ~= "" end)
		row:add(chip)
	end
	return wibox.layout.fixed.vertical(heading, row)
end
local _td_forecast = wibox.widget({
	_td.forecast(6, _td.hours, "next hours", C.cyan),
	vline(),
	_td.forecast(3, _td.days, "next days", C.lavender),
	layout = wibox.layout.fixed.horizontal,
})
local _td_bottom = wibox.widget({ hline(), _td_forecast, layout = wibox.layout.fixed.vertical })

local _td_title = tb()
local today_layout = wibox.widget({
	{ _td_title, nil, _td.location, expand = "inside", layout = wibox.layout.align.horizontal },
	hline(),
	{
		_td.chip(wibox.layout.fixed.vertical(_td.clock, _td.date), C.accent),
		nil,
		_td.chip(wibox.layout.fixed.vertical(_td.wxhead, _td.conditions), C.cyan),
		expand = "inside", layout = wibox.layout.align.horizontal,
	},
	hline(),
	{ _td.cal, vline(), _td.details, layout = wibox.layout.fixed.horizontal },
	_td_bottom,
	layout = wibox.layout.fixed.vertical,
})

local function lbl(s) return fg(C.muted, pad(s, 6)) end
local function today_render()
	-- clock
	local yday = tonumber(os.date("%j"))
	local ylen = os.date("*t", os.time({ year = tonumber(os.date("%Y")), month = 12, day = 31 })).yday
	_td.clock:set_markup(big(C.accent, os.date("%I:%M")) .. fg(C.lavender, os.date(":%S %p")))
	_td.date:set_markup("<b>" .. fg(C.accent, os.date("%A")) .. "</b>" .. fg(C.text, os.date(", %d %B %Y")) .. "\n"
		.. fg(C.muted, "week ") .. fg(C.text, os.date("%V")) .. fg(C.muted, " · day ") .. fg(C.text, tostring(yday))
		.. fg(C.muted, "/" .. ylen .. " · up ") .. fg(C.green, esc((_uptime:gsub(" hours?", "h"):gsub(" minutes?", "m"):gsub(",", "")))))
	_td.cal:set_markup(table.concat(calendar_lines(_cal_offset), "\n"))
	_td_title:set_markup(fg(C.accent, "[ ") .. ic(IC.clock, C.accent) .. fg(C.bright, " <b>today</b>") .. fg(C.accent, " ]"))
	_td.location:set_markup(fg(C.cyan, "[ " .. esc(WX_CITY) .. " ]"))

	if not _wx then
		_td.wxhead:set_markup(big(C.cyan, "--°"))
		_td.conditions:set_markup(fg(C.muted, "weather loading…"))
		_td.details:set_markup("")
		_td_bottom.visible = false
		return
	end
	local cur = _wx.cur
	local col = air_temp_color(_wx.temp)
	local feels = tonumber(cur.FeelsLikeC) or _wx.temp
	_td.wxhead:set_markup(big(col, weather_glyph(_wx.cond) .. " " .. _wx.temp .. "°"))
	_td.conditions:set_markup(fg(col, esc(_wx.cond)) .. "\n"
		.. fg(C.muted, "feels ") .. fg(air_temp_color(feels), feels .. "°") .. fg(C.muted, " · " .. WX_CITY))

	-- details beside the calendar
	local hum = tonumber(cur.humidity) or 0
	local uv = tonumber(cur.uvIndex) or 0
	local uvcol = uv >= 8 and C.red or uv >= 6 and C.peach or uv >= 3 and C.yellow or C.green
	local D = {}
	D[#D + 1] = lbl("humid") .. bar(hum, C.cyan, 10) .. " " .. fg(C.cyan, hum .. "%")
	D[#D + 1] = lbl("wind") .. fg(C.text, (cur.windspeedKmph or "?") .. " km/h " .. (cur.winddir16Point or ""))
	D[#D + 1] = lbl("uv") .. fg(uvcol, tostring(uv)) .. fg(C.muted, "  cloud ") .. fg(C.text, (cur.cloudcover or "?") .. "%")
	D[#D + 1] = lbl("air") .. fg(C.text, (cur.pressure or "?")) .. fg(C.muted, " hPa  vis ") .. fg(C.text, (cur.visibility or "?")) .. fg(C.muted, " km")
	local today = _wx.days[1]
	if today and today.astronomy and today.astronomy[1] then
		local a = today.astronomy[1]
		local rise, rm = hhmm(a.sunrise)
		local set, sm = hhmm(a.sunset)
		D[#D + 1] = lbl("sun") .. fg(C.yellow, "↑" .. rise) .. "  " .. fg(C.peach, "↓" .. set)
		if rm and sm then D[#D + 1] = lbl("") .. fg(C.muted, string.format("%dh%02dm of daylight", (sm - rm) // 60, (sm - rm) % 60)) end
		D[#D + 1] = lbl("moon") .. fg(C.lavender, esc((a.moon_phase or "?"):lower())) .. fg(C.muted, " " .. (a.moon_illumination or "?") .. "%")
	end
	if today then
		D[#D + 1] = lbl("today") .. fg(air_temp_color(tonumber(today.mintempC) or 0), (today.mintempC or "?") .. "°")
			.. fg(C.muted, " → ") .. fg(air_temp_color(tonumber(today.maxtempC) or 0), (today.maxtempC or "?") .. "°")
	end
	_td.details:set_markup(table.concat(D, "\n"))

	-- next hours (3-hourly slots, rolling into tomorrow)
	local now_min = tonumber(os.date("%H")) * 60 + tonumber(os.date("%M"))
	local slots = {}
	for di = 1, 2 do
		for _, h in ipairs(_wx.days[di] and _wx.days[di].hourly or {}) do
			local hm = math.floor((tonumber(h.time) or 0) / 100) * 60
			if (di == 2 or hm + 180 > now_min) and #slots < #_td.hours then slots[#slots + 1] = h end
		end
	end
	for i, box in ipairs(_td.hours) do
		local h = slots[i]
		if h then
			local t = tonumber(h.tempC) or 0
			local rain = tonumber(h.chanceofrain) or 0
			box:set_markup(fg(C.muted, string.format("%02d:00", math.floor((tonumber(h.time) or 0) / 100))) .. "\n"
				.. ic(weather_glyph(desc(h)), air_temp_color(t)) .. "\n"
				.. fg(air_temp_color(t), t .. "°") .. "\n"
				.. fg(rain >= 50 and C.cyan or (rain > 0 and C.blue or C.faint), rain .. "%"))
		else
			box:set_markup("")
		end
	end
	-- next three days
	for i, box in ipairs(_td.days) do
		local day = _wx.days[i]
		if day then
			local y, m, dd = (day.date or ""):match("(%d+)-(%d+)-(%d+)")
			local name = i == 1 and "today" or (y and os.date("%a", os.time({ year = y, month = m, day = dd, hour = 12 })):lower() or "?")
			local lo, hi = tonumber(day.mintempC) or 0, tonumber(day.maxtempC) or 0
			local rain = 0
			for _, h in ipairs(day.hourly or {}) do rain = math.max(rain, tonumber(h.chanceofrain) or 0) end
			box:set_markup(fg(i == 1 and C.accent or C.text, name) .. "\n"
				.. ic(weather_glyph(desc(day.hourly and day.hourly[5])), air_temp_color(hi)) .. "\n"
				.. fg(air_temp_color(lo), lo .. "°") .. fg(C.muted, "/") .. fg(air_temp_color(hi), hi .. "°") .. "\n"
				.. fg(rain >= 50 and C.cyan or (rain > 0 and C.blue or C.faint), rain .. "%"))
		else
			box:set_markup("")
		end
	end
	_td_bottom.visible = true
end

-- clock + weather share one box on the bar (and one hover target)
_td.group = interactive(wibox.widget({
	mytextclock, weatherwidget, spacing = 8, layout = wibox.layout.fixed.horizontal,
}))
local _today_pop = attach_popup({ _td.group }, new_popup(today_layout), {
	on_show = function() _cal_offset = 0 end,
	refresh = today_render,
})
_today_pop:buttons(gears.table.join(
	awful.button({}, 1, function() _cal_offset = 0; _today_pop._refresh() end),
	awful.button({}, 3, function() update_weather() end),
	awful.button({}, 4, function() _cal_offset = _cal_offset - 1; _today_pop._refresh() end),
	awful.button({}, 5, function() _cal_offset = _cal_offset + 1; _today_pop._refresh() end)
))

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
TW.cpu_u, TW.cpu_t = TW.new(function() TW.cpu_draw() end), TW.new(function() TW.cpu_draw() end)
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
	local lc = load_color(TW.mem_p.value)
	_memtb:set_markup(
		ic(IC.mem, lc) .. " " .. bar(TW.mem_p.value, lc) .. " "
		.. fg(TW.col(lc, TW.mem_u), dimz(string.format("%04.1fG", math.min(99.9, TW.mem_u.value))))
	)
end
TW.mem_p, TW.mem_u = TW.new(function() TW.mem_draw() end), TW.new(function() TW.mem_draw() end)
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
-- One snapshot powers the per-app rankings and the individual process search.
TW.proc_page_size = 4096
awful.spawn.easy_async({ "getconf", "PAGESIZE" }, function(out)
	TW.proc_page_size = tonumber(out) or TW.proc_page_size
end)
function TW.proc_sample(done)
	if TW.proc_reading then return end
	TW.proc_reading = true
	awful.spawn.easy_async_with_shell("cat /proc/[0-9]*/stat 2>/dev/null", function(out)
		TW.proc_reading = false
		local t = now()
		local cur = {}
		for line in out:gmatch("[^\n]+") do
			local pid, comm, rest = line:match("^(%d+) %((.*)%) (.*)$")
			if pid then
				local fields = {}
				for value in rest:gmatch("%S+") do
					fields[#fields + 1] = value
					if #fields == 22 then break end
				end
				pid = tonumber(pid)
				cur[pid] = {
					pid = pid, name = comm, state = fields[1], start = fields[20],
					ticks = (tonumber(fields[12]) or 0) + (tonumber(fields[13]) or 0),
					rss = math.max(0, tonumber(fields[22]) or 0) * TW.proc_page_size,
				}
			end
		end
		local prev = TW.proc_prev
		local dt = prev and t - prev.t or 0
		local cpu, mem = {}, {}
		for pid, proc in pairs(cur) do
			local old = prev and prev.processes[pid]
			if old and old.start == proc.start then
				proc.cpu = dt >= 0.2 and math.max(0, proc.ticks - old.ticks) / dt / math.max(1, _cpu_cores) or old.cpu
			end
			if proc.cpu and proc.cpu > 0 then cpu[proc.name] = (cpu[proc.name] or 0) + proc.cpu end
			if proc.rss > 0 then mem[proc.name] = (mem[proc.name] or 0) + proc.rss / 1073741824 end
		end
		if not prev or dt >= 0.2 then TW.proc_prev = { t = t, processes = cur } end
		if not done then return end
		local function top(groups)
			local list = {}
			for name, val in pairs(groups) do list[#list + 1] = { name = name, val = val } end
			table.sort(list, function(a, b) return a.val == b.val and a.name < b.name or a.val > b.val end)
			for i = #list, 6, -1 do list[i] = nil end
			return list
		end
		done(dt >= 0.2 and top(cpu) or nil, top(mem), cur)
	end)
end
-- keep a recent snapshot around while the window is closed (cheap: every 4 s)
gears.timer({ timeout = 4, call_now = true, autostart = true, callback = function()
	if not _sys_open then TW.proc_sample(nil) end
end })
local function poll_details()
	awful.spawn.easy_async(
		"nvidia-smi --query-gpu=name,utilization.gpu,temperature.gpu,memory.used,memory.total,power.draw,fan.speed,clocks.gr --format=csv,noheader,nounits",
		function(out)
			local f = {}
			for part in (out:gsub("\n.*", "") .. ","):gmatch("%s*(.-)%s*,") do f[#f + 1] = part end
			if #f < 8 or not tonumber(f[2]) then _gpu = nil; return end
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
	else -- not read yet: hold the same three rows so the window doesn't grow when it lands
		local dim = lerp_hex(C.muted, "#000000", 0.35)
		L[#L + 1] = tip_row("gpu", bar(0, C.muted, 16) .. " " .. fg(C.faint, "---%  --°C"))
		L[#L + 1] = tip_row("", fg(C.faint, string.rep("·", 28)))
		L[#L + 1] = tip_row("vram", bar(0, C.muted, 16) .. " " .. fg(C.faint, "-.-") .. fg(dim, " / -.- GB"))
	end
	L[#L + 1] = tip_rule()
	L[#L + 1] = tip_row("ram", bar(_mem.perc, mlc, 16) .. " " .. fg(mlc, string.format("%3d%%", _mem.perc))
		.. "  " .. fg(C.text, string.format("%.1f", _mem.used / 1024)) .. fg(C.muted, string.format(" / %.1f GB", _mem.total / 1024)))
	L[#L + 1] = tip_row("swap", bar(swap_perc, load_color(swap_perc), 16) .. " " .. fg(load_color(swap_perc),
		string.format("%3d%%", swap_perc)) .. "  " .. fg(C.text, string.format("%.1f GB", _mem.swap / 1024)))
	L[#L + 1] = tip_rule()
	-- The CPU column occupies 16 name cells and 7 value cells.
	local ranks = {}
	for k = 1, 5 do
		local a, b = _top_cpu[k], _top_mem[k]
		local left = a and (fg(C.text, esc(pad(a.name:sub(1, 15), 16))) .. fg(load_color(a.val * 2), string.format("%6.1f%%", a.val)))
			or fg(C.faint, pad(string.rep("·", 12 - k), 16) .. " ---.-%") -- same width as "%6.1f%%"
		local right = b and (fg(C.text, esc(pad(b.name:sub(1, 15), 16))) .. fg(load_color(b.val / math.max(0.1, _mem.total / 1024) * 300),
			string.format("%5.2fG", b.val))) or fg(C.faint, pad(string.rep("·", 11 - k), 16) .. " -.--G") -- "%5.2fG"
		ranks[#ranks + 1] = left .. "   " .. right
	end
	return tip(L), table.concat(ranks, "\n")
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
	local details, heading, ranks = textbox(), textbox(), textbox()
	heading:set_markup(fg(C.accent, pad("top cpu", 26) .. "top memory"))
	local processes = require("configuration.system_processes")({
		C = C, fg = fg, esc = esc, textbox = textbox, hover_fx = hover_fx, lerp_hex = lerp_hex,
	})
	local header = wibox.layout.align.horizontal(heading, nil, processes.find)
	header.expand = "inside"
	local pop = new_popup(wibox.layout.fixed.vertical(details, header, ranks, hline(), processes.widget))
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
			local overview, ranking = sys_markup()
			details:set_markup(overview)
			ranks:set_markup(ranking)
		end,
	})
	processes.popup = pop
end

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
	if not _net.loaded then -- first check still running: hold the space with a faint bar
		local dim = lerp_hex(C.muted, "#000000", 0.35)
		_nettb:set_markup(ic(IC.wifi, C.faint) .. " " .. fg(dim, "[") .. fg(C.faint, string.rep("·", TW.net_cells)) .. fg(dim, "]"))
		return
	end
	if not _net.online then -- nothing to measure: a hatched bar that says why, like muted volume
		local st = _net.state
		local col = st == "connecting" and C.yellow or C.red
		local word = st == "connecting" and "JOINING" or st == "off" and "WIFI OFF" or st == "nodev" and "NO WIFI" or "OFFLINE"
		local cells = TW.net_cells
		local br, hatch = lerp_hex(col, "#000000", 0.45), lerp_hex(col, "#000000", 0.55)
		local n = #word
		if n > cells then word = word:sub(1, cells); n = cells end
		local left = (cells - n) // 2
		local h = st == "connecting" and "·" or "╱"
		_nettb:set_markup(ic(st == "connecting" and IC.wifi or "\u{f05aa}", col) .. " "
			.. fg(br, "[") .. fg(hatch, string.rep(h, left)) .. fg(col, "<b>" .. word .. "</b>")
			.. fg(hatch, string.rep(h, cells - n - left)) .. fg(br, "]"))
		return
	end
	local off = false
	-- arrows in saturated colours that light up with traffic: dim when idle, then brighter
	-- the more is moving (log scale: ~1 KB/s is a glow, ~1 MB/s is full)
	local function glow(v, col)
		if v < 0.3 then return lerp_hex(col, "#000000", 0.7) end
		local k = math.min(1, 0.45 + math.log(v + 1, 10) / 3 * 0.55)
		return lerp_hex(lerp_hex(col, "#000000", 0.7), col, k)
	end
	_nettb:set_markup(
		ic(IC.down, off and C.red or glow(dl, "#21e07a")) .. " " .. fg(TW.col(C.text, TW.net_d), speed(dl)) .. "  "
		.. ic(IC.up, off and C.red or glow(ul, "#ffa41b")) .. " " .. fg(TW.col(C.text, TW.net_u), speed(ul))
	)
end
TW.net_d, TW.net_u = TW.new(function() TW.net_draw() end), TW.new(function() TW.net_draw() end)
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
		if _net.ticks > 2 then -- lain's first readings are counter deltas from zero
			table.insert(_net.hd, dl); table.insert(_net.hu, ul)
			if #_net.hd > 68 then table.remove(_net.hd, 1) end
			if #_net.hu > 68 then table.remove(_net.hu, 1) end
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
			_net.online = _net.iface ~= ""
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
;(function()
	local debounce = gears.timer({ timeout = 0.4, single_shot = true, callback = function() update_netinfo() end })
	local function follow()
		awful.spawn.easy_async({ "pkill", "--full", "--uid", os.getenv("USER"), "^nmcli monitor --awesome-bar" }, function()
			awful.spawn.with_line_callback({ "bash", "-c", "exec -a 'nmcli monitor --awesome-bar' nmcli monitor" }, {
				stdout = function() debounce:again() end,
				exit = function() gears.timer.start_new(5, function() follow(); return false end) end,
			})
		end)
	end
	follow()
end)()
local netwidget = _nettb
TW.net_draw() -- placeholder right away

-- ── network hover window: header, [tabs], a fixed-size page, and a one-line footer ──
-- The card is a fixed size (measured from the font), so switching tabs, scanning, or
-- long names never make it grow or shrink.
;(function()
	local CW, ROWS = 36, 8 -- card width in characters; network rows on the networks page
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
		w:buttons(awful.button({}, 1, on_click))
		return w
	end
	local function label(icon, icol, text, col)
		return fg(C.muted, "[") .. ic(icon, icol) .. " " .. fg(col or C.text, text) .. fg(C.muted, "]")
	end
	local function nm(args, ok_msg, fail_prefix, after)
		awful.spawn.easy_async(args, function(stdout, stderr, _, code)
			if code == 0 then
				if ok_msg then set_status(ok_msg, C.green, 4) end
			else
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
	local function render_head()
		local st = _net.state
		local wired = _net.wired and _net.online
		local icon, icol, name, right
		if st == "connected" then
			icon, icol, name = IC.wifi, C.accent, fg(C.bright, "<b>" .. esc(_net.ssid) .. "</b>")
			right = sigbars(_net.signal) .. " " .. fg(sigcol(_net.signal), dimz(string.format("%03d%%", _net.signal)))
		elseif st == "connecting" then icon, icol, name, right = IC.wifi, C.yellow, fg(C.yellow, "<b>connecting</b>"), fg(C.yellow, SPIN[phase % #SPIN + 1])
		elseif wired then icon, icol, name, right = IC_ETH, C.green, fg(C.bright, "<b>ethernet</b>"), fg(C.green, "online")
		elseif st == "off" then icon, icol, name, right = IC_OFF, C.red, fg(C.red, "<b>wifi off</b>"), fg(C.red, "offline")
		elseif st == "nodev" then icon, icol, name, right = IC_OFF, C.red, fg(C.red, "<b>no wifi adapter</b>"), ""
		else icon, icol, name, right = IC_OFF, C.red, fg(C.red, "<b>not connected</b>"), fg(C.red, "offline") end
		local left = ic(icon, icol) .. "  " .. name
		local gap = math.max(1, CW - visible_len(left) - visible_len(right) - 1)
		head_tb:set_markup(left .. string.rep(" ", gap) .. right)
	end

	-- ── tabs: [overview]  networks   details ──
	local TABS = { "overview", "networks", "details" }
	local tabs_row = wibox.widget({ spacing = 2, layout = wibox.layout.fixed.horizontal })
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
		local b = sq_button(function() if tab ~= name then switch(name) end end)
		tab_btn[name] = b
		tabs_row:add(b)
	end
	local function render_tabs()
		for _, name in ipairs(TABS) do
			local b = tab_btn[name]
			local lab = name
			if name == "networks" then lab = lab .. (#nets > 0 and not radio_off() and string.format(" %02d", math.min(99, #nets)) or " --") end
			if name == tab then
				b._tb:set_markup(fg(C.accent, "<b>[" .. lab .. "]</b>"))
			else
				b._tb:set_markup(fg(C.muted, " " .. lab .. " "))
			end
		end
	end

	-- ── overview ──
	local graph
	local ov_tb = wibox.widget({ font = FONT, valign = "top", widget = wibox.widget.textbox })
	local b_disc = sq_button(function()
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
	local b_radio = sq_button(function()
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
		graph:set_markup(table.concat({
			fg(axis, "  ") .. dn[1],
			fg(C.green, "↓ ") .. dn[2],
			fg(UP_COL, "↑ ") .. up[1],
			fg(axis, "  ") .. up[2],
		}, "\n"))
	end
	pages.overview = wibox.widget({
		ov_tb,
		graph,
		{ b_disc, b_radio, spacing = 6, layout = wibox.layout.fixed.horizontal },
		spacing = 6,
		layout = wibox.layout.fixed.vertical,
	})
	local function render_overview()
		local st, L = _net.state, {}
		local function speed_col(v, col, arrow)
			return ic(arrow, col) .. " " .. fg(col, speed_plain(v))
		end
		if st == "connected" then
			L[#L + 1] = tip_row("signal", bar(_net.signal, sigcol(_net.signal), 16) .. " " .. fg(sigcol(_net.signal), dimz(string.format("%03d%%", _net.signal))))
		elseif _net.wired and _net.online then L[#L + 1] = tip_row("wifi", fg(C.muted, "idle — using ethernet"))
		elseif st == "off" then L[#L + 1] = tip_row("wifi", fg(C.muted, "radio switched off"))
		elseif st == "nodev" then L[#L + 1] = tip_row("wifi", fg(C.muted, "no wireless device"))
		elseif st == "connecting" then L[#L + 1] = tip_row("wifi", fg(C.yellow, "joining " .. SPIN[phase % #SPIN + 1]))
		else L[#L + 1] = tip_row("wifi", fg(C.muted, "pick one in ") .. fg(C.accent, "networks")) end
		if _net.online then
			L[#L + 1] = tip_row("down", speed_col(_net.dl, C.green, IC.down))
			L[#L + 1] = tip_row("up", speed_col(_net.ul, C.yellow, IC.up))
		else
			L[#L + 1] = tip_row("down", fg(C.faint, "—"))
			L[#L + 1] = tip_row("up", fg(C.faint, "—"))
		end
		local connected = st == "connected"
		local function dv(x, n)
			if not connected then return fg(C.faint, "—") end
			if not detail.loaded then return shimmer(n, #L * 3) end
			return (x and x ~= "") and fg(C.text, esc(x)) or fg(C.faint, "—")
		end
		ov_tb:set_markup(table.concat(L, "\n"))
		graph.render()
		b_disc.visible = st ~= "nodev" and st ~= "off"
		if st == "connecting" then b_disc._tb:set_markup(label(IC_OFF, C.yellow, "cancel"))
		elseif st == "connected" then b_disc._tb:set_markup(label(IC_OFF, C.red, "disconnect"))
		else b_disc._tb:set_markup(label(IC_LINK, C.green, "reconnect")) end
		b_radio.visible = st ~= "nodev"
		b_radio._tb:set_markup(label(IC_POWER, st == "off" and C.green or C.muted, st == "off" and "wifi on" or "wifi off"))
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
			if net.active then set_status("already on " .. net.ssid, C.muted, 3); refresh(); return end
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
				local name = n.ssid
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
		pw_tb:set_markup(fg(C.muted, "join ") .. fg(C.bright, "<b>" .. esc(ask.ssid) .. "</b>") .. "\n\n"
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
		set_status("connecting to " .. n.ssid, C.yellow, nil, true)
		local args
		if pw then args = { "nmcli", "device", "wifi", "connect", n.ssid, "password", pw }
		elseif known[n.ssid] then args = { "nmcli", "connection", "up", "id", known[n.ssid] }
		else args = { "nmcli", "device", "wifi", "connect", n.ssid } end
		if _net.dev ~= "" and not known[n.ssid] then args[#args + 1] = "ifname"; args[#args + 1] = _net.dev end
		pop._dragging = true -- keep the card open until we know how it went
		nm(args, "connected to " .. n.ssid, "couldn't connect", function(ok, out)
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
			if secret and not show_ip then return fg(C.faint, mask) end
			return fg(C.text, esc(x))
		end
		local L = {
			tip_row("ip", _net.ip == "" and fg(C.faint, "—") or (show_ip and fg(C.text, esc(_net.ip)) or fg(C.faint, "•••.•••.•••.•••"))),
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
	dt_tb:buttons(awful.button({}, 1, function() show_ip = not show_ip; refresh() end))

	-- ── footer: status messages, or a hint for the page ──
	local function render_footer()
		if status.text and now() > status.until_t then status.text = nil end
		if status.text then
			footer:set_markup((status.spin and fg(status.col, SPIN[phase % #SPIN + 1] .. " ") or "") .. fg(status.col, esc(status.text)))
		elseif tab == "networks" and ask.ssid then footer:set_markup(fg(C.faint, "esc or ← back to cancel"))
		elseif tab == "networks" then footer:set_markup(fg(C.faint, "click to join · ") .. fg(C.muted, "· ") .. fg(C.faint, "saved"))
		elseif tab == "details" then footer:set_markup(fg(C.faint, show_ip and "click to hide addresses" or "click to show addresses"))
		else
			local pd, pu = graph.peaks()
			footer:set_markup(fg(C.faint, "60 s · peak ") .. fg(C.green, "↓" .. speed_plain(pd)) .. "  " .. fg(lerp_hex(C.yellow, "#000000", 0.15), "↑" .. speed_plain(pu)))
		end
	end

	-- page height: the networks page (scan row + ROWS rows) is the tallest
	local PAGE_H = LH * (ROWS + 1) + 4 + 4
	local function rule() return wibox.widget({ markup = RULE_LINE, font = FONT, forced_height = LH, widget = wibox.widget.textbox }) end
	local layout = wibox.widget({
		{
			head_tb,
			rule(),
			tabs_row,
			rule(),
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

local VOL_RED, VOL_WHITE, VOL_ORANGE, VOL_BOOST = "#ff9bac", "#f2f5fb", "#f5a35c", "#ff4040"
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
	MIC.render()
	awful.spawn({ "pactl", "set-source-mute", "@DEFAULT_SOURCE@", "toggle" }, false)
end
function MIC.step(d)
	MIC.vol = math.max(0, math.min(150, MIC.vol + d))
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
function emit_volume()
	awful.spawn.easy_async_with_shell(
		"pactl get-sink-volume @DEFAULT_SINK@ | head -1 | awk '{print $5}' | tr -d '%'; pactl get-sink-mute @DEFAULT_SINK@ | awk '{print $2}'",
		function(stdout)
			local vol = tonumber(stdout:match("^%s*(%d+)")) or 0
			local muted = stdout:find("yes") ~= nil
			awesome.emit_signal("signal::volume", vol, muted)
		end
	)
end
local function update_sink_name()
	awful.spawn.easy_async_with_shell(
		"pactl list sinks | awk -v s=\"$(pactl get-default-sink)\" '$1==\"Name:\"{n=$2} $1==\"Description:\" && n==s{sub(/^[ \\t]*Description: /,\"\");print;exit}'",
		function(out) _vol_sink = out:gsub("%s+$", "") end
	)
end

awesome.connect_signal("signal::volume", function(vol, muted)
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

local _vol_subscribed = false
local function subscribe_volume()
	if _vol_subscribed then return end
	_vol_subscribed = true
	awful.spawn.easy_async({ "pkill", "--full", "--uid", os.getenv("USER"), "^pactl subscribe" }, function()
		awful.spawn.with_line_callback(
			{ "sh", "-c", "LANG=C pactl subscribe 2>/dev/null | grep --line-buffered \"on sink #\\|on server\\|on source #\"" },
			{ stdout = function(line)
				if line:find("on source #") then MIC.check_mute(); return end
				emit_volume()
				if line:find("server") then update_sink_name() end
			end }
		)
	end)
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
subscribe_volume()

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
local _vol_hover = new_popup(wibox.widget({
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
}))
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
		if not VD then return { fg(C.muted, "reading…") } end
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
				L[#L + 1] = tip_row("port", fg(C.accent, esc(active))
					.. (#others > 0 and fg(C.muted, esc("  (also " .. table.concat(others, ", ") .. ")")) or ""))
			end
			local fmt, chn, rate = (sink.sample_specification or ""):match("(%S+)%s+(%d+)ch%s+(%d+)Hz")
			local lat = sink.latency and tonumber(sink.latency.actual)
			if fmt then
				L[#L + 1] = tip_row("format", fg(C.text, fmt) .. fg(C.faint, " · ") .. fg(C.text, chn .. "ch")
					.. fg(C.faint, " · ") .. fg(C.text, string.format("%g kHz", tonumber(rate) / 1000))
					.. (lat and (fg(C.faint, " · ") .. fg(C.text, string.format("%d ms", math.floor(lat / 1000 + 0.5)))) or ""))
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
local NP_WIDTH = 30   -- characters of artist/title shown
local NP_BAR = 5      -- progress bar cells
local MI = {
	prev = "\u{f048}", play = "\u{f04b}", pause = "\u{f04c}", next = "\u{f051}",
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
local _np_prev, _np_toggle, _np_next = textbox(), textbox(), textbox()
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
local nowplaying = wibox.widget({
	{
		interactive(_np_prev, 3), interactive(_np_toggle, 3), interactive(_np_next, 3),
		spacing = 1, layout = wibox.layout.fixed.horizontal,
	},
	_np_faded,
	spacing = 6,
	layout = wibox.layout.fixed.horizontal,
})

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
local function np_render_all()
	if _np.status == "" then
		_np_player:set_markup(ic(MI.note, C.muted))
		_np_prev:set_markup(ic(MI.prev, C.faint))
		_np_toggle:set_markup(ic(MI.play, C.faint))
		_np_next:set_markup(ic(MI.next, C.faint))
		-- no effects on the idle text: drop any decode/ripple in flight
		_np.fx.t_decode, _np.fx.t_ripple, _np.fx.glitch = nil, nil, nil
		if _np.fx.clock.started then _np.fx.clock:stop() end
		_np_text:set_markup(fg(C.faint, "nothing playing"))
		_np_scroller:pause()
		_np_scroller:reset_scrolling()
		np_render_progress()
		if _np.on_change then _np.on_change() end
		return
	end
	local playing = _np.status == "Playing"
	local pglyph, pcol = player_style(_np.player)
	_np_player:set_markup(ic(pglyph, playing and pcol or lerp_hex(pcol, "#000000", 0.4)))
	_np_prev:set_markup(ic(MI.prev, C.muted))
	_np_toggle:set_markup(ic(playing and MI.pause or MI.play, C.grey))
	if playing and not _np.fx.clock.started then _np.fx.clock:start() end -- strobe + glitches
	_np_next:set_markup(ic(MI.next, C.muted))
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
		awful.spawn.easy_async({ "playerctl", "-p", _np.instance, "position" }, function(out)
			local p = tonumber(out)
			if p and not _seeking and p >= 0.5 then _np.pos = p; np_render_progress() end
		end)
	end,
})
_np_pos_timer:start()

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
		_np.status, _np.key = "", ""
		_np.art, _np.instance, _np.pos, _np.len = "", "", 0, 0
		np_render_all()
		return
	end
	local key = (f[2] or "") .. (f[3] or "") .. (f[4] or "")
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
-- follow metadata/status changes; restart the follower if it ever exits
local function np_follow()
	awful.spawn.easy_async({ "pkill", "--full", "--uid", os.getenv("USER"), "^playerctl --follow metadata --format \\{\\{status" }, function()
		awful.spawn.with_line_callback({ "playerctl", "--follow", "metadata", "--format", NP_FORMAT }, {
			stdout = function(line) np_apply(line) end,
			exit = function() gears.timer.start_new(3, function() np_follow(); return false end) end,
		})
	end)
end
np_render_all()
np_query()
np_follow()

local function pctl(...)
	local args = { "playerctl" }
	if _np.instance ~= "" then args[#args + 1] = "-p"; args[#args + 1] = _np.instance end
	for _, a in ipairs({ ... }) do args[#args + 1] = a end
	awful.spawn(args, false)
end
local function np_cmd(cmd)
	return function()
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
		awful.button({}, 4, function() pctl("position", "5+") end),
		awful.button({}, 5, function() pctl("position", "5-") end)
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
	local face = self._surf
	if self._flip then
		local p = self._flip
		cr:scale(math.max(0.03, math.abs(math.cos(math.pi * p))), 1)
		if p < 0.5 then face = self._old end
	end
	cr:save()
	cr:arc(0, 0, r, 0, 2 * math.pi)
	cr:clip()
	cr:rotate(self._angle)
	if face then
		cr:set_source_surface(face, -ART_SIZE / 2, -ART_SIZE / 2)
		cr:paint()
	else -- no cover: a plain dark disc with a light streak so the spin is still visible
		cr:set_source(gears.color("#11151f")); cr:paint()
		cr:set_source(gears.color("#1f2636"))
		cr:move_to(0, 0); cr:arc(0, 0, r, -0.35, 0.35); cr:close_path(); cr:fill()
	end
	-- faint grooves
	cr:set_line_width(1)
	for _, gr in ipairs({ r * 0.55, r * 0.72, r * 0.88 }) do
		cr:set_source_rgba(0, 0, 0, 0.18)
		cr:arc(0, 0, gr, 0, 2 * math.pi); cr:stroke()
	end
	cr:restore()
	-- white hub ring + black spindle hole (these don't need to rotate)
	cr:set_source(gears.color("#b4bbc8"))
	cr:arc(0, 0, r * 0.20, 0, 2 * math.pi); cr:fill()
	cr:set_source(gears.color("#000000"))
	cr:arc(0, 0, r * 0.13, 0, 2 * math.pi); cr:fill()
	-- thin rim
	cr:set_source_rgba(1, 1, 1, 0.10)
	cr:set_line_width(1)
	cr:arc(0, 0, r - 0.5, 0, 2 * math.pi); cr:stroke()
	-- tilt shading: the side facing the pointer catches light, the far side falls into shade
	if amt > 0.002 then
		local dx, dy = math.cos(theta) * r, math.sin(theta) * r
		local pat = require("lgi").cairo.LinearPattern(dx, dy, -dx, -dy)
		pat:add_color_stop_rgba(0, 1, 1, 1, 0.16 * amt)
		pat:add_color_stop_rgba(0.5, 1, 1, 1, 0)
		pat:add_color_stop_rgba(1, 0, 0, 0, 0.30 * amt)
		cr:set_source(pat)
		cr:arc(0, 0, r, 0, 2 * math.pi); cr:fill()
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
		animate(_cd.flipper, 0, 1, 0.55, function(p)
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
		if not (g and g.mode == "scrub") then -- while scrubbing the pointer turns the disc
			local target = _np.status == "Playing" and _cd.RPS or 0
			if fx.hold then target = -0.35 * fx.hold end -- charging winds the disc backwards
			local k = 1 - math.exp(-dt * (math.abs(_cd._vel) > math.abs(target) and 2.2 or 3))
			_cd._vel = _cd._vel + (target - _cd._vel) * k
			if math.abs(_cd._vel - target) < 0.002 then _cd._vel = target end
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
		-- while the disc is held / scrubbed it stops leaning and eases back flat
		if not _cd.grab and _cd._cx and _cd.card and _cd.card.visible then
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
local _card_title = wibox.widget({ font = FONT, valign = "center", widget = wibox.widget.textbox })
local _card_text = textbox()              -- artist / album
local _card_pos, _card_seek, _card_time = textbox(), textbox(), textbox() -- elapsed · draggable bar · length
local _card_ctl_play = textbox()
local _card_controls = wibox.widget({ spacing = 4, layout = wibox.layout.fixed.horizontal })
for _, b in ipairs({ { MI.prev, "previous" }, { false, "play-pause" }, { MI.next, "next" } }) do
	local tbw = b[1] and textbox() or _card_ctl_play
	if b[1] then tbw:set_markup(ic(b[1], C.text)) end
	tbw:buttons(gears.table.join(awful.button({}, 1, np_cmd(b[2]))))
	_card_controls:add(interactive(wibox.widget({ tbw, left = 6, right = 6, widget = wibox.container.margin }), 0))
end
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
local _np_card = awful.popup({
	visible = false, ontop = true, type = "tooltip", bg = C.bg, border_width = 0,
	shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 8) end,
	widget = {
		{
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
				{ _card_controls, top = 4, widget = wibox.container.margin },
				layout = wibox.layout.fixed.vertical,
			},
			spacing = 18,
			layout = wibox.layout.fixed.horizontal,
		},
		left = 14, right = 18, top = 14, bottom = 14, widget = wibox.container.margin,
	},
})
_cd.card = _np_card -- for the tilt timer, defined above the card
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
	local url = _np.status == "Playing" and _np.art or ""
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
		_card_head.status:set_markup(fg(C.lavender, " [idle]"))
		_card_head.player:set_markup("")
		_card_title:set_markup(fg(C.bright, "<b>Nothing playing</b>"))
		_card_text:set_markup(fg(C.accent, "artist  —") .. "\n" .. fg(C.muted, "album   —"))
		_card_pos:set_markup(fg(C.muted, "--:--"))
		_card_seek:set_markup(bar(0, C.lavender, CARD_CELLS))
		_card_time:set_markup(fg(C.muted, "--:--"))
		_card_ctl_play:set_markup(ic(MI.play, C.accent))
		if _cd_timer.started then _cd_timer:stop() end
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
	if _np.album ~= "" then sub = sub .. "\n" .. fg(C.lavender, "<i>" .. esc(cut(_np.album, 40)) .. "</i>") end
	_card_text:set_markup(sub)
	local known = _np.len > 0
	local pct = known and (_np.pos / _np.len * 100) or 0
	_card_pos:set_markup(fg(_seeking and C.bright or C.text, mmss(_np.pos)))
	_card_seek:set_markup(bar(pct, _seeking and C.bright or col, CARD_CELLS))
	_card_time:set_markup(fg(C.muted, known and mmss(_np.len) or "--:--"))
	_card_ctl_play:set_markup(ic(playing and MI.pause or MI.play, col))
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
attach_popup({ nowplaying }, _np_card, {
	on_show = function()
		_cd._t_last = nil
		_cd.tilt_timer:again()
		gears.timer.delayed_call(_np.on_change) -- the card is visible by the time artwork loads
	end,
	on_hide = function()
		if _cd_timer.started then _cd_timer:stop() end
		_cd.tilt_timer:stop(); _cd._tx, _cd._ty, _cd._t_last = 0, 0, nil
	end,
	refresh = card_render,
})

-- the CD as a control:
--   click         play / pause (a pulse ripples out; pausing brakes the disc, playing spins it up)
--   drag around   scrub: the disc turns with the pointer, clockwise = forward, ~20 s per turn;
--                 a tick ring shows the position; let go to seek (a quick flick keeps it spinning)
--   hold          the disc winds back while a tick ring charges; when full it whips forward
--                 into the next track. Let go early to cancel.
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
_cd:connect_signal("button::press", function(_, _, _, button)
	if button ~= 1 or _np.status == "" or not _cd._cx or _cd.grab then return end
	local cx, cy = _cd.card.x + _cd._cx, _cd.card.y + _cd._cy
	local m = mouse.coords()
	local g = { t0 = now(), t = now(), mode = "press", x0 = m.x, y0 = m.y, cx = cx, cy = cy, vel = 0,
		a = math.atan(m.y - cy, m.x - cx) }
	_cd.grab = g
	_cd.card._dragging = true
	_cd.wake()
	mousegrabber.run(function(mm)
		local dx, dy = mm.x - g.cx, mm.y - g.cy
		if mm.buttons[1] then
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
	local S, SP = 18, 10 -- icon size, gap between icons
	beautiful.systray_icon_spacing = SP
	local tray = wibox.widget.systray()
	tray:set_base_size(S)
	local pop -- set below
	-- bar button: one small triangle (▾ closed, ▴ open), accent while open
	local btn = textbox()
	local function update_btn()
		local n = awesome.systray() or 0
		local open = pop and pop.visible
		btn:set_markup(fg(open and C.accent or (n == 0 and C.empty or C.text), "<b>" .. (open and "▴" or "▾") .. "</b>"))
	end
	gears.timer({ timeout = 2, call_now = true, autostart = true, callback = update_btn })
	local button = interactive(wibox.widget({ btn, left = 2, right = 2, widget = wibox.container.margin }), 2)

	-- One bracketed strip for the native tray icons.
	local holder = wibox.widget({ tray, strategy = "exact", width = S, height = S, widget = wibox.container.constraint })
	local left, right = textbox(), textbox()
	left:set_markup(fg(C.accent, "[░"))
	right:set_markup(fg(C.accent, "░]"))
	local strip = wibox.widget({
		{ left, holder, right, spacing = 8, layout = wibox.layout.fixed.horizontal },
		left = 6, right = 6, top = 4, bottom = 4, widget = wibox.container.margin,
	})
	local ink = wibox.container.background(strip, C.deep, function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 4) end)
	local icons = wibox.container.place(ink)
	local function size_tray()
		local n = awesome.systray() or 0
		holder.width = math.max(1, n * (S + SP) - SP)
	end

	local title, count = textbox(), textbox()
	title:set_markup(fg(C.accent, "[") .. fg(C.bright, "<b> tray </b>") .. fg(C.accent, "]"))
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
	pop = new_popup(wibox.widget({
		{ title, hline(), count, expand = "inside", layout = wibox.layout.align.horizontal },
		{ icons, top = 4, draw_empty = false, widget = wibox.container.margin },
		{ procs.widget, top = 6, widget = wibox.container.margin },
		hist_wrap,
		layout = wibox.layout.fixed.vertical,
	}))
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
			icons.visible = n > 0
			size_tray()
			update_btn()
		end,
	})
	pop:connect_signal("property::visible", update_btn) -- flip the arrow as it opens/closes
	button:buttons(gears.table.join(awful.button({}, 1, function()
		if pop.visible then pop._close() else pop._show(button) end
	end)))
	TW.tray_pop, TW.tray_button = pop, button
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
		if c == client.focus then
			c.minimized = true
		else
			c:emit_signal("request::activate", "tasklist", { raise = true })
		end
	end),
	awful.button({}, 2, function(c) c:kill() end),
	awful.button({}, 3, function()
		awful.menu.client_list({ theme = { width = 250 } })
	end),
	awful.button({}, 4, function() awful.client.focus.byidx(1) end),
	awful.button({}, 5, function() awful.client.focus.byidx(-1) end)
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
		dimz = dimz, lerp_hex = lerp_hex, new_popup = new_popup, attach_popup = attach_popup, textbox = textbox },
	close_popups = function() for _, p in ipairs(_all_popups) do if p.visible and p._close then p._close() end end end,
	mytextclock = mytextclock,
	weatherwidget = weatherwidget,
	volwidget = volwidget,
	volgroup = MIC.volgroup,
	todaygroup = _td.group,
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
	systray = systray,
}
