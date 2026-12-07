local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local beautiful = require("beautiful")
local vars = require("configuration.variables")
local modkey = vars.modkey
local lain = require("lain")

-- ── constants ────────────────────────────────────────────────
local NF = "ObelMono Nerd Font Bold"
local NF_FONT = NF .. " 9.5"
local accent  = "#9977ff"
local danger  = "#ff5473"
local green   = "#00ff88"
local yellow  = "#ffdd00"
local cyan    = "#00ccff"
local pink    = "#ff4d8a"
-- ─────────────────────────────────────────────────────────────
local function icon(glyph, color)
	return "<span foreground='" .. color .. "'>" .. glyph .. "</span>"
end

local function oxa(text)
	return "<span font_desc='ObelMono Nerd Font SemiBold 9.5'>" .. text .. "</span>"
end

-- ── weather icons ────────────────────────────────────────────
local function weather_icon(cond)
	local c = (cond or ""):lower()
	local g, col
	if c:find("thunder") or c:find("storm") then
		g, col = "", "#ffcc00"
	elseif c:find("snow") or c:find("sleet") or c:find("blizzard") or c:find("hail") or c:find("ice") then
		g, col = "", "#ffffff"
	elseif c:find("rain") or c:find("drizzle") or c:find("shower") then
		g, col = "", "#66aaff"
	elseif c:find("fog") or c:find("mist") or c:find("haze") then
		g, col = "", "#888888"
	elseif c:find("partly cloudy") then
		g, col = "", "#aaaaaa"
	elseif c:find("cloudy") or c:find("overcast") then
		g, col = "", "#888888"
	elseif c:find("clear") or c:find("sunny") then
		g, col = "", "#ffcc00"
	else
		g, col = "", accent
	end
	return icon(g, col)
end
local function temp_color(temp)
	if temp < 10  then return "#ffffff" end
	if temp < 25  then return yellow    end
	if temp < 35  then return "#ff8800" end
	return danger
end
-- ─────────────────────────────────────────────────────────────
local function fmt(val)
	local n = tonumber(val) or 0
	local kb = n / 1000
	local s
	if kb >= 100 then
		s = string.format("%04.1fM", math.min(99.9, kb / 1000))
	else
		s = string.format("%04.1fK", math.min(99.9, kb))
	end
	if n > 0 and s:match("^00%.0") then
		s = "00.1" .. s:sub(-1)
	end
	return s
end

local function pct_fmt(val)
	local n = tonumber(val) or 0
	local s = string.format("%03d%%", n)
	if n > 0 and s:match("^000") then s = "001%" end
	return s
end

