-- Tournament.lua - Tournaments. LibChessMultiplayer runs the event through one
-- lobby: registration, pairings, results, standings and the organizer's
-- commands. This is the addon's side of it: joining or creating one, following
-- its events, what the tournament window shows, its games, the organizer's
-- alerts and the summary at the end. The windows are TournamentWindow.lua and
-- ProctorGrid.lua.

local DeltaChess = LibStub("DeltaChess-1.0")

local function Red(text)
    return "|cFFFF0000" .. text .. "|r"
end

local FORMAT_NAMES = { swiss = "Swiss", arena = "Arena" }
local RESULT_TEXT = { ["1-0"] = "1-0", ["0-1"] = "0-1", ["1/2-1/2"] = "½-½" }
local FLAG = { CORRECTED = 4, FORFEIT = 8, ADJUDICATED = 16, SINGLE = 32 }
local FLAME = "|TInterface\\Icons\\Spell_Fire_Flamebolt:12:12|t "
local LAST_MINUTE = 60  -- Arena: no new games start in the final minute

local function HasFlag(flags, flag)
    return math.floor((flags or 0) / flag) % 2 == 1
end

-- Points and tiebreaks: whole numbers as they are, others to two places.
local function Number(value)
    if value == math.floor(value) then return tostring(value) end
    return (string.format("%.2f", value):gsub("0+$", ""):gsub("%.$", ""))
end

local function PointsText(points)
    return points == 1 and "1 point" or (Number(points) .. " points")
end

-- A tournament clock { hostTime, hostInc } as "5+3".
local function ClockText(clock)
    if not clock then return "Untimed" end
    return string.format("%g+%d", clock.hostTime, clock.hostInc)
end

local function Contains(list, value)
    for _, item in ipairs(list) do
        if item == value then return true end
    end
    return false
end

--- Seconds as "4:05", or "1:02:03" from an hour up.
function DeltaChess:FormatCountdown(seconds)
    seconds = math.max(0, math.floor(seconds + 0.5))
    local h, m, s = math.floor(seconds / 3600), math.floor(seconds / 60) % 60, seconds % 60
    if h > 0 then return string.format("%d:%02d:%02d", h, m, s) end
    return string.format("%d:%02d", m, s)
end

--- Display name of an entry number.
function DeltaChess:TournamentPlayerName(tour, n)
    local player = tour:PlayerObject(n)
    return player and player:DisplayName() or ("#" .. n)
end

--------------------------------------------------------------------------------
-- Joining
--------------------------------------------------------------------------------

local REFUSALS = {
    unsupported = "This copy of DeltaChess cannot run tournaments. It needs LibChessTournament and a newer LibMultiplayer.",
    busy = "Leave your lobby or tournament first.",
    ["no-route"] = "That tournament is no longer listed.",
    password = "The tournament password was not accepted.",
    full = "The tournament is full. You can still watch it.",
    closed = "Registration is closed. You can still watch the tournament.",
    spectators = "The tournament has no watcher seats left.",
    timeout = "The organizer did not answer.",
}

local function RefusalText(code, message)
    if code == "busy" and DeltaChess:OwnGameHasLobby() then
        return "You can join a tournament once your own game with spectators ends."
    end
    return REFUSALS[code] or message or "Could not join the tournament."
end

--- Join a listed tournament as a player, or as a watcher. A locked one asks
-- for its password first.
function DeltaChess:JoinTournamentLobby(lobby, watch, password)
    local current = self.chess:Tournament()
    if current and current:LobbyId() == lobby:Id() then
        self:ShowTournament()
        return
    end
    if lobby:HasPassword() and not password then
        StaticPopup_Show("CHESS_TOURNAMENT_PASSWORD", lobby:Title(), nil, { lobby = lobby, watch = watch })
        return
    end
    -- A session sits in one lobby: watching a game gives way to the event.
    self:LeaveWatch()
    local tour, code, message = self.chess:JoinTournament(lobby, { watch = watch, password = password })
    if not tour then
        self:Print(Red(RefusalText(code, message)))
        return
    end
    self:FollowTournament(tour)
    self:Print(watch and ("Watching " .. lobby:Title() .. ".") or ("Joining " .. lobby:Title() .. "..."))
    self:ShowTournament()
end

--------------------------------------------------------------------------------
-- Following a tournament
--------------------------------------------------------------------------------

-- What the addon keeps in ChessDB beside the library's own state: which
-- windows were open, and the organizer's alerts.
function DeltaChess:TournamentMemory()
    local id = self.tournament:Id()
    if not self.db.tournament or self.db.tournament.id ~= id then
        self.db.tournament = { id = id }
    end
    return self.db.tournament
end

