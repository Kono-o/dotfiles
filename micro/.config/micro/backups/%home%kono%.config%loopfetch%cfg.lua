--========== LOOPFETCH SETTINGS ==========--
SETTINGS = {
    fps = 60, -- frames aka render calls (per second)
    tps = 30, -- ticks aka logical updates (per second)
    rps = 5, -- rate of fetch refreshes (per second)
    order = { "info", "ascii" }, -- order of boxes: info, ascii (a, i also works)
    layout = "horizontal", -- stacking of boxes: horizontal, vertical (or h, v)
    vars = { comp = "idk" }, -- hardcode unfetchables (e.g. comp = 'picom')
}

--========== LOOPFETCH COLORS ==========-- define ur own colors here
COLORS = {
    PASTEL_PINK = "#FFB6C1",
    PASTEL_GREEN = "#77DD77",
    PASTEL_BLUE = "#AEC6CF",
    PASTEL_ORANGE = "#FFCC99",
    PASTEL_CYAN = "#B2FFFF",
    PASTEL_LIME = "#CCFF99",
    PASTEL_PURPLE = "#CDA4DE",
    PASTEL_GOLD = "#FFD700",
    PASTEL_TEAL = "#99EEDD",
    PASTEL_MAGENTA = "#FF99CC",
    PASTEL_SILVER = "#C0C0C0",
    PASTEL_ORANGE2 = "#FFB347",
    PASTEL_YELLOW = "#FFFF99",
}

--========== LOOPFETCH STYLES ==========-- define ur own ansi styles using those colors
STYLES = {
    pastel1 = { fg = COLORS.PASTEL_PINK, bold = true, italic = true },
    pastel2 = { fg = COLORS.PASTEL_GREEN, bold = true },
    pastel3 = { fg = COLORS.PASTEL_BLUE, italic = true },
    pastel4 = { fg = COLORS.PASTEL_ORANGE, bold = true },
    pastel5 = { fg = COLORS.PASTEL_CYAN },
    pastel6 = { fg = COLORS.PASTEL_LIME, italic = true },
    pastel7 = { fg = COLORS.PASTEL_PURPLE, bold = true },
    pastel8 = { fg = COLORS.PASTEL_GOLD, },
    pastel9 = { fg = COLORS.PASTEL_TEAL, italic = true },
    pastel10 = { fg = COLORS.PASTEL_MAGENTA, bold = true, italic = true },
    pastel11 = { fg = COLORS.PASTEL_SILVER },
    pastel12 = { fg = COLORS.PASTEL_ORANGE, bold = true },
}

-- span helper --
function span(text, style_name)
    return { text = text, style = STYLES[style_name] }
end

-- line helper --
function line(...)
    local spans = { ... }
    return spans
end

--========== LOOPFETCH INFO LINES ==========--
LINES = {
    line(span(" user: ", "pastel1"), span(Info.user, "pastel2")),
    line(span(" host: ", "pastel3"), span(Info.host, "pastel4")),
    line(span(" device: ", "pastel5"), span(Info.device, "pastel6")),
    line(span(" bios: ", "pastel7"), span(Info.bios, "pastel8")),
    line(span(" uptime: ", "pastel9"), span(Info.uptime, "pastel10")),
    line(span(" os: ", "pastel1"), span(Info.os_n .. " " .. Info.os_v, "pastel11")),
    line(span(" kernel: ", "pastel2"), span(Info.kern, "pastel12")),
    line(span(" log: ", "pastel3"), span(Info.log_m, "pastel4")),
    line(span(" de: ", "pastel5"), span(Info.desk_e or "<none>", "pastel6")),
    line(span(" wm: ", "pastel7"), span(Info.win_m, "pastel8")),
    line(span(" comp: ", "pastel9"), span(Info.comp, "pastel10")),
    line(span(" term: ", "pastel1"), span(Info.term, "pastel2")),
    line(span(" shell: ", "pastel3"), span(Info.shell, "pastel4")),
    line(span(" text editor: ", "pastel5"), span(Info.text_e, "pastel6")),
    line(span(" cpu: ", "pastel7"), span(Info.cpu_n .. " (" .. Info.cpu_c .. " cores)", "pastel8")),
    line(span(" cpu usage: ", "pastel9"), span(Info.cpu_u .. "%", "pastel10")),
    line(span(" cpu temp: ", "pastel1"), span(Info.cpu_t .. "°C", "pastel2")),
    line(span(" ram: ", "pastel3"), span(Info.ram.avail .. "/" .. Info.ram.total, "pastel4")),
    line(span(" gpu: ", "pastel5"), span(Info.gpu_n, "pastel6")),
    line(span(" gpu freq: ", "pastel7"), span(Info.gpu_f .. "GHz", "pastel8")),
    line(span(" gpu temp: ", "pastel9"), span(Info.gpu_t .. "°C", "pastel10")),
    line(span(" vram: ", "pastel1"), span(Info.vram.avail .. "/" .. Info.vram.total, "pastel2")),
}
-- disk lines --
for i = 1, #Info.disks do
    local d = Info.disks[i]
    table.insert(LINES, line(
            span(" disk" .. i .. ": ", "pastel1"),
            span(d.name .. "@" .. d.mnt .. " free " .. d.mem.avail, "pastel2")
    ))
end

-- media lines --
if Info.media and #Info.media > 0 then
    for i = 1, #Info.media do
        local m = Info.media[i]
        local status = m.paused and "paused" or "playing"
        table.insert(LINES, line(
                span(" media: ", "pastel3"),
                span(m.artist .. " - " .. m.song, "pastel4"),
                span(" [" .. status .. "]", "pastel5"),
                span(" " .. m.name, "pastel6")
        ))
    end
end
