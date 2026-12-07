-- ── pinned processes (lives in the tray window) ─────────────────────────────
-- Keep an eye on daemons / processes: pin them by name and see whether they're running,
-- how much CPU and RAM they use and how many copies there are.
--   [/ find]      type to search what's running (by process name); click a result to pin it
--                 (Enter pins the top result, Esc / Backspace on empty leaves search)
--   pinned rows   click to unpin
-- The pinned list is saved to ~/.cache/awesome/pinned_procs (one name per line).
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local process_row = require("configuration.process_row")
local CU = require("configuration.color_util")

return function(h)
	local C, fg, esc, FONT = h.C, h.fg, h.esc, h.font
	local CW = 40     -- width in characters
	local ROWS = 7    -- rows shown (pinned or search results)
	local FILE = gears.filesystem.get_cache_dir() .. "pinned_procs"
	local probe = wibox.widget({ font = FONT, text = string.rep("x", 20), widget = wibox.widget.textbox })
	local pw, LH = probe:get_preferred_size(screen.primary)
	local CHW = pw / 20
	local function tb()
		return wibox.widget({ font = FONT, valign = "center", ellipsize = "none", widget = wibox.widget.textbox })
	end
	local function pad(str, n)
		local len = utf8.len(str) or #str
		if len > n then return str:sub(1, n - 1) .. "…" end
		return str .. string.rep(" ", n - len)
	end

	-- ── pinned list, saved across sessions ──
	local pinned = {}
	do
		local f = io.open(FILE)
		if f then
			for line in f:lines() do if line ~= "" then pinned[#pinned + 1] = line end end
			f:close()
		end
	end
	local function save()
		local f = io.open(FILE, "w")
		if f then f:write(table.concat(pinned, "\n") .. "\n"); f:close() end
	end
	local function is_pinned(name)
		for i, n in ipairs(pinned) do if n == name then return i end end
	end
	local function toggle_pin(name)
		local i = is_pinned(name)
		if i then table.remove(pinned, i) else pinned[#pinned + 1] = name end
		save()
	end

	-- ── sampler: /proc/*/stat → per name: cpu % (of the whole machine), rss, count ──
	local PAGE = 4096
	local cores = 1
	do
		local f = io.open("/proc/cpuinfo")
		if f then
			local n = 0
			for line in f:lines() do if line:match("^processor") then n = n + 1 end end
			f:close()
			cores = math.max(1, n)
		end
	end
	-- awesome itself is shown in the System window, not counted here (this Lua runs inside it)
	local self_pid
	do
		local f = io.open("/proc/self/stat")
		if f then self_pid = f:read("*l"):match("^(%d+)"); f:close() end
	end
	local procs = {} -- name → { cpu, rss, n }
	local sampled = false -- until the first read lands, rows show placeholders, not "not up"
	local prev
	local render -- forward
	local function sample()
		awful.spawn.easy_async_with_shell("cat /proc/[0-9]*/stat 2>/dev/null", function(out)
			local t = require("lgi").GLib.get_monotonic_time() / 1e6
			local cur, agg = {}, {}
			for line in out:gmatch("[^\n]+") do
				local pid, comm, rest = line:match("^(%d+) %((.*)%) (.*)$")
				if pid and pid ~= self_pid then
					local i, ticks, rss = 0, 0, 0
					for x in rest:gmatch("%S+") do
						i = i + 1
						if i == 12 or i == 13 then ticks = ticks + (tonumber(x) or 0)
						elseif i == 22 then rss = tonumber(x) or 0; break end
					end
					cur[pid] = { comm, ticks }
					local a = agg[comm]
					if not a then a = { cpu = 0, rss = 0, n = 0, ticks = 0 }; agg[comm] = a end
					a.rss, a.n = a.rss + rss * PAGE, a.n + 1
					if prev then
						local p = prev.ticks[pid]
						if p and p[1] == comm then a.ticks = a.ticks + math.max(0, ticks - p[2]) end
					end
				end
			end
			if prev and t - prev.t > 0.2 then
				for _, a in pairs(agg) do a.cpu = a.ticks / (t - prev.t) / cores end -- 100 ticks/s per core → %
			else
				for name, a in pairs(agg) do a.cpu = procs[name] and procs[name].cpu or nil end
			end
			prev = { t = t, ticks = cur }
			procs, sampled = agg, true
			if render then render() end
		end)
	end

	-- ── widgets ──
	local head = tb()
	local find_btn = tb()
	local find = wibox.widget({ { find_btn, left = 2, right = 2, widget = wibox.container.margin }, widget = wibox.container.background })
	local list = wibox.widget({ spacing = 0, layout = wibox.layout.fixed.vertical })
	local note = tb()
	local rows = {}
	local mode, query, grabber = "pinned", "", nil
	-- pin / unpin effects by name: name → { kind = "pin" | "unpin", t0 }
	local fx = {}
	local function any_fx()
		for n, f in pairs(fx) do if not process_row.progress(f) then fx[n] = nil end end
		return next(fx) ~= nil
	end
	local tick = process_row.ticker(function() if render then render() end end, any_fx)
	-- pin flashes pink; unpinning in the pinned list fades the row out first, then drops it
	local function animate_toggle(name)
		if fx[name] then return end
		local was = is_pinned(name)
		require("configuration.sound").play(was and "unpin" or "pin")
		if was and mode == "pinned" then
			fx[name] = { kind = "unpin", t0 = process_row.now() }
			gears.timer.start_new(process_row.FX.unpin.dur, function()
				if is_pinned(name) then toggle_pin(name) end
				fx[name] = nil
				render()
				return false
			end)
		else
			toggle_pin(name)
			fx[name] = { kind = "pin", t0 = process_row.now() } -- the row stays (search), so just flash it
		end
		tick()
	end
	for i = 1, ROWS do
		local r = process_row(h, tb)
		local box = r.box
		box:connect_signal("mouse::enter", function() r.hover = true; render() end)
		box:connect_signal("mouse::leave", function() r.hover = false; render() end)
		box:buttons(awful.button({}, 1, function()
			if not r.proc then return end
			animate_toggle(r.proc)
			render()
		end))
		rows[i] = r
		list:add(r.wrap)
	end

	render = function()
		local items = {}
		if mode == "pinned" then
			for _, n in ipairs(pinned) do items[#items + 1] = n end
		else
			local q = query:lower()
			for n, a in pairs(procs) do
				if q == "" or n:lower():find(q, 1, true) then items[#items + 1] = n end
			end
			table.sort(items, function(a, b)
				local ca, cb = procs[a].cpu or 0, procs[b].cpu or 0
				if ca ~= cb then return ca > cb end
				return procs[a].rss > procs[b].rss
			end)
		end
		for i, r in ipairs(rows) do
			local n = items[i]
			r.proc = n
			r.wrap.visible = n ~= nil
			if n then
				local a = procs[n]
				local up = a ~= nil or not sampled -- not read yet: placeholders instead of "not up"
				local pin = is_pinned(n)
				-- pin glyph on every pinned process (both lists); search results not yet pinned get a dim "+"
				local PIN_GLYPH = "\u{f0403}" -- nerd-font pushpin
				-- (a pinned process that's down: its pin goes dim red with the rest of the row)
				local pin_col = fx[n] and CU.PIN or (up and h.lerp_hex(CU.PIN, C.bg, 0.15) or h.lerp_hex(CU.KILL, C.bg, 0.4))
				local mark = pin and fg(pin_col, PIN_GLYPH .. " ")
					or (mode == "search" and fg(C.muted, "+ ") or "")
				r.act_col = CU.PIN -- pink tint + underline on hover, like kill in red
				r.fx = fx[n]
				local action = r.hover and fg(CU.PIN, "<b>" .. (pin and "unpin" or " pin ") .. "</b>")
					or fg(C.muted, a and string.format(" ×%-3d", math.min(a.n, 99)) or "     ")
				-- names pad to 14: every row now carries a 2-cell mark
				r.paint(up, esc(pad(n, 14)), a and a.cpu, a and a.rss, action, mark, i)
			end
		end
		-- header + footer
		if mode == "search" then
			head:set_markup(fg(C.accent, "/ ") .. fg(C.bright, esc(query)) .. fg(C.accent, "▏"))
			find_btn:set_markup(fg(C.empty, "<b>[</b>") .. fg(C.muted, " esc ") .. fg(C.empty, "<b>]</b>"))
			note:set_markup(fg(C.faint, "  no match"))
			note.visible = #items == 0
		else
			local up = 0
			for _, n in ipairs(pinned) do if procs[n] then up = up + 1 end end
			head:set_markup(fg(C.muted, "processes ") .. fg(CU.RULE, string.rep("─", 6)) .. " "
				.. fg(C.text, up .. "/" .. #pinned) .. fg(C.muted, " up"))
			find_btn:set_markup(fg(C.accent, "<b>[</b>") .. fg(C.text, " / find ") .. fg(C.accent, "<b>]</b>"))
			note.visible = false
		end
	end

	-- ── search mode (typing goes to a keygrabber while it's on) ──
	local function leave_search()
		if grabber then awful.keygrabber.stop(grabber); grabber = nil end
		mode, query = "pinned", ""
		render()
	end
	local function enter_search()
		if mode == "search" then leave_search(); return end
		mode, query = "search", ""
		render()
		grabber = awful.keygrabber.run(function(_, key, event)
			if event ~= "press" then return end
			if key == "Escape" then leave_search()
			elseif key == "Return" or key == "KP_Enter" then
				if rows[1].proc then animate_toggle(rows[1].proc) end
				render()
			elseif key == "BackSpace" then
				if query == "" then leave_search() else query = query:sub(1, -2); render() end
			elseif key == "space" then query = query .. " "; render()
			elseif #key == 1 then query = query .. key; render()
			end
		end)
	end
	find:buttons(awful.button({}, 1, enter_search))
	h.hover_fx(find)

	local widget = wibox.widget({
		{
			{ head, nil, find, expand = "inside", layout = wibox.layout.align.horizontal },
			{ list, top = 4, widget = wibox.container.margin },
			note,
			spacing = 0,
			layout = wibox.layout.fixed.vertical,
		},
		strategy = "exact", width = math.ceil(CW * CHW) + 2,
		widget = wibox.container.constraint,
	})

	-- sample while the tray window is open
	local timer = gears.timer({ timeout = 2, callback = sample })
	render()
	return {
		widget = widget,
		show = function()
			sample() -- baseline, then a real CPU reading shortly after
			gears.timer.start_new(0.6, function() sample(); return false end)
			timer:again()
			render()
		end,
		hide = function()
			timer:stop()
			if mode == "search" then leave_search() end
		end,
	}
end
