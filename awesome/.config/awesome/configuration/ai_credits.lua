local awful = require("awful")
local gears = require("gears")
local wibox = require("wibox")
local comp = require("configuration.wibox_components")
local json = require("lain.util.dkjson")

local C, H = comp.colors, comp.helpers
local fg, esc = comp.fg, comp.esc
local SCRIPT = gears.filesystem.get_configuration_dir() .. "scripts/ai_credits.py"
local CACHE_TTL = 300
local ASSET_DIR = gears.filesystem.get_configuration_dir() .. "assets/ai"

local providers = {
	{ id = "codex", name = "Codex", accent = "#46d6a7", icon = ASSET_DIR .. "/openai.png" },
	{ id = "claude", name = "Claude Code", accent = "#e79578", icon = ASSET_DIR .. "/claude.png" },
}
local window_names = { ["5h"] = "5-hour", ["7d"] = "Weekly" }
local LABEL_CELLS = 10

local function text(markup)
	return wibox.widget({
		markup = markup,
		font = comp.font,
		valign = "center",
		widget = wibox.widget.textbox,
	})
end

local function stack(spacing)
	return wibox.widget({ spacing = spacing, layout = wibox.layout.fixed.vertical })
end

local function split(left, right)
	return wibox.layout.align.horizontal(left, nil, right)
end

-- Draw the statusbar sparkle independently from font glyph coverage.
local function sparkle_icon()
	local icon = wibox.widget.base.make_widget(nil, nil, { enable_properties = true })
	icon.forced_width, icon.forced_height = 18, 18
	local function sparkle(cr, x, y, radius)
		local inset = radius * 0.29
		cr:move_to(x, y - radius)
		cr:line_to(x + inset, y - inset)
		cr:line_to(x + radius, y)
		cr:line_to(x + inset, y + inset)
		cr:line_to(x, y + radius)
		cr:line_to(x - inset, y + inset)
		cr:line_to(x - radius, y)
		cr:line_to(x - inset, y - inset)
		cr:close_path()
	end
	function icon:draw(_, cr, width, height)
		cr:translate((width - 18) / 2, (height - 18) / 2)
		cr:set_source(gears.color(C.bright))
		sparkle(cr, 7, 10, 5.75)
		sparkle(cr, 14, 4, 3.25)
		sparkle(cr, 15, 13, 2)
		cr:fill()
	end
	return icon
end

local function reset_text(value)
	local timestamp = tonumber(value)
	if not timestamp or timestamp <= 0 then return nil end
	return os.date("Resets %a %H:%M", math.floor(timestamp))
end

local function window_row(window, palette)
	local used = tonumber(window.used_percent)
	if not used then return nil end
	local remaining = 100 - math.max(0, math.min(100, used))
	local exhausted = remaining <= 0
	local accent = exhausted and C.red or palette.accent
	local title = window_names[window.label] or window.label or "Usage"
	local label_color = exhausted and C.red or C.muted
	local markup = fg(label_color, esc(H.pad(title, LABEL_CELLS))) .. " "
		.. H.bar(remaining, accent, 14) .. "  "
		.. fg(accent, string.format("%3d%%", math.floor(remaining + 0.5))) .. fg(label_color, " left")
	local reset = reset_text(window.resets_at)
	if reset then
		local reset_color = exhausted and C.red or C.muted
		markup = markup .. "\n" .. string.rep(" ", LABEL_CELLS + 1) .. fg(reset_color, esc(reset))
	end
	return text(markup)
end

local function add_detail(layout, label, value)
	layout:add(split(text(fg(C.muted, label)), text(fg(C.bright, esc(value)))))
end

local function provider_icon(path)
	return wibox.widget({
		image = path,
		resize = true,
		forced_width = 14,
		forced_height = 14,
		widget = wibox.widget.imagebox,
	})
end

