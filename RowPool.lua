-- RowPool.lua - Reuse list rows instead of making new ones on every refresh.
-- WoW never frees a frame, so a list that drops its rows and creates new ones
-- on each redraw keeps growing for the whole session.
--
--   local pool = DeltaChess.RowPool.New(function() return CreateFrame(...) end)
--   pool:ReleaseAll()           -- start of a redraw: hide every row
--   local row = pool:Acquire()  -- per item: the next row, shown, anchors cleared

local DeltaChess = LibStub("DeltaChess-1.0")

local RowPool = {}
RowPool.__index = RowPool
DeltaChess.RowPool = RowPool

function RowPool.New(create)
    return setmetatable({ create = create, rows = {}, used = 0 }, RowPool)
end

function RowPool:ReleaseAll()
    for _, row in ipairs(self.rows) do
        row:Hide()
    end
    self.used = 0
end

function RowPool:Acquire()
    self.used = self.used + 1
    local row = self.rows[self.used]
    if not row then
        row = self.create()
        self.rows[self.used] = row
    end
    row:ClearAllPoints()
    row:Show()
    return row
end
