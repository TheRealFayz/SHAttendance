-------------------------------------------------------------------------------
-- SHAttendance window. Built to match SHAlts: same 400x514 size, dialog-box
-- frame, grey inset panel, spellbook-style icon tabs down the right edge, a
-- logo in the top-left corner with a ring that turns nonstop, and a grip in
-- the bottom-right corner that scales the whole window.
-------------------------------------------------------------------------------
local S = SHAttendance
local UI = {}
S.UI = UI

S.Try("UI.lua", function()

local W, H = 400, 514
local ROW_H = 21
local ROWS = 18
local POP_ROWS = 12
local MIN_SCALE, MAX_SCALE = .6, 1.6

S.tab = "standings"

local TABS = {
	{ key = "standings", tip = "Attendance for the chosen raid", icon = "Interface\\Icons\\Ability_Warrior_RallyingCry" },
	{ key = "tonight",   tip = "Raid night: who is here now",    icon = "Interface\\Icons\\INV_Misc_PocketWatch_01" },
	{ key = "history",   tip = "Past raid nights",               icon = "Interface\\Icons\\INV_Misc_Book_09" },
	{ key = "sync",      tip = "Guild sync: who shares attendance", icon = "Interface\\Icons\\INV_Letter_15" },
	{ key = "settings",  tip = "Settings",                       icon = "Interface\\Icons\\INV_Misc_Gear_01" },
}

local BOX_BACKDROP = {
	bgFile = "Interface\\ChatFrame\\ChatFrameBackground",
	edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
	tile = true, tileSize = 16, edgeSize = 16,
	insets = { left = 4, right = 4, top = 4, bottom = 4 },
}

local function AddBlend(tex)
	if tex and tex.SetBlendMode then tex:SetBlendMode("ADD") end
end

-------------------------------------------------------------------------------
-- Spinning logo. 1.12 has no texture rotation, so a turn moves the texture
-- coordinates. The ring turns nonstop on the window; the logo does one quick
-- spin at the start of every ring turn. The minimap button reuses the logo
-- spin but keeps its ring still.
-------------------------------------------------------------------------------
local RING_TURN = 3       -- seconds for one full turn of the ring
local SPIN_TIME = .6      -- how long the logo's spin takes
local SPIN_K = .35355     -- half the diagonal of the visible square
local ringList, spinList = {}, {}
local ringClock = 0
local spinResting = false

function S.SetSpinAngle(tex, a)
	local c, s = math.cos(a), math.sin(a)
	local k = SPIN_K
	tex:SetTexCoord(
		.5 + k * (s - c), .5 - k * (s + c),   -- upper left
		.5 - k * (c + s), .5 + k * (c - s),   -- lower left
		.5 + k * (c + s), .5 + k * (s - c),   -- upper right
		.5 + k * (c - s), .5 + k * (s + c))   -- lower right
end

-- kind "ring": turns nonstop. kind "logo": spins once per ring turn.
function S.AddSpin(tex, owner, kind)
	S.SetSpinAngle(tex, 0)
	local list = spinList
	if kind == "ring" then list = ringList end
	table.insert(list, { tex = tex, owner = owner })
end

local spinFrame = CreateFrame("Frame")
spinFrame:SetScript("OnUpdate", function()
	ringClock = math.mod(ringClock + (arg1 or 0), RING_TURN)
	local ringAngle = -2 * math.pi * ringClock / RING_TURN
	for i = 1, table.getn(ringList) do
		local e = ringList[i]
		if e.owner:IsVisible() then S.SetSpinAngle(e.tex, ringAngle) end
	end
	local t = ringClock / SPIN_TIME
	if t < 1 then
		local eased = t * t * (3 - 2 * t)   -- ease in and out
		local angle = -2 * math.pi * eased
		for i = 1, table.getn(spinList) do
			local e = spinList[i]
			if e.owner:IsVisible() then S.SetSpinAngle(e.tex, angle) end
		end
		spinResting = false
	elseif not spinResting then
		for i = 1, table.getn(spinList) do S.SetSpinAngle(spinList[i].tex, 0) end
		spinResting = true
	end
end)

-------------------------------------------------------------------------------
-- Pop-up dialogs: type a name, or confirm a delete
-------------------------------------------------------------------------------
local pendingInput     -- { fn, text } for the box that asks for a name, count or date
local pendingConfirm   -- function run when a delete is confirmed

local function DoInput(box)
	local p = pendingInput
	pendingInput = nil
	if p then p.fn(box:GetText()) end
end

StaticPopupDialogs["SHATTENDANCE_INPUT"] = {
	text = "%s",
	button1 = ACCEPT,
	button2 = CANCEL,
	hasEditBox = 1,
	maxLetters = 200,
	OnAccept = function()
		DoInput(getglobal(this:GetParent():GetName() .. "EditBox"))
	end,
	EditBoxOnEnterPressed = function()
		DoInput(this)
		this:GetParent():Hide()
	end,
	EditBoxOnEscapePressed = function() this:GetParent():Hide() end,
	OnShow = function()
		local box = getglobal(this:GetName() .. "EditBox")
		box:SetText(pendingInput and pendingInput.text or "")
		box:SetFocus()
		box:HighlightText()
	end,
	OnHide = function() getglobal(this:GetName() .. "EditBox"):SetText("") end,
	timeout = 0,
	whileDead = 1,
	hideOnEscape = 1,
}

-- ask for some text; fn gets what was typed
local function Ask(prompt, text, fn)
	pendingInput = { fn = fn, text = text or "" }
	StaticPopup_Show("SHATTENDANCE_INPUT", prompt)
end

StaticPopupDialogs["SHATTENDANCE_CONFIRM"] = {
	text = "%s",
	button1 = YES,
	button2 = NO,
	OnAccept = function()
		if pendingConfirm then pendingConfirm() end
		pendingConfirm = nil
	end,
	timeout = 0,
	whileDead = 1,
	hideOnEscape = 1,
}

-------------------------------------------------------------------------------
-- The "mark players present" window: a big box that shows everything typed,
-- for a whole raid's names at once
-------------------------------------------------------------------------------
local ADD_MAX = 2000

local addDialog = CreateFrame("Frame", "SHAttendanceAddDialog", UIParent)
addDialog:Hide()
addDialog:SetWidth(400); addDialog:SetHeight(270)
addDialog:SetPoint("CENTER", UIParent, "CENTER", 0, 60)
addDialog:SetFrameStrata("DIALOG")
addDialog:SetMovable(true)
addDialog:EnableMouse(true)
addDialog:SetClampedToScreen(true)
addDialog:RegisterForDrag("LeftButton")
addDialog:SetScript("OnDragStart", function() this:StartMoving() end)
addDialog:SetScript("OnDragStop", function() this:StopMovingOrSizing() end)
addDialog:SetBackdrop({
	bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
	edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
	tile = true, tileSize = 32, edgeSize = 32,
	insets = { left = 11, right = 12, top = 12, bottom = 11 },
})
addDialog:SetBackdropColor(0, 0, 0, .95)
table.insert(UISpecialFrames, "SHAttendanceAddDialog")

local addTitle = addDialog:CreateFontString(nil, "ARTWORK", "GameFontNormal")
addTitle:SetPoint("TOP", addDialog, "TOP", 0, -20)
addTitle:SetText("Mark players present")
local addWhere = addDialog:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
addWhere:SetPoint("TOP", addTitle, "BOTTOM", 0, -4)
local addHint = addDialog:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
addHint:SetPoint("TOP", addWhere, "BOTTOM", 0, -6)
addHint:SetWidth(360)
addHint:SetText("Type or paste names, separated by spaces, commas or new lines. Up to " .. ADD_MAX .. " characters.")

-- the box; clicking anywhere in it puts the cursor in the text
local addBox = CreateFrame("Button", nil, addDialog)
addBox:SetPoint("TOPLEFT", addDialog, "TOPLEFT", 20, -78)
addBox:SetPoint("BOTTOMRIGHT", addDialog, "BOTTOMRIGHT", -20, 66)
addBox:SetBackdrop(BOX_BACKDROP)
addBox:SetBackdropColor(0, 0, 0, .7)
addBox:SetBackdropBorderColor(.5, .5, .5, 1)

local addScroll = CreateFrame("ScrollFrame", "SHAttendanceAddScroll", addBox, "UIPanelScrollFrameTemplate")
addScroll:SetPoint("TOPLEFT", addBox, "TOPLEFT", 8, -8)
addScroll:SetPoint("BOTTOMRIGHT", addBox, "BOTTOMRIGHT", -28, 8)

local addEdit = CreateFrame("EditBox", "SHAttendanceAddEdit", addScroll)
addEdit:SetWidth(320); addEdit:SetHeight(110)
addEdit:SetMultiLine(true)
addEdit:SetAutoFocus(false)
addEdit:SetMaxLetters(ADD_MAX)
addEdit:SetFontObject(GameFontHighlight)
addScroll:SetScrollChild(addEdit)
addBox:SetScript("OnClick", function() addEdit:SetFocus() end)

local addCount = addDialog:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
addCount:SetPoint("TOPRIGHT", addBox, "BOTTOMRIGHT", -2, -3)
local addNames = addDialog:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
addNames:SetPoint("TOPLEFT", addBox, "BOTTOMLEFT", 2, -3)

addEdit:SetScript("OnTextChanged", function()
	local text = this:GetText() or ""
	local n = string.len(text)
	local color = "|cff888888"
	if n >= ADD_MAX then color = "|cffff6060" end
	addCount:SetText(color .. n .. " / " .. ADD_MAX .. " characters|r")
	addNames:SetText(table.getn(S.SplitNames(text)) .. " names")
	if ScrollingEdit_OnTextChanged then ScrollingEdit_OnTextChanged(addScroll) end
end)
addEdit:SetScript("OnCursorChanged", function()
	if ScrollingEdit_OnCursorChanged then ScrollingEdit_OnCursorChanged(arg1, arg2, arg3, arg4) end
end)
addEdit:SetScript("OnUpdate", function()
	if ScrollingEdit_OnUpdate then ScrollingEdit_OnUpdate(addScroll) end
end)
addEdit:SetScript("OnEscapePressed", function() addDialog:Hide() end)

local function AddAccept()
	local p = addDialog.target
	if p then S.Print(S.AddManyToNight(addEdit:GetText(), p.raid, p.t)) end
	addDialog:Hide()
end

local addOk = CreateFrame("Button", "SHAttendanceAddOk", addDialog, "UIPanelButtonTemplate")
addOk:SetWidth(120); addOk:SetHeight(22)
addOk:SetPoint("BOTTOMRIGHT", addDialog, "BOTTOM", -6, 22)
addOk:SetText("Add players")
addOk:SetScript("OnClick", AddAccept)
local addCancel = CreateFrame("Button", "SHAttendanceAddCancel", addDialog, "UIPanelButtonTemplate")
addCancel:SetWidth(120); addCancel:SetHeight(22)
addCancel:SetPoint("BOTTOMLEFT", addDialog, "BOTTOM", 6, 22)
addCancel:SetText(CANCEL or "Cancel")
addCancel:SetScript("OnClick", function() addDialog:Hide() end)

addDialog:SetScript("OnHide", function()
	addEdit:ClearFocus()
	addEdit:SetText("")
	addDialog.target = nil
end)

-- mark players present at one raid night
local function AskAdd(raid, t)
	addDialog.target = { raid = raid, t = t }
	addWhere:SetText(raid .. ", " .. S.FormatDate(t))
	addEdit:SetText("")
	addDialog:Show()
	addEdit:SetFocus()
end

-- set one player's count by hand
local function AskCount(raid, name)
	local st = S.Standing(raid, name)
	Ask("Set " .. name .. "'s " .. raid .. " count.\nRaids after today count on top of it.\nLeave it empty to go back to the recorded raid nights.", tostring(st.count), function(text)
		local ok, why = S.SetCount(raid, name, text)
		if ok then
			if S.Trim(text) == "" then
				S.Print(name .. "'s " .. raid .. " count is from the recorded raid nights again.")
			else
				S.Print(name .. "'s " .. raid .. " count set to " .. S.Trim(text) .. ".")
			end
		else
			S.Print(why)
		end
	end)
end

-- a player who isn't listed yet, with a starting count
local function AskNewPlayer(raid)
	Ask("Add a player to " .. raid .. " with their count,\nlike: Fayz 3", "", function(text)
		local _, _, name, n = string.find(S.Trim(text), "^(%S+)%s+(%d+)$")
		if not name then
			S.Print("type a name and a count, like: Fayz 3")
			return
		end
		local ok, why = S.SetCount(raid, name, n)
		if ok then S.Print(S.ProperName(name) .. "'s " .. raid .. " count set to " .. n .. ".") else S.Print(why) end
	end)
end

-- a raid night that wasn't recorded, then who was there
local function AskPastNight(raid)
	Ask("Date of the " .. raid .. " raid night,\nas MM/DD/YYYY:", date("%m/%d/%Y"), function(text)
		local night, why = S.AddPastNight(raid, text)
		if not night then
			S.Print(why)
			return
		end
		S.tab = "history"
		S.expanded = night.t
		S.UIChanged()
		local t = night.t
		S.After(.2, function() AskAdd(raid, t) end)
	end)
end

local function Confirm(text, fn)
	pendingConfirm = fn
	StaticPopup_Show("SHATTENDANCE_CONFIRM", text)
end
UI.Confirm = Confirm

-------------------------------------------------------------------------------
-- The window
-------------------------------------------------------------------------------
local Config = CreateFrame("Frame", "SHAttendanceFrame", UIParent)
Config:Hide()
Config:SetWidth(W); Config:SetHeight(H)
Config:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
Config:SetFrameStrata("HIGH")
Config:SetMovable(true)
Config:EnableMouse(true)
Config:SetClampedToScreen(true)
Config:RegisterForDrag("LeftButton")
Config:SetScript("OnDragStart", function() this:StartMoving() end)
Config:SetScript("OnDragStop", function() this:StopMovingOrSizing() end)
Config:SetBackdrop({
	bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
	edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
	tile = true, tileSize = 32, edgeSize = 32,
	insets = { left = 11, right = 12, top = 12, bottom = 11 },
})
Config:SetBackdropColor(0, 0, 0, .9)
table.insert(UISpecialFrames, "SHAttendanceFrame")

-- Round logo over the top-left corner
local logoFrame = CreateFrame("Frame", nil, Config)
logoFrame:SetWidth(72); logoFrame:SetHeight(72)
logoFrame:SetPoint("TOPLEFT", Config, "TOPLEFT", -12, 12)
logoFrame:SetFrameLevel(Config:GetFrameLevel() + 5)
local logo = logoFrame:CreateTexture(nil, "ARTWORK")
logo:SetAllPoints(logoFrame)
logo:SetTexture(S.MEDIA .. "Logo")
S.Tint(logo)
S.AddSpin(logo, logoFrame, "logo")
-- the ring draws over the logo so their overlap hides the seam
local logoRing = logoFrame:CreateTexture(nil, "OVERLAY")
logoRing:SetAllPoints(logoFrame)
logoRing:SetTexture(S.MEDIA .. "LogoRing")
S.Tint(logoRing)
S.AddSpin(logoRing, logoFrame, "ring")

-- header sits a little right of center to balance the logo
local title = Config:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
title:SetPoint("TOP", Config, "TOP", 16, -18)
title:SetText("SHAttendance")
local byline = Config:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
byline:SetPoint("TOP", title, "BOTTOM", 0, -2)
byline:SetText("by Fayz")
local statusLine = Config:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
statusLine:SetPoint("TOP", byline, "BOTTOM", 0, -6)
statusLine:SetWidth(W - 110); statusLine:SetHeight(12)

local close = CreateFrame("Button", "SHAttendanceFrameClose", Config, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", Config, "TOPRIGHT", -6, -6)

-- inset panel that holds the list
local inset = CreateFrame("Frame", nil, Config)
inset:SetPoint("TOPLEFT", Config, "TOPLEFT", 14, -100)
inset:SetPoint("BOTTOMRIGHT", Config, "BOTTOMRIGHT", -14, 28)  -- the strip below holds the scale grip
inset:SetBackdrop(BOX_BACKDROP)
inset:SetBackdropColor(0, 0, 0, .5)
inset:SetBackdropBorderColor(.4, .4, .4, 1)
inset:EnableMouse(true)
inset:EnableMouseWheel(true)

-------------------------------------------------------------------------------
-- Scrolling list
-------------------------------------------------------------------------------
local function GetOffset(list)
	local sf = list.scroll
	if FauxScrollFrame_GetOffset then return FauxScrollFrame_GetOffset(sf) or 0 end
	return sf.offset or 0
end

local function UpdateList(list)
	local n = table.getn(list.data)
	FauxScrollFrame_Update(list.scroll, n, list.nRows, ROW_H)
	local offset = GetOffset(list)
	for i = 1, list.nRows do
		local row = list.rows[i]
		local d = list.data[offset + i]
		if d then
			row.data = d
			list.fill(row, d)
			row:Show()
		else
			row.data = nil
			row:Hide()
		end
	end
end

local function ResetScroll(list)
	local sb = getglobal(list.scroll:GetName() .. "ScrollBar")
	if sb then sb:SetValue(0) end
	list.scroll.offset = 0
end

local function ScrollBy(list, dir)
	if table.getn(list.data) <= list.nRows then return end   -- nothing to scroll
	local sb = getglobal(list.scroll:GetName() .. "ScrollBar")
	if sb then sb:SetValue(sb:GetValue() - dir * ROW_H * 3) end
end

local function MakeRow(list, i)
	local b = CreateFrame("Button", list.name .. "Row" .. i, list.box)
	b:SetWidth(list.rowW); b:SetHeight(ROW_H)
	b:SetPoint("TOPLEFT", list.box, "TOPLEFT", 4, -4 - (i - 1) * ROW_H)
	b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
	b:EnableMouseWheel(true)

	b.bg = b:CreateTexture(nil, "BACKGROUND")
	b.bg:SetAllPoints(b)
	b.bg:SetTexture("Interface\\ChatFrame\\ChatFrameBackground")
	b.bg:Hide()

	-- two thin lines either side of centered text, used for section dividers
	b.lineL = b:CreateTexture(nil, "ARTWORK")
	b.lineR = b:CreateTexture(nil, "ARTWORK")
	for _, ln in ipairs({ b.lineL, b.lineR }) do
		ln:SetTexture("Interface\\ChatFrame\\ChatFrameBackground")
		ln:SetHeight(1)
		ln:SetVertexColor(.6, .6, .6, .7)
		ln:Hide()
	end

	b.icon = b:CreateTexture(nil, "ARTWORK")
	b.icon:SetWidth(16); b.icon:SetHeight(16)
	b.icon:SetPoint("LEFT", b, "LEFT", 4, 0)

	b.right = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	b.right:SetPoint("RIGHT", b, "RIGHT", -4, 0)
	b.right:SetWidth(list.rightW); b.right:SetHeight(12)
	b.right:SetJustifyH("RIGHT")

	b.text = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	b.text:SetHeight(12)
	b.text:SetJustifyH("LEFT")

	b:SetScript("OnMouseWheel", function()
		if list.wheel then list.wheel(arg1) else ScrollBy(list, arg1) end
	end)
	b:SetScript("OnEnter", function() if list.enter then list.enter(this) end end)
	b:SetScript("OnLeave", function() GameTooltip:Hide() end)
	b:SetScript("OnClick", function() if list.click then list.click(this) end end)
	return b
end

-- text starts after the icon when the line has one
local function Layout(row, list, hasIcon)
	local x = 6
	if hasIcon then x = 24 end
	row.text:ClearAllPoints()
	row.text:SetPoint("LEFT", row, "LEFT", x, 0)
	row.text:SetWidth(list.rowW - x - list.rightW - 8)
end

local list = { name = "SHAttendanceLines", box = inset, nRows = ROWS, rowW = 342, rightW = 104, rows = {}, data = {} }
UI.list = list
do
	local sf = CreateFrame("ScrollFrame", "SHAttendanceLinesScroll", inset, "FauxScrollFrameTemplate")
	sf:SetPoint("TOPLEFT", inset, "TOPLEFT", 4, -4)
	sf:SetPoint("BOTTOMRIGHT", inset, "BOTTOMRIGHT", -22, 4)
	list.scroll = sf
	sf:SetScript("OnVerticalScroll", function()
		FauxScrollFrame_OnVerticalScroll(ROW_H, function() UpdateList(list) end)
	end)
	inset:SetScript("OnMouseWheel", function() ScrollBy(list, arg1) end)
	for i = 1, ROWS do list.rows[i] = MakeRow(list, i) end
end

list.fill = function(row, d)
	if d.icon then
		row.icon:SetTexture(d.icon)
		row.icon:Show()
	else
		row.icon:Hide()
	end
	Layout(row, list, d.icon ~= nil)
	if d.header then
		row.text:SetTextColor(1, .82, 0)
		row.bg:SetVertexColor(1, .82, 0, .12)
		row.bg:Show()
	elseif d.selected then
		row.text:SetTextColor(1, 1, 1)
		row.bg:SetVertexColor(.2, .4, .8, .35)
		row.bg:Show()
	elseif d.note then
		row.text:SetTextColor(.6, .6, .6)
		row.bg:Hide()
	else
		row.text:SetTextColor(1, 1, 1)
		row.bg:Hide()
	end
	row.text:SetText(d.text or "")
	row.right:SetText(d.right or "")
	if (d.right or "") == "" then
		-- nothing on the right, so the text may use the whole line
		row.text:SetWidth(list.rowW - (d.icon and 24 or 6) - 8)
	end
	if d.divider then
		-- centered label with a line on each side
		row.text:ClearAllPoints()
		row.text:SetPoint("CENTER", row, "CENTER", 0, 0)
		row.text:SetWidth(list.rowW - 20)
		row.text:SetJustifyH("CENTER")
		row.text:SetTextColor(.7, .7, .7)
		local half = (row.text:GetStringWidth() or 0) / 2 + 6
		row.lineL:ClearAllPoints()
		row.lineL:SetPoint("LEFT", row, "LEFT", 6, 0)
		row.lineL:SetPoint("RIGHT", row, "CENTER", -half, 0)
		row.lineR:ClearAllPoints()
		row.lineR:SetPoint("LEFT", row, "CENTER", half, 0)
		row.lineR:SetPoint("RIGHT", row, "RIGHT", -6, 0)
		row.lineL:Show(); row.lineR:Show()
	else
		row.text:SetJustifyH("LEFT")
		row.lineL:Hide(); row.lineR:Hide()
	end
end

list.enter = function(row)
	local d = row.data
	if not d or not d.tip then return end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip:SetText(d.tip[1])
	for i = 2, table.getn(d.tip) do GameTooltip:AddLine(d.tip[i], 1, 1, 1) end
	GameTooltip:Show()
end

list.click = function(row)
	local d = row.data
	if not d then return end
	if d.shiftAction and IsShiftKeyDown() then d.shiftAction(); return end
	if d.action then d.action() end
end

-------------------------------------------------------------------------------
-- Raid dropdown
-------------------------------------------------------------------------------
local DD_W = 190

local ddButton = CreateFrame("Button", "SHAttendanceRaidButton", Config)
ddButton:SetWidth(DD_W); ddButton:SetHeight(22)
ddButton:SetPoint("TOPLEFT", Config, "TOPLEFT", 14, -72)
ddButton:SetBackdrop(BOX_BACKDROP)
ddButton:SetBackdropColor(0, 0, 0, .6)
ddButton:SetBackdropBorderColor(.4, .4, .4, 1)
ddButton:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square")
AddBlend(ddButton:GetHighlightTexture())
local ddText = ddButton:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
ddText:SetPoint("LEFT", ddButton, "LEFT", 8, 0)
ddText:SetWidth(DD_W - 34); ddText:SetHeight(12)
ddText:SetJustifyH("LEFT")
local ddArrow = ddButton:CreateTexture(nil, "OVERLAY")
ddArrow:SetWidth(20); ddArrow:SetHeight(20)
ddArrow:SetPoint("RIGHT", ddButton, "RIGHT", -3, 0)
ddArrow:SetTexture("Interface\\ChatFrame\\UI-ChatIcon-ScrollDown-Up")

local popup = CreateFrame("Frame", "SHAttendanceRaidPopup", Config)
popup:Hide()
popup:SetFrameStrata("DIALOG")
popup:SetWidth(DD_W)
popup:SetPoint("TOPLEFT", ddButton, "BOTTOMLEFT", 0, -2)
popup:SetBackdrop(BOX_BACKDROP)
popup:SetBackdropColor(.05, .05, .05, .97)
popup:SetBackdropBorderColor(.6, .6, .6, 1)
popup:EnableMouse(true)

-- a click anywhere else closes the popup
local catcher = CreateFrame("Button", nil, UIParent)
catcher:Hide()
catcher:SetFrameStrata("DIALOG")
catcher:SetAllPoints(UIParent)
catcher:SetScript("OnClick", function() popup:Hide() end)

local pop = { name = "SHAttendanceRaidPop", box = popup, nRows = POP_ROWS, rowW = DD_W - 8, rightW = 40, rows = {}, data = {} }
local popOffset = 0

-- every known raid, then any other raid that is in the history
local function RaidChoices()
	local out, seen = {}, {}
	for i = 1, table.getn(S.RAIDS) do
		local name = S.RAIDS[i].name
		seen[name] = true
		table.insert(out, { raid = name, n = table.getn(S.Nights(name)) })
	end
	local recorded = S.RaidNames()
	for i = 1, table.getn(recorded) do
		if not seen[recorded[i]] then
			table.insert(out, { raid = recorded[i], n = table.getn(S.Nights(recorded[i])) })
		end
	end
	return out
end

local function UpdatePopup()
	local n = table.getn(pop.data)
	local maxOffset = n - POP_ROWS
	if maxOffset < 0 then maxOffset = 0 end
	if popOffset > maxOffset then popOffset = maxOffset end
	if popOffset < 0 then popOffset = 0 end
	local shown = n
	if shown > POP_ROWS then shown = POP_ROWS end
	popup:SetHeight(shown * ROW_H + 8)
	for i = 1, POP_ROWS do
		local row = pop.rows[i]
		local d = pop.data[popOffset + i]
		if d then
			row.data = d
			pop.fill(row, d)
			row:Show()
		else
			row.data = nil
			row:Hide()
		end
	end
end

pop.wheel = function(dir)
	popOffset = popOffset - dir
	UpdatePopup()
end

pop.fill = function(row, d)
	row.icon:Hide()
	Layout(row, pop, false)
	if d.n > 0 then
		row.text:SetTextColor(1, 1, 1)
		row.right:SetText("|cffd8d8d8" .. d.n .. "|r")
	else
		row.text:SetTextColor(.55, .55, .55)
		row.right:SetText("")
	end
	row.text:SetText(d.raid)
	if d.raid == S.selected then
		row.bg:SetVertexColor(.2, .4, .8, .35)
		row.bg:Show()
	else
		row.bg:Hide()
	end
end

pop.click = function(row)
	if not row.data then return end
	S.selected = row.data.raid
	S.expanded = nil
	popup:Hide()
	ResetScroll(list)
	UI.Refresh()
end

pop.enter = function(row)
	local d = row.data
	if not d then return end
	GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
	GameTooltip:SetText(d.raid)
	if d.n == 1 then
		GameTooltip:AddLine("1 raid night recorded", 1, 1, 1)
	elseif d.n > 1 then
		GameTooltip:AddLine(d.n .. " raid nights recorded", 1, 1, 1)
	else
		GameTooltip:AddLine("Nothing recorded yet", .6, .6, .6)
	end
	GameTooltip:Show()
end

for i = 1, POP_ROWS do pop.rows[i] = MakeRow(pop, i) end

popup:SetScript("OnShow", function()
	catcher:SetFrameLevel(popup:GetFrameLevel() - 1)
	catcher:Show()
end)
popup:SetScript("OnHide", function() catcher:Hide() end)

ddButton:SetScript("OnClick", function()
	if popup:IsShown() then
		popup:Hide()
		return
	end
	pop.data = RaidChoices()
	-- start the list so the selected raid is in view
	popOffset = 0
	for i = 1, table.getn(pop.data) do
		if pop.data[i].raid == S.selected then
			if i > POP_ROWS then popOffset = i - POP_ROWS end
			break
		end
	end
	popup:Show()
	UpdatePopup()
end)

-------------------------------------------------------------------------------
-- Search box
-------------------------------------------------------------------------------
local searchBox = CreateFrame("Frame", nil, Config)
searchBox:SetWidth(160); searchBox:SetHeight(22)
searchBox:SetPoint("TOPRIGHT", Config, "TOPRIGHT", -14, -72)
searchBox:SetBackdrop(BOX_BACKDROP)
searchBox:SetBackdropColor(0, 0, 0, .6)
searchBox:SetBackdropBorderColor(.4, .4, .4, 1)

local edit = CreateFrame("EditBox", "SHAttendanceSearch", searchBox)
edit:SetPoint("TOPLEFT", searchBox, "TOPLEFT", 7, -3)
edit:SetPoint("BOTTOMRIGHT", searchBox, "BOTTOMRIGHT", -7, 3)
edit:SetAutoFocus(false)
edit:SetMaxLetters(24)
edit:SetFontObject(GameFontHighlightSmall)

local placeholder = searchBox:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
placeholder:SetPoint("LEFT", searchBox, "LEFT", 8, 0)
placeholder:SetText("Search players...")

local function UpdatePlaceholder()
	if edit:GetText() == "" and not edit.focused then placeholder:Show() else placeholder:Hide() end
end

edit:SetScript("OnEscapePressed", function() this:ClearFocus() end)
edit:SetScript("OnEnterPressed", function() this:ClearFocus() end)
edit:SetScript("OnEditFocusGained", function() this.focused = true; UpdatePlaceholder() end)
edit:SetScript("OnEditFocusLost", function() this.focused = false; UpdatePlaceholder() end)
edit:SetScript("OnTextChanged", function()
	UpdatePlaceholder()
	ResetScroll(list)
	UI.Refresh()
end)

-------------------------------------------------------------------------------
-- Side tabs, spellbook style, down the right edge
-------------------------------------------------------------------------------
local tabs = {}

local function ShowTab(key)
	S.tab = key
	S.expanded = nil
	ResetScroll(list)
	UI.Refresh()
end
UI.ShowTab = ShowTab

for i = 1, table.getn(TABS) do
	local info = TABS[i]
	local t = CreateFrame("CheckButton", "SHAttendanceTab" .. i, Config)
	t:SetWidth(32); t:SetHeight(32)
	t:SetPoint("TOPLEFT", Config, "TOPLEFT", W - 4, -48 - (i - 1) * 44)
	local bg = t:CreateTexture(nil, "BACKGROUND")
	bg:SetTexture("Interface\\SpellBook\\SpellBook-SkillLineTab")
	bg:SetWidth(64); bg:SetHeight(64)
	bg:SetPoint("TOPLEFT", t, "TOPLEFT", -3, 11)
	t:SetNormalTexture(info.icon)
	t:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square")
	AddBlend(t:GetHighlightTexture())
	t:SetCheckedTexture("Interface\\Buttons\\CheckButtonHilight")
	AddBlend(t:GetCheckedTexture())
	t.key = info.key
	t.tip = info.tip
	t:SetScript("OnClick", function() ShowTab(this.key) end)
	t:SetScript("OnEnter", function()
		GameTooltip:SetOwner(this, "ANCHOR_RIGHT")
		GameTooltip:SetText(this.tip)
		GameTooltip:Show()
	end)
	t:SetScript("OnLeave", function() GameTooltip:Hide() end)
	tabs[i] = t
end

-------------------------------------------------------------------------------
-- What each tab lists
-------------------------------------------------------------------------------
local GREEN, RED, GREY, GOLD = "|cff40ff40", "|cffff6060", "|cff888888", "|cffffd100"

-- the last raid nights as marks, oldest first: green + came, red - missed
local function MarksText(marks, most)
	local first = table.getn(marks) - most + 1
	if first < 1 then first = 1 end
	local out = ""
	for i = first, table.getn(marks) do
		local m = marks[i]
		if m == "1" then out = out .. GREEN .. "+|r "
		elseif m == "0" then out = out .. RED .. "-|r "
		elseif m == "?" then out = out .. GOLD .. "?|r "
		elseif m == "=" then out = out .. GREY .. "=|r "
		else out = out .. GREY .. ".|r " end
	end
	return out
end

local function PlayerTip(raid, st)
	local th = S.Threshold()
	local limit = S.ResetLimit()
	local tip = { S.ColoredName(st.name) }
	local cls = S.db.classes[st.name]
	if cls then table.insert(tip, GREY .. S.ClassName(cls) .. "|r") end
	table.insert(tip, raid .. ": " .. GOLD .. st.count .. "|r toward loot")
	if th then
		if st.eligible then
			table.insert(tip, GREEN .. "Can roll on restricted loot|r")
		else
			table.insert(tip, RED .. "Needs " .. (th - st.count) .. " more to roll|r")
		end
	end
	if st.credit then
		table.insert(tip, GOLD .. "Count set by hand to " .. st.credit.n .. " on " .. S.FormatDate(st.credit.t) .. "|r")
	end
	table.insert(tip, "Came to " .. st.attended .. " of " .. st.nights .. " recorded raid nights")
	if st.streak > 0 then
		local line = "Missed the last " .. st.streak
		if limit then
			if st.wiped then
				line = line .. ", so the count started over"
			else
				line = line .. " (" .. limit .. " in a row resets)"
			end
		end
		table.insert(tip, line)
	end
	table.insert(tip, "Last came " .. S.FormatDate(st.last))
	table.insert(tip, " ")
	table.insert(tip, "Last raid nights, oldest first:")
	table.insert(tip, MarksText(st.marks, 16))
	table.insert(tip, " ")
	table.insert(tip, GREY .. "Click to set this count by hand|r")
	return tip
end

local function StandingRow(raid, st)
	local th = S.Threshold()
	local right
	if st.wiped then
		right = GREY .. "reset|r  " .. RED .. "0|r"
	elseif th and st.eligible then
		right = GREEN .. st.count .. "|r"
	elseif th then
		right = RED .. st.count .. "|r"
	else
		right = GOLD .. st.count .. "|r"
	end
	if st.credit then right = GREY .. "set|r  " .. right end
	local name = st.name
	return { text = S.ColoredName(name), right = right, tip = PlayerTip(raid, st), action = function() AskCount(raid, name) end }
end

local function StandingsLines(raid, filter)
	local lines = {}
	if not raid then
		table.insert(lines, { text = "Pick a raid from the list above.", note = true })
		return lines
	end
	local nights = S.Nights(raid)
	local n = table.getn(nights)
	table.insert(lines, { header = true, text = raid, right = n .. (n == 1 and " raid night" or " raid nights") })
	table.insert(lines, { icon = "Interface\\Icons\\Spell_ChargePositive", text = "Add a player or set a starting count...",
		tip = { "Add a player", "Type a name and a count, like: Fayz 3.", "Good for raids from before the addon.", "Click any player below to change their count." },
		action = function() AskNewPlayer(raid) end })
	if n == 0 and not S.HasCredits(S.db.raids[raid]) then
		table.insert(lines, { text = "No raid nights recorded for this raid yet.", note = true })
		table.insert(lines, { text = "Enter it with your raid group and it starts by itself,", note = true })
		table.insert(lines, { text = "or start one from the Raid night tab.", note = true })
		return lines
	end
	local all = S.Standings(raid, filter)
	if table.getn(all) == 0 then
		table.insert(lines, { text = "Nobody matches the search.", note = true })
		return lines
	end
	local th = S.Threshold()
	if not th then
		for i = 1, table.getn(all) do table.insert(lines, StandingRow(raid, all[i])) end
		return lines
	end
	local yes, no = {}, {}
	for i = 1, table.getn(all) do
		if all[i].eligible then table.insert(yes, all[i]) else table.insert(no, all[i]) end
	end
	table.insert(lines, { divider = true, text = "Can roll (" .. th .. " or more): " .. table.getn(yes) })
	for i = 1, table.getn(yes) do table.insert(lines, StandingRow(raid, yes[i])) end
	if table.getn(no) > 0 then
		table.insert(lines, { divider = true, text = "Not yet: " .. table.getn(no) })
		for i = 1, table.getn(no) do table.insert(lines, StandingRow(raid, no[i])) end
	end
	return lines
end

-- names on a raid night, sorted, each with their count for that raid
local function NightNames(raid, night, filter, lines)
	local names = {}
	local want = string.lower(filter or "")
	for name in pairs(night.who) do
		if S.Present(night, name) and (want == "" or string.find(string.lower(name), want, 1, true)) then table.insert(names, name) end
	end
	table.sort(names)
	for i = 1, table.getn(names) do
		local name = names[i]
		local st = S.Standing(raid, name)
		local row = StandingRow(raid, st)
		row.text = "    " .. row.text
		table.insert(row.tip, " ")
		table.insert(row.tip, GREY .. "Shift-click to take off this raid night|r")
		row.shiftAction = function()
			Confirm("Take " .. name .. " off the " .. raid .. " raid night of " .. S.FormatDate(night.t) .. "?", function()
				S.RemoveFromNight(name, raid, night.t)
			end)
		end
		table.insert(lines, row)
	end
end

local function TonightLines(filter)
	local lines = {}
	local night, raid = S.ActiveNight()
	if night then
		table.insert(lines, { header = true, text = raid, right = "since " .. date("%H:%M", night.t) })
		table.insert(lines, { icon = "Interface\\Icons\\INV_Misc_Note_01", text = "Take attendance now",
			tip = { "Take attendance now", "Marks everyone in the raid group present.", "This also happens by itself every minute." },
			action = function() S.TakeAttendance(true) end })
		table.insert(lines, { icon = "Interface\\Icons\\Spell_ChargePositive", text = "Add players by name...",
			tip = { "Add a player by name", "For someone who was there but not in the group,", "like a player on the bench." },
			action = function() AskAdd(raid, night.t) end })
		table.insert(lines, { icon = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01", text = RED .. "Delete this raid night (a pug)|r",
			tip = { "Delete this raid night", "For a run that shouldn't count, like a pug.", "Nobody gets credit for it, for everyone you sync with." },
			action = function()
				Confirm("Delete tonight's " .. raid .. " raid night? Nobody will get credit for it.", function() S.DeleteOpenNight() end)
			end })
		table.insert(lines, { icon = "Interface\\Icons\\Spell_ChargeNegative", text = "End this raid night",
			tip = { "End this raid night", "Stops marking people present.", "Starting it again tonight carries on the same raid night." },
			action = function() S.EndNight(true) end })
		table.insert(lines, { divider = true, text = "Here tonight: " .. S.NightSize(night) })
		NightNames(raid, night, filter, lines)
		return lines
	end
	table.insert(lines, { header = true, text = "No raid night going" })
	if S.db.autoTrack then
		table.insert(lines, { text = "Enter a raid with your raid group and it starts by itself.", note = true })
	else
		table.insert(lines, { text = "Starting by itself is off in Settings.", note = true })
	end
	local here = S.CurrentRaidZone()
	table.insert(lines, { divider = true, text = "Start one now" })
	local choices = RaidChoices()
	for i = 1, table.getn(choices) do
		local r = choices[i].raid
		local label = "Start " .. r
		if r == here then label = label .. GREY .. "  (you are here)|r" end
		table.insert(lines, { text = label, selected = (r == here), action = function()
			S.selected = r
			S.StartNight(r, true)
		end })
	end
	return lines
end

local function HistoryLines(raid, filter)
	local lines = {}
	if not raid then
		table.insert(lines, { text = "Pick a raid from the list above.", note = true })
		return lines
	end
	local nights = S.Nights(raid)
	local n = table.getn(nights)
	table.insert(lines, { header = true, text = raid, right = n .. (n == 1 and " raid night" or " raid nights") })
	table.insert(lines, { icon = "Interface\\Icons\\Spell_ChargePositive", text = "Add a past raid night...",
		tip = { "Add a past raid night", "For a raid night that wasn't recorded.", "Pick the date, then type who was there." },
		action = function() AskPastNight(raid) end })
	if n == 0 then
		table.insert(lines, { text = "No raid nights recorded for this raid yet.", note = true })
		return lines
	end
	-- newest first; click one to see who was there
	for i = n, 1, -1 do
		local night = nights[i]
		local key = night.t
		local open = S.IsOpenNight(raid, night)
		local label = S.FormatDate(night.t)
		if open then label = label .. GREEN .. "  (going now)|r" end
		local count = S.NightSize(night)
		table.insert(lines, {
			text = label,
			right = count .. " present",
			selected = (S.expanded == key),
			tip = { raid, "Started " .. S.FormatDateTime(night.t), count .. " present", " ", GREY .. "Click to see who was there|r" },
			action = function()
				if S.expanded == key then S.expanded = nil else S.expanded = key end
				UI.Refresh()
			end,
		})
		if S.expanded == key then
			NightNames(raid, night, filter, lines)
			table.insert(lines, { icon = "Interface\\Icons\\Spell_ChargePositive", text = "Add players to this raid night...",
				action = function() AskAdd(raid, key) end })
			table.insert(lines, { icon = "Interface\\Icons\\Spell_ChargeNegative", text = RED .. "Delete this raid night (a pug)|r",
				tip = { "Delete this raid night", "Everyone's counts are worked out again without it." },
				action = function()
					Confirm("Delete the " .. raid .. " raid night of " .. S.FormatDate(night.t) .. "?", function()
						S.expanded = nil
						S.DeleteNight(raid, key)
					end)
				end })
		end
	end
	return lines
end

-------------------------------------------------------------------------------
-- Settings tab
-------------------------------------------------------------------------------
local settings = CreateFrame("Frame", "SHAttendanceSettings", inset)
settings:SetAllPoints(inset)
settings:SetFrameLevel(inset:GetFrameLevel() + 3)
settings:EnableMouse(true)
settings:Hide()

-- the controls below are built on this panel
local panel = settings

local function SectionLabel(text, y)
	local fs = panel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	fs:SetPoint("TOPLEFT", panel, "TOPLEFT", 14, y)
	fs:SetText(text)
	return fs
end

local function Check(name, text, x, y, onClick)
	local cb = CreateFrame("CheckButton", name, panel, "UICheckButtonTemplate")
	cb:SetPoint("TOPLEFT", panel, "TOPLEFT", x, y)
	cb:SetWidth(24); cb:SetHeight(24)
	local label = getglobal(name .. "Text")
	if label then label:SetText(text) end
	cb:SetScript("OnClick", function() onClick(this:GetChecked() and true or false) end)
	return cb
end

local function Button(name, text, x, y, w, onClick)
	local b = CreateFrame("Button", name, panel, "UIPanelButtonTemplate")
	b:SetWidth(w); b:SetHeight(22)
	b:SetPoint("TOPLEFT", panel, "TOPLEFT", x, y)
	b:SetText(text)
	b:SetScript("OnClick", onClick)
	return b
end

local function Note(text, x, y, w)
	local fs = panel:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	fs:SetPoint("TOPLEFT", panel, "TOPLEFT", x, y)
	fs:SetWidth(w or 330)
	fs:SetJustifyH("LEFT")
	fs:SetText(text)
	return fs
end

-- a small box for a whole number; the value is saved on Enter or when you click away
local function NumberBox(name, x, y, key)
	local b = CreateFrame("EditBox", name, panel, "InputBoxTemplate")
	b:SetWidth(34); b:SetHeight(20)
	b:SetPoint("TOPLEFT", panel, "TOPLEFT", x, y)
	b:SetAutoFocus(false)
	b:SetNumeric(true)
	b:SetMaxLetters(2)
	b:SetJustifyH("CENTER")
	local function Save()
		local n = tonumber(this:GetText())
		if n and n >= 1 and not S.SettingsLocked() and S.db[key] ~= math.floor(n) then
			S.db[key] = math.floor(n)
			S.SettingsChanged()
		end
		this:SetText(tostring(S.db[key]))
	end
	b:SetScript("OnEnterPressed", function() this:ClearFocus() end)
	b:SetScript("OnEscapePressed", function() this:ClearFocus() end)
	b:SetScript("OnEditFocusGained", function() this.focused = true end)
	b:SetScript("OnEditFocusLost", function() this.focused = false; Save() end)
	return b
end

SectionLabel("Window", -8)

Note("Sort players by", 24, -38, 90)
local sortCount = Check("SHAttendanceSortCount", "Count", 110, -32, function() S.db.sort = "count"; S.UIChanged() end)
local sortName = Check("SHAttendanceSortName", "Name", 180, -32, function() S.db.sort = "name"; S.UIChanged() end)
Button("SHAttendanceResetSize", "Reset size", 262, -34, 98, function() UI.SetScale(1) end)

SectionLabel("Loot rule", -66)
local thresholdCheck = Check("SHAttendanceThresholdCheck", "Raids needed to roll on restricted loot", 20, -86, function(on)
	if S.SettingsLocked() then S.UIChanged(); return end
	S.db.useThreshold = on
	S.SettingsChanged()
end)
local thresholdBox = NumberBox("SHAttendanceThresholdBox", 300, -88, "threshold")
local resetCheck = Check("SHAttendanceResetCheck", "Missed raids in a row that reset the count", 20, -112, function(on)
	if S.SettingsLocked() then S.UIChanged(); return end
	S.db.useMissReset = on
	S.SettingsChanged()
end)
local resetBox = NumberBox("SHAttendanceResetBox", 300, -114, "missReset")
local ruleNote = Note("", 24, -140, 336)

SectionLabel("Raid nights", -182)
local autoCheck = Check("SHAttendanceAutoCheck", "Start by themselves", 20, -202, function(on) S.db.autoTrack = on; S.UIChanged() end)
local insideCheck = Check("SHAttendanceInsideCheck", "Only count players inside", 190, -202, function(on) S.db.insideOnly = on end)
local tooltipCheck = Check("SHAttendanceTooltipCheck", "Counts on tooltips", 20, -226, function(on) S.db.tooltip = on end)
local minimapCheck = Check("SHAttendanceMinimapCheck", "Minimap button", 190, -226, function(on)
	S.db.minimapHidden = not on
	if S.UpdateMinimapButton then S.UpdateMinimapButton() end
end)
local pugCheck = Check("SHAttendancePugCheck", "Skip pugs (less than half the raid from my guild)", 20, -250, function(on) S.db.skipPugs = on end)

SectionLabel("Selected raid", -294)
Button("SHAttendanceReport", "Post to raid chat", 20, -316, 130, function() S.PostReport(S.selected) end)
Button("SHAttendanceDeleteRaid", "Delete its history", 160, -316, 130, function()
	local raid = S.selected
	if not raid or not S.db.raids[raid] then
		S.Print("nothing recorded for that raid.")
		return
	end
	Confirm("Delete every " .. raid .. " raid night? With guild sync on it is deleted for everyone you share with. This cannot be undone.", function() S.DeleteRaid(raid) end)
end)

local function RefreshSettings()
	local byName = (S.db.sort == "name")
	sortCount:SetChecked(not byName and 1 or nil)
	sortName:SetChecked(byName and 1 or nil)
	thresholdCheck:SetChecked(S.db.useThreshold and 1 or nil)
	resetCheck:SetChecked(S.db.useMissReset and 1 or nil)
	if not thresholdBox.focused then thresholdBox:SetText(tostring(S.db.threshold)) end
	if not resetBox.focused then resetBox:SetText(tostring(S.db.missReset)) end
	local th, limit = S.Threshold(), S.ResetLimit()
	local rule
	if th then
		rule = "Players need " .. th .. " of a raid to roll on its restricted loot."
	else
		rule = "No loot requirement: everyone can roll. Counts are still kept."
	end
	if limit then
		rule = rule .. " Missing " .. limit .. " of that raid in a row puts their count back to 0."
	else
		rule = rule .. " Missed raids never reset the count."
	end
	local locked = S.SettingsLocked()
	if locked then
		rule = rule .. GREY .. " Set by the guild master.|r"
		thresholdCheck:Disable(); resetCheck:Disable()
	else
		thresholdCheck:Enable(); resetCheck:Enable()
	end
	thresholdBox:EnableMouse(not locked)
	resetBox:EnableMouse(not locked)
	ruleNote:SetText(rule)
	autoCheck:SetChecked(S.db.autoTrack and 1 or nil)
	insideCheck:SetChecked(S.db.insideOnly and 1 or nil)
	pugCheck:SetChecked(S.db.skipPugs and 1 or nil)
	tooltipCheck:SetChecked(S.db.tooltip and 1 or nil)
	minimapCheck:SetChecked(not S.db.minimapHidden and 1 or nil)
end

-------------------------------------------------------------------------------
-- Guild sync tab: share raid nights with the guild ranks the guild master picks
-------------------------------------------------------------------------------
local syncPanel = CreateFrame("Frame", "SHAttendanceSyncPanel", inset)
syncPanel:SetAllPoints(inset)
syncPanel:SetFrameLevel(inset:GetFrameLevel() + 3)
syncPanel:EnableMouse(true)
syncPanel:Hide()
panel = syncPanel

SectionLabel("Guild sync", -8)
local syncCheck = Check("SHAttendanceSyncCheck", "Share raid nights with my guild", 20, -28, function(on)
	if S.SettingsLocked() then S.UIChanged(); return end
	S.db.syncOn = on
	if on and S.SyncNow then S.SyncNow() end
	S.UIChanged()
end)
local forceButton = Button("SHAttendanceForceSync", "Sync now", 262, -30, 98, function()
	local ok, msg = S.ForceSync()
	S.Print(msg)
end)
forceButton:SetScript("OnEnter", function()
	GameTooltip:SetOwner(this, "ANCHOR_RIGHT")
	GameTooltip:SetText("Sync now")
	GameTooltip:AddLine("Guild master only.", 1, .82, 0)
	GameTooltip:AddLine("Sends your settings and every raid night to everyone", 1, 1, 1)
	GameTooltip:AddLine("online, and has them send back anything only they have.", 1, 1, 1)
	GameTooltip:AddLine("Sharing also happens by itself; use this if someone", .7, .7, .7)
	GameTooltip:AddLine("didn't update.", .7, .7, .7)
	GameTooltip:Show()
end)
forceButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
local guildNote = Note("", 24, -56, 336)
local activityNote = Note("", 24, -72, 336)

SectionLabel("Ranks that share", -100)
local rankNote = Note("", 24, -120, 336)
local MAX_RANKS = 10
local rankChecks = {}
for i = 1, MAX_RANKS do
	local col = math.mod(i - 1, 2)
	local rowN = math.floor((i - 1) / 2)
	local cb = Check("SHAttendanceRank" .. i, "", 20 + col * 170, -150 - rowN * 24, function(on)
		if this.rank then S.SetSyncRank(this.rank, on) end
	end)
	rankChecks[i] = cb
end

SectionLabel("Sharing now", -276)
local peersNote = Note("", 24, -294, 336)
local fileCheck = Check("SHAttendanceFileCheck", "Share between my accounts on this PC", 20, -326, function(on)
	S.db.fileSync = on
	if on and S.FileSync then S.FileSync() end
	S.UIChanged()
end)
local fileNote = Note("", 24, -352, 336)

local function Ago(t)
	local d = time() - t
	if d < 60 then return "just now" end
	if d < 3600 then return math.floor(d / 60) .. "m ago" end
	return math.floor(d / 3600) .. "h ago"
end

local function RefreshSync()
	syncCheck:SetChecked(S.SharingOn() and 1 or nil)
	if S.SettingsLocked() then syncCheck:Disable() else syncCheck:Enable() end
	if S.IsGuildMaster() and S.SyncActive() then forceButton:Enable() else forceButton:Disable() end
	fileCheck:SetChecked(S.db.fileSync and 1 or nil)
	if not S.FileSyncAvailable() then
		fileNote:SetText(RED .. "Needs SuperWoW.|r Without it each account only sees its own records.")
	elseif not S.db.fileSync then
		fileNote:SetText("Off. Each account only sees its own records.")
	elseif S.FileSyncError() then
		fileNote:SetText(RED .. "Problem: " .. S.FileSyncError() .. "|r")
	else
		fileNote:SetText("All your accounts and characters on this PC see the same records.")
	end
	local inGuild = IsInGuild and IsInGuild()
	local ranks = S.GuildRanks()
	local mine = S.MyRank()
	local gm = S.IsGuildMaster()
	if not inGuild then
		guildNote:SetText("You are not in a guild.")
	else
		local gname, rname = GetGuildInfo("player")
		guildNote:SetText("Guild: |cffffffff" .. (gname or "?") .. "|r   Your rank: |cffffffff" .. (rname or "?") .. "|r")
	end
	if not S.SharingOn() then
		activityNote:SetText("Sharing is off on this character.")
	elseif inGuild and not S.SyncActive() then
		activityNote:SetText(RED .. "Your rank does not share, so nothing is sent or received.|r")
	elseif S.syncLast then
		activityNote:SetText("Last update from " .. S.ColoredName(S.syncLast.from) .. " " .. Ago(S.syncLast.t) .. ".")
	else
		activityNote:SetText("Sharing is on and syncs by itself. Nothing new from the guild yet.")
	end
	if gm then
		rankNote:SetText("You are the guild master. Everyone's addon follows the ranks you pick here, and your loot rule.")
	elseif (S.db.syncVersion or 0) > 0 then
		rankNote:SetText("Picked by the guild master. Only they can change these, and the loot rule.")
	else
		rankNote:SetText("The guild master picks these. Until their addon shares a choice, the top two ranks share.")
	end
	local set = S.SyncRankSet()
	for i = 1, MAX_RANKS do
		local cb = rankChecks[i]
		local r = ranks[i]
		local label = getglobal(cb:GetName() .. "Text")
		if r then
			cb.rank = r.index
			if label then
				local text = r.name
				if r.index == mine then text = text .. GREY .. " (you)|r" end
				label:SetText(text)
			end
			cb:SetChecked(set[r.index] and 1 or nil)
			if gm and r.index ~= 0 then
				cb:Enable()
				if label then label:SetTextColor(1, 1, 1) end
			else
				cb:Disable()
				if label then label:SetTextColor(.6, .6, .6) end
			end
			cb:Show()
		else
			cb.rank = nil
			cb:Hide()
		end
	end
	local names = {}
	for name, t in pairs(S.syncPeers) do
		if time() - t < 900 then table.insert(names, S.ColoredName(name)) end
	end
	table.sort(names)
	if table.getn(names) > 0 then
		peersNote:SetText("Heard from in the last 15 minutes: " .. table.concat(names, ", "))
	else
		peersNote:SetText("Nobody else with SHAttendance has been heard from in the last 15 minutes.")
	end
end

-------------------------------------------------------------------------------
-- Scale grip (bottom-right corner), the same as SHAlts.
-- Drag to scale the whole window, right-click to reset to 100%.
-------------------------------------------------------------------------------
local function SetWindowScale(s, absLeft, absTop)
	if s < MIN_SCALE then s = MIN_SCALE end
	if s > MAX_SCALE then s = MAX_SCALE end
	s = math.floor(s * 100 + .5) / 100
	if not absLeft then
		local eff = Config:GetEffectiveScale()
		absLeft = Config:GetLeft() * eff
		absTop = Config:GetTop() * eff
	end
	Config:SetScale(s)
	-- keep the top-left corner where it was on screen
	local eff = Config:GetEffectiveScale()
	Config:ClearAllPoints()
	Config:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", absLeft / eff, absTop / eff)
	if S.db then S.db.scale = s end
end

local grip = CreateFrame("Button", "SHAttendanceScaleGrip", Config)
grip:SetWidth(16); grip:SetHeight(16)
grip:SetPoint("BOTTOMRIGHT", Config, "BOTTOMRIGHT", -10, 10)
grip:SetFrameLevel(Config:GetFrameLevel() + 10)
grip:EnableMouse(true)
grip:RegisterForClicks("LeftButtonUp", "RightButtonUp")
grip:SetNormalTexture(S.MEDIA .. "SizeGrabber-Up")
grip:SetPushedTexture(S.MEDIA .. "SizeGrabber-Down")
grip:SetHighlightTexture(S.MEDIA .. "SizeGrabber-Highlight")
grip:SetScript("OnEnter", function()
	GameTooltip:SetOwner(this, "ANCHOR_RIGHT")
	GameTooltip:SetText("Drag to resize")
	GameTooltip:AddLine("Right-click to reset", 1, 1, 1)
	GameTooltip:Show()
end)
grip:SetScript("OnLeave", function()
	if not this.sizing then GameTooltip:Hide() end
end)
grip:SetScript("OnMouseDown", function()
	if arg1 == "LeftButton" then
		local eff = Config:GetEffectiveScale()
		this.left = Config:GetLeft() * eff
		this.top = Config:GetTop() * eff
		this.sizing = true
		this:SetButtonState("PUSHED", 1)   -- stay pressed for the whole drag
	elseif arg1 == "RightButton" then
		SetWindowScale(1)
	end
end)
grip:SetScript("OnMouseUp", function()
	if this.sizing then
		this.sizing = false
		this:SetButtonState("NORMAL")
		GameTooltip:Hide()
	end
end)
grip:SetScript("OnUpdate", function()
	if not this.sizing then return end
	local cx, cy = GetCursorPosition()
	-- size the window so its bottom-right corner follows the cursor
	local wantEff = ((cx - this.left) / W + (this.top - cy) / H) / 2
	SetWindowScale(wantEff / UIParent:GetEffectiveScale(), this.left, this.top)
	GameTooltip:SetOwner(this, "ANCHOR_RIGHT")
	GameTooltip:SetText("Scale: " .. math.floor((S.db.scale or 1) * 100 + .5) .. "%")
	GameTooltip:Show()
end)

-------------------------------------------------------------------------------
-- Refresh and public functions
-------------------------------------------------------------------------------
local function RefreshInner()
	if not Config:IsShown() or not S.db then return end

	-- pick a raid: tonight's, the one you are in, or the first with history
	if not S.selected then
		local _, raid = S.ActiveNight()
		S.selected = raid or S.CurrentRaidZone() or S.RaidNames()[1] or S.RAIDS[1].name
	end
	ddText:SetText(GOLD .. S.selected .. "|r")
	if popup:IsShown() then
		pop.data = RaidChoices()
		UpdatePopup()
	end

	if S.tab == "settings" or S.tab == "sync" then
		popup:Hide()
		list.data = {}
		UpdateList(list)
		if S.tab == "settings" then
			syncPanel:Hide()
			settings:Show()
			RefreshSettings()
		else
			settings:Hide()
			syncPanel:Show()
			RefreshSync()
		end
	else
		settings:Hide()
		syncPanel:Hide()
		local filter = edit:GetText()
		if S.tab == "tonight" then
			list.data = TonightLines(filter)
		elseif S.tab == "history" then
			list.data = HistoryLines(S.selected, filter)
		else
			list.data = StandingsLines(S.selected, filter)
		end
		UpdateList(list)
	end

	for i = 1, table.getn(tabs) do
		tabs[i]:SetChecked(tabs[i].key == S.tab and 1 or nil)
	end

	local night, raid = S.ActiveNight()
	if night then
		statusLine:SetText(GREEN .. "Tracking|r " .. raid .. "  |cffaaaaaa(" .. S.NightSize(night) .. " here)|r")
	else
		local th, limit = S.Threshold(), S.ResetLimit()
		local text = th and ("Loot: " .. th .. "+ raids") or "Loot: no requirement"
		if limit then text = text .. "  |cffaaaaaa(reset after " .. limit .. " missed)|r" end
		statusLine:SetText(text)
	end
end

function UI.Refresh()
	local ok, err = pcall(RefreshInner)
	if not ok and not S.refreshWarned then
		S.refreshWarned = true
		S.Print("|cffff5555window error|r " .. tostring(err))
	end
end

function UI.ApplyLook()
	if not S.db then return end
	Config:SetScale(S.db.scale or 1)
	Config:SetBackdropColor(0, 0, 0, .9)
end

function UI.SetScale(s)
	if Config:GetLeft() then
		SetWindowScale(s)
	else
		S.db.scale = s
		UI.ApplyLook()
	end
end

function UI.Show()
	UI.ApplyLook()
	Config:Show()
end

function UI.Toggle()
	if Config:IsShown() then Config:Hide() else UI.Show() end
end

Config:SetScript("OnShow", function() UI.Refresh() end)
Config:SetScript("OnHide", function() edit:ClearFocus(); popup:Hide() end)

S.On("PLAYER_LOGIN", function() UI.ApplyLook() end)

end)
