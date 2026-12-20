--[[
  Shared by the multiplayer tests: the addon bound to one LibChessMultiplayer
  client at a time, in the library's fake chat world
  (Libs/LibChessMultiplayer/tests/world.lua), with fake widgets and timers.

    local A = dofile("tests/addon_world.lua")
    A.test("name", function() ... A.asAddon(client, function(out, db) ... end) end)

  Every helper restores the addon fields and globals it changes, because all
  test files are loaded before any of them runs.
]]

local Test = require("test")

-- Loading the addon files needs these to exist; asAddon swaps in its own.
StaticPopupDialogs = StaticPopupDialogs or {}
C_Timer = C_Timer or { After = function() end }
CreateFrame = CreateFrame or function()
  return setmetatable({}, { __index = function() return function() end end })
end

-- world.lua loads LibChessMultiplayer.toc from the library's own folder.
-- From the addon the library lives in Libs/.
do
  local loadToc = Test.loadToc
  Test.loadToc = function(path, env)
    if path == "LibChessMultiplayer.toc" and not io.open(path, "r") then
      path = "Libs/LibChessMultiplayer/LibChessMultiplayer.toc"
    end
    return loadToc(path, env)
  end
end
local W = dofile("Libs/LibChessMultiplayer/tests/world.lua")

Test.load("Libs/LibStub/LibStub.lua")
Test.loadXml("Libs/DeltachessFramework/lib.xml")
for _, file in ipairs({ "DeltaChess.lua", "RowPool.lua", "EngineBridge.lua", "Core.lua", "MainMenu.lua", "UI.lua",
  "Communication.lua" }) do
  Test.load(file)
end

local DeltaChess = LibStub("DeltaChess-1.0")
local A = { W = W, test = W.test, advance = W.advance, DeltaChess = DeltaChess }

-- A client that registers what DeltaChess registers.
function A.addonClient(id, unit)
  return W.newClient({ id = id, unit = unit, name = "DeltaChess", options = { "clock", "draw", "pause", "spectate" } })
end

function A.waitFor(clients, cond, limit)
  local waited = 0
  while not cond() and waited < (limit or 30) do
    W.advance(clients, 0.25)
    waited = waited + 0.25
  end
  return cond()
end

-- Replace fields of a table for the length of fn. A.NIL stands for nil.
A.NIL = {}
function A.withFields(target, fields, fn)
  local saved = {}
  for k, v in pairs(fields) do
    saved[k] = rawget(target, k)
    if v == A.NIL then target[k] = nil else target[k] = v end
  end
  local ok, err = xpcall(fn, function(e)
    if type(e) == "string" and e:find("stack traceback", 1, true) then return e end
    return debug.traceback(e, 2)
  end)
  for k in pairs(fields) do target[k] = saved[k] end
  if not ok then error(err, 0) end
end

-- Fake widgets ------------------------------------------------------------------------

local noop = function() end

-- Named children a frame gets from its template (parentKey in the XML).
A.CHILDREN = {
  DeltaChessLobbyRowTemplate = { "bg", "info", "joinBtn" },
  DeltaChessSquareFrameTemplate = { "bg", "checkIndicator", "pieceTexture" },
  DeltaChessTournamentRowTemplate = { "bg", "info", "joinBtn", "watchBtn" },
  DeltaChessHistoryEntryTemplate = { "bg", "info", "dateText", "settingsText", "statusText",
    "resumeBtn", "resignBtn", "deleteBtn", "replayBtn", "pgnBtn" },
  BasicFrameTemplateWithInset = { "TitleText", "CloseButton" },
  UICheckButtonTemplate = { "text" },
}

A.created = {}  -- template -> frames made, and frames in all; reset by asAddon

