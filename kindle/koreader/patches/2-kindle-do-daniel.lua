--[[
Kindle do Daniel: home screen dashboard for KOReader's file browser.

At the top of the file browser:
  - day of the week, date and time (title, updated every minute)
  - "Kindle do Daniel" in a graffiti-style font
  - books read (stock Kindle "read" marks + books marked Finished in KOReader,
    each book counted once) and average pages read per week (KOReader
    statistics). Tap "livros lidos" for the shelf by genre (like the
    bibliotecury site); tap "págs/semana" for a chart of pages per week.
In the list view: bigger book titles, smaller author names.

To turn it off: delete or rename this file (koreader/patches/) and restart KOReader.
--]]

local FileManager = require("apps/filemanager/filemanager")
local TitleBar = require("ui/widget/titlebar")
local VerticalGroup = require("ui/widget/verticalgroup")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local CenterContainer = require("ui/widget/container/centercontainer")
local FrameContainer = require("ui/widget/container/framecontainer")
local InputContainer = require("ui/widget/container/inputcontainer")
local TextWidget = require("ui/widget/textwidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local LineWidget = require("ui/widget/linewidget")
local Button = require("ui/widget/button")
local Widget = require("ui/widget/widget")
local GestureRange = require("ui/gesturerange")
local UIManager = require("ui/uimanager")
local Blitbuffer = require("ffi/blitbuffer")
local DataStorage = require("datastorage")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local Size = require("ui/size")
local Device = require("device")
local lfs = require("libs/libkoreader-lfs")
local logger = require("logger")
local Screen = Device.screen

local TITLE_TEXT = "Kindle do Daniel"
local TITLE_FONT = "custom/SedgwickAveDisplay-Regular.ttf"
local TITLE_SIZE = 40          -- before KOReader's DPI scaling
local STOCK_DB = "/var/local/cc.db"
local LIST_TITLE_SCALE = 1.25  -- list view: book title bigger
local LIST_AUTHOR_SCALE = 0.75 -- list view: author smaller
local CHART_WEEKS = 12

local WEEKDAYS = { "domingo", "segunda-feira", "terça-feira", "quarta-feira",
                   "quinta-feira", "sexta-feira", "sábado" }
local MONTHS = { "janeiro", "fevereiro", "março", "abril", "maio", "junho", "julho",
                 "agosto", "setembro", "outubro", "novembro", "dezembro" }

local function nowText()
    local t = os.date("*t")
    return string.format("%s, %d de %s  ·  %02d:%02d",
        WEEKDAYS[t.wday], t.day, MONTHS[t.month], t.hour, t.min)
end

---------------------------------------------------------------- books read

-- Same book, different file names: compare a short normalised key.
local function bookKey(name)
    name = name:gsub("%.[%w]+$", "")
    name = name:gsub("%.amazon$", "")
    name = name:gsub(" %-%- .*$", "")
    name = name:gsub("%((%a+) Edition%)", "")
    name = name:gsub("^%d%d%d%d Ray Bradbury %- ", "")
    name = name:lower():gsub("[^%w]", "")
    return name:sub(1, 14)
end

local function stockReadKeys(keys)
    local ok, err = pcall(function()
        local SQ3 = require("lua-ljsqlite3/init")
        local conn = SQ3.open(STOCK_DB, "ro")
        local res = conn:exec("SELECT p_titles_0_nominal FROM Entries WHERE p_readState = 2 AND p_type LIKE 'Entry:Item%'")
        if res and res[1] then
            for _, title in ipairs(res[1]) do
                keys[bookKey(tostring(title))] = true
            end
        end
        conn:close()
    end)
    if not ok then logger.warn("Kindle do Daniel: could not read stock library:", err) end
end

local function koreaderFinishedKeys(keys, dir)
    local ok, BookList = pcall(require, "ui/widget/booklist")
    if not ok or not dir or lfs.attributes(dir, "mode") ~= "directory" then return end
    for entry in lfs.dir(dir) do
        local path = dir .. "/" .. entry
        if entry:sub(1, 1) ~= "." and lfs.attributes(path, "mode") == "file" then
            local okst, status = pcall(BookList.getBookStatus, path)
            if okst and status == "complete" then
                keys[bookKey(entry)] = true
            end
        end
    end
end

-- Every book in the books folder (files only; shortcut EPUBs included).
local function libraryKeys(keys, dir)
    if not dir or lfs.attributes(dir, "mode") ~= "directory" then return end
    for entry in lfs.dir(dir) do
        if entry:sub(1, 1) ~= "." and lfs.attributes(dir .. "/" .. entry, "mode") == "file" then
            keys[bookKey(entry)] = true
        end
    end
end

-- Genres, spine colours and read marks from the bibliotecury site.
local GENRES_FILE = DataStorage:getSettingsDir() .. "/kindle-do-daniel-generos.lua"

local function loadGenres()
    local ok, data = pcall(dofile, GENRES_FILE)
    if not ok or type(data) ~= "table" then data = {} end
    data.generos = data.generos or {}
    data.livros = data.livros or {}
    return data
end

-- Books read: Amazon's read marks + KOReader "finished" + read on the site.
local function readKeySet(dir)
    local keys = {}
    stockReadKeys(keys)
    koreaderFinishedKeys(keys, dir)
    for name, b in pairs(loadGenres().livros) do
        if b.lido then keys[bookKey(name)] = true end
    end
    return keys
end

-- Returns books read and books in total. The total also includes any book
-- marked read in Amazon's reader that is not in the folder, so read <= total.
local function countRead()
    local dir = G_reader_settings:readSetting("home_dir")
    local keys = readKeySet(dir)
    local n = 0
    for _ in pairs(keys) do n = n + 1 end
    libraryKeys(keys, dir)
    local total = 0
    for _ in pairs(keys) do total = total + 1 end
    if n > 0 then
        G_reader_settings:saveSetting("kindle_do_daniel_last_count", n)
        G_reader_settings:saveSetting("kindle_do_daniel_last_total", total)
    else
        n = G_reader_settings:readSetting("kindle_do_daniel_last_count") or 0
        total = math.max(total, G_reader_settings:readSetting("kindle_do_daniel_last_total") or 0)
    end
    return n, total
end

---------------------------------------------------------------- pages per week

local WEEK = 7 * 24 * 3600
local MONDAY0 = 4 * 24 * 3600 -- 1970-01-05 was a Monday

local function tzOffset()
    local now = os.time()
    return os.difftime(now, os.time(os.date("!*t", now)))
end

local function weekIndex(ts, tz)
    return math.floor((ts + tz - MONDAY0) / WEEK)
end

-- Returns { [week_index] = pages }, first_week, current_week
local function pagesPerWeek()
    local tz = tzOffset()
    local current = weekIndex(os.time(), tz)
    local weeks, first = {}, nil
    local ok, err = pcall(function()
        local SQ3 = require("lua-ljsqlite3/init")
        local conn = SQ3.open(DataStorage:getSettingsDir() .. "/statistics.sqlite3", "ro")
        local sql = string.format([[
            SELECT CAST((start_time + %d - %d) / %d AS INTEGER) AS wk,
                   count(DISTINCT id_book * 1000000 + page)
            FROM page_stat_data GROUP BY wk]], tz, MONDAY0, WEEK)
        local res = conn:exec(sql)
        if res and res[1] then
            for i = 1, #res[1] do
                local wk, n = tonumber(res[1][i]), tonumber(res[2][i])
                if wk and n then
                    weeks[wk] = n
                    if not first or wk < first then first = wk end
                end
            end
        end
        conn:close()
    end)
    if not ok then logger.info("Kindle do Daniel: no reading statistics yet:", err) end
    return weeks, first, current
end

local function averagePerWeek(weeks, first, current)
    if not first then return nil end
    local total = 0
    for _, n in pairs(weeks) do total = total + n end
    return math.floor(total / math.max(1, current - first + 1) + 0.5), total
end

---------------------------------------------------------------- chart screen

local BarChart = Widget:extend{ width = nil, height = nil, values = nil, labels = nil, avg = nil }

function BarChart:getSize()
    return Geom:new{ w = self.width, h = self.height }
end

local function drawText(bb, text, face, cx, y, color)
    local tw = TextWidget:new{ text = text, face = face, fgcolor = color }
    local w = tw:getSize().w
    tw:paintTo(bb, math.floor(cx - w / 2), y)
    tw:free()
end

function BarChart:paintTo(bb, x, y)
    self.dimen = Geom:new{ x = x, y = y, w = self.width, h = self.height }
    local n = #self.values
    local small = Font:getFace("cfont", 14)
    local label_h = Screen:scaleBySize(26)
    local top_pad = Screen:scaleBySize(30)
    local plot_h = self.height - label_h - top_pad
    local max = 1
    for _, v in ipairs(self.values) do if v > max then max = v end end
    local slot = math.floor(self.width / n)
    local bar_w = math.floor(slot * 0.62)
    local base_y = y + top_pad + plot_h
    for i, v in ipairs(self.values) do
        local cx = x + (i - 0.5) * slot
        local h = math.floor(plot_h * v / max)
        if h > 0 then
            bb:paintRect(math.floor(cx - bar_w / 2), base_y - h, bar_w, h,
                i == n and Blitbuffer.COLOR_BLACK or Blitbuffer.COLOR_DARK_GRAY)
        end
        if v > 0 then
            drawText(bb, tostring(v), small, cx, base_y - h - Screen:scaleBySize(22), Blitbuffer.COLOR_BLACK)
        end
        drawText(bb, self.labels[i], small, cx, base_y + Screen:scaleBySize(6), Blitbuffer.COLOR_BLACK)
    end
    bb:paintRect(x, base_y, self.width, Size.line.thick, Blitbuffer.COLOR_BLACK)
    if self.avg and self.avg > 0 then
        local ay = base_y - math.floor(plot_h * self.avg / max)
        local dash = Screen:scaleBySize(10)
        for dx = 0, self.width - dash, 2 * dash do
            bb:paintRect(x + dx, ay, dash, Size.line.medium, Blitbuffer.COLOR_BLACK)
        end
    end
end

local ChartScreen = InputContainer:extend{}

function ChartScreen:init()
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = sw, h = sh }
    self.ges_events = { TapClose = { GestureRange:new{ ges = "tap", range = self.dimen } } }

    local weeks, first, current = pagesPerWeek()
    local avg, total = averagePerWeek(weeks, first, current)
    local values, labels = {}, {}
    local tz = tzOffset()
    for i = CHART_WEEKS - 1, 0, -1 do
        local wk = current - i
        table.insert(values, weeks[wk] or 0)
        local monday = wk * WEEK + MONDAY0 - tz
        table.insert(labels, os.date("%d/%m", monday))
    end
    local inner_w = sw - 2 * Size.padding.large * 2
    local okface, title_face = pcall(Font.getFace, Font, TITLE_FONT, 30)
    if not okface or not title_face then title_face = Font:getFace("tfont", 26) end
    local summary
    if avg then
        summary = string.format("Média: %d págs/semana   ·   Total: %d páginas", avg, total)
    else
        summary = "Ainda sem dados: as páginas contam a partir de agora, lendo no KOReader."
    end
    local content = VerticalGroup:new{
        align = "center",
        VerticalSpan:new{ width = Screen:scaleBySize(30) },
        TextWidget:new{ text = "Páginas por semana", face = title_face },
        VerticalSpan:new{ width = Screen:scaleBySize(10) },
        TextBoxWidget:new{ text = summary, face = Font:getFace("cfont", 18), width = inner_w, alignment = "center" },
        VerticalSpan:new{ width = Screen:scaleBySize(30) },
        BarChart:new{ width = inner_w, height = math.floor(sh * 0.55), values = values, labels = labels, avg = avg },
        VerticalSpan:new{ width = Screen:scaleBySize(30) },
        TextBoxWidget:new{
            text = "Últimas " .. CHART_WEEKS .. " semanas (semana começa na segunda). Linha tracejada = média.\nToque para voltar.",
            face = Font:getFace("cfont", 14), width = inner_w, alignment = "center",
        },
    }
    self[1] = FrameContainer:new{
        background = Blitbuffer.COLOR_WHITE, bordersize = 0, padding = 0, margin = 0,
        width = sw, height = sh,
        CenterContainer:new{ dimen = Geom:new{ w = sw, h = content:getSize().h }, content },
    }
