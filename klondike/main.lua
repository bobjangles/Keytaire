-- NOTE: To change your physical audio file paths, open `audio_manager.lua`
-- and update the `soundFiles` table inside the `AudioManager.init()` function.
-- The keys ("place1", "place2", "slide1", "slide8", "shove", "pack_open") are used below to trigger them.
--
-- File overview:
--   main.lua       love callbacks, cursor/keyboard handling, drawing the table
--   game.lua       the rules engine (moves, hints, undo snapshots) - no drawing
--   layout.lua     where every card sits (recomputed only when something changed)
--   ui.lua         counter, key-hints panel, brightness, menu, win panel, prompts
--   settings.lua   volume, brightness, counter and key-hints settings, saved between runs
--   background.lua animated table background (live shader) and shared colour palette

local AudioManager = require "audio_manager"
local Background = require "background"
local Game = require "game"
local Input = require "input"
local Undo = require "undo"
local TLfres = require "tlfres"
local Layout = require "layout"
local Settings = require "settings"
local UI = require "ui"

local GAME_W, GAME_H = Layout.W, Layout.H
local CARD_W, CARD_H = Layout.CARD_W, Layout.CARD_H

local game                                   -- the current Game (game.lua)
local undo = Undo.new(500)
local hand = nil                             -- lifted cards { area, index, abs }; they stay in their pile until dropped
local cursor = { area = "stock", index = 1, cardIndex = 0 }

local menuOpen = false
local menuSel = 1
local menuItems = {}

local hint, hintList, hintIdx, hintUntil = nil, nil, 0, 0
local toast = { text = nil, t = 0 }
local restartArmedUntil = 0                  -- "press R again" window
local winShown = false                       -- true once the win panel is up
local winFx = { items = {}, queue = {}, timer = 0 }
local autoTimer = 0
local hasFocus = true
local fonts = {}

-- Work is only done when needed:
local layoutDirty = true                     -- card positions must be recomputed
local animating = true                       -- some card is still moving
local fontsDirty, fontTimer = false, 0       -- window was resized; rebuild fonts once it settles

local faceUpCount = Game.faceUpCount
local firstFaceUp = Game.firstFaceUp

local function now() return love.timer.getTime() end

-- ---------------------------------------------------------------- fonts

-- Fonts are rasterised at the size they are actually shown at, so text stays sharp
-- at any window size. Rebuilt shortly after the window stops being resized.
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

local function moveCursor(dir)
    if dir == "left" then
        if cursor.area == "tableau" then
            cursor.index = math.max(1, cursor.index - 1)
            local n = faceUpCount(game.tableau[cursor.index])
            cursor.cardIndex = n == 0 and 0 or math.min(cursor.cardIndex > 0 and cursor.cardIndex or n, n)
        elseif cursor.area == "foundation" then
            if cursor.index > 1 then cursor.index = cursor.index - 1 else cursor.area = "waste"; cursor.index = 1 end
        elseif cursor.area == "waste" then
            cursor.area = "stock"; cursor.index = 1
        end
    elseif dir == "right" then
        if cursor.area == "tableau" then
            cursor.index = math.min(7, cursor.index + 1)
            local n = faceUpCount(game.tableau[cursor.index])
            cursor.cardIndex = n == 0 and 0 or math.min(cursor.cardIndex > 0 and cursor.cardIndex or n, n)
        elseif cursor.area == "stock" then cursor.area = "waste"
        elseif cursor.area == "waste" then cursor.area = "foundation"; cursor.index = 1
        elseif cursor.area == "foundation" then cursor.index = math.min(4, cursor.index + 1) end
    elseif dir == "down" then
        if cursor.area == "tableau" then
            local n = faceUpCount(game.tableau[cursor.index])
            if n > 0 then cursor.cardIndex = math.min(n, (cursor.cardIndex > 0 and cursor.cardIndex or n) + 1) end
        else
            cursor.area = "tableau"; cursor.index = 1
            local n = faceUpCount(game.tableau[cursor.index])
            cursor.cardIndex = n > 0 and n or 0
        end
    elseif dir == "up" then
        if cursor.area == "tableau" then
            local n = faceUpCount(game.tableau[cursor.index])
            if n == 0 or cursor.cardIndex <= 1 then
                cursor.area = "stock"; cursor.index = 1; cursor.cardIndex = 0
            else
                cursor.cardIndex = math.max(1, cursor.cardIndex - 1)
            end
        else
            cursor.area = "stock"; cursor.index = 1; cursor.cardIndex = 0
        end
    end
