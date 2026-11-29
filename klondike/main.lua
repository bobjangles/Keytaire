-- NOTE: To change your physical audio file paths, open `audio_manager.lua`
-- and update the `soundFiles` table inside the `AudioManager.init()` function.
-- The keys ("place1", "place2", "slide1", "slide8", "shove", "pack_open") are used below to trigger them.
--
-- File overview:
--   main.lua   love callbacks, cursor/keyboard/mouse handling, drawing the table
--   game.lua   the rules engine (moves, hints, undo snapshots) - no drawing
--   layout.lua where every card sits, and which pile is under the mouse
--   ui.lua     sidebar, menu, help, statistics, toasts
--   settings.lua  volume / draw mode / statistics, saved between runs

local AudioManager = require "audio_manager"
local Game = require "game"
local Input = require "input"
local Undo = require "undo"
local Shaders = require "shaders"
local TLfres = require "tlfres"
local Layout = require "layout"
local Settings = require "settings"
local UI = require "ui"

local GAME_W, GAME_H = Layout.W, Layout.H
local CARD_W, CARD_H = Layout.CARD_W, Layout.CARD_H

local game                                   -- the current Game (game.lua)
local undo = Undo.new(500)
local layout                                 -- card target positions, rebuilt every frame
local hand = nil                             -- lifted cards { area, index, abs }; they stay in their pile until dropped
local cursor = { area = "stock", index = 1, cardIndex = 0 }

local screen = nil                           -- nil while playing, else "menu" | "help" | "stats"
local helpFrom = nil                         -- "menu" when Controls was opened from the menu
local menuSel = 1
local menuItems = {}

local hint, hintList, hintIdx, hintUntil = nil, nil, 0, 0
local toast = { text = nil, t = 0 }
local volumeFlash = 0                        -- seconds left to show the volume bar
local restartArmedUntil = 0                  -- "press R again" window
local winInfo, winRecorded = nil, false
local winFx = { items = {}, queue = {}, timer = 0 }
local autoTimer = 0
local hasFocus = true
local bgImage = nil
local fonts = {}

local faceUpCount = Game.faceUpCount
local firstFaceUp = Game.firstFaceUp

local function now() return love.timer.getTime() end

local function showToast(message)
    toast.text = message
    toast.t = 2.2
end

-- ---------------------------------------------------------------- fonts

-- Fonts are rasterised at the size they are actually shown at, so text stays sharp
-- at any window size. Rebuilt whenever the window changes (see love.resize).
local function buildFonts()
    local s = TLfres.getScale(GAME_W, GAME_H) * love.graphics.getDPIScale()
    local function make(size)
        local f = love.graphics.newFont(size, "normal", s)
        f:setFilter("linear", "linear")
        return f
    end
    fonts.small = make(14)
    fonts.medium = make(18)
    fonts.big = make(24)
    fonts.title = make(44)
end

-- ---------------------------------------------------------------- cursor

local function clampCursor()
    if cursor.area == "tableau" then
        cursor.index = math.max(1, math.min(7, cursor.index or 1))
        local n = faceUpCount(game.tableau[cursor.index])
        if n == 0 then
            cursor.cardIndex = 0
        else
            local c = (cursor.cardIndex > 0) and cursor.cardIndex or n
            cursor.cardIndex = math.max(1, math.min(c, n))
        end
    elseif cursor.area == "foundation" then
        cursor.index = math.max(1, math.min(4, cursor.index or 1))
        cursor.cardIndex = 0
    else
        cursor.index = 1
        cursor.cardIndex = 0
    end
end

-- Go to a tableau column. keepDepth keeps the same card position when moving sideways.
local function focusTableau(col, keepDepth)
    cursor.area = "tableau"
    cursor.index = math.max(1, math.min(7, col))
    if not keepDepth then cursor.cardIndex = 0 end -- 0 = the bottom (topmost) card of the pile
    clampCursor()
end

local function focusTop(area, index)
    cursor.area = area
    cursor.index = index or 1
    cursor.cardIndex = 0
    clampCursor()
end

