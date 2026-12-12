-- ── AI usage card (the ✦ on the bar) ─────────────────────────────────────────────────────
-- Claude Code · Codex · opencode, each with its plan next to its name:
--   activity ─────────────────────────── 2m  [↻ refresh]
--   ◆ Claude Code · Pro                                   ●
--     5-hour  [███████████░░░] 89% left  3h 12m
--     weekly  [█████████████░] 98% left  fri 18:00
--     models  sonnet 96% · opus 100%
--   …
-- Layout is fixed: every provider owns exactly four lines, built once and only re-labelled,
-- and the card has a fixed width. Refreshing / loading / errors never add, remove or resize
-- anything: the card can't jump or flicker. Bars and percentages tween to new values, sweep
-- in when the card opens, and shimmer while a refresh runs.
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local GLib = require("lgi").GLib
local comp = require("configuration.wibox_components")
local json = require("lain.util.dkjson")

local C, H = comp.colors, comp.helpers
local fg, esc, ic = comp.fg, comp.esc, comp.ic
local lerp = H.lerp_hex
local SCRIPT = gears.filesystem.get_configuration_dir() .. "scripts/ai_credits.py"
local CACHE_TTL = 300
local ASSET_DIR = gears.filesystem.get_configuration_dir() .. "assets/ai"
local function now() return GLib.get_monotonic_time() / 1e6 end
local function ease(t) t = math.max(0, math.min(1, t)); return 1 - (1 - t) ^ 3 end

local W = 47 -- card width in characters
local CELLS = 14 -- bar cells
local SPIN = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }

local providers = {
	{ id = "claude", name = "Claude Code", accent = "#e79578", icon = ASSET_DIR .. "/claude.png" },
	{ id = "codex", name = "Codex", accent = "#46d6a7", icon = ASSET_DIR .. "/openai.png" },
	{ id = "opencode", name = "opencode", accent = "#b4a2ff", glyph = "\u{f121}" },
}
local LABEL = { ["5h"] = "5-hour", ["7d"] = "weekly" }

-- ── text helpers ──
local probe = wibox.widget({ font = comp.font, text = string.rep("x", 20), widget = wibox.widget.textbox })
local pw20, LH = probe:get_preferred_size(screen.primary)
local CHW = pw20 / 20
local function line()
	local t = H.textbox()
	t.forced_height = LH -- one line, always: long text is cut, never wrapped onto a second
	t.ellipsize, t.wrap = "end", "char"
	return t
end
local pad = H.pad
local function money(v) return v >= 100 and string.format("$%.0f", v) or string.format("$%.2f", v) end
local function tokens(n)
	n = tonumber(n) or 0
	if n >= 1e6 then return string.format("%.1fm", n / 1e6) end
	if n >= 1e3 then return string.format("%.0fk", n / 1e3) end
	return tostring(math.floor(n))