end

local function moveToFarRight()
    if cursor.area == "tableau" then
        cursor.index = 7
        local n = faceUpCount(game.tableau[7])
        cursor.cardIndex = n > 0 and n or 0
    else
        cursor.area = "foundation"; cursor.index = 4; cursor.cardIndex = 0
    end
end

local function moveToFarLeft()
    if cursor.area == "tableau" then
        cursor.index = 1
        local n = faceUpCount(game.tableau[1])
        cursor.cardIndex = n > 0 and n or 0
    else
        cursor.area = "stock"; cursor.index = 1; cursor.cardIndex = 0
    end
end

local function moveToBottomRow()
    cursor.area = "tableau"
    if not cursor.index or cursor.index < 1 then cursor.index = 1 end
    cursor.index = math.min(7, cursor.index)
    local n = faceUpCount(game.tableau[cursor.index])
    cursor.cardIndex = n > 0 and n or 0
end

local function moveToTopRow()
    cursor.area = "stock"; cursor.index = 1; cursor.cardIndex = 0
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

local function newGame()
    game = Game.new()
    undo:clear()
    hand = nil
    hint, hintList, hintIdx = nil, nil, 0
    winShown = false
    winFx = { items = {}, queue = {}, timer = 0 }
    autoTimer = 0
    restartArmedUntil = 0
    moveToTopRow()

    -- every card starts on the stock and flies out to its place
    local sx, sy = Layout.slot("stock")
    for id = 1, 52 do
        local c = game.cards[id]
        c.x, c.y = sx, sy
    end
    layoutDirty = true
    animating = true
end

local function onWin()
    if winShown then return end
    winShown = true
    game.autoCompleting = false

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
    local ok = fn()
    if ok then
        undo:push(snap)
        afterChange()
    end
    return ok
end

-- ---------------------------------------------------------------- actions

local function doSelect()
    if hand then
        hand = nil
        AudioManager.play("place1") -- put the cards back
        return
    end
    if cursor.area == "stock" then
        AudioManager.play(attempt(function() return game:draw() end) and "slide8" or "pack_open")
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
        local src = hand
        hand = nil                    -- the cards go where you point, or back where they came from
        local ok = false
        if cursor.area == "tableau" or cursor.area == "foundation" then
            ok = attempt(function() return game:move(src, cursor.area, cursor.index) end)
        end
        AudioManager.play(ok and "place2" or "pack_open")
        return
    end

    if cursor.area == "stock" then
        AudioManager.play(attempt(function() return game:draw() end) and "slide8" or "pack_open")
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

-- 'f': send the lifted card to a foundation
local function doAutoFound()
    if not hand then return end
    local cards = game:cardsFrom(hand)
    if cards and #cards == 1 then
        local f = game:canGoFoundation(cards[1])
        if f then
            local src = hand
            local ok = attempt(function() return game:move(src, "foundation", f) end)
            if ok then
                hand = nil
                AudioManager.play("place2")
                return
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
    end
end

local function doRedo()
    local nextState = undo:redo(game:snapshot())
    if nextState then
        game:restore(nextState)
        hand = nil
        afterChange()
        AudioManager.play("slide8")
    end
end

local function doHint()
    if not hintList then
        hintList = game:hints()
        hintIdx = 0
    end
    if #hintList == 0 then
        toast.text, toast.t = "No moves left - try undo or a new game", 2.2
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

