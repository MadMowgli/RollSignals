-- RollSignals: Options.lua
-- Settings panel (Esc > Options > AddOns > RollSignals) with three tabs:
--   General     what is shown and where
--   Appearance  size, spacing, text, background and colours
--   Debug       record a debug log, view / copy / clear it
-- plus the log window and the /rsig slash commands.

local ADDON, ns = ...
local O = {}
ns.Options = O

local floor, max, min = math.floor, math.max, math.min
local controls = {}
O.controls = controls

local function DB() return RollSignalsDB end

local function Changed()
	if ns.UI and ns.UI.ready then ns.UI:Refresh() end
end

local function Print(msg)
	print("|cff66ccffRollSignals|r " .. msg)
end

---------------------------------------------------------------------------
-- Small widget helpers (no dependency on templates that changed between clients)
---------------------------------------------------------------------------

local function TryCreate(kind, parent, template)
	if template then
		local ok, f = pcall(CreateFrame, kind, nil, parent, template)
		if ok and f then return f, true end
	end
	return CreateFrame(kind, nil, parent), false
end

local function Text(parent, text, font, x, y, width)
	local fs = parent:CreateFontString(nil, "ARTWORK", font or "GameFontHighlight")
	fs:SetPoint("TOPLEFT", x, y)
	fs:SetJustifyH("LEFT")
	if width then
		fs:SetWidth(width)
		if fs.SetWordWrap then fs:SetWordWrap(true) end
	end
	fs:SetText(text)
	return fs
end

local function Button(parent, x, y, width, text, onClick)
	local b, templated = TryCreate("Button", parent, "UIPanelButtonTemplate")
	if not templated then
		b:SetNormalFontObject("GameFontNormal")
		b:SetHighlightFontObject("GameFontHighlight")
		local bg = b:CreateTexture(nil, "BACKGROUND")
		bg:SetAllPoints()
		bg:SetColorTexture(0.2, 0.2, 0.2, 0.9)
	end
	b:SetSize(width, 22)
	b:SetPoint("TOPLEFT", x, y)
	b:SetText(text)
	b:SetScript("OnClick", function(self) ns.Safe(onClick, self) end)
	return b
end

