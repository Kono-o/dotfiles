-- ── dot-matrix art, drawn like the pixel clock (square pixels, hairline gaps, a shadow) ──
--   local art = require("configuration.pixel_art")
--   art.weather(px)   → widget; w.kind = "sun"|"partly"|"cloud"|"rain"|"storm"|"snow"|"fog"; w:update(t)
--                       animated: rays twinkle, drops / flakes fall, lightning flickers, fog drifts
--   art.padlock(px)   → widget; w.open (0..1, the shackle lifts), w.col, w.shake (-1..1 → a pixel step),
--                       w.blink (0..1, keyhole); w:update(t)
local gears = require("gears")
local wibox = require("wibox")

local M = {}
local function hexrgb(h) return tonumber(h:sub(2, 3), 16) / 255, tonumber(h:sub(4, 5), 16) / 255, tonumber(h:sub(6, 7), 16) / 255 end
local function lerp(a, b, t)
	t = t < 0 and 0 or t > 1 and 1 or t
	local function ch(h, i) return tonumber(h:sub(i, i + 1), 16) end
	return string.format("#%02x%02x%02x", math.floor(ch(a, 2) + (ch(b, 2) - ch(a, 2)) * t + 0.5),
		math.floor(ch(a, 4) + (ch(b, 4) - ch(a, 4)) * t + 0.5), math.floor(ch(a, 6) + (ch(b, 6) - ch(a, 6)) * t + 0.5))
end
M.lerp = lerp

-- draw a list of pixels { x, y, "#rrggbb", alpha? } with a shadow
local function paint(cr, px, pixels, shadow)
	local s = px - math.max(1, math.floor(px / 9))
	if shadow then
		cr:set_source_rgb(hexrgb(shadow))
		for _, p in ipairs(pixels) do cr:rectangle(p[1] * px + 3, p[2] * px + 3, s, s) end
		cr:fill()
	end
	for _, p in ipairs(pixels) do
		local r, g, b = hexrgb(p[3])
		cr:set_source_rgba(r, g, b, p[4] or 1)
		cr:rectangle(p[1] * px, p[2] * px, s, s)
		cr:fill()
	end
