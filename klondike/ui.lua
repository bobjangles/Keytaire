-- Everything that is drawn on top of the table: sidebar, menus, help, toasts.
-- All positions are in the 1280x720 game space (TLfres scales it to the window).
local UI = {}

local W, H = 1280, 720

function UI.init(w, h)
    W, H = w, h
end

function UI.formatTime(sec)
    sec = math.floor(sec or 0)
    return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end

-- ---------------------------------------------------------------- small helpers

local function text(font, str, x, y, limit, align, r, g, b, a)
    love.graphics.setFont(font)
    love.graphics.setColor(r or 1, g or 1, b or 1, a or 1)
    love.graphics.printf(str, x, y, limit, align or "left")
end

function UI.panel(x, y, w, h, alpha)
    love.graphics.setColor(0.02, 0.07, 0.04, alpha or 0.85)
    love.graphics.rectangle("fill", x, y, w, h, 10)
    love.graphics.setColor(1, 1, 1, 0.18)
    love.graphics.setLineWidth(2)
    love.graphics.rectangle("line", x, y, w, h, 10)
    love.graphics.setLineWidth(1)
end

local function dim(alpha)
    love.graphics.setColor(0, 0, 0, alpha or 0.55)
    love.graphics.rectangle("fill", 0, 0, W, H)
end

local function slider(x, y, w, value)
    love.graphics.setColor(1, 1, 1, 0.2)
    love.graphics.rectangle("fill", x, y, w, 8, 4)
    love.graphics.setColor(1, 0.95, 0.4, 0.95)
    love.graphics.rectangle("fill", x, y, w * math.max(0, math.min(1, value)), 8, 4)
end

-- ---------------------------------------------------------------- sidebar

local KEYS = {
    { "h j k l", "move" },
    { "Space", "pick up / drop" },
    { "Enter", "smart move / draw" },
    { "f", "to foundation" },
    { "u  Ctrl-R", "undo / redo" },
    { "t", "hint" },
    { "r r", "new game" },
    { "-  =", "volume" },
    { "s", "sound on / off" },
    { "Esc", "menu" },
    { "?", "all controls" },
}

-- info = { time, moves, seed, drawCount, volume, muted }
function UI.sidebar(fonts, info)
    local x, w = 940, 320

    UI.panel(x, 20, w, 140, 0.35)
    local rows = {
        { "TIME", UI.formatTime(info.time) },
        { "MOVES", tostring(info.moves) },
        { "DEAL", "#" .. tostring(info.seed) },
        { "DRAW", tostring(info.drawCount) },
    }
    for i, row in ipairs(rows) do
        local y = 30 + (i - 1) * 30
        text(fonts.small, row[1], x + 18, y + 4, 100, "left", 1, 1, 1, 0.55)
        text(fonts.medium, row[2], x + 100, y, w - 120, "right")
    end

    UI.panel(x, 220, w, 480, 0.25)
    text(fonts.small, "KEYS", x + 18, 236, 100, "left", 1, 1, 1, 0.55)
    for i, row in ipairs(KEYS) do
        local y = 266 + (i - 1) * 24
        text(fonts.small, row[1], x + 18, y, 120, "left", 1, 0.95, 0.5, 0.9)
        text(fonts.small, row[2], x + 140, y, w - 160, "left", 1, 1, 1, 0.8)
    end

    local vol = info.muted and "sound off" or ("volume " .. math.floor(info.volume * 100 + 0.5) .. "%")
    text(fonts.small, vol, x + 18, 670, w - 36, "left", 1, 1, 1, 0.5)
end

-- ---------------------------------------------------------------- transient messages

function UI.toast(fonts, message, alpha)
    local w = fonts.medium:getWidth(message) + 48
    local x, y = (W - w) / 2, H - 70
    UI.panel(x, y, w, 40, 0.8 * alpha)
    text(fonts.medium, message, x, y + 9, w, "center", 1, 1, 1, alpha)
end

function UI.volume(fonts, volume, muted, alpha)
    local w, h = 300, 60
    local x, y = (W - w) / 2, 20
    UI.panel(x, y, w, h, 0.85 * alpha)
    local label = muted and "Sound off" or ("Volume " .. math.floor(volume * 100 + 0.5) .. "%")
    text(fonts.medium, label, x, y + 8, w, "center", 1, 1, 1, alpha)
    slider(x + 30, y + 42, w - 60, muted and 0 or volume)
end

function UI.restartPrompt(fonts)
    local w, h = 380, 64
    local x, y = (W - w) / 2, (H - h) / 2
    UI.panel(x, y, w, h, 0.85)
    text(fonts.big, "Press R again to restart", x, y + 18, w, "center")
end

-- ---------------------------------------------------------------- win

