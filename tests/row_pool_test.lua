--[[
  Row pool tests: lists and the board reuse their rows and squares instead of
  creating new frames on every refresh (WoW never frees a frame), and still
  show the same thing.
  Run with: lua5.1 Libs/LibUnitWow/run.lua --no-toc
]]

local Test = require("test")

-- Loading the addon files needs these to exist; each test swaps in its own CreateFrame.
StaticPopupDialogs = StaticPopupDialogs or {}
C_Timer = C_Timer or { After = function() end }
CreateFrame = CreateFrame or function()
  return setmetatable({}, { __index = function() return function() end end })
end

Test.load("Libs/LibStub/LibStub.lua")
Test.loadXml("Libs/DeltachessFramework/lib.xml")
Test.load("DeltaChess.lua")
Test.load("RowPool.lua")
Test.load("EngineBridge.lua")
Test.load("Core.lua")
Test.load("MainMenu.lua")
Test.load("UI.lua")
Test.load("Tournament.lua")

local DeltaChess = LibStub("DeltaChess-1.0")
local Framework = LibStub("DeltachessFramework-1.0")
local COLOR = Framework.Constants.COLOR

-- Fake widgets ----------------------------------------------------------------

local noop = function() end

-- Named children each template gives its frames (parentKey in the XML)
local CHILDREN = {
  DeltaChessSquareButtonTemplate = { "bg", "checkIndicator", "pieceTexture", "highlight", "validMove" },
  DeltaChessLobbyRowTemplate = { "bg", "info", "joinBtn" },
  DeltaChessPlayerRowTemplate = { "label" },
  DeltaChessHistoryEntryTemplate = { "bg", "info", "dateText", "settingsText", "statusText",
    "resumeBtn", "resignBtn", "deleteBtn", "replayBtn", "pgnBtn" },
  DeltaChessPlayerListTemplate = { "TitleText", "statusText", "scrollFrame" },
  scrollChild = { "emptyText" },
}

local created, lastMade  -- template -> frames made, and the last one; reset by withWidgets

local function widget(template)
  local w = { shown = true, points = {}, alpha = 1 }
  function w:Show() self.shown = true end
  function w:Hide() self.shown = false end
  function w:SetShown(shown) self.shown = shown and true or false end
  function w:IsShown() return self.shown end
  function w:ClearAllPoints() self.points = {} end
  function w:SetPoint(...) table.insert(self.points, { ... }) end
  function w:SetText(text) self.text = text end
  function w:SetAlpha(a) self.alpha = a end
  function w:GetWidth() return 545 end
  function w:GetFrameLevel() return 10 end
  function w:CreateFontString()
    created.FontString = (created.FontString or 0) + 1
    return widget()
  end
  for _, key in ipairs(CHILDREN[template] or {}) do
    w[key] = widget()
  end
  if template == "DeltaChessPlayerListTemplate" then
    w.scrollFrame.scrollChild = widget()
  end
  -- Any other Widget API method is a no-op; unset fields stay nil
  return setmetatable(w, { __index = function(_, k)
    if type(k) == "string" and k:match("^%u") then return noop end
  end })
end

-- Replace fields of a table for the length of fn.
local function withFields(target, fields, fn)
  local saved = {}
  for k, v in pairs(fields) do
    saved[k] = rawget(target, k)
    target[k] = v
  end
  local ok, err = pcall(fn)
  for k in pairs(fields) do target[k] = saved[k] end
  if not ok then error(err, 0) end
end

-- Run fn with a CreateFrame that makes fake widgets and counts them.
local function withWidgets(fn)
  created, lastMade = {}, {}
  withFields(_G, {
    CreateFrame = function(_, _, _, template)
      created[template] = (created[template] or 0) + 1
      lastMade[template] = widget(template)
      return lastMade[template]
    end,
  }, fn)
end

local function shownRows(pool)
  local n = 0
  for _, row in ipairs(pool.rows) do
    if row:IsShown() then n = n + 1 end
  end
  return n
end

Test.suite("Row pool", "row_pool")

