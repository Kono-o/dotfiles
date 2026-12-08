local awful = require("awful")
local gears = require("gears")
local naughty = require("naughty")
local beautiful = require("beautiful")
local menubar = require("menubar")
local hotkeys_popup = require("awful.hotkeys_popup")
local vars = require("configuration.variables")
local menu = require("configuration.menu")
local modkey = vars.modkey
local terminal = vars.terminal

-- --- CLIENT KEY BINDINGS ---
client_key_bindings = gears.table.join(
    awful.key({ modkey,           }, "f",
        function (c) 
            c.fullscreen = not c.fullscreen
            c:raise()
        end,
        {description = "toggle fullscreen", group = "client"}),
    awful.key({ modkey, "Shift"   }, "c",      function (c) require("configuration.closer").close(c) end,
              {description = "close", group = "client"}),
    awful.key({ modkey, "Control" }, "space",  awful.client.floating.toggle                     ,
              {description = "toggle floating", group = "client"}),
    awful.key({ modkey, "Control" }, "Return", function (c) c:swap(awful.client.getmaster()) end,
              {description = "move to master", group = "client"}),
    awful.key({ modkey,           }, "o",      function (c) c:move_to_screen()               end,
              {description = "move to screen", group = "client"}),
    awful.key({ modkey,           }, "t",      function (c) c.ontop = not c.ontop            end,
              {description = "toggle keep on top", group = "client"}),
    awful.key({ modkey,           }, "n",
        function (c) c.minimized = true end ,
        {description = "minimize", group = "client"}),
    awful.key({ modkey,           }, "m",
        function (c) c.maximized = not c.maximized; c:raise() end ,
        {description = "(un)maximize", group = "client"}),
    awful.key({ modkey, "Control" }, "m",
        function (c) c.maximized_vertical = not c.maximized_vertical; c:raise() end ,
        {description = "(un)maximize vertically", group = "client"}),
    awful.key({ modkey, "Shift"   }, "m",
        function (c) c.maximized_horizontal = not c.maximized_horizontal; c:raise() end ,
        {description = "(un)maximize horizontally", group = "client"})
)

-- --- CLIENT MOUSE BINDINGS ---
client_mouse_bindings = gears.table.join(
    awful.button({ }, 1, function (c)
        c:emit_signal("request::activate", "mouse_click", {raise = true})
    end),
    awful.button({ modkey }, 1, function (c)
        c:emit_signal("request::activate", "mouse_click", {raise = true})
        awful.mouse.client.move(c)
    end),
    awful.button({ modkey }, 3, function (c)
        c:emit_signal("request::activate", "mouse_click", {raise = true})
        awful.mouse.client.resize(c)
    end)
)

