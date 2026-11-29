local Card = require "card"
local M = {}

-- seed once at module load (avoid reseeding on every shuffle)
math.randomseed(os.time())
math.random() -- warmup

function M.newDeck()
    local deck = {}
    for s=1,4 do
        for r=1,13 do
            table.insert(deck, Card.new(r,s))
        end
    end
    return deck
end

-- Small deterministic generator (Park-Miller "minimal standard").
-- The same seed always gives the same deal, which is what makes "Deal #123456"
-- and "Restart this deal" possible. All intermediate values stay far below 2^53,
-- so the result is identical on LuaJIT and plain Lua.
function M.newRng(seed)
    local state = math.floor(seed) % 2147483647
    if state == 0 then state = 1 end
    return function(n)
        state = (state * 16807) % 2147483647
        return (state % n) + 1
    end
end

-- A short, human-friendly deal number (1..999999)
function M.randomSeed()
    return math.random(1, 999999)
end

-- rng is optional: pass M.newRng(seed) for a repeatable shuffle
function M.shuffle(deck, rng)
    rng = rng or math.random
    for i = #deck, 2, -1 do
        local j = rng(i)
        deck[i], deck[j] = deck[j], deck[i]
    end
end

function M.draw(deck)
    return table.remove(deck)
end

return M
