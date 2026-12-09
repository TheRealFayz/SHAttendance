-------------------------------------------------------------------------------
-- Recording raid nights. When you enter a raid with a raid group, a raid night
-- starts for it (or carries on, if one for that raid started in the last 12
-- hours). While it is going, everyone in the raid group is marked present:
-- each time the group changes, and once a minute in case something was missed.
-- Players who were there at any moment of the night count as attending.
-------------------------------------------------------------------------------
local S = SHAttendance

S.Try("Tracker.lua", function()

local NIGHT_LENGTH = 12 * 3600   -- a raid night older than this is closed
local SNAP_EVERY = 60             -- seconds between roster checks during a raid night

-- zone names the game gives that differ from the raid's name
local ZONE_RAID = {
	["Ahn'Qiraj"] = "Temple of Ahn'Qiraj",
	["The Temple of Ahn'Qiraj"] = "Temple of Ahn'Qiraj",
	["Tower of Karazhan"] = "Upper Karazhan Halls",
	["Karazhan"] = "Lower Karazhan Halls",
}

local KNOWN = {}
for i = 1, table.getn(S.RAIDS) do KNOWN[S.RAIDS[i].name] = true end

-- the raid you are standing in, or nil
function S.CurrentRaidZone()
	local zone = GetRealZoneText and GetRealZoneText() or ""
	if zone == "" then return nil end
	if ZONE_RAID[zone] then return ZONE_RAID[zone] end
	if KNOWN[zone] then return zone end
	-- a raid we have no name for yet: trust the game if it can tell us
	if IsInInstance then
		local inside, kind = IsInInstance()
		if inside and kind == "raid" then return zone end
	end
	return nil
end

local function InRaidGroup()
	return GetNumRaidMembers and GetNumRaidMembers() > 0
end

function S.ActiveNight()
	local a = S.db and S.db.active
	if not a then return nil end
	local night = S.FindNight(a.raid, a.t or -1)
	if not night then
		S.db.active = nil
		return nil
	end
	return night, a.raid
end

-- close the raid night if it has run past its length
local function ExpireNight()
	local night = S.ActiveNight()
	if night and time() - night.t > NIGHT_LENGTH then S.db.active = nil end
end

-- Record everyone in the raid group on the open raid night.
-- Returns how many were added this time.
function S.TakeAttendance(verbose)
	local night, raid = S.ActiveNight()
	if not night then
		if verbose then S.Print("no raid night is going. Use /shatt start, or enter a raid.") end
		return 0
	end
	if not InRaidGroup() then
		if verbose then S.Print("you are not in a raid group.") end
		return 0
	end
	local here = GetRealZoneText and GetRealZoneText() or ""
	local added = {}
	local now = time()
	for i = 1, GetNumRaidMembers() do
		local name, _, _, _, _, class, zone, online = GetRaidRosterInfo(i)
		if name and name ~= UNKNOWNOBJECT and name ~= "Unknown" then
			local token = class
			if not token then _, token = UnitClass("raid" .. i) end
			if token then S.db.classes[name] = token end
			local counts = online
			if S.db.insideOnly and zone ~= here then counts = false end
			-- someone an officer took off the raid night stays off
			if counts and not night.who[name] and not (night.gone and night.gone[name]) then
				night.who[name] = now
				table.insert(added, name)
			end
		end
	end
	night.last = now
	local n = table.getn(added)
	if verbose then
		S.Print(raid .. ": " .. S.NightSize(night) .. " present" .. (n > 0 and (" (" .. n .. " new)") or ""))
	end
	if n > 0 then S.NightChanged(raid, night, added) end
	return n
end

-- Start (or carry on) a raid night for a raid.
function S.StartNight(raid, verbose)
	if not raid or raid == "" then return end
	ExpireNight()
	local open, activeRaid = S.ActiveNight()
	if open and activeRaid == raid then
		if verbose then S.Print(raid .. " raid night is already going.") end
		S.TakeAttendance(verbose)
		return
	end
	-- carry on a recent raid night of this raid (back after a wipe run, MC then
	-- BWL then MC, or started again after ending it by mistake)
	local nights = S.Nights(raid)
	local last = nights[table.getn(nights)]
	S.db.skipRaid = nil
	local night, resumed
	if last and time() - last.t < NIGHT_LENGTH then
		night = last
		last.closed = nil
		resumed = true
	else
		night = S.NewNight(raid)
	end
	S.db.active = { raid = raid, t = night.t }
	S.Print("tracking |cffffd100" .. raid .. "|r" .. (resumed and " (carrying on tonight's raid night)" or ""))
	S.TakeAttendance(false)
	S.UIChanged()
end

-- delete the raid night going now, like a pug that shouldn't count
function S.DeleteOpenNight()
	local night, raid = S.ActiveNight()
	if not night then return nil end
	S.DeleteNight(raid, night.t)
	S.db.skipRaid = { raid = raid, t = time() }
	S.Print("deleted tonight's " .. raid .. " raid night. It won't start again by itself tonight; /shatt start starts it.")
	return raid
end

function S.EndNight(verbose)
	local night, raid = S.ActiveNight()
	if not night then
		if verbose then S.Print("no raid night is going.") end
		return
	end
	S.TakeAttendance(false)
	night.closed = true
	S.db.active = nil
	S.Print("ended " .. raid .. " raid night, " .. S.NightSize(night) .. " present.")
	S.UIChanged()
end

-- Starts tracking by itself when you are in a raid group inside a raid.
-- "Is this a <guild> raid?" is asked as soon as you join a raid group (or log
-- in already in one). The answer holds for that raid group: Yes records every
-- raid you enter with it, No records none. Leaving the raid group, or 12 hours
-- passing, forgets the answer.
local asking       -- true while the question is up, so it isn't asked twice
local wasInRaid = false
local AutoCheck

local function Answer()
	local a = S.db.groupAnswer
	if a and time() - a.t < NIGHT_LENGTH then return a.yes end
	return nil
end

StaticPopupDialogs["SHATTENDANCE_GUILDRAID"] = {
	text = "%s",
	button1 = YES,
	button2 = NO,
	OnAccept = function()
		S.db.groupAnswer = { yes = true, t = time() }
		S.Print("recording this raid group's raids.")
		AutoCheck()
	end,
	OnCancel = function(_, reason)
		-- only a real No counts; the box closing any other way asks again later
		if reason == "timeout" or reason == "override" then return end
		S.db.groupAnswer = { yes = false, t = time() }
		S.Print("not recording this raid group. /shatt start records a raid after all.")
	end,
	OnHide = function() asking = nil end,
	timeout = 0,
	whileDead = 1,
	exclusive = 1,
}

local function AskGuildRaid()
	if asking then return end
	asking = true
	local guild = IsInGuild and IsInGuild() and GetGuildInfo("player")
	local text
	if guild then
		text = "Is this a <" .. guild .. "> raid?"
	else
		text = "Is this a guild raid?"
	end
	local raid = S.CurrentRaidZone()
	if raid then text = text .. "\n\n" .. raid end
	text = text .. "\n\nYes records attendance for this raid group."
	StaticPopup_Show("SHATTENDANCE_GUILDRAID", text)
end

-- called when the raid group may have changed: ask on joining, forget on leaving
local function GroupCheck()
	if not S.db then return end
	if InRaidGroup() then
		wasInRaid = true
		if S.db.autoTrack and S.db.askFirst and Answer() == nil and not S.ActiveNight() then AskGuildRaid() end
	elseif wasInRaid then
		wasInRaid = false
		S.db.groupAnswer = nil
	end
end

AutoCheck = function()
	if not S.db then return end
	ExpireNight()
	if not S.db.autoTrack or not InRaidGroup() then return end
	local raid = S.CurrentRaidZone()
	if not raid then return end
	local _, activeRaid = S.ActiveNight()
	if activeRaid ~= raid then
		-- a raid night you ended yourself tonight stays ended until you start it again
		local nights = S.Nights(raid)
		local last = nights[table.getn(nights)]
		if last and last.closed and time() - last.t < NIGHT_LENGTH then return end
		-- a raid night deleted tonight (a pug) isn't started again by itself
		local skip = S.db.skipRaid
		if skip and skip.raid == raid and time() - skip.t < NIGHT_LENGTH then return end
		-- tonight's raid night already going (from earlier, or from another
		-- officer through sync): carry on without asking
		if last and time() - last.t < NIGHT_LENGTH then
			S.StartNight(raid, false)
		elseif not S.db.askFirst or Answer() == true then
			S.StartNight(raid, false)
		elseif Answer() == nil then
			AskGuildRaid()
		end
	else
		S.TakeAttendance(false)
	end