-- info = { time, moves, newBestTime, newBestMoves }
function UI.win(fonts, info)
    local w, h = 520, 270
    local x, y = (W - w) / 2, 110
    UI.panel(x, y, w, h, 0.88)
    text(fonts.title, "You win!", x, y + 22, w, "center", 1, 0.95, 0.4)
    text(fonts.medium, "Time  " .. UI.formatTime(info.time) .. "      Moves  " .. info.moves,
        x, y + 100, w, "center")
    local bests = {}
    if info.newBestTime then bests[#bests + 1] = "new best time!" end
    if info.newBestMoves then bests[#bests + 1] = "new fewest moves!" end
    if #bests > 0 then
        text(fonts.medium, table.concat(bests, "   "), x, y + 138, w, "center", 0.5, 1, 0.5)
    end
    text(fonts.small, "Press Enter for a new game      Esc for the menu", x, y + 220, w, "center", 1, 1, 1, 0.7)
end

-- ---------------------------------------------------------------- full-screen panels

-- items: { label = string, value = fn -> string (optional), slider = fn -> 0..1 (optional) }
function UI.menu(fonts, title, items, selected)
    dim(0.55)
    local rowH = 40
    local w = 460
    local h = 90 + #items * rowH + 20
    local x, y = (W - w) / 2, (H - h) / 2
    UI.panel(x, y, w, h, 0.92)
    text(fonts.big, title, x, y + 24, w, "center")

    for i, it in ipairs(items) do
        local ry = y + 76 + (i - 1) * rowH
        if i == selected then
            love.graphics.setColor(1, 1, 0.3, 0.14)
            love.graphics.rectangle("fill", x + 14, ry, w - 28, rowH - 4, 6)
            love.graphics.setColor(1, 1, 0.3, 0.8)
            love.graphics.rectangle("line", x + 14, ry, w - 28, rowH - 4, 6)
        end
        text(fonts.medium, it.label, x + 30, ry + 8, 220, "left")
        if it.slider then
            slider(x + 250, ry + 15, 110, it.slider())
            if it.value then text(fonts.small, it.value(), x + 365, ry + 11, 60, "left", 1, 1, 1, 0.8) end
        elseif it.value then
            text(fonts.medium, it.value(), x + 220, ry + 8, w - 250, "right", 1, 0.95, 0.5)
        end
    end
end

local HELP = {
    { "h j k l  /  arrows", "Move the cursor" },
    { "0    $", "First / last column  (Home / End)" },
    { "gg    G", "Top row / tableau" },
    { "Space", "Pick up / put back  (turns over the stock)" },
    { "Enter  or  m", "Drop held cards, or smart-move / draw" },
    { "f", "Send a card to a foundation" },
    { "u", "Undo" },
    { "Ctrl-R  or  n", "Redo" },
    { "t", "Hint (press again for the next idea)" },
    { "r   r", "New game (twice, mid-game)" },
    { "-   =", "Volume down / up" },
    { "s", "Sound on / off" },
    { "Esc", "Menu" },
    { "F11", "Fullscreen" },
    { "Click", "Pick up / drop    (double-click: smart move)" },
    { "Right-click", "Put the cards back" },
}

function UI.help(fonts)
    dim(0.6)
    local rowH = 28
    local w, h = 760, 110 + #HELP * rowH
    local x, y = (W - w) / 2, (H - h) / 2
    UI.panel(x, y, w, h, 0.94)
    text(fonts.big, "Controls", x, y + 20, w, "center")
    for i, row in ipairs(HELP) do
        local ry = y + 72 + (i - 1) * rowH
        text(fonts.medium, row[1], x + 36, ry, 230, "left", 1, 0.95, 0.5)
        text(fonts.medium, row[2], x + 280, ry, w - 310, "left")
    end
    text(fonts.small, "Esc / Enter: back", x, y + h - 30, w, "center", 1, 1, 1, 0.6)
end

function UI.stats(fonts, s)
    dim(0.6)
    local function best(timeKey, movesKey)
        if s[timeKey] == 0 then return "-" end
        return UI.formatTime(s[timeKey]) .. "  /  " .. s[movesKey] .. " moves"
    end
    local rate = (s.played > 0) and (math.floor(s.won / s.played * 100 + 0.5) .. "%") or "-"
    local rows = {
        { "Games played", tostring(s.played) },
        { "Games won", tostring(s.won) },
        { "Win rate", rate },
        { "Current streak", tostring(s.streak) },
        { "Best streak", tostring(s.bestStreak) },
        { "Best (draw 1)", best("bestTime1", "bestMoves1") },
        { "Best (draw 3)", best("bestTime3", "bestMoves3") },
    }
    local rowH = 32
    local w, h = 520, 110 + #rows * rowH
    local x, y = (W - w) / 2, (H - h) / 2
    UI.panel(x, y, w, h, 0.94)
    text(fonts.big, "Statistics", x, y + 20, w, "center")
    for i, row in ipairs(rows) do
        local ry = y + 72 + (i - 1) * rowH
        text(fonts.medium, row[1], x + 36, ry, 220, "left", 1, 1, 1, 0.75)
        text(fonts.medium, row[2], x + 230, ry, w - 266, "right")
    end
    text(fonts.small, "Esc / Enter: back", x, y + h - 30, w, "center", 1, 1, 1, 0.6)
end

return UI
