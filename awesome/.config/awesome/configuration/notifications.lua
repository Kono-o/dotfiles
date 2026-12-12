-- ASCII notification popups and the notification history in the tray.
-- Both use naughty's Lua and D-Bus entry points.

local awful = require("awful")
local CU = require("configuration.color_util")
local gears = require("gears")
local wibox = require("wibox")
local beautiful = require("beautiful")
local naughty = require("naughty")
local lgi = require("lgi")
local comp = require("configuration.wibox_components")
local C, fg, esc, FONT = comp.colors, comp.fg, comp.esc, comp.font
local animate, hover_fx = comp.animate, comp.hover_fx
local H = comp.helpers

local WIDTH, PAD_X, PAD_Y = 384, 12, 8
local GAP, TOP_GAP = 8, 10
local MAX_VISIBLE, ICON, ICON_GAP = 5, 36, 10
local BODY_LINES = 4
local DEFAULT_TIMEOUT = { [0] = 4, [1] = 6, [2] = 0 }
local reasons = naughty.notificationClosedReason

local probe = wibox.widget({ font = FONT, text = string.rep("x", 20), widget = wibox.widget.textbox })
local probe_width, LH = probe:get_preferred_size(screen.primary)
local HIST_W = math.ceil(probe_width * 2) + 2 -- same 40 columns as tray_procs
local HIST_MAX = 50
local HIST_PAD, HIST_INDENT = 8, math.ceil(probe_width / 5)