-- --- GLOBAL KEY BINDINGS ---
--local dashboard = require("ui.dashboard")
global_key_bindings = gears.table.join(
    -- Custom launcher commands
    awful.key({ modkey }, "d", function()
    --dashboard.toggle()
    end, {description = "toggle dashboard", group = "launcher"}),

    -- screenshots (configuration/shot.lua): select + draw, or the whole screen at once
    awful.key({}, "Print", function() require("configuration.shot").start() end,
        { description = "snap (screenshot: select, draw, copy / save)", group = "launcher" }),
    awful.key({}, "Pause", function() require("configuration.shot").start() end,
        { description = "snap (screenshot: select, draw, copy / save)", group = "launcher" }),
    awful.key({ "Shift" }, "Print", function() require("configuration.shot").full() end,
        { description = "snap the whole screen", group = "launcher" }),
    -- colour picker (configuration/picker.lua)
    awful.key({ modkey, "Shift" }, "p", function() require("configuration.picker").start() end,
        { description = "pick (colour picker)", group = "launcher" }),
    awful.key({ "Control" }, "Print", function() require("configuration.picker").start() end,
        { description = "pick (colour picker)", group = "launcher" }),

    awful.key({ modkey, "Shift" }, "r", function() require("configuration.vido").toggle() end,
        { description = "vido (record the screen · again: stop)", group = "launcher" }),
    awful.key({ modkey, "Shift" }, "u", function() require("configuration.updt").toggle() end,
        { description = "updt (system updates)", group = "launcher" }),

    awful.key({ modkey, "Control" }, "s", function()
        require("configuration.sound").toggle() -- all UI sounds on / off (remembered)
    end, { description = "toggle UI sounds", group = "awesome" }),

    awful.key({ modkey }, "x", function()
        require("configuration.clip_ui").toggle() -- clipboard history (configuration/clip_ui.lua)
    end, { description = "clip (clipboard history)", group = "launcher" }),

    awful.key({ modkey }, "e", function()
        require("configuration.scratch").toggle() -- throwaway terminal (configuration/scratch.lua)
    end, { description = "scratch terminal", group = "launcher" }),

    awful.key({ modkey }, "r", function()
        require("configuration.launcher").toggle() -- the app launcher (configuration/launcher.lua)
    end, { description = "runr (app launcher)", group = "launcher" }),

    awful.key({ modkey, "Shift" }, "n", function ()
        naughty.notify({
            title = "HEARD A JOKE ONCE.",
            text = "Man goes to doctor. Says he's depressed. Says life seems harsh and cruel. Says he feels all alone in a threatening world where what lies ahead is vague and uncertain. Doctor says, treatment is simple. Great clown Pagliacci is in town tonight. Go and see him. That should pick you up. Man bursts into tears. Says, but doctor...I am Pagliacci.",
            timeout = 8,
            appname = "pagliacci",
        })
    end, {description = "Send dummy notification", group = "utility"}),

    awful.key({ modkey }, "BackSpace", function()
        require("configuration.notifications").dismiss_all()
    end, { description = "dismiss all notifications", group = "notifications" }),

    awful.key({ modkey, "Shift" }, "BackSpace", function()
        local n = require("configuration.notifications")
        n.cycle()
    end, { description = "toggle do not disturb", group = "notifications" }),

    awful.key({ modkey,           }, "s",      hotkeys_popup.show_help,
              {description="show help", group="awesome"}),
    awful.key({ modkey,           }, "Left",   awful.tag.viewprev,
              {description = "view previous", group = "tag"}),
    awful.key({ modkey,           }, "Right",  awful.tag.viewnext,
              {description = "view next", group = "tag"}),
    awful.key({ modkey,           }, "Escape", awful.tag.history.restore,
              {description = "go back", group = "tag"}),

    awful.key({ modkey,           }, "j", function () awful.client.focus.byidx( 1) end,
              {description = "focus next by index", group = "client"}),
    awful.key({ modkey,           }, "k", function () awful.client.focus.byidx(-1) end,
              {description = "focus previous by index", group = "client"}),
    awful.key({ modkey,           }, "w", function () require("configuration.launcher").toggle("windows") end,
              {description = "window switcher (w/s move, d pick)", group = "client"}),

    -- Layout manipulation
    awful.key({ modkey, "Shift"   }, "j", function () awful.client.swap.byidx(  1)    end,
              {description = "swap with next client by index", group = "client"}),
    awful.key({ modkey, "Shift"   }, "k", function () awful.client.swap.byidx( -1)    end,
              {description = "swap with previous client by index", group = "client"}),
    awful.key({ modkey, "Control" }, "j", function () awful.screen.focus_relative( 1) end,
              {description = "focus the next screen", group = "screen"}),
    awful.key({ modkey, "Control" }, "k", function () awful.screen.focus_relative(-1) end,
              {description = "focus the previous screen", group = "screen"}),
    awful.key({ modkey,           }, "u", awful.client.urgent.jumpto,
              {description = "jump to urgent client", group = "client"}),
    awful.key({ modkey,           }, "Tab",
        function ()
            awful.client.focus.history.previous()
            if client.focus then client.focus:raise() end
        end,
        {description = "go back", group = "client"}),

    -- Standard program
    awful.key({ modkey,           }, "Return", function () require("configuration.term").open() end, -- (instant: a spare kept ready)
              {description = "open a terminal", group = "launcher"}),
    awful.key({ modkey, "Control" }, "r", awesome.restart,
              {description = "reload awesome", group = "awesome"}),

    -- Layout adjustments
    awful.key({ modkey,           }, "l",     function () awful.tag.incmwfact( 0.05)          end,
              {description = "increase master width factor", group = "layout"}),
    awful.key({ modkey,           }, "h",     function () awful.tag.incmwfact(-0.05)          end,
              {description = "decrease master width factor", group = "layout"}),
    awful.key({ modkey, "Shift"   }, "h",     function () awful.tag.incnmaster( 1, nil, true) end,
              {description = "increase the number of master clients", group = "layout"}),
    awful.key({ modkey, "Shift"   }, "l",     function () awful.tag.incnmaster(-1, nil, true) end,
              {description = "decrease the number of master clients", group = "layout"}),
    awful.key({ modkey, "Control" }, "h",     function () awful.tag.incncol( 1, nil, true)    end,
              {description = "increase the number of columns", group = "layout"}),
    awful.key({ modkey, "Control" }, "l",     function () awful.tag.incncol(-1, nil, true)    end,
              {description = "decrease the number of columns", group = "layout"}),

    -- Layout selection
    awful.key({ modkey,           }, "space", function () awful.layout.inc( 1)                end,
              {description = "select next", group = "layout"}),
    awful.key({ modkey, "Shift"   }, "space", function () awful.layout.inc(-1)                end,
              {description = "select previous", group = "layout"}),

    -- Restore minimized client
    awful.key({ modkey, "Control" }, "n",
              function ()
                  local c = awful.client.restore()
                  if c then
                    c:emit_signal("request::activate", "key.unminimize", {raise = true})
                  end
              end,
              {description = "restore minimized", group = "client"}),

    -- Prompts and Menubar
    -- awful.key({ modkey },            "r",     function () awful.screen.focused().mypromptbox:run() end,
              --{description = "run prompt", group = "launcher"}),
    -- awful.key({ modkey }, "x",
    --          function ()
    --              awful.prompt.run {
    --                prompt       = "Run Lua code: ",
    --                textbox      = awful.screen.focused().mypromptbox.widget,
    --                exe_callback = awful.util.eval,
    --                history_path = awful.util.get_cache_dir() .. "/history_eval"
    --              }
    --           end,
    --           {description = "lua execute prompt", group = "awesome"}),
    awful.key({ modkey }, "p", function() menubar.show() end,
              {description = "show the menubar", group = "launcher"}),

    -- Volume control
    awful.key({ }, "XF86AudioRaiseVolume", function()
        awful.spawn("pactl set-sink-mute @DEFAULT_SINK@ 0")
        awful.spawn("pactl set-sink-volume @DEFAULT_SINK@ +5%")
        awesome.emit_signal("widget::volume")
    end, {description = "raise volume", group = "media"}),
    awful.key({ }, "XF86AudioLowerVolume", function()
        awful.spawn("pactl set-sink-mute @DEFAULT_SINK@ 0")
        awful.spawn("pactl set-sink-volume @DEFAULT_SINK@ -5%")
        awesome.emit_signal("widget::volume")
    end, {description = "lower volume", group = "media"}),
    awful.key({ }, "XF86AudioMute", function()
        awful.spawn("pactl set-sink-mute @DEFAULT_SINK@ toggle")
        awesome.emit_signal("widget::volume")
    end, {description = "toggle mute", group = "media"})
)

