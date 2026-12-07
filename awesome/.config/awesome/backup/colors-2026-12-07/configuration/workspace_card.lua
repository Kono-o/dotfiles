-- ── workspaces + layout + power card ───────────────────────────────────────
-- Hover the merged layout/workspaces widget on the bar to open it:
--   header      current workspace, window count and layout
--   workspaces  the bar's own look: [n] = current, yellow = has windows,
--               grey = empty; window dots underneath.
--               click: go there · right click: show alongside · shift+click: send the focused window
--   windows     only the ones that exist (up to 5); click to focus, middle click to close
--   bottom row  layout icons (left) · lock / sleep / log out / restart / shut down (right)
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local beautiful = require("beautiful")
local comp = require("configuration.wibox_components")
local power = require("configuration.power")
local app_color = require("configuration.app_colors")
local C, fg, esc, ic, FONT = comp.colors, comp.fg, comp.esc, comp.ic, comp.font
local H, hover_fx = comp.helpers, comp.hover_fx

local CW = 38            -- card width in characters
local WIN_ROWS = 8
local YELLOW = C.yellow -- same as the bar: workspaces with windows
local EMPTY = C.empty  -- same as the bar: empty workspaces
local RULE_COL = "#1f2532"

local probe = wibox.widget({ font = FONT, text = string.rep("x", 20), widget = wibox.widget.textbox })
local pw20, LH = probe:get_preferred_size(screen.primary)
local CHW = pw20 / 20

local function tb(align)
	return wibox.widget({ font = FONT, align = align or "left", valign = "center", widget = wibox.widget.textbox })
end
local function rule()
	return wibox.widget({ markup = fg(RULE_COL, string.rep("─", CW)), font = FONT, forced_height = math.floor(LH * 0.7), widget = wibox.widget.textbox })
end
local function sq(w, pad)
	return hover_fx(wibox.widget({
		{ w, left = pad or 2, right = pad or 2, widget = wibox.container.margin },
		widget = wibox.container.background,
	}))
end
local function vlen(m)
	local plain = m:gsub("<[^>]*>", ""):gsub("&%a+;", "x"):gsub("&#%d+;", "x")
	local k = 0
	for _ in plain:gmatch("[%z\1-\127\194-\244][\128-\191]*") do k = k + 1 end
	return k
end
local function lname(l) return l and awful.layout.getname(l) or "?" end