local function moveCursor(dir)
    if cursor.area == "tableau" then
        local n = faceUpCount(game.tableau[cursor.index])
        if dir == "left" then
            focusTableau(cursor.index - 1, true)
        elseif dir == "right" then
            focusTableau(cursor.index + 1, true)
        elseif dir == "down" then
            if n > 0 then
                cursor.cardIndex = math.min(n, (cursor.cardIndex > 0 and cursor.cardIndex or n) + 1)
            end
        elseif dir == "up" then
            if n == 0 or cursor.cardIndex <= 1 then
                -- leave the tableau for the top-row item above this column
                local area, index = Layout.topItemForColumn(cursor.index)
                focusTop(area, index)
            else
                cursor.cardIndex = cursor.cardIndex - 1
            end
        end
    else
        if dir == "left" then
            if cursor.area == "foundation" then
                if cursor.index > 1 then cursor.index = cursor.index - 1 else focusTop("waste") end
            elseif cursor.area == "waste" then
                focusTop("stock")
            end
        elseif dir == "right" then
            if cursor.area == "stock" then focusTop("waste")
            elseif cursor.area == "waste" then focusTop("foundation", 1)
            elseif cursor.area == "foundation" then cursor.index = math.min(4, cursor.index + 1) end
        elseif dir == "down" then
            focusTableau(Layout.columnForTopItem(cursor.area, cursor.index), false)
        elseif dir == "up" then
            focusTop("stock")
        end
    end
end

-- The cards under the cursor as a source for game:move(), or nil if there is nothing to pick up
local function cursorSource()
    if cursor.area == "tableau" then
        local pile = game.tableau[cursor.index]
        local n = faceUpCount(pile)
        if n == 0 then return nil end
        local pos = (cursor.cardIndex > 0) and cursor.cardIndex or n
        return { area = "tableau", index = cursor.index, abs = firstFaceUp(pile) + pos - 1 }
    elseif cursor.area == "waste" then
        if #game.waste > 0 then return { area = "waste" } end
    elseif cursor.area == "foundation" then
        if #game.foundations[cursor.index] > 0 then return { area = "foundation", index = cursor.index } end
    end
    return nil
end

-- ---------------------------------------------------------------- new game / win

local function newGame(seed)
    -- throwing away a deal you had started breaks the winning streak
    if game and game.started and not game.won then Settings.recordAbandon() end

    game = Game.new(seed, Settings.drawCount)
    undo:clear()
    hand = nil
    hint, hintList, hintIdx = nil, nil, 0
    winInfo, winRecorded = nil, false
    winFx = { items = {}, queue = {}, timer = 0 }
    autoTimer = 0
    restartArmedUntil = 0
    focusTop("stock")

    -- every card starts on the stock and flies out to its place
    local sx, sy = Layout.slot("stock")
    for id = 1, 52 do
        local c = game.cards[id]
        c.x, c.y = sx, sy
    end
    layout = Layout.compute(game, hand, cursor)
end

