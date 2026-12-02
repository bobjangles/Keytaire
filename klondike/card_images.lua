-- card_images.lua
-- Supplies the texture for every card face and the card back.
-- Drop-in replacement: same API as before (getCardImage / getBackImage), so card.lua
-- does not need to change.
--
-- Two modes (see USE_PNG_CARDS below):
--   false = cards are drawn with code at startup and cached as canvases (the default)
--   true  = the old behaviour: load PNG/Self/card_<suit>_<rank>.png

local ImageCache = {}

-- ================================================================ settings

local USE_PNG_CARDS = false         -- true = use the PNG files instead of drawn cards
local BAKE_SCALE    = 3             -- canvas resolution multiplier (3 = 300x420 px per card)
                                    -- 2 uses less memory; 4 is sharper on 4K screens
local FONT_PATH     = "fonts/MyFont.ttf"   -- optional; falls back to LÖVE's built-in font

local CW, CH = 100, 140             -- logical card size, same as Layout.CARD_W / CARD_H

-- Corner index: the rank and suit sit side by side on one row at the top of the card, so
-- both stay readable when cards overlap in a stack. The row must fit inside the visible
-- strip of a stacked card (the tableau spacing, 20 units in the original layout).
local RANK_SIZE   = 18             -- rank text size
local INDEX_X     = 7              -- left edge of the rank
local INDEX_CY    = 10             -- vertical centre of the row (half of the visible strip)
local INDEX_PIP   = 13             -- suit symbol height in the index
local INDEX_GAP   = 4              -- space between rank and suit symbol

local RANKS = { "A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K" }
local SUITS = { "s", "h", "d", "c" }

local _cache = {}

-- ================================================================ PNG mode (old behaviour)

local function getImagePath(rank, suit)
    local suitMap = { s = "spades", h = "hearts", d = "diamonds", c = "clubs" }
    local rankMap = {
        A = "A", ["2"] = "02", ["3"] = "03", ["4"] = "04",
        ["5"] = "05", ["6"] = "06", ["7"] = "07", ["8"] = "08",
        ["9"] = "09", ["10"] = "10", J = "J", Q = "Q", K = "K"
    }
    return ("PNG/Self/card_%s_%s.png"):format(suitMap[suit] or suit, rankMap[rank] or rank)
end

local function loadRawImage(path)
    local ok, img = pcall(love.graphics.newImage, path)
    if ok and img then
        img:setFilter("linear", "linear", 8)
        return img
    end
    print("[card_images] Warning: could not load '" .. path .. "'")
    return nil
end

-- ================================================================ drawn cards

local Background = require "background"
local P = Background.palette          -- the card back uses the table colours

local PAPER = { 0.97, 0.96, 0.92 }
local RED   = { 0.78, 0.13, 0.17 }
local INK   = { 0.11, 0.12, 0.16 }

local function suitColor(suit)
    return (suit == "h" or suit == "d") and RED or INK
end

-- ---------------------------------------------------------------- fonts

local rankFont, faceFont

local function ensureFonts()
    if rankFont then return end
    local hasFile = love.filesystem.getInfo(FONT_PATH) ~= nil
    local function make(size)
        local px = size * BAKE_SCALE
        local f = hasFile and love.graphics.newFont(FONT_PATH, px) or love.graphics.newFont(px)
        f:setFilter("linear", "linear")
        return f
    end
    rankFont = make(RANK_SIZE)
    faceFont = make(46)
end

-- Draws text centred on (cx, cy), in card coordinates (the font is rasterised at BAKE_SCALE)
local function printCentered(font, str, cx, cy)
    local w = font:getWidth(str) / BAKE_SCALE
    local h = font:getHeight() / BAKE_SCALE
    love.graphics.setFont(font)
    love.graphics.print(str, cx - w / 2, cy - h / 2, 0, 1 / BAKE_SCALE, 1 / BAKE_SCALE)
end