end

S.On("PLAYER_ENTERING_WORLD", function() S.After(3, function() GroupCheck(); AutoCheck() end) end)
S.On("ZONE_CHANGED_NEW_AREA", function() S.After(1, AutoCheck) end)
S.On("RAID_ROSTER_UPDATE", function()
	GroupCheck()
	if S.ActiveNight() then S.TakeAttendance(false) else AutoCheck() end
end)

local snapClock = 0
S.AddTick(function(elapsed)
	snapClock = snapClock + elapsed
	if snapClock < SNAP_EVERY then return end
	snapClock = 0
	if not S.db then return end
	ExpireNight()
	local _, raid = S.ActiveNight()
	if raid and InRaidGroup() and S.CurrentRaidZone() == raid then S.TakeAttendance(false) end
end)

-------------------------------------------------------------------------------
-- Posting who can roll in raid chat
-------------------------------------------------------------------------------
-- the raid to report on: the one typed, the open raid night, the one you are in
function S.ReportRaid(text)
	if text and text ~= "" then return S.MatchRaidName(text) end
	local _, raid = S.ActiveNight()
	return raid or S.CurrentRaidZone()
end

local function Send(line, channel)
	if channel then SendChatMessage(line, channel) else S.Print(line) end
end

-- sends a list of names in as few chat lines as fit
local function SendList(prefix, names, channel)
	local line = prefix
	for i = 1, table.getn(names) do
		local add = names[i]
		if line ~= prefix then add = ", " .. add end
		if string.len(line) + string.len(add) > 240 then
			Send(line, channel)
			line = prefix .. names[i]
		else
			line = line .. add
		end
	end
	Send(line, channel)
