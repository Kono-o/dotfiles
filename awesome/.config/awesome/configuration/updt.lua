-- ── updt: system updates (Mod4+Shift+U, or the tray's updt tile) ─────────────────────────
-- What's installed and what's waiting, and the updates themselves, without leaving the desktop:
--
--    system ───────────────────────────────────────
--   distro    linux mint 21.3 · virginia
--   kernel    5.15.0-208 · latest
--   driver    nvidia 580.196 · up to date
--   firmware  no devices
--   updated   2 h ago · lists 5 h old
--    updates ───────────────────────────────── 33
--   [░ 󰏖 apt        31 · 31 security            ░]   ← sources: rows like the launcher's
--   [░  flatpak     2                          ░]
--   [░  snap        up to date                 ░]
--     dbus             1.12.20-2u4.1 → 4.2   sec      the selected source's packages
--   [▒  check ▒]           [▒  update all ▒]
--   [██████▓░░░░░░░░] 43%  apt · unpacking dbus
--
-- Checking needs no root (apt's lists are refreshed daily by the system; "check" refreshes them
-- now, through pkexec). Updating goes through pkexec once (scripts/updt-root.sh), which streams
-- progress back. In the background it looks every few hours and says when there's something new.
local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local naughty = require("naughty")
local lgi = require("lgi")
local GLib = lgi.GLib
local comp = require("configuration.wibox_components")
local CU = require("configuration.color_util")
local snd = require("configuration.sound")
local C, fg, esc, FONT, ic = comp.colors, comp.fg, comp.esc, comp.font, comp.ic
local lerp = comp.helpers.lerp_hex

local M = {}
local ROOT = gears.filesystem.get_configuration_dir() .. "scripts/updt-root.sh"
local CACHE = gears.filesystem.get_cache_dir() .. "updt_seen"
local function now() return GLib.get_monotonic_time() / 1e6 end
local function clamp01(x) return x < 0 and 0 or x > 1 and 1 or x end
local function chars(s)
	local t = {}
	for _, c in utf8.codes(s) do t[#t + 1] = utf8.char(c) end
	return t
end
local function cut(s, n) -- plain text, at most n cells (… when cut)
	local cs = chars(s)
	if #cs <= n then return s end
	return table.concat(cs, "", 1, math.max(1, n - 1)) .. "…"
end
-- "1.12.20-2ubuntu4.1" → "1.12.20-2ubuntu4.2" shows as  1.12.20-2ubuntu4.1 → …4.2
local function vdiff(old, new)
	if old == "" then return new end
	local i = 1
	while i <= #old and i <= #new and old:sub(i, i) == new:sub(i, i) do i = i + 1 end
	-- back up to the start of the differing piece (after a . - ~ + : separator)
	local j = i
	while j > 1 and not new:sub(j - 1, j - 1):match("[%.%-~%+:]") do j = j - 1 end
	if j <= 4 then return new end
	return "…" .. new:sub(j)
end
local function pad(s, n) local k = #chars(s); return k >= n and s or s .. string.rep(" ", n - k) end
local function ago(t)
	if not t then return "never" end
	local d = os.time() - t
	if d < 90 then return "just now" end
	if d < 3600 then return math.floor(d / 60) .. " min ago" end
	if d < 86400 * 2 then return math.floor(d / 3600) .. " h ago" end
	return math.floor(d / 86400) .. " days ago"
end

local probe = wibox.widget({ font = FONT, text = string.rep("x", 20), widget = wibox.widget.textbox })
local CHW, LH = probe:get_preferred_size(screen.primary)
CHW = CHW / 20
local CELLS = 54 -- the window's text width
local RULE = "#3a4252"
local SPIN = { "⠋", "⠙", "⠹", "⠸", "⠼", "⠴", "⠦", "⠧", "⠇", "⠏" }
local SRC = {
	{ key = "apt", name = "apt", icon = "\u{f487}", col = C.cyan },
	{ key = "flatpak", name = "flatpak", icon = "\u{f1b2}", col = C.lavender },
	{ key = "snap", name = "snap", icon = "\u{f1b3}", col = C.peach },
}
local SRC_BY = {}
for _, s in ipairs(SRC) do SRC_BY[s.key] = s end

-- ── what we know ──
local D = {
	distro = nil, kernel = nil, kernel_new = nil, kernel_installed = nil,
	driver = nil, driver_upd = false, fw = nil,
	last_upd = nil, last_chk = nil, reboot = false,
	src = { apt = nil, flatpak = nil, snap = nil }, -- lists of { name, old, new, tag } (nil = not known yet)
	loading = {}, err = {},
}
local job -- the running update / refresh: { kind, stage, pct, line, t0, sim }
local last_result -- { ok, text, t }
local sel = 1 -- selected source row

local box, render -- (below)
local function redraw() if box and box.visible then render() end end

local function read(path)
	local f = io.open(path)
	if not f then return nil end
	local s = f:read("*a"); f:close()
	return s
end

-- distro / kernel / reboot / dates: cheap, read directly
local function read_local()
	local os_rel = read("/etc/os-release") or ""
	local name = os_rel:match('\nNAME="([^"]+)"') or os_rel:match('^NAME="([^"]+)"') or "linux"
	local ver = os_rel:match('\nVERSION_ID="([^"]+)"') or ""
	local code = os_rel:match('\nVERSION_CODENAME=([%w]+)') or ""
	D.distro = (name .. " " .. ver):lower() .. (code ~= "" and (" · " .. code) or "")
	D.kernel = (read("/proc/sys/kernel/osrelease") or ""):gsub("%s+$", ""):gsub("%-generic$", "")
	D.reboot = gears.filesystem.file_readable("/var/run/reboot-required")
end

local function async(cmd, cb) awful.spawn.easy_async_with_shell(cmd, function(out, _, _, code) cb(out or "", code) end) end

local function fetch_dates()
	-- the last time packages were upgraded (apt's history), and when its lists were refreshed
	async([[grep -B4 '^Upgrade:' /var/log/apt/history.log 2>/dev/null | grep '^Start-Date' | tail -1;
		stat -c %Y /var/lib/apt/lists/partial 2>/dev/null || stat -c %Y /var/lib/apt/lists]], function(out)
		local y, mo, d, h, mi, s = out:match("Start%-Date:%s*(%d+)%-(%d+)%-(%d+)%s+(%d+):(%d+):(%d+)")
		if y then D.last_upd = os.time({ year = y, month = mo, day = d, hour = h, min = mi, sec = s }) end
		local st = out:match("\n(%d+)%s*$") or out:match("^(%d+)%s*$")
		D.last_chk = tonumber(st)
		redraw()
	end)
	async("ls -1 /boot/vmlinuz-* 2>/dev/null | sed 's#.*/vmlinuz-##; s#-generic##' | sort -V | tail -1", function(out)
		local k = out:match("(%S+)")
		D.kernel_installed = k
		redraw()
	end)
end

local function fetch_driver()
	async("command -v nvidia-smi >/dev/null && nvidia-smi --query-gpu=driver_version --format=csv,noheader 2>/dev/null | head -1", function(out)
		local v = out:match("(%S+)")
		if v then D.driver = "nvidia " .. v; redraw(); return end
		-- no nvidia: the kernel driver of the first display controller
		async("lspci -k 2>/dev/null | grep -A3 -Ei 'vga|3d' | grep -m1 'Kernel driver in use' | sed 's/.*: //'", function(o2)
			D.driver = o2:match("(%S+)") or "—"
			redraw()
		end)
	end)
end

local function fetch_fw()
	async("command -v fwupdmgr >/dev/null || exit 3; timeout 20 fwupdmgr get-updates --json 2>/dev/null", function(out, code)
		if code == 3 then D.fw = "—"
		elseif out:match('"Devices"%s*:%s*%[%s*%]') or out == "" then D.fw = "no devices"
		else
			local n = 0
			for _ in out:gmatch('"Releases"') do n = n + 1 end
			D.fw = n > 0 and (n .. (n == 1 and " update" or " updates")) or "up to date"
		end
		redraw()
	end)
end

local function fetch_apt(done)
	D.loading.apt = true; redraw()
	async("LC_ALL=C apt list --upgradable 2>/dev/null", function(out)
		local list = {}
		D.kernel_new, D.driver_upd = nil, false
		for line in out:gmatch("[^\n]+") do
			local name, origin, new, arch, old = line:match("^([^/]+)/(%S+)%s+(%S+)%s+(%S+)%s+%[upgradable from: ([^%]]+)%]")
			if name then
				if arch ~= "amd64" and arch ~= "all" then name = name .. ":" .. arch end
				local tag = origin:find("security") and "sec" or nil
				if name:match("^linux%-image") or name:match("^linux%-generic") or name:match("^linux%-headers%-generic") then
					tag = "kernel"
					if name:match("^linux%-image%-generic") or name:match("^linux%-generic") then D.kernel_new = new end
				elseif name:match("^nvidia%-") or name:match("^libnvidia%-") or name:match("^xserver%-xorg%-video%-nvidia") then
					tag, D.driver_upd = "driver", true
				end
				list[#list + 1] = { name = name, old = old, new = new, tag = tag }
			end
		end
		-- kernels and drivers first, then security, then the rest (alphabetical)
		local rank = { kernel = 0, driver = 1, sec = 2 }
		table.sort(list, function(a, b)
			local ra, rb = rank[a.tag] or 3, rank[b.tag] or 3
			if ra ~= rb then return ra < rb end
			return a.name < b.name
		end)
		D.src.apt, D.loading.apt = list, nil
		redraw()
		if done then done() end
	end)
end

local function fetch_flatpak(done)
	if not gears.filesystem.file_executable("/usr/bin/flatpak") then D.src.flatpak = false; if done then done() end; return end
	D.loading.flatpak = true; redraw()
	-- (system and user installations separately: the user one updates without root)
	async("flatpak remote-ls --updates --system --columns=application,version 2>/dev/null | sed 's/^/S\t/';"
		.. "flatpak remote-ls --updates --user --columns=application,version 2>/dev/null | sed 's/^/U\t/'", function(out)
		local list = {}
		for line in out:gmatch("[^\n]+") do
			local scope, app, ver = line:match("^(%u)\t([^\t]+)\t?(.*)$")
			if app and app ~= "" then
				local short = app:gsub("^org%.", ""):gsub("^com%.", ""):gsub("^io%.", "")
				list[#list + 1] = { name = short, old = "", new = ver ~= "" and ver or "new", tag = scope == "U" and "user" or nil, user = scope == "U" }
			end
		end
		D.src.flatpak, D.loading.flatpak = list, nil
		redraw()
		if done then done() end
	end)
end

local function fetch_snap(done)
	if not gears.filesystem.file_executable("/usr/bin/snap") then D.src.snap = false; if done then done() end; return end
	D.loading.snap = true; redraw()
	async("LC_ALL=C snap refresh --list 2>&1", function(out)
		local list = {}
		for line in out:gmatch("[^\n]+") do
			local name, ver = line:match("^(%S+)%s+(%S+)%s+%d+")
			if name and name ~= "Name" then list[#list + 1] = { name = name, old = "", new = ver } end
		end
		D.src.snap, D.loading.snap = list, nil
		redraw()
		if done then done() end
	end)
end

local function count()
	local n = 0
	for _, s in ipairs(SRC) do if D.src[s.key] then n = n + #D.src[s.key] end end
	return n
end

-- everything, then (in the background) a note if there's more waiting than last time
local function seen() return tonumber((read(CACHE) or ""):match("%d+")) or 0 end
local function notify_if_new()
	local n = count()
	if n > seen() and not (box and box.visible) then
		local sec = 0
		for _, it in ipairs(D.src.apt or {}) do if it.tag == "sec" then sec = sec + 1 end end
		naughty.notify({
			app_name = "updt", title = n .. (n == 1 and " update available" or " updates available"),
			text = (sec > 0 and (sec .. " security · ") or "") .. (D.kernel_new and "new kernel · " or "") .. "open updt to install",
			icon = nil,
		})
	end
	local f = io.open(CACHE, "w")
	if f then f:write(tostring(n)); f:close() end
end
function M.check(quiet_flatpak)
	read_local()
	fetch_dates()
	if not D.driver then fetch_driver() end
	if not D.fw then fetch_fw() end
	local left = 3
	local function one() left = left - 1; if left == 0 then M.last_check = os.time(); if M.on_count then M.on_count(count()) end end end
	fetch_apt(one)
	fetch_snap(one)
	if quiet_flatpak and D.src.flatpak ~= nil then one() else fetch_flatpak(one) end -- (flatpak's check is the heavy one)
end
function M.count() return count() end

-- ── running the updates ──
local function stage_label(s) return ({ refresh = "refreshing lists", apt = "apt", flatpak = "flatpak", snap = "snap", user = "flatpak (user)" })[s] or s end
local function finish(ok, text)
	last_result = { ok = ok, text = text, t = now() }
	job = nil
	snd.play(ok and "toggle_on" or "error")
	D.src = { apt = D.src.apt, flatpak = D.src.flatpak, snap = D.src.snap }
	M.check()
	if not (box and box.visible) then
		naughty.notify({ app_name = "updt", title = ok and "updates installed" or "update stopped", text = text })
	end
	redraw()
end
-- ── running the updates (as root, through sudo, with the password typed into updt itself) ──
-- the root script writes its progress to a log file and updt follows it: a run carries on (and is
-- picked up again) if awesome restarts meanwhile, and a lock in the script means one run at a time
local Gio = lgi.Gio
local LOG, SIMLOG = "/var/log/updt.log", "/tmp/updt-sim.log"
local USER = os.getenv("USER") or "you"
M.auth = nil -- the password prompt while it's up: { what, sim, buf, err_t, checking }

local function plan_of(args, user_flatpak)
	local plan = { "refresh" }
	for _, a in ipairs(args) do
		if a == "apt" or a == "aptsec" then plan[#plan + 1] = "apt"
		elseif a == "flatpak" or a == "snap" then plan[#plan + 1] = a end
	end
	if user_flatpak then plan[#plan + 1] = "user" end
	return plan
end
local function set_pct(local_pct)
	local i = 1
	for k, p in ipairs(job.plan) do if p == job.stage then i = k end end
	job.pct = ((i - 1) + clamp01(local_pct / 100)) / #job.plan * 100
end
local function parse(l)
	local st = l:match("^::stage (%S+)")
	if st then job.stage = st; job.line = stage_label(st); set_pct(0)
	elseif l:match("^::done") then
		local s, rc = l:match("^::done (%S+) (%d+)")
		if rc and rc ~= "0" then job.failed = (job.failed or "") .. s .. " failed (" .. rc .. ") " end
		set_pct(100)
	elseif l:match("^::plan ") then
		local args = {}
		for a in l:sub(8):gmatch("%S+") do args[#args + 1] = a end
		job.plan = plan_of(args, job.user_flatpak)
		job.kind = l:find("refresh%-only") and "refresh" or "update"
	elseif l:match("^pmstatus:") then
		local _, pct, desc = l:match("^pmstatus:([^:]*):([%d%.]+):(.*)$")
		if pct then set_pct(40 + tonumber(pct) * 0.6); job.line = (desc or ""):lower() end
	elseif l:match("^dlstatus:") then
		local pct, desc = l:match("^dlstatus:[^:]*:([%d%.]+):(.*)$")
		if pct then set_pct(tonumber(pct) * 0.4); job.line = (desc or ""):lower() end
	elseif not l:match("^::") or l:match("^::line") then
		local txt = l:gsub("^::line%s?", "")
		-- (a simulation: count apt's Inst / Conf lines for a believable bar)
		local total = txt:match("^(%d+) upgraded")
		if total then job.total = tonumber(total) end
		if job.sim and (txt:match("^Inst ") or txt:match("^Conf ")) and (job.total or 0) > 0 then
			job.inst = (job.inst or 0) + 1
			set_pct(job.inst / (job.total * 2) * 100)
			txt = txt:gsub("%s*[%[%(].*$", "")
		end
		if txt:match("%S") and not txt:match("^tail:") then job.line = txt end
	end
end
local function user_stage(after)
	if not job.user_flatpak then after(true); return end
	job.stage, job.line = "user", "updating your flatpaks"
	set_pct(0); redraw()
	awful.spawn.with_line_callback(job.sim and { "flatpak", "remote-ls", "--updates", "--user" }
		or { "flatpak", "update", "-y", "--noninteractive", "--user" }, {
		stdout = function(l) if job then job.line = l; redraw() end end,
		exit = function(_, code) after(code == 0) end,
	})
end
local function end_job(rc)
	if not job or job.ended then return end
	job.ended = true
	if job.tail_pid then awesome.kill(job.tail_pid, 15) end
	if job.kind == "refresh" then finish(rc == 0 and not job.failed, rc == 0 and "package lists refreshed" or "refresh failed"); return end
	user_stage(function(ok2)
		if job.failed or rc ~= 0 or not ok2 then finish(false, job.failed or ("stopped (" .. tostring(rc) .. ")"))
		else finish(true, job.sim and "simulated: nothing was changed" or "everything's up to date") end
	end)
end
-- follow the log (from the run with this id; or, picking a run up again, from the top)
local function follow(path, run_id)
	local started = run_id == nil
	job.tail_pid = awful.spawn.with_line_callback({ "tail", "-n", "+1", "-F", path }, {
		stdout = function(l)
			if not job or job.ended then return end
			if not started then started = (l == "::run " .. run_id); return end
			local rc = l:match("^::exit (%d+)")
			if rc then end_job(tonumber(rc)); return end
			parse(l)
			redraw()
		end,
	})
end

-- sudo, fed the password on its stdin (never on a command line, never written anywhere)
local function sudo(argv, pw, cb)
	local full = { "sudo", "-S", "-p", "" }
	for _, a in ipairs(argv) do full[#full + 1] = a end
	-- (awesome's own spawn, not Gio.Subprocess: GLib's child watch puts SIGCHLD back to the
	-- default when it's done with it, and awesome then never hears about any child exiting again)
	local pid, _, stdin_fd = awesome.spawn(full, false, true, false, false, function(reason, code)
		cb(reason == "exit" and code or -1)
	end)
	if type(pid) ~= "number" or not stdin_fd then cb(-1); return end
	local stdin = Gio.UnixOutputStream.new(stdin_fd, true)
	stdin:write_all((pw or "") .. "\n")
	stdin:close()
end

-- the job's arguments for what was asked
local function args_for(what)
	local args, user_flatpak = {}, false
	if what == "refresh" then args = { "--refresh-only" }
	else
		for _, k in ipairs(what) do
			if k == "flatpak" then
				local sys = false
				for _, it in ipairs(D.src.flatpak or {}) do if it.user then user_flatpak = true else sys = true end end
				if sys then args[#args + 1] = "flatpak" end
			else args[#args + 1] = k end
		end
	end
	return args, user_flatpak
end
local function start(what, sim, pw)
	local args, user_flatpak = args_for(what)
	local id = tostring(os.time()) .. tostring(math.random(100000))
	job = { kind = what == "refresh" and "refresh" or "update", stage = "refresh", pct = 0, line = "starting",
		t0 = now(), sim = sim, user_flatpak = user_flatpak, plan = plan_of(args, user_flatpak) }
	local argv = { "bash", ROOT, "--id", id }
	if sim then argv[#argv + 1] = "--simulate" end
	for _, a in ipairs(args) do argv[#argv + 1] = a end
	follow(sim and SIMLOG or LOG, id)
	local function done(code)
		if not job then return end
		if code == 3 then -- another run holds the lock: follow that one instead
			if job.tail_pid then awesome.kill(job.tail_pid, 15) end
			job.line, job.failed = "another update is running: following it", nil
			follow(sim and SIMLOG or LOG, nil)
		elseif code ~= 0 and not job.ended then
			gears.timer.start_new(1.5, function() if job and not job.ended then end_job(code) end; return false end)
		end
	end
	if sim then
		awful.spawn.easy_async(argv, function(_, _, _, code) done(code) end)
	else
		sudo(argv, pw, done)
	end
	snd.play("click")
	redraw()
end

-- what = list of source keys, or "refresh"; asks for the password first (not for a simulation)
local function run(what, sim)
	if job or M.auth then return end
	if sim then start(what, true); return end
	M.auth = { what = what, buf = "", t = now() }
	snd.play("peek", 0.05)
	redraw()
end
function M.auth_key(key, mods)
	local a = M.auth
	if not a or a.checking then return true end
	if key == "Escape" then M.auth = nil; snd.play("close"); redraw(); return true end
	if key == "BackSpace" then a.buf = a.buf:sub(1, (utf8.offset(a.buf, -1) or 1) - 1); redraw(); return true end
	if key == "Return" or key == "KP_Enter" then
		if a.buf == "" then return true end
		a.checking = true
		redraw()
		local pw = a.buf
		a.buf = string.rep("•", utf8.len(pw) or #pw) -- (only the dots stay on screen while it checks)
		-- check it first (sudo -v), so a typo says so here, before anything starts
		sudo({ "-k", "-v" }, pw, function(code)
			if code == 0 then
				local what = a.what
				M.auth = nil
				start(what, false, pw)
			else
				a.checking, a.buf, a.err_t, a.tries = false, "", now(), (a.tries or 0) + 1
				snd.play("error")
			end
			pw = nil
			redraw()
		end)
		return true
	end
	if key == "space" then key = " " end
	if utf8.len(key) == 1 then a.buf = a.buf .. key; a.err_t = nil; snd.play("type", 0.01); redraw() end
	return true
end

function M.update(keys, simulate)
	if not keys then
		keys = {}
		for _, s in ipairs(SRC) do if D.src[s.key] and #D.src[s.key] > 0 then keys[#keys + 1] = s.key end end
	end
	if #keys == 0 then snd.play("tick"); return end
	run(keys, simulate or M.simulate)
end
function M.refresh(simulate) run("refresh", simulate or M.simulate) end

-- after an awesome restart: a run still going? pick it up
gears.timer.delayed_call(function()
	local s = read(LOG)
	if not s or s:match("::exit %d+") then return end
	local pid = s:match("::pid (%d+)")
	if not (pid and gears.filesystem.dir_readable("/proc/" .. pid)) then return end
	job = { kind = "update", stage = "refresh", pct = 0, line = "picking the running update back up", t0 = now(), plan = { "refresh", "apt" } }
	follow(LOG, nil)
end)

-- ── the window ──
-- the desktop's ascii list style:  title ───── headers, [░ … ░] rows (lit on hover / selection),
-- [▒ … ▒] tabs and buttons, [████░░] bars. Same width as runr / clip; opens where the tray does.
local BOX_W = require("configuration.launcher").window_size()
CELLS = math.floor((BOX_W - 28 - 4) / CHW)
local W_PX = BOX_W - 28
local BIG = "JetBrainsMono Nerd Font ExtraBold 20"
local function tb(h)
	return wibox.widget({ font = FONT, valign = "center", forced_height = h, widget = wibox.widget.textbox })
end
local function big(s, col) return "<span font_desc='" .. BIG .. "' foreground='" .. col .. "'>" .. s .. "</span>" end
local function header(icon, col, title, right, right_len)
	local left = ic(icon, col) .. "  " .. fg(C.bright, "<b>" .. title .. "</b>") .. " "
	local used = 2 + 2 + #chars(title) + 1 + (right and ((right_len or 0) + 1) or 0)
	return left .. fg(RULE, string.rep("─", math.max(2, CELLS - used))) .. (right and (" " .. right) or "")
end
local function fresh_col(t)
	if not t then return C.empty end
	local h = (os.time() - t) / 3600
	return h < 26 and C.green or h < 24 * 4 and C.yellow or C.red
end
local SH = { "░", "▒", "▓" }
-- a row: [░ left ……… right ░] in its colour; hover / on light it up (the launcher's rows)
local function row(col, click, centred)
	local t = { col = col, hover = 0, on = 0, anim = { _fps = 60 } }
	t.lb, t.rb, t.left, t.right = tb(LH), tb(LH), tb(LH), tb(LH)
	t.right.align = "right"
	if centred then t.left.align = "center" end
	t.w = wibox.widget({
		{ { t.lb, t.left, spacing = 4, layout = wibox.layout.fixed.horizontal }, centred and nil or nil,
			{ t.right, t.rb, spacing = 4, layout = wibox.layout.fixed.horizontal },
			expand = "inside", layout = wibox.layout.align.horizontal },
		widget = wibox.container.background,
	})
	if centred then
		t.w = wibox.widget({ { t.lb, t.left, t.rb, expand = "inside", layout = wibox.layout.align.horizontal },
			widget = wibox.container.background })
	end
	function t.paint(lf, rf)
		if lf then t.lf, t.rf = lf, rf end
		local p = math.max(t.on, t.hover * 0.55)
		local rich, hot = CU.rich(t.col), CU.hot(t.col)
		local cur = lerp(rich, hot, p)
		t.w.bg = lerp(C.bg, cur, CU.FILL_REST + (CU.FILL_HOVER - CU.FILL_REST) * p)
		local sh = SH[math.min(3, 1 + math.floor(p * 2.999))]
		local sc = lerp(lerp(rich, "#000000", CU.SHADE_DIM), hot, p)
		local bc = lerp(lerp(rich, "#000000", CU.BRACKET_DIM), hot, p)
		t.lb:set_markup(fg(bc, "<b>[</b>") .. fg(sc, sh))
		t.rb:set_markup(fg(sc, sh) .. fg(bc, "<b>]</b>"))
		t.left:set_markup(t.lf and t.lf(cur, p) or "")
		t.right:set_markup(t.rf and t.rf(cur, p) or "")
	end
	if click then
		t.w:connect_signal("mouse::enter", function()
			comp.animate(t.anim, t.hover, 1, 0.14, function(v) t.hover = v; t.paint() end)
			local wb = mouse.current_wibox
			if wb then t.cw, t.oc = wb, wb.cursor; wb.cursor = "hand2" end
		end)
		t.w:connect_signal("mouse::leave", function()
			comp.animate(t.anim, t.hover, 0, 0.2, function(v) t.hover = v; t.paint() end)
			if t.cw then t.cw.cursor = t.oc or "left_ptr" end
		end)
		t.w:buttons(awful.button({}, 1, click))
	end
	return t
end

-- hero: the count (or ✓ / %, or the lock while asking), a line, a bar
local hero_n, hero_t, hero_bar = tb(nil), tb(LH), tb(LH)
local hero = wibox.widget({
	{ hero_n, valign = "center", widget = wibox.container.place },
	{ hero_t, hero_bar, layout = wibox.layout.fixed.vertical },
	spacing = 10, layout = wibox.layout.fixed.horizontal,
})
local HB = CELLS - 12
-- the password row (shown in place of the system rows while asking)
local pw_row = row(C.accent)
local pw_msg = tb(LH)

-- system: one row each, clickable
local SYS = {
	{ key = "distro", icon = "\u{f30e}", col = C.green },
	{ key = "kernel", icon = "\u{f17c}", col = C.yellow },
	{ key = "driver", icon = "\u{f26c}", col = C.peach },
	{ key = "firmware", icon = "\u{f2db}", col = C.pink },
	{ key = "upgraded", icon = "\u{f1da}", col = C.cyan },
	{ key = "lists", icon = "\u{f021}", col = C.lavender },
}
local SYS_ACT = {
	distro = function() -- copy a one-line summary
		local line = (D.distro or "linux") .. " · kernel " .. (D.kernel or "?") .. " · " .. (D.driver or "")
		local f = io.open("/tmp/updt-copy", "w")
		if f then f:write(line); f:close(); awful.spawn.with_shell("xclip -selection clipboard < /tmp/updt-copy") end
		last_result = { ok = true, text = "copied: " .. line, t = now() }
	end,
	kernel = function() sel, M.filter, M.scroll = 1, "kernel", 0 end,
	driver = function() sel, M.filter, M.scroll = 1, "driver", 0 end,
	firmware = function() D.fw = nil; fetch_fw() end,
	upgraded = function()
		awful.spawn({ "kitty", "--title", "apt history", "less", "+G", "/var/log/apt/history.log" }, false)
		M.close()
	end,
	lists = function() M.refresh() end,
}
local sys_rows = {}
for i, it in ipairs(SYS) do
	sys_rows[i] = row(it.col, function() snd.play("tick", 0.03); SYS_ACT[it.key](); redraw() end)
end
local sys_head = tb(LH)
local sys_box = wibox.widget({ spacing = 2, layout = wibox.layout.fixed.vertical })
for _, r in ipairs(sys_rows) do sys_box:add(r.w) end
local auth_box = wibox.widget({ pw_row.w, { pw_msg, top = 4, widget = wibox.container.margin }, layout = wibox.layout.fixed.vertical })
-- (the same height either way: asking for the password doesn't make the window jump)
local sys_stack = wibox.widget({ sys_box, auth_box, forced_height = #SYS * LH + (#SYS - 1) * 2, layout = wibox.layout.stack })

-- sources: tabs (clip's [▒ icon name n ▒])
local src_rows = {}
for i, s in ipairs(SRC) do
	src_rows[i] = row(s.col, function() sel, M.scroll = i, 0; snd.play("tick", 0.03); redraw() end, true)
	src_rows[i].w:buttons(gears.table.join(
		awful.button({}, 1, function() sel, M.scroll = i, 0; snd.play("tick", 0.03); redraw() end),
		awful.button({}, 3, function() sel = i; M.update({ s.key }) end)))
end
local src_head = tb(LH)
local tabs = wibox.widget({ src_rows[1].w, src_rows[2].w, src_rows[3].w, spacing = 4, layout = wibox.layout.flex.horizontal })

-- the packages: filter line, a scrolling list
local FILTERS = { { key = "all", col = C.text }, { key = "sec", col = C.red }, { key = "kernel", col = C.yellow }, { key = "driver", col = C.peach } }
M.filter, M.scroll = "all", 0
local chips_tb, list_tb = tb(LH), tb(nil)
local DETAIL_ROWS = 6
local function filtered()
	local list = D.src[SRC[sel].key]
	if type(list) ~= "table" or M.filter == "all" then return list end
	local out = {}
	for _, it in ipairs(list) do if it.tag == M.filter then out[#out + 1] = it end end
	return out
end
local function scroll_by(d)
	local list = filtered()
	local n = type(list) == "table" and #list or 0
	local s = math.max(0, math.min(math.max(0, n - DETAIL_ROWS), M.scroll + d))
	if s ~= M.scroll then M.scroll = s; snd.play("tick", 0.02); redraw() end
end
M._scroll = scroll_by
function M._cycle_filter()
	for i, f in ipairs(FILTERS) do
		if f.key == M.filter then M.filter = FILTERS[i % #FILTERS + 1].key; break end
	end
	M.scroll = 0; snd.play("tick", 0.03); redraw()
end
list_tb:buttons(gears.table.join(awful.button({}, 4, function() scroll_by(-1) end), awful.button({}, 5, function() scroll_by(1) end)))
chips_tb:buttons(awful.button({}, 1, function() M._cycle_filter() end))

-- actions
local btn_check = row(C.accent, function() M.refresh() end, true)
local btn_sec = row(C.red, function() M.update({ "aptsec" }) end, true)
local btn_all = row(C.green, function() M.update() end, true)
local status_tb = tb(LH)

local body = wibox.widget({
	hero,
	{ sys_head, top = 8, bottom = 2, widget = wibox.container.margin },
	sys_stack,
	{ src_head, top = 8, bottom = 2, widget = wibox.container.margin },
	tabs,
	{ chips_tb, top = 4, widget = wibox.container.margin },
	{ list_tb, bottom = 6, widget = wibox.container.margin },
	{ btn_check.w, btn_sec.w, btn_all.w, spacing = 4, layout = wibox.layout.flex.horizontal },
	{ status_tb, top = 6, widget = wibox.container.margin },
	forced_width = W_PX,
	layout = wibox.layout.fixed.vertical,
})
box = wibox({ type = "dialog", ontop = true, visible = false, bg = C.bg, width = BOX_W, height = 10,
	shape = function(cr, w, h) gears.shape.rounded_rect(cr, w, h, 6) end })
box:setup({ body, left = 14, right = 14, top = 12, bottom = 12, widget = wibox.container.margin })
box:buttons(gears.table.join(awful.button({}, 4, function() scroll_by(-1) end), awful.button({}, 5, function() scroll_by(1) end)))
local backdrop = wibox({ type = "dock", ontop = true, visible = false, bg = "#00000001" })
backdrop:buttons(gears.table.join(awful.button({}, 1, function() M.close() end), awful.button({}, 3, function() M.close() end)))

local function spin() return SPIN[math.floor(now() * 12) % #SPIN + 1] end
local TAGC = { sec = C.red, kernel = C.yellow, driver = C.peach, user = C.lavender }
-- a bar of coloured runs (what's waiting, by kind)
local function segbar(segs, cells)
	local total = 0
	for _, g in ipairs(segs) do total = total + g[1] end
	local out, used = {}, 0
	for _, g in ipairs(segs) do
		if g[1] > 0 and used < cells then
			local n = math.min(cells - used, math.max(1, math.floor(g[1] / total * cells + 0.5)))
			out[#out + 1] = fg(g[2], string.rep("█", n))
			used = used + n
		end
	end
	if used < cells then out[#out + 1] = fg(lerp(C.empty, "#000000", 0.45), string.rep("░", cells - used)) end
	return fg(RULE, "<b>[</b>") .. table.concat(out) .. fg(RULE, "<b>]</b>")
end

local function sys_text(key)
	-- → value, status, status colour
	if key == "distro" then
		return D.distro and D.distro:gsub(" · .*", "") or nil, D.distro and (D.distro:match(" · (.*)") or "") or "", C.muted
	elseif key == "kernel" then
		if D.kernel_new then return D.kernel, "↑ " .. D.kernel_new, C.yellow end
		if D.reboot or (D.kernel_installed and D.kernel and D.kernel_installed ~= D.kernel) then return D.kernel, "⟳ reboot", C.red end
		return D.kernel, "✓ latest", C.green
	elseif key == "driver" then
		return D.driver, D.driver_upd and "↑ update" or "✓ current", D.driver_upd and C.yellow or C.green
	elseif key == "firmware" then
		local up = D.fw and D.fw:match("%d")
		return D.fw and ("firmware " .. D.fw), D.fw and (up and "↑ waiting" or "✓ fine") or "", up and C.yellow or C.green
	elseif key == "upgraded" then
		return D.last_upd and ("upgraded " .. ago(D.last_upd)), D.last_upd and os.date("%d %b", D.last_upd):lower() or "", fresh_col(D.last_upd)
	elseif key == "lists" then
		local h = D.last_chk and (os.time() - D.last_chk) / 3600 or 999
		return D.last_chk and ("lists " .. ago(D.last_chk):gsub(" ago", " old")),
			h < 26 and "✓ fresh" or h < 96 and "~ ageing" or "✕ stale", fresh_col(D.last_chk)
	end
end

function render()
	local t = now()
	local n = count()
	local apt = D.src.apt or {}
	local nsec, nker, ndrv = 0, 0, 0
	for _, it in ipairs(apt) do
		if it.tag == "sec" then nsec = nsec + 1 elseif it.tag == "kernel" then nker = nker + 1 elseif it.tag == "driver" then ndrv = ndrv + 1 end
	end
	local loading = D.loading.apt or D.loading.flatpak or D.loading.snap
	local A = M.auth
	-- hero
	if A then
		hero_n:set_markup(big("\u{f023}", A.err_t and C.red or C.accent))
		hero_t:set_markup(fg(C.bright, "<b>" .. (A.what == "refresh" and "check for updates" or "install updates") .. "</b>") .. fg(C.muted, "  needs your password"))
		hero_bar:set_markup(comp.helpers.bar(0, C.accent, HB))
	elseif job then
		local col = C.green
		hero_n:set_markup(big(string.format("%2d%%", math.floor(job.pct + 0.5)), col))
		hero_t:set_markup(fg(C.bright, "<b>" .. (job.kind == "refresh" and "checking" or "updating") .. "</b>")
			.. fg(C.muted, "  " .. esc(cut(stage_label(job.stage) .. " · " .. (job.line or ""), HB - 10))) .. " " .. fg(col, spin()))
		hero_bar:set_markup(comp.helpers.bar(job.pct, col, HB))
	elseif n == 0 and not loading and D.src.apt then
		hero_n:set_markup(big("\u{f00c}", C.green))
		hero_t:set_markup(fg(C.green, "<b>all up to date</b>") .. fg(C.muted, "  lists ") .. fg(fresh_col(D.last_chk), D.last_chk and ago(D.last_chk):gsub(" ago", " old") or "…"))
		local h = D.last_chk and (os.time() - D.last_chk) / 3600 or 168
		hero_bar:set_markup(comp.helpers.bar(math.max(4, 100 - h / 168 * 100), fresh_col(D.last_chk), HB))
	else
		local col = nsec > 0 and C.red or nker > 0 and C.yellow or n > 0 and C.cyan or C.muted
		hero_n:set_markup(big(n > 0 and tostring(n) or spin(), col))
		local bits = {}
		if nsec > 0 then bits[#bits + 1] = fg(C.red, nsec .. " security") end
		if nker > 0 then bits[#bits + 1] = fg(C.yellow, "kernel") end
		if ndrv > 0 then bits[#bits + 1] = fg(C.peach, "driver") end
		hero_t:set_markup(fg(C.bright, "<b>" .. (n == 1 and "update" or "updates") .. " waiting</b>") .. "  "
			.. table.concat(bits, fg(C.empty, " · ")) .. (loading and fg(C.muted, " " .. spin()) or ""))
		local fl, sn = D.src.flatpak, D.src.snap
		hero_bar:set_markup(segbar({ { nsec, C.red }, { nker, C.yellow }, { ndrv, C.peach }, { #apt - nsec - nker - ndrv, C.cyan },
			{ type(fl) == "table" and #fl or 0, C.lavender }, { type(sn) == "table" and #sn or 0, C.peach } }, HB))
	end
	-- system rows, or the password row
	sys_box.visible, auth_box.visible = not A, A ~= nil
	if A then
		sys_head:set_markup(header("\u{f084}", C.accent, "sudo", fg(C.muted, USER), #USER))
		local dots = A.checking and A.buf or string.rep("•", utf8.len(A.buf) or 0)
		local caret = (not A.checking and (t * 2) % 2 < 1.2) and fg(C.accent, "█") or " "
		-- a wrong password shakes the row a few px for a moment
		local sh = A.err_t and (t - A.err_t < 0.35) and math.floor(math.sin((t - A.err_t) * 60) * 4) or 0
		pw_row.col = A.err_t and C.red or C.accent
		pw_row.on = 1
		pw_row.paint(function(cur) return string.rep(" ", sh > 0 and 1 or 0) .. ic("\u{f023}", cur) .. "  " .. fg(cur, "<b>password</b>") .. "  "
			.. fg(C.bright, esc(cut(dots, CELLS - 22))) .. caret end,
			function(cur) return A.checking and fg(cur, spin() .. " checking") or fg(lerp(C.empty, cur, 0.6), "⏎") end)
		pw_msg:set_markup(A.err_t and (fg(C.red, "✕ wrong password") .. fg(C.muted, " · try again" .. (A.tries and A.tries > 1 and (" (" .. A.tries .. ")") or "")))
			or fg(C.muted, "typed here, handed to sudo, then forgotten · esc cancels"))
	else
		local up = 0
		for _, it in ipairs(SYS) do local _, st = sys_text(it.key); if st and st:match("^✓") then up = up + 1 end end
		sys_head:set_markup(header("\u{f108}", C.accent, "system", fg(up >= 4 and C.green or C.yellow, up .. "/6 ✓"), #(up .. "/6 ✓")))
		for i, it in ipairs(SYS) do
			local val, st, scol = sys_text(it.key)
			sys_rows[i].paint(function(cur) return ic(it.icon, cur) .. "  " .. fg(lerp(C.text, cur, 0.35), esc(cut(val or spin(), CELLS - 22))) end,
				function() return fg(scol, esc(st or "")) end)
		end
	end
	-- sources
	src_head:set_markup(header("\u{f01da}", C.green, "packages", fg(C.muted, n .. (n == 1 and " update" or " updates")), #(tostring(n)) + (n == 1 and 7 or 8)))
	for i, s in ipairs(SRC) do
		local r = src_rows[i]
		r.on = (i == sel) and 1 or 0
		local list = D.src[s.key]
		r.paint(function(cur)
			local cnt
			if D.loading[s.key] and list == nil then cnt = fg(C.muted, spin())
			elseif type(list) ~= "table" then cnt = fg(C.empty, "—")
			elseif #list == 0 then cnt = fg(C.green, "✓")
			else cnt = fg(lerp(C.bright, cur, 0.4), "<b>" .. #list .. "</b>") end
			return ic(s.icon, cur) .. " " .. fg(cur, "<b>" .. s.name .. "</b>") .. " " .. cnt
		end, function() return "" end)
	end
	-- filters + list
	local list0 = D.src[SRC[sel].key]
	local chips = {}
	for _, f in ipairs(FILTERS) do
		local cnt = 0
		if type(list0) == "table" then for _, it in ipairs(list0) do if f.key == "all" or it.tag == f.key then cnt = cnt + 1 end end end
		local on = M.filter == f.key
		local label = f.key .. (cnt > 0 and (" " .. cnt) or "")
		chips[#chips + 1] = on and (fg(lerp(f.col, "#000000", 0.4), "[") .. fg(f.col, "<b>" .. label .. "</b>") .. fg(lerp(f.col, "#000000", 0.4), "]"))
			or fg(cnt > 0 and lerp(f.col, C.muted, 0.45) or C.empty, " " .. label .. " ")
	end
	local list = filtered()
	local nl = type(list) == "table" and #list or 0
	M.scroll = math.max(0, math.min(math.max(0, nl - DETAIL_ROWS), M.scroll))
	local pos = nl > DETAIL_ROWS and fg(C.muted, (M.scroll + 1) .. "–" .. math.min(nl, M.scroll + DETAIL_ROWS) .. "/" .. nl) or ""
	chips_tb:set_markup(table.concat(chips, " ") .. "  " .. pos)
	local dl = {}
	if nl > 0 then
		-- a scroll track down the right edge: ░ with a ▓ thumb
		local thumb_a, thumb_b = 0, DETAIL_ROWS
		if nl > DETAIL_ROWS then
			thumb_a = math.floor(M.scroll / nl * DETAIL_ROWS)
			thumb_b = math.max(thumb_a + 1, math.ceil((M.scroll + DETAIL_ROWS) / nl * DETAIL_ROWS))
		end
		for i = 1, DETAIL_ROWS do
			local it = list[M.scroll + i]
			local track = nl > DETAIL_ROWS and ((i - 1 >= thumb_a and i - 1 < thumb_b) and fg(C.muted, "▓") or fg(C.faint, "░")) or " "
			if it then
				local tc = TAGC[it.tag] or C.faint
				local tag = it.tag and fg(tc, pad(it.tag, 6)) or fg(C.faint, pad("·", 6))
				local old, new = it.old, vdiff(it.old, it.new)
				local ver = old ~= "" and (fg(C.empty, esc(cut(old, 12))) .. fg(C.faint, " → ") .. fg(C.green, esc(cut(new, 6))))
					or fg(C.green, esc(cut(new, 21)))
				local vlen = old ~= "" and (#chars(cut(old, 12)) + 3 + #chars(cut(new, 6))) or #chars(cut(new, 21))
				local nw = CELLS - 6 - 2 - 23
				dl[i] = tag .. fg(C.text, esc(pad(cut(it.name, nw), nw + 1))) .. ver .. string.rep(" ", math.max(1, 22 - vlen)) .. track
			else
				dl[i] = string.rep(" ", CELLS - 1) .. track
			end
		end
	elseif type(list) == "table" then
		dl[1] = fg(C.green, "✓ ") .. fg(C.muted, M.filter == "all" and "nothing waiting here" or "nothing in this filter")
	else
		dl[1] = fg(C.empty, D.loading[SRC[sel].key] and (spin() .. " checking…") or "—")
	end
	for i = 1, DETAIL_ROWS do dl[i] = dl[i] or " " end
	list_tb:set_markup(table.concat(dl, "\n"))
	-- buttons
	btn_check.paint(function(cur) return ic("\u{f021}", cur) .. " " .. fg(cur, "<b>check</b>") end, function() return "" end)
	btn_sec.paint(function(cur) return ic("\u{f132}", cur) .. " " .. fg(cur, "<b>sec</b>") .. (nsec > 0 and fg(lerp(C.empty, cur, 0.6), " " .. nsec) or "") end, function() return "" end)
	btn_all.on = (n > 0 and not job and not A) and 0.3 or 0
	btn_all.paint(function(cur)
		if job then return fg(cur, spin() .. " ") .. fg(cur, "<b>working</b>") end
		return ic("\u{f01da}", cur) .. " " .. fg(cur, "<b>all</b>") .. (n > 0 and fg(lerp(C.empty, cur, 0.6), " " .. n) or "")
	end, function() return "" end)
	-- status
	if last_result and t - last_result.t < 180 and not job then
		status_tb:set_markup(fg(last_result.ok and C.green or C.red, last_result.ok and "✓ " or "✕ ")
			.. fg(last_result.ok and C.text or C.red, esc(cut(last_result.text, CELLS - 4))))
	else
		status_tb:set_markup(fg(C.empty, "checked " .. (M.last_check and ago(M.last_check) or "…"))
			.. (D.reboot and (fg(C.empty, " · ") .. fg(C.red, "reboot required")) or ""))
	end
	return job or loading or A or not D.driver or not D.fw
end

-- animation: only while something is spinning / running
local ticker = gears.timer({ timeout = 1 / 12, callback = function()
	if not box.visible then return end
	if not render() then M._tick_stop() end
end })
function M._tick_stop() if ticker.started then ticker:stop() end end
local function kick() if box.visible and not ticker.started then ticker:start() end end
local old_redraw = redraw
redraw = function() old_redraw(); kick() end

-- where a widget sits on screen (its wibox's hierarchy)
local function widget_geo(wb, w)
	local root_h = wb and wb._drawable and wb._drawable._widget_hierarchy
	if not root_h then return nil end
	local function walk(n)
		if n:get_widget() == w then
			local ww, hh = n:get_size()
			local x, y, rw, rh = gears.matrix.transform_rectangle(n:get_matrix_to_device(), 0, 0, ww, hh)
			return { x = wb.x + x, y = wb.y + y, width = rw, height = rh }
		end
		for _, c in ipairs(n:get_children()) do
			local g = walk(c)
			if g then return g end
		end
	end
	return walk(root_h)
end
-- where the tray window opens: under the tray button, just below the bar (it replaces it)
local function place()
	local s = awful.screen.focused()
	render()
	local _, h = wibox.widget.base.fit_widget(wibox.widget.base.no_parent_I_know_what_I_am_doing,
		{ dpi = s.dpi }, box.widget, BOX_W, 4000)
	box.width, box.height = BOX_W, math.ceil(h)
	local bar = s.mywibox
	local TW = comp.TW
	local g = bar and TW and TW.tray_button and widget_geo(bar, TW.tray_button)
	local cx = g and (g.x + g.width / 2) or (s.geometry.x + 380)
	box.x = math.floor(math.max(s.geometry.x + 6, math.min(cx - box.width / 2, s.geometry.x + s.geometry.width - box.width - 6)))
	box.y = bar and (bar.y + bar.height + 10) or (s.geometry.y + 40)
	backdrop:geometry(s.geometry)
end

local grabber
function M.close()
	require("configuration.tools").release("updt")
	if not box.visible then return end
	snd.play("close")
	if grabber then awful.keygrabber.stop(grabber); grabber = nil end
	box.visible, backdrop.visible = false, false
	M._tick_stop()
end
local function on_key(mods, key, event)
	if require("configuration.passkeys")(mods, key, event) then return end
	if event ~= "press" then return end
	if M.auth then M.auth_key(key, mods); return end
	if key == "Escape" or key == "q" then M.close()
	elseif key == "Right" or key == "l" or key == "Tab" then sel, M.scroll = sel % #SRC + 1, 0; snd.play("tick", 0.03); redraw()
	elseif key == "Left" or key == "h" then sel, M.scroll = (sel - 2) % #SRC + 1, 0; snd.play("tick", 0.03); redraw()
	elseif key == "Down" or key == "j" then M._scroll(1)
	elseif key == "Up" or key == "k" then M._scroll(-1)
	elseif key == "Next" then M._scroll(7)
	elseif key == "Prior" then M._scroll(-7)
	elseif key == "f" then M._cycle_filter()
	elseif key == "s" then M.update({ "aptsec" })
	elseif key == "Return" then M.update({ SRC[sel].key })
	elseif key == "u" or key == "U" then M.update()
	elseif key == "c" or key == "r" then M.refresh() end
end
M._key = on_key -- (testing)
function M.open()
	if box.visible then return end
	local lock = package.loaded["configuration.lock"]
	if lock and lock.locked then return end
	require("configuration.tools").claim("updt", function() M.close() end)
	local TW = comp.TW
	if TW and TW.tray_pop and TW.tray_pop.visible and TW.tray_pop._close then TW.tray_pop._close() end
	snd.play("open")
	place()
	-- (one at a time, backdrop first: windows stack in the order they appear, so the box lands on top;
	-- a multiple assignment runs right to left and buried the box under the click-catcher)
	backdrop.visible = true
	box.visible = true
	grabber = awful.keygrabber.run(on_key)
	-- fresh numbers each time it opens (flatpak's slow check: only if it's been a while)
	M.check(M.last_check and os.time() - M.last_check < 1800)
	kick()
end
function M.toggle() if box.visible then M.close() else M.open() end end
M._state = function() return { D = D, job = job, sel = sel, auth = M.auth, box = box } end

-- background: a look a minute after login, then every 4 hours
gears.timer.start_new(75, function()
	M.check()
	gears.timer.start_new(20, function() notify_if_new(); return false end)
	return false
end)
gears.timer({ timeout = 4 * 3600, autostart = true, callback = function()
	if job then return end
	M.check()
	gears.timer.start_new(20, function() notify_if_new(); return false end)
end })

return M
