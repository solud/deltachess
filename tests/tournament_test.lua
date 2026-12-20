--[[
  Tournament tests: the Tournaments list, joining, the create panel, the
  tournament window for organizer, players and watchers.
  Run with: lua5.1 Libs/LibUnitWow/run.lua --no-toc
  The clients have LibChessTournament from Libs/. Without it, or with a
  LibMultiplayer that has no Tag or raw lane, the tests say they were skipped.
]]

local Test = require("test")
local A = dofile("tests/addon_world.lua")
for _, file in ipairs({ "Spectate.lua", "SpectatorWindow.lua", "Tournament.lua", "TournamentWindow.lua" }) do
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

A.extraFields.watchView = A.NIL
A.extraFields.tournament = A.NIL
A.extraFields.tourRemovers = A.NIL
A.extraFields.poolSince = A.NIL

-- The addon bound to a client, with its tournament windows made afresh.
-- Afterwards it no longer hears the tournament, as if that client were gone.
local function asAddon(client, fn, db)
  A.withFields(DeltaChess.TournamentWindow, { frame = A.NIL }, function()
    A.withFields(DeltaChess.TournamentCreate, { frame = A.NIL, form = A.NIL }, function()
      A.asAddon(client, function(out, saved)
        fn(out, saved)
        for _, remove in ipairs(DeltaChess.tourRemovers or {}) do remove() end
      end, db)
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

-- The shown button for a key among the window's buttons.
local function buttonFor(buttons, key)
  for _, button in ipairs(buttons) do
    if button.key == key and button:IsShown() then return button end
  end
end

local function windowButton(key)
  return buttonFor(DeltaChess.TournamentWindow.frame.buttons, key)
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

    StaticPopupDialogs.CHESS_TOURNAMENT_PASSWORD.OnAccept(typed("secret"), out.popups[1].data)
    assertTrue(waitFor(all, function() return tour:Count() == 1 end), "registered with the password")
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