-- dnd = notifications muted: nothing pops up (it all goes straight to history), remembered
local DND_FILE = gears.filesystem.get_cache_dir() .. "notifications_muted"
-- notification mode: "all" (everything shows), "priority" (only critical ones and system
-- warnings), "off" (nothing but the power dialog's own); kept in DND_FILE ("" = off, legacy)
local function read_mode()
	local f = io.open(DND_FILE)
	if not f then return "all" end
	local m = (f:read("*l") or ""):match("%a+")
	f:close()
	return m == "priority" and "priority" or "off"
end
local N = { list = {}, history = {}, mode = read_mode(), listeners = {} }
N.dnd = N.mode ~= "all"
N.LEVEL = { all = 0, priority = 0.5, off = 1 } -- (the toggle's knob position)
local counter = 0
local hist_shown, hist_render

local function now() return lgi.GLib.get_monotonic_time() / 1e6 end
local function urgency_col(u) return u == 2 and C.red or u == 0 and C.grey or C.accent end

local function age(t)
	local d = os.time() - t
	if d < 60 then return "now" end
	if d < 3600 then return (d // 60) .. "m" end
	if d < 86400 then return (d // 3600) .. "h" end
	return (d // 86400) .. "d"
end

local function app_name(n)
	local name = n.appname and n.appname:match("^%s*(.-)%s*$")
	if name and name ~= "" then return name:gsub("%s+", " "):lower() end
	return n.urgency == 2 and "system" or "awesome"
end

local function plain(s)
	if not s or s == "" then return "" end
	local attrs, decoded = lgi.Pango.parse_markup(s, -1, 0)
	return attrs and decoded or s
end

local function one_line(s)
	return s:gsub("%s+", " "):match("^%s*(.-)%s*$")
end

local function set_rich(label, col, s, bold)
	local function markup(content)
		return fg(col, bold and "<b>" .. content .. "</b>" or content)
	end
	if not label:set_markup_silently(markup(s)) then label:set_markup(markup(esc(s))) end
end

local function margin(widget, left, right, top, bottom)
	return wibox.container.margin(widget, left, right, top, bottom, nil, false)
end

local function label(lines)
	return wibox.widget {
		font = FONT, valign = "top", wrap = "word_char", ellipsize = "end",
		forced_height = lines == 1 and LH or nil, widget = wibox.widget.textbox,
	}
end

local function capped(widget, lines)
	return wibox.container.constraint(widget, "max", nil, LH * lines)
end

local function bracket(text, color)
	local edge = H.lerp_hex(color, C.bg, 0.32)
	return fg(edge, "[") .. fg(color, esc(text)) .. fg(edge, "]")
end

local function marker(n, hot) -- an icon by urgency: alert / bell (brighter when hot) / quiet bell
	local col = urgency_col(n.urgency)
	local g = n.urgency == 2 and "\u{f071}" or n.urgency == 0 and "\u{f1f6}" or "\u{f0f3}"
	if hot == false then col = H.lerp_hex(col, C.bg, 0.25) end
	return comp.ic(g, col) .. " "
end

local function button(text, color, callback)
	local face = label(1)
	face:set_markup(bracket(text, color))
	local tile = hover_fx(wibox.container.background(margin(face, 3, 3, 1, 1)), color)
	tile:buttons(awful.button({}, 1, nil, function() require("configuration.sound").play("click_soft", 0.05); callback() end))
	return tile, face
end

local function ends(left, middle, right)
	local line = wibox.layout.align.horizontal(left, middle, right)
	line.expand = "inside"
	return line
end

local function rule()
	return margin(wibox.widget {
		orientation = "horizontal", thickness = 1,
		forced_height = LH,
		color = C.faint, widget = wibox.widget.separator,
	}, 8, 8, 0, 0)
end

local function rounded(cr, width, height)
	gears.shape.rounded_rect(cr, width, height, 6)
end

-- Wrap action chips at their measured width so a burst of actions stays clickable.
local function render_actions(list, actions, color, width, s)
	list:reset()
	list.visible = #actions > 0
	local row, remaining
	for _, action in ipairs(actions) do
		local chip, face = button(action.label, color, action.run)
		local needed = math.min(width, face:get_preferred_size(s) + 6)
		if not row or needed > remaining then
			row = wibox.layout.fixed.horizontal()
			row.spacing = 4
			list:add(row)
			remaining = width
		end
		chip.forced_width = needed
		row:add(chip)
		remaining = remaining - needed - row.spacing
	end
end

-- icon: surface, path, file:// url or icon-theme name; else the app's icon by name
local function load_icon(icon, appname, hints)
	local function from(x)
		if not x or x == "" then return nil end
		if type(x) ~= "string" then return x end -- already a surface (raw image data)
		local path = x:gsub("^file://", "")
		if path:sub(1, 1) ~= "/" then path = require("menubar.utils").lookup_icon(path) end
		return path and gears.surface.load_silently(path, false) or nil
	end
	return from(icon) or from(hints and hints["image-path"]) or from(hints and hints.image_path)
		or (appname and from(appname:lower())) or nil
end

local function build(n)
	local w = {
		status = label(1), app = label(1), age = label(1),
		title = label(), body = label(), progress = label(1), timebar = label(1), timer = label(1),
		actions = wibox.layout.fixed.vertical(),
		icon = wibox.widget { resize = true, forced_width = ICON, forced_height = ICON, widget = wibox.widget.imagebox },
	}
	local close = button("x", C.red, function() n.die(reasons.dismissedByUser) end)
	local app = wibox.container.constraint(w.app, "max", 152)
	w.head = ends(wibox.layout.fixed.horizontal(w.status, margin(app, 6, 0, 0, 0)), rule(),
		wibox.layout.fixed.horizontal(margin(w.age, 0, 6, 1, 1), close))

	w.icon_box = wibox.container.place(w.icon)
	w.icon_box.valign = "top"
	w.copy = wibox.container.constraint(wibox.layout.fixed.vertical(
		capped(w.title, 2), margin(capped(w.body, BODY_LINES), 0, 0, 1, 0),
		margin(w.progress, 0, 0, 4, 0), margin(w.actions, 0, 0, 4, 0)), "exact")
	w.actions.spacing = 3
	w.content = wibox.layout.fixed.horizontal(w.icon_box, w.copy)
	local footer = ends(w.timebar, rule(), w.timer)
	w.inner = wibox.widget {
		margin(wibox.layout.fixed.vertical(w.head, margin(w.content, 0, 0, 7, 7), footer), PAD_X, PAD_X, PAD_Y, PAD_Y),
		bg = C.bg, shape = rounded,
		widget = wibox.container.background,
	}
	w.root = wibox.container.constraint(w.inner, "exact", WIDTH)
	return w
end

local function render_head(n)
	local w = n.w
	w.status:set_markup(marker(n))
	w.app:set_markup(fg(n.urgency == 2 and C.red or C.text, "<b>" .. esc(app_name(n)) .. "</b>"))
	w.age:set_markup(fg(C.grey, age(n.created)))
end

local function render(n)
	local w, col = n.w, urgency_col(n.urgency)
	render_head(n)
	-- streamer mode: the app's name stays, what it says doesn't
	local hide = require("configuration.streamer").on
	local title, body = n.title or "", n.text or ""
	if hide and (title ~= "" or body ~= "") then title, body = "new notification", "hidden · streamer mode" end
	w.title.visible = title ~= ""
	w.body.visible = body ~= ""
	set_rich(w.title, C.bright, title, true)
	set_rich(w.body, hide and C.muted or C.text, body, false)
	w.progress.visible = n.value ~= nil
	if n.value then
		local value = math.max(0, math.min(100, n.value))
		w.progress:set_markup(H.bar(value, col, 12) .. " " .. fg(col, math.floor(value + 0.5) .. "%"))
	end
	w.icon.image = not hide and n.surface or nil -- (an avatar / a picture says plenty too)
	w.icon_box.visible = n.surface ~= nil and not hide
	w.content.spacing = n.surface and ICON_GAP or 0
	w.copy.width = WIDTH - PAD_X * 2 - (n.surface and ICON + ICON_GAP or 0)
	render_actions(w.actions, n.actions, col, w.copy.width, n.screen)
end

local function render_timebar(n)
	local w, col = n.w, urgency_col(n.urgency)
	if not n.timeout or n.timeout <= 0 then
		w.timebar:set_markup(H.bar(0, C.grey, 14))
		w.timer:set_markup(bracket("sticky", C.grey))
		return
	end
	local left = n.paused_left or (n.deadline and math.max(0, n.deadline - now())) or n.timeout
	w.timebar:set_markup(H.bar(100 * left / n.timeout, H.lerp_hex(col, C.bg, 0.3), 14))
	w.timer:set_markup(bracket(n.paused_left and "paused" or (math.ceil(left) .. "s"), C.grey))
end

-- ── placement: top right, newest on top, sliding into place ──
local more_box = wibox({ type = "notification", ontop = true, visible = false, bg = C.bg, width = 10, height = 10,
	shape = rounded })
local more_tb = wibox.widget({ font = FONT, align = "center", widget = wibox.widget.textbox })
more_box:setup({ more_tb, left = 10, right = 10, top = 3, bottom = 3, widget = wibox.container.margin })

local function top_y(s)
	local bar = s.mywibox
	if bar and bar.visible then return bar.y + bar.height + TOP_GAP end
	return s.geometry.y + TOP_GAP
end
local function measure(n)
	local s = n.screen
	local _, h = wibox.widget.base.fit_widget(wibox.widget.base.no_parent_I_know_what_I_am_doing, { dpi = beautiful.xresources.get_dpi(s) }, n.w.root, WIDTH, 4000)
	return math.ceil(h)
end
-- right edge lines up with the bar's (it floats 6 px in from the screen edge)
local SIDE_GAP = 6
local SLIDE = 60 -- px a card travels when it slides in / out
local function right_x(s, w) return s.geometry.x + s.geometry.width - w - SIDE_GAP end
local function arrange(s)
	local y = top_y(s)
	local x = right_x(s, WIDTH) -- top right, under the end of the bar
	local shown, hidden = 0, 0
	for _, n in ipairs(N.list) do
		if n.screen == s and not n.closing then
			if shown < MAX_VISIBLE then
				shown = shown + 1
				local h = measure(n)
				n.box.width, n.box.height = WIDTH, h
				local target = y
				if not n.box.visible then -- entering: slides in from the right edge, fading up
					if n.timeout and n.timeout > 0 then
						n.deadline = now() + (n.paused_left or n.timeout)
						n.paused_left = nil
					end
					n.anim_x = x + SLIDE
					n.box.x, n.box.y, n.box.opacity, n.box.visible = n.anim_x, target, 0, true
					n.anim_y = target
				end
				-- one animation moves it both ways: in from the right, and up/down as the stack reflows
				local from_x, from_y, from_o = n.anim_x or x, n.anim_y or n.box.y, n.box.opacity or 1
				if from_x ~= x or from_y ~= target or from_o < 1 then
					animate(n.anim, 0, 1, 0.26, function(t)
						local e = t -- animate() already eases out
						n.anim_x = math.floor(from_x + (x - from_x) * e + 0.5)
						n.anim_y = math.floor(from_y + (target - from_y) * e + 0.5)
						n.box.x, n.box.y = n.anim_x, n.anim_y
						n.box.opacity = from_o + (1 - from_o) * math.min(1, t * 1.6)
					end)
				end
				y = y + h + GAP
			else
				hidden = hidden + 1
				if n.box.visible then
					-- Save the remaining time until this card is promoted.
					if n.deadline then n.paused_left = n.paused_left or math.max(0, n.deadline - now()) end
					n.deadline, n.box.visible = nil, false
				end
			end
		end
	end
	if hidden > 0 then
		more_tb:set_markup(bracket("+" .. hidden .. " queued", C.grey))
		local mw = 140
		more_box.width, more_box.height = mw, 22
		more_box.x, more_box.y = right_x(s, mw), y
		more_box.visible = true
	else
		more_box.visible = false
	end
end

-- ── lifecycle ──
local tick -- forward
local function find(id)
	for _, n in ipairs(N.list) do if n.id == id then return n end end
end
local snd = require("configuration.sound")
local function destroy(n, reason, keep_visible)
	if reason == reasons.dismissedByUser and not N.bulk and not n.gone and not n.closing then snd.play("dismiss", 0.06) end
	if not n or n.closing or n.gone then return end
	local idx
	for i, m in ipairs(N.list) do if m == n then idx = i end end
	if not idx then return end
	if keep_visible then -- replaced in place: no animation, no callback churn
		table.remove(N.list, idx)
		n.gone = true
		return true
	end
	n.closing = true
	-- leaving: slides back out to the right while fading (picom adds nothing to awesome's windows)
	local x0 = n.box.x
	animate(n.anim, 1, 0, 0.18, function(t)
		n.box.opacity = t
		n.box.x = math.floor(x0 + (1 - t) * SLIDE * 0.6 + 0.5)
		if t <= 0 then
			n.box.visible = false
			for i, m in ipairs(N.list) do if m == n then table.remove(N.list, i) end end
			n.gone = true
			arrange(n.screen)
		end
	end)
	arrange(n.screen)
	if n.destroy_cb and reason ~= reasons.silent then n.destroy_cb(reason or reasons.undefined) end
	return true
end

local function remember(n, fresh)
	local entry = n.history_entry
	if fresh then
		entry = { n = n }
		n.history_entry = entry
		table.insert(N.history, 1, entry)
		if #N.history > HIST_MAX then
			local oldest = table.remove(N.history)
			oldest.n.history_entry = nil
		end
	end
	if not entry then return end
	entry.title, entry.text = plain(n.title), plain(n.text)
	entry.appname, entry.urgency = n.appname, n.urgency
	entry.time, entry.actions, entry.run = n.created, n.actions, n.run
	entry.view = nil
	if hist_shown then hist_render() end
end

function N.notify(args)
	if naughty.config.notify_callback then
		args = naughty.config.notify_callback(args)
		if not args then return end
	end
	local presets = naughty.config.presets
	local preset = gears.table.join(naughty.config.defaults or {}, args.preset or presets.normal or {})
	local hints = args.freedesktop_hints or {}
	local urgency = tonumber(args.urgency or hints.urgency)
	if not urgency then
		urgency = (args.preset == presets.critical and 2) or (args.preset == presets.low and 0) or 1
		if preset.bg and presets.critical and preset.bg == presets.critical.bg and args.preset then urgency = 2 end
	end
	local s = args.screen or preset.screen or awful.screen.focused()
	if type(s) == "number" then s = screen[s] end
	if not s then return end

	local timeout = args.timeout
	if timeout == nil then timeout = DEFAULT_TIMEOUT[urgency] end
	if hints.resident and timeout == 0 then timeout = 0 end

	local title, text = args.title or preset.title, args.text or preset.text
	local tag = hints["x-dunst-stack-tag"] or hints["x-canonical-private-synchronous"]
	local value = tonumber(hints.value or args.value)

	-- replace an existing card (by id or stack tag) in place
	local n = args.replaces_id and find(args.replaces_id)
	if not n and tag then for _, m in ipairs(N.list) do if m.tag == tag and not m.closing then n = m end end end
	local fresh = not n
	if fresh then
		counter = counter + 1
		n = { id = counter, anim = { _fps = 60 }, created = os.time(), count = 1 }
		n.w = build(n)
		n.box = wibox({ type = "notification", ontop = true, visible = false, bg = C.bg,
			width = WIDTH, height = 40, screen = s,
			shape = rounded })
		n.box:set_widget(n.w.root)
		n.die = function(reason) destroy(n, reason) end
		-- pointer: hovering pauses the countdown
		n.box:connect_signal("mouse::enter", function()
			if n.deadline and not n.paused_left then n.paused_left = math.max(0, n.deadline - now()) end
			n.hovered = true
		end)
		n.box:connect_signal("mouse::leave", function()
			n.hovered = false
			if n.box.visible and n.paused_left then
				n.deadline = now() + math.max(1.5, n.paused_left)
				n.paused_left = nil
			end
		end)
		n.w.content:buttons(gears.table.join(
			awful.button({}, 1, nil, function() if n.run then n.run(n) else n.die(reasons.dismissedByUser) end end),
			awful.button({}, 2, nil, function() N.dismiss_all() end),
			awful.button({}, 3, nil, function() n.die(reasons.dismissedByUser) end)))
		n.w.head:buttons(n.w.content:buttons())
	else
		-- same id from the app (or same tag): keep the card, refresh what it says
		if args.replaces_id then n.id = args.replaces_id end
		n.created = os.time()
	end
	n.screen, n.urgency, n.tag, n.value = s, urgency, tag, value
	n.title, n.text, n.appname = title, text, args.appname or n.appname
	n.timeout = timeout
	n.destroy_cb = args.destroy
	n.run = args.run
	n.surface = load_icon(args.icon or preset.icon, n.appname, hints)
	-- actions: naughty hands us { label = callback }; keep a stable order
	n.actions = {}
	for label, cb in pairs(args.actions or {}) do n.actions[#n.actions + 1] = { label = label, run = cb } end
	table.sort(n.actions, function(a, b) return a.label < b.label end)
	-- countdown starts once it's on screen (arrange sets it for new cards)
	n.paused_left = nil
	if not fresh and timeout and timeout > 0 then n.deadline = now() + timeout
	elseif not fresh then n.deadline = nil end
	render(n)
	render_timebar(n)
	remember(n, fresh)

	if fresh then
		-- muted: straight to history (the power dialog is its own window, unaffected)
		local let_through = args.ignore_suspend
			or (N.mode == "all" and not N.locked)
			or (N.mode == "priority" and not N.locked and (urgency == 2 or args.warning))
		if not let_through then -- (muted, or the screen is locked)
			n.gone = true
			-- tell the app it's closed once naughty's D-Bus handler has its id (next tick)
			local cb = n.destroy_cb
			if cb then gears.timer.delayed_call(function() cb(reasons.expired) end) end
			return n
		end
		table.insert(N.list, 1, n)
		if not args.silent then
			snd.play(urgency == 2 and "notify_critical" or urgency == 0 and "notify_low" or "notify", 0.25)
		end
	end
	arrange(s)
	tick()
	return n
end

-- One clock for countdowns and ages.
local clock
clock = gears.timer({ timeout = 1 / 15, callback = function()
	local any = false
	local t = now()
	for _, n in ipairs(N.list) do
		if not n.closing and n.box.visible then
			any = true
			if n.deadline and not n.paused_left and t >= n.deadline then
				n.die(reasons.expired)
			else
				render_timebar(n)
				if math.floor(t) ~= n.last_sec then n.last_sec = math.floor(t); render_head(n) end
			end
		end
	end
	if not any then clock:stop() end
end })
tick = function() if not clock.started then clock:start() end end

-- The tray lays out history rows once and scrolls them through a clipped viewport.
local hist_view = wibox.widget.base.make_widget()
local function over_history()
	for _, hit in ipairs(mouse.current_widget_geometries or {}) do
		if hit.widget == hist_view then return true end
	end
	return false
end

local function history_remove(entry)
	for i, item in ipairs(N.history) do
		if item == entry then
			table.remove(N.history, i)
			break
		end
	end
	entry.n.history_entry = nil
	if not entry.n.gone and not entry.n.closing then destroy(entry.n, reasons.dismissedByUser) end
	hist_render()
end

local function hist_row(entry)
	local color = urgency_col(entry.urgency)
	local state, title, preview, stamp = label(1), label(1), label(), label(1)
	state.forced_width = HIST_INDENT
	local summary = one_line(entry.title)
	local message = one_line(entry.text)
	if require("configuration.streamer").on then summary, message = "hidden", "" end
	if summary == "" then summary, message = message, "" end
	if summary == "" then summary = app_name(entry) end
	local function set_title(i)
		title:set_markup((i and fg(C.muted, i .. ". ") or "") .. fg(C.bright, "<b>" .. esc(summary) .. "</b>"))
	end
	set_title()
	preview:set_markup(fg(color, esc(app_name(entry)))
		.. (message ~= "" and fg(C.muted, " · ") .. fg(C.text, esc(message)) or ""))

	local close = button("x", C.red, function()
		if over_history() then history_remove(entry) end
	end)
	local controls = wibox.layout.fixed.horizontal(margin(stamp, 6, 5, 1, 0), close)
	local head = ends(margin(state, 0, 0, 1, 0),
		margin(title, 0, 0, 1, 0), controls)
	local actions = wibox.layout.fixed.vertical()
	actions.spacing = 2
	local available = HIST_W - 2 * HIST_PAD - HIST_INDENT
	local list = entry.actions
	if #list == 0 and entry.run then
		list = { { label = "open", run = function() entry.run(entry.n) end } }
	end
	-- An archived callback may depend on an app that has since gone away.
	local callbacks = {}
	for _, action in ipairs(list) do
		callbacks[#callbacks + 1] = { label = action.label, run = function()
			if over_history() then pcall(action.run) end
		end }
	end
	render_actions(actions, callbacks, color, available, screen.primary)
	local box = wibox.container.background(margin(wibox.layout.fixed.vertical(
		head, margin(capped(preview, 2), HIST_INDENT, 0, 1, 0), margin(actions, HIST_INDENT, 0, 2, 0)),
		HIST_PAD, HIST_PAD, 4, 5), C.bg, rounded)
	local stripe
	box:set_bgimage(function(_, cr, _, height)
		cr:translate(1, 5)
		gears.shape.rounded_rect(cr, 2, height - 10, 1)
		cr:set_source(gears.color(stripe))
		cr:fill()
	end)
	local rich, hotc = CU.rich(color), CU.hot(color)
	local function paint(hot)
		-- rest: dimmed rich stripe on black; hover: hot stripe over a dark fill of the same hue
		stripe = hot and hotc or H.lerp_hex(rich, "#000000", CU.SHADE_DIM)
		box.bg = hot and H.lerp_hex(C.bg, hotc, CU.FILL_REST) or C.bg
		state:set_markup(marker(entry, hot))
		box:emit_signal("widget::redraw_needed")
	end
	box:connect_signal("mouse::enter", function() paint(true) end)
	box:connect_signal("mouse::leave", function() paint(false) end)
	paint(false)
	return box, function(i) set_title(i); stamp:set_markup(fg(C.grey, age(entry.time))) end
end

local hist_rows, hist_height, hist_limit = {}, 0, 0
local hist_offset, hist_target = 0, 0
local hist_motion = { _fps = 60 }

function hist_view:fit(_, width, height)
	return width, math.min(height, hist_height)
end
-- rows are HIST_GAP apart, with a small divider centred in each gap
local HIST_GAP = 9
local DIVIDER_COL = "#262c38"
function hist_view:before_draw_children(_, cr, width, height)
	cr:rectangle(0, 0, width, height)
	cr:clip()
	-- small dividers between entries: a 1px line inset from both sides
	cr:set_source(gears.color(DIVIDER_COL))
	local inset = math.floor(width * 0.08)
	for k, row in ipairs(hist_rows) do
		if k > 1 then
			local y = row.top - hist_offset - math.ceil(HIST_GAP / 2)
			if y > -1 and y < height then
				cr:rectangle(inset, y, width - 2 * inset, 1)
			end
		end
	end
	cr:fill()
end
function hist_view:after_draw_children(_, cr, width, height)
	local function fade(edge, inner)
		local gradient = lgi.cairo.LinearPattern(0, edge, 0, inner)
		gradient:add_color_stop_rgba(0, 0, 0, 0, 0.85)
		gradient:add_color_stop_rgba(1, 0, 0, 0, 0)
		cr:set_source(gradient)
		cr:rectangle(0, math.min(edge, inner), width, math.abs(inner - edge))
		cr:fill()
	end
	if hist_offset > 0 then fade(0, 8) end
	if hist_offset < hist_limit then fade(height, height - 8) end
end
function hist_view:layout(_, width, height)
	local placements = {}
	for _, row in ipairs(hist_rows) do
		local y = row.top - hist_offset
		if y + row.height > 0 and y < height then
			placements[#placements + 1] = wibox.widget.base.place_widget_at(row.widget, 0, y, width, row.height)
		end
	end
	return placements
end

local hist_header, hist_range = H.title_fx(label(1)), label(1)
hist_header:set_markup(fg(C.text, "<b>notifications</b>"))
local update_range
local confirming = false
local function stop_scrolling()
	if hist_motion._anim and hist_motion._anim.started then hist_motion._anim:stop() end
	hist_target = hist_offset
end
local function hist_scroll(delta)
	local target = math.max(0, math.min(hist_limit, hist_target + delta))
	if target == hist_target then return end
	hist_target = target
	animate(hist_motion, hist_offset, target, 0.24, function(position)
		hist_offset = math.floor(position + 0.5)
		hist_view:emit_signal("widget::layout_changed")
		update_range()
	end)
end
-- clear: one tile in the tray's tile style, [░ 󰆴 clear ░]. Clicked, it turns into
-- [░ ✓ sure? ░] in the same spot and size (red, a line under it draining over 4 s, then it
-- goes back by itself) and a small [✕] slides in on its left to back out.
local update_clear
local CONFIRM_SECS = 4
local function tile(face, width)
	local tb = label(1)
	tb.align = "center"
	local w = wibox.container.background(margin(tb, 2, 2, 0, 0))
	w.forced_width = width
	local level, owner = 0, { _fps = 60 }
	w._drain = nil -- 0..1 left of the confirm window (draws the draining line)
	local function paint(p)
		level = p or level
		local icon, text, col = face()
		local rich, hot = CU.rich(col), CU.hot(col)
		local cur = H.lerp_hex(rich, hot, level)
		w.bg = H.lerp_hex(C.bg, cur, CU.FILL_REST + (CU.FILL_HOVER - CU.FILL_REST) * level)
		local sh = ({ "░", "▒", "▓" })[math.min(3, 1 + math.floor(level * 2.999))]
		local sc = H.lerp_hex(H.lerp_hex(rich, "#000000", CU.SHADE_DIM), hot, level)
		local bc = H.lerp_hex(H.lerp_hex(rich, "#000000", CU.BRACKET_DIM), hot, level)
		tb:set_markup(fg(bc, "<b>[</b>") .. fg(sc, sh) .. " " .. comp.ic(icon, cur) .. (text ~= "" and (" " .. fg(cur, "<b>" .. text .. "</b>")) or "")
			.. " " .. fg(sc, sh) .. fg(bc, "<b>]</b>"))
		w._cur = cur
		w:emit_signal("widget::redraw_needed")
	end
	w:set_bgimage(function(_, cr, width_, height)
		if width_ <= 4 then return end
		if w._drain then -- the confirm window running out
			cr:set_source(gears.color(w._cur or C.red))
			cr:rectangle(2, height - 1.5, (width_ - 4) * w._drain, 1.5)
			cr:fill()
		elseif level > 0.01 then
			cr:set_source(gears.color(string.format("%s%02x", w._cur or C.grey, math.floor(115 * level + 0.5))))
			cr:rectangle(2, height - 1, width_ - 4, 1)
			cr:fill()
		end
	end)
	w:connect_signal("mouse::enter", function()
		animate(owner, level, 1, 0.16, paint)
		local wb = mouse.current_wibox
		if wb then w._cw, w._oc = wb, wb.cursor; wb.cursor = "hand2" end
	end)
	w:connect_signal("mouse::leave", function()
		animate(owner, level, 0, 0.22, paint)
		if w._cw then w._cw.cursor = w._oc or "left_ptr" end
	end)
	w.paint = paint
	paint(0)
	return w
end
-- both faces of the clear tile take the same width (the wider one, measured), so the swap
-- never moves anything
local function face_w(icon, text)
	local t = wibox.widget({ font = FONT, widget = wibox.widget.textbox })
	t:set_markup("<b>[</b>▓ " .. comp.ic(icon, C.text) .. (text ~= "" and (" <b>" .. text .. "</b>") or "") .. " ▓<b>]</b>")
	return math.ceil(t:get_preferred_size(screen.primary)) + 8
end
local TILE_W = math.max(face_w("\u{f1f8}", "clear"), face_w("\u{f00c}", "sure?"))
local confirm_t, confirm_timer
local clear = tile(function()
	if confirming then return "\u{f00c}", "sure?", C.red end
	return "\u{f1f8}", "clear", C.grey
end, TILE_W)
local cancel = tile(function() return "\u{f00d}", "", C.grey end, face_w("\u{f00d}", ""))
cancel.visible = false
local function end_confirm()
	confirming = false
	confirm_t = nil
	if confirm_timer then confirm_timer:stop() end
	clear._drain = nil
	update_clear()
end
confirm_timer = gears.timer({ timeout = 1 / 30, callback = function()
	if not confirm_t then confirm_timer:stop(); return end
	local left = 1 - (now() - confirm_t) / CONFIRM_SECS
	if left <= 0 then end_confirm(); return end
	clear._drain = left
	clear:emit_signal("widget::redraw_needed")
end })
clear:buttons(awful.button({}, 1, nil, function()
	if #N.history == 0 then return end
	if not confirming then
		snd.play("click_soft", 0.05)
		confirming, confirm_t = true, now()
		confirm_timer:again()
		update_clear()
		-- the [✕] slides in from the clear tile's edge
		cancel.opacity = 0
		animate(cancel, 0, 1, 0.18, function(v) cancel.opacity = v; cancel:emit_signal("widget::redraw_needed") end)
		return
	end
	snd.play("clear")
	for _, entry in ipairs(N.history) do entry.n.history_entry = nil end
	N.history = {}
	stop_scrolling()
	hist_offset, hist_target = 0, 0
	end_confirm()
	hist_render()
end))
cancel:buttons(awful.button({}, 1, nil, function() snd.play("click_soft", 0.05); end_confirm() end))
local clear_controls = wibox.layout.fixed.horizontal(cancel, clear)
N._clear_tiles = { clear = clear, cancel = cancel } -- (testing)
clear_controls.spacing = 4
-- header: "notifications (4)"; the count lives here rather than in the footer
local function header_markup()
	local n = #N.history
	return fg(C.bright, "<b>notifications</b>") .. (n > 0 and fg(C.muted, " (" .. n .. ")") or "")
end
update_clear = function()
	hist_header:set_markup(confirming and fg(C.red, "<b>clear history?</b>") or header_markup())
	clear.visible = #N.history > 0
	cancel.visible = #N.history > 0 and confirming
	clear.paint()
end
local prev = button("<", C.accent, function() hist_scroll(-hist_height + LH) end)
local next_page = button(">", C.accent, function() hist_scroll(hist_height - LH) end)
local pager = wibox.layout.fixed.horizontal(prev, next_page)
pager.spacing = 4
local footer = ends(hist_range, rule(), pager)
local empty = label(1)
empty:set_markup(fg(C.muted, "  · no notifications yet ·"))
update_range = function()
	local total = #N.history
	local first, last
	for i, row in ipairs(hist_rows) do
		if row.top + row.height > hist_offset and row.top < hist_offset + hist_height then
			first, last = first or i, i
		end
	end
	prev.opacity = hist_offset > 0 and 1 or 0.35
	next_page.opacity = hist_offset < hist_limit and 1 or 0.35
	-- scrolling: where you are; otherwise nothing (the header carries the count)
	hist_range:set_markup(hist_limit > 0 and first and fg(C.grey, string.format("%02d–%02d / %02d", first, last, total)) or "")
	if not confirming then hist_header:set_markup(header_markup()) end
end

hist_render = function()
	stop_scrolling()
	local anchor, inset
	if hist_offset > 0 then
		for _, row in ipairs(hist_rows) do
			if row.top + row.height > hist_offset then
				anchor, inset = row.entry, hist_offset - row.top
				break
			end
		end
	end
	hist_rows = {}
	local top = 0
	for _, entry in ipairs(N.history) do
		if not entry.view then
			local widget, refresh_age = hist_row(entry)
			local base = wibox.widget.base
			local _, height = base.fit_widget(hist_view, { dpi = screen.primary.dpi }, widget, HIST_W, 4000)
			entry.view = { widget = widget, height = height, refresh_age = refresh_age, entry = entry }
		end
		local row = entry.view
		row.top = top
		hist_rows[#hist_rows + 1] = row
		if entry == anchor then hist_offset = top + inset end
		top = top + row.height + HIST_GAP
		row.refresh_age(#hist_rows)
	end
	local content_height = math.max(0, top - HIST_GAP)
	hist_height = math.min(content_height, 18 * LH)
	hist_limit = content_height - hist_height
	hist_offset = math.max(0, math.min(hist_offset, hist_limit))
	hist_target = hist_offset
	hist_view:set_visible(#hist_rows > 0)
	empty.visible, footer.visible = #hist_rows == 0, #hist_rows > 0
	pager.visible = hist_limit > 0
	update_clear()
	update_range()
	hist_view:emit_signal("widget::layout_changed")
end

local panel = wibox.layout.fixed.vertical(ends(hist_header, rule(), clear_controls), empty, hist_view, footer)
panel.spacing = 4
panel:buttons(gears.table.join(
	awful.button({}, 4, function() hist_scroll(-3 * LH) end),
	awful.button({}, 5, function() hist_scroll(3 * LH) end)))
N.history_widget = wibox.container.constraint(panel, "exact", HIST_W)

local hist_timer = gears.timer({ timeout = 20, callback = function()
	for i, row in ipairs(hist_rows) do row.refresh_age(i) end
end })
function N.history_show()
	hist_shown = true
	hist_render()
	hist_timer:again()
end
function N.history_hide()
	hist_shown = false
	if confirming then end_confirm() end
	stop_scrolling()
	if hist_timer.started then hist_timer:stop() end
end
function N.history_refresh() if hist_shown then hist_render() end end

function N.dismiss_all()
	local all = {}
	for _, n in ipairs(N.list) do all[#all + 1] = n end
	if #all > 0 then snd.play("clear") end
	N.bulk = true -- one "clear", not a dismiss per card
	for _, n in ipairs(all) do n.die(reasons.dismissedByUser) end
	N.bulk = false
end
function N.set_mode(mode)
	N.mode = mode
	N.dnd = mode ~= "all"
	if mode == "all" then os.remove(DND_FILE)
	else local f = io.open(DND_FILE, "w"); if f then f:write(mode, "\n"); f:close() end end
	snd.play(mode == "all" and "toggle_on" or "toggle_off")
	for _, f in ipairs(N.listeners) do f(N.LEVEL[mode]) end
end
-- all → priority → off → all
function N.cycle()
	N.set_mode(N.mode == "all" and "priority" or N.mode == "priority" and "off" or "all")
end
function N.set_dnd(on) N.set_mode(on and "off" or "all") end

-- ── take over naughty's API ──
naughty.notify = N.notify
naughty.destroy = destroy
naughty.getById = find
naughty.get_next_notification_id = function() counter = counter + 1; return counter end
naughty.destroy_all_notifications = function() N.dismiss_all(); return true end
naughty.replace_text = function(n, title, text)
	if not n or n.gone then return end
	n.title, n.text = title, text
	render(n)
	remember(n)
	arrange(n.screen)
end
naughty.reset_timeout = function(n, t)
	if not n then return end
	n.timeout = t or n.timeout
	n.deadline = (n.timeout and n.timeout > 0) and (now() + n.timeout) or nil
	n.paused_left = nil
	tick()
end
naughty.suspend = function() N.dnd = true end
naughty.resume = function() N.dnd = false end
naughty.toggle = function() N.set_dnd(not N.dnd) end
naughty.is_suspended = function() return N.dnd end
-- follow the bar: when it hides for fullscreen, cards move up to the top edge
for s in screen do if s.mywibox then s.mywibox:connect_signal("property::visible", function() arrange(s) end) end end

naughty.notifications_ui = N
-- streamer mode flips: redo what's on screen and the history rows
awesome.connect_signal("streamer::changed", function()
	for _, n in ipairs(N.list) do if n.w and not n.closing then pcall(render, n) end end
	for _, e in ipairs(N.history) do e.view = nil end
	if hist_shown then hist_render() end
end)

return N
