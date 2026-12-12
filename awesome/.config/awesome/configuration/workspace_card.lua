-- ── workspaces + layout + power card ───────────────────────────────────────
-- Hover the merged layout/workspaces widget on the bar to open it:
--   header      current workspace, window count and layout
--   workspaces  the bar's own look: [n] = current (white fill), purple = has windows,
--               dot = empty, hover = in between; window dots underneath.
--               click: go there · right click: show alongside · shift+click: send the focused window
--   windows     only the ones that exist (up to 5); click to focus, middle click to close
--   bottom row  layout icons (left) · lock / sleep / log out / restart / shut down (right)
local awful = require("awful")
local CU = require("configuration.color_util")
local WC = require("configuration.window_colors")
local gears = require("gears")
local wibox = require("wibox")
local beautiful = require("beautiful")
local comp = require("configuration.wibox_components")
local power = require("configuration.power")
local app_color = require("configuration.app_colors")
local C, fg, esc, ic, FONT = comp.colors, comp.fg, comp.esc, comp.ic, comp.font
local H, hover_fx = comp.helpers, comp.hover_fx
local TAG_ACTIVE = app_color.vivid(C.accent) -- vivid purple: workspace hover fill (selected is white)

local CW = 38            -- card width in characters
local WIN_ROWS = 8
local RULE_COL = "#3a4252" -- the shared rule colour (color_util.RULE)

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
	local head = H.title_fx(tb())
	-- (a parked picture-in-picture window is sticky: it isn't really on any workspace)
	local function count(t) local n = 0; for _, c in ipairs(t:clients()) do if not c.pip then n = n + 1 end end; return n end
	local function render_head()
		local t = cur()
		local n = t and count(t) or 0
		local left = ic("\u{f00a}", C.accent) .. "  " .. fg(C.bright, "<b>workspace " .. esc(t and t.name or "-") .. "</b>")
		local right = fg(C.muted, n .. (n == 1 and " window" or " windows")) .. fg(C.faint, " · ") .. fg(C.accent, lname(t and t.layout))
		head:set_markup(left .. string.rep(" ", math.max(1, CW - vlen(left) - vlen(right) - 1)) .. right)
	end

	-- ── grid: identical to the bar's tags, with window dots underneath ──
	local grid = wibox.widget({ spacing = 0, layout = wibox.layout.fixed.horizontal })
	local cells = {}
	local render_grid -- defined below; the hover handlers call it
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
		cell:connect_signal("mouse::enter", function() cells[i].hover = true; render_grid() end)
		cell:connect_signal("mouse::leave", function() cells[i].hover = false; render_grid() end)
		grid:add(cell)
	end
	render_grid = function()
		for _, c in ipairs(cells) do
			local t, n = c.t, count(c.t)
			local name = esc(t.name)
			local fill, m = CU.tag(name, t, c.hover, TAG_ACTIVE, C, fg, H.lerp_hex)
			c.pill.bg = fill
			c.label:set_markup(m)
			local d
			if n == 0 then d = fg("#262c38", "·")
			elseif n <= 3 then d = fg(t.selected and C.bright or C.accent, string.rep("•", n))
			else d = fg(t.selected and C.bright or C.accent, n .. "+") end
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
		-- drag a row far left / right to close its window (configuration/swipe.lua)
		local sw = require("configuration.swipe").row(box)
		-- the gap lives in each row's own margin: 4.3's fixed layout still spaces hidden widgets
		local wrap = wibox.widget({ sw.widget, bottom = 3, widget = wibox.container.margin })
		local r = { box = box, wrap = wrap, icon = icon, cls = cls, title = title, tags = tags, lb = lb, rb = rb }
		box:connect_signal("mouse::enter", function() r.hover = true; if r.paint then r.paint() end end)
		box:connect_signal("mouse::leave", function() r.hover = false; if r.paint then r.paint() end end)
		sw.attach(box, {
			pop = setmetatable({}, { __index = function(_, k) return pop and pop[k] end,
				__newindex = function(_, k, v) if pop then pop[k] = v end end }),
			width = function() return CW * CHW end,
			click = function()
				local c = r.c
				if not c or not c.valid then return end
				require("configuration.sound").play("switch")
				-- on another workspace: go there first
				local t = c.first_tag
				if t and not t.selected then t:view_only() end
				if c.minimized then c.minimized = false end
				client.focus = c
				c:raise()
			end,
			commit = function() require("configuration.closer").close(r.c) end,
		})
		box:buttons(gears.table.join(
			awful.button({}, 2, function() require("configuration.closer").close(r.c) end),
			-- right click: minimise, but only a window that's open (already minimised → nothing)
			awful.button({}, 3, function() local c = r.c; if c and c.valid and not c.minimized then c.minimized = true end end)
		))
		rows[i] = r
		win_list:add(wrap)
	end
	local more = tb()
	local empty = tb()
	empty:set_markup(fg(C.muted, "  · no windows open ·"))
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
					-- colours: configuration/window_colors.lua (one perceptual ramp per app hue)
					local P = WC.palette(col)
					if focused then
					local sc = P.focus.shade
					local ink = P.focus.text
					r.box.bg = P.focus.fill
					r.cls:set_markup(fg(ink, "<b>" .. esc(name) .. "</b>"))
					r.title:set_markup(fg(ink, esc(c.name or "")))
					r.tags:set_markup(fg(P.focus.sub, tagtxt .. (tagtxt ~= "" and "  " or "")) .. fg(ink, "<b>" .. esc(ws) .. "</b>"))
					r.lb:set_markup(fg(P.focus.edge, "<b>[</b>") .. fg(sc, "█"))
					r.rb:set_markup(fg(sc, "█") .. fg(P.focus.edge, "<b>]</b>"))
					else
						-- hover > minimised > rest
						local p = r.hover and P.hover or (mini and P.mini or P.rest)
						r.box.bg = p.fill
						r.cls:set_markup(fg(p.text, "<b>" .. esc(name) .. "</b>"))
						r.title:set_markup(fg(p.sub, esc(c.name or "")))
						-- workspace number: brighter if it's on the one you're looking at
						r.tags:set_markup(fg(p.sub, tagtxt) .. (tagtxt ~= "" and "  " or "")
							.. fg(here and not mini and p.text or p.sub, "<b>" .. esc(ws) .. "</b>"))
						local bcol = p.edge
						local sh = mini and " " or (r.hover and "▒" or "░")
						local scol = p.shade
						r.lb:set_markup(fg(bcol, "<b>[</b>") .. fg(scol, sh))
						r.rb:set_markup(fg(scol, sh) .. fg(bcol, "<b>]</b>"))
					end
					r.icon.image = c.icon and gears.surface(c.icon) or nil
					r.icon.opacity = mini and 0.2 or (focused and 1 or (r.hover and 0.7 or 0.35))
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
	-- selected layout: bright accent; the rest heavily darkened so the active one stands out
	local LAYOUT_ON = H.lerp_hex(CU.rich(C.accent), "#ffffff", 0.2)
	local LAYOUT_OFF = H.lerp_hex(CU.rich(C.accent), "#000000", 0.68)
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
			on = img and gears.color.recolor_image(gears.surface.duplicate_surface(img), LAYOUT_ON),
			off = img and gears.color.recolor_image(gears.surface.duplicate_surface(img), LAYOUT_OFF),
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
			b.lb:set_markup(on and fg(LAYOUT_ON, "<b>[</b>") or " ")
			b.rb:set_markup(on and fg(LAYOUT_ON, "<b>]</b>") or " ")
		end
	end
	-- ── session: five tiles across the full width, no labels. Each reads [▒ icon ▒]:
	-- idle = a dark tile of the action's hue; hover = the shading steps up ░ → ▒ → ▓ → █ and
	-- the colour goes to full saturation while the fill deepens ──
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
		-- rest: a richer version of the action's pastel on a dark fill of the same hue;
		-- hover: pushed to near-full saturation while the fill only deepens a little
		-- (capped so violets don't sink into dark blue)
		local rich, hot = CU.rich(a.col), CU.hot(a.col)
		local anim = { _fps = 60 }
		local level = 0
		local function paint(p)
			level = p
			bgw.bg = H.lerp_hex(C.bg, H.lerp_hex(rich, hot, p), CU.FILL_REST + (CU.FILL_HOVER - CU.FILL_REST) * p)
			local shade = SHADES[math.min(4, 1 + math.floor(p * 3.999))]
			local sc = H.lerp_hex(H.lerp_hex(rich, "#000000", CU.SHADE_DIM), hot, p)
			local bc = H.lerp_hex(H.lerp_hex(rich, "#000000", CU.BRACKET_DIM), hot, p)
			local gc = H.lerp_hex(rich, hot, p)
			face:set_markup(fg(bc, "<b>[</b>") .. fg(sc, shade) .. " " .. ic(a.icon, gc) .. " " .. fg(sc, shade) .. fg(bc, "<b>]</b>"))
		end
		paint(0)
		bgw:connect_signal("mouse::enter", function() comp.animate(anim, level, 1, 0.16, paint) end)
		bgw:connect_signal("mouse::leave", function() comp.animate(anim, level, 0, 0.22, paint) end)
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
	pop = H.new_popup(layout, { relock = true }) -- (window list differs per opening; fixed while open)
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