end

function S.PostReport(text)
	local raid = S.ReportRaid(text)
	if not raid then
		S.Print("which raid? Use /shatt report bwl, or pick one in the window.")
		return
	end
	local th = S.Threshold()
	local channel
	if InRaidGroup() then channel = "RAID" end

	-- in a raid group, report the people in the group; otherwise everyone on record
	local who = {}
	if channel then
		for i = 1, GetNumRaidMembers() do
			local name = GetRaidRosterInfo(i)
			if name then table.insert(who, S.Standing(raid, name)) end
		end
		table.sort(who, function(a, b)
			if a.count ~= b.count then return a.count > b.count end
			return a.name < b.name
		end)
	else
		who = S.Standings(raid)
	end

	local yes, no = {}, {}
	for i = 1, table.getn(who) do
		local st = who[i]
		local entry = st.name .. " " .. st.count
		if st.eligible then table.insert(yes, entry) else table.insert(no, entry) end
	end

	if th then
		Send(raid .. " attendance: " .. th .. " or more raids needed to roll.", channel)
		if table.getn(yes) > 0 then SendList("Can roll: ", yes, channel) else Send("Can roll: nobody yet", channel) end
		if table.getn(no) > 0 then SendList("Not yet: ", no, channel) end
	else
		Send(raid .. " attendance (no loot requirement):", channel)
		SendList("", yes, channel)
	end
end

-------------------------------------------------------------------------------
-- Player tooltips: the count for the raid you are in
-------------------------------------------------------------------------------
S.On("UPDATE_MOUSEOVER_UNIT", function()
	if not S.db or not S.db.tooltip then return end
	if not UnitIsPlayer("mouseover") then return end
	local _, raid = S.ActiveNight()
	raid = raid or S.CurrentRaidZone()
	if not raid or not S.db.raids[raid] then return end
	local name = UnitName("mouseover")
	if not name then return end
	local st = S.Standing(raid, name)
	local th = S.Threshold()
	local text = S.ShortName(raid) .. " attendance: " .. st.count
	if th then
		if st.eligible then
			GameTooltip:AddLine(text .. "  (can roll)", .25, 1, .25)
		else
			GameTooltip:AddLine(text .. "  (needs " .. th .. ")", 1, .4, .4)
		end
	else
		GameTooltip:AddLine(text, 1, .82, 0)
	end
	GameTooltip:Show()
end)

end)
