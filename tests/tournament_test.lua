--[[
  Tournament tests: the Tournaments list, joining, the create panel, the
  tournament window for organizer, players and watchers, tournament games
  in the game window, the proctor grid, the end summary and reloads.
  Run with: lua5.1 Libs/LibUnitWow/run.lua --no-toc
  The clients have LibChessTournament from Libs/. Without it, or with a
  LibMultiplayer that has no Tag or raw lane, the tests say they were skipped.
]]

local Test = require("test")
local A = dofile("tests/addon_world.lua")
for _, file in ipairs({ "Spectate.lua", "SpectatorWindow.lua", "Tournament.lua", "TournamentWindow.lua",
  "MiniBoard.lua", "ProctorGrid.lua" }) do
  Test.load(file)
end
-- SavedData.lua starts an hourly cleanup ticker when it loads.
do
  local timers = C_Timer
  C_Timer = { After = function() end, NewTicker = function() return { Cancel = function() end } end }
  Test.load("SavedData.lua")
  C_Timer = timers
end

local DeltaChess = A.DeltaChess
local assertEq = Test.assertEq
local assertTrue = Test.assertTrue
local assertFalse = Test.assertFalse
local advance, waitFor = A.advance, A.waitFor
local noop = function() end

A.extraGlobals.ChessSpectatorFrame = A.spectatorFrame
A.extraFields.watchView = A.NIL
A.extraFields.tournament = A.NIL
A.extraFields.tourRemovers = A.NIL
A.extraFields.poolSince = A.NIL
A.extraGlobals.time = function() return os.time end
A.extraGlobals.date = function() return os.date end
A.extraFields.Sound = setmetatable({}, { __index = function() return noop end })

-- The addon bound to a client, with its tournament windows made afresh.
-- Afterwards it no longer hears the tournament, as if that client were gone.
local function asAddon(client, fn, db)
  A.withFields(DeltaChess.TournamentWindow, { frame = A.NIL }, function()
    A.withFields(DeltaChess.TournamentCreate, { frame = A.NIL, form = A.NIL }, function()
      A.withFields(DeltaChess.ProctorGrid, { frame = A.NIL, views = {}, page = 1, selected = A.NIL, cells = A.NIL }, function()
        A.asAddon(client, function(out, saved)
          fn(out, saved)
          for _, remove in ipairs(DeltaChess.tourRemovers or {}) do remove() end
        end, db)
      end)
    end)
  end)
end

local function letters(i)
  return string.char(65 + math.floor((i - 1) / 26)) .. string.char(97 + (i - 1) % 26)
end