-- Bind all key numbers to tags.
for i = 1, 9 do
    global_key_bindings = gears.table.join(global_key_bindings,
        -- View tag only.
        awful.key({ modkey }, "#" .. i + 9,
                  function ()
                        local screen = awful.screen.focused()
                        local tag = screen.tags[i]
                        if tag then tag:view_only() end
                  end,
                  {description = "view tag #"..i, group = "tag"}),
        -- Toggle tag display.
        awful.key({ modkey, "Control" }, "#" .. i + 9,
                  function ()
                      local screen = awful.screen.focused()
                      local tag = screen.tags[i]
                      if tag then awful.tag.viewtoggle(tag) end
                  end,
                  {description = "toggle tag #" .. i, group = "tag"}),
        -- Move client to tag.
        awful.key({ modkey, "Shift" }, "#" .. i + 9,
                  function ()
                      if client.focus then
                          local tag = client.focus.screen.tags[i]
                          if tag then client.focus:move_to_tag(tag) end
                     end
                  end,
                  {description = "move focused client to tag #"..i, group = "tag"}),
        -- Toggle tag on focused client.
        awful.key({ modkey, "Control", "Shift" }, "#" .. i + 9,
                  function ()
                      if client.focus then
                          local tag = client.focus.screen.tags[i]
                          if tag then client.focus:toggle_tag(tag) end
                      end
                  end,
                  {description = "toggle focused client on tag #" .. i, group = "tag"})
    )
end

-- --- GLOBAL MOUSE BINDINGS (for the root window) ---
global_mouse_bindings = gears.table.join(
    awful.button({ }, 4, awful.tag.viewnext),
    awful.button({ }, 5, awful.tag.viewprev)
)

return {
    global_key_bindings = global_key_bindings,
    client_key_bindings = client_key_bindings,
    client_mouse_bindings = client_mouse_bindings,
    global_mouse_bindings = global_mouse_bindings,
}