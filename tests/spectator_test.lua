--[[
  Spectator tests: allowing spectators from a challenge.
  Run with: lua5.1 Libs/LibUnitWow/run.lua --no-toc
]]

local Test = require("test")
local A = dofile("tests/addon_world.lua")

local DeltaChess = A.DeltaChess
local assertTrue = Test.assertTrue
local advance = A.advance

-- A client whose chess addon has no spectator support.
local function oldClient(id, unit)
  return A.W.newClient({ id = id, unit = unit, name = "OldChess", options = { "clock", "draw", "pause" } })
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