local DIM = "#2a2a2a"
local function dim_leading_zeros(s)
	local prefix = s:match("^0+")
	if not prefix then return s end
	return "<span foreground='" .. DIM .. "'>" .. prefix .. "</span>" .. s:sub(#prefix + 1)
end

local function centered(w)
	return wibox.widget({
		w,
		valign = "center",
		halign = "center",
		widget = wibox.container.place,
	})
end

mykeyboardlayout = awful.widget.keyboardlayout()

local _clocktb = wibox.widget({
	align = "center",
	valign = "center",
	font = NF_FONT,
	widget = wibox.widget.textbox,
})
mytextclock = centered(_clocktb)
gears.timer({
	timeout = 1,
	call_now = true,
	autostart = true,
	callback = function()
		_clocktb:set_markup(
			icon("", "#ffffff") .. "  " .. oxa(os.date("%d %b %a %I:%M %p")) .. " "
		)
	end,
})

-- ── weather ──────────────────────────────────────────────────
local _weathertb = wibox.widget({
	align = "center",
	valign = "center",
	font = NF_FONT,
	widget = wibox.widget.textbox,
})
local weatherwidget = centered(_weathertb)
gears.timer({
	timeout = 600,
	call_now = true,
	autostart = true,
	callback = function()
		awful.spawn.easy_async("curl -sf 'wttr.in/Kolkata?format=%C|%t'", function(stdout)
			local data = stdout:gsub("[\n\r]", "")
			if data == "" or data:find("Unknown") or data:find("ERROR") then
				_weathertb:set_markup(icon("", danger) .. "  " .. oxa("<span foreground='" .. DIM .. "'>--°C</span>"))
				return
			end
			local cond, temp_str = data:match("^(.-)|(.+)$")
			if not cond or not temp_str then
				_weathertb:set_markup(icon("", danger) .. "  " .. oxa("<span foreground='" .. DIM .. "'>--°C</span>"))
				return
			end
			local temp_num = tonumber(temp_str:match("[+-]?[%d.]+"))
			local tcol = temp_color(temp_num or 0)
			_weathertb:set_markup(
				weather_icon(cond) .. "  " .. oxa("<span foreground='" .. tcol .. "'>" .. temp_str .. "</span>") .. " "
			)
		end)
	end,
})

-- ── helpers ──────────────────────────────────────────────────
local function sanitize_utf8(s)
	return s:gsub("[\128-\191]", ""):gsub("[\194-\244][\128-\191]*", function(c)
		return c
	end)
end

-- ── volume ───────────────────────────────────────────────────
local _vol_val = 0
local _vol_muted = false
local _vol_hovering = false
local _vol_skip_slider = false

-- wibar icon
local _voltb = wibox.widget({
	align = "center",
	valign = "center",
	font = NF_FONT,
	widget = wibox.widget.textbox,
})

-- overlay widgets
local _vol_overlay_icon = wibox.widget({
	align = "center", valign = "center", font = NF_FONT,
	widget = wibox.widget.textbox,
})
local _vol_overlay_pct = wibox.widget({
	align = "right", valign = "center", font = NF_FONT,
	widget = wibox.widget.textbox,
})
local _vol_overlay_label = wibox.widget({
	align = "center", valign = "center",
	widget = wibox.widget.textbox,
})
_vol_overlay_label:set_markup(oxa("Volume"))
local _vol_bar = wibox.widget({
	value = 0,
	maximum = 100,
	bar_shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 2) end,
	bar_height = 6,
	bar_color = "#2a2a2a",
	bar_active_color = green,
	forced_height = 6,
	widget = wibox.widget.progressbar,
})

-- popup widgets
local _vol_popup_icon = wibox.widget({
	align = "center", valign = "center", font = NF_FONT,
	widget = wibox.widget.textbox,
})
local _vol_popup_pct = wibox.widget({
	align = "right", valign = "center", font = NF_FONT,
	widget = wibox.widget.textbox,
})
local _vol_popup_label = wibox.widget({
	align = "center", valign = "center",
	widget = wibox.widget.textbox,
})
_vol_popup_label:set_markup(oxa("Volume"))
local _vol_slider = wibox.widget({
	value = 0,
	maximum = 100,
	step = 1,
	bar_shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 2) end,
	bar_height = 4,
	bar_color = "#2a2a2a",
	bar_active_color = green,
	handle_color = accent,
	handle_shape = gears.shape.circle,
	handle_width = 8,
	forced_height = 14,
	widget = wibox.widget.slider,
})

local function update_vol_ui()
	local glyph, col
	if _vol_muted then
		glyph, col = "", danger
	elseif _vol_val >= 50 then
		glyph, col = "", green
	elseif _vol_val > 0 then
		glyph, col = "", yellow
	else
		glyph, col = "", "#505050"
	end
	local markup = icon(glyph, col) .. "  "
	local pct = oxa("<span foreground='" .. (_vol_muted and danger or accent) .. "'>" .. tostring(_vol_val) .. "%</span>")
	_voltb:set_markup(markup)
	_vol_overlay_icon:set_markup(markup)
	_vol_overlay_pct:set_markup(pct)
	_vol_popup_icon:set_markup(markup)
	_vol_popup_pct:set_markup(pct)