local function onWin()
    if winRecorded then return end
    winRecorded = true
    game.autoCompleting = false
    local info = Settings.recordWin(game.drawCount, game.elapsed, game.moves)
    winInfo = {
        time = game.elapsed, moves = game.moves,
        newBestTime = info.newBestTime, newBestMoves = info.newBestMoves,
    }

    -- queue the celebration: kings first, one card from each foundation at a time
    winFx.queue = {}
    for r = 13, 1, -1 do
        for f = 1, 4 do
            local c = game.foundations[f][r]
            if c then winFx.queue[#winFx.queue + 1] = { card = c, f = f } end
        end
    end
    winFx.timer = 0
end

-- Called after every successful change to the position
local function afterChange()
    hint, hintList, hintIdx = nil, nil, 0
    clampCursor()
    if game.won then
        onWin()
    elseif game:canAutoComplete() then
        game.autoCompleting = true
        autoTimer = 0
    end
end

-- Runs a move; keeps an undo snapshot only if the move really happened
local function attempt(fn)
    local snap = game:snapshot()
    local wasStarted = game.started
    local ok, info = fn()
    if ok then
        undo:push(snap)
        if not wasStarted and game.started then Settings.recordStart() end
        afterChange()
    end
    return ok, info
end

-- ---------------------------------------------------------------- actions

local function doSelect()
    if hand then
        hand = nil
        AudioManager.play("place1") -- put the cards back
        return
    end
    if cursor.area == "stock" then
        local ok = attempt(function() return game:draw() end)
        AudioManager.play(ok and "slide8" or "pack_open")
        return
    end
    local src = cursorSource()
    if src then
        hand = src
        AudioManager.play("slide1")  -- picked up
    else
        AudioManager.play("pack_open")
    end
end

local function doMove()
    if hand then
        local ok = false
        if cursor.area == "tableau" or cursor.area == "foundation" then
            local src = hand
            ok = attempt(function() return game:move(src, cursor.area, cursor.index) end)
        end
        if ok then
            hand = nil
            AudioManager.play("place2")
        else
            AudioManager.play("pack_open") -- can't go there; the cards stay in your hand
        end
        return
    end

    if cursor.area == "stock" then
        local ok = attempt(function() return game:draw() end)
        AudioManager.play(ok and "slide8" or "pack_open")
        return
    end

    local src = cursorSource()
    if not src then
        AudioManager.play("shove")
        return
    end
    local ok = attempt(function() return game:autoMove(src) end)
    AudioManager.play(ok and "place2" or "pack_open")
end

-- 'f': send the held card, or the card under the cursor, to a foundation
local function doAutoFound()
    local src = hand or cursorSource()
    if not src then AudioManager.play("pack_open"); return end
    local cards = game:cardsFrom(src)
    if cards and #cards == 1 then
        for f = 1, 4 do
            if game:canPlace(cards, "foundation", f, src) then
                local ok = attempt(function() return game:move(src, "foundation", f) end)
                if ok then
                    hand = nil
                    AudioManager.play("place2")
                    return
                end
            end
        end
    end
    AudioManager.play("pack_open")
end

local function doUndo()
    local prev = undo:undo(game:snapshot())
    if prev then
        game:restore(prev)
        hand = nil
        afterChange()
        AudioManager.play("slide8")
    else
        AudioManager.play("pack_open")
    end
end

local function doRedo()
    local nextState = undo:redo(game:snapshot())
    if nextState then
        game:restore(nextState)
        hand = nil
        afterChange()
        AudioManager.play("slide8")
    else
        AudioManager.play("pack_open")
    end
end

local function doHint()
    if not hintList then
        hintList = game:hints()
        hintIdx = 0
    end
    if #hintList == 0 then
        showToast("No moves left - try undo, or start a new deal")
        AudioManager.play("pack_open")
        return
    end
    hintIdx = hintIdx % #hintList + 1
    hint = hintList[hintIdx]
    hintUntil = now() + 3.5
    AudioManager.play("slide1")
end

local function requestRestart()
    local t = now()
    -- no confirmation needed when nothing would be lost
    if game.won or not game.started or t <= restartArmedUntil then
        newGame()
        AudioManager.play("slide8")
    else
        restartArmedUntil = t + 1.5
        AudioManager.play("shove")
    end
end

-- ---------------------------------------------------------------- volume

local function changeVolume(delta)
    local v = math.floor((Settings.volume + delta) * 10 + 0.5) / 10
    v = math.max(0, math.min(1, v))
    Settings.volume = v
    Settings.muted = false
    AudioManager.setVolume(v)
    AudioManager.setMuted(false)
    Settings.save()
    volumeFlash = 1.4
    AudioManager.play("place1") -- so you can hear the new level
end

local function toggleMute()
    Settings.muted = AudioManager.toggleMute()
    Settings.save()
    volumeFlash = 1.4
end

-- ---------------------------------------------------------------- menu

local function closeScreen()
    screen = nil
    helpFrom = nil
end

local function toggleDrawMode()
    Settings.drawCount = (Settings.drawCount == 1) and 3 or 1
    Settings.save()
end

local function buildMenu()
    menuItems = {
        { label = "Resume", activate = closeScreen },
        { label = "New game", activate = function()
            closeScreen(); newGame(); AudioManager.play("slide8")
        end },
        { label = "Restart this deal", activate = function()
            local seed = game.seed
            closeScreen(); newGame(seed); AudioManager.play("slide8")
        end },
        { label = "Cards per draw",
          value = function()
              local v = tostring(Settings.drawCount)
              if Settings.drawCount ~= game.drawCount then v = v .. "  (next deal)" end
              return v
          end,
          activate = toggleDrawMode, adjust = toggleDrawMode },
        { label = "Volume",
          slider = function() return Settings.muted and 0 or Settings.volume end,
          value = function() return Settings.muted and "off" or (math.floor(Settings.volume * 100 + 0.5) .. "%") end,
          adjust = function(dir) changeVolume(dir * 0.1) end },
        { label = "Sound",
          value = function() return Settings.muted and "Off" or "On" end,
          activate = toggleMute, adjust = toggleMute },
        { label = "Controls", activate = function() screen = "help"; helpFrom = "menu" end },
        { label = "Statistics", activate = function() screen = "stats" end },
        { label = "Quit", activate = function() love.event.quit() end },
    }
end

local function openMenu()
    screen = "menu"
    menuSel = 1
    AudioManager.play("slide1")
end

local function handleScreenAction(action)
    if screen == "menu" then
        local item = menuItems[menuSel]
        if action == "up" then
            menuSel = (menuSel - 2) % #menuItems + 1
            AudioManager.play("slide1")
        elseif action == "down" then
            menuSel = menuSel % #menuItems + 1
            AudioManager.play("slide1")
        elseif action == "left" then
            if item.adjust then item.adjust(-1) end
        elseif action == "right" then
            if item.adjust then item.adjust(1) end
        elseif action == "select" or action == "move" then
            if item.activate then item.activate() end
        elseif action == "menu" then
            closeScreen()
        elseif action == "help" then
            screen = "help"; helpFrom = "menu"
        end
    else -- help or stats
        if action == "menu" or action == "select" or action == "move" or action == "help" then
            if helpFrom == "menu" or screen == "stats" then
                screen = "menu"
                helpFrom = nil
            else
                closeScreen()
            end
        end
    end
end

-- ---------------------------------------------------------------- love callbacks

function love.load()
    love.graphics.setDefaultFilter("nearest", "nearest")
    UI.init(GAME_W, GAME_H)
    buildFonts()

    local ok, img = pcall(function() return love.graphics.newImage("PNG/Texturelabs_Fabric_184M.jpg") end)
    if ok and img then bgImage = img else bgImage = nil end

    Settings.load()
    AudioManager.init()
    AudioManager.setVolume(Settings.volume)
    AudioManager.setMuted(Settings.muted)

    buildMenu()
    newGame()
end

function love.resize()
    buildFonts()
end

function love.focus(focused)
    hasFocus = focused
end

function love.quit()
    Settings.save()
    return false
end

function love.keypressed(key)
    if key == "f11" then
        love.window.setFullscreen(not love.window.getFullscreen(), "desktop")
        return
    end

    local mods = {
        shift = love.keyboard.isDown("lshift") or love.keyboard.isDown("rshift"),
        ctrl = love.keyboard.isDown("lctrl") or love.keyboard.isDown("rctrl"),
    }
    local action = Input.getAction(key, mods, now())
    if not action then return end

    -- available everywhere
    if action == "volumeUp" then changeVolume(0.1); return end
    if action == "volumeDown" then changeVolume(-0.1); return end
    if action == "mute" then toggleMute(); return end

    if screen then handleScreenAction(action); return end

    if action == "menu" then openMenu(); return end
    if action == "help" then screen = "help"; helpFrom = nil; return end

    -- Allow restarting at any point (even during the cascade solve animation)
    if action == "restart" then requestRestart(); return end

    -- Block gameplay while the finishing cascade runs
    if game.autoCompleting then return end

    if game.won then
        if action == "select" or action == "move" then
            newGame()
            AudioManager.play("slide8")
        end
        return
    end

    -- Vim combo motions
    if action == "bottomRow" then
        if cursor.area == "tableau" then
            focusTableau(cursor.index, false)   -- same column, deepest card
        else
            focusTableau(Layout.columnForTopItem(cursor.area, cursor.index), false)
        end
        return
    end
    if action == "farRight" then
        if cursor.area == "tableau" then focusTableau(7, false) else focusTop("foundation", 4) end
        return
    end
    if action == "farLeft" then
        if cursor.area == "tableau" then focusTableau(1, false) else focusTop("stock") end
        return
    end
    if action == "topRow" then focusTop("stock"); return end

    if action == "left" or action == "right" or action == "up" or action == "down" then
        moveCursor(action)
    elseif action == "select" then doSelect()
    elseif action == "move" then doMove()
    elseif action == "autofound" then doAutoFound()
    elseif action == "undo" then doUndo()
    elseif action == "redo" then doRedo()
    elseif action == "hint" then doHint()
    end
end

-- Window pixels -> game coordinates (nil when the click is on the letterbox bars)
local function toGame(px, py)
    local w, h = love.window.getMode()
    local s = TLfres.getScale(GAME_W, GAME_H)
    local gx = (px - (w - GAME_W * s) * 0.5) / s
    local gy = (py - (h - GAME_H * s) * 0.5) / s
    if gx < 0 or gx > GAME_W or gy < 0 or gy > GAME_H then return nil end
    return gx, gy
end

function love.mousepressed(px, py, button, istouch, presses)
    if screen then return end
    local gx, gy = toGame(px, py)
    if not gx then return end

    if game.autoCompleting then return end
    if game.won then
        if winRecorded then newGame(); AudioManager.play("slide8") end
        return
    end

    if button == 2 then
        if hand then hand = nil; AudioManager.play("place1") end
        return
    end
    if button ~= 1 then return end

    local area, idx, abs = Layout.hit(layout, game, gx, gy)
    if not area then
        if hand then hand = nil; AudioManager.play("place1") end
        return
    end

    -- move the cursor to what was clicked
    cursor.area = area
    cursor.index = idx or 1
    cursor.cardIndex = 0
    local faceDown = false
    if area == "tableau" then
        local pile = game.tableau[cursor.index]
        local first = firstFaceUp(pile)
        if abs and first and abs >= first then
            cursor.cardIndex = abs - first + 1
        elseif abs then
            faceDown = true
        end
    end
    clampCursor()

    if hand then
        local sameSpot = (hand.area == area) and (hand.index == cursor.index)
        if sameSpot then
            hand = nil
            if presses and presses >= 2 then doMove() else AudioManager.play("place1") end
        else
            doMove()
        end
    elseif area == "stock" then
        doSelect()                      -- draws
    elseif not faceDown then
        if presses and presses >= 2 then doMove() else doSelect() end
    end
end

function love.update(dt)
    dt = math.min(dt, 0.1)

    if toast.t > 0 then toast.t = toast.t - dt end
    if volumeFlash > 0 then volumeFlash = volumeFlash - dt end

    if hint and now() > hintUntil then hint = nil end

    -- the clock only runs while you are actually playing
    if game.started and not game.won and not game.autoCompleting and not screen and hasFocus then
        game.elapsed = game.elapsed + dt
    end

    -- finishing cascade: one card to a foundation every few hundredths of a second
    if game.autoCompleting and not game.won and not screen then
        autoTimer = autoTimer + dt
        if autoTimer >= 0.07 then
            autoTimer = 0
            if game:autoCompleteStep() then
                AudioManager.play("place2")
            else
                game.autoCompleting = false
            end
            if game.won then onWin() end
        end
    end

    -- safety net: never keep holding cards that are no longer there
    if hand and not game:cardsFrom(hand) then hand = nil end

    layout = Layout.compute(game, hand, cursor)
    for id = 1, 52 do
        local c = game.cards[id]
        local t = layout.card[id]
        if t then c:update(dt, t.x, t.y) end
    end

    -- celebration: cards bounce out of the foundations
    if game.won and winRecorded then
        winFx.timer = winFx.timer - dt
        if winFx.timer <= 0 and #winFx.queue > 0 then
            winFx.timer = 0.18
            local q = table.remove(winFx.queue, 1)
            local fx, fy = Layout.slot("foundation", q.f)
            local dir = (love.math.random() < 0.5) and -1 or 1
            winFx.items[#winFx.items + 1] = {
                card = q.card, x = fx, y = fy,
                vx = dir * (120 + love.math.random() * 220),
                vy = -love.math.random() * 300,
            }
        end
        for i = #winFx.items, 1, -1 do
            local p = winFx.items[i]
            p.vy = p.vy + 1500 * dt
            p.x = p.x + p.vx * dt
            p.y = p.y + p.vy * dt
            if p.y + CARD_H > GAME_H then
                p.y = GAME_H - CARD_H
                p.vy = -p.vy * 0.78
            end
            if p.x < -CARD_W or p.x > GAME_W then table.remove(winFx.items, i) end
        end
    end
end

-- ---------------------------------------------------------------- drawing

local function drawCenteredLabel(label, x, y, w)
    love.graphics.setFont(fonts.small)
    local tw = fonts.small:getWidth(label)
    love.graphics.print(label, x + (w - tw) / 2, y)
end

local function drawEmptySlots()
    love.graphics.setFont(fonts.small)
    local function slot(area, i, label)
        local x, y = Layout.slot(area, i)
        love.graphics.setColor(1, 1, 1, 0.25)
        love.graphics.rectangle("line", x, y, CARD_W, CARD_H, 6)
        drawCenteredLabel(label, x, y + CARD_H / 2 - 8, CARD_W)
    end
    if #game.stock == 0 then slot("stock", 1, #game.waste > 0 and "Redeal" or "Empty") end
    if layout.restWaste == 0 then slot("waste", 1, "Waste") end
    for f = 1, 4 do
        if layout.restFound[f] == 0 then slot("foundation", f, "Base") end
    end
    for t = 1, 7 do
        if layout.restN[t] == 0 then slot("tableau", t, "Empty") end
    end
end

local function drawCards()
    local flying = {}
    local function consider(c)
        local t = layout.card[c.id]
        if not t or t.held then return end
        if c.moving then
            flying[#flying + 1] = c         -- cards in flight are drawn on top
        elseif t.visible then
            c:draw(c.x, c.y, CARD_W, CARD_H, false)
        end
    end
    for _, c in ipairs(game.stock) do consider(c) end
    for _, c in ipairs(game.waste) do consider(c) end
    for f = 1, 4 do
        for _, c in ipairs(game.foundations[f]) do consider(c) end
    end
    for t = 1, 7 do
        for _, c in ipairs(game.tableau[t]) do consider(c) end
    end
    for _, c in ipairs(flying) do c:draw(c.x, c.y, CARD_W, CARD_H, false) end
    for _, id in ipairs(layout.held) do
        local c = game.cards[id]
        c:draw(c.x, c.y, CARD_W, CARD_H, true)
    end
end

local function drawOutline(x, y, w, h, r, g, b, a)
    love.graphics.setColor(r, g, b, a)
    love.graphics.setLineWidth(3)
    love.graphics.rectangle("line", x - 6, y - 6, w + 12, h + 12, 8)
    love.graphics.setLineWidth(1)
end

-- rectangle around the cards of a source (using where they will end up)
local function sourceRect(src)
    local cards = game:cardsFrom(src)
    if not cards then return nil end
    local first = layout.card[cards[1].id]
    local last = layout.card[cards[#cards].id]
    if not first or not last then return nil end
    return first.x, first.y, CARD_W, (last.y - first.y) + CARD_H
end

local function drawHint()
    if not hint then return end
    local pulse = 0.55 + 0.45 * math.sin(now() * 8)
    if hint.draw then
        local x, y = Layout.slot("stock")
        drawOutline(x, y, CARD_W, CARD_H, 0.3, 0.9, 1, pulse)
        return
    end
    local x, y, w, h = sourceRect(hint.from)
    if x then drawOutline(x, y, w, h, 0.3, 0.9, 1, pulse) end

    local to = hint.to
    if to.area == "tableau" then
        local n = layout.tabNext[to.index]
        local top = layout.restN[to.index] > 0 and layout.tabYs[to.index][layout.restN[to.index]] or n.y
        drawOutline(n.x, top, CARD_W, CARD_H, 0.3, 0.9, 1, pulse)
    else
        local fx, fy = Layout.slot(to.area, to.index)
        drawOutline(fx, fy, CARD_W, CARD_H, 0.3, 0.9, 1, pulse)
    end
end

local function drawCursor()
    local col = { 1, 1, 0 }
    local cards = hand and game:cardsFrom(hand)
    if cards then
        -- green when the cards would fit here, red when they would not
        local ok = (cursor.area == "tableau" or cursor.area == "foundation")
            and game:canPlace(cards, cursor.area, cursor.index, hand)
        col = ok and { 0.35, 1, 0.35 } or { 1, 0.35, 0.35 }
    end

    if cursor.area == "tableau" then
        local t = cursor.index
        local x = Layout.colX(t)
        local n = layout.restN[t]
        local ys = layout.tabYs[t]
        local colBottom = (n > 0) and (ys[n] + CARD_H) or (Layout.TABLEAU_Y + CARD_H)

        -- faint outline around the whole column
        love.graphics.setColor(col[1], col[2], col[3], 0.2)
        love.graphics.rectangle("line", x - 4, Layout.TABLEAU_Y - 4, CARD_W + 8,
            colBottom - Layout.TABLEAU_Y + 8, 8)

        if cards then
            -- where the lifted cards would land
            local nx, ny = layout.tabNext[t].x, layout.tabNext[t].y
            drawOutline(nx, ny, CARD_W, CARD_H + (#cards - 1) * Layout.HAND_FAN, col[1], col[2], col[3], 0.9)
        else
            local pile = game.tableau[t]
            if faceUpCount(pile) > 0 and cursor.cardIndex > 0 then
                local abs = firstFaceUp(pile) + cursor.cardIndex - 1
                if abs <= n then
                    local cy = ys[abs]
                    drawOutline(x, cy, CARD_W, (ys[n] + CARD_H) - cy, col[1], col[2], col[3], 0.9)
                end
            end
        end
    else
        local x, y = Layout.slot(cursor.area, cursor.index)
        local w = CARD_W
        if cursor.area == "waste" then w = w + (Layout.wasteFanCount(game) - 1) * Layout.WASTE_FAN end
        drawOutline(x, y, w, CARD_H, col[1], col[2], col[3], 0.9)
    end
end

function love.draw()
    TLfres.beginRendering(GAME_W, GAME_H)

    love.graphics.setColor(1, 1, 1, 1)
    love.graphics.setShader(Shaders.feltGradient)
    if bgImage then
        love.graphics.draw(bgImage, 0, 0, 0, GAME_W / bgImage:getWidth(), GAME_H / bgImage:getHeight())
    else
        love.graphics.rectangle("fill", 0, 0, GAME_W, GAME_H)
    end
    love.graphics.setShader()

    drawEmptySlots()
    drawCards()

    -- celebration cards
    for _, p in ipairs(winFx.items) do
        p.card:draw(p.x, p.y, CARD_W, CARD_H, false)
    end

    if not game.won and not game.autoCompleting and not screen then
        drawHint()
        drawCursor()
    end

    UI.sidebar(fonts, {
        time = game.elapsed, moves = game.moves, seed = game.seed, drawCount = game.drawCount,
        volume = Settings.volume, muted = Settings.muted,
    })

    if now() <= restartArmedUntil and not screen then UI.restartPrompt(fonts) end
    if toast.t > 0 and toast.text then UI.toast(fonts, toast.text, math.min(1, toast.t / 0.5)) end
    if volumeFlash > 0 then UI.volume(fonts, Settings.volume, Settings.muted, math.min(1, volumeFlash / 0.4)) end
    if game.won and winInfo and not screen then UI.win(fonts, winInfo) end

    if screen == "menu" then UI.menu(fonts, "Solitaire", menuItems, menuSel)
    elseif screen == "help" then UI.help(fonts)
    elseif screen == "stats" then UI.stats(fonts, Settings)
    end

    TLfres.endRendering()
end
