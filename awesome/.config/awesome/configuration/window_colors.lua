-- ── window colours (bar chips + workspace-card rows) ─────────────────────────
-- Built in OKLCH (perceptual lightness / chroma / hue) from each app's colour, so every
-- hue gets the same steps: blues and purples no longer come out darker than greens.
--
--            fill         shading      brackets     text          (L = perceived lightness)
--   rest     L .17        L .30        L .40        L .58         dim, a little colour
--   hover    L .32        L .58        L .78        L .92         brighter, same hue
--   focus    L .76 vivid  L .52        L .20 ink    L .20 ink     the window you're in
--   mini     black        neutral      neutral      neutral       minimised: no hue at all
--
-- Apps with no colour of their own (white / grey) stay neutral at every step.
local M = {}

-- ── sRGB ↔ OKLab ──
local function to_lin(c) c = c / 255; return c <= 0.04045 and c / 12.92 or ((c + 0.055) / 1.055) ^ 2.4 end
local function from_lin(c)
	c = c <= 0.0031308 and c * 12.92 or 1.055 * c ^ (1 / 2.4) - 0.055
	return math.floor(math.max(0, math.min(1, c)) * 255 + 0.5)
end
local function cbrt(x) return x < 0 and -((-x) ^ (1 / 3)) or x ^ (1 / 3) end

local function hex_to_oklch(hex)
	local r, g, b = to_lin(tonumber(hex:sub(2, 3), 16)), to_lin(tonumber(hex:sub(4, 5), 16)), to_lin(tonumber(hex:sub(6, 7), 16))
	local l = cbrt(0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b)
	local m = cbrt(0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b)
	local s = cbrt(0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b)
	local L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
	local A = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
	local B = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
	return L, math.sqrt(A * A + B * B), math.atan(B, A)
end

-- linear rgb for an OKLCH colour (may be out of gamut)
local function oklch_lin(L, C, h)
	local A, B = C * math.cos(h), C * math.sin(h)
	local l = (L + 0.3963377774 * A + 0.2158037573 * B) ^ 3
	local m = (L - 0.1055613458 * A - 0.0638541728 * B) ^ 3
	local s = (L - 0.0894841775 * A - 1.2914855480 * B) ^ 3
	return 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
		-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
		-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
end
local function in_gamut(r, g, b)
	local e = 1e-4
	return r >= -e and r <= 1 + e and g >= -e and g <= 1 + e and b >= -e and b <= 1 + e
end

-- a colour at lightness L with (up to) chroma C on hue h; chroma is pulled in until it fits sRGB
local function tone(L, C, h)
	local r, g, b = oklch_lin(L, C, h)
	if not in_gamut(r, g, b) then
		local lo, hi = 0, C
		for _ = 1, 18 do
			local mid = (lo + hi) / 2
			r, g, b = oklch_lin(L, mid, h)
			if in_gamut(r, g, b) then lo = mid else hi = mid end
		end
		r, g, b = oklch_lin(L, lo, h)
	end
	return string.format("#%02x%02x%02x", from_lin(r), from_lin(g), from_lin(b))
end

-- the steps: { lightness, chroma } per part, per state
local STEPS = {
	rest  = { fill = { 0.17, 0.035 }, shade = { 0.30, 0.06 }, edge = { 0.40, 0.08 }, text = { 0.58, 0.10 }, sub = { 0.50, 0.06 } },
	hover = { fill = { 0.32, 0.09 }, shade = { 0.58, 0.14 }, edge = { 0.78, 0.15 }, text = { 0.92, 0.06 }, sub = { 0.82, 0.05 } },
	-- (focused: the brackets and shade cells stay in the fill's family, a few steps deeper, not near-black)
	focus = { fill = { 0.76, 0.17 }, shade = { 0.64, 0.19 }, edge = { 0.40, 0.13 }, text = { 0.20, 0.06 }, sub = { 0.28, 0.07 } },
	mini  = { fill = { 0.00, 0 },    shade = { 0.24, 0 },    edge = { 0.27, 0 },    text = { 0.40, 0 },    sub = { 0.34, 0 } },
}
M.STEPS = STEPS
-- white / grey apps (ChatGPT, Zen …): no hue, so a lighter ramp, reading white instead of grey
local NEUTRAL = {
	rest  = { fill = { 0.18, 0 }, shade = { 0.34, 0 }, edge = { 0.48, 0 }, text = { 0.80, 0 }, sub = { 0.66, 0 } },
	hover = { fill = { 0.34, 0 }, shade = { 0.64, 0 }, edge = { 0.88, 0 }, text = { 0.98, 0 }, sub = { 0.88, 0 } },
	focus = { fill = { 0.95, 0 }, shade = { 0.80, 0 }, edge = { 0.46, 0 }, text = { 0.16, 0 }, sub = { 0.26, 0 } },
	mini  = STEPS.mini,
}

local cache = {}
-- palette(app colour) → { rest = {fill, shade, edge, text, sub}, hover = {…}, focus = {…}, mini = {…} }
function M.palette(hex)
	if cache[hex] then return cache[hex] end
	local _, C0, h = hex_to_oklch(hex)
	local neutral = C0 < 0.03 -- white / grey apps keep no hue
	local p = {}
	for state, parts in pairs(neutral and NEUTRAL or STEPS) do
		p[state] = {}
		for part, lc in pairs(parts) do
			local L, C = lc[1], neutral and 0 or lc[2]
			p[state][part] = L <= 0 and "#000000" or tone(L, C, h)
		end
	end
	cache[hex] = p
	return p
end

return M