function A.widget(children)
  local w = { shown = true, enabled = true, points = {}, scripts = {} }
  -- Showing or hiding runs the frame's OnShow or OnHide, as in the game.
  function w:Show()
    if self.shown then return end
    self.shown = true
    if self.scripts.OnShow then self.scripts.OnShow(self) end
  end
  function w:Hide()
    if not self.shown then return end
    self.shown = false
    if self.scripts.OnHide then self.scripts.OnHide(self) end
  end
  function w:IsShown() return self.shown end
  function w:SetShown(shown) self.shown = shown and true or false end
  function w:Enable() self.enabled = true end
  function w:Disable() self.enabled = false end
  function w:SetEnabled(on) self.enabled = on and true or false end
  function w:IsEnabled() return self.enabled end
  function w:SetText(text) self.text = text end
  function w:GetText() return self.text end
  function w:SetChecked(on) self.checked = on end
  function w:GetChecked() return self.checked end
  function w:SetScript(name, fn) self.scripts[name] = fn end
  function w:HookScript(name, fn) self.scripts[name] = fn end
  function w:GetScript(name) return self.scripts[name] end
  function w:SetHeight(h) self.height = h end
  function w:GetHeight() return self.height or 0 end
  function w:SetWidth(width) self.width = width end
  function w:GetWidth() return self.width or 545 end
  function w:ClearAllPoints() self.points = {} end
  function w:SetPoint(...) table.insert(self.points, { ... }) end
  function w:GetFrameLevel() return 10 end
  function w:GetStringHeight() return 0 end
  function w:CreateFontString()
    A.created.FontString = (A.created.FontString or 0) + 1
    return A.widget()
  end
  function w:CreateTexture()
    A.created.Texture = (A.created.Texture or 0) + 1
    return A.widget()
  end
  for _, key in ipairs(children or {}) do w[key] = A.widget() end
  -- Any other Widget API method is a no-op; unset fields stay nil
  return setmetatable(w, { __index = function(_, k)
    if type(k) == "string" and k:match("^%u") then return noop end
  end })
end

local function fakeCreateFrame(_, _, _, template)
  A.created.frames = (A.created.frames or 0) + 1
  if template then A.created[template] = (A.created[template] or 0) + 1 end
  return A.widget(A.CHILDREN[template])
end

-- ChessSpectatorFrame, as Windows.xml declares it.
function A.spectatorFrame()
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

-- Timers that never fire on their own; tickers are kept in out.timers.tickers.
local function fakeTimers()
  local timers = { tickers = {} }
  function timers.After() end
  function timers.NewTicker(_, callback)
    local ticker = { callback = callback }
    function ticker:Cancel() self.cancelled = true end
    table.insert(timers.tickers, ticker)
    return ticker
  end
  return timers
end

function A.newDb()
  return { games = {}, history = {}, settings = {}, ratings = { bullet = 300, blitz = 300, rapid = 300, unlimited = 300 } }
end

-- Bind the addon to a client's chess for the length of fn. What the addon
-- prints is collected in out.printed, popups in out.popups. Pass the db of an
-- earlier run to keep the saved variables, as a /reload does. extraFields and
-- extraGlobals add to what is swapped in.
A.extraFields, A.extraGlobals = {}, {}
function A.asAddon(client, fn, db)
  local out = { printed = {}, popups = {}, timers = fakeTimers() }
  db = db or A.newDb()
  for key in pairs(A.created) do A.created[key] = nil end
  local fields = {
    chess = client.chess,
    db = db,
    netGames = {},
    frames = {},
    pendingAck = {},
    Print = function(_, msg) table.insert(out.printed, tostring(msg)) end,
    NoticeOldClient = false,
  }
  for k, v in pairs(A.extraFields) do fields[k] = v end
  local globals = {
    CreateFrame = fakeCreateFrame,
    C_Timer = out.timers,
    StaticPopup_Show = function(name, a, b, data)
      table.insert(out.popups, { name = name, title = a, body = b, data = data })
    end,
    StaticPopup_Hide = noop,
    GetTime = function() return W.world.time end,
    UnitClass = noop,
    RAID_CLASS_COLORS = {},
  }
  for k, make in pairs(A.extraGlobals) do globals[k] = make() end
  A.withFields(DeltaChess, fields, function()
    A.withFields(DeltaChess.UI, { activeFrame = false }, function()
      A.withFields(_G, globals, function() fn(out, db) end)
    end)
  end)
end

function A.lastPrinted(out)
  return out.printed[#out.printed] or ""
end

function A.printedLine(out, text)
  for _, line in ipairs(out.printed) do
    if line:find(text, 1, true) then return true end
  end
  return false
end

function A.shownRows(pool)
  local n = 0
  for _, row in ipairs(pool and pool.rows or {}) do
    if row:IsShown() then n = n + 1 end
  end
  return n
end

-- host challenges guest through the library; returns both sides' games.
function A.startGame(clients, host, guest, spec)
  W.advance(clients, 0.5)
  local hostGame, guestGame
  guest.chess:OnChallenge(function(offer) offer:Accept() end)
  guest.chess:OnGame(function(game) guestGame = game end)
  host.chess:Challenge(guest.unit, spec or { color = "white", clock = "10+0" }, {
    onGame = function(game) hostGame = game end,
  })
  W.advance(clients, 3)
  Test.assertTrue(hostGame ~= nil and guestGame ~= nil, "game did not start")
  return hostGame, guestGame
end

return A
