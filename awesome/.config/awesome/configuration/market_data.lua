local awful = require("awful")
local GLib = require("lgi").GLib
local json = require("lain.util.dkjson")
local has_lpeg, fast_json = pcall(json.use_lpeg)
local decode = has_lpeg and fast_json.decode or json.decode

local M = {
	assets = {
		{ id = "btc", label = "BTC", name = "Bitcoin", symbol = "BTC-USD", unit = "$" },
		{ id = "inr", label = "USD/INR", name = "USD to INR", symbol = "INR=X", unit = "₹" },
		{ id = "gold", label = "Gold", name = "Gold futures", symbol = "GC=F", unit = "$" },
		{ id = "nifty", label = "Nifty", name = "Nifty 50", symbol = "^NSEI", unit = "" },
		{ id = "sp", label = "S&P", name = "S&P 500", symbol = "^GSPC", unit = "" },
	},
	ranges = {
		{ label = "1D", range = "1d", interval = "1m", ttl = 180, date = "%H:%M" },
		{ label = "1W", seconds = 7 * 86400, interval = "5m", ttl = 300, date = "%d %b" },
		{ label = "1M", range = "1mo", interval = "15m", ttl = 600, date = "%d %b" },
		{ label = "YTD", year_to_date = true, interval = "1h", ttl = 600, date = "%d %b" },
		-- Yahoo's "max" query coarsens some assets to monthly or quarterly bars.
		{ label = "All time", since = -1325635200, interval = "1d", ttl = 1800, date = "%b %Y" },
	},
}

local cache = {}
local fetch_script = require("gears.filesystem").get_configuration_dir() .. "scripts/market_history.py"
local function escape(s)
	return (s:gsub("[^%w%-._~]", function(c) return string.format("%%%02X", c:byte()) end))
end

function M.parse(body)
	local ok, data = pcall(decode, body)
	if not ok or type(data) ~= "table" then return end
	local chart = data.chart
	local result = type(chart) == "table" and type(chart.result) == "table" and chart.result[1]
	if type(result) ~= "table" or type(result.timestamp) ~= "table" or type(result.indicators) ~= "table" then return end
	local q = result.indicators.quote
	local closes = type(q) == "table" and type(q[1]) == "table" and q[1].close
	if type(closes) ~= "table" then return end
	local points, low, high = {}, math.huge, -math.huge
	for i, stamp in ipairs(result.timestamp) do
		local value = closes[i]
		if type(stamp) == "number" and type(value) == "number" and value > 0 and value < math.huge then
			if #points == 0 or stamp > points[#points].time then
				points[#points + 1] = { time = stamp, value = value }
				low, high = math.min(low, value), math.max(high, value)
			end
		end
	end
	local first, last = points[1], points[#points]
	if not first then return end
	local interval = type(result.meta) == "table" and result.meta.dataGranularity
	return {
		points = points, low = low, high = high, change = 100 * (last.value / first.value - 1),
		interval = type(interval) == "string" and interval or nil,
	}
end

function M.get(asset, range)
	local key = asset.id .. ":" .. range.label
	if not cache[key] then cache[key] = {} end
	return cache[key]
end

function M.fetch(asset, range, done)
	local entry = M.get(asset, range)
	local now = os.time()
	if entry.loading or entry.at and now - entry.at < range.ttl
		or entry.retry and now < entry.retry then return end
	entry.loading = true
	local span = range.seconds
	if range.label == "1D" and asset.id == "btc" then span = 86400 end
	local since = span and now - span or range.since
	if range.year_to_date then
		since = GLib.DateTime.new_utc(tonumber(os.date("!%Y", now)), 1, 1, 0, 0, 0):to_unix()
	end
	local query = since and string.format("period1=%d&period2=%d", since, now) or ("range=" .. range.range)
	local function request(host, alternate)
		local url = "https://" .. host .. ".finance.yahoo.com/v8/finance/chart/" .. escape(asset.symbol)
			.. "?" .. query .. "&interval=" .. range.interval
		local function complete(body, _, _, code)
			local series = code == 0 and M.parse(body)
			if not series and alternate then request("query2", false); return end
			entry.loading, entry.failed = false, not series
			if series then entry.series, entry.at, entry.retry = series, os.time(), nil
			else entry.retry = os.time() + 60 end
			done()
		end
		local pid = awful.spawn.easy_async({ "/usr/bin/python3", fetch_script, url }, complete)
		if type(pid) ~= "number" then complete("", "", "exit", 1) end
	end
	request("query1", true)
end

return M
