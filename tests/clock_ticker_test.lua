--[[
  Clock ticker tests: a board window redraws its clock from one ticker, however
  often UpdateBoard runs, and the ticker stops when the window hides or the
  game stops running.
  Run with: lua5.1 Libs/LibUnitWow/run.lua --no-toc
]]

local Test = require("test")

-- Loading UI.lua needs these to exist; each test swaps in its own C_Timer.
StaticPopupDialogs = StaticPopupDialogs or {}
C_Timer = C_Timer or { After = function() end }
CreateFrame = CreateFrame or function()
  return setmetatable({}, { __index = function() return function() end end })
end

Test.load("Libs/LibStub/LibStub.lua")
Test.loadXml("Libs/DeltachessFramework/lib.xml")
Test.load("DeltaChess.lua")
Test.load("EngineBridge.lua")
Test.load("UI.lua")

local DeltaChess = LibStub("DeltaChess-1.0")
local Framework = LibStub("DeltachessFramework-1.0")
local COLOR = Framework.Constants.COLOR

local function stub()
  return setmetatable({}, { __index = function() return function() end end })
end

-- Tickers only run when the test calls Tick. One-second After calls are the
-- old way of refreshing the clock, so they are counted.
local function fakeTimers()
  local timers = { tickers = {}, afters = 0 }
  function timers.NewTicker(_, callback)
    local ticker = { callback = callback }
    function ticker:Cancel() self.cancelled = true end
    table.insert(timers.tickers, ticker)
    return ticker
  end
  function timers.After(delay)
    if delay == 1 then timers.afters = timers.afters + 1 end
  end
  function timers:Live()
    local live = {}
    for _, t in ipairs(self.tickers) do
      if not t.cancelled then table.insert(live, t) end
    end
    return live
  end
  function timers:Tick()
    for _, t in ipairs(self:Live()) do t.callback() end
  end
  return timers
end

-- Run fn with fake timers and stubbed addon pieces, then put them back.
local function withTimers(fn)
  local saved = { C_Timer, DeltaChess.AI, DeltaChess.Sound, DeltaChess.MakeDraggable }
  local timers = fakeTimers()
  C_Timer = timers
  DeltaChess.AI = { MakeMove = function() end, PauseIfBoardClosed = function() end, IsComputersTurn = function() return false end }
  DeltaChess.Sound = { PlayInvalidMove = function() end, PlayMoveSound = function() end }
  DeltaChess.MakeDraggable = function() end
  local ok, err = pcall(fn, timers)
  C_Timer, DeltaChess.AI, DeltaChess.Sound, DeltaChess.MakeDraggable = saved[1], saved[2], saved[3], saved[4]
  if not ok then error(err, 0) end
end

-- A running computer game where we play white, and enough of a board frame
-- for UpdateBoard. frame.clockTexts collects what the clock showed.
local function setup(gameId)
  local board = Framework.Board.New()
  board:SetGameMeta("isVsComputer", true)
  board:SetPlayerColor(COLOR.WHITE)
  board:StartGame()
  DeltaChess.StoreBoard(gameId, board)
  local frame = { gameId = gameId, squares = {}, shown = true, clockTexts = {},
    myChessColor = COLOR.WHITE, opponentChessColor = COLOR.BLACK }
  function frame:IsShown() return self.shown end
  for _, sq in ipairs(Framework.Board.AllSquares()) do
    frame.squares[sq] = { bg = stub(), pieceTexture = stub(), CreateTexture = stub }
  end
  frame.playerClock = stub()
  frame.playerClock.SetText = function(_, text) table.insert(frame.clockTexts, text) end
  return board, frame
end

Test.suite("Clock ticker", "clock_ticker")

Test.test("repeated UpdateBoard calls leave one ticker, which redraws the clock", function()
  withTimers(function(timers)
    local _, frame = setup("tick1")
    for _ = 1, 25 do DeltaChess.UI:UpdateBoard(frame) end
    Test.assertEq(timers.afters, 0, "no one-second timer chains")
    Test.assertEq(#timers.tickers, 1)
    local drawn = #frame.clockTexts
    for _ = 1, 10 do timers:Tick() end
    Test.assertEq(#frame.clockTexts, drawn + 10, "one redraw per tick")
    Test.assertEq(#timers.tickers, 1)
  end)
end)

Test.test("pausing, ending, hiding or removing the game stops the ticker", function()
  withTimers(function(timers)
    local board, frame = setup("tick2")
    DeltaChess.UI:UpdateBoard(frame)
    board:PauseGame()
    DeltaChess.UI:UpdateBoard(frame)
    Test.assertEq(#timers:Live(), 0, "paused")

    board:ContinueGame()
    DeltaChess.UI:UpdateBoard(frame)
    DeltaChess.UI:UpdateBoard(frame)
    Test.assertEq(#timers:Live(), 1, "running again, once")
    frame.shown = false
    timers:Tick()
    Test.assertEq(#timers:Live(), 0, "hidden")

    frame.shown = true
    DeltaChess.UI:UpdateBoard(frame)
    board:SetGameMeta("_gameEndShown", true)  -- skip the end dialog, sound and history save
    board:Resign(COLOR.WHITE)
    timers:Tick()
    Test.assertEq(#timers:Live(), 0, "game over")

    local _, other = setup("tick3")
    DeltaChess.UI:UpdateBoard(other)
    DeltaChess.RemoveBoard("tick3")
    timers:Tick()
    Test.assertEq(#timers:Live(), 0, "game removed")
    Test.assertNil(other.clockTicker)
  end)
end)

Test.test("showing the board window starts the ticker and hiding it stops it", function()
  withTimers(function(timers)
    local board = setup("tick4")
    -- WireBoardFrame reaches deep into the window's XML children: any field
    -- is another such object, and calling one returns one too.
    local function auto()
      return setmetatable({}, {
        __index = function(t, k)
          local child = auto()
          rawset(t, k, child)
          return child
        end,
        __call = function() return auto() end,
      })
    end
    local window = setmetatable({ gameId = "tick4", shown = false, scripts = {}, hooks = {} }, getmetatable(auto()))
    function window:SetScript(name, fn) self.scripts[name] = fn end
    function window:HookScript(name, fn) self.hooks[name] = fn end
    function window:IsShown() return self.shown end
    local function fire(name)
      if window.scripts[name] then window.scripts[name](window) end
      if window.hooks[name] then window.hooks[name](window) end
    end
    DeltaChess.UI:WireBoardFrame(window)
    setmetatable(window, nil)  -- unset fields read as nil again, as on a real frame

    window.shown = true
    fire("OnShow")
    Test.assertEq(#timers:Live(), 1, "shown")
    window.shown = false
    fire("OnHide")
    Test.assertEq(#timers:Live(), 0, "hidden")

    -- Closing on our turn pauses a computer game; reopening resumes it first.
    Test.assertTrue(board:IsPaused())
    board:ContinueGame()
    window.shown = true
    fire("OnShow")
    fire("OnShow")
    Test.assertEq(#timers:Live(), 1, "shown again, still one")
  end)
end)