-- Draws text starting at x, with the digits/capitals vertically centred on cy.
-- (size is the font's nominal size; capitals are about 72% of it)
local function printLeftMiddle(font, str, x, cy, size)
    local top = cy + size * 0.72 / 2 - font:getBaseline() / BAKE_SCALE
    love.graphics.setFont(font)
    love.graphics.print(str, x, top, 0, 1 / BAKE_SCALE, 1 / BAKE_SCALE)
end

-- ---------------------------------------------------------------- suit shapes
-- Each shape is drawn in a unit box (about -0.5..0.5) around the origin.

local SEG = 40

local function stem()
    love.graphics.polygon("fill", -0.05, 0.1, 0.05, 0.1, 0.15, 0.5, -0.15, 0.5)
end

-- Heart and spade come from the classic parametric heart curve, which gives smooth lobes
-- and a clean point. The outline is built once at load and kept as a mesh.
-- The curve is normalised to `width` x `height`; flipY turns the heart into a spade body;
-- shiftY moves it up or down inside the unit box.
local function curveOutline(width, height, flipY, shiftY)
    local N = 96
    local raw = {}
    local minX, maxX, minY, maxY = math.huge, -math.huge, math.huge, -math.huge
    for i = 0, N - 1 do
        local t = 2 * math.pi * i / N
        local x = 16 * math.sin(t) ^ 3
        local y = -(13 * math.cos(t) - 5 * math.cos(2 * t) - 2 * math.cos(3 * t) - math.cos(4 * t))
        raw[#raw + 1] = { x, y }
        minX, maxX = math.min(minX, x), math.max(maxX, x)
        minY, maxY = math.min(minY, y), math.max(maxY, y)
    end
    local sx, sy = width / (maxX - minX), height / (maxY - minY)
    local cx, cy = (minX + maxX) / 2, (minY + maxY) / 2
    local out = {}
    for i, p in ipairs(raw) do
        local x, y = (p[1] - cx) * sx, (p[2] - cy) * sy
        if flipY then y = -y end
        out[i] = { x, y + (shiftY or 0) }
    end
    return out
end

-- Fills an outline as a fan of triangles around its middle (works because these shapes are
-- all visible from their centre).
local function fanMesh(outline)
    local mx, my = 0, 0
    for _, p in ipairs(outline) do mx, my = mx + p[1], my + p[2] end
    mx, my = mx / #outline, my / #outline
    local verts = { { mx, my } }
    for _, p in ipairs(outline) do verts[#verts + 1] = { p[1], p[2] } end
    verts[#verts + 1] = { outline[1][1], outline[1][2] }      -- close the fan
    return love.graphics.newMesh(verts, "fan", "static")
end

-- A stem that flares out towards its base (a strip of quads, left/right point pairs)
local function flaredStemMesh(y0, y1, w0, w1)
    local STEPS = 10
    local verts = {}
    for i = 0, STEPS do
        local u = i / STEPS
        local y = y0 + (y1 - y0) * u
        local w = w0 + (w1 - w0) * u ^ 3
        verts[#verts + 1] = { -w, y }
        verts[#verts + 1] = {  w, y }
    end
    return love.graphics.newMesh(verts, "strip", "static")
end

local SPADE_BODY_H = 0.84
local heartMesh     = fanMesh(curveOutline(0.94, 1.0, false, 0))
local spadeBodyMesh = fanMesh(curveOutline(0.94, SPADE_BODY_H, true, -0.5 + SPADE_BODY_H / 2))
local spadeStemMesh = flaredStemMesh(0.5 - SPADE_BODY_H * 0.45, 0.5, 0.045, 0.21)

local SHAPES = {
    d = function()
        love.graphics.polygon("fill", 0, -0.5, 0.36, 0, 0, 0.5, -0.36, 0)
    end,
    h = function()
        love.graphics.draw(heartMesh)
    end,
    s = function()
        love.graphics.draw(spadeBodyMesh)
        love.graphics.draw(spadeStemMesh)
    end,
    c = function()
        love.graphics.circle("fill",  0,    -0.25, 0.23, SEG)
        love.graphics.circle("fill", -0.27,  0.10, 0.23, SEG)
        love.graphics.circle("fill",  0.27,  0.10, 0.23, SEG)
        love.graphics.polygon("fill", 0, -0.25, -0.27, 0.10, 0.27, 0.10)
        stem()
    end,
}

-- Draws one suit symbol centred at (cx, cy), about s units tall; flip = upside down
local function drawPip(suit, cx, cy, s, flip)
    love.graphics.setColor(suitColor(suit))
    love.graphics.push()
    love.graphics.translate(cx, cy)
    if flip then love.graphics.rotate(math.pi) end
    love.graphics.scale(s)
    SHAPES[suit]()
    love.graphics.pop()
end

-- ---------------------------------------------------------------- pip layouts
-- { column x, row fraction 0..1 }; pips in the lower half are drawn upside down

local L, C, R = 34, 50, 66
local TOP, BOT = 30, 110
local PIP, ACE = 18, 46

local LAYOUTS = {
    A    = { {C, .5} },
    ["2"]  = { {C, 0}, {C, 1} },
    ["3"]  = { {C, 0}, {C, .5}, {C, 1} },
    ["4"]  = { {L, 0}, {R, 0}, {L, 1}, {R, 1} },
    ["5"]  = { {L, 0}, {R, 0}, {C, .5}, {L, 1}, {R, 1} },
    ["6"]  = { {L, 0}, {R, 0}, {L, .5}, {R, .5}, {L, 1}, {R, 1} },
    ["7"]  = { {L, 0}, {R, 0}, {C, .25}, {L, .5}, {R, .5}, {L, 1}, {R, 1} },
    ["8"]  = { {L, 0}, {R, 0}, {C, .25}, {L, .5}, {R, .5}, {C, .75}, {L, 1}, {R, 1} },
    ["9"]  = { {L, 0}, {R, 0}, {L, 1/3}, {R, 1/3}, {C, .5}, {L, 2/3}, {R, 2/3}, {L, 1}, {R, 1} },
    ["10"] = { {L, 0}, {R, 0}, {C, 1/6}, {L, 1/3}, {R, 1/3}, {L, 2/3}, {R, 2/3}, {C, 5/6}, {L, 1}, {R, 1} },
}

-- ---------------------------------------------------------------- face card placeholder

local SUIT_NAMES = { s = "spades", h = "hearts", d = "diamonds", c = "clubs" }
local FRAME_X, FRAME_Y, FRAME_W, FRAME_H = 24, 26, 52, 88

-- J / Q / K: a framed big letter for now.
-- When you have hand-made art, save it as PNG/Faces/<suit>_<rank>.png (e.g. hearts_K.png)
-- and it replaces the placeholder automatically, scaled to fit the frame.
local function drawFaceCenter(rank, suit)
    local col = suitColor(suit)
    love.graphics.setColor(col[1], col[2], col[3], 0.10)
    love.graphics.rectangle("fill", FRAME_X, FRAME_Y, FRAME_W, FRAME_H, 5)

    local artPath = ("PNG/Faces/%s_%s.png"):format(SUIT_NAMES[suit], rank)
    local art = nil
    if love.filesystem.getInfo(artPath) then
        local ok, img = pcall(love.graphics.newImage, artPath)
        if ok then art = img; art:setFilter("linear", "linear") end
    end

    if art then
        love.graphics.setColor(1, 1, 1, 1)
        love.graphics.draw(art, FRAME_X, FRAME_Y, 0, FRAME_W / art:getWidth(), FRAME_H / art:getHeight())
    else
        love.graphics.setColor(col)
        printCentered(faceFont, rank, 50, 70)
        drawPip(suit, 33, 38, 10, false)
        drawPip(suit, 67, 102, 10, true)
    end

    love.graphics.setColor(col[1], col[2], col[3], 0.8)
    love.graphics.setLineWidth(1.2)
    love.graphics.rectangle("line", FRAME_X, FRAME_Y, FRAME_W, FRAME_H, 5)
end

-- ---------------------------------------------------------------- full card faces

local function drawIndex(rank, suit)
    local w = rankFont:getWidth(rank) / BAKE_SCALE
    love.graphics.setColor(suitColor(suit))
    printLeftMiddle(rankFont, rank, INDEX_X, INDEX_CY, RANK_SIZE)
    drawPip(suit, INDEX_X + w + INDEX_GAP + INDEX_PIP / 2, INDEX_CY, INDEX_PIP, false)
end

local function drawFace(rank, suit)
    -- paper and outline
    love.graphics.setColor(PAPER)
    love.graphics.rectangle("fill", 0, 0, CW, CH, 7)
    love.graphics.setColor(INK[1], INK[2], INK[3], 0.35)
    love.graphics.setLineWidth(1)
    love.graphics.rectangle("line", 0.5, 0.5, CW - 1, CH - 1, 7)

    -- corner indices (the bottom-right one is the top-left one turned upside down)
    drawIndex(rank, suit)
    love.graphics.push()
    love.graphics.translate(CW, CH)
    love.graphics.rotate(math.pi)
    drawIndex(rank, suit)
    love.graphics.pop()

    -- centre
    local layout = LAYOUTS[rank]
    if layout then
        if rank == "A" then
            drawPip(suit, 50, 70, ACE, false)
        else
            for _, p in ipairs(layout) do
                local f = p[2]
                drawPip(suit, p[1], TOP + (BOT - TOP) * f, PIP, f > 0.5)
            end
        end
    else
        drawFaceCenter(rank, suit)
    end
end

-- ---------------------------------------------------------------- card back

local function drawBack()
    local m = 6
    love.graphics.setColor(PAPER)
    love.graphics.rectangle("fill", 0, 0, CW, CH, 7)
    love.graphics.setColor(INK[1], INK[2], INK[3], 0.35)
    love.graphics.setLineWidth(1)
    love.graphics.rectangle("line", 0.5, 0.5, CW - 1, CH - 1, 7)

    -- field
    love.graphics.setColor(P.dark)
    love.graphics.rectangle("fill", m, m, CW - 2 * m, CH - 2 * m, 4)

    -- diamond lattice, clipped to the field (scissor works in canvas pixels)
    love.graphics.setScissor(m * BAKE_SCALE, m * BAKE_SCALE, (CW - 2 * m) * BAKE_SCALE, (CH - 2 * m) * BAKE_SCALE)
    love.graphics.setColor(P.light[1], P.light[2], P.light[3], 0.35)
    love.graphics.setLineWidth(1)
    local step = 14
    for x = -CH, CW + CH, step do
        love.graphics.line(x, 0, x + CH, CH)
        love.graphics.line(x, CH, x + CH, 0)
    end
    love.graphics.setScissor()

    -- centre emblem
    love.graphics.setColor(P.dark)
    love.graphics.polygon("fill", 50, 32, 76, 70, 50, 108, 24, 70)
    love.graphics.setColor(P.light)
    love.graphics.setLineWidth(1.5)
    love.graphics.polygon("line", 50, 32, 76, 70, 50, 108, 24, 70)
    love.graphics.setColor(P.mid)
    love.graphics.polygon("fill", 50, 48, 64, 70, 50, 92, 36, 70)

    -- field border
    love.graphics.setColor(P.light[1], P.light[2], P.light[3], 0.8)
    love.graphics.setLineWidth(1.5)
    love.graphics.rectangle("line", m, m, CW - 2 * m, CH - 2 * m, 4)
end

-- ---------------------------------------------------------------- baking

-- Draws one card into its own canvas (in card coordinates 0..100 x 0..140)
local function bake(drawFn)
    local w, h = CW * BAKE_SCALE, CH * BAKE_SCALE
    local ok, canvas = pcall(love.graphics.newCanvas, w, h, { dpiscale = 1, mipmaps = "auto" })
    if not ok then canvas = love.graphics.newCanvas(w, h, { dpiscale = 1 }) end

    love.graphics.push("all")
    love.graphics.origin()
    love.graphics.setCanvas(canvas)
    love.graphics.clear(0, 0, 0, 0)
    love.graphics.setBlendMode("alpha")
    love.graphics.scale(BAKE_SCALE)
    drawFn()
    love.graphics.pop()                       -- restores the previous canvas, colour, etc.

    canvas:setFilter("linear", "linear")
    pcall(canvas.setMipmapFilter, canvas, "linear")
    return canvas
end

local function bakeFace(rank, suit)
    ensureFonts()
    return bake(function() drawFace(rank, suit) end)
end

local function bakeBack()
    return bake(drawBack)
end

-- Draws all 53 cards once (about 35 MB at BAKE_SCALE 3)
function ImageCache.preload()
    for _, suit in ipairs(SUITS) do
        for _, rank in ipairs(RANKS) do
            ImageCache.getCardImage(rank, suit)
        end
    end
    ImageCache.getBackImage()
end

-- ================================================================ public API

function ImageCache.getCardImage(rank, suit)
    local key = rank .. suit
    if not _cache[key] then
        if USE_PNG_CARDS then
            _cache[key] = loadRawImage(getImagePath(rank, suit))
        else
            _cache[key] = bakeFace(rank, suit)
        end
    end
    return _cache[key]
end

function ImageCache.getBackImage()
    if not _cache["back"] then
        if USE_PNG_CARDS then
            _cache["back"] = loadRawImage("PNG/Self/card_back.png")
        else
            _cache["back"] = bakeBack()
        end
    end
    return _cache["back"]
end

-- Bake everything now, while the game loads, so nothing hitches during play
if not USE_PNG_CARDS then ImageCache.preload() end

return ImageCache
