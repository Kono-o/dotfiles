local filters = require("configuration.shot_filters")
local json = require("lain.util.dkjson")
local M = {}

local handlers = {
	hsv = function(p)
		return string.format("hue=h=%d:s=%.3f,format=gbrp,lutrgb=r=val*%.3f:g=val*%.3f:b=val*%.3f",
			p.hue, p.saturation / 100, p.value / 100, p.value / 100, p.value / 100)
	end,
	sharpen = function(p)
		local size = math.max(3, math.min(13, math.floor(p.radius + 0.5) * 2 + 1))
		return string.format("unsharp=%d:%d:%.3f", size, size, p.amount / 100)
	end,
	soften = function(p) return string.format("gblur=sigma=%.2f", p.radius) end,
	gaussian = function(p) return string.format("gblur=sigma=%.2f", p.radius) end,
	motion = function(p)
		local angle = math.rad(p.angle)
		local dx, dy = math.cos(angle) * p.radius / 2, math.sin(angle) * p.radius / 2
		local function sample(plane)
			local terms = {}
			for i = -3, 3 do
				terms[#terms + 1] = string.format("%s(X%+.3f,Y%+.3f)*%d", plane, i * dx, i * dy, 4 - math.abs(i))
			end
			return "'(" .. table.concat(terms, "+") .. ")/16'"
		end
		return "format=yuv444p,geq=lum=" .. sample("lum") .. ":cb=" .. sample("cb") .. ":cr=" .. sample("cr")
	end,
	mono = function(p) return string.format("hue=s=%.3f", 1 - p.mix / 100) end,
	invert = function(p)
		local function c() return string.format("'val*%.3f+negval*%.3f'", 1 - p.mix / 100, p.mix / 100) end
		return "format=gbrp,lutrgb=r=" .. c() .. ":g=" .. c() .. ":b=" .. c()
	end,
	sepia = function(p)
		local matrix = { .393, .769, .189, .349, .686, .168, .272, .534, .131 }
		local amount = p.mix * p.tone / 7800
		local channel = { "rr", "rg", "rb", "gr", "gg", "gb", "br", "bg", "bb" }
		for i, v in ipairs(matrix) do
			local identity = (i - 1) % 4 == 0 and 1 or 0
			matrix[i] = string.format("%s=%.4f", channel[i], identity + (v - identity) * amount)
		end
		return "format=gbrp,colorchannelmixer=" .. table.concat(matrix, ":")
	end,
	contrast = function(p)
		local contrast = 1 + p.strength / 15
		return string.format("eq=contrast=%.4f:brightness=%.4f", contrast, (1 - contrast) * (p.midpoint / 100 - 0.5))
	end,
	exposure = function(p) return string.format("exposure=exposure=%.2f", p.ev) end,
	gamma = function(p) return string.format("eq=gamma=%.2f", p.gamma) end,
	vignette = function(p) return string.format("vignette=angle=%.4f", .1 + .0105 * p.strength) end,
	threshold = function(p)
		return string.format("lutyuv=y='if(gte(val,%.2f),235,16)':u=128:v=128", 16 + p.cutoff * 219 / 100)
	end,
	posterize = function(p)
		local n = p.levels - 1
		local expr = string.format("'floor(val*%d/maxval+0.5)*maxval/%d'", n, n)
		return "format=gbrp,lutrgb=r=" .. expr .. ":g=" .. expr .. ":b=" .. expr
	end,
}

function M.supports(id) return handlers[id] ~= nil end

function M.params(id)
	local params = filters.by_id[id].params
	if id == "sharpen" then return { params[1], params[2] } end
	return params
end

function M.decode(serialized)
	local ok, decoded = pcall(json.decode, serialized or "[]")
	local stack = {}
	if not ok or type(decoded) ~= "table" then return stack end
	for _, effect in ipairs(decoded) do
		if type(effect) == "table" and M.supports(effect.id) then
			local item = { id = effect.id, enabled = effect.enabled ~= false }
			if type(effect.params) == "table" then item.params = filters.values(effect) end
			stack[#stack + 1] = item
		end
	end
	return stack
end

function M.encode(stack) return json.encode(stack) end

function M.graph(serialized)
	local chain = {}
	for _, effect in ipairs(M.decode(serialized)) do
		if effect.enabled then chain[#chain + 1] = handlers[effect.id](filters.values(effect)) end
	end
	return table.concat(chain, ",")
end

function M.output_graph(w, h, format, scale, serialized)
	local size
	if scale and scale > 0 and scale < h then
		size = "scale=-2:" .. scale .. ":flags=lanczos"
	elseif format == "gif" and w > 960 then
		size = "scale=960:-2:flags=lanczos"
	end
	local effects = M.graph(serialized)
	if not size then return effects end
	return effects == "" and size or size .. "," .. effects
end

return M
