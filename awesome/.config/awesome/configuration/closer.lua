-- ── instant close ─────────────────────────────────────────────────────────────
-- Apps can take a moment to act on a close request (Chrome, Electron apps…), so every
-- close the desktop makes (Mod4+Shift+C, the titlebar ✕, middle-click in the taskbar /
-- workspace panel, swipe-to-close, A in the switcher, the scratch terminal) first hides the
-- window at once (the rest re-tile immediately; picom skips its fade for it via
-- _KONO_CLOSING) and then asks the app to quit in the background.
-- If the app doesn't go (a "save changes?" dialog, a refusal), the window comes back.
--   require("configuration.closer").close(c)
local gears = require("gears")

local M = {}
awesome.register_xproperty("_KONO_CLOSING", "boolean")

local closing = setmetatable({}, { __mode = "k" }) -- client → true

local function restore(c)
	if not (c.valid and closing[c]) then return end
	closing[c] = nil
	c:set_xproperty("_KONO_CLOSING", false)
	c.hidden = false
end

function M.close(c)
	if not (c and c.valid) or closing[c] then return end
	closing[c] = true
	c:set_xproperty("_KONO_CLOSING", true)
	c.hidden = true
	-- the actual close request, right after the hide has been drawn
	gears.timer.delayed_call(function() if c.valid then c:kill() end end)
	-- still here after a while: it said no (or asked something) — bring it back
	gears.timer.start_new(1.5, function() restore(c); return false end)
end

-- the app opened a dialog about closing ("save changes?"): show the window with it
client.connect_signal("manage", function(d)
	local p = d.transient_for
	if p and closing[p] then restore(p) end
end)

return M