-- An organizer and n players.
local function people(n)
  local org = A.addonClient("org", "Orga")
  local players, all = {}, { org }
  for i = 1, n do
    players[i] = A.addonClient("p" .. i, "Pl" .. letters(i))
    all[#all + 1] = players[i]
  end
  return org, players, all
end

-- Tournaments need LibChessTournament and a LibMultiplayer with Tag and the
-- raw lane. Without them these tests say so and pass.
local supported
local function test(name, fn)
  A.test(name, function()
    if supported == nil then
      local probe = A.addonClient("probe", "Probe")
      supported = probe.lib._ns.tourSupported(probe.chess)
      A.W.dropClient(probe)
    end
    if not supported then
      print("  skipped: tournaments need LibChessTournament and LibMultiplayer lobby-scale in Libs/")
      return
    end
    fn()
  end)
end

-- The organizer lists a tournament; returns it once every client has heard the lobby.
local function create(org, all, opts)
  advance(all, 1)
  local tour = org.chess:CreateTournament(opts)
  assertTrue(tour ~= nil, "the tournament was not created")
  for _, client in ipairs(all) do
    assertTrue(waitFor(all, function() return client.session:GetLobby(tour:LobbyId()) ~= nil end, 30),
      client.unit .. " never saw the lobby")
  end
  return tour
end

-- Players join with the library and wait until all are registered.
local function register(tour, players, all)
  for _, client in ipairs(players) do
    assertTrue(client.chess:JoinTournament(client.session:GetLobby(tour:LobbyId())) ~= nil, client.unit .. " could not join")
    advance(all, 0.5)
  end
  assertTrue(waitFor(all, function()
    for _, client in ipairs(players) do
      local mine = client.chess:Tournament()
      if not mine:Me() or mine:Count() ~= #players then return false end
    end
    return tour:Count() == #players
  end, 120), "registration did not finish")
end

-- The two library games of a pairing, White's and Black's.
local function gamesFor(players, p)
  local white, black
  for _, client in ipairs(players) do
    for _, game in pairs(client.chess.games or {}) do
      if game.tour and game.tour.p == p and not game.over then
        if game.color == "white" then white = game else black = game end
      end
    end
  end
  return white, black
end

local function started(players, recs)
  for _, rec in ipairs(recs) do
    local white, black = gamesFor(players, rec.p)
    if not white or not black then return false end
  end
  return true
end

-- The client that plays a pairing's color.
local function playerOf(players, n)
  for _, client in ipairs(players) do
    if client.chess:Tournament():Me() == n then return client end
  end
end

-- Two moves on a board, then the end: "white" or "black" wins by the other
-- resigning, "draw" is agreed.
local function finish(all, white, black, winner)
  white:Move("e2e4")
  advance(all, 0.5)
  black:Move("e7e5")
  advance(all, 0.5)
  if winner == "white" then
    black:Resign()
  elseif winner == "black" then
    white:Resign()
  else
    white:Over("1/2-1/2", "agreed")
  end
end

-- The texts of a list's shown rows, columns joined by "|".
local function rowTexts(list)
  local out = {}
  for _, row in ipairs(list.pool.rows) do
    if row:IsShown() then
      local cols = {}
      for i, text in ipairs(row.cols) do cols[i] = text:GetText() end
      out[#out + 1] = table.concat(cols, "|")
    end
  end
  return out
end

local function click(button)
  assertTrue(button ~= nil, "no such button")
  assertTrue(button:IsEnabled(), "the button is disabled")
  button:GetScript("OnClick")(button)
end

-- The shown button for a key among the window's buttons or the grid's actions.
local function buttonFor(buttons, key)
  for _, button in ipairs(buttons) do
    if button.key == key and button:IsShown() then return button end
  end
end

local function windowButton(key)
  return buttonFor(DeltaChess.TournamentWindow.frame.buttons, key)
end

local function gridAction(key)
  return buttonFor(DeltaChess.ProctorGrid.frame.actions, key)
end

local function popupNamed(out, name)
  for _, popup in ipairs(out.popups) do
    if popup.name == name then return popup end
  end
end

Test.suite("Tournaments", "tournaments")

-- The Tournaments list -------------------------------------------------------------------

-- The main menu's Play panel in Tournaments mode, as Windows.xml declares it.
local function tournamentsMenu()
  return {
    activeTab = "play",
    playState = { mode = "tournaments" },
    playPanel = { modeTournaments = A.widget() },
    tournamentsArea = A.widget({ "tournamentsScroll", "createBtn", "openBtn" }),
  }
end

test("the Tournaments list comes from Tournaments() and reuses its rows", function()
  local org, players, all = people(1)
  local other, browser = A.addonClient("org2", "Orgb"), A.addonClient("browser", "Brow")
  all[#all + 1] = other
  all[#all + 1] = browser
  local swiss = create(org, all, { format = "swiss", title = "Friday Swiss", clock = "5+3", capacity = 8 })
  create(other, all, { format = "arena", clock = "3+0", duration = 30, capacity = 20, password = "pw" })
  register(swiss, players, all)
  advance(all, 3)

  asAddon(browser, function()
    local menu = tournamentsMenu()
    menu.tournamentsArea.scrollChild = A.widget({ "emptyText" })
    DeltaChess.frames.mainMenu = menu
    for _ = 1, 30 do DeltaChess:RefreshTournamentsPanel() end
    local pool = menu.tournamentsArea.scrollChild.rowPool
    assertEq(A.shownRows(pool), 2)
    assertEq(A.created.DeltaChessTournamentRowTemplate, 2, "rows are reused")
    assertEq(menu.playPanel.modeTournaments:GetText(), "Tournaments (2)")
    local swissRow
    for i = 1, 2 do
      local row = pool.rows[i]
      if row.info:GetText():find("Friday Swiss", 1, true) then swissRow = row end
      assertTrue(row.joinBtn:IsShown() and row.joinBtn:IsEnabled())
      assertEq(row.joinBtn:GetText(), "Join")
      assertTrue(row.watchBtn:IsShown() and row.watchBtn:IsEnabled())
    end
    assertEq(swissRow.info:GetText(), "Friday Swiss · Swiss · 5+3 · 1/8 players · Registration open")
    assertFalse(menu.tournamentsArea.openBtn:IsShown(), "no tournament of ours yet")

    -- Join the Swiss from its row. It reads Open; the other's buttons are
    -- off while this one holds the lobby.
    click(swissRow.joinBtn)
    assertTrue(waitFor(all, function()
      return browser.chess:Tournament() ~= nil and browser.chess:Tournament():Me() ~= nil
    end), "registered from the list")
    DeltaChess:RefreshTournamentsPanel()
    for i = 1, 2 do
      local row = pool.rows[i]
      if row.info:GetText():find("Friday Swiss", 1, true) then
        assertEq(row.joinBtn:GetText(), "Open")
        assertFalse(row.watchBtn:IsShown())
      else
        assertFalse(row.joinBtn:IsEnabled())
        assertFalse(row.watchBtn:IsEnabled())
      end
    end
    assertTrue(menu.tournamentsArea.openBtn:IsShown())
    assertFalse(menu.tournamentsArea.createBtn:IsShown())
  end)
end)

test("joining explains a password, a full event, closed registration and a missing library", function()
  local org, players, all = people(2)
  local late, locked = A.addonClient("late", "Late"), A.addonClient("lock", "Lock")
  all[#all + 1] = late
  all[#all + 1] = locked
  local tour = create(org, all, { format = "swiss", clock = "5+3", capacity = 2, password = "secret" })
  local function typed(text) return { editBox = { GetText = function() return text end } } end

  -- A locked event asks for the password; a wrong one is refused.
  asAddon(players[1], function(out)
    DeltaChess:JoinTournamentLobby(players[1].session:GetLobby(tour:LobbyId()))
    assertEq(#out.popups, 1)
    assertEq(out.popups[1].name, "CHESS_TOURNAMENT_PASSWORD")
    StaticPopupDialogs.CHESS_TOURNAMENT_PASSWORD.OnAccept(typed("wrong"), out.popups[1].data)
    advance(all, 5)
    assertTrue(A.printedLine(out, "The tournament password was not accepted."), A.lastPrinted(out))
    assertEq(DeltaChess.chess:Tournament(), nil)
    assertEq(DeltaChess.db.tournament, nil)

    StaticPopupDialogs.CHESS_TOURNAMENT_PASSWORD.OnAccept(typed("secret"), out.popups[1].data)
    assertTrue(waitFor(all, function() return tour:Count() == 1 end), "registered with the password")
    assertEq(DeltaChess.db.tournament.id, tour:Id())
  end)
  assertTrue(players[2].chess:JoinTournament(players[2].session:GetLobby(tour:LobbyId()), { password = "secret" }) ~= nil)
  assertTrue(waitFor(all, function() return tour:Count() == 2 end))

  -- Two seats for two players: the third is told it is full.
  asAddon(late, function(out)
    DeltaChess:JoinTournamentLobby(late.session:GetLobby(tour:LobbyId()), false, "secret")
    advance(all, 5)
    assertTrue(A.printedLine(out, "The tournament is full. You can still watch it."), A.lastPrinted(out))
    assertEq(DeltaChess.chess:Tournament(), nil)
  end)

  -- With registration closed, a seat is not enough: the player hears why
  -- and gives the seat back.
  players[2].chess:Tournament():Leave()
  advance(all, 5)
  assertTrue(tour:Close())
  advance(all, 3)
  asAddon(late, function(out)
    DeltaChess:JoinTournamentLobby(late.session:GetLobby(tour:LobbyId()), false, "secret")
    assertTrue(waitFor(all, function() return A.printedLine(out, "Registration is closed.") end), A.lastPrinted(out))
    assertEq(DeltaChess.chess:Tournament(), nil)
    assertFalse(late.session:InLobby(tour:LobbyId()), "the seat was given back")
  end)

  -- Without Tag in LibMultiplayer, tournaments cannot run.
  asAddon(locked, function(out)
    A.withFields(locked.session, { Tag = false }, function()
      DeltaChess:JoinTournamentLobby(locked.session:GetLobby(tour:LobbyId()), false, "secret")
    end)
    assertEq(A.lastPrinted(out),
      "|cFFFF0000This copy of DeltaChess cannot run tournaments. It needs LibChessTournament and a newer LibMultiplayer.|r")
  end)
end)

-- Creating and running -------------------------------------------------------------------

local function buttonByValue(list, value)
  for _, button in ipairs(list) do
    if button.value == value then return button end
  end
end

local function typeInto(box, text)
  box:SetText(text)
  box:GetScript("OnTextChanged")(box)
end

local function toggle(check, on)
  check:SetChecked(on)
  check:GetScript("OnClick")(check)
end

-- Run fn with chess:CreateTournament recording the options it gets.
local function capturing(client, fn)
  local captured = {}
  local real = client.chess.CreateTournament
  A.withFields(client.chess, {
    CreateTournament = function(chess, opts)
      captured.opts = opts
      return real(chess, opts)
    end,
  }, function() fn(captured) end)
  return captured.opts
end

test("the create panel's choices reach CreateTournament", function()
  local org, _, all = people(0)
  local second = A.addonClient("org2", "Orgb")
  all[#all + 1] = second
  advance(all, 1)

  local db = A.newDb()
  asAddon(org, function()
    local opts = capturing(org, function()
      DeltaChess:ShowTournamentCreate()
      local panel = DeltaChess.TournamentCreate.frame
      click(buttonByValue(panel.formatBtns, "arena"))
      assertFalse(panel.swiss:IsShown())
      assertTrue(panel.arena:IsShown())
      click(buttonByValue(panel.clockBtns, "3+2"))
      click(buttonByValue(panel.durationBtns, 60))
      toggle(panel.berserk, false)
      click(panel.capacity.plus)
      click(panel.capacity.plus)
      click(panel.spectators.minus)
      assertEq(panel.capacity.value:GetText(), "36")
      typeInto(panel.titleBox, "  Night Arena ")
      typeInto(panel.passwordBox, "pw")
      click(panel.createBtn)
      assertFalse(panel:IsShown(), "the panel closes once the tournament is listed")
    end)
    assertEq(opts.format, "arena")
    assertEq(opts.title, "Night Arena")
    assertEq(opts.clock, "3+2")
    assertEq(opts.duration, 60)
    assertEq(opts.berserk, false)
    assertEq(opts.capacity, 36)
    assertEq(opts.spectators, 5)
    assertEq(opts.password, "pw")
    assertEq(opts.rounds, nil, "no Swiss settings for an Arena")
    local lobby = DeltaChess.chess:Tournament():Lobby()
    assertEq(lobby:Title(), "Night Arena")
    assertTrue(lobby:HasPassword())
    assertTrue(DeltaChess.TournamentWindow.frame:IsShown(), "the window opens for the organizer")
    assertEq(db.settings.tournamentForm.clock, "3+2", "the choices are kept for next time")
    assertEq(db.settings.tournamentForm.password, nil, "but not the password")
  end, db)

  -- The next panel starts from those choices. A Swiss with rounds by hand.
  asAddon(second, function()
    local opts = capturing(second, function()
      DeltaChess:ShowTournamentCreate()
      local panel = DeltaChess.TournamentCreate.frame
      assertEq(DeltaChess.TournamentCreate.form.clock, "3+2")
      click(buttonByValue(panel.formatBtns, "swiss"))
      click(panel.rounds.minus)
      toggle(panel.byHand, true)
      assertFalse(panel.roundDelay.plus:IsEnabled(), "no delay when rounds start by hand")
      toggle(panel.late, false)
      click(panel.noShow.plus)
      assertEq(panel.noShow.value:GetText(), "150 s")
      click(panel.createBtn)
    end)
    assertEq(opts.format, "swiss")
    assertEq(opts.rounds, 4)
    assertEq(opts.roundDelay, nil)
    assertEq(opts.late, false)
    assertEq(opts.noShow, 150)
    assertEq(opts.title, nil)
    assertEq(opts.password, nil)
    assertEq(opts.duration, nil, "no Arena settings for a Swiss")
  end, db)
end)

test("the organizer runs registration and rounds from the window", function()
  local org, players, all = people(3)
  asAddon(org, function(out)
    local form = DeltaChess:NewTournamentForm()
    form.title, form.clock, form.byHand, form.rounds = "Club Swiss", "5+3", true, 2
    local tour = DeltaChess:CreateTournamentFromForm(form)
    local frame = DeltaChess.TournamentWindow.frame
    assertTrue(frame:IsShown())
    assertEq(frame.header:GetText(), "Swiss · 5+3 · 0 players")
    assertEq(frame.status:GetText(), "Registration is open. Start when everyone is in.")
    assertFalse(windowButton("start"):IsEnabled(), "two players are needed")
    assertEq(windowButton("leave"):GetText(), "Cancel tournament")

    advance(all, 2)
    register(tour, players, all)
    assertEq(frame.leftLabel:GetText(), "Players (3)")
    assertEq(rowTexts(frame.roster)[1], "#1|PlAa||")

    click(windowButton("close"))
    assertFalse(tour:Registration())
    assertEq(frame.status:GetText(), "Registration is closed. Open it again or start the tournament.")

    click(windowButton("start"))
    assertEq(tour:Phase(), "round")
    assertEq(frame.leftLabel:GetText(), "Round 1")
    assertEq(frame.header:GetText(), "Swiss · 5+3 · round 1 of 2 · 3 players")
    local rows = rowTexts(frame.pairings)
    assertEq(#rows, 2, "one board and the bye")
    assertTrue(rows[1]:find("^B1|.+|not started|") ~= nil, rows[1])
    assertTrue(rows[2]:find("|bye|", 1, true) ~= nil, rows[2])

    -- The round's game is played to the end; the next round waits for the organizer.
    local recs = tour:Pairings(1)
    assertTrue(waitFor(all, function() return started(players, recs) end), "round 1 started")
    local white, black = gamesFor(players, recs[1].p)
    finish(all, white, black, "white")
    assertTrue(waitFor(all, function() return tour:Phase() == "between" end), "round 1 over")
    assertEq(frame.status:GetText(), "Start round 2 when you are ready.")
    assertTrue(rowTexts(frame.pairings)[1]:find("|1-0|", 1, true) ~= nil)
    local top = rowTexts(frame.standings)[1]
    assertTrue(top:find("^1|.+|1|Bh ") ~= nil, top)

    click(windowButton("round"))
    assertEq(tour:Round(), 2)

    -- End now, through the popup.
    click(windowButton("end"))
    assertTrue(popupNamed(out, "CHESS_TOURNAMENT_END") ~= nil)
    StaticPopupDialogs.CHESS_TOURNAMENT_END.OnAccept()
    assertEq(tour:Phase(), "done")
    assertTrue(frame.status:GetText():find("^Finished%.") ~= nil, frame.status:GetText())
    assertEq(windowButton("leave"):GetText(), "Close lobby")
    assertEq(windowButton("end"), nil)
  end)
end)

test("players and watchers see their own line, and a player can withdraw", function()
  local org, players, all = people(3)
  local watcher = A.addonClient("watch", "Watc")
  all[#all + 1] = watcher
  local tour = create(org, all, { format = "swiss", clock = "5+3", rounds = 3 })
  register(tour, players, all)
  assertTrue(watcher.chess:JoinTournament(watcher.session:GetLobby(tour:LobbyId()), { watch = true }) ~= nil)
  advance(all, 3)
  assertTrue(tour:Start())
  local recs = tour:Pairings(1)
  assertTrue(waitFor(all, function() return started(players, recs) end), "round 1 started")
  advance(all, 3)
  local playing = playerOf(players, recs[1].white)

  asAddon(playing, function()
    local mine = playing.chess:Tournament()
    DeltaChess:FollowTournament(mine)
    DeltaChess:ShowTournament()
    local frame = DeltaChess.TournamentWindow.frame
    assertEq(frame.status:GetText(), "Round 1 of 3 is being played.")
    assertTrue(frame.mine:GetText():find("^You play White against %S+ on board 1%.$") ~= nil, frame.mine:GetText())
    assertTrue(rowTexts(frame.pairings)[1]:find("|playing|", 1, true) ~= nil)
    click(windowButton("withdraw"))
    assertTrue(waitFor(all, function() return DeltaChess:TournamentEntry(mine, mine:Me()).withdrawn end), "withdrawn")
    DeltaChess.TournamentWindow:Refresh()
    assertEq(windowButton("withdraw"), nil)
    assertEq(frame.mine:GetText(), "You have withdrawn.")
  end)

  local byeClient = playerOf(players, tour:Byes(1)[1])
  asAddon(byeClient, function()
    DeltaChess:FollowTournament(byeClient.chess:Tournament())
    DeltaChess:ShowTournament()
    assertEq(DeltaChess.TournamentWindow.frame.mine:GetText(), "You have a bye this round.")
  end)

  asAddon(watcher, function()
    DeltaChess:FollowTournament(watcher.chess:Tournament())
    DeltaChess:ShowTournament()
    assertEq(DeltaChess.TournamentWindow.frame.mine:GetText(), "")
    assertEq(windowButton("withdraw"), nil)
    click(windowButton("leave"))
    assertEq(DeltaChess.chess:Tournament(), nil, "a watcher leaves without asking")
  end)
end)

test("Arena: the countdown, waiting in the pool, pause and resume, and streak flames", function()
  local org, players, all = people(3)
  local tour = create(org, all, { format = "arena", clock = "3+0", duration = 30, berserk = true })
  register(tour, players, all)
  assertTrue(tour:Start())
  assertTrue(waitFor(all, function() return #tour:Pairings() == 1 end), "the first pairing")
  advance(all, 2)

  -- Three players: two play, one waits.
  local rec = tour:Pairings()[1]
  local waiting
  for _, client in ipairs(players) do
    local n = client.chess:Tournament():Me()
    if n ~= rec.white and n ~= rec.black then waiting = client end
  end

  asAddon(waiting, function(out)
    local mine = waiting.chess:Tournament()
    DeltaChess:FollowTournament(mine)
    DeltaChess:ShowTournament()
    local frame = DeltaChess.TournamentWindow.frame
    assertTrue(frame.status:GetText():find("^Ends in 29:%d%d%.$") ~= nil, frame.status:GetText())
    assertEq(frame.header:GetText(), "Arena · 3+0 · 30 min · 3 players")
    assertEq(frame.mine:GetText(), "Waiting for opponent... 0:00")
    advance(all, 4)
    DeltaChess.TournamentWindow:Refresh()
    assertEq(frame.mine:GetText(), "Waiting for opponent... 0:04", "the time in the pool counts up")

    -- Pause: out of the pool until Resume.
    click(windowButton("pause"))
    assertTrue(waitFor(all, function() return DeltaChess:TournamentEntry(mine, mine:Me()).paused end), "paused")
    assertTrue(A.printedLine(out, "You are paused."))
    assertEq(frame.mine:GetText(), "You are paused and will not be paired. Press Resume to play again.")
    assertTrue(table.concat(rowTexts(frame.standings), "\n"):find("(paused)", 1, true) ~= nil)

    -- The game ends; the other two are paired again, never the paused one.
    local white, black = gamesFor(players, rec.p)
    finish(all, white, black, "white")
    assertTrue(waitFor(all, function() return #tour:Pairings() == 1 and tour:Pairings()[1].p ~= rec.p end, 60),
      "paired again")
    local again = tour:Pairings()[1]
    assertTrue(again.white ~= mine:Me() and again.black ~= mine:Me(), "a paused player is not paired")

    click(windowButton("resume"))
    assertTrue(waitFor(all, function() return A.printedLine(out, "You are back in the pool.") end))
    assertEq(frame.mine:GetText(), "Waiting for opponent... 0:00")
  end)

  -- Two wins in a row light a flame on the standings.
  local function leader(live)
    local points = {}
    for _, row in ipairs(tour:Standings()) do points[row.n] = row.points end
    return (points[live.black] or 0) > (points[live.white] or 0) and "black" or "white"
  end
  assertTrue(waitFor(all, function()
    for _, row in ipairs(tour:Standings()) do
      if row.fire then return true end
    end
    for _, live in ipairs(tour:Pairings()) do
      local white, black = gamesFor(players, live.p)
      if white and black and white.ply == 0 then finish(all, white, black, leader(live)) end
    end
    return false
  end, 180), "nobody won twice in a row")
  advance(all, 2)
  asAddon(players[1], function()
    DeltaChess:FollowTournament(players[1].chess:Tournament())
    DeltaChess:ShowTournament()
    local top = rowTexts(DeltaChess.TournamentWindow.frame.standings)[1]
    assertTrue(top:find("Spell_Fire_Flamebolt", 1, true) ~= nil, top)
    assertTrue(top:find("|4|W 2  G 2$") ~= nil, top)
  end)
end)

-- Tournament games ---------------------------------------------------------------------

-- What a game needs that the tests do not load: the board window and the
-- local name. The board windows opened are listed in out.opened.
local function playing(client, out, fn)
  out.opened = {}
  A.withFields(DeltaChess, {
    ShowChessBoard = function(_, id) table.insert(out.opened, id) end,
    GetLocalPlayerInfo = function() return client.unit, client.unit end,
    NotifyItIsYourTurn = noop,
  }, fn)
end

local function myNetGame()
  for _, game in pairs(DeltaChess.netGames) do
    if game.tour and not game.over then return game end
  end
end

-- The game window's right panel, as Windows.xml declares it.
local function gameWindow(gameId)
  local rightPanel = {
    spectatorPanel = A.widget({ "askButton", "offButton", "listToggle", "names" }),
    tournamentPanel = A.widget({ "info", "berserkButton" }),
  }
  local frame = { gameId = gameId, rightPanel = rightPanel, historyBg = A.widget(), historyBaseHeight = 440 }
  DeltaChess.UI:WireSpectatorPanel(frame)
  DeltaChess.UI:WireTournamentPanel(frame)
  return frame, rightPanel.tournamentPanel
end

test("a Swiss event: games open without a popup, with the tournament rules, and standings follow", function()
  local org, players, all = people(4)
  local tour = create(org, all, { format = "swiss", clock = "5+3", rounds = 2, roundDelay = 5 })
  register(tour, players, all)
  assertTrue(tour:Start())
  -- The addon plays Black on board 1.
  local rec = tour:Pairings(1)[1]
  local me, opponentClient = playerOf(players, rec.black), playerOf(players, rec.white)

  asAddon(me, function(out, db)
    playing(me, out, function()
      db.settings.dnd = true
      DeltaChess:BindChess(me.chess)
      DeltaChess:FollowTournament(me.chess:Tournament())
      assertTrue(waitFor(all, function() return myNetGame() ~= nil end), "my game started")
      local game = myNetGame()
      assertEq(#out.popups, 0, "no challenge popup, even with do-not-disturb on")
      assertEq(out.opened[1], game.id, "the board window opened by itself")
      assertTrue(A.printedLine(out, "Tournament game on board 1: you play Black against"))
      local board = DeltaChess.GetBoard(game.id)
      assertEq(board:GetGameMeta("ranked"), false, "tournament games are not rated")

      -- A tournament challenge that reaches the addon is answered before
      -- do-not-disturb and the popup: this player's pairing is accepted,
      -- anything else declined.
      local answers = {}
      local function offer(p, b)
        return {
          tour = { id = tour:Id(), p = p, b = b },
          Accept = function() table.insert(answers, "accept") end,
          Decline = function() table.insert(answers, "decline") end,
        }
      end
      me.chess.onChallenge(offer(rec.p, rec.b))
      me.chess.onChallenge(offer(rec.p + 1, rec.b))
      assertEq(table.concat(answers, " "), "accept decline")
      assertEq(#out.popups, 0)

      -- The tournament line instead of the spectator controls, and no berserk in a Swiss.
      local frame, panel = gameWindow(game.id)
      DeltaChess.UI:UpdateSpectatorPanel(frame)
      assertFalse(frame.rightPanel.spectatorPanel:IsShown())
      assertTrue(panel:IsShown())
      assertEq(panel.info:GetText(), "Tournament round 1, board 1")
      assertFalse(panel.berserkButton:IsShown())

      -- A threefold repetition does not accept a draw offer by itself.
      local theirs = gamesFor({ opponentClient }, rec.p)
      for i, uci in ipairs({ "g1f3", "g8f6", "f3g1", "f6g8", "g1f3", "g8f6", "f3g1", "f6g8" }) do
        if i % 2 == 1 then
          local ok
          theirs:Move(uci, nil, function(got) ok = got end)
          assertTrue(waitFor(all, function() return ok ~= nil end, 10) and ok, uci)
        else
          assertTrue(DeltaChess:SendMove(game.id, uci), uci)
          assertTrue(waitFor(all, function() return game.ply == i end, 10), uci)
        end
        advance(all, 0.5)
      end
      assertTrue(board:IsThreefoldRepetitionDrawPossible(), "the start position came back three times")
      theirs:OfferDraw()
      advance(all, 2)
      assertFalse(game.over, "not accepted by itself")
      assertTrue(popupNamed(out, "CHESS_DRAW_OFFER") ~= nil, "the player is asked")
      DeltaChess:DeclineDraw(game.id)
      advance(all, 2)

      -- The game ends: back to the tournament window, no end popup.
      theirs:Resign()
      advance(all, 3)
      assertTrue(game.over)
      assertEq(popupNamed(out, "CHESS_GAME_END"), nil)
      assertTrue(DeltaChess.TournamentWindow.frame:IsShown(), "back to the tournament window")
      assertTrue(db.history[game.id] ~= nil, "the game is in the history")

      -- The other board ends too; standings follow the results.
      local white, black = gamesFor(players, tour:Pairings(1)[2].p)
      finish(all, white, black, "draw")
      assertTrue(waitFor(all, function() return me.chess:Tournament():Phase() == "between" end), "round 1 over")
      local frameT = DeltaChess.TournamentWindow.frame
      local rows = rowTexts(frameT.standings)
      assertEq(#rows, 4)
      assertTrue(rows[1]:find("|" .. DeltaChess:TournamentPlayerName(tour, rec.black) .. "|1|", 1, true) ~= nil, rows[1])
      assertTrue(rows[4]:find("|0|", 1, true) ~= nil, rows[4])
      assertEq(frameT.status:GetText(), "Round 1 of 2 is over. Waiting for round 2.")

      -- Round 2 starts by itself after the delay; that game opens too.
      assertTrue(waitFor(all, function() return myNetGame() ~= nil and myNetGame() ~= game end), "round 2 game")
      assertEq(#out.opened, 2)
      assertEq(#out.popups, 1, "still only the draw offer")
    end)
  end)
end)

test("Arena: the Berserk button shows only during your own first move", function()
  local org, players, all = people(2)
  local tour = create(org, all, { format = "arena", clock = "3+0", duration = 30, berserk = true })
  register(tour, players, all)
  assertTrue(tour:Start())
  assertTrue(waitFor(all, function() return #tour:Pairings() == 1 and started(players, tour:Pairings()) end),
    "the game started")
  local rec = tour:Pairings()[1]
  local whiteGame, blackGame = gamesFor(players, rec.p)
  local whiteClient, blackClient = playerOf(players, rec.white), playerOf(players, rec.black)

  asAddon(whiteClient, function(out)
    playing(whiteClient, out, function()
      DeltaChess:FollowTournament(whiteClient.chess:Tournament())
      DeltaChess:BindNetworkGame(whiteGame)
      DeltaChess:StartNetworkGame(whiteGame)
      local board = DeltaChess.GetBoard(whiteGame.id)
      assertEq(board:GetClock("white"), 180)
      local frame, panel = gameWindow(whiteGame.id)
      assertTrue(DeltaChess.UI:UpdateTournamentPanel(frame) > 0, "the panel takes room from the move list")
      assertEq(panel.info:GetText(), "Arena, board 1")
      assertTrue(panel.berserkButton:IsShown(), "before White's first move")

      click(panel.berserkButton)
      assertEq(A.lastPrinted(out), "Berserk! Your clock is halved and has no increment.")
      assertEq(board:GetClock("white"), 90)
      assertEq(board:GetIncrement("white"), 0)
      assertEq(board:GetClock("black"), 180, "only your own clock")
      DeltaChess.UI:UpdateTournamentPanel(frame)
      assertFalse(panel.berserkButton:IsShown(), "once is enough")
      assertEq(panel.info:GetText(), "Arena, board 1 · Berserk")
      assertTrue(DeltaChess:SendMove(whiteGame.id, "e2e4"))
      assertTrue(waitFor(all, function() return blackGame.ply == 1 and not whiteGame.moveAnswer end, 10))
    end)
  end)
  assertTrue(blackGame.berserk and blackGame.berserk.white, "Black heard of White's berserk")
  -- White's handlers belonged to the addon bound a moment ago; from here the
  -- library answers for White.
  whiteGame:OnMove(function(move) move:Accept() end)

  -- Black can still berserk until its own first move, and not after.
  asAddon(blackClient, function(out)
    playing(blackClient, out, function()
      DeltaChess:FollowTournament(blackClient.chess:Tournament())
      DeltaChess:BindNetworkGame(blackGame)
      DeltaChess:StartNetworkGame(blackGame)
      local frame, panel = gameWindow(blackGame.id)
      DeltaChess.UI:UpdateTournamentPanel(frame)
      assertTrue(panel.berserkButton:IsShown(), "Black's first move is still to come")
      blackGame:Move("e7e5")
      assertTrue(waitFor(all, function() return blackGame.ply == 2 end, 10))
      DeltaChess.UI:UpdateTournamentPanel(frame)
      assertFalse(panel.berserkButton:IsShown(), "gone after Black's first move")
      assertEq(DeltaChess:BerserkTournamentGame(blackGame.id), false)
      assertEq(A.lastPrinted(out), "You can only berserk before your first move.")
    end)
  end)
end)

-- The proctor grid ---------------------------------------------------------------------

local function countViews(grid)
  local n = 0
  for _ in pairs(grid.views) do n = n + 1 end
  return n
end

test("the proctor grid pages many boards, follows them, and makes no frames on refresh", function()
  local org, players, all = people(18)
  local tour = create(org, all, { format = "swiss", clock = "5+3", rounds = 3 })
  register(tour, players, all)
  assertTrue(tour:Start())
  local recs = tour:Pairings(1)
  assertEq(#recs, 9)
  assertTrue(waitFor(all, function() return started(players, recs) end, 60), "every board started")
  advance(all, 2)

  asAddon(org, function()
    DeltaChess:FollowTournament(tour)
    DeltaChess:ShowTournament()
    click(windowButton("grid"))
    local grid = DeltaChess.ProctorGrid
    local frame = grid.frame
    assertTrue(frame:IsShown(), "the grid opened")
    assertEq(frame.pageText:GetText(), "Page 1 of 2 · 9 boards")
    assertEq(A.shownRows(frame.cells), 8)
    assertFalse(frame.prevBtn:IsEnabled())
    assertEq(countViews(grid), 8, "one watch per board shown")

    local cell = frame.cells.rows[1]
    assertEq(cell.label:GetText(), "Round 1, board 1")
    assertEq(cell.bottomName:GetText(), DeltaChess:TournamentPlayerName(tour, recs[1].white))
    assertEq(cell.topName:GetText(), DeltaChess:TournamentPlayerName(tour, recs[1].black))
    assertEq(cell.bottomClock:GetText(), "05:00")
    assertEq(cell.result:GetText(), "playing")
    assertEq(cell.marker:GetText(), "")

    -- Refreshing and paging reuse the cells and their boards.
    local frames, textures = A.created.frames, A.created.Texture
    for _ = 1, 20 do
      grid:Refresh()
      grid:Refresh(true)
    end
    click(frame.nextBtn)
    assertEq(frame.pageText:GetText(), "Page 2 of 2 · 9 boards")
    assertEq(A.shownRows(frame.cells), 1)
    assertEq(frame.cells.rows[1].label:GetText(), "Round 1, board 9")
    click(frame.prevBtn)
    assertEq(countViews(grid), 9, "the board of page 2 is followed too")
    for _ = 1, 10 do grid:Refresh() end
    assertEq(A.created.frames, frames, "no new frames")
    assertEq(A.created.Texture, textures, "no new textures")

    -- A move reaches its board; a clock under 30 seconds is marked.
    local white = gamesFor(players, recs[1].p)
    assertFalse(cell.mini.lastMoveMarks[1]:IsShown())
    white:Move("e2e4", { hostTime = 0.25, opponentTime = 5 })
    advance(all, 2)
    local view = grid.views[recs[1].p]
    assertEq(view.ply, 1)
    assertTrue(cell.mini.lastMoveMarks[1]:IsShown(), "the board shows the move")
    assertTrue(cell.bottomClock:GetText():find("! 00:15", 1, true) ~= nil, cell.bottomClock:GetText())
    assertTrue(cell.topClock:GetText():find("!", 1, true) == nil)

    -- A player who left the lobby is marked.
    local _, blackTwo = gamesFor(players, recs[2].p)
    for _, client in ipairs(players) do
      if client.chess.games[blackTwo.id] == blackTwo then
        A.withFields(client.chess:Tournament(), { rejoinAt = math.huge }, function()
          client.session:Leave()
          advance(all, 3)
          grid:Refresh()
        end)
      end
    end
    local name = DeltaChess:TournamentPlayerName(tour, recs[2].black)
    assertEq(frame.cells.rows[2].marker:GetText(), "Not seated: " .. name)
    assertEq(frame.cells.rows[2].topName:GetText(), name .. " (away)")

    -- A click opens the board larger; closing that window keeps the grid's watch.
    cell:GetScript("OnClick")()
    assertTrue(ChessSpectatorFrame:IsShown() and ChessSpectatorFrame.view == view, "opened larger")
    assertEq(ChessSpectatorFrame.TitleText:GetText(), string.format("Board 1: %s vs %s",
      DeltaChess:TournamentPlayerName(tour, recs[1].white), DeltaChess:TournamentPlayerName(tour, recs[1].black)))
    assertTrue(frame.actionLabel:GetText():find("^Round 1, board 1: ") ~= nil)
    ChessSpectatorFrame.rightPanel.leaveButton:GetScript("OnClick")()
    assertFalse(ChessSpectatorFrame:IsShown())
    assertFalse(view.left, "the grid still follows the board")

    -- Pause and resume the board.
    click(gridAction("pause"))
    advance(all, 2)
    assertTrue(white.paused, "White's game is paused")
    assertEq(cell.marker:GetText(), "Paused by you")
    click(gridAction("resume"))
    advance(all, 2)
    assertFalse(white.paused)

    -- Rule a board, then correct it.
    grid:Select(recs[3].p)
    click(gridAction("adjudicate:1-0"))
    advance(all, 2)
    assertEq(frame.cells.rows[3].result:GetText(), "1-0 ruled")
    click(gridAction("correct:0-1"))
    advance(all, 2)
    assertEq(tour:Game(recs[3].p).result, "0-1")
    assertEq(frame.cells.rows[3].result:GetText(), "0-1 corrected")
    assertEq(gridAction("pause"), nil, "a decided game cannot be paused")
    assertEq(gamesFor(players, recs[3].p), nil, "the players' games ended with the ruling")

    -- Closing the grid ends its watches.
    frame:Hide()
    assertTrue(view.left)
    assertEq(countViews(grid), 0)
  end)
end)

test("results that disagree, a single report and a no-show reach the organizer as alerts", function()
  local org, players, all = people(4)
  local tour = create(org, all, { format = "swiss", clock = "5+3", rounds = 2, noShow = 60 })
  register(tour, players, all)
  assertTrue(tour:Start())
  local recs = tour:Pairings(1)
  assertTrue(waitFor(all, function() return started(players, recs) end), "round 1 started")

  asAddon(org, function(out)
    DeltaChess:FollowTournament(tour)
    DeltaChess:ShowTournament()

    -- Board 1: each player ends the game with a win for themselves.
    local w1, b1 = gamesFor(players, recs[1].p)
    w1:Finish("1-0", "mate")
    b1:Finish("0-1", "mate")
    assertTrue(waitFor(all, function() return #DeltaChess:TournamentAlerts() > 0 end), "no alert")
    local alert = DeltaChess:TournamentAlerts()[1]
    assertEq(alert.kind, "mismatch")
    assertEq(alert.text, string.format("Round 1, board 1: the players disagree: %s says 1-0, %s says 0-1. Decide the result.",
      DeltaChess:TournamentPlayerName(tour, recs[1].white), DeltaChess:TournamentPlayerName(tour, recs[1].black)))
    assertTrue(A.printedLine(out, "Tournament alert:|r Round 1, board 1: the players disagree"), "printed")
    local alertLine = DeltaChess.TournamentWindow.frame.alert
    assertTrue(alertLine:IsShown(), "the alert line shows")
    assertEq(alertLine.text:GetText(), "1 alert: " .. alert.text)

    -- Board 2: White ends it and Black is gone without a word. After 90
    -- seconds the one report counts, and the organizer hears so.
    local w2, b2 = gamesFor(players, recs[2].p)
    local gone
    for _, client in ipairs(players) do
      if client.chess.games[b2.id] == b2 then gone = client end
    end
    A.W.dropClient(gone)
    local left = {}
    for _, client in ipairs(all) do
      if client ~= gone then left[#left + 1] = client end
    end
    w2:Finish("1-0", "mate")
    assertTrue(waitFor(left, function() return tour:Game(recs[2].p).result ~= nil end, 120), "single report taken")
    local alerts = DeltaChess:TournamentAlerts()
    assertEq(#alerts, 2)
    assertEq(alerts[1].kind, "single")
    assertTrue(alerts[1].text:find("^Round 1, board 2: 1%-0 taken from .+'s report alone") ~= nil, alerts[1].text)

    -- The alert line opens that board in the grid, which shows the alerts
    -- and marks the cell.
    alertLine:GetScript("OnClick")()
    local grid = DeltaChess.ProctorGrid
    assertEq(grid.selected, recs[2].p)
    assertEq(grid.frame.alertText:GetText(), "2 alerts. " .. alerts[1].text)
    assertEq(grid.frame.cells.rows[1].marker:GetText(), "Results disagree")

    -- Ruling board 1 settles its alert.
    grid:Select(recs[1].p)
    click(gridAction("adjudicate:1-0"))
    advance(left, 2)
    alerts = DeltaChess:TournamentAlerts()
    assertEq(#alerts, 1)
    assertEq(alerts[1].kind, "single")
    click(grid.frame.clearBtn)
    assertEq(#DeltaChess:TournamentAlerts(), 0)
    assertFalse(alertLine:IsShown())

    -- Round 2: the player who left does not show. The one who came wins by
    -- forfeit, and the organizer is told.
    assertTrue(waitFor(left, function() return tour:Phase() == "between" end), "round 1 over")
    click(windowButton("round"))
    assertTrue(waitFor(left, function() return A.printedLine(out, "did not start in time") end, 150), "no no-show alert")
    assertTrue(A.printedLine(out, "Decided by forfeit."), "forfeit")

    -- The proctor's player actions: the no-show was withdrawn and comes back;
    -- a player added by name gets a bye in the round under way.
    local function rowAction(n)
      DeltaChess.TournamentWindow:Refresh()
      for _, row in ipairs(DeltaChess.TournamentWindow.frame.standings.pool.rows) do
        if row:IsShown() and row.item.n == n then return row.action end
      end
    end
    local goneN = tour:NumberOf(gone.session:Me())
    local action = rowAction(goneN)
    assertEq(action:GetText(), "Reinstate")
    click(action)
    assertFalse(DeltaChess:TournamentEntry(tour, goneN).withdrawn, "reinstated")
    local addBox = DeltaChess.TournamentWindow.frame.addBox
    addBox:SetText("Newcomer-Stormrage")
    addBox:GetScript("OnEnterPressed")(addBox)
    assertEq(addBox:GetText(), "", "added by name")
    local added = tour:NumberOf("Newcomer-Stormrage")
    action = rowAction(added)
    assertEq(action:GetText(), "Bye")
    click(action)
    assertEq(tour:Byes(2)[1], added)
    assertEq(rowAction(added):GetText(), "Withdraw")
  end)
end)

-- The end and reloads ---------------------------------------------------------------------

test("the end of an event saves a short summary to the history", function()
  local org, players, all = people(3)
  local tour = create(org, all, { format = "swiss", title = "Quick Swiss", clock = "5+3", rounds = 1 })
  register(tour, players, all)
  assertTrue(tour:Start())
  local rec = tour:Pairings(1)[1]
  assertTrue(waitFor(all, function() return started(players, { rec }) end), "the game started")
  local winner = playerOf(players, rec.white)

  local db = A.newDb()
  asAddon(winner, function(out)
    playing(winner, out, function()
      local mine = winner.chess:Tournament()
      DeltaChess:FollowTournament(mine)
      local white, black = gamesFor(players, rec.p)
      finish(all, white, black, "white")
      assertTrue(waitFor(all, function() return mine:Phase() == "done" end, 60), "the event ended")
      assertTrue(A.printedLine(out, "The tournament is over. You finished 1st of 3 with 1 point. A summary is in your history."),
        A.lastPrinted(out))
      local frame = DeltaChess.TournamentWindow.frame
      assertTrue(frame:IsShown(), "the final standings show")
      assertTrue(frame.status:GetText():find("^Finished%. .+ wins with 1 point%.$") ~= nil, frame.status:GetText())

      -- One summary, however often the end is heard. It is the first row of
      -- the History list.
      DeltaChess:SaveTournamentSummary(mine)
      local count = 0
      for _ in pairs(db.tournamentHistory) do count = count + 1 end
      assertEq(count, 1)
      local menu = { scrollChild = A.widget({ "emptyText" }), historyScroll = A.widget() }
      DeltaChess.frames.mainMenu = menu
      A.withFields(DeltaChess, { UpdateProfileBar = noop }, function() DeltaChess:RefreshMainMenuContent() end)
      local row = menu.scrollChild.rowPool.rows[1]
      assertEq(row.info:GetText(), "Tournament: Quick Swiss")
      assertEq(row.settingsText:GetText(), "|cFFAAAAAASwiss | 5+3 | 1 rounds | 3 players|r")
      assertTrue(row.statusText:GetText():find("^1%. .+ 1 · ") ~= nil, row.statusText:GetText())
      assertTrue(row.statusText:GetText():find("You: 1st, 1 point", 1, true) ~= nil, row.statusText:GetText())
      assertFalse(row.pgnBtn:IsShown())
      row.deleteBtn:GetScript("OnClick")()
      assertEq(db.tournamentHistory[tour:Id()], nil)
    end)
  end, db)
end)

-- The tournament window's state, for comparing before and after a reload.
local function windowState()
  local frame = DeltaChess.TournamentWindow.frame
  local buttons = {}
  for _, button in ipairs(frame.buttons) do
    if button:IsShown() then buttons[#buttons + 1] = button.key end
  end
  return {
    shown = frame:IsShown(),
    header = frame.header:GetText(),
    status = frame.status:GetText(),
    mine = frame.mine:GetText(),
    standings = #rowTexts(frame.standings),
    buttons = table.concat(buttons, " "),
  }
end

test("after a reload the tournament comes back as it was for organizer, player and watcher", function()
  local org, players, all = people(3)
  local watcher = A.addonClient("watch", "Watc")
  all[#all + 1] = watcher
  local tour = create(org, all, { format = "swiss", clock = "5+3", rounds = 3 })
  register(tour, players, all)
  assertTrue(watcher.chess:JoinTournament(watcher.session:GetLobby(tour:LobbyId()), { watch = true }) ~= nil)
  advance(all, 3)
  assertTrue(tour:Start())
  local recs = tour:Pairings(1)
  assertTrue(waitFor(all, function() return started(players, recs) end), "round 1 started")
  advance(all, 3)
  local byeClient = playerOf(players, tour:Byes(1)[1])

  -- Each one's window as it was before the reload. The organizer also has
  -- the grid open and an alert.
  local states, dbs = {}, {}
  local function before(client, role, extra)
    dbs[role] = A.newDb()
    asAddon(client, function()
      DeltaChess:FollowTournament(client.chess:Tournament())
      DeltaChess:ShowTournament()
      if extra then extra() end
      DeltaChess.TournamentWindow:Refresh()
      states[role] = windowState()
      DeltaChess:SaveChessSession()
    end, dbs[role])
  end
  before(org, "organizer", function()
    tour:Emit("noshow", recs[1], { recs[1].black })
    DeltaChess:ShowProctorGrid()
  end)
  before(byeClient, "player")
  before(watcher, "watcher")
  assertEq(states.player.mine, "You have a bye this round.")
  assertEq(states.watcher.buttons, "leave")

  -- /reload: each client starts over from its saved variables.
  local function reload(client, role, check)
    A.W.dropClient(client)
    local fresh = A.addonClient(client.id, client.unit)
    for i, other in ipairs(all) do
      if other == client then all[i] = fresh end
    end
    asAddon(fresh, function()
      DeltaChess:RestoreChessSession()
      local again = DeltaChess:RestoreTournament()
      assertTrue(again ~= nil, role .. ": the tournament came back")
      assertEq(again:Role(), role)
      advance(all, 5)
      DeltaChess.TournamentWindow:Refresh()
      for key, value in pairs(states[role]) do
        assertEq(windowState()[key], value, role .. ": " .. key)
      end
      if check then check() end
    end, dbs[role])
  end
  reload(org, "organizer", function()
    assertTrue(DeltaChess.ProctorGrid.frame:IsShown(), "the grid is open again")
    local alerts = DeltaChess:TournamentAlerts()
    assertEq(#alerts, 1, "the alert was kept")
    assertEq(alerts[1].kind, "noshow")
    assertTrue(DeltaChess.TournamentWindow.frame.alert:IsShown())
  end)
  reload(byeClient, "player")
  reload(watcher, "watcher", function()
    -- A window closed before the reload stays closed after it.
    DeltaChess.TournamentWindow:Close()
  end)
  assertEq(dbs.watcher.tournament.shown, false)
end)
