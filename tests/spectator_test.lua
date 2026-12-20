--[[
  Spectator tests: allowing spectators from a challenge, the ask button,
  popup and watcher list in the game window, the Watch list, and the window
  that follows a watched game.
  Run with: lua5.1 Libs/LibUnitWow/run.lua --no-toc
]]

local Test = require("test")
local A = dofile("tests/addon_world.lua")
Test.load("Spectate.lua")
Test.load("SpectatorWindow.lua")
Test.load("Tournament.lua")

local DeltaChess = A.DeltaChess
local assertEq = Test.assertEq
local assertTrue = Test.assertTrue
local assertFalse = Test.assertFalse
local advance = A.advance

-- A client whose chess addon has no spectator support.
local function oldClient(id, unit)
  return A.W.newClient({ id = id, unit = unit, name = "OldChess", options = { "clock", "draw", "pause" } })
end

-- The game window's spectator panel, as Windows.xml declares it.
local function gameWindow(gameId)
  local panel = A.widget({ "askButton", "offButton", "listToggle", "names" })
  panel.listToggle.label = A.widget()
  local rightPanel = { spectatorPanel = panel, tournamentPanel = A.widget({ "info", "berserkButton" }) }
  local frame = { gameId = gameId, rightPanel = rightPanel, historyBg = A.widget(), historyBaseHeight = 440 }
  DeltaChess.UI:WireSpectatorPanel(frame)
  return frame, panel
end

-- ChessSpectatorFrame, as Windows.xml declares it.
local function spectatorFrame()
  local frame = A.widget({ "TitleText", "CloseButton", "flipButton", "boardContainer", "topBar", "bottomBar", "banner" })
  for _, bar in ipairs({ frame.topBar, frame.bottomBar }) do
    for _, key in ipairs({ "bg", "nameText", "timeDisplay", "capturedContainer" }) do bar[key] = A.widget() end
  end
  frame.banner.bg, frame.banner.text = A.widget(), A.widget()
  local history = A.widget({ "historyBg", "label", "scrollFrame" })
  history.scrollFrame.scrollChild = A.widget({ "historyText" })
  frame.rightPanel = { history = history, statusLabel = A.widget(), leaveButton = A.widget() }
  frame:Hide()
  return frame
end
A.extraGlobals.ChessSpectatorFrame = spectatorFrame
A.extraFields.watchView = A.NIL

-- Give the addon the board and binding a started network game has.
local function adopt(game, white, black)
  local board = DeltaChess.CreateGameBoard(game.id, white, black, { useClock = false }, { playerColor = game.color })
  DeltaChess.StoreBoard(game.id, board)
  DeltaChess.netGames[game.id] = game
  DeltaChess:BindNetworkGame(game)
end

Test.suite("Spectators", "spectators")

A.test("a challenge with spectators reaches only an opponent that supports them", function()
  local alice, bob, carol = A.addonClient("alice", "Alice"), oldClient("bob", "Bob"), A.addonClient("carol", "Carol")
  local clients = { alice, bob, carol }
  advance(clients, 0.5)
  local carolGame
  carol.chess:OnChallenge(function(offer) offer:Accept() end)
  carol.chess:OnGame(function(game) carolGame = game end)
  bob.chess:OnChallenge(function(offer) offer:Accept() end)

  A.asAddon(alice, function(out)
    DeltaChess:SendChallenge({ opponent = "Bob", challengerColor = "white", allowSpectators = true, ranked = false })
    advance(clients, 3)
    local text = A.lastPrinted(out)
    assertTrue(text:find("Opponent does not support spectators.", 1, true) ~= nil, text)
    assertTrue(text:find("Untick Allow spectators", 1, true) ~= nil, text)

    DeltaChess:SendChallenge({ opponent = "Carol", challengerColor = "white", allowSpectators = true, ranked = false })
    advance(clients, 3)
  end)
  assertTrue(carolGame ~= nil, "the game with spectators started")
  assertTrue(carolGame.spectators, "spectators are on from the start")
end)

