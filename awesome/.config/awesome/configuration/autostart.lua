local awful = require("awful")
local vars = require("configuration.variables")

-- Run the commands defined in variables.lua
for _, command in ipairs(vars.autostart_commands) do
    awful.spawn.with_shell(command)
end