local Card = {}
Card.__index = Card

local ImageCache = require "card_images"
local Shaders = require "shaders"

local ranks = { "A", "2", "3", "4", "5", "6", "7", "8", "9", "10", "J", "Q", "K" }
local suits = { "s", "h", "d", "c" }

function Card.new(rankIndex, suitIndex)
    local self = setmetatable({}, Card)
    self.id = (suitIndex - 1) * 13 + rankIndex   -- unique 1..52, used by undo snapshots
    self.rankIndex = rankIndex
    self.suitIndex = suitIndex
    self.rank = ranks[rankIndex]
    self.suit = suits[suitIndex]
    self.faceUp = false
    self.x = nil
    self.y = nil
    self.delay = 0        -- seconds to wait before moving (used for the deal animation)
    self.flying = false   -- true while the card is still travelling (drawn on top of the others)
    return self
end

function Card:draw(x, y, w, h, isSelected)
    love.graphics.setColor(1,1,1,1)

    -- cards still waiting for their turn in the deal animation show their back
    local showFace = self.faceUp and self.delay <= 0
    local tex = showFace and ImageCache.getCardImage(self.rank, self.suit) or ImageCache.getBackImage()

    if not tex then return end

    local sx = w / tex:getWidth()
    local sy = h / tex:getHeight()
    local offset = isSelected and 8 or 3

    -- Shadow
    love.graphics.setShader(Shaders.dropShadow)
    love.graphics.draw(tex, x + offset, y + offset, 0, sx, sy)
    love.graphics.setShader()

    -- Card
    love.graphics.setColor(1, 1, 1)
    love.graphics.draw(tex, x, y, 0, sx, sy)
end

-- Moves the card towards its target. Returns true while it is still on its way,
-- so main.lua can skip updating cards that have settled.
function Card:update(dt, targetX, targetY)
    -- if X or Y is nil, snap to target instantly for the first frame
    if self.x == nil or self.y == nil then
        self.x = targetX
        self.y = targetY
        self.flying = false
        return false
    end

    if self.delay > 0 then
        self.delay = self.delay - dt
        return true
    end

    local dx = targetX - self.x
    local dy = targetY - self.y

    -- Snap into place to stop micro-jitter when very close
    if math.abs(dx) < 0.5 and math.abs(dy) < 0.5 then
        self.x = targetX
        self.y = targetY
        self.flying = false
        return false
    end

    -- Frame-rate independent easing (the old dx * speed * dt overshoots on a slow frame)
    local k = 1 - math.exp(-22 * dt)
    self.x = self.x + dx * k
    self.y = self.y + dy * k
    self.flying = math.abs(targetX - self.x) > 3 or math.abs(targetY - self.y) > 3
    return true
end

function Card:isRed() return (self.suitIndex == 2 or self.suitIndex == 3) end

return Card
