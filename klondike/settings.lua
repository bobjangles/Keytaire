-- Settings and statistics, saved between runs as a small "key=value" text file
-- in the game's save folder (the folder name comes from t.identity in conf.lua).
local Settings = {}

local FILE = "settings.txt"

local defaults = {
    -- settings
    volume = 0.4,
    muted = false,
    drawCount = 1,        -- 1 or 3 cards turned over from the stock
    -- statistics (0 = no record yet for the "best" values)
    played = 0,
    won = 0,
    streak = 0,
    bestStreak = 0,
    bestTime1 = 0,
    bestTime3 = 0,
    bestMoves1 = 0,
    bestMoves3 = 0,
}

for k, v in pairs(defaults) do Settings[k] = v end

function Settings.load()
    if not love.filesystem.getInfo(FILE) then return end
    local ok, err = pcall(function()
        for line in love.filesystem.lines(FILE) do
            local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
            if k and defaults[k] ~= nil then
                local kind = type(defaults[k])
                if kind == "number" then
                    local n = tonumber(v)
                    if n then Settings[k] = n end
                elseif kind == "boolean" then
                    Settings[k] = (v == "true")
                end
            end
        end
    end)
    if not ok then print("[settings] could not read " .. FILE .. ": " .. tostring(err)) end

    -- sanity-check whatever was in the file
    Settings.volume = math.max(0, math.min(1, Settings.volume))
    if Settings.drawCount ~= 3 then Settings.drawCount = 1 end
end

function Settings.save()
    local keys = {}
    for k in pairs(defaults) do keys[#keys + 1] = k end
    table.sort(keys)
    local lines = {}
    for _, k in ipairs(keys) do
        lines[#lines + 1] = k .. "=" .. tostring(Settings[k])
    end
    local ok, err = pcall(love.filesystem.write, FILE, table.concat(lines, "\n") .. "\n")
    if not ok then print("[settings] could not save " .. FILE .. ": " .. tostring(err)) end
end

-- A deal counts as "played" from its first move
function Settings.recordStart()
    Settings.played = Settings.played + 1
    Settings.save()
end

-- A started deal that is thrown away breaks the winning streak
function Settings.recordAbandon()
    if Settings.streak ~= 0 then
        Settings.streak = 0
        Settings.save()
    end
end

-- Returns { newBestTime = bool, newBestMoves = bool }
function Settings.recordWin(drawCount, seconds, moves)
    local tKey = "bestTime" .. drawCount
    local mKey = "bestMoves" .. drawCount
    local info = { newBestTime = false, newBestMoves = false }

    Settings.won = Settings.won + 1
    Settings.streak = Settings.streak + 1
    if Settings.streak > Settings.bestStreak then Settings.bestStreak = Settings.streak end

    seconds = math.floor(seconds)
    if Settings[tKey] == 0 or seconds < Settings[tKey] then
        Settings[tKey] = seconds
        info.newBestTime = true
    end
    if Settings[mKey] == 0 or moves < Settings[mKey] then
        Settings[mKey] = moves
        info.newBestMoves = true
    end

    Settings.save()
    return info
end

return Settings
