-- shared colour helpers for the "rich at rest, hot on hover" scheme
-- (the one the power tiles use: rich fg on a dark fill of the same hue, pushed
-- toward full saturation on hover while the fill deepens a little)
local M = {}

-- scale a colour's HSV saturation by k, at most cap (hue and brightness unchanged)
function M.saturate(hex, k, cap)
	local r, g, b = tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16), tonumber(hex:sub(6, 7), 16)
	local mx, mn = math.max(r, g, b), math.min(r, g, b)
	if mx == 0 or mx == mn then return hex end
	local s2 = math.min(cap or 1, (mx - mn) / mx * k)
	local function ch(v) return math.floor(mx - (mx - v) / (mx - mn) * s2 * mx + 0.5) end
	return string.format("#%02x%02x%02x", ch(r), ch(g), ch(b))
end

-- darken a colour (scale its brightness by f, hue and saturation unchanged)
function M.deepen(hex, f)
	local function ch(i) return math.floor(tonumber(hex:sub(i, i + 1), 16) * f + 0.5) end
	return string.format("#%02x%02x%02x", ch(2), ch(4), ch(6))
end

-- push a colour to full brightness (largest channel = 255; hue and saturation unchanged)
function M.brighten(hex)
	local r, g, b = tonumber(hex:sub(2, 3), 16), tonumber(hex:sub(4, 5), 16), tonumber(hex:sub(6, 7), 16)
	local mx = math.max(r, g, b)
	if mx == 0 then return hex end
	local function ch(v) return math.floor(v * 255 / mx + 0.5) end
	return string.format("#%02x%02x%02x", ch(r), ch(g), ch(b))
end

-- readable text on a filled colour: black on light fills, white on deep ones
function M.on(hex)
	local function lin(i)
		local v = tonumber(hex:sub(i, i + 1), 16) / 255
		return v <= 0.03928 and v / 12.92 or ((v + 0.055) / 1.055) ^ 2.4
	end
	local L = 0.2126 * lin(2) + 0.7152 * lin(4) + 0.0722 * lin(6)
	return L > 0.2 and "#000000" or "#ffffff"
end

-- resting colour: richer version of a pastel
function M.rich(hex) return M.saturate(hex, 1.5) end
-- hover colour: near-full saturation, capped so violets don't sink into dark blue
function M.hot(hex) return M.saturate(hex, 2.8, 0.72) end

-- fill ratios toward the colour (over black)
M.FILL_REST, M.FILL_HOVER, M.FILL_DIM = 0.12, 0.26, 0.06
-- neutral dim greys (minimised windows, empty things)
M.INACTIVE_TEXT, M.INACTIVE_EDGE, M.INACTIVE_SHADE, M.INACTIVE_FILL = "#5c5c5c", "#3a3a3a", "#262626", "#0d0d0d"
-- unfocused windows: a very dim shade of their own app colour.
-- values = how far toward black the text / brackets / shading go, and how much colour tints the fill
M.DIM_TEXT, M.DIM_EDGE, M.DIM_SHADE, M.DIM_FILL = 0.55, 0.72, 0.84, 0.06
function M.dim(col, lerp)
	-- dims the plain app colour (pre-saturating it first would sink blues to near black)
	return lerp(col, "#000000", M.DIM_TEXT), lerp(col, "#000000", M.DIM_EDGE),
		lerp(col, "#000000", M.DIM_SHADE), lerp("#000000", col, M.DIM_FILL)
end
-- hover sits between the unfocused (dim white) and focused (vivid fill) looks:
-- t = how far toward the focused colour the fill / brackets go
M.HOVER_FILL_T, M.HOVER_EDGE_T = 0.45, 0.6
function M.hover_colors(active, lerp)
	return lerp(M.INACTIVE_FILL, active, M.HOVER_FILL_T), lerp(M.INACTIVE_EDGE, active, M.HOVER_EDGE_T)
end
-- how far brackets / shading glyphs are darkened at rest
M.BRACKET_DIM, M.SHADE_DIM = 0.3, 0.5

-- workspace tags, same three states as windows (bar + workspace card share this):
--   selected = white fill, black heavy [n]; hover = purple in-between; unselected with windows = purple
--   number; empty = a dim dot (hover shows its number); urgent = red fill
-- `active` is the vivid purple (app_colors.vivid(C.accent)); returns fill, markup
-- `bare` = no [ ] around selected / urgent (the bar draws a rounded box instead)
function M.tag(name, t, hover, active, C, fg, lerp, bare)
	local occupied = #t:clients() > 0
	local o, c = bare and "" or "[", bare and "" or "]"
	if t.urgent then return C.red, fg(C.bg, "<b>" .. o .. name .. c .. "</b>") end
	if t.selected then return "#ffffff", "<span foreground='#000000' weight='ultraheavy'>" .. o .. name .. c .. "</span>" end
	if hover then
		local hfill = M.hover_colors(active, lerp)
		return hfill, fg(C.bright, "<b>" .. name .. "</b>")
	end
	if occupied then return nil, fg(C.accent, "<b>" .. name .. "</b>") end
	-- keep the number's width so the row doesn't shift
	local w = utf8.len(name) or #name
	local dot = string.rep(" ", (w - 1) // 2) .. "·" .. string.rep(" ", w - 1 - (w - 1) // 2)
	return nil, fg(M.INACTIVE_EDGE, dot)
end

-- shared neutrals: every ─ rule, and the darker shade for dividers / empty marks
M.RULE, M.TRACK = "#3a4252", "#262c38"
-- destructive actions (kill / terminate / close): a bright rosy red — clearly "danger",
-- but in the same pastel-bright family as the rest instead of a raw #ff0000
M.KILL = "#ff5470"
-- pin / unpin: same treatment as kill, in a hot pink
M.PIN = "#ff7acb"

return M