return function(s, group)
	local pop
	local function refresh() if pop and pop.visible and pop._refresh then pop._refresh() end end
	local function cur() return s.selected_tag end

	-- ── header ──
	local head = tb()
	local function render_head()
		local t = cur()
		local n = t and #t:clients() or 0
		local left = ic("\u{f00a}", C.accent) .. "  " .. fg(C.bright, "<b>workspace " .. esc(t and t.name or "-") .. "</b>")
		local right = fg(C.muted, n .. (n == 1 and " window" or " windows")) .. fg(C.faint, " · ") .. fg(C.accent, lname(t and t.layout))
		head:set_markup(left .. string.rep(" ", math.max(1, CW - vlen(left) - vlen(right) - 1)) .. right)
	end

	-- ── grid: identical to the bar's tags, with window dots underneath ──
	local grid = wibox.widget({ spacing = 0, layout = wibox.layout.fixed.horizontal })
	local cells = {}
	for i, t in ipairs(s.tags) do
		local label, dots = tb("center"), tb("center")
		local pill = wibox.widget({
			{ label, left = 2, right = 2, widget = wibox.container.margin },
			shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 3) end,
			widget = wibox.container.background,
		})
		local cell = sq(wibox.widget({
			{ pill, halign = "center", widget = wibox.container.place },
			dots,
			spacing = 0,
			layout = wibox.layout.fixed.vertical,
		}), 0)
		cell.forced_width = math.floor(CHW * CW / #s.tags)
		cell:buttons(gears.table.join(
			awful.button({}, 1, function() t:view_only() end),
			awful.button({ "Shift" }, 1, function() if client.focus then client.focus:move_to_tag(t) end end),
			awful.button({}, 3, function() awful.tag.viewtoggle(t) end),
			-- same direction as the bar's workspaces
			awful.button({}, 4, function() awful.tag.viewnext(s) end),
			awful.button({}, 5, function() awful.tag.viewprev(s) end)
		))
		cells[i] = { t = t, label = label, dots = dots, pill = pill }
		grid:add(cell)
	end
	local function render_grid()
		for _, c in ipairs(cells) do
			local t, n = c.t, #c.t:clients()
			local name = esc(t.name)
			local m, fill
			if t.urgent then fill, m = C.red, fg(C.bg, "<b>[" .. name .. "]</b>")
			elseif t.selected then fill, m = n > 0 and C.yellow or C.accent, fg(C.bg, "<b>[" .. name .. "]</b>")
			elseif n > 0 then m = fg(YELLOW, "<b>" .. name .. "</b>")
			else m = fg(EMPTY, name) end
			c.pill.bg = fill
			c.label:set_markup(m)
			local d
			if n == 0 then d = fg("#1f2532", "·")
			elseif n <= 3 then d = fg(t.selected and C.accent or C.muted, string.rep("•", n))
			else d = fg(t.selected and C.accent or C.muted, n .. "+") end
			c.dots:set_markup(d)
		end
	end

	-- ── windows: app icon, title and state tags with foreground accents ──
	local win_list = wibox.widget({ spacing = 0, layout = wibox.layout.fixed.vertical })
	local rows = {}
	local ICON = math.floor(LH * 0.95)
	-- same tile language as the session row and the bar: [░ … ░] idle, ▒ hover, █ focused
	for i = 1, WIN_ROWS do
		local icon = wibox.widget({ resize = true, forced_width = ICON, forced_height = ICON, widget = wibox.widget.imagebox })
		local cls, title, tags, lb, rb = tb(), tb(), tb(), tb(), tb()
		lb.ellipsize, rb.ellipsize = "none", "none"
		title.ellipsize = "end"
		title.wrap, title.forced_height = "char", LH -- always one line, cut with …
		cls.ellipsize = "none"
		local box = wibox.widget({
			{
				{
					{ lb, { icon, valign = "center", widget = wibox.container.place }, cls, spacing = 6, layout = wibox.layout.fixed.horizontal },
					{ title, left = 8, right = 6, widget = wibox.container.margin },
					{ tags, rb, spacing = 4, layout = wibox.layout.fixed.horizontal },
					layout = wibox.layout.align.horizontal,
				},
				left = 6, right = 6, top = 3, bottom = 3,
				widget = wibox.container.margin,
			},
			widget = wibox.container.background,
		})
		-- the gap lives in each row's own margin: 4.3's fixed layout still spaces hidden widgets
		local wrap = wibox.widget({ box, bottom = 3, widget = wibox.container.margin })
		local r = { box = box, wrap = wrap, icon = icon, cls = cls, title = title, tags = tags, lb = lb, rb = rb }
		box:connect_signal("mouse::enter", function() r.hover = true; if r.paint then r.paint() end end)
		box:connect_signal("mouse::leave", function() r.hover = false; if r.paint then r.paint() end end)
		box:buttons(gears.table.join(
			awful.button({}, 1, function()
				local c = r.c
				if not c or not c.valid then return end
				-- on another workspace: go there first
				local t = c.first_tag
				if t and not t.selected then t:view_only() end
				if c.minimized then c.minimized = false end
				client.focus = c
				c:raise()
			end),
			awful.button({}, 2, function() local c = r.c; if c and c.valid then c:kill() end end)
		))
		rows[i] = r
		win_list:add(wrap)
	end
	local more = tb()
	local empty = tb()
	empty:set_markup(fg(C.faint, "  · no windows open ·"))
	win_list:add(more)
	win_list:add(empty)
	local function render_windows()
		local t = cur()
		-- every window on this screen, whatever workspace it's on, grouped by workspace
		local list = {}
		for _, c in ipairs(s.all_clients) do
			if c.valid and not c.skip_taskbar and c.first_tag then list[#list + 1] = c end
		end
		table.sort(list, function(a, b)
			local ia, ib = a.first_tag.index, b.first_tag.index
			if ia ~= ib then return ia < ib end
			return (a.window or 0) < (b.window or 0)
		end)
		local shown = math.min(#list, WIN_ROWS)
		if #list > WIN_ROWS then shown = WIN_ROWS - 1 end
		for i = 1, WIN_ROWS do
			local r, c = rows[i], (i <= shown) and list[i] or nil
			r.c = c
			r.wrap.visible = c ~= nil
			if c then
				r.paint = function()
					if not c.valid then return end
					local focused = client.focus == c
					local mini = c.minimized
					local name = (c.class or "?"):lower()
					if #name > 12 then name = name:sub(1, 11) .. "…" end
					local tag_list = {}
					if mini then tag_list[#tag_list + 1] = "min" end
					if c.floating then tag_list[#tag_list + 1] = "flt" end
					if c.maximized then tag_list[#tag_list + 1] = "max" end
					if c.sticky then tag_list[#tag_list + 1] = "pin" end
					local tagtxt = #tag_list > 0 and table.concat(tag_list, "·") or ""
					local here = c.first_tag and c.first_tag.selected
					local ws = c.first_tag and c.first_tag.name or "?"
					local col = app_color(c)
					if focused then
						local v = app_color.vivid(col)
					local sc = H.lerp_hex(v, C.bg, 0.34)
					r.box.bg = v
					r.cls:set_markup(fg(C.bg, "<b>" .. esc(name) .. "</b>"))
					r.title:set_markup(fg(C.bg, esc(c.name or "")))
					r.tags:set_markup(fg(C.bg, tagtxt .. (tagtxt ~= "" and "  " or "") .. "<b>" .. esc(ws) .. "</b>"))
					r.lb:set_markup(fg(C.bg, "<b>[</b>") .. fg(sc, "█"))
					r.rb:set_markup(fg(sc, "█") .. fg(C.bg, "<b>]</b>"))
					else
						r.box.bg = H.lerp_hex(C.bg, col, r.hover and 0.51 or (mini and 0.15 or 0.32))
						-- unselected dim, minimised dimmer still
						local main = r.hover and C.bright or (mini and C.muted or col)
						r.cls:set_markup(fg(main, "<b>" .. esc(name) .. "</b>"))
						r.title:set_markup(fg(mini and C.muted or C.text, (mini and "<i>" or "") .. esc(c.name or "") .. (mini and "</i>" or "")))
						-- workspace number: accent if it's on the one you're looking at
						r.tags:set_markup(fg(C.muted, tagtxt) .. (tagtxt ~= "" and "  " or "")
							.. fg(mini and C.empty or (here and C.accent or C.muted), "<b>" .. esc(ws) .. "</b>"))
						local bcol = mini and "#1f2532" or (r.hover and col or C.empty)
						local sh = mini and " " or (r.hover and "▒" or "░")
						local scol = r.hover and H.lerp_hex(col, "#000000", 0.3) or H.lerp_hex(col, "#000000", 0.75)
						r.lb:set_markup(fg(bcol, "<b>[</b>") .. fg(scol, sh))
						r.rb:set_markup(fg(scol, sh) .. fg(bcol, "<b>]</b>"))
					end
					r.icon.image = c.icon and gears.surface(c.icon) or nil
					r.icon.opacity = mini and 0.25 or (focused and 1 or 0.7)
				end
				r.paint()
			else
				r.paint = nil
			end
		end
		more.visible = #list > WIN_ROWS
		more:set_markup(fg(C.muted, "  + " .. (#list - shown) .. " more windows"))
		empty.visible = #list == 0
	end

	-- ── bottom row: layout icons · power ──
	local layout_row = wibox.widget({ spacing = 0, layout = wibox.layout.flex.horizontal }) -- evenly across the card
	local lbtns = {}
	local ICON_PX = math.floor(LH * 0.85)
	for _, l in ipairs(awful.layout.layouts) do
		local img = beautiful["layout_" .. lname(l)]
		local lb, rb = tb(), tb()
		for _, x in ipairs({ lb, rb }) do x.ellipsize, x.forced_width = "none", math.ceil(CHW) end
		local icon = wibox.widget({ resize = true, forced_width = ICON_PX, forced_height = ICON_PX, widget = wibox.widget.imagebox })
		local b = sq(wibox.widget({ { lb, { icon, valign = "center", widget = wibox.container.place }, rb,
			spacing = 1, layout = wibox.layout.fixed.horizontal }, halign = "center", widget = wibox.container.place }), 0)
		b:buttons(awful.button({}, 1, function() awful.layout.set(l, cur()) end))
		lbtns[#lbtns + 1] = {
			l = l, lb = lb, rb = rb, icon = icon,
			on = img and gears.color.recolor_image(gears.surface.duplicate_surface(img), C.accent),
			off = img and gears.color.recolor_image(gears.surface.duplicate_surface(img), C.muted),
		}
		layout_row:add(b)
	end
	layout_row:buttons(gears.table.join(
		-- same direction as the bar's layout icon
		awful.button({}, 4, function() awful.layout.inc(1, s) end),
		awful.button({}, 5, function() awful.layout.inc(-1, s) end)
	))
	local function render_layouts()
		local active = cur() and cur().layout
		for _, b in ipairs(lbtns) do
			local on = b.l == active
			b.icon.image = on and b.on or b.off
			b.lb:set_markup(on and fg(C.accent, "<b>[</b>") or " ")
			b.rb:set_markup(on and fg(C.accent, "<b>]</b>") or " ")
		end
	end
	-- ── session: five tiles across the full width, no labels. Each reads [▒ icon ▒]:
	-- idle = a faintly tinted tile; hover = the shading steps up ░ → ▒ → ▓ → █ in the
	-- action's colour while the tile fills with a dark shade of it ──
	local GAP = 4
	local SHADES = { "░", "▒", "▓", "█" }
	local tile_w = math.floor((math.ceil(CW * CHW) - GAP * (#power.order - 1)) / #power.order)
	local power_row = wibox.widget({ spacing = GAP, layout = wibox.layout.fixed.horizontal })
	for _, key in ipairs(power.order) do
		local a = power.actions[key]
		local face = tb("center")
		face.ellipsize = "none"
		local bgw = wibox.widget({
			{ face, top = 3, bottom = 3, widget = wibox.container.margin },
			forced_width = tile_w,
			widget = wibox.container.background,
		})
		local tint = a.col
		local anim = { _fps = 60 }
		local level = 0
		local function paint(p)
			level = p
			bgw.bg = H.lerp_hex(C.bg, tint, 0.36 + 0.26 * p)
			local shade = SHADES[math.min(4, 1 + math.floor(p * 3.999))]
			local sc = H.lerp_hex(H.lerp_hex(a.col, "#000000", 0.45), a.col, p)
			local bc = H.lerp_hex(H.lerp_hex(a.col, "#000000", 0.2), "#ffffff", p * 0.5)
			local gc = H.lerp_hex(tint, H.lerp_hex(a.col, "#ffffff", 0.25), p)
			face:set_markup(fg(bc, "<b>[</b>") .. fg(sc, shade) .. " " .. ic(a.icon, gc) .. " " .. fg(sc, shade) .. fg(bc, "<b>]</b>"))
		end
		paint(0)
		bgw:connect_signal("mouse::enter", function() comp.animate(anim, level, 1, 0.16, paint) end)
		bgw:connect_signal("mouse::leave", function() comp.animate(anim, level, 0, 0.2, paint) end)
		bgw:buttons(awful.button({}, 1, function() power.ask(key) end))
		power_row:add(bgw)
	end
	-- "session ────── up 11h 33m"
	local session_rule = wibox.widget({ font = FONT, forced_height = LH, widget = wibox.widget.textbox })
	local function render_session()
		local f = io.open("/proc/uptime")
		local secs = f and tonumber((f:read("*l") or ""):match("^(%d+)")) or 0
		if f then f:close() end
		local d, h, m = secs // 86400, (secs % 86400) // 3600, (secs % 3600) // 60
		local up = (d > 0 and (d .. "d ") or "") .. string.format("%02dh %02dm", h, m)
		local right = fg(C.muted, "up ") .. fg(C.text, "<b>" .. up .. "</b>")
		local fill = CW - 8 - 1 - vlen(right)
		session_rule:set_markup(fg(C.muted, "session ") .. fg(RULE_COL, string.rep("─", math.max(1, fill))) .. " " .. right)
	end

	local layout = wibox.widget({
		{
			head,
			rule(),
			grid,
			rule(),
			{ win_list, top = 3, bottom = 0, widget = wibox.container.margin },
			rule(),
			layout_row,
			{ session_rule, top = 4, widget = wibox.container.margin },
			{ power_row, top = 2, bottom = 2, widget = wibox.container.margin },
			spacing = 0,
			layout = wibox.layout.fixed.vertical,
		},
		strategy = "exact", width = math.ceil(CW * CHW) + 2,
		widget = wibox.container.constraint,
	})
	pop = H.new_popup(layout)
	H.attach_popup({ group }, pop, {
		interval = 1,
		refresh = function()
			render_head(); render_grid(); render_windows(); render_layouts(); render_session()
		end,
	})
	local function live() refresh() end
	for _, sig in ipairs({ "property::selected", "property::layout", "property::urgent", "tagged", "untagged" }) do
		tag.connect_signal(sig, live)
	end
	for _, sig in ipairs({ "focus", "unfocus", "manage", "unmanage", "property::name", "property::minimized", "tagged", "untagged" }) do
		client.connect_signal(sig, live)
	end
	return pop
end
