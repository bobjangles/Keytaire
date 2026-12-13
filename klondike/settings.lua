-- Saved settings, kept in a tiny "key=value" text file in the game's save folder
-- (the folder name comes from t.identity in conf.lua).
local Settings = {
    volume = 0.4,          -- 0..1
    showCounter = true,    -- show the time / moves counter
    showHints = true,      -- show the key-hints panel on the right (menu or F1 toggles it)
    brightness = 1.0,      -- BRIGHT_MIN..BRIGHT_MAX, 1.0 = unchanged
}

Settings.BRIGHT_MIN = 0.5
Settings.BRIGHT_MAX = 1.5

local FILE = "settings.txt"

function Settings.load()
    if not love.filesystem.getInfo(FILE) then return end
    local ok, err = pcall(function()
        for line in love.filesystem.lines(FILE) do
            local k, v = line:match("^%s*([%w_]+)%s*=%s*(.-)%s*$")
            if k == "volume" then
                local n = tonumber(v)
                if n then Settings.volume = math.max(0, math.min(1, n)) end
            elseif k == "showCounter" then
                Settings.showCounter = (v ~= "false")
            elseif k == "showHints" then
                Settings.showHints = (v ~= "false")
            elseif k == "brightness" then
                local n = tonumber(v)
                if n then
                    Settings.brightness = math.max(Settings.BRIGHT_MIN, math.min(Settings.BRIGHT_MAX, n))
                end
            end
        end
    end)
    if not ok then print("[settings] could not read " .. FILE .. ": " .. tostring(err)) end
end

function Settings.save()
    local data = ("volume=%s\nshowCounter=%s\nshowHints=%s\nbrightness=%s\n"):format(
        tostring(Settings.volume), tostring(Settings.showCounter),
        tostring(Settings.showHints), tostring(Settings.brightness))
    local ok, err = pcall(love.filesystem.write, FILE, data)
    if not ok then print("[settings] could not save " .. FILE .. ": " .. tostring(err)) end
end

return Settings