end

function ChartScreen:onTapClose()
    UIManager:close(self)
    return true
end

function ChartScreen:onShow()
    UIManager:setDirty(self, "full")
end

function ChartScreen:onCloseWidget()
    UIManager:setDirty(nil, "full")
end

---------------------------------------------------------------- shelf by genre

-- Tap "X de Y livros lidos" to open the shelf: every book in the books
-- folder as a spine, grouped by genre like the bibliotecury site, with a tab
-- per genre. Read books are filled in their site colour (in grey) with a dot
-- in the circle; unread books are white with an empty circle. Genres and
-- colours come from settings/kindle-do-daniel-generos.lua (made from the
-- site); books that are not in it go under "Outros". Tap a spine to open it.
local OTHER_GENRE = "Outros"
local SPINE_READ_BG, SPINE_READ_FG = 70, 240 -- read but no colour from the site
local SPINE_TURN = 90 -- rotation for vertical text (top-to-bottom)

local function pxFace(name, px)
    local size = math.max(6, math.floor(px * 100 / Screen:scaleBySize(100) + 0.5))
    local ok, face = pcall(Font.getFace, Font, name, size)
    if ok and face then return face end
    return Font:getFace("cfont", size)
end

local function plainTitle(name)
    local t = name:gsub("%.amazon%.epub$", ""):gsub("%.[%w]+$", "")
    return (t:gsub(" %- .*$", ""))
