local theme = {}
local gears = require("gears")

-- ************************************************************
-- 1. FONT & ICONOGRAPHY
-- ************************************************************

theme.font = "ObelMono Nerd Font SemiBold 9.5"
theme.wallpaper = "/home/kono/Pictures/ror.jpg"

theme.awesome_icon = "/usr/share/awesome/icons/awesome.png"
theme.menu_height = 40
theme.menu_width = 300

theme.titlebar_close_button = theme.awesome_icon
theme.titlebar_maximized_button = theme.awesome_icon
theme.titlebar_ontop_button = theme.awesome_icon
theme.titlebar_sticky_button = theme.awesome_icon
theme.titlebar_floating_button = theme.awesome_icon
theme.titlebar_minimize_button = theme.awesome_icon

-- ************************************************************
-- 2. COLOR PALETTEC
-- ************************************************************

theme.bg_normal = "#000000"
theme.bg_focus = "#0a0010"
theme.bg_minimize = "#050005"
theme.bg_systray = "#0d0015"
theme.bg_color_alt = "#000000"
theme.bg_urgent = "#660000"

-- Foreground Colors
theme.fg_normal = "#e6e6e6ff"
theme.fg_focus = "#ffffffff"
theme.fg_minimize = "#505050ff"
theme.fg_urgent = "#ff5473ff"
theme.accent = "#9977ffff"
theme.accent_lite = "#aa88ffff"
theme.accent_dark = "#15102aff"
-- Gap
theme.useless_gap = 2

-- Borders
theme.border_width = 0
theme.border_normal = theme.accent_dark
theme.border_focus = theme.accent_lite
theme.border_marked = theme.accent

-- ************************************************************
-- 4. WIDGETS & Wibar
-- ************************************************************

theme.wibar_height = 24
theme.systray_icon_spacing = 4

-- Taglist
theme.taglist_bg_focus = theme.accent
theme.taglist_fg_focus = theme.bg_normal
theme.taglist_bg_occupied = theme.bg_normal
theme.taglist_fg_occupied = theme.fg_normal
theme.taglist_bg_empty = theme.bg_color_alt
theme.taglist_fg_empty = theme.fg_minimize
theme.taglist_bg_urgent = theme.bg_urgent
theme.taglist_fg_urgent = theme.fg_urgent

-- Tasklist
theme.tasklist_bg_focus = theme.bg_focus
theme.tasklist_fg_focus = theme.fg_focus
theme.tasklist_bg_normal = theme.bg_normal
theme.tasklist_fg_normal = theme.fg_normal

-- Layoutbox
theme.layout_fg_normal = theme.fg_normal
theme.layout_fg_focus = theme.accent
local laydir = "/usr/share/awesome/themes/default/layouts/"
theme.layout_tile      = laydir .. "tilew.png"
theme.layout_tileleft  = laydir .. "tileleftw.png"
theme.layout_floating  = laydir .. "floatingw.png"
theme.layout_fairv     = laydir .. "fairvw.png"
theme.layout_fairh     = laydir .. "fairhw.png"

-- ************************************************************
-- 5. NOTIFICATIONS
-- ************************************************************

theme.notification_font = theme.font
theme.notification_bg = theme.bg_focus
theme.notification_fg = theme.fg_focus
theme.notification_border_width = 2
theme.notification_border_color = "#ffaa00"
theme.notification_shape = function(cr, w, h)
	gears.shape.rounded_rect(cr, w, h, 6)
end
theme.notification_opacity = 1.0
theme.notification_margin = 80
theme.notification_max_width = 500
theme.notification_max_height = 250
theme.notification_icon_size = 48

-- ************************************************************
-- 6. TITLEBARS
-- ************************************************************

theme.titlebar_bg_normal = theme.bg_normal
theme.titlebar_bg_focus = theme.bg_focus
theme.titlebar_fg_normal = theme.fg_normal
theme.titlebar_fg_focus = theme.fg_focus
theme.titlebar_size = 26
theme.titlebar_shape = function(cr, w, h)
    gears.shape.rounded_rect(cr, w, h, 6)
end

-- ************************************************************
-- DONE
-- ************************************************************

return theme
