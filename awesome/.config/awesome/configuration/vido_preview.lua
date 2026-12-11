local awful = require("awful")
local gears = require("gears")
local lgi = require("lgi")
local Gdk = lgi.require("Gdk", "3.0")
local cairo, GLib = lgi.cairo, lgi.GLib

local M = {}

local function remove_files(preview)
	if not preview.dir then return end
	os.remove(preview.dir .. "/source.bmp")
	os.remove(preview.dir .. "/frame.png")
	local removed, _, code = os.remove(preview.dir)
	if removed or code == 2 then preview.dir = nil end
end

function M.capture(geometry, redraw)
	-- Read a clean frame before the selector is mapped. The recorded input stays live.
	local ok, snapshot = pcall(Gdk.pixbuf_get_from_window, Gdk.get_default_root_window(),
		geometry.x, geometry.y, geometry.width, geometry.height)
	local preview = { snapshot = ok and snapshot or nil }

	local function render()
		local request = preview.requested
		if not request or preview.running or preview.closed then return end

		if not preview.dir then preview.dir = GLib.dir_make_tmp("awesome-vido-preview-XXXXXX") end
		local function fail()
			preview.error = "Could not render the filter preview"
			redraw()
		end
		if not preview.dir then fail(); return end
		local input, output = preview.dir .. "/source.bmp", preview.dir .. "/frame.png"
		if preview.input_key ~= request.key then
			local written, saved = pcall(request.crop.savev, request.crop, input, "bmp", {}, {})
			if not written or not saved then fail(); return end
			preview.input_key = request.key
		end
		local graph = "format=yuv420p," .. request.graph
			.. ",scale='min(1280,iw)':'min(900,ih)':force_original_aspect_ratio=decrease:flags=bilinear"
		preview.running = true
		local pid = awful.spawn.easy_async({ "timeout", "-k", "1s", "12s", "ffmpeg", "-hide_banner", "-loglevel", "error",
			"-nostdin", "-y", "-filter_threads", "2", "-threads", "1", "-i", input, "-vf", graph,
			"-frames:v", "1", "-threads", "1", "-f", "image2", "-update", "1", output }, function(_, _, _, code)
			preview.running, preview.pid = false, nil
			if preview.closed then remove_files(preview); return end
			if preview.requested == request then
				local loaded, surface
				if code == 0 then loaded, surface = pcall(cairo.ImageSurface.create_from_png, output) end
				if loaded and surface and surface.status == "SUCCESS" then
					preview.filtered = surface
					preview.finished = request
					redraw()
				else fail() end
			elseif preview.requested then
				preview.timer:again()
			end
			os.remove(output)
		end)
		if type(pid) == "number" then preview.pid = pid
		else preview.running = false; fail() end
	end

	preview.timer = gears.timer({ timeout = 0.12, single_shot = true, callback = render })

	function preview:request(rect, graph)
		if not self.snapshot then self.error = "Could not capture a preview frame"; return end
		local key = table.concat({ rect.x, rect.y, rect.w, rect.h }, ":")
		if key ~= self.crop_key then
			local cropped, crop = pcall(self.snapshot.new_subpixbuf, self.snapshot, rect.x, rect.y, rect.w, rect.h)
			self.crop = cropped and crop or nil
			self.original = self.crop and Gdk.cairo_surface_create_from_pixbuf(self.crop, 1, nil) or nil
			self.crop_key = self.crop and key or nil
			self.filtered, self.finished = nil, nil
		end
		if not self.crop then self.error = "Could not read the selected region"; return end
		local previous = self.requested
		if previous and previous.key == key and previous.graph == graph and not self.error then return end
		self.error = nil
		if graph == "" then
			self:pause()
			self.filtered, self.finished = nil, nil
		elseif self.finished and self.finished.key == key and self.finished.graph == graph then
			self.requested = self.finished
		else
			self.requested = { key = key, graph = graph, crop = self.crop }
			self.timer:again()
		end
	end

	function preview:pause()
		self.requested = nil
		if self.timer.started then self.timer:stop() end
	end

	function preview:close()
		self.closed = true
		self:pause()
		self.snapshot, self.crop, self.original, self.filtered, self.finished = nil, nil, nil, nil, nil
		if self.pid then awesome.kill(self.pid, 15); self.pid = nil end
		remove_files(self)
	end

	return preview
end

return M
