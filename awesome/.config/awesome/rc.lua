pcall(require, "luarocks.loader")
local awful = require("awful")
local gears = require("gears")

-- Load Debian menu entries (required early for menu/keybinding setup)
require("awful.autofocus")
require("awful.hotkeys_popup.keys") -- Hotkeys help widget

-- Load Configuration Modules
local vars = require("configuration.variables")
require("configuration.signals")
require("configuration.layouts")
local keys = require("configuration.keybindings")
local menu = require("configuration.menu")

-- Apply Theme and Variablese
local beautiful = require("beautiful")
beautiful.init(vars.theme_path)
--beautiful.init(gears.filesystem.get_themes_dir() .. "default/theme.lua")

require("configuration.rules")

-- Autostart Applications
require("configuration.autostart")

-- Screen Setup (Tags, Wibox, Layoutbox, Promptbox)
-- The wibox_setup module connects to the screen signal
local wibox_setup = require("configuration.wibox_setup")
awful.screen.connect_for_each_screen(wibox_setup)

-- Apply Global Key and Mouse Bindings
root.keys(keys.global_key_bindings)
root.buttons(keys.global_mouse_bindings)

--local dashboard = require("ui.dashboard")

-- Error Handling
if awesome.startup_errors then
	local naughty = require("naughty")
	naughty.notify({
		preset = naughty.config.presets.critical,
		title = "ERROR ON STARTUP!",
		text = awesome.startup_errors,
	})
end
