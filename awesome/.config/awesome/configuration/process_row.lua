local wibox = require("wibox")
local gears = require("gears")
local GLib = require("lgi").GLib
local CU = require("configuration.color_util")

local function now() return GLib.get_monotonic_time() / 1e6 end

-- one-shot row effects (r.fx = { kind = ..., t0 = now() }):
--   die   = red flash, name struck through, row fades out
--   pin   = pink flash
--   unpin = pink flash, row fades out (caller removes it when done)
local FX = {
	die   = { dur = 0.75, col = CU.KILL, flash = 0.55, fade = true, strike = true },
	pin   = { dur = 0.55, col = CU.PIN,  flash = 0.5 },
	unpin = { dur = 0.45, col = CU.PIN,  flash = 0.4,  fade = true },
}

local M = {}
M.FX = FX
M.now = now
-- progress 0..1 of an effect, or nil once it's over
function M.progress(fx)
	if not fx then return nil end
	local p = (now() - fx.t0) / FX[fx.kind].dur
	if p >= 1 then return nil end
	return math.max(0, p)
end
-- a ~60 fps redraw loop that runs only while `busy()` says an effect is playing
function M.ticker(redraw, busy)
	local t
	t = gears.timer({ timeout = 1 / 60, callback = function()
		redraw()
		if not busy() then t:stop() end
	end })
	return function() if not t.started then t:start() end end
end

setmetatable(M, { __call = function(_, h, textbox)
	local C, fg, mix = h.C, h.fg, h.lerp_hex
	local r = { lb = textbox(), name = textbox(), cpu = textbox(), ram = textbox(), count = textbox(), rb = textbox() }
	local contents = wibox.layout.align.horizontal(
		wibox.layout.fixed.horizontal(r.lb, r.name), nil,
		wibox.layout.fixed.horizontal(r.cpu, r.ram, r.count, r.rb))
	contents.first.spacing, contents.third.spacing, contents.expand = 4, 6, "inside"
	r.box = wibox.container.background(wibox.container.margin(contents, 4, 4, 1, 1))
	r.wrap = wibox.container.margin(r.box, 0, 0, 0, 2)
	-- r.act_col (set by the caller): the hovered row's action colour (kill red / pin pink);
	-- it tints the row and draws a 1px underline like the System window's kill cells.
	-- r.act_text = true also turns the row's text that colour (kill).
	r.box:set_bgimage(function(_, cr, width, height)
		if not (r.hover and r.act_col) or width <= 4 then return end
		cr:set_source(gears.color(r.act_col .. "73")) -- same strength as hover_fx
		cr:rectangle(2, height - 1, width - 4, 1)
		cr:fill()
	end)

	function r.paint(up, name, cpu, rss, action, prefix, num)
		-- rest: rich accent, dark fill; hover: hot accent, deeper fill (same scheme as the power tiles)
		local rich, hot = CU.rich(C.accent), CU.hot(C.accent)
		local act = r.hover and r.act_col
		local p = M.progress(r.fx)
		local spec = p and FX[r.fx.kind]
		if spec then act = spec.col end
		local ink = (spec and spec.strike or (act and r.act_text)) and act or nil -- whole row's text in the action colour
		-- a pinned process that isn't running: disabled and red — dim red brackets with the
		-- ╱ hatch used for "disabled" elsewhere (the muted volume bar), and a "down ⏻" readout
		local down = not up
		local RED = CU.KILL
		local edge = act or (r.hover and hot or (down and mix(RED, "#000000", 0.5) or mix(rich, "#000000", CU.BRACKET_DIM)))
		local shade = fg(act or (r.hover and hot or (down and mix(RED, "#000000", 0.6) or mix(rich, "#000000", CU.SHADE_DIM))),
			r.hover and "▒" or (up and "░" or "╱"))
		if spec then
			r.box.bg = mix(C.bg, spec.col, spec.flash * (1 - p))
			r.wrap.opacity = spec.fade and (1 - p * p) or 1
		else
			r.box.bg = act and mix(C.bg, act, 0.12)
				or (down and not r.hover and mix(C.bg, RED, 0.07))
				or mix(C.bg, r.hover and hot or rich, r.hover and CU.FILL_HOVER or (up and CU.FILL_REST or CU.FILL_DIM))
			r.wrap.opacity = 1
		end
		r.box:emit_signal("widget::redraw_needed")
		r.lb:set_markup(fg(edge, "[") .. shade)
		r.rb:set_markup(shade .. fg(edge, "]"))
		local idx = num and fg(act or (r.hover and hot) or mix(rich, "#000000", CU.BRACKET_DIM), string.format("%2d ", num)) or ""
		local label = "<b>" .. name .. "</b>"
		if spec and spec.strike then label = "<s>" .. label .. "</s>" end
		r.name:set_markup(idx .. (prefix or "") .. fg(ink or (up and C.bright or (r.hover and RED or mix(RED, C.bg, 0.35))), label))
		local color = ink or (cpu and (cpu >= 50 and C.red or cpu >= 15 and C.peach or cpu >= 3 and C.yellow or C.green) or C.muted)
		local down_col = r.hover and RED or mix(RED, C.bg, 0.2)
		r.cpu:set_markup(up and (cpu and fg(color, string.format("%5.1f%%", cpu)) or fg(C.faint, "  ---%"))
			or fg(ink or down_col, "<b>  down</b>"))
		local mb = (rss or 0) / 1048576
		r.ram:set_markup(up and (rss == nil and fg(C.faint, "  --M")
			or fg(ink or C.text, mb >= 1024 and string.format("%4.1fG", mb / 1024) or string.format("%4.0fM", mb)))
			or fg(ink or down_col, "  \u{f011}  ")) -- power-off icon
		r.count:set_markup(action)
	end
	return r
end })

return M
