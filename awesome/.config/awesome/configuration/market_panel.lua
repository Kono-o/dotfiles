local gears = require("gears")
local wibox = require("wibox")
local market = require("configuration.market_data")

local GLib = require("lgi").GLib
local lcairo = require("lgi").cairo
local function now() return GLib.get_monotonic_time() / 1e6 end
local function mix(a, b, t)
	local ar, ag, ab = gears.color.parse_color(a)
	local br, bg, bb = gears.color.parse_color(b)
	return string.format("#%02x%02x%02x", math.floor((ar + (br - ar) * t) * 255 + .5),
		math.floor((ag + (bg - ag) * t) * 255 + .5), math.floor((ab + (bb - ab) * t) * 255 + .5))
end
-- one redraw clock for everything that moves here (charts drawing in, loading sweeps, the
-- range highlight sliding); it runs only while something is moving
local movers = {}
local clock
clock = gears.timer { timeout = 1 / 60, callback = function()
	local busy = false
	for w, still in pairs(movers) do
		if still() then movers[w] = nil else busy = true end
		w:emit_signal("widget::redraw_needed")
	end
	if not busy then clock:stop() end
end }
local function move(w, still) movers[w] = still; if not clock.started then clock:start() end end

local function rgb(cr, color, alpha)
	local r, g, b = gears.color.parse_color(color)
	cr:set_source_rgba(r, g, b, alpha or 1)
end

local function price(asset, value, inspect)
	local format = inspect and asset.id == "inr" and "%.4f" or "%.2f"
	local integer, fraction = string.format(format, value):match("^(%d+)(%.%d+)$")
	integer = integer:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
	return asset.unit .. integer .. fraction
end

local function nearest(points, target, first, last)
	local low, high = first, last
	while low < high do
		local mid = (low + high) // 2
		if points[mid].time < target then low = mid + 1 else high = mid end
	end
	if low > first and target - points[low - 1].time < points[low].time - target then low = low - 1 end
	return low
end

