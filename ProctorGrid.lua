-- ProctorGrid.lua - The organizer's page of boards: one MiniBoard per board of
-- the event, eight to a page, each following its game through tour:Watch(p).
-- Every board feeds the one tournament lobby, so the organizer needs no other
-- seat. A cell shows both players and their clocks, marks a low clock, and has
-- a line for a player who is not seated, a game that has not started, a
-- paused board or results that disagree. A click selects the board for the
-- actions under the grid and opens it in the spectator window. The cells are
-- pooled and keep their boards, so paging and redrawing make no new frames.

local DeltaChess = LibStub("DeltaChess-1.0")
local Text, Window = DeltaChess.TournamentWindow.Text, DeltaChess.TournamentWindow.Window

local ProctorGrid = { views = {}, page = 1 }
DeltaChess.ProctorGrid = ProctorGrid

local COLUMNS, ROWS = 4, 2
local PER_PAGE = COLUMNS * ROWS
local SQUARE = 18
local CELL_WIDTH, CELL_HEIGHT = 170, 214
local BOARD_TOP = -31
local MAX_ACTIONS = 12
local ACTION_WIDTH = 110

-- The boards of the event, in board order: Swiss, every game of the current
-- round; Arena, the games being played.
local function Boards(tour)
    if tour:Format() == "arena" then return tour:Pairings() end
    if tour:Round() < 1 then return {} end
    return tour:Pairings(tour:Round())
end

-- The addresses of the players seated in the lobby.
local function Seated(tour)
    local set = {}
    for _, player in ipairs(tour:Lobby():Members()) do set[player:Address()] = true end
    return set
end

-- A clock is low under a tenth of the starting time, between 10 and 30 seconds.
local function LowClock(clock)
    return clock and math.max(10, math.min(30, clock.hostTime * 6))
end

--------------------------------------------------------------------------------
-- The window
--------------------------------------------------------------------------------

local function MakeCell(parent)
    local cell = CreateFrame("Button", nil, parent)
    cell:SetSize(CELL_WIDTH - 6, CELL_HEIGHT - 6)
    cell.bg = cell:CreateTexture(nil, "BACKGROUND")
    cell.bg:SetAllPoints()
    local function line(key, y, width, font, justify)
        cell[key] = Text(cell, font, justify)
        cell[key]:SetPoint(justify == "RIGHT" and "TOPRIGHT" or "TOPLEFT", justify == "RIGHT" and -4 or 4, y)
        cell[key]:SetWidth(width)
    end
    local below = BOARD_TOP - SQUARE * 8 - 2
    line("label", -3, CELL_WIDTH - 70, "GameFontNormalSmall")
    line("result", -3, 70, nil, "RIGHT")
    line("topName", -17, CELL_WIDTH - 60)
    line("topClock", -17, 52, nil, "RIGHT")
    line("bottomName", below, CELL_WIDTH - 60)
    line("bottomClock", below, 52, nil, "RIGHT")
    line("marker", below - 14, CELL_WIDTH - 12, "GameFontRedSmall")
    cell.mini = DeltaChess.MiniBoard.New(cell, SQUARE)
    cell.mini.frame:SetPoint("TOP", 0, BOARD_TOP)
    return cell
end

