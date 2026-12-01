-- audio_manager.lua
local AudioManager = {}

local POOL_SIZE = 4      -- copies of each sound, so quick repeats overlap instead of cutting off
local pools = {}
local volume = 0.4       -- master volume, 0..1 (main.lua loads the saved value at start-up)

function AudioManager.init()
    -- Map logical action keys to your physical audio assets
    -- (You can change or add filenames here yourself whenever you want)
    local soundFiles = {
        place1 = "Audio/card-place-3.wav",
        place2 = "Audio/card-place-2.wav",
        slide1 = "Audio/card-slide-1.wav",
        slide8 = "Audio/card-slide-4.wav",
        shove  = "Audio/card-shove-3.wav",
        pack_open = "Audio/cards-pack-open-1.wav"
    }

    for key, path in pairs(soundFiles) do
        if love.filesystem.getInfo(path) then
            local base = love.audio.newSource(path, "static")
            local pool = { base }
            for i = 2, POOL_SIZE do pool[i] = base:clone() end
            pool.next = 1
            pools[key] = pool
        else
            print(("[AudioManager] Warning: Could not find sound file at '%s'"):format(path))
        end
    end

    love.audio.setVolume(volume)
end

function AudioManager.play(name, customPitch)
    local pool = pools[name]
    if not pool or volume <= 0 then return end

    -- take the next copy in the pool, so rapid inputs can overlap
    local source = pool[pool.next]
    pool.next = pool.next % #pool + 1

    -- TRICK FOR JUICY FEEL: subtle pitch variation (0.95 - 1.05) unless a pitch is given
    source:stop()
    source:setPitch(customPitch or (love.math.random(95, 105) / 100))
    source:play()
end

-- Master volume: applies to every sound at once
function AudioManager.setVolume(v)
    volume = math.max(0, math.min(1, v))
    love.audio.setVolume(volume)
end

function AudioManager.getVolume()
    return volume
end

return AudioManager
