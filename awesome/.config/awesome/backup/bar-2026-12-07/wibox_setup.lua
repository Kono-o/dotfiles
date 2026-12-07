local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local beautiful = require("beautiful")
local vars = require("configuration.variables")
local menu = require("configuration.menu")
local comp = require("configuration.wibox_components")
local layouts = require("configuration.layouts")
-- ── constants ────────────────────────────────────────────────
local BAR_HEIGHT = 28
local BAR_GAP_TOP = 3
local BAR_GAP_SIDE = 4
local BAR_RADIUS = 6
local BAR_INNER_H = 3
local BAR_INNER_S = 10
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

local function wibar_visible(s)
	for _, c in ipairs(client.get(s)) do
		if c.fullscreen and c:isvisible() then
			return false
		end
	end
	return true
end
local _fs_setup = false

return function(s)
	set_wallpaper(s)
	awful.tag({ "1", "2", "3", "4", "5", "6", "7", "8", "9" }, s, awful.layout.layouts[1])
	s.mypromptbox = awful.widget.prompt()
	local _lb = awful.widget.layoutbox(s)
	_lb.imagebox.forced_height = 16
	_lb.imagebox.resize = true
	local layoutbox = wibox.widget({
		_lb,
		valign = "center",
		halign = "center",
		widget = wibox.container.place,
	})
	layoutbox:buttons(gears.table.join(
		awful.button({}, 1, function()
			awful.layout.inc(1)
		end),
		awful.button({}, 3, function()
			awful.layout.inc(-1)
		end),
		awful.button({}, 4, function()
			awful.layout.inc(1)
		end),
		awful.button({}, 5, function()
			awful.layout.inc(-1)
		end)
	))
	s.mytaglist = awful.widget.taglist({
		screen = s,
		filter = awful.widget.taglist.filter.all,
		buttons = comp.taglist_buttons,
	})
	s.mytasklist = awful.widget.tasklist({
		screen = s,
		filter = awful.widget.tasklist.filter.currenttags,
		buttons = comp.tasklist_buttons,
		style = {
			shape_border_width = 0,
		},
		layout = {
			spacing = 4,
			spacing_widget = {
				markup = '<span foreground="#9977ff"> ┃ </span>',
				font = beautiful.font,
				align = "center",
				valign = "center",
				widget = wibox.widget.textbox,
			},
			layout = wibox.layout.fixed.horizontal,
		},
		widget_template = {
			{
				{
					{
						{
							id = "clienticon",
							widget = awful.widget.clienticon,
						},
						margins = 3,
						widget = wibox.container.margin,
					},
					{
						id = "clienttext",
						font = beautiful.font,
						align = "left",
						valign = "center",
						widget = wibox.widget.textbox,
					},
					spacing = 4,
					layout = wibox.layout.fixed.horizontal,
				},
				margins = 3,
				widget = wibox.container.margin,
			},
			forced_height = 22,
			id = "background_role",
			shape = function(cr, w, h)
				gears.shape.rounded_rect(cr, w, h, 5)
			end,
			shape_border_width = 2,
			shape_border_color = "#553366",
			shape_clip = true,
			widget = wibox.container.background,
			create_callback = function(self, c)
				local icon = self:get_children_by_id("clienticon")[1]
				if icon then icon.client = c end
			end,
			update_callback = function(self, c)
				local icon = self:get_children_by_id("clienticon")[1]
				if icon then icon.client = c end
				local text = self:get_children_by_id("clienttext")[1]
				if text then
					local name = (c.name or "")
					local fg = c.focus and beautiful.fg_focus or beautiful.fg_normal
					if #name > 25 then
						name = name:sub(1, 23) .. ".."
					end
					name = gears.string.xml_escape(name)
					text:set_markup(
						'<span foreground="' .. fg .. '"> ' .. name .. ' </span>'
					)
				end
				if c.minimized then
					self.opacity = 0.4
				else
					self.opacity = 1.0
				end
				if c.focus then
					self.bg = "#331a55"
					self.shape_border_color = "#9977ff"
				else
					self.bg = "#1a1a2e"
					self.shape_border_color = "#553366"
				end
			end,
		},
	})
	local function sep()
		return wibox.widget({
			markup = '<span foreground="#554466"> ▕ </span>',
			font = beautiful.font,
			align = "center",
			valign = "center",
			widget = wibox.widget.textbox,
		})
	end

	local bar_width = s.geometry.width - (BAR_GAP_SIDE * 2)
	s.mywibox = wibox({
		screen = s,
		x = s.geometry.x + BAR_GAP_SIDE,
		y = BAR_POSITION == "top" and (s.geometry.y + BAR_GAP_TOP)
			or (s.geometry.y + s.geometry.height - BAR_HEIGHT - BAR_GAP_TOP),
		width = bar_width,
		height = BAR_HEIGHT,
		bg = beautiful.bg_normal,
		visible = true,
		ontop = true,
		type = "dock",
		shape = function(cr, w, h)
			gears.shape.rounded_rect(cr, w, h, BAR_RADIUS)
		end,
	})
	s.mywibox:struts(
		BAR_POSITION == "top" and { top = BAR_HEIGHT + BAR_GAP_TOP } or { bottom = BAR_HEIGHT + BAR_GAP_TOP }
	)
	s.mywibox:setup({
		widget = wibox.container.margin,
		left = BAR_INNER_S,
		right = BAR_INNER_S,
		top = BAR_INNER_H,
		bottom = BAR_INNER_H,
		{
			layout = wibox.layout.align.horizontal,
			{ -- Left
				layout = wibox.layout.fixed.horizontal,
				layoutbox,
				sep(),
				s.mytaglist,
				sep(),
				comp.mytextclock,
				sep(),
				comp.weatherwidget,
				sep(),
				s.mytasklist,
			},
			{ -- Center
				layout = wibox.layout.fixed.horizontal,
			},
			{ -- Right
				layout = wibox.layout.fixed.horizontal,
				comp.nowplaying,
				sep(),
				comp.cpuwidget,
				{ forced_width = 16, layout = wibox.layout.fixed.horizontal },
				comp.memwidget,
				sep(),
				comp.netwidget,
				sep(),
				comp.systray,
			},
		},
	})
	s.mywibox.visible = wibar_visible(s)
	if not _fs_setup then
		_fs_setup = true
		client.connect_signal("manage", function(c)
			c:connect_signal("property::fullscreen", function()
				local scr = c.screen
				if scr and scr.mywibox then
					scr.mywibox.visible = wibar_visible(scr)
				end
			end)
		end)
		tag.connect_signal("property::selected", function(t)
			local scr = t.screen
			if scr and scr.mywibox then
				scr.mywibox.visible = wibar_visible(scr)
			end
		end)
	end
end