-- The library's events, by name. Each handler runs with the addon as self.
local EVENTS = {}

EVENTS.joined = function(self, tour, ok, reason)
    if ok then return end
    self:Print(Red(RefusalText(reason)))
    self:ForgetTournament()
end

EVENTS.refused = function(self, tour, why)
    self:Print(Red(RefusalText(why)))
    -- Not registered: give the seat back, so it does not block the lobby.
    tour:Leave()
    self:ForgetTournament()
end

EVENTS.seat = function(self)
    self:Print("Lost the tournament seat. Sitting down again...")
end

EVENTS.paused = function(self, tour, on)
    self.poolSince = nil
    self:Print(on and "You are paused. You keep your points and will not be paired until you resume."
        or "You are back in the pool.")
end

EVENTS.closed = function(self, tour)
    if tour:Phase() ~= "done" then self:Print("The tournament was closed.") end
    self:ForgetTournament(true)
end

local EVENT_NAMES = {
    "joined", "refused", "roster", "status", "pairing", "game", "result", "standings",
    "berserk", "paused", "seat", "closed", "end", "mismatch", "noshow",
}

--- Follow a tournament's events: after creating or joining one, and after a
-- reload for the one the library brought back.
function DeltaChess:FollowTournament(tour)
    if self.tournament == tour and self.tourRemovers then return end
    self:ForgetTournament()
    self.tournament = tour
    self.tourRemovers = {}
    for _, name in ipairs(EVENT_NAMES) do
        table.insert(self.tourRemovers, tour:On(name, function(...)
            if EVENTS[name] then EVENTS[name](self, tour, ...) end
            -- The session is saved every two seconds and at logout, not on
            -- each of the many events at the end of a round.
            self:RefreshTournamentViews()
        end))
    end
    self:TournamentMemory()
end

--- Stop following the tournament: it was left, refused or closed. keepShown
-- leaves its last state in the window until the window is closed.
function DeltaChess:ForgetTournament(keepShown)
    for _, remove in ipairs(self.tourRemovers or {}) do remove() end
    self.tourRemovers = nil
    if self.tournament and not keepShown then
        self.db.tournament = nil
        self.tournament = nil
    end
    self:RefreshTournamentViews()
end

--- Leave the tournament. A player in a running event is withdrawn; the
-- organizer's lobby closes, which ends the event for everyone.
function DeltaChess:LeaveTournament()
    local tour = self.chess:Tournament()
    if tour then
        tour:Leave()
        self:Print("You left the tournament.")
    end
    self:ForgetTournament()
    self:SaveChessSession()
end

function DeltaChess:RefreshTournamentViews()
    self:RefreshTournamentList()
    self.TournamentWindow:Refresh()
    self.ProctorGrid:Refresh()
end

function DeltaChess:ShowTournament()
    if self.tournament then self.TournamentWindow:Open() end
end

--------------------------------------------------------------------------------
-- Creating a tournament
--------------------------------------------------------------------------------

-- What the create panel starts with the first time. Clocks are
-- minutes+seconds, durations minutes.
local FORM_DEFAULTS = {
    format = "swiss", clock = "5+3", rounds = 5, byHand = false, roundDelay = 60, late = true, noShow = 120,
    duration = 45, berserk = true, capacity = 32, spectators = 10,
}
--- A form for the create panel: the choices used last time, else the defaults.
function DeltaChess:NewTournamentForm()
    local last = self.db.settings.tournamentForm or {}
    local form = { title = "", password = "" }
    for key, value in pairs(FORM_DEFAULTS) do
        if last[key] ~= nil then form[key] = last[key] else form[key] = value end
    end
    return form
end

local function Trimmed(text)
    text = text:gsub("^%s+", ""):gsub("%s+$", "")
    return text ~= "" and text or nil
end

--- List a tournament from the create panel's form, with this client as its
-- organizer. Returns the tournament, or nil.
function DeltaChess:CreateTournamentFromForm(form)
    local opts = {
        format = form.format,
        title = Trimmed(form.title),
        clock = form.clock,
        capacity = form.capacity,
        spectators = form.spectators,
        password = Trimmed(form.password),
    }
    if form.format == "swiss" then
        opts.rounds = form.rounds
        opts.roundDelay = not form.byHand and form.roundDelay or nil
        opts.late = form.late
        opts.noShow = form.noShow
    else
        opts.duration = form.duration
        opts.berserk = form.berserk
    end
    self:LeaveWatch()
    local tour, code, message = self.chess:CreateTournament(opts)
    if not tour then
        self:Print(Red(RefusalText(code, message)))
        return nil
    end
    local keep = {}
    for key in pairs(FORM_DEFAULTS) do keep[key] = form[key] end
    self.db.settings.tournamentForm = keep
    self:FollowTournament(tour)
    self:Print("Your tournament is listed. Players can join it from the Tournaments list.")
    self:SaveChessSession()
    self:ShowTournament()
    return tour
