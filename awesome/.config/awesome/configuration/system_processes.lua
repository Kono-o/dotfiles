-- Individual process search beneath the System panel's per-app rankings.
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")

local process_row = require("configuration.process_row")
local CU = require("configuration.color_util")
local PAGE_ROWS = 4
local NAME_CHARS = 20 -- name + " #pid" never longer than this

return function(h)
	local C, fg, esc = h.C, h.fg, h.esc
	local script = gears.filesystem.get_configuration_dir() .. "scripts/terminate_process.py"
	local self_pid
	local self_stat = io.open("/proc/self/stat")
	if self_stat then
		self_pid = tonumber(self_stat:read("*n"))
		self_stat:close()
	end

	local probe = h.textbox()
	probe:set_text(string.rep("0", 50))
	local width, height = probe:get_preferred_size(screen.primary)
	local function text()
		local box = h.textbox()
		box.forced_height = height
		return box
	end
	local function button(caption, color, action)
		local face = text()
		face:set_markup(fg(color, "[" .. esc(caption) .. "]"))
		local box = h.hover_fx(wibox.container.background(wibox.container.margin(face, 3, 3, 1, 2)), color)
		box:buttons(awful.button({}, 1, action))
		return box, face
	end
	local function line(left, right)
		local layout = wibox.layout.align.horizontal(nil, left, right)
		layout.expand = "inside"
		return layout
	end

	local panel = {}
	local processes, rows = {}, {}
	local query, offset, grabber, pending, notice = "", 0, nil, nil, nil
	local render
	-- processes we just killed: pid → { proc, t0, pos }; shown with the "die" effect
	-- (even if they've already left the snapshot) until it finishes
	local dying, last_matches = {}, {}
	local function any_dying()
		for pid, d in pairs(dying) do
			if not process_row.progress({ kind = "die", t0 = d.t0 }) then dying[pid] = nil end
		end
		return next(dying) ~= nil
	end
	local tick = process_row.ticker(function() if render then render() end end,
		function() return any_dying() or process_row.entering(rows) end)
	local function close()
		if grabber then awful.keygrabber.stop(grabber) end
		local was = grabber ~= nil
		grabber, query, offset, pending, notice = nil, "", 0, nil, nil
		panel.popup._pinned = false
		render()
		if was and panel.on_mode then panel.on_mode(false) end
	end
	local function open()
		if grabber then close(); return end
		panel.popup._pinned = true
		grabber = awful.keygrabber.run(function(mods, key, event)
			if require("configuration.passkeys")(mods, key, event) then return end
			if event ~= "press" then return end
			if key == "Escape" then close(); return end
			if key == "BackSpace" then
				query = query:sub(1, (utf8.offset(query, -1) or 1) - 1)
			elseif key == "space" then query = query .. " "
			elseif utf8.len(key) == 1 then query = query .. key
			else return end
			offset, pending, notice = 0, nil, nil
			render()
		end)
		process_row.cascade(rows)
		tick()
		render()
		if panel.on_mode then panel.on_mode(true) end
	end
	local title, status = text(), text()
	local find, find_face = button("/ find", C.accent, open)
	-- the header button sits flush right (the generic button pads 3px each side)
	find.widget.left, find.widget.right = 0, 0
	local results = wibox.layout.fixed.vertical()
	local count = text()
	local function page(d)
		local o = offset
		offset = offset + d
		render()
		if offset ~= o then process_row.cascade(rows); tick() end
	end
	local prev = button("<", C.accent, function() page(-PAGE_ROWS) end)
	local next_page = button(">", C.accent, function() page(PAGE_ROWS) end)
	local pager = wibox.layout.fixed.horizontal(prev, next_page)
	local terminate = button("terminate", CU.KILL, function()
		local target = pending
		if not target then return end
		pending, notice = nil, "Sending SIGTERM to #" .. target.pid .. "…"
		render()
		awful.spawn.easy_async({ "/usr/bin/python3", script, tostring(target.pid), target.start }, function(_, err, _, code)
			if not grabber or pending then return end
			notice = code == 0 and ("SIGTERM sent to #" .. target.pid) or err:match("[^\n]+") or "Could not terminate process"
			if code == 0 then
				local pos = 1
				for i, p in ipairs(last_matches) do if p.pid == target.pid then pos = i; break end end
				dying[target.pid] = { proc = target, t0 = process_row.now(), pos = pos }
				require("configuration.sound").play("kill")
				h.mark_killed(target.pid) -- keeps it out of the lists once the effect ends
				tick()
				-- fresh snapshot right after the effect, so nothing stale lingers
				gears.timer.start_new(process_row.FX.die.dur + 0.05, function() h.resample(); return false end)
			end
			render()
		end)
	end)
	local cancel = button("cancel", C.grey, function() pending = nil; render() end)
	local confirm = wibox.layout.fixed.horizontal(terminate, cancel)
	-- one footer line: the page count and < > normally, the kill prompt / notice in their
	-- place while there is one (same line, so nothing moves)
	local footer = line(wibox.widget({ count, status, layout = wibox.layout.stack }),
		wibox.widget({ pager, confirm, layout = wibox.layout.stack }))

	for i = 1, PAGE_ROWS do
		local row = process_row(h, text)
		row.box:connect_signal("mouse::enter", function() row.hover = true; render() end)
		row.box:connect_signal("mouse::leave", function() row.hover = false; render() end)
		row.box:buttons(awful.button({}, 1, function()
			if not (grabber and row.target and row.hover and row.killable) then return end
			pending, notice = row.target, nil
			render()
		end))
		results:add(row.wrap)
		rows[i] = row
	end
	results:buttons(gears.table.join(
		awful.button({}, 4, function() page(-PAGE_ROWS) end),
		awful.button({}, 5, function() page(PAGE_ROWS) end)))

	render = function()
		local active = grabber ~= nil
		title:set_markup(fg(C.accent, "/ ") .. fg(C.bright, esc(query)) .. fg(C.accent, "▏")
			.. (query == "" and fg(C.faint, " type a name or pid") or ""))
		-- same width in both states so the button doesn't jump
		find_face:set_markup(fg(C.accent, active and "[ done ]" or "[/ find]"))
		local prompting = pending ~= nil or notice ~= nil
		count.visible, pager.visible = not prompting, not prompting
		status.visible, confirm.visible = prompting, pending ~= nil
		if not active then return end

		local matches, filter = {}, query:lower()
		for _, proc in pairs(processes) do
			-- awesome itself lives in its own row at the top of the System window
			-- only killable processes (yours, not kernel threads / zombies / pid 1 / awesome)
			if proc.killable and not dying[proc.pid] and not h.is_killed(proc.pid, proc.name) and (proc.name:lower():find(filter, 1, true) or tostring(proc.pid):find(filter, 1, true)) then
				matches[#matches + 1] = proc
			end
		end
		table.sort(matches, function(a, b)
			local exact_a, exact_b = tostring(a.pid) == filter, tostring(b.pid) == filter
			if exact_a ~= exact_b then return exact_a end
			if a.rss ~= b.rss then return a.rss > b.rss end
			return a.pid < b.pid
		end)
		-- killed processes keep their place while their row plays out
		local dpids = {}
		for pid in pairs(dying) do dpids[#dpids + 1] = pid end
		table.sort(dpids, function(a, b) return dying[a].pos < dying[b].pos end)
		for _, pid in ipairs(dpids) do
			table.insert(matches, math.min(dying[pid].pos, #matches + 1), processes[pid] or dying[pid].proc)
		end
		last_matches = matches
		offset = math.max(0, math.min(offset, math.max(0, (#matches - 1) // PAGE_ROWS * PAGE_ROWS)))
		for i, row in ipairs(rows) do
			local proc = matches[offset + i]
			row.target = proc
			if not proc then
				row.fx = nil
				row.blank(i == 1 and #matches == 0 and (filter == "" and "reading processes…" or "no matches") or nil)
			else
				local d = dying[proc.pid]
				row.fx = d and { kind = "die", t0 = d.t0 } or nil
				row.killable = not d and proc.pid > 1 and proc.pid ~= self_pid and proc.state ~= "Z" and proc.start ~= nil
				row.act_col, row.act_text = row.killable and CU.KILL or nil, true -- red tint, text + underline on hover
				local red = d or (row.hover and row.killable)
				local action = d and fg(CU.KILL, "<b>   ✕ </b>") or (row.hover and row.killable and fg(CU.KILL, "<b> kill</b>") or "     ")
				-- cut long names so they never widen the System window
				local pid_s = " #" .. proc.pid
				local room = NAME_CHARS - #pid_s
				local pname = #proc.name > room and proc.name:sub(1, room - 1) .. "…" or proc.name
				row.paint(true, esc(pname) .. fg(red and CU.KILL or C.grey, pid_s), proc.cpu, proc.rss, action, nil, offset + i)
			end
		end
		count:set_markup(fg(C.grey, #matches > 0 and string.format("%d–%d / %d", offset + 1, math.min(#matches, offset + PAGE_ROWS), #matches)
			or (filter == "" and "reading processes…" or "· no matches ·")))
		prev.opacity, next_page.opacity = offset > 0 and 1 or 0.35, offset + PAGE_ROWS < #matches and 1 or 0.35
		status:set_markup(pending and fg(CU.KILL, esc(pending.name .. " #" .. pending.pid .. "?")) or fg(C.grey, esc(notice or "")))
	end

	-- exactly the panel width: at least it, and never wider (long names can't stretch the window)
	panel.widget = wibox.container.constraint(wibox.container.constraint(wibox.layout.fixed.vertical(
		results, footer), "max", width), "min", width)
	panel.title = title
	panel.find = find
	panel.close = close
	panel.update = function(snapshot) processes = snapshot; if grabber then render() end end
	render()
	return panel
end
