-------------------------------------------------------------------------------
-- SHAttendance core: namespace, saved variables, helpers, events, timers, slash
-- Written for the 1.12 client (Lua 5.0): no # operator, no string.match,
-- no select/varargs, no % operator.
-------------------------------------------------------------------------------
SHAttendance = SHAttendance or {}
local S = SHAttendance

S.MEDIA = "Interface\\AddOns\\SHAttendance\\Textures\\"
S.TAG = "|cff66ccffSHAttendance|r: "
S.VERSION = "1.2"

-- the shared SH logo is tinted green here, to tell this addon apart from the others
function S.Tint(tex)
	tex:SetVertexColor(.45, 1, .45)
end

function S.Print(msg)
	DEFAULT_CHAT_FRAME:AddMessage(S.TAG .. tostring(msg))
end

-- Runs a chunk of setup code. If it errors, the message is shown in chat at
-- login (1.12 hides Lua errors by default), so a broken part never fails silently.
function S.Try(label, fn)
	local ok, err = pcall(fn)
	if not ok then
		S.loadErrors = S.loadErrors or {}
		table.insert(S.loadErrors, label .. ": " .. tostring(err))
	end
	return ok
end

-------------------------------------------------------------------------------
-- Events, timers and the update tick all run off one hidden frame
-------------------------------------------------------------------------------
local driver = CreateFrame("Frame")
local handlers = {}
local timers = {}
local ticks = {}

-- runs fn(elapsed) every frame
function S.AddTick(fn)
	table.insert(ticks, fn)
end

-- several files may listen to the same event; handlers run in load order
function S.On(ev, fn)
	if not handlers[ev] then
		handlers[ev] = {}
		driver:RegisterEvent(ev)
	end
	table.insert(handlers[ev], fn)
end

function S.After(delay, fn)
	table.insert(timers, { t = GetTime() + delay, fn = fn })
end

local function RunTimers()
	local now = GetTime()
	local i = 1
	while i <= table.getn(timers) do
		local tm = timers[i]
		if now >= tm.t then
			table.remove(timers, i)
			tm.fn()
		else
			i = i + 1
		end
	end
end

driver:SetScript("OnEvent", function()
	local list = handlers[event]
	if list then
		for i = 1, table.getn(list) do list[i](arg1) end
	end
end)

driver:SetScript("OnUpdate", function()
	if table.getn(timers) > 0 then RunTimers() end
	for i = 1, table.getn(ticks) do ticks[i](arg1 or 0) end
end)

-------------------------------------------------------------------------------
-- Saved variables
-------------------------------------------------------------------------------
local DEFAULTS = {
	scale = 1,
	minimapPos = 200,
	minimapHidden = false,
	useThreshold = true,   -- false: no loot requirement at all
	threshold = 3,         -- raids attended needed to roll on that raid's restricted loot
	useMissReset = true,   -- false: missed raids never wipe the count
	missReset = 4,         -- this many missed raids in a row puts the count back to 0
	autoTrack = true,      -- start a raid night by itself on entering a raid with a raid group
	insideOnly = false,    -- true: only players inside the raid count, not the whole raid group
	askFirst = true,       -- ask "Is this a guild raid?" before recording a new raid night
	tooltip = true,        -- add the count to player tooltips while in a raid
	sort = "count",        -- "count" or "name"
	syncOn = true,         -- share raid nights with guild members of the chosen ranks
	syncRanks = "0,1",     -- rank numbers that share (0 is the guild master); set by the guild master
	syncVersion = 0,       -- when the guild master last changed the shared settings
	fileSync = true,       -- share with your other accounts on this PC (needs SuperWoW)
	rulesT = 0,            -- when the loot rule or ranks last changed here
}