end

--------------------------------------------------------------------------------
-- The tournament window's buttons
--------------------------------------------------------------------------------

local NOT_STARTED = {
    players = "At least two players must be registered.",
    round = "The current round is not over yet.",
    boards = "Too many boards for one lobby.",
    done = "That was the last round.",
}

--- The window's buttons for this client: { key, label, enabled }, in order.
function DeltaChess:TournamentButtons(tour)
    local list = {}
    local function add(key, label, enabled)
        list[#list + 1] = { key = key, label = label, enabled = enabled ~= false }
    end
    local phase = tour:Phase()
    if tour ~= self.chess:Tournament() then
        add("dismiss", "Close")
    elseif tour:IsOrganizer() then
        if phase ~= "done" then
            if tour:Registration() then add("close", "Close registration") else add("open", "Open registration") end
        end
        if phase == "waiting" then
            add("start", "Start", tour:Active() >= 2)
        elseif phase == "between" then
            add("round", "Start round " .. (tour:Round() + 1))
        end
        if phase ~= "waiting" then add("grid", "Proctor grid") end
        if phase ~= "done" then add("end", "End tournament") end
        add("leave", phase == "done" and "Close lobby" or "Cancel tournament")
    else
        local me = tour:Me() and self:TournamentEntry(tour, tour:Me())
        if me and not me.withdrawn and phase ~= "done" then
            if tour:Format() == "arena" and phase ~= "ending" then
                if me.paused then add("resume", "Resume") else add("pause", "Pause") end
            end
            add("withdraw", "Withdraw")
        end
        add("leave", "Leave")
    end
    return list
end

--- A button of the tournament window was pressed.
function DeltaChess:TournamentButton(key)
    local tour = self.chess:Tournament()
    if key == "dismiss" then
        self.tournament = nil
        self.TournamentWindow:Close()
    elseif key == "open" then
        tour:Open()
    elseif key == "close" then
        tour:Close()
    elseif key == "start" or key == "round" then
        local ok, why
        if key == "start" then ok, why = tour:Start() else ok, why = tour:StartRound() end
        if not ok then self:Print(Red(NOT_STARTED[why] or "That did not work.")) end
    elseif key == "end" then
        StaticPopup_Show("CHESS_TOURNAMENT_END")
    elseif key == "grid" then
        self:ShowProctorGrid()
    elseif key == "pause" or key == "resume" then
        if key == "pause" then tour:Pause() else tour:Resume() end
        self:Print(key == "pause" and "Pausing..." or "Resuming...")
    elseif key == "withdraw" then
        tour:Withdraw()
        self:Print("Withdrawing from the tournament. Your results so far still count.")
    elseif key == "leave" then
        if tour:Phase() == "done" or tour:Role() == "watcher" then
            self:LeaveTournament()
        else
            StaticPopup_Show("CHESS_TOURNAMENT_LEAVE", tour:IsOrganizer()
                and "Closing the lobby ends the tournament for everyone."
                or "Leaving withdraws you from the tournament.")
        end
    end
    self:SaveChessSession()
    self:RefreshTournamentViews()
end

--------------------------------------------------------------------------------
-- What the tournament window shows
--------------------------------------------------------------------------------

--- The entry of a player: { n, key, rating, withdrawn, paused, ... }.
function DeltaChess:TournamentEntry(tour, n)
    for _, entry in ipairs(tour:Players()) do
        if entry.n == n then return entry end
    end
end

--- "1-0", "½-½ ruled", "playing", "not started" or "called off" for a game.
function DeltaChess:TournamentResultText(rec)
    if rec.result then
        local text = RESULT_TEXT[rec.result]
        -- The latest word on it: a correction, else a forfeit or a ruling.
        if HasFlag(rec.flags, FLAG.CORRECTED) then
            text = text .. " corrected"
        elseif HasFlag(rec.flags, FLAG.FORFEIT) then
            text = text .. " forfeit"
        elseif HasFlag(rec.flags, FLAG.ADJUDICATED) then
            text = text .. " ruled"
        end
        return text
    end
    if rec.void then return "called off" end
    if rec.started then return rec.paused and "paused" or "playing" end
    return "not started"
end

--- "Round 2, board 3" in Swiss, "Board 3" in Arena.
function DeltaChess:TournamentBoardName(tour, rec)
    if rec.r then return string.format("Round %d, board %d", rec.r, rec.b) end
    return "Board " .. rec.b
end

--- The number of Swiss rounds. A player's copy learns it from a state, which
-- can come a while after the start, so until then it is read from the lobby
-- info the organizer updates at the start.
function DeltaChess:TournamentRounds(tour)
    if tour:Rounds() > 0 then return tour:Rounds() end
    local lobby = tour:Lobby()
    return lobby and tonumber(lobby:Info().tour.rounds) or 0
end

-- The game this client plays right now.
local function MyPairing(tour)
    local me = tour:Me()
    for _, rec in ipairs(tour:Pairings()) do
        if (rec.white == me or rec.black == me) and not rec.result and not rec.void then return rec end
    end
end

-- The line under the header: the phase, with any countdown. Sets
-- view.ticking when it shows a countdown.
local function StatusLine(self, tour, view)
    local phase = tour:Phase()
    local organizer = tour:IsOrganizer()
    if view.gone and phase ~= "done" then return "The tournament was closed." end
    if phase == "waiting" then
        if organizer then
            return tour:Registration() and "Registration is open. Start when everyone is in."
                or "Registration is closed. Open it again or start the tournament."
        end
        return (tour:Registration() and "Registration is open." or "Registration is closed.")
            .. " Waiting for the organizer to start."
    elseif phase == "round" then
        return string.format("Round %d of %d is being played.", tour:Round(), self:TournamentRounds(tour))
    elseif phase == "between" then
        local nextRound = tour:Round() + 1
        -- Only the organizer knows when the next round starts by itself.
        if organizer and tour.nextRoundAt then
            view.ticking = true
            return string.format("Round %d starts in %s.", nextRound, self:FormatCountdown(tour.nextRoundAt - GetTime()))
        elseif organizer then
            return string.format("Start round %d when you are ready.", nextRound)
        end
        return string.format("Round %d of %d is over. Waiting for round %d.", tour:Round(),
            self:TournamentRounds(tour), nextRound)
    elseif phase == "running" then
        view.ticking = true
        return "Ends in " .. self:FormatCountdown(tour:TimeLeft()) .. "."
    elseif phase == "ending" then
        return "Time is up. Waiting for the last games to finish."
    end
    local top = tour:Standings()[1]
    if top then
        return string.format("Finished. %s wins with %s.", self:TournamentPlayerName(tour, top.n), PointsText(top.points))
    end
    return "Finished."
end

-- The line about this player's own game, bye, pause or wait in the pool.
local function MyLine(self, tour, view)
    local phase = tour:Phase()
    local me = tour:Me() and self:TournamentEntry(tour, tour:Me())
    local rec = me and MyPairing(tour)
    local line
    if not me or phase == "done" or view.gone then
        line = nil
    elseif me.withdrawn then
        line = "You have withdrawn."
    elseif rec then
        local white = rec.white == me.n
        line = string.format("You play %s against %s on board %d.", white and "White" or "Black",
            self:TournamentPlayerName(tour, white and rec.black or rec.white), rec.b)
    elseif tour:Format() == "swiss" then
        if phase == "round" then
            line = Contains(tour:Byes(tour:Round()), me.n) and "You have a bye this round." or "Your game this round is over."
        end
    elseif phase == "ending" then
        line = "Time is up. No new games start."
    elseif phase == "running" and me.paused then
        line = "You are paused and will not be paired. Press Resume to play again."
    elseif phase == "running" and tour:TimeLeft() <= LAST_MINUTE then
        line = "No new games start in the final minute."
    elseif phase == "running" then
        -- In the pool, which is the organizer's: the wait is counted from when
        -- this client saw the player free.
        self.poolSince = self.poolSince or GetTime()
        view.ticking = true
        return "Waiting for opponent... " .. self:FormatCountdown(GetTime() - self.poolSince)
    end
    self.poolSince = nil
    return line
end

-- Tiebreaks as a short line: Swiss Buchholz cut-1, Sonneborn-Berger and
-- wins; Arena performance (with ratings), wins and games.
local function TiebreakText(fmt, row)
    if fmt == "arena" then
        local text = string.format("W %s  G %s", Number(row.wins or 0), Number(row.games or 0))
        return row.performance and ("Perf " .. Number(row.performance) .. "  " .. text) or text
    end
    return string.format("Bh %s  SB %s  W %s", Number(row.buchholz or 0), Number(row.sonnebornBerger or 0),
        Number(row.wins or 0))
end

--- Everything the tournament window shows. Rows are { cols, mine, dim } with
-- the player's n or the game's p.
function DeltaChess:TournamentView(tour)
    local fmt = tour:Format()
    local me = tour:Me()
    local view = {
        title = tour.title or (FORMAT_NAMES[fmt] .. " tournament"),
        format = fmt,
        phase = tour:Phase(),
        organizer = tour:IsOrganizer(),
        gone = tour ~= self.chess:Tournament(),
        roster = {},
        pairings = {},
        standings = {},
    }

    local entries, byN = tour:Players(), {}
    for _, pl in ipairs(entries) do
        byN[pl.n] = pl
        view.roster[#view.roster + 1] = {
            n = pl.n,
            cols = { "#" .. pl.n, self:TournamentPlayerName(tour, pl.n), pl.rating and tostring(pl.rating) or "",
                pl.withdrawn and "withdrawn" or (pl.paused and "paused" or "") },
            mine = pl.n == me,
            dim = pl.withdrawn,
        }
    end

    local parts = { FORMAT_NAMES[fmt], ClockText(tour:Clock()) }
    if fmt == "swiss" and self:TournamentRounds(tour) > 0 then
        parts[#parts + 1] = string.format("round %d of %d", tour:Round(), self:TournamentRounds(tour))
    elseif fmt == "arena" then
        parts[#parts + 1] = math.floor(tour.dur / 60 + 0.5) .. " min"
    end
    parts[#parts + 1] = #entries == 1 and "1 player" or (#entries .. " players")
    view.header = table.concat(parts, " · ")

    -- Swiss: the current round, finished games too. Arena: the games being played.
    local round = fmt == "swiss" and tour:Round() > 0 and tour:Round() or nil
    for _, rec in ipairs(tour:Pairings(round)) do
        view.pairings[#view.pairings + 1] = {
            p = rec.p,
            cols = { "B" .. rec.b, self:TournamentPlayerName(tour, rec.white), self:TournamentResultText(rec),
                self:TournamentPlayerName(tour, rec.black) },
            mine = me ~= nil and (rec.white == me or rec.black == me),
            dim = rec.result ~= nil,
        }
    end
    for _, n in ipairs(round and tour:Byes(round) or {}) do
        view.pairings[#view.pairings + 1] = { cols = { "", self:TournamentPlayerName(tour, n), "bye", "" }, dim = true }
    end

    for _, row in ipairs(tour:Standings()) do
        local pl = byN[row.n]
        local name = (row.fire and FLAME or "") .. self:TournamentPlayerName(tour, row.n)
        if pl.withdrawn then
            name = name .. " (out)"
        elseif pl.paused then
            name = name .. " (paused)"
        end
        view.standings[#view.standings + 1] = {
            n = row.n,
            cols = { tostring(row.rank), name, Number(row.points), TiebreakText(fmt, row) },
            mine = row.n == me,
            dim = pl.withdrawn,
        }
    end

    -- The organizer acts on a player from their row, and a click on a game
    -- opens it in the proctor grid.
    if view.organizer and not view.gone and view.phase ~= "done" then
        for _, list in ipairs({ view.roster, view.standings }) do
            for _, row in ipairs(list) do
                local key, label = self:PlayerAction(tour, byN[row.n])
                row.action = { label = label, fn = function() self:RunPlayerAction(row.n, key) end }
            end
        end
        for _, row in ipairs(view.pairings) do
            if row.p then row.onClick = function() self:ShowProctorGrid(row.p) end end
        end
    end

    view.status = StatusLine(self, tour, view)
    view.mine = MyLine(self, tour, view)
    view.buttons = self:TournamentButtons(tour)
    return view
end

--------------------------------------------------------------------------------
-- Tournament games
--------------------------------------------------------------------------------

-- A tournament game is an ordinary network game with game.tour = { id, p, b }.
-- The library challenges and accepts it by itself; the addon opens its board
-- window without a popup and leaves out pause, PGN export, the threefold
-- draw auto-accept and the spectator controls.

--- A tournament challenge that reached the addon: accept it if it is this
-- player's pairing, decline it otherwise. Never a popup.
function DeltaChess:AnswerTournamentChallenge(offer)
    local tour, info = self.chess:Tournament(), offer.tour
    local rec = tour and tour:Id() == info.id and tour:Role() == "player" and tour:Game(info.p)
    if rec and rec.black == tour:Me() and rec.b == info.b and not rec.result and not rec.void then
        offer:Accept({})
    else
        offer:Decline()
    end
end

--- True for the board of a tournament game, also once it is in the history.
function DeltaChess:IsTournamentBoard(board)
    return board:GetGameMeta("tournament") ~= nil
end

--- Note on a new board which tournament game it is, and say so.
function DeltaChess:MarkTournamentBoard(board, game)
    board:SetGameMeta("tournament", { id = game.tour.id, p = game.tour.p, b = game.tour.b })
    self:Print(string.format("Tournament game on board %d: you play %s against %s.", game.tour.b,
        game.color == "white" and "White" or "Black", game.player:DisplayName()))
end

--- What the game window shows for a tournament game: { info, berserk }, or
-- nil for any other game.
function DeltaChess:TournamentGameState(gameId)
    local game = self:NetworkGame(gameId)
    if not game or not game.tour then return nil end
    local tour = self.chess:Tournament()
    local ours = tour ~= nil and tour:Id() == game.tour.id
    local text = string.format("Tournament game, board %d", game.tour.b)
    if ours and tour:Format() == "swiss" then
        text = string.format("Tournament round %d, board %d", math.floor(game.tour.p / 128), game.tour.b)
    elseif ours then
        text = "Arena, board " .. game.tour.b
    end
    local berserked = game.berserk and game.berserk[game.color]
    if berserked then text = text .. " · Berserk" end
    -- Arena only, when the organizer allows it, until your own first move.
    local firstMove = game.color == "white" and (game.ply or 0) == 0 or (game.ply or 0) <= 1
    local berserk = ours and tour:Format() == "arena" and tour.berserk and not game.over and not berserked and firstMove
    return { info = text, berserk = berserk }
end

--- Halve your own clock and drop its increment, before your first move.
function DeltaChess:BerserkTournamentGame(gameId)
    if not self.chess:Tournament():Berserk(self:NetworkGame(gameId)) then
        self:Print("You can only berserk before your first move.")
        return false
    end
    self:SaveChessSession()
    return true
end

-- Either side berserked. The library has halved game.clock; the board's clock
-- for that side follows, with no increment.
EVENTS.berserk = function(self, tour, game, color)
    local board = DeltaChess.GetBoard(game.id)
    if board and game.clock then
        local hostColor = self:HostColor(game)
        local minutes = color == hostColor and game.clock.hostTime or game.clock.opponentTime
        board:SetClock(color, minutes * 60)
        board:SetIncrement(color, 0)
    end
    self:Print(color == game.color and "Berserk! Your clock is halved and has no increment."
        or "Your opponent went berserk: their clock is halved.")
    local frame = self.UI.activeFrame
    if frame and frame.gameId == game.id then self.UI:UpdateBoard(frame) end
end

--- A tournament game ended: close its board window and show the tournament.
function DeltaChess:ReturnToTournament(gameId)
    local frame = self.UI.activeFrame
    if frame and frame.gameId == gameId then frame:Hide() end
    self:ShowTournament()
end

--------------------------------------------------------------------------------
-- Proctoring (organizer)
--------------------------------------------------------------------------------

--- The organizer's alerts that are still open, newest first, kept in ChessDB
-- with the tournament so they survive a reload.
function DeltaChess:TournamentAlerts()
    local list = {}
    for _, alert in ipairs(self.tournament and self:TournamentMemory().alerts or {}) do
        if not alert.resolved then table.insert(list, 1, alert) end
    end
    return list
end

local function AddAlert(self, kind, rec, text)
    local saved = self:TournamentMemory()
    saved.alerts = saved.alerts or {}
    for _, alert in ipairs(saved.alerts) do
        if alert.p == rec.p and alert.kind == kind and not alert.resolved then
            alert.text = text
            return
        end
    end
    table.insert(saved.alerts, { kind = kind, p = rec.p, text = text })
    self:Print("|cFFFF8000Tournament alert:|r " .. text)
    self.Sound:PlayChallengeReceived()
end

--- Close the alerts of one game the proctor has settled, or of all games.
function DeltaChess:ResolveTournamentAlerts(p)
    for _, alert in ipairs(self:TournamentMemory().alerts or {}) do
        if p == nil or alert.p == p then alert.resolved = true end
    end
end

EVENTS.mismatch = function(self, tour, rec, reports)
    local said = {}
    for _, n in ipairs({ rec.white, rec.black }) do
        local report = reports[n]
        if report then
            said[#said + 1] = string.format("%s says %s", self:TournamentPlayerName(tour, n),
                report.result == "?" and "it is still being played" or RESULT_TEXT[report.result])
        end
    end
    AddAlert(self, "mismatch", rec, string.format("%s: the players disagree: %s. Decide the result.",
        self:TournamentBoardName(tour, rec), table.concat(said, ", ")))
end

EVENTS.noshow = function(self, tour, rec, absent)
    local names = {}
    for _, n in ipairs(absent) do names[#names + 1] = self:TournamentPlayerName(tour, n) end
    local text = string.format("%s did not start in time. Missing: %s.", self:TournamentBoardName(tour, rec),
        table.concat(names, ", "))
    if tour:Format() == "arena" then
        text = text .. " The missing players are paused."
    elseif rec.result then
        text = text .. " Decided by forfeit."
    else
        text = text .. " Decide the game."
    end
    AddAlert(self, "noshow", rec, text)
    if rec.result then self:ResolveTournamentAlerts(rec.p) end
end

EVENTS.result = function(self, tour, rec)
    if not tour:IsOrganizer() then return end
    local settled = HasFlag(rec.flags, FLAG.CORRECTED) or HasFlag(rec.flags, FLAG.ADJUDICATED)
    if settled or HasFlag(rec.flags, FLAG.FORFEIT) or not rec.mismatch then
        self:ResolveTournamentAlerts(rec.p)
    end
    if HasFlag(rec.flags, FLAG.SINGLE) and not settled then
        local reporter = next(tour:Reports(rec.p))
        AddAlert(self, "single", rec, string.format("%s: %s taken from %s's report alone, after 90 seconds without the other.",
            self:TournamentBoardName(tour, rec), RESULT_TEXT[rec.result], self:TournamentPlayerName(tour, reporter)))
    end
end

local RESULTS = { "1-0", "1/2-1/2", "0-1" }

--- The proctor's actions for one game: { key, label }, in order.
function DeltaChess:ProctorActions(tour, rec)
    local list = {}
    local function add(key, label) list[#list + 1] = { key = key, label = label } end
    if rec.void then return list end
    if not rec.result then
        add(rec.paused and "resume" or "pause", rec.paused and "Resume board" or "Pause board")
        for _, result in ipairs(RESULTS) do add("adjudicate:" .. result, "Rule " .. RESULT_TEXT[result]) end
        add("forfeit:white", "White no-show")
        add("forfeit:black", "Black no-show")
    else
        for _, result in ipairs(RESULTS) do
            if result ~= rec.result then add("correct:" .. result, "Correct to " .. RESULT_TEXT[result]) end
        end
    end
    if not self:TournamentEntry(tour, rec.white).withdrawn then add("withdraw:white", "Withdraw White") end
    if not self:TournamentEntry(tour, rec.black).withdrawn then add("withdraw:black", "Withdraw Black") end
    return list
end

--- Carry out one of ProctorActions.
function DeltaChess:RunProctorAction(p, key)
    local tour = self.chess:Tournament()
    local rec = tour:Game(p)
    local what, arg = key:match("^(%a+):?(.*)$")
    local board = self:TournamentBoardName(tour, rec)
    local n = arg == "black" and rec.black or rec.white
    local ok, done
    if what == "pause" then
        ok, done = tour:PauseBoard(p), board .. " paused."
    elseif what == "resume" then
        ok, done = tour:ResumeBoard(p), board .. " resumed."
    elseif what == "adjudicate" then
        ok, done = tour:Adjudicate(p, arg), string.format("%s ruled %s.", board, RESULT_TEXT[arg])
    elseif what == "correct" then
        ok, done = tour:Correct(p, arg), string.format("%s corrected to %s.", board, RESULT_TEXT[arg])
    elseif what == "forfeit" then
        ok, done = tour:Forfeit(p, n), string.format("%s: %s forfeits.", board, self:TournamentPlayerName(tour, n))
    elseif what == "withdraw" then
        ok, done = tour:Withdraw(n), self:TournamentPlayerName(tour, n) .. " is withdrawn."
    end
    if ok and (what == "adjudicate" or what == "correct" or what == "forfeit") then self:ResolveTournamentAlerts(p) end
    self:Print(ok and done or Red("That did not work for " .. board .. "."))
    self:SaveChessSession()
    self:RefreshTournamentViews()
end

--- The organizer's action on a player's entry: "withdraw", "reinstate" or,
-- for a Swiss player left out of the round under way, such as a late entry,
-- "bye". Also returns the button's label.
function DeltaChess:PlayerAction(tour, pl)
    if pl.withdrawn then return "reinstate", "Reinstate" end
    if tour:Format() == "swiss" and tour:Phase() == "round" then
        local r = tour:Round()
        local paired = Contains(tour:Byes(r), pl.n)
        for _, rec in ipairs(tour:Pairings(r)) do
            paired = paired or rec.white == pl.n or rec.black == pl.n
        end
        if not paired then return "bye", "Bye" end
    end
    return "withdraw", "Withdraw"
end

function DeltaChess:RunPlayerAction(n, action)
    local tour = self.chess:Tournament()
    local name = self:TournamentPlayerName(tour, n)
    local ok, done
    if action == "withdraw" then
        ok, done = tour:Withdraw(n), name .. " is withdrawn."
    elseif action == "reinstate" then
        ok, done = tour:Reinstate(n), name .. " is back in the tournament."
    elseif action == "bye" then
        ok, done = tour:Bye(n), string.format("%s gets a bye in round %d.", name, tour:Round())
    end
    self:Print(ok and done or Red("That did not work for " .. name .. "."))
    self:SaveChessSession()
    self:RefreshTournamentViews()
end

--- The proctor adds a player by name, seated or not yet.
function DeltaChess:ProctorAddPlayer(name)
    name = Trimmed(name)
    if not name then return nil end
    local n = self.chess:Tournament():AddPlayer(name)
    self:Print(n and string.format("%s is entry #%d.", name, n) or Red("Could not add " .. name .. "."))
    self:SaveChessSession()
    self:RefreshTournamentViews()
    return n
end

--------------------------------------------------------------------------------
-- The end, the history and reloads
--------------------------------------------------------------------------------

local function Ordinal(n)
    local tens, ones = math.floor(n / 10) % 10, n % 10
    if tens ~= 1 and ones == 1 then return n .. "st" end
    if tens ~= 1 and ones == 2 then return n .. "nd" end
    if tens ~= 1 and ones == 3 then return n .. "rd" end
    return n .. "th"
end

--- Keep a short summary of a finished tournament in ChessDB, once.
function DeltaChess:SaveTournamentSummary(tour)
    self.db.tournamentHistory = self.db.tournamentHistory or {}
    local id = tour:Id()
    if self.db.tournamentHistory[id] then return self.db.tournamentHistory[id] end
    local top, me = {}, nil
    for i, row in ipairs(tour:Standings()) do
        if i <= 3 then top[i] = { rank = row.rank, name = self:TournamentPlayerName(tour, row.n), points = row.points } end
        if row.n == tour:Me() then me = { rank = row.rank, points = row.points } end
    end
    local summary = {
        id = id,
        title = tour.title or (FORMAT_NAMES[tour:Format()] .. " tournament"),
        format = tour:Format(),
        clock = ClockText(tour:Clock()),
        rounds = tour:Format() == "swiss" and self:TournamentRounds(tour) or nil,
        minutes = tour:Format() == "arena" and math.floor(tour.dur / 60 + 0.5) or nil,
        players = #tour:Players(),
        role = tour:Role(),
        endedAt = time(),
        top = top,
        me = me,
    }
    self.db.tournamentHistory[id] = summary
    return summary
end

--- The summaries, newest first.
function DeltaChess:TournamentSummaries()
    local list = {}
    for _, summary in pairs(self.db.tournamentHistory or {}) do list[#list + 1] = summary end
    table.sort(list, function(a, b) return a.endedAt > b.endedAt end)
    return list
end

--- The lines of a summary's row in the History list.
function DeltaChess:TournamentSummaryLines(summary)
    local parts = { FORMAT_NAMES[summary.format], summary.clock }
    if summary.rounds then parts[#parts + 1] = summary.rounds .. " rounds" end
    if summary.minutes then parts[#parts + 1] = summary.minutes .. " min" end
    parts[#parts + 1] = summary.players .. " players"
    if summary.role == "organizer" then
        parts[#parts + 1] = "you organized it"
    elseif summary.role == "watcher" then
        parts[#parts + 1] = "you watched it"
    end
    local top = {}
    for _, row in ipairs(summary.top) do
        top[#top + 1] = string.format("%d. %s %s", row.rank, row.name, Number(row.points))
    end
    if summary.me then
        top[#top + 1] = string.format("You: %s, %s", Ordinal(summary.me.rank), PointsText(summary.me.points))
    end
    return {
        title = "Tournament: " .. summary.title,
        date = "Ended: " .. date("%Y-%m-%d %H:%M", summary.endedAt),
        settings = table.concat(parts, " | "),
        status = #top > 0 and table.concat(top, " · ") or "No games played",
    }
end

EVENTS["end"] = function(self, tour)
    local summary = self:SaveTournamentSummary(tour)
    if summary.me then
        self:Print(string.format("The tournament is over. You finished %s of %d with %s. A summary is in your history.",
            Ordinal(summary.me.rank), summary.players, PointsText(summary.me.points)))
    elseif summary.top[1] then
        self:Print(string.format("The tournament is over. %s wins with %s. A summary is in your history.",
            summary.top[1].name, PointsText(summary.top[1].points)))
    else
        self:Print("The tournament is over.")
    end
    self:ShowTournament()
end

--- After a reload: follow the tournament the library brought back and open
-- its windows as they were.
function DeltaChess:RestoreTournament()
    local tour = self.chess:Tournament()
    local saved = self.db.tournament
    if not tour then
        self.db.tournament = nil  -- it ended, or the library could not bring it back
        return nil
    end
    self:FollowTournament(tour)
    if saved and saved.id == tour:Id() then
        self.db.tournament = saved
        if saved.shown then self:ShowTournament() end
        if saved.gridShown and tour:IsOrganizer() then self.ProctorGrid:Open(saved.gridPage) end
    end
    return tour
end
