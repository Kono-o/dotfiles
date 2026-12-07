-- ── a colour per kind of app, used by the window chips (bar + workspace card) ──
-- Matched on the window's class (case-insensitive substring). Anything unknown is white.
local comp = require("configuration.wibox_components")
local C = comp.colors

local KINDS = {
	{ col = C.peach,    names = { "firefox", "chrom", "brave", "zen", "vivaldi", "opera", "librewolf", "qutebrowser", "epiphany" } }, -- browsers
	{ col = C.green,    names = { "kitty", "alacritty", "wezterm", "xterm", "terminal", "konsole", "terminator", "tilix", "foot", "urxvt", "st-256color" } }, -- terminals
	{ col = "#5b9cf0",  names = { "nemo", "thunar", "nautilus", "dolphin", "pcmanfm", "caja", "files", "ranger", "yazi" } }, -- file managers
	{ col = "#6aa8f5",  names = { "code", "vscodium", "codium", "sublime", "jetbrains", "idea", "pycharm", "zed", "neovide", "gedit", "xed", "kate" } }, -- editors / IDEs
	{ col = C.lavender, names = { "discord", "vesktop", "telegram", "slack", "element", "signal", "teams", "whatsapp" } }, -- chat
	{ col = C.pink,     names = { "spotify", "mpv", "vlc", "celluloid", "rhythmbox", "obs", "totem" } }, -- media
	{ col = C.cyan,     names = { "steam", "lutris", "heroic", "minecraft", "prismlauncher" } }, -- games
	{ col = C.red,      names = { "gimp", "inkscape", "krita", "blender", "figma" } }, -- creative
}
local DEFAULT = "#f2f5fb" -- white

-- specific apps in their own brand colour (checked before the kinds above).
-- Add more as { "part of the window class", "#rrggbb" }; see each window's class with
--   xprop WM_CLASS   (then click the window)
local APPS = {
	{ "claude",        "#d97757" }, -- Claude
	{ "firefox",       "#ff7139" },
	{ "librewolf",     "#00acff" },
	{ "chromium",      "#4c8bf5" },
	{ "google-chrome", "#4285f4" },
	{ "brave",         "#fb542b" },
	{ "vivaldi",       "#ef3939" },
	{ "zen",           "#f2f5fb" }, -- white
	{ "discord",       "#5865f2" },
	{ "vesktop",       "#5865f2" },
	{ "telegram",      "#2aabee" },
	{ "slack",         "#e01e5a" },
	{ "signal",        "#3a76f0" },
	{ "whatsapp",      "#25d366" },
	{ "element",       "#0dbd8b" },
	{ "spotify",       "#1db954" },
	{ "vlc",           "#ff8800" },
	{ "mpv",           "#a35dd5" },
	{ "obs",           "#8c8cff" },
	{ "code",          "#2f9cf0" }, -- VS Code / Codium
	{ "jetbrains",     "#fc801d" },
	{ "sublime",       "#ff9800" },
	{ "obsidian",      "#7c3aed" },
	{ "thunderbird",   "#0a84ff" },
	{ "steam",         "#66c0f4" },
	{ "blender",       "#e87d0d" },
	{ "gimp",          "#8d7e6a" },
	{ "krita",         "#3babff" },
	{ "inkscape",      "#a5a5f0" },
	{ "figma",         "#a259ff" },
	{ "libreoffice",   "#18a303" },
	{ "kitty",         "#7ee08a" },
	{ "alacritty",     "#f4a259" },
	{ "wezterm",       "#4e49ee" },
	{ "nemo",          "#5b9cf0" },
	{ "celluloid",     "#5b9cf0" }, -- the video player: blue, like the file manager (not media pink)
	{ "thunar",        "#4a90d9" },
	{ "nautilus",      "#62a0ea" },
	{ "keepassxc",     "#6cac4d" },
	{ "bitwarden",     "#175ddc" },
	{ "qbittorrent",   "#3c80d0" },
	{ "gnome-calculator", "#e66100" },
}
local BRAND = {} -- brand colours keep their hue when lightened for the selected fill
for _, a in ipairs(APPS) do BRAND[a[2]] = true end

-- a saturated version of a (pastel) colour, for the selected window's fill
local function vivid_base(hex)
	if BRAND[hex] then return comp.helpers.lerp_hex(hex, "#ffffff", 0.33) end
	local r, g, b = tonumber(hex:sub(2, 3), 16) / 255, tonumber(hex:sub(4, 5), 16) / 255, tonumber(hex:sub(6, 7), 16) / 255
	local mx, mn = math.max(r, g, b), math.min(r, g, b)
	local l = (mx + mn) / 2
	if mx == mn then return hex end -- grey/white stays as it is
	local d = mx - mn
	local s = l > 0.5 and d / (2 - mx - mn) or d / (mx + mn)
	local h
	if mx == r then h = (g - b) / d + (g < b and 6 or 0) elseif mx == g then h = (b - r) / d + 2 else h = (r - g) / d + 4 end
	h = h / 6
	if d < 0.1 then return hex end -- near-white/grey (the default) stays as it is
	s, l = math.min(0.78, s * 1.5 + 0.1), math.max(0.69, math.min(l, 0.78))
	local function hue(p, q, t)
		if t < 0 then t = t + 1 elseif t > 1 then t = t - 1 end
		if t < 1 / 6 then return p + (q - p) * 6 * t end
		if t < 1 / 2 then return q end
		if t < 2 / 3 then return p + (q - p) * (2 / 3 - t) * 6 end
		return p
	end
	local q = l < 0.5 and l * (1 + s) or l + s - l * s
	local p = 2 * l - q
	return string.format("#%02x%02x%02x", math.floor(hue(p, q, h + 1 / 3) * 255 + 0.5),
		math.floor(hue(p, q, h) * 255 + 0.5), math.floor(hue(p, q, h - 1 / 3) * 255 + 0.5))
end

local cache = {}
-- colour for any text naming an app (a window class, a .desktop id / name …)
local function by_text(cls)
	cls = (cls or ""):lower()
	if cache[cls] then return cache[cls] end
	local col = DEFAULT
	for _, a in ipairs(APPS) do
		if cls:find(a[1], 1, true) then cache[cls] = a[2]; return a[2] end
	end
	for _, k in ipairs(KINDS) do
		for _, n in ipairs(k.names) do
			if cls:find(n, 1, true) then col = k.col; break end
		end
		if col ~= DEFAULT then break end
	end
	cache[cls] = col
	return col
end
local function app_color(c) return by_text(c and c.class) end

-- the focused window's fill: vivid_base pushed well past pastel, at full brightness
-- (text on it picks black/white by brightness: color_util.on)
local CU = require("configuration.color_util")
local function vivid(hex) return CU.brighten(CU.saturate(vivid_base(hex), 1.9, 0.92)) end

-- app_colors(c) → colour; app_colors.vivid(hex) → saturated version
-- app_colors.by_text(str) → colour for a name / id (DEFAULT if unknown); app_colors.DEFAULT
return setmetatable({ vivid = vivid, by_text = by_text, DEFAULT = DEFAULT }, { __call = function(_, c) return app_color(c) end })
