local gears = require("gears")

-- ************************************************************
-- 1. Paths and Theme
-- ************************************************************

-- The path to the custom theme we just created.
-- Assumes the theme is in the default theme directory under 'default/theme.lua'.
local theme_path = gears.filesystem.get_configuration_dir() .. "themes/kono_theme.lua"

-- ************************************************************
-- 2. Autostart Programs
-- ************************************************************

-- Commands to run when AwesomeWM starts (executed by autostart.lua)
local autostart_commands = {
	"picom --config ~/.config/picom/picom.conf",
	--	"~/.config/polybar/launch.sh",
	--"voxtype daemon",
}

-- ************************************************************
-- 3. Core AwesomeWM Settings
-- ************************************************************

-- Default modkey (Windows/Super key)
local modkey = "Mod4"

-- Default terminal emulator
local terminal = "kitty"

-- Default text editor
local editor = os.getenv("EDITOR") or "editor"
local editor_cmd = terminal .. " -e " .. editor

-- NOTE: useless_gap has been removed. It is a visual property
-- and should only be set in theme.lua.

-- ************************************************************
-- 4. Export Variables
-- ************************************************************

return {
	theme_path = theme_path,
	autostart_commands = autostart_commands,
	modkey = modkey,
	terminal = terminal,
	editor = editor,
	editor_cmd = editor_cmd,
}
