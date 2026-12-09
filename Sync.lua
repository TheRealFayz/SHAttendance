-------------------------------------------------------------------------------
-- Guild sync. Raid nights are shared over the hidden guild addon channel with
-- guild members whose rank the guild master has picked. Each player's rank is
-- read from the guild roster, never from the message, so nobody can pretend.
--
-- What is sent:
--   S  a summary: for each raid, how many raid nights and a check number.
--      Sent at login, then every 5 minutes if anything changed (every 30
--      minutes otherwise, to catch anything missed). Anyone whose data differs answers
--      with their raid nights for that raid, then their own summary, so both
--      sides end up with everything.
--   N  one raid night (or part of one): who was marked present or taken off,
--      and when. Also sent live while a raid night is going.
--   D  a raid night was deleted.
--   A  a player's count was set by hand (or cleared).
--   R  "I am answering this summary", so others don't answer it too.
--   C  the guild master's settings: which ranks share, and the loot rule.
--   H  "hello, I have the guild master's settings from version X". Sent at
--      login by everyone, even ranks that don't share yet, so the guild
--      master can send newer settings to someone who missed them.
--   P  /shatt ping: everyone with the addon answers with
--   Q  their version, rank and whether they are sharing.
--   F  the guild master pressed Sync now: everyone sends their summary back,
--      so anything only they have reaches the rest of the guild.
--
-- Two records of the same raid night (from two officers) become one: the
-- earliest start time is kept and everyone either of them saw is present.
-------------------------------------------------------------------------------
local S = SHAttendance

