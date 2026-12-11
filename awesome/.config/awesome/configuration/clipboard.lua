-- ── clipboard history ─────────────────────────────────────────────────────────
-- Watches the clipboard (GTK owner-change events: no polling) and keeps what you copy:
-- text and images, newest first, deduplicated, remembered across restarts. The list
-- is browsed with Mod4+X in configuration/clip_ui.lua.
-- Security:
--   · copies made while a password manager is focused are never recorded, nor is anything a
--     password manager flags as secret (the x-kde-passwordManagerHint target, as KeePassXC sets)
--   · text that looks sensitive (passwords, API keys / tokens, private keys, JWTs, card
--     numbers) is kept as a *secret*: shown masked, never written to disk, gone from history
--     after SECRET_TTL, and wiped from the clipboard itself after SECRET_CLEAR if still there
--   · nothing is recorded while the screen is locked; the store lives in a 0700 directory
--   · clip.wipe(kind) clears history / pinned / secrets / everything (and the clipboard)
-- History is short-lived: a clip leaves it after 4 hours, and a new login session starts
-- empty (an awesome restart keeps it). Pinned clips are the permanent ones: they stay in
-- the pinned panel for good, and also show in history while they're recent.
--   local clip = require("configuration.clipboard")
--   clip.items        newest first: { kind = "text"|"image", text, path, w, h, t, src, pinned }
--   clip.copy(item)   put it back on the clipboard (and move it to the top)
--   clip.pin(item, on) pinned items are kept for good (never trimmed), shown in their own panel
--   clip.remove(item) / clip.clear()   (clear keeps pinned ones)
--   clip.wipe(kind)   "history" | "pinned" | "secrets" | "hour" (older than an hour) | "all"
--   clip.sensitive(text) → why it looks secret ("password", "api key", …) or nil
--   clip.listeners    functions called as f(event, item): "add" | "move" | "remove" | "pin" | "clear" | "expire" | "choose" | "paste"
local gears = require("gears")
local lgi = require("lgi")
local Gtk = lgi.require("Gtk", "3.0")
local Gdk = lgi.require("Gdk", "3.0")
local GLib, Gio = lgi.GLib, lgi.Gio

local M = { items = {}, listeners = {} }
local DIR = GLib.get_user_data_dir() .. "/awesome/clipboard/"
local STORE = DIR .. "history.lua"
local LEGACY = gears.filesystem.get_cache_dir() .. "clipboard/history.lua"
local MAX, MAX_IMAGES, MAX_TEXT = 32, 32, 200000 -- history holds at most 32 clips (pinned ones are kept)
local TTL = 4 * 3600 -- seconds a clip stays in history
local SECRET_TTL, SECRET_CLEAR = 90, 45 -- a secret leaves history / the clipboard after this
-- this login session: boot id + awesome's pid (a restart exec()s in place, so the pid stays)
local function session_id()
	local f = io.open("/proc/sys/kernel/random/boot_id")
	local boot = f and f:read("*l") or "?"
	if f then f:close() end
	f = io.open("/proc/self/stat")
	local pid = f and f:read("*l"):match("^(%d+)") or "?"
	if f then f:close() end
	return boot .. ":" .. pid
end
local SESSION = session_id()
-- copies from these are skipped (passwords)
local SECRET = { bitwarden = true, keepassxc = true, ["1password"] = true, keepass2 = true,
	["org.keepassxc.keepassxc"] = true, seahorse = true, ["gcr-prompter"] = true }

GLib.mkdir_with_parents(DIR, tonumber("700", 8))
pcall(Gtk.init)
local cb = Gtk.Clipboard.get(Gdk.Atom.intern("CLIPBOARD", false))

