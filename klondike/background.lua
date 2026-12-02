local Shaders = require "shaders"

local Background = {}

Background.palette = {
    light = {0.45, 0.70, 0.68},
    mid   = {0.28, 0.55, 0.58},
    dark  = {0.14, 0.34, 0.42},
}

local pixel

function Background.load()
    local data = love.image.newImageData(1, 1)
    data:setPixel(0, 0, 1, 1, 1, 1)
    pixel = love.graphics.newImage(data)
    pixel:setFilter("linear", "linear")

    local s = Shaders.backgroundSwirl
    s:send("colLight", Background.palette.light)
    s:send("colMid",   Background.palette.mid)
    s:send("colDark",  Background.palette.dark)
end

function Background.draw(w, h)
    local s = Shaders.backgroundSwirl
    s:send("time", love.timer.getTime())
    love.graphics.setShader(s)
    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.draw(pixel, 0, 0, 0, w, h)
    love.graphics.setShader()
end

return Background
