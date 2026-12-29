------------------------------------------------
--                  CT_Core                   --
--                                            --
-- Core addon for doing basic and popular     --
-- things in an intuitive way.                --
-- Please do not modify or otherwise          --
-- redistribute this without the consent of   --
-- the CTMod Team. Thank you.                 --
------------------------------------------------

--------------------------------------------
-- Initialization

local module = { };
local _G = getfenv(0);

local MODULE_NAME = "CT_Core";
local MODULE_VERSION = strmatch(C_AddOns.GetAddOnMetadata(MODULE_NAME, "version"), "^([%d.]+)");

module.name = MODULE_NAME;
module.version = MODULE_VERSION;

_G[MODULE_NAME] = module;
CT_Library:registerModule(module);

--------------------------------------------
-- Helper variable for bag automation

local bagAutomationEvents = {
	{shortlabel = "AH", label = "Auction House", openAll = "auctionOpenBags", backpack = "auctionOpenBackpack", nobags = "auctionOpenNoBags", close = "auctionCloseBags", show = true},
	{shortlabel = "Bank", label = "Player Bank", openAll = "bankOpenBags", backpack = "bankOpenBackpack", nobags = "bankOpenNoBags", bank = "bankOpenBankBags", close = "bankCloseBags", show = true},
	{shortlabel = "G-Bank", label = "Guild Bank", openAll = "gbankOpenBags", backpack = "gbankOpenBackpack", nobags = "gbankOpenNoBags", close = "gbankCloseBags", show = GuildBankFrame_LoadUI},
	{shortlabel = "Merchant", label = "Merchant Frame", openAll =  "merchantOpenBags", backpack = "merchantOpenBackpack", nobags = "merchantOpenNoBags", close = "merchantCloseBags", show = true},
	{shortlabel = "Trading", label = "Player Trading Frame", openAll = "tradeOpenBags", backpack = "tradeOpenBackpack", nobags = "tradeOpenNoBags", close = "tradeCloseBags", show = true},
	{shortlabel = "Void-Stg", label = "Void Storage", openAll = "voidOpenBags", backpack = "voidOpenBackpack", nobags = "voidOpenNoBags", close = "voidCloseBags", show = VoidStorageFrame_LoadUI},
};

--------------------------------------------
-- Minimap Handler

local sqrt, abs = sqrt, abs;
local function minimapMover(self)
	self:ClearAllPoints();
	
	local uiScale = UIParent:GetScale();
	local cX, cY = GetCursorPosition();
	local mX, mY = Minimap:GetCenter();
	if (uiScale == 0) then
		cX = 0; cY = 0;
	else
		cX = cX/uiScale; cY = cY/uiScale;
	end
	
	local width, height = (cX-mX), (cY-mY);
	local dist = sqrt(width^2 + height^2);
	if ( dist < 85 ) then
		local a;
		if (width == 0) then a = atan(0); else a = atan(height/width); end
		if ( width < 0 ) then a = a + 180; end
		self:SetClampedToScreen(false);
		self:SetPoint("CENTER", Minimap, "CENTER", 80*cos(a), 80*sin(a));
	else
		self:SetClampedToScreen(true);
		self:SetPoint("CENTER", nil, "BOTTOMLEFT", cX, cY);
	end
end

local minimapFrame;

local function minimapResetPosition()
	minimapFrame:ClearAllPoints();
	minimapFrame:SetPoint("CENTER", UIParent, "CENTER", 0, 0);
	minimapFrame:SetUserPlaced(true);
end

local minimapdropdown;
local function minimapFrameSkeleton()
	return "button#n:CT_MinimapButton#s:32:32#mid:bl:Minimap:15:15#st:LOW", {
		"texture#all#Interface\\Addons\\CT_Library\\Images\\minimapIcon",  
		
		["onclick"] = function(self, button)
			if (button == "LeftButton") then
				module:showControlPanel("toggle");
			end
			if (button == "RightButton") then
				if (not minimapdropdown) then
					minimapdropdown = CreateFrame("Frame", "CT_MinimapDropdown", CT_MinimapButton, "UIDropDownMenuTemplate");
					if UIDropDownMenu_Initialize then
						UIDropDownMenu_Initialize(
							minimapdropdown,
							function()
								if (UIDROPDOWNMENU_MENU_LEVEL == 1) then
									for i, mod in module:iterateModules() do
										if (i>2) then
											local info = {}; info.text = mod.name; info.notCheckable = 1;
											if (mod.externalDropDown_Initialize) then info.hasArrow = 1; info.value = mod.name; else info.func = mod.customOpenFunction or function() mod:showModuleOptions(); end; end
											UIDropDownMenu_AddButton(info);
										end
									end
								elseif (_G[UIDROPDOWNMENU_MENU_VALUE] and _G[UIDROPDOWNMENU_MENU_VALUE].externalDropDown_Initialize) then
									_G[UIDROPDOWNMENU_MENU_VALUE]:externalDropDown_Initialize(UIDROPDOWNMENU_MENU_LEVEL)
								end
							end,
							"MENU"
						);
					end
				end
				if ToggleDropDownMenu then ToggleDropDownMenu(1, nil, CT_MinimapDropdown, self, -100, 0); end
			end
		end,
		
		["ondragstart"] = function(self)
			self:StartMoving();
			self:SetScript("OnUpdate", minimapMover);
		end,
		
		["ondragstop"] = function(self)
			self:StopMovingOrSizing();
			self:SetScript("OnUpdate", nil);
			local x, y = self:GetCenter();
			module:setOption("minimapX", x);
			module:setOption("minimapY", y);
		end,
		
		["onload"] = function(self)
			local highlight = self:CreateTexture(nil, "HIGHLIGHT");
			highlight:SetAllPoints(self);
			highlight:SetTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight");
			highlight:SetBlendMode("ADD");
			highlight:SetVertexColor(1, 1, 1, 0.5);
			
			self:RegisterForDrag("LeftButton");
			self:SetMovable(true);
			if self.SetIsUnrestricted then self:SetIsUnrestricted(true) end

			self:SetParent(Minimap);
			
			local x, y = module:getOption("minimapX"), module:getOption("minimapY");
			if ( x and y ) then
				self:ClearAllPoints();
				self:SetPoint("CENTER", nil, "BOTTOMLEFT", x, y);
				local mX, mY = Minimap:GetCenter();
				local width, height = (x-mX), (y-mY);
				local dist = sqrt(width^2 + height^2);
				if ( dist >= 85 ) then self:SetClampedToScreen(true); end
			end
			self:RegisterForClicks("LeftButtonUp", "RightButtonDown");
			self:SetScript("OnEnter", function()
				GameTooltip:SetOwner(self,"ANCHOR_LEFT");
				GameTooltip:SetText("Left-click for CTMod Options");
				GameTooltip:AddLine("Right-click for quick menu", .8, .8, .8);
				GameTooltip:AddLine("Drag to move", .8, .8, .8);
				GameTooltip:Show();
			end);
			self:SetScript("OnLeave", function() GameTooltip:Hide(); end);
		end
	}
end

local function showMinimap(enable)
	if ( not enable ) then if ( minimapFrame ) then minimapFrame:Hide(); end return; end
	if ( not minimapFrame ) then minimapFrame = module:getFrame(minimapFrameSkeleton); else minimapFrame:Show(); end
end

--------------------------------------------
-- Slash command

local function slashCommand(msg) module:showModuleOptions(); end
module:setSlashCmd(slashCommand, "/ctcore");