local function Build()
    local frame = Window("DeltaChessProctorGrid", 32 + COLUMNS * CELL_WIDTH, 192 + ROWS * CELL_HEIGHT, 140,
        "Proctor: all boards")
    frame.pageText = Text(frame, "GameFontNormal")
    frame.pageText:SetPoint("TOPLEFT", 16, -34)
    local function button(label, width, onClick)
        local b = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
        b:SetSize(width, 22)
        b:SetText(label)
        b:SetScript("OnClick", onClick)
        return b
    end
    frame.prevBtn = button("< Prev", 70, function() ProctorGrid:Page(-1) end)
    frame.prevBtn:SetPoint("TOPRIGHT", -94, -30)
    frame.nextBtn = button("Next >", 70, function() ProctorGrid:Page(1) end)
    frame.nextBtn:SetPoint("TOPRIGHT", -16, -30)
    frame.alertText = Text(frame, "GameFontRedSmall")
    frame.alertText:SetPoint("TOPLEFT", 16, -58)
    frame.alertText:SetWidth(COLUMNS * CELL_WIDTH - 108)
    frame.clearBtn = button("Clear alerts", 100, function()
        DeltaChess:ResolveTournamentAlerts(nil)
        DeltaChess:RefreshTournamentViews()
    end)
    frame.clearBtn:SetPoint("TOPRIGHT", -16, -56)

    frame.cellArea = CreateFrame("Frame", nil, frame)
    frame.cellArea:SetSize(COLUMNS * CELL_WIDTH, ROWS * CELL_HEIGHT)
    frame.cellArea:SetPoint("TOPLEFT", 16, -80)
    frame.cells = DeltaChess.RowPool.New(function() return MakeCell(frame.cellArea) end)

    frame.actionLabel = Text(frame, "GameFontNormal")
    frame.actionLabel:SetPoint("BOTTOMLEFT", 16, 66)
    frame.actionLabel:SetWidth(COLUMNS * CELL_WIDTH)
    frame.actions = {}
    for i = 1, MAX_ACTIONS do
        local col, line = (i - 1) % 6, math.floor((i - 1) / 6)
        frame.actions[i] = button("", ACTION_WIDTH, nil)
        frame.actions[i]:SetPoint("BOTTOMLEFT", 16 + col * (ACTION_WIDTH + 6), 38 - line * 26)
    end

    frame:SetScript("OnHide", function()
        ProctorGrid:DropViews({})
        if DeltaChess.tournament and not DeltaChess.loggingOut then DeltaChess:TournamentMemory().gridShown = false end
    end)
    -- The clocks and lines once a second; a move redraws its board.
    C_Timer.NewTicker(1, function()
        if frame:IsShown() then ProctorGrid:Refresh(true) end
    end)
    return frame
end

--- Open the grid on a page; only the organizer has one.
function ProctorGrid:Open(page)
    self.frame = self.frame or Build()
    self.page = page or self.page
    self.frame:Show()
    local saved = DeltaChess:TournamentMemory()
    saved.gridShown, saved.gridPage = true, self.page
    self:Refresh()
end

function ProctorGrid:Page(delta)
    self.page = self.page + delta
    DeltaChess:TournamentMemory().gridPage = self.page
    self:Refresh()
end

--- Select a board for the actions under the grid, and open it larger.
function ProctorGrid:Select(p)
    self.selected = p
    self:Refresh()
    DeltaChess.SpectatorWindow:Open(self.views[p])
end

-- Stop following the boards that are not in keep.
function ProctorGrid:DropViews(keep)
    for p, view in pairs(self.views) do
        if not keep[p] then
            view:Leave()
            self.views[p] = nil
        end
    end
end

-- A board's WatchView, made when its page first shows: the watch pulls the
-- game so far from a player, which boards on other pages can wait for.
function ProctorGrid:ViewFor(tour, rec)
    if not self.views[rec.p] then
        local view = DeltaChess.WatchView.New(tour:Watch(rec.p))
        view.boardNumber = rec.b
        view.onChange = function() ProctorGrid:DrawBoard(rec.p) end
        self.views[rec.p] = view
    end
    return self.views[rec.p]
end

local function ClockText(view, color, low, rec)
    local seconds = view:ClockSeconds(color)
    if not seconds then return "" end
    local text = DeltaChess.UI:FormatTime(seconds)
    if low and seconds <= low and not rec.result then return "|cFFFF3333! " .. text .. "|r" end
    return text
end