end

-- ── overlay popup ────────────────────────────────────────────
local _vol_overlay = awful.popup({
	visible = false,
	ontop = true,
	bg = beautiful.bg_normal,
	shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 6) end,
	border_width = 1,
	border_color = accent,
	minimum_width = 200,
	maximum_width = 200,
	placement = function(p)
		local scr = awful.screen.focused()
		if scr and scr.mywibox then
			local bar = scr.mywibox:geometry()
			p.x = bar.x + (bar.width - 200) / 2
			p.y = bar.y + bar.height + 4
		end
	end,
	widget = wibox.widget({
		{
			{
				_vol_overlay_icon,
				_vol_overlay_label,
				nil,
				_vol_overlay_pct,
				spacing = 6,
				layout = wibox.layout.align.horizontal,
			},
			{
				{
					_vol_bar,
					top = 6, bottom = 2,
					widget = wibox.container.margin,
				},
				widget = wibox.container.place,
			},
			spacing = 4,
			layout = wibox.layout.fixed.vertical,
		},
		margins = 10,
		widget = wibox.container.margin,
	}),
})
local _vol_overlay_timer = gears.timer({
	timeout = 2,
	single_shot = true,
	callback = function() _vol_overlay.visible = false end,
})

-- ── slider popup ─────────────────────────────────────────────
local _vol_popup = awful.popup({
	visible = false,
	ontop = true,
	bg = beautiful.bg_normal,
	shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 6) end,
	border_width = 1,
	border_color = accent,
	minimum_width = 200,
	maximum_width = 200,
	placement = function(p)
		local scr = awful.screen.focused()
		if scr and scr.mywibox then
			local bar = scr.mywibox:geometry()
			p.x = bar.x + bar.width - 200 - 8
			p.y = bar.y + bar.height + 4
		end
	end,
	widget = wibox.widget({
		{
			{
				_vol_popup_icon,
				_vol_popup_label,
				nil,
				_vol_popup_pct,
				spacing = 6,
				layout = wibox.layout.align.horizontal,
			},
			_vol_slider,
			spacing = 6,
			layout = wibox.layout.fixed.vertical,
		},
		margins = 10,
		widget = wibox.container.margin,
	}),
})

_vol_slider:connect_signal("mouse::enter", function() _vol_hovering = true end)
_vol_slider:connect_signal("mouse::leave", function() _vol_hovering = false end)
_vol_slider:connect_signal("widget::value_changed", function()
	if _vol_skip_slider then _vol_skip_slider = false; return end
	awful.spawn("pactl set-sink-volume @DEFAULT_SINK@ " .. math.floor(_vol_slider:get_value()) .. "%")
	awful.spawn("pactl set-sink-mute @DEFAULT_SINK@ 0")
end)

_vol_popup:connect_signal("property::visible", function()
	if _vol_popup.visible then
		awful.keygrabber.run(function(_, key, event)
			if event == "release" and key == "Escape" then
				_vol_popup.visible = false
				return true
			end
		end)
	end
end)

function toggle_vol_popup()
	_vol_popup.visible = not _vol_popup.visible
end

function show_vol_overlay()
	if _vol_popup and _vol_popup.visible then return end
	_vol_overlay_timer:again()
	_vol_overlay.visible = false
	_vol_overlay.visible = true
end

-- ── signal handlers ──────────────────────────────────────────
awesome.connect_signal("signal::volume", function(vol, muted)
	_vol_val = vol
	_vol_muted = muted
	update_vol_ui()
	_vol_bar:set_value(vol)
	if not _vol_hovering then
		_vol_skip_slider = true
		_vol_slider:set_value(vol)
	end
end)

awesome.connect_signal("widget::volume", function()
	show_vol_overlay()
end)

