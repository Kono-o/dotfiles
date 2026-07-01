local awful = require("awful")
local beautiful = require("beautiful")
local keys = require("configuration.keybindings")

-- Rules to apply to new clients (through the "manage" signal).
awful.rules.rules = {
    -- All clients will match this rule.
    { rule = { },
      properties = { border_width = beautiful.border_width,
                     border_radius = beautiful.border_radius,
                     border_color = beautiful.border_normal,
                     focus = awful.client.focus.filter,
                     raise = true,
                     keys = keys.client_key_bindings,
                     buttons = keys.client_mouse_bindings,
                     screen = awful.screen.preferred,
                     placement = awful.placement.no_overlap+awful.placement.no_offscreen
     }
    },

    -- Floating clients.
    { rule_any = {
        instance = {
          "DTA", "copyq", "pinentry",
        },
        class = {
          "PureRef", "Arandr", "Blueman-manager", "Gpick", "Kruler",
          "MessageWin", "Sxiv", "Tor Browser", "Wpa_gui", "veromix",
          "xtightvncviewer"},
        name = {
          "Event Tester",
        },
        role = {
          "AlarmWindow", "ConfigManager", "pop-up",
        }
      }, properties = { floating = true }},

    -- Add titlebars to normal clients and dialogs
    { rule_any = {type = { "normal", "dialog" }
      }, properties = { titlebars_enabled = false}
    },
{
        rule_any = {
            class = { "Polybar" },   -- verify with `xprop` if yours differs
        },
        properties = {
            border_width = 0,
            border_color = beautiful.border_focus,
            focusable = false,
        }
    },
    -- Set Firefox to always map on the tag named "2" on screen 1.
    -- { rule = { class = "Firefox" },
    --   properties = { screen = 1, tag = "2" } },
}