-- ---------------------------------------------------------------- menu

local function closeMenu()
    menuOpen = false
    Settings.save()
end

local function changeVolume(delta)
    local v = math.floor((Settings.volume + delta) * 10 + 0.5) / 10
    Settings.volume = math.max(0, math.min(1, v))
    AudioManager.setVolume(Settings.volume)
    AudioManager.play("place1") -- so you can hear the new level
end

local function changeBrightness(delta)
    local v = math.floor((Settings.brightness + delta) * 10 + 0.5) / 10
    Settings.brightness = math.max(Settings.BRIGHT_MIN, math.min(Settings.BRIGHT_MAX, v))
end

local function toggleCounter()
    Settings.showCounter = not Settings.showCounter
end

local function toggleHints()
    Settings.showHints = not Settings.showHints
end

local function buildMenu()
    menuItems = {
        { label = "Resume", activate = closeMenu },
        { label = "New game", activate = function()
            closeMenu(); newGame(); AudioManager.play("slide8")
        end },
        { label = "Volume",
          slider = function() return Settings.volume end,
          value = function() return math.floor(Settings.volume * 100 + 0.5) .. "%" end,
          adjust = function(dir) changeVolume(dir * 0.1) end },
        { label = "Brightness",
          slider = function()
              return (Settings.brightness - Settings.BRIGHT_MIN) / (Settings.BRIGHT_MAX - Settings.BRIGHT_MIN)
          end,
          value = function() return math.floor(Settings.brightness * 100 + 0.5) .. "%" end,
          adjust = function(dir) changeBrightness(dir * 0.1) end },
        { label = "Timer and moves",
          value = function() return Settings.showCounter and "On" or "Off" end,
          activate = toggleCounter, adjust = toggleCounter },
        { label = "Key hints",
          value = function() return Settings.showHints and "On" or "Off" end,
          activate = toggleHints, adjust = toggleHints },
        { label = "Quit", activate = function() love.event.quit() end },
    }
end

local function handleMenuAction(action)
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
        closeMenu()
    end
end

-- ---------------------------------------------------------------- love callbacks

function love.load()
    love.graphics.setDefaultFilter("nearest", "nearest")
    buildFonts()
    Background.load()

    Settings.load()
    AudioManager.init()
    AudioManager.setVolume(Settings.volume)

    buildMenu()
    newGame()
end

-- Window size changed: rebuild the fonts once the resizing settles (see love.update)
function love.resize()
    fontsDirty, fontTimer = true, 0.25
end

function love.focus(focused)
    hasFocus = focused
end

function love.quit()
    Settings.save()
    return false
end

-- Everything you can do while playing (the menu is handled separately)
local function handleGameAction(action)
    -- Allow restarting at any point (even during the finishing cascade)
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
    if action == "bottomRow" then moveToBottomRow(); return end
    if action == "farRight" then moveToFarRight(); return end
    if action == "farLeft" then moveToFarLeft(); return end
    if action == "topRow" then moveToTopRow(); return end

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

function love.keypressed(key)
    if key == "f11" then
        love.window.setFullscreen(not love.window.getFullscreen(), "desktop")
        return
    end

    local isShift = love.keyboard.isDown("lshift") or love.keyboard.isDown("rshift")
    local action = Input.getAction(key, isShift, now())
    if not action then return end

    -- F1 shows / hides the key-hints panel, in the menu as well as in the game
    if action == "toggleKeys" then
        toggleHints()
        Settings.save()
        return
    end

    if menuOpen then
        handleMenuAction(action)
        return
    end

    if action == "menu" then
        menuOpen = true
        menuSel = 1
        AudioManager.play("slide1")
        return
    end

    handleGameAction(action)
    layoutDirty = true   -- something may have moved; recompute card positions once
end

