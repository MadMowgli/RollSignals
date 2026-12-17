-- RollSignals: UI.lua
-- One small strip of lights per roll. While the game's roll frame is open the strip sits
-- beside it; once that frame closes (you chose, or another addon hides it) the strip moves
-- to a small tray with the item icon and a timer line, until the roll is decided.
-- Every size, colour and toggle comes from RollSignalsDB (see Core.lua DEFAULTS).

local ADDON, ns = ...
local UI = {}
ns.UI = UI

local CIRCLE = "Interface\\CHARACTERFRAME\\TempPortraitAlphaMask"
local WHITE = "Interface\\Buttons\\WHITE8x8"
local QUESTION = 134400 -- question mark icon
local PAD = 5
local GREY = { 0.62, 0.62, 0.62 }

local LABEL = {
	need = NEED or "Need",
	greed = GREED or "Greed",
	de = ROLL_DISENCHANT or "Disenchant",
	tmog = "Transmog",
	pass = PASS or "Pass",
	wait = "Waiting",
}
ns.LABEL = LABEL

local widgets, spare, hooked = {}, {}, {}
local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local Log, Fmt = ns.Log, ns.Fmt

local function DB() return RollSignalsDB or ns.DEFAULTS end

local function Color(key)
	local c = DB().colors and DB().colors[key]
	if type(c) ~= "table" then c = ns.DEFAULTS.colors[key] end
	return c
end
UI.Color = Color

-- Sizes derived from the light size setting.
local function Metrics()
	local db = DB()
	local pip = floor(tonumber(db.pipSize) or 12)
	return {
		pip = pip,
		gap = tonumber(db.spacing) or 3,
		hAttached = max(18, pip + 6),
		hTray = max(20, pip + 8),
		icon = max(14, pip + 2),
	}
end

---------------------------------------------------------------------------
-- Names
---------------------------------------------------------------------------

-- full: show the full name ("Pocket Pete") rather than the first name used as key.
local function ColorName(r, name, full)
	local cls = ns:ClassOf(r, name)
	if full then name = ns:DisplayName(name) end
	local c
	if cls then
		if C_ClassColor and C_ClassColor.GetClassColor then c = C_ClassColor.GetClassColor(cls) end
		if not c and RAID_CLASS_COLORS then c = RAID_CLASS_COLORS[cls] end
	end
	if c and c.r then
		return string.format("|cff%02x%02x%02x%s|r", floor(c.r * 255), floor(c.g * 255), floor(c.b * 255), name)
	end
	return "|cffffffff" .. name .. "|r"
end

-- Text sizes. The game's fonts are font families: one font file per alphabet (Latin,
-- Cyrillic, Korean, Chinese). FontString:SetFont() replaces the family with a single file,
-- which has no Cyrillic letters, so Russian names turned into empty boxes. Instead each
-- size gets its own font family built from the game's files for every alphabet.
local ALPHABETS = { "roman", "korean", "simplifiedchinese", "traditionalchinese", "russian" }
-- The game's standard files, used only if the client cannot tell us its own.
local DEFAULT_FILES = {
	korean = "Fonts\\2002.TTF",
	simplifiedchinese = "Fonts\\ARKai_T.ttf",
	traditionalchinese = "Fonts\\blei00d.TTF",
	russian = "Fonts\\FRIZQT___CYR.TTF",
}
local sizedFonts = {}

