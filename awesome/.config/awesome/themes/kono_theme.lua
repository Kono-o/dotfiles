local theme = {}
local gears = require("gears")

-- ************************************************************
-- 1. FONT & ICONOGRAPHY
-- ************************************************************

theme.font = "JetBrainsMono Nerd Font SemiBold 9.5"
theme.wallpaper = "/home/kono/Pictures/ror.jpg"

theme.awesome_icon = "/usr/share/awesome/icons/awesome64.png"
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
theme.bg_focus = theme.bg_normal
theme.bg_minimize = theme.bg_normal
theme.bg_systray = "#231a46"
theme.bg_color_alt = theme.bg_normal
theme.bg_urgent = theme.bg_normal

-- Foreground Colors
theme.fg_normal = "#dadaf8"
theme.fg_focus = "#ffffffff"
theme.fg_minimize = "#9fa2ce"
theme.fg_urgent = require("configuration.color_util").RED
theme.accent = "#b0a0ff"
theme.accent_lite = "#cdb8ff"
theme.accent_dark = "#231a46"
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
theme.systray_icon_spacing = 10

-- Taglist (Gengar palette, matches the bar and launcher)
theme.taglist_font = "JetBrainsMono Nerd Font SemiBold 9.5"
theme.taglist_bg_focus = theme.accent
theme.taglist_fg_focus = theme.bg_normal
theme.taglist_bg_occupied = theme.bg_normal
theme.taglist_fg_occupied = theme.fg_normal
theme.taglist_bg_empty = theme.bg_normal
theme.taglist_fg_empty = "#5b6298"
theme.taglist_bg_urgent = theme.fg_urgent
theme.taglist_fg_urgent = theme.bg_normal
theme.taglist_shape = gears.shape.rectangle

-- Tasklist
theme.tasklist_bg_focus = theme.accent_dark
theme.tasklist_fg_focus = "#f2f5fb"
theme.tasklist_bg_normal = theme.bg_normal
theme.tasklist_fg_normal = theme.fg_normal

-- Tooltips
theme.tooltip_font = "JetBrainsMono Nerd Font SemiBold 9"
theme.tooltip_bg = theme.bg_normal
theme.tooltip_fg = theme.fg_normal
theme.tooltip_border_color = "#1b1a38"
theme.tooltip_border_width = 0
theme.tooltip_shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 6) end
theme.menu_fg_focus = theme.accent
theme.hotkeys_label_bg = theme.bg_normal
theme.hotkeys_label_fg = theme.accent
theme.hotkeys_modifiers_fg = "#a3afc6"

-- Layoutbox
theme.layout_fg_normal = theme.fg_normal
theme.layout_fg_focus = theme.accent
local laydir = "/usr/share/awesome/themes/default/layouts/"
for _, name in ipairs({ "tile", "tileleft", "tilebottom", "tiletop", "fairv", "fairh", "spiral", "dwindle",
	"max", "fullscreen", "magnifier", "floating", "cornernw", "cornerne", "cornersw", "cornerse" }) do
	theme["layout_" .. name] = laydir .. name .. "w.png"
end

-- ************************************************************
-- 5. NOTIFICATIONS
-- ************************************************************

theme.notification_font = theme.font
theme.notification_bg = theme.bg_normal
theme.notification_fg = theme.fg_focus
theme.notification_border_width = 0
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
