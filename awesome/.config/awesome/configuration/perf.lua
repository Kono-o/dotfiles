-- ── performance patches (loaded first in rc.lua, before any widget exists) ─────
-- Nothing here changes what is drawn; it only makes the same work cheaper.
--
-- 1. textbox: a text change that keeps the same size only repaints the textbox.
--    Stock awesome also relayouts the whole wibox on every change (every textbox
--    re-fitted), which was most of the bar's idle CPU: the bar's numbers are padded to a
--    fixed width, so almost every update keeps the size.
-- 2. awful.spawn.easy_async: reads the command's output in 64 KiB chunks. Stock awesome
--    reads one line per GLib round-trip and builds the result with `s = s .. line`,
--    which is quadratic (the /proc scan's ~200 KB output copied tens of MB of strings).
--    Same result: the output, with a trailing newline added if the last line had none.
-- 3. Lua GC: collect a little more eagerly. Much of the garbage wraps C memory (Pango
--    layouts, GLib objects) that is only freed when Lua collects the wrapper.
local lgi = require("lgi")
local Gio, GLib, Pango = lgi.Gio, lgi.GLib, lgi.Pango
local gears = require("gears")

-- ── 3. GC ──
collectgarbage("setpause", 125) -- (default 200: the heap may double before a cycle starts)
collectgarbage("setstepmul", 400) -- bigger steps, so collection keeps up with the bar's allocation rate

-- ── 1. textbox ──
do
	local textbox = require("wibox.widget.textbox")
	local orig_draw = textbox.draw
	function textbox:draw(context, cr, width, height)
		local p = self._private
		p.perf_w, p.perf_h = width, height
		return orig_draw(self, context, cr, width, height)
	end
	-- the text's own (unwrapped, unellipsized) size
	local function natural(layout)
		local ow, oh = layout.width, layout.height
		layout.width, layout.height = -1, -1
		local _, logical = layout:get_pixel_extents()
		layout.width, layout.height = ow, oh
		return logical.width, logical.height
	end
	function textbox:set_markup_silently(text)
		local p = self._private
		if p.markup == text then return true end
		local attr, parsed = Pango.parse_markup(text, -1, 0)
		if not attr then return false, parsed.message or tostring(parsed) end
		local same = false
		p.layout.text, p.layout.attributes = parsed, attr
		-- only for a textbox that has been drawn and whose new text has the same size and
		-- still fits the space it was given: then a relayout would give the same result.
		-- (the previous text's size is remembered, so each update measures once)
		if p.perf_w and not text:find("\n", 1, true) then
			local w1, h1 = natural(p.layout)
			same = p.perf_nw == w1 and p.perf_nh == h1 and w1 <= p.perf_w and h1 <= p.perf_h
			p.perf_nw, p.perf_nh = w1, h1
		else
			p.perf_nw = nil
		end
		p.markup = text
		self:emit_signal("widget::redraw_needed")
		if same then
			p.widget_caches = {} -- its own fit cache (same size, but cheap to recompute)
		else
			self:emit_signal("widget::layout_changed")
		end
		return true
	end
end

-- ── 4. drawing: skip widgets outside the area being repainted, without asking cairo ──
-- Stock hierarchy:draw visits every widget on every repaint and, for each, saves the
-- cairo state, transforms, clips and reads the clip back just to learn that it lies
-- outside the (usually tiny) dirty area. Here each node's device-space box is cached
-- (recomputed only when its layout changes) and compared with the clip in plain Lua.
-- Nodes that do overlap are drawn exactly as before.
do
	local widget = require("wibox.widget.base").widget
	local set_opacity = widget.set_opacity
	function widget:set_opacity(value)
		local changed = self:get_opacity() ~= value
		set_opacity(self, value)
		if changed then self:emit_signal("widget::redraw_needed") end
	end

	local hierarchy = require("wibox.hierarchy")
	local matrix = require("gears.matrix")
	local protected_call = require("gears.protected_call")
	local cairo = lgi.cairo
	local function empty_clip(cr)
		local _, _, width, height = cr:clip_extents()
		return width == 0 or height == 0
	end
	-- the dirty rectangles of the repaint about to happen (captured by the drawable wrapper
	-- below); culling tests each one, so two small updates at opposite ends of the bar don't
	-- turn into "everything in between overlaps"
	-- (only for the drawable's own top-level tree: a scroll container draws its content as
	-- a separate, nested tree in its own coordinates, which these rectangles don't apply to)
	local dirty, dirty_root = nil, nil
	local drawable = require("wibox.drawable")
	local orig_new = drawable.new
	function drawable.new(...)
		local ret = orig_new(...)
		local orig_redraw = ret._do_redraw
		ret._do_redraw = function()
			local area = ret._dirty_area
			local list = {}
			if area and not ret._need_complete_repaint and not ret._need_relayout then -- (a relayout adds its own dirty areas later)
				local n = area:num_rectangles()
				for i = 0, n - 1 do
					local r = area:get_rectangle(i)
					list[#list + 1] = { r.x, r.y, r.x + r.width, r.y + r.height }
				end
			end
			-- (no list → cull against the clip box only, as before)
			dirty = #list > 0 and #list <= 16 and list or nil
			dirty_root = ret._widget_hierarchy
			orig_redraw()
			dirty, dirty_root = nil, nil
		end
		return ret
	end
	local function hits(bb, rects, cx1, cy1, cx2, cy2)
		if bb[3] <= cx1 or bb[1] >= cx2 or bb[4] <= cy1 or bb[2] >= cy2 then return false end
		if rects then
			for _, r in ipairs(rects) do
				if not (bb[3] <= r[1] or bb[1] >= r[3] or bb[4] <= r[2] or bb[2] >= r[4]) then return true end
			end
			return false
		end
		return true
	end
	local draw
	function draw(self, context, cr, rects, cx1, cy1, cx2, cy2)
		local widget = self._widget
		if not widget._private.visible then return end
		if not cx1 then -- the root of a repaint: the dirty area's bounding box
			cx1, cy1, cx2, cy2 = cr:clip_extents()
			rects = (self == dirty_root) and dirty or nil
		end
		local e, m = self._draw_extents, self._matrix_to_device
		local bb = self._perf_bb
		if not bb or self._perf_e ~= e or self._perf_m ~= m then
			local x, y, w, h = matrix.transform_rectangle(m, e.x, e.y, e.width, e.height)
			bb = { x, y, x + w, y + h }
			self._perf_bb, self._perf_e, self._perf_m = bb, e, m
		end
		if not hits(bb, rects, cx1, cy1, cx2, cy2) then return end

		cr:save()
		cr:transform(self._matrix:to_cairo_matrix())
		cr:rectangle(e.x, e.y, e.width, e.height)
		cr:clip()
		if not empty_clip(cr) then
			local opacity = widget:get_opacity()
			local w, h = self._size.width, self._size.height
			if opacity ~= 1 then cr:push_group() end
			cr:save()
			cr:rectangle(0, 0, w, h)
			cr:clip()
			if widget.draw then protected_call(widget.draw, widget, context, cr, w, h) end
			cr:restore()
			if widget.before_draw_children then protected_call(widget.before_draw_children, widget, context, cr, w, h) end
			for i, wi in ipairs(self._children) do
				if widget.before_draw_child then protected_call(widget.before_draw_child, widget, context, i, wi._widget, cr, w, h) end
				draw(wi, context, cr, rects, cx1, cy1, cx2, cy2)
				if widget.after_draw_child then protected_call(widget.after_draw_child, widget, context, i, wi._widget, cr, w, h) end
			end
			if widget.after_draw_children then protected_call(widget.after_draw_children, widget, context, cr, w, h) end
			if opacity ~= 1 then
				cr:pop_group_to_source()
				cr.operator = cairo.Operator.OVER
				cr:paint_with_alpha(opacity)
			end
		end
		cr:restore()
	end
	hierarchy.draw = function(self, context, cr) return draw(self, context, cr) end
end

-- ── 5. taglist / tasklist rebuilds: don't empty and refill an unchanged list ──
-- awful's list_update calls layout:reset() and re-adds every item on each update (a
-- window title change, a focus change…), which forces a relayout of the whole bar even
-- when the items are the same ones in the same order. Here the reset + re-add only
-- happens when the list of items actually changed; the per-item updates run as before.
do
	local common = require("awful.widget.common")
	local orig = common.list_update
	function common.list_update(w, buttons, label, data, objects, args)
		local before = w.get_children and w:get_children() or nil
		local adds = {}
		local real_reset, real_add = w.reset, w.add
		-- run the stock update against a recorder instead of the real layout
		w.reset = function() end
		w.add = function(_, ...) for _, x in ipairs({ ... }) do adds[#adds + 1] = x end end
		local ok, err = pcall(orig, w, buttons, label, data, objects, args)
		w.reset, w.add = real_reset, real_add
		if not ok then error(err) end
		local same = before and #before == #adds
		if same then
			for i = 1, #adds do if before[i] ~= adds[i] then same = false; break end end
		end
		if not same then
			if w.set_children then w:set_children(adds) -- one layout change instead of n + 1
			else real_reset(w); for _, x in ipairs(adds) do real_add(w, x) end end
		end
	end
end

-- ── 2. easy_async ──
do
	local spawn = require("awful.spawn")
	local CHUNK = 65536
	-- read a whole fd into one string (chunks gathered in a table, joined once)
	local function slurp(fd, done)
		local stream = Gio.UnixInputStream.new(fd, true)
		local parts = {}
		local function finish()
			pcall(function() stream:close() end)
			done(table.concat(parts))
		end
		local function step()
			stream:read_bytes_async(CHUNK, GLib.PRIORITY_DEFAULT, nil, function(s, res)
				local ok, bytes = pcall(s.read_bytes_finish, s, res)
				if not ok or not bytes then return finish() end
				local data = bytes:get_data()
				if not data or #data == 0 then return finish() end
				parts[#parts + 1] = data
				step()
			end)
		end
		step()
	end
	local function lines_like(s) -- the stock result: every line ends with "\n"
		if s ~= "" and s:sub(-1) ~= "\n" then return s .. "\n" end
		return s
	end
	function spawn.easy_async(cmd, callback)
		local out, err, reason, code
		local pending = 3 -- stdout, stderr, exit
		local function step()
			pending = pending - 1
			if pending == 0 then gears.protected_call(callback, out, err, reason, code) end
		end
		local pid, _, stdin, stdout, stderr = awesome.spawn(cmd, false, false, true, true, function(r, c)
			reason, code = r, c
			step()
		end)
		if type(pid) == "string" then return pid end -- spawn error, as stock
		assert(stdin == nil)
		slurp(stdout, function(s) out = lines_like(s); step() end)
		slurp(stderr, function(s) err = lines_like(s); step() end)
		return pid
	end
end

return true
