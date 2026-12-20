-- Spectate.lua - Watching someone else's game from a spectator seat.
--
-- A WatchView follows a LibChessMultiplayer watch and keeps its own framework
-- Board, which SpectatorWindow.lua shows. A watched game never reaches
-- ChessDB.games or the history.

local DeltaChess = LibStub("DeltaChess-1.0")
local Board = LibStub("DeltachessFramework-1.0").Board

local WatchView = {}
WatchView.__index = WatchView
DeltaChess.WatchView = WatchView

-- Seconds left for each color, from the library's { hostTime, opponentTime }
-- in minutes.
local function ColorSeconds(view, times)
    if not times then return nil end
    local host, guest = times.hostTime * 60, times.opponentTime * 60
    if view.host == "black" then return { white = guest, black = host } end
    return { white = host, black = guest }
end

local WIN_REASONS = {
    mate = "by checkmate",
    checkmate = "by checkmate",
    resign = "by resignation",
    flag = "on time",
}

local DRAW_REASONS = {
    remis = "by agreement",
    stalemate = "by stalemate",
    threefold_repetition = "by repetition",
    fivefold_repetition = "by repetition",
    fifty_move_rule = "by the fifty-move rule",
}

--- Follow a watch. Until the first snapshot the players, the host's color
-- and the clock come from what the library knows of the game.
function WatchView.New(watch)
    local view = setmetatable({
        watch = watch,
        white = watch.white,
        black = watch.black,
        host = watch.host,
        clock = watch.clock,
        board = Board.New(),
        ply = 0,
        flipped = false,
    }, WatchView)
    view.clocks = ColorSeconds(view, view.clock)
    view.clockAt = GetTime()
    watch:OnSnapshot(function(snapshot) view:ApplySnapshot(snapshot) end)
    watch:OnMove(function(move) view:ApplyMove(move) end)
    watch:OnPause(function(paused)
        view:SettleClock()
        view.paused = paused
        view:Changed()
    end)
    watch:OnOver(function(result, reason)
        view:SettleClock()
        view.result, view.reason = result, reason
        view:Changed()
    end)
    watch:OnEnd(function(_, message)
        view:SettleClock()
        view.ended = message
        view:Changed()
    end)
    return view
end

function WatchView:Changed()
    DeltaChess.SpectatorWindow:Refresh(self)
    if self.onChange then self.onChange() end
end

function WatchView:ApplySnapshot(snapshot)
    self.white, self.black = snapshot.white, snapshot.black
    self.host, self.clock = snapshot.host, snapshot.clock
    -- A snapshot after a gap replaces whatever was shown.
    self.board = Board.New()
    for _, move in ipairs(snapshot.moves) do
        self.board:MakeMoveUci(move.uci)
    end
    self.ply = #snapshot.moves
    local last = snapshot.moves[self.ply]
    self.clocks = ColorSeconds(self, last and last.times or self.clock)
    self.clockAt = GetTime()
    self.paused = snapshot.paused
    self.result, self.reason = snapshot.result, snapshot.reason
    self.synced = true
    self:Changed()
end

function WatchView:ApplyMove(move)
    if move.ply ~= self.ply + 1 or not self.board:MakeMoveUci(move.uci) then return end
    self.ply = move.ply
    self.clocks = ColorSeconds(self, move.times) or self.clocks
    self.clockAt = GetTime()
    self.synced = true
    self:Changed()
end

-- Keep the running clock's time so far; done before anything that can stop
-- or restart it.
function WatchView:SettleClock()
    if self:ClockRunning() then
        local turn = self:Turn()
        self.clocks[turn] = self:ClockSeconds(turn)
    end
    self.clockAt = GetTime()
end

--- Give up the spectator seat.
function WatchView:Leave()
    self:SettleClock()
    self.left = true
    self.watch:Leave()
    self:Changed()
end

function WatchView:Turn()
    return self.board:GetCurrentTurn()
end

--- The side to move's clock runs from the first move until the game stops.
function WatchView:ClockRunning()
    return self.clocks ~= nil and self.synced and self.ply >= 1
        and not self.paused and not self.result and not self.ended and not self.left
end

--- Seconds left on a side's clock, or nil in an untimed game.
function WatchView:ClockSeconds(color)
    if not self.clocks then return nil end
    local seconds = self.clocks[color]
    if color == self:Turn() and self:ClockRunning() then
        seconds = seconds - (GetTime() - self.clockAt)
    end
    return math.max(0, seconds)
end

function WatchView:PlayerName(color)
    return self[color]:DisplayName()
end

--- "Alice wins by checkmate." and the like, once the game is over.
function WatchView:ResultText()
    if self.reason == "abort" then return "The game was aborted." end
    local text, how
    if self.result == "1-0" then
        text, how = self:PlayerName("white") .. " wins", WIN_REASONS[self.reason]
    elseif self.result == "0-1" then
        text, how = self:PlayerName("black") .. " wins", WIN_REASONS[self.reason]
    else
        text, how = "Draw", DRAW_REASONS[self.reason]
    end
    return text .. (how and (" " .. how) or "") .. "."
end

--------------------------------------------------------------------------------
-- Watching a listed game
--------------------------------------------------------------------------------

-- One of this player's live games sits in a lobby, which holds the session's
-- one seat, so it cannot watch another game.
function DeltaChess:OwnGameHasLobby()
    local session = self.chess.session
    for _, game in pairs(self.netGames) do
        if not game.over and game.lobbyId and session:InLobby(game.lobbyId) then return true end
    end
    return false
end

--- Watch a game from chess:Games() in the spectator window. A session sits
-- in one lobby, so this stops watching any other game.
function DeltaChess:WatchGame(lobby, flipped)
    local view = self.watchView
    if view and view.lobbyId == lobby:Id() and not view.ended then
        self.SpectatorWindow:Open(view)
        return view
    end
    self:LeaveWatch()
    local watch, code, message = self.chess:Watch(lobby)
    if not watch then
        if code == "busy" and self:OwnGameHasLobby() then
            message = "You can watch other games once your own game with spectators ends."
        end
        self:Print("|cFFFF0000" .. message .. "|r")
        return nil, code
    end
    view = WatchView.New(watch)
    view.lobbyId = lobby:Id()
    view.flipped = flipped and true or false
    self.watchView = view
    -- Kept outside ChessDB.games, to watch again after a reload.
    self.db.watching = { lobbyId = view.lobbyId, flipped = view.flipped }
    self.SpectatorWindow:Open(view)
    return view
end

--- Stop watching and close the window.
function DeltaChess:LeaveWatch()
    local view = self.watchView
    if not view then return end
    self.watchView = nil
    self.db.watching = nil
    view:Leave()
    self.SpectatorWindow:Close(view)
end

--- After a reload. The library does not save watches, but LibMultiplayer keeps
-- the spectator seat, so watch the same game again. A seat whose game is gone
-- is given up, since it would block watching anything else.
function DeltaChess:RestoreWatch()
    local saved = self.db.watching
    self.db.watching = nil
    local session = self.chess.session
    if not saved or not session:InLobby(saved.lobbyId) then return end
    local lobby = session:GetLobby(saved.lobbyId)
    if lobby and self:WatchGame(lobby, saved.flipped) then return end
    if lobby and lobby:IsSpectator() then session:Leave() end
end
