pcall(require, "luarocks.loader")
local awful = require("awful")
local gears = require("gears")
require("configuration.perf") -- cheaper textbox updates + spawn output reading (before any widget)

-- Load Debian menu entries (required early for menu/keybinding setup)
require("awful.autofocus")
require("awful.hotkeys_popup.keys") -- Hotkeys help widget

-- Load Configuration Modules
local vars = require("configuration.variables")
local beautiful = require("beautiful")
beautiful.init(vars.theme_path)

require("configuration.signals")
require("configuration.layouts")
local keys = require("configuration.keybindings")
local menu = require("configuration.menu")

require("configuration.rules")

-- Autostart Applications
require("configuration.autostart")

-- Screen Setup (Tags, Wibox, Layoutbox, Promptbox)
-- The wibox_setup module connects to the screen signal
local wibox_setup = require("configuration.wibox_setup")
awful.screen.connect_for_each_screen(wibox_setup)

-- Notifications: ascii-styled cards, top right (takes over naughty's popups)
require("configuration.notifications")

-- App launcher (Mod4+r): loaded now so it can prepare apps + icons in the background
require("configuration.launcher")
require("configuration.scratch")
require("configuration.lock") -- (re-locks at once if awesome restarted while locked)
require("configuration.clip_ui") -- (clipboard window + the "copied" toast)
require("configuration.warnings") -- (hot cpu / gpu, full ram / vram / disks, lost network …)
require("configuration.shot") -- (Print: screenshots)
require("configuration.updt") -- (system updates: checks in the background)
require("configuration.vido") -- (screen recorder: picks a running recording back up after a restart)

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
