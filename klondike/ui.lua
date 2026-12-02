-- The few things drawn on top of the table: the time/moves counter, the menu,
-- the win panel, and two small prompts.
-- All positions are in the 1280x720 game space (TLfres scales it to the window).
-- Colours are derived from Background.palette so the UI always matches the table.
local Background = require "background"

local UI = {}

local W, H = 1280, 720

-- ---------------------------------------------------------------- colours

local P = Background.palette

local function mix(a, b, t)
    return { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t, a[3] + (b[3] - a[3]) * t }
end

local WHITE  = { 1, 1, 1 }
local DEEP   = mix(P.dark, { 0, 0, 0 }, 0.45)   -- panel / dimmer background
local ACCENT = mix(P.light, WHITE, 0.45)        -- titles, values, slider fill, selection
local BORDER = P.light                          -- panel outline

function UI.formatTime(sec)
    sec = math.floor(sec or 0)
    return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end

-- ---------------------------------------------------------------- helpers

local function text(font, str, x, y, limit, align, r, g, b, a)
    love.graphics.setFont(font)
    love.graphics.setColor(r or 1, g or 1, b or 1, a or 1)
    love.graphics.printf(str, x, y, limit, align or "left")
end

local function panel(x, y, w, h, alpha)
    love.graphics.setColor(DEEP[1], DEEP[2], DEEP[3], alpha or 0.85)
    love.graphics.rectangle("fill", x, y, w, h, 10)
    love.graphics.setColor(BORDER[1], BORDER[2], BORDER[3], 0.55)
    love.graphics.setLineWidth(2)
    love.graphics.rectangle("line", x, y, w, h, 10)
    love.graphics.setLineWidth(1)
end

local function slider(x, y, w, value)
    love.graphics.setColor(1, 1, 1, 0.2)
    love.graphics.rectangle("fill", x, y, w, 8, 4)
    love.graphics.setColor(ACCENT[1], ACCENT[2], ACCENT[3], 0.95)
    love.graphics.rectangle("fill", x, y, w * math.max(0, math.min(1, value)), 8, 4)
end

-- ---------------------------------------------------------------- counter

-- The text only changes once per second or when you move, so it is built only then
local counterKey, counterStr = nil, ""

function UI.counter(fonts, elapsed, moves)
    local sec = math.floor(elapsed)
    local key = sec * 100000 + moves
    if key ~= counterKey then
        counterKey = key
        counterStr = "Time " .. UI.formatTime(sec) .. "     Moves " .. moves
    end
    text(fonts.medium, counterStr, 881, 21, 380, "right", DEEP[1], DEEP[2], DEEP[3], 0.7)   -- soft shadow
    text(fonts.medium, counterStr, 880, 20, 380, "right", 1, 1, 1, 0.92)
end

-- ---------------------------------------------------------------- prompts

function UI.toast(fonts, message, alpha)
    local w = fonts.medium:getWidth(message) + 48
    local x, y = (W - w) / 2, H - 70
    panel(x, y, w, 40, 0.8 * alpha)
    text(fonts.medium, message, x, y + 9, w, "center", 1, 1, 1, alpha)
end

function UI.restartPrompt(fonts)
    local w, h = 380, 64
    local x, y = (W - w) / 2, (H - h) / 2
    panel(x, y, w, h, 0.88)
    text(fonts.big, "Press R again to restart", x, y + 18, w, "center")
end

-- ---------------------------------------------------------------- win

function UI.win(fonts, time, moves)
    local w, h = 520, 250
    local x, y = (W - w) / 2, 110
    panel(x, y, w, h, 0.9)
    text(fonts.title, "You win!", x, y + 22, w, "center", ACCENT[1], ACCENT[2], ACCENT[3])
    text(fonts.big, "Time  " .. UI.formatTime(time) .. "      Moves  " .. moves, x, y + 110, w, "center")
    text(fonts.small, "Press Enter for a new game      Esc for the menu", x, y + 200, w, "center", 1, 1, 1, 0.7)
end

-- ---------------------------------------------------------------- menu

-- items: { label = string, value = fn -> string (optional), slider = fn -> 0..1 (optional) }
function UI.menu(fonts, title, items, selected)
    love.graphics.setColor(DEEP[1], DEEP[2], DEEP[3], 0.6)
    love.graphics.rectangle("fill", 0, 0, W, H)

    local rowH = 40
    local w = 460
    local h = 90 + #items * rowH + 50
    local x, y = (W - w) / 2, (H - h) / 2
    panel(x, y, w, h, 0.94)
    text(fonts.big, title, x, y + 24, w, "center", ACCENT[1], ACCENT[2], ACCENT[3])

    for i, it in ipairs(items) do
        local ry = y + 76 + (i - 1) * rowH
        if i == selected then
            love.graphics.setColor(ACCENT[1], ACCENT[2], ACCENT[3], 0.14)
            love.graphics.rectangle("fill", x + 14, ry, w - 28, rowH - 4, 6)
            love.graphics.setColor(ACCENT[1], ACCENT[2], ACCENT[3], 0.8)
            love.graphics.rectangle("line", x + 14, ry, w - 28, rowH - 4, 6)
        end
        text(fonts.medium, it.label, x + 30, ry + 8, 220, "left")
        if it.slider then
            slider(x + 220, ry + 15, 130, it.slider())
            text(fonts.small, it.value(), x + 360, ry + 11, 70, "left", 1, 1, 1, 0.8)
        elseif it.value then
            text(fonts.medium, it.value(), x + 220, ry + 8, w - 250, "right", ACCENT[1], ACCENT[2], ACCENT[3])
        end
    end

    text(fonts.small, "j / k: choose      h / l: change      Enter: select      Esc: back",
        x, y + h - 32, w, "center", 1, 1, 1, 0.55)
end

return UI