--------------------------------------------
-- Tooltip appearance
--
-- Opacity, background and status bar skinning, contributed by raineday (issue #9).
--
-- LibSharedMedia is used when some other addon provides it, but is deliberately
-- not required and not bundled: without it we offer the built-in textures below.

local LSM = LibStub and LibStub("LibSharedMedia-3.0", true);
local function getSharedMedia()
	if not LSM and LibStub then LSM = LibStub("LibSharedMedia-3.0", true); end
	return LSM;
end

-- Built-in media. These tables are the single source of truth: the option
-- dropdowns are generated from them, so the list we offer and the paths we can
-- actually resolve cannot drift apart.
local builtinBackgrounds = {
	{ "Blizzard Tooltip",   "Interface\\Tooltips\\UI-Tooltip-Background" },
	{ "Blizzard Dialog",    "Interface\\DialogFrame\\UI-DialogBox-Background" },
	{ "Blizzard Parchment", "Interface\\AchievementFrame\\UI-Achievement-Parchment-Horizontal" },
	{ "Solid",              "Interface\\Buttons\\WHITE8X8" },
};

local builtinBars = {
	{ "Blizzard",                      "Interface\\TargetingFrame\\UI-StatusBar" },
	{ "Blizzard Character Skills Bar", "Interface\\PaperDollInfoFrame\\UI-Character-Skills-Bar" },
	{ "Blizzard Raid Bar",             "Interface\\RaidFrame\\Raid-Bar-Hp-Fill" },
	{ "Solid",                         "Interface\\Buttons\\WHITE8X8" },
};

-- Media names differ in case and spacing between providers, so compare loosely.
local function mediaKey(name)
	return gsub(strlower(strtrim(name or "")), "%s+", "");
end

local function builtinLookup(tbl, name)
	local target = mediaKey(name);
	for _, entry in ipairs(tbl) do
		if (mediaKey(entry[1]) == target) then
			return entry[2];
		end
	end
end

local function builtinList(tbl)
	local list = { "Default" };
	for _, entry in ipairs(tbl) do
		tinsert(list, entry[1]);
	end
	return list;
end

local function isDefaultMedia(name)
	local key = mediaKey(name);
	return key == "" or key == "default" or key == "none";
end

local function getTooltipBgPath(name)
	if (isDefaultMedia(name)) then
		return nil;
	end
	if (getSharedMedia()) then
		local path = LSM:Fetch("background", name, true)
			or LSM:Fetch("background", strtrim(name), true)
			or LSM:Fetch("statusbar", name, true);
		if (path and path ~= "" and path ~= "None") then
			return path;
		end
		local target = mediaKey(name);
		for _, mediaType in ipairs({ "background", "statusbar" }) do
			local tbl = LSM:HashTable(mediaType);
			if (tbl) then
				for k, v in pairs(tbl) do
					if (v and v ~= "" and v ~= "None" and mediaKey(k) == target) then
						return v;
					end
				end
			end
		end
	end
	return builtinLookup(builtinBackgrounds, name);
end

-- Some background textures are flat, near-white tiles meant to be coloured by
-- whoever draws them -- UI-Tooltip-Background is one, which is why drawing it
-- untinted gives a pale grey box instead of a tooltip.  Pictorial textures
-- (parchment and the like) carry their own colour and must be left alone.
local function getTooltipBgTint(name)
	local key = mediaKey(name);
	if (key == "solid") then
		-- accept both the {r,g,b,a} the colorswatch saves and the older
		-- {r=,g=,b=} shape, in case the migration below has not run yet
		local c = module:getOption("tooltipBgColor");
		if (type(c) == "table") then
			return c[1] or c.r or 0.25, c[2] or c.g or 0.25, c[3] or c.b or 0.25;
		end
		return 0.25, 0.25, 0.25;
	end
	if (key == "blizzardtooltip") then
		-- prefer the game's own value over a hardcoded guess
		local c = TOOLTIP_DEFAULT_BACKGROUND_COLOR;
		if (c and c.GetRGB) then
			return c:GetRGB();
		end
		return 0.09, 0.09, 0.19;
	end
	return 1, 1, 1;
end

-- Resolve the tracker background using the same media paths as tooltips.
-- Default is the tracker's original solid fill. The stored tracker color
-- applies to Default/Solid; pictorial and LSM backgrounds retain their art.
-- Blizzard Tooltip uses the native tooltip tint, not the user's tooltip settings.
module.resolveModernTrackerBackground = function(name)
	local solid = builtinLookup(builtinBackgrounds, "Solid") or "Interface\\Buttons\\WHITE8X8";
	if type(name) ~= "string" or isDefaultMedia(name) or mediaKey(name) == "solid" then
		return solid, true;
	end
	local path = getTooltipBgPath(name);
	if not path then return solid, true; end
	if mediaKey(name) == "blizzardtooltip" then
		local r, g, b = getTooltipBgTint(name);
		return path, false, r, g, b;
	end
	return path, false, 1, 1, 1;
end

local function getTooltipBarPath(name)
	if (isDefaultMedia(name)) then
		return nil;
	end
	if (getSharedMedia()) then
		local path = LSM:Fetch("statusbar", name, true);
		if (path and path ~= "" and path ~= "None") then
			return path;
		end
	end
	return builtinLookup(builtinBars, name);
end

-- The status bar lives outside the tooltip frame, below it by default.
-- CT_Core_Other.lua nudges the mouse-anchored tooltip clear of the cursor and
-- needs to know which edge the bar is on, so it reads tooltipBarPosition too.
local function applyTooltipBarTexture(tip, barPath)
	if (not tip) then return; end

	local barPos = module:getOption("tooltipBarPosition") or 1;	-- 1 = Bottom, 2 = Top
	local statusBar = tip.StatusBar or (tip.GetName and tip:GetName() and _G[tip:GetName() .. "StatusBar"]);

	if (statusBar) then
		if (barPath and statusBar.SetStatusBarTexture) then
			statusBar:SetStatusBarTexture(barPath);
		end
		statusBar:ClearAllPoints();
		if (barPos == 2) then
			statusBar:SetPoint("BOTTOMLEFT", tip, "TOPLEFT", 3, 2);
			statusBar:SetPoint("BOTTOMRIGHT", tip, "TOPRIGHT", -3, 2);
		else
			statusBar:SetPoint("TOPLEFT", tip, "BOTTOMLEFT", 3, -2);
			statusBar:SetPoint("TOPRIGHT", tip, "BOTTOMRIGHT", -3, -2);
		end
	end

	-- Embedded progress / experience / reputation bars inside tooltip lines
	if (barPath and tip.GetChildren) then
		for _, child in ipairs({ tip:GetChildren() }) do
			if (child and child ~= statusBar and child.IsObjectType and child:IsObjectType("StatusBar") and child.SetStatusBarTexture) then
				child:SetStatusBarTexture(barPath);
			end
		end
	end
end

-- The tooltip's background is Blizzard's own NineSlice.Center texture, which is
-- already parented, sized and layered for exactly this job.  The original version
-- of this code hid Center and drew a replacement texture underneath it, which
-- meant fighting the nine-slice layout, the parent chain and the BORDER
-- sublevels -- and losing: the replacement reported itself visible while sitting
-- behind the border pieces.  Re-texturing Center itself sidesteps all of that.
--
-- Its original look is remembered once, before we first touch it, so that
-- switching back to Default restores rather than guesses.
local function rememberTooltipCenter(center)
	if (center.ctOriginalBg == nil) then
		local r, g, b, a = center:GetVertexColor();
		center.ctOriginalBg = {
			atlas = (center.GetAtlas and center:GetAtlas()) or false,
			texture = center:GetTexture(),
			r = r or 1, g = g or 1, b = b or 1, a = a or 1,
		};
	end
end

local function paintTooltipCenter(center, bgPath, bgName, alpha)
	rememberTooltipCenter(center);
	if (type(bgPath) == "string" and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(bgPath)) then
		center:SetAtlas(bgPath, false);
	else
		center:SetTexture(bgPath);
		center:SetTexCoord(0, 1, 0, 1);
	end
	center:SetHorizTile(false);
	center:SetVertTile(false);
	center:SetDesaturated(mediaKey(bgName) == "blizzardparchment2");
	local r, g, b = getTooltipBgTint(bgName);
	center:SetVertexColor(r, g, b, alpha);
	center:SetAlpha(alpha);
	center:Show();
end

local function restoreTooltipCenter(center, alpha)
	local o = center.ctOriginalBg;
	if (o) then
		if (o.atlas) then
			center:SetAtlas(o.atlas, false);
		else
			center:SetTexture(o.texture);
			center:SetTexCoord(0, 1, 0, 1);
		end
		center:SetDesaturated(false);
		-- restore Blizzard's own tint; only the opacity is ours on Default
		center:SetVertexColor(o.r, o.g, o.b, alpha);
	end
	center:SetAlpha(alpha);
	center:Show();
end

local function applyTooltipAlpha(tip)
	-- Never touch a frame we did not hook ourselves.  Several callers reach this
	-- indirectly (script hooks, SharedTooltip_SetBackdropStyle), and painting a
	-- frame once leaves a texture on it that nothing will ever clean up again.
	if (not tip or not tip.ctTooltipSkinHooked) then return; end
	local alpha = module:getOption("tooltipAlpha") or 1;
	local bgName = module:getOption("tooltipBg") or "Default";
	local bgPath = getTooltipBgPath(bgName);
	local barName = module:getOption("tooltipBar") or "Default";
	local barPath = getTooltipBarPath(barName);

	if (tip.SetAlpha) then
		tip:SetAlpha(1);
	end

	if (tip.NineSlice) then
		if (tip.NineSlice.SetAlpha) then
			tip.NineSlice:SetAlpha(1);
		end

		-- a texture an older build of this code may have left on the frame
		if (tip.ctCustomBg) then
			tip.ctCustomBg:Hide();
		end

		local center = tip.NineSlice.Center;
		if (center) then
			if (bgPath) then
				paintTooltipCenter(center, bgPath, bgName, alpha);
			else
				restoreTooltipCenter(center, alpha);
			end
		end
	elseif (tip.GetBackdropColor and tip.SetBackdropColor) then
		local r, g, b = tip:GetBackdropColor();
		tip:SetBackdropColor(r or 0.09, g or 0.09, b or 0.09, alpha);
	end

	applyTooltipBarTexture(tip, barPath);
end

-- Resolved on every call rather than cached, so a tooltip that does not exist
-- yet at init still gets picked up later.  A plain table constructor is not used
-- here: a nil in the middle of one truncates ipairs and silently skips the rest.
-- Blizzard's visible tooltips.  CTMod does not need any entries of its own:
-- everything the suite shows goes through GameTooltip (lib:displayTooltip uses
-- it, and so do CT_BuffMod's aura tooltips).  The GameTooltip frames the modules
-- create -- CT_BuffModTooltip, CT_BarModTooltip, CT_BarMod_ReagentScanner,
-- CT_MailMod_BattlePetScanningTooltip -- are all hidden scanners, owned by
-- WorldFrame with ANCHOR_NONE and read with NumLines(); skinning them would do
-- nothing but cost time.
local skinnableTooltipNames = {
	"GameTooltip", "ItemRefTooltip", "ShoppingTooltip1", "ShoppingTooltip2",
};

local sharedBackdropHooked;
local function updateTooltipAppearance()
	for _, name in ipairs(skinnableTooltipNames) do
		local tip = _G[name];
		if (tip and tip.HookScript) then
			-- mark first: applyTooltipAlpha refuses to paint an unmarked frame
			if (not tip.ctTooltipSkinHooked) then
				tip.ctTooltipSkinHooked = true;
				tip:HookScript("OnShow", function(self)
					applyTooltipAlpha(self);
					if (C_Timer and C_Timer.After) then
						C_Timer.After(0, function() applyTooltipAlpha(self); end);
					end
				end);
				tip:HookScript("OnSizeChanged", applyTooltipAlpha);
			end
			applyTooltipAlpha(tip);
		end
	end

	if (not sharedBackdropHooked and _G.SharedTooltip_SetBackdropStyle) then
		sharedBackdropHooked = true;
		-- SharedTooltip_SetBackdropStyle is not tooltip-only: anything using the
		-- shared tooltip backdrop calls it, micro menu buttons included.  Re-skin
		-- only the frames we hooked above, or we repaint half the UI.
		hooksecurefunc("SharedTooltip_SetBackdropStyle", function(tip)
			if (tip and tip.ctTooltipSkinHooked) then
				applyTooltipAlpha(tip);
			end
		end);
	end
end

-- CT_Core's init() can run before the other CTMod modules have created their
-- tooltip frames, so sweep once more when everything has loaded.
module:regEvent("PLAYER_LOGIN", updateTooltipAppearance);

-- Single list of the options that re-skin the tooltip, so module:update() cannot
-- fall out of step with the options panel.
local tooltipAppearanceOptions = {
	["tooltipAlpha"] = true,
	["tooltipBg"] = true,
	["tooltipBgColor"] = true,
	["tooltipBar"] = true,
	["tooltipBarPosition"] = true,
};

--------------------------------------------
-- Options

function module:update(optName, value)
	self:modupdate(optName, value)
	self:chatupdate(optName, value)
	if optName == "minimapIcon" then showMinimap(value) end
	if tooltipAppearanceOptions[optName] then updateTooltipAppearance() end
end

-- Early builds of the tooltip options stored this colour as {r=,g=,b=}.  The
-- colorswatch object CT_Library provides stores {r,g,b,a} and indexes it
-- numerically, so convert anything left in the old shape before the options
-- panel is built from it.
local function migrateTooltipBgColor()
	local c = module:getOption("tooltipBgColor");
	if (type(c) == "table" and c[1] == nil and type(c.r) == "number") then
		module:setOption("tooltipBgColor", { c.r, c.g or 0.09, c.b or 0.09, 1 }, false);
	end
end

function module:init()
	-- Migrate before modinit so the two new setters receive the saved values.
	if self.migrateModernTrackerBackdrop then self.migrateModernTrackerBackdrop(); end
	self:modinit()
	self:chatupdate("init")
	migrateTooltipBgColor()
	updateTooltipAppearance()
	if self:getGameVersion() < 10 then
		showMinimap(self:getOption("minimapIcon") ~= false)
	else
		showMinimap(self:getOption("minimapIcon"))
	end
end

local optionsFrameList; local bookmarks;
local function optionsInit() optionsFrameList = module:framesInit(); bookmarks = { }; end
local function optionsGetData() return module:framesGetData(optionsFrameList); end
local function optionsAddFrame(offset, size, details, data) module:framesAddFrame(optionsFrameList, offset, size, details, data); end
local function optionsAddObject(offset, size, details) module:framesAddObject(optionsFrameList, offset, size, details); end
local function optionsAddScript(name, func) module:framesAddScript(optionsFrameList, name, func); end
local function optionsAddTooltip(text) module:framesAddScript(optionsFrameList, "onenter", function(obj) module:displayTooltip(obj, text, "CT_ABOVEBELOW", 0, 0, CTCONTROLPANEL) end) end
local function optionsBeginFrame(offset, size, details, data) module:framesBeginFrame(optionsFrameList, offset, size, details, data); end
local function optionsEndFrame() module:framesEndFrame(optionsFrameList); end
local function optionsAddFromTemplate(offset, size, details, template) module:framesAddFromTemplate(optionsFrameList, offset, size, details, template) end
local function optionsAddBookmark(title, frameName) tinsert(bookmarks, {["title"] = title, ["obj"] = frameName}); end

-- Texture pickers.  These are hand-built UIDropDownMenu frames rather than
-- CT_Library's declarative "dropdown#..." objects because the list is not
-- known until run time: it comes from LibSharedMedia when another addon
-- supplies it, and from builtinList() otherwise.
-- All tracker and media dropdowns use the same native template, width
-- and alignment. The wrapper reserves the same 165-by-24 options row.
local function createOptionsDropdown(frame, frameName)
	-- Reuse the frame if onload runs again, rather than orphaning it.
	local dd = _G[frameName] or CreateFrame("Frame", frameName, frame, "UIDropDownMenuTemplate");
	dd:SetParent(frame);
	dd:ClearAllPoints();
	dd:SetPoint("TOPLEFT", frame, "TOPLEFT", -16, 2);
	if (UIDropDownMenu_SetWidth) then
		UIDropDownMenu_SetWidth(dd, 150);
	end
	return dd;
end

local function addMediaDropdown(frameName, optionName, mediaTable, lsmType, includeBuiltins)
	optionsAddScript("onload", function(frame)
		local dd = createOptionsDropdown(frame, frameName);

		local function getList()
			local shared = getSharedMedia();
			if not shared then return builtinList(mediaTable); end
			-- Keep the old tooltip dropdown behavior; the tracker always offers
			-- the built-ins as well, including the Solid color choice.
			local list = includeBuiltins and builtinList(mediaTable) or { "Default" };
			local seen = {};
			for _, name in ipairs(list) do seen[mediaKey(name)] = true; end
			for _, name in ipairs(shared:List(lsmType) or {}) do
				local key = mediaKey(name);
				if not seen[key] then
					seen[key] = true;
					tinsert(list, name);
				end
			end
			return list;
		end

		if (UIDropDownMenu_Initialize) then
			UIDropDownMenu_Initialize(dd, function(self, level)
				local current = module:getOption(optionName) or "Default";
				for _, name in ipairs(getList()) do
					local chosenName = name;
					local info = UIDropDownMenu_CreateInfo and UIDropDownMenu_CreateInfo() or {};
					info.text = name;
					info.value = name;
					info.checked = (current == name);
					info.func = function()
						module:setOption(optionName, chosenName);
						if (UIDropDownMenu_SetText) then
							UIDropDownMenu_SetText(dd, chosenName);
						end
					end;
					UIDropDownMenu_AddButton(info, level);
				end
			end);
		end

		if (UIDropDownMenu_SetText) then
			UIDropDownMenu_SetText(dd, module:getOption(optionName) or "Default");
		end
	end);
end


-- Fixed-choice settings use the same native frame as the background
-- picker, with the same width, anchoring, menu checks and frame reuse.
local function addOptionsChoiceDropdown(frameName, choices, getSelected, setSelected)
	optionsAddScript("onload", function(frame)
		local dd = createOptionsDropdown(frame, frameName);
		if UIDropDownMenu_Initialize then
			UIDropDownMenu_Initialize(dd, function(self, level)
				local current = getSelected();
				for value, label in ipairs(choices) do
					local chosenValue, chosenLabel = value, label;
					local info = UIDropDownMenu_CreateInfo and UIDropDownMenu_CreateInfo() or {};
					info.text = label;
					info.value = value;
					info.checked = (current == value);
					info.func = function()
						setSelected(chosenValue);
						if UIDropDownMenu_SetText then UIDropDownMenu_SetText(dd, chosenLabel); end
					end;
					UIDropDownMenu_AddButton(info, level);
				end
			end);
		end
		if UIDropDownMenu_SetText then UIDropDownMenu_SetText(dd, choices[getSelected()]); end
	end);
end

local function addQuestItemPositionDropdown()
	addOptionsChoiceDropdown("CTCoreDropdownQuestItemSide", { "Left", "Right" },
		function() return tonumber(module:getOption("watchframeQuestItemSide")) == 1 and 1 or 2; end,
		function(value) module:setOption("watchframeQuestItemSide", value); end);
end

local function addTrackerDirectionDropdown()
	-- Keep the original checkbox's boolean option so existing saved
	-- preferences and the combat-safe growth callback work unchanged.
	addOptionsChoiceDropdown("CTCoreDropdownTrackerDirection", { "Downward", "Upward" },
		function() return module:getOption("watchframeGrowUpward") and 2 or 1; end,
		function(value) module:setOption("watchframeGrowUpward", value == 2); end);
end


-- Boolean tracker settings retain the original saved true/false values.
-- Use the same labeled 165-by-24 wrapper and native menu as the other
-- tracker dropdowns. A false default must not be mistaken for nil.
local function addTrackerBooleanDropdown(optionName, label, firstLabel, secondLabel, firstValue, defaultValue, tooltip, labelId)
	optionsAddObject(-10, 15, "font#tl:39:%y#v:ChatFontNormal#" .. label .. ":" .. (labelId and ("#i:" .. labelId) or ""));
	optionsBeginFrame(-6, 24, "frame#tl:55:%y#s:165:%s");
		addOptionsChoiceDropdown("CTCoreDropdown_" .. optionName, { firstLabel, secondLabel },
			function()
				local value = module:getOption(optionName);
				if value == nil then value = defaultValue; end
				return ((value == true) == firstValue) and 1 or 2;
			end,
			function(value) module:setOption(optionName, (value == 1) == firstValue); end);
		if tooltip then optionsAddTooltip({ label, tooltip }); end
	optionsEndFrame();
end

-- Three-mode color selectors preserve the legacy boolean values for Default
-- and the original red-yellow-green Gradient. Custom Gradient is stored as a
-- string in the same option so existing character settings migrate naturally.
local function addTrackerColorModeDropdown(optionName, label, defaultGradient)
	optionsAddObject(-10, 15, "font#tl:39:%y#v:ChatFontNormal#" .. label .. ":");
	optionsBeginFrame(-6, 24, "frame#tl:55:%y#s:165:%s");
		addOptionsChoiceDropdown("CTCoreDropdown_" .. optionName, { "Default", "Gradient", "Custom Gradient" },
			function()
				local value = module:getOption(optionName);
				if value == "Custom Gradient" then return 3 end
				if value == false then return 1 end
				if value == true then return 2 end
				return defaultGradient and 2 or 1;
			end,
			function(index)
				local value;
				if index == 1 then value = false elseif index == 2 then value = true else value = "Custom Gradient" end
				module:setOption(optionName, value);
			end);
	optionsEndFrame();
end

-- Use CT_Library's native colorswatch controls so the custom gradient stops
-- open the same color picker and save in the same RGBA format as the backdrop.
local function addTrackerCustomGradientSwatches(optionPrefix, heading, defaults)
	optionsAddObject(-10, 15, "font#tl:39:%y#v:ChatFontNormal#" .. heading);
	-- One fixed-height row, with four equally spaced 16x16 swatches and
	-- centered labels underneath. Fixed child anchors keep the controls
	-- horizontal instead of advancing CT_Library's vertical layout cursor.
	optionsBeginFrame(-4, 34, "frame#tl:39:%y#s:240:%s");
		for i = 1, 4 do
			local default = defaults[i];
			local encoded = string.format("%.4f,%.4f,%.4f,1", default[1], default[2], default[3]);
			local x = (i - 1) * 60;
			optionsAddObject(0, 16, "colorswatch#tl:" .. (x + 22) .. ":0#s:16:16#o:" .. optionPrefix .. i .. ":" .. encoded);
			optionsAddObject(0, 15, "font#tl:" .. x .. ":-19#s:60:15#v:ChatFontNormal#Color " .. i .. "#c");
		end
	optionsEndFrame();
end


-- Read-only live color previews use the same 240-point alignment as
-- the quest-level preview and sample the actual tracker renderers.
local function addTrackerBulletGradientPreview()
	optionsAddObject(-8, 15, "font#tl:39:%y#v:ChatFontNormal#Quest bullet preview:");
	optionsBeginFrame(-4, 51, "frame#tl:39:%y#s:240:%s");
		optionsAddScript("onload", function(frame)
			frame.ctBulletPreviewMarkers = frame.ctBulletPreviewMarkers or {};
			for i, percent in ipairs({0, 25, 50, 75, 100}) do
				if not frame.ctBulletPreviewMarkers[i] then
					local marker = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
					marker:SetPoint("TOP", frame, "TOPLEFT", (i - 0.5) * 48, 0);
					marker:SetSize(48, 36);
					marker:SetJustifyH("CENTER");
					marker:SetJustifyV("MIDDLE");
					marker:SetWordWrap(false);
					marker:SetText("•");
					frame.ctBulletPreviewMarkers[i] = marker;
					local caption = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
					caption:SetPoint("TOP", frame, "TOPLEFT", (i - 0.5) * 48, -37);
					caption:SetTextColor(0.65, 0.65, 0.65);
					caption:SetText(percent .. "%");
				end
			end
			module.refreshObjectiveBulletGradientPreview = function()
				if not module.styleTrackerObjectiveBullet then return end
				for i, marker in ipairs(frame.ctBulletPreviewMarkers) do
					local fraction = (i - 1) / 4;
					-- Reset reused markers when changing from a colored mode to Default.
					marker:SetTextColor(1, 1, 1);
					module.styleTrackerObjectiveBullet(marker, fraction == 1, fraction);
				end
			end;
			module.refreshObjectiveBulletGradientPreview();
		end);
		optionsAddScript("onshow", function()
			if module.refreshObjectiveBulletGradientPreview then module.refreshObjectiveBulletGradientPreview(); end
		end);
	optionsEndFrame();
end

local function addTrackerProgressGradientPreview()
	optionsAddObject(-8, 15, "font#tl:39:%y#v:ChatFontNormal#Progress bar preview:");
	optionsBeginFrame(-4, 88, "frame#tl:39:%y#s:240:%s");
		optionsAddScript("onload", function(frame)
			if not module.createTrackerProgressPreviewBar or not module.setTrackerProgressPreviewPercent then return end
			frame.ctProgressPreviewBars = frame.ctProgressPreviewBars or {};
			for i = 1, 4 do
				if not frame.ctProgressPreviewBars[i] then
					local bar = module.createTrackerProgressPreviewBar(frame);
					bar:SetSize(238, 16);
					bar:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -1 - (i - 1) * 22);
					frame.ctProgressPreviewBars[i] = bar;
				end
			end
			module.refreshProgressBarGradientPreview = function()
				for i, bar in ipairs(frame.ctProgressPreviewBars) do
					module.setTrackerProgressPreviewPercent(bar, i * 25);
				end
			end;
			module.refreshProgressBarGradientPreview();
		end);
		optionsAddScript("onshow", function()
			if module.refreshProgressBarGradientPreview then module.refreshProgressBarGradientPreview(); end
		end);
	optionsEndFrame();
end

-- Dynamic sound menu; choices are resolved at open time so late-loading
-- LibSharedMedia sound packs are visible without reloading the interface.
local function addTrackerSoundDropdown(optionName, label)
	optionsAddObject(-10, 15, "font#tl:39:%y#v:ChatFontNormal#" .. label .. ":");
	optionsBeginFrame(-6, 24, "frame#tl:55:%y#s:235:%s");
		optionsAddScript("onload", function(frame)
			local dd = createOptionsDropdown(frame, "CTCoreDropdown_" .. optionName);
			local function getChoices()
				return module.getTrackerSoundChoices and module:getTrackerSoundChoices() or {{text="Off",value="Off"}};
			end
			local function current()
				return module:getOption(optionName) or "Off";
			end
			-- Keep the native dropdown at its existing size and place a
			-- separate replay button in the remaining space on the same row.
			local previewName = "CTCorePreview_" .. optionName;
			local preview = _G[previewName] or CreateFrame("Button", previewName, frame, "UIPanelButtonTemplate");
			preview:SetParent(frame);
			preview:ClearAllPoints();
			preview:SetPoint("TOPLEFT", frame, "TOPLEFT", 174, -2);
			preview:SetSize(26, 22);
			preview:SetText("");
			-- Bundle our own transparent speaker texture instead of relying on
			-- a version-specific Blizzard atlas or a font's speaker glyph.
			local speaker = preview.ctSpeakerIcon or preview:CreateTexture(nil, "OVERLAY");
			preview.ctSpeakerIcon = speaker;
			speaker:SetTexture("Interface\\AddOns\\CT_Core\\Images\\TrackerSpeaker.tga");
			speaker:ClearAllPoints();
			speaker:SetPoint("CENTER", preview, "CENTER", 0, 0);
			speaker:SetSize(18, 18);
			local function updatePreview()
				if current() == "Off" or not module.previewTrackerSound then
					preview:Disable();
					speaker:SetVertexColor(0.48, 0.48, 0.48, 1);
				else
					preview:Enable();
					speaker:SetVertexColor(1, 0.82, 0.25, 1);
				end
			end
			preview:SetScript("OnClick", function()
				if module.previewTrackerSound then module:previewTrackerSound(optionName); end
			end);
			preview:SetScript("OnShow", updatePreview);
			preview:SetScript("OnEnter", function(self)
				if not GameTooltip then return; end
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
				GameTooltip:SetText("Preview sound");
				GameTooltip:AddLine(current() == "Off" and "Choose a sound to enable preview." or "Click to play the selected sound.", 1, 1, 1, true);
				GameTooltip:Show();
			end);
			local function hidePreviewTooltip(self)
				if GameTooltip and GameTooltip:IsOwned(self) then GameTooltip:Hide(); end
			end
			preview:SetScript("OnLeave", hidePreviewTooltip);
			preview:SetScript("OnHide", hidePreviewTooltip);
			local function currentText(choices)
				local value = current();
				for _, entry in ipairs(choices) do if entry.value == value then return entry.text; end end
				return "Unavailable: " .. tostring(value):gsub("^lsm:", ""):gsub("^kit:", "");
			end
			local function addEntry(entry, level)
				local chosen = entry;
				local info = UIDropDownMenu_CreateInfo and UIDropDownMenu_CreateInfo() or {};
				info.text, info.value, info.checked = chosen.text, chosen.value, current() == chosen.value;
				info.func = function()
					module:setOption(optionName, chosen.value);
					if UIDropDownMenu_SetText then UIDropDownMenu_SetText(dd, chosen.text); end
					if module.trackerSoundSelected then module:trackerSoundSelected(optionName); end
					updatePreview();
				end;
				UIDropDownMenu_AddButton(info, level);
			end
			if UIDropDownMenu_Initialize then
				UIDropDownMenu_Initialize(dd, function(self, level)
					level = level or 1;
					if level > 1 then
						local page = UIDROPDOWNMENU_MENU_VALUE;
						if type(page) == "table" and page.ctTrackerSoundPage then
							for _, entry in ipairs(page.entries) do addEntry(entry, level); end
						end
						return;
					end
					local choices = getChoices();
					updatePreview();
					if UIDropDownMenu_SetText then UIDropDownMenu_SetText(dd, currentText(choices)); end
					local found;
					for _, entry in ipairs(choices) do if entry.value == current() then found = true; break end end
					if not found then
						local info = UIDropDownMenu_CreateInfo and UIDropDownMenu_CreateInfo() or {};
						info.text, info.checked, info.disabled = currentText(choices), true, true;
						UIDropDownMenu_AddButton(info, level);
					end
					if #choices <= 22 then
						for _, entry in ipairs(choices) do addEntry(entry, level); end
					else
						-- A large sound pack must not create an offscreen menu.
						-- Show Off/native sounds directly; paginate shared names.
						local shared = {};
						for _, entry in ipairs(choices) do
							if not entry.native and entry.value:match("^lsm:") then tinsert(shared, entry); else addEntry(entry, level); end
						end
						for first = 1, #shared, 18 do
							local page = {ctTrackerSoundPage=true, entries={}};
							local last = math.min(#shared, first + 17);
							for i = first, last do tinsert(page.entries, shared[i]); end
							local info = UIDropDownMenu_CreateInfo and UIDropDownMenu_CreateInfo() or {};
							info.text = "Shared sounds " .. first .. "-" .. last;
							info.value, info.hasArrow, info.notCheckable = page, true, true;
							UIDropDownMenu_AddButton(info, level);
						end
					end
				end);
			end
			if UIDropDownMenu_SetText then UIDropDownMenu_SetText(dd, currentText(getChoices())); end
			updatePreview();
			preview:Show();
		end);
	optionsEndFrame();
end

-- Read-only, independently scrollable guide to all modern tracker options.
-- Use the same native ScrollFrame template as the CT control panel.
local function addTrackerOptionsGuide()
	optionsAddScript("onload", function(frame)
		local box = _G.CTCoreCombatDescriptionBox;
		if not box then
			box = CreateFrame("Frame", "CTCoreCombatDescriptionBox", frame, "BackdropTemplate");
			box:SetBackdrop({
				bgFile = "Interface\\Buttons\\WHITE8X8",
				edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
				edgeSize = 12,
				insets = { left = 3, right = 3, top = 3, bottom = 3 },
			});
			box:SetBackdropColor(0.05, 0.05, 0.05, 0.75);
			box:SetBackdropBorderColor(0.45, 0.45, 0.45, 1);

			local scroll = CreateFrame("ScrollFrame", "CTCoreCombatDescriptionScrollFrame", box, "UIPanelScrollFrameTemplate");
			scroll:SetPoint("TOPLEFT", box, "TOPLEFT", 8, -7);
			scroll:EnableMouse(true);
			scroll:EnableMouseWheel(true);
			local child = CreateFrame("Frame", nil, scroll);
			child:SetPoint("TOPLEFT", scroll, "TOPLEFT", 0, 0);
			scroll:SetScrollChild(child);

			-- A separate wrapped FontString for each entry keeps the long guide
			-- readable and avoids a single very tall text region.
			local entries = {
				{ "Tracker Width", "180-600 UI units. Changes the width of the entire tracker. Increase it to fit longer quest titles, objectives and quest item icons." },
				{ "Tracker Height", "160-1600 UI units. In Downward mode, sets the expanded window height. In Upward mode, sets the maximum height; the window normally grows to fit its contents. The Collapse quests window height option can change the collapsed height without changing this slider. Scroll when the list exceeds the available space." },
				{ "Quest Text Padding", "0-16 UI units. Adjusts vertical spacing between quest titles, objective lines and progress bars without changing the font, bullet size, or quest item size. 0 is the tightest setting and 1 preserves the compact layout. A small separate gap distinguishes neighboring quests. Wrapped text, large bullets and quest item icons retain their required space. Changes appear immediately when the tracker is visible; the slider value is saved per character." },
				{ "Zone Text Size", "8-32 pt. Adjusts zone headings and the Currently tracked and Other quests section headings independently of quest titles, objective text and bullet sizes. Large or wrapped headings resize their rows automatically, preserving the current-zone highlight, sorting order and tracker direction. The setting is saved per character." },
				{ "Quest Title Text Size", "8-32 pt. Changes the size of quest titles and their difficulty level tags, including the names above progress bars when the tracker is hidden in combat. Large or wrapped titles automatically expand their rows. The tracker heading, expand/collapse controls, zone headings, and quest item icons keep their own size." },
				{ "Objective Text Size", "8-32 pt. Changes the size of the objective descriptions and their item/kill counts inside the quest tracker. The bullet size is independent and the bullet stays aligned with the first line of wrapped text. Progress bar percentage labels remain compact. Changes take effect immediately and are saved per character." },
				{ "Objective Bullet Size", "8-32 pt. Changes the size of the objective dots independently of the objective text size and color mode." },
				{ "Objective Bullet Color", "Default: white dots for incomplete objectives and green for completed objectives. Gradient: preserves the original red (0%) through yellow (50%) to green (100%) palette. Custom Gradient: each bullet samples the same continuous linear color progression as a custom progress bar, from Color 1 at 0% to Color 4 at 100%. Unknown progress stays white until completion. Bullet colors are independent of progress bar colors." },
				{ "Custom Bullet Gradient Colors", "Choose four colors in the horizontal row, from left to right, with the CT_Core color picker. Each bullet samples the smooth blend at its actual completion percentage: Color 1 at 0%, Color 2 at one-third, Color 3 at two-thirds, and Color 4 at 100%. This matches the custom progress bar color curve when both use the same colors. These swatches are used only when Objective bullet color is set to Custom Gradient." },
				{ "Quest Bullet Preview", "Five example bullets show 0%, 25%, 50%, 75% and 100% completion in the selected color mode and bullet size. The preview updates when you change the mode, size, or active custom colors." },
				{ "Progress Bar Color", "Default: a solid gold fill below 100%, turning green when complete. Gradient: preserves the original red-yellow-green progress coloring. Custom Gradient: creates a continuous left-to-right blend using the four progress bar swatches below. The same full-width gradient is revealed as progress increases; filled sections do not change color as the percentage rises. Applies to normal and combat progress bars, independently of bullet colors." },
				{ "Custom Progress Bar Gradient Colors", "Choose four colors in the horizontal row, from left to right, with the CT_Core color picker. Color 1 starts at the left edge, Colors 2 and 3 provide smooth intermediate transitions, and Color 4 ends at the right edge. The fill reveals the same gradient from left to right as quest progress increases. These swatches are used only when Progress bar color is set to Custom Gradient." },
				{ "Progress Bar Preview", "Four example bars show 25%, 50%, 75% and 100% completion using the same fill renderer as the tracker. The preview updates when you change the mode or active custom colors. In Custom Gradient mode each bar reveals the same left-to-right palette as it fills, without shifting the colors already visible." },
				{ "Tracker Background", "Select the texture behind the objectives: Default, Solid, Blizzard Tooltip, Blizzard Dialog, Blizzard Parchment, or available shared media textures. Default and Solid use your chosen background color." },
				{ "Solid Background Color", "Click the color swatch to select a custom color for the Default or Solid background. Textured backgrounds retain their own artwork and colors." },
				{ "Backdrop Opacity", "0-100%. Controls background transparency independently of text and border. 0% is transparent; 100% is opaque. When Skinner skins the tracker, Skinner controls the backdrop texture, color and opacity instead." },
				{ "Tracker Border", "Shown displays the frame outline. Hidden removes it while keeping the background and quest text. This also applies to the active Skinner tracker skin." },
				{ "Tracker Direction", "Downward places the title at the top and grows the quest list below it. Upward anchors the title at the bottom and grows the list above it. The first quest remains nearest the title bar." },
				{ "Quest Item Position", "Left or Right places usable quest item icons beside their own objectives on that side. A collapsed quest keeps its item beside the quest title. The combat display uses the tracker anchor rather than the normal row positions." },
				{ "Individual Quest Expand/Collapse Buttons", "Shown displays a plus/minus button beside each quest title. Click it to expand or collapse that quest's objectives. Hidden removes the buttons without disabling quest title clicks." },
				{ "Collapse Quests Checkbox", "Shown displays the Collapse quests checkbox in the title bar. Check it to collapse all individual quests; uncheck it to expand them all. Hidden removes this control." },
				{ "Collapse Quests Window Height", "Default: keeps the existing direction behavior (Downward uses the fixed height slider, Upward fits the list). Grow / Shrink: whenever the visible Collapse quests checkbox is checked, the window fits the remaining quest titles, zone headings and quest items up to the height slider. Uncheck it to restore the normal expanded height. Keep Height: the checkbox collapses the quest objectives but retains the expanded window height in either direction, capped by the slider. The separate whole-tracker collapse button still collapses the entire window to its title bar." },
				{ "Whole-Tracker Expand/Collapse Button", "Shown displays the title-bar plus/minus button that collapses or restores the entire tracker. Hidden removes the button and keeps the full tracker available." },
				{ "Quest Control Tooltip", "Show displays mouse-over instructions on quest titles. Hide suppresses only that popup. Left-click still tracks the quest, and right-click still opens its map details. Quest item tooltips are separate." },
				{ "Sort Quests By Zone (Current Zone First)", "Enabled groups watched quests by zone and puts your current zone first. Disabled uses quest-log order. Tracked quest priority is independent of zone sorting." },
				{ "Tracked Quest First (Nearest Title Bar)", "Enabled pins the selected tracked quest nearest the title bar, including when changing zones. Disabled leaves it in its regular position. The navigation arrow still marks the active tracked quest." },
				{ "Auto-Track Most Recently Accepted Quest", "Enabled automatically watches and selects each newly accepted quest. With Tracked quest first enabled, it moves to the pinned position nearest the title bar. Previously watched quests remain in your list. Disabled keeps manual tracking behavior. If the watch limit is reached, the current tracked quest is left unchanged." },
				{ "Tracker Lock", "Locked prevents dragging the tracker. Unlocked lets you move it with the left mouse button. Quest title and item clicks still work." },
				{ "Tracker Screen Clamping", "Enabled keeps the tracker inside the screen. Disabled allows it to be dragged partly or entirely offscreen while unlocked." },
				{ "Objective Changed Sound", "Choose Off or a registered LibSharedMedia or available game sound. Plays when a known objective count or progress percentage changes in an active quest. Does not play just because a quest is added to the log.\n\nAll four sounds are independent and initially Off. Select a LibSharedMedia or game sound, including Peon Ready, More work?, Work complete!, Quest Added, Quest Completed, and Quest Failed from SorhaQuestLog, then click the speaker icon beside its dropdown to hear it. These six built-in sounds work even without SorhaQuestLog or a shared sound pack. Changing the selection is silent; click the speaker again to replay without changing the setting. Off dims and disables the speaker icon. Shared sound packs must be loaded; unavailable selections stay saved and play nothing. Alerts and previews use the Master sound channel. Alerts work while the tracker is hidden. Only the highest-priority enabled quest alert plays per update batch." },
				{ "Objective Complete Sound", "Plays when an objective changes from incomplete to complete. If the same update also completes the quest, the quest completion sound takes priority when enabled." },
				{ "Quest Completion Sound", "Plays when an active quest becomes ready to turn in, or is turned in without an earlier ready alert. Does not repeat the ready alert at turn-in." },
				{ "Quest-Starting Item Sound", "Plays when a newly acquired item in your personal bags is identified as starting an unaccepted quest. Ordinary quest items and moving or stacking existing bag items do not trigger an alert." },
				{ "Tracker During Combat", "Hide: removes the normal tracker window, title, border, background and quest rows. Quest items and progress bars remain at its screen anchor. Show: keeps the normal tracker visible with no separate combat display.\n\nQuest items remain usable when the game permits, using their pre-combat bindings and last known charges. In Downward mode, progress bars appear below the items; in Upward mode, above them. Without items, the bars start at the tracker anchor. Quest names, percentages and fill colors update when data is available.\n\nAfter combat, the tracker returns to its previous visible state. Items and progress bars return to their normal quest locations. Some changes to secure item buttons and visibility are deferred until combat ends." },
				{ "Quest Levels (Difficulty Color)", "Show adds a colored quest level tag to each tracker quest title when level data is available. Hide removes the tags. The actual quest title color does not change." },
				{ "Quest Level Color", "Default preserves the original five relative difficulty colors (gray, green, yellow, orange and red). Gradient smoothly blends easy green through equal-level yellow to difficult red. Custom Gradient uses the four independent swatches below. Difficulty uses the reported quest difficulty level relative to your character, not objective completion." },
				{ "Custom Quest Level Gradient Colors", "Choose four colors from left to right. Color 1 is trivial or easier (using your character's game-defined trivial range where available, or five levels below you otherwise). Equal-level quests sample the midpoint. Color 4 is five or more levels above you. Intermediate levels blend smoothly. This palette does not change the bullet or progress bar colors." },
				{ "Quest Level Preview", "The five example tags show the selected color mode relative to your current level, updating when you change the mode or swatches. The displayed preview is illustrative; actual quest tags use each quest's reported difficulty level." },
			};
			local sections = {};
			for _, entry in ipairs(entries) do
				local text = child:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
				-- Increase only these description FontStrings; preserve the
				-- inherited font face, outline and the rest of the options UI.
				local font, size, flags = text:GetFont();
				if type(font) == "string" and type(size) == "number" and size > 0 then
					text:SetFont(font, 12, flags or "");
				end
				text:SetJustifyH("LEFT");
				text:SetJustifyV("TOP");
				text:SetWordWrap(true);
				text:SetText("|cffffd100" .. entry[1] .. "|r\n" .. entry[2]);
				sections[#sections + 1] = text;
			end
			box.scroll, box.scrollChild, box.sections = scroll, child, sections;

			local function setOffset(value)
				local range = math.max(0, child:GetHeight() - scroll:GetHeight());
				value = math.max(0, math.min(range, value));
				scroll:SetVerticalScroll(value);
				local bar = scroll.ScrollBar or _G.CTCoreCombatDescriptionScrollFrameScrollBar;
				if bar and bar.SetValue then bar:SetValue(value); end
			end
			box.layout = function()
				-- Allow the native scrollbar to sit in the right inset.
				local width = math.max(1, box:GetWidth() - 35);
				local height = math.max(1, box:GetHeight() - 14);
				scroll:SetSize(width, height);
				child:SetWidth(width);
				-- Width changes reflow every description; height-only changes
				-- reuse the measured text so resize dragging stays responsive.
				if box.ctTextWidth ~= width then
					local y = 2;
					for _, text in ipairs(sections) do
						text:SetWidth(math.max(1, width - 4));
						text:ClearAllPoints();
						text:SetPoint("TOPLEFT", child, "TOPLEFT", 0, -y);
						y = y + math.max(1, math.ceil(text:GetStringHeight() or 0)) + 8;
					end
					box.ctTextWidth, box.ctContentHeight = width, y;
				end
				child:SetHeight(math.max(height, box.ctContentHeight));
				if scroll.UpdateScrollChildRect then scroll:UpdateScrollChildRect(); end
				local bar = scroll.ScrollBar or _G.CTCoreCombatDescriptionScrollFrameScrollBar;
				if bar and bar.SetMinMaxValues then bar:SetMinMaxValues(0, math.max(0, child:GetHeight() - height)); end
				setOffset(scroll:GetVerticalScroll() or 0);
			end;
			scroll:SetScript("OnMouseWheel", function(self, delta)
				setOffset((self:GetVerticalScroll() or 0) - delta * 24);
			end);
			box:SetScript("OnShow", function(self) self.layout(); end);
		end

		-- Reuse the same frame if options are reopened or recreated.
		box:SetParent(frame);
		box:ClearAllPoints();
		box:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0);
		box:SetSize(frame:GetWidth(), frame:GetHeight());
		box.ctTextWidth = nil; -- remeasure if reopened with different font metrics
		box.layout();
		box:Show();
		frame.ctGuideBox = box;
	end);
end

-- CT_Library's options root fills its resizable scroll child. The guide
-- is anchored 40 points from the left and leaves a 10-point right inset.
-- Its height is proportional to the available options pane, not to the
-- entire scrollable list's content. Shift only the later root-level
-- controls by the height delta so they stay below it, including bookmarks.
local function installTrackerGuideResize(root)
	local wrapper = root.CTTrackerGuideWrapper;
	local box = wrapper and wrapper.ctGuideBox;
	if not box or root.ctTrackerGuideResizeInstalled then return end
	local _, _, _, _, guideTop = wrapper:GetPoint(1);
	if type(guideTop) ~= "number" then return end
	root.ctTrackerGuideResizeInstalled = true;
	local followers = {};
	local function collect(...)
		for i = 1, select("#", ...) do
			local obj = select(i, ...);
			if obj and obj ~= wrapper and obj.GetNumPoints and obj.GetPoint then
				for n = 1, obj:GetNumPoints() do
					local _, relative, relativePoint, _, y = obj:GetPoint(n);
					if relative == root and type(relativePoint) == "string"
						and relativePoint:sub(1, 3) == "TOP" and type(y) == "number" and y < guideTop then
						followers[#followers + 1] = obj;
						break;
					end
				end
			end
		end
	end
	collect(root:GetChildren());
	collect(root:GetRegions());

	local function resize()
		local paneWidth, paneHeight = root:GetWidth(), root:GetHeight();
		-- The root normally has a real size even when hidden; wait for a
		-- valid layout if it is being initialized or recreated.
		if not paneWidth or not paneHeight or paneWidth <= 0 or paneHeight <= 0 then return end
		local width = math.max(100, math.floor(paneWidth - 50 + 0.5));
		local height = math.max(120, math.floor(paneHeight * 208 / 450 + 0.5));
		if wrapper:GetWidth() == width and wrapper:GetHeight() == height
			and box:GetWidth() == width and box:GetHeight() == height then return end
		local delta = height - wrapper:GetHeight();
		if delta ~= 0 then
			for _, obj in ipairs(followers) do
				-- CT_Library also uses AdjustPointsOffset when a section
				-- collapses; incremental shifts preserve those other offsets.
				if obj.AdjustPointsOffset then
					obj:AdjustPointsOffset(0, -delta);
				else
					local points = {};
					for n = 1, obj:GetNumPoints() do points[n] = {obj:GetPoint(n)}; end
					obj:ClearAllPoints();
					for _, point in ipairs(points) do obj:SetPoint(point[1], point[2], point[3], point[4], (point[5] or 0) - delta); end
				end
			end
		end
		wrapper:SetSize(width, height);
		box:SetSize(width, height);
		box.layout();
		-- Keep the main options scrollbar accurate as the following controls
		-- move. This is separate from the inner descriptions scrollbar.
		local scroll = _G.CT_LibraryOptionsScrollFrame;
		if scroll and scroll.UpdateScrollChildRect then scroll:UpdateScrollChildRect(); end
	end
	root:HookScript("OnSizeChanged", resize);
	root:HookScript("OnShow", resize);
	resize();
end

local function humanizeTime(timeValue)
	timeValue = ceil(timeValue);
	if ( timeValue >= 3600 ) then
		local hours = floor(timeValue / 3600);
		return format("%dh %dm", hours, floor((timeValue - hours * 3600) / 60));
	elseif ( timeValue >= 60 ) then
		return format("%dm %.2ds", floor(timeValue / 60), timeValue % 60);
	else
		return format("%ds", timeValue);
	end
end

module.frame = function()
	local updateFunc = function(self, value)
		value = (value or self:GetValue()); local timeValue = floor( value * 10 + 0.5 ) / 10;
		if ( timeValue < 0 ) then self.title:SetText("Default") else self.title:SetText(humanizeTime(timeValue)) end
		local option = self.option; if ( option ) then module:setOption(option, value); end
	end;
	local updateFunc2 = function(self, value)
		value = (value or self:GetValue()); local tempValue = floor( value * 100 + 0.5 ) / 100;
		if ( tempValue < 0 ) then self.title:SetText("Default") else self.title:SetText(tempValue) end
		local option = self.option; if ( option ) then module:setOption(option, value); end
	end;
	local updateFunc3 = function(self, value)
		value = (value or self:GetValue()); local tempValue = value;
		if ( tempValue <= 0 ) then self.title:SetText("Default") else self.title:SetText(tempValue) end
		local option = self.option; if ( option ) then module:setOption(option, value); end
	end;

	local textColor1, textColor2, textColor3 = "0.9:0.9:0.9", "0.7:0.7:0.7", "0.9:0.72:0.0";
	optionsInit();

	-- Tips
	optionsAddObject(  0,   17, "font#tl:5:%y#v:GameFontNormalLarge#Tips");
	optionsAddObject( -2, 2*14, "font#t:0:%y#s:0:%s#l:13:0#r#You can use /ctcore to open this options window directly.#" .. textColor2 .. ":l");

	-- Quick Navigation
	optionsBeginFrame(-20, 60, "frame#tl:0:%y#s:0:%s#r");
		optionsAddScript("onload", function(frame)
			local dropdown = CreateFrame("Frame", nil, frame, "UIDropDownMenuTemplate");
			if UIDropDownMenu_SetWidth then
				UIDropDownMenu_SetWidth(dropdown, 120); UIDropDownMenu_SetText(dropdown, "Skip to section..."); UIDropDownMenu_Initialize(dropdown, module.externalDropDown_Initialize);
			end
		end);
	optionsEndFrame();

	-- Alternate Power Bar
	if (module:getGameVersion() >= 8) then
		optionsAddBookmark("Alternate Power Bar", "AlternatePowerBarHeading")
		optionsAddObject(-20,   17, "font#tl:5:%y#v:GameFontNormalLarge#Alternate Power Bar#i:AlternatePowerBarHeading")
		optionsAddObject( -2, 5*14, "font#t:0:%y#s:0:%s#l:13:0#r#The game sometimes uses this bar to show the status of a quest, or your status in a fight, etc.#" .. textColor2 .. ":l");
		optionsAddObject( -5,   26, "checkbutton#tl:10:%y#o:powerbaraltEnabled#Use a custom position for the bar")
		optionsBeginFrame(0, 0, "collapsible#tl:0:%y#br:tr:0:%b#o:powerbaraltEnabled#i:powerbaraltCollapsible")
			optionsAddObject(  0,   26, "checkbutton#tl:40:%y#o:powerbaraltMovable#Unlock the bar")
			optionsAddObject( -2,   15, "font#tl:70:%y#v:ChatFontNormal#Move key:")
			optionsAddObject( 14,   20, "dropdown#tl:145:%y#s:100:%s#n:CTCoreDropdownPowerBarAlt#o:powerbaraltModifier:1#None#Alt#Ctrl#Shift")
			optionsAddObject(  0,   26, "checkbutton#tl:40:%y#o:powerbaraltShowAnchor#Show anchor if bar hidden and unlocked")
			optionsBeginFrame( -10,   30, "button#t:0:%y#s:180:%s#n:CT_Core_ResetPowerBarAlt_Button#v:GameMenuButtonTemplate#Reset anchor position")
				optionsAddScript("onclick", function(self) module.powerbaralt_resetPosition() end);
			optionsEndFrame()
		optionsEndFrame()
	else
		optionsAddObject(-20,   17, "font#tl:5:%y#v:GameFontNormalLarge#Alternate Power Bar");
		optionsAddObject( -2, 5*14, "font#t:0:%y#s:0:%s#l:13:0#r#The alternate power bar settings are disabled in WoW Classic#" .. textColor2 .. ":l");
	end

	-- Auction house options
	if AuctionFrame then
		optionsAddBookmark("Auction House", "AuctionHouseHeading")
		optionsAddObject(-20,   17, "font#tl:5:%y#v:GameFontNormalLarge#Auction House#i:AuctionHouseHeading")
		optionsAddObject( -5,   26, "checkbutton#tl:10:%y#o:auctionAltClickItem#Alt left-click to add an item to the Auctions tab")
	end

	-- Bags and Menu Bar
	if module:getGameVersionAndPatch() == 10.02 and not CT_BottomBar then
		optionsAddBookmark("Bags and Menu Bars", "BagsAndMicroMenuHeading")	
		optionsAddObject(-20,   17, "font#tl:5:%y#v:GameFontNormalLarge#Bag and Menu Bars#i:BagsAndMicroMenuHeading")
		optionsAddObject( -5,   26, "checkbutton#tl:10:%y#o:enableCustomBagMenuBars#Move bag and menu bars")
		optionsAddObject( -5,   26, "checkbutton#tl:30:%y#o:showCustomBagMenuAnchors#Show dragging anchors")
		optionsAddObject(-15,   17, "font#tl:5:%y#v:GameFontNormal#Auction House#i:Bag Automation")
	else
		optionsAddBookmark("Bag Automation", "BagsAndMicroMenuHeading")
		optionsAddObject(-15,   17, "font#tl:5:%y#v:GameFontNormalLarge#Bag Automation#i:BagsAndMicroMenuHeading")
	end
	optionsAddObject( -8, 2*13, "font#t:0:%y#s:0:%s#l:13:0#r#Disable bag automation if you have other bag management addons#" .. textColor2 .. ":l");	
	optionsBeginFrame( -3, 15, "checkbutton#tl:60:%y#o:disableBagAutomation#i:disableBagAutomation#Disable bag automation");
		optionsAddTooltip({"Disable bag automation#1:0.5:0.5","Prevents conflicts with other bag management addons#0.9:0.9:0.9",module:getGameVersion() >= 10 and "May require a /reload to fully take effect#0.8:0.8:0.5" or nil})
	optionsEndFrame();
	optionsBeginFrame(0, 0, "collapsible#tl:0:%y#br:tr:0:%b#i:showWhenBagsCombined")
		optionsAddObject( -10, 4*13, "font#t:0:%y#s:0:%s#l:13:0#r#Regardless of this setting, bag automation is disabled because the bags are combined.#0.8:0.8:0.5:l");
	optionsEndFrame()
	optionsBeginFrame(0, 0, "collapsible#tl:0:%y#br:tr:0:%b#i:showWhenBagOpenBlocked")
		optionsAddObject( -10, 5*13, "font#t:0:%y#s:0:%s#l:13:0#r#This version of WoW stops you using items from any bag an addon opened, until you reload, so the 'Open all bags' and 'Backpack only' settings below do nothing. 'Leave bags shut' and the closing settings still work.#0.8:0.8:0.5:l");
	optionsEndFrame()
	optionsAddScript("onshow", function(frame)
		local combined = C_CVar and C_CVar.GetCVarBool and C_CVar.GetCVarBool("combinedBags")
		if combined then
			frame.showWhenBagsCombined:Expand()
			frame.disableBagAutomation.text:SetTextColor(0.5, 0.5, 0.5)
			frame.bagAutomationCollapsible:SetAlpha(0.5)
		else
			frame.showWhenBagsCombined:Collapse()
			frame.disableBagAutomation.text:SetTextColor(1, 0.5, 0.5)
			frame.bagAutomationCollapsible:SetAlpha(1)
		end

		-- Retail 12.1.7 onward makes it unsafe for an addon to OPEN bags: the game then refuses to use
		-- items from those bag slots until a /reload. See bagOpeningTaintsItemUse() in CT_Core_Other.lua
		-- for the mechanism; the two opening settings are skipped there, and the bank-slot one goes with
		-- them since it opens bags too. Grey those out and say why, rather than leaving them looking
		-- functional. Tested on show rather than at load, because the container mixin need not exist
		-- yet while this file is being read.
		local cannotOpenBags = type(ContainerFrameItemButtonMixin) == "table"
			and type(ContainerFrameItemButtonMixin.UpdateExtended) == "function"
		if (cannotOpenBags and not combined) then
			frame.showWhenBagOpenBlocked:Expand()
		else
			-- Collapsed when the bags are combined too: that notice already says automation is off.
			frame.showWhenBagOpenBlocked:Collapse()
		end
		if (cannotOpenBags) then
			local function greyOut(optName)
				local cb = optName and frame.bagAutomationCollapsible[optName]
				if (cb and cb.text) then
					cb.text:SetTextColor(0.5, 0.5, 0.5)
				end
			end
			for i, bagevent in ipairs(bagAutomationEvents) do
				if (bagevent.show) then
					greyOut(bagevent.openAll)
					greyOut(bagevent.backpack)
					greyOut(bagevent.bank)
				end
			end
		end
	end)
	-- Tooltip note for the settings that open bags, on clients where an addon opening a bag makes the
	-- game refuse to use items from it until a /reload. See bagOpeningTaintsItemUse() in
	-- CT_Core_Other.lua for the mechanism. Evaluated per hover, so it follows the client rather than
	-- this file's load order.
	local function bagOpenBlockedTip()
		if (type(ContainerFrameItemButtonMixin) == "table"
			and type(ContainerFrameItemButtonMixin.UpdateExtended) == "function") then
			GameTooltip:AddLine("|cFFFFCC66Does nothing on this version of WoW: using items from a bag an addon opened is blocked until you reload.|r", nil, nil, nil, 1);
		end
	end
	optionsBeginFrame(0, 0, "collapsible#tl:0:%y#br:tr:0:%b#i:bagAutomationCollapsible#o:~disableBagAutomation")
		for i, bagevent in ipairs(bagAutomationEvents) do
			if (bagevent.show) then
				optionsAddObject( -18, 15, "font#tl:25:%y#v:GameFontNormal#i:" .. bagevent.openAll .. "Label#" .. bagevent.label);
				optionsBeginFrame( -3, 15, "checkbutton#tl:60:%y#o:" .. bagevent.openAll .. ":true#i:" .. bagevent.openAll .. "#Open all bags");
					optionsAddScript("onenter", function(self) GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT", 120, -5); GameTooltip:SetText("|cFFCCCCCCWhen the |r" .. bagevent.label .. "|cFFCCCCCC opens, open |rall|cFFCCCCCC bags"); bagOpenBlockedTip(); GameTooltip:Show(); end);
					optionsAddScript("onleave", function(self) GameTooltip:Hide(); end);
				optionsEndFrame();
				optionsBeginFrame(  -3, 15, "checkbutton#tl:60:%y#o:" .. bagevent.backpack .. "#i:" .. bagevent.backpack .. "#Backpack only");
					optionsAddScript("onenter", function(self) GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT", 120, -5); GameTooltip:SetText("|cFFCCCCCCWhen the |r" .. bagevent.label .. "|cFFCCCCCC opens, open the |rbackpack|cFFCCCCCC only"); bagOpenBlockedTip(); GameTooltip:Show(); end);
					optionsAddScript("onleave", function(self) GameTooltip:Hide(); end);
				optionsEndFrame();
				optionsBeginFrame(  -3, 15, "checkbutton#tl:60:%y#o:" .. bagevent.nobags .. "#i:" .. bagevent.nobags .. "#Leave bags shut");
					optionsAddScript("onenter", function(self) GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT", 120, -5); GameTooltip:SetText("|cFFCCCCCCWhen the |r" .. bagevent.label .. "|cFFCCCCCC opens, |rshut|cFFCCCCCC all bags"); GameTooltip:AddLine("|cFF888888This closes already-openned bags; leave unchecked to 'do nothing'"); GameTooltip:Show(); end);
					optionsAddScript("onleave", function(self) GameTooltip:Hide(); end);
				optionsEndFrame();
				if (bagevent.bank) then
					optionsBeginFrame(  -8, 15, "checkbutton#tl:60:%y#o:" .. bagevent.bank .. ":true#i:" .. bagevent.bank .. "#...and open all bank slots");
						optionsAddScript("onenter", function(self) GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT", 120, -5); GameTooltip:SetText("|cFFCCCCCCWhen the |r" .. bagevent.label .. "|cFFCCCCCC opens, open all |rbank slots"); bagOpenBlockedTip(); GameTooltip:Show(); end);
						optionsAddScript("onleave", function(self) GameTooltip:Hide(); end);
					optionsEndFrame();
				end	
				if (bagevent.close) then
					optionsBeginFrame(  -8, 15, "checkbutton#tl:60:%y#o:" .. bagevent.close .. ":true#i:" .. bagevent.close .. "#...and close when finished");
						optionsAddScript("onenter", function(self) GameTooltip:SetOwner(self, "ANCHOR_BOTTOMRIGHT", 120, -5); GameTooltip:SetText("|cFFCCCCCCWhen the " .. bagevent.label .. " |rcloses|cFFCCCCCC, shut all bags"); GameTooltip:Show(); end);
						optionsAddScript("onleave", function(self) GameTooltip:Hide(); end);
					optionsEndFrame()
				end
			end
		end
	optionsEndFrame()
	optionsAddObject( -18, 1*13, "font#tl:25:%y#s:0:%s#l:13:0#r#Also see CT_MailMod for bag settings#" .. textColor2 .. ":l");	

	-- Camera Max Distance
	optionsAddBookmark("Camera Max Distance", "CameraMaxDistanceHeading");
	optionsAddObject(-20,   17, "font#tl:5:%y#v:GameFontNormalLarge#Camera Max Distance#i:CameraMaxDistanceHeading");
	optionsAddObject(  0, 4*13, "font#t:0:%y#s:0:%s#l:40:0#r#You can use /console cameraDistanceMaxZoomFactor to zoom the camera further out.#" .. textColor2 .. ":l");
	optionsBeginFrame( -15,   17, "slider#tl:75:%y#n:CTCore_CameraMaxDistanceSlider#Default 1.9:1.0:2.6#1:2.6:0.1")
		optionsAddScript("onload", function(slider)
			local value = tonumber(C_CVar.GetCVar("cameraDistanceMaxZoomFactor") or GetCVar("cameraDistanceMaxZoomFactor"));
			local round = function(val, dp) return tonumber(format("%."..dp.."f", val)) end
			if (value and value >= 1 and value <= 2.6) then slider:SetValue(value); _G[slider:GetName() .. "Text"]:SetText("Current: " .. round(value,1)); end
			slider:SetScript("OnValueChanged", function()
				local val = slider:GetValue()
				if C_CVar and C_CVar.SetCVar then C_CVar.SetCVar("cameraDistanceMaxZoomFactor", val) else SetCVar("cameraDistanceMaxZoomFactor", val) end
				_G[slider:GetName() .. "Text"]:SetText("Current: " .. round(val,1));
				if val > 2.0 then module:setOption("cameraDistanceMaxZoomFactor", val) else module:setOption("cameraDistanceMaxZoomFactor", nil) end
			end);
		end);
		optionsAddTooltip({"Camera Max Distance", "Changes how far out you can scroll the camera game view."})
	optionsEndFrame();

	-- Casting Bar options
	optionsAddBookmark("Casting Bar", "CastingBarHeading");
	optionsAddObject(-20,   17, "font#tl:5:%y#v:GameFontNormalLarge#Casting Bar#i:CastingBarHeading")
	optionsAddObject( -5,   26, "checkbutton#tl:10:%y#o:castingTimers#Display casting bar timers")
	if not CastingBarMixin then
		optionsAddObject(  6,   26, "checkbutton#tl:10:%y#o:castingbarEnabled#Use custom casting bar position")
		optionsBeginFrame(   0,    0, "collapsible#tl:0:%y#br:tr:0:%b#o:castingbarEnabled")
			optionsAddObject(  6,   26, "checkbutton#tl:40:%y#o:castingbarMovable#Unlock the casting bar")
		optionsEndFrame()
	end

	-- Chat options
	optionsAddBookmark("Chat Features", "ChatHeading");
	optionsAddObject(-20,   17, "font#tl:5:%y#v:GameFontNormalLarge#Chat#i:ChatHeading");
	optionsAddObject(-15, 1*13, "font#tl:15:%y#Chat Timestamps");
	optionsAddObject(-15, 2*13, "font#tl:15:%y#r#Change how timestamps appear in chat windows, overriding the default game setting#" .. textColor2 .. ":l");
	
	local currentTimestampButton;
	local function addTimestampButton(yOff, ySize, xOff, xSize, label, formatStr)
		optionsBeginFrame(yOff, ySize, "button#v:GameMenuButtonTemplate#tl:" .. xOff .. ":%y#s:" .. xSize .. ":%s#" .. label)
			optionsAddScript("onclick", function(self)
				CHAT_TIMESTAMP_FORMAT = formatStr
				if C_CVar and C_CVar.SetCVar then C_CVar.SetCVar("showTimestamps", formatStr or "none") else SetCVar("showTimestamps", formatStr or "none") end
				if (currentTimestampButton) then currentTimestampButton:GetFontString():SetTextColor(1,1,1) end
				currentTimestampButton = self; self:GetFontString():SetTextColor(1,1,0.5)
			end)
			optionsAddScript("onshow", function(self)
				if (CHAT_TIMESTAMP_FORMAT == formatStr) then self:GetFontString():SetTextColor(1,1,0.5); currentTimestampButton = self else self:GetFontString():SetTextColor(1,1,1) end
			end)
		optionsEndFrame();	
	end
	
	addTimestampButton(-5, 22,  120, 80, "None", nil);
	addTimestampButton(-5, 22,  30, 80, "03:27", "%I:%M ");
	addTimestampButton(22, 22, 120, 80, "03:27 -", "%I:%M - ");
	addTimestampButton(22, 22, 210, 80, "[03:27]", "[%I:%M] ");
	addTimestampButton(-5, 22,  30, 80, "03:27:32", "%I:%M:%S ");
	addTimestampButton(22, 22, 120, 80, "03:27:32 -", "%I:%M:%S - ");
	addTimestampButton(22, 22, 210, 80, "[03:27:32]", "[%I:%M:%S] ");
	addTimestampButton(-5, 22,  30, 80, "15:27", "%H:%M ");
	addTimestampButton(22, 22, 120, 80, "15:27 -", "%H:%M - ");
	addTimestampButton(22, 22, 210, 80, "[15:27]", "[%H:%M] ");
	addTimestampButton(-5, 22,  30, 80, "15:27:32", "%H:%M:%S ");
	addTimestampButton(22, 22, 120, 80, "15:27:32 -", "%H:%M:%S - ");
	addTimestampButton(22, 22, 210, 80, "[15:27:32]", "[%H:%M:%S] ");

	optionsAddObject( -2,   26, "checkbutton#tl:10:%y#o:chatArrows#Hide the chat buttons");
	if (module:getGameVersion() >= 8) then optionsAddObject(  6,   26, "checkbutton#tl:10:%y#o:friendsMicroButton#Hide the friends (social) button"); end
	optionsAddObject(-15,   15, "font#tl:13:%y#v:ChatFontNormal#Chat frame clamping:");
	optionsAddObject( 14,   20, "dropdown#tl:125:%y#s:140:%s#o:chatClamping#n:CTCoreDropdownClamp#Game default#Can move to edges#Can move off screen");
	optionsAddObject(-10,   26, "checkbutton#tl:10:%y#o:chatScrolling#Enable Ctrl and Shift keys when scrolling");
	optionsAddObject(-15, 1*13, "font#tl:15:%y#Chat frame input box");
	optionsAddObject( -5,   26, "checkbutton#tl:35:%y#o:chatEditHideBorder#Hide the frame texture of the input box");
	optionsAddObject(  6,   26, "checkbutton#tl:35:%y#o:chatEditHideFocus#Hide the focus texture of the input box");
	optionsAddObject( -2,   26, "checkbutton#tl:35:%y#o:chatEditMove#Move the input box to the top");
	optionsAddFrame( -10,   17, "slider#tl:75:%y#o:chatEditPosition:0#Position = <value>:0:100#0:100:1");
	optionsAddObject(-20, 1*13, "font#tl:15:%y#Chat frame text fading");
	optionsAddObject( -7,   26, "checkbutton#tl:35:%y#o:chatDisableFading#Disable fading");
	optionsAddObject(-17,   15, "font#tl:39:%y#Time visible:#" .. textColor1);
	optionsBeginFrame(  18,   17, "slider#tl:150:%y#o:chatTimeVisible:-5#:Off:10 min.#-5:600:5"); optionsAddScript("onvaluechanged", updateFunc); optionsAddScript("onload", updateFunc); optionsEndFrame();
	optionsAddObject(-23,   15, "font#tl:39:%y#Fade duration:#" .. textColor1);
	optionsBeginFrame(  18,   17, "slider#tl:150:%y#o:chatFadeDuration:-1#:Off:1 min.#-1:60:1"); optionsAddScript("onvaluechanged", updateFunc); optionsAddScript("onload", updateFunc); optionsEndFrame();

	optionsAddObject(-20, 1*13, "font#tl:15:%y#Chat frame opacity");
	for i, optTable in ipairs(module.optChatFrameOpacity) do
		local slideOffset = -20;
		for j, tbl in ipairs(optTable.sliders) do
			optionsAddObject(slideOffset,   15, "font#tl:39:%y#" .. tbl.label .. ":#" .. textColor1);
			optionsBeginFrame(  18,   17, "slider#tl:150:%y#o:" .. tbl.option .. ":" .. tbl.default .. "#:Off:1#-0.01:1:0.01"); optionsAddScript("onvaluechanged", updateFunc2); optionsAddScript("onload", updateFunc2); optionsEndFrame();
			slideOffset = -26;
		end
	end

	optionsAddObject(-20, 1*13, "font#tl:15:%y#Chat tab opacity");
	local headOffset = -10;
	for i, optTable in ipairs(module.optChatTabOpacity) do
		optionsAddObject(headOffset, 1*13, "font#tl:35:%y#" .. optTable.heading .. "#" .. textColor1);
		local slideOffset = -20;
		for j, tbl in ipairs(optTable.sliders) do
			optionsAddObject(slideOffset,   15, "font#tl:60:%y#" .. tbl.label .. ":#" .. textColor1);
			optionsBeginFrame(  18,   17, "slider#tl:150:%y#o:" .. tbl.option .. ":" .. tbl.default .. "#:Off:1#-0.01:1:0.01"); optionsAddScript("onvaluechanged", updateFunc2); optionsAddScript("onload", updateFunc2); optionsEndFrame();
			slideOffset = -26;
		end
		headOffset = -20;
	end

	optionsAddObject(-20, 1*13, "font#tl:15:%y#Chat frame resizing")
	if EditModeManagerFrame then optionsAddObject( -4, 3*13, "font#tl:35:%y#s:0:%s#r#These options only apply to secondary chat windows.#" .. textColor2 .. ":l") end
	optionsAddObject( -7,   26, "checkbutton#tl:35:%y#o:chatResizeEnabled2#Enable top left resize button")
	optionsAddObject(  6,   26, "checkbutton#tl:35:%y#o:chatResizeEnabled1#Enable top right resize button")
	optionsAddObject(  6,   26, "checkbutton#tl:35:%y#o:chatResizeEnabled3#Enable bottom left resize button")
	optionsAddObject(  6,   26, "checkbutton#tl:35:%y#o:chatResizeEnabled4:true#Enable bottom right resize button")
	optionsAddObject(  6,   26, "checkbutton#tl:35:%y#o:chatResizeMouseover#Show resize buttons on mouseover only")
	optionsAddObject(  6,   26, "checkbutton#tl:35:%y#o:chatMinMaxSize#Override default resize limits")

	optionsAddObject(-20, 1*13, "font#tl:15:%y#Sticky chat types");
	local cbOffset = -7; local num = #module.chatStickyTypes;
	for i = 1, num, 2 do
		local stickyInfo = module.chatStickyTypes[i]; optionsAddObject(cbOffset,   26, "checkbutton#tl:25:%y#o:chatSticky" .. stickyInfo.chatType .. ":" .. (ChatTypeInfo[stickyInfo.chatType].sticky == 1 and "true" or "false") .. "#" .. stickyInfo.label);
		if (i ~= num) then stickyInfo = module.chatStickyTypes[i+1]; optionsAddObject(26,   26, "checkbutton#tl:155:%y#o:chatSticky" .. stickyInfo.chatType .. ":" .. (ChatTypeInfo[stickyInfo.chatType].sticky == 1 and "true" or "false") .. "#" .. stickyInfo.label); end
		cbOffset = 6;
	end

	-- Duel options
	optionsAddBookmark("Duels", "DuelsHeading");
	optionsAddObject(-25,   17, "font#tl:5:%y#v:GameFontNormalLarge#Duels#i:DuelsHeading");
	optionsAddObject( -5,   26, "checkbutton#tl:10:%y#o:blockDuels#Block all duels");
	optionsAddObject(  6,   26, "checkbutton#tl:10:%y#o:blockDuelsMessage#Show message when a duel is blocked");

	-- Hide Gryphons
	if (not CT_BottomBar) then
		optionsAddBookmark("Hide Gryphons", "HideGryphonsHeading"); optionsAddObject(-20,   17, "font#tl:5:%y#v:GameFontNormalLarge#Hide Gryphons#iHideGryphonsHeading");
		optionsAddObject( -5,   26, "checkbutton#tl:10:%y#i:hideGryphons#o:hideGryphons#Hide the Main Bar gryphons");
	else
		optionsAddObject(-20,   17, "font#tl:5:%y#v:GameFontNormalLarge#Hide Gryphons#" .. textColor2 .. ":l");
	end

	-- LossOfControlFrame
	if (LossOfControlFrame) then
		optionsAddBookmark("Loss of Control", "LossOfControlFrameHeading"); optionsAddObject(-20,   17, "font#tl:5:%y#v:GameFontNormalLarge#Loss of Control#i:LossOfControlHeading");
		optionsAddObject( -5,   26, "checkbutton#tl:10:%y#o:showLossOfControlFrame:true#Show the alert");
		optionsBeginFrame(  6,   26, "checkbutton#tl:40:%y#o:moveLossOfControlFrame#Display in a custom location"); optionsAddTooltip({"Display in a custom location", "Move to anywhere on the screen"}); optionsEndFrame()
		optionsBeginFrame(  6,   26, "checkbutton#tl:40:%y#o:dragLossOfControlFrame#Show the dragging anchor"); optionsAddTooltip({"Show the dragging anchor", "Show anchor to drag into a custom position"}); optionsEndFrame()
	end

	-- Merchant options
	optionsAddBookmark("Merchant", "MerchantHeading"); optionsAddObject(-20,   17, "font#tl:5:%y#v:GameFontNormalLarge#Merchant#i:MerchantHeading");
	optionsAddObject( -5,   26, "checkbutton#tl:10:%y#o:merchantAltClickItem:true#Alt click a merchant's item to buy a stack");

	-- Minimap Options
	optionsAddBookmark("Minimap", "MinimapHeading"); optionsAddObject(-20,   17, "font#tl:5:%y#v:GameFontNormalLarge#Minimap #i:MinimapHeading");
	optionsAddObject( -5,   26, "checkbutton#tl:10:%y#o:hideWorldMap#Hide the World Map minimap button");
	optionsAddObject(  6,   26, "checkbutton#tl:10:%y#o:minimapIcon:" .. (module:getGameVersion() < 10 and "true" or "false") .. "#Show the CTMod minimap button");
	optionsBeginFrame(   0,   30, "button#t:0:%y#s:180:%s#n:CT_Core_ResetCTModPosition_Button#v:GameMenuButtonTemplate#Reset CTMod position"); optionsAddScript("onclick", function(self) minimapResetPosition(); end); optionsEndFrame();

	-- Quests
	optionsAddBookmark("Quests", "QuestsHeading"); optionsAddObject(-20,   17, "font#tl:5:%y#v:GameFontNormalLarge#Quests#i:QuestsHeading");
	optionsAddObject(-20, 1*13, "font#tl:15:%y#Movable Objectives Tracker#i:MovableObjectivesHeading");
	if EditModeManagerFrame then
		optionsAddFrame( -14,  24, "slider#tl:55:%y#s:165:15#o:watchframeModernWidth:300#Tracker width = <value>#180:600:10")
		optionsAddFrame( -10,  24, "slider#tl:55:%y#s:165:15#o:watchframeModernHeight:420#Tracker height = <value>#160:1600:20")
		optionsAddFrame( -10,  24, "slider#tl:55:%y#s:165:15#n:CTCore_QuestTextPaddingSlider#o:watchframeQuestTextPadding:1#Quest text padding = <value>#0:16:1")
		optionsAddFrame( -10,  24, "slider#tl:55:%y#s:165:15#n:CTCore_ZoneTextSizeSlider#o:watchframeZoneTextSize:12#Zone text size = <value> pt#8:32:1")
		optionsAddFrame( -10,  24, "slider#tl:55:%y#s:165:15#n:CTCore_QuestTitleTextSizeSlider#o:watchframeQuestTitleTextSize:12#Quest title text size = <value> pt#8:32:1")
		optionsAddFrame( -10,  24, "slider#tl:55:%y#s:165:15#n:CTCore_ObjectiveTextSizeSlider#o:watchframeObjectiveTextSize:11#Objective text size = <value> pt#8:32:1")
		optionsAddFrame( -10,  24, "slider#tl:55:%y#s:165:15#n:CTCore_ObjectiveBulletSizeSlider#o:watchframeObjectiveBulletSize:24#Objective bullet size = <value> pt#8:32:1")
		local customGradientDefaults = {
			{189/255, 235/255, 255/255}, -- light blue
			{121/255, 200/255, 242/255},
			{56/255, 139/255, 203/255},
			{18/255, 59/255, 120/255}, -- dark blue
		};
		addTrackerColorModeDropdown("watchframeObjectiveBulletGradient", "Objective bullet color", true);
		addTrackerCustomGradientSwatches("watchframeObjectiveBulletCustomColor", "Custom bullet gradient colors:", customGradientDefaults);
		addTrackerBulletGradientPreview();
		addTrackerColorModeDropdown("watchframeProgressBarGradient", "Progress bar color", true);
		addTrackerCustomGradientSwatches("watchframeProgressBarCustomColor", "Custom progress bar gradient colors:", customGradientDefaults);
		addTrackerProgressGradientPreview();
		optionsAddObject(-18,   15, "font#tl:39:%y#v:ChatFontNormal#Tracker background:")
		optionsBeginFrame(-6,   24, "frame#tl:55:%y#s:165:%s");
			addMediaDropdown("CTCoreDropdownTrackerBg", "watchframeModernBackground", builtinBackgrounds, "background", true);
		optionsEndFrame();
		-- Match the tooltip's RGB-only CT_Library color swatch, with a
		-- separate opacity slider so brightness and transparency are independent.
		optionsAddObject(-10,   16, "colorswatch#tl:39:%y#s:16:16#o:watchframeModernBackdropColor:0.25,0.25,0.25,1")
		optionsAddObject( 14,   15, "font#tl:64:%y#v:ChatFontNormal#Solid background color")
		optionsAddFrame(-18,   24, "slider#tl:55:%y#s:165:15#o:watchframeModernBackdropOpacity:72#Backdrop opacity = <value>%:0%:100%#0:100:1")
		addTrackerBooleanDropdown("watchframeModernHideBorder", "Tracker border", "Shown", "Hidden", false, false);
		optionsAddObject(-10,   15, "font#tl:39:%y#v:ChatFontNormal#Tracker direction:")
		optionsBeginFrame(-6,   24, "frame#tl:55:%y#s:165:%s");
			addTrackerDirectionDropdown();
			optionsAddTooltip({"Tracker direction", "Downward: title bar at the top. Upward: title bar at the bottom and the height slider sets the maximum height. The first quest stays nearest the title bar."});
		optionsEndFrame();
		optionsAddObject(-10,   15, "font#tl:39:%y#v:ChatFontNormal#Quest item position:")
		optionsBeginFrame(-6,   24, "frame#tl:55:%y#s:165:%s");
			addQuestItemPositionDropdown();
		optionsEndFrame();
		addTrackerBooleanDropdown("watchframeShowQuestDisclosure", "Individual quest expand/collapse buttons", "Shown", "Hidden", true, true);
		addTrackerBooleanDropdown("watchframeShowCollapseQuests", "Collapse quests checkbox", "Shown", "Hidden", true, true);
		optionsAddObject(-10, 15, "font#tl:39:%y#v:ChatFontNormal#Collapse quests window height:");
		optionsBeginFrame(-6, 24, "frame#tl:55:%y#s:165:%s");
			addOptionsChoiceDropdown("CTCoreDropdown_watchframeCollapseResizeMode", { "Default", "Grow / Shrink", "Keep Height" },
				function()
					local mode = module:getOption("watchframeCollapseResizeMode");
					return mode == "Grow / Shrink" and 2 or (mode == "Keep Height" and 3 or 1);
				end,
				function(index)
					module:setOption("watchframeCollapseResizeMode", index == 2 and "Grow / Shrink" or (index == 3 and "Keep Height" or "Default"));
				end);
			optionsAddTooltip({"Collapse quests window height", "Grow / Shrink fits the quest titles when the Collapse quests checkbox is checked. Keep Height retains the previous expanded height. Default preserves the existing tracker direction behavior."});
		optionsEndFrame();
		addTrackerBooleanDropdown("watchframeShowTrackerToggle", "Whole-tracker expand/collapse button", "Shown", "Hidden", true, true);
		addTrackerBooleanDropdown("watchframeShowQuestControlTooltip", "Quest control tooltip", "Show", "Hide", true, true, "Show or hide the mouse-over quest controls popup. Quest clicks still work.");
		addTrackerBooleanDropdown("watchframeSortByZone", "Sort quests by zone (current zone first)", "Enabled", "Disabled", true, true);
		addTrackerBooleanDropdown("watchframePinTrackedQuest", "Tracked quest first (nearest title bar)", "Enabled", "Disabled", true, true);
		addTrackerBooleanDropdown("watchframeAutoTrackNewestAcceptedQuest", "Auto-track most recently accepted quest", "Enabled", "Disabled", true, true, "Enabled automatically watches and selects each newly accepted quest. With Tracked quest first enabled, it moves to the pinned position nearest the title bar. Existing watched quests remain in the list.");
		addTrackerBooleanDropdown("watchframeModernLocked", "Tracker lock", "Locked", "Unlocked", true, true);
		addTrackerBooleanDropdown("watchframeModernClamped", "Tracker screen clamping", "Enabled", "Disabled", true, false, "Enabled keeps the tracker on screen. Disabled allows it to be moved offscreen.");
		addTrackerSoundDropdown("watchframeSoundObjectiveChanged", "Objective changed sound");
		addTrackerSoundDropdown("watchframeSoundObjectiveComplete", "Objective complete sound");
		addTrackerSoundDropdown("watchframeSoundQuestComplete", "Quest completion sound");
		addTrackerSoundDropdown("watchframeSoundQuestStarter", "Quest-starting item sound");
		addTrackerBooleanDropdown("watchframeHideInCombat", "Tracker during combat", "Hide", "Show", true, true, "Hide the normal tracker during combat, leaving quest items and progress bars at its anchor.");
		optionsBeginFrame(-6,  208, "frame#tl:40:%y#s:250:%s#i:CTTrackerGuideWrapper");
			addTrackerOptionsGuide();
		optionsEndFrame();
	else
		optionsAddObject( -5,   26, "checkbutton#tl:10:%y#i:watchframeEnabled#o:watchframeEnabled#Enable these options");
		optionsAddObject(  4,   26, "checkbutton#tl:40:%y#i:watchframeLocked#o:watchframeLocked:true#Lock the game's Objectives window");
		optionsAddObject(  6,   26, "checkbutton#tl:40:%y#i:watchframeShowTooltip#o:watchframeShowTooltip:true#Show drag and resize tooltips");
		optionsAddObject(  6,   26, "checkbutton#tl:40:%y#i:watchframeClamped#o:watchframeClamped:true#Keep the window on screen");
		optionsAddObject(  6,   26, "checkbutton#tl:40:%y#i:watchframeShowBorder#o:watchframeShowBorder#Show the border");
		optionsAddObject(  0,   16, "colorswatch#tl:45:%y#s:16:%s#o:watchframeBackground:0,0,0,0#true");
		optionsBeginFrame( -10,   30, "button#t:0:%y#s:180:%s#n:CT_Core_ResetObjectivesPosition_Button#v:GameMenuButtonTemplate#Reset window position"); optionsAddScript("onclick", function(self) module.resetWatchFramePosition(); end); optionsEndFrame();
		optionsAddFrame( -14,   17, "slider#tl:75:%y#n:CTCoreWatchFrameScaleSlider#o:CTCore_WatchFrameScale:100#Font Size = <value>%:90%:110%#90:110:5");
		optionsAddObject( -10,  26, "checkbutton#tl:40:%y#i:watchframeChangeWidth#o:watchframeChangeWidth#Can change width of window");
	end
	
	optionsAddObject(-20, 1*13, "font#tl:15:%y#Quest Log");
	if not EditModeManagerFrame and module:getGameVersion() < 10 then
		optionsBeginFrame(-5,   26, "checkbutton#tl:10:%y#o:questLevels:" .. (module:getGameVersion() < 7 and "true" or "false") .. "#Display quest levels in the Quest Log#i:QuestLogHeading");
			optionsAddScript("onenter", function(button) module:displayTooltip(button, {"Adds level tags to quest log titles"}, "ANCHOR_RIGHT",30,0); end);
		optionsEndFrame();
	elseif EditModeManagerFrame then
		addTrackerBooleanDropdown("questLevels", "Quest levels (difficulty color)", "Show", "Hide", true, false, "Shows colored quest level tags on the objective tracker.", "QuestLogHeading");
		addTrackerColorModeDropdown("watchframeQuestLevelGradient", "Quest level color", false);
		addTrackerCustomGradientSwatches("watchframeQuestLevelCustomColor", "Custom quest level gradient colors:", {
			{189/255, 235/255, 255/255}, {121/255, 200/255, 242/255},
			{56/255, 139/255, 203/255}, {18/255, 59/255, 120/255},
		});
		optionsAddObject(-8, 15, "font#tl:39:%y#v:ChatFontNormal#Quest level preview:");
		optionsBeginFrame(-4, 31, "frame#tl:39:%y#s:240:%s");
			optionsAddScript("onload", function(frame)
				frame.ctQuestLevelPreviewLabels = frame.ctQuestLevelPreviewLabels or {};
				for i, caption in ipairs({"Trivial", "Easy", "Equal", "Hard", "Very hard"}) do
					if not frame.ctQuestLevelPreviewLabels[i] then
						local label = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal");
						label:SetPoint("TOP", frame, "TOPLEFT", (i - 0.5) * 48, 0);
						label:SetJustifyH("CENTER");
						frame.ctQuestLevelPreviewLabels[i] = label;
						local description = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
						description:SetPoint("TOP", label, "BOTTOM", 0, -2);
						description:SetTextColor(0.65, 0.65, 0.65);
						description:SetText(caption);
					end
				end
				module.refreshQuestLevelGradientPreview = function()
					if not module.getTrackerQuestLevelPreview then return end
					local labels = module.getTrackerQuestLevelPreview();
					for i, label in ipairs(frame.ctQuestLevelPreviewLabels) do
						label:SetText(labels[i] or "");
					end
				end;
				module.refreshQuestLevelGradientPreview();
			end);
			optionsAddScript("onshow", function()
				if module.refreshQuestLevelGradientPreview then module.refreshQuestLevelGradientPreview(); end
			end);
		optionsEndFrame();
	else
		optionsAddObject( -10, 13, "font#t:0:%y#Quest levels only shown in classic#0.6:0.6:0.6")
	end

	-- Regen Rates
	local function regenSubOptions(button)
		if (button:GetChecked()) then CTCoreTickModLockCheckButton:SetAlpha(1); CTCoreTickModFormatLabel:SetAlpha(1); CTCoreDropdown1:SetAlpha(1); else CTCoreTickModLockCheckButton:SetAlpha(0.5); CTCoreTickModFormatLabel:SetAlpha(0.5); CTCoreDropdown1:SetAlpha(0.5); end
	end
	optionsAddBookmark("Regen Tracker", "RegenTrackerHeading"); optionsAddObject(-20,   17, "font#tl:5:%y#v:GameFontNormalLarge#Regen Rate Tracker#i:RegenTrackerHeading");
	optionsBeginFrame( 0,   26, "checkbutton#tl:10:%y#o:tickMod#Display health/mana regeneration rates"); optionsAddScript("onload", function(button) button:HookScript("OnClick", regenSubOptions); end); optionsAddScript("onshow", regenSubOptions); optionsEndFrame();
	optionsAddObject( -2,   14, "font#tl:43:%y#v:ChatFontNormal#n:CTCoreTickModFormatLabel#Format:");
	optionsAddObject( 14,   20, "dropdown#tl:100:%y#s:125:%s#o:tickModFormat#n:CTCoreDropdown1#Health - Mana#HP/Tick - MP/Tick#HP - MP");
	optionsAddObject(  4,   26, "checkbutton#tl:40:%y#o:tickModLock#n:CTCoreTickModLockCheckButton#Lock the regen tracker");
	
	-- Tooltip Relocation
	local tooltipOptionsObjects = {}; local tooltipOptionsValue = nil;
	optionsAddBookmark("Tooltip", "TooltipHeading"); optionsAddObject(-20,   17, "font#tl:5:%y#v:GameFontNormalLarge#Custom Tooltip#i:TooltipHeading");
	optionsAddObject(-15,   15, "font#tl:15:%y#v:ChatFontNormal#Tooltip location:");
	optionsBeginFrame(14,   20, "dropdown#tl:110:%y#s:125:%s#o:tooltipRelocation#n:CTCoreDropdownTooltipRelocation#Default#On Mouse (stationary)#On Anchor#On Mouse (following)");
		optionsAddScript("onupdate", function(self)
			if not UIDropDownMenu_GetSelectedValue then return end
			local value = UIDropDownMenu_GetSelectedValue(self);
			if (value and value ~= tooltipOptionsValue) then
				tooltipOptionsValue = value;
				for key, table in pairs(tooltipOptionsObjects) do
					if table[value] then
						if table.dropdown then table.dropdown:Show(); end; if table.button then table.button:Show(); end; if table.text1 then table.text1:Show(); end; if table.text2 then table.text2:Show(); end; if table.text3 then table.text3:Show(); end; if table.text4 then table.text4:Show(); end
					else
						if table.dropdown then table.dropdown:Hide(); end; if table.button then table.button:Hide(); end; if table.text1 then table.text1:Hide(); end; if table.text2 then table.text2:Hide(); end; if table.text3 then table.text3:Hide(); end; if table.text4 then table.text4:Hide(); end
					end
				end
			end
		end);
	optionsEndFrame();
	optionsAddObject( -6,   15, "font#tl:33:%y#v:ChatFontNormal#n:CTCoreTooltipAnchorDirectionLabel#Direction:");
	optionsBeginFrame(14,   20, "dropdown#tl:110:%y#s:125:%s#o:tooltipAnchor:5#n:CTCoreDropdownTooltipAnchor#Top right#Top left#Bottom right#Bottom left#Top#Bottom"); optionsAddScript("onload", function(self) tinsert(tooltipOptionsObjects, { ["dropdown"] = self; ["text1"] = CTCoreTooltipAnchorDirectionLabel; [3] = true; }) end); optionsEndFrame();
	optionsAddObject( -6,   15, "font#tl:33:%y#v:ChatFontNormal#Health bar:");
	optionsAddObject( 14,   20, "dropdown#tl:110:%y#s:125:%s#n:CTCoreDropdownTooltipBarPos#o:tooltipBarPosition:1#Bottom#Top");
	optionsBeginFrame( -5,  26, "checkbutton#tl:30:%y#o:tooltipAnchorUnlock#n:CTCoreCheckboxTooltipAnchorUnlock#Unlock the anchor"); optionsAddScript("onload", function(self) tinsert(tooltipOptionsObjects, { ["button"] = self; ["text1"] = self.text; [3] = true; }) end); optionsEndFrame();
	optionsAddObject(  50,  15, "font#tl:39:%y#n:CTCoreTooltipDistanceDescript#Distance from cursor:#" .. textColor1);
	optionsBeginFrame(-10,  17, "slider#tl:75:%y#n:CTCoreTooltipDistance#o:tooltipDistance:0#Distance = <value>:Near:Far#0:60:1"); optionsAddScript("onload", function(self) tinsert(tooltipOptionsObjects, { ["button"] = self; ["text1"] = CTCoreTooltipDistanceText; ["text2"] = CTCoreTooltipDistanceLow; ["text3"] = CTCoreTooltipDistanceHight; ["text4"] = CTCoreTooltipDistanceDescript; [2] = true; [4] = true; }) end); optionsEndFrame();
	optionsBeginFrame( -5,  26, "checkbutton#tl:30:%y#o:tooltipDisableFade#Hide tooltip when game starts to fade it"); optionsAddScript("onload", function(self) tinsert(tooltipOptionsObjects, { ["button"] = self; ["text1"] = self.text; [1] = true; [2] = true; [3] = true; }) end); optionsEndFrame();

	-- Tooltip appearance
	optionsAddObject(-15,   15, "font#tl:39:%y#Tooltip opacity:#" .. textColor1);
	optionsBeginFrame(-12,  15, "slider#tl:55:%y#s:165:%s#n:CTCore_TooltipAlphaSlider#Opacity = <value>:0%:100%#0:1.0:0");
		optionsAddScript("onload", function(slider)
			local val = max(module:getOption("tooltipAlpha") or 1, 0);
			slider.ready = false;
			slider:SetValue(val);
			_G[slider:GetName() .. "Text"]:SetText("Opacity: " .. floor(val * 100) .. "%");
			slider.ready = true;
		end);
		optionsAddScript("onvaluechanged", function(slider, value)
			local val = max(floor((value or slider:GetValue()) * 100) / 100, 0);
			_G[slider:GetName() .. "Text"]:SetText("Opacity: " .. floor(val * 100) .. "%");
			if (slider.ready) then
				module:setOption("tooltipAlpha", val);
			end
		end);
	optionsEndFrame();

	optionsAddObject(-18,   15, "font#tl:39:%y#Tooltip experience bar texture:#" .. textColor1);
	optionsBeginFrame(-6,   24, "frame#tl:55:%y#s:165:%s");
		addMediaDropdown("CTCoreDropdownTooltipBar", "tooltipBar", builtinBars, "statusbar");
	optionsEndFrame();

	optionsAddObject(-18,   15, "font#tl:39:%y#Tooltip background:#" .. textColor1);
	optionsBeginFrame(-6,   24, "frame#tl:55:%y#s:165:%s");
		addMediaDropdown("CTCoreDropdownTooltipBg", "tooltipBg", builtinBackgrounds, "background");
	optionsEndFrame();

	-- CT_Library's own colorswatch object, rather than a hand-built button: it
	-- already drives ColorPickerFrame (both the modern and the legacy API),
	-- raises it above the control panel, and saves the value as {r,g,b,a}.
	-- Swatch first, label after it with a +14 offset, as the other modules do.
	-- The default is deliberately a mid grey rather than the near-black that suits
	-- a tooltip: ColorPickerFrame opens at the current colour's HSV *value*, so a
	-- 0.09 default pins brightness at 9% and every hue the player picks comes back
	-- looking black.  No trailing "#true" here -- opacity is the separate tooltip
	-- opacity slider's job, and only components 1-3 are read.
	optionsAddObject(-10,   16, "colorswatch#tl:39:%y#s:16:16#o:tooltipBgColor:0.25,0.25,0.25,1");
	optionsAddObject( 14,   15, "font#tl:64:%y#v:ChatFontNormal#Solid background colour");

	-- Trading options
	optionsAddBookmark("Trading", "TradingHeading"); optionsAddObject(-20,   17, "font#tl:5:%y#v:GameFontNormalLarge#Trading#i:TradingHeading");
	optionsAddObject( -5,   26, "checkbutton#tl:10:%y#o:tradeAltClickOpen#Alt left-click an item to open trade with target");
	optionsAddObject(  6,   26, "checkbutton#tl:10:%y#o:tradeAltClickAdd#Alt left-click to add an item to the trade window");
	optionsAddObject( -5,   26, "checkbutton#tl:10:%y#o:blockBankTrades#Block trades while using bank or guild bank");

	-- Reset Options
	optionsAddBookmark("Reset All", "ResetFrame"); optionsAddFromTemplate(-20, 0, "frame#tl:0:%y#br:tr:0:%b#i:ResetFrame", "ResetTemplate")

	if EditModeManagerFrame then optionsAddScript("onload", installTrackerGuideResize); end

	return "frame#all", optionsGetData();
end

--------------------------------------------
-- Options dropdown interaction

function module:externalDropDown_Initialize(level, addButtonFunc)
	addButtonFunc = addButtonFunc or UIDropDownMenu_AddButton
	level = level or UIDROPDOWNMENU_MENU_LEVEL
	local info = { }; info.text = "CT_Core"; info.isTitle = 1; info.justifyH = "CENTER"; info.notCheckable = 1; addButtonFunc(info, level);
	
	if (not bookmarks) then module:frame(); end
	
	for __, item in ipairs(bookmarks) do
		info = { }; info.text = item.title; info.notCheckable = 1;
		info.func = function()
			module:showModuleOptions();
			local obj = module.frame and module.frame[item.obj]
			if (obj) then
				local yOff = select(5, obj:GetPoint(1))
				if (yOff and CT_LibraryOptionsScrollFrameScrollBar) then CT_LibraryOptionsScrollFrameScrollBar:SetValue(-yOff); end
			end
		end
		addButtonFunc(info, level);
	end
end