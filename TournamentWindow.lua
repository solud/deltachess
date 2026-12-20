-- TournamentWindow.lua - The tournament window and the create panel. What the
-- window shows comes from DeltaChess:TournamentView (Tournament.lua). Each is
-- made once, with pooled list rows, since WoW never frees a frame.

local DeltaChess = LibStub("DeltaChess-1.0")

local TournamentWindow = {}
DeltaChess.TournamentWindow = TournamentWindow

local WIDTH, HEIGHT = 720, 560
local LIST_WIDTH, LIST_HEIGHT = 330, 330
local LIST_TOP = -110
local ROW_HEIGHT = 18
local BUTTON_WIDTH = 128
local MAX_BUTTONS = 6

function TournamentWindow.Text(parent, font, justify)
    local text = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
    text:SetJustifyH(justify or "LEFT")
    return text
end
local Text = TournamentWindow.Text

local function Button(parent, label, width, onClick)
    local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    button:SetSize(width, 22)
    button:SetText(label)
    button:SetScript("OnClick", onClick)
    return button
end

-- A window frame in the style of the addon's others, hidden until opened.
local function Window(name, width, height, level, title)
    local frame = CreateFrame("Frame", name, UIParent, "BasicFrameTemplateWithInset")
    frame:SetSize(width, height)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:SetFrameLevel(level)
    frame:SetClampedToScreen(true)
    DeltaChess:MakeDraggable(frame)
    frame.TitleText:SetText(title)
    frame:Hide()
    return frame
end
TournamentWindow.Window = Window

--------------------------------------------------------------------------------
-- A scrolling list of rows: text columns and a small button at the end
--------------------------------------------------------------------------------

local List = {}
List.__index = List

-- columns: { { x, width, justify }, ... } from the row's left edge.
local function NewList(parent, x, columns)
    local scroll = CreateFrame("ScrollFrame", nil, parent, "UIPanelScrollFrameTemplate")
    scroll:SetSize(LIST_WIDTH, LIST_HEIGHT)
    scroll:SetPoint("TOPLEFT", parent, "TOPLEFT", x, LIST_TOP - 18)
    local child = CreateFrame("Frame", nil, scroll)
    child:SetSize(LIST_WIDTH, 1)
    scroll:SetScrollChild(child)
    local list = setmetatable({ scroll = scroll, child = child, columns = columns }, List)
    list.pool = DeltaChess.RowPool.New(function() return list:MakeRow() end)
    return list
end

function List:MakeRow()
    local row = CreateFrame("Button", nil, self.child)
    row:SetSize(LIST_WIDTH, ROW_HEIGHT)
    row.bg = row:CreateTexture(nil, "BACKGROUND")
    row.bg:SetAllPoints()
    row.cols = {}
    for i, column in ipairs(self.columns) do
        local text = Text(row, "GameFontHighlightSmall", column.justify)
        text:SetPoint("LEFT", row, "LEFT", column.x, 0)
        text:SetSize(column.width, ROW_HEIGHT)
        row.cols[i] = text
    end
    row.action = Button(row, "", 72, nil)
    row.action:SetHeight(ROW_HEIGHT - 2)
    row.action:SetPoint("RIGHT", row, "RIGHT", -2, 0)
    return row
end

