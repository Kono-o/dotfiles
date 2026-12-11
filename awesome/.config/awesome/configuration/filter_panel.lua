local filters = require("configuration.shot_filters")

local M = { width = 318, height = 412, page_size = 5 }

local function clamp(v, low, high) return math.max(low, math.min(high, v)) end

function M.transform(panel, x, y, w, h, region)
	if not panel then return x, y, w, h end
	local scale = panel.scale
	for _, key in ipairs({ "press", "drag", "up" }) do
		local fn = region[key]
		if fn then
			region[key] = function(px, py) return fn((px - panel.x) / scale, (py - panel.y) / scale) end
		end
	end
	return panel.x + x * scale, panel.y + y * scale, w * scale, h * scale
end

function M.layout(sel, width, height)
	local gap = 10
	local scale = math.min(1, (width - 2 * gap) / M.width, (height - 2 * gap) / M.height)
	local w, h = M.width * scale, M.height * scale
	local x = clamp(sel.x, gap, width - w - gap)
	local y = clamp(sel.y, gap, height - h - gap)
	local right, bottom = sel.x + sel.w, sel.y + sel.h
	if right + w + 2 * gap <= width then return { x = right + gap, y = y, scale = scale }, sel end
	if sel.x >= w + 2 * gap then return { x = sel.x - w - gap, y = y, scale = scale }, sel end
	if bottom + h + 2 * gap <= height then return { x = x, y = bottom + gap, scale = scale }, sel end
	if sel.y >= h + 2 * gap then return { x = x, y = sel.y - h - gap, scale = scale }, sel end

	-- Fit only the preview into the remaining workspace. The crop stays in capture coordinates.
	local side = math.min(scale, (width - 3 * gap) / (M.width + 120))
	local below = math.min(scale, (height - 3 * gap) / (M.height + 120))
	local avail_w, avail_h = width - M.width * side - 3 * gap, height - M.height * below - 3 * gap
	local side_zoom = math.min(1, avail_w / sel.w, (height - 2 * gap) / sel.h)
	local below_zoom = math.min(1, (width - 2 * gap) / sel.w, avail_h / sel.h)
	if below_zoom > side_zoom then
		return { x = (width - M.width * below) / 2, y = height - M.height * below - gap, scale = below }, {
			x = (width - sel.w * below_zoom) / 2, y = gap + (avail_h - sel.h * below_zoom) / 2,
			w = sel.w * below_zoom, h = sel.h * below_zoom,
		}
	end
	w, h = M.width * side, M.height * side
	return { x = width - w - gap, y = clamp(sel.y, gap, height - h - gap), scale = side }, {
		x = gap + (avail_w - sel.w * side_zoom) / 2, y = (height - sel.h * side_zoom) / 2,
		w = sel.w * side_zoom, h = sel.h * side_zoom,
	}
end
function M.change(stack, index, action, value)
	local effect = stack[index]
	if action == "add" then
		stack[#stack + 1] = { id = value }
		return #stack
	elseif not effect then return index
	elseif action == "remove" then
		table.remove(stack, index)
		return math.max(1, math.min(index, #stack))
	elseif action == "toggle" then
		effect.enabled = effect.enabled == false
	elseif action == "parameter" then
		effect.params = effect.params or {}
		effect.params[value.id] = value.value
	elseif action == "earlier" or action == "later" then
		local to = index + (action == "earlier" and -1 or 1)
		if stack[to] then stack[index], stack[to] = stack[to], effect; return to end
	end
	return index
end

-- Shared controls. The caller supplies its existing canvas primitives and owns session state.
function M.draw(cr, x, y, ui, state)
	local w, h = M.width, M.height
	local color, paint = ui.colors, ui.sp
	local function text(str, tx, ty) ui.text(cr, str, x + tx, y + ty) end
	local function row(label, tx, ty, width, action, on, col, id)
		ui.row(cr, x + tx, y + ty, width, paint(col or color.text, label), nil, on,
			{ press = action, col = color.lavender, control = id })
	end
	local half = (w - 8) / 2
	ui.card(cr, x, y, w, h)
	ui.header(cr, x + 8, y + 4, w - 51)
	row("×", w - 61, 3, 57, state.close, false, color.red, "close_filters")
	text(paint(color.muted, state.label), 10, 28)
	row("stack", 4, 49, half, function() state.page("stack") end, state.tab == "stack", nil, "stack_tab")
	row("+ add effect", 4 + half, 49, half, function() state.page("add") end, state.tab == "add", nil, "add_tab")
	if state.tab == "add" then
		local i = 0
		for _, preset in ipairs(filters.presets) do
			if not state.supports or state.supports(preset.id) then
				local id = preset.id
				row(preset.label, 4 + i % 2 * half, 77 + (i // 2) * 22, half,
					function() state.change("add", id) end, false, nil, "effect_" .. id)
				i = i + 1
			end
		end
	else
		local index, stack = state.index or 1, state.stack
		local start = 1 + ((index - 1) // M.page_size) * M.page_size
		local stack_end = math.min(#stack, start + M.page_size - 1)
		if #stack == 0 then text(paint(color.muted, "Add an effect to start a stack."), 12, 89) end
		for i = start, stack_end do
			local effect = stack[i]
			local label = string.format("%d  %s", i, filters.by_id[effect.id].label)
			row(label, 4, 74 + (i - start) * 21, w - 8, function() state.select(i) end,
				i == index, effect.enabled == false and color.muted or color.text, "stack_" .. i)
		end
		if #stack > M.page_size then
			row("‹ previous", 4, 181, half, function() state.select(math.max(1, start - 1)) end, false, nil, "previous")
			row("next ›", 4 + half, 181, half, function() state.select(math.min(#stack, stack_end + 1)) end, false, nil, "next")
		end
		local effect = stack[index]
		if effect then
			row("↑ earlier", 4, 204, half, function() state.change("earlier") end, false, nil, "earlier")
			row("↓ later", 4 + half, 204, half, function() state.change("later") end, false, nil, "later")
			row(effect.enabled == false and "enable" or "bypass", 4, 225, half,
				function() state.change("toggle") end, false, nil, "toggle")
			row("remove", 4 + half, 225, half, function() state.change("remove") end, false, color.red, "remove")
			local values = filters.values(effect)
			for j, spec in ipairs(state.params and state.params(effect.id) or filters.by_id[effect.id].params) do
				local id, lo, hi = spec.id, spec.lo, spec.hi
				local v, yy = values[id], 253 + (j - 1) * 22
				text(paint(color.text, spec.label), 10, yy)
				ui.slider(cr, x + 98, y + yy, (v - lo) / (hi - lo), function(f)
					local n = math.floor((lo + f * (hi - lo)) / spec.step + 0.5) * spec.step
					state.change("parameter", { id = id, value = math.max(lo, math.min(hi, n)) })
				end, id)
				local value = paint(color.muted, string.format(spec.step < 1 and "%.1f" or "%d", v) .. spec.unit)
				text(value, w - 10 - ui.measure(cr, value), yy)
			end
		end
	end
	if state.compare then row(state.before and "show filtered" or "show original", 4, h - 50, half, state.compare, state.before, color.cyan, "compare") end
	if state.status then text(paint(color.muted, state.status), 10, h - 24) end
end

return M
