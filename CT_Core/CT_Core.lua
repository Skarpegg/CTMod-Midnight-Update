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

-- Shared by the existing section bookmarks.
local function showOptionsSection(section)
	module:showModuleOptions();
	local frame = module.frame;
	local obj = type(frame) == "table" and frame[section];
	if (obj) then
		local yOff = select(5, obj:GetPoint(1));
		if (yOff and CT_LibraryOptionsScrollFrameScrollBar) then
			CT_LibraryOptionsScrollFrameScrollBar:SetValue(-yOff);
		end
	end
end

--------------------------------------------
-- Tooltip appearance
--
-- Opacity, background and status bar skinning, contributed by raineday (issue #9).
--
-- LibSharedMedia is used when some other addon provides it, but is deliberately
-- not required and not bundled: without it we offer the built-in textures below.

local LSM = LibStub and LibStub("LibSharedMedia-3.0", true);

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

local function isDefaultMedia(name, key)
	key = key or mediaKey(name);
	return key == "" or key == "default" or key == "none";
end

local function getBackgroundMediaProvider()
	return (LibStub and LibStub("LibSharedMedia-3.0", true)) or LSM;
end

-- Keep the original lookup order: exact background, trimmed background,
-- exact status bar, loose name matches, then the built-in catalogue.
local function findBackgroundPath(name, key, shared)
	if shared then
		local path = shared:Fetch("background", name, true);
		if not path then
			local trimmed = strtrim(name);
			if trimmed ~= name then path = shared:Fetch("background", trimmed, true); end
		end
		path = path or shared:Fetch("statusbar", name, true);
		if path and path ~= "" and path ~= "None" then return path; end
		for _, mediaType in ipairs({ "background", "statusbar" }) do
			local tbl = shared:HashTable(mediaType);
			if tbl then
				for k, v in pairs(tbl) do
					if v and v ~= "" and v ~= "None" and mediaKey(k) == key then
						return v;
					end
				end
			end
		end
	end
	return builtinLookup(builtinBackgrounds, name);
end

-- The native tooltip retains its own existing paint-cache lifecycle.
local function getTooltipBgPath(name)
	local key = mediaKey(name);
	if isDefaultMedia(name, key) then return nil end
	return findBackgroundPath(name, key, getBackgroundMediaProvider());
end

-- Some background textures are flat, near-white tiles meant to be coloured by
-- whoever draws them -- UI-Tooltip-Background is one, which is why drawing it
-- untinted gives a pale grey box instead of a tooltip.  Pictorial textures
-- (parchment and the like) carry their own colour and must be left alone.
local function getTooltipBgTint(name, key)
	key = key or mediaKey(name);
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

-- Shared background media access for CT_Tracker. Keep one selected path,
-- including a missing path, rather than storing every media entry. The
-- tracker's colors and the native tooltip's paint cache remain independent.
local trackerBackgroundCache = { cacheable = true };
local function invalidateTrackerBackground(_, mediaType)
	if mediaType == nil or mediaType == "background" or mediaType == "statusbar" then
		trackerBackgroundCache.name = nil;
		trackerBackgroundCache.path = nil;
	end
end

local function updateTrackerBackgroundProvider(shared)
	local cache = trackerBackgroundCache;
	local register = shared and shared.RegisterCallback;
	local fetch = shared and shared.Fetch;
	local hash = shared and shared.HashTable;
	if cache.provider == shared and cache.register == register
		and cache.fetch == fetch and cache.hash == hash then return end

	-- Use a separate callback receiver; do not interfere with CT_Core's
	-- own event registrations. Rebind if the library changes or upgrades.
	local previous = cache.provider;
	if previous and type(previous.UnregisterCallback) == "function" then
		pcall(previous.UnregisterCallback, cache, "LibSharedMedia_Registered");
		pcall(previous.UnregisterCallback, cache, "LibSharedMedia_SetGlobal");
	end
	invalidateTrackerBackground();
	cache.provider, cache.register, cache.fetch, cache.hash = shared, register, fetch, hash;
	cache.cacheable = not shared;
	if type(register) == "function" then
		local okRegistered, registered = pcall(register, cache, "LibSharedMedia_Registered", invalidateTrackerBackground);
		local okGlobal, global = pcall(register, cache, "LibSharedMedia_SetGlobal", invalidateTrackerBackground);
		-- A provider without working change notifications must not retain
		-- a stale positive or negative lookup across updates.
		cache.cacheable = okRegistered and registered ~= false and okGlobal and global ~= false;
	end
end

function module:getBackgroundMediaChoices(includeBuiltins)
    -- Always rebuild from the live catalogue when the menu opens.
    invalidateTrackerBackground();
    local shared = LibStub and LibStub("LibSharedMedia-3.0", true);
    local list = (includeBuiltins or not shared) and builtinList(builtinBackgrounds) or {"Default"};
    local seen = {};
    for _, name in ipairs(list) do seen[mediaKey(name)] = true end
    if shared then
        for _, name in ipairs(shared:List("background") or {}) do
            local key = mediaKey(name);
            if not seen[key] then seen[key] = true; tinsert(list, name); end
        end
    end
    return list;
end

function module:resolveBackgroundMedia(name)
	local key = mediaKey(name);
	if isDefaultMedia(name, key) then return nil, 1, 1, 1 end
	local shared = getBackgroundMediaProvider();
	updateTrackerBackgroundProvider(shared);
	local cache = trackerBackgroundCache;
	-- Use the original name, not its normalized alias, as the cache key.
	-- Distinct exact LSM names can legitimately refer to different textures.
	local path;
	if cache.cacheable and cache.name == name then
		path = cache.path;
	else
		path = findBackgroundPath(name, key, shared);
		if cache.cacheable then cache.name, cache.path = name, path; end
	end
	-- Tint is intentionally live, never part of the path cache.
	local r, g, b = getTooltipBgTint(name, key);
	return path, r, g, b;
end

local function getTooltipBarPath(name)
	if (isDefaultMedia(name)) then
		return nil;
	end
	if (LSM) then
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

local function paintTooltipCenter(center, bgPath, bgName, alpha, isAtlas)
	rememberTooltipCenter(center);
	if isAtlas then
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

local tooltipMediaCache;
local function applyTooltipAlpha(tip)
	-- Never touch a frame we did not hook ourselves.  Several callers reach this
	-- indirectly (script hooks, SharedTooltip_SetBackdropStyle), and painting a
	-- frame once leaves a texture on it that nothing will ever clean up again.
	if (not tip or not tip.ctTooltipSkinHooked) then return; end
	local alpha = module:getOption("tooltipAlpha") or 1;
	local bgName = module:getOption("tooltipBg") or "Default";
	local barName = module:getOption("tooltipBar") or "Default";
	local media = tooltipMediaCache;
	if not media or media.bgName ~= bgName or media.barName ~= barName then
		local bgPath = getTooltipBgPath(bgName);
		media = {bgName=bgName, barName=barName, bgPath=bgPath, barPath=getTooltipBarPath(barName),
			isAtlas=type(bgPath) == "string" and C_Texture and C_Texture.GetAtlasInfo and not not C_Texture.GetAtlasInfo(bgPath)};
		tooltipMediaCache = media;
	end
	local bgPath, barPath = media.bgPath, media.barPath;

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
				paintTooltipCenter(center, bgPath, bgName, alpha, media.isAtlas);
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
local function queueTooltipPaint(tip)
	if tip.ctTooltipPaintPending then return end
	if C_Timer and C_Timer.After then
		tip.ctTooltipPaintPending = true;
		C_Timer.After(0, function()
			tip.ctTooltipPaintPending = nil;
			if tip:IsShown() then applyTooltipAlpha(tip); end
		end);
	else applyTooltipAlpha(tip); end
end
local function updateTooltipAppearance()
	tooltipMediaCache = nil;
	for _, name in ipairs(skinnableTooltipNames) do
		local tip = _G[name];
		if (tip and tip.HookScript) then
			-- mark first: applyTooltipAlpha refuses to paint an unmarked frame
			if (not tip.ctTooltipSkinHooked) then
				tip.ctTooltipSkinHooked = true;
				tip:HookScript("OnShow", function(self)
					-- Media providers may load after CT_Core. Resolve again on show.
					tooltipMediaCache = nil;
					applyTooltipAlpha(self);
					queueTooltipPaint(self);
				end);
				tip:HookScript("OnSizeChanged", function(self)
					if self:IsShown() then queueTooltipPaint(self); end
				end);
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
				tooltipMediaCache = nil;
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

function module:update(optName, value, interactive)
	self:modupdate(optName, value)
	self:chatupdate(optName, value)
	if optName == "minimapIcon" then showMinimap(value) end
	if tooltipAppearanceOptions[optName] then
		if interactive and C_Timer and C_Timer.After then
			if not self.ctTooltipOptionPending then
				self.ctTooltipOptionPending = true;
				C_Timer.After(0, function()
					self.ctTooltipOptionPending = nil;
					updateTooltipAppearance();
				end);
			end
		else updateTooltipAppearance(); end
	end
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

	-- Classic quest options remain part of Core. The modern objectives
	-- tracker has its own CT_Tracker panel and saved-variable profile.
	if not EditModeManagerFrame then
		optionsAddBookmark("Quests", "QuestsHeading");
		optionsAddObject(-20, 17, "font#tl:5:%y#v:GameFontNormalLarge#Quests#i:QuestsHeading");
		optionsAddObject(-20, 1*13, "font#tl:15:%y#Movable Objectives Tracker#i:MovableObjectivesHeading");
		optionsAddObject( -5,   26, "checkbutton#tl:10:%y#i:watchframeEnabled#o:watchframeEnabled#Enable these options");
		optionsAddObject(  4,   26, "checkbutton#tl:40:%y#i:watchframeLocked#o:watchframeLocked:true#Lock the game's Objectives window");
		optionsAddObject(  6,   26, "checkbutton#tl:40:%y#i:watchframeShowTooltip#o:watchframeShowTooltip:true#Show drag and resize tooltips");
		optionsAddObject(  6,   26, "checkbutton#tl:40:%y#i:watchframeClamped#o:watchframeClamped:true#Keep the window on screen");
		optionsAddObject(  6,   26, "checkbutton#tl:40:%y#i:watchframeShowBorder#o:watchframeShowBorder#Show the border");
		optionsAddObject(  0,   16, "colorswatch#tl:45:%y#s:16:%s#o:watchframeBackground:0,0,0,0#true");
		optionsBeginFrame( -10,   30, "button#t:0:%y#s:180:%s#n:CT_Core_ResetObjectivesPosition_Button#v:GameMenuButtonTemplate#Reset window position"); optionsAddScript("onclick", function(self) module.resetWatchFramePosition(); end); optionsEndFrame();
		optionsAddFrame( -14,   17, "slider#tl:75:%y#n:CTCoreWatchFrameScaleSlider#o:CTCore_WatchFrameScale:100#Font Size = <value>%:90%:110%#90:110:5");
		optionsAddObject( -10,  26, "checkbutton#tl:40:%y#i:watchframeChangeWidth#o:watchframeChangeWidth#Can change width of window");

		optionsAddObject(-20, 1*13, "font#tl:15:%y#Quest Log");
		if module:getGameVersion() < 10 then
			optionsBeginFrame(-5,   26, "checkbutton#tl:10:%y#o:questLevels:" .. (module:getGameVersion() < 7 and "true" or "false") .. "#Display quest levels in the Quest Log#i:QuestLogHeading");
				optionsAddScript("onenter", function(button) module:displayTooltip(button, {"Adds level tags to quest log titles"}, "ANCHOR_RIGHT",30,0); end);
			optionsEndFrame();
		else
			optionsAddObject( -10, 13, "font#t:0:%y#Quest levels only shown in classic#0.6:0.6:0.6")
		end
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

	-- Texture pickers.  These are hand-built UIDropDownMenu frames rather than
	-- CT_Library's declarative "dropdown#..." objects because the list is not
	-- known until run time: it comes from LibSharedMedia when another addon
	-- supplies it, and from builtinList() otherwise.
	local function addMediaDropdown(frameName, optionName, mediaTable, lsmType)
		optionsAddScript("onload", function(frame)
			-- reuse the frame if onload runs again, rather than orphaning the
			-- old one and stealing its global name
			local dd = _G[frameName] or CreateFrame("Frame", frameName, frame, "UIDropDownMenuTemplate");
			dd:SetParent(frame);
			dd:ClearAllPoints();
			dd:SetPoint("TOPLEFT", frame, "TOPLEFT", -16, 2);
			if (UIDropDownMenu_SetWidth) then
				UIDropDownMenu_SetWidth(dd, 150);
			end

			local function getList()
				if (LSM) then
					local list = { "Default" };
					for _, name in ipairs(LSM:List(lsmType)) do
						if (name ~= "Default") then
							tinsert(list, name);
						end
					end
					return list;
				end
				return builtinList(mediaTable);
			end

			if (UIDropDownMenu_Initialize) then
				UIDropDownMenu_Initialize(dd, function(self, level)
					local current = module:getOption(optionName) or "Default";
					for _, name in ipairs(getList()) do
						local info = UIDropDownMenu_CreateInfo and UIDropDownMenu_CreateInfo() or {};
						info.text = name;
						info.value = name;
						info.checked = (current == name);
						info.func = function()
							module:setOption(optionName, name);
							if (UIDropDownMenu_SetText) then
								UIDropDownMenu_SetText(dd, name);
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
			showOptionsSection(item.obj);
		end
		addButtonFunc(info, level);
	end
end