A.test("the ask button allows one ask per game, also after a reload", function()
  local alice, bob = A.addonClient("alice", "Alice"), A.addonClient("bob", "Bob")
  local clients = { alice, bob }
  local mine, theirs = A.startGame(clients, alice, bob)
  local asks = 0
  theirs:OnSpectatorOffer(function(offer)
    asks = asks + 1
    offer:Decline()
  end)

  local db = A.newDb()
  A.asAddon(alice, function(out)
    adopt(mine, "Alice", "Bob")
    local frame, panel = gameWindow(mine.id)
    DeltaChess.UI.activeFrame = frame
    DeltaChess.UI:UpdateSpectatorPanel(frame)
    assertTrue(panel:IsShown())
    assertEq(panel.askButton:GetText(), "Allow spectators")
    assertTrue(panel.askButton:IsEnabled())
    assertFalse(panel.offButton:IsShown())
    assertEq(panel.listToggle.label:GetText(), "+ Spectators (0)")
    assertEq(frame.historyBg:GetHeight(), 440 - 48, "the move list makes room for the panel")

    panel.askButton:GetScript("OnClick")()
    assertEq(panel.askButton:GetText(), "Asked")
    assertFalse(panel.askButton:IsEnabled(), "disabled while the ask is out")
    advance(clients, 3)
    assertEq(asks, 1)
    assertEq(A.lastPrinted(out), "Opponent declined spectators.")
    assertEq(panel.askButton:GetText(), "Asked")
    assertFalse(panel.askButton:IsEnabled(), "still disabled after the answer")

    -- A second ask sends nothing.
    DeltaChess:RequestSpectators(mine.id)
    advance(clients, 3)
    assertEq(asks, 1)
    assertEq(A.lastPrinted(out), "You already asked for spectators in this game.")
  end, db)

  -- /reload: the client starts over and the addon restores its saved session.
  A.W.dropClient(alice)
  local again = A.addonClient("alice", "Alice")
  clients = { again, bob }
  A.asAddon(again, function()
    DeltaChess:RestoreChessSession()
    local frame, panel = gameWindow(mine.id)
    DeltaChess.UI:UpdateSpectatorPanel(frame)
    assertEq(panel.askButton:GetText(), "Asked")
    assertFalse(panel.askButton:IsEnabled(), "the one ask is used up after a reload")
    DeltaChess:RequestSpectators(mine.id)
    advance(clients, 3)
    assertEq(asks, 1, "nothing is sent after the reload either")
  end, db)
end)

A.test("the opponent's ask shows a popup, the list fills, and spectators can be turned off", function()
  local alice, bob, carol = A.addonClient("alice", "Alice"), A.addonClient("bob", "Bob"), A.addonClient("carol", "Carol")
  local clients = { alice, bob, carol }
  local mine, theirs = A.startGame(clients, alice, bob)

  A.asAddon(alice, function(out)
    adopt(mine, "Alice", "Bob")
    local frame, panel = gameWindow(mine.id)
    DeltaChess.UI.activeFrame = frame

    local answered
    theirs:OfferSpectators(function(ok) answered = ok end)
    advance(clients, 2)
    assertEq(#out.popups, 1)
    assertEq(out.popups[1].name, "CHESS_SPECTATOR_REQUEST")
    StaticPopupDialogs.CHESS_SPECTATOR_REQUEST.OnAccept(nil, out.popups[1].data)
    advance(clients, 2)
    assertEq(answered, true)
    assertTrue(mine.spectators and theirs.spectators)
    assertTrue(A.printedLine(out, "Spectators can watch this game."))
    assertEq(panel.askButton:GetText(), "Spectators on")
    assertFalse(panel.askButton:IsEnabled())
    assertTrue(panel.offButton:IsShown())

    -- Carol starts watching; the list in the game window follows.
    local games = carol.chess:Games()
    assertEq(#games, 1)
    assertTrue(carol.chess:Watch(games[1]) ~= nil)
    advance(clients, 4)
    assertEq(panel.listToggle.label:GetText(), "+ Spectators (1)")
    assertFalse(panel.names:IsShown(), "collapsed until opened")
    panel.listToggle:GetScript("OnClick")()
    assertEq(panel.listToggle.label:GetText(), "- Spectators (1)")
    assertEq(panel.names:GetText(), "Carol")
    assertEq(frame.historyBg:GetHeight(), 440 - 48 - 17, "one name line more")

    -- Either player turns spectators off, without asking.
    panel.offButton:GetScript("OnClick")()
    assertFalse(mine.spectators)
    advance(clients, 2)
    assertFalse(theirs.spectators)
    assertTrue(A.printedLine(out, "Spectators are turned off for this game."))
    assertEq(panel.askButton:GetText(), "Allow spectators", "Alice has not used her ask")
    assertTrue(panel.askButton:IsEnabled())
    assertFalse(panel.offButton:IsShown())
    assertEq(panel.listToggle.label:GetText(), "+ Spectators (0)")
  end)
end)

A.test("the controls explain an opponent without spectators and stay off computer games", function()
  local alice, bob = A.addonClient("alice", "Alice"), oldClient("bob", "Bob")
  local mine = A.startGame({ alice, bob }, alice, bob)
  A.asAddon(alice, function()
    adopt(mine, "Alice", "Bob")
    local frame, panel = gameWindow(mine.id)
    DeltaChess.UI:UpdateSpectatorPanel(frame)
    assertEq(panel.askButton:GetText(), "Not supported")
    assertFalse(panel.askButton:IsEnabled())

    local computer, computerPanel = gameWindow("computer-game")
    DeltaChess.UI:UpdateSpectatorPanel(computer)
    assertFalse(computerPanel:IsShown())
    assertEq(computer.historyBg:GetHeight(), 440, "the move list keeps its full height")
  end)
end)

-- Watching -----------------------------------------------------------------------------

-- Alice hosts and plays white against Bob, with spectators on and a clock.
local function spectatedGame(clients, alice, bob)
  return A.startGame(clients, alice, bob, { color = "white", clock = "10+0", spectate = true })
end

local function play(clients, game, uci, times)
  local ok
  game:Move(uci, times, function(got) ok = got end)
  A.waitFor(clients, function() return ok ~= nil end, 10)
  assertEq(ok, true, "move " .. uci)
  -- The mover broadcasts once the accept arrives. Let that reach the watchers.
  advance(clients, 1)
end

-- The addon watches the only listed game and waits for the snapshot.
local function watchListedGame(clients)
  local games = DeltaChess.chess:Games()
  assertEq(#games, 1)
  local view = DeltaChess:WatchGame(games[1])
  assertTrue(view ~= nil, "watch failed")
  assertTrue(A.waitFor(clients, function() return view.synced end, 10), "no snapshot")
  return view, ChessSpectatorFrame
end

local function fenAfter(moves)
  local board = LibStub("DeltachessFramework-1.0").Board.New()
  for uci in moves:gmatch("%S+") do board:MakeMoveUci(uci) end
  return board:GetFen()
end

A.test("the watch window follows a snapshot, then moves, then a gap and a resync", function()
  local alice, bob, carol = A.addonClient("alice", "Alice"), A.addonClient("bob", "Bob"), A.addonClient("carol", "Carol")
  local clients = { alice, bob, carol }
  local white, black = spectatedGame(clients, alice, bob)
  play(clients, white, "e2e4", { hostTime = 9.75, opponentTime = 10 })
  play(clients, black, "c7c5", { hostTime = 9.75, opponentTime = 9.5 })

  A.asAddon(carol, function(out, db)
    local view, window = watchListedGame(clients)
    assertTrue(window:IsShown(), "the window opened")
    assertEq(DeltaChess.UI.activeFrame, false, "the game window is left alone")
    assertEq(db.watching.lobbyId, view.lobbyId)

    -- The snapshot: two moves, white to move, both clocks.
    assertEq(window.TitleText:GetText(), "Watching: Alice vs Bob")
    assertEq(window.bottomBar.nameText:GetText(), "Alice")
    assertEq(window.topBar.nameText:GetText(), "Bob")
    assertEq(view.board:GetFen(), fenAfter("e2e4 c7c5"))
    assertEq(window.rightPanel.statusLabel:GetText(), "White to move, move 2")
    assertTrue(window.historyInfo.historyText:GetText():find("c5", 1, true) ~= nil)
    assertEq(window.bottomBar.timeDisplay:GetText(), "|cFFFFFF0009:45|r", "White's clock runs")
    assertEq(window.topBar.timeDisplay:GetText(), "|cFFFFFFFF09:30|r")
    advance(clients, 5)
    assertEq(view:ClockSeconds("white"), 580)
    assertEq(view:ClockSeconds("black"), 570, "only the side to move loses time")
    assertEq(#out.timers.tickers, 1, "one clock ticker")

    -- Moves as they are played.
    play(clients, white, "g1f3", { hostTime = 9.5, opponentTime = 9.5 })
    assertEq(view.ply, 3)
    assertEq(window.rightPanel.statusLabel:GetText(), "Black to move, move 2")

    -- A lost feed message leaves a gap. The next move pulls a snapshot,
    -- which is the only way the lost move can show.
    local ns = carol.lib._ns
    local deliver = ns.onFeed
    ns.onFeed = function(chess, player, message, lobby)
      if message.kind == "move" and message.ply == 4 then return end
      return deliver(chess, player, message, lobby)
    end
    play(clients, black, "d7d6", { hostTime = 9.5, opponentTime = 9.25 })
    assertEq(view.ply, 3, "nothing shown for the lost move")
    ns.onFeed = deliver
    play(clients, white, "d2d4", { hostTime = 9.25, opponentTime = 9.25 })
    advance(clients, 3)
    assertEq(view.ply, 5)
    assertEq(view.board:GetFen(), fenAfter("e2e4 c7c5 g1f3 d7d6 d2d4"))
    assertEq(window.rightPanel.statusLabel:GetText(), "Black to move, move 3")

    -- Flip puts Black at the bottom, and is remembered for a reload.
    window.flipButton:GetScript("OnClick")()
    assertEq(window.bottomBar.nameText:GetText(), "Bob")
    assertEq(window.topBar.nameText:GetText(), "Alice")
    assertTrue(db.watching.flipped)
  end)
end)

A.test("the end banner shows the result, and a watched game never reaches ChessDB.games", function()
  local alice, bob, carol = A.addonClient("alice", "Alice"), A.addonClient("bob", "Bob"), A.addonClient("carol", "Carol")
  local clients = { alice, bob, carol }
  local white, black = spectatedGame(clients, alice, bob)

  A.asAddon(carol, function(_, db)
    local view, window = watchListedGame(clients)
    play(clients, white, "e2e4", { hostTime = 9.75, opponentTime = 10 })
    play(clients, black, "e7e5", { hostTime = 9.75, opponentTime = 9.75 })
    assertFalse(window.banner:IsShown())

    white:Resign()
    advance(clients, 2)
    assertTrue(window.banner:IsShown())
    assertEq(window.banner.text:GetText(), "Game over. Bob wins by resignation.")
    assertEq(window.rightPanel.statusLabel:GetText(), "0-1")
    assertFalse(view:ClockRunning(), "clocks stop at the result")

    -- The game's lobby closes a few seconds later. The result stays up.
    advance(clients, 10)
    assertTrue(view.ended ~= nil)
    assertEq(window.banner.text:GetText(), "Game over. Bob wins by resignation.")
    assertEq(window.rightPanel.leaveButton:GetText(), "Close")

    -- Nothing about the watched game was kept as one of ours.
    assertEq(next(db.games), nil)
    assertEq(next(db.history), nil)
    assertEq(next(DeltaChess.netGames), nil)
    assertEq(next(carol.chess.games or {}), nil)

    window.rightPanel.leaveButton:GetScript("OnClick")()
    assertFalse(window:IsShown())
    assertEq(DeltaChess.watchView, nil)
    assertEq(db.watching, nil, "nothing to watch again after a reload")
  end)
end)

A.test("the banner says so when the players turn spectators off", function()
  local alice, bob, carol = A.addonClient("alice", "Alice"), A.addonClient("bob", "Bob"), A.addonClient("carol", "Carol")
  local clients = { alice, bob, carol }
  local white, black = spectatedGame(clients, alice, bob)

  A.asAddon(carol, function()
    local view, window = watchListedGame(clients)
    play(clients, white, "d2d4", { hostTime = 9.75, opponentTime = 10 })
    black:SpectatorsOff()
    advance(clients, 2)
    assertEq(window.banner.text:GetText(), "Spectating ended. The players turned spectators off.")
    assertEq(window.rightPanel.statusLabel:GetText(), "Spectating ended")
    assertEq(window.rightPanel.leaveButton:GetText(), "Close")
    assertFalse(view:ClockRunning())
  end)
end)

A.test("a player whose own game has spectators is told why they cannot watch", function()
  local alice, bob = A.addonClient("alice", "Alice"), A.addonClient("bob", "Bob")
  local carol, dave = A.addonClient("carol", "Carol"), A.addonClient("dave", "Dave")
  local clients = { alice, bob, carol, dave }
  local mine = spectatedGame(clients, alice, bob)
  A.startGame(clients, carol, dave, { color = "white", spectate = true })
  A.asAddon(alice, function(out)
    adopt(mine, "Alice", "Bob")
    local other
    for _, lobby in ipairs(DeltaChess.chess:Games()) do
      if lobby:Info().game.id ~= mine.id then other = lobby end
    end
    assertTrue(other ~= nil, "Carol's game is listed")
    assertEq(DeltaChess:WatchGame(other), nil)
    assertEq(A.lastPrinted(out), "|cFFFF0000You can watch other games once your own game with spectators ends.|r")
    assertEq(DeltaChess.watchView, nil)
  end)
end)

A.test("a watched game opens again after a reload", function()
  local alice, bob, carol = A.addonClient("alice", "Alice"), A.addonClient("bob", "Bob"), A.addonClient("carol", "Carol")
  local clients = { alice, bob, carol }
  local white, black = spectatedGame(clients, alice, bob)
  local db = A.newDb()
  A.asAddon(carol, function()
    local _, window = watchListedGame(clients)
    play(clients, white, "e2e4", { hostTime = 9.75, opponentTime = 10 })
    window.flipButton:GetScript("OnClick")()
    DeltaChess:SaveChessSession()
  end, db)

  A.W.dropClient(carol)
  local again = A.addonClient("carol", "Carol")
  clients = { alice, bob, again }
  A.asAddon(again, function()
    DeltaChess:RestoreChessSession()
    DeltaChess:RestoreWatch()
    local view = DeltaChess.watchView
    assertTrue(view ~= nil, "watching again")
    assertTrue(ChessSpectatorFrame:IsShown())
    assertTrue(view.flipped, "the flip is kept")
    assertTrue(A.waitFor(clients, function() return view.synced end, 10))
    assertEq(view.ply, 1)
    play(clients, black, "e7e5", { hostTime = 9.75, opponentTime = 9.75 })
    assertEq(view.ply, 2)
    assertEq(next(db.games), nil)
  end, db)
end)

-- The Watch list ----------------------------------------------------------------------

-- The main menu's Play panel in Watch mode, as Windows.xml declares it.
local function watchMenu()
  return {
    activeTab = "play",
    playState = { mode = "watch" },
    playPanel = { modeWatch = A.widget() },
    watchArea = { gamesScroll = A.widget(), scrollChild = A.widget({ "emptyText" }) },
  }
end

A.test("the Watch list comes from Games() and reuses its rows", function()
  local alice, bob, carol = A.addonClient("alice", "Alice"), A.addonClient("bob", "Bob"), A.addonClient("carol", "Carol")
  local dave, erin = A.addonClient("dave", "Dave"), A.addonClient("erin", "Erin")
  local clients = { alice, bob, carol, dave, erin }
  local white = spectatedGame(clients, alice, bob)
  A.startGame(clients, dave, erin, { color = "white" })  -- no spectators: not listed

  -- A player sees their own game without a Watch button.
  A.asAddon(bob, function()
    DeltaChess.netGames = bob.chess.games  -- as BindNetworkGame keeps them
    DeltaChess.frames.mainMenu = watchMenu()
    DeltaChess:RefreshGamesPanel()
    local row = DeltaChess.frames.mainMenu.watchArea.scrollChild.rowPool.rows[1]
    assertEq(row.info:GetText(), "Alice vs Bob · 10+0 · 0 watching")
    assertFalse(row.joinBtn:IsShown())
    assertEq(DeltaChess.frames.mainMenu.playPanel.modeWatch:GetText(), "Watch (0)")
  end)

  A.asAddon(carol, function()
    local menu = watchMenu()
    DeltaChess.frames.mainMenu = menu
    local child = menu.watchArea.scrollChild
    for _ = 1, 30 do DeltaChess:RefreshGamesPanel() end
    local pool = child.rowPool
    assertEq(A.shownRows(pool), 1)
    assertEq(A.created.DeltaChessLobbyRowTemplate, 1, "rows are reused")
    assertTrue(pool.rows[1].joinBtn:IsShown())
    assertEq(pool.rows[1].joinBtn:GetText(), "Watch")
    assertEq(menu.playPanel.modeWatch:GetText(), "Watch (1)")

    -- Watch from the list. The row then counts Carol and reads Open.
    pool.rows[1].joinBtn:GetScript("OnClick")()
    advance(clients, 4)
    assertTrue(DeltaChess.watchView.synced, "watching from the list")
    DeltaChess:RefreshGamesPanel()
    assertEq(pool.rows[1].info:GetText(), "Alice vs Bob · 10+0 · 1 watching")
    assertEq(pool.rows[1].joinBtn:GetText(), "Open")

    -- A second game allows spectators: one more row.
    A.startGame(clients, erin, dave, { color = "black", spectate = true })
    advance(clients, 2)
    DeltaChess:RefreshGamesPanel()
    assertEq(A.shownRows(pool), 2)
    assertEq(A.created.DeltaChessLobbyRowTemplate, 2)

    -- Games end and their lobbies close: the list empties, no rows are made.
    white:Resign()
    for _, game in pairs(erin.chess.games) do game:Resign() end
    advance(clients, 10)
    DeltaChess:RefreshGamesPanel()
    assertEq(A.shownRows(pool), 0)
    assertTrue(child.emptyText:IsShown())
    assertEq(A.created.DeltaChessLobbyRowTemplate, 2)
    assertEq(menu.playPanel.modeWatch:GetText(), "Watch (0)")
  end)
end)

A.test("games in progress are listed under Watch, not with the open lobbies", function()
  local alice, bob, carol = A.addonClient("alice", "Alice"), A.addonClient("bob", "Bob"), A.addonClient("carol", "Carol")
  spectatedGame({ alice, bob, carol }, alice, bob)
  A.asAddon(carol, function()
    local quick = { lobbiesScroll = A.widget(), scrollChild = A.widget({ "emptyText" }) }
    DeltaChess.frames.mainMenu = { quickArea = quick }
    assertEq(#DeltaChess.chess:Lobbies(), 1)
    DeltaChess:RefreshLobbiesPanel()
    assertEq(A.shownRows(quick.scrollChild.rowPool), 0)
    assertTrue(quick.scrollChild.emptyText:IsShown())
    assertEq(DeltaChess:CountOpenLobbies(), 0)
  end)
end)
