-- SpectatorWindow.lua - The window that shows a watched game (ChessSpectatorFrame
-- in Frames/Windows.xml). It is not ChessBoardFrame and never becomes
-- UI.activeFrame: those belong to the games this player plays. It shows one
-- WatchView (Spectate.lua) at a time.

local DeltaChess = LibStub("DeltaChess-1.0")

local SpectatorWindow = {}
DeltaChess.SpectatorWindow = SpectatorWindow

-- The game window's layout (UI.lua)
local BOARD_HISTORY_HEIGHT = 45 + 50 * 8 + 20 + 45 - 70
local RIGHT_PANEL_WIDTH = 220

local function RenderClock(bar, view, color)
    local seconds = view:ClockSeconds(color)
    bar.timeDisplay:SetShown(seconds ~= nil)
    if seconds then
        local running = view:ClockRunning() and view:Turn() == color
        bar.timeDisplay:SetText((running and "|cFFFFFF00" or "|cFFFFFFFF") .. DeltaChess.UI:FormatTime(seconds) .. "|r")
    end
end

local function RenderClocks(frame)
    RenderClock(frame.topBar, frame.view, frame.topColor)
    RenderClock(frame.bottomBar, frame.view, frame.bottomColor)
end

-- The running clock is redrawn once a second while the window shows.
local function UpdateTicker(frame)
    local running = frame.view and frame.view:ClockRunning() and frame:IsShown()
    if running and not frame.clockTicker then
        frame.clockTicker = C_Timer.NewTicker(1, function() RenderClocks(frame) end)
    elseif not running and frame.clockTicker then
        frame.clockTicker:Cancel()
        frame.clockTicker = nil
    end
end

local function Wire(frame)
    DeltaChess:MakeDraggable(frame)
    frame.flipBoard = false
    DeltaChess.UI:RecreateBoardSquares(frame, false)
    frame.historyInfo = DeltaChess.UI:BindMoveHistory(frame.rightPanel.history, RIGHT_PANEL_WIDTH, BOARD_HISTORY_HEIGHT)
    frame.topBar.bg:SetColorTexture(0.15, 0.15, 0.15, 0.8)
    frame.bottomBar.bg:SetColorTexture(0.15, 0.15, 0.15, 0.8)
    frame.banner.bg:SetColorTexture(0, 0, 0, 0.75)
    frame.banner:SetFrameLevel(frame.boardContainer:GetFrameLevel() + 5)  -- over the squares

    -- A board of the proctor grid only closes; the grid keeps following it.
    local function leave()
        if frame.view == DeltaChess.watchView then DeltaChess:LeaveWatch() else frame:Hide() end
    end
    frame.rightPanel.leaveButton:SetScript("OnClick", leave)
    frame.CloseButton:SetScript("OnClick", leave)
    frame.flipButton:SetScript("OnClick", function()
        local view = frame.view
        view.flipped = not view.flipped
        if view == DeltaChess.watchView then DeltaChess.db.watching.flipped = view.flipped end
        SpectatorWindow:Render()
    end)
    frame:HookScript("OnShow", UpdateTicker)
    frame:HookScript("OnHide", UpdateTicker)
    frame.wired = true
end

--- Show a watched game in the window, in place of any other.
function SpectatorWindow:Open(view)
    local frame = ChessSpectatorFrame
    if not frame.wired then Wire(frame) end
    frame.view = view
    self:Render()
    frame:Show()
end

function SpectatorWindow:Close(view)
    local frame = ChessSpectatorFrame
    if frame.view ~= view then return end
    frame.view = nil
    frame:Hide()
end

--- Redraw after a change to a view, if the window shows it.
function SpectatorWindow:Refresh(view)
    if ChessSpectatorFrame.view == view then self:Render() end
end

-- Name and captured pieces of the side shown in a bar.
local function RenderBar(bar, view, color)
    local board = view.board
    local captured = color == "white" and board:GetCapturedPiecesWhite() or board:GetCapturedPiecesBlack()
    local advantage = board:CalculateMaterialAdvantage(color)
    bar.nameText:SetText(view:PlayerName(color))
    DeltaChess.UI:UpdateCapturedPieces(bar.capturedContainer, captured, color == "white" and "black" or "white",
        advantage > 0 and advantage or nil)
end

--- Draw the window from its WatchView.
function SpectatorWindow:Render()
    local frame = ChessSpectatorFrame
    local view = frame.view
    local players = view:PlayerName("white") .. " vs " .. view:PlayerName("black")
    frame.TitleText:SetText(view.boardNumber and string.format("Board %d: %s", view.boardNumber, players)
        or ("Watching: " .. players))

    if frame.flipBoard ~= view.flipped then
        frame.flipBoard = view.flipped
        DeltaChess.UI:RecreateBoardSquares(frame, false)
    end
    DeltaChess.UI:RenderPieces(frame.squares, view.board, view.board:GetLastMove())
    -- Each bar shows the side at its edge of the board.
    frame.topColor = view.flipped and "white" or "black"
    frame.bottomColor = view.flipped and "black" or "white"
    RenderBar(frame.topBar, view, frame.topColor)
    RenderBar(frame.bottomBar, view, frame.bottomColor)
    RenderClocks(frame)

    local history = frame.historyInfo
    history.historyText:SetText(DeltaChess.UI:FormatMoveHistoryText(view.board:GetMoveHistory()))
    history.scrollChild:SetHeight(math.max(100, history.historyText:GetStringHeight()))
    if frame.shownPly ~= view.ply then
        frame.shownPly = view.ply
        -- After the layout, so the scroll range includes the new move.
        C_Timer.After(0, function()
            history.scrollFrame:SetVerticalScroll(history.scrollFrame:GetVerticalScrollRange())
        end)
    end

    local status, banner
    if view.result then
        status, banner = view.result, "Game over. " .. view:ResultText()
    elseif view.ended then
        status, banner = "Spectating ended", "Spectating ended. " .. view.ended
    elseif not view.synced then
        status = "Joining the game..."
    elseif view.paused then
        status = "Game paused"
    else
        status = string.format("%s to move, move %d", view:Turn() == "black" and "Black" or "White",
            math.floor(view.ply / 2) + 1)
    end
    frame.rightPanel.statusLabel:SetText(status)
    frame.banner.text:SetText(banner or "")
    frame.banner:SetShown(banner ~= nil)
    frame.rightPanel.leaveButton:SetText((view.ended or view.left) and "Close" or "Leave")
    UpdateTicker(frame)
end