local function CheckBox(parent, x, y, text, key, tip)
	local cb, templated = TryCreate("CheckButton", parent, "UICheckButtonTemplate")
	if not templated then
		cb:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
		cb:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
		cb:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
		cb:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
	end
	cb:SetSize(26, 26)
	cb:SetPoint("TOPLEFT", x, y)
	if type(cb.text) == "table" and cb.text.SetText then cb.text:SetText("") end
	if type(cb.Text) == "table" and cb.Text.SetText then cb.Text:SetText("") end
	local label = cb:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	label:SetPoint("LEFT", cb, "RIGHT", 2, 1)
	label:SetText(text)
	cb.label = label
	cb:SetScript("OnClick", function(self)
		ns.Safe(function()
			local v = self:GetChecked() and true or false
			DB()[key] = v
			ns.Log("setting", key, "=", tostring(v))
			if cb.onChange then cb.onChange(v) end
			Changed()
		end)
	end)
	if tip then
		cb:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:AddLine(text, 1, 1, 1)
			GameTooltip:AddLine(tip, nil, nil, nil, true)
			GameTooltip:Show()
		end)
		cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
	end
	cb.key = key
	cb.Refresh = function() cb:SetChecked(DB()[key] and true or false) end
	controls[#controls + 1] = cb
	return cb
end

local function Round(v, step)
	v = floor(v / step + 0.5) * step
	return tonumber(string.format("%.2f", v))
end

local function Slider(parent, x, y, text, key, minV, maxV, step, fmt)
	local holder = CreateFrame("Frame", nil, parent)
	holder:SetSize(230, 42)
	holder:SetPoint("TOPLEFT", x, y)
	local label = holder:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	label:SetPoint("TOPLEFT", 2, 0)
	label:SetJustifyH("LEFT")

	local s = CreateFrame("Slider", nil, holder, BackdropTemplateMixin and "BackdropTemplate" or nil)
	s:SetOrientation("HORIZONTAL")
	s:SetSize(210, 16)
	s:SetPoint("TOPLEFT", 0, -16)
	if s.SetBackdrop then
		s:SetBackdrop({
			bgFile = "Interface\\Buttons\\UI-SliderBar-Background",
			edgeFile = "Interface\\Buttons\\UI-SliderBar-Border",
			tile = true, tileSize = 8, edgeSize = 8,
			insets = { left = 3, right = 3, top = 6, bottom = 6 },
		})
	end
	s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
	s:SetMinMaxValues(minV, maxV)
	s:SetValueStep(step)
	if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
	s:EnableMouseWheel(true)

	local function show(v) label:SetText(text .. ":  |cffffffff" .. fmt(v) .. "|r") end
	s:SetScript("OnValueChanged", function(self, v)
		v = Round(v, step)
		show(v)
		if holder.refreshing then return end
		if DB()[key] == v then return end
		DB()[key] = v
		Changed()
	end)
	s:SetScript("OnMouseUp", function()
		ns.Log("setting", key, "=", DB()[key])
	end)
	s:SetScript("OnMouseWheel", function(self, delta)
		local v = max(minV, min(maxV, Round((self:GetValue() or minV) + delta * step, step)))
		self:SetValue(v)
	end)
	holder.slider = s
	holder.key = key
	holder.Refresh = function()
		holder.refreshing = true
		local v = tonumber(DB()[key]) or minV
		s:SetValue(v)
		show(v)
		holder.refreshing = false
	end
	controls[#controls + 1] = holder
	return holder
end

function O.PickColor(r, g, b, apply)
	local CPF = ColorPickerFrame
	if not CPF then return end
	local function current()
		if CPF.GetColorRGB then return CPF:GetColorRGB() end
		if CPF.Content and CPF.Content.ColorPicker then return CPF.Content.ColorPicker:GetColorRGB() end
	end
	if CPF.SetupColorPickerAndShow then
		CPF:SetupColorPickerAndShow({
			r = r, g = g, b = b, hasOpacity = false,
			swatchFunc = function() local nr, ng, nb = current(); if nr then apply(nr, ng, nb) end end,
			cancelFunc = function() apply(r, g, b) end,
		})
	else
		CPF.hasOpacity = false
		CPF.previousValues = { r, g, b }
		CPF.func = function() local nr, ng, nb = current(); if nr then apply(nr, ng, nb) end end
		CPF.cancelFunc = function() apply(r, g, b) end
		CPF:SetColorRGB(r, g, b)
		CPF:Hide()
		CPF:Show()
	end
end

local function Swatch(parent, x, y, text, colorKey)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(18, 18)
	b:SetPoint("TOPLEFT", x, y)
	local border = b:CreateTexture(nil, "BACKGROUND")
	border:SetAllPoints()
	border:SetColorTexture(0.65, 0.65, 0.65, 1)
	local fill = b:CreateTexture(nil, "ARTWORK")
	fill:SetPoint("TOPLEFT", 1, -1)
	fill:SetPoint("BOTTOMRIGHT", -1, 1)
	local label = b:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	label:SetPoint("LEFT", b, "RIGHT", 6, 0)
	label:SetText(text)
	b.Refresh = function()
		local c = DB().colors[colorKey]
		fill:SetColorTexture(c[1], c[2], c[3], 1)
	end
	b:SetScript("OnClick", function()
		local c = DB().colors[colorKey]
		O.PickColor(c[1], c[2], c[3], function(nr, ng, nb)
			c[1], c[2], c[3] = nr, ng, nb
			b.Refresh()
			Changed()
		end)
	end)
	controls[#controls + 1] = b
	return b
end

function O:RefreshControls()
	for _, c in ipairs(controls) do
		if c.Refresh then ns.Safe(c.Refresh) end
	end
	if self.posButtons then
		for key, b in pairs(self.posButtons) do
			if DB().pos == key then b:LockHighlight() else b:UnlockHighlight() end
		end
	end
	self:UpdateLogStatus()
end

---------------------------------------------------------------------------
-- Pages
---------------------------------------------------------------------------

local function PreviewButtons(page, y)
	Button(page, 16, y, 150, "Preview 5 players", function() ns.UI:Test(false) end)
	Button(page, 172, y, 130, "Preview raid", function() ns.UI:Test(true) end)
end

local function BuildGeneral(page)
	local y = -8
	CheckBox(page, 12, y, "Show the lights", "enabled", "Switch the whole display on or off.")
	CheckBox(page, 12, y - 30, "Keep the lights after you choose", "showTray",
		"The game closes its roll window when you click Need, Greed or Pass. With this on, the lights move to a small tray with the item icon until the roll ends.")
	CheckBox(page, 12, y - 60, "Timer line in the tray", "showTimer",
		"A thin line under strips in the tray that shrinks as the roll time runs out.")
	CheckBox(page, 12, y - 90, "Show the count (4/5)", "showCount",
		"How many players have chosen, out of everyone who can roll.")
	CheckBox(page, 12, y - 120, "Show the winner when the roll ends", "showWinner")
	CheckBox(page, 12, y - 150, "Names on mouse-over", "tooltip",
		"Hover the lights to see who chose what.")

	Text(page, "Position on the roll window", "GameFontNormalSmall", 330, y - 2)
	O.posButtons = {}
	local names = { { "left", "Left" }, { "top", "Top" }, { "right", "Right" }, { "bottom", "Bottom" } }
	for i, p in ipairs(names) do
		local b = Button(page, 330 + (i - 1) * 64, y - 18, 62, p[2], function()
			DB().pos = p[1]
			ns.Log("setting pos =", p[1])
			ns.UI:PlaceTray()
			Changed()
			O:RefreshControls()
		end)
		O.posButtons[p[1]] = b
	end
	local signed = function(v) return (v > 0 and "+" or "") .. v .. " px" end
	Slider(page, 330, y - 52, "Nudge sideways", "nudgeX", -60, 60, 1, signed)
	Slider(page, 330, y - 98, "Nudge up / down", "nudgeY", -60, 60, 1, signed)
	Slider(page, 330, y - 144, "Keep the result for", "linger", 0, 15, 1,
		function(v) return v == 0 and "hide at once" or (v .. " s") end)
	Slider(page, 330, y - 190, "One light per player up to", "maxPips", 5, 40, 1,
		function(v) return v .. " players" end)
	Text(page, "Bigger groups show counts instead: red 3, green 12, X 5.", "GameFontDisableSmall", 330, y - 234, 260)

	PreviewButtons(page, y - 270)
	Button(page, 308, y - 270, 150, "Reset tray position", function()
		ns.UI:ResetTray()
		Print("tray position reset.")
	end)
	Button(page, 464, y - 270, 140, "Reset this tab", function()
		ns:ResetKeys(ns.GENERAL_KEYS)
		ns.UI:PlaceTray()
		Changed()
		O:RefreshControls()
	end)
	Text(page, "Shift-drag a strip in the tray to move the tray.", "GameFontDisableSmall", 16, y - 300)
end

local function BuildAppearance(page)
	local y = -8
	Slider(page, 16, y, "Scale", "scale", 0.5, 2.5, 0.05, function(v) return string.format("%.2f", v) end)
	Slider(page, 16, y - 46, "Light size", "pipSize", 8, 24, 1, function(v) return v .. " px" end)
	Slider(page, 16, y - 92, "Space between lights", "spacing", 0, 10, 1, function(v) return v .. " px" end)
	Slider(page, 16, y - 138, "Count text size", "fontSize", 8, 18, 1, function(v) return v .. " pt" end)
	Slider(page, 16, y - 184, "Background opacity", "bgAlpha", 0, 1, 0.05,
		function(v) return floor(v * 100 + 0.5) .. " %" end)
	CheckBox(page, 12, y - 232, "Border around the strip", "border")
	CheckBox(page, 12, y - 262, "Gold ring on your own light", "selfRing")

	Text(page, "Colours (click to change)", "GameFontNormalSmall", 330, y - 2)
	local list = {
		{ "need", "Need" }, { "greed", "Greed" }, { "pass", "Pass (the X)" },
		{ "wait", "Still deciding (unlit)" }, { "de", "Disenchant" }, { "tmog", "Transmog" },
	}
	for i, c in ipairs(list) do
		Swatch(page, 332, y - 20 - (i - 1) * 26, c[2], c[1])
	end
	local function preset(name)
		DB().colors = ns.Copy(ns.COLOR_PRESETS[name])
		ns.Log("setting colours =", name)
		Changed()
		O:RefreshControls()
	end
	Button(page, 330, y - 184, 130, "Default colours", function() preset("default") end)
	Button(page, 466, y - 184, 150, "Colour-blind friendly", function() preset("colorblind") end)
	Text(page, "Colour-blind friendly: orange Need, blue Greed.", "GameFontDisableSmall", 330, y - 212, 280)

	PreviewButtons(page, y - 300)
	Button(page, 308, y - 300, 150, "Reset this tab", function()
		ns:ResetKeys(ns.APPEARANCE_KEYS)
		Changed()
		O:RefreshControls()
	end)
end

local function BuildDebug(page)
	local y = -8
	local rec = CheckBox(page, 12, y, "Record debug log", "logEnabled")
	rec.onChange = function(on)
		if on then
			ns.Log("=== debug log switched on")
			ns:LogEnvironment("log switched on")
		end
		O:UpdateLogStatus()
	end
	Text(page, "Writes down what RollSignals sees during loot rolls: each roll start, every loot chat line and "
		.. "whether it was understood, the loot history data, where the lights were placed, and any error with "
		.. "its stack trace. It also notes the game client version and the exact loot messages your client uses.",
		"GameFontHighlightSmall", 44, y - 30, 560)
	Text(page, "The log is saved with your settings when you log out or type /reload, in "
		.. "WTF\\Account\\<account>\\SavedVariables\\RollSignals.lua. It keeps the last "
		.. ns.LOG_MAX .. " lines. Leave it off when you don't need it.",
		"GameFontHighlightSmall", 44, y - 78, 560)
	local chat = CheckBox(page, 12, y - 116, "Also print debug lines in chat", "debugChat")
	chat.onChange = function() O:UpdateLogStatus() end

	O.logStatus = Text(page, "", "GameFontNormal", 16, y - 152, 560)
	Button(page, 16, y - 176, 120, "Show log", function() O:ShowLog() end)
	Button(page, 142, y - 176, 120, "Clear log", function()
		DB().log = {}
		O:UpdateLogStatus()
		if O.logFrame and O.logFrame:IsShown() then O:ShowLog() end
		Print("debug log cleared.")
	end)
	Button(page, 268, y - 176, 200, "Write environment info now", function()
		if not ns.Logging() then
			Print("tick \"Record debug log\" first.")
			return
		end
		ns:LogEnvironment("button")
		O:UpdateLogStatus()
	end)
	Text(page, "To report a problem: tick Record debug log, play until it happens, then Show log, "
		.. "Select all, Ctrl+C, and paste the text (or send the SavedVariables file after a /reload).",
		"GameFontDisableSmall", 16, y - 212, 580)
end

function O:UpdateLogStatus()
	if not self.logStatus then return end
	local n = type(DB().log) == "table" and #DB().log or 0
	local state = DB().logEnabled and "|cff40ff40recording|r" or "|cff9e9e9enot recording|r"
	self.logStatus:SetText(string.format("Log: %d lines, %s", n, state))
end

---------------------------------------------------------------------------
-- Panel and tabs
---------------------------------------------------------------------------

function O:ShowTab(i)
	self.tab = i
	for j, page in ipairs(self.pages) do
		if j == i then page:Show() else page:Hide() end
		if j == i then self.tabs[j]:LockHighlight() else self.tabs[j]:UnlockHighlight() end
	end
	self:RefreshControls()
end

function O:BuildPanel()
	local panel = CreateFrame("Frame", "RollSignalsOptionsPanel")
	panel.name = "RollSignals"
	panel:SetSize(640, 560)
	self.panel = panel

	local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	title:SetPoint("TOPLEFT", 16, -16)
	title:SetText("RollSignals")
	local sub = panel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	sub:SetPoint("LEFT", title, "RIGHT", 8, -1)
	sub:SetText("v" .. tostring(ns.version or "?") .. "  -  red Need, green Greed, X Pass, dark still deciding")

	self.tabs, self.pages = {}, {}
	local names = { "General", "Appearance", "Debug" }
	local builders = { BuildGeneral, BuildAppearance, BuildDebug }
	for i, name in ipairs(names) do
		self.tabs[i] = Button(panel, 16 + (i - 1) * 116, -44, 112, name, function() O:ShowTab(i) end)
		local page = CreateFrame("Frame", nil, panel)
		page:SetPoint("TOPLEFT", 0, -76)
		page:SetPoint("BOTTOMRIGHT", 0, 0)
		page:Hide()
		self.pages[i] = page
		builders[i](page)
	end
	local line = panel:CreateTexture(nil, "ARTWORK")
	line:SetColorTexture(1, 1, 1, 0.15)
	line:SetPoint("TOPLEFT", 16, -70)
	line:SetPoint("TOPRIGHT", -16, -70)
	line:SetHeight(1)

	panel:SetScript("OnShow", function() ns.Safe(O.ShowTab, O, O.tab or 1) end)
	-- Hooks the game's Settings window calls on canvas panels (its "Defaults" button, etc.).
	panel.OnCommit = function() end
	panel.OnRefresh = function() ns.Safe(O.RefreshControls, O) end
	panel.OnDefault = function()
		ns.Safe(function()
			ns:ResetKeys(ns.GENERAL_KEYS)
			ns:ResetKeys(ns.APPEARANCE_KEYS)
			ns.UI:PlaceTray()
			Changed()
			O:RefreshControls()
		end)
	end

	if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
		local category = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
		Settings.RegisterAddOnCategory(category)
		self.category = category
	elseif InterfaceOptions_AddCategory then
		InterfaceOptions_AddCategory(panel)
	end
end

function O:Open(tab)
	if tab then self.tab = tab end
	if InCombatLockdown and InCombatLockdown() then
		Print("the settings open after combat.")
		return
	end
	local ok
	if self.category and Settings and Settings.OpenToCategory then
		local id = self.category.GetID and self.category:GetID() or self.category.ID
		ok = pcall(Settings.OpenToCategory, id)
	elseif InterfaceOptionsFrame_OpenToCategory then
		ok = pcall(InterfaceOptionsFrame_OpenToCategory, self.panel)
		pcall(InterfaceOptionsFrame_OpenToCategory, self.panel)
	end
	if not ok then Print("open Esc > Options > AddOns > RollSignals.") end
	if self.panel:IsShown() then self:ShowTab(self.tab or 1) end
end

---------------------------------------------------------------------------
-- Log window (copyable)
---------------------------------------------------------------------------

local function LogText()
	local log = DB().log
	if type(log) ~= "table" or #log == 0 then return "(the log is empty)" end
	-- "||" shows a literal "|" so colour codes and links appear as raw text.
	return (table.concat(log, "\n"):gsub("|", "||"))
end

function O:CreateLogFrame()
	local f = CreateFrame("Frame", "RollSignalsLogFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	f:SetSize(760, 480)
	f:SetPoint("CENTER")
	f:SetFrameStrata("DIALOG")
	f:SetMovable(true)
	f:EnableMouse(true)
	f:SetClampedToScreen(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", f.StopMovingOrSizing)
	if f.SetBackdrop then
		f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
		f:SetBackdropColor(0.05, 0.05, 0.07, 0.96)
		f:SetBackdropBorderColor(0.45, 0.45, 0.45, 1)
	end
	local title = f:CreateFontString(nil, "ARTWORK", "GameFontNormal")
	title:SetPoint("TOPLEFT", 12, -10)
	title:SetText("RollSignals debug log")
	f.count = f:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
	f.count:SetPoint("LEFT", title, "RIGHT", 10, 0)

	local close, templated = TryCreate("Button", f, "UIPanelCloseButton")
	if not templated then
		close:SetNormalFontObject("GameFontNormal")
		close:SetText("X")
	end
	close:SetSize(26, 26)
	close:SetPoint("TOPRIGHT", -2, -2)
	close:SetScript("OnClick", function() f:Hide() end)

	local scroll = CreateFrame("ScrollFrame", nil, f)
	scroll:SetPoint("TOPLEFT", 12, -34)
	scroll:SetPoint("BOTTOMRIGHT", -14, 42)
	local bg = scroll:CreateTexture(nil, "BACKGROUND")
	bg:SetAllPoints()
	bg:SetColorTexture(0, 0, 0, 0.5)

	local edit = CreateFrame("EditBox", nil, scroll)
	edit:SetMultiLine(true)
	edit:SetAutoFocus(false)
	edit:SetFontObject(ChatFontNormal or "GameFontHighlightSmall")
	edit:SetWidth(720)
	edit:SetTextInsets(4, 4, 4, 4)
	edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	-- Read-only: undo any typing, keep selection and copy working.
	edit:SetScript("OnTextChanged", function(self, userInput)
		if userInput then self:SetText(f.shown or "") end
	end)
	edit:SetScript("OnCursorChanged", function(_, _, cy, _, ch)
		local top, height = scroll:GetVerticalScroll(), scroll:GetHeight()
		cy = -(cy or 0)
		ch = ch or 0
		if cy < top then
			scroll:SetVerticalScroll(cy)
		elseif cy + ch > top + height then
			scroll:SetVerticalScroll(cy + ch - height)
		end
	end)
	scroll:SetScrollChild(edit)
	scroll:EnableMouseWheel(true)
	scroll:SetScript("OnMouseWheel", function(self, delta)
		local range = self:GetVerticalScrollRange() or 0
		self:SetVerticalScroll(max(0, min(range, self:GetVerticalScroll() - delta * 60)))
	end)
	f.edit, f.scroll = edit, scroll

	Button(f, 12, -444, 110, "Select all", function()
		edit:SetFocus()
		edit:HighlightText()
	end)
	Button(f, 128, -444, 110, "Refresh", function() O:ShowLog() end)
	Button(f, 244, -444, 110, "Clear", function()
		DB().log = {}
		O:ShowLog()
		O:UpdateLogStatus()
	end)
	local hint = f:CreateFontString(nil, "ARTWORK", "GameFontDisableSmall")
	hint:SetPoint("LEFT", f, "BOTTOMLEFT", 366, 21)
	hint:SetText("Select all, then Ctrl+C to copy.")

	if UISpecialFrames then table.insert(UISpecialFrames, "RollSignalsLogFrame") end
	f:Hide()
	self.logFrame = f
	return f
end

function O:ShowLog()
	local f = self.logFrame or self:CreateLogFrame()
	f.shown = LogText()
	f.edit:SetText(f.shown)
	local n = type(DB().log) == "table" and #DB().log or 0
	f.count:SetText(n .. " lines" .. (DB().logEnabled and "" or "  (recording is off)"))
	f:Show()
	ns.logDirty = false
	if C_Timer then
		C_Timer.After(0, function()
			local range = f.scroll:GetVerticalScrollRange() or 0
			f.scroll:SetVerticalScroll(range)
		end)
	end
end

---------------------------------------------------------------------------
-- Setup and slash commands
---------------------------------------------------------------------------

function O:Init()
	if self.ready then return end
	self.ready = true
	self:BuildPanel()
end

SLASH_ROLLSIGNALS1 = "/rollsignals"
SLASH_ROLLSIGNALS2 = "/rsig"
SlashCmdList.ROLLSIGNALS = function(msg)
	ns.Safe(function()
		msg = msg or ""
		local cmd, arg = msg:match("^%s*(%S*)%s*(.-)%s*$")
		cmd = (cmd or ""):lower()
		arg = (arg or ""):lower()
		local db = DB()
		if cmd == "" or cmd == "config" or cmd == "options" then
			O:Open()
		elseif cmd == "test" then
			ns.UI:Test(arg == "raid")
		elseif cmd == "log" then
			O:ShowLog()
		elseif cmd == "debug" then
			db.logEnabled = not db.logEnabled
			if db.logEnabled then
				ns.Log("=== debug log switched on (slash command)")
				ns:LogEnvironment("log switched on")
			end
			O:RefreshControls()
			Print("debug log " .. (db.logEnabled and "recording" or "off") .. ". /rsig log shows it.")
		elseif cmd == "pos" and ns.UI.ANCHORS[arg] then
			db.pos = arg
			ns.UI:PlaceTray()
			Changed()
			O:RefreshControls()
			Print("lights now sit " .. (arg == "top" and "above" or arg == "bottom" and "below" or "to the " .. arg .. " of") .. " the roll window.")
		elseif cmd == "scale" and tonumber(arg) and tonumber(arg) >= 0.5 and tonumber(arg) <= 2.5 then
			db.scale = tonumber(arg)
			Changed()
			O:RefreshControls()
			Print("scale " .. db.scale)
		elseif cmd == "reset" then
			ns:ResetKeys(ns.GENERAL_KEYS)
			ns:ResetKeys(ns.APPEARANCE_KEYS)
			db.trayPos = nil
			ns.UI:PlaceTray()
			Changed()
			O:RefreshControls()
			Print("all settings except the debug log reset.")
		else
			Print("commands:")
			print("  /rsig - open the settings")
			print("  /rsig test - preview a 5-player roll  (/rsig test raid for 20)")
			print("  /rsig log - show the debug log    /rsig debug - start or stop recording it")
			print("  /rsig pos left|top|right|bottom    /rsig scale 0.5-2.5    /rsig reset")
		end
	end)
end