-- ── backend ──────────────────────────────────────────────────
function emit_volume()
	awful.spawn.easy_async(
		"pactl get-sink-volume @DEFAULT_SINK@ | head -1 | awk '{print $5}' | tr -d '%' && pactl get-sink-mute @DEFAULT_SINK@ | awk '{print $2}'",
		function(stdout)
			local vol, muted
			for line in stdout:gmatch("([^\n]+)") do
				if not vol then vol = tonumber(line) end
				if vol and not muted then muted = line:find("^yes$") and true or false end
			end
			awesome.emit_signal("signal::volume", vol or 0, muted or false)
		end
	)
end

local _vol_subscribed = false
local function subscribe_volume()
	if _vol_subscribed then return end
	_vol_subscribed = true
	awful.spawn.easy_async({ "pkill", "--full", "--uid", os.getenv("USER"), "^pactl subscribe" }, function()
		awful.spawn.with_line_callback(
			"LANG=C pactl subscribe 2>/dev/null | grep --line-buffered \"Event 'change' on sink\"",
			{ stdout = function() emit_volume() end }
		)
	end)
end

-- mute toggle on wibar icon click
_voltb:buttons(gears.table.join(
	awful.button({}, 1, function()
		awful.spawn("pactl set-sink-mute @DEFAULT_SINK@ toggle")
	end),
	awful.button({}, 3, function()
		toggle_vol_popup()
	end)
))

-- initial fetch + subscribe
emit_volume()
subscribe_volume()

local volwidget = centered(wibox.widget({
	_voltb,
	left = 3,
	right = 3,
	widget = wibox.container.margin,
}))

-- ── now playing ───────────────────────────────────────────────
local _nowtb = wibox.widget({
	align = "center",
	valign = "center",
	font = beautiful.font,
	widget = wibox.widget.textbox,
})
local _nowplaybtn = wibox.widget({
	align = "center",
	valign = "center",
	font = NF_FONT,
	widget = wibox.widget.textbox,
})
_nowplaybtn:set_markup(icon("", "#ffffff") .. " ")

local _now_pos = 0
local _now_info = ""
local _now_status = ""
local _now_scroll_timer = gears.timer({ timeout = 0.24, autostart = false })
_now_scroll_timer:connect_signal("timeout", function()
	if _now_info == "" then return end
	_now_pos = _now_pos + 1
	if _now_pos > #_now_info then
		_now_pos = 1
	end
	local display = _now_info:sub(_now_pos) .. "  " .. _now_info:sub(1, _now_pos - 1)
	_nowtb:set_markup(
		oxa('<span foreground="' .. beautiful.fg_normal .. '">' .. gears.string.xml_escape(display) .. '</span>') .. " "
	)
end)

local function show_track(info, status)
	_now_info = info
	_now_status = status
	_now_pos = 0
	if status == "Playing" then
		_nowplaybtn:set_markup(icon("", "#ffffff") .. " ")
	elseif status == "Paused" then
		_nowplaybtn:set_markup(icon("", "#ffffff") .. " ")
	else
		_nowplaybtn:set_markup(icon("", "#505050") .. " ")
	end
	if info == "" then
		_nowtb:set_markup(
			oxa('<span foreground="#505050">nothing playing</span>') .. " "
		)
		_now_scroll_timer:stop()
		return
	end
	if status == "Playing" and #info > 20 then
		local esc = gears.string.xml_escape(info)
		_nowtb:set_markup(
			oxa('<span foreground="' .. beautiful.fg_normal .. '">' .. esc .. '</span>') .. " "
		)
		_now_scroll_timer:again()
	else
		_now_scroll_timer:stop()
		if #info > 50 then
			info = info:sub(1, 48) .. ".."
		end
		local esc = gears.string.xml_escape(info)
		_nowtb:set_markup(
			oxa('<span foreground="' .. beautiful.fg_normal .. '">' .. esc .. '</span>') .. " "
		)
	end