local function provider_section(palette, data, loading)
	local name = wibox.widget({
		provider_icon(palette.icon),
		text(fg(palette.accent, "[ <b>" .. palette.name .. "</b> ]")),
		spacing = 5,
		layout = wibox.layout.fixed.horizontal,
	})
	local plan = data and data.plan and text(fg(C.muted, esc(data.plan)))
	local rows = stack(3)
	rows:add(split(name, plan))

	if loading then
		rows:add(text(fg(C.muted, "Refreshing usage…")))
		for _, label in ipairs({ "5-hour", "Weekly" }) do
			local placeholder = fg(C.muted, esc(H.pad(label, LABEL_CELLS))) .. " "
				.. H.bar(52, C.muted, 14) .. "  " .. fg(C.muted, "···")
			rows:add(text(placeholder))
		end
	elseif not data then
		rows:add(text(fg(C.muted, loading and "Reading usage…" or "Usage unavailable")))
	elseif data.ok then
		local windows = data.windows or {}
		local weekly_reset
		for _, window in ipairs(windows) do
			if window.label == "7d" and tonumber(window.used_percent) and tonumber(window.used_percent) >= 100 then
				weekly_reset = window.resets_at
			end
		end
		for _, window in ipairs(windows) do
			if weekly_reset and window.label == "5h" then
				window = { label = window.label, used_percent = 100, resets_at = weekly_reset }
			end
			local row = window_row(window, palette)
			if row then rows:add(row) end
		end
		if #windows == 0 then rows:add(text(fg(C.muted, "No usage windows reported"))) end

		local extra = data.extra_usage
		local details = stack(1)
		if extra and extra.is_enabled and extra.used_credits ~= nil and extra.monthly_limit ~= nil then
			add_detail(details, "Monthly extra usage", extra.used_credits .. " / " .. extra.monthly_limit)
		end
		if #details.children > 0 then rows:add(details) end
		if data.stale_error then
			rows:add(text(fg(C.muted, esc(data.stale_error .. " · showing last reading"))))
		end
	else
		local message = text(fg(C.muted, esc(data.error or "Usage unavailable")))
		message.wrap = "word_char"
		message.ellipsize = "none"
		rows:add(message)
	end

	return rows
end

local state = { providers = {}, loading = false }
local sections = stack(0)
local refresh_label = text(fg(C.lavender, "[ refresh ]"))
local refresh_button = comp.interactive(refresh_label, 0)
local title = text(fg(C.bright, "<b>Usage limits</b>"))
local content = stack(0)
content:add(split(title, refresh_button))
content:add(H.hline())
content:add(sections)

local probe = text(string.rep("x", 40))
local popup = H.new_popup(wibox.widget({
	content,
	strategy = "exact",
	width = probe:get_preferred_size(screen.primary),
	widget = wibox.container.constraint,
}))

local function render_sections()
	sections:reset()
	for index, palette in ipairs(providers) do
		if index > 1 then sections:add(H.hline()) end
		sections:add(provider_section(palette, state.providers[palette.id], state.loading))
	end
end

local function refresh(force)
	local now = os.time()
	local ttl = state.last_error and (state.retry_after or 60) or CACHE_TTL
	if state.retry_until and now < state.retry_until then return end
	if state.loading or (not force and state.updated_at and now - state.updated_at < ttl) then
		return
	end
	state.loading = true
	render_sections()

	local function finished(stdout, _, _, exit_code)
		local ok, data = pcall(json.decode, stdout or "")
		state.loading = false
		state.updated_at = os.time()
		state.last_error = exit_code ~= 0 or not ok or type(data) ~= "table" or type(data.providers) ~= "table"
		local previous = state.providers
		state.providers = {}
		state.retry_after = nil
		if state.last_error then
			for _, palette in ipairs(providers) do
				state.providers[palette.id] = { error = "Could not read usage" }
			end
		else
			for _, provider in ipairs(data.providers) do
				if not provider.ok then
					state.last_error = true
					state.retry_after = math.max(state.retry_after or 0, tonumber(provider.retry_after) or 60)
					local old = previous[provider.id]
					if old and old.ok then
						old.stale_error = provider.error
						state.providers[provider.id] = old
					else
						state.providers[provider.id] = provider
					end
				else
					state.providers[provider.id] = provider
				end
			end
		end
		state.retry_until = state.last_error and (state.updated_at + (state.retry_after or 60)) or nil
		render_sections()
	end
	local pid = awful.spawn.easy_async({ "python3", SCRIPT }, finished)
	if type(pid) == "string" then finished() end
end

refresh_button:buttons(awful.button({}, 1, function() refresh(true) end))
H.attach_popup({}, popup, {
	click_only = true,
	interval = 10,
	refresh = function() refresh(false) end,
})

return function()
	local button = comp.interactive(sparkle_icon(), 3)
	button:buttons(awful.button({}, 1, function()
		if popup.visible then popup._close() else popup._show(button) end
	end))
	return button
end