function love.update(dt)
    dt = math.min(dt, 0.1)

    if fontsDirty then
        fontTimer = fontTimer - dt
        if fontTimer <= 0 then fontsDirty = false; buildFonts() end
    end
    if toast.t > 0 then toast.t = toast.t - dt end
    if hint and now() > hintUntil then hint = nil end

    -- the clock only runs while you are actually playing
    if game.started and not game.won and not game.autoCompleting and not menuOpen and hasFocus then
        game.elapsed = game.elapsed + dt
    end

    -- finishing cascade: one card to a foundation every few hundredths of a second
    if game.autoCompleting and not game.won and not menuOpen then
        autoTimer = autoTimer + dt
        if autoTimer >= 0.07 then
            autoTimer = 0
            if game:autoCompleteStep() then
                AudioManager.play("place2")
                layoutDirty = true
            else
                game.autoCompleting = false
            end
            if game.won then onWin() end
        end
    end

    -- positions are only recomputed after something changed ...
    if layoutDirty then
        layoutDirty = false
        if hand and not game:cardsFrom(hand) then hand = nil end   -- never hold cards that are gone
        Layout.compute(game, hand)
        animating = true
    end
    -- ... and cards are only moved while some card is still on its way
    if animating then
        local any = false
        local X, Y, cards = Layout.x, Layout.y, game.cards
        for id = 1, 52 do
            if cards[id]:update(dt, X[id], Y[id]) then any = true end
        end
        animating = any
    end

    -- celebration: cards bounce out of the foundations
    if game.won and winShown then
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

local function drawEmptySlots()
    love.graphics.setFont(fonts.small)
    local function slot(area, i, label)
        local x, y = Layout.slot(area, i)
        love.graphics.setColor(1, 1, 1, 0.25)
        love.graphics.rectangle("line", x, y, CARD_W, CARD_H, 6)
        love.graphics.print(label, x + (CARD_W - fonts.small:getWidth(label)) / 2, y + CARD_H / 2 - 8)
    end
    if #game.stock == 0 then slot("stock", 1, "Empty") end
    if Layout.restWaste == 0 then slot("waste", 1, "Waste") end
    for f = 1, 4 do
        if Layout.restFound[f] == 0 then slot("foundation", f, "Base") end
    end
    for t = 1, 7 do
        if Layout.restN[t] == 0 then slot("tableau", t, "Empty") end
    end
end

-- Cards that have settled are drawn first, cards still in flight on top of them.
-- Only the top card of the stock, waste and foundations is drawn.
local function drawPass(flying)
    local S = Layout.show
    local function one(c)
        if S[c.id] and c.flying == flying then c:draw(c.x, c.y, CARD_W, CARD_H, false) end
    end
    for _, c in ipairs(game.stock) do one(c) end
    for _, c in ipairs(game.waste) do one(c) end
    for f = 1, 4 do
        for _, c in ipairs(game.foundations[f]) do one(c) end
    end
    for t = 1, 7 do
        for _, c in ipairs(game.tableau[t]) do one(c) end
    end
end

local function drawCards()
    drawPass(false)
    if animating then drawPass(true) end
    for i = 1, Layout.heldN do
        local c = game.cards[Layout.held[i]]
        c:draw(c.x, c.y, CARD_W, CARD_H, true)
    end
end

-- pad = how far the outline sits outside the card (the cursor uses the default, 6)
local function drawOutline(x, y, w, h, r, g, b, a, pad)
    pad = pad or 6
    love.graphics.setColor(r, g, b, a)
    love.graphics.setLineWidth(3)
    love.graphics.rectangle("line", x - pad, y - pad, w + pad * 2, h + pad * 2, pad + 2)
    love.graphics.setLineWidth(1)
end