end

local function refresh_nowplaying()
	awful.spawn.easy_async("playerctl status 2>/dev/null", function(stdout)
		local status = stdout:gsub("[\n\r]", "")
		_now_status = status
		if status == "Playing" then
			_nowplaybtn:set_markup(icon("", "#ffffff") .. " ")
		elseif status == "Paused" then
			_nowplaybtn:set_markup(icon("", "#ffffff") .. " ")
		else
			_nowplaybtn:set_markup(icon("", "#505050") .. " ")
		end
	end)
	awful.spawn.easy_async("playerctl metadata --format '{{artist}} - {{title}}' 2>/dev/null", function(stdout)
		local info = stdout:gsub("[\n\r]", "")
		_now_pos = 0
		if info == "" then
			_nowtb:set_markup(
				oxa('<span foreground="#505050">nothing playing</span>') .. " "
			)
			_now_scroll_timer:stop()
			_now_info = ""
			return
		end
		if #info > 50 then
			info = info:sub(1, 48) .. ".."
		end
		_now_info = info
		if _now_status == "Playing" and #info > 20 then
			local esc = gears.string.xml_escape(info)
			_nowtb:set_markup(
				oxa('<span foreground="' .. beautiful.fg_normal .. '">' .. esc .. '</span>') .. " "
			)
			_now_scroll_timer:again()
		else
			_now_scroll_timer:stop()
			local esc = gears.string.xml_escape(info)
			_nowtb:set_markup(
				oxa('<span foreground="' .. beautiful.fg_normal .. '">' .. esc .. '</span>') .. " "
			)
		end
	end)
end

local function toggle_nowplaying()
	local cur = _nowplaybtn:get_markup()
	if cur:find("") then
		_nowplaybtn:set_markup(icon("", "#ffffff") .. " ")
		_now_scroll_timer:stop()
		_now_pos = 0
	elseif cur:find("") then
		_nowplaybtn:set_markup(icon("", "#ffffff") .. " ")
		if #_now_info > 20 then
			_now_pos = 0
			_now_scroll_timer:again()
		end
	end
end

_nowplaybtn:buttons(gears.table.join(
	awful.button({}, 1, function()
		awful.spawn("playerctl play-pause", false)
		toggle_nowplaying()
	end)
))
local nowplaying = wibox.widget({
	{
		_nowplaybtn,
		_nowtb,
		spacing = 4,
		layout = wibox.layout.fixed.horizontal,
	},
	forced_width = 220,
	left = 6,
	right = 6,
	widget = wibox.container.margin,
})
local function update_nowplaying()
	refresh_nowplaying()
end
gears.timer({ timeout = 5, call_now = true, autostart = true, callback = update_nowplaying })

local _nettb = wibox.widget({
	align = "center",
	valign = "center",
	font = NF_FONT,
	widget = wibox.widget.textbox,
})
local netwidget_raw = lain.widget.net({
	settings = function()
		local dl = tonumber(net_now.received) or 0
		local ul = tonumber(net_now.sent) or 0
		_nettb:set_markup(
			icon("", dl == 0 and danger or green) .. "  " .. oxa(dim_leading_zeros(fmt(dl))) .. "  "
			.. icon("", ul == 0 and danger or yellow) .. "  " .. oxa(dim_leading_zeros(fmt(ul))) .. " "
		)
	end,
})
local netwidget = centered(_nettb)

local _wifitb = wibox.widget({
	align = "center",
	valign = "center",
	font = NF_FONT,
	widget = wibox.widget.textbox,
})
_wifitb:set_markup(" " .. icon("", cyan) .. " ")
local wifiwidget = centered(wibox.widget({
	_wifitb,
	left = 3,
	right = 3,
	widget = wibox.container.margin,
}))
local function update_wifi()
	awful.spawn.easy_async("iwgetid -r", function(stdout)
		local ssid = stdout:gsub("\n", "")
		if ssid == "" then
			awful.spawn.easy_async("cat /sys/class/net/wlan0/operstate", function(state)
				local s = state:gsub("\n", "")
				_wifitb:set_markup(" " .. icon("", s == "up" and cyan or danger) .. " ")
			end)
		else
_wifitb:set_markup(" " .. icon("", cyan) .. " ")
		end
	end)
