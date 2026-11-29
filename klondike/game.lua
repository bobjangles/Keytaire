-- Pure game logic: no drawing, no input. main.lua drives it.
--
-- A "source" describes where cards come from:
--   { area = "tableau",    index = 1..7, abs = position of the first card in the pile }
--   { area = "waste" }                       -- always the top card
--   { area = "foundation", index = 1..4 }    -- always the top card
-- Every method that changes the game checks first and only then moves cards, so a
-- method that returns false never leaves the game half-changed.
local Deck = require "deck"
local Rules = require "rules"

local Game = {}
Game.__index = Game

-- ---------------------------------------------------------------- helpers

function Game.firstFaceUp(pile)
    for i = 1, #pile do
        if pile[i].faceUp then return i end
    end
    return nil
end

function Game.faceUpCount(pile)
    local first = Game.firstFaceUp(pile)
    if not first then return 0 end
    return #pile - first + 1
end

-- ---------------------------------------------------------------- setup

function Game.new(seed, drawCount)
    local self = setmetatable({}, Game)
    self.seed = seed or Deck.randomSeed()
    self.drawCount = (drawCount == 3) and 3 or 1
    self.moves = 0
    self.elapsed = 0            -- seconds, advanced by main.lua
    self.started = false        -- becomes true on the first move
    self.won = false
    self.autoCompleting = false -- true while the finishing cascade runs

    local deck = Deck.newDeck()
    Deck.shuffle(deck, Deck.newRng(self.seed))

    self.cards = {}
    for _, c in ipairs(deck) do self.cards[c.id] = c end

    self.stock = {}
    self.waste = {}
    self.foundations = { {}, {}, {}, {} }
    self.tableau = {}
    for i = 1, 7 do self.tableau[i] = {} end

    for i = 1, 7 do
        for j = 1, i do
            local c = table.remove(deck)
            c.faceUp = (j == i)
            table.insert(self.tableau[i], c)
        end
    end

    while #deck > 0 do
        local c = table.remove(deck)
        c.faceUp = false
        table.insert(self.stock, c)
    end

    -- Stagger the deal animation: one card at a time, row by row
    local n = 0
    for j = 1, 7 do
        for i = j, 7 do
            n = n + 1
            self.tableau[i][j].delay = n * 0.03
        end
    end

    return self
end

-- ---------------------------------------------------------------- piles & cards

function Game:pileOf(area, index)
    if area == "tableau" then return self.tableau[index]
    elseif area == "waste" then return self.waste
    elseif area == "foundation" then return self.foundations[index]
    elseif area == "stock" then return self.stock
    end
    return nil
end