S.On("ADDON_LOADED", function(name)
	if not name or not string.find(string.lower(name), "^shattendance") then return end
	if type(SHAttendanceDB) ~= "table" then SHAttendanceDB = {} end
	local db = SHAttendanceDB
	for k, v in pairs(DEFAULTS) do
		if db[k] == nil then db[k] = v end
	end
	if type(db.raids) ~= "table" then db.raids = {} end       -- raid name -> { nights = { ... } }
	if type(db.classes) ~= "table" then db.classes = {} end   -- player name -> class token
	if type(db.deleted) ~= "table" then db.deleted = {} end   -- { raid, t } of deleted raid nights
	-- earlier versions pointed at the open raid night by its place in the list
	if db.active and not db.active.t then db.active = nil end
	S.db = db
end)

-------------------------------------------------------------------------------
-- Helpers
-------------------------------------------------------------------------------
function S.Trim(s)
	s = string.gsub(s or "", "^%s+", "")
	s = string.gsub(s, "%s+$", "")
	return s
end

-- "fayz" -> "Fayz", the way the game spells names
function S.ProperName(s)
	s = S.Trim(s)
	if s == "" then return "" end
	return string.upper(string.sub(s, 1, 1)) .. string.lower(string.sub(s, 2))
end

function S.ClassHex(class)
	local c = class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[class]
	if not c then return "|cffffffff" end
	return string.format("|cff%02x%02x%02x",
		math.floor(c.r * 255 + .5), math.floor(c.g * 255 + .5), math.floor(c.b * 255 + .5))
end

function S.ClassName(class)
	if not class then return "" end
	return string.upper(string.sub(class, 1, 1)) .. string.lower(string.sub(class, 2))
end

-- "|cffRRGGBBName|r" in the player's class color, when we know it
function S.ColoredName(name)
	local class = S.db and S.db.classes[name]
	return S.ClassHex(class) .. (name or "?") .. "|r"
end

function S.FormatDate(t)
	if not t or t <= 0 then return "never" end
	return date("%m/%d/%Y", t)
end

function S.FormatDateTime(t)
	if not t or t <= 0 then return "?" end
	return date("%m/%d/%Y  %H:%M", t)
end

function S.UIChanged()
	if S.UI and S.UI.Refresh then S.UI.Refresh() end
end

-------------------------------------------------------------------------------
-- Slash commands
-------------------------------------------------------------------------------
local function Help()
	S.Print("commands (/shattendance or /shatt):")
	S.Print("  (nothing)          open or close the window")
	S.Print("  start [raid]       start a raid night (the raid you are in if no name)")
	S.Print("  take               record everyone in the raid group now")
	S.Print("  end                end the raid night")
	S.Print("  delete             delete tonight's raid night (a pug)")
	S.Print("  add <names>        mark players present at this raid night")
	S.Print("  set <raid> <name> <count>   set a player's count by hand")
	S.Print("  remove <name>      take a player off this raid night")
	S.Print("  check <name>       show a player's counts for every raid")
	S.Print("  report [raid]      post who meets the loot requirement in raid chat")
	S.Print("  ping               see which guild members have the addon and are sharing")
	S.Print("  debug              show guild sync details, for troubleshooting")
	S.Print("Everything else is in the Settings tab of the window.")
end

S.On("PLAYER_LOGIN", function()
	if S.loadErrors then
		S.After(2, function()
			for i = 1, table.getn(S.loadErrors) do
				S.Print("|cffff5555load error|r " .. S.loadErrors[i])
			end
		end)
	end
end)

