local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local beautiful = require("beautiful")
local comp = require("configuration.wibox_components")
local CU = require("configuration.color_util")
local WC = require("configuration.window_colors")
local C, fg, esc, ic = comp.colors, comp.fg, comp.esc, comp.ic

-- ── constants ────────────────────────────────────────────────
local BAR_HEIGHT = 28
local BAR_GAP_TOP = 4
local BAR_GAP_SIDE = 6
local BAR_RADIUS = 6
local BAR_PAD_X = 10
local TASK_MAX_W = 170 -- widest a window title may get
local BAR_POSITION = "top" -- "top" or "bottom"
-- ─────────────────────────────────────────────────────────────

local function set_wallpaper(s)
	if beautiful.wallpaper then
		local wallpaper = beautiful.wallpaper
		if type(wallpaper) == "function" then
			wallpaper = wallpaper(s)
		end
		gears.wallpaper.maximized(wallpaper, s, true)
	end
end
screen.connect_signal("property::geometry", set_wallpaper)

-- hide the bar while a fullscreen window is visible on that screen: it slides up and
-- fades out, and drops back in when the fullscreen window goes away
local function bar_y(s)
	return BAR_POSITION == "top" and (s.geometry.y + BAR_GAP_TOP)
		or (s.geometry.y + s.geometry.height - BAR_HEIGHT - BAR_GAP_TOP)
end
local function update_bar_visibility(s)
	if not (s and s.valid and s.mywibox) then return end
	local show = true
	for _, c in ipairs(s.clients) do
		if c.fullscreen and c:isvisible() then
			show = false
			break
		end
	end
	if s._bar_shown == show then return end
	s._bar_shown = show
	local wb, anim = s.mywibox, s._bar_anim
	local home = bar_y(s)
	local away = BAR_POSITION == "top" and (home - BAR_HEIGHT - BAR_GAP_TOP - 4) or (home + BAR_HEIGHT + BAR_GAP_TOP + 4)
	local from = anim.p or (show and 0 or 1)
	local function apply(p) -- p: 0 = hidden, 1 = fully shown
		anim.p = p
		wb.y = math.floor(away + (home - away) * p + 0.5)
		wb.opacity = p
		if p <= 0 and not s._bar_shown then wb.visible = false end
	end
	if show then
		wb.visible = true
		comp.animate(anim, from, 1, math.max(0.05, 0.28 * (1 - from)), apply)
	else
		comp.close_popups()
		comp.animate(anim, from, 0, math.max(0.05, 0.2 * from), apply)
	end
end
local function client_changed(c)
	if c.screen then update_bar_visibility(c.screen) end
end
client.connect_signal("property::fullscreen", client_changed)
client.connect_signal("manage", client_changed)
client.connect_signal("property::minimized", client_changed)
client.connect_signal("unmanage", client_changed)
client.connect_signal("tagged", client_changed)
client.connect_signal("untagged", client_changed)
tag.connect_signal("property::selected", function(t) update_bar_visibility(t.screen) end)

local function text(markup)
	return wibox.widget({ markup = markup, font = comp.font, valign = "center", widget = wibox.widget.textbox })
end
local function sep()
	return wibox.widget({
		text(fg(C.faint, "│")),
		left = 3, right = 3,
		widget = wibox.container.margin,
	})
end

