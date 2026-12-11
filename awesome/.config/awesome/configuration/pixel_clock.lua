-- ── pixel clock: HH:MM in a 5×7 pixel font, drawn as real square pixels ─────────
-- Used by the lock screen and the "Today" card. A drop shadow, a vertical gradient (bright →
-- lavender → accent), a light sweeping across every few seconds, digits that flicker into
-- place when they change, an optional seconds bar underneath and an optional tint (the lock
-- screen turns it red on a wrong password, green on unlock).
--   local clock = require("configuration.pixel_clock")(px, { seconds = true })
--   clock:update(t)            -- t = monotonic seconds; call every frame while it's shown
--   clock.format = "%H:%M"     -- or "%I:%M"
--   clock.tint = { col = "#…", k = 0..1 } · clock:glitch(t) · clock:sweep(t)
local gears = require("gears")
local wibox = require("wibox")
-- (no wibox_components here: it uses this module itself)
local C = { bright = "#f2f5fb", lavender = "#cdb8ff", accent = "#b0a0ff" }
local function lerp(a, b, t)
	t = t < 0 and 0 or t > 1 and 1 or t
	local function ch(h, i) return tonumber(h:sub(i, i + 1), 16) end
	return string.format("#%02x%02x%02x", math.floor(ch(a, 2) + (ch(b, 2) - ch(a, 2)) * t + 0.5),
		math.floor(ch(a, 4) + (ch(b, 4) - ch(a, 4)) * t + 0.5), math.floor(ch(a, 6) + (ch(b, 6) - ch(a, 6)) * t + 0.5))
end

local DIGITS = {
	["0"] = { "01110", "10001", "10011", "10101", "11001", "10001", "01110" },
	["1"] = { "00100", "01100", "00100", "00100", "00100", "00100", "01110" },
	["2"] = { "01110", "10001", "00001", "00010", "00100", "01000", "11111" },
	["3"] = { "11110", "00001", "00001", "01110", "00001", "00001", "11110" },
	["4"] = { "00010", "00110", "01010", "10010", "11111", "00010", "00010" },
	["5"] = { "11111", "10000", "11110", "00001", "00001", "10001", "01110" },
	["6"] = { "00110", "01000", "10000", "11110", "10001", "10001", "01110" },
	["7"] = { "11111", "00001", "00010", "00100", "01000", "01000", "01000" },
	["8"] = { "01110", "10001", "10001", "01110", "10001", "10001", "01110" },
	["9"] = { "01110", "10001", "10001", "01111", "00001", "00010", "01100" },
	[":"] = { "0", "1", "0", "0", "0", "1", "0" },
}
local TOP, BOTTOM = lerp(C.bright, C.lavender, 0.15), lerp(C.lavender, C.accent, 0.8)
local ROW_COLORS = {}
for y = 0, 6 do ROW_COLORS[y] = lerp(TOP, BOTTOM, y / 6) end
local POP = "#ffd36b"
local COLS = 25 -- HH:MM = 5 + 1 + 5 + 1 + 1 + 1 + 5 + 1 + 5

return function(px, opts)
	opts = opts or {}
	local base = wibox.widget.base
	local w = base.make_widget()
	w.format, w.text, w.t, w.colon, w.secs = opts.format or "%H:%M", "00:00", 0, true, 0
	w.changed, w.sweep_t = {}, nil
	local bar_h = opts.seconds and math.max(2, math.floor(px / 4)) or 0
	local bar_gap = opts.seconds and math.max(3, math.floor(px / 2)) or 0
	local cells, cached_text, cached_colon = {}, nil, nil
	function w:fit() return COLS * px + 4, 7 * px + 4 + bar_gap + bar_h end
	function w:glitch(t) for i = 1, 5 do self.changed[i] = t end end
	function w:sweep(t) self.sweep_t = t end
	function w:update(t)
		local text = os.date(self.format)
		if text ~= self.text then
			for i = 1, #text do if text:sub(i, i) ~= self.text:sub(i, i) then self.changed[i] = t end end
			self.text = text
		end
		self.t, self.colon = t, (t % 1) < 0.6
		local tm = os.date("*t")
		self.secs = (tm.sec + (t % 1)) / 60
		-- a light sweeps across every 9 seconds
		if self.sweep_t and t - self.sweep_t > 1.1 then self.sweep_t = nil end
		if not self.sweep_t and tm.sec % 9 == 0 and (t % 1) < 0.1 then self.sweep_t = t end
		self:emit_signal("widget::redraw_needed")
	end
	function w:draw(_, cr)
		local t = self.t
		local band = self.sweep_t and ((t - self.sweep_t) / 1.1) or nil
		if cached_text ~= self.text or cached_colon ~= self.colon then
			cached_text, cached_colon = self.text, self.colon
			cells = {}
			local x0, gi = 0, 0
			for chr in self.text:gmatch(".") do
				gi = gi + 1
				local d = DIGITS[chr]
				if d then
					if chr ~= ":" or self.colon then
						for x = 1, #d[1] do
							for y = 1, 7 do
								if d[y]:sub(x, x) == "1" then cells[#cells + 1] = { x0 + x - 1, y - 1, gi } end
							end
						end
					end
					x0 = x0 + #d[1] + 1
				end
			end
		end
		local s = px - math.max(1, math.floor(px / 9)) -- pixel size (a hairline gap between pixels)
		cr:set_source(gears.color("#1d1436"))
		for _, c in ipairs(cells) do cr:rectangle(c[1] * px + 4, c[2] * px + 4, s, s) end
		cr:fill()
		for _, c in ipairs(cells) do
			local col = ROW_COLORS[c[2]]
			if self.tint then col = lerp(col, self.tint.col, self.tint.k) end
			local age = self.changed[c[3]] and (t - self.changed[c[3]]) or 9
			local skip = false
			if age < 0.45 then
				col = lerp(self.tint and self.tint.col or POP, col, age / 0.45)
				skip = math.random() < 0.35 * (1 - age / 0.45)
			end
			if band then
				local dd = math.abs(c[1] - (band * (COLS + 12) - 6) + c[2] * 0.6)
				if dd < 3 then col = lerp(col, "#ffffff", (1 - dd / 3) * 0.7) end
			end
			if not skip then
				cr:set_source(gears.color(col))
				cr:rectangle(c[1] * px, c[2] * px, s, s)
				cr:fill()
			end
		end
		if opts.seconds then
			local y = 7 * px + bar_gap
			local wd = COLS * px - (px - s)
			cr:set_source(gears.color("#1d1436"))
			cr:rectangle(0, y, wd, bar_h)
			cr:fill()
			cr:set_source(gears.color(self.tint and lerp(C.lavender, self.tint.col, self.tint.k) or C.lavender))
			cr:rectangle(0, y, math.floor(wd * self.secs + 0.5), bar_h)
			cr:fill()
		end
	end
	return w
end
