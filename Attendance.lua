-------------------------------------------------------------------------------
-- Attendance counting. Every raid night is stored with who was there, and a
-- player's count for a raid is worked out from that history each time it is
-- needed, so changing a setting or fixing an old raid night is always correct.
--
-- The rule, for one player and one raid, oldest raid night first:
--   attended  -> if they had already missed "missReset" in a row, the count
--                starts over; then the count goes up by one and the missed
--                streak is cleared
--   missed    -> the missed streak goes up by one (the count is kept)
-- Once the missed streak reaches "missReset" the count shows as 0, since it
-- will start over the next time they come.
--
-- Example with missReset 4: attend, miss 3, attend, miss 2, attend = 3.
-- Then miss 4 in a row = 0, and the next raid they come to makes it 1.
-------------------------------------------------------------------------------
local S = SHAttendance

S.Try("Attendance.lua", function()

-- the raids in the order they are listed, with short names people type
S.RAIDS = {
	{ name = "Molten Core",          short = "MC",   alias = { "mc", "molten" } },
	{ name = "Onyxia's Lair",        short = "Ony",  alias = { "ony", "onyxia" } },
	{ name = "Blackwing Lair",       short = "BWL",  alias = { "bwl", "blackwing" } },
	{ name = "Zul'Gurub",            short = "ZG",   alias = { "zg", "zulgurub" } },
	{ name = "Ruins of Ahn'Qiraj",   short = "AQ20", alias = { "aq20", "ruins" } },
	{ name = "Temple of Ahn'Qiraj",  short = "AQ40", alias = { "aq40", "temple", "aq" } },
	{ name = "Emerald Sanctum",      short = "ES",   alias = { "es", "emerald" } },
	{ name = "Naxxramas",            short = "Naxx", alias = { "naxx", "nax" } },
	{ name = "Lower Karazhan Halls", short = "LKH",  alias = { "lkh", "kara10", "lowerkara" } },
	{ name = "Upper Karazhan Halls", short = "UKH",  alias = { "ukh", "kara40", "upperkara" } },
	{ name = "Timbermaw Hold",       short = "TH",   alias = { "th", "timbermaw" } },
}

local ORDER = {}
for i = 1, table.getn(S.RAIDS) do ORDER[S.RAIDS[i].name] = i end

function S.ShortName(raid)
	for i = 1, table.getn(S.RAIDS) do
		if S.RAIDS[i].name == raid then return S.RAIDS[i].short end
	end
	return raid
end

-- letters and digits only, lower case, so "Onyxia's Lair" and "onyxias lair" match
local function Squash(s)
	return string.gsub(string.lower(s or ""), "[^%w]", "")
end

-- Turns what someone typed into a raid name: a known raid, a short name like
-- "bwl", a raid already in the history, or failing that the text as typed.
function S.MatchRaidName(text)
	local want = Squash(text)
	if want == "" then return nil end
	for i = 1, table.getn(S.RAIDS) do
		local r = S.RAIDS[i]
		if Squash(r.name) == want or Squash(r.short) == want then return r.name end
		for j = 1, table.getn(r.alias) do
			if r.alias[j] == want then return r.name end
		end
	end
	if S.db then
		for name in pairs(S.db.raids) do
			if Squash(name) == want then return name end
		end
	end
	return S.Trim(text)
end

-------------------------------------------------------------------------------
-- Raids and raid nights
-------------------------------------------------------------------------------
function S.GetRaid(raid, create)
	local r = S.db.raids[raid]
	if not r and create then
		r = { nights = {} }
		S.db.raids[raid] = r
	end
	return r
end

function S.Nights(raid)
	local r = S.db.raids[raid]
	if not r then return {} end
	return r.nights
end

-- who[name] is when they were marked present and gone[name] when they were
-- taken off; whichever is later wins. (Older saves stored true for present.)
function S.Present(night, name)
	local w = night.who[name]
	if not w then return false end
	if w == true then w = night.t end
	local g = night.gone and night.gone[name]
	return not g or w > g
end

function S.NightSize(night)
	local n = 0
	for name in pairs(night.who) do
		if S.Present(night, name) then n = n + 1 end
	end
	return n
end

-- the raid night that started at exactly t
function S.FindNight(raid, t)
	local nights = S.Nights(raid)
	for i = 1, table.getn(nights) do
		if nights[i].t == t then return nights[i], i end
	end
end

-- two records of a raid that started within this long of each other are the
-- same raid night (two officers recording it start a minute or two apart)
S.SAME_NIGHT = 6 * 3600

function S.MatchNight(raid, t)
	local nights = S.Nights(raid)
	for i = 1, table.getn(nights) do
		local d = nights[i].t - t
		if d < 0 then d = -d end
		if d < S.SAME_NIGHT then return nights[i], i end
	end
end

-- known raids first, in their usual order, then any others by name
function S.RaidNames()
	local out = {}
	for name, r in pairs(S.db.raids) do
		if table.getn(r.nights) > 0 or S.HasCredits(r) then table.insert(out, name) end
	end
	table.sort(out, function(a, b)
		local oa, ob = ORDER[a] or 999, ORDER[b] or 999
		if oa ~= ob then return oa < ob end
		return a < b
	end)
	return out
end

-------------------------------------------------------------------------------
-- Counts set by hand. A count set for a player replaces everything before
-- that moment: they stand at that number, and raid nights after it count as
-- usual. n = -1 means the count set by hand was cleared. The latest change
-- wins, so these share cleanly with the guild.
-------------------------------------------------------------------------------
function S.HasCredits(r)
	if not r or not r.credits then return false end
	for _, c in pairs(r.credits) do
		if c.n >= 0 then return true end
	end
	return false
end

function S.Credit(raid, name)
	local r = S.db.raids[raid]
	local c = r and r.credits and r.credits[name]
	if c and c.n >= 0 then return c end
end

-- returns true when this changed anything
function S.MergeCredit(raid, name, n, t)
	local r = S.GetRaid(raid, true)
	r.credits = r.credits or {}
	local c = r.credits[name]
	if c and c.t >= t then return false end
	r.credits[name] = { n = n, t = t }
	return true
end

-- set a player's count by hand; an empty text clears it
function S.SetCount(raid, text, value)
	local name = S.ProperName(text)
	if name == "" then return nil, "Type a player name first." end
	if not raid then return nil, "Pick a raid first." end
	local n = -1
	value = S.Trim(value or "")
	if value ~= "" then
		n = tonumber(value)
		if not n or n < 0 or n > 999 then return nil, "The count must be a number, like 3." end
		n = math.floor(n)
	end
	local t = time()
	local old = S.db.raids[raid] and S.db.raids[raid].credits and S.db.raids[raid].credits[name]
	if old and old.t >= t then t = old.t + 1 end
	S.MergeCredit(raid, name, n, t)
	if S.SyncCredit then S.SyncCredit(raid, name) end
	S.UIChanged()
	return true, name
end

-- everyone who has ever been at a night of this raid, or had a count set
function S.Roster(raid)
	local seen, out = {}, {}
	local r = S.db.raids[raid]
	if r and r.credits then
		for name, c in pairs(r.credits) do
			if c.n >= 0 then
				seen[name] = true
				table.insert(out, name)
			end
		end
	end
	local nights = S.Nights(raid)
	for i = 1, table.getn(nights) do
		for name in pairs(nights[i].who) do
			if not seen[name] and S.Present(nights[i], name) then
				seen[name] = true
				table.insert(out, name)
			end
		end
	end
	return out
end

function S.IsOpenNight(raid, night)
	local a = S.db.active
	return a and a.raid == raid and a.t == night.t
end

-------------------------------------------------------------------------------
-- Counting
-------------------------------------------------------------------------------
function S.ResetLimit()
	if not S.db.useMissReset then return nil end
	local n = tonumber(S.db.missReset)
	if not n or n < 1 then return nil end
	return math.floor(n)
end

function S.Threshold()
	if not S.db.useThreshold then return nil end
	local n = tonumber(S.db.threshold)
	if not n or n < 0 then return nil end
	return math.floor(n)
end

-- Works out one player's standing for one raid.
--   count     what counts toward loot right now
--   streak    raid nights missed in a row since they last came
--   attended  every raid night they came to, ever
--   nights    raid nights held for this raid
--   last      when they last came
--   wiped     true when the missed streak has put the count back to 0
--   marks     "1" attended / "0" missed, one per raid night, oldest first
function S.Standing(raid, name)
	local nights = S.Nights(raid)
	local limit = S.ResetLimit()
	local count, streak, attended, last = 0, 0, 0, nil
	local marks = {}
	local credit = S.Credit(raid, name)
	local begun = false
	if credit then
		count = credit.n
		begun = true
	end
	for i = 1, table.getn(nights) do
		local night = nights[i]
		if credit and night.t <= credit.t then
			-- before the count was set by hand; that count already covers it
			if S.Present(night, name) then attended = attended + 1; last = night.t end
			table.insert(marks, "=")
		elseif S.Present(night, name) then
			if limit and streak >= limit then count = 0 end
			count = count + 1
			streak = 0
			attended = attended + 1
			last = night.t
			begun = true
			table.insert(marks, "1")
		elseif S.IsOpenNight(raid, night) then
			-- tonight is still going, so not being here yet is not a miss
			table.insert(marks, "?")
		elseif begun then
			streak = streak + 1
			table.insert(marks, "0")
		else
			table.insert(marks, "-")   -- before their first raid; not counted
		end
	end
	local wiped = false
	if limit and streak >= limit and count > 0 then
		count = 0
		wiped = true
	end
	local th = S.Threshold()
	return {
		name = name,
		count = count,
		streak = streak,
		attended = attended,
		nights = table.getn(nights),
		last = last,
		wiped = wiped,
		marks = marks,
		credit = credit,
		eligible = (th == nil) or (count >= th),
	}
end

-- everyone for a raid, sorted by count (or name), each with their standing
function S.Standings(raid, filter)
	local out = {}
	local roster = S.Roster(raid)
	local want = filter and string.lower(filter) or ""
	for i = 1, table.getn(roster) do
		local name = roster[i]
		if want == "" or string.find(string.lower(name), want, 1, true) then
			table.insert(out, S.Standing(raid, name))
		end
	end
	local byName = (S.db.sort == "name")
	table.sort(out, function(a, b)
		if not byName and a.count ~= b.count then return a.count > b.count end
		return a.name < b.name
	end)
	return out
end

-- one line per raid for a player, for /shatt check
function S.CheckReport(text)
	local name = S.ProperName(text)
	if name == "" then return { "type a player name, like /shatt check Fayz" } end
	local rows = {}
	local raids = S.RaidNames()
	local th = S.Threshold()
	for i = 1, table.getn(raids) do
		local raid = raids[i]
		local st = S.Standing(raid, name)
		if st.attended > 0 then
			local line = raid .. ": " .. st.count
			if th then
				if st.eligible then line = line .. " |cff40ff40(can roll)|r" else line = line .. " |cffff6060(needs " .. th .. ")|r" end
			end
			if st.wiped then
				line = line .. " |cff888888missed " .. st.streak .. " in a row|r"
			elseif st.streak > 0 then
				line = line .. " |cff888888missed last " .. st.streak .. "|r"
			end
			table.insert(rows, line)
		end
	end
	if table.getn(rows) == 0 then return { name .. " has no raids recorded." } end
	table.insert(rows, 1, S.ColoredName(name) .. ":")
	return rows
end

-------------------------------------------------------------------------------
-- Changing the history
-------------------------------------------------------------------------------
-- a new raid night, kept in order of start time
function S.NewNight(raid, t)
	local r = S.GetRaid(raid, true)
	t = t or time()
	local night = { t = t, last = t, who = {}, gone = {} }
	local pos = table.getn(r.nights) + 1
	for i = 1, table.getn(r.nights) do
		if r.nights[i].t > t then pos = i; break end
	end
	table.insert(r.nights, pos, night)
	return night
end

-- tell the guild about a change, when sync is loaded
local function Changed(raid, night, names)
	if S.SyncNight then S.SyncNight(raid, night, names) end
	S.UIChanged()
end
S.NightChanged = Changed

-- the raid night a change applies to: the one given, or the one going now
local function Target(raid, t)
	if not raid then
		local a = S.db.active
		if not a then return nil end
		raid, t = a.raid, a.t
	end
	return S.FindNight(raid, t), raid
end

-- names typed with commas or spaces between them
function S.SplitNames(text)
	local out = {}
	for word in string.gfind(text or "", "[^%s,;]+") do
		local name = S.ProperName(word)
		if name ~= "" then table.insert(out, name) end
	end
	return out
end

-- mark several players at once; returns a line saying what happened
function S.AddManyToNight(text, raid, t)
	local names = S.SplitNames(text)
	if table.getn(names) == 0 then return "Type at least one player name." end
	local added, skipped = {}, {}
	for i = 1, table.getn(names) do
		local ok = S.AddToNight(names[i], raid, t)
		if ok then table.insert(added, names[i]) else table.insert(skipped, names[i]) end
	end
	local msg = ""
	if table.getn(added) > 0 then msg = "added " .. table.concat(added, ", ") end
	if table.getn(skipped) > 0 then
		if msg ~= "" then msg = msg .. "; " end
		msg = msg .. "already there or no raid night: " .. table.concat(skipped, ", ")
	end
	return msg
end

-- a raid night on a past date, for nights that weren't recorded
function S.AddPastNight(raid, text)
	if not raid then return nil, "Pick a raid first." end
	-- month/day/year; the year can be left off for this year
	local _, _, m, d, y = string.find(S.Trim(text or ""), "^(%d%d?)/(%d%d?)/(%d%d%d%d)$")
	if not m then
		_, _, m, d = string.find(S.Trim(text or ""), "^(%d%d?)/(%d%d?)$")
		if m then y = date("%Y") end
	end
	if not m then return nil, "Type the date as MM/DD/YYYY, like 12/01/2026." end
	if tonumber(m) < 1 or tonumber(m) > 12 or tonumber(d) < 1 or tonumber(d) > 31 then
		return nil, "Type the date as MM/DD/YYYY, like 12/01/2026."
	end
	local ok, t = pcall(time, { year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 20, min = 0, sec = 0 })
	if not ok or not t then return nil, "That date could not be read." end
	if t > time() then return nil, "That date is in the future." end
	if S.IsDeleted(raid, t) then
		-- a night on that date was deleted before; adding it again on purpose brings it back
		local list = S.db.deleted
		for i = table.getn(list), 1, -1 do
			local diff = list[i].t - t
			if diff < 0 then diff = -diff end
			if list[i].raid == raid and diff < S.SAME_NIGHT then table.remove(list, i) end
		end
	end
	local night = S.MatchNight(raid, t)
	if night then return night end
	night = S.NewNight(raid, t)
	night.closed = true
	Changed(raid, night, {})
	return night
end

-- mark a player at a raid night (the open one if none is given)
function S.AddToNight(text, raid, t)
	local name = S.ProperName(text)
	if name == "" then return nil, "Type a player name first." end
	local night
	night, raid = Target(raid, t)
	if not night then return nil, "No raid night is going. Start one first." end
	if S.Present(night, name) then return nil, name .. " is already on that raid night." end
	local now = time()
	local g = night.gone and night.gone[name]
	if g and g >= now then now = g + 1 end
	night.who[name] = now
	Changed(raid, night, { name })
	return true
end

function S.RemoveFromNight(text, raid, t)
	local name = S.ProperName(text)
	if name == "" then return nil, "Type a player name first." end
	local night
	night, raid = Target(raid, t)
	if not night or not S.Present(night, name) then return nil, name .. " is not on that raid night." end
	night.gone = night.gone or {}
	local now = time()
	local w = night.who[name]
	if w == true then w = night.t end
	if w >= now then now = w + 1 end
	night.gone[name] = now
	Changed(raid, night, { name })
	return true
end

-- Deleting leaves a note behind so a copy from another officer doesn't bring it back.
function S.DeleteNight(raid, t, quiet)
	local night, idx = S.FindNight(raid, t)
	if not night then return end
	local r = S.db.raids[raid]
	table.remove(r.nights, idx)
	table.insert(S.db.deleted, { raid = raid, t = t })
	local a = S.db.active
	if a and a.raid == raid and a.t == t then S.db.active = nil end
	if table.getn(r.nights) == 0 and not S.HasCredits(r) then S.db.raids[raid] = nil end
	if not quiet and S.SyncDelete then S.SyncDelete(raid, t) end
	S.UIChanged()
end

function S.IsDeleted(raid, t)
	local list = S.db.deleted
	for i = 1, table.getn(list) do
		local d = list[i].t - t
		if d < 0 then d = -d end
		if list[i].raid == raid and d < S.SAME_NIGHT then return true end
	end
	return false
end

-- every raid night of a raid, for everyone you sync with
function S.DeleteRaid(raid)
	local nights = S.Nights(raid)
	local r = S.db.raids[raid]
	if r and r.credits then
		for name, c in pairs(r.credits) do
			if c.n >= 0 then S.SetCount(raid, name, "") end
		end
	end
	while table.getn(nights) > 0 do
		S.DeleteNight(raid, nights[1].t)
		nights = S.Nights(raid)
	end
	r = S.db.raids[raid]
	if r and not S.HasCredits(r) and table.getn(r.nights) == 0 then S.db.raids[raid] = nil end
	if S.db.active and S.db.active.raid == raid then S.db.active = nil end
	S.UIChanged()
end

end)
