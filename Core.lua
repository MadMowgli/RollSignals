-- RollSignals: Core.lua
-- Tracks who chose Need, Greed or Pass on each group loot roll while it runs.
-- Sources, merged per roll and per player:
--   1. C_LootHistory (LOOT_HISTORY_UPDATE_DROP): every eligible player and their choice.
--   2. Loot chat lines ("X has selected Need for: [item]"), built from the client's own strings.
--   3. Your own clicks (RollOnLoot / ConfirmLootRoll), which carry the exact roll ID.

local ADDON, ns = ...

local GetTime = GetTime
local ipairs, pairs, type, tonumber = ipairs, pairs, type, tonumber
local tsort, tconcat = table.sort, table.concat

ns.rolls = {}        -- rollID -> roll
ns.seq = 0
ns.histBound = {}    -- "encounterID:lootListID" -> rollID (never re-bound)
ns.unbound = {}      -- history drops seen before their roll started
ns.roster = {}       -- short name -> class token (or false)
ns.rosterList = {}

local GRACE = 3      -- seconds past the timer before a roll with no result is closed
local UNBOUND_TTL = 15

-- Midnight-era clients can hand addons "secret" values (in instances, in combat).
-- Anything secret is skipped; the loot history fills the gap.
local function IsSecret(v)
	if type(issecretvalue) == "function" and issecretvalue(v) then return true end
	return false
end
ns.IsSecret = IsSecret

---------------------------------------------------------------------------
-- Debug log
-- With "Record debug log" ticked, lines go to RollSignalsDB.log (the SavedVariables file,
-- written on logout or /reload) and can be copied from the log window. Nothing is
-- formatted or stored while both log options are off.
---------------------------------------------------------------------------

local LOG_MAX = 2000
ns.LOG_MAX = LOG_MAX
local unpack = unpack or table.unpack

function ns.Logging()
	local db = RollSignalsDB
	return db and (db.logEnabled or db.debugChat) and true or false
end

local function Fmt(v)
	if IsSecret(v) then return "<secret>" end
	local t = type(v)
	if t == "string" then return v end
	if t == "number" then
		if v == math.floor(v) then return tostring(v) end
		return string.format("%.3f", v)
	end
	if t == "table" then return "<table>" end
	return tostring(v)
end
ns.Fmt = Fmt