Test.test("rows come back in the same order, anchors cleared, and are only made when the list grows", function()
  local made = 0
  local pool = DeltaChess.RowPool.New(function()
    made = made + 1
    return widget()
  end)
  local first = { pool:Acquire(), pool:Acquire(), pool:Acquire() }
  first[1]:SetPoint("TOPLEFT", nil, "TOPLEFT", 0, -40)
  pool:ReleaseAll()
  Test.assertEq(shownRows(pool), 0, "released rows are hidden")
  local a, b = pool:Acquire(), pool:Acquire()
  Test.assertEq(a, first[1])
  Test.assertEq(b, first[2])
  Test.assertEq(#a.points, 0, "old anchors cleared")
  Test.assertTrue(a:IsShown())
  Test.assertFalse(first[3]:IsShown(), "the unused third row stays hidden")
  Test.assertEq(made, 3)
end)

Test.test("flipping the board reuses its squares and labels and lays them out like new", function()
  withWidgets(function()
    local frame = { boardContainer = widget(), flipBoard = false }
    DeltaChess.UI:RecreateBoardSquares(frame, true)
    local a1 = frame.squares.a1
    -- White at the bottom: a1 is bottom left (label column 20 wide, squares 50)
    Test.assertTableEq(a1.points[1], { "TOPLEFT", frame.boardContainer, "TOPLEFT", 20, -350 })

    -- Leave a square as a move animation and a premove would
    local e4 = frame.squares.e4
    e4.pieceTexture:SetAlpha(0)
    e4.premoveMark = widget()
    for i = 1, 51 do
      frame.flipBoard = (i % 2 == 1)
      DeltaChess.UI:RecreateBoardSquares(frame, true)
    end
    Test.assertEq(created.DeltaChessSquareButtonTemplate, 64)
    Test.assertEq(created.FontString, 16)
    Test.assertEq(frame.squares.a1, a1, "same frame for a1")
    Test.assertEq(#a1.points, 1, "one anchor, not stacked")
    Test.assertTableEq(a1.points[1], { "TOPLEFT", frame.boardContainer, "TOPLEFT", 370, 0 })
    Test.assertEq(e4.pieceTexture.alpha, 1, "piece visible again")
    Test.assertFalse(e4.premoveMark:IsShown(), "old premove mark hidden")
    local labels = frame.boardContainer.labelPool.rows
    Test.assertEq(labels[1].text, "1", "top rank label when flipped")
    Test.assertEq(labels[9].text, "h", "first file label when flipped")
  end)
end)

-- Computer games: Core.lua only sets its COLOR constants at PLAYER_LOGIN, and
-- the list reads them for games against other players.
local function newGame(id)
  local board = Framework.Board.New()
  board:SetGameMeta("id", id)
  board:SetGameMeta("isVsComputer", true)
  board:SetPlayerColor(COLOR.WHITE)
  board:StartGame()
  return board
end

Test.test("the games list reuses its rows, and a reused row switches its buttons", function()
  local scrollChild = widget("scrollChild")
  local db = { games = {}, history = {}, settings = {} }
  withWidgets(function()
    withFields(DeltaChess, {
      db = db,
      frames = { mainMenu = { scrollChild = scrollChild, historyScroll = widget() } },
      UpdateProfileBar = false,
      GetLocalPlayerInfo = function() return "Me-Realm", "Me-Realm" end,
    }, function()
      withFields(DeltaChess.UI, { FormatGameTitle = function(_, board) return board:GetGameMeta("id") end }, function()
        local g1, g2 = newGame("g1"), newGame("g2")
        db.games = { g1 = g1, g2 = g2 }
        for _ = 1, 40 do DeltaChess:RefreshMainMenuContent() end
        Test.assertEq(created.DeltaChessHistoryEntryTemplate, 2)
        Test.assertEq(shownRows(scrollChild.rowPool), 2)

        db.games = { g1 = g1 }
        DeltaChess:RefreshMainMenuContent()
        local row = scrollChild.rowPool.rows[1]
        Test.assertEq(shownRows(scrollChild.rowPool), 1, "removed game's row is hidden")
        Test.assertTrue(row.resumeBtn:IsShown())
        Test.assertFalse(row.deleteBtn:IsShown())
        g1:Resign(COLOR.BLACK)
        DeltaChess:RefreshMainMenuContent()
        Test.assertFalse(row.resumeBtn:IsShown())
        Test.assertTrue(row.deleteBtn:IsShown())
        Test.assertTrue(row.replayBtn:IsShown())
        Test.assertEq(#row.points, 1, "one anchor, not stacked")

        db.games = {}
        DeltaChess:RefreshMainMenuContent()
        Test.assertEq(shownRows(scrollChild.rowPool), 0)
        Test.assertTrue(scrollChild.emptyText:IsShown())
        db.games = { g2 = g2 }
        DeltaChess:RefreshMainMenuContent()
        Test.assertFalse(scrollChild.emptyText:IsShown())
        Test.assertEq(created.DeltaChessHistoryEntryTemplate, 2)
      end)
    end)
  end)
end)

local function lobby(title, mine)
  return {
    Title = function() return title end,
    Capacity = function() return 2 end,
    Count = function() return 1 end,
    IsMine = function() return mine or false end,
    HasPassword = function() return false end,
    Info = function() return {} end,
  }
end

Test.test("the lobby list reuses its rows and keeps join buttons right", function()
  local lobbies = {}
  local scrollChild = widget("scrollChild")
  withWidgets(function()
    withFields(DeltaChess, {
      frames = { mainMenu = { quickArea = { lobbiesScroll = widget(), scrollChild = scrollChild } } },
      Chess = function() return { Lobbies = function() return lobbies end } end,
    }, function()
      lobbies = { lobby("A"), lobby("B"), lobby("C") }
      for _ = 1, 30 do DeltaChess:RefreshLobbiesPanel() end
      Test.assertEq(created.DeltaChessLobbyRowTemplate, 3)
      Test.assertTrue(scrollChild.rowPool.rows[1].joinBtn:IsShown())

      lobbies = { lobby("Mine", true) }
      DeltaChess:RefreshLobbiesPanel()
      Test.assertEq(shownRows(scrollChild.rowPool), 1)
      Test.assertEq(scrollChild.rowPool.rows[1].info.text, "Mine")
      Test.assertFalse(scrollChild.rowPool.rows[1].joinBtn:IsShown(), "no join on our own lobby")

      lobbies = {}
      DeltaChess:RefreshLobbiesPanel()
      Test.assertEq(shownRows(scrollChild.rowPool), 0)
      Test.assertTrue(scrollChild.emptyText:IsShown())
      lobbies = { lobby("D"), lobby("E") }
      DeltaChess:RefreshLobbiesPanel()
      Test.assertFalse(scrollChild.emptyText:IsShown())
      Test.assertEq(created.DeltaChessLobbyRowTemplate, 3)
    end)
  end)
end)

Test.test("the player list reuses one popup and ignores replies for a list opened earlier", function()
  local replies = {}
  local parent = widget()
  withWidgets(function()
    withFields(DeltaChess, {
      GetGuildOnlineFullNames = function() return { "A-Realm", "B-Realm" } end,
      GetLocalPlayerInfo = function() return "Me-Realm", "Me-Realm" end,
      DiscoverPlayers = function(_, _, callback) table.insert(replies, callback) end,
      FormatPlayerEntry = function() return nil end,
      IsSamePlayer = function(_, a, b) return a == b end,
    }, function()
      for _ = 1, 10 do DeltaChess:ShowPlayerListPopup("guild", parent) end
      Test.assertEq(created.DeltaChessPlayerListTemplate, 1, "one popup")
      local popup = lastMade.DeltaChessPlayerListTemplate
      local earlierReply = replies[1]
      replies[#replies]({ { fullName = "A-Realm" }, { fullName = "B-Realm" } })
      Test.assertEq(shownRows(popup.rowPool), 2)
      earlierReply({ { fullName = "Z-Realm" } })
      Test.assertEq(shownRows(popup.rowPool), 2)
      Test.assertEq(popup.rowPool.rows[1].label.text, "A-Realm", "the newest list stays")

      for _ = 1, 5 do
        DeltaChess:ShowPlayerListPopup("guild", parent)
        Test.assertEq(shownRows(popup.rowPool), 0, "old rows hidden while searching")
        replies[#replies]({ { fullName = "B-Realm" } })
      end
      Test.assertEq(popup.rowPool.rows[1].label.text, "B-Realm")
      Test.assertEq(created.DeltaChessPlayerRowTemplate, 2, "rows reused")
      Test.assertEq(created.DeltaChessPlayerListTemplate, 1)
    end)
  end)
end)
