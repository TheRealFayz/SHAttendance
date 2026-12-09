-------------------------------------------------------------------------------
-- Sharing between accounts on the same PC, the same way SHAlts does it.
--
-- Each account has its own saved-variables file, so the game cannot see
-- another account's attendance by itself. SuperWoW's ExportFile/ImportFile
-- read and write plain text files in the game folder's "imports" directory,
-- and every account running from the same game folder shares that directory.
-- We keep one file there (SHAttendanceSync), merge it into our data and write
-- it back. Characters on the same account already share one saved file.
--
-- The file is parsed by hand as plain text. It is never run as Lua, so nothing
-- in it can execute, and a damaged or edited file can only fail to merge.
-- Merging uses the same rules as guild sync: raid nights combine, the latest
-- add or removal of a player wins, deleted raid nights stay deleted, and the
-- newest count set by hand and the newest settings win.
-------------------------------------------------------------------------------
local S = SHAttendance

S.Try("Accounts.lua", function()

local FILE = "SHAttendanceSync"
local HEADER = "SHATTENDANCE"
local PUSH_EVERY = 10   -- seconds between checks for our own changes to write
local POLL_EVERY = 5    -- seconds between looks at the shared file for changes from another account

local lastError
local lastText   -- the file as we last read or wrote it, so an unchanged file is not parsed again

function S.FileSyncAvailable()
	return type(ImportFile) == "function" and type(ExportFile) == "function"
end

function S.FileSyncError() return lastError end

-------------------------------------------------------------------------------
-- Text helpers. Fields are separated by | so that (and % and line breaks)
-- are written as %XX inside names.
-------------------------------------------------------------------------------
local function Esc(s)
	s = tostring(s or "")
	return (string.gsub(s, "[%%|\r\n]", function(ch)
		return string.format("%%%02X", string.byte(ch))
	end))
end

local function Unesc(s)
	return (string.gsub(s or "", "%%(%x%x)", function(h)
		return string.char(tonumber(h, 16))
	end))
end

local function Num(v)
	return tostring(math.floor(tonumber(v) or 0))
end

local function Split(s, sep)
	local out = {}
	local pos = 1
	while true do
		local i = string.find(s, sep, pos, true)
		if not i then
			table.insert(out, string.sub(s, pos))
			break
		end
		table.insert(out, string.sub(s, pos, i - 1))
		pos = i + 1
	end
	return out
end

local function Flag(b) if b then return "1" end return "0" end

-------------------------------------------------------------------------------
-- Write
-------------------------------------------------------------------------------
function S.FileSerialize()
	local db = S.db
	local out = { HEADER }
	table.insert(out, table.concat({ "R", Num(db.rulesT), Num(db.syncVersion), Esc(db.syncRanks),
		Flag(db.useThreshold), Num(db.threshold), Flag(db.useMissReset), Num(db.missReset) }, "|"))
	for raid, r in pairs(db.raids) do
		for i = 1, table.getn(r.nights) do
			local night = r.nights[i]
			local entries = {}
			for name, w in pairs(night.who) do
				if w == true then w = night.t end
				table.insert(entries, name .. "=" .. Num(w - night.t))
			end
			for name, g in pairs(night.gone or {}) do
				table.insert(entries, "!" .. name .. "=" .. Num(g - night.t))
			end
			table.sort(entries)
			table.insert(out, "N|" .. Esc(raid) .. "|" .. Num(night.t) .. "|" .. table.concat(entries, ","))
		end
		for name, c in pairs(r.credits or {}) do
			table.insert(out, "A|" .. Esc(raid) .. "|" .. Esc(name) .. "|" .. Num(c.n) .. "|" .. Num(c.t))
		end
	end
	for i = 1, table.getn(db.deleted) do
		table.insert(out, "D|" .. Esc(db.deleted[i].raid) .. "|" .. Num(db.deleted[i].t))
	end
	return table.concat(out, "\n")
end

-------------------------------------------------------------------------------
-- Read and merge. Anything malformed is skipped. Returns true if anything changed.
-------------------------------------------------------------------------------
function S.FileMerge(text)
	if string.sub(text, 1, string.len(HEADER)) ~= HEADER then
		return nil, "not a SHAttendance sync file"
	end
	local db = S.db
	local changed = false
	local deletes = {}
	for line in string.gfind(text, "[^\n]+") do
		line = string.gsub(line, "\r", "")
		local f = Split(line, "|")
		local tag = f[1]
		if tag == "R" then
			local t = tonumber(f[2]) or 0
			local version = tonumber(f[3]) or 0
			if t > (db.rulesT or 0) then
				db.rulesT = t
				db.syncRanks = Unesc(f[4] or "0,1")
				db.useThreshold = (f[5] == "1")
				db.threshold = tonumber(f[6]) or db.threshold
				db.useMissReset = (f[7] == "1")
				db.missReset = tonumber(f[8]) or db.missReset
				changed = true
			end
			if version > (db.syncVersion or 0) then db.syncVersion = version; changed = true end
		elseif tag == "N" then
			local raid, t = Unesc(f[2] or ""), tonumber(f[3])
			if raid ~= "" and t then
				local entries = {}
				if f[4] and f[4] ~= "" then entries = Split(f[4], ",") end
				if S.MergeNight(raid, t, entries) then changed = true end
			end
		elseif tag == "A" then
			local raid, name = Unesc(f[2] or ""), Unesc(f[3] or "")
			local n, t = tonumber(f[4]), tonumber(f[5])
			if raid ~= "" and name ~= "" and n and t and n >= -1 then
				if S.MergeCredit(raid, name, n, t) then changed = true end
			end
		elseif tag == "D" then
			local raid, t = Unesc(f[2] or ""), tonumber(f[3])
			if raid ~= "" and t then table.insert(deletes, { raid = raid, t = t }) end
		end
	end
	-- deletes last, so a raid night read above can't come back
	for i = 1, table.getn(deletes) do
		local d = deletes[i]
		local night = S.MatchNight(d.raid, d.t)
		local known = false
		for j = 1, table.getn(db.deleted) do
			if db.deleted[j].raid == d.raid and db.deleted[j].t == d.t then known = true end
		end
		if night then
			S.DeleteNight(d.raid, night.t, true)
			changed = true
		end
		if not known then
			-- DeleteNight noted the local start time; note the file's one too
			table.insert(db.deleted, { raid = d.raid, t = d.t })
		end
	end
	return changed
end

-------------------------------------------------------------------------------
-- Sync
-------------------------------------------------------------------------------
local function Fail(err)
	lastError = tostring(err)
	if not S.fileWarned then
		S.fileWarned = true
		S.Print("account sharing problem: " .. lastError)
	end
end

local function Enabled()
	return S.db and S.db.fileSync and S.FileSyncAvailable()
end

-- read the shared file and merge it in
function S.FilePull()
	if not Enabled() then return false end
	-- a missing file may raise an error instead of returning nil
	local ok, text = pcall(ImportFile, FILE)
	if not ok or type(text) ~= "string" or text == "" then return true end
	if text == lastText then return true end
	lastText = text
	local ok2, changed, err = pcall(S.FileMerge, text)
	if not ok2 then Fail(changed); return false end
	if changed == nil then Fail(err); return false end
	lastError = nil
	if changed then
		S.fileLast = time()
		S.UIChanged()
	end
	return true
end

-- merge, then write everything back if it differs from the file
function S.FileSync()
	if not Enabled() then return false end
	if not S.FilePull() then return false end
	local out = S.FileSerialize()
	if out == lastText then return true end
	local ok, err = pcall(function() ExportFile(FILE, out) end)
	if not ok then Fail(err); return false end
	lastText = out
	return true
end

local function Loop()
	S.After(PUSH_EVERY, Loop)
	if Enabled() then S.FileSync() end
end

-- two game windows share the file, so a change in one shows up in the
-- other within a few seconds. Skipped in combat; an unchanged file costs
-- almost nothing (see lastText).
local function Poll()
	S.After(POLL_EVERY, Poll)
	if not Enabled() then return end
	if UnitAffectingCombat and UnitAffectingCombat("player") then return end
	S.FilePull()
end

S.On("PLAYER_LOGIN", function()
	S.After(5, function()
		S.FileSync()
		Loop()
	end)
	S.After(12, Poll)
end)

-- last write on the way out; pcall so a hiccup here can never error at logout
S.On("PLAYER_LOGOUT", function()
	if Enabled() then pcall(S.FileSync) end
end)

end)
