-- ── system warnings ───────────────────────────────────────────────────────────
-- Watches the machine and posts a notification when something needs attention. Warnings
-- pass the notification toggle's middle setting ("priority only"); critical ones are red.
--   cpu   hot (≥ 85°, critical ≥ 95°) · pegged (≥ 90% for a minute, names the top process)
--   gpu   hot (≥ 83°, critical ≥ 92°) · vram nearly full (≥ 90%)
--   ram   ≥ 80% (critical ≥ 93%, names the biggest process) · swap filling while ram is tight
--   disk  a mounted drive under 10% / 5 GB free (critical under 2 GB)
--   load  sustained load above twice the core count (the system is choking)
--   net   the connection dropped / came back
--   power battery low / critical while discharging (if there's a battery)
-- Each warning fires when it crosses its threshold, repeats at most every REPEAT seconds while
-- it lasts, and posts a quiet "back to normal" once it clears (hysteresis, so it can't flap).
-- Cards replace themselves in place (one per kind) instead of stacking.
local awful = require("awful")
local gears = require("gears")
local naughty = require("naughty")
local comp = require("configuration.wibox_components")
local C = comp.colors

local M = { active = {}, enabled = true }
local REPEAT = 600
local function read(path)
	local f = io.open(path); if not f then return nil end
	local s = f:read("*a"); f:close(); return s
end
local CORES = 0
for _ in (read("/proc/cpuinfo") or ""):gmatch("\nprocessor") do CORES = CORES + 1 end
CORES = math.max(1, CORES + 1)
local TEMP_PATH
for i = 0, 12 do
	local n = read("/sys/class/hwmon/hwmon" .. i .. "/name") or ""
	if n:match("k10temp") or n:match("coretemp") then TEMP_PATH = "/sys/class/hwmon/hwmon" .. i .. "/temp1_input" end
end
local BAT
for _, b in ipairs({ "BAT0", "BAT1", "BAT2" }) do
	if read("/sys/class/power_supply/" .. b .. "/capacity") then BAT = "/sys/class/power_supply/" .. b .. "/" break end
end

-- raise / clear one warning. level: nil (fine) | "warn" | "crit"
local function post(key, level, title, text)
	local a = M.active[key]
	local t = os.time()
	if level then
		local worse = not a or (level == "crit" and a.level ~= "crit")
		if worse or t - a.at >= REPEAT then
			M.active[key] = { level = level, at = t }
			if not M.enabled then return end
			naughty.notify({
				appname = "system", title = title, text = text, warning = true,
				urgency = level == "crit" and 2 or 1, timeout = level == "crit" and 0 or 10,
				freedesktop_hints = { ["x-dunst-stack-tag"] = "kono-warn-" .. key },
			})
		end
	elseif a then
		M.active[key] = nil
		if not M.enabled then return end
		naughty.notify({
			appname = "system", title = title, text = text, urgency = 0, timeout = 4,
			freedesktop_hints = { ["x-dunst-stack-tag"] = "kono-warn-" .. key },
		})
	end
end
-- a level from a value with hysteresis: rises at warn / crit, falls back below clear
local function level_of(key, v, warn, crit, clear)
	local a = M.active[key]
	if crit and v >= crit then return "crit" end
	if v >= warn then return "warn" end
	if a and v >= clear then return a.level == "crit" and "warn" or a.level end
	return nil
end
local function top_process(sort, done)
	awful.spawn.easy_async({ "ps", "-eo", "comm,rss,pcpu", "--sort=-" .. sort, "--no-headers" }, function(out)
		local name, rss, cpu = out:match("^%s*(%S+)%s+(%d+)%s+([%d%.]+)")
		done(name, tonumber(rss), tonumber(cpu))
	end)
end
local function gb(kb) return string.format("%.1f GB", kb / 1048576) end

-- ── samplers ──
local cpu_last, hot_since, load_since = nil, nil, nil
local function check_fast()
	-- cpu temperature
	local tr = TEMP_PATH and tonumber(read(TEMP_PATH) or "")
	if tr then
		local temp = tr / 1000
		local lv = level_of("cputemp", temp, 85, 95, 78)
		post("cputemp", lv, lv and string.format("CPU is %s · %.0f°C", lv == "crit" and "overheating" or "running hot", temp)
			or "CPU temperature is back to normal",
			lv and (lv == "crit" and "it may throttle or shut down — check the fans and what's running"
				or "heavy load or poor cooling") or string.format("%.0f°C", temp))
	end
	-- cpu usage, sustained
	local l = (read("/proc/stat") or ""):match("^cpu%s+([^\n]+)")
	if l then
		local v = {}
		for n in l:gmatch("%d+") do v[#v + 1] = tonumber(n) end
		local idle, total = (v[4] or 0) + (v[5] or 0), 0
		for _, n in ipairs(v) do total = total + n end
		if cpu_last and total > cpu_last[2] then
			local use = 100 * (1 - (idle - cpu_last[1]) / (total - cpu_last[2]))
			if use >= 90 then hot_since = hot_since or os.time() elseif use < 70 then hot_since = nil end
			local pegged = hot_since and os.time() - hot_since >= 60
			if pegged and not M.active.cpu then
				top_process("pcpu", function(name, _, pc)
					post("cpu", "warn", string.format("CPU pegged · %.0f%% for a minute", use),
						name and string.format("busiest: %s (%.0f%%)", name, math.floor(pc or 0)) or "")
				end)
			elseif not hot_since and M.active.cpu then
				post("cpu", nil, "CPU load is back to normal", string.format("%.0f%%", use))
			end
		end
		cpu_last = { idle, total }
	end
	-- memory / swap
	local mi = read("/proc/meminfo") or ""
	local function kb(k) return tonumber(mi:match(k .. ":%s+(%d+)")) end
	local tot, av, stt, sf = kb("MemTotal"), kb("MemAvailable"), kb("SwapTotal"), kb("SwapFree")
	if tot and av then
		local pct = 100 * (1 - av / tot)
		local lv = level_of("ram", pct, 80, 93, 75)
		local a = M.active.ram
		if lv and (not a or a.level ~= lv or os.time() - a.at >= REPEAT) then
			top_process("rss", function(name, rss)
				post("ram", lv, string.format("RAM at %.0f%% · %s of %s", pct, gb(tot - av), gb(tot)),
					(name and string.format("biggest: %s (%s)", name, gb(rss or 0)) or "")
						.. (lv == "crit" and " · close something before it starts swapping hard" or ""))
			end)
		elseif not lv and a then
			post("ram", nil, "RAM is back to normal", string.format("%.0f%% used", pct))
		end
		if stt and sf and stt > 0 then
			local sp = 100 * (1 - sf / stt)
			local lv2 = pct >= 75 and level_of("swap", sp, 60, 85, 45) or (M.active.swap and sp >= 45 and "warn" or nil)
			post("swap", lv2, lv2 and string.format("Swap at %.0f%% · %s", sp, gb(stt - sf)) or "Swap is back to normal",
				lv2 and "memory is tight: things will start to feel slow" or "")
		end
	end
	-- load
	local load1 = tonumber((read("/proc/loadavg") or ""):match("^(%S+)"))
	if load1 then
		if load1 > CORES * 2 then load_since = load_since or os.time() elseif load1 < CORES * 1.2 then load_since = nil end
		local choking = load_since and os.time() - load_since >= 120
		post("load", choking and "warn" or (M.active.load and load_since and "warn" or nil),
			choking and string.format("System overloaded · load %.1f", load1) or "System load is back to normal",
			choking and string.format("more than twice your %.0f threads have been busy for 2 minutes", CORES) or string.format("load %.1f", load1))
	end
	-- battery
	if BAT then
		local cap = tonumber(read(BAT .. "capacity") or "")
		local status = (read(BAT .. "status") or ""):match("%a+") or ""
		if cap then
			local lv = status == "Discharging" and (cap <= 5 and "crit" or cap <= 15 and "warn") or nil
			post("bat", lv, lv and string.format("Battery %s · %.0f%%", lv == "crit" and "critical" or "low", cap) or "Battery is charging",
				lv and "plug in soon" or string.format("%.0f%%", cap))
		end
	end
end

local net_state
local function check_slow()
	-- gpu (nvidia)
	awful.spawn.easy_async({ "nvidia-smi", "--query-gpu=temperature.gpu,memory.used,memory.total,name",
		"--format=csv,noheader,nounits" }, function(out)
		local tmp, mu, mt, name = out:match("(%d+),%s*(%d+),%s*(%d+),%s*([^\n]+)")
		if not tmp then return end
		tmp, mu, mt = tonumber(tmp), tonumber(mu), tonumber(mt)
		local lv = level_of("gputemp", tmp, 83, 92, 76)
		post("gputemp", lv, lv and string.format("GPU is %s · %.0f°C", lv == "crit" and "overheating" or "running hot", tmp)
			or "GPU temperature is back to normal", lv and name or string.format("%.0f°C", tmp))
		local vp = 100 * mu / math.max(1, mt)
		local lv2 = level_of("vram", vp, 90, 97, 80)
		post("vram", lv2, lv2 and string.format("VRAM at %.0f%% · %.1f of %.1f GB", vp, mu / 1024, mt / 1024) or "VRAM is back to normal",
			lv2 and "games / apps may stutter or fail to load textures" or string.format("%.0f%%", vp))
	end)
	-- disks
	awful.spawn.easy_async({ "df", "-B1", "--output=target,avail,size", "-x", "tmpfs", "-x", "devtmpfs", "-x", "squashfs",
		"-x", "overlay", "-x", "efivarfs" }, function(out)
		for target, avail, size in out:gmatch("\n(%S+)%s+(%d+)%s+(%d+)") do
			if target == "/" or target == "/home" or target:match("^/media/") or target:match("^/mnt/") then
				avail, size = tonumber(avail), tonumber(size)
				local free_pct = 100 * avail / math.max(1, size)
				local key = "disk" .. target
				local lv = avail < 2 * 1073741824 and "crit"
					or (free_pct < 10 or avail < 5 * 1073741824) and "warn"
					or (M.active[key] and (free_pct < 13 and avail < 7 * 1073741824) and M.active[key].level) or nil
				post(key, lv, lv and string.format("%s is almost full · %.1f GB free", target, avail / 1073741824)
					or (target .. " has room again"), lv and string.format("%.0f%% free of %.0f GB", free_pct, size / 1073741824) or "")
			end
		end
	end)
	-- network
	awful.spawn.easy_async({ "nmcli", "-t", "networking", "connectivity" }, function(out)
		local s = out:match("%a+")
		if not s then return end
		local down = s == "none"
		if net_state ~= nil and down ~= net_state then
			post("net", down and "warn" or nil, down and "Network connection lost" or "Back online",
				down and "no route to the internet" or "connection restored")
		end
		net_state = down
	end)
end

gears.timer({ timeout = 5, autostart = true, call_now = false, callback = check_fast })
gears.timer({ timeout = 30, autostart = true, call_now = false, callback = check_slow })
gears.timer.start_new(8, function() check_slow(); return false end)

-- (testing: show what each kind looks like)
function M.demo()
	naughty.notify({ appname = "system", title = "RAM at 86% · 6.6 GB of 7.7 GB", text = "biggest: chrome (2.1 GB)",
		warning = true, urgency = 1, timeout = 10, freedesktop_hints = { ["x-dunst-stack-tag"] = "kono-warn-demo1" } })
	naughty.notify({ appname = "system", title = "CPU is overheating · 96°C",
		text = "it may throttle or shut down — check the fans and what's running", warning = true, urgency = 2,
		timeout = 10, freedesktop_hints = { ["x-dunst-stack-tag"] = "kono-warn-demo2" } })
end

return M
