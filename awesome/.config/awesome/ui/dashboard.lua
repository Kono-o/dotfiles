local awful = require("awful")
local wibox = require("wibox")
local gears = require("gears")
local beautiful = require("beautiful")

local dashboard = {}

local g = beautiful.useless_gap or 10

-- convenience box constructor
local function box(w, h)
    return wibox.widget {
        forced_width  = w,
        forced_height = h,
        bg            = beautiful.bg_normal,
        shape         = gears.shape.rounded_rect,
        widget        = wibox.container.background
    }
end

local function place(widget, x, y)
    return {
        widget,
        x = x + g,
        y = y + g,
    }
end


-- row 1 heights
local h1 = 150

-- row 2 heights
local big_h   = 350
local mid_h   = 350
local small_h = 150   -- lower right small

-- widths
local small_w = 150
local mid_w   = 400
local big_w   = 600
local right_w = 350

-- x positions
local x1 = 0
local x2 = small_w + g
local x3 = small_w + mid_w + 2*g

-- y positions
local y1 = 0
local y2 = h1 + g
local y3 = h1 + g + mid_h + g


-- build grid
dashboard.popup = awful.popup {
    ontop     = true,
    visible   = false,
    bg        = beautiful.bg_normal,
    type      = "utility",
    placement = awful.placement.centered,
    shape     = gears.shape.rounded_rect,

    widget = {
        layout = wibox.layout.manual,

        -- row 1
        place(box(small_w, h1),     x1, y1),
        place(box(mid_w,   h1),     x2, y1),
        place(box(mid_w,   h1),     x3, y1),

        -- row 2
        place(box(big_w,   big_h),  x1, y2),
        place(box(right_w, mid_h),  x3, y2),

        -- bottom-right small
        place(box(right_w, small_h), x3, y3),
    }
}

function dashboard.toggle()
    dashboard.popup.visible = not dashboard.popup.visible
end

return dashboard