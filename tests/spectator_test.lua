--[[
  Spectator tests: allowing spectators from a challenge, and the ask button,
  popup and watcher list in the game window.
  Run with: lua5.1 Libs/LibUnitWow/run.lua --no-toc
]]

local Test = require("test")
local A = dofile("tests/addon_world.lua")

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
  local frame = { gameId = gameId, rightPanel = { spectatorPanel = panel }, historyBg = A.widget(), historyBaseHeight = 440 }
  DeltaChess.UI:WireSpectatorPanel(frame)
  return frame, panel
end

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
