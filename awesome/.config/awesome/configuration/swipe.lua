-- ── swipe a window row sideways to close it ──────────────────────────────────
-- Used by the workspace panel's window rows and the Win+W switcher.
--   press + drag left/right → the row follows the pointer, tints red, "✕ close" shows
--     underneath; past ~45% of the row (at least 150 px) it arms (a soft tick)
--   release armed   → it slides out, fades and the window closes
--   release earlier → it springs back; a plain click (< 6 px) does the row's click action
--
-- swipe.row(box) wraps a row widget: returns { widget = <put this in the list>, ... }
local wibox = require("wibox")
local gears = require("gears")
local awful = require("awful")
local comp = require("configuration.wibox_components")
local CU = require("configuration.color_util")
local snd = require("configuration.sound")
local C, fg = comp.colors, comp.fg
local base = wibox.widget.base

local M = {}

function M.row(box, preview)
	local S = { dx = 0, p = 0, anim = { _fps = 60 } }
	-- the row, drawn shifted by dx (it may stick out; the window clips it)
	local slider = base.make_widget(box)
	function slider:fit(ctx, w, h) return base.fit_widget(self, ctx, box, w, h) end
	function slider:layout(_, w, h) return { base.place_widget_at(box, math.floor(S.dx + 0.5), 0, w, h) } end
	-- what's revealed underneath: a red strip with "✕ close" on the side being uncovered
	local hint = wibox.widget({ font = comp.font, valign = "center", widget = wibox.widget.textbox })
	local under = wibox.widget({
		{ hint, left = 10, right = 10, widget = wibox.container.margin },
		widget = wibox.container.background,
	})
	S.widget = wibox.widget({ under, slider, layout = wibox.layout.stack })
	S.under, S.hint = under, hint

	function S.set(dx, p, armed)
		S.dx, S.p = dx, p
		if p <= 0.001 then
			S.preview = nil
			under.bg = nil
			hint:set_markup("")
			box.opacity = 1
		else
			local action_color, action, ready
			if preview then
				S.preview = S.preview or { preview() }
				action_color, action, ready = table.unpack(S.preview)
			end
			action_color = action_color or CU.KILL
			under.bg = comp.helpers.lerp_hex(C.bg, action_color, 0.08 + 0.22 * p)
			local col = armed and action_color or comp.helpers.lerp_hex(C.muted, action_color, p)
			local text = armed and ("<b>" .. (ready or "✕ release to close") .. "</b>") or (action or "✕ close")
			hint.align = dx > 0 and "left" or "right"
			hint:set_markup(fg(col, text))
			box.opacity = 1 - 0.35 * p
		end
		slider:emit_signal("widget::layout_changed")
	end
	-- animate dx back to 0
	function S.spring()
		local from = S.dx
		comp.animate(S.anim, 1, 0, 0.22, function(v) S.set(from * v, math.min(1, S.p * v), false) end)
	end
	-- slide all the way out in direction dir (±1), then run done()
	function S.fly(dir, width, done)
		local from = S.dx
		local to = dir * (width + 30)
		comp.animate(S.anim, 0, 1, 0.2, function(v)
			S.set(from + (to - from) * v, 1, true)
			box.opacity = 1 - v
			if v >= 1 then
				if done then done() end
				gears.timer.start_new(0.05, function() S.set(0, 0, false); box.opacity = 1; return false end)
			end
		end)
	end
	-- wire the drag: handle = the widget that receives the press; opts.width() → row width,
	-- opts.click(), opts.commit(dir), opts.pop (a hover window to keep open while dragging)
	function S.attach(handle, opts)
		handle:connect_signal("button::press", function(_, _, _, b)
			if b ~= 1 or mousegrabber.isrunning() then return end
			if opts.enabled and not opts.enabled() then return end
			local x0 = mouse.coords().x
			local moved, armed = false, false
			if opts.pop then opts.pop._dragging = true end
			mousegrabber.run(function(m)
				local dx = m.x - x0
				if not moved and math.abs(dx) > 6 then moved = true end
				local W = math.max(1, opts.width())
				local TH = math.max(150, W * 0.45)
				local p = math.min(1, math.abs(dx) / TH)
				if moved then
					local a = p >= 1
					if a ~= armed then armed = a; snd.play(a and "click" or "tick") end
					-- past the threshold it keeps following, a little stiffer
					local shown = math.abs(dx) <= TH and dx or (dx > 0 and 1 or -1) * (TH + (math.abs(dx) - TH) * 0.35)
					S.set(shown, p, armed)
				end
				if not m.buttons[1] then
					if opts.pop then opts.pop._dragging = false end
					if not moved then opts.click()
					elseif armed and opts.release then
						opts.release()
						S.spring()
					elseif armed then
						snd.play("kill")
						S.fly(dx > 0 and 1 or -1, W, function() opts.commit(dx > 0 and 1 or -1) end)
					else S.spring() end
					return false
				end
				return true
			end, "hand2")
		end)
	end
	return S
end

-- close a client the way the swipe does (used by the A key in the switcher too)
function M.close(c)
	require("configuration.closer").close(c)
end

return M