return function(s)
	set_wallpaper(s)
	awful.tag({ "1", "2", "3", "4", "5", "6", "7", "8", "9" }, s, awful.layout.layouts[1])
	s.mypromptbox = awful.widget.prompt()

	-- layout indicator: awesome's own (white) layout icons
	local layouttb = wibox.widget({
		awful.widget.layoutbox(s),
		top = 7, bottom = 7,
		widget = wibox.container.margin,
	})
	layouttb:buttons(gears.table.join(
		awful.button({}, 1, function() awful.layout.inc(1) end),
		awful.button({}, 3, function() awful.layout.inc(-1) end),
		awful.button({}, 4, function() awful.layout.inc(1) end),
		awful.button({}, 5, function() awful.layout.inc(-1) end)
	))

	-- Workspaces use brackets for selection and foreground colour for occupancy and urgency.
	-- same states as the window chips: vivid purple selected, in-between on hover, dim white otherwise
	local TAG_ACTIVE = require("configuration.app_colors").vivid(C.accent)
	local function update_tag(self, t)
		local tb = self:get_children_by_id("tagtext")[1]
		local fill, m = CU.tag(esc(t.name), t, self._hover, TAG_ACTIVE, C, fg, comp.helpers.lerp_hex, true)
		local tf = self:get_children_by_id("tag_fill")[1]
		if not tf._bg_init or tf._last_bg ~= fill then tf._bg_init, tf._last_bg = true, fill; tf.bg = fill end -- (unchanged → no repaint)
		tb:set_markup(m)
	end
	s.mytaglist = awful.widget.taglist({
		screen = s,
		filter = awful.widget.taglist.filter.all,
		buttons = comp.taglist_buttons,
		layout = { spacing = 2, layout = wibox.layout.fixed.horizontal },
		widget_template = {
			{
				{
					{
						{ id = "tagtext", font = comp.font, align = "center", valign = "center", widget = wibox.widget.textbox },
						left = 5, right = 5, -- same padding on every tag, so selecting one never shifts the row
						widget = wibox.container.margin,
					},
					id = "tag_fill",
					-- no [ ]: the selected / hovered / urgent tag is a slightly rounded box
					shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 3) end,
					widget = wibox.container.background,
				},
				top = 6, bottom = 6, left = 0, right = 0,
				widget = wibox.container.margin,
			},
			shape = gears.shape.rectangle,
			widget = wibox.container.background,
			create_callback = function(self, t)
				comp.hover_fx(self)
				self:connect_signal("mouse::enter", function() self._hover = true; update_tag(self, t) end)
				self:connect_signal("mouse::leave", function() self._hover = false; update_tag(self, t) end)
				update_tag(self, t)
			end,
			update_callback = function(self, t) update_tag(self, t) end,
		},
	})

	-- Window chips indicate focus and hover with [░ icon name ░] and foreground colour.
	-- each window wears its app's colour (browser, terminal, files…; unknown = white)
	local app_color = require("configuration.app_colors")
	local lerp = comp.helpers.lerp_hex
	local function update_task(self, c)
		-- every property below is only re-set when it changed: a window's title ticking (a
		-- terminal's spinner) then repaints just that chip's text, not its fill / icon / layout
		local ci = self:get_children_by_id("clienticon")[1]
		if ci._last_c ~= c then ci._last_c = c; ci.client = c end
		local tb = self:get_children_by_id("clienttext")[1]
		local lb = self:get_children_by_id("lb")[1]
		local rb = self:get_children_by_id("rb")[1]
		local icon = self:get_children_by_id("iconwrap")[1]
		local name = c.name
		if not name or name == "" then name = c.class or "untitled" end
		local hover = self._hover
		-- colours: configuration/window_colors.lua (one perceptual ramp per app hue)
		local P = WC.palette(app_color(c))
		local bc, sh, sc, text, fill
		if client.focus == c then
			local p = P.focus
			fill, bc, sh, sc = p.fill, p.edge, "█", p.shade
			text = fg(p.text, "<b>" .. esc(name) .. "</b>")
		elseif c.minimized then
			local p = P.mini
			bc, sh, sc = p.edge, " ", p.shade
			text = fg(hover and P.rest.text or p.text, esc(name))
		elseif hover then
			local p = P.hover
			bc, sh, sc, fill = p.edge, "▒", p.shade, p.fill
			text = fg(p.text, esc(name))
		else
			local p = P.rest
			bc, sh, sc, fill = p.edge, "░", p.shade, p.fill
			text = fg(p.text, esc(name))
		end
		local tf = self:get_children_by_id("task_fill")[1]
		if not tf._bg_init or tf._last_bg ~= fill then tf._bg_init, tf._last_bg = true, fill; tf.bg = fill end
		lb:set_markup(fg(bc, "<b>[</b>") .. fg(sc, sh))
		rb:set_markup(fg(sc, sh) .. fg(bc, "<b>]</b>"))
		tb:set_markup(text)
		local op = c.minimized and 0.2 or (client.focus == c and 1 or (hover and 0.7 or 0.35))
		if icon._last_op ~= op then icon._last_op = op; icon.opacity = op; icon:emit_signal("widget::redraw_needed") end
	end
	s.mytasklist = awful.widget.tasklist({
		screen = s,
		filter = awful.widget.tasklist.filter.currenttags,
		buttons = comp.tasklist_buttons,
		-- every window gets an equal share of the whole middle section (one window = all of it)
		layout = {
			spacing = 4,
			layout = wibox.layout.flex.horizontal,
		},
		widget_template = {
		  {
			{
				{
					{
						{
							{ id = "lb", font = comp.font, valign = "center", ellipsize = "none", widget = wibox.widget.textbox },
							{
								{ id = "clienticon", widget = awful.widget.clienticon },
								id = "iconwrap", top = 2, bottom = 2,
								widget = wibox.container.margin,
							},
							spacing = 4,
							layout = wibox.layout.fixed.horizontal,
						},
						{
							{ id = "clienttext", font = comp.font, valign = "center", ellipsize = "end", wrap = "char", forced_height = 16, widget = wibox.widget.textbox },
							left = 5, right = 4,
							widget = wibox.container.margin,
						},
						{ id = "rb", font = comp.font, valign = "center", ellipsize = "none", widget = wibox.widget.textbox },
						layout = wibox.layout.align.horizontal,
					},
					left = 4, right = 4,
					widget = wibox.container.margin,
				},
				id = "task_fill",
				widget = wibox.container.background,
			},
			-- the chip fills its share of the space
			halign = "left", content_fill_horizontal = true, content_fill_vertical = true,
			widget = wibox.container.place,
		  },
			top = 5, bottom = 5,
			widget = wibox.container.margin,
			-- awesome 4.3 only calls create_callback on first draw, so both share one updater
			create_callback = function(self, c)
				self:connect_signal("mouse::enter", function() self._hover = true; update_task(self, c) end)
				self:connect_signal("mouse::leave", function() self._hover = false; update_task(self, c) end)
				update_task(self, c)
			end,
			update_callback = function(self, c) update_task(self, c) end,
		},
	})

	-- layout icon + workspaces share one box and one hover card
	s.myspaces = comp.interactive(wibox.widget({
		layouttb, s.mytaglist,
		spacing = 6,
		layout = wibox.layout.fixed.horizontal,
	}), 4)
	require("configuration.workspace_card")(s, s.myspaces)
	local aiwidget = require("configuration.ai_credits")()

	local bar_width = s.geometry.width - (BAR_GAP_SIDE * 2)
	s.mywibox = wibox({
		screen = s,
		x = s.geometry.x + BAR_GAP_SIDE,
		y = BAR_POSITION == "top" and (s.geometry.y + BAR_GAP_TOP)
			or (s.geometry.y + s.geometry.height - BAR_HEIGHT - BAR_GAP_TOP),
		width = bar_width,
		height = BAR_HEIGHT,
		bg = C.bg,
		fg = C.text,
		visible = true,
		ontop = true,
		type = "dock",
		shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, BAR_RADIUS) end,
	})
	s.mywibox:struts(
		BAR_POSITION == "top" and { top = BAR_HEIGHT + BAR_GAP_TOP } or { bottom = BAR_HEIGHT + BAR_GAP_TOP }
	)
	s.mywibox:setup({
		{
			{ -- Left: layout + workspaces (one widget, one card) + date/time & weather
				s.myspaces,
				sep(),
				comp.todaygroup, -- date, time & weather share one box
				sep(),
				layout = wibox.layout.fixed.horizontal,
			},
			{ -- Middle: windows
				s.mytasklist,
				left = 4, right = 8,
				widget = wibox.container.margin,
			},
			{ -- Right: info
				comp.nowplaying, sep(),
				comp.interactive(comp.syswidget), sep(),
				comp.interactive(comp.diskwidget), aiwidget, sep(),
				comp.interactive(comp.netwidget), sep(),
				comp.volgroup, sep(),
				comp.systray,
				layout = wibox.layout.fixed.horizontal,
			},
			expand = "inside",
			layout = wibox.layout.align.horizontal,
		},
		left = BAR_PAD_X, right = BAR_PAD_X,
		widget = wibox.container.margin,
	})
	s._bar_anim, s._bar_shown = { _fps = 60 }, true
	update_bar_visibility(s)
end