S.Try("Sync.lua", function()

local PREFIX = "SHATT"
local SEND_EVERY = .25        -- seconds between messages we send
local MAX_LEN = 220           -- longest message we build
local ANSWER_WAIT = 30        -- seconds an "I am answering" claim holds

local queue = {}
local sendClock = 0
local rankOf = {}             -- guild member name -> rank number (0 is the guild master)
local rosterAsked = 0
local claimed = {}            -- "Name|raid code" -> time someone said they are answering
local answeredSummary = {}    -- name -> when we last sent them our summary back
local sentSettings = 0

S.syncPeers = {}              -- name -> time we last heard from them
S.syncLast = nil              -- { from = name, t = time() } last raid data merged

-------------------------------------------------------------------------------
-- Ranks
-------------------------------------------------------------------------------
-- the guild's rank names, in order: { { index = 0, name = "Guild Master" }, ... }
function S.GuildRanks()
	local out = {}
	if not IsInGuild or not IsInGuild() or not GuildControlGetNumRanks then return out end
	for i = 1, GuildControlGetNumRanks() do
		table.insert(out, { index = i - 1, name = GuildControlGetRankName(i) or ("Rank " .. i) })
	end
	return out
end

function S.MyRank()
	if not IsInGuild or not IsInGuild() then return nil end
	local _, _, idx = GetGuildInfo("player")
	return idx
end

function S.IsGuildMaster()
	return S.MyRank() == 0
end

-- the ranks that share, as a set of rank numbers
function S.SyncRankSet()
	local set = {}
	for n in string.gfind(S.db.syncRanks or "", "%d+") do set[tonumber(n)] = true end
	set[0] = true   -- the guild master always shares
	return set
end

function S.SetSyncRank(idx, on)
	local set = S.SyncRankSet()
	if on then set[idx] = true else set[idx] = nil end
	set[0] = true
	local list = {}
	for i = 0, 9 do
		if set[i] then table.insert(list, tostring(i)) end
	end
	S.db.syncRanks = table.concat(list, ",")
	S.SettingsChanged()
end

local function RankAllowed(idx)
	return idx ~= nil and S.SyncRankSet()[idx] == true
end

-- can this client take part at all
function S.SyncActive()
	if not S.SharingOn() then return false end
	if not IsInGuild or not IsInGuild() or not SendAddonMessage then return false end
	return RankAllowed(S.MyRank())
end

local function AskRoster()
	if GetTime() - rosterAsked < 15 then return end
	rosterAsked = GetTime()
	if GuildRoster then GuildRoster() end
end

S.On("GUILD_ROSTER_UPDATE", function()
	if not GetNumGuildMembers then return end
	for i = 1, GetNumGuildMembers() do
		local name, _, rankIndex, _, _, _, _, _, _, _, class = GetGuildRosterInfo(i)
		if name then
			rankOf[name] = rankIndex
		end
	end
	S.UIChanged()
end)

function S.IsGuildMember(name)
	return rankOf[name] ~= nil
end

function S.GuildRosterKnown()
	return next(rankOf) ~= nil
end

-- the guild master's settings are kept by everyone else and can't be changed there
-- In a guild, only the guild master changes the loot rule and who shares;
-- everyone else's addon follows theirs.
function S.SettingsLocked()
	return IsInGuild and IsInGuild() and not S.IsGuildMaster()
end

-- guild sharing is always on for members; only the guild master can turn it off for themselves
function S.SharingOn()
	if not S.db then return false end
	if S.SettingsLocked() then return true end
	return S.db.syncOn
end

-------------------------------------------------------------------------------
-- Sending
-------------------------------------------------------------------------------
local function Queue(msg)
	table.insert(queue, msg)
end

-- for H, P and Q: sent even when this rank doesn't share yet
local function QueueAlways(msg)
	table.insert(queue, "!" .. msg)
end

-- what came in and what was turned away, for /shatt debug
S.syncStats = { got = 0, used = 0, dropped = {}, last = {} }
local function Drop(reason)
	S.syncStats.dropped[reason] = (S.syncStats.dropped[reason] or 0) + 1
end

S.AddTick(function(elapsed)
	if table.getn(queue) == 0 then return end
	sendClock = sendClock + elapsed
	if sendClock < SEND_EVERY then return end
	sendClock = 0
	local msg = table.remove(queue, 1)
	if string.sub(msg, 1, 1) == "!" then
		if S.SharingOn() and IsInGuild and IsInGuild() and SendAddonMessage then
			SendAddonMessage(PREFIX, string.sub(msg, 2), "GUILD")
		end
	elseif S.SyncActive() then
		SendAddonMessage(PREFIX, msg, "GUILD")
	end
end)

-- short codes for the known raids keep messages small
local function Code(raid)
	for i = 1, table.getn(S.RAIDS) do
		if S.RAIDS[i].name == raid then return S.RAIDS[i].short end
	end
	return raid
end

local function Uncode(code)
	for i = 1, table.getn(S.RAIDS) do
		if S.RAIDS[i].short == code then return S.RAIDS[i].name end
	end
	return code
end

local function Stamp(night, v)
	if v == true then return night.t end
	return v
end

-- queues one raid night, split over as many messages as it takes;
-- names limits it to those players
local function QueueNight(raid, night, names)
	local head = "N^" .. Code(raid) .. "^" .. night.t .. "^"
	local entries = {}
	local function Add(name)
		local w = night.who[name]
		if w then table.insert(entries, name .. "=" .. (Stamp(night, w) - night.t)) end
		local g = night.gone and night.gone[name]
		if g then table.insert(entries, "!" .. name .. "=" .. (g - night.t)) end
	end
	if names then
		for i = 1, table.getn(names) do Add(names[i]) end
	else
		local seen = {}
		for name in pairs(night.who) do seen[name] = true; Add(name) end
		if night.gone then
			for name in pairs(night.gone) do
				if not seen[name] then Add(name) end
			end
		end
	end
	local line = ""
	for i = 1, table.getn(entries) do
		if line ~= "" and string.len(head) + string.len(line) + string.len(entries[i]) + 1 > MAX_LEN then
			Queue(head .. line)
			line = ""
		end
		if line == "" then line = entries[i] else line = line .. "," .. entries[i] end
	end
	Queue(head .. line)
end

-- a check number for a raid's history: the same history gives the same number
local function Hash(raid)
	local nights = S.Nights(raid)
	local h = 5381
	for i = 1, table.getn(nights) do
		local night = nights[i]
		local names = {}
		for name in pairs(night.who) do
			if S.Present(night, name) then table.insert(names, name) end
		end
		table.sort(names)
		local text = night.t .. ":" .. table.concat(names, ",") .. ";"
		for j = 1, string.len(text) do
			h = math.mod(h * 33 + string.byte(text, j), 16777213)
		end
	end
	local r = S.db.raids[raid]
	if r and r.credits then
		local list = {}
		for name, c in pairs(r.credits) do table.insert(list, name .. "=" .. c.n .. "@" .. c.t) end
		table.sort(list)
		local text = table.concat(list, ",")
		for j = 1, string.len(text) do
			h = math.mod(h * 33 + string.byte(text, j), 16777213)
		end
	end
	return h
end

local lastSummary, lastDigest = 0, ""

-- every raid's check number together, to see if anything changed
local function Digest()
	local raids = S.RaidNames()
	local out = ""
	for i = 1, table.getn(raids) do out = out .. Code(raids[i]) .. Hash(raids[i]) .. ";" end
	return out
end

function S.SendSummary()
	if not S.SyncActive() then return false end
	lastSummary = GetTime()
	lastDigest = Digest()
	local head = "S^" .. (S.db.syncVersion or 0) .. "^"
	local parts = {}
	local raids = S.RaidNames()
	for i = 1, table.getn(raids) do
		table.insert(parts, Code(raids[i]) .. "=" .. table.getn(S.Nights(raids[i])) .. ":" .. Hash(raids[i]))
	end
	local line = ""
	for i = 1, table.getn(parts) do
		if line ~= "" and string.len(head) + string.len(line) + string.len(parts[i]) + 1 > MAX_LEN then
			Queue(head .. line)
			line = ""
		end
		if line == "" then line = parts[i] else line = line .. ";" .. parts[i] end
	end
	Queue(head .. line)
	return true
end

local function SendSettings()
	if not S.IsGuildMaster() or not S.SharingOn() then return end
	sentSettings = GetTime()
	local db = S.db
	Queue("C^" .. (db.syncVersion or 0) .. "^" .. (db.syncRanks or "0") .. "^"
		.. (db.useThreshold and 1 or 0) .. "^" .. (db.threshold or 3) .. "^"
		.. (db.useMissReset and 1 or 0) .. "^" .. (db.missReset or 4))
end

-- called when the guild master changes who shares or the loot rule
-- when the loot rule or ranks last changed, so your other accounts take the newest
local function TouchRules()
	local t = time()
	if t <= (S.db.rulesT or 0) then t = S.db.rulesT + 1 end
	S.db.rulesT = t
end

function S.SettingsChanged()
	TouchRules()
	if S.IsGuildMaster() then
		-- always newer than the last one, even for two changes in the same second
		local v = time()
		if v <= (S.db.syncVersion or 0) then v = S.db.syncVersion + 1 end
		S.db.syncVersion = v
		SendSettings()
	end
	S.UIChanged()
end

-- live changes from this client: new players present, players taken off
function S.SyncNight(raid, night, names)
	if S.SyncActive() then QueueNight(raid, night, names) end
end

local function QueueCredit(raid, name, c)
	Queue("A^" .. Code(raid) .. "^" .. name .. "^" .. c.n .. "^" .. c.t)
end

function S.SyncCredit(raid, name)
	local r = S.db.raids[raid]
	local c = r and r.credits and r.credits[name]
	if c and S.SyncActive() then QueueCredit(raid, name, c) end
end

function S.SyncDelete(raid, t)
	if S.SyncActive() then Queue("D^" .. Code(raid) .. "^" .. t) end
end

-- all of one raid: every raid night, and the ones deleted
local function QueueRaid(raid)
	local nights = S.Nights(raid)
	for i = 1, table.getn(nights) do QueueNight(raid, nights[i]) end
	local list = S.db.deleted
	for i = 1, table.getn(list) do
		if list[i].raid == raid then Queue("D^" .. Code(raid) .. "^" .. list[i].t) end
	end
	local r = S.db.raids[raid]
	if r and r.credits then
		for name, c in pairs(r.credits) do QueueCredit(raid, name, c) end
	end
end

-------------------------------------------------------------------------------
-- Receiving
-------------------------------------------------------------------------------
local function Split(text, sep)
	local out = {}
	local start = 1
	while true do
		local a = string.find(text, sep, start, true)
		if not a then
			table.insert(out, string.sub(text, start))
			return out
		end
		table.insert(out, string.sub(text, start, a - 1))
		start = a + 1
	end
end

-- merge one raid night from another player; true if anything changed
function S.MergeNight(raid, t, entries)
	if S.IsDeleted(raid, t) then return false end
	local changed = false
	local night = S.MatchNight(raid, t)
	if not night then
		-- not marked ended: "ended" means you ended it here, so a raid
		-- night started by another officer carries on here too
		night = S.NewNight(raid, t)
		changed = true
	elseif t < night.t then
		-- keep the earliest start; stored "true" meant the old start time
		for name, w in pairs(night.who) do
			if w == true then night.who[name] = night.t end
		end
		local a = S.db.active
		if a and a.raid == raid and a.t == night.t then a.t = t end
		night.t = t
		table.sort(S.Nights(raid), function(x, y) return x.t < y.t end)
		changed = true
	end
	night.gone = night.gone or {}
	for i = 1, table.getn(entries) do
		local e = entries[i]
		local _, _, bang, name, off = string.find(e, "^(!?)([^=]+)=(%-?%d+)$")
		if name and string.len(name) <= 24 then
			local stamp = t + tonumber(off)
			if bang == "!" then
				if not night.gone[name] or stamp > night.gone[name] then
					night.gone[name] = stamp
					changed = true
				end
			else
				local cur = night.who[name]
				if cur == true then cur = night.t end
				if not cur or stamp > cur then
					night.who[name] = stamp
					changed = true
				end
			end
		end
	end
	return changed
end

local function OnSummary(sender, parts)
	local theirVersion = tonumber(parts[2]) or 0
	if S.IsGuildMaster() and theirVersion < (S.db.syncVersion or 0) and GetTime() - sentSettings > 10 then
		SendSettings()
	end
	local theirs = {}
	for _, item in ipairs(Split(parts[3] or "", ";")) do
		local _, _, code, count, hash = string.find(item, "^(.+)=(%d+):(%d+)$")
		if code then theirs[Uncode(code)] = { n = tonumber(count), h = tonumber(hash) } end
	end
	-- raids where we have something they may not
	local differ = {}
	local raids = S.RaidNames()
	for i = 1, table.getn(raids) do
		local raid = raids[i]
		local t = theirs[raid]
		if not t or t.h ~= Hash(raid) then table.insert(differ, raid) end
	end
	-- raids they have and we lack: our summary back makes them send those
	local theyHaveMore = false
	for raid in pairs(theirs) do
		if table.getn(S.Nights(raid)) == 0 then theyHaveMore = true end
	end
	if table.getn(differ) == 0 and not theyHaveMore then return end
	-- wait a moment so only one player answers each raid
	S.After(1 + math.random() * 4, function()
		local any = false
		for i = 1, table.getn(differ) do
			local raid = differ[i]
			local key = sender .. "|" .. Code(raid)
			if not claimed[key] or GetTime() - claimed[key] > ANSWER_WAIT then
				claimed[key] = GetTime()
				Queue("R^" .. sender .. "^" .. Code(raid))
				QueueRaid(raid)
				any = true
			end
		end
		if (any or theyHaveMore) and (not answeredSummary[sender] or GetTime() - answeredSummary[sender] > 60) then
			answeredSummary[sender] = GetTime()
			S.SendSummary()
		end
	end)
end

local function OnSettings(sender, parts)
	if rankOf[sender] ~= 0 then return end   -- only the guild master's count
	local version = tonumber(parts[2]) or 0
	if version <= (S.db.syncVersion or 0) then return end
	local db = S.db
	db.syncVersion = version
	db.syncRanks = parts[3] or "0"
	db.useThreshold = (parts[4] == "1")
	db.threshold = tonumber(parts[5]) or db.threshold
	db.useMissReset = (parts[6] == "1")
	db.missReset = tonumber(parts[7]) or db.missReset
	TouchRules()
	-- our rank may share now: catch up with the guild right away
	if S.SyncActive() then S.After(2 + math.random() * 3, S.SendSummary) end
	S.UIChanged()
end

S.On("CHAT_MSG_ADDON", function(prefix)
	if prefix ~= PREFIX or arg3 ~= "GUILD" then return end
	local msg, sender = arg2, arg4
	if not S.db or not sender or sender == UnitName("player") then return end
	local stats = S.syncStats
	stats.got = stats.got + 1
	table.insert(stats.last, sender .. ": " .. string.sub(msg or "", 1, 40))
	if table.getn(stats.last) > 5 then table.remove(stats.last, 1) end
	if not S.SharingOn() then Drop("sharing is off here"); return end
	local rank = rankOf[sender]
	if rank == nil then
		Drop("sender not in the guild roster yet")
		AskRoster()   -- someone new; their rank shows after the next roster update
		return
	end
	local parts = Split(msg or "", "^")
	local kind = parts[1]
	-- the guild master's settings say who may share, so they are always read
	if kind == "C" then OnSettings(sender, parts); stats.used = stats.used + 1; return end
	if kind == "H" then
		local v = tonumber(parts[2]) or 0
		if S.IsGuildMaster() and v < (S.db.syncVersion or 0) and GetTime() - sentSettings > 10 then SendSettings() end
		stats.used = stats.used + 1
		return
	end
	if kind == "P" then
		local ranks = S.GuildRanks()
		local mine = S.MyRank()
		local rname = (mine and ranks[mine + 1] and ranks[mine + 1].name) or "?"
		QueueAlways("Q^" .. S.VERSION .. "^" .. rname .. "^" .. (S.SyncActive() and "1" or "0") .. "^" .. (S.db.syncVersion or 0))
		stats.used = stats.used + 1
		return
	end
	if kind == "Q" then
		local on = (parts[4] == "1") and "|cff40ff40sharing|r" or "|cffff6060not sharing (rank not picked)|r"
		local v = tonumber(parts[5]) or 0
		local settings = (v == (S.db.syncVersion or 0)) and "settings up to date" or ("|cffff6060settings out of date|r")
		S.Print(S.ColoredName(sender) .. ": v" .. (parts[2] or "?") .. ", " .. (parts[3] or "?") .. ", " .. on .. ", " .. settings)
		stats.used = stats.used + 1
		return
	end
	if not RankAllowed(rank) then Drop("sender's rank doesn't share"); return end
	if not S.SyncActive() then Drop("my rank doesn't share"); return end
	stats.used = stats.used + 1
	S.syncPeers[sender] = time()

	if kind == "F" then
		-- only the guild master can ask everyone to send
		if rank == 0 then
			S.After(1 + math.random() * 9, function()
				answeredSummary = {}
				S.SendSummary()
			end)
		end
	elseif kind == "S" then
		OnSummary(sender, parts)
	elseif kind == "R" then
		if parts[2] and parts[3] then claimed[parts[2] .. "|" .. parts[3]] = GetTime() end
	elseif kind == "N" then
		local raid, t = Uncode(parts[2] or ""), tonumber(parts[3])
		if raid ~= "" and t then
			local entries = {}
			if parts[4] and parts[4] ~= "" then entries = Split(parts[4], ",") end
			if S.MergeNight(raid, t, entries) then
				S.syncLast = { from = sender, t = time() }
				S.UIChanged()
			end
		end
	elseif kind == "A" then
		local raid, name = Uncode(parts[2] or ""), parts[3]
		local n, t = tonumber(parts[4]), tonumber(parts[5])
		if raid ~= "" and name and name ~= "" and string.len(name) <= 24 and n and t and n >= -1 then
			if S.MergeCredit(raid, name, n, t) then
				S.syncLast = { from = sender, t = time() }
				S.UIChanged()
			end
		end
	elseif kind == "D" then
		local raid, t = Uncode(parts[2] or ""), tonumber(parts[3])
		if raid ~= "" and t and not S.IsDeleted(raid, t) then
			local night = S.MatchNight(raid, t)
			if night then
				S.DeleteNight(raid, night.t, true)
			else
				table.insert(S.db.deleted, { raid = raid, t = t })
			end
			S.syncLast = { from = sender, t = time() }
		end
	end
end)

-- at login: learn the guild's ranks, then compare notes with whoever is online
S.On("PLAYER_LOGIN", function()
	S.After(8, AskRoster)
	S.After(25, function()
		QueueAlways("H^" .. (S.db.syncVersion or 0))
		SendSettings()
		S.SendSummary()
	end)
end)
S.On("PLAYER_GUILD_UPDATE", function() AskRoster() end)

-- Syncs by itself: a one-line summary every 5 minutes when something changed
-- here, and every 30 minutes regardless. Only differences are ever sent.
local checkClock = -math.random() * 120   -- spread out so the guild doesn't all send at once
S.AddTick(function(elapsed)
	checkClock = checkClock + elapsed
	if checkClock < 300 then return end
	checkClock = 0
	if not S.db or not S.SyncActive() then return end
	if lastSummary == 0 or GetTime() - lastSummary > 1800 or Digest() ~= lastDigest then
		AskRoster()
		S.SendSummary()
	end
end)

-- Guild master only: send the settings and every raid night to everyone online,
-- then ask everyone to send back anything only they have.
local lastForce = -1000
function S.ForceSync()
	if not S.IsGuildMaster() then return nil, "Only the guild master can do this." end
	if not S.SyncActive() then return nil, "Guild sharing is off." end
	local wait = 120 - (GetTime() - lastForce)
	if wait > 0 then return nil, "Just sent. Try again in " .. math.ceil(wait) .. " seconds." end
	if table.getn(queue) > 20 then return nil, "Still sending. Try again in a moment." end
	lastForce = GetTime()
	AskRoster()
	SendSettings()
	local before = table.getn(queue)
	local raids = S.RaidNames()
	for i = 1, table.getn(raids) do QueueRaid(raids[i]) end
	S.SendSummary()
	Queue("F")
	local n = table.getn(queue) - before
	return true, "Sending everything to the guild: " .. n .. " messages, about " .. math.ceil(n * SEND_EVERY) .. " seconds."
end

function S.SyncPing()
	if not IsInGuild or not IsInGuild() or not SendAddonMessage then
		S.Print("you are not in a guild.")
		return
	end
	if not S.SharingOn() then
		S.Print("sharing is off on this character (Guild sync tab).")
		return
	end
	AskRoster()
	S.Print("asking the guild who has SHAttendance... answers show here in a few seconds.")
	QueueAlways("P")
end

function S.SyncDebug()
	local ranks = S.GuildRanks()
	local mine = S.MyRank()
	local known = 0
	for _ in pairs(rankOf) do known = known + 1 end
	local set = S.SyncRankSet()
	local shared = {}
	for i = 1, table.getn(ranks) do
		if set[ranks[i].index] then table.insert(shared, ranks[i].name) end
	end
	S.Print("version " .. S.VERSION .. ", in guild: " .. tostring(IsInGuild and IsInGuild() and true or false)
		.. ", SendAddonMessage: " .. tostring(SendAddonMessage ~= nil))
	S.Print("my rank: " .. tostring(mine) .. " (" .. ((mine and ranks[mine + 1] and ranks[mine + 1].name) or "?") .. ")"
		.. ", guild master: " .. tostring(S.IsGuildMaster()))
	S.Print("sharing on: " .. tostring(S.SharingOn()) .. ", my rank shares: " .. tostring(S.SyncActive())
		.. ", settings version: " .. tostring(S.db.syncVersion or 0))
	S.Print("ranks that share: " .. table.concat(shared, ", "))
	S.Print("guild members known: " .. known .. ", waiting to send: " .. table.getn(queue))
	local stats = S.syncStats
	local why = {}
	for reason, n in pairs(stats.dropped) do table.insert(why, reason .. " x" .. n) end
	S.Print("messages received: " .. stats.got .. ", used: " .. stats.used
		.. ((table.getn(why) > 0) and (", turned away: " .. table.concat(why, "; ")) or ""))
	for i = 1, table.getn(stats.last) do S.Print("  " .. stats.last[i]) end
end

function S.SyncNow()
	AskRoster()
	SendSettings()
	return S.SendSummary()
end

end)