-- Keep the first, lowest, highest, and last close in each pixel column.
local function trace_points(points, first, last, position, width)
	local indices = {}
	local i = first
	while i <= last do
		local column = math.floor(position(i, width))
		local start, low, high = i, i, i
		i = i + 1
		while i <= last and math.floor(position(i, width)) == column do
			if points[i].value < points[low].value then low = i end
			if points[i].value > points[high].value then high = i end
			i = i + 1
		end
		if low > high then low, high = high, low end
		indices[#indices + 1] = start
		if low > start then indices[#indices + 1] = low end
		if high > low then indices[#indices + 1] = high end
		if i - 1 > high then indices[#indices + 1] = i - 1 end
	end
	return indices
end

local function chart(C, height, picked)
	local widget = wibox.widget.base.make_widget()
	function widget:set_view(first, last)
		self.point, self.trace = nil, nil
		self.first, self.last = first, last
		if not self.series then return end
		local points = self.series.points
		if first == 1 and last == #points then
			self.low, self.high = self.series.low, self.series.high
			return
		end
		local low, high = points[first].value, points[first].value
		for i = first + 1, last do
			local value = points[i].value
			low, high = math.min(low, value), math.max(high, value)
		end
		self.low, self.high = low, high
	end
	function widget:set_series(series)
		if series == self.series then return end
		local previous, first, last, point = self.series, self.first, self.last, self.point
		self.series = series
		if series and not previous then self.t0 = now(); move(self, function() return now() - self.t0 > .5 end) end
		if not series then self:set_view(nil, nil); return end
		local points = series.points
		if previous and (first > 1 or last < #previous.points) then
			first = nearest(points, previous.points[first].time, 1, #points)
			last = nearest(points, previous.points[last].time, first, #points)
		else
			first, last = 1, #points
		end
		self:set_view(first, last)
		if point then self.point = nearest(points, previous.points[point].time, first, last) end
	end
	function widget:fit(_, width) return width, height end
	function widget:draw(_, cr, width, h)
		self.width = width
		gears.shape.rounded_rect(cr, width, h, 5)
		rgb(cr, "#0c0c13"); cr:fill_preserve()
		rgb(cr, C.empty, .18); cr:set_line_width(1); cr:stroke()
		rgb(cr, C.empty, .22)
		for i = 1, 3 do
			local y = math.floor(i * h / 4) + .5
			for x = 6, width - 6, 5 do cr:move_to(x, y); cr:line_to(x + 1.5, y) end
		end
		cr:stroke()
		local series = self.series
		if not series or width < 12 then
			-- loading: a soft band of light passing along the baseline
			if self.loading then
				local x = ((now() * 0.9) % 1.4 - 0.2) * width
				local g = lcairo.LinearPattern.create(x - 60, 0, x + 60, 0)
				local r, gg, b = gears.color.parse_color(C.lavender)
				g:add_color_stop_rgba(0, r, gg, b, 0); g:add_color_stop_rgba(.5, r, gg, b, .5); g:add_color_stop_rgba(1, r, gg, b, 0)
				cr:set_source(g)
				cr:rectangle(6, math.floor(h / 2), width - 12, 1.5); cr:fill()
			end
			return
		end
		local points = series.points
		local first, last = self.first, self.last
		local start = points[first].time
		local duration = points[last].time - start
		local spread = self.high - self.low
		local function position(i, w)
			return duration > 0 and 6 + (w - 12) * (points[i].time - start) / duration or w / 2
		end
		local function yof(v) return spread > 0 and h - 8 - (h - 16) * (v - self.low) / spread or h / 2 end
		local function coords(i) return position(i, width), yof(points[i].value) end
		local function trace()
			cr:move_to(coords(first))
			if last - first <= width then
				for i = first + 1, last do cr:line_to(coords(i)) end
			else
				if not self.trace or self.trace_width ~= width then
					self.trace, self.trace_width = trace_points(points, first, last, position, width), width
				end
				for i = 2, #self.trace do cr:line_to(coords(self.trace[i])) end
			end
		end
		local tone = points[last].value < points[first].value and C.red or C.green
		local tr, tg, tb = gears.color.parse_color(tone)
		-- a new series draws in from the left
		local k = self.t0 and math.min(1, (now() - self.t0) / .45) or 1
		k = 1 - (1 - k) ^ 3
		cr:save()
		cr:rectangle(0, 0, 6 + (width - 6) * k, h); cr:clip()
		-- where the range opened: a dashed level line
		local y0 = math.floor(yof(points[first].value)) + .5
		rgb(cr, C.muted, .35); cr:set_line_width(1); cr:set_dash({ 2, 3 }, 0)
		cr:move_to(6, y0); cr:line_to(width - 6, y0); cr:stroke(); cr:set_dash({}, 0)
		if first < last then
			trace()
			cr:line_to(position(last, width), h - 1)
			cr:line_to(position(first, width), h - 1)
			cr:close_path()
			local g = lcairo.LinearPattern.create(0, 4, 0, h)
			g:add_color_stop_rgba(0, tr, tg, tb, .30); g:add_color_stop_rgba(1, tr, tg, tb, 0)
			cr:set_source(g); cr:fill()
			trace()
			cr:set_line_join(lcairo.LineJoin.ROUND)
			rgb(cr, tone); cr:set_line_width(1.5); cr:stroke()
		end
		cr:restore()
		if k < 1 then return end
		local x, y = coords(self.point or last)
		if self.point then
			rgb(cr, C.lavender, .55)
			cr:set_line_width(1); cr:set_dash({ 3, 2 }, 0)
			cr:move_to(math.floor(x) + .5, 3); cr:line_to(math.floor(x) + .5, h - 3); cr:stroke(); cr:set_dash({}, 0)
		end
		local dot = self.point and C.lavender or tone
		rgb(cr, dot, .22); cr:arc(x, y, 6, 0, 2 * math.pi); cr:fill()
		rgb(cr, dot); cr:arc(x, y, 2.6, 0, 2 * math.pi); cr:fill()
	end
	widget:connect_signal("button::press", function(_, x, _, button)
		if not widget.series or not widget.width then return end
		local points = widget.series.points
		local first, last = widget.first, widget.last
		local fraction = math.max(0, math.min(1, (x - 5) / math.max(1, widget.width - 10)))
		local target = points[first].time + fraction * (points[last].time - points[first].time)
		if button == 1 then
			widget.point = nearest(points, target, first, last)
		elseif button == 3 then
			widget:set_view(1, #points)
		elseif button == 4 or button == 5 then
			local count = last - first + 1
			local size = button == 4 and math.max(math.min(8, #points), math.floor(count / 2))
				or math.min(#points, count * 2)
			if size == count then return end
			local anchor = nearest(points, target, first, last)
			local start = math.max(1, math.min(#points - size + 1, anchor - math.floor(fraction * (size - 1))))
			widget:set_view(start, start + size - 1)
		else return end
		picked()
	end)
	return widget
end

return function(C, font)
	local api = {}
	local esc = gears.string.xml_escape
	local lead, span, open = 1, 1, false
	local function fg(color, value) return "<span foreground='" .. color .. "'>" .. esc(value) .. "</span>" end
	local function label(align)
		return wibox.widget { font = font, align = align or "left", valign = "center", ellipsize = "end", widget = wibox.widget.textbox }
	end
	local function horizontal(left, right)
		local row = wibox.layout.align.horizontal()
		row:set_left(left)
		row:set_right(right)
		return row
	end
	local function pct(change)
		return (change >= 0 and "▲ " or "▼ ") .. string.format("%.2f%%", math.abs(change))
	end
	local hand = function(w)
		w:connect_signal("mouse::enter", function() local wb = mouse.current_wibox; if wb then w._wb, w._oc = wb, wb.cursor; wb.cursor = "hand2" end end)
		w:connect_signal("mouse::leave", function() if w._wb then w._wb.cursor = w._oc or "left_ptr" end end)
	end

	local tile = require("configuration.ascii_tile")
	-- ── asset strip: one ascii tile per market, its name over its change for the range ──
	local function asset_strip(items, callback)
		local nodes = {}
		local row = wibox.widget { spacing = 3, layout = wibox.layout.flex.horizontal }
		for i, item in ipairs(items) do
			local t = tile(C, font, { compact = true, sub = true })
			t:set_label(esc(item.label))
			t:connect_signal("button::press", function(_, _, _, button) if button == 1 then callback(i) end end)
			row:add(t)
			nodes[i] = t
		end
		return row, function(active, changes)
			for i, t in ipairs(nodes) do
				t:set_active(i == active)
				local c = changes[i]
				t:set_sub(c and fg(c >= 0 and C.green or C.red, pct(c)) or fg(C.empty, "·"))
			end
		end
	end

	-- ── range picker: a row of ascii tiles ──
	local function range_picker(items, callback)
		local nodes = {}
		local row = wibox.widget { spacing = 3, layout = wibox.layout.flex.horizontal }
		for i, item in ipairs(items) do
			local t = tile(C, font, { compact = false })
			t:set_label(esc(item.label == "All time" and "All" or item.label))
			t:connect_signal("button::press", function(_, _, _, button) if button == 1 then callback(i) end end)
			row:add(t)
			nodes[i] = t
		end
		return row, function(active)
			for i, t in ipairs(nodes) do t:set_active(i == active) end
		end
	end

	local changed
	local cards = {}
	local function make_card(height, big)
		local title, value, dates, status = label(), label("right"), label(), label("right")
		local plot = chart(C, height, function() changed() end)
		local card = wibox.widget {
			horizontal(title, value), plot, horizontal(dates, status), spacing = 4, layout = wibox.layout.fixed.vertical,
		}
		cards[#cards + 1] = { title = title, value = value, dates = dates, status = status, plot = plot, big = big }
		return card
	end
	local function active_assets()
		return market.assets[lead], market.assets[lead == 2 and 1 or 2]
	end
	local function request()
		if not open then return end
		local range = market.ranges[span]
		local first, second = active_assets()
		market.fetch(first, range, changed)
		market.fetch(second, range, changed)
		-- the strip's changes: every market for this range (cached, so cheap after the first)
		for _, asset in ipairs(market.assets) do
			if asset ~= first and asset ~= second then market.fetch(asset, range, changed) end
		end
		changed()
	end
	local function select(key, i)
		if key == "asset" and i == lead or key == "range" and i == span then return end
		if key == "asset" then lead = i else span = i end
		for _, card in ipairs(cards) do card.plot:set_series(nil) end
		request()
	end
	local asset_row, asset_selected = asset_strip(market.assets, function(i) select("asset", i) end)
	local range_row, range_selected = range_picker(market.ranges, function(i) select("range", i) end)
	local footer = label("center")
	footer:set_markup(fg("#2a2f3d", "── ") .. fg(C.empty, "⇕ ") .. fg(C.faint, "zoom") .. fg(C.empty, " · ◉ ") .. fg(C.faint, "inspect")
		.. fg(C.empty, " · ↺ ") .. fg(C.faint, "reset") .. fg("#2a2f3d", " ──"))
	local divider = label("center")
	divider.forced_height = 9
	divider:set_markup("<span size='6000'>" .. fg("#2a2f3d", string.rep("┄ ", 40)) .. "</span>")
	api.widget = wibox.widget {
		asset_row, range_row, make_card(100, true), divider, make_card(86, false), footer,
		spacing = 7, layout = wibox.layout.fixed.vertical,
	}

	changed = function()
		if not open then return end
		local first, second = active_assets()
		local range = market.ranges[span]
		local changes = {}
		for i, asset in ipairs(market.assets) do
			local e = market.get(asset, range)
			changes[i] = e.series and e.series.change or nil
		end
		asset_selected(lead, changes)
		range_selected(span)
		for i, asset in ipairs({ first, second }) do
			local card, entry = cards[i], market.get(asset, range)
			local series, plot = entry.series, card.plot
			plot:set_series(series)
			plot.loading = entry.loading and not series
			if plot.loading then move(plot, function() return not plot.loading end) end
			plot:emit_signal("widget::redraw_needed")
			card.title:set_markup(fg(card.big and C.lavender or C.muted, card.big and "◆ " or "◇ ")
				.. (card.big and "<b>" .. fg(C.bright, asset.name) .. "</b>" or fg(C.text, asset.name))
				.. " " .. fg(C.empty, "‹" .. asset.symbol .. "›"))
			if series then
				local a, b = series.points[plot.first], series.points[plot.last]
				local pt = plot.point and series.points[plot.point]
				local change = 100 * ((pt or b).value / a.value - 1)
				local tone = change < 0 and C.red or C.green
				local chip = "<span background='" .. mix(C.bg, tone, .16) .. "'>" .. fg(tone, " " .. pct(change) .. " ") .. "</span>"
				local p = price(asset, (pt or b).value, pt ~= nil)
				card.value:set_markup((card.big and "<b>" .. fg(C.bright, p) .. "</b>" or fg(C.text, p)) .. " " .. chip)
				local date = range.date
				if plot.first > 1 or plot.last < #series.points then
					date = os.date("%Y%j", a.time) == os.date("%Y%j", b.time) and "%H:%M" or "%d %b %y"
				end
				local interval = series.interval and (series.interval .. " · ") or ""
				card.dates:set_markup(fg(C.empty, interval) .. fg(C.muted, pt and os.date("%d %b %y %H:%M", pt.time)
					or os.date(date, a.time) .. " → " .. os.date(date, b.time)))
				-- low ─── where the price sits in the range ─── high, as a little ascii slider
				local spread = plot.high - plot.low
				local at = spread > 0 and ((pt or b).value - plot.low) / spread or .5
				local W = 8
				local pos = math.floor(at * (W - 1) + .5) + 1
				local track = {}
				for k = 1, W do
					track[k] = k == pos and fg(C.bright, "●") or fg(k < pos and mix(C.red, "#000000", .5) or mix(C.green, "#000000", .5), "━")
				end
				card.status:set_markup(entry.failed and fg(C.yellow, "cached · offline")
					or (fg(mix(C.red, C.text, .45), price(asset, plot.low)) .. " " .. table.concat(track) .. " "
						.. fg(mix(C.green, C.text, .45), price(asset, plot.high))))
			else
				card.value:set_markup(fg(C.empty, "—"))
				card.dates:set_markup(fg(C.muted, entry.loading and "loading…" or "chart unavailable"))
				card.status:set_markup(fg(C.empty, " "))
			end
		end
	end

	local timer = gears.timer { timeout = 60, callback = request }
	function api.set_open(value)
		if value == open then return end
		open = value
		if value then request(); timer:start() else timer:stop() end
	end
	return api
end