local function Run(msg)
	if not S.db then return end
	local _, _, cmd, rest = string.find(msg or "", "^%s*(%S*)%s*(.-)%s*$")
	cmd = string.lower(cmd or "")
	rest = rest or ""

	if cmd == "" or cmd == "show" or cmd == "toggle" then
		S.UI.Toggle()
	elseif cmd == "start" then
		local raid = S.Trim(rest)
		if raid == "" then raid = S.CurrentRaidZone() end
		if not raid then
			S.Print("you are not in a raid. Use /shatt start <raid name>.")
		else
			S.StartNight(S.MatchRaidName(raid), true)
		end
	elseif cmd == "take" or cmd == "snapshot" then
		S.TakeAttendance(true)
	elseif cmd == "end" or cmd == "stop" then
		S.EndNight(true)
	elseif cmd == "delete" then
		if not S.DeleteOpenNight() then
			S.Print("no raid night is going. Delete past raid nights on the History tab.")
		end
	elseif cmd == "add" then
		S.Print(S.AddManyToNight(rest))
	elseif cmd == "remove" or cmd == "del" then
		local ok, why = S.RemoveFromNight(rest)
		S.Print(ok and ("removed " .. S.ProperName(rest)) or why)
	elseif cmd == "set" then
		local _, _, raidText, name, n = string.find(rest, "^(.-)%s+(%S+)%s+(%d*)$")
		if not raidText then _, _, raidText, name = string.find(rest, "^(.-)%s+(%S+)$") end
		if not raidText or raidText == "" then
			S.Print("use /shatt set bwl Fayz 3 (leave the number off to clear it)")
		else
			local raid = S.MatchRaidName(raidText)
			local ok, why = S.SetCount(raid, name, n or "")
			S.Print(ok and (raid .. ": " .. S.ProperName(name) .. " set to " .. ((n and n ~= "") and n or "the recorded count")) or why)
		end
	elseif cmd == "ping" then
		S.SyncPing()
	elseif cmd == "debug" then
		S.SyncDebug()
	elseif cmd == "sync" then
		S.Print((S.SyncNow and S.SyncNow()) and "asked the guild for anything new" or "sharing is off, or your rank does not share")
	elseif cmd == "check" then
		local rows = S.CheckReport(rest)
		for i = 1, table.getn(rows) do S.Print(rows[i]) end
	elseif cmd == "report" then
		S.PostReport(S.Trim(rest))
	else
		Help()
	end
end

-- errors from a command show up in chat instead of vanishing
SLASH_SHATTENDANCE1 = "/shattendance"
SLASH_SHATTENDANCE2 = "/shatt"
SLASH_SHATTENDANCE3 = "/attendance"
SlashCmdList["SHATTENDANCE"] = function(msg)
	local ok, err = pcall(Run, msg)
	if not ok then S.Print("|cffff5555error|r " .. tostring(err)) end
end

-------------------------------------------------------------------------------
-- End of life: SHAttendance has been merged into SHRaidOrganizer. Every login
-- says so in chat and shows a popup with the link ready to copy.
-------------------------------------------------------------------------------
S.EOL_URL = "https://github.com/TheRealFayz/SHRaidOrganizer"

StaticPopupDialogs["SHATTENDANCE_EOL"] = {
	text = "|cff66ccffSHAttendance|r is no longer maintained.\n\nIt has been merged into |cff66ff66SHRaidOrganizer|r, which now tracks raid attendance. Please install SHRaidOrganizer and remove SHAttendance.\n\nPress Ctrl+C to copy the link:",
	button1 = OKAY,
	hasEditBox = 1,
	maxLetters = 200,
	OnShow = function()
		local box = getglobal(this:GetName() .. "EditBox")
		box:SetWidth(260)
		box:SetText(S.EOL_URL)
		box:SetFocus()
		box:HighlightText()
	end,
	OnHide = function()
		local box = getglobal(this:GetName() .. "EditBox")
		box:SetText("")
		box:SetWidth(130)
	end,
	EditBoxOnEnterPressed = function() this:GetParent():Hide() end,
	EditBoxOnEscapePressed = function() this:GetParent():Hide() end,
	timeout = 0,
	whileDead = 1,
	hideOnEscape = 1,
}

function S.ShowEOL()
	S.Print("|cffff5555This addon is no longer maintained.|r It has been merged into |cff66ff66SHRaidOrganizer|r. Please switch: " .. S.EOL_URL)
	StaticPopup_Show("SHATTENDANCE_EOL")
end

S.On("PLAYER_LOGIN", function()
	S.After(5, S.ShowEOL)
end)
