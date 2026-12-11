local awful = require("awful")
local naughty = require("naughty")
local beautiful = require("beautiful")

-- Handle runtime errors after startup
do
    local in_error = false
    awesome.connect_signal("debug::error", function (err)
        if in_error then return end
        in_error = true

        naughty.notify({ preset = naughty.config.presets.critical,
                         title = "ERROR HAPPENED!",
                         text = tostring(err) })
        in_error = false
    end)
end

-- Dope ass titlebars
client.connect_signal("request::titlebars", function(c)
    local gears = require("gears")
    local wibox = require("wibox")

    local buttons = gears.table.join(
        awful.button({ }, 1, function()
            c:emit_signal("request::activate", "titlebar", {raise = true})
            awful.mouse.client.move(c)
        end),
        awful.button({ }, 3, function()
            c:emit_signal("request::activate", "titlebar", {raise = true})
            awful.mouse.client.resize(c)
        end)
    )

    local esc = gears.string.xml_escape

    local function dope_btn(icon, hover, cb)
        local t = wibox.widget {
            markup = '<span foreground="' .. beautiful.fg_normal .. '">' .. icon .. '</span>',
            font = beautiful.font,
            align = "center",
            valign = "center",
            widget = wibox.widget.textbox,
        }
        local m = wibox.container.margin(t, 5, 5, 1, 1)
        local bg = wibox.container.background(m, nil, nil, nil)
        bg:buttons(gears.table.join(awful.button({}, 1, nil, cb)))
        bg:connect_signal("mouse::enter", function()
            t.markup = '<span foreground="' .. hover .. '">' .. icon .. '</span>'
        end)
        bg:connect_signal("mouse::leave", function()
            t.markup = '<span foreground="' .. beautiful.fg_normal .. '">' .. icon .. '</span>'
        end)
        return bg
    end

    local title = wibox.widget {
        markup = esc(c.name or ""),
        font = beautiful.font,
        align = "center",
        valign = "center",
        widget = wibox.widget.textbox,
    }

    local function update_title()
        local fg = (client.focus == c) and (beautiful.titlebar_fg_focus or beautiful.fg_focus) or (beautiful.titlebar_fg_normal or beautiful.fg_normal)
        title.markup = '<span foreground="' .. fg .. '">' .. esc(c.name or "") .. '</span>'
    end

    c:connect_signal("property::name", update_title)
    c:connect_signal("focus", update_title)
    c:connect_signal("unfocus", update_title)

    local tb = awful.titlebar(c, { size = beautiful.titlebar_size or 26 })

    tb:setup {
        { -- Left
            {
                awful.titlebar.widget.iconwidget(c),
                buttons = buttons,
                layout = wibox.layout.fixed.horizontal,
            },
            left = 6,
            widget = wibox.container.margin,
        },
        { -- Middle
            title,
            buttons = buttons,
            layout = wibox.layout.flex.horizontal,
        },
        { -- Right
            dope_btn("", beautiful.accent, function() c.floating = not c.floating end),
            dope_btn("", beautiful.accent, function() c.maximized = not c.maximized end),
            dope_btn("", require("configuration.color_util").RED, function() require("configuration.closer").close(c) end),
            spacing = 0,
            layout = wibox.layout.fixed.horizontal,
        },
        layout = wibox.layout.align.horizontal,
    }
end)

-- Signal function to execute when a new client appears.
client.connect_signal("manage", function (c)
    if awesome.startup
      and not c.size_hints.user_position
      and not c.size_hints.program_position then
        awful.placement.no_offscreen(c)
    end
end)

-- Sloppy focus - disabled due to lag during move/resize
-- client.connect_signal("mouse::enter", function(c)
--     c:emit_signal("request::activate", "mouse_enter", {raise = false})
-- end)

client.connect_signal("focus", function(c) c.border_color = beautiful.border_focus end)
client.connect_signal("unfocus", function(c) c.border_color = beautiful.border_normal end)