-- The hint marker is a pulsing tint over the card(s) plus an outline set wider than the
-- cursor's, so it is still visible when the cursor is sitting on the hinted card.
local HINT_PAD = 11
local function drawHintBox(x, y, w, h, pulse)
    love.graphics.setColor(0.3, 0.9, 1, 0.12 + 0.14 * pulse)
    love.graphics.rectangle("fill", x, y, w, h, 6)
    drawOutline(x, y, w, h, 0.3, 0.9, 1, pulse, HINT_PAD)
end

local function drawHint()
    if not hint then return end
    local pulse = 0.55 + 0.45 * math.sin(now() * 8)
    if hint.draw then
        local x, y = Layout.slot("stock")
        drawHintBox(x, y, CARD_W, CARD_H, pulse)
        return
    end

    -- the cards to move
    local from = hint.from
    if from.area == "tableau" then
        local pile = game.tableau[from.index]
        local top = Layout.y[pile[from.abs].id]
        local bottom = Layout.y[pile[#pile].id]
        drawHintBox(Layout.x[pile[from.abs].id], top, CARD_W, bottom - top + CARD_H, pulse)
    else
        local x, y = Layout.slot(from.area, from.index)
        drawHintBox(x, y, CARD_W, CARD_H, pulse)
    end

    -- where they should go
    local to = hint.to
    if to.area == "tableau" then
        local n = Layout.restN[to.index]
        local y = (n > 0) and Layout.tabYs[to.index][n] or Layout.TABLEAU_Y
        drawHintBox(Layout.LEFT + (to.index - 1) * Layout.PITCH, y, CARD_W, CARD_H, pulse)
    else
        local fx, fy = Layout.slot(to.area, to.index)
        drawHintBox(fx, fy, CARD_W, CARD_H, pulse)
    end
end

local function drawCursor()
    if cursor.area == "tableau" then
        local t = cursor.index
        local x = Layout.LEFT + (t - 1) * Layout.PITCH
        local n = Layout.restN[t]
        local ys = Layout.tabYs[t]
        local colBottom = (n > 0) and (ys[n] + CARD_H) or (Layout.TABLEAU_Y + CARD_H)

        -- faint outline around the whole column
        love.graphics.setColor(1, 1, 0, 0.2)
        love.graphics.rectangle("line", x - 4, Layout.TABLEAU_Y - 4, CARD_W + 8,
            colBottom - Layout.TABLEAU_Y + 8, 8)

        local pile = game.tableau[t]
        if n > 0 and faceUpCount(pile) > 0 and cursor.cardIndex > 0 then
            local abs = math.min(n, firstFaceUp(pile) + cursor.cardIndex - 1)
            drawOutline(x, ys[abs], CARD_W, colBottom - ys[abs], 1, 1, 0, 0.9)
        end
    else
        local x, y = Layout.slot(cursor.area, cursor.index)
        drawOutline(x, y, CARD_W, CARD_H, 1, 1, 0, 0.9)
    end
end


function love.draw()
    TLfres.beginRendering(GAME_W, GAME_H)

    Background.draw(GAME_W, GAME_H)

    drawEmptySlots()
    drawCards()

    -- celebration cards
    for _, p in ipairs(winFx.items) do
        p.card:draw(p.x, p.y, CARD_W, CARD_H, false)
    end

    -- brightness setting: affects the table and the cards, not the cursor or the UI
    UI.brightness(Settings.brightness)

    if not game.won and not game.autoCompleting and not menuOpen then
        drawHint()
        drawCursor()
    end

    if Settings.showCounter then UI.counter(fonts, game.elapsed, game.moves) end
    if Settings.showHints and not game.won then UI.keyHints(fonts, hand ~= nil) end

    if now() <= restartArmedUntil and not menuOpen then UI.restartPrompt(fonts) end
    if toast.t > 0 and toast.text then UI.toast(fonts, toast.text, math.min(1, toast.t / 0.5)) end
    if game.won and winShown and not menuOpen then UI.win(fonts, game.elapsed, game.moves) end
    if menuOpen then UI.menu(fonts, "Solitaire", menuItems, menuSel) end

    TLfres.endRendering()
end