-- Draw one cell. The board itself is redrawn only when drawBoard is set.
local function DrawCell(cell, tour, rec, view, seated, alerted, selected, drawBoard)
    if alerted then
        cell.bg:SetColorTexture(0.35, 0.05, 0.05, 0.8)
    elseif selected then
        cell.bg:SetColorTexture(0.15, 0.3, 0.45, 0.8)
    else
        cell.bg:SetColorTexture(0.12, 0.12, 0.12, 0.8)
    end
    cell.label:SetText(DeltaChess:TournamentBoardName(tour, rec))
    cell.result:SetText(DeltaChess:TournamentResultText(rec))
    local low = LowClock(view.clock)
    cell.topClock:SetText(ClockText(view, "black", low, rec))
    cell.bottomClock:SetText(ClockText(view, "white", low, rec))

    -- White at the bottom, as on a board. A player who left the lobby is away.
    local away = {}
    for _, color in ipairs({ "white", "black" }) do
        local name = DeltaChess:TournamentPlayerName(tour, rec[color])
        local gone = not rec.result and not seated[tour:KeyOf(rec[color])]
        if gone then away[#away + 1] = name end
        cell[color == "white" and "bottomName" or "topName"]:SetText(name .. (gone and " (away)" or ""))
    end
    -- Not internal state the library offers an accessor for: mismatch,
    -- noShown, paused and pairedAt on the organizer's game records.
    local marker
    if rec.mismatch then
        marker = "Results disagree"
    elseif rec.result then
        marker = nil
    elseif rec.noShown then
        marker = "No-show"
    elseif rec.paused then
        marker = "Paused by you"
    elseif not rec.started then
        marker = "Not started " .. DeltaChess:FormatCountdown(GetTime() - (rec.pairedAt or GetTime()))
    end
    if #away > 0 then
        local line = "Not seated: " .. table.concat(away, ", ")
        marker = marker and (marker .. ". " .. line) or line
    end
    cell.marker:SetText(marker or "")
    if drawBoard then cell.mini:SetPosition(view.board) end
end

--- Draw the page of boards, the page line, the alerts and the actions.
-- clocksOnly leaves the board positions alone.
function ProctorGrid:Refresh(clocksOnly)
    local frame = self.frame
    if not frame or not frame:IsShown() then return end
    local tour = DeltaChess.chess:Tournament()
    if not tour or not tour:IsOrganizer() then
        frame:Hide()
        return
    end
    local boards = Boards(tour)
    local pages = math.max(1, math.ceil(#boards / PER_PAGE))
    self.page = math.max(1, math.min(pages, self.page))
    frame.pageText:SetText(string.format("Page %d of %d · %d %s", self.page, pages, #boards,
        #boards == 1 and "board" or "boards"))
    frame.prevBtn:SetEnabled(self.page > 1)
    frame.nextBtn:SetEnabled(self.page < pages)

    local keep, alerted = {}, {}
    for _, rec in ipairs(boards) do keep[rec.p] = true end
    self:DropViews(keep)
    local alerts = DeltaChess:TournamentAlerts()
    for _, alert in ipairs(alerts) do alerted[alert.p] = true end

    local seated = Seated(tour)
    frame.cells:ReleaseAll()
    self.cells = {}
    local first = (self.page - 1) * PER_PAGE
    for slot = 0, PER_PAGE - 1 do
        local rec = boards[first + slot + 1]
        if not rec then break end
        local cell = frame.cells:Acquire()
        cell:SetPoint("TOPLEFT", (slot % COLUMNS) * CELL_WIDTH, -math.floor(slot / COLUMNS) * CELL_HEIGHT)
        cell:SetScript("OnClick", function() ProctorGrid:Select(rec.p) end)
        DrawCell(cell, tour, rec, self:ViewFor(tour, rec), seated, alerted[rec.p], self.selected == rec.p, not clocksOnly)
        self.cells[rec.p] = cell
    end

    frame.alertText:SetText(#alerts > 0
        and string.format("%d %s. %s", #alerts, #alerts == 1 and "alert" or "alerts", alerts[1].text) or "")
    frame.clearBtn:SetShown(#alerts > 0)

    local rec = self.selected and tour:Game(self.selected)
    local actions = rec and DeltaChess:ProctorActions(tour, rec) or {}
    frame.actionLabel:SetText(rec and string.format("%s: %s vs %s, %s", DeltaChess:TournamentBoardName(tour, rec),
        DeltaChess:TournamentPlayerName(tour, rec.white), DeltaChess:TournamentPlayerName(tour, rec.black),
        DeltaChess:TournamentResultText(rec)) or "Click a board to open it and to act on it.")
    for i, button in ipairs(frame.actions) do
        local action = actions[i]
        button.key = action and action.key
        button:SetShown(action ~= nil)
        if action then
            button:SetText(action.label)
            button:SetScript("OnClick", function() DeltaChess:RunProctorAction(rec.p, action.key) end)
        end
    end
end

--- Redraw one board after its watch changed.
function ProctorGrid:DrawBoard(p)
    local tour = DeltaChess.chess:Tournament()
    local cell = self.cells and self.cells[p]
    if not cell or not tour or not self.frame:IsShown() then return end
    local alerted = false
    for _, alert in ipairs(DeltaChess:TournamentAlerts()) do alerted = alerted or alert.p == p end
    DrawCell(cell, tour, tour:Game(p), self.views[p], Seated(tour), alerted, self.selected == p, true)
end

--- Open the grid, from the tournament window or an alert, on the page of a
-- board if one is given.
function DeltaChess:ShowProctorGrid(p)
    local page
    for i, rec in ipairs(p and Boards(self.chess:Tournament()) or {}) do
        if rec.p == p then page = math.floor((i - 1) / PER_PAGE) + 1 end
    end
    ProctorGrid.selected = p or ProctorGrid.selected
    ProctorGrid:Open(page)
end