-- The cards a source would pick up (a fresh array), or nil if it isn't valid.
function Game:cardsFrom(src)
    if not src then return nil end
    local pile = self:pileOf(src.area, src.index)
    if not pile or #pile == 0 then return nil end
    if src.area == "tableau" then
        local k = src.abs
        if not k or k < 1 or k > #pile or not pile[k].faceUp then return nil end
        local seq = {}
        for i = k, #pile do seq[#seq + 1] = pile[i] end
        return seq
    elseif src.area == "waste" or src.area == "foundation" then
        return { pile[#pile] }
    end
    return nil
end

-- Can `cards` (picked up from `src`) be dropped on this destination?
function Game:canPlace(cards, area, index, src)
    if not cards or #cards == 0 then return false end
    if src and src.area == area and src.index == index then return false end
    if area == "tableau" then
        local dest = self.tableau[index]
        return dest ~= nil and Rules.canMoveSequenceToTableau(cards, dest)
    elseif area == "foundation" then
        local dest = self.foundations[index]
        if not dest or #cards ~= 1 then return false end
        return Rules.canMoveToFoundation(cards[1], dest)
    end
    return false
end

function Game:canGoFoundation(card)
    for f = 1, 4 do
        if Rules.canMoveToFoundation(card, self.foundations[f]) then return f end
    end
    return nil
end

function Game:foundationTotal()
    local total = 0
    for f = 1, 4 do total = total + #self.foundations[f] end
    return total
end

function Game:checkWin()
    if self:foundationTotal() == 52 then self.won = true end
    return self.won
end

function Game:noteMove()
    self.moves = self.moves + 1
    self.started = true
    self:checkWin()
end

-- ---------------------------------------------------------------- moves

-- Move the cards at `src` onto a tableau pile or foundation. Returns true if it happened.
function Game:move(src, area, index)
    local cards = self:cardsFrom(src)
    if not self:canPlace(cards, area, index, src) then return false end

    local from = self:pileOf(src.area, src.index)
    for _ = 1, #cards do table.remove(from) end

    local dest = self:pileOf(area, index)
    for _, c in ipairs(cards) do dest[#dest + 1] = c end

    -- uncover the card left behind
    if src.area == "tableau" then
        local top = from[#from]
        if top and not top.faceUp then top.faceUp = true end
    end

    self:noteMove()
    return true
end

-- Turn over cards from the stock (1 or 3), or recycle the waste when the stock is empty.
-- Returns ok, "draw" | "redeal"
function Game:draw()
    if #self.stock == 0 then
        if #self.waste == 0 then return false end
        while #self.waste > 0 do
            local c = table.remove(self.waste)
            c.faceUp = false
            self.stock[#self.stock + 1] = c
        end
        self:noteMove()
        return true, "redeal"
    end
    local n = math.min(self.drawCount, #self.stock)
    for _ = 1, n do
        local c = table.remove(self.stock)
        c.faceUp = true
        self.waste[#self.waste + 1] = c
    end
    self:noteMove()
    return true, "draw"
end

-- Moving a whole column onto an empty column changes nothing.
local function isPointless(self, src, destIndex)
    return src.area == "tableau" and src.abs == 1 and #self.tableau[destIndex] == 0
end

-- "Do the obvious thing" with the cards at `src`:
-- foundation first, then a tableau pile (a pile with cards on it is preferred to an empty one).
-- Returns ok, "foundation" | "tableau"
function Game:autoMove(src)
    local cards = self:cardsFrom(src)
    if not cards then return false end

    if #cards == 1 and src.area ~= "foundation" then
        for f = 1, 4 do
            if self:canPlace(cards, "foundation", f, src) then
                return self:move(src, "foundation", f), "foundation"
            end
        end
    end

    for pass = 1, 2 do
        for t = 1, 7 do
            local wantEmpty = (pass == 2)
            if (#self.tableau[t] == 0) == wantEmpty
                and self:canPlace(cards, "tableau", t, src)
                and not isPointless(self, src, t) then
                return self:move(src, "tableau", t), "tableau"
            end
        end
    end
    return false
end

-- ---------------------------------------------------------------- hints

-- Useful moves, best first. Each entry is { prio, from = src, to = {area,index} }
-- or { prio, draw = true, redeal = bool } for "turn over the stock".
function Game:hints()
    local list = {}
    local function add(prio, from, to)
        list[#list + 1] = { prio = prio, from = from, to = to, order = #list + 1 }
    end

    -- 1. anything that can go to a foundation
    for t = 1, 7 do
        local pile = self.tableau[t]
        local top = pile[#pile]
        if top and top.faceUp then
            local f = self:canGoFoundation(top)
            if f then add(1, { area = "tableau", index = t, abs = #pile }, { area = "foundation", index = f }) end
        end
    end
    local wasteTop = self.waste[#self.waste]
    if wasteTop then
        local f = self:canGoFoundation(wasteTop)
        if f then add(1, { area = "waste" }, { area = "foundation", index = f }) end
    end

    -- 2. tableau moves that are worth making
    for t = 1, 7 do
        local pile = self.tableau[t]
        local first = Game.firstFaceUp(pile)
        if first then
            for k = first, #pile do
                local src = { area = "tableau", index = t, abs = k }
                local cards = self:cardsFrom(src)
                local emptyOffered = false
                for d = 1, 7 do
                    if d ~= t and self:canPlace(cards, "tableau", d, src) then
                        local destEmpty = (#self.tableau[d] == 0)
                        if not (destEmpty and k == 1) and not (destEmpty and emptyOffered) then
                            local prio
                            if k == first and k > 1 then
                                prio = 2                       -- uncovers a face-down card
                            elseif k == first then
                                prio = 5                       -- clears a whole column
                            else
                                local under = pile[k - 1]      -- uncovers a card that can go up
                                if under and under.faceUp and self:canGoFoundation(under) then prio = 4 end
                            end
                            if prio then
                                add(prio, src, { area = "tableau", index = d })
                                if destEmpty then emptyOffered = true end
                            end
                        end
                    end
                end
            end
        end
    end

    -- 3. waste card onto the tableau
    if wasteTop then
        local src = { area = "waste" }
        local emptyOffered = false
        for d = 1, 7 do
            if self:canPlace({ wasteTop }, "tableau", d, src) then
                local destEmpty = (#self.tableau[d] == 0)
                if not (destEmpty and emptyOffered) then
                    add(3, src, { area = "tableau", index = d })
                    if destEmpty then emptyOffered = true end
                end
            end
        end
    end

    table.sort(list, function(a, b)
        if a.prio ~= b.prio then return a.prio < b.prio end
        return a.order < b.order
    end)

    -- 4. last resort: turn over the stock
    if #self.stock > 0 then
        list[#list + 1] = { prio = 9, draw = true }
    elseif #self.waste > 0 then
        list[#list + 1] = { prio = 9, draw = true, redeal = true }
    end

    return list
end

-- ---------------------------------------------------------------- finishing

-- True when every card is face up, the stock is empty, and simply sending cards
-- to the foundations (no other moves) is enough to finish the game.
function Game:canAutoComplete()
    if self.won or #self.stock > 0 then return false end
    for t = 1, 7 do
        for _, c in ipairs(self.tableau[t]) do
            if not c.faceUp then return false end
        end
    end

    local found = { 0, 0, 0, 0 } -- highest rank on each suit's foundation
    for f = 1, 4 do
        local top = self.foundations[f][#self.foundations[f]]
        if top then found[top.suitIndex] = top.rankIndex end
    end

    local piles = {}
    for t = 1, 7 do
        local p = {}
        for i, c in ipairs(self.tableau[t]) do p[i] = c end
        piles[#piles + 1] = p
    end
    local w = {}
    for i, c in ipairs(self.waste) do w[i] = c end
    piles[#piles + 1] = w

    local progress = true
    while progress do
        progress = false
        for _, p in ipairs(piles) do
            local top = p[#p]
            if top and found[top.suitIndex] == top.rankIndex - 1 then
                found[top.suitIndex] = top.rankIndex
                p[#p] = nil
                progress = true
            end
        end
    end
    return found[1] == 13 and found[2] == 13 and found[3] == 13 and found[4] == 13
end

-- Send one card to a foundation (waste first, then the tableau). False when nothing can go.
function Game:autoCompleteStep()
    local function try(pile)
        local top = pile[#pile]
        if top then
            local f = self:canGoFoundation(top)
            if f then
                table.remove(pile)
                table.insert(self.foundations[f], top)
                return true
            end
        end
        return false
    end

    local moved = try(self.waste)
    if not moved then
        for t = 1, 7 do
            if try(self.tableau[t]) then moved = true; break end
        end
    end
    if moved then
        self.moves = self.moves + 1
        self:checkWin()
    end
    return moved
end

-- ---------------------------------------------------------------- undo support

-- A snapshot is just lists of card ids plus which cards are face up. The card
-- objects themselves are never copied, so they keep their screen positions.
function Game:snapshot()
    local function ids(pile)
        local t = {}
        for i, c in ipairs(pile) do t[i] = c.id end
        return t
    end
    local s = { stock = ids(self.stock), waste = ids(self.waste),
                foundations = {}, tableau = {}, faceUp = {} }
    for i = 1, 4 do s.foundations[i] = ids(self.foundations[i]) end
    for i = 1, 7 do s.tableau[i] = ids(self.tableau[i]) end
    for id = 1, 52 do s.faceUp[id] = self.cards[id].faceUp end
    return s
end

function Game:restore(s)
    local cards = self.cards
    local function build(list)
        local t = {}
        for i, id in ipairs(list) do t[i] = cards[id] end
        return t
    end
    self.stock = build(s.stock)
    self.waste = build(s.waste)
    for i = 1, 4 do self.foundations[i] = build(s.foundations[i]) end
    for i = 1, 7 do self.tableau[i] = build(s.tableau[i]) end
    for id = 1, 52 do cards[id].faceUp = s.faceUp[id] end
end

return Game