function ns.Log(...)
	local db = RollSignalsDB
	if not db or not (db.logEnabled or db.debugChat) then return end
	local parts = {}
	for i = 1, select("#", ...) do parts[i] = Fmt((select(i, ...))) end
	local msg = tconcat(parts, " ")
	if db.logEnabled then
		local log = db.log
		if type(log) ~= "table" then
			log = {}
			db.log = log
		end
		local stamp = (type(date) == "function" and date("%H:%M:%S") or "") .. string.format(" %.2f", GetTime())
		log[#log + 1] = stamp .. "  " .. msg
		if #log > LOG_MAX + 200 then
			local keep = {}
			for i = #log - LOG_MAX + 1, #log do keep[#keep + 1] = log[i] end
			db.log = keep
		end
		ns.logDirty = true
	end
	if db.debugChat then
		print("|cff66ccffRollSignals|r " .. (msg:gsub("|", "||")))
	end
end
local Debug = ns.Log
ns.Debug = Debug

-- Errors inside RollSignals: logged with a stack trace (first 3 times per message),
-- then handed to the game's normal error display once.
local errorSeen = {}
local function OnError(err)
	local msg = Fmt(err)
	local n = (errorSeen[msg] or 0) + 1
	errorSeen[msg] = n
	if n <= 3 then
		local stack = type(debugstack) == "function" and debugstack(2, 12, 0)
			or (debug and debug.traceback and debug.traceback("", 2)) or ""
		ns.Log("ERROR", msg, "\n" .. Fmt(stack))
		if n == 3 then ns.Log("(further repeats of this error are not logged)") end
	end
	if n == 1 and type(geterrorhandler) == "function" then
		local handler = geterrorhandler()
		if handler then pcall(handler, err) end
	end
	return msg
end

-- Runs fn(...) and catches errors so one bad event cannot break the addon or spam errors.
function ns.Safe(fn, ...)
	local n, args = select("#", ...), { ... }
	return xpcall(function() return fn(unpack(args, 1, n)) end, OnError)
end

---------------------------------------------------------------------------
-- Text helpers
---------------------------------------------------------------------------

local function StripCodes(s)
	s = s:gsub("|c%x%x%x%x%x%x%x%x", "")
	s = s:gsub("|cn[^:]*:", "")
	s = s:gsub("|r", "")
	return s
end

local function Trim(s)
	s = s:gsub("^%s+", "")
	s = s:gsub("%s+$", "")
	return s
end

-- Player key: the first name, without realm, colour codes or hyperlink wrapping.
-- WoW Forever shows a surname in chat and the loot history ("Pocket Pete") while the
-- group roster and UnitName only have "Pocket", so players are matched by first name.
-- The longest form seen is kept in ns.fullNames for the mouse-over list.
ns.fullNames = {}
function ns.CleanName(s)
	if type(s) ~= "string" or IsSecret(s) then return nil end
	local linked = s:match("|Hplayer:[^|]*|h%[?(.-)%]?|h")
	if linked and linked ~= "" then s = linked end
	s = Trim(StripCodes(s))
	s = s:gsub("%-.*$", "")
	s = Trim(s)
	if s == "" then return nil end
	local key = s:match("^(%S+)") or s
	if s ~= key then
		local known = ns.fullNames[key]
		if not known or #s > #known then ns.fullNames[key] = s end
	end
	return key
end

function ns:DisplayName(key)
	return ns.fullNames[key] or key
end

-- Item identity used to match chat lines and loot history to a roll:
-- the displayed item name (includes random suffixes like "of the Bear"), lower case.
function ns.ItemKey(s)
	if type(s) ~= "string" or IsSecret(s) then return nil end
	local name = s:match("|h%[(.-)%]|h") or StripCodes(s)
	name = name:gsub("|A.-|a", "")
	name = Trim(name)
	if name == "" then return nil end
	return name:lower()
end

---------------------------------------------------------------------------
-- Chat line parsing, built from the client's localized format strings
---------------------------------------------------------------------------

-- Turns a format string like "%1$s won: %3$s (Need - %2$d)" into a Lua pattern,
-- the argument number of each capture and its kind ("s" text or "d" number),
-- so localized word order is handled.
function ns.BuildPattern(fmt)
	local out, order, kinds, auto = {}, {}, {}, 0
	local i, len = 1, #fmt
	while i <= len do
		local c = fmt:sub(i, i)
		if c == "%" then
			local idx, kind, nexti = fmt:match("^%%(%d+)%$([sd])()", i)
			if not idx then
				kind, nexti = fmt:match("^%%([sd])()", i)
			end
			if kind then
				if idx then
					idx = tonumber(idx)
				else
					auto = auto + 1
					idx = auto
				end
				order[#order + 1] = idx
				kinds[#kinds + 1] = kind
				out[#out + 1] = (kind == "d") and "(%d+)" or "(.+)"
				i = nexti
			elseif fmt:sub(i + 1, i + 1) == "%" then
				out[#out + 1] = "%%"
				i = i + 2
			else
				out[#out + 1] = "%%"
				i = i + 1
			end
		elseif c:find("^[%(%)%.%[%]%*%+%-%?%^%$]$") then
			out[#out + 1] = "%" .. c
			i = i + 1
		else
			out[#out + 1] = c
			i = i + 1
		end
	end
	return "^" .. tconcat(out) .. "$", order, kinds
end

-- Order matters: more specific lines first ("Everyone passed on" before "%s passed on").
-- kind: a choice ("need", "greed", "de", "tmog", "pass") or "end" (roll result).
-- who/item: which text part (%s) of the message, counted in argument order; number
-- parts (%d) are skipped. WoW Forever puts "|HlootHistory:%d|h[Loot]|h: " in front of
-- most of these, which adds a number part but leaves the text parts in place.
-- self: the line is about you.
local PARSER_DEFS = {
	{ "LOOT_ROLL_ALL_PASSED", "end", item = 1, allPassed = true, en = "Everyone passed on: %s" },
	{ "LOOT_ROLL_YOU_WON_NO_SPAM_NEED", "end", item = 1, self = true },
	{ "LOOT_ROLL_YOU_WON_NO_SPAM_GREED", "end", item = 1, self = true },
	{ "LOOT_ROLL_YOU_WON_NO_SPAM_DE", "end", item = 1, self = true },
	{ "LOOT_ROLL_YOU_WON_NO_SPAM_TRANSMOG", "end", item = 1, self = true },
	{ "LOOT_ROLL_YOU_WON", "end", item = 1, self = true, en = "You won: %s" },
	{ "LOOT_ROLL_WON_NO_SPAM_NEED", "end", who = 1, item = 2 },
	{ "LOOT_ROLL_WON_NO_SPAM_GREED", "end", who = 1, item = 2 },
	{ "LOOT_ROLL_WON_NO_SPAM_DE", "end", who = 1, item = 2 },
	{ "LOOT_ROLL_WON_NO_SPAM_TRANSMOG", "end", who = 1, item = 2 },
	{ "LOOT_ROLL_WON", "end", who = 1, item = 2, en = "%s won: %s" },
	{ "LOOT_ROLL_PASSED_SELF_AUTO", "pass", item = 1, self = true,
		en = "You automatically passed on: %s because you cannot loot that item." },
	{ "LOOT_ROLL_PASSED_AUTO", "pass", who = 1, item = 2,
		en = "%s automatically passed on: %s because he cannot loot that item." },
	{ "LOOT_ROLL_PASSED_AUTO_FEMALE", "pass", who = 1, item = 2,
		en = "%s automatically passed on: %s because she cannot loot that item." },
	{ "LOOT_ROLL_PASSED_SELF", "pass", item = 1, self = true, en = "You passed on: %s" },
	{ "LOOT_ROLL_NEED_SELF", "need", item = 1, self = true, en = "You have selected Need for: %s" },
	{ "LOOT_ROLL_GREED_SELF", "greed", item = 1, self = true, en = "You have selected Greed for: %s" },
	{ "LOOT_ROLL_DISENCHANT_SELF", "de", item = 1, self = true, en = "You have selected Disenchant for: %s" },
	{ "LOOT_ROLL_TRANSMOG_SELF", "tmog", item = 1, self = true },
	{ "LOOT_ROLL_NEED", "need", who = 1, item = 2, en = "%s has selected Need for: %s" },
	{ "LOOT_ROLL_GREED", "greed", who = 1, item = 2, en = "%s has selected Greed for: %s" },
	{ "LOOT_ROLL_DISENCHANT", "de", who = 1, item = 2, en = "%s has selected Disenchant for: %s" },
	{ "LOOT_ROLL_TRANSMOG", "tmog", who = 1, item = 2 },
	-- "Need Roll - 87 for [item] by Bob" arrives at the end; it confirms choices we missed.
	{ "LOOT_ROLL_ROLLED_NEED_ROLE_BONUS", "need", who = 2, item = 1, src = "rolled" },
	{ "LOOT_ROLL_ROLLED_NEED", "need", who = 2, item = 1, src = "rolled", en = "Need Roll - %d for %s by %s" },
	{ "LOOT_ROLL_ROLLED_GREED", "greed", who = 2, item = 1, src = "rolled", en = "Greed Roll - %d for %s by %s" },
	{ "LOOT_ROLL_ROLLED_DE", "de", who = 2, item = 1, src = "rolled" },
	{ "LOOT_ROLL_ROLLED_TRANSMOG", "tmog", who = 2, item = 1, src = "rolled" },
	{ "LOOT_ROLL_PASSED", "pass", who = 1, item = 2, en = "%s passed on: %s" },
}

function ns:BuildParsers()
	local list = {}
	for _, def in ipairs(PARSER_DEFS) do
		local fmt = _G[def[1]]
		if type(fmt) ~= "string" or IsSecret(fmt) then fmt = def.en end
		if fmt then
			local pattern, order, kinds = ns.BuildPattern(fmt)
			list[#list + 1] = {
				name = def[1], pattern = pattern, order = order, kinds = kinds, kind = def[2],
				who = def.who, item = def.item, self = def.self,
				allPassed = def.allPassed, src = def.src or "chat",
			}
		end
	end
	ns.parsers = list
end

-- The text parts (%s) of a match, in argument order.
local function TextParts(p, caps)
	local parts = {}
	for i, argIndex in ipairs(p.order) do
		if p.kinds[i] == "s" then parts[#parts + 1] = { argIndex, caps[i] } end
	end
	tsort(parts, function(a, b) return a[1] < b[1] end)
	local out = {}
	for i, v in ipairs(parts) do out[i] = v[2] end
	return out
end

function ns:OnChat(msg, event)
	local active = next(ns.rolls) ~= nil
	local logging = ns.Logging()
	if not active and not logging then return end
	if type(msg) ~= "string" then return end
	if IsSecret(msg) then
		if active then Debug("chat", event, "line is secret, skipped") end
		return
	end
	if not ns.parsers then ns:BuildParsers() end
	for _, p in ipairs(ns.parsers) do
		local caps = { msg:match(p.pattern) }
		if caps[1] ~= nil then
			local texts = TextParts(p, caps)
			local key = ns.ItemKey(texts[p.item])
			local who
			if p.self then who = ns.me elseif p.who then who = ns.CleanName(texts[p.who]) end
			-- Forever: "|HlootHistory:<id>|h" names the roll exactly (= START_LOOT_ROLL's 3rd value).
			local r = ns:RollByHandle(tonumber(msg:match("|HlootHistory:(%d+)|h") or ""))
			if logging then
				Debug("chat", event, msg, "=> " .. p.name, "who=" .. Fmt(who), "item=" .. Fmt(key),
					r and ("roll=" .. r.id) or "")
			end
			if not active then return end
			if r then
				if r.done and p.kind ~= "end" then return end
				if p.kind == "end" then
					ns:Finish(r, who, p.allPassed, "chat")
				elseif who then
					ns:Record(r, who, p.kind, p.src)
				end
				return
			end
			if not key then return end
			if p.kind == "end" then
				r = ns:FinishByKey(key, who, p.allPassed)
			elseif who then
				r = ns:AssignChat(key, who, p.kind, p.src)
			end
			if logging and not r then Debug("  no open roll matched this line") end
			return
		end
	end
	if active and logging and event == "CHAT_MSG_LOOT" then
		Debug("chat", event, msg, "=> no pattern matched")
	end
end

---------------------------------------------------------------------------
-- Rolls
---------------------------------------------------------------------------

-- texture, name, bindOnPickUp for a roll; nil if the roll is gone or the API is missing.
local function RollItemInfo(rollID)
	if type(GetLootRollItemInfo) ~= "function" then return nil end
	local ok, tex, name, _, _, bop = pcall(GetLootRollItemInfo, rollID)
	if not ok then return nil end
	if IsSecret(tex) then tex = nil end
	if IsSecret(name) then name = nil end
	if IsSecret(bop) then bop = nil end
	return tex, name, bop
end
ns.RollItemInfo = RollItemInfo

local function TimeLeftMS(rollID)
	if type(GetLootRollTimeLeft) ~= "function" then return nil end
	local ok, ms = pcall(GetLootRollTimeLeft, rollID)
	if ok and type(ms) == "number" and not IsSecret(ms) and ms > 0 then return ms end
end

function ns:NewRoll(rollID)
	ns.seq = ns.seq + 1
	local now = GetTime()
	return {
		id = rollID, seq = ns.seq, choices = {}, src = {}, classes = {},
		startTime = now, duration = 60, endTime = now + 60,
	}
end

function ns:FillItem(r)
	if r.test then return end
	local link
	if type(GetLootRollItemLink) == "function" then
		local ok, l = pcall(GetLootRollItemLink, r.id)
		if ok and type(l) == "string" and not IsSecret(l) then link = l end
	end
	local tex, name = RollItemInfo(r.id)
	r.link = link or r.link
	r.icon = tex or r.icon
	r.name = name or r.name
	r.key = ns.ItemKey(link) or ns.ItemKey(name) or r.key
end

function ns:StartRoll(rollID, rollTime, handle, via)
	if type(rollID) ~= "number" or IsSecret(rollID) then return end
	local r = ns.rolls[rollID]
	if not r then
		r = ns:NewRoll(rollID)
		ns.rolls[rollID] = r
	end
	if handle ~= nil and not IsSecret(handle) then r.handle = handle end
	local ms = (type(rollTime) == "number" and not IsSecret(rollTime) and rollTime > 0 and rollTime)
		or TimeLeftMS(rollID) or 60000
	r.duration = ms / 1000
	r.endTime = GetTime() + r.duration
	r.done, r.doneAt, r.winner, r.allPassed = nil, nil, nil, nil
	ns:FillItem(r)
	if ns.Logging() then
		local _, _, bop = RollItemInfo(rollID)
		Debug(via or "START_LOOT_ROLL", rollID, "time=" .. Fmt(rollTime), "handle=" .. Fmt(handle),
			"link=" .. Fmt(r.link), "name=" .. Fmt(r.name), "key=" .. Fmt(r.key), "bop=" .. Fmt(bop))
	end
	ns:RetryUnbound()
	ns:Changed()
	return r
end

-- A roll whose window opened before our START_LOOT_ROLL handler ran (normal in Forever),
-- or one that started before a /reload.
function ns:EnsureRoll(rollID)
	if type(rollID) ~= "number" or IsSecret(rollID) then return nil end
	if ns.rolls[rollID] then return ns.rolls[rollID] end
	local tex, name = RollItemInfo(rollID)
	if not tex and not name then return nil end
	local ms = TimeLeftMS(rollID)
	if not ms then return nil end
	local r = ns:StartRoll(rollID, ms, nil, "roll window opened:")
	return r
end

-- The roll whose START_LOOT_ROLL handle (Forever: loot history list ID) is h.
function ns:RollByHandle(h)
	if type(h) ~= "number" or IsSecret(h) then return nil end
	for _, r in pairs(ns.rolls) do
		if r.handle == h then return r end
	end
end

function ns:ActiveByKey(key)
	local list = {}
	if not key then return list end
	for _, r in pairs(ns.rolls) do
		if not r.done and r.key == key then list[#list + 1] = r end
	end
	tsort(list, function(a, b) return a.seq < b.seq end)
	return list
end

-- Store one player's choice. Players cannot change a choice, so the first
-- report wins, except that the loot history is authoritative.
function ns:Record(r, name, choice, src)
	if not name or not choice then return end
	local s = r.src[name]
	if not s then
		s = {}
		r.src[name] = s
	end
	s[src] = true
	local prev = r.choices[name]
	if prev == choice then return end
	if prev and src ~= "hist" then
		Debug("roll", r.id, name, "already", prev, "- ignored", choice, "from", src)
		return
	end
	r.choices[name] = choice
	Debug("roll", r.id, name, "=", choice, "(" .. src .. ")")
	ns:Changed()
end

-- A chat line names the item, not the roll. Give it to the earliest open roll for that
-- item that has not had this kind of line from this player yet. If another source already
-- reported the same choice there, the line is that same event.
function ns:AssignChat(key, name, choice, src)
	for _, r in ipairs(ns:ActiveByKey(key)) do
		local s = r.src[name]
		if not s then
			ns:Record(r, name, choice, src)
			return r
		end
		if not s[src] and r.choices[name] == choice then
			s[src] = true
			return r
		end
	end
end

function ns:Finish(r, winner, allPassed, reason)
	if r.done then
		if winner and not r.winner then
			r.winner = winner
			ns:Changed()
		end
		return
	end
	r.done = true
	r.doneAt = GetTime()
	r.winner = winner
	r.allPassed = allPassed and true or nil
	Debug("roll", r.id, "finished by", reason or "?", "winner=" .. Fmt(winner), allPassed and "(everyone passed)" or "")
	ns:Changed()
end

function ns:FinishByKey(key, winner, allPassed)
	local r = ns:ActiveByKey(key)[1]
	if r then
		ns:Finish(r, winner, allPassed, "chat")
		return r
	end
	-- Already closed by the loot history: just add the winner if it was missing.
	local best
	for _, d in pairs(ns.rolls) do
		if d.done and d.key == key and not d.winner and not d.allPassed then
			if not best or d.seq < best.seq then best = d end
		end
	end
	if best then ns:Finish(best, winner, allPassed, "chat") end
	return best
end

function ns:OnSelfRoll(rollID, rollType, confirmed)
	local map = { [0] = "pass", [1] = "need", [2] = "greed", [3] = "de", [4] = "tmog" }
	local choice = map[rollType]
	Debug(confirmed and "ConfirmLootRoll" or "RollOnLoot", rollID, rollType)
	if not choice then return end
	local r = ns:EnsureRoll(rollID)
	if not r or not ns.me then return end
	if not confirmed and choice ~= "pass" then
		-- Bind-on-pickup asks for confirmation first; wait for ConfirmLootRoll.
		local _, _, bop = RollItemInfo(rollID)
		if bop then
			Debug("  bind on pickup: waiting for the confirmation")
			return
		end
	end
	ns:Record(r, ns.me, choice, "click")
end

---------------------------------------------------------------------------
-- Loot history (C_LootHistory, modern client)
---------------------------------------------------------------------------

local STATE = { [0] = "need", [1] = "need", [2] = "tmog", [3] = "greed", [5] = "pass" } -- 4 = no roll yet
do
	local E = Enum and Enum.EncounterLootDropRollState
	if E then
		STATE = {}
		if E.NeedMainSpec then STATE[E.NeedMainSpec] = "need" end
		if E.NeedOffSpec then STATE[E.NeedOffSpec] = "need" end
		if E.Transmog then STATE[E.Transmog] = "tmog" end
		if E.Greed then STATE[E.Greed] = "greed" end
		if E.Disenchant then STATE[E.Disenchant] = "de" end
		if E.Pass then STATE[E.Pass] = "pass" end
	end
end

local function HistoryName(info)
	if type(info) ~= "table" then return nil end
	local key = ns.CleanName(info.playerName) -- also remembers the full name
	local isSelf = info.isSelf
	if isSelf and not IsSecret(isSelf) then return ns.me or key end
	return key
end

function ns:ReadDrop(enc, list)
	if not (C_LootHistory and C_LootHistory.GetSortedInfoForDrop) then return end
	if enc == nil or list == nil or IsSecret(enc) or IsSecret(list) then return end
	local ok, info = pcall(C_LootHistory.GetSortedInfoForDrop, enc, list)
	if not ok then
		Debug("history", enc .. ":" .. list, "read failed:", Fmt(info))
		return
	end
	if type(info) ~= "table" then
		Debug("history", enc .. ":" .. list, "no data:", type(info))
		return
	end
	if ns.Logging() then ns:LogDrop(enc, list, info) end
	local ok2, err = pcall(ns.ApplyDrop, ns, enc, list, info)
	if not ok2 then Debug("history apply failed:", Fmt(err)) end
end

function ns:ApplyDrop(enc, list, info)
	local bindKey = enc .. ":" .. list
	local link = info.itemHyperlink
	if IsSecret(link) then return end
	local key = ns.ItemKey(link)
	local allPassed = info.allPassed
	if IsSecret(allPassed) then allPassed = nil end
	local finished = (info.winner ~= nil) or (allPassed == true)

	local rollID = ns.histBound[bindKey]
	local r = rollID and ns.rolls[rollID]
	if rollID == nil then
		-- Forever: the drop's list ID / lootListKey is the roll's START_LOOT_ROLL handle.
		r = ns:RollByHandle(list) or ns:RollByHandle(info.lootListKey)
		if not r and not finished then
			for _, c in ipairs(ns:ActiveByKey(key)) do
				if not c.hist then
					r = c
					break
				end
			end
		end
		if not r then
			if not finished and key then
				if not ns.unbound[bindKey] then Debug("history", bindKey, "has no open roll yet, kept for 15 s") end
				ns.unbound[bindKey] = { enc = enc, list = list, t = GetTime() }
			end
			return
		end
		r.hist = { enc = enc, list = list }
		ns.histBound[bindKey] = r.id
		ns.unbound[bindKey] = nil
		Debug("history bound", bindKey, "-> roll", r.id)
	end
	if not r then return end

	local infos = info.rollInfos
	if type(infos) == "table" then
		local eligible, count = {}, 0
		for _, ri in ipairs(infos) do
			local name = HistoryName(ri)
			if name then
				eligible[name] = true
				count = count + 1
				local cls = ri.playerClass
				if type(cls) == "string" and not IsSecret(cls) then r.classes[name] = cls end
				local st = ri.state
				if st ~= nil and not IsSecret(st) then
					local choice = STATE[st]
					if choice then ns:Record(r, name, choice, "hist") end
				end
			end
		end
		if count > 0 then
			r.eligible = eligible
			ns:Changed()
		end
	end
	if finished then
		ns:Finish(r, HistoryName(info.winner), allPassed, "loot history")
	end
end

function ns:ReadEncounter(enc)
	if not (C_LootHistory and C_LootHistory.GetSortedDropsForEncounter) then return end
	if enc == nil or IsSecret(enc) then return end
	local ok, drops = pcall(C_LootHistory.GetSortedDropsForEncounter, enc)
	if not ok or type(drops) ~= "table" then
		Debug("history encounter", Fmt(enc), "read failed:", Fmt(drops))
		return
	end
	Debug("history encounter", enc, #drops, "drops")
	for _, d in ipairs(drops) do
		local list = type(d) == "table" and (d.lootListID or d.lootListKey)
		if list and not IsSecret(list) then ns:ReadDrop(enc, list) end
	end
end

-- One line per history drop, only when its content changed since the last read.
ns.dropSig = {}
function ns:LogDrop(enc, list, info)
	local parts = {}
	if type(info.rollInfos) == "table" then
		for _, ri in ipairs(info.rollInfos) do
			if type(ri) == "table" then
				parts[#parts + 1] = Fmt(ri.playerName) .. (ri.isSelf == true and "(you)" or "") .. "=" .. Fmt(ri.state)
			end
		end
	end
	local w = info.winner
	local sig = table.concat({
		"item=" .. Fmt(info.itemHyperlink),
		"lootListKey=" .. Fmt(info.lootListKey),
		"winner=" .. (type(w) == "table" and Fmt(w.playerName) or Fmt(w)),
		"allPassed=" .. Fmt(info.allPassed),
		"players: " .. table.concat(parts, ", "),
	}, " ")
	local k = enc .. ":" .. list
	if ns.dropSig[k] ~= sig then
		ns.dropSig[k] = sig
		Debug("history", k, sig)
	end
end

function ns:RetryUnbound()
	for _, u in pairs(ns.unbound) do ns:ReadDrop(u.enc, u.list) end
end

---------------------------------------------------------------------------
-- Group roster
---------------------------------------------------------------------------

function ns:UpdateRoster()
	local me = ns.CleanName(UnitName("player"))
	if me then ns.me = me end
	for k in pairs(ns.roster) do ns.roster[k] = nil end
	for i = #ns.rosterList, 1, -1 do ns.rosterList[i] = nil end
	local function add(unit)
		if not UnitExists(unit) then return end
		local raw = UnitName(unit)
		if not raw or IsSecret(raw) or raw == UNKNOWNOBJECT or raw == "" then return end
		local name = ns.CleanName(raw)
		if not name then return end
		local _, cls = UnitClass(unit)
		if IsSecret(cls) then cls = nil end
		if ns.roster[name] == nil then ns.rosterList[#ns.rosterList + 1] = name end
		ns.roster[name] = cls or false
	end
	if IsInRaid() then
		for i = 1, GetNumGroupMembers() do add("raid" .. i) end
	else
		add("player")
		for i = 1, GetNumSubgroupMembers() do add("party" .. i) end
	end
	if ns.Logging() then
		local sig = tconcat(ns.rosterList, ",")
		if sig ~= ns.rosterSig then
			ns.rosterSig = sig
			Debug("group:", IsInRaid() and "raid" or "party", sig)
		end
	end
end

function ns:ClassOf(r, name)
	return (ns.roster[name] or nil) or (r and r.classes[name]) or nil
end

---------------------------------------------------------------------------
-- Summary for the display
---------------------------------------------------------------------------

ns.ORDER = { "need", "greed", "de", "tmog", "pass", "wait" }
local RANK = {}
for i, c in ipairs(ns.ORDER) do RANK[c] = i end

-- entries: { name, choice, self } sorted need, greed, ..., pass, waiting.
-- total: eligible players from the loot history, otherwise the group.
function ns:Summarize(r)
	local entries, decided = {}, 0
	local counts = { need = 0, greed = 0, de = 0, tmog = 0, pass = 0, wait = 0 }
	for name, choice in pairs(r.choices) do
		entries[#entries + 1] = { name = name, choice = choice, self = (name == ns.me) }
		counts[choice] = (counts[choice] or 0) + 1
		decided = decided + 1
	end
	local pool = r.eligible
	if not pool then
		if #ns.rosterList == 0 then ns:UpdateRoster() end
		pool = {}
		for _, n in ipairs(ns.rosterList) do pool[n] = true end
		if ns.me then pool[ns.me] = true end
	end
	for name in pairs(pool) do
		if not r.choices[name] then
			entries[#entries + 1] = { name = name, choice = "wait", self = (name == ns.me) }
			counts.wait = counts.wait + 1
		end
	end
	tsort(entries, function(a, b)
		local ra, rb = RANK[a.choice] or 9, RANK[b.choice] or 9
		if ra ~= rb then return ra < rb end
		if a.self ~= b.self then return a.self end
		return a.name < b.name
	end)
	return entries, counts, decided, decided + counts.wait
end

---------------------------------------------------------------------------
-- Settings
---------------------------------------------------------------------------

ns.COLOR_PRESETS = {
	default = {
		need = { 0.93, 0.16, 0.13 }, greed = { 0.16, 0.82, 0.24 }, pass = { 0.92, 0.92, 0.92 },
		wait = { 0.20, 0.20, 0.20 }, de = { 0.66, 0.40, 0.98 }, tmog = { 0.98, 0.55, 0.86 },
	},
	-- Okabe-Ito colours: orange vs. sky blue stay distinct for red-green colour blindness.
	colorblind = {
		need = { 0.90, 0.62, 0.00 }, greed = { 0.34, 0.71, 0.91 }, pass = { 0.92, 0.92, 0.92 },
		wait = { 0.20, 0.20, 0.20 }, de = { 0.80, 0.47, 0.65 }, tmog = { 0.94, 0.89, 0.26 },
	},
}

local function Copy(v)
	if type(v) ~= "table" then return v end
	local t = {}
	for k, x in pairs(v) do t[k] = Copy(x) end
	return t
end
ns.Copy = Copy

ns.DEFAULTS = {
	-- General
	enabled = true, pos = "left", nudgeX = 0, nudgeY = 0,
	showTray = true, showTimer = true, showCount = true, showWinner = true,
	linger = 5, maxPips = 10, tooltip = true,
	-- Appearance
	scale = 1, pipSize = 12, spacing = 3, fontSize = 10, bgAlpha = 0.72, border = true, selfRing = true,
	colors = Copy(ns.COLOR_PRESETS.default),
	-- Debug
	logEnabled = false, debugChat = false, log = {},
}
ns.GENERAL_KEYS = { "enabled", "pos", "nudgeX", "nudgeY", "showTray", "showTimer", "showCount",
	"showWinner", "linger", "maxPips", "tooltip" }
ns.APPEARANCE_KEYS = { "scale", "pipSize", "spacing", "fontSize", "bgAlpha", "border", "selfRing", "colors" }

local function Fill(db, defaults)
	for k, v in pairs(defaults) do
		if type(v) == "table" then
			if type(db[k]) ~= "table" then db[k] = Copy(v) else Fill(db[k], v) end
		elseif db[k] == nil then
			db[k] = v
		end
	end
end

function ns:LoadSettings()
	local db = type(RollSignalsDB) == "table" and RollSignalsDB or {}
	RollSignalsDB = db
	Fill(db, ns.DEFAULTS)
	return db
end

function ns:ResetKeys(keys)
	for _, k in ipairs(keys) do RollSignalsDB[k] = Copy(ns.DEFAULTS[k]) end
end

function ns:Linger()
	local v = RollSignalsDB and tonumber(RollSignalsDB.linger)
	return v or 5
end

---------------------------------------------------------------------------
-- Environment snapshot for the debug log
---------------------------------------------------------------------------

local function yn(v) return v ~= nil and "yes" or "NO" end

-- RollLights is this addon's earlier name; with both folders installed, every roll
-- gets two strips.
function ns.OldAddonLoaded()
	local f = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
	if type(f) ~= "function" then return false end
	local ok, loaded = pcall(f, "RollLights")
	return ok and loaded and true or false
end

function ns:LogEnvironment(why)
	if not ns.Logging() then return end
	local version, build, _, toc
	if type(GetBuildInfo) == "function" then version, build, _, toc = GetBuildInfo() end
	Debug("=== environment (" .. (why or "manual") .. ") RollSignals " .. Fmt(ns.version), "client " .. Fmt(version),
		"build " .. Fmt(build), "interface " .. Fmt(toc),
		"locale " .. Fmt(type(GetLocale) == "function" and GetLocale() or nil))
	local LH = C_LootHistory or {}
	Debug("env api:", "GetLootRollItemInfo=" .. yn(GetLootRollItemInfo), "GetLootRollItemLink=" .. yn(GetLootRollItemLink),
		"GetLootRollTimeLeft=" .. yn(GetLootRollTimeLeft), "RollOnLoot=" .. yn(RollOnLoot),
		"ConfirmLootRoll=" .. yn(ConfirmLootRoll), "C_LootHistory.GetSortedInfoForDrop=" .. yn(LH.GetSortedInfoForDrop),
		"C_LootHistory.GetSortedDropsForEncounter=" .. yn(LH.GetSortedDropsForEncounter),
		"issecretvalue=" .. yn(issecretvalue), "Settings=" .. yn(Settings),
		"CreateFontFamily=" .. yn(CreateFontFamily),
		"old RollLights addon loaded=" .. (ns.OldAddonLoaded() and "YES" or "no"))
	local c = GroupLootContainer
	Debug("env frames:", "NUM_GROUP_LOOT_FRAMES=" .. Fmt(NUM_GROUP_LOOT_FRAMES),
		"GroupLootFrame1=" .. yn(_G.GroupLootFrame1), "GroupLootFrame5=" .. yn(_G.GroupLootFrame5),
		"GroupLootContainer=" .. yn(c), "rollFrames=" .. (type(c) == "table" and type(c.rollFrames) or "-"),
		"GroupLootFrame_OpenNewFrame=" .. yn(GroupLootFrame_OpenNewFrame),
		"GroupLootContainer_Update=" .. yn(GroupLootContainer_Update))
	local E = Enum and Enum.EncounterLootDropRollState
	if type(E) == "table" then
		local t = {}
		for k, v in pairs(E) do t[#t + 1] = k .. "=" .. Fmt(v) end
		tsort(t)
		Debug("env Enum.EncounterLootDropRollState:", tconcat(t, " "))
	else
		Debug("env Enum.EncounterLootDropRollState: NO")
	end
	for _, def in ipairs(PARSER_DEFS) do
		local v = _G[def[1]]
		Debug("env string", def[1], v == nil and "<missing>" or ("\"" .. Fmt(v) .. "\""))
	end
	Debug("env group:", IsInRaid() and "raid" or "party", "members=" .. Fmt(GetNumGroupMembers()),
		"roster=" .. tconcat(ns.rosterList, ","))
	local db = RollSignalsDB
	local t = {}
	for _, k in ipairs(ns.GENERAL_KEYS) do t[#t + 1] = k .. "=" .. Fmt(db[k]) end
	for _, k in ipairs(ns.APPEARANCE_KEYS) do if k ~= "colors" then t[#t + 1] = k .. "=" .. Fmt(db[k]) end end
	Debug("env settings:", tconcat(t, " "))
end

---------------------------------------------------------------------------
-- Ticker: timers, history polling, display updates
---------------------------------------------------------------------------

function ns:Changed()
	ns:EnsureTicker()
	if ns.UI and ns.UI.ready then ns.UI:Refresh() end
end

function ns:EnsureTicker()
	if ns.ticker or not C_Timer then return end
	ns.ticker = C_Timer.NewTicker(0.1, function() ns.Safe(ns.Tick, ns) end)
end

function ns:StopTicker()
	if ns.ticker then
		ns.ticker:Cancel()
		ns.ticker = nil
	end
end

function ns:Tick()
	local now = GetTime()
	for id, r in pairs(ns.rolls) do
		if not r.done and r.endTime and now > r.endTime + GRACE then
			ns:Finish(r, nil, nil, "timer")
		end
		if r.done and now > r.doneAt + ns:Linger() and not (ns.UI and ns.UI:FrameFor(id)) then
			ns.rolls[id] = nil
			if ns.UI then ns.UI:Release(id) end
		end
	end
	if now - (ns.lastPoll or 0) > 0.5 then
		ns.lastPoll = now
		for _, r in pairs(ns.rolls) do
			if r.hist and not r.done then ns:ReadDrop(r.hist.enc, r.hist.list) end
		end
		for k, u in pairs(ns.unbound) do
			if now - u.t > UNBOUND_TTL then ns.unbound[k] = nil end
		end
	end
	if ns.UI and ns.UI.ready then ns.UI:Update(now) end
	if not next(ns.rolls) then ns:StopTicker() end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------

local events = CreateFrame("Frame")
ns.eventFrame = events

local function SafeRegister(ev)
	pcall(events.RegisterEvent, events, ev)
end

local function GetMeta(field)
	local f = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
	if type(f) ~= "function" then return nil end
	local ok, v = pcall(f, ADDON, field)
	if ok then return v end
end

local function OnEvent(_, event, ...)
	if event == "ADDON_LOADED" then
		if ... ~= ADDON then return end
		ns.version = GetMeta("Version") or "?"
		ns:LoadSettings()
	elseif event == "PLAYER_LOGIN" then
		ns:UpdateRoster()
		ns:BuildParsers()
		if type(RollOnLoot) == "function" then
			hooksecurefunc("RollOnLoot", function(id, t) ns.Safe(ns.OnSelfRoll, ns, id, t, false) end)
		end
		if type(ConfirmLootRoll) == "function" then
			hooksecurefunc("ConfirmLootRoll", function(id, t) ns.Safe(ns.OnSelfRoll, ns, id, t, true) end)
		end
		if ns.UI then ns.UI:Init() end
		if ns.Options then ns.Options:Init() end
		if ns.OldAddonLoaded() then
			print("|cff66ccffRollSignals|r |cffff8040The old RollLights addon is also running and draws a second "
				.. "set of lights. Delete the RollLights folder from Interface\\AddOns and restart the game.|r")
		end
		if RollSignalsDB.logEnabled then ns:LogEnvironment("login") end
	elseif event == "START_LOOT_ROLL" then
		ns:StartRoll(...)
	elseif event == "CHAT_MSG_LOOT" or event == "CHAT_MSG_SYSTEM" then
		ns:OnChat((...), event)
	elseif event == "LOOT_HISTORY_UPDATE_DROP" then
		Debug("LOOT_HISTORY_UPDATE_DROP", ...)
		ns:ReadDrop(...)
	elseif event == "LOOT_HISTORY_UPDATE_ENCOUNTER" then
		ns:ReadEncounter((...))
	elseif event == "GROUP_ROSTER_UPDATE" or event == "PLAYER_ENTERING_WORLD" then
		ns:UpdateRoster()
		if next(ns.rolls) then ns:Changed() end
	elseif event == "CANCEL_LOOT_ROLL" or event == "PLAYER_REGEN_ENABLED" then
		if event == "CANCEL_LOOT_ROLL" then Debug("CANCEL_LOOT_ROLL", ...) end
		if next(ns.rolls) then
			for _, r in pairs(ns.rolls) do
				if r.hist and not r.done then ns:ReadDrop(r.hist.enc, r.hist.list) end
			end
			ns:RetryUnbound()
			ns:Changed()
		end
	end
end

events:SetScript("OnEvent", function(self, event, ...)
	ns.Safe(OnEvent, self, event, ...)
end)

events:RegisterEvent("ADDON_LOADED")
events:RegisterEvent("PLAYER_LOGIN")
SafeRegister("PLAYER_ENTERING_WORLD")
SafeRegister("START_LOOT_ROLL")
SafeRegister("CANCEL_LOOT_ROLL")
SafeRegister("CHAT_MSG_LOOT")
SafeRegister("CHAT_MSG_SYSTEM")
SafeRegister("LOOT_HISTORY_UPDATE_DROP")
SafeRegister("LOOT_HISTORY_UPDATE_ENCOUNTER")
SafeRegister("GROUP_ROSTER_UPDATE")
SafeRegister("PLAYER_REGEN_ENABLED")