local function SizedFont(size)
	local base = GameFontHighlightSmall
	if not base then return nil end
	if sizedFonts[size] then return sizedFonts[size] end
	local _, baseSize = base:GetFont()
	if baseSize and floor(baseSize + 0.5) == size then
		sizedFonts[size] = base
		return base
	end
	local font, source
	if type(CreateFontFamily) == "function" then
		local members = {}
		local baseFile, _, baseFlags = base:GetFont()
		for _, alphabet in ipairs(ALPHABETS) do
			local file, flags
			if base.GetFontObjectForAlphabet then
				local ok, f = pcall(base.GetFontObjectForAlphabet, base, alphabet)
				if ok and f and f.GetFont then file, _, flags = f:GetFont() end
			end
			if file then
				source = source or "game files"
			else
				file = (alphabet == "roman") and baseFile or DEFAULT_FILES[alphabet]
				flags = baseFlags
				source = "standard files"
			end
			if file then
				members[#members + 1] = { alphabet = alphabet, file = file, height = size, flags = flags or "" }
			end
		end
		if #members > 0 then
			local ok, fam = pcall(CreateFontFamily, "RollSignalsFont" .. size, members)
			if ok and fam then font = fam end
		end
	end
	ns.Log("font size", size, font and ("built from " .. tostring(source)) or "not available, using the game font")
	if not font then
		-- No font family support: keep the game's font at its own size rather than
		-- risk losing letters.
		font = base
	else
		font:SetTextColor(base:GetTextColor())
		if base.GetShadowColor then font:SetShadowColor(base:GetShadowColor()) end
		if base.GetShadowOffset then font:SetShadowOffset(base:GetShadowOffset()) end
	end
	sizedFonts[size] = font
	return font
end

local function SetFontSize(fs, size)
	if fs._size == size then return end
	local font = SizedFont(size)
	if font then
		fs:SetFontObject(font)
		fs._size = size
	end
end

---------------------------------------------------------------------------
-- Lights
---------------------------------------------------------------------------

-- The X on a Pass light, drawn as two lines so it needs no game image (the ready-check
-- X used before does not exist in WoW Forever, so passes looked like "still deciding").
-- Falls back to a text "x" on clients without line regions.
local Cross = {}
Cross.__index = Cross

local function NewCross(w)
	local c = setmetatable({}, Cross)
	if type(w.CreateLine) == "function" then
		c.a = w:CreateLine(nil, "OVERLAY")
		c.b = w:CreateLine(nil, "OVERLAY")
	else
		c.text = w:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		c.text:SetText("x")
	end
	return c
end

function Cross:Place(bezel, size)
	if self.text then
		self.text:ClearAllPoints()
		self.text:SetPoint("CENTER", bezel, "CENTER", 0, 1)
		return
	end
	local o = size * 0.24
	local thick = max(1.5, size / 7)
	self.a:SetThickness(thick)
	self.b:SetThickness(thick)
	self.a:SetStartPoint("CENTER", bezel, -o, o)
	self.a:SetEndPoint("CENTER", bezel, o, -o)
	self.b:SetStartPoint("CENTER", bezel, -o, -o)
	self.b:SetEndPoint("CENTER", bezel, o, o)
end

function Cross:SetVertexColor(r, g, b)
	if self.text then
		self.text:SetTextColor(r, g, b)
	else
		self.a:SetColorTexture(r, g, b, 1)
		self.b:SetColorTexture(r, g, b, 1)
	end
end

function Cross:Show()
	if self.text then self.text:Show() else self.a:Show(); self.b:Show() end
	self.shown = true
end

function Cross:Hide()
	if self.text then self.text:Hide() else self.a:Hide(); self.b:Hide() end
	self.shown = false
end

local function NewPip(w)
	local p = {}
	p.bezel = w:CreateTexture(nil, "ARTWORK", nil, 1)
	p.bezel:SetTexture(CIRCLE)
	p.light = w:CreateTexture(nil, "ARTWORK", nil, 2)
	p.light:SetTexture(CIRCLE)
	p.light:SetPoint("CENTER", p.bezel, "CENTER")
	p.shine = w:CreateTexture(nil, "ARTWORK", nil, 3)
	p.shine:SetTexture(CIRCLE)
	p.cross = NewCross(w)
	p.label = w:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	p.label:SetPoint("LEFT", p.bezel, "RIGHT", 2, 0)
	return p
end

local function SizePip(p, size)
	if p._size == size then return end
	p._size = size
	p.bezel:SetSize(size, size)
	p.light:SetSize(max(4, size - 4), max(4, size - 4))
	local s = max(2, floor(size / 4 + 0.5))
	p.shine:SetSize(s, s)
	p.shine:ClearAllPoints()
	p.shine:SetPoint("CENTER", p.bezel, "CENTER", -size / 8, size / 8)
	p.cross:Place(p.bezel, size)
end

local function HidePip(p)
	p.bezel:Hide(); p.light:Hide(); p.shine:Hide(); p.cross:Hide(); p.label:Hide()
end

-- choice: need/greed/de/tmog = lit in its colour, pass = unlit with an X, wait = unlit.
local function SetPip(p, choice, isSelf)
	p.bezel:Show()
	p.light:Show()
	if isSelf and DB().selfRing then
		p.bezel:SetVertexColor(1, 0.82, 0)
	else
		p.bezel:SetVertexColor(0.03, 0.03, 0.03)
	end
	local unlit = Color("wait")
	if choice == "pass" or choice == "wait" then
		p.light:SetVertexColor(unlit[1], unlit[2], unlit[3])
		p.shine:Hide()
		if choice == "pass" then
			local x = Color("pass")
			p.cross:SetVertexColor(x[1], x[2], x[3])
			p.cross:Show()
		else
			p.cross:Hide()
		end
	else
		local c = Color(choice) or unlit
		p.light:SetVertexColor(c[1], c[2], c[3])
		p.shine:SetVertexColor(1, 1, 1, 0.65)
		p.shine:Show()
		p.cross:Hide()
	end
end

---------------------------------------------------------------------------
-- Widget
---------------------------------------------------------------------------

local function Widget_OnEnter(w)
	if not DB().tooltip then return end
	local r = w.rollID and ns.rolls[w.rollID]
	if not r then return end
	GameTooltip:SetOwner(w, "ANCHOR_TOP")
	GameTooltip:AddLine(r.link or r.name or "Loot roll", 1, 1, 1)
	local entries = ns:Summarize(r)
	local groups = {}
	for _, e in ipairs(entries) do
		groups[e.choice] = groups[e.choice] or {}
		local g = groups[e.choice]
		g[#g + 1] = ColorName(r, e.name, true)
	end
	for _, choice in ipairs(ns.ORDER) do
		local g = groups[choice]
		if g then
			local c = (choice ~= "wait" and choice ~= "pass") and Color(choice) or GREY
			GameTooltip:AddLine(string.format("%s (%d): %s", LABEL[choice], #g, table.concat(g, ", ")),
				c[1], c[2], c[3], true)
		end
	end
	if r.winner then
		GameTooltip:AddLine("Won by " .. ColorName(r, r.winner, true), 1, 0.82, 0)
	elseif r.allPassed then
		GameTooltip:AddLine("Everyone passed", GREY[1], GREY[2], GREY[3])
	end
	if w.detached then
		GameTooltip:AddLine("Shift-drag to move", 0.5, 0.5, 0.5)
	end
	GameTooltip:Show()
end

local function Widget_OnLeave()
	GameTooltip:Hide()
end

local function Widget_OnDragStart(w)
	if w.detached and IsShiftKeyDown() and UI.tray then
		UI.moving = true
		UI.tray:StartMoving()
	end
end

local function Widget_OnDragStop()
	if not UI.moving then return end
	UI.moving = nil
	local t = UI.tray
	t:StopMovingOrSizing()
	if t.SetUserPlaced then t:SetUserPlaced(false) end
	local l, b = t:GetLeft(), t:GetBottom()
	if l and b then
		local s = t:GetEffectiveScale() / UIParent:GetEffectiveScale()
		RollSignalsDB.trayPos = { l * s, b * s }
		Log("tray moved to", floor(l * s), floor(b * s))
	end
	UI:PlaceTray()
	UI:Refresh()
end

local function CreateWidget()
	local w = CreateFrame("Frame", nil, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	w:SetSize(40, 18)
	w:SetFrameStrata("HIGH")
	w:SetClampedToScreen(true)
	if w.SetBackdrop then
		w:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
	end
	w.icon = w:CreateTexture(nil, "ARTWORK")
	w.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
	w.text = w:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	w.bar = w:CreateTexture(nil, "OVERLAY")
	w.bar:SetColorTexture(1, 0.82, 0, 0.9)
	w.bar:SetHeight(2)
	w.bar:SetPoint("BOTTOMLEFT", w, "BOTTOMLEFT", 1, 1)
	w.pips = {}
	w:EnableMouse(true)
	w:RegisterForDrag("LeftButton")
	w:SetScript("OnEnter", function(self) ns.Safe(Widget_OnEnter, self) end)
	w:SetScript("OnLeave", Widget_OnLeave)
	w:SetScript("OnDragStart", Widget_OnDragStart)
	w:SetScript("OnDragStop", Widget_OnDragStop)
	return w
end

function UI:Acquire(rollID)
	local w = widgets[rollID]
	if w then return w end
	w = table.remove(spare) or CreateWidget()
	w.rollID = rollID
	w.state = nil
	widgets[rollID] = w
	return w
end

function UI:Release(rollID)
	local w = widgets[rollID]
	if not w then return end
	widgets[rollID] = nil
	w:Hide()
	w:ClearAllPoints()
	w.rollID = nil
	spare[#spare + 1] = w
end

local function Style(w)
	local db = DB()
	if w.SetBackdropColor then
		w:SetBackdropColor(0, 0, 0, tonumber(db.bgAlpha) or 0.72)
		if db.border then
			w:SetBackdropBorderColor(0.32, 0.32, 0.32, 0.95)
		else
			w:SetBackdropBorderColor(0, 0, 0, 0)
		end
	end
end

local function Layout(w, r, detached)
	local db, m = DB(), Metrics()
	local entries, counts, decided, total = ns:Summarize(r)
	local fontSize = tonumber(db.fontSize) or 10
	local h = detached and m.hTray or m.hAttached
	local y = detached and 1 or 0
	local x = PAD
	Style(w)
	if detached then
		w.icon:SetSize(m.icon, m.icon)
		w.icon:SetTexture(r.icon or QUESTION)
		w.icon:ClearAllPoints()
		w.icon:SetPoint("LEFT", w, "LEFT", 3, y)
		w.icon:Show()
		x = 3 + m.icon + 4
	else
		w.icon:Hide()
	end

	local used = 0
	local function nextPip()
		used = used + 1
		local p = w.pips[used]
		if not p then
			p = NewPip(w)
			w.pips[used] = p
		end
		SizePip(p, m.pip)
		p.bezel:ClearAllPoints()
		p.bezel:SetPoint("LEFT", w, "LEFT", x, y)
		return p
	end

	local maxPips = tonumber(db.maxPips) or 10
	if total <= maxPips then
		for _, e in ipairs(entries) do
			local p = nextPip()
			SetPip(p, e.choice, e.self)
			p.label:Hide()
			x = x + m.pip + m.gap
		end
		if used > 0 then x = x - m.gap + 3 end
	else
		for _, choice in ipairs(ns.ORDER) do
			local n = counts[choice] or 0
			if choice ~= "wait" and (n > 0 or choice == "need" or choice == "greed" or choice == "pass") then
				local p = nextPip()
				SetPip(p, choice, false)
				SetFontSize(p.label, fontSize)
				p.label:SetText(n)
				p.label:Show()
				x = x + m.pip + 2 + p.label:GetStringWidth() + max(4, m.gap + 3)
			end
		end
	end
	for i = used + 1, #w.pips do HidePip(w.pips[i]) end

	local txt
	if r.done and db.showWinner and r.allPassed then
		txt = "|cff9e9e9eall passed|r"
	elseif r.done and db.showWinner and r.winner then
		txt = ColorName(r, r.winner)
	elseif db.showCount then
		txt = decided .. "/" .. total
	end
	if txt then
		SetFontSize(w.text, fontSize)
		w.text:SetText(txt)
		w.text:ClearAllPoints()
		w.text:SetPoint("LEFT", w, "LEFT", x, y)
		w.text:Show()
		x = x + w.text:GetStringWidth() + PAD
	else
		w.text:SetText("")
		w.text:Hide()
		x = x + PAD - 3
	end
	w:SetSize(floor(x + 0.5), h)
end

---------------------------------------------------------------------------
-- Finding the game's roll frames
---------------------------------------------------------------------------

local function IsFrame(f)
	return type(f) == "table" and type(f.IsVisible) == "function" and type(f.HookScript) == "function"
end

function UI:RollFrames()
	local list, seen = {}, {}
	local n = max(NUM_GROUP_LOOT_FRAMES or 4, 4)
	for i = 1, n do
		local f = _G["GroupLootFrame" .. i]
		if IsFrame(f) and not seen[f] then
			seen[f] = true
			list[#list + 1] = f
		end
	end
	local c = GroupLootContainer
	if type(c) == "table" and type(c.rollFrames) == "table" then
		for _, f in pairs(c.rollFrames) do
			if IsFrame(f) and not seen[f] then
				seen[f] = true
				list[#list + 1] = f
			end
		end
	end
	return list
end

-- For the debug log: every roll frame, its roll ID and whether it is on screen.
function UI:DescribeFrames()
	local t = {}
	for i, f in ipairs(self:RollFrames()) do
		local name = (f.GetName and f:GetName()) or ("frame" .. i)
		t[#t + 1] = Fmt(name) .. "(id=" .. Fmt(f.rollID) .. (f:IsVisible() and ",visible)" or ",hidden)")
	end
	if #t == 0 then return "no GroupLootFrame found" end
	return table.concat(t, " ")
end

function UI:HookFrames()
	for _, f in ipairs(self:RollFrames()) do
		if not hooked[f] then
			hooked[f] = true
			f:HookScript("OnShow", function(frame)
				ns.Safe(function()
					local id = frame.rollID
					if id ~= nil and not ns.IsSecret(id) then ns:EnsureRoll(id) end
					UI:Refresh()
				end)
			end)
			f:HookScript("OnHide", function() ns.Safe(UI.Refresh, UI) end)
		end
	end
end

function UI:FrameFor(rollID)
	local t = self.testFrame
	if t and t:IsVisible() and t.rollID == rollID then return t end
	for _, f in ipairs(self:RollFrames()) do
		local id = f.rollID
		if id ~= nil and not ns.IsSecret(id) and id == rollID and f:IsVisible() then return f end
	end
end

local function RectInUIParent(f)
	local l, r, b = f:GetLeft(), f:GetRight(), f:GetBottom()
	if not (l and r and b) or ns.IsSecret(l) or ns.IsSecret(r) or ns.IsSecret(b) then return end
	local s = f:GetEffectiveScale() / UIParent:GetEffectiveScale()
	return l * s, r * s, b * s
end

---------------------------------------------------------------------------
-- Tray (strips whose roll frame has closed)
---------------------------------------------------------------------------

function UI:TraySide()
	if DB().trayPos then return "LEFT" end
	return DB().pos == "right" and "RIGHT" or "LEFT"
end

function UI:PlaceTray()
	local t = self.tray
	if not t then return end
	t:ClearAllPoints()
	local saved = DB().trayPos
	if type(saved) == "table" and saved[1] and saved[2] then
		t:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", saved[1], saved[2])
		return
	end
	local a = self.anchorRect
	if a then
		if DB().pos == "right" then
			t:SetPoint("BOTTOMRIGHT", UIParent, "BOTTOMLEFT", a.left - 12, a.bottom)
		else
			t:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", a.right + 12, a.bottom)
		end
	else
		t:SetPoint("BOTTOMLEFT", UIParent, "BOTTOM", 170, 230)
	end
end

function UI:ResetTray()
	RollSignalsDB.trayPos = nil
	self:PlaceTray()
	self:Refresh()
end

---------------------------------------------------------------------------
-- Refresh / update
---------------------------------------------------------------------------

UI.ANCHORS = {
	left = { "RIGHT", "LEFT", -4, 0 },
	right = { "LEFT", "RIGHT", 4, 0 },
	top = { "BOTTOMRIGHT", "TOPRIGHT", -6, 2 },
	bottom = { "TOPRIGHT", "BOTTOMRIGHT", -6, -2 },
}

-- Logs each strip's placement when it changes (attached / tray / hidden and why).
local function SetState(w, id, state, f)
	if w.state == state then return end
	w.state = state
	if not ns.Logging() then return end
	if state == "tray" and not (ns.rolls[id] and ns.rolls[id].test) then
		Log("roll", id, "strip in tray; roll frames:", UI:DescribeFrames())
	elseif state == "attached" then
		Log("roll", id, "strip attached to", Fmt(f and f.GetName and f:GetName() or "test frame"))
	else
		Log("roll", id, "strip", state)
	end
end

function UI:Refresh(now)
	if not self.ready then return end
	now = now or GetTime()
	local db = DB()
	self:HookFrames()
	for id in pairs(widgets) do
		if not ns.rolls[id] then self:Release(id) end
	end
	local scale = tonumber(db.scale) or 1
	local m = Metrics()
	local detached = {}
	for id, r in pairs(ns.rolls) do
		local w = self:Acquire(id)
		local f = self:FrameFor(id)
		if f then r.hadFrame = true end
		-- The game opens its roll frame a moment after START_LOOT_ROLL; wait for it
		-- instead of flashing the strip in the tray first.
		local waiting = not f and not r.hadFrame and not r.test and not r.done
			and (now - (r.startTime or 0)) < 0.6
		w.detached = not f
		if not db.enabled then
			w:Hide()
			SetState(w, id, "hidden (lights switched off)")
		elseif waiting then
			w:Hide()
			SetState(w, id, "waiting for the roll frame")
		elseif not f and not db.showTray then
			w:Hide()
			SetState(w, id, "hidden (tray switched off)")
		else
			w:SetScale(scale)
			Layout(w, r, w.detached)
			w:ClearAllPoints()
			if f then
				local a = self.ANCHORS[db.pos] or self.ANCHORS.left
				w:SetFrameStrata(f:GetFrameStrata())
				w:SetFrameLevel(f:GetFrameLevel() + 10)
				w:SetPoint(a[1], f, a[2], a[3] + (tonumber(db.nudgeX) or 0), a[4] + (tonumber(db.nudgeY) or 0))
				w.bar:Hide()
				SetState(w, id, "attached", f)
			else
				w:SetFrameStrata("HIGH")
				detached[#detached + 1] = w
				SetState(w, id, "tray")
			end
			self:UpdateTimer(w, r, now)
			w:Show()
		end
	end
	table.sort(detached, function(a, b)
		local ra, rb = ns.rolls[a.rollID], ns.rolls[b.rollID]
		return (ra and ra.seq or 0) < (rb and rb.seq or 0)
	end)
	local side = self:TraySide()
	for i, w in ipairs(detached) do
		w:SetPoint("BOTTOM" .. side, self.tray, "BOTTOM" .. side, 0, (i - 1) * (m.hTray + 3))
	end
end

function UI:UpdateTimer(w, r, now)
	if r.done then
		w.bar:Hide()
		w:SetAlpha(max(0, min(1, r.doneAt + ns:Linger() - now)))
		return
	end
	w:SetAlpha(1)
	if w.detached and DB().showTimer and r.duration and r.duration > 0 then
		local frac = max(0, min(1, (r.endTime - now) / r.duration))
		w.bar:SetWidth(max(1, (w:GetWidth() - 2) * frac))
		w.bar:Show()
	else
		w.bar:Hide()
	end
end

-- Called by the ticker: follow the roll frames, move strips that lost their frame.
function UI:Update(now)
	local minL, maxR, minB
	local function take(f)
		local l, r, b = RectInUIParent(f)
		if l then
			minL = minL and min(minL, l) or l
			maxR = maxR and max(maxR, r) or r
			minB = minB and min(minB, b) or b
		end
	end
	for _, f in ipairs(self:RollFrames()) do
		if f:IsVisible() then take(f) end
	end
	if self.testFrame and self.testFrame:IsVisible() then take(self.testFrame) end
	if minL then
		local a = self.anchorRect
		if not a or abs(a.left - minL) > 1 or abs(a.right - maxR) > 1 or abs(a.bottom - minB) > 1 then
			self.anchorRect = { left = minL, right = maxR, bottom = minB }
			if not DB().trayPos then self:PlaceTray() end
		end
	end
	self:Refresh(now)
end

---------------------------------------------------------------------------
-- Test mode
---------------------------------------------------------------------------

function UI:GetTestFrame()
	if self.testFrame then return self.testFrame end
	local f = CreateFrame("Frame", nil, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	f:SetSize(250, 56)
	f:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 260)
	f:SetFrameStrata("MEDIUM")
	if f.SetBackdrop then
		f:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
		f:SetBackdropColor(0.08, 0.08, 0.1, 0.9)
		f:SetBackdropBorderColor(0.5, 0.42, 0.2, 1)
	end
	f.icon = f:CreateTexture(nil, "ARTWORK")
	f.icon:SetSize(36, 36)
	f.icon:SetPoint("LEFT", 10, 0)
	f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	f.title:SetPoint("TOPLEFT", f.icon, "TOPRIGHT", 8, -2)
	f.title:SetText("RollSignals preview")
	f.sub = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	f.sub:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, -4)
	f.sub:SetText("Stands in for the Need / Greed / Pass window")
	f:Hide()
	self.testFrame = f
	return f
end

local TEST_ICON = "Interface\\Icons\\INV_Sword_04"
local TEST_NAMES = { "Brakka", "Lysa", "Torvin", "Mirelle", "Dunric", "Saela", "Hroth", "Vynn", "Kessa",
	"Oswin", "Tamsin", "Grell", "Ilyra", "Bodo", "Fenna", "Quill", "Rask", "Yrsa", "Corwin" }
local TEST_CLASSES = { "WARRIOR", "PRIEST", "ROGUE", "MAGE", "HUNTER", "DRUID", "PALADIN", "WARLOCK", "SHAMAN" }

function UI:Test(raid)
	if not C_Timer then return end
	if not DB().enabled then
		print("|cff66ccffRollSignals|r the lights are switched off (settings, General tab).")
	end
	ns:UpdateRoster()
	local me = ns.me or "You"
	ns.testSeq = (ns.testSeq or 0) - 1
	local id = ns.testSeq
	local r = ns:NewRoll(id)
	r.test = true
	r.icon = TEST_ICON
	r.name = "RollSignals test item"
	r.key = "rollsignals test item " .. id
	r.duration = raid and 14 or 12
	r.endTime = r.startTime + r.duration
	r.eligible = { [me] = true }
	local count = raid and #TEST_NAMES or 4 -- plus you: 20 or 5
	for i = 1, count do
		local n = TEST_NAMES[i]
		r.eligible[n] = true
		r.classes[n] = TEST_CLASSES[(i - 1) % #TEST_CLASSES + 1]
	end
	ns.rolls[id] = r
	Log("preview roll", id, raid and "(raid)" or "(5 players)")

	local function at(sec, fn)
		C_Timer.After(sec, function()
			if ns.rolls[id] then ns.Safe(fn) end
		end)
	end

	if raid then
		local winner
		for i = 1, count do
			local roll = math.random(100)
			local choice = roll <= 20 and "need" or roll <= 75 and "greed" or "pass"
			if choice == "need" and not winner then winner = TEST_NAMES[i] end
			at(0.4 + math.random() * 7, function() ns:Record(r, TEST_NAMES[i], choice, "test") end)
		end
		at(4, function() ns:Record(r, me, "greed", "test") end)
		at(9, function() ns:Finish(r, winner or me, nil, "preview") end)
	else
		local f = self:GetTestFrame()
		f.icon:SetTexture(TEST_ICON)
		f.rollID = id
		f:Show()
		at(1.0, function() ns:Record(r, "Brakka", "need", "test") end)
		at(2.0, function() ns:Record(r, "Lysa", "greed", "test") end)
		at(3.0, function() ns:Record(r, "Torvin", "pass", "test") end)
		at(4.5, function()
			ns:Record(r, me, "greed", "test")
			if f.rollID == id then f:Hide() end
		end)
		at(6.5, function() ns:Record(r, "Mirelle", "need", "test") end)
		at(8.5, function() ns:Finish(r, "Brakka", nil, "preview") end)
	end
	ns:Changed()
end

---------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------

function UI:Init()
	if self.ready then return end
	local t = CreateFrame("Frame", "RollSignalsTray", UIParent)
	t:SetSize(120, 20)
	t:SetMovable(true)
	t:SetClampedToScreen(true)
	self.tray = t
	self.ready = true
	self:PlaceTray()
	if type(GroupLootFrame_OpenNewFrame) == "function" then
		hooksecurefunc("GroupLootFrame_OpenNewFrame", function(id)
			ns.Safe(function()
				if id ~= nil and not ns.IsSecret(id) then ns:EnsureRoll(id) end
				UI:Refresh()
			end)
		end)
	end
	if type(GroupLootContainer_Update) == "function" then
		hooksecurefunc("GroupLootContainer_Update", function() ns.Safe(UI.Refresh, UI) end)
	end
	self:HookFrames()
end