-- items: { cols = { text, ... }, mine, dim, alert, onClick, action = { label, fn } }
function List:SetRows(items)
    self.pool:ReleaseAll()
    for i, item in ipairs(items) do
        local row = self.pool:Acquire()
        row:SetPoint("TOPLEFT", self.child, "TOPLEFT", 0, -(i - 1) * ROW_HEIGHT)
        if item.alert then
            row.bg:SetColorTexture(0.35, 0.05, 0.05, 0.7)
        elseif item.mine then
            row.bg:SetColorTexture(0.1, 0.3, 0.1, 0.7)
        else
            local shade = i % 2 == 0 and 0.1 or 0.15
            row.bg:SetColorTexture(shade, shade, shade, 0.5)
        end
        for c, text in ipairs(row.cols) do
            text:SetText(item.cols[c])
            if item.dim then text:SetTextColor(0.55, 0.55, 0.55) else text:SetTextColor(1, 1, 1) end
        end
        -- The button sits over the end of the last column.
        local last = self.columns[#self.columns]
        row.cols[#row.cols]:SetWidth(item.action and last.width - 76 or last.width)
        row:SetScript("OnClick", item.onClick)
        row.action:SetShown(item.action ~= nil)
        if item.action then
            row.action:SetText(item.action.label)
            row.action:SetScript("OnClick", item.action.fn)
        end
        row.item = item
    end
    self.child:SetHeight(math.max(#items * ROW_HEIGHT, 1))
end

--------------------------------------------------------------------------------
-- The tournament window
--------------------------------------------------------------------------------

local function Build()
    local frame = Window("DeltaChessTournamentWindow", WIDTH, HEIGHT, 120, "Tournament")
    frame.header = Text(frame, "GameFontNormal")
    frame.header:SetPoint("TOPLEFT", 16, -34)
    frame.header:SetWidth(WIDTH - 32)
    frame.status = Text(frame, "GameFontHighlight")
    frame.status:SetPoint("TOPLEFT", frame.header, "BOTTOMLEFT", 0, -6)
    frame.status:SetWidth(WIDTH - 32)
    frame.mine = Text(frame, "GameFontGreen")
    frame.mine:SetPoint("TOPLEFT", frame.status, "BOTTOMLEFT", 0, -4)
    frame.mine:SetWidth(WIDTH - 32)
    -- The organizer's newest open alert; a click opens that board in the grid.
    frame.alert = CreateFrame("Button", nil, frame)
    frame.alert:SetSize(WIDTH - 32, 16)
    frame.alert:SetPoint("TOPLEFT", frame.mine, "BOTTOMLEFT", 0, -4)
    frame.alert.text = Text(frame.alert, "GameFontRedSmall")
    frame.alert.text:SetAllPoints()

    local right = 16 + LIST_WIDTH + 30
    frame.leftLabel = Text(frame, "GameFontNormal")
    frame.leftLabel:SetPoint("TOPLEFT", 16, LIST_TOP)
    frame.roster = NewList(frame, 16, {
        { x = 4, width = 30 }, { x = 36, width = 170 }, { x = 208, width = 44, justify = "RIGHT" }, { x = 256, width = 70 },
    })
    frame.pairings = NewList(frame, 16, {
        { x = 4, width = 28 }, { x = 34, width = 118 }, { x = 152, width = 62, justify = "CENTER" }, { x = 216, width = 112 },
    })
    frame.rightLabel = Text(frame, "GameFontNormal")
    frame.rightLabel:SetPoint("TOPLEFT", right, LIST_TOP)
    frame.standings = NewList(frame, right, {
        { x = 4, width = 24, justify = "RIGHT" }, { x = 32, width = 138 }, { x = 172, width = 34, justify = "RIGHT" },
        { x = 214, width = 114 },
    })

    -- The organizer adds a player by name.
    frame.addBox = CreateFrame("EditBox", nil, frame, "InputBoxTemplate")
    frame.addBox:SetSize(180, 20)
    frame.addBox:SetAutoFocus(false)
    frame.addBox:SetPoint("BOTTOMLEFT", 22, 46)
    local function add()
        if DeltaChess:ProctorAddPlayer(frame.addBox:GetText()) then frame.addBox:SetText("") end
        frame.addBox:ClearFocus()
    end
    frame.addBox:SetScript("OnEnterPressed", add)
    frame.addBox:SetScript("OnEscapePressed", frame.addBox.ClearFocus)
    frame.addBtn = Button(frame, "Add player", 100, add)
    frame.addBtn:SetPoint("LEFT", frame.addBox, "RIGHT", 8, 0)

    frame.buttons = {}
    for i = 1, MAX_BUTTONS do
        local button = Button(frame, "", BUTTON_WIDTH, nil)
        button:SetHeight(24)
        button:SetPoint("BOTTOMLEFT", 16 + (i - 1) * (BUTTON_WIDTH + 8), 14)
        frame.buttons[i] = button
    end

    frame:SetScript("OnHide", function()
        -- Frames hide while the UI goes down for a reload; the window opens again after it.
        if DeltaChess.tournament and not DeltaChess.loggingOut then DeltaChess:TournamentMemory().shown = false end
    end)
    -- Countdowns and the time in the pool move on once a second; events redraw the rest.
    C_Timer.NewTicker(1, function()
        if frame:IsShown() and frame.ticking then TournamentWindow:Refresh() end
    end)
    return frame
end

--- Show the window for the tournament this client follows.
function TournamentWindow:Open()
    self.frame = self.frame or Build()
    self.frame:Show()
    DeltaChess:TournamentMemory().shown = true
    self:Refresh()
end

function TournamentWindow:Close()
    if self.frame then self.frame:Hide() end
end

--- Draw the window from the current view.
function TournamentWindow:Refresh()
    local frame = self.frame
    if not frame or not frame:IsShown() then return end
    local tour = DeltaChess.tournament
    if not tour then
        frame:Hide()
        return
    end
    local view = DeltaChess:TournamentView(tour)
    frame.ticking = view.ticking
    frame.TitleText:SetText(view.title)
    frame.header:SetText(view.header)
    frame.status:SetText(view.status)
    frame.mine:SetText(view.mine or "")
    local organizing = view.organizer and not view.gone
    local alerts = organizing and DeltaChess:TournamentAlerts() or {}
    frame.alert:SetShown(#alerts > 0)
    if #alerts > 0 then
        frame.alert.text:SetText(string.format("%d %s: %s", #alerts, #alerts == 1 and "alert" or "alerts", alerts[1].text))
        frame.alert:SetScript("OnClick", function() DeltaChess:ShowProctorGrid(alerts[1].p) end)
    end
    frame.addBox:SetShown(organizing and view.phase ~= "done")
    frame.addBtn:SetShown(organizing and view.phase ~= "done")

    local waiting = view.phase == "waiting"
    frame.roster.scroll:SetShown(waiting)
    frame.pairings.scroll:SetShown(not waiting)
    if waiting then
        frame.leftLabel:SetText(string.format("Players (%d)", #view.roster))
        frame.roster:SetRows(view.roster)
    else
        frame.leftLabel:SetText(view.format == "swiss" and ("Round " .. tour:Round()) or "Games being played")
        frame.pairings:SetRows(view.pairings)
    end
    frame.rightLabel:SetText(view.format == "arena" and "Standings (points, streaks)" or "Standings (points, tiebreaks)")
    frame.standings:SetRows(view.standings)

    for i, button in ipairs(frame.buttons) do
        local spec = view.buttons[i]
        button.key = spec and spec.key
        button:SetShown(spec ~= nil)
        if spec then
            button:SetText(spec.label)
            button:SetEnabled(spec.enabled)
            button:SetScript("OnClick", function() DeltaChess:TournamentButton(spec.key) end)
        end
    end
end

--------------------------------------------------------------------------------
-- The create panel
--------------------------------------------------------------------------------

local CreatePanel = {}
DeltaChess.TournamentCreate = CreatePanel

local PANEL_WIDTH, PANEL_HEIGHT = 440, 520
local CLOCKS = { "1+0", "2+1", "3+0", "3+2", "5+0", "5+3", "10+0", "10+5", "15+10" }
local DURATIONS = { 30, 45, 60, 90 }  -- minutes
local STEPS = {  -- { min, max, step }
    rounds = { 1, 11, 1 },
    roundDelay = { 15, 300, 15 },
    noShow = { 30, 600, 30 },
    capacity = { 2, 126, 2 },
    spectators = { 0, 50, 5 },
}

function DeltaChess:ShowTournamentCreate()
    CreatePanel:Open()
end

-- A number with - and + buttons, kept within its STEPS.
local function Stepper(parent, key, label, unit)
    local stepper = CreateFrame("Frame", nil, parent)
    stepper:SetSize(PANEL_WIDTH - 40, 24)
    stepper.key, stepper.unit = key, unit
    local text = Text(stepper, "GameFontNormalSmall")
    text:SetPoint("LEFT")
    text:SetText(label)
    local function step(direction)
        local min, max, size = unpack(STEPS[key])
        CreatePanel.form[key] = math.max(min, math.min(max, CreatePanel.form[key] + direction * size))
        CreatePanel:Render()
    end
    stepper.minus = Button(stepper, "-", 24, function() step(-1) end)
    stepper.minus:SetPoint("LEFT", 200, 0)
    stepper.value = Text(stepper, "GameFontHighlight", "CENTER")
    stepper.value:SetPoint("LEFT", stepper.minus, "RIGHT", 4, 0)
    stepper.value:SetWidth(70)
    stepper.plus = Button(stepper, "+", 24, function() step(1) end)
    stepper.plus:SetPoint("LEFT", stepper.value, "RIGHT", 4, 0)
    return stepper
end

local function Check(parent, key, text)
    local check = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    check:SetSize(24, 24)
    local label = check.text or check.Text  -- .text on older clients, .Text on newer ones
    label:SetText(text)
    check:SetScript("OnClick", function(self) CreatePanel:Set(key, self:GetChecked() and true or false) end)
    return check
end

local function EditBox(parent, key, width)
    local box = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
    box:SetSize(width, 20)
    box:SetAutoFocus(false)
    box:SetScript("OnTextChanged", function(self) CreatePanel.form[key] = self:GetText() end)
    box:SetScript("OnEscapePressed", box.ClearFocus)
    box:SetScript("OnEnterPressed", box.ClearFocus)
    return box
end

-- One button per value of a form field, perLine to a line from (x, y).
local function Choices(parent, key, values, width, perLine, x, y, label)
    local buttons = {}
    for i, value in ipairs(values) do
        local button = Button(parent, label and label(value) or value, width, function() CreatePanel:Set(key, value) end)
        button.key, button.value = key, value
        local col, line = (i - 1) % perLine, math.floor((i - 1) / perLine)
        button:SetPoint("TOPLEFT", x + col * (width + 6), y - line * 26)
        buttons[i] = button
    end
    return buttons
end

local function Label(parent, text, x, y)
    local label = Text(parent, "GameFontNormalSmall")
    label:SetPoint("TOPLEFT", x, y)
    label:SetText(text)
end

function CreatePanel:Build()
    local frame = Window("DeltaChessTournamentCreate", PANEL_WIDTH, PANEL_HEIGHT, 130, "Create tournament")
    Label(frame, "Title (optional)", 20, -34)
    frame.titleBox = EditBox(frame, "title", PANEL_WIDTH - 50)
    frame.titleBox:SetPoint("TOPLEFT", 26, -52)
    frame.formatBtns = Choices(frame, "format", { "swiss", "arena" }, 120, 2, 20, -82,
        function(value) return value == "swiss" and "Swiss" or "Arena" end)
    Label(frame, "Clock (minutes + seconds per move)", 20, -114)
    frame.clockBtns = Choices(frame, "clock", CLOCKS, 60, 5, 20, -132)

    -- Swiss and Arena settings, in the same place
    frame.swiss = CreateFrame("Frame", nil, frame)
    frame.swiss:SetSize(PANEL_WIDTH - 40, 130)
    frame.swiss:SetPoint("TOPLEFT", 20, -190)
    frame.rounds = Stepper(frame.swiss, "rounds", "Rounds (at most)")
    frame.rounds:SetPoint("TOPLEFT")
    frame.byHand = Check(frame.swiss, "byHand", "Start each round by hand")
    frame.byHand:SetPoint("TOPLEFT", -4, -26)
    frame.roundDelay = Stepper(frame.swiss, "roundDelay", "Seconds between rounds", " s")
    frame.roundDelay:SetPoint("TOPLEFT", 0, -52)
    frame.late = Check(frame.swiss, "late", "Late entry after the start")
    frame.late:SetPoint("TOPLEFT", -4, -78)
    frame.noShow = Stepper(frame.swiss, "noShow", "No-show limit", " s")
    frame.noShow:SetPoint("TOPLEFT", 0, -104)
    frame.arena = CreateFrame("Frame", nil, frame)
    frame.arena:SetSize(PANEL_WIDTH - 40, 130)
    frame.arena:SetPoint("TOPLEFT", 20, -190)
    Label(frame.arena, "Length", 0, -4)
    frame.durationBtns = Choices(frame.arena, "duration", DURATIONS, 66, 4, 60, 0,
        function(value) return value .. " min" end)
    frame.berserk = Check(frame.arena, "berserk", "Berserk (halve your own clock for a bonus point)")
    frame.berserk:SetPoint("TOPLEFT", -4, -30)

    frame.capacity = Stepper(frame, "capacity", "Players (at most)")
    frame.capacity:SetPoint("TOPLEFT", 20, -326)
    frame.spectators = Stepper(frame, "spectators", "Watcher seats")
    frame.spectators:SetPoint("TOPLEFT", 20, -352)
    Label(frame, "Password (optional)", 20, -382)
    frame.passwordBox = EditBox(frame, "password", 200)
    frame.passwordBox:SetPoint("TOPLEFT", 26, -400)

    frame.createBtn = Button(frame, "Create", 120, function()
        if DeltaChess:CreateTournamentFromForm(CreatePanel.form) then frame:Hide() end
    end)
    frame.createBtn:SetPoint("BOTTOMRIGHT", -150, 16)
    frame.cancelBtn = Button(frame, "Cancel", 120, function() frame:Hide() end)
    frame.cancelBtn:SetPoint("BOTTOMRIGHT", -20, 16)
    return frame
end

function CreatePanel:Open()
    self.frame = self.frame or self:Build()
    self.form = DeltaChess:NewTournamentForm()
    self.frame.titleBox:SetText("")
    self.frame.passwordBox:SetText("")
    self:Render()
    self.frame:Show()
end

function CreatePanel:Set(key, value)
    self.form[key] = value
    self:Render()
end

--- Draw the form's values on the panel.
function CreatePanel:Render()
    local frame, form = self.frame, self.form
    for _, list in ipairs({ frame.formatBtns, frame.clockBtns, frame.durationBtns }) do
        for _, button in ipairs(list) do
            if form[button.key] == button.value then button:LockHighlight() else button:UnlockHighlight() end
        end
    end
    frame.swiss:SetShown(form.format == "swiss")
    frame.arena:SetShown(form.format == "arena")
    for _, stepper in ipairs({ frame.rounds, frame.roundDelay, frame.noShow, frame.capacity, frame.spectators }) do
        stepper.value:SetText(form[stepper.key] .. (stepper.unit or ""))
    end
    frame.byHand:SetChecked(form.byHand)
    frame.roundDelay.minus:SetEnabled(not form.byHand)
    frame.roundDelay.plus:SetEnabled(not form.byHand)
    frame.late:SetChecked(form.late)
    frame.berserk:SetChecked(form.berserk)
end