end

local function sortKey(s)
    return (tostring(s or ""):lower():gsub("[^%w]", ""))
end

local function shelfBooks()
    local data = loadGenres()
    local dir = G_reader_settings:readSetting("home_dir")
    local read = readKeySet(dir)
    local order = {}
    for i, g in ipairs(data.generos) do order[g] = i end
    local books = {}
    if dir and lfs.attributes(dir, "mode") == "directory" then
        for name in lfs.dir(dir) do
            local path = dir .. "/" .. name
            if name:sub(1, 1) ~= "." and lfs.attributes(path, "mode") == "file" then
                local info = data.livros[name] or {}
                local genre = info.genero
                if not genre or genre == "" then genre = OTHER_GENRE end
                table.insert(books, {
                    path = path,
                    titulo = info.titulo or plainTitle(name),
                    autor = info.autor or "",
                    genero = genre,
                    gpos = order[genre] or (#data.generos + 1),
                    bg = info.bg, fg = info.fg,
                    lido = read[bookKey(name)] or false,
                })
            end
        end
    end
    table.sort(books, function(a, b)
        if a.gpos ~= b.gpos then return a.gpos < b.gpos end
        local sa, sb = sortKey(a.autor), sortKey(b.autor)
        if sa ~= sb then return sa < sb end
        return sortKey(a.titulo) < sortKey(b.titulo)
    end)
    local genres, seen = {}, {}
    for _, b in ipairs(books) do
        if not seen[b.genero] then seen[b.genero] = true; table.insert(genres, b.genero) end
    end
    return books, genres
end

-- Text turned to run top-to-bottom, centred in a box of width w starting at y.
local function paintVertical(bb, text, face, bold, x, y, w, max_len, fg, bg)
    if text == "" or max_len < 8 then return 0 end
    local tw = TextWidget:new{ text = text, face = face, bold = bold, fgcolor = fg, max_width = max_len }
    local sz = tw:getSize()
    local tmp = Blitbuffer.new(sz.w, sz.h, Blitbuffer.TYPE_BB8)
    tmp:fill(bg)
    tw:paintTo(tmp, 0, 0)
    tw:free()
    local rot = tmp:rotatedCopy(SPINE_TURN)
    tmp:free()
    local rw, rh = rot:getWidth(), rot:getHeight()
    bb:blitFrom(rot, x + math.floor((w - rw) / 2), y, 0, 0, rw, rh)
    rot:free()
    return rh
end

local function inRect(r, p)
    return r and p.x >= r.x and p.x < r.x + r.w and p.y >= r.y and p.y < r.y + r.h
end

local ShelfScreen = InputContainer:extend{}

function ShelfScreen:init()
    local sw, sh = Screen:getWidth(), Screen:getHeight()
    self.dimen = Geom:new{ x = 0, y = 0, w = sw, h = sh }
    self.ges_events = {
        TapShelf = { GestureRange:new{ ges = "tap", range = self.dimen } },
        SwipeShelf = { GestureRange:new{ ges = "swipe", range = self.dimen } },
    }
    self.books, self.genres = shelfBooks()
    self.filter = nil -- nil = Todos
    self.page = 1
end

function ShelfScreen:getSize()
    return self.dimen
end

function ShelfScreen:visible()
    local list = {}
    for _, b in ipairs(self.books) do
        if not self.filter or b.genero == self.filter then table.insert(list, b) end
    end
    return list
end

function ShelfScreen:paintSpine(bb, b, num, x, y, w, h)
    local bg, fg
    if b.lido then
        bg = Blitbuffer.Color8(b.bg or SPINE_READ_BG)
        fg = Blitbuffer.Color8(b.bg and b.fg or SPINE_READ_FG)
        bb:paintRect(x, y, w, h, bg)
    else
        bg, fg = Blitbuffer.COLOR_WHITE, Blitbuffer.COLOR_BLACK
        bb:paintRect(x, y, w, h, bg)
        bb:paintBorder(x, y, w, h, math.max(2, math.floor(w / 30)), fg)
    end
    local pad = math.floor(w * 0.16)
    -- circle mark at the top; dot inside = read
    local r = math.floor(w * 0.24)
    local cx, cy = x + math.floor(w / 2), y + pad + r
    bb:paintCircle(cx, cy, r, fg, math.max(2, math.floor(w / 28)))
    if b.lido then bb:paintCircle(cx, cy, math.floor(r * 0.42), fg) end
    -- number box at the bottom
    local nface = pxFace("cfont", math.floor(w * 0.22))
    local ntw = TextWidget:new{ text = string.format("%02d", num), face = nface, bold = true, fgcolor = fg }
    local nsz = ntw:getSize()
    local bw, bh = nsz.w + 2 * math.floor(w * 0.07), nsz.h
    local bx, by = x + math.floor((w - bw) / 2), y + h - pad - bh
    ntw:paintTo(bb, bx + math.floor((bw - nsz.w) / 2), by)
    ntw:free()
    bb:paintBorder(bx, by, bw, bh, math.max(1, math.floor(w / 40)), fg)
    -- surname (small caps-like, bold) above the number, title in the middle
    local top = cy + r + pad
    local bottom = by - math.floor(pad * 0.8)
    local sur = b.autor ~= "" and b.autor:upper() or ""
    local sface = pxFace("cfont", math.floor(w * 0.2))
    local sur_len = 0
    if sur ~= "" then
        local stw = TextWidget:new{ text = sur, face = sface, bold = true }
        sur_len = math.min(stw:getSize().w, math.floor((bottom - top) * 0.4))
        stw:free()
        paintVertical(bb, sur, sface, true, x, bottom - sur_len, w, sur_len, fg, bg)
    end
    local title_len = bottom - top - (sur_len > 0 and sur_len + pad or 0)
    paintVertical(bb, b.titulo, pxFace("noto/NotoSerif-Regular.ttf", math.floor(w * 0.36)), false,
        x, top, w, title_len, fg, bg)
end

function ShelfScreen:paintTo(bb, x, y)
    local sw, sh = self.dimen.w, self.dimen.h
    local BLACK, WHITE = Blitbuffer.COLOR_BLACK, Blitbuffer.COLOR_WHITE
    bb:paintRect(x, y, sw, sh, WHITE)
    local pad = math.floor(sw * 0.04)
    local rects = { tabs = {}, spines = {} }
    self.rects = rects

    -- title and close button
    local okface, title_face = pcall(Font.getFace, Font, TITLE_FONT, 30)
    if not okface or not title_face then title_face = Font:getFace("tfont", 26) end
    local cy = pad
    local ttw = TextWidget:new{ text = "Biblioteca", face = title_face }
    local tsz = ttw:getSize()
    ttw:paintTo(bb, math.floor((sw - tsz.w) / 2), cy)
    ttw:free()
    local xtw = TextWidget:new{ text = "×", face = pxFace("cfont", math.floor(sw * 0.06)) }
    local xsz = xtw:getSize()
    xtw:paintTo(bb, sw - pad - xsz.w, cy + math.floor((tsz.h - xsz.h) / 2))
    xtw:free()
    rects.close = { x = sw - pad - xsz.w * 2, y = 0, w = xsz.w * 2 + pad, h = cy + tsz.h + pad }
    cy = cy + tsz.h + math.floor(pad * 0.6)

    -- tabs: "Todos" on its own row, genres below (wrapping), active = black
    local tface = pxFace("cfont", math.floor(sw * 0.026))
    local th = math.floor(sw * 0.058)
    local tpad = math.floor(sw * 0.022)
    local line = math.max(2, math.floor(sw / 600))
    local function tabWidth(label)
        local tw = TextWidget:new{ text = label, face = tface }
        local w = tw:getSize().w + 2 * tpad
        tw:free()
        return w
    end
    local function paintTab(label, value, tx, ty, tw_)
        local on = (self.filter == value)
        if on then bb:paintRect(tx, ty, tw_, th, BLACK) end
        bb:paintBorder(tx, ty, tw_, th, line, BLACK)
        local tw = TextWidget:new{ text = label, face = tface, fgcolor = on and WHITE or BLACK }
        local s = tw:getSize()
        tw:paintTo(bb, tx + math.floor((tw_ - s.w) / 2), ty + math.floor((th - s.h) / 2))
        tw:free()
        table.insert(rects.tabs, { x = tx, y = ty, w = tw_, h = th, value = value or false })
    end
    local tw0 = tabWidth("Todos")
    paintTab("Todos", nil, math.floor((sw - tw0) / 2), cy, tw0)
    cy = cy + th + math.floor(th * 0.35)
    local rows, row, row_w = {}, {}, 0
    local max_w = sw - 2 * pad
    for _, g in ipairs(self.genres) do
        local w = tabWidth(g)
        if #row > 0 and row_w + w - line > max_w then
            table.insert(rows, { items = row, w = row_w }); row, row_w = {}, 0
        end
        table.insert(row, { g = g, w = w })
        row_w = row_w + w - (#row > 1 and line or 0)
    end
    if #row > 0 then table.insert(rows, { items = row, w = row_w }) end
    for _, r in ipairs(rows) do
        local tx = math.floor((sw - r.w) / 2)
        for _, it in ipairs(r.items) do
            paintTab(it.g, it.g, tx, cy, it.w)
            tx = tx + it.w - line
        end
        cy = cy + th - line
    end
    cy = cy + math.floor(pad * 0.6)

    -- count for the current tab
    local list = self:visible()
    local nread = 0
    for _, b in ipairs(list) do if b.lido then nread = nread + 1 end end
    local ctw = TextWidget:new{
        text = string.format("%d de %d %s", nread, #list, nread == 1 and "livro lido" or "livros lidos"),
        face = pxFace("cfont", math.floor(sw * 0.03)),
    }
    local csz = ctw:getSize()
    ctw:paintTo(bb, math.floor((sw - csz.w) / 2), cy)
    ctw:free()
    cy = cy + csz.h + math.floor(pad * 0.5)

    -- shelves
    local footer_h = math.floor(sw * 0.07)
    local per_row = 15
    local slot = math.floor(max_w / per_row)
    local gap = math.max(3, math.floor(slot * 0.12))
    local spine_w = slot - gap
    local shelf_th = math.max(4, math.floor(sw / 250))
    local row_gap = math.floor(pad * 0.6)
    local avail = sh - footer_h - cy
    local nrows = math.max(1, math.floor(avail / (spine_w * 4.5 + shelf_th + row_gap)))
    local spine_h = math.floor(avail / nrows) - shelf_th - row_gap
    local per_page = per_row * nrows
    self.pages = math.max(1, math.ceil(#list / per_page))
    if self.page > self.pages then self.page = self.pages end
    local first = (self.page - 1) * per_page + 1
    for r = 0, nrows - 1 do
        local base = cy + (r + 1) * (spine_h + shelf_th + row_gap) - shelf_th - row_gap
        local i0 = first + r * per_row
        local count = math.min(per_row, #list - i0 + 1)
        if count <= 0 then break end
        local row_w = count * slot - gap
        local sx = math.floor((sw - row_w) / 2)
        for k = 0, count - 1 do
            local idx = i0 + k
            local b = list[idx]
            local bx = sx + k * slot
            local ok, err = pcall(self.paintSpine, self, bb, b, idx, bx, base - spine_h, spine_w, spine_h)
            if not ok then logger.warn("Kindle do Daniel: spine failed:", err) end
            table.insert(rects.spines, { x = bx, y = base - spine_h, w = spine_w, h = spine_h, book = b })
        end
        bb:paintRect(pad, base, max_w, shelf_th, BLACK)
    end

    -- footer: pages or hint
    local fface = pxFace("cfont", math.floor(sw * 0.024))
    local ftext = "Toque num livro para abrir"
    if self.pages > 1 then
        ftext = string.format("‹   %d / %d   ›     ·     deslize para mudar de página", self.page, self.pages)
    end
    local ftw = TextWidget:new{ text = ftext, face = fface, fgcolor = Blitbuffer.COLOR_DARK_GRAY }
    local fsz = ftw:getSize()
    ftw:paintTo(bb, math.floor((sw - fsz.w) / 2), sh - footer_h + math.floor((footer_h - fsz.h) / 2))
    ftw:free()
    rects.prev = { x = 0, y = sh - footer_h, w = math.floor(sw / 2), h = footer_h }
    rects.next = { x = math.floor(sw / 2), y = sh - footer_h, w = sw - math.floor(sw / 2), h = footer_h }
end

function ShelfScreen:refresh()
    UIManager:setDirty(self, "ui")
end

function ShelfScreen:onTapShelf(_, ges)
    local p, rects = ges.pos, self.rects
    if not rects then return true end
    if inRect(rects.close, p) then
        UIManager:close(self)
        return true
    end
    for _, t in ipairs(rects.tabs) do
        if inRect(t, p) then
            self.filter = t.value or nil
            self.page = 1
            self:refresh()
            return true
        end
    end
    for _, s in ipairs(rects.spines) do
        if inRect(s, p) then
            local path = s.book.path
            UIManager:close(self)
            UIManager:nextTick(function()
                if FileManager.instance then
                    FileManager.instance:openFile(path)
                else
                    require("apps/reader/readerui"):showReader(path)
                end
            end)
            return true
        end
    end
    if self.pages and self.pages > 1 then
        if inRect(rects.prev, p) then return self:onSwipeShelf(nil, { direction = "east" }) end
        if inRect(rects.next, p) then return self:onSwipeShelf(nil, { direction = "west" }) end
    end
    return true
end

function ShelfScreen:onSwipeShelf(_, ges)
    local pages = self.pages or 1
    if ges.direction == "west" and self.page < pages then
        self.page = self.page + 1; self:refresh()
    elseif ges.direction == "east" and self.page > 1 then
        self.page = self.page - 1; self:refresh()
    elseif ges.direction == "south" then
        UIManager:close(self)
    end
    return true
end

function ShelfScreen:onShow()
    UIManager:setDirty(self, "full")
end

function ShelfScreen:onCloseWidget()
    UIManager:setDirty(nil, "full")
end

---------------------------------------------------------------- dashboard

local function readText()
    local n, total = countRead()
    return string.format("%d de %d %s  ›", n, total, n == 1 and "livro lido" or "livros lidos")
end

local function pagesText()
    local weeks, first, current = pagesPerWeek()
    local avg = averagePerWeek(weeks, first, current)
    return string.format("%s págs/semana  ›", avg and tostring(avg) or "–")
end

local function addDashboard(tb)
    local width = tb.width or Screen:getWidth()
    local okface, title_face = pcall(Font.getFace, Font, TITLE_FONT, TITLE_SIZE)
    if not okface or not title_face then title_face = Font:getFace("tfont", 30) end

    local dash = VerticalGroup:new{
        align = "center",
        CenterContainer:new{
            dimen = Geom:new{ w = width, h = Screen:scaleBySize(TITLE_SIZE * 1.45) },
            TextWidget:new{ text = TITLE_TEXT, face = title_face },
        },
        HorizontalGroup:new{
            align = "center",
            Button:new{
                text = readText(),
                bordersize = 0,
                text_font_face = "cfont",
                text_font_size = 18,
                text_font_bold = false,
                show_parent = tb.show_parent,
                callback = function() UIManager:show(ShelfScreen:new{}) end,
            },
            TextWidget:new{ text = "·", face = Font:getFace("cfont", 18) },
            Button:new{
                text = pagesText(),
                bordersize = 0,
                text_font_face = "cfont",
                text_font_size = 18,
                text_font_bold = false,
                show_parent = tb.show_parent,
                callback = function() UIManager:show(ChartScreen:new{}) end,
            },
        },
        VerticalSpan:new{ width = Screen:scaleBySize(6) },
        LineWidget:new{ dimen = Geom:new{ w = width - 2 * Size.padding.large, h = Size.line.thick } },
        VerticalSpan:new{ width = Screen:scaleBySize(4) },
    }
    local h0 = tb.titlebar_height
    local wrapper = VerticalGroup:new{
        overlap_align = "center",
        VerticalSpan:new{ width = h0 },
        dash,
    }
    table.insert(tb, wrapper)
    tb.titlebar_height = h0 + dash:getSize().h
    tb.dimen.h = tb.titlebar_height
    tb._size = nil
    tb:getSize()
    tb._size.h = tb.titlebar_height
end

-- Keep the clock in the title current while the file browser is open.
local clock_tb
local function tick()
    if clock_tb and FileManager.instance and FileManager.instance.title_bar == clock_tb then
        clock_tb:setTitle(nowText())
        local t = os.date("*t")
        UIManager:scheduleIn(60 - t.sec + 1, tick)
    else
        clock_tb = nil
    end
end

local orig_setupLayout = FileManager.setupLayout
FileManager.setupLayout = function(self, ...)
    local orig_new = TitleBar.new
    local done = false
    TitleBar.new = function(cls, o, ...)
        if not done and o and o.left_icon == "home" then
            done = true
            o.title = nowText()
            local tb = orig_new(cls, o, ...)
            local ok, err = pcall(addDashboard, tb)
            if not ok then logger.warn("Kindle do Daniel: dashboard failed:", err) end
            return tb
        end
        return orig_new(cls, o, ...)
    end
    local ok, err = pcall(orig_setupLayout, self, ...)
    TitleBar.new = orig_new
    if not ok then error(err) end
    UIManager:unschedule(tick)
    clock_tb = self.title_bar
    local t = os.date("*t")
    UIManager:scheduleIn(60 - t.sec + 1, tick)
end

---------------------------------------------------------------- list view fonts

-- The cover browser's list view builds the title (bold) and the authors with
-- TextBoxWidget from listmenu.lua: make titles bigger and authors smaller.
local orig_tbw_new = TextBoxWidget.new
TextBoxWidget.new = function(cls, o, ...)
    if o and o.face and o.face.orig_size and o.alignment == "left" then
        local info = debug.getinfo(2, "S")
        if info and info.source and info.source:find("listmenu%.lua") then
            local scale = o.bold and LIST_TITLE_SCALE or LIST_AUTHOR_SCALE
            local okf, face = pcall(Font.getFace, Font, "cfont", math.max(8, math.floor(o.face.orig_size * scale)))
            if okf and face then o.face = face end
        end
    end
    return orig_tbw_new(cls, o, ...)
end

---------------------------------------------------------------- Amazon books

-- Shortcut EPUBs (*.amazon.epub in the books folder) stand for Amazon books
-- that only Amazon's reader can open. Opening one closes KOReader and opens
-- the real book in Amazon's reader once KOReader has exited.
local AMAZON_MAP = DataStorage:getSettingsDir() .. "/kindle-do-daniel-amazon.lua"
local Event = require("ui/event")
local ReaderUI = require("apps/reader/readerui")

local function amazonTarget(file)
    if type(file) ~= "string" or not file:find("%.amazon%.epub$") then return nil end
    local ok, map = pcall(dofile, AMAZON_MAP)
    if not ok or type(map) ~= "table" then return nil end
    return map[file:match("([^/]+)$")]
end

local function urlencode(s)
    return (s:gsub("[^%w%-%._~/]", function(c) return string.format("%%%02X", c:byte()) end))
end

local function openInAmazonReader(stub, target)
    local now = os.time()
    pcall(lfs.touch, stub, now, now) -- so it moves to the top of the list
    local ok, ReadHistory = pcall(require, "readhistory")
    if ok then pcall(ReadHistory.addItem, ReadHistory, stub, now) end
    local uri = "app://com.lab126.booklet.reader" .. urlencode(target)
    os.execute("setsid sh -c 'while ps | grep -q \"[r]eader.lua\"; do sleep 1; done; sleep 3; " ..
        "lipc-set-prop com.lab126.appmgrd start \"" .. uri .. "\"' >/dev/null 2>&1 &")
    UIManager:broadcastEvent(Event:new("Exit"))
end

local orig_showReader = ReaderUI.showReader
ReaderUI.showReader = function(self, file, ...)
    local target = amazonTarget(file)
    if target then
        openInAmazonReader(file, target)
        return
    end
    return orig_showReader(self, file, ...)
end

---------------------------------------------------------------- most recent first

-- Sort the books by the last time they were read, in KOReader (reading
-- history) or in Amazon's reader (stock library's last access time).
local BookList = require("ui/widget/booklist")
local ffiUtil = require("ffi/util")
local recent_stock -- bookKey -> last access, refreshed each time the browser opens

local function loadStockAccess()
    recent_stock = {}
    pcall(function()
        local SQ3 = require("lua-ljsqlite3/init")
        local conn = SQ3.open(STOCK_DB, "ro")
        local res = conn:exec("SELECT p_titles_0_nominal, p_lastAccess FROM Entries WHERE p_type LIKE 'Entry:Item%' AND p_lastAccess IS NOT NULL")
        if res and res[1] then
            for i = 1, #res[1] do
                local k, t = bookKey(tostring(res[1][i])), tonumber(res[2][i]) or 0
                if t > (recent_stock[k] or 0) then recent_stock[k] = t end
            end
        end
        conn:close()
    end)
end

BookList.collates.kdd_recent = {
    text = "lidos recentemente (KOReader + Amazon)",
    menu_order = 35,
    can_collate_mixed = false,
    init_sort_func = function(cache)
        if not recent_stock then loadStockAccess() end
        local koreader = {}
        local ok, ReadHistory = pcall(require, "readhistory")
        if ok and ReadHistory.hist then
            for _, v in ipairs(ReadHistory.hist) do
                if v.file and v.time and (koreader[v.file] or 0) < v.time then koreader[v.file] = v.time end
            end
        end
        local function lastRead(item)
            local name = item.path and item.path:match("([^/]+)$") or item.text or ""
            return math.max(koreader[item.path] or 0, recent_stock[bookKey(name)] or 0)
        end
        return function(a, b)
            local ta, tb = lastRead(a), lastRead(b)
            if ta ~= tb then return ta > tb end
            return ffiUtil.strcoll(a.text or "", b.text or "")
        end, cache
    end,
}

local orig_setupLayout2 = FileManager.setupLayout
FileManager.setupLayout = function(self, ...)
    recent_stock = nil -- re-read the stock library each time the browser is built
    return orig_setupLayout2(self, ...)
end

---------------------------------------------------------------- automatic time zone

-- autotz/autotz.sh looks up the time zone of the current internet connection
-- and sets it as the Kindle's time zone. It runs in the background (at most
-- every 30 minutes) at startup, on waking up and when Wi-Fi connects; the
-- clock follows within a minute.
local AUTOTZ = "/mnt/us/koreader/autotz/autotz.sh"

local function runAutoTz()
    if lfs.attributes(AUTOTZ, "mode") == "file" then
        os.execute("sh " .. AUTOTZ .. " >/dev/null 2>&1 &")
    end
end

local NetworkListener = require("ui/network/networklistener")
local orig_onNetworkConnected = NetworkListener.onNetworkConnected
NetworkListener.onNetworkConnected = function(self, ...)
    runAutoTz()
    if orig_onNetworkConnected then return orig_onNetworkConnected(self, ...) end
end
local orig_onResume = NetworkListener.onResume
NetworkListener.onResume = function(self, ...)
    runAutoTz()
    if orig_onResume then return orig_onResume(self, ...) end
end
runAutoTz()

---------------------------------------------------------------- one-time settings

-- Applied once at startup (before the file browser and its plugins load, so
-- KOReader doesn't overwrite them when it closes). Bump SETUP_VERSION to
-- apply a new set. After that they're normal settings you can change.
--   1: PDFs and DjVu open in reflow mode (text re-flowed to the Kindle's
--      screen); two-finger swipe left = brightness/warmth panel (file browser
--      and reader); in a book, two-finger swipe up = book map, two-finger
--      swipe down = page browser.
local SETUP_VERSION = 1
if (G_reader_settings:readSetting("kindle_do_daniel_setup") or 0) < SETUP_VERSION then
    local ok, err = pcall(function()
        G_reader_settings:saveSetting("kopt_text_wrap", 1)
        local LuaSettings = require("luasettings")
        local g = LuaSettings:open(DataStorage:getSettingsDir() .. "/gestures.lua")
        local fm, rd = g:readSetting("gesture_fm"), g:readSetting("gesture_reader")
        if type(fm) == "table" and type(rd) == "table" then
            fm.two_finger_swipe_west = { show_frontlight_dialog = true }
            rd.two_finger_swipe_west = { show_frontlight_dialog = true }
            rd.two_finger_swipe_north = { book_map = true }
            rd.two_finger_swipe_south = { page_browser = true }
            g:flush()
        end
    end)
    if ok then
        G_reader_settings:saveSetting("kindle_do_daniel_setup", SETUP_VERSION)
        G_reader_settings:flush()
    else
        logger.warn("Kindle do Daniel: one-time settings failed:", err)
    end
end

---------------------------------------------------------------- new Amazon books -> shortcuts

-- Books bought on Amazon or sent with Send to Kindle arrive in
-- documents/Downloads. Each time the file browser opens, any new one that
-- isn't already in the books folder gets a shortcut EPUB there (cover, title,
-- author) that opens it in Amazon's reader, so reading progress syncs with
-- the Kindle app on the phone (Whispersync). Dictionaries are skipped.
local SHORTCUT_EXTS = { kfx = true, azw = true, azw3 = true, azw8 = true, mobi = true, prc = true, pdf = true }
local last_shortcut_scan = 0

local function xmlEscape(s)
    return (s:gsub("&", "&amp;"):gsub("<", "&lt;"):gsub(">", "&gt;"):gsub('"', "&quot;"))
end

local function plainKey(s)
    s = s:gsub("%.[%w]+$", ""):gsub(" %-%- .*$", ""):gsub("%s*%([^()]*Edition%)", "")
    return (s:lower():gsub("[^%w]", ""))
end

-- Words of a name, lower case, for comparing "(Theroux Paul)" with "Paul Theroux".
local function nameWords(s)
    local w = {}
    for word in s:lower():gmatch("[^%s,;.]+") do w[word] = true end
    return w
end

local function cleanAmazonTitle(t, author)
    t = t:gsub(" %-%- .*$", ""):gsub("%s*%([^()]*Edition%)", ""):gsub("_ ", ": ")
    -- website tags in the file name, e.g. "(site.com, other.org)"
    t = t:gsub("%s*%([^()]*%w%.%a%a+[^()]*%)", "")
    t = t:gsub("^%s+", ""):gsub("%s+$", "")
    -- trailing "(Author)" when it's the book's author
    local group = t:match("%s*%(([^()]+)%)$")
    if group and author and author ~= "" then
        local a, g, same = nameWords(author), nameWords(group), true
        for word in pairs(g) do if not a[word] then same = false end end
        if same and next(g) then t = t:gsub("%s*%([^()]+%)$", "") end
    end
    return t
end

local function readFile(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local data = f:read("*a")
    f:close()
    return data
end

local function writeShortcut(path, title, author, cover)
    local Archiver = require("ffi/archiver")
    local epub = Archiver.Writer:new{}
    local tmp = path .. ".tmp"
    if not epub:open(tmp, "epub") then return false end
    local t, a = xmlEscape(title), xmlEscape(author)
    local now = os.time()
    epub:setZipCompression("store")
    epub:addFileFromMemory("mimetype", "application/epub+zip", now)
    epub:setZipCompression("deflate")
    epub:addFileFromMemory("META-INF/container.xml", [[<?xml version="1.0"?><container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container"><rootfiles><rootfile full-path="content.opf" media-type="application/oebps-package+xml"/></rootfiles></container>]], now)
    local cover_item = cover and '<item id="cover" href="cover.jpg" media-type="image/jpeg"/>' or ""
    local cover_meta = cover and '<meta name="cover" content="cover"/>' or ""
    epub:addFileFromMemory("content.opf", string.format([[<?xml version="1.0" encoding="utf-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="id">
<metadata xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:opf="http://www.idpf.org/2007/opf">
<dc:title>%s</dc:title><dc:creator opf:role="aut">%s</dc:creator><dc:language>pt</dc:language>
<dc:identifier id="id">kindle-do-daniel:%d</dc:identifier>
<dc:description>Livro da Amazon: abre no leitor da Amazon.</dc:description>%s</metadata>
<manifest>%s<item id="p" href="p.xhtml" media-type="application/xhtml+xml"/><item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/></manifest>
<spine toc="ncx"><itemref idref="p"/></spine></package>]], t, a, now, cover_meta, cover_item), now)
    epub:addFileFromMemory("toc.ncx", string.format([[<?xml version="1.0" encoding="utf-8"?><ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1"><head/><docTitle><text>%s</text></docTitle><navMap><navPoint id="p" playOrder="1"><navLabel><text>%s</text></navLabel><content src="p.xhtml"/></navPoint></navMap></ncx>]], t, t), now)
    epub:addFileFromMemory("p.xhtml", string.format([[<?xml version="1.0" encoding="utf-8"?><html xmlns="http://www.w3.org/1999/xhtml"><head><title>%s</title></head><body style="text-align:center">%s<h2>%s</h2><p>%s</p><p>Este livro é da Amazon e abre no leitor da Amazon.</p></body></html>]],
        t, cover and '<p><img src="cover.jpg" alt="" style="max-height:60%"/></p>' or "", t, a), now)
    if cover then
        epub:setZipCompression("store")
        epub:addFileFromMemory("cover.jpg", cover, now)
    end
    epub:close()
    return os.rename(tmp, path)
end

local function saveAmazonMap(map)
    local names = {}
    for k in pairs(map) do table.insert(names, k) end
    table.sort(names)
    local out = { "-- Kindle do Daniel: shortcut file -> Amazon book it opens in the stock reader", "return {" }
    for _, k in ipairs(names) do
        table.insert(out, string.format("    [%q] = %q,", k, map[k]))
    end
    table.insert(out, "}")
    local f = io.open(AMAZON_MAP .. ".tmp", "w")
    if not f then return false end
    f:write(table.concat(out, "\n"), "\n")
    f:close()
    return os.rename(AMAZON_MAP .. ".tmp", AMAZON_MAP)
end

local function makeAmazonShortcuts()
    local dir = G_reader_settings:readSetting("home_dir")
    if not dir or lfs.attributes(dir, "mode") ~= "directory" then return end
    local ok_map, map = pcall(dofile, AMAZON_MAP)
    if not ok_map or type(map) ~= "table" then map = {} end
    local known = {}
    for _, loc in pairs(map) do known[loc] = true end
    -- what's already in the books folder, by plain title
    local have = {}
    for name in lfs.dir(dir) do
        if name:sub(1, 1) ~= "." and lfs.attributes(dir .. "/" .. name, "mode") == "file" then
            local k = plainKey((name:gsub("%.amazon%.epub$", ""):gsub(" %- .*$", "")))
            if #k >= 4 then table.insert(have, k) end
        end
    end
    local function alreadyHave(k)
        for _, h in ipairs(have) do
            local n = math.min(#h, #k)
            if n >= 6 and h:sub(1, n) == k:sub(1, n) then return true end
            if h == k then return true end
            -- one title inside the other ("1954 Ray Bradbury - Fahrenheit 451")
            if (#h >= 8 and k:find(h, 1, true)) or (#k >= 8 and h:find(k, 1, true)) then return true end
        end
        return false
    end
    local rows = {}
    pcall(function()
        local SQ3 = require("lua-ljsqlite3/init")
        local conn = SQ3.open(STOCK_DB, "ro")
        local res = conn:exec("SELECT p_titles_0_nominal, p_location, coalesce(p_thumbnail,''), coalesce(j_credits,'') FROM Entries " ..
            "WHERE p_type LIKE 'Entry:Item%' AND p_cdeType IN ('EBOK','PDOC') AND p_location LIKE '/mnt/us/documents/Downloads/%'")
        if res and res[1] then
            for i = 1, #res[1] do
                table.insert(rows, { tostring(res[1][i]), tostring(res[2][i]), tostring(res[3][i]), tostring(res[4][i]) })
            end
        end
        conn:close()
    end)
    local changed = false
    for _, r in ipairs(rows) do
        local raw_title, loc, thumb, credits = r[1], r[2], r[3], r[4]
        local ext = (loc:match("%.(%w+)$") or ""):lower()
        local lower_title = raw_title:lower()
        local is_dict = lower_title:find("dicion") or lower_title:find("diccion") or lower_title:find("dictionn")
            or lower_title:find("dictionary") or lower_title:find("wörterbuch")
        if SHORTCUT_EXTS[ext] and not is_dict and not known[loc] and lfs.attributes(loc, "mode") == "file" then
            local author = credits:match('"display":"([^"]*)"') or ""
            local last, first = author:match("^([^,]+), (.+)$")
            if last then author = first .. " " .. last end
            local title = cleanAmazonTitle(raw_title, author)
            local key = plainKey(title)
            if #key >= 2 and not alreadyHave(key) then
                local safe = title:gsub('[:*?"<>|\\/]', ""):sub(1, 80):gsub("%s+$", "")
                local fname = safe .. ".amazon.epub"
                local cover = thumb ~= "" and readFile(thumb) or nil
                local okw, err = pcall(writeShortcut, dir .. "/" .. fname, title, author, cover)
                if okw and err then
                    map[fname] = loc
                    known[loc] = true
                    table.insert(have, key)
                    changed = true
                    logger.info("Kindle do Daniel: shortcut for new Amazon book:", fname)
                else
                    logger.warn("Kindle do Daniel: could not make shortcut for", title, err)
                end
            end
        end
    end
    if changed then saveAmazonMap(map) end
end

local orig_setupLayout3 = FileManager.setupLayout
FileManager.setupLayout = function(self, ...)
    if os.time() - last_shortcut_scan > 30 then
        last_shortcut_scan = os.time()
        local ok, err = pcall(makeAmazonShortcuts)
        if not ok then logger.warn("Kindle do Daniel: shortcut scan failed:", err) end
    end
    return orig_setupLayout3(self, ...)
end
