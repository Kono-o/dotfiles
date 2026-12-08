-- ── streamer mode ──
-- Hides what shouldn't end up in a recording or on a stream: ip / gateway / mac addresses,
-- wifi network names, the weather city, clipboard contents and notification bodies.
-- Toggle from the tray (or M.toggle()). While vido records it's forced on and locked: it
-- can't be turned off (and nothing it hides can be revealed) until the recording ends,
-- then it goes back to whatever it was.
--   M.on       hiding right now        M.locked   forced on by a recording
--   M.mask(s)  s, or dots of the same length (capped) while on
--   signal "streamer::changed" (on, locked)
local gears = require("gears")
local M = { on = false, locked = false, user = false }
local FILE = gears.filesystem.get_cache_dir() .. "streamer"

do
	local f = io.open(FILE)
	if f then M.user = f:read("*l") == "1"; f:close() end
	M.on = M.user
end

local function emit() awesome.emit_signal("streamer::changed", M.on, M.locked) end

function M.set(on)
	if M.locked and not on then return false end
	M.user = on
	local f = io.open(FILE, "w")
	if f then f:write(on and "1\n" or "0\n"); f:close() end
	if M.on ~= on then M.on = on; emit() end
	return true
end
function M.toggle() return M.set(not M.on) end

-- a recording starts / ends
function M.lock(yes)
	if yes then
		M.locked, M.on = true, true
		emit()
	else
		M.locked = false
		M.on = M.user
		emit()
	end
end

-- "192.168.1.4" → "•••••••••••", capped so long strings don't run wide
function M.mask(s, n)
	s = tostring(s or "")
	if not M.on or s == "" then return s end
	local len = math.min(utf8.len(s) or #s, n or 12)
	return string.rep("•", math.max(3, len))
end

return M
