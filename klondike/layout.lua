-- Where every card sits on the 1280x720 table. Pure geometry: no drawing here.
--
-- The result lives in tables that are reused, so recomputing it makes (almost) no
-- garbage. main.lua only recomputes after something changed, not every frame.
local Layout = {}

Layout.W = 1280
Layout.H = 720
Layout.CARD_W = 100
Layout.CARD_H = 140
Layout.LEFT = 20
Layout.TOP = 20
Layout.PITCH = 130        -- distance between tableau columns
Layout.TABLEAU_Y = 220
Layout.BOTTOM = 700       -- tall piles are squeezed so they never run past this line
Layout.FAN = 20           -- vertical overlap in a pile

local CARD_H = Layout.CARD_H

-- Results (read these after calling Layout.compute)
Layout.x = {}             -- x[id], y[id] = where each card should be
Layout.y = {}
Layout.show = {}          -- show[id] = false for cards hidden under another card
Layout.held = {}          -- ids of the lifted cards, in order
Layout.heldN = 0
Layout.tabYs = {}         -- tabYs[t][k] = y of the k-th card of column t
Layout.restN = {}         -- number of cards in column t that are not lifted
Layout.restWaste = 0
Layout.restFound = {}
for t = 1, 7 do Layout.tabYs[t] = {}; Layout.restN[t] = 0 end
for f = 1, 4 do Layout.restFound[f] = 0 end

function Layout.slot(area, i)
    if area == "stock" then return Layout.LEFT, Layout.TOP
    elseif area == "waste" then return Layout.LEFT + Layout.CARD_W + 12, Layout.TOP
    elseif area == "foundation" then return Layout.LEFT + 350 + (i - 1) * (Layout.CARD_W + 12), Layout.TOP
    elseif area == "tableau" then return Layout.LEFT + (i - 1) * Layout.PITCH, Layout.TABLEAU_Y
    end
end

-- Vertical step between the cards of a pile of n cards (squeezed when it is too tall)
local function fanStep(n)
    local avail = Layout.BOTTOM - Layout.TABLEAU_Y - CARD_H
    if n > 1 and (n - 1) * Layout.FAN > avail then return avail / (n - 1) end
    return Layout.FAN
end

-- hand: { area, index, abs } for the lifted cards (they are still in their pile), or nil
function Layout.compute(game, hand)
    local X, Y, S = Layout.x, Layout.y, Layout.show

    -- stock: only the top card is visible
    local sx, sy = Layout.slot("stock")
    local ns = #game.stock
    for i = 1, ns do
        local id = game.stock[i].id
        X[id], Y[id], S[id] = sx, sy, (i == ns)
    end

    -- waste
    local wx, wy = Layout.slot("waste")
    local restW = #game.waste
    if hand and hand.area == "waste" then restW = restW - 1 end
    for i = 1, #game.waste do
        local id = game.waste[i].id
        X[id], Y[id], S[id] = wx, wy, (i == restW)
    end
    Layout.restWaste = restW

    -- foundations
    for f = 1, 4 do
        local fx, fy = Layout.slot("foundation", f)
        local pile = game.foundations[f]
        local rest = #pile
        if hand and hand.area == "foundation" and hand.index == f then rest = rest - 1 end
        for i = 1, #pile do
            local id = pile[i].id
            X[id], Y[id], S[id] = fx, fy, (i == rest)
        end
        Layout.restFound[f] = rest
    end

    -- tableau
    for t = 1, 7 do
        local pile = game.tableau[t]
        local n = #pile
        if hand and hand.area == "tableau" and hand.index == t then n = hand.abs - 1 end
        local step = fanStep(n)
        local x = Layout.LEFT + (t - 1) * Layout.PITCH
        local ys = Layout.tabYs[t]
        for k = 1, n do
            local id = pile[k].id
            local y = Layout.TABLEAU_Y + (k - 1) * step
            ys[k] = y
            X[id], Y[id], S[id] = x, y, true
        end
        Layout.restN[t] = n
    end

    -- lifted cards are shown at the bottom left, kept on screen however many there are
    Layout.heldN = 0
    if hand then
        local cards = game:cardsFrom(hand)
        if cards then
            local y0 = math.min(Layout.H - CARD_H - 20, Layout.H - 8 - CARD_H - (#cards - 1) * Layout.FAN)
            for i, c in ipairs(cards) do
                X[c.id] = Layout.LEFT
                Y[c.id] = y0 + (i - 1) * Layout.FAN
                S[c.id] = false          -- drawn separately, on top of everything
                Layout.held[i] = c.id
            end
            Layout.heldN = #cards
        end
    end
end

return Layout
