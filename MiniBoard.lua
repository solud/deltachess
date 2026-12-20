-- MiniBoard.lua - A small read-only board, white at the bottom, for the
-- proctor grid. A full board (UI:CreateBoardSquares) is 64 square frames; a
-- mini board is one frame with a light background, the 32 dark squares, two
-- last-move marks and a texture for each piece shown, made once and reused.

local DeltaChess = LibStub("DeltaChess-1.0")
local Board = LibStub("DeltachessFramework-1.0").Board

local MiniBoard = {}
MiniBoard.__index = MiniBoard
DeltaChess.MiniBoard = MiniBoard

-- The main board's colors (UI:RenderPieces)
local LIGHT = { 0.9, 0.9, 0.8, 1 }
local DARK = { 0.6, 0.4, 0.2, 1 }
local LIGHT_LAST_MOVE = { 0.96, 0.94, 0.72, 1 }
local DARK_LAST_MOVE = { 0.72, 0.6, 0.28, 1 }
local PIECE_INSET = 0.04  -- of a square, as the main board's 2 px of 50

local function IsLight(row, col)
    return (row + col) % 2 == 1
end

function MiniBoard.New(parent, squareSize)
    local frame = CreateFrame("Frame", nil, parent)
    frame:SetSize(squareSize * 8, squareSize * 8)
    local self = setmetatable({ frame = frame, size = squareSize }, MiniBoard)
    local background = frame:CreateTexture(nil, "BACKGROUND", nil, 0)
    background:SetAllPoints()
    background:SetColorTexture(unpack(LIGHT))
    for row = 1, 8 do
        for col = 1, 8 do
            if not IsLight(row, col) then
                local square = frame:CreateTexture(nil, "BACKGROUND", nil, 1)
                square:SetColorTexture(unpack(DARK))
                self:Place(square, row, col, 0)
            end
        end
    end
    self.lastMoveMarks = { frame:CreateTexture(nil, "BORDER"), frame:CreateTexture(nil, "BORDER") }
    self.pieces = DeltaChess.RowPool.New(function() return frame:CreateTexture(nil, "ARTWORK") end)
    return self
end

-- Put a texture over a square, inset by a fraction of the square.
function MiniBoard:Place(texture, row, col, inset)
    local gap = self.size * inset
    texture:ClearAllPoints()
    texture:SetPoint("TOPLEFT", self.frame, "TOPLEFT", (col - 1) * self.size + gap, -(8 - row) * self.size - gap)
    texture:SetSize(self.size - 2 * gap, self.size - 2 * gap)
end

--- Show a framework Board's position and its last move.
function MiniBoard:SetPosition(board)
    local move = board:GetLastMove()
    local squares = move and { move:GetFromSquare(), move:GetToSquare() } or {}
    for i, mark in ipairs(self.lastMoveMarks) do
        mark:SetShown(squares[i] ~= nil)
        if squares[i] then
            local row, col = Board.FromSquare(squares[i])
            mark:SetColorTexture(unpack(IsLight(row, col) and LIGHT_LAST_MOVE or DARK_LAST_MOVE))
            self:Place(mark, row, col, 0)
        end
    end
    self.pieces:ReleaseAll()
    for row = 1, 8 do
        for col = 1, 8 do
            local piece = board:GetPiece(row, col)
            if piece then
                local texture = self.pieces:Acquire()
                texture:SetTexture(DeltaChess.UI:GetPieceTexture(piece))
                self:Place(texture, row, col, PIECE_INSET)
            end
        end
    end
end
