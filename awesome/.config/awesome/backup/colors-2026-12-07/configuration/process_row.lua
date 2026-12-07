local wibox = require("wibox")

return function(h, textbox)
	local C, fg, mix = h.C, h.fg, h.lerp_hex
	local r = { lb = textbox(), name = textbox(), cpu = textbox(), ram = textbox(), count = textbox(), rb = textbox() }
	local contents = wibox.layout.align.horizontal(
		wibox.layout.fixed.horizontal(r.lb, r.name), nil,
		wibox.layout.fixed.horizontal(r.cpu, r.ram, r.count, r.rb))
	contents.first.spacing, contents.third.spacing, contents.expand = 4, 6, "inside"
	r.box = wibox.container.background(wibox.container.margin(contents, 4, 4, 1, 1))
	r.wrap = wibox.container.margin(r.box, 0, 0, 0, 2)

	function r.paint(up, name, cpu, rss, action, prefix)
		local edge = r.hover and C.accent or C.muted
		local shade = fg(r.hover and C.accent or C.empty, r.hover and "▒" or (up and "░" or " "))
		r.box.bg = mix(C.bg, C.accent, r.hover and 0.47 or (up and 0.25 or 0.13))
		r.lb:set_markup(fg(edge, "[") .. shade)
		r.rb:set_markup(shade .. fg(edge, "]"))
		r.name:set_markup((prefix or "") .. fg(up and C.bright or C.muted, "<b>" .. name .. "</b>"))
		local color = cpu and (cpu >= 50 and C.red or cpu >= 15 and C.peach or cpu >= 3 and C.yellow or C.green) or C.muted
		r.cpu:set_markup(fg(color, up and (cpu and string.format("%5.1f%%", cpu) or "  ---%") or "   not"))
		local mb = (rss or 0) / 1048576
		r.ram:set_markup(fg(C.text, up and (mb >= 1024 and string.format("%4.1fG", mb / 1024)
			or string.format("%4.0fM", mb)) or "  up "))
		r.count:set_markup(action)
	end
	return r
end