end
local function grid(rows)
	local out = {}
	for y, row in ipairs(rows) do
		for x = 1, #row do
			local c = row:sub(x, x)
			if c ~= "." then out[#out + 1] = { x - 1, y - 1, c } end
		end
	end
	return out
end

-- ── weather: 13 × 11 ──
local W, H = 13, 11
local ART = {
	sun = grid({
		"......r......",
		"..r...r...r..",
		"...r.....r...",
		".....###.....",
		"....#####....",
		"rr.#######.rr",
		"....#####....",
		".....###.....",
		"...r.....r...",
		"..r...r...r..",
		"......r......",
	}),
	partly = grid({
		"..r..........",
		"r..sss..r....",
		"..sssss......",
		"r.sssss###...",
		"..ssss######.",
		"..ss#########",
		"..##########.",
		".###########.",
		"#############",
		".###########.",
		".............",
	}),
	cloud = grid({
		".............",
		".............",
		".....###.....",
		"...#######...",
		"..#########..",
		".###########.",
		"#############",
		"#############",
		".###########.",
		".............",
		".............",
	}),
	rain = grid({
		"....###......",
		"..#######....",
		".#########...",
		"###########..",
		"############.",
		".##########..",
	}),
	storm = grid({
		"....###......",
		"..#######....",
		".#########...",
		"###########..",
		"############.",
		".####zz####..",
		"....zz.......",
		"...zzzz......",
		".....zz......",
		"....zz.......",
		"....z........",
	}),
	fog = grid({
		".............",
		".###########.",
		".............",
		"...#########.",
		".............",
		".##########..",
		".............",
		"....########.",
		".............",
		".#########...",
		".............",
	}),
}
ART.snow = ART.rain
local SUN, SUN_CORE, CLOUD_TOP, CLOUD_BOT = "#ffdc87", "#ffeab5", "#f2f5fb", "#9fa2ce"
local DROP, BOLT, FLAKE, FOG = "#7be6ff", "#ffdc87", "#f2f5fb", "#9fa2ce"
local sun_rows, cloud_rows = {}, {}
for y = 0, H - 1 do
	sun_rows[y] = lerp(SUN_CORE, SUN, y / 8)
	cloud_rows[y] = lerp(CLOUD_TOP, CLOUD_BOT, y / 9)
end

function M.weather(px)
	local w = wibox.widget.base.make_widget()
	w.kind, w.t = "cloud", 0
	function w:fit() return W * px + 3, H * px + 3 end
	function w:update(t) self.t = t; self:emit_signal("widget::redraw_needed") end
	function w:draw(_, cr)
		local t, kind = self.t, self.kind
		local px_list = {}
		for _, p in ipairs(ART[kind] or ART.cloud) do
			local x, y, c = p[1], p[2], p[3]
			local col, a = nil, 1
			if c == "r" then -- rays twinkle, each on its own beat
				col = SUN
				a = 0.35 + 0.65 * (0.5 + 0.5 * math.sin(t * 3 + x * 1.7 + y * 2.3))
			elseif c == "s" then col = SUN_CORE
			elseif c == "z" then
				col = BOLT
				a = (math.floor(t * 6) % 7 < 2) and 1 or 0.35 -- flickers
			elseif kind == "sun" then col = sun_rows[y]
			elseif kind == "fog" then
				col, x = FOG, x + math.floor(math.sin(t * 1.3 + y) * 1.2 + 0.5)
				a = 0.55 + 0.35 * math.sin(t * 2 + y)
			else col = cloud_rows[y] end
			px_list[#px_list + 1] = { x, y, col, a }
		end
		-- rain / snow fall under the cloud (rows 6–10), looping
		if kind == "rain" or kind == "snow" then
			local speed = kind == "rain" and 7 or 2.2
			for i, cx in ipairs({ 1, 4, 7, 10, 3, 9 }) do
				local y = 6 + (math.floor(t * speed + i * 1.7) % 5)
				local x = cx - (kind == "rain" and (y - 6) // 2 or math.floor(math.sin(t * 2 + i) + 0.5))
				px_list[#px_list + 1] = { x, y, kind == "rain" and DROP or FLAKE, kind == "rain" and 0.9 or 1 }
				if kind == "rain" and y < 10 then px_list[#px_list + 1] = { x, y - 1, DROP, 0.35 } end
			end
		end
		paint(cr, px, px_list, "#141022")
	end
	return w
end

-- ── padlock: 7 × 8, chunky (a shackle of 3 rows over a 5-row body) ──
local SHACKLE = grid({
	"..###..",
	".#...#.",
	".#...#.",
})
local BODY = grid({
	"#######",
	"###.###",
	"###.###",
	"#######",
	"#######",
})
function M.padlock(px)
	-- flat, blocky: one colour, no shadow / gradients. open → the shackle lifts a row and frees a leg;
	-- shake moves it in whole pixels; blink (0..1) flashes the keyhole; dim (0..1) fades the shackle
	local w = wibox.widget.base.make_widget()
	w.open, w.col, w.shake, w.blink, w.t = 0, "#b0a0ff", 0, 0, 0
	function w:fit() return 9 * px, 9 * px end
	function w:update(t) self.t = t; self:emit_signal("widget::redraw_needed") end
	function w:draw(_, cr)
		local list = {}
		local dx = (self.shake or 0) > 0.5 and 1 or (self.shake or 0) < -0.5 and -1 or 0
		local lift = (self.open or 0) > 0.5 and 1 or 0
		for _, p in ipairs(SHACKLE) do
			if not (lift > 0 and p[1] == 5 and p[2] == 2) then
				list[#list + 1] = { p[1] + 1 + dx, p[2] + 1 - lift, self.col }
			end
		end
		for _, p in ipairs(BODY) do list[#list + 1] = { p[1] + 1 + dx, p[2] + 4, self.col } end
		if (self.blink or 0) > 0 then -- the keyhole lights up
			for y = 5, 6 do list[#list + 1] = { 4 + dx, y, "#f2f5fb", self.blink } end
		end
		paint(cr, px, list)
	end
	return w
end

return M
