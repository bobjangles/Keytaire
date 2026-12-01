-- Two saved settings, kept in a tiny "key=value" text file in the game's save folder
-- (the folder name comes from t.identity in conf.lua).
local Settings = {
    volume = 0.4,          -- 0..1
    showCounter = true,    -- show the time / moves counter
}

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
            end
        end
    end)
    if not ok then print("[settings] could not read " .. FILE .. ": " .. tostring(err)) end
end

function Settings.save()
    local data = ("volume=%s\nshowCounter=%s\n"):format(tostring(Settings.volume), tostring(Settings.showCounter))
    local ok, err = pcall(love.filesystem.write, FILE, data)
    if not ok then print("[settings] could not save " .. FILE .. ": " .. tostring(err)) end
end

return Settings