end
gears.timer({ timeout = 5, call_now = true, autostart = true, callback = update_wifi })

local _cputb = wibox.widget({
	align = "center",
	valign = "center",
	font = NF_FONT,
	widget = wibox.widget.textbox,
})
local cpuwidget_raw = lain.widget.cpu({
	settings = function()
		_cputb:set_markup(
			icon("", "#ffffff") .. "  " .. oxa(dim_leading_zeros(pct_fmt(cpu_now.usage)))
		)
	end,
})
local cpuwidget = centered(_cputb)

local _memtb = wibox.widget({
	align = "center",
	valign = "center",
	font = NF_FONT,
	widget = wibox.widget.textbox,
})
local memwidget_raw = lain.widget.mem({
	settings = function()
		_memtb:set_markup(
			icon("", "#ffffff") .. "  " .. oxa(dim_leading_zeros(pct_fmt(mem_now.perc)))
		)
	end,
})
local memwidget = centered(_memtb)

local _fstb = wibox.widget({
	align = "center",
	valign = "center",
	widget = wibox.widget.textbox,
})
local fswidget_raw = lain.widget.fs({
	settings = function()
		_fstb:set_markup(string.format("%3d%% ", fs_now["/"].percentage))
	end,
})
local fswidget = centered(_fstb)

local systray = wibox.widget({
	{
		{
			wibox.widget.systray(),
			margins = 3,
			widget = wibox.container.margin,
		},
		shape = function(cr, w, h)
			gears.shape.rounded_rect(cr, w, h, 3)
		end,
		shape_border_width = 1,
		shape_border_color = "#2a1e33",
		widget = wibox.container.background,
	},
	valign = "center",
	widget = wibox.container.place,
})

taglist_buttons = gears.table.join(
	awful.button({}, 1, function(t)
		t:view_only()
	end),
	awful.button({ modkey }, 1, function(t)
		if client.focus then
			client.focus:move_to_tag(t)
		end
	end),
	awful.button({}, 3, awful.tag.viewtoggle),
	awful.button({ modkey }, 3, function(t)
		if client.focus then
			client.focus:toggle_tag(t)
		end
	end),
	awful.button({}, 4, function(t)
		awful.tag.viewnext(t.screen)
	end),
	awful.button({}, 5, function(t)
		awful.tag.viewprev(t.screen)
	end)
)

tasklist_buttons = gears.table.join(
	awful.button({}, 1, function(c)
		if c == client.focus then
			c.minimized = true
		else
			c:emit_signal("request::activate", "tasklist", { raise = true })
		end
	end),
	awful.button({}, 3, function()
		awful.menu.client_list({ theme = { width = 250 } })
	end),
	awful.button({}, 4, function()
		awful.client.focus.byidx(1)
	end),
	awful.button({}, 5, function()
		awful.client.focus.byidx(-1)
	end)
)

return {
	mykeyboardlayout = mykeyboardlayout,
	mytextclock = mytextclock,
	weatherwidget = weatherwidget,
	volwidget = volwidget,
	toggle_vol_popup = toggle_vol_popup,
	show_vol_overlay = show_vol_overlay,
	emit_volume = emit_volume,
	nowplaying = nowplaying,
	taglist_buttons = taglist_buttons,
	tasklist_buttons = tasklist_buttons,
	netwidget = netwidget,
	-- wifiwidget = wifiwidget,
	cpuwidget = cpuwidget,
	memwidget = memwidget,
	fswidget = fswidget,
	systray = systray,
}
