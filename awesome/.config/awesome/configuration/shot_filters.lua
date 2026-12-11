local awful = require("awful")
local lgi = require("lgi")
local Gdk = lgi.require("Gdk", "3.0")
local cairo, GLib = lgi.cairo, lgi.GLib

local function param(id, label, lo, hi, step, unit, default)
	return { id = id, label = label, lo = lo, hi = hi, step = step, unit = unit, default = default }
end
local function radius(default, max)
	return param("radius", "Radius", 0.2, max, 0.1, "px", default)
end
local mix = param("mix", "Mix", 0, 100, 1, "%", 100)
local M = {
	presets = {
		{ id = "hsv", label = "HSV", params = {
			param("hue", "Hue", -180, 180, 1, "°", 0), param("saturation", "Saturation", 0, 200, 1, "%", 100),
			param("value", "Value", 0, 200, 1, "%", 100),
		}, args = function(p)
			return "-colorspace", "HSV",
				"-channel", "R", "-evaluate", "AddModulus", string.format("%.6f%%", (p.hue % 360) / 3.6),
				"-channel", "G", "-evaluate", "Multiply", string.format("%.2f", p.saturation / 100),
				"-channel", "B", "-evaluate", "Multiply", string.format("%.2f", p.value / 100),
				"+channel", "-colorspace", "sRGB"
		end },
		{ id = "sharpen", label = "Sharpen", params = {
			radius(1.1, 5), param("amount", "Amount", 0, 300, 1, "%", 125),
			param("threshold", "Threshold", 0, 15, 0.5, "%", 2.5),
		}, args = function(p)
			return "-unsharp", string.format("0x%.1f+%.2f+%.3f", p.radius, p.amount / 100, p.threshold / 100)
		end },
		{ id = "soften", label = "Soften", params = { radius(0.9, 3) },
			args = function(p) return "-blur", string.format("0x%.1f", p.radius) end },
		{ id = "gaussian", label = "Gaussian blur", params = { radius(5, 20) },
			args = function(p) return "-blur", string.format("0x%.1f", p.radius) end },
		{ id = "motion", label = "Motion blur", params = {
			radius(6, 20), param("angle", "Angle", -180, 180, 1, "°", 25),
		}, args = function(p) return "-motion-blur", string.format("0x%.1f%+d", p.radius, p.angle) end },
		{ id = "mono", label = "Grayscale", params = { mix },
			args = function() return "-colorspace", "Gray", "-colorspace", "sRGB" end },
		{ id = "sepia", label = "Sepia", params = { param("tone", "Tone", 0, 100, 1, "%", 78), mix },
			args = function(p) return "-sepia-tone", p.tone .. "%" end },
		{ id = "contrast", label = "Contrast", params = {
			param("strength", "Strength", -12, 12, 0.1, "", 5), param("midpoint", "Midpoint", 0, 100, 1, "%", 50),
		}, args = function(p)
			return p.strength < 0 and "+sigmoidal-contrast" or "-sigmoidal-contrast",
				string.format("%.1fx%d%%", math.abs(p.strength), p.midpoint)
		end },
		{ id = "invert", label = "Invert", params = { mix }, args = function() return "-channel", "RGB", "-negate", "+channel" end },
		{ id = "exposure", label = "Exposure", params = { param("ev", "Exposure", -3, 3, 0.1, " EV", 0) },
			args = function(p) return "-channel", "RGB", "-evaluate", "Multiply", string.format("%.6f", 2 ^ p.ev), "+channel" end },
		{ id = "gamma", label = "Gamma", params = { param("gamma", "Gamma", 0.2, 3, 0.1, "", 1) },
			args = function(p) return "-channel", "RGB", "-gamma", string.format("%.1f", p.gamma), "+channel" end },
		{ id = "posterize", label = "Posterize", params = { param("levels", "Levels", 2, 32, 1, "", 6) },
			args = function(p) return "+dither", "-channel", "RGB", "-posterize", tostring(p.levels), "+channel" end },
		{ id = "vignette", label = "Vignette", params = { param("strength", "Strength", 1, 100, 1, "%", 45) },
			args = function(p, rect)
				local sigma = math.max(1, math.min(rect.w, rect.h) * (100 - p.strength) / 400)
				return "-background", "#00000000", "-vignette", string.format("0x%.2f", sigma)
			end },
		{ id = "threshold", label = "Threshold", params = { param("cutoff", "Cutoff", 0, 100, 1, "%", 50) },
			args = function(p) return "-colorspace", "Gray", "-channel", "RGB", "-threshold", p.cutoff .. "%", "+channel", "-colorspace", "sRGB" end },
	},
	by_id = {},
}
for _, preset in ipairs(M.presets) do M.by_id[preset.id] = preset end

function M.values(effect)
	local values = {}
	for _, spec in ipairs(M.by_id[effect.id].params) do
		local v = effect.params and tonumber(effect.params[spec.id])
		if not v or v ~= v then v = spec.default end
		values[spec.id] = math.max(spec.lo, math.min(spec.hi, math.floor(v / spec.step + 0.5) * spec.step))
	end
	return values
end

function M.run_stack(image, rect, stack, done)
	local dir = GLib.dir_make_tmp("awesome-snap-XXXXXX")
	if not dir then done(nil, "Could not create a temporary directory"); return end
	local input, output = dir .. "/input.png", dir .. "/output.png"
	local function complete(surface, err)
		os.remove(input)
		os.remove(output)
		os.remove(dir)
		done(surface, err)
	end
	local ok, saved = pcall(function()
		local crop = Gdk.pixbuf_get_from_surface(image, rect.x, rect.y, rect.w, rect.h)
		return crop:savev(input, "png", { "compression" }, { "1" })
	end)
	if not ok or not saved then complete(nil, "Could not read the selection"); return end

	local args = { "timeout", "30s", "convert", "-limit", "thread", "2", input }
	local function append(...)
		for i = 1, select("#", ...) do args[#args + 1] = select(i, ...) end
	end
	for _, effect in ipairs(stack) do
		local preset = M.by_id[effect.id]
		if preset and effect.enabled ~= false then
			local values = M.values(effect)
			if not values.mix or values.mix == 100 then append(preset.args(values, rect))
			elseif values.mix > 0 then
				append("(", "+clone")
				append(preset.args(values, rect))
				append(")", "-compose", "Blend", "-define", "compose:args=" .. values.mix .. "," .. (100 - values.mix),
					"-composite", "+define", "compose:args", "-compose", "Over")
			end
		end
	end
	append("-depth", "8", "-define", "png:compression-level=1", "PNG32:" .. output)
	local pid = awful.spawn.easy_async(args, function(_, _, _, code)
		if code == 0 then
			local loaded, surface = pcall(cairo.ImageSurface.create_from_png, output)
			if loaded and surface and surface.status == "SUCCESS" then complete(surface); return end
		end
		complete(nil, code == 124 and "Filter timed out" or "Could not apply filter")
	end)
	if type(pid) == "string" then complete(nil, "Could not start ImageMagick") end
end

function M.active(stack)
	for _, effect in ipairs(stack or {}) do if effect.enabled ~= false then return true end end
	return false
end

return M
