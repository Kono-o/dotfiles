local gears = require("gears")
local wibox = require("wibox")
local market = require("configuration.market_data")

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
		rgb(cr, "#101018")
		cr:rectangle(0, 0, width, h)
		cr:fill()
		rgb(cr, C.empty, .28)
		cr:set_line_width(1)
		for i = 1, 3 do
			local y = math.floor(i * h / 4) + .5
			for x = 5, width - 5, 6 do cr:move_to(x, y); cr:line_to(x + 2, y) end
		end
		cr:stroke()
		local series = self.series
		if not series or width < 12 then return end
		local points = series.points
		local first, last = self.first, self.last
		local start = points[first].time
		local duration = points[last].time - start
		local spread = self.high - self.low
		local function position(i, w)
			return duration > 0 and 5 + (w - 10) * (points[i].time - start) / duration or w / 2
		end
		local function coords(i)
			local y = spread > 0 and h - 6 - (h - 12) * (points[i].value - self.low) / spread or h / 2
			return position(i, width), y
		end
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
		if first < last then
			trace()
			cr:line_to(position(last, width), h - 1)
			cr:line_to(position(first, width), h - 1)
			cr:close_path()
			rgb(cr, tone, .12); cr:fill()
			trace()
			rgb(cr, tone); cr:set_line_width(1.4); cr:stroke()
		end
		local x, y = coords(self.point or last)
		if self.point then
			rgb(cr, C.lavender, .65)
			cr:set_line_width(1)
			cr:move_to(x, 2); cr:line_to(x, h - 2); cr:stroke()
		end
		rgb(cr, self.point and C.lavender or tone)
		cr:rectangle(x - 2, y - 2, 4, 4)
		cr:fill()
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
		return wibox.widget { font = font, align = align or "left", ellipsize = "end", widget = wibox.widget.textbox }
	end
	local function horizontal(left, right)
		local row = wibox.layout.align.horizontal()
		row:set_left(left)
		row:set_right(right)
		return row
	end
	local function tab_row(items, callback)
		local nodes = {}
		local row = wibox.widget { spacing = 5, layout = wibox.layout.flex.horizontal }
		for i, item in ipairs(items) do
			local tb = label("center")
			local tile = wibox.widget { tb, widget = wibox.container.background }
			tile:connect_signal("button::press", function(_, _, _, button) if button == 1 then callback(i) end end)
			row:add(tile)
			nodes[i] = { tb = tb, tile = tile, title = item.label }
		end
		return row, function(active)
			for i, n in ipairs(nodes) do
				n.tile.bg = i == active and "#241c40" or "#101018"
				n.tb:set_markup(fg(i == active and C.lavender or C.muted, "[" .. n.title .. "]"))
			end
		end
	end

	local changed
	local cards = {}
	local function make_card(height)
		local title, value, dates, status = label(), label("right"), label(), label("right")
		local plot = chart(C, height, function() changed() end)
		local card = wibox.widget {
			horizontal(title, value), plot, horizontal(dates, status), spacing = 3, layout = wibox.layout.fixed.vertical,
		}
		cards[#cards + 1] = { title = title, value = value, dates = dates, status = status, plot = plot }
		return card
	end
	local function active_assets()
		return market.assets[lead], market.assets[lead == 2 and 1 or 2]
	end
	local function request()
		if not open then return end
		local first, second = active_assets()
		local range = market.ranges[span]
		market.fetch(first, range, changed)
		market.fetch(second, range, changed)
		changed()
	end
	local function select(key, i)
		if key == "asset" and i == lead or key == "range" and i == span then return end
		if key == "asset" then lead = i else span = i end
		for _, card in ipairs(cards) do card.plot:set_series(nil) end
		request()
	end
	local asset_row, asset_selected = tab_row(market.assets, function(i) select("asset", i) end)
	local range_row, range_selected = tab_row(market.ranges, function(i) select("range", i) end)
	local footer = label()
	footer:set_markup(fg(C.muted, "Scroll to zoom · click to inspect · right-click to reset"))
	api.widget = wibox.widget {
		asset_row, range_row, make_card(96), make_card(82), footer,
		spacing = 8, layout = wibox.layout.fixed.vertical,
	}

	changed = function()
		if not open then return end
		local first, second = active_assets()
		local range = market.ranges[span]
		asset_selected(lead)
		range_selected(span)
		for i, asset in ipairs({ first, second }) do
			local card, entry = cards[i], market.get(asset, range)
			local series, plot = entry.series, card.plot
			plot:set_series(series)
			plot:emit_signal("widget::redraw_needed")
			card.title:set_markup(fg(C.lavender, "▪ " .. asset.name))
			if series then
				local a, b = series.points[plot.first], series.points[plot.last]
				local pt = plot.point and series.points[plot.point]
				local change = 100 * ((pt or b).value / a.value - 1)
				local sign = change >= 0 and "+" or ""
				card.value:set_markup(fg(C.bright, price(asset, (pt or b).value, pt ~= nil)) .. "  "
					.. fg(change < 0 and C.red or C.green, sign .. string.format("%.2f%%", change)))
				local date = range.date
				if plot.first > 1 or plot.last < #series.points then
					date = os.date("%Y%j", a.time) == os.date("%Y%j", b.time) and "%H:%M" or "%d %b %y"
				end
				local interval = series.interval and (series.interval .. " · ") or ""
				card.dates:set_markup(fg(C.muted, interval .. (pt and os.date("%d %b %y %H:%M", pt.time)
					or os.date(date, a.time) .. " → " .. os.date(date, b.time))))
				card.status:set_markup(fg(C.muted, entry.failed and "cached · offline"
					or ("L " .. price(asset, plot.low) .. "  H " .. price(asset, plot.high))))
			else
				card.value:set_markup(fg(C.muted, "—"))
				card.dates:set_markup(fg(C.muted, entry.loading and "Loading chart…" or "Chart unavailable"))
				card.status:set_markup("")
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