end
local function until_text(ts)
	ts = tonumber(ts)
	if not ts or ts <= 0 then return "" end
	local d = math.floor(ts - os.time())
	if d <= 0 then return "now" end
	if d < 3600 then return math.ceil(d / 60) .. "m" end
	if d < 86400 then return string.format("%dh %02dm", d // 3600, d % 3600 // 60) end
	return os.date("%a %H:%M", math.floor(ts)):lower()
end
local function ago(ts)
	if not ts then return "" end
	local d = os.time() - ts
	if d < 60 then return "now" elseif d < 3600 then return math.floor(d / 60) .. "m"
	elseif d < 86400 then return math.floor(d / 3600) .. "h" end
	return math.floor(d / 86400) .. "d"
end

-- ── state ──
local state = { providers = {}, loading = false, pending = {} }
local rows_anim = {} -- every animated bar, keyed by provider..index: { cur, from, target, t0, dur }
local fades = {}     -- lines fading up while the card opens: { widget, t0 }
local clock -- the one animation clock (runs only while something moves)

-- a bar's displayed value tweens toward its target
local function tween(key, target, delay)
	local r = rows_anim[key]
	if not r then r = { cur = 0 }; rows_anim[key] = r end
	if r.target == target and not delay then return end
	r.from, r.target, r.t0, r.dur = r.cur, target, now() + (delay or 0), 0.6
	clock:again()
end
local function shown(key) local r = rows_anim[key]; return r and r.cur or 0 end

-- ── the card's widgets (built once) ──
local sections = {}
local body = wibox.layout.fixed.vertical()
-- ── github: your contribution graph, above the AIs ──
--    github · Kono-o                     339 this year · 4 day streak
--   · • ■ ■ … the last 45 weeks, a column per week: a faint dot for an empty day, a rounded
--          square for a day with activity — bigger and greener the busier it was
-- (from `gh api graphql`, refreshed with the AIs, at most every 30 min)
local GH = { head = line(), data = nil, at = 0, loading = false }
GH.graph = wibox.widget.base.make_widget(nil, nil, { enable_properties = true })
do
	local gsec = wibox.layout.fixed.vertical(GH.head)
	gsec:add(wibox.container.margin(GH.graph, math.ceil(2 * CHW), 0, 3, 2))
	GH.lock = comp.TW.size_lock(gsec)
	-- section headings, like the today card's: a small coloured tag and a rule to the edge
	function GH.heading(text, col)
		local t = line()
		t.forced_width = nil
		-- (a text rule, the card's width minus the tag: ascii like the today card's heads)
		t:set_markup(fg(col, "<b>" .. text .. "</b>") .. " " .. fg("#3a4252", string.rep("─", W - 3 - utf8.len(text))))
		return wibox.container.margin(t, 0, 0, 2, 3)
	end
	body:add(GH.lock) -- (its "activity" heading, which carries the refresh button, goes in first below)
	body:add(wibox.container.margin(GH.heading("ai token limits", C.lavender), 0, 0, 6, 0))
end
local GH_WEEKS = W - 2
local GH_SHADES = { "#0e4429", "#006d32", "#26a641", "#39d353" }
function GH.graph:fit(_, width)
	local cell = math.floor((W - 2) * CHW / GH_WEEKS)
	return GH_WEEKS * cell, 7 * cell
end
function GH.graph:draw(_, cr, w, h)
	local cell = math.floor(w / GH_WEEKS)
	local d = not GH.pending and GH.data
	local weeks, level = {}, nil
	if d then
		for i = math.max(1, #d.weeks - GH_WEEKS + 1), #d.weeks do weeks[#weeks + 1] = d.weeks[i] end
		-- levels: quartiles of your non-zero days, like GitHub's own scale
		local counts = {}
		for _, wk in ipairs(d.weeks) do for _, day in ipairs(wk) do if day > 0 then counts[#counts + 1] = day end end end
		table.sort(counts)
		local function q(f) return counts[math.max(1, math.floor(#counts * f))] or 1 end
		local q1, q2, q3 = q(0.25), q(0.5), q(0.75)
		level = function(n) return n <= q1 and 1 or n <= q2 and 2 or n <= q3 and 3 or 4 end
	end
	local shimmer = not d and ((now() * 14) % (GH_WEEKS + 16) - 8) or nil
	for c = 1, GH_WEEKS do
		for r = 1, 7 do
			local n = d and weeks[c] and weeks[c][r]
			local cx, cy = (c - 0.5) * cell, (r - 0.5) * cell
			if n and n > 0 then
				local lv = level(n)
				local sz = cell * (0.42 + 0.14 * lv) -- bigger the busier
				cr:save(); cr:translate(cx - sz / 2, cy - sz / 2)
				gears.shape.rounded_rect(cr, sz, sz, sz * 0.3)
				cr:set_source(gears.color(GH_SHADES[lv])); cr:fill()
				cr:restore()
				cr:new_path()
			elseif n or not d then -- an empty day (or, still loading, a shimmering dot)
				local col = "#2a3140"
				if shimmer then
					local dd = math.abs(c - shimmer)
					col = dd < 1.5 and "#4a5468" or dd < 3 and "#343c4c" or "#232936"
				end
				cr:set_source(gears.color(col))
				cr:arc(cx, cy, math.max(0.8, cell * 0.09), 0, 2 * math.pi); cr:fill()
			end
		end
	end
end
function GH.render()
	local d = not GH.pending and GH.data
	GH.graph:emit_signal("widget::redraw_needed")
	if not d then
		GH.head:set_markup(ic("\u{f09b}", C.muted) .. "  " .. fg(C.text, "<b>github</b>") .. fg(C.empty, " · ") .. comp.TW.shimmer(18, 2))
		return
	end
	local right = fg(C.text, tostring(d.total)) .. fg(C.muted, " this year")
		.. (d.streak > 0 and (fg(C.empty, " · ") .. fg(C.green, d.streak .. "d") .. fg(C.muted, " streak")) or "")
	GH.head:set_markup(ic("\u{f09b}", C.bright) .. "  " .. fg(C.bright, "<b>github</b>") .. fg(C.empty, " · ")
		.. fg(C.muted, esc(d.login)) .. "  " .. right)
end
function GH.fetch(force)
	if GH.loading or (not force and os.time() - GH.at < 1800) then return end
	GH.loading = true
	-- a refresh you asked for shows: the graph goes back to shimmering dots until it lands
	if force and GH.data then GH.pending = true; GH.render() end
	awful.spawn.easy_async({ "gh", "api", "graphql", "-f",
		"query=query{viewer{login contributionsCollection{contributionCalendar{totalContributions weeks{contributionDays{contributionCount date}}}}}}" },
		function(out)
			GH.loading = false
			local was = GH.pending
			GH.pending = false
			local ok, j = pcall(json.decode, out)
			local v = ok and type(j) == "table" and j.data and j.data.viewer
			if not v then -- failed: put the old graph back
				if was then GH.render(); if GH.on_data then GH.on_data() end end
				return
			end
			local cal = v.contributionsCollection.contributionCalendar
			local weeks, flat = {}, {}
			for _, wk in ipairs(cal.weeks) do
				local w = {}
				for _, day in ipairs(wk.contributionDays) do w[#w + 1] = day.contributionCount; flat[#flat + 1] = day.contributionCount end
				weeks[#weeks + 1] = w
			end
			-- streak: days in a row up to today (today may still be empty: then from yesterday)
			local streak, i = 0, #flat
			if flat[i] == 0 then i = i - 1 end
			while i > 0 and flat[i] > 0 do streak, i = streak + 1, i - 1 end
			GH.data, GH.at = { login = v.login, total = cal.totalContributions, weeks = weeks, streak = streak }, os.time()
			GH.render()
			if GH.on_data then GH.on_data() end
		end)
end
GH.render()
for i, p in ipairs(providers) do
	local icon = p.icon and wibox.widget({ image = p.icon, resize = true, forced_width = 14, forced_height = 14, widget = wibox.widget.imagebox })
		or wibox.widget({ markup = ic(p.glyph, p.accent), font = comp.font, widget = wibox.widget.textbox })
	local name, status = line(), line()
	H.title_fx(name)
	status.align = "right"
	status.forced_width = math.ceil(2 * CHW)
	local head = wibox.widget({
		{ { icon, valign = "center", widget = wibox.container.place }, name, spacing = 6, layout = wibox.layout.fixed.horizontal },
		nil, status, expand = "inside", layout = wibox.layout.align.horizontal,
	})
	local s = { p = p, head = head, name = name, status = status, rows = { line(), line(), line() } }
	sections[p.id] = s
	if i > 1 then body:add(wibox.container.margin(H.hline(), 0, 0, 1, 1)) end
	local sec = wibox.layout.fixed.vertical(head)
	for _, r in ipairs(s.rows) do sec:add(wibox.container.margin(r, math.ceil(2 * CHW), 0, 0, 0)) end
	-- each provider wipes in on its own when its numbers land (the cards' opening effect)
	s.lock = comp.TW.size_lock(sec)
	body:add(s.lock)
end

-- top row, the activity heading: activity ──────── 2m [↻ refresh]  (the button's two faces are the same width)
local title, age = line(), line()
title:set_markup(fg(C.green, "<b>activity</b>") .. " ")
age.align = "right"
age.forced_width = math.ceil(5 * CHW)
local refresh_label = line()
refresh_label.forced_width = math.ceil(12 * CHW)
refresh_label.align = "center"
local refresh_button = comp.interactive(refresh_label, 0)
body:insert(1, wibox.container.margin(wibox.widget({
	title, H.hline(), { age, refresh_button, spacing = 4, layout = wibox.layout.fixed.horizontal },
	expand = "inside", layout = wibox.layout.align.horizontal }), 0, 0, 0, 3))
local content = wibox.widget({
	body,
	layout = wibox.layout.fixed.vertical,
})
local popup = H.new_popup(wibox.widget({
	content, strategy = "exact", width = math.ceil(W * CHW) + 2, widget = wibox.container.constraint,
}))

-- ── rendering (only markup changes, never the widget tree) ──
local function kv(label, value) return fg(C.muted, pad(label, 7)) .. " " .. value end
local function bar_row(key, label, used, reset, accent, dim)
	local left = 100 - math.max(0, math.min(100, used))
	local v = shown(key)
	local out = left <= 0
	local col = dim and lerp(accent, "#000000", 0.45) or out and C.red or accent
	local shimmer = state.loading and v > 0 and (math.floor(now() * 18) % (CELLS + 8)) + 1 or nil
	local m = fg(out and C.red or C.muted, pad(label, 7)) .. " " .. H.bar(v, col, CELLS, nil, shimmer) .. " "
		.. fg(col, string.format("%3d%%", math.floor(v + 0.5))) .. fg(out and C.red or C.muted, " left")
	local r = until_text(reset)
	if r ~= "" then m = m .. "  " .. fg(out and lerp(C.red, "#000000", 0.15) or C.empty, esc(r)) end
	return m, left
end

local renders = {}
-- claude / codex: two quota windows + one line of detail
local function quota(s, data, third)
	local p = s.p
	local windows = {}
	for _, w in ipairs(data and data.windows or {}) do windows[w.label] = w end
	local weekly, five = windows["7d"], windows["5h"]
	-- the weekly limit's spent: the 5-hour window can't help, show it empty until the weekly reset
	if weekly and five and (tonumber(weekly.used_percent) or 0) >= 100 then
		five = { label = "5h", used_percent = 100, resets_at = weekly.resets_at }
	end
	local stale = data and data.stale_error
	for i, w in ipairs({ five or false, weekly or false }) do
		local key = p.id .. i
		if w then
			local m, left = bar_row(key, LABEL[w.label], tonumber(w.used_percent) or 0, w.resets_at, p.accent, stale)
			tween(key, left)
			s.rows[i]:set_markup(m)
		else
			tween(key, 0)
			s.rows[i]:set_markup(kv(i == 1 and "5-hour" or "weekly", H.bar(0, C.faint, CELLS) .. fg(C.faint, "    —")))
		end
	end
	s.rows[3]:set_markup(stale and kv("stale", fg(C.yellow, esc(stale))) or third)
end
renders.claude = function(s, d)
	local parts = {}
	for _, w in ipairs(d and d.windows or {}) do
		local model = w.label:match("^(%a+) 7d$")
		if model then
			local left = 100 - math.floor((tonumber(w.used_percent) or 0) + 0.5)
			parts[#parts + 1] = fg(C.text, model:lower()) .. " " .. fg(left <= 0 and C.red or C.muted, left .. "%")
		end
	end
	local extra = d and d.extra_usage
	local third
	if extra and extra.is_enabled and extra.used_credits and extra.monthly_limit then
		third = kv("extra", fg(C.text, esc(extra.used_credits .. " / " .. extra.monthly_limit)) .. fg(C.muted, " this month"))
	elseif #parts > 0 then third = kv("models", table.concat(parts, fg(C.empty, " · ")))
	else third = kv("extra", fg(C.empty, d and "off" or "—")) end
	quota(s, d, third)
end
renders.codex = function(s, d)
	local c = d and d.credits
	local third
	if c and c.unlimited then third = kv("credits", fg(C.green, "unlimited"))
	elseif c then
		third = kv("credits", fg(C.text, esc(c.balance or "0")) .. ((tonumber(d.reset_credits) or 0) > 0
			and fg(C.muted, " · " .. d.reset_credits .. " resets") or ""))
	else third = kv("credits", fg(C.empty, "—")) end
	quota(s, d, third)
end
-- opencode has no quota, so its lines read as activity, in the same columns as the quotas:
--   today   [██████░░░░░░░░] $0.07 · 15 steps     (bar: today against your busiest day)
--   7 days  [▁▁██      ▁▁▃▃] $0.72 · 237 steps    (steps per day, oldest → today)
--   model   [█████░] 85% deepseek-v4.1-flash-free
local SPARK = { " ", "▁", "▂", "▃", "▄", "▅", "▆", "▇", "█" }
renders.opencode = function(s, d)
	local acc = s.p.accent
	local edge = lerp(acc, "#000000", 0.55)
	local days = d and d.days or {}
	local peak = 1
	for _, v in ipairs(days) do peak = math.max(peak, v) end
	local today, week = d and d.periods and d.periods[1], d and d.periods and d.periods[2]
	local function tail(per)
		return per and (fg(C.bright, money(per.cost)) .. fg(C.empty, " · ") .. fg(C.text, per.steps) .. fg(C.muted, " steps"))
			or fg(C.empty, "—")
	end
	-- today: a bar like the quotas', against the busiest day of the week
	local pct = today and math.min(100, (today.steps or 0) / peak * 100) or 0
	tween("opencode1", pct)
	s.rows[1]:set_markup(kv("today", H.bar(shown("opencode1"), acc, CELLS) .. " " .. tail(today)))
	-- 7 days: a sparkline in the bar's frame, two cells a day, today brightest; it grows in
	-- with the card's opening sweep
	tween("opencode2", 100)
	local grow = shown("opencode2") / 100
	local cells = {}
	for k = 1, 7 do
		local v = (days[k] or 0) / peak * grow
		local lvl = v <= 0 and 1 or math.max(2, math.floor(v * 8 + 0.5) + 1)
		local col = k == 7 and acc or lerp(acc, "#000000", 0.45 - 0.05 * k)
		cells[#cells + 1] = fg(lvl == 1 and lerp(acc, "#000000", 0.78) or col, lvl == 1 and "▁▁" or SPARK[lvl]:rep(2))
	end
	s.rows[2]:set_markup(kv("7 days", fg(edge, "[") .. table.concat(cells) .. fg(edge, "]") .. " " .. tail(week)))
	local top = d and d.top
	s.rows[3]:set_markup(top and top.model and kv("model", H.bar(top.share or 0, lerp(acc, C.cyan, 0.35), 6) .. " "
		.. fg(C.muted, string.format("%3d%%", top.share or 0)) .. " " .. fg(acc, esc(top.model)))
		or kv("model", fg(C.empty, "—")))
end

local function spinner() return SPIN[math.floor(now() * 12) % #SPIN + 1] end
local function render()
	for _, p in ipairs(providers) do
		local s, d = sections[p.id], state.providers[p.id]
		local plan = d and d.plan
		s.name:set_markup(fg(p.accent, "<b>" .. esc(p.name) .. "</b>") .. (plan and (fg(C.empty, " · ") .. fg(C.muted, esc(plan))) or ""))
		local st
		if state.loading then st = fg(p.accent, spinner())
		elseif not d then st = fg(C.empty, "·")
		elseif d.ok and not d.stale_error then st = fg(lerp(C.green, "#000000", 0.25), "●")
		elseif d.stale_error then st = fg(C.yellow, "●")
		else st = fg(C.red, "●") end
		s.status:set_markup(st)
		-- still being fetched: a shimmering placeholder per line (like the storage scan)
		if state.pending[p.id] then
			for i, r in ipairs(s.rows) do r:set_markup(comp.TW.shimmer(({ 36, 31, 25 })[i], i * 4 + #p.id)) end
		-- an error with nothing to show: the message takes the first line, the rest stays put
		elseif d and not d.ok and (p.id == "claude" or p.id == "codex") and not d.windows then
			renders[p.id](s, nil)
			s.rows[1]:set_markup(kv("error", fg(C.red, esc(d.error or "unavailable"))))
		else
			renders[p.id](s, d)
		end
	end
	age:set_markup(fg(C.empty, state.updated_at and ago(state.updated_at) or ""))
	if not GH.data or GH.pending then GH.render() end -- (the placeholder dots shimmer while loading)
	refresh_label:set_markup(state.loading and fg(C.lavender, "[" .. spinner() .. " loading]")
		or fg(C.lavender, "[↻ refresh]"))
end

-- the clock: bars tween, lines fade up, spinners spin, the shimmer runs while loading;
-- it stops itself when everything's still
clock = gears.timer({ timeout = 1 / 60, callback = function()
	local t, busy = now(), state.loading
	for _, r in pairs(rows_anim) do
		if r.t0 then
			local k = (t - r.t0) / r.dur
			if k >= 1 then r.cur, r.t0 = r.target, nil
			else r.cur = r.from + (r.target - r.from) * ease(math.max(0, k)); busy = true end
		end
	end
	for w, t0 in pairs(fades) do
		local k = ease((t - t0) / 0.24)
		w.opacity = k
		w:emit_signal("widget::redraw_needed")
		if k >= 1 then fades[w] = nil else busy = true end
	end
	if popup.visible then render() end
	if not busy then clock:stop() end
end })

-- opening: the bars sweep in from empty one after another (the lines' own reveal is the
-- shared card opening: placeholders, then the text wiping in)
local function reveal()
	local i = 0
	for _, p in ipairs(providers) do
		for n = 1, 2 do
			local key = p.id .. n
			local r = rows_anim[key]
			if r then
				local target = r.target or r.cur
				r.cur, r.target = 0, nil
				tween(key, target, 0.04 * i)
			end
			i = i + 1
		end
	end
	clock:again()
end

-- one provider's result, as it lands; a failed claude / codex read keeps the last good
-- numbers (marked stale) and schedules a retry
local function accept(pr)
	local old = state.providers[pr.id]
	if not pr.ok and (pr.id == "claude" or pr.id == "codex") then
		state.last_error = true
		state.retry_after = math.max(state.retry_after or 0, tonumber(pr.retry_after) or 60)
		if old and old.ok then old.stale_error = pr.error; pr = old end
	elseif pr.ok then pr.stale_error = nil end
	state.providers[pr.id] = pr
	state.pending[pr.id] = nil
	render()
	local s = sections[pr.id]
	if s and popup.visible then s.lock:reveal() end
	clock:again()
end

local function refresh(force)
	GH.fetch(force)
	local t = os.time()
	local ttl = state.last_error and (state.retry_after or 60) or CACHE_TTL
	if state.retry_until and t < state.retry_until and not force then return end
	if state.loading or (not force and state.updated_at and t - state.updated_at < ttl) then return end
	state.loading, state.last_error, state.retry_after = true, false, nil
	for _, p in ipairs(providers) do state.pending[p.id] = true end
	render()
	clock:again()
	local function finished()
		state.loading = false
		state.updated_at = os.time()
		for _, p in ipairs(providers) do -- anything that never answered
			if state.pending[p.id] then
				state.last_error = true
				accept({ id = p.id, ok = false, error = "could not read usage" })
			end
		end
		state.retry_until = state.last_error and (state.updated_at + (state.retry_after or 60)) or nil
		render()
		clock:again()
	end
	local pid = awful.spawn.with_line_callback({ "python3", SCRIPT, "--stream" }, {
		stdout = function(l)
			local ok, pr = pcall(json.decode, l)
			if ok and type(pr) == "table" and pr.id and state.pending[pr.id] then accept(pr) end
		end,
		-- (finish once the output is fully read: the exit can arrive before the last lines)
		output_done = finished,
	})
	if type(pid) == "string" then finished() end
end

refresh_button:buttons(awful.button({}, 1, function() refresh(true) end))
GH.on_data = function() if popup.visible then GH.lock:reveal() end end
render()
H.attach_popup({}, popup, {
	click_only = true,
	interval = 1, -- (ages and countdowns tick; a fetch still only happens past the TTL)
	on_show = function() render(); GH.render(); reveal() end,
	refresh = function() refresh(false); if not clock.started then render() end end,
})

local M = { popup = popup, refresh = refresh, state = state } -- (testing)
return setmetatable(M, { __call = function()
	-- the bar's sparkle, drawn (independent of font glyph coverage)
	local icon = wibox.widget.base.make_widget(nil, nil, { enable_properties = true })
	icon.forced_width, icon.forced_height = 18, 18
	local function sparkle(cr, x, y, r)
		local i = r * 0.29
		cr:move_to(x, y - r); cr:line_to(x + i, y - i); cr:line_to(x + r, y); cr:line_to(x + i, y + i)
		cr:line_to(x, y + r); cr:line_to(x - i, y + i); cr:line_to(x - r, y); cr:line_to(x - i, y - i); cr:close_path()
	end
	function icon:draw(_, cr, width, height)
		cr:translate((width - 18) / 2, (height - 18) / 2)
		cr:set_source(gears.color(C.bright))
		sparkle(cr, 7, 10, 5.75); sparkle(cr, 14, 4, 3.25); sparkle(cr, 15, 13, 2)
		cr:fill()
	end
	local button = comp.interactive(icon, 3)
	button:buttons(awful.button({}, 1, function()
		if popup.visible then popup._close() else popup._show(button) end
	end))
	M.button = button
	return button
end })
