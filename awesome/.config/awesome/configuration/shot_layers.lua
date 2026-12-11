local cairo = require("lgi").cairo
local filters = require("configuration.shot_filters")

local M = {}

function M.rows(nodes, depth, out)
	depth, out = depth or 0, out or {}
	for i = #nodes, 1, -1 do
		local node = nodes[i]
		out[#out + 1] = { node = node, parent = nodes, index = i, depth = depth }
		if node.children then M.rows(node.children, depth + 1, out) end
	end
	return out
end

function M.find(nodes, target)
	for i, node in ipairs(nodes) do
		if node == target then return nodes, i end
		if node.children then
			local parent, at = M.find(node.children, target)
			if parent then return parent, at end
		end
	end
end

function M.active(nodes)
	for _, node in ipairs(nodes) do
		if not node.hidden and (filters.active(node.fx) or node.children and M.active(node.children)) then return true end
	end
	return false
end

function M.paint(node, draw)
	if node.hidden then return end
	if node.children then
		for _, child in ipairs(node.children) do M.paint(child, draw) end
	elseif node.p then
		draw(node)
	end
end

-- Composite bottom to top. Groups start with a transparent surface and adjustment
-- layers replace the composite below them within the current group or root.
function M.render(rect, image, background, roots, draw, valid, done)
	local area = { x = 0, y = 0, w = rect.w, h = rect.h }
	local function surface()
		return cairo.ImageSurface.create(cairo.Format.ARGB32, rect.w, rect.h)
	end
	local function overlay(target, src)
		local cr = cairo.Context.create(target)
		cr:set_source_surface(src, 0, 0)
		cr:paint()
	end
	local function apply(target, stack, next_stage)
		if not valid() then done(nil); return end
		if filters.active(stack) then
			filters.run_stack(target, area, stack, function(result, err)
				if result and valid() then next_stage(result) else done(nil, err) end
			end)
		else next_stage(target) end
	end
	local function draw_on(target, node)
		local cr = cairo.Context.create(target)
		cr:translate(-rect.x, -rect.y)
		draw(cr, node)
	end
	local function composite(nodes, index, target, complete)
		if not valid() then done(nil); return end
		local node = nodes[index]
		if not node then complete(target); return end
		if node.hidden then return composite(nodes, index + 1, target, complete) end
		local function add(src)
			overlay(target, src)
			composite(nodes, index + 1, target, complete)
		end
		if node.kind == "adjustment" then
			apply(target, node.fx, function(result) composite(nodes, index + 1, result, complete) end)
		elseif node.children then
			composite(node.children, 1, surface(), function(group) apply(group, node.fx, add) end)
		elseif filters.active(node.fx) then
			local layer = surface()
			draw_on(layer, node)
			apply(layer, node.fx, add)
		else
			draw_on(target, node)
			return composite(nodes, index + 1, target, complete)
		end
	end
	local base = surface()
	local cr = cairo.Context.create(base)
	cr:set_source_surface(image, -rect.x, -rect.y)
	cr:paint()
	apply(base, background, function(input)
		composite(roots, 1, input, function(rendered)
			-- Screenshots export as opaque pixels, including effects that fade an edge.
			local output = cairo.ImageSurface.create(cairo.Format.RGB24, rect.w, rect.h)
			overlay(output, rendered)
			done(output)
		end)
	end)
end

return M
