-- Where everything sits on the 1280x720 table, and which pile is under a point.
-- Pure geometry: no drawing here, so it can be reasoned about (and tested) on its own.
--
-- The top row lines up with the tableau columns:
--   column 1 = stock, column 2 = waste, column 3 = gap, columns 4-7 = foundations
local Layout = {}

Layout.W = 1280
Layout.H = 720
Layout.CARD_W = 100
Layout.CARD_H = 140
Layout.LEFT = 20
Layout.TOP = 20
Layout.PITCH = 130        -- distance between columns
Layout.TABLEAU_Y = 220
Layout.BOTTOM = 700       -- piles are squeezed so they never run past this line
Layout.FAN_DOWN = 12      -- overlap of a face-down card
Layout.FAN_UP = 28        -- overlap of a face-up card
Layout.WASTE_FAN = 22     -- spread of the waste cards in draw-3 mode
Layout.HAND_FAN = 26      -- spread of a lifted run

local CARD_W, CARD_H = Layout.CARD_W, Layout.CARD_H

function Layout.colX(c)
    return Layout.LEFT + (c - 1) * Layout.PITCH
end

function Layout.slot(area, i)
    if area == "stock" then return Layout.colX(1), Layout.TOP
    elseif area == "waste" then return Layout.colX(2), Layout.TOP
    elseif area == "foundation" then return Layout.colX(3 + i), Layout.TOP
    elseif area == "tableau" then return Layout.colX(i), Layout.TABLEAU_Y
    end
end

-- Which top-row item sits above tableau column c, and the reverse
function Layout.topItemForColumn(c)
    if c <= 1 then return "stock", 1 end
    if c <= 3 then return "waste", 1 end
    return "foundation", c - 3
end

function Layout.columnForTopItem(area, index)
    if area == "stock" then return 1 end
    if area == "waste" then return 2 end
    return 3 + (index or 1)
end

function Layout.wasteFanCount(game)
    return (game.drawCount == 3) and 3 or 1
end

-- y position of each of the first n cards of a tableau pile, plus the y where the
-- next card would go. Long piles are squeezed so they still fit on screen.
function Layout.fanYs(pile, n)
    local offs, total = {}, 0
    for k = 1, n do
        offs[k] = pile[k].faceUp and Layout.FAN_UP or Layout.FAN_DOWN
        total = total + offs[k]
    end
    local avail = Layout.BOTTOM - Layout.TABLEAU_Y - CARD_H
    local f = 1
    if total > avail then f = avail / total end

    local ys, y = {}, Layout.TABLEAU_Y
    for k = 1, n do
        ys[k] = y
        y = y + offs[k] * f
    end
    return ys, y
end

-- Target position for every card.
--   hand   : { area, index, abs } for lifted cards (they are still in their pile), or nil
--   cursor : { area, index } - lifted cards hover over the pile the cursor is on
-- Returns a table with:
--   card[id]     = { x, y, visible, held }
--   tabYs[t]     = y of each non-lifted card in column t
--   tabNext[t]   = { x, y } where the next card in column t would land
--   restN[t]     = number of non-lifted cards in column t
--   restWaste, restFound[f] = pile sizes ignoring lifted cards
--   held         = ids of the lifted cards, in order
function Layout.compute(game, hand, cursor)
    local L = { card = {}, tabYs = {}, tabNext = {}, restN = {}, restFound = {}, held = {} }

    -- stock: only the top couple of cards ever need drawing
    local sx, sy = Layout.slot("stock")
    local ns = #game.stock
    for i, c in ipairs(game.stock) do
        L.card[c.id] = { x = sx, y = sy, visible = (i > ns - 2) }
    end

    -- waste: fanned out in draw-3 mode
    local wx, wy = Layout.slot("waste")
    local restW = #game.waste
    if hand and hand.area == "waste" then restW = restW - 1 end
    local fan = Layout.wasteFanCount(game)
    local shown = math.min(restW, fan)
    for i = 1, restW do
        local c = game.waste[i]
        local r = restW - i -- 0 = top card
        local x = wx
        if r < fan then x = wx + (shown - 1 - r) * Layout.WASTE_FAN end
        L.card[c.id] = { x = x, y = wy, visible = (r < fan) }
    end
    L.restWaste = restW

    -- foundations
    for f = 1, 4 do
        local fx, fy = Layout.slot("foundation", f)
        local pile = game.foundations[f]
        local rest = #pile
        if hand and hand.area == "foundation" and hand.index == f then rest = rest - 1 end
        for i = 1, rest do
            L.card[pile[i].id] = { x = fx, y = fy, visible = (i > rest - 2) }
        end
        L.restFound[f] = rest
    end

    -- tableau
    for t = 1, 7 do
        local pile = game.tableau[t]
        local n = #pile
        if hand and hand.area == "tableau" and hand.index == t then n = hand.abs - 1 end
        local ys, nextY = Layout.fanYs(pile, n)
        local x = Layout.colX(t)
        for k = 1, n do
            L.card[pile[k].id] = { x = x, y = ys[k], visible = true }
        end
        L.tabYs[t] = ys
        L.tabNext[t] = { x = x, y = nextY }
        L.restN[t] = n
    end

    -- lifted cards float over the pile the cursor is on
    if hand then
        local cards = game:cardsFrom(hand)
        if cards then
            local area = cursor and cursor.area or "stock"
            local index = cursor and cursor.index or 1
            local ax, ay
            if area == "tableau" and L.tabNext[index] then
                ax, ay = L.tabNext[index].x, L.tabNext[index].y
            else
                ax, ay = Layout.slot(area, index)
            end
            local y0 = ay - 14
            local maxY = Layout.H - 8 - CARD_H - (#cards - 1) * Layout.HAND_FAN
            if y0 > maxY then y0 = maxY end
            for i, c in ipairs(cards) do
                L.card[c.id] = { x = ax + 10, y = y0 + (i - 1) * Layout.HAND_FAN, visible = true, held = true }
                L.held[#L.held + 1] = c.id
            end
        end
    end

    return L
end

-- What is under the point (gx, gy)?  Returns area, index, abs
--   abs is the position of the card in a tableau pile (nil for an empty column)
-- Returns nil when the point is over nothing.
function Layout.hit(L, game, gx, gy)
    for t = 1, 7 do
        local x = Layout.colX(t)
        local n = L.restN[t]
        if n and n > 0 then
            local ys = L.tabYs[t]
            for k = n, 1, -1 do
                local top = ys[k]
                local bottom = (k == n) and (top + CARD_H) or ys[k + 1]
                if gx >= x and gx <= x + CARD_W and gy >= top and gy <= bottom then
                    return "tableau", t, k
                end
            end
        elseif gx >= x and gx <= x + CARD_W
            and gy >= Layout.TABLEAU_Y and gy <= Layout.TABLEAU_Y + CARD_H then
            return "tableau", t, nil
        end
    end

    local function inRect(x, y, w, h)
        return gx >= x and gx <= x + w and gy >= y and gy <= y + h
    end

    local sx, sy = Layout.slot("stock")
    if inRect(sx, sy, CARD_W, CARD_H) then return "stock", 1 end

    local wx, wy = Layout.slot("waste")
    local fanW = (Layout.wasteFanCount(game) - 1) * Layout.WASTE_FAN
    if inRect(wx, wy, CARD_W + fanW, CARD_H) then return "waste", 1 end

    for f = 1, 4 do
        local fx, fy = Layout.slot("foundation", f)
        if inRect(fx, fy, CARD_W, CARD_H) then return "foundation", f end
    end
    return nil
end

return Layout