-- ── storage ──
local function save()
	local f = io.open(STORE .. ".tmp", "w")
	if not f then return false end
	local lines = { string.format("return { session = %q,\n", SESSION) }
	for _, it in ipairs(M.items) do
		if not it.secret or it.pinned then -- (secrets live in memory only, unless you pin one)
			lines[#lines + 1] = string.format("{kind=%q,text=%q,path=%q,w=%d,h=%d,t=%d,src=%q,pinned=%s,archived=%s,secret=%s},\n",
				it.kind, it.text or "", it.path or "", math.floor(it.w or 0), math.floor(it.h or 0), it.t or 0, it.src or "",
				it.pinned and "true" or "false", it.archived and "true" or "false", it.secret and string.format("%q", it.secret) or "nil")
		end
	end
	lines[#lines + 1] = "}\n"
	local written = f:write(table.concat(lines))
	local closed = f:close()
	return written and closed and os.rename(STORE .. ".tmp", STORE) or false
end
local save_soon = gears.timer({ timeout = 1, single_shot = true, callback = save })
local function changed(event, it, saved)
	if not saved then save_soon:again() end
	for _, f in ipairs(M.listeners) do pcall(f, event, it) end
end
do
	local migrate = not gears.filesystem.file_readable(STORE)
	local chunk = loadfile(migrate and LEGACY or STORE, "t", {})
	local ok, list = pcall(chunk or function() return {} end)
	if ok and type(list) == "table" then
		local migrated = true
		-- a new login session: only pinned clips carry over (a restart keeps everything)
		local fresh = list.session ~= nil and list.session ~= SESSION
		for _, it in ipairs(list) do
			if fresh or os.time() - (it.t or 0) > TTL then
				if it.pinned then it.archived = true
				else
					if it.path and it.path ~= "" then os.remove(it.path) end
					it.kind = nil
				end
			end
			if it.kind == "text" or (it.kind == "image" and gears.filesystem.file_readable(it.path)) then
				if it.path == "" then it.path = nil end
				if migrate and it.path then
					local dest = DIR .. GLib.uuid_string_random() .. ".png"
					local success, copied = pcall(function()
						return Gio.File.new_for_path(it.path):copy(Gio.File.new_for_path(dest), Gio.FileCopyFlags.NONE)
					end)
					if success and copied then it.path = dest else migrated = false end
				end
				M.items[#M.items + 1] = it
			end
		end
		if (migrate and chunk and migrated) or fresh then save() end
	end
end
awesome.connect_signal("exit", function() if save_soon.started then save() end end)

local function drop(it)
	if it.path then os.remove(it.path) end
end
local function trim()
	local images = 0
	local count = 0
	for i = #M.items, 1, -1 do
		local it = M.items[i]
		if it.kind == "image" and not it.archived then images = images + 1 end
		if not it.archived then count = count + 1 end
	end
	for i = #M.items, 1, -1 do
		local it = M.items[i]
		if not it.archived and (count > MAX or (it.kind == "image" and images > MAX_IMAGES)) then
			count = count - 1
			if it.kind == "image" then images = images - 1 end
			if it.pinned then it.archived = true else drop(it); table.remove(M.items, i) end
		end
	end
end

-- clips older than TTL leave history (pinned ones stay in the pinned panel)
local function clear_system()
	awesome.spawn({ "xclip", "-selection", "clipboard", "-i", "/dev/null" }, false, false, false, false)
end
M.clear_system = clear_system
local function expire()
	local t = os.time()
	local cut, gone = t - TTL, false
	-- a secret still sitting on the clipboard after SECRET_CLEAR is wiped from it
	local live = M.items[1]
	if live and live.secret and not live.cleared and t - (live.t or t) >= SECRET_CLEAR then
		live.cleared = true
		cb:request_text(function(_, text)
			if text and text == live.text then clear_system(); changed("cleared", live, true) end
		end)
	end
	for i = #M.items, 1, -1 do
		local it = M.items[i]
		if not it.archived and ((it.t or 0) < cut or (it.secret and not it.pinned and t - (it.t or t) >= SECRET_TTL)) then
			gone = true
			if it.pinned then it.archived = true else drop(it); table.remove(M.items, i) end
		end
	end
	if gone then changed("expire") end
end
gears.timer({ timeout = 5, autostart = true, call_now = false, callback = expire })

-- add (or move to the top, if it's already there)
local function add(it)
	for i, old in ipairs(M.items) do
		local same = (it.kind == "text" and old.kind == "text" and old.text == it.text)
			or (it.kind == "image" and old.kind == "image" and old.text == it.text) -- (images: their hash)
		if same then
			table.remove(M.items, i)
			if it.path and it.path ~= old.path then drop(it) end
			old.t, old.archived, old.cleared = it.t, nil, nil
			table.insert(M.items, 1, old)
			trim()
			changed("move", old)
			return
		end
	end
	table.insert(M.items, 1, it)
	trim()
	changed("add", it)
end

-- ── watching ──
local function source()
	local c = client.focus
	return c and c.valid and (c.class or "") or ""
end
local generation = 0
local function locked()
	local lock = package.loaded["configuration.lock"]
	return lock and lock.locked
end
local function received(it)
	local expected = M.expected
	if expected and GLib.get_monotonic_time() <= expected.until_time
		and it.kind == expected.kind and it.text == expected.text then
		M.expected = nil
		if it.path then drop(it) end
		return
	end
	add(it)
end
-- ── what looks secret ──
local function luhn(digits)
	local sum, alt = 0, false
	for i = #digits, 1, -1 do
		local d = tonumber(digits:sub(i, i))
		if alt then d = d * 2; if d > 9 then d = d - 9 end end
		sum, alt = sum + d, not alt
	end
	return sum % 10 == 0
end
local KEYS = {
	{ "%-%-%-%-%-BEGIN [%u ]*PRIVATE KEY%-%-%-%-%-", "private key" },
	{ "%-%-%-%-%-BEGIN PGP PRIVATE", "private key" },
	{ "^%s*eyJ[%w_%-]+%.eyJ[%w_%-]+%.[%w_%-]+%s*$", "token" },
	{ "AKIA[%u%d]%w%w%w%w%w%w%w%w%w%w%w%w%w%w%w", "aws key" },
	{ "gh[pousr]_%w%w%w%w%w%w%w%w%w%w%w%w%w%w%w%w%w%w%w%w", "github token" },
	{ "github_pat_[%w_]+", "github token" },
	{ "glpat%-[%w_%-]+", "gitlab token" },
	{ "xox[abprs]%-[%w%-]+", "slack token" },
	{ "sk%-ant%-[%w_%-]+", "api key" },
	{ "sk%-[%w_%-]+[%w][%w][%w][%w][%w][%w][%w][%w][%w][%w][%w][%w][%w][%w][%w][%w]", "api key" },
	{ "[sr]k_live_%w+", "api key" },
	{ "AIza[%w_%-]+", "api key" },
	{ "^%s*[%w%-]+://[^%s:/@]+:[^%s@]+@", "password in url" },
	{ "[Pp][Aa][Ss][Ss][Ww][Oo][Rr][Dd]%s*[:=]%s*%S+", "password" },
	{ "[%u_]*SECRET[%u_]*%s*[:=]%s*%S+", "secret" },
	{ "[%u_]*TOKEN[%u_]*%s*[:=]%s*%S+", "token" },
	{ "[%u_]*API_?KEY[%u_]*%s*[:=]%s*%S+", "api key" },
}
function M.sensitive(text)
	if not text or #text > 8000 then return nil end
	for _, k in ipairs(KEYS) do if text:find(k[1]) then return k[2] end end
	local one = text:match("^%s*(.-)%s*$")
	-- a card number: 13–19 digits (spaces / dashes allowed) passing the Luhn check
	local digits = one:gsub("[%s%-]", "")
	if digits:match("^%d+$") and #digits >= 13 and #digits <= 19 and luhn(digits) then return "card number" end
	-- a password: one token, 8–64 chars, at least three of lower / upper / digit / symbol,
	-- and not something ordinary (a url, path, email, file name, identifier, number)
	if #one >= 8 and #one <= 64 and not one:find("%s") then
		if one:find("://") or one:find("^[/~%.]") or one:find("^[%w%.%-_+]+@[%w%-]+%.[%w%.%-]+$")
			or one:find("^[%w_%-]+%.%a%a%a?%a?$") or one:find("^[%d%.,:%-]+$") or one:find("^#?%x+$")
			or one:find("^%x+%-%x+%-%x+%-%x+%-%x+$") or one:find("^v?%d+%.%d+") then
			return nil
		end
		local classes = (one:find("%l") and 1 or 0) + (one:find("%u") and 1 or 0) + (one:find("%d") and 1 or 0)
			+ (one:find("[^%w]") and 1 or 0)
		-- (letters + digits only, like identifiers "base64Encode": needs a few digits to count)
		local _, ndigits = one:gsub("%d", "")
		if classes >= 4 or (classes == 3 and (one:find("[^%w_]") or ndigits >= 2)) then return "password" end
	end
	return nil
end

local function on_change(request)
	local src = source()
	if locked() or SECRET[src:lower()] then return end
	-- a password manager can flag its copies as secret (x-kde-passwordManagerHint): skip those
	local function read_text()
		cb:request_text(function(_, text)
			if locked() or request ~= generation then return end
			if text and text:match("%S") then
				if #text > MAX_TEXT then return end
				received({ kind = "text", text = text, t = os.time(), src = src, secret = M.sensitive(text) })
				return
			end
			M._read_image(request, src)
		end)
	end
	local ok = pcall(function()
		cb:request_targets(function(_, atoms)
			if request ~= generation then return end
			for _, a in ipairs(atoms or {}) do
				local name = type(a) == "userdata" and a:name() or tostring(a)
				if name == "x-kde-passwordManagerHint" then return end
			end
			read_text()
		end)
	end)
	if not ok then read_text() end
end
function M._read_image(request, src)
	do
		cb:request_image(function(_, pix)
			if not pix or locked() or request ~= generation then return end
			local w, h = math.floor(pix:get_width()), math.floor(pix:get_height())
			-- a cheap fingerprint so the same picture copied twice isn't stored twice
			local px = pix:get_pixels() or ""
			local sum = #px
			for i = 1, #px, math.max(1, #px // 4096) do sum = (sum * 31 + px:byte(i)) % 2147483647 end
			local key = string.format("img:%dx%d:%d", w, h, sum)
			local path = DIR .. GLib.uuid_string_random() .. ".png"
			local ok, saved = pcall(function() return pix:savev(path, "png", {}, {}) end)
			if not ok or not saved then return end
			received({ kind = "image", text = key, path = path, w = w, h = h, t = os.time(), src = src })
		end)
	end
end
cb.on_owner_change = function()
	generation = generation + 1
	if not locked() then gears.timer.delayed_call(on_change, generation) end
end

-- ── actions ──
-- xclip keeps serving the selection by itself (survives an awesome restart)
function M.copy(it, complete, silent)
	if locked() then return false end
	local cmd, tmp
	if it.kind == "text" then
		tmp = DIR .. "." .. GLib.uuid_string_random() .. ".out"
		local f = io.open(tmp, "w")
		if not f then return false end
		local written = f:write(it.text)
		local closed = f:close()
		if not (written and closed) then os.remove(tmp); return false end
		cmd = { "xclip", "-selection", "clipboard", "-i", tmp }
	elseif it.path then
		cmd = { "xclip", "-selection", "clipboard", "-t", "image/png", "-i", it.path }
	else
		return false
	end
	local pid = awesome.spawn(cmd, false, false, false, false, function(reason, code)
		if tmp then os.remove(tmp) end
		if complete then complete(reason == "exit" and code == 0) end
	end)
	if type(pid) ~= "number" then
		if tmp then os.remove(tmp) end
		return false
	end
	it.t, it.archived = os.time(), nil
	for i, x in ipairs(M.items) do if x == it then table.remove(M.items, i); break end end
	table.insert(M.items, 1, it)
	trim()
	M.expected = { kind = it.kind, text = it.text, until_time = GLib.get_monotonic_time() + 1000000 }
	changed(silent and "paste" or "choose", it)
	return true
end
function M.remove(it)
	for i, x in ipairs(M.items) do
		if x == it then
			table.remove(M.items, i)
			if not save() then table.insert(M.items, i, it); return false end
			drop(it)
			changed("remove", it, true)
			return true
		end
	end
	return false
end
function M.pin(it, on)
	local old = it.pinned
	it.pinned = on and true or nil
	-- unpinning a clip that already left history (expired, or from an earlier session): it's gone
	local at
	if not on and it.archived then
		for i, x in ipairs(M.items) do if x == it then at = i; table.remove(M.items, i); break end end
	end
	if not save() then
		it.pinned = old
		if at then table.insert(M.items, at, it) end
		return false
	end
	if at then drop(it) end
	changed("pin", it, true)
	return true
end
-- wipe: "history" (pinned stay pinned), "pinned" (unpin all), "secrets", "hour" (history older
-- than an hour), "all" (everything, and the clipboard itself)
function M.wipe(kind)
	local keep, n = {}, 0
	local hour = os.time() - 3600
	for _, it in ipairs(M.items) do
		local gone
		if kind == "all" then gone = true
		elseif kind == "secrets" then gone = it.secret ~= nil
		elseif kind == "pinned" then
			if it.pinned then n = n + 1; it.pinned = nil; gone = it.archived end
		elseif kind == "history" or kind == "hour" then
			if not it.archived and (kind == "history" or (it.t or 0) < hour) then
				if it.pinned then it.archived = true; n = n + 1 else gone = true end
			end
		end
		if gone then
			if kind ~= "pinned" then n = n + 1 end
			drop(it)
		else keep[#keep + 1] = it end
	end
	local current = M.items[1]
	M.items = keep
	-- the clipboard itself goes too when what's on it was wiped
	if kind == "all" or (current and not current.archived and kind == "history")
		or (kind == "secrets" and current and current.secret) then
		clear_system()
	end
	save()
	changed("wipe", nil, true)
	return n
end
function M.clear()
	local keep = {}
	for _, it in ipairs(M.items) do
		if it.pinned then it.archived = true; keep[#keep + 1] = it else drop(it) end
	end
	M.items = keep
	changed("clear")
end

return M
