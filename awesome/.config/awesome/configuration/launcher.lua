-- ── app launcher (Mod4+r) + window switcher (Mod4+w) ─────────────────────────────────────
--   / fire▏
--   ────────────────────────────────────────────────────
--   [█  Zen Browser            web browser             █]   ← selected: the app's own colour
--   [░  kitty                  terminal emulator       ░]
--   …
--
-- Instant: the app list, icon paths and first icon images are prepared in the
-- background after startup, the window has a fixed size (no relayout per keystroke) and it
-- appears at once. Rows are always one line. Each app wears its own colour (app_colors.lua).
-- Ranking by history: the more (and more recently) you launch something,
-- the higher it sits, both with an empty query and among matches.
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local lgi = require("lgi")
local GLib, GdkPixbuf = lgi.GLib, lgi.GdkPixbuf
local Gdk = lgi.require("Gdk", "3.0")
local comp = require("configuration.wibox_components")
local WC = require("configuration.window_colors")
local app_colors = require("configuration.app_colors")
local vars = require("configuration.variables")
local snd = require("configuration.sound")
local C, fg, esc, ic, FONT = comp.colors, comp.fg, comp.esc, comp.ic, comp.font
local H = comp.helpers

local M = {}
local W, ROWS = 42, 8 -- width of the list in cells, result rows
local NAME_W = 22     -- name cells (longer names are cut with …)
local RULE = "#3a4252"
local HISTORY = gears.filesystem.get_cache_dir() .. "launcher_history"
local function now() return GLib.get_monotonic_time() / 1e6 end
local function chars(s)
	local t = {}
	for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do t[#t + 1] = ch end
	return t
end

-- ── icons: GTK follows the icon theme; only keep a bounded cache of small decoded images ──
local icon_cache = {}
local Gtk
local function icon_path(name)
	if not name or name == "" then return nil end
	if icon_cache[name] ~= nil then return icon_cache[name] or nil end
	local path = false
	if name:sub(1, 1) == "/" then path = gears.filesystem.file_readable(name) and name or false
	else
		pcall(function()
			Gtk = Gtk or require("lgi").require("Gtk", "3.0")
			local info = Gtk.IconTheme.get_default():lookup_icon(name, 32, 0)
			path = info and info:get_filename() or false
		end)
	end
	icon_cache[name] = path
	return path or nil
end
local surf_cache, surf_slot, surf_keys = {}, 0, {}
local function icon_surface(name)
	local p = icon_path(name)
	if not p then return nil end
	if surf_cache[p] == nil then
		local ok, pixbuf = pcall(GdkPixbuf.Pixbuf.new_from_file_at_scale, p, 32, 32, true)
		local surface
		if ok and pixbuf then
			surface = Gdk.cairo_surface_create_from_pixbuf(pixbuf, 1, nil)
		end
		surf_slot = surf_slot % 128 + 1
		local replaced = surf_keys[surf_slot]
		if replaced then surf_cache[replaced] = nil end
		surf_keys[surf_slot], surf_cache[p] = p, surface or false
	end
	return surf_cache[p] or nil
end

-- ── desktop entries ──
local apps, apps_stamp, apps_checked = {}, nil, 0
-- the parsed app list (+ resolved icon paths) is cached on disk, so after a restart the
-- launcher is ready at once — no find, no parsing, no GTK — and only re-checked later
local CACHE = gears.filesystem.get_cache_dir() .. "launcher_apps"
local FIELDS = { "id", "name", "generic", "comment", "icon", "cmd", "col", "hay" }
local function save_cache()
	local f = io.open(CACHE, "w")
	if not f then return end
	f:write(apps_stamp or "", "\n")
	for _, e in ipairs(apps) do
		local o = {}
		for k, key in ipairs(FIELDS) do o[k] = tostring(e[key] or ""):gsub("[\t\n]", " ") end
		o[#o + 1] = e.terminal and "1" or "0"
		local p = e.icon and icon_cache[e.icon]
		o[#o + 1] = p or ""
		f:write(table.concat(o, "\t"), "\n")
	end
	f:close()
end
local nice_name -- (defined with RENAME below; the cache loader uses it)
local function load_cache()
	local f = io.open(CACHE)
	if not f then return end
	apps_stamp = f:read("*l")
	for line in f:lines() do
		local v = {}
		for part in (line .. "\t"):gmatch("([^\t]*)\t") do v[#v + 1] = part end
		if #v >= #FIELDS + 2 then
			local e = {}
			for k, key in ipairs(FIELDS) do e[key] = v[k] end
			if e.icon == "" then e.icon = nil end
			e.name = nice_name(e.name) -- (caches written before the renames)
			-- colours are worked out fresh (not trusted from the cache): the same as the app's windows
			e.col = app_colors.by_text((e.id or ""):gsub("%.desktop$", "") .. " " .. (e.name or ""))
			e.terminal = v[#FIELDS + 1] == "1"
			local path = v[#FIELDS + 2]
			if e.icon and path ~= "" then icon_cache[e.icon] = path end
			apps[#apps + 1] = e
		end
	end
	f:close()
end
local function data_dirs()
	local dirs = { (os.getenv("XDG_DATA_HOME") or (os.getenv("HOME") .. "/.local/share")) .. "/applications" }
	for d in ((os.getenv("XDG_DATA_DIRS") or "/usr/local/share:/usr/share") .. ":"):gmatch("([^:]*):") do
		if d ~= "" then dirs[#dirs + 1] = d:gsub("/$", "") .. "/applications" end
	end
	return dirs
end
local function in_list(list, item)
	for x in (list or ""):gmatch("[^;]+") do if x:lower() == item then return true end end
	return false
end
-- shorter, everyday names (the original stays searchable: "google" still finds Chrome)
local RENAME = {
	["Google Chrome"] = "Chrome", ["Zen Browser"] = "Zen", ["GitHub Desktop"] = "GitHub",
	["Visual Studio Code"] = "VS Code", ["Figma Linux"] = "Figma", ["Telegram Desktop"] = "Telegram",
	["Thunar File Manager"] = "Thunar", ["OBS Studio"] = "OBS", ["Tor Browser"] = "Tor",
	["Tor Browser Launcher Settings"] = "Tor Settings", ["Minecraft Launcher"] = "Minecraft",
	["Minecraft Bedrock Launcher"] = "Minecraft Bedrock", ["Prism Launcher"] = "Prism",
	["Hytale Launcher"] = "Hytale", ["Houdini Launcher"] = "Houdini", ["ArtCraft Launcher"] = "ArtCraft",
	["JetBrains Toolbox"] = "Toolbox", ["PyCharm Professional"] = "PyCharm", ["btop++"] = "btop",
	["Htop"] = "htop", ["NVIDIA X Server Settings"] = "NVIDIA Settings",
	["PulseAudio Volume Control"] = "Volume Control", ["Synaptic Package Manager"] = "Synaptic",
	["Advanced Network Configuration"] = "Network Connections", ["Steam Linux Runtime"] = "Steam Runtime",
	["DeSmuME (Gtk)"] = "DeSmuME", ["Qalculate!"] = "Qalculate", ["T3 Code (Beta)"] = "T3 Code",
	["SCP: Secret Laboratory"] = "SCP: SL", ["Pacman for Console"] = "Pacman",
	["Kvantum Manager"] = "Kvantum", ["Start Syncthing"] = "Syncthing", ["Syncthing Web UI"] = "Syncthing UI",
	["USB Image Writer"] = "USB Writer", ["USB Stick Formatter"] = "USB Formatter",
	["Passwords and Keys"] = "Passwords", ["Removable Drives and Media"] = "Removable Media",
	["Main Menu"] = "Menu Editor", ["Login Window"] = "Login Screen",
	["Customize Look and Feel"] = "Look and Feel", ["Firewall Configuration"] = "Firewall",
	["Subnautica Below Zero"] = "Subnautica BZ", ["IBus Preferences"] = "IBus",
	["Qt5 Settings"] = "Qt Settings", ["Virtual Circuit Board"] = "VCB",
	["LibreOffice"] = "LibreOffice", ["LibreOffice Writer"] = "Writer", ["LibreOffice Calc"] = "Calc",
	["LibreOffice Impress"] = "Impress", ["LibreOffice Draw"] = "Draw", ["LibreOffice Base"] = "Base",
	["LibreOffice Math"] = "Math",
}
function nice_name(n) -- (declared above load_cache)
	-- drop version numbers and parenthesised builds: "RustRover 2025.3.1", "LibreOffice 26.8 Calc",
	-- "Steam Linux Runtime 3.0 (sniper)"
	local base = n:gsub("%s+%(%a+%)$", ""):gsub("%s+v?%d+%.[%.%d]*", "") -- (dotted versions only: "Risk of Rain 2" stays):gsub("%s+", " ")
	return RENAME[n] or RENAME[base] or base
end

local function parse(path)
	local f = io.open(path)
	if not f then return nil end
	local e, in_entry = {}, false
	for line in f:lines() do
		local section = line:match("^%[(.-)%]")
		if section then
			in_entry = section == "Desktop Entry"
		elseif in_entry then
			local k, v = line:match("^([%w%-]+)%s*=%s*(.-)%s*$") -- unlocalised keys only
			if k and e[k] == nil then e[k] = v end
		end
	end
	f:close()
	if e.Type ~= "Application" or not e.Exec or not e.Name then return nil end
	if e.NoDisplay == "true" or e.Hidden == "true" then return nil end
	if e.OnlyShowIn and not in_list(e.OnlyShowIn, "awesome") then return nil end
	if in_list(e.NotShowIn, "awesome") then return nil end
	local cmd = e.Exec:gsub("%%[fFuUdDnNickvm]", ""):gsub("%%%%", "%%"):gsub("%s+$", "")
	return {
		name = nice_name(e.Name), generic = e.GenericName or "", comment = e.Comment or "",
		icon = e.Icon, cmd = cmd, terminal = e.Terminal == "true",
		hay = (e.Name .. " " .. (e.GenericName or "") .. " " .. (e.Keywords or "") .. " " .. cmd):lower(),
	}
end
-- after a (re)load: colour each app, then warm the icon cache a few apps at a time so the
-- first open never waits on GTK or SVG decoding
local warm_timer
local function warm_icons()
	if warm_timer and warm_timer.started then warm_timer:stop() end
	local k = 0
	warm_timer = gears.timer({ timeout = 0.03, autostart = true, callback = function()
		for _ = 1, 6 do
			k = k + 1
			local e = apps[k]
			if not e then warm_timer:stop(); save_cache(); return end
			if k <= 32 then icon_surface(e.icon) else icon_path(e.icon) end
		end
	end })
end
local function load_apps(done)
	apps_checked = os.time()
	local dirs = data_dirs()
	local args = { "find", "-L", table.unpack(dirs) }
	for _, arg in ipairs({ "-name", "*.desktop", "-printf", "%H\\t%P\\t%C@\\n" }) do args[#args + 1] = arg end
	awful.spawn.easy_async(args, function(out)
		local newest = 0
		for t in out:gmatch("\t([%d%.]+)\n") do newest = math.max(newest, tonumber(t) or 0) end
		local stamp = #out .. ":" .. newest
		if stamp == apps_stamp then return end -- nothing changed: keep everything as it is
		local seen, list = {}, {}
		for _, d in ipairs(dirs) do -- dir order = priority (your own files win)
			for root, rel in out:gmatch("([^\t\n]+)\t([^\t\n]+)\t[%d%.]+\n") do
				if root == d then
					local id = rel:gsub("/", "-")
					if not seen[id] then
						seen[id] = true
						local e = parse(root .. "/" .. rel)
						if e then
							e.id = id
							local col = app_colors.by_text(id:gsub("%.desktop$", "") .. " " .. e.name)
							e.col = col -- (unknown apps: the default, white, the same as their windows in the bar)
							list[#list + 1] = e
						end
					end
				end
			end
		end
		table.sort(list, function(a, b) return a.name:lower() < b.name:lower() end)
		apps, apps_stamp = list, stamp
		-- new apps may bring new icons: let GTK re-read the icon theme, forget failed lookups
		pcall(function() if Gtk then Gtk.IconTheme.get_default():rescan_if_needed() end end)
		for k, v in pairs(icon_cache) do if v == false then icon_cache[k] = nil end end
		warm_icons()
		if done then done() end
	end)
end

-- ── launch history: launch count with a slow decay for things you stopped using ──
local hist = {}
do
	local f = io.open(HISTORY)
	if f then
		for line in f:lines() do
			local n, t, id = line:match("^(%d+)\t(%d+)\t(.+)$")
			if id then hist[id] = { n = tonumber(n), t = tonumber(t) } end
		end
		f:close()
	end
end
local function save_hist()
	local f = io.open(HISTORY, "w")
	if not f then return end
	for id, h in pairs(hist) do f:write(h.n, "\t", h.t, "\t", id, "\n") end
	f:close()
end
local function usage(id)
	local h = hist[id]
	if not h then return 0 end
	local weeks = (os.time() - h.t) / (7 * 86400)
	return h.n * 0.5 ^ (weeks / 4) -- halves for every 4 weeks unused
end

-- ── matching: quality of the match, then how much you use it ──
local function match(q, e)
	if q == "" then return 0, {} end
	local name = e.name:lower()
	local s, pos = nil, {}
	local i = name:find(q, 1, true)
	if i then
		s = i == 1 and 3 or (name:sub(i - 1, i - 1):match("[%s%-%._]") and 2 or 1.5)
		for k = i, i + #q - 1 do pos[k] = true end
	else
		local k = 1 -- in order, not necessarily together (ffx → FireFoX)
		for c = 1, #name do
			if k <= #q and name:sub(c, c) == q:sub(k, k) then pos[c], k = true, k + 1 end
		end
		if k > #q then s = 1
		elseif e.hay:find(q, 1, true) then s, pos = 0.5, {} -- generic name / keywords / command
		else return nil end
	end
	return s, pos
end

-- ── widgets (built once; the window never changes size) ──
local probe = wibox.widget({ font = FONT, text = string.rep("x", 20), widget = wibox.widget.textbox })
local pw, LH = probe:get_preferred_size(screen.primary)
local CHW = pw / 20
-- the list is just wide enough for the longest name: brackets + icon + NAME_W cells,
-- plus the room the selected row slides into (descriptions fill whatever a short name leaves)
W = math.ceil(NAME_W + 4 + (LH + 12 + 8 + 12 + 4) / CHW)
local function line_tb()
	-- one line, always: fixed height, cut with … if it doesn't fit
	return wibox.widget({ font = FONT, valign = "center", ellipsize = "end", wrap = "char", forced_height = LH,
		widget = wibox.widget.textbox })
end
local prompt = line_tb()
-- a pixel-art Gengar idling to the left of the list (frames: assets/gengar, 2x nearest-neighbour)
local SPRITE_DIR = gears.filesystem.get_configuration_dir() .. "assets/gengar/"
local SPRITE_W, SPRITE_H, SPRITE_GAP, SPRITE_FPS = 222, 189, 6, 10 -- 3x the original pixels
local SPRITE_PX, SPRITE_PY = 10, 8 -- room for him to move around in
local RULE_CELLS = W
local function rule() local t = line_tb(); t:set_markup(fg(RULE, string.rep("─", RULE_CELLS))); return t end
local sprite = wibox.widget({ resize = false, forced_width = SPRITE_W, forced_height = SPRITE_H, widget = wibox.widget.imagebox })
local sprite_m = wibox.container.margin(sprite, SPRITE_PX, SPRITE_PX, SPRITE_PY, SPRITE_PY)
-- Gengar's motion state: springy offset (x, y), lean target, liveliness (speeds his animation up)
local G = { x = 0, vx = 0, y = 0, vy = 0, tx = 0, energy = 0, op = 1, opt = 1 }
local frames, frame_i = {}, 1
local function load_frames()
	if #frames > 0 then return end
	for k = 0, 99 do
		local path = string.format("%sframe-%02d.png", SPRITE_DIR, k)
		if not gears.filesystem.file_readable(path) then break end
		frames[#frames + 1] = gears.surface.load_uncached_silently(path, false) or nil
	end
end
local sprite_timer
sprite_timer = gears.timer({ timeout = 1 / SPRITE_FPS, callback = function()
	if #frames == 0 then return end
	frame_i = frame_i % #frames + 1
	sprite.image = frames[frame_i]
end })

local state = { mode = "apps", q = "", qt = {}, sel = 1, top = 1, results = {}, hover = nil, flash = nil }
local rows = {}
local launch -- forward
for i = 1, ROWS do
	local r = { lb = line_tb(), name = line_tb(), desc = line_tb(), rb = line_tb(), tags = line_tb() }
	r.tags.ellipsize = "none"
	r.lb.ellipsize, r.rb.ellipsize, r.name.ellipsize = "none", "none", "none"
	r.icon = wibox.widget({ resize = true, forced_width = math.floor(LH * 0.95), forced_height = math.floor(LH * 0.95), widget = wibox.widget.imagebox })
	r.box = wibox.widget({
		{
			{
				{ r.lb, { r.icon, valign = "center", widget = wibox.container.place }, r.name, spacing = 6, layout = wibox.layout.fixed.horizontal },
				{ r.desc, left = 6, right = 6, widget = wibox.container.margin },
				{ r.tags, r.rb, spacing = 4, layout = wibox.layout.fixed.horizontal },
				layout = wibox.layout.align.horizontal,
			},
			left = 4, right = 4, top = 1, bottom = 1, widget = wibox.container.margin,
		},
		forced_height = LH + 2,
		widget = wibox.container.background,
	})
	r.marg = r.box.widget
	r.box:connect_signal("mouse::enter", function() state.hover = i; G.tx = 6; M.render(); if M._poke then M._poke("hover") end end)
	r.box:connect_signal("mouse::leave", function()
		if state.hover == i then state.hover = nil; G.tx = 0; M.render(); if M._poke then M._poke("hover") end end
	end)
	r.box:buttons(gears.table.join(
		-- (window mode: button 1 belongs to the swipe below — click picks, a long drag closes)
		awful.button({}, 1, function()
			if state.mode == "windows" then return end
			if state.results[state.top + i - 1] then state.sel = state.top + i - 1; launch() end
		end),
		awful.button({}, 4, function() M.move(-1) end),
		awful.button({}, 5, function() M.move(1) end)
	))
	rows[i] = r
end
local list = wibox.layout.fixed.vertical()
-- window mode: drag a row far left / right to close that window (configuration/swipe.lua)
local swipe = require("configuration.swipe")
local remove_window -- forward (defined with launch)
for i, r in ipairs(rows) do
	r.sw = swipe.row(r.box)
	list:add(r.sw.widget)
	r.sw.attach(r.box, {
		enabled = function() return state.mode == "windows" end,
		width = function() return math.ceil(W * CHW) end,
		click = function()
			if state.mode ~= "windows" then return end -- (launcher mode: the button handles it)
			if state.results[state.top + i - 1] then state.sel = state.top + i - 1; launch() end
		end,
		commit = function() remove_window(state.top + i - 1) end,
	})
end
-- ── matrix rain: a narrow panel left of the list; Gengar floats over it (and out of it) ──
local RAIN_W, CELL_W, CELL_H = 112, 10, 14
local FLOOR_H, FEET_SINK = 30, 18 -- the floor at the bottom of the panel; how far his feet sit into it
local GENGAR_DX = -22             -- his offset from the panel's centre (left, out of the frame)
local rain = wibox.widget.base.make_widget()
local RAIN_GLYPHS = {}
for g in ("ｱｲｳｴｵｶｷｸｹｺｻｼｽｾｿﾀﾁﾂﾃﾄﾅﾆﾇﾈﾊﾋﾌﾍﾎﾏﾐﾑﾒﾓﾔﾕﾖﾗﾘﾙﾚﾛﾜﾝ0123456789<>=+*#%&@$"):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
	RAIN_GLYPHS[#RAIN_GLYPHS + 1] = g
end
local RAIN_CJK = "Noto Sans Mono CJK JP" -- katakana need a CJK face (cairo's toy text has no fallback)
local function glyph() return RAIN_GLYPHS[math.random(#RAIN_GLYPHS)] end
local drops = {}
local function new_drop(d, fresh)
	d.y = fresh and math.random() * 16 - 2 or -math.random() * 8
	d.speed = 5 + math.random() * 9 -- cells per second
	d.len = math.random(5, 14)
	d.g = d.g or {}
	return d
end
for c = 1, math.floor(RAIN_W / CELL_W) do drops[c] = new_drop({}, true) end
local function rgb(hex) local r, g, b = gears.color.parse_color(hex); return r, g, b end
local RAIN_HEAD = { rgb("#f3eaff") }
local RAIN_TAIL = { rgb("#a77bff") }
local RAIN_BG = { rgb("#0b0912") }
function rain:fit(_, _, _) return RAIN_W, 0 end
function rain:draw(_, cr, w, h)
	gears.shape.rounded_rect(cr, w, h, 4)
	cr:set_source_rgb(RAIN_BG[1], RAIN_BG[2], RAIN_BG[3])
	cr:fill_preserve()
	cr:clip()
	local fy = h - FLOOR_H -- floor line
	cr:save()
	cr:rectangle(0, 0, w, fy)
	cr:clip()
	cr:set_font_size(12)
	local rows = math.ceil(h / CELL_H)
	self._rows = rows
	for c, d in ipairs(drops) do
		local head = math.floor(d.y)
		local x = (c - 1) * CELL_W + (w - #drops * CELL_W) / 2
		for k = 0, d.len - 1 do
			local row = head - k
			if row >= 0 and row < rows then
				d.g[row] = d.g[row] or glyph()
				local a = (1 - k / d.len) ^ 1.7
				if k == 0 then cr:set_source_rgba(RAIN_HEAD[1], RAIN_HEAD[2], RAIN_HEAD[3], 0.85)
				else cr:set_source_rgba(RAIN_TAIL[1], RAIN_TAIL[2], RAIN_TAIL[3], 0.55 * a) end
				local g = d.g[row]
				cr:select_font_face(#g > 1 and RAIN_CJK or "JetBrainsMono Nerd Font", 0, 1)
				cr:move_to(x, (row + 1) * CELL_H - 3)
				cr:show_text(g)
			end
		end
	end
	-- ── aura: a slow purple glow behind his body ──
	local cx0 = w / 2 + GENGAR_DX + G.x
	self._cx, self._fy = cx0, fy
	local pulse = 0.5 + 0.5 * math.sin(now() * 2.1)
	local ay = fy - 62 + G.y
	local aura = require("lgi").cairo.Pattern.create_radial(cx0, ay, 4, cx0, ay, 78)
	aura:add_color_stop_rgba(0, 0.62, 0.38, 1.0, 0.28 + 0.14 * pulse)
	aura:add_color_stop_rgba(0.55, 0.45, 0.22, 0.85, 0.10 + 0.06 * pulse)
	aura:add_color_stop_rgba(1, 0.30, 0.10, 0.60, 0)
	cr:rectangle(0, 0, w, fy)
	cr:set_source(aura)
	cr:fill()
	cr:restore()
	-- ── the floor: a dark slab with a glowing edge and a perspective grid ──
	local cx = w / 2 + GENGAR_DX + G.x
	local pat = require("lgi").cairo.Pattern.create_linear(0, fy, 0, h)
	pat:add_color_stop_rgba(0, 0.16, 0.10, 0.28, 1)
	pat:add_color_stop_rgba(1, 0.03, 0.02, 0.06, 1)
	cr:rectangle(0, fy, w, h - fy)
	cr:set_source(pat)
	cr:fill()
	cr:set_line_width(1)
	cr:set_source_rgba(RAIN_TAIL[1], RAIN_TAIL[2], RAIN_TAIL[3], 0.28)
	for k = 1, 4 do -- receding horizontal lines, closer together near the edge
		local y = fy + FLOOR_H * (k / 4.6) ^ 1.6
		cr:move_to(0, math.floor(y) + 0.5); cr:line_to(w, math.floor(y) + 0.5)
	end
	local vx, vy = w / 2, fy - 50 -- vanishing point above the floor
	for k = -6, 6 do
		local bx = w / 2 + k * 22
		local t0 = (fy - vy) / (h - vy)
		cr:move_to(vx + (bx - vx) * t0, fy); cr:line_to(bx, h)
	end
	cr:stroke()
	cr:set_source_rgba(RAIN_HEAD[1], RAIN_HEAD[2], RAIN_HEAD[3], 0.55) -- the bright edge
	cr:move_to(0, fy + 0.5); cr:line_to(w, fy + 0.5)
	cr:stroke()
	-- his shadow: shrinks and fades as he bobs up off the floor
	local lift = math.max(0, -G.y)
	local sw = math.max(20, 62 - lift * 2.2)
	cr:save()
	cr:translate(cx, fy + FEET_SINK - 1)
	cr:scale(sw, 5)
	cr:arc(0, 0, 1, 0, 2 * math.pi)
	cr:restore()
	cr:set_source_rgba(0, 0, 0, math.max(0.15, 0.6 - lift * 0.03) * G.op)
	cr:fill()
end
local rain_timer, rain_last
local function rain_step(stage, dt)
	local rows = stage._rows or 16
	for _, d in ipairs(drops) do
		d.y = d.y + d.speed * dt * (1 + 1.2 * G.energy) -- pours faster when the list is busy
		if d.y - d.len > rows then new_drop(d) end
		if math.random() < 0.08 then d.g[math.random(0, rows)] = glyph() end -- glyphs flicker
	end
	stage:emit_signal("widget::redraw_needed")
end
rain_timer = gears.timer({ timeout = 1 / 30, callback = function()
	local t = now()
	local dt = math.min(0.1, t - (rain_last or t))
	rain_last = t
	rain_step(rain, dt)
end })

-- the title line: [▓] icon name ──────── mode (runr for apps, windows for the switcher)
local title = line_tb()
local function set_title(mode)
	local col = C.accent
	local edge = comp.helpers.lerp_hex(col, "#000000", 0.4)
	local name, icon, right = "runr", "\u{f135}", "apps"
	if mode == "windows" then name, icon, right = "windows", "\u{f2d2}", "switch" end
	local left = ic(icon, col) .. "  " .. fg(C.bright, "<b>" .. name .. "</b>") .. " "
	local used = 2 + 2 + #name + 1 + 1 + #right
	title:set_markup(left .. fg(RULE, string.rep("─", math.max(2, RULE_CELLS - used - 4))) .. " " .. fg(C.muted, right))
end
set_title("apps")
M.set_title = set_title
local body = wibox.widget({
	rain,
	{ prompt, rule(), list, layout = wibox.layout.fixed.vertical },
	spacing = 10, layout = wibox.layout.fixed.horizontal,
})
local BOX_W = math.ceil(W * CHW) + RAIN_W + 10
local box = wibox({
	type = "dialog", ontop = true, visible = false, bg = C.bg, width = BOX_W + 28, height = 10,
	shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 6) end, -- same as every hover window
})
box:setup({ body, left = 14, right = 14, top = 10, bottom = 10, widget = wibox.container.margin })
do -- fixed height: prompt + rule + ROWS rows
	local _, h = wibox.widget.base.fit_widget(wibox.widget.base.no_parent_I_know_what_I_am_doing,
		{ dpi = screen.primary.dpi }, body, BOX_W, 4000)
	box.height = math.ceil(h) + 20
end
M.icon_surface = icon_surface -- (the clipboard window shows the source app's icon)
function M.window_size()
	return box.width, box.height
end
function M.window_position(s)
	return s.geometry.x + math.floor((s.geometry.width - box.width) / 2),
		s.geometry.y + math.floor(s.geometry.height * 0.42)
end
-- a faint backdrop (needs a compositor for the transparency): click outside to close
local backdrop = wibox({ type = "dock", ontop = true, visible = false, bg = "#00000055" })
backdrop:buttons(gears.table.join(
	awful.button({}, 1, function() M.close() end),
	awful.button({}, 3, function() M.close() end),
	awful.button({}, 4, function() M.move(-1) end), -- scrolling anywhere moves the list
	awful.button({}, 5, function() M.move(1) end)))
-- Gengar lives in his own transparent, click-through window above the launcher, so his
-- silhouette can spill past its edges (picom: no shadow for _KONO_GHOST windows)
awesome.register_xproperty("_KONO_GHOST", "boolean")
local function mascot_window(widget)
	local window = wibox({ type = "utility", ontop = true, visible = false, bg = "#00000000",
		width = SPRITE_W + 2 * SPRITE_PX, height = SPRITE_H + 2 * SPRITE_PY, input_passthrough = true })
	window:set_xproperty("_KONO_GHOST", true)
	window:set_widget(widget)
	return window
end
local function place_mascot(window, popup)
	window.screen = popup.screen
	window.x = popup.x + 14 + math.floor(RAIN_W / 2 - window.width / 2) + GENGAR_DX
	window.y = popup.y + popup.height - 10 - FLOOR_H + FEET_SINK - SPRITE_PY - SPRITE_H
	window.visible = awesome.composite_manager_running
end
local ghost = mascot_window(wibox.layout.fixed.vertical(sprite_m))

function M.clipboard_mascot()
	local stage = wibox.widget.base.make_widget()
	stage.fit, stage.draw = rain.fit, rain.draw
	local face = wibox.widget { resize = false, forced_width = SPRITE_W, forced_height = SPRITE_H, widget = wibox.widget.imagebox }
	local window = mascot_window(wibox.container.margin(face, SPRITE_PX, SPRITE_PX, SPRITE_PY, SPRITE_PY))
	local frame, last, tick = 1, 0, 0
	local popup
	local function sync()
		if popup then window.opacity = popup.opacity end
	end
	local timer = gears.timer({ timeout = 1 / 30, callback = function()
		local t = now()
		local dt = math.min(0.1, t - last)
		last, tick = t, tick + dt
		if tick >= 1 / SPRITE_FPS and #frames > 0 then
			frame, tick = frame % #frames + 1, tick % (1 / SPRITE_FPS)
			face.image = frames[frame]
		end
		rain_step(stage, dt)
	end })
	return stage, function(host)
		load_frames()
		popup, last = host, now()
		face.image = frames[frame]
		sync()
		popup:connect_signal("property::opacity", sync)
		place_mascot(window, popup)
		timer:again()
	end, function()
		if timer.started then timer:stop() end
		if popup then popup:disconnect_signal("property::opacity", sync); popup = nil end
		window.visible = false
	end
end

-- ── render ──
-- per-app tones: dim rest (bright name), hover, focus — computed once per app
local function pals(e)
	if e._pals then return e._pals end
	local P = WC.palette(e.col or C.accent)
	local d = function(c, k) return H.lerp_hex(c, "#000000", k) end
	-- launcher rows at rest sit dimmer than unfocused window chips; the name stays bright
	local rest = { fill = d(P.rest.fill, 0.5), shade = d(P.rest.shade, 0.45), edge = d(P.rest.edge, 0.4),
		text = H.lerp_hex(P.hover.edge, P.hover.text, 0.35), sub = d(P.rest.sub, 0.4) }
	if e.client and e.mini then rest = P.mini end -- minimised windows: no hue at rest
	e._pals = { r = rest, h = P.hover, f = P.focus }
	return e._pals
end
local function mixp(a, b, t)
	if t <= 0 then return a elseif t >= 1 then return b end
	local o = {}
	for k, v in pairs(a) do o[k] = H.lerp_hex(v, b[k], t) end
	return o
end
local function ease(t) return t * t * (3 - 2 * t) end
local function out_back(t) -- ease-out with a small overshoot (a little "pop")
	local c = 1.9
	t = t - 1
	return 1 + (c + 1) * t * t * t + c * t * t
end
local function clamp01(x) return x < 0 and 0 or (x > 1 and 1 or x) end

-- ── timings ──
local SEL_IN, SEL_OUT, HOV_DUR = 0.16, 0.34, 0.12 -- deselect fades slower: a short trail
local DECODE, SHIMMER_EVERY, SHIMMER_DUR = 0.22, 6, 1.2 -- (quiet: a short decode, a rare faint sweep) -- a slow, gentle shine
local SLIDE_SEL, SLIDE_HOV = 12, 5 -- px the selected / hovered row moves right
local GLITCH = { "!", "<", ">", "/", "\\", "=", "+", "*", "^", "?", "#", "%", "&", "~", "░", "▒", "▓" }

-- name markup with effects:
--   decode  (0..1): letters resolve left→right out of scrambled ASCII (just selected)
--   band    (0..1): a bright light band sweeps across the name (selected, every couple of seconds)
local function lit(name, pos, base, hi, decode, band, band_col, glitch_col)
	if not decode and not band and (not pos or next(pos) == nil) then return fg(base, esc(name)) end
	local out, k = {}, 0
	local cs = chars(name)
	local bp = band and (band * (#cs + 8) - 4)
	local front = decode and decode * (#cs + 4)
	for i, ch in ipairs(cs) do
		k = k + #ch
		local m = pos and pos[k - #ch + 1]
		local col = m and hi or base
		local glyph = ch
		if front and i > front and i <= front + 3 and ch ~= " " then -- only a few letters scramble, dimly
			glyph, col = GLITCH[math.random(#GLITCH)], H.lerp_hex(col, glitch_col, 0.6)
		elseif front and i > front then col = H.lerp_hex(col, glitch_col, 0.55)
		elseif bp then -- the sweep: narrow and faint
			local dist = math.abs(i - bp)
			if dist < 2.5 then col = H.lerp_hex(col, band_col, (1 - dist / 2.5) * 0.16) end
		end
		out[#out + 1] = m and ("<b>" .. fg(col, esc(glyph)) .. "</b>") or fg(col, esc(glyph))
	end
	return table.concat(out)
end

local cursor_on = true
local TERM_NAME = vars.terminal:match("[^/%s]+$") or "shell"
local anim_timer, last_t, wake
local function kick()
	if anim_timer.started then return end
	last_t = now()
	anim_timer:start()
end

-- list entrance: rows cascade in (on open: bigger; on each keystroke: a quick ripple)
local function cascade(big)
	state.casc = { t0 = now(), stagger = big and 0.035 or 0.016, dur = big and 0.22 or 0.12, dx = big and 26 or 10 }
end

local function casc_dx(c) return c and c.dx or 0 end
local CU_POP = "#ffd36b" -- freshly typed letters flash warm, then settle
local function prompt_markup(t)
	-- typed letters pop in bright and settle to white; the caret is a blinking block
	if state.mode == "windows" then
		local n = #state.results
		return ic("\u{f2d2}", C.accent) .. "  " .. fg(C.bright, "<b>windows</b>") .. fg(C.muted, " (" .. n .. ")"), false
	end
	local caret = cursor_on and fg(C.accent, "█") or " "
	if state.q == "" then -- the caret sits on the placeholder's "s" (a blinking block with the letter in it)
		local s1 = cursor_on and "<span background='" .. C.accent .. "' foreground='" .. C.bg .. "'>s</span>" or fg(C.faint, "s")
		return ic("\u{f135}", C.accent) .. "  " .. s1 .. fg(C.faint, "earch apps…"), false
	end
	local out, live = {}, false
	for i, ch in ipairs(chars(state.q)) do
		local age = t - (state.qt[i] or 0)
		local col = C.bright
		if age < 0.35 then
			live = true
			col = age < 0 and C.bg or H.lerp_hex(CU_POP, C.bright, ease(clamp01(age / 0.35)))
		end
		out[#out + 1] = fg(col, "<b>" .. esc(ch) .. "</b>")
	end
	return ic("\u{f135}", C.accent) .. "  " .. table.concat(out) .. caret, live
end

function M.render()
	local t = now()
	local n = #state.results
	local pm, live = prompt_markup(t)
	prompt:set_markup(pm)
	local moving = live
	local casc = state.casc
	local closing = state.closing
	for i, r in ipairs(rows) do
		local idx = state.top + i - 1
		local e = state.results[idx]
		-- entrance (cascade) and exit (launch) progress for this row
		local enter = 1
		if casc then
			enter = clamp01((t - casc.t0 - (i - 1) * casc.stagger) / casc.dur)
			if enter < 1 then moving = true end
		end
		local leave = 0
		if closing then
			local dist = math.abs(idx - state.sel)
			leave = dist == 0 and 0 or clamp01((t - closing - (dist - 1) * 0.02) / 0.12)
			moving = true
		end
		if not e then
			-- empty slot keeps its height, so the window never resizes
			r.app = nil
			if r.fill then r.fill, r.box.bg = nil, nil end
			if r.icon.image then r.icon.image = nil end
			r.lb:set_markup(""); r.rb:set_markup(""); r.desc:set_markup("")
			r.tags:set_markup("")
			r.name:set_markup(i == 1 and n == 0 and fg(C.muted, state.mode == "windows" and "· no windows open ·" or "· no apps match ·") or "")
			r.box.opacity = 1
			if r.marg.left ~= 4 then r.marg.left = 4 end
		else
			local selected = idx == state.sel
			local hovered = state.hover == i and not selected
			local st, ht = selected and 1 or 0, hovered and 1 or 0
			local mouse_on = state.hover == i
			if mouse_on and r.mouse ~= e then r.hovt = t end -- (re)start the description typing
			r.mouse = mouse_on and e or nil
			if r.app ~= e then
				r.app, r.sv, r.hv = e, 0, 0 -- a different app in this slot: animate it up from rest
				r.selt = selected and t or nil
			elseif st == 1 and r.st == 0 then
				r.selt = t -- newly selected: decode + shimmer
			end
			if st == 0 then r.selt = nil end
			r.st, r.ht = st, ht
			if r.sv ~= st or r.hv ~= ht then moving = true end
			local T = pals(e)
			local sv, hv = ease(r.sv), ease(r.hv)
			local p = mixp(mixp(T.r, T.h, hv), T.f, sv)
			-- launch: the chosen row pulses white
			local fl = selected and state.flash and (t - state.flash)
			local pulse = fl and fl < 0.3 and math.sin(clamp01(fl / 0.3) * math.pi) or 0
			if pulse > 0 then moving = true end
			local fill = pulse > 0 and H.lerp_hex(p.fill, "#ffffff", 0.55 * pulse) or p.fill
			if r.fill ~= fill then r.fill, r.box.bg = fill, fill end
			-- shading steps ░ ▒ ▓ █ as the row lights up; the selected row's blocks point inward
			local lvl = sv + hv * 0.45 * (1 - sv)
			local sh = lvl < 0.2 and "░" or lvl < 0.5 and "▒" or lvl < 0.85 and "▓" or "█"
			local arrow_l, arrow_r = sh, sh -- (block shades all the way, like the clipboard window)
			r.lb:set_markup(fg(p.edge, "<b>[</b>") .. fg(p.shade, arrow_l))
			r.rb:set_markup(fg(p.shade, arrow_r) .. fg(p.edge, "<b>]</b>"))
			-- name effects
			if not e.display_name then
				local cs = chars(e.name)
				e.display_name = #cs > NAME_W and table.concat(cs, "", 1, NAME_W - 1) .. "…" or e.name
			end
			local hi = H.lerp_hex(C.bright, p.text, sv)
			local decode, band
			if r.selt then -- (selected: a short, quiet decode, then now and then a faint sweep)
				local a = t - r.selt
				if a < DECODE then decode = a / DECODE; moving = true
				else
					local ph = (a - DECODE) % SHIMMER_EVERY
					if a - DECODE < SHIMMER_DUR or ph < SHIMMER_DUR then
						band = ((a - DECODE) < SHIMMER_DUR and (a - DECODE) or ph) / SHIMMER_DUR
						moving = true
					elseif wake then
						wake.timeout = SHIMMER_EVERY - ph + 0.01 -- sleep until the next sweep
						wake:again()
					end
				end
			end
			r.name:set_markup("<b>" .. lit(e.display_name, e._pos, p.text, hi, decode, band, "#ffffff", T.f.shade) .. "</b>")
			local d = e.client and "" or (e.run and ("run in " .. TERM_NAME .. "'s shell") or (e.generic ~= "" and e.generic or e.comment))
			if e.client then
				-- window mode: the title is always shown, and the tags + workspace sit on the right
				r.desc:set_markup(fg(p.sub, esc(e.title)))
				r.tags:set_markup(fg(p.sub, e.tagtxt .. (e.tagtxt ~= "" and "  " or ""))
					.. fg((e.here and not e.mini) and p.text or p.sub, "<b>" .. esc(e.ws) .. "</b>"))
			-- the description only shows on the row under the mouse, typed out
			elseif mouse_on then
				local dc = chars(d:lower())
				local rv = clamp01((t - (r.hovt or t)) / 0.22)
				local shown = table.concat(dc, "", 1, math.floor(rv * #dc + 0.5))
				r.desc:set_markup(fg(H.lerp_hex(p.sub, p.text, 0.25), esc(shown)) .. (rv < 1 and fg(p.edge, "▌") or ""))
				if rv < 1 then moving = true end
			else
				r.desc:set_markup("")
			end
			if e.client then
				if r.icon.image ~= e.icon_s then r.icon.image = e.icon_s end
				r.icon.opacity = (e.mini and 0.25 or 0.55) + 0.3 * hv + (e.mini and 0.75 or 0.45) * sv
			else
				r.tags:set_markup("")
				local image = e.run and icon_surface("utilities-terminal") or icon_surface(e.icon)
				if r.icon.image ~= image then r.icon.image = image end
				r.icon.opacity = 0.55 + 0.3 * hv + 0.45 * sv
			end
			-- motion: slide in on entrance (with a little overshoot), nudge right when selected/hovered
			local en = out_back(enter)
			local left = math.max(0, math.floor(4 + (1 - en) * casc_dx(casc) + SLIDE_SEL * sv + SLIDE_HOV * hv * (1 - sv) + 0.5))
			if r.marg.left ~= left then r.marg.left = left end
			r.box.opacity = clamp01(enter * 1.4) * (1 - leave) * (1 - 0.35 * (r.sw.p or 0))
		end
	end
	if not moving and casc then state.casc = nil end
	if moving then kick() end
	return moving
end

-- ── Gengar reacts to the list ──
--   move / scroll  → bobs in that direction, animates faster
--   typing         → a little jitter
--   hover a row    → leans toward the list
--   no matches     → fades to a ghostly dim
--   launch         → hops up and flashes
local function poke(kind, d)
	if kind == "move" then
		G.vy = G.vy + (d > 0 and 1 or -1) * math.min(3, math.abs(d)) * 70
		G.energy = math.min(2, G.energy + 0.45)
	elseif kind == "type" then
		G.vx = G.vx + (math.random() < 0.5 and -1 or 1) * 90
		G.vy = G.vy - 40
		G.energy = math.min(2, G.energy + 0.3)
	elseif kind == "launch" then
		G.vy, G.energy, G.flash = -420, 2, now()
	end
	kick()
end
M._poke = poke
local function gengar_step(dt)
	dt = math.min(dt, 0.05)
	local K, D = 210, 13 -- a bouncy spring
	G.vx = G.vx + (-K * (G.x - G.tx) - D * G.vx) * dt
	G.vy = G.vy + (-K * G.y - D * G.vy) * dt
	G.x, G.y = G.x + G.vx * dt, G.y + G.vy * dt
	G.energy = math.max(0, G.energy - dt * 0.9)
	local only_run = #state.results <= 1 and (state.results[1] == nil or state.results[1].run)
	G.opt = (state.q ~= "" and only_run) and 0.35 or 1
	G.op = G.op + (G.opt - G.op) * math.min(1, dt * 10)
	local x = math.max(-SPRITE_PX, math.min(SPRITE_PX, math.floor(G.x + 0.5)))
	local y = math.max(-SPRITE_PY, math.min(2, math.floor(G.y + 0.5))) -- (the floor stops him sinking)
	if sprite_m.left ~= SPRITE_PX + x then sprite_m.left, sprite_m.right = SPRITE_PX + x, SPRITE_PX - x end
	if sprite_m.top ~= SPRITE_PY + y then sprite_m.top, sprite_m.bottom = SPRITE_PY + y, SPRITE_PY - y end
	local fl = G.flash and (now() - G.flash) / 0.3
	sprite.opacity = G.op * ((fl and fl < 1) and (0.55 + 0.45 * math.abs(math.cos(fl * math.pi * 2))) or 1)
	return math.abs(G.x - G.tx) > 0.3 or math.abs(G.vx) > 2 or math.abs(G.y) > 0.3 or math.abs(G.vy) > 2
		or math.abs(G.op - G.opt) > 0.01 or (fl and fl < 1)
end

-- one animation clock for the list; runs only while something is moving
anim_timer = gears.timer({ timeout = 1 / 60, callback = function()
	local t = now()
	local dt = t - (last_t or t)
	last_t = t
	for _, r in ipairs(rows) do
		if r.sv and r.sv ~= r.st then
			r.sv = r.sv < r.st and math.min(r.st, r.sv + dt / SEL_IN) or math.max(r.st, r.sv - dt / SEL_OUT)
		end
		if r.hv and r.hv ~= r.ht then
			local s = dt / HOV_DUR
			r.hv = r.hv < r.ht and math.min(r.ht, r.hv + s) or math.max(r.ht, r.hv - s)
		end
	end
	local g = gengar_step(dt)
	local busy = M.render() or g
	if not busy then anim_timer:stop() end
end })
wake = gears.timer({ timeout = 1, single_shot = true, callback = function() if box.visible then kick() end end })

-- ── search / move / launch ──
local function window_list()
	-- every window on every workspace (minimised ones too), grouped by workspace like the
	-- workspace panel; the selection starts on the window you're in
	local list = {}
	for _, c in ipairs(client.get()) do
		if c.valid and not c.skip_taskbar and c.first_tag then list[#list + 1] = c end
	end
	table.sort(list, function(a, b)
		local ia, ib = a.first_tag.index, b.first_tag.index
		if ia ~= ib then return ia < ib end
		return (a.window or 0) < (b.window or 0)
	end)
	local res, sel = {}, 1
	for i, c in ipairs(list) do
		local name = (c.class or "?"):lower()
		if #name > 12 then name = name:sub(1, 11) .. "…" end
		local tl = {}
		if c.minimized then tl[#tl + 1] = "min" end
		if c.floating then tl[#tl + 1] = "flt" end
		if c.maximized then tl[#tl + 1] = "max" end
		if c.sticky then tl[#tl + 1] = "pin" end
		res[i] = { client = c, name = name, title = c.name or "", _pos = {}, col = app_colors(c),
			mini = c.minimized, here = c.first_tag.selected, ws = c.first_tag.name or "?",
			tagtxt = table.concat(tl, "·"), icon_s = c.icon and gears.surface(c.icon) or nil }
		if c == client.focus then sel = i end
	end
	state.results, state.sel = res, sel
	state.top = math.max(1, math.min(sel - math.floor(ROWS / 2), #res - ROWS + 1))
end
local function search()
	if state.mode == "windows" then return window_list() end
	local q = state.q:lower()
	local res = {}
	for _, e in ipairs(apps) do
		local s, pos = match(q, e)
		if s then e._q, e._pos, e._use = s, pos, usage(e.id); res[#res + 1] = e end
	end
	table.sort(res, function(a, b)
		-- what you use most comes first; match quality breaks ties
		-- (a strong prefix match still beats a barely-used fuzzy one)
		local sa = a._use + a._q * 1.5
		local sb = b._use + b._q * 1.5
		if sa ~= sb then return sa > sb end
		return a.name:lower() < b.name:lower()
	end)
	if state.q ~= "" then -- always offer to run what was typed, last
		res[#res + 1] = { name = state.q, run = true, cmd = state.q, generic = "", comment = "", _pos = {}, col = C.accent }
	end
	state.results, state.sel, state.top = res, 1, 1
end
function M.move(d)
	local n = #state.results
	if n == 0 then return end
	state.sel = math.max(1, math.min(n, state.sel + d))
	if state.sel < state.top then state.top = state.sel end
	if state.sel > state.top + ROWS - 1 then state.top = state.sel - ROWS + 1 end
	poke("move", d)
	snd.play("tick", 0.03)
	M.render()
end
-- close a window from the switcher: it's killed and leaves the list right away
function remove_window(idx)
	local e = state.results[idx]
	if not (e and e.client) then return end
	require("configuration.closer").close(e.client)
	table.remove(state.results, idx)
	local n = #state.results
	state.sel = math.max(1, math.min(state.sel, n))
	state.top = math.max(1, math.min(state.top, n - ROWS + 1))
	for _, r in ipairs(rows) do r.app = nil end -- re-render the shifted rows from rest
	M.render()
end
launch = function()
	local e = state.results[state.sel]
	if not e then return end
	state.flash, state.closing = now(), now() + 0.06
	poke("launch")
	snd.play(e.client and "switch" or "launch")
	M.render()
	if e.client then
		local c = e.client
		if c.valid then
			local tg = c.first_tag
			if tg and not tg.selected then tg:view_only() end
			if c.minimized then c.minimized = false end
			client.focus = c
			c:raise()
		end
	elseif e.run then
		awful.spawn.with_shell(e.cmd)
	else
		awful.spawn.with_shell(e.terminal and (vars.terminal .. " -e " .. e.cmd) or e.cmd)
		local h = hist[e.id] or { n = 0, t = 0 }
		h.n, h.t = math.floor(usage(e.id) + 1.5), os.time() -- decayed count + this launch
		hist[e.id] = h
		save_hist()
	end
	gears.timer.start_new(0.3, function() M.close(); return false end) -- let the pulse + fall-away play
end

-- ── open / close: instant, no fades ──
local grabber, blink
function M.close()
	require("configuration.tools").release("runr")
	if box.visible and not state.closing then snd.play(state.mode ~= "apps" and "close" or "launcher_close") end
	if grabber then awful.keygrabber.stop(grabber); grabber = nil end
	if blink and blink.started then blink:stop() end
	backdrop.visible, box.visible = false, false
	state.closing, state.casc = nil, nil
	for _, timer in ipairs({ anim_timer, wake, sprite_timer, rain_timer }) do
		if timer.started then timer:stop() end
	end
	ghost.visible = false
end
function M.open(mode)
	if box.visible then return end
	require("configuration.tools").claim("runr", function() M.close() end)
	state.mode = mode or "apps"
	set_title(state.mode)
	snd.play(state.mode ~= "apps" and "open" or "launcher_open")
	state.sel, state.top = 1, 1
	state.q, state.qt, state.hover, state.flash, state.closing = "", {}, nil, nil, nil
	for _, r in ipairs(rows) do r.app, r.mouse = nil, nil end -- fresh start: every row animates in
	G.x, G.vx, G.y, G.vy, G.tx, G.energy, G.op, G.flash = 0, 0, 0, 0, 0, 0, 1, nil
	G.vy = -160 -- he pops up as the launcher opens
	search()
	cascade(true)
	M.render()
	local s = awful.screen.focused()
	-- full-screen shield under the launcher: the mouse can't reach other apps either
	-- (a click on it closes the launcher; dimmed with a compositor, plain dark without)
	backdrop.bg = awesome.composite_manager_running and "#00000055" or "#000000"
	backdrop.screen, backdrop.x, backdrop.y = s, s.geometry.x, s.geometry.y
	backdrop.width, backdrop.height = s.geometry.width, s.geometry.height
	backdrop.visible = true
	box.screen = s
	box.x, box.y = M.window_position(s)
	box.visible = true
	load_frames()
	if #frames > 0 then sprite.image = frames[frame_i]; sprite_timer:again() end
	place_mascot(ghost, box)
	rain_last = nil
	rain_timer:again()
	-- re-check the desktop files now and then (in the background; applies only if they changed)
	if state.mode == "apps" and os.time() - apps_checked > 5 then
		load_apps(function() if box.visible then search(); M.render() end end)
	end
	cursor_on = true
	blink = blink or gears.timer({ timeout = 0.53, callback = function() cursor_on = not cursor_on; M.render() end })
	blink:again()
	grabber = awful.keygrabber.run(function(mods, key, event)
		if require("configuration.passkeys")(mods, key, event) then return end
		if event ~= "press" or state.closing then return end
		local ctrl, super = false, false
		for _, m in ipairs(mods) do
			if m == "Control" then ctrl = true elseif m == "Mod4" then super = true end
		end
		-- the launcher owns the keyboard while open: global shortcuts don't fire and nothing
		-- reaches other windows. Mod4+r closes it again; other Mod4 combos are swallowed.
		if super then
			if key == (state.mode == "windows" and "w" or "r") then M.close() end
			return
		end
		if state.mode == "windows" then
			-- window switcher: w / s move, d picks (arrows, j/k and Enter work too)
			if key == "Escape" or key == "q" then M.close()
			elseif key == "w" or key == "k" or key == "Up" then M.move(-1)
			elseif key == "s" or key == "j" or key == "Down" then M.move(1)
			elseif key == "d" or key == "Return" or key == "KP_Enter" then launch()
			elseif key == "a" then
				-- A: close the selected window (the same slide-out as a long drag)
				local idx = state.sel
				local r = rows[idx - state.top + 1]
				if r and state.results[idx] and not r.sw.flying then
					r.sw.flying = true
					snd.play("kill")
					r.sw.fly(-1, math.ceil(W * CHW), function() r.sw.flying = false; remove_window(idx) end)
				end
			end
			return
		end
		cursor_on = true
		if key == "Escape" then M.close(); return end
		if key == "Return" or key == "KP_Enter" then launch(); return end
		if key == "Up" or (ctrl and (key == "k" or key == "p")) or key == "ISO_Left_Tab" then M.move(-1); return end
		if key == "Down" or (ctrl and (key == "j" or key == "n")) then M.move(1); return end
		if key == "Page_Up" then M.move(-ROWS); return end
		if key == "Page_Down" then M.move(ROWS); return end
		if key == "Home" then M.move(-#state.results); return end
		if key == "End" then M.move(#state.results); return end
		if key == "Tab" then -- complete to the selected app's name
			local e = state.results[state.sel]
			if e and not e.run then
				state.q, state.qt = e.name, {}
				for k = 1, #chars(e.name) do state.qt[k] = now() + k * 0.018 end -- letters pop in one by one
				search(); cascade(false)
			end
			M.render(); return
		end
		if key == "BackSpace" then
			if ctrl then state.q = state.q:gsub("%s*[^%s]*$", "")
			else state.q = state.q:sub(1, (utf8.offset(state.q, -1) or 1) - 1) end
		elseif ctrl and key == "u" then state.q = ""
		elseif ctrl and key == "w" then state.q = state.q:gsub("%s*[^%s]*$", "")
		elseif key == "space" then state.q = state.q .. " "
		elseif not ctrl and utf8.len(key) == 1 then state.q = state.q .. key
		else return end
		-- ages of the typed letters (new ones pop), then a quick ripple through the list
		local nq = #chars(state.q)
		for k = #state.qt + 1, nq do state.qt[k] = now() end
		for k = nq + 1, #state.qt do state.qt[k] = nil end
		search()
		cascade(false)
		poke("type")
		M.render()
	end)
end
function M.toggle(mode)
	if box.visible then
		local same = (mode or "apps") == state.mode
		M.close()
		if not same then M.open(mode) end
	else
		M.open(mode)
	end
end

-- startup: the cached list is ready immediately; icon images decode in the background right
-- away; the desktop files are re-checked a little later (applied only if something changed)
load_cache()
warm_icons()
gears.timer.start_new(1, function() load_frames(); return false end) -- sprite frames, ready before first open
gears.timer.start_new(4, function() load_apps(); return false end)
-- keep watching for installs / removals: a quick background check every 10s (one `find`;
-- the list is only re-read when something changed), so new apps are there before you open it
gears.timer({ timeout = 10, autostart = true, callback = function()
	if not box.visible then load_apps() end
end })

return M
