-- Undo/redo history.
--
-- Stores whatever snapshots it is given (see Game:snapshot) without copying them.
-- Snapshots are plain tables of card ids that are never modified afterwards, so
-- there is no deep copy, and the card objects keep their on-screen positions
-- (no "teleporting" cards after an undo).
local Undo = {}
Undo.__index = Undo

function Undo.new(limit)
    return setmetatable({ undoStack = {}, redoStack = {}, limit = limit or 200 }, Undo)
end

-- Call with a snapshot of the state *before* a successful move.
function Undo:push(snapshot)
    table.insert(self.undoStack, snapshot)
    self.redoStack = {}
    if self.limit and #self.undoStack > self.limit then
        table.remove(self.undoStack, 1)
    end
end

-- Returns the snapshot to restore, or nil. `current` is the state being left.
function Undo:undo(current)
    local prev = table.remove(self.undoStack)
    if not prev then return nil end
    table.insert(self.redoStack, current)
    return prev
end

function Undo:redo(current)
    local nextState = table.remove(self.redoStack)
    if not nextState then return nil end
    table.insert(self.undoStack, current)
    return nextState
end

function Undo:canUndo() return #self.undoStack > 0 end
function Undo:canRedo() return #self.redoStack > 0 end

function Undo:clear()
    self.undoStack = {}
    self.redoStack = {}
end

return Undo
