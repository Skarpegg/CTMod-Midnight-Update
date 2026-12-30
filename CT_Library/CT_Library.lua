------------------------------------------------
--                 CT_Library                 --
--                                            --
-- A shared library for all CTMod addons to   --
-- simplify simple, yet time consuming tasks  --
-- Please do not modify or otherwise          --
-- redistribute this without the consent of   --
-- the CTMod Team. Thank you.                 --
--                                            --
-- Original credits to Cide and TS (Vanilla)  --
-- Maintained by Resike from 2014 to 2017     --
-- Maintained by Dahk Celes since 2018        --
--                                            --
-- This file contains the overall CTMod       --
-- structure used by all modules, and several --
-- helper functions to simplify coding        --
------------------------------------------------

-----------------------------------------------
-- Initialization
local LIBRARY_NAME, lib = ...;
local LIBRARY_VERSION = strmatch(C_AddOns.GetAddOnMetadata(LIBRARY_NAME, "version"), "^([%d.]+)");

-- Create tables for all the PROTECTED contents and PUBLIC interface of CTMod


local libPublic = {}		-- Public attributes and methods that any AddOn, including CT modules, may access at time by calling _G["CT_Library"] or via the special table module.publicInterface that is created by CT_Library(RegisterModule.module)
				-- By contrast, "lib" contains any Protected attributes and methods that any CT module may access by calling CT_Library:RegisterModule(module) with its own table as a parameter

-- Associate lib and libPublic, so that code written for the protected lib can also access the public libPublic without being aware of the difference
setmetatable(lib, { __index = libPublic });

-- Publicly expose the public interface
_G[LIBRARY_NAME] = libPublic;

-- Private attributes
local modules = {};		-- Contains two references to each installed module: by number and by name.  See lib:iterateModules() and lib:getModule(name)
local movables, frame, eventTable;
local timerRepeatingFuncs, timerFuncs = {}, {};
local numSlashCmds, localizations, tableList;
local defaultDisplayValues = {}
local frameCache;

-- Set the variables used
lib.name = LIBRARY_NAME;
lib.version = LIBRARY_VERSION;

------------------------------------------------
-- Shared helpers (WoW Midnight / cross-module)
-- Exposed on the public interface so any module can use them via CT_Library.xxx

-- safeValue: neutralizes Midnight "secret values".
-- In combat, insecure addon code may read restricted ("secret") values from unit/aura/action APIs.
-- Comparing, doing arithmetic on, or using such a value as a table key throws a Lua error. This probes
-- the value with a comparison inside pcall and returns it only when usable, otherwise the supplied
-- default (or nil). Works for numbers and strings. NOTE: tonumber() does NOT neutralize a secret number.
function libPublic.safeValue(v, default)
	if (pcall(function() return v < v; end)) then
		return v;
	end
	return default;
end

-- safeBool: the boolean counterpart of safeValue. Some APIs (e.g. UnitInRange) return a restricted
-- "secret boolean" to tainted addon code; a boolean test (`if v`, `not v`) on it throws. safeValue's
-- `<` probe can't be used on booleans, so this probes with a protected boolean test instead. Returns the
-- value when it is a normal boolean/nil, else the default. (A legitimately nil/false result passes
-- through; only a truly restricted value yields the default.)
function libPublic.safeBool(v, default)
	if (pcall(function() return not v; end)) then
		return v;
	end
	return default;
end

-- safeGetAuraDataByIndex: Midnight makes auras "secret" in combat/encounters, and
-- C_UnitAuras.GetAuraDataByIndex THROWS (not just returns secret) when called from tainted (addon)
-- code in that state. This pcall wrapper returns the aura table when readable, or nil when it can't
-- be read (treat as "no aura for now"; the caller's own refresh will catch up once combat ends).
function libPublic.safeGetAuraDataByIndex(unit, index, filter)
	if (not C_UnitAuras or not C_UnitAuras.GetAuraDataByIndex) then
		return nil;
	end
	local ok, aura = pcall(C_UnitAuras.GetAuraDataByIndex, unit, index, filter);
	if (ok) then
		return aura;
	end
	return nil;
end

-- safeUnitBuff / safeUnitDebuff: the classic UnitBuff/UnitDebuff wrappers also THROW when auras are
-- secret (in combat) and read from tainted code. pcall them; return their values when readable, or
-- nothing (all nil) when they can't be read. Preserves the multi-return signature of the originals.
function libPublic.safeUnitBuff(...)
	if (not UnitBuff) then return nil; end
	local r = { pcall(UnitBuff, ...) };
	if (r[1]) then return unpack(r, 2); end
	return nil;
end

function libPublic.safeUnitDebuff(...)
	if (not UnitDebuff) then return nil; end
	local r = { pcall(UnitDebuff, ...) };
	if (r[1]) then return unpack(r, 2); end
	return nil;
end

-- getSpellName: returns a spell's name (string) or nil, across retail (C_Spell) and classic (GetSpellInfo).
-- Accepts a spellID or a spell name; also doubles as an "does this spell exist" check via truthiness.
function libPublic.getSpellName(spellIdentifier)
	if (not spellIdentifier) then
		return nil;
	end
	if (GetSpellInfo) then
		return (GetSpellInfo(spellIdentifier));		-- classic / older retail: first return value is the name
	elseif (C_Spell and C_Spell.GetSpellInfo) then
		local info = C_Spell.GetSpellInfo(spellIdentifier);
		return info and info.name;
	elseif (C_Spell and C_Spell.GetSpellName) then
		return C_Spell.GetSpellName(spellIdentifier);
	end
	return nil;
end

-- DebuffTypeColor: standard Blizzard debuff-type colors. The global was removed in Midnight; this uses
-- it when present (older clients) and otherwise falls back to the standard values. Index by dispel type
-- ("Magic"/"Curse"/"Disease"/"Poison"/"none"); [""] aliases "none". Modules that used the bare global
-- should add:  local DebuffTypeColor = CT_Library.DebuffTypeColor
libPublic.DebuffTypeColor = _G.DebuffTypeColor or {
	["none"]    = { r = 0.80, g = 0.00, b = 0.00 },
	["Magic"]   = { r = 0.20, g = 0.60, b = 1.00 },
	["Curse"]   = { r = 0.60, g = 0.00, b = 1.00 },
	["Disease"] = { r = 0.60, g = 0.40, b = 0.00 },
	["Poison"]  = { r = 0.00, g = 0.60, b = 0.00 },
};
if (not libPublic.DebuffTypeColor[""]) then
	libPublic.DebuffTypeColor[""] = libPublic.DebuffTypeColor["none"];
end

-- getMerchantItemInfo: GetMerchantItemInfo was removed in Midnight -> C_MerchantFrame.GetItemInfo(index)
-- returns a table. This adapter preserves the old positional return values.
function libPublic.getMerchantItemInfo(index)
	if (GetMerchantItemInfo) then
		return GetMerchantItemInfo(index);
	elseif (C_MerchantFrame and C_MerchantFrame.GetItemInfo) then
		local info = C_MerchantFrame.GetItemInfo(index);
		if (info) then
			return info.name, info.texture, info.price, info.stackCount, info.numAvailable, info.isPurchasable, info.isUsable, info.hasExtendedCost;
		end
	end
end

-- isSpellOverlayed: the global was removed in modern clients (moved to C_SpellActivationOverlay).
-- Returns false when no overlay API is available.
function libPublic.isSpellOverlayed(spellID)
	if (IsSpellOverlayed) then
		return IsSpellOverlayed(spellID);
	elseif (C_SpellActivationOverlay and C_SpellActivationOverlay.IsSpellOverlayed) then
		return C_SpellActivationOverlay.IsSpellOverlayed(spellID);
	end
	return false;
end

-- see localization.lua
local L;
do
	lib.text = lib.text or { };
	L = lib.text
	local metatable = getmetatable(L) or {}
	metatable.__index = function(table, missingKey)
		return "[Not Found: " .. gsub(missingKey, "CT_Library/", "") .. "]";
	end
	setmetatable(L, metatable);
end

-- End Initialization
-----------------------------------------------


-----------------------------------------------
-- Local Copies

local ChatFrame1 = ChatFrame1;

local floor = floor;
local format = format;
local gsub = gsub;
local ipairs = ipairs;
local match = string.match;
local math = math;
local maxn = table.maxn;
local min = min;
local pairs = pairs;
local print = print;
local select = select;
local setmetatable = setmetatable;
local sort = sort;
local string = string;
local strlen = strlen;
local strlower = strlower;
local strmatch = strmatch;
local strsub = strsub;
local strupper = strupper;
local tinsert = tinsert;
local tonumber = tonumber;
local tostring = tostring;
local tremove = tremove;
local type = type;
local unpack = unpack;


-- End Local Copies
-----------------------------------------------

-----------------------------------------------
-- Protected; these should be overloaded

function lib:init()
	-- fires after ADDON_LOADED; defaults to the older CTMod behaviour of self:update("init", nil)
	return self:update("init")
end

function lib:update(option, value)
	-- fires after self:setOption() unless supressed using the third arg of setOption()
	-- if self:init() is undefined, then self:update("init", nil) fires after ADDON_LOADED
end

function lib.frame()
	-- constructs them module's panel; defaults to an empty window
	-- once called, replaced with a reference to the actual frame itself
	local optionsFrameList = lib:framesInit()
	return "frame#all", lib:framesGetData(optionsFrameList)
end

-----------------------------------------------
-- Generic Functions

-- Return's the library's version, as a number with the main version before the decimal and subversions as fractions (usually tenths and thousandths, but not guaranteed)
function libPublic:getLibVersion()
	return LIBRARY_VERSION;
end

local function printText(frame, r, g, b, text)
	frame:AddMessage(text, r, g, b);
end

-- Local function to print text with a given color
local function getPrintText(...)
	local str = "";
	local num = select("#", ...);
	for i = 1, num, 1 do
		str = str .. tostring(select(i, ...)) .. ( (i < num and "  " ) or "" );
	end
	return str;
end

function lib:iterateModules()
	return ipairs(modules);
end

function lib:getModule(name)
	return modules[name]
end

-- Clears a table
local emptyMeta = { };
function lib:clearTable(tbl, clearMeta)
	for key, value in pairs(tbl) do
		tbl[key] = nil;
	end

	if ( clearMeta ) then
		setmetatable(tbl, emptyMeta);
	end
end

-- Returns the game version as a number suitable for binary comparison operators, such as (module:getGameVersion() <= 10) or (module:getGameVersionAndPatch() == 2.01)
do
	local version, major, minor = strsplit(".", GetBuildInfo())
	version = tonumber(version) or 0
	major = version + (tonumber(major) or 0)/10
	minor = major + (tonumber(minor) or 0)/100
	
	function libPublic:getGameVersion()
		return version
	end
	
	function libPublic:getGameVersionAndPatch()
		return minor
	end
end

-- Print a formatted message in yellow to ChatFrame1
function lib:printformat(...)
	printText(ChatFrame1, 1, 1, 0, format(...));
end

-- Print a formatted error message in red to ChatFrame1
function lib:errorformat(...)
	printText(ChatFrame1, 1, 0, 0, format(...));
end

-- Print a message in yellow to ChatFrame1
function lib:print(...)
	printText(ChatFrame1, 1, 1, 0, getPrintText(...));
end

-- Print an error message in red to ChatFrame1
function lib:error(...)
	printText(ChatFrame1, 1, 0, 0, getPrintText(...));
end

-- Print a message in a color of your choice to ChatFrame1
function lib:printcolor(r, g, b, ...)
	printText(ChatFrame1, r, g, b, getPrintText(...));
end

-- Print a formatted message in a color of your choice to ChatFrame1
function lib:printcolorformat(r, g, b, ...)
	printText(ChatFrame1, r, g, b, format(...));
end

-- Displays a tooltip, then hides it when the mouse cursor leaves the object
do
	local lineHeight = { };
	local left, right = { }, { };
	local tooltip = GameTooltip;
	local validLinkTypes =
	{
		["item"] = true,
		["spell"] = true,
	}
	
	function lib:displayTooltip(obj, text, anchor, offx, offy, owner)
		if not obj or not tooltip then return; end

		if not (obj.ct_displayTooltip_Hooked) then
			obj:HookScript("OnLeave", function()
				tooltip:Hide();
			for i, height in pairs(lineHeight) do
				left[i]:SetScale(1);
				if (right[i]) then right[i]:SetScale(1); end
			end
			wipe(lineHeight);
			end);
			obj.ct_displayTooltip_Hooked = true
		end

		owner = (type(owner) == "string" and _G[owner]) or owner or obj;
		if ( not anchor ) then
			GameTooltip_SetDefaultAnchor(tooltip, owner);
		elseif (anchor == "CT_ABOVEBELOW") then
			if (owner:GetBottom() * owner:GetEffectiveScale() <= (UIParent:GetTop() * UIParent:GetEffectiveScale()) - (owner:GetTop() * owner:GetEffectiveScale())) then
				tooltip:SetOwner(owner, "ANCHOR_TOP", offx or 0, offy or 0);
			else
				tooltip:SetOwner(owner, "ANCHOR_BOTTOM", offx or 0, -(offy or 0));
			end
		elseif (anchor == "CT_BESIDE") then
			if (owner:GetLeft() <= UIParent:GetRight() - owner:GetRight()) then
				tooltip:SetOwner(owner, "ANCHOR_BOTTOMRIGHT", offx or 0, (offy or 0) + owner:GetHeight());
			else
				tooltip:SetOwner(owner, "ANCHOR_BOTTOMLEFT", -(offx or 0), (offy or 0) + owner:GetHeight());
			end
		else
			tooltip:SetOwner(owner, anchor, offx or 0, offy or 0);
		end

		if (type(text) == "string") then
			local p1, p2 = strsplit(":", text)
			if (p1 and p2 and validLinkTypes[p1] and tonumber(p2)) then
				tooltip:SetHyperlink(text)
			else
				tooltip:SetText(text)
			end
		elseif (type(text) == "table") then
			for i, row in ipairs(text) do
				local splitrow = {strsplit("#", row)}
				local leftR,leftG,leftB,rightR,rightG,rightB
				local alpha,wrap,leftText,rightText
				for j=1, #splitrow do
					local pieces = {strsplit(":", splitrow[j])}
					local isAllNums = true
					for k, piece in ipairs(pieces) do
						if (not tonumber(piece) or tonumber(piece) < 0 or tonumber(piece) > 1) then
							isAllNums = false
						end
					end						
					if (not leftR and #pieces >= 3 and isAllNums) then
						leftR = pieces[1]
						leftG = pieces[2]
						leftB = pieces[3]
						if (pieces[6]) then
							rightR = pieces[4]
							rightG = pieces[5]
							rightB = pieces[6]
						elseif (pieces[4]) then
							alpha = pieces[4]
						end
					elseif (not wrap and #pieces == 1 and pieces[1] == "w") then
						wrap = true
					elseif (not size and #pieces == 2 and pieces[1] == "s") then
						lineHeight[i] = tonumber(pieces[2])
					elseif (not leftText) then
						leftText = splitrow[j]
					elseif (not rightText) then
						rightText = splitrow[j]
					end
				end
				if (rightText) then
					GameTooltip:AddDoubleLine(leftText, rightText, leftR or 0.9, leftG or 0.9, leftB or 0.9, rightR or 0.9, rightG or 0.9, rightB or 0.9)
				elseif (leftText) then
					GameTooltip:AddLine(leftText, leftR or 0.9, leftG or 0.9, leftB or 0.9, alpha, wrap)
				end
			end
		end

		tooltip:Show();
		
		for i, height in pairs(lineHeight) do
			left[i] = left[i] or _G["GameTooltipTextLeft" .. i]
			right[i] = right[i] or _G["GameTooltipTextRight" .. i]
			tooltip:SetHeight(tooltip:GetHeight() + (height - 1) * left[i]:GetHeight());
			left[i]:SetScale(height);
			if (right[i] and right[i]:IsVisible()) then
				right[i]:SetScale(height);
				right[i]:SetPoint("RIGHT", left[i], "LEFT", select(4, right[i]:GetPoint(1))/height, 0)
			end
		end
	end
end

function lib:displayPredefinedTooltip(obj, text, ...)
	self:displayTooltip(obj, L["CT_Library/Tooltip/" .. text], ...);
end

function lib:blockOverflowText(fontString, maxwidth)
	local fontName, fontHeight, fontFlags = fontString:GetFont();
	fontString.ctOverflowFunc = function(__, text)
		fontString.ctIsResizing = true;
		fontString:SetFont(fontName, fontHeight, fontFlags);
		local width = fontString:GetStringWidth();
		local newHeight = fontHeight;
		while (width >= maxwidth and newHeight * 1.5 > fontHeight) do
			newHeight = newHeight - 0.5;
			fontString:SetFont(fontName, newHeight, fontFlags);
			width = fontString:GetStringWidth();
		end
		fontString.ctIsResizing = false;
	end	
	if (not fontString.ctOverflowFuncHooked) then
		fontString.ctOverflowFuncHooked = true;
		hooksecurefunc(fontString, "SetText", fontString.ctOverflowFunc);
		hooksecurefunc(fontString, "SetFont", function()
			if (not fontString.ctIsResizing) then
				fontName, fontHeight, fontFlags = fontString:GetFont();
				fontString.ctOverflowFunc(fontString, fontString:GetText());
			end
		end);
		fontString.ctOverflowFunc(fontString, fontString:GetText());
	end
end

function lib:unblockOverflowText(fontString)
	if (fontString.ctOverflowFuncHooked) then
		fontString.ctOverflowFunc = function() return; end
	end
end

if (not numSlashCmds) then
	numSlashCmds = 0;
	local cmd = true;
	while (cmd) do
		local count = numSlashCmds + 1;
		cmd = _G["SLASH_CT_SLASHCMD" .. count .. "1"];
		if (not cmd) then
			break;
		end
		numSlashCmds = count;
	end
end

function lib:setSlashCmd(func, ...)
	numSlashCmds = numSlashCmds + 1;
	local id = "CT_SLASHCMD" .. numSlashCmds;
	SlashCmdList[id] = func;
	for i = 1, select('#', ...), 1 do
		_G["SLASH_" .. id .. i] = select(i, ...);
	end
end

function lib:updateSlashCmd(func, ...)
	local found;
	local count = 1;
	local id = "CT_SLASHCMD" .. count;
	local oldFunc = SlashCmdList[id];
	while (oldFunc) do
		local i = 1;
		local cmd = _G["SLASH_" .. id .. i];
		while (cmd) do
			for k = 1, select('#', ...), 1 do
				if (cmd == select(k, ...)) then
					found = true;
					break;
				end
			end
			if (found) then
				break;
			end
			i = i + 1;
			cmd = _G["SLASH_" .. id .. i];
		end
		if (found) then
			local i = 1;
			local cmd = _G["SLASH_" .. id .. i];
			while (cmd) do
				_G["SLASH_" .. id .. i] = nil;
				i = i + 1;
				cmd = _G["SLASH_" .. id .. i];
			end
			local save = numSlashCmds;
			numSlashCmds = count - 1;
			self:setSlashCmd(func, ...);
			numSlashCmds = save;
			break;
		end
		count = count + 1;
		id = "CT_SLASHCMD" .. count;
		oldFunc = SlashCmdList[id];
	end
	if (not found) then
		self:setSlashCmd(func, ...);
	end
end

local num_locales = 3;
function lib:setText(key, ...)
	local count = select('#', ...);
	if ( count == 0 ) then
		return;
	end

	if ( not localizations ) then
		localizations = { };
	end

	local retVal = maxn(localizations)+1;
	for i = 1, min(count, num_locales), 1 do
		tinsert(localizations, (select(i, ...)));
	end
	self[key] = retVal;
end

function lib:getText(key)
	local localeOffset;
	if ( localizations ) then

		key = self[key];
		if ( not key ) then
			return;
		end

		if ( not localeOffset ) then
			local locale = strsub(GetLocale(), 1, 2);
			if ( locale == "en" ) then
				localeOffset = 0;
			elseif ( locale == "de" ) then
				localeOffset = 1;
			elseif ( locale == "fr" ) then
				localeOffset = 2;
			else
				localeOffset = 0;
			end
		end

		local value = localizations[key+localeOffset];
		if ( not value and localeOffset > 0 ) then
			value = localizations[key];
		end
		if ( not value ) then
			value = "";
		end
		return value;
	end
end

tableList = { };
setmetatable(tableList, { __mode = 'v' });

function lib:getTable()
	return tremove(tableList) or { };
end

function lib:freeTable(tbl)
	if ( tbl ) then
		self:clearTable(tbl, true);
		tinsert(tableList, tbl);
	end
end

function lib:copyTable(source, dest)
	if (type(dest) ~= "table") then
		dest = {};
	end
	if (type(source) == "table") then
		for k, v in pairs(source) do
			if (type(v) == "table") then
				v = self:copyTable(v, dest[k]);
			end
			dest[k] = v;
		end
	end
	return dest;
end

do
	local separatorPattern4 = "%s%d" .. LARGE_NUMBER_SEPERATOR .. "%03d";
	local separatorPattern7 = "%s%d" .. LARGE_NUMBER_SEPERATOR .. "%03d" .. LARGE_NUMBER_SEPERATOR .. "%03d";
	local capPattern4 = separatorPattern4;
	local capPattern6 = "%s%d" .. FIRST_NUMBER_CAP;
	local capPattern7 = separatorPattern4 .. FIRST_NUMBER_CAP;
	local capPattern9 = "%s%d" .. SECOND_NUMBER_CAP;
	local capPattern10 = separatorPattern4 .. SECOND_NUMBER_CAP;

	function lib:abbreviateLargeNumbers(value, breakup)
		local negative = "";
		if (value < 0) then
			negative = "-";
			value = -value;
		end
		if (value < 1000) then
			return negative .. value
		elseif (value < 100000 and breakup ~= false) then
			return capPattern4:format(negative, value/1000, value%1000);
		elseif (value < 1000000) then
			return capPattern6:format(negative, value/1000);
		elseif (value < 100000000 and breakup ~= false) then
			return capPattern7:format(negative, value/1000000, value%1000000/1000);
		elseif (value < 1000000000 or breakup == false) then
			return capPattern9:format(negative, value/1000000);
		else
			return capPattern10:format(negative, value/1000000000, value/1000000);
		end
	end

	function lib:breakUpLargeNumbers(value, breakup)
		local negative = "";
		if (value < 0) then
			negative = "-";
			value = -value;
		end

		if ( value < 1000 ) then
			if ( value%1 == 0) then
				return negative .. value;
			else
				return negative .. format("%.2f", value);
			end
		elseif (breakup ~= false) then
			if ( value >= 1000000 ) then
				return separatorPattern7:format(negative, value/1000000, value/1000%1000, value%1000);
			else
				return separatorPattern4:format(negative, value/1000, value%1000);
			end
		else
			return negative .. math.floor(value);
		end
	end
end

-----------------------------------------------
-- Actions requiring frames

frame = CreateFrame("Frame");

function lib:regEvent(event, func)
	event = strupper(event);
	if (type(func) ~= "function") then return; end
	if (not eventTable) then eventTable = {}; end
	local oldFunc = eventTable[event];
	if (not oldFunc) then
		-- CONTROL_PANEL_VISIBILITY is dispatched internally, not by WoW.
		-- Unknown native events must remain harmless on different clients.
		if (event ~= "CONTROL_PANEL_VISIBILITY") then
			if (C_EventUtils and C_EventUtils.IsEventValid) then
				local ok, valid = pcall(C_EventUtils.IsEventValid, event);
				if (ok and valid == false) then return; end
			end
			if (not pcall(frame.RegisterEvent, frame, event)) then return; end
		end
		eventTable[event] = func;
	elseif (type(oldFunc) == "table") then
		-- Copy on mutation, not on each event. The dispatch snapshot stays valid.
		local updated = {};
		for i, callback in ipairs(oldFunc) do updated[i] = callback; end
		tinsert(updated, func);
		eventTable[event] = updated;
	else
		eventTable[event] = { oldFunc, func };
	end
end

function lib:unregEvent(event, func)
	if (not eventTable) then return; end
	event = strupper(event);
	local eventFuncs = eventTable[event];
	if (not eventFuncs) then return; end

	if (type(eventFuncs) == "table") then
		-- A missing callback cannot identify which shared listener to remove.
		if (not func) then return; end
		local updated, removed = {}, false;
		for _, callback in ipairs(eventFuncs) do
			if (not removed and callback == func) then
				removed = true;
			else
				tinsert(updated, callback);
			end
		end
		if (not removed) then return; end
		if (#updated > 1) then
			eventTable[event] = updated;
		elseif (#updated == 1) then
			eventTable[event] = updated[1];
		else
			eventTable[event] = nil;
		end
	else
		-- Preserve the legacy single-listener/no-argument form.
		if (func and eventFuncs ~= func) then return; end
		eventTable[event] = nil;
	end
	if (not eventTable[event] and event ~= "CONTROL_PANEL_VISIBILITY") then
		frame:UnregisterEvent(event);
	end
end

local function eventHandler(self, event, ...)
	local eventFuncs = eventTable and eventTable[event];
	if (type(eventFuncs) == "table") then
		for _, callback in ipairs(eventFuncs) do
			-- A callback may remove another listener during dispatch. Check
			-- membership only when the registration snapshot actually changed.
			local current = eventTable[event];
			if (current == eventFuncs or current == callback) then
				callback(event, ...);
			elseif (type(current) == "table") then
				for _, active in ipairs(current) do
					if (active == callback) then callback(event, ...); break; end
				end
			end
		end
	elseif (eventFuncs) then
		eventFuncs(event, ...);
	end
end

frame:SetScript("OnEvent", eventHandler);

function lib:schedule(time, func, repeatFunc)
	if ( not time or not func or ( type(func) ~= "function" and not repeatFunc ) ) then
		return;
	end

	if ( repeatFunc ) then
		if (timerRepeatingFuncs[repeatFunc]) then
			timerRepeatingFuncs[repeatFunc]:Cancel();
		end
		timerRepeatingFuncs[repeatFunc] = C_Timer.NewTicker(time, repeatFunc);
	else
		if (timerFuncs[func]) then
			timerFuncs[func]:Cancel();
		end
		local timer;
		timer = C_Timer.NewTimer(time, function(...)
			if (timerFuncs[func] == timer) then
				timerFuncs[func] = nil;
				func(...);
			end
		end);
		timerFuncs[func] = timer;
	end
end

function lib:unschedule(func, isRepeat)
	if ( not func ) then
		return;
	end

	if ( isRepeat ) then
		if ( timerRepeatingFuncs[func] ) then
			timerRepeatingFuncs[func]:Cancel();
			timerRepeatingFuncs[func] = nil;
		end
	else
		if ( timerFuncs[func] ) then
			timerFuncs[func]:Cancel();
			timerFuncs[func] = nil;
		end
	end
end

do
	local inEncounter = nil
	lib:regEvent("ENCOUNTER_START", function(__, id)
		inEncounter = id
	end);
	lib:regEvent("ENCOUNTER_END", function()
		inEncounter = nil
	end);
	
	function lib:isInEncounter()
		return inEncounter
	end
end

local queueDuringCombat = {}
local errorFreeAfterCombat = true

function lib:afterCombat(func, ...)
	if InCombatLockdown() then
		local entry = {func, ...};
		entry.n = 1 + select("#", ...);
		tinsert(queueDuringCombat, entry)
	else
		func(...)
	end
end

lib:regEvent("PLAYER_REGEN_ENABLED", function()
	local pending = queueDuringCombat;
	queueDuringCombat = {};
	for __, funcAndArgs in ipairs(pending) do
		local retOK, msg = pcall(unpack(funcAndArgs, 1, funcAndArgs.n))
		if not retOK and msg and errorFreeAfterCombat then
			print("CTMod caught an error when combat ended.")
			print(msg)
			errorFreeAfterCombat = false
		end
	end
end)

-----------------------------------------------
-- Module Handling

local module_meta =
{
	__index = function(module, key)
		return module.publicInterface[key] or lib[key];
	end
}
local module_metaPublic = { __index = libPublic };

local function registerMeta(module)
	module.publicInterface = module.publicInterface or {};
	setmetatable(module.publicInterface, module_metaPublic);
	setmetatable(module, module_meta);
end

local function registerLocalizationMeta(module)
	module.text = module.text or {};
	local meta = getmetatable(module.text) or {};
	meta.__index = function(table, missingKey)
		missingKey = gsub(missingKey, (module.name or "CT_Library") .. "/", "");
		missingKey = gsub(missingKey, "Options/", "O/");
		return "[Error: " .. missingKey .. "]";
	end
	setmetatable(module.text, meta);
end

local function registerModule(module, position)
	if modules[module.name] then
		return;
	end
	modules[module.name] = module;
	if ( position ) then
		module.ctposition = position;
		tinsert(modules, position, module);
	else
		tinsert(modules, module);
	end
	registerMeta(module);
	registerLocalizationMeta(module);
	sort(modules, function(a, b)
		if (a.ctposition and not b.ctposition) then
			return true;
		elseif (not a.ctposition and b.ctposition) then
			return false;
		elseif (a.ctposition and b.ctposition) then
			if (a.ctposition == b.ctposition) then
				return a.name < b.name;
			else
				return a.ctposition < b.ctposition;
			end
		else
			return a.name < b.name;
		end
	end);
	defaultDisplayValues[module] = {}
end

function libPublic:registerModule(module)
	assert(type(module) == "table", "An AddOn attempted to register itself with CTMod without passing its table");
	assert(type(module.name) == "string", "An unnamed addon attempted to register with CTMod.");
	registerModule(module);
end

local function registerPseudoModule(module, position)
	local charKey = lib.getCharKey()
	registerModule(module, position)
	module.options = {}
	module.options[charKey] = {}
	module.charOptions = module.options[charKey]
end

-----------------------------------------------
-- Option Handling

do
	local charKey = "CHAR-"..(UnitName("player") or "Unknown").."-"..(GetRealmName() or "Unknown")
	local function getCharKey()
		return charKey
	end
	lib.getCharKey = getCharKey

	local function loadAddon(event, addon)
		local module = modules[addon]
		if (module) then
			local optionsKey = addon.."Options"
			_G[optionsKey] = _G[optionsKey] or {}
			module.options = _G[optionsKey]
			module.options[charKey] = module.options[charKey] or {}
			module.charOptions = module.options[charKey]
			module:init()
		end
	end

	lib:regEvent("ADDON_LOADED", loadAddon);

	CT_SKIP_UPDATE_FUNC = false

	function lib:setOption(option, value, callUpdate, interactive)
		if type(option) == "function" then
			option = option()
		end
		if option and self.options then
			self.charOptions[option] = value;
			if (callUpdate ~= false) then
				self:update(option, value, interactive)
				if (self.setOptionCallbacks and self.setOptionCallbacks[option]) then
					for __, func in ipairs(self.setOptionCallbacks[option]) do
						func(value)
					end
				end
			end
		end
	end

	function lib:getOption(option)
		if type(option) == "function" then
			option = option()
		end
		if option and self.options then
			return self.charOptions[option]
		end
	end

	function lib:getDisplayValue(option)
		local value = self:getOption(option)
		return value == nil and defaultDisplayValues[self][option] or value
	end

	local function nextOption(t, key)
		local val
		repeat
			key, val = next(t, key)
		until (key == nil or key:find("MOVABLE-") == nil)
		return key, val
	end

	function lib:enumerateOptions()
		return nextOption, self.charOptions or {}
	end

	function lib:registerSetOptionCallback(option, func)
		self.setOptionCallbacks = self.setOptionCallbacks or {}
		self.setOptionCallbacks[option] = self.setOptionCallbacks[option] or {}
		tinsert(self.setOptionCallbacks[option], func)
	end

	local optionsToReset
	
	StaticPopupDialogs["CT_RESETOPTIONS"] = {
		text = "Do you want to reset %s options?",
		button1 = ACCEPT,
		button2 = CANCEL,
		OnAccept = function()
			optionsToReset["CHAR-Unknown- Interim Backup"] = optionsToReset[getCharKey()]
			optionsToReset[getCharKey()] = {}
			C_UI.Reload()
		end,
		timeout = 15,
		whileDead = true,
		hideOnEscape = true,
	}
	
	StaticPopupDialogs["CT_RESETOPTIONS_ALL"] = {
		text = "Do you want to reset %s for all characters?",
		showAlert = true,
		button1 = ACCEPT,
		button2 = CANCEL,
		OnAccept = function()
			wipe(optionsToReset)
			C_UI.Reload()
		end,
		timeout = 15,
		whileDead = true,
		hideOnEscape = true,
	}

	function lib:resetOptions(resetAll)
		if (self.options) then
			optionsToReset = self.options
			StaticPopup_Show(resetAll and "CT_RESETOPTIONS_ALL" or "CT_RESETOPTIONS", self.name)
		end
	end

	local historyToReset, callbackAfterReset
	
	StaticPopupDialogs["CT_RESETHISTORY"] = {
		text = "Do you want to delete this history?",
		button1 = DELETE,
		button2 = CANCEL,
		OnAccept = function()
			wipe(historyToReset)
			callbackAfterReset()
		end,
		timeout = 15,
		whileDead = true,
		hideOnEscape = true,
	}
	
	function lib:resetHistory(history, callback)
		historyToReset = history
		callbackAfterReset = callback or C_UI.Reload
		StaticPopup_Show("CT_RESETHISTORY")
	end
end

-----------------------------------------------
-- Movable Handling

function lib:registerMovable(id, frame, clamped)
	if ( not movables ) then
		movables = { }
	end

	id = "MOVABLE-"..id
	movables[id] = frame
	frame:SetMovable(true)
    if frame.SetIsUnrestricted then frame:SetIsUnrestricted(true) end -- FOR WOW RETAIL COMPAT
	frame:SetClampedToScreen(clamped or false)

	local option = self:getOption(id);
	if ( option ) then
		frame:ClearAllPoints();

		local scale = option[6];
		if ( scale ) then
			frame:SetScale(scale);
			frame:SetPoint(option[1], option[2], option[3], option[4] / scale, option[5] / scale);
		else
			frame:SetPoint(option[1], option[2], option[3], option[4], option[5]);
		end
	end
end

function lib:moveMovable(id)
	movables["MOVABLE-"..id]:StartMoving();
end

function lib:stopMovable(id)
	id = "MOVABLE-"..id;
	local frame = movables[id];
	frame:StopMovingOrSizing();
	frame:SetUserPlaced(false);

	-- NOTE ON THE ANCHOR CONVERSION BELOW. Dragging leaves WoW free to pick a
	-- new anchor point, so a frame the user moved can come back anchored to any
	-- corner. The conversion normalises bottom-corner anchors to a BOTTOM
	-- (centre-relative) anchor before saving.
	--
	-- It is deliberately left as-is, but it is asymmetric in two ways worth
	-- knowing before anyone changes it:
	--
	--  1. It only runs when a saved position already EXISTS, i.e. on the second
	--     and later moves of a frame. The first move stores whatever GetPoint
	--     returned, unconverted. So a bar moved once can stay anchored to a
	--     screen edge while the same bar moved twice becomes centre-relative --
	--     and those two track different things when the resolution or UI scale
	--     changes: an edge anchor follows the edge, a centre anchor does not.
	--  2. The x term mixes coordinate spaces: frame:GetLeft() is in the frame's
	--     own (scaled) space while UIParent:GetWidth() is in UIParent's, and the
	--     result is then multiplied by the frame's scale. The two cancel out at
	--     scale 1, which is the usual case, but not for a scaled frame.
	--
	-- Making it consistent -- converting on every save, or on none -- would
	-- change how every CTMod module remembers its positions, so it should not
	-- be done casually or without testing across modules.
	local pos = self:getOption(id);
	if ( pos ) then
		self:clearTable(pos);

		local a, b, c, d, e = frame:GetPoint(1);
		local scale = frame:GetScale();
		if string.upper(a) == "BOTTOMLEFT" or string.upper(a) == "BOTTOMRIGHT" then
			a = "BOTTOM";
			c = "BOTTOM";
			d = math.floor(frame:GetLeft() + (frame:GetWidth() - UIParent:GetWidth()) / 2 + 0.5) * scale;
			e = math.floor(frame:GetTop() - frame:GetHeight() + 0.5) * scale;
		end

		pos[1], pos[2], pos[3], pos[4], pos[5], pos[6] = a, b, c, d, e, scale;
		if (not InCombatLockdown()) then
			frame:ClearAllPoints();
			frame:SetPoint(a, b, c, d, e);
		end
	else
		local a, b, c, d, e = frame:GetPoint(1);
		local scale = frame:GetScale();
		d, e = d * scale, e * scale;

		pos = { a, b, c, d, e, scale };
		self:setOption(id, pos);
	end

	local rel = pos[2];
	if ( rel ) then
		pos[2] = rel:GetName();
	end
end

function lib:resetMovable(id)
	self:setOption("MOVABLE-"..id, nil);
end

function lib:UnregisterMovable(id)
	movables["MOVABLE-"..id] = nil;
end

local function nextMovable(t, key)
	local val
	repeat
		key, val = next(t, key)
	until (key == nil or key:find("MOVABLE-"))
	return key, val
end

function lib:enumerateMovables()
	return nextMovable, self.charOptions or {}
end

-----------------------------------------------
-- Secure Hooks	

function lib:hookWhenFirstLoaded(frame, trigger, func)
	if (_G[frame]) then
		func(self, _G[frame])
		return true;
	elseif (type(trigger) == "string" and type(_G[trigger]) == "function") then
		hooksecurefunc(trigger, function()
			if (func and _G[frame]) then
				local callback = func;
				func = nil;
				callback(self, _G[frame]);
			end
		end)
		return true;
	end
	return false;
end

-----------------------------------------------
-- Frame Misc

function lib:createMultiLineEditBox(name, width, height, parent, bdtype, font)
	local frame, scrollFrame, editBox;
	local backdrop;

	if (bdtype == 1) then
		backdrop = {
			bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = true, tileSize = 16, edgeSize = 16,
			insets = { left = 5, right = 5, top = 5, bottom = 5 },
		};
	elseif (bdtype == 2) then
		backdrop = {
			bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
			edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
			tile = true, tileSize = 32, edgeSize = 32,
			insets = { left = 5, right = 5, top = 5, bottom = 5 },
		};
	end

	if (backdrop) then
		frame = CreateFrame("Frame", name, parent, BackdropTemplateMixin and "BackdropTemplate");
		frame:SetBackdrop(backdrop);
		frame:SetBackdropBorderColor(0.4, 0.4, 0.4);
		frame:SetBackdropColor(0, 0, 0);
	else
		frame = CreateFrame("Frame", name, parent);
	end
	
	frame:SetHeight(height);
	frame:SetWidth(width);
	frame:SetPoint("TOPLEFT", parent);
	frame:SetPoint("BOTTOMRIGHT", parent, "TOPLEFT", width, -height);
	frame:EnableMouse(true);
	frame:Hide();

	local sfname;
	if (name) then sfname = name .. "ScrollFrame"; end
	scrollFrame = CreateFrame("ScrollFrame", sfname, frame, "UIPanelScrollFrameTemplate");
	scrollFrame:SetPoint("TOPLEFT", frame, "TOPLEFT", 7, -5);
	scrollFrame:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -28, 5);

	width = scrollFrame:GetWidth() - 6;

	local ebname;
	if (name) then ebname = name .. "EditBox"; end

	editBox = CreateFrame("EditBox", ebname, frame);
	editBox:SetWidth(width);
	editBox:SetMultiLine(true);
	editBox:EnableMouse(true);
	editBox:SetAutoFocus(false);
	editBox:SetFontObject(font or ChatFontNormal);

	editBox.cursorOffset = 0;
	editBox.cursorHeight = 0;
	editBox:SetText(" ");

	editBox:SetScript("OnCursorChanged", function(self, x, y, w, h) ScrollingEdit_OnCursorChanged(self, x, y-10, w, h); end);
	editBox:SetScript("OnTextChanged", function(self, userInput) ScrollingEdit_OnTextChanged(self, scrollFrame); end);
	editBox:SetScript("OnUpdate", function(self, elapsed) ScrollingEdit_OnUpdate(self, elapsed, scrollFrame); end);
	editBox:SetScript("OnEscapePressed", function(self) self:ClearFocus(); end);
	editBox:SetScript("OnTabPressed", function(self) self:ClearFocus(); end);

	scrollFrame:SetScrollChild(editBox);
	scrollFrame:Show();
	editBox:Show();

	local textButton = CreateFrame("Button", nil, frame);
	textButton:ClearAllPoints();
	textButton:SetPoint("TOPLEFT", scrollFrame);
	textButton:SetPoint("BOTTOMRIGHT", scrollFrame);
	textButton:SetScript("OnClick", function(self, button) self:GetParent().editBox:SetFocus(); end);

	frame.scrollFrame = scrollFrame;
	frame.editBox = editBox;

	return frame;
end

function lib:setRadioButtonTextures(checkbutton)
	local tex = "Interface\\Buttons\\UI-RadioButton";
	checkbutton:SetNormalTexture(tex);
	checkbutton:GetNormalTexture():SetTexCoord(0, 0.25, 0, 1);
	checkbutton:SetDisabledTexture(tex);
	checkbutton:GetDisabledTexture():SetTexCoord(0, 0.25, 0, 1);
	checkbutton:SetPushedTexture(tex);
	checkbutton:GetPushedTexture():SetTexCoord(0.25, 0.5, 0, 1);
	checkbutton:SetHighlightTexture(tex);
	checkbutton:GetHighlightTexture():SetTexCoord(0.51, 0.75, 0, 1);
	checkbutton:GetHighlightTexture():SetBlendMode("ADD");
	checkbutton:SetCheckedTexture(tex);
	checkbutton:GetCheckedTexture():SetTexCoord(0.25, 0.5, 0, 1);
	checkbutton:SetDisabledCheckedTexture(tex);
	checkbutton:GetDisabledCheckedTexture():SetTexCoord(0.25, 0.5, 0, 1);
end

-----------------------------------------------
-- Compression, hashing and character encoding

do
	function lib:hash(text)
		if (type(text) == "string") then
			return LibStub:GetLibrary("LibDeflate"):Adler32(text)
		end
	end

	function lib:compress(text)
		if (type(text) == "string") then
			return LibStub:GetLibrary("LibDeflate"):CompressDeflate(text)
		end
	end

	function lib:decompress(text)
		if (type(text) == "string") then
			return LibStub:GetLibrary("LibDeflate"):DecompressDeflate(text)
		end
	end

	function lib:encode256To64(text)
		if (type(text) ~= "string" or strlen(text) < 1) then return end
		local value = 0
		local bitsAvail = 0
		local encodedParts = lib:getTable()
		for i = 1, text:len() do
			value, bitsAvail = value*256 + text:byte(i), bitsAvail + 8
			while (bitsAvail >= 6) do
				bitsAvail = bitsAvail - 6
				tinsert(encodedParts, string.char(floor(value/2^bitsAvail)+38))
				value = value % 2^bitsAvail
			end
		end
		while (bitsAvail > 0) do
			bitsAvail = bitsAvail - 6
			tinsert(encodedParts, string.char(floor(value/2^bitsAvail)+38))
			value = value % 2^bitsAvail
		end
		local retVal = table.concat(encodedParts)
		retVal = string.char(lib:hash(retVal)%64+38) .. retVal
		lib:freeTable(encodedParts)
		return retVal
	end

	function lib:decode256From64(text)
		if (type(text) ~= "string" or strlen(text) < 2 or lib:hash(text:sub(2))%64+38 ~= text:byte(1)) then return end
		local value = 0
		local bitsAvail = 0
		local decodedParts = lib:getTable()
		for i = 2, text:len() do
			value, bitsAvail = value*64 + text:byte(i) - 38, bitsAvail + 6
			if (bitsAvail >= 8) then
				bitsAvail = bitsAvail - 8
				tinsert(decodedParts, string.char(floor(value/2^bitsAvail)))
				value = value % 2^bitsAvail
			end
		end	
		local retVal = table.concat(decodedParts)
		lib:freeTable(decodedParts)
		return retVal
	end
end

-----------------------------------------------
-- Table serializing

function lib:serializeTable(tbl)
	if (type(tbl) == "table") then
		return LibStub:GetLibrary("AceSerializer-3.0"):Serialize(tbl)
	end
end

function lib:deserializeTable(text)
	if (type(text) == "string") then
		local success, tbl = LibStub:GetLibrary("AceSerializer-3.0"):Deserialize(text)
		if (success) then return tbl end
	end
end

-----------------------------------------------
-- Profile strings: versioned printable encoding, with length and full
-- checksum. Continue accepting the original CTMod codec for old exports.
do
	function lib:encodeProfileString(profile)
		local deflate = LibStub:GetLibrary("LibDeflate");
		local serialized = self:serializeTable(profile);
		if not serialized then return nil; end
		local compressed = self:compress(serialized);
		if not compressed then return nil; end
		local payload = deflate:EncodeForPrint(compressed);
		return ("CTMODv1:%d:%.0f:%s"):format(#payload, self:hash(payload), payload);
	end

	function lib:decodeProfileString(text)
		if type(text) ~= "string" then return nil, "invalid"; end
		-- Whitespace and line-wrap artifacts are never part of either alphabet.
		text = text:gsub("%s+", ""):gsub("\194\160", ""):gsub("\226\128\139", ""):gsub("^\239\187\191", "");
		if #text < 2 then return nil, "empty"; end
		local compressed;
		if text:sub(1, 8) == "CTMODv1:" then
			local length, checksum, payload = text:match("^CTMODv1:(%d+):(%d+):([A-Za-z0-9()]*)$");
			if not length then return nil, "checksum"; end
			length = tonumber(length); checksum = tonumber(checksum);
			if not length or length < 1 or length > 1000000000 then return nil, "checksum"; end
			if #payload ~= length then return nil, "length", length, #payload; end
			if not checksum or self:hash(payload) ~= checksum then return nil, "checksum"; end
			compressed = LibStub:GetLibrary("LibDeflate"):DecodeForPrint(payload);
		else
			-- Old CTMod exports have a one-character checksum followed by bytes
			-- in the original 38..101 printable alphabet.
			if text:find("[^&-e]") then return nil, "checksum"; end
			-- The legacy decoder already checks its checksum.
			compressed = self:decode256From64(text);
			if not compressed then return nil, "checksum"; end
		end
		if not compressed then return nil, "invalid"; end
		local serialized = self:decompress(compressed);
		local profile = self:deserializeTable(serialized);
		if type(profile) ~= "table" then return nil, "invalid"; end
		return profile;
	end
end

-- Strict settings-only sharing schema for CTMod 12.2.1.
-- Export never scans profile/alt lists or copies arbitrary keys or text.
-- The schema is derived from the bundled modules' fixed option declarations.
do
	local declarations = {
		CT_BarMod = [=[
MOVABLE-1|MOVABLE-10|MOVABLE-100|MOVABLE-101|MOVABLE-102|MOVABLE-103|MOVABLE-104|MOVABLE-105|MOVABLE-106|
MOVABLE-107|MOVABLE-108|MOVABLE-109|MOVABLE-11|MOVABLE-110|MOVABLE-111|MOVABLE-112|MOVABLE-113|MOVABLE-114|
MOVABLE-115|MOVABLE-116|MOVABLE-117|MOVABLE-118|MOVABLE-119|MOVABLE-12|MOVABLE-120|MOVABLE-121|MOVABLE-122|
MOVABLE-123|MOVABLE-124|MOVABLE-125|MOVABLE-126|MOVABLE-127|MOVABLE-128|MOVABLE-129|MOVABLE-13|MOVABLE-130|
MOVABLE-131|MOVABLE-132|MOVABLE-133|MOVABLE-134|MOVABLE-135|MOVABLE-136|MOVABLE-137|MOVABLE-138|MOVABLE-139|
MOVABLE-14|MOVABLE-140|MOVABLE-141|MOVABLE-142|MOVABLE-143|MOVABLE-144|MOVABLE-15|MOVABLE-16|MOVABLE-17|MOVABLE-18|
MOVABLE-19|MOVABLE-2|MOVABLE-20|MOVABLE-21|MOVABLE-22|MOVABLE-23|MOVABLE-24|MOVABLE-25|MOVABLE-26|MOVABLE-27|
MOVABLE-28|MOVABLE-29|MOVABLE-3|MOVABLE-30|MOVABLE-31|MOVABLE-32|MOVABLE-33|MOVABLE-34|MOVABLE-35|MOVABLE-36|
MOVABLE-37|MOVABLE-38|MOVABLE-39|MOVABLE-4|MOVABLE-40|MOVABLE-41|MOVABLE-42|MOVABLE-43|MOVABLE-44|MOVABLE-45|
MOVABLE-46|MOVABLE-47|MOVABLE-48|MOVABLE-49|MOVABLE-5|MOVABLE-50|MOVABLE-51|MOVABLE-52|MOVABLE-53|MOVABLE-54|
MOVABLE-55|MOVABLE-56|MOVABLE-57|MOVABLE-58|MOVABLE-59|MOVABLE-6|MOVABLE-60|MOVABLE-61|MOVABLE-62|MOVABLE-63|
MOVABLE-64|MOVABLE-65|MOVABLE-66|MOVABLE-67|MOVABLE-68|MOVABLE-69|MOVABLE-7|MOVABLE-70|MOVABLE-71|MOVABLE-72|
MOVABLE-73|MOVABLE-74|MOVABLE-75|MOVABLE-76|MOVABLE-77|MOVABLE-78|MOVABLE-79|MOVABLE-8|MOVABLE-80|MOVABLE-81|
MOVABLE-82|MOVABLE-83|MOVABLE-84|MOVABLE-85|MOVABLE-86|MOVABLE-87|MOVABLE-88|MOVABLE-89|MOVABLE-9|MOVABLE-90|
MOVABLE-91|MOVABLE-92|MOVABLE-93|MOVABLE-94|MOVABLE-95|MOVABLE-96|MOVABLE-97|MOVABLE-98|MOVABLE-99|MOVABLE-GROUP1|
MOVABLE-GROUP10|MOVABLE-GROUP11|MOVABLE-GROUP12|MOVABLE-GROUP2|MOVABLE-GROUP3|MOVABLE-GROUP4|MOVABLE-GROUP5|
MOVABLE-GROUP6|MOVABLE-GROUP7|MOVABLE-GROUP8|MOVABLE-GROUP9|backdropShow|barColumns|barColumns1|barColumns10|
barColumns11|barColumns12|barColumns2|barColumns3|barColumns4|barColumns5|barColumns6|barColumns7|barColumns8|
barColumns9|barFaded|barFaded1|barFaded10|barFaded11|barFaded12|barFaded2|barFaded3|barFaded4|barFaded5|barFaded6|
barFaded7|barFaded8|barFaded9|barFadedCombat|barFadedCombat1|barFadedCombat10|barFadedCombat11|barFadedCombat12|
barFadedCombat2|barFadedCombat3|barFadedCombat4|barFadedCombat5|barFadedCombat6|barFadedCombat7|barFadedCombat8|
barFadedCombat9|barFlipHorizontal|barFlipHorizontal1|barFlipHorizontal10|barFlipHorizontal11|barFlipHorizontal12|
barFlipHorizontal2|barFlipHorizontal3|barFlipHorizontal4|barFlipHorizontal5|barFlipHorizontal6|barFlipHorizontal7|
barFlipHorizontal8|barFlipHorizontal9|barFlipVertical|barFlipVertical1|barFlipVertical10|barFlipVertical11|
barFlipVertical12|barFlipVertical2|barFlipVertical3|barFlipVertical4|barFlipVertical5|barFlipVertical6|
barFlipVertical7|barFlipVertical8|barFlipVertical9|barHideInCombat|barHideInCombat1|barHideInCombat10|
barHideInCombat11|barHideInCombat12|barHideInCombat2|barHideInCombat3|barHideInCombat4|barHideInCombat5|
barHideInCombat6|barHideInCombat7|barHideInCombat8|barHideInCombat9|barHideInOverride|barHideInOverride1|
barHideInOverride10|barHideInOverride11|barHideInOverride12|barHideInOverride2|barHideInOverride3|
barHideInOverride4|barHideInOverride5|barHideInOverride6|barHideInOverride7|barHideInOverride8|barHideInOverride9|
barHideInPetBattle|barHideInPetBattle1|barHideInPetBattle10|barHideInPetBattle11|barHideInPetBattle12|
barHideInPetBattle2|barHideInPetBattle3|barHideInPetBattle4|barHideInPetBattle5|barHideInPetBattle6|
barHideInPetBattle7|barHideInPetBattle8|barHideInPetBattle9|barHideInVehicle|barHideInVehicle1|barHideInVehicle10|
barHideInVehicle11|barHideInVehicle12|barHideInVehicle2|barHideInVehicle3|barHideInVehicle4|barHideInVehicle5|
barHideInVehicle6|barHideInVehicle7|barHideInVehicle8|barHideInVehicle9|barHideNotCombat|barHideNotCombat1|
barHideNotCombat10|barHideNotCombat11|barHideNotCombat12|barHideNotCombat2|barHideNotCombat3|barHideNotCombat4|
barHideNotCombat5|barHideNotCombat6|barHideNotCombat7|barHideNotCombat8|barHideNotCombat9|barMouseover|
barMouseover1|barMouseover10|barMouseover11|barMouseover12|barMouseover2|barMouseover3|barMouseover4|barMouseover5|
barMouseover6|barMouseover7|barMouseover8|barMouseover9|barNumToShow|barNumToShow1|barNumToShow10|barNumToShow11|
barNumToShow12|barNumToShow2|barNumToShow3|barNumToShow4|barNumToShow5|barNumToShow6|barNumToShow7|barNumToShow8|
barNumToShow9|barOpacity|barOpacity1|barOpacity10|barOpacity11|barOpacity12|barOpacity2|barOpacity3|barOpacity4|
barOpacity5|barOpacity6|barOpacity7|barOpacity8|barOpacity9|barPaging|barPaging1|barPaging10|barPaging11|
barPaging12|barPaging2|barPaging3|barPaging4|barPaging5|barPaging6|barPaging7|barPaging8|barPaging9|barScale|
barScale1|barScale10|barScale11|barScale12|barScale2|barScale3|barScale4|barScale5|barScale6|barScale7|barScale8|
barScale9|barSpacing|barSpacing1|barSpacing10|barSpacing11|barSpacing12|barSpacing2|barSpacing3|barSpacing4|
barSpacing5|barSpacing6|barSpacing7|barSpacing8|barSpacing9|barVisibility|barVisibility1|barVisibility10|
barVisibility11|barVisibility12|barVisibility2|barVisibility3|barVisibility4|barVisibility5|barVisibility6|
barVisibility7|barVisibility8|barVisibility9|buttonLock|buttonLockKey|clampFrames|clickDirection|clickIncluded|
colorLack|cooldownFontColor|cooldownFontSize|cooldownFontStyleName|cooldownFontStyleNum|cooldownFontTypeName|
cooldownFontTypeNum|defbarHideTooltip|defbarSetUnitAttributes|defbarShowActionText|defbarShowBindings|
defbarShowCooldown|defbarShowRange|defbarShowRecharge|disableDefaultActionBar|disableDragonflightActionBar|
disableIconIntro|displayActionText|displayBindings|displayCount|displayRangeDot|displayRecharge|dragHideTooltip|
dragOnTop|dragTransparent|flyoutDirection|hideExtraBar3|hideExtraBar4|hideExtraBar5|hideExtraBar6|hideGlow|hideGrid|
hideTooltip|minimumCooldownToBling|newZoneAbilities|onMouseDown|orientation|orientation1|orientation10|
orientation11|orientation12|orientation2|orientation3|orientation4|orientation5|orientation6|orientation7|
orientation8|orientation9|pageAdvanced|pageAltKey|pageAltKey1|pageAltKey10|pageAltKey11|pageAltKey12|pageAltKey2|
pageAltKey3|pageAltKey4|pageAltKey5|pageAltKey6|pageAltKey7|pageAltKey8|pageAltKey9|pageBasic|pageCtrlKey|
pageCtrlKey1|pageCtrlKey10|pageCtrlKey11|pageCtrlKey12|pageCtrlKey2|pageCtrlKey3|pageCtrlKey4|pageCtrlKey5|
pageCtrlKey6|pageCtrlKey7|pageCtrlKey8|pageCtrlKey9|pageShiftKey|pageShiftKey1|pageShiftKey10|pageShiftKey11|
pageShiftKey12|pageShiftKey2|pageShiftKey3|pageShiftKey4|pageShiftKey5|pageShiftKey6|pageShiftKey7|pageShiftKey8|
pageShiftKey9|pullForwardChallengeMode|pullForwardCovenantSanctum|shiftFocus|shiftFocusOffset|shiftMultiCast|
shiftParty|shiftPartyOffset|shiftPet|shiftPetOffset|shiftPossess|shiftShapeshift|showCTBottomBar|showGroup|
showGroup1|showGroup10|showGroup11|showGroup12|showGroup2|showGroup3|showGroup4|showGroup5|showGroup6|showGroup7|
showGroup8|showGroup9|skinID|skinMasque|skinNumber|unitAttribute1|unitAttribute2|unitAttribute3|useNonEmptyNormal|
vehicleHideOther|visAdvanced|visBasic|
]=],
		CT_BottomBar = [=[
MOVABLE-Action Bar Arrows|MOVABLE-Bags Bar|MOVABLE-Class Bar|MOVABLE-Classic Key Ring Button|
MOVABLE-Classic Performance Bar|MOVABLE-Experience Bar|MOVABLE-Extra Bar|MOVABLE-Flight Bar|MOVABLE-Framerate Bar|
MOVABLE-Menu Bar|MOVABLE-MultiCastBar|MOVABLE-Pet Bar|MOVABLE-Possess Bar|MOVABLE-Reputation Bar|MOVABLE-Stance Bar|
MOVABLE-Status Bar|MOVABLE-Talking Head|MOVABLE-Vehicle Bar|MOVABLE-Zone Ability Button|bagsBarHideBags|
bagsBarSpacing|barOpacity|barScale|barSpacing|clampFrames|customStatusBarHideArtifact|customStatusBarHideAzerite|
customStatusBarHideExp|customStatusBarHideHonor|customStatusBarHideReputation|customStatusBarWidth|
disableDefaultActionBar|disableDragonflightActionBar|disableDragonflightActionBarInVehicle|
disableDragonflightActionBarWhileDragonriding|dragHideTooltip|enable|enableAction Bar Arrows|enableBags Bar|
enableClass Bar|enableClassic Key Ring Button|enableClassic Performance Bar|enableExperience Bar|enableExtra Bar|
enableFlight Bar|enableFramerate Bar|enableMenu Bar|enableMultiCastBar|enablePet Bar|enablePossess Bar|
enableReputation Bar|enableStance Bar|enableStatus Bar|enableTalking Head|enableVehicle Bar|
enableZone Ability Button|expBarHideAtMaxLevel|expBarHideBorder|expBarHideDivisions|expBarNumDivisions|
expBarShowMaxLevelBar|expBarWidth|exprepAltBorder|exprepAltDivisions|extraBarScale|extraBarTexture|hideGryphons|
hideMenuAndBagsBackground|hideTexturesBackground|microButtonSpacing|orientation|orientationAction Bar Arrows|
orientationBags Bar|orientationClass Bar|orientationClassic Key Ring Button|orientationClassic Performance Bar|
orientationExperience Bar|orientationExtra Bar|orientationFlight Bar|orientationFramerate Bar|orientationMenu Bar|
orientationMultiCastBar|orientationPet Bar|orientationPossess Bar|orientationReputation Bar|orientationStance Bar|
orientationStatus Bar|orientationTalking Head|orientationVehicle Bar|orientationZone Ability Button|petBarOpacity|
petBarScale|petBarSpacing|petbattleHideEnabledBars|repBarCoverExpBar|repBarHideBorder|repBarHideDivisions|
repBarHideNoRep|repBarNumDivisions|repBarWidth|rescaleMicroButtons|showCTBarMod|showGroup|showLions|
vehicleBarAimButtons|vehicleHideEnabledBars|vehicleHideFrame|
]=],
		CT_BuffMod = [=[
acDispellableOnly|acDurationWarn|acMaxCount|acShowTitle|backgroundColor|bgColorAURA|bgColorBUFF|bgColorCONSOLIDATED|
bgColorDEBUFF|bgColorITEM|buffEngine|buffSize1|buffSize2|buffSpacing|buttonStyle|clampWindow|colorBuffs1|
colorCodeBackground1|colorCodeDebuffs1|colorCodeIcons1|colorCodeIcons2|consolidateDurationMinutes|
consolidateDurationSeconds|consolidateFractionPercent|consolidateThresholdMinutes|consolidateThresholdSeconds|
consolidatedColor|consolidatedHideTimer|dataSide2|detailWidth1|disableTooltips|disableWindow|durationFormat1|
durationFormat2|durationLocation1|enableExpiration|expirationCastOnly|expirationSound|expirationTime1|
expirationTime2|expirationTime3|flashTime|fontSize|groupByPriority|hideBlizzardBuffs|hideBlizzardConsolidated|
hideBlizzardEnchants|layoutType|lockWindow|maxWraps|nameJustifyNoTime1|nameJustifyWithTime1|normalIconBorder1|
normalIconBorder2|playerUnsecure|rightAlign1|separateOwn|separateZero|showBackground|showBorder|showBuffTimer1|
showDays1|showDays2|showNames1|showTimerBackground1|showTimers1|showTimers2|sortDirection|sortMethod|sortSeq1|
sortSeq2|sortSeq3|sortSeq4|sortSeq5|spacingFromIcon2|spacingOnLeft1|spacingOnRight1|timeJustifyNoName1|unitType|
useCustomBackgroundColor|userEdgeBottom|userEdgeLeft|userEdgeRight|userEdgeTop|vehicleBuffs|visAdvanced|visBasic|
visHideInCombat|visHideInVehicle|visHideNotCombat|visHideNotVehicle|visShow|windowBackgroundColor|windowOptionsList|
wrapAfter|wrapSpacing|
]=],
		CT_Core = [=[
CTCore_WatchFrameScale|MOVABLE-CASTINGBARANCHOR2|MOVABLE-CASTINGBARHELPER|MOVABLE-TICKMOD|MOVABLE-TOOLTIPANCHOR|
MOVABLE-WATCHFRAME|MOVABLE-ctBagBar|MOVABLE-ctMicroMenuBar|MOVABLE-movableLossOfControlFrame|auctionAltClickItem|
blockBankTrades|blockDuels|cameraDistanceMaxZoomFactor|castingTimers|castingbarEnabled|castingbarMovable|chatArrows|
chatClamping|chatDisableFading|chatEditHideBorder|chatEditHideFocus|chatEditMove|chatEditPosition|chatFadeDuration|
chatMinMaxSize|chatResizeEnabled|chatResizeEnabled1|chatResizeEnabled2|chatResizeEnabled3|chatResizeEnabled4|
chatResizeMouseover|chatScrolling|chatSticky|chatTimeVisible|disableBagAutomation|dragLossOfControlFrame|
enableCustomBagMenuBars|friendsMicroButton|hideGryphons|hideWorldMap|merchantAltClickItem|minimapIcon|minimapX|
minimapY|moveLossOfControlFrame|powerbaraltEnabled|powerbaraltModifier|powerbaraltMovable|powerbaraltShowAnchor|
questLevels|showCustomBagMenuAnchors|showLossOfControlFrame|tickMod|tickModFormat|tickModLock|tooltipAlpha|
tooltipAnchor|tooltipAnchorUnlock|tooltipBar|tooltipBarPosition|tooltipBg|tooltipBgColor|tooltipDisableFade|
tooltipDistance|tooltipRelocation|tradeAltClickAdd|tradeAltClickOpen|watchHeight|watchWidth|
watchframeAddMinimizeButton|watchframeAutoTrackNewestAcceptedQuest|watchframeBackground|watchframeChangeWidth|
watchframeClamped|watchframeCollapseResizeMode|watchframeEnabled|watchframeGrowUpward|watchframeHideInCombat|
watchframeLocked|watchframeModernBackdrop|watchframeModernBackdropColor|watchframeModernBackdropOpacity|
watchframeModernBackground|watchframeModernClamped|watchframeModernHeight|watchframeModernHideBorder|
watchframeModernLocked|watchframeModernWidth|watchframeObjectiveBulletCustomColor|
watchframeObjectiveBulletCustomColor1|watchframeObjectiveBulletCustomColor2|watchframeObjectiveBulletCustomColor3|
watchframeObjectiveBulletCustomColor4|watchframeObjectiveBulletGradient|watchframeObjectiveBulletSize|
watchframeObjectiveTextSize|watchframePinTrackedQuest|watchframeProgressBarCustomColor|
watchframeProgressBarCustomColor1|watchframeProgressBarCustomColor2|watchframeProgressBarCustomColor3|
watchframeProgressBarCustomColor4|watchframeProgressBarGradient|watchframeQuestItemSide|
watchframeQuestLevelCustomColor|watchframeQuestLevelCustomColor1|watchframeQuestLevelCustomColor2|
watchframeQuestLevelCustomColor3|watchframeQuestLevelCustomColor4|watchframeQuestLevelGradient|
watchframeQuestTextPadding|watchframeQuestTitleTextSize|watchframeShowBorder|watchframeShowCollapseQuests|
watchframeShowQuestControlTooltip|watchframeShowQuestDisclosure|watchframeShowTooltip|watchframeShowTrackerToggle|
watchframeSortByZone|watchframeSoundObjectiveChanged|watchframeSoundObjectiveComplete|watchframeSoundQuestComplete|
watchframeSoundQuestStarter|watchframeZoneTextSize|
]=],
		CT_Tracker = [=[
questLevels|watchframeAutoTrackNewestAcceptedQuest|watchframeCollapseResizeMode|watchframeGrowUpward|
watchframeHideInCombat|watchframeModernBackdrop|watchframeModernBackdropColor|watchframeModernBackdropOpacity|
watchframeModernBackground|watchframeModernClamped|watchframeModernHeight|watchframeModernHideBorder|
watchframeModernLocked|watchframeModernWidth|watchframeObjectiveBulletCustomColor1|watchframeObjectiveBulletCustomColor2|
watchframeObjectiveBulletCustomColor3|watchframeObjectiveBulletCustomColor4|watchframeObjectiveBulletGradient|watchframeObjectiveBulletSize|
watchframeObjectiveTextSize|watchframePinTrackedQuest|watchframeProgressBarCustomColor1|watchframeProgressBarCustomColor2|
watchframeProgressBarCustomColor3|watchframeProgressBarCustomColor4|watchframeProgressBarGradient|watchframeQuestItemSide|
watchframeQuestLevelCustomColor1|watchframeQuestLevelCustomColor2|watchframeQuestLevelCustomColor3|watchframeQuestLevelCustomColor4|
watchframeQuestLevelGradient|watchframeQuestTextPadding|watchframeQuestTitleTextSize|watchframeShowCollapseQuests|
watchframeShowQuestControlTooltip|watchframeShowQuestDisclosure|watchframeShowTrackerToggle|watchframeSortByZone|
watchframeSoundObjectiveChanged|watchframeSoundObjectiveComplete|watchframeSoundQuestComplete|watchframeSoundQuestStarter|
watchframeZoneTextSize|
]=],
		CT_MailMod = [=[
MOVABLE-MAILLOG|autoCompleteFilters|blockTrades|closeAllBags|hideLogButton|inboxRangeNew|inboxSenderNew|
inboxShowExpiry|inboxShowInbox|inboxShowLong|inboxShowMailbox|inboxShowNumbers|logColor|logDeletedMail|
logOpenedMail|logReturnedMail|logSentMail|logWindowScale|mailLogWidth|openAllBags|openBackpack|openNoBags|printLog|
saveLog|sendmailAltClickItem|sendmailAutoCompleteAccount|sendmailAutoCompleteFriends|sendmailAutoCompleteGroup|
sendmailAutoCompleteGuild|sendmailAutoCompleteInteracted|sendmailAutoCompleteOnline|sendmailAutoCompleteUse|
sendmailProtectFocus|showCheckboxes|showMoneyChange|toolMultipleItems|toolSelectMsg|
]=],
		CT_MapMod = [=[
CT_MapMod_AlphaZoomedIn|CT_MapMod_AlphaZoomedOut|CT_MapMod_AutoGatherHerbs|CT_MapMod_AutoGatherOre|
CT_MapMod_HerbNoteDisplay|CT_MapMod_HerbNoteSize|CT_MapMod_IncludeRandomSpawns|CT_MapMod_MapButton_Anchor|
CT_MapMod_MapButton_OffX|CT_MapMod_MapResetButtonPlacement|CT_MapMod_OreNoteDisplay|CT_MapMod_OreNoteSize|
CT_MapMod_OverwriteGathering|CT_MapMod_ShowCursorCoordsOnMap|CT_MapMod_ShowMapResetButton|
CT_MapMod_ShowOnFlightMaps|CT_MapMod_ShowPlayerCoordsOnMap|CT_MapMod_ShowUnreachableFlightPaths|
CT_MapMod_UserNoteDisplay|CT_MapMod_UserNoteSize|
]=],
		CT_PartyBuffs = [=[
buffSize|buffType|debuffBorder|debuffSize|debuffType|layout|numBuffs|numDebuffs|numPetBuffs|
]=],
		CT_RaidAssist = [=[
CTRAFrames_ClickCast_Target|CTRAFrames_ClickCast_ToggleMenu|CTRAFrames_ClickCast_UseCliqueAddon|
CTRAFrames_EnableFrames|CTRAFrames_HideBlizzardDefaultFrames|CTRAFrames_NumEnabledWindows|
CTRAWindow1_AuraFilterCombat|CTRAWindow1_AuraFilterNoCombat|CTRAWindow1_BorderThickness|CTRAWindow1_ColorBackground|
CTRAWindow1_ColorBackgroundClass|CTRAWindow1_ColorBackgroundDeadOrGhost|CTRAWindow1_ColorBorder|
CTRAWindow1_ColorBorderBeyondRange|CTRAWindow1_ColorBorderClass|CTRAWindow1_ColorReadyCheckNotReady|
CTRAWindow1_ColorReadyCheckWaiting|CTRAWindow1_ColorUnitFullHealthCombat|CTRAWindow1_ColorUnitFullHealthNoCombat|
CTRAWindow1_ColorUnitZeroHealthCombat|CTRAWindow1_ColorUnitZeroHealthNoCombat|CTRAWindow1_EnablePowerBar|
CTRAWindow1_EnableTargetFrame|CTRAWindow1_GrowLeft|CTRAWindow1_GrowUpward|CTRAWindow1_HealthBarAsBackground|
CTRAWindow1_HorizontalSpacing|CTRAWindow1_Orientation|CTRAWindow1_PlayerFrameScale|CTRAWindow1_RemovableDebuffColor|
CTRAWindow1_ShowBossAuras|CTRAWindow1_ShowDeathKnights|CTRAWindow1_ShowDemonHunters|CTRAWindow1_ShowDruids|
CTRAWindow1_ShowDuplicatesOnceOnly|CTRAWindow1_ShowGroup1|CTRAWindow1_ShowGroup2|CTRAWindow1_ShowGroup3|
CTRAWindow1_ShowGroup4|CTRAWindow1_ShowGroup5|CTRAWindow1_ShowGroup6|CTRAWindow1_ShowGroup7|CTRAWindow1_ShowGroup8|
CTRAWindow1_ShowGroupLabels|CTRAWindow1_ShowHeals|CTRAWindow1_ShowHealthText|CTRAWindow1_ShowHunters|
CTRAWindow1_ShowIncomingHeals|CTRAWindow1_ShowMages|CTRAWindow1_ShowMelee|CTRAWindow1_ShowMonks|
CTRAWindow1_ShowMyself|CTRAWindow1_ShowPaladins|CTRAWindow1_ShowPets|CTRAWindow1_ShowPriests|CTRAWindow1_ShowRange|
CTRAWindow1_ShowReverseCooldown|CTRAWindow1_ShowRogues|CTRAWindow1_ShowShamans|CTRAWindow1_ShowTanks|
CTRAWindow1_ShowTotalAbsorbs|CTRAWindow1_ShowWarlocks|CTRAWindow1_ShowWarriors|CTRAWindow1_TargetHealth|
CTRAWindow1_TargetPower|CTRAWindow1_VerticalSpacing|CTRAWindow1_WrapAfter|CTRAWindow2_AuraFilterCombat|
CTRAWindow2_AuraFilterNoCombat|CTRAWindow2_BorderThickness|CTRAWindow2_ColorBackground|
CTRAWindow2_ColorBackgroundClass|CTRAWindow2_ColorBackgroundDeadOrGhost|CTRAWindow2_ColorBorder|
CTRAWindow2_ColorBorderBeyondRange|CTRAWindow2_ColorBorderClass|CTRAWindow2_ColorReadyCheckNotReady|
CTRAWindow2_ColorReadyCheckWaiting|CTRAWindow2_ColorUnitFullHealthCombat|CTRAWindow2_ColorUnitFullHealthNoCombat|
CTRAWindow2_ColorUnitZeroHealthCombat|CTRAWindow2_ColorUnitZeroHealthNoCombat|CTRAWindow2_EnablePowerBar|
CTRAWindow2_EnableTargetFrame|CTRAWindow2_GrowLeft|CTRAWindow2_GrowUpward|CTRAWindow2_HealthBarAsBackground|
CTRAWindow2_HorizontalSpacing|CTRAWindow2_Orientation|CTRAWindow2_PlayerFrameScale|CTRAWindow2_RemovableDebuffColor|
CTRAWindow2_ShowBossAuras|CTRAWindow2_ShowDeathKnights|CTRAWindow2_ShowDemonHunters|CTRAWindow2_ShowDruids|
CTRAWindow2_ShowDuplicatesOnceOnly|CTRAWindow2_ShowGroup1|CTRAWindow2_ShowGroup2|CTRAWindow2_ShowGroup3|
CTRAWindow2_ShowGroup4|CTRAWindow2_ShowGroup5|CTRAWindow2_ShowGroup6|CTRAWindow2_ShowGroup7|CTRAWindow2_ShowGroup8|
CTRAWindow2_ShowGroupLabels|CTRAWindow2_ShowHeals|CTRAWindow2_ShowHealthText|CTRAWindow2_ShowHunters|
CTRAWindow2_ShowIncomingHeals|CTRAWindow2_ShowMages|CTRAWindow2_ShowMelee|CTRAWindow2_ShowMonks|
CTRAWindow2_ShowMyself|CTRAWindow2_ShowPaladins|CTRAWindow2_ShowPets|CTRAWindow2_ShowPriests|CTRAWindow2_ShowRange|
CTRAWindow2_ShowReverseCooldown|CTRAWindow2_ShowRogues|CTRAWindow2_ShowShamans|CTRAWindow2_ShowTanks|
CTRAWindow2_ShowTotalAbsorbs|CTRAWindow2_ShowWarlocks|CTRAWindow2_ShowWarriors|CTRAWindow2_TargetHealth|
CTRAWindow2_TargetPower|CTRAWindow2_VerticalSpacing|CTRAWindow2_WrapAfter|CTRAWindow3_AuraFilterCombat|
CTRAWindow3_AuraFilterNoCombat|CTRAWindow3_BorderThickness|CTRAWindow3_ColorBackground|
CTRAWindow3_ColorBackgroundClass|CTRAWindow3_ColorBackgroundDeadOrGhost|CTRAWindow3_ColorBorder|
CTRAWindow3_ColorBorderBeyondRange|CTRAWindow3_ColorBorderClass|CTRAWindow3_ColorReadyCheckNotReady|
CTRAWindow3_ColorReadyCheckWaiting|CTRAWindow3_ColorUnitFullHealthCombat|CTRAWindow3_ColorUnitFullHealthNoCombat|
CTRAWindow3_ColorUnitZeroHealthCombat|CTRAWindow3_ColorUnitZeroHealthNoCombat|CTRAWindow3_EnablePowerBar|
CTRAWindow3_EnableTargetFrame|CTRAWindow3_GrowLeft|CTRAWindow3_GrowUpward|CTRAWindow3_HealthBarAsBackground|
CTRAWindow3_HorizontalSpacing|CTRAWindow3_Orientation|CTRAWindow3_PlayerFrameScale|CTRAWindow3_RemovableDebuffColor|
CTRAWindow3_ShowBossAuras|CTRAWindow3_ShowDeathKnights|CTRAWindow3_ShowDemonHunters|CTRAWindow3_ShowDruids|
CTRAWindow3_ShowDuplicatesOnceOnly|CTRAWindow3_ShowGroup1|CTRAWindow3_ShowGroup2|CTRAWindow3_ShowGroup3|
CTRAWindow3_ShowGroup4|CTRAWindow3_ShowGroup5|CTRAWindow3_ShowGroup6|CTRAWindow3_ShowGroup7|CTRAWindow3_ShowGroup8|
CTRAWindow3_ShowGroupLabels|CTRAWindow3_ShowHeals|CTRAWindow3_ShowHealthText|CTRAWindow3_ShowHunters|
CTRAWindow3_ShowIncomingHeals|CTRAWindow3_ShowMages|CTRAWindow3_ShowMelee|CTRAWindow3_ShowMonks|
CTRAWindow3_ShowMyself|CTRAWindow3_ShowPaladins|CTRAWindow3_ShowPets|CTRAWindow3_ShowPriests|CTRAWindow3_ShowRange|
CTRAWindow3_ShowReverseCooldown|CTRAWindow3_ShowRogues|CTRAWindow3_ShowShamans|CTRAWindow3_ShowTanks|
CTRAWindow3_ShowTotalAbsorbs|CTRAWindow3_ShowWarlocks|CTRAWindow3_ShowWarriors|CTRAWindow3_TargetHealth|
CTRAWindow3_TargetPower|CTRAWindow3_VerticalSpacing|CTRAWindow3_WrapAfter|CTRAWindow4_AuraFilterCombat|
CTRAWindow4_AuraFilterNoCombat|CTRAWindow4_BorderThickness|CTRAWindow4_ColorBackground|
CTRAWindow4_ColorBackgroundClass|CTRAWindow4_ColorBackgroundDeadOrGhost|CTRAWindow4_ColorBorder|
CTRAWindow4_ColorBorderBeyondRange|CTRAWindow4_ColorBorderClass|CTRAWindow4_ColorReadyCheckNotReady|
CTRAWindow4_ColorReadyCheckWaiting|CTRAWindow4_ColorUnitFullHealthCombat|CTRAWindow4_ColorUnitFullHealthNoCombat|
CTRAWindow4_ColorUnitZeroHealthCombat|CTRAWindow4_ColorUnitZeroHealthNoCombat|CTRAWindow4_EnablePowerBar|
CTRAWindow4_EnableTargetFrame|CTRAWindow4_GrowLeft|CTRAWindow4_GrowUpward|CTRAWindow4_HealthBarAsBackground|
CTRAWindow4_HorizontalSpacing|CTRAWindow4_Orientation|CTRAWindow4_PlayerFrameScale|CTRAWindow4_RemovableDebuffColor|
CTRAWindow4_ShowBossAuras|CTRAWindow4_ShowDeathKnights|CTRAWindow4_ShowDemonHunters|CTRAWindow4_ShowDruids|
CTRAWindow4_ShowDuplicatesOnceOnly|CTRAWindow4_ShowGroup1|CTRAWindow4_ShowGroup2|CTRAWindow4_ShowGroup3|
CTRAWindow4_ShowGroup4|CTRAWindow4_ShowGroup5|CTRAWindow4_ShowGroup6|CTRAWindow4_ShowGroup7|CTRAWindow4_ShowGroup8|
CTRAWindow4_ShowGroupLabels|CTRAWindow4_ShowHeals|CTRAWindow4_ShowHealthText|CTRAWindow4_ShowHunters|
CTRAWindow4_ShowIncomingHeals|CTRAWindow4_ShowMages|CTRAWindow4_ShowMelee|CTRAWindow4_ShowMonks|
CTRAWindow4_ShowMyself|CTRAWindow4_ShowPaladins|CTRAWindow4_ShowPets|CTRAWindow4_ShowPriests|CTRAWindow4_ShowRange|
CTRAWindow4_ShowReverseCooldown|CTRAWindow4_ShowRogues|CTRAWindow4_ShowShamans|CTRAWindow4_ShowTanks|
CTRAWindow4_ShowTotalAbsorbs|CTRAWindow4_ShowWarlocks|CTRAWindow4_ShowWarriors|CTRAWindow4_TargetHealth|
CTRAWindow4_TargetPower|CTRAWindow4_VerticalSpacing|CTRAWindow4_WrapAfter|CTRAWindow5_AuraFilterCombat|
CTRAWindow5_AuraFilterNoCombat|CTRAWindow5_BorderThickness|CTRAWindow5_ColorBackground|
CTRAWindow5_ColorBackgroundClass|CTRAWindow5_ColorBackgroundDeadOrGhost|CTRAWindow5_ColorBorder|
CTRAWindow5_ColorBorderBeyondRange|CTRAWindow5_ColorBorderClass|CTRAWindow5_ColorReadyCheckNotReady|
CTRAWindow5_ColorReadyCheckWaiting|CTRAWindow5_ColorUnitFullHealthCombat|CTRAWindow5_ColorUnitFullHealthNoCombat|
CTRAWindow5_ColorUnitZeroHealthCombat|CTRAWindow5_ColorUnitZeroHealthNoCombat|CTRAWindow5_EnablePowerBar|
CTRAWindow5_EnableTargetFrame|CTRAWindow5_GrowLeft|CTRAWindow5_GrowUpward|CTRAWindow5_HealthBarAsBackground|
CTRAWindow5_HorizontalSpacing|CTRAWindow5_Orientation|CTRAWindow5_PlayerFrameScale|CTRAWindow5_RemovableDebuffColor|
CTRAWindow5_ShowBossAuras|CTRAWindow5_ShowDeathKnights|CTRAWindow5_ShowDemonHunters|CTRAWindow5_ShowDruids|
CTRAWindow5_ShowDuplicatesOnceOnly|CTRAWindow5_ShowGroup1|CTRAWindow5_ShowGroup2|CTRAWindow5_ShowGroup3|
CTRAWindow5_ShowGroup4|CTRAWindow5_ShowGroup5|CTRAWindow5_ShowGroup6|CTRAWindow5_ShowGroup7|CTRAWindow5_ShowGroup8|
CTRAWindow5_ShowGroupLabels|CTRAWindow5_ShowHeals|CTRAWindow5_ShowHealthText|CTRAWindow5_ShowHunters|
CTRAWindow5_ShowIncomingHeals|CTRAWindow5_ShowMages|CTRAWindow5_ShowMelee|CTRAWindow5_ShowMonks|
CTRAWindow5_ShowMyself|CTRAWindow5_ShowPaladins|CTRAWindow5_ShowPets|CTRAWindow5_ShowPriests|CTRAWindow5_ShowRange|
CTRAWindow5_ShowReverseCooldown|CTRAWindow5_ShowRogues|CTRAWindow5_ShowShamans|CTRAWindow5_ShowTanks|
CTRAWindow5_ShowTotalAbsorbs|CTRAWindow5_ShowWarlocks|CTRAWindow5_ShowWarriors|CTRAWindow5_TargetHealth|
CTRAWindow5_TargetPower|CTRAWindow5_VerticalSpacing|CTRAWindow5_WrapAfter|CTRAWindow6_AuraFilterCombat|
CTRAWindow6_AuraFilterNoCombat|CTRAWindow6_BorderThickness|CTRAWindow6_ColorBackground|
CTRAWindow6_ColorBackgroundClass|CTRAWindow6_ColorBackgroundDeadOrGhost|CTRAWindow6_ColorBorder|
CTRAWindow6_ColorBorderBeyondRange|CTRAWindow6_ColorBorderClass|CTRAWindow6_ColorReadyCheckNotReady|
CTRAWindow6_ColorReadyCheckWaiting|CTRAWindow6_ColorUnitFullHealthCombat|CTRAWindow6_ColorUnitFullHealthNoCombat|
CTRAWindow6_ColorUnitZeroHealthCombat|CTRAWindow6_ColorUnitZeroHealthNoCombat|CTRAWindow6_EnablePowerBar|
CTRAWindow6_EnableTargetFrame|CTRAWindow6_GrowLeft|CTRAWindow6_GrowUpward|CTRAWindow6_HealthBarAsBackground|
CTRAWindow6_HorizontalSpacing|CTRAWindow6_Orientation|CTRAWindow6_PlayerFrameScale|CTRAWindow6_RemovableDebuffColor|
CTRAWindow6_ShowBossAuras|CTRAWindow6_ShowDeathKnights|CTRAWindow6_ShowDemonHunters|CTRAWindow6_ShowDruids|
CTRAWindow6_ShowDuplicatesOnceOnly|CTRAWindow6_ShowGroup1|CTRAWindow6_ShowGroup2|CTRAWindow6_ShowGroup3|
CTRAWindow6_ShowGroup4|CTRAWindow6_ShowGroup5|CTRAWindow6_ShowGroup6|CTRAWindow6_ShowGroup7|CTRAWindow6_ShowGroup8|
CTRAWindow6_ShowGroupLabels|CTRAWindow6_ShowHeals|CTRAWindow6_ShowHealthText|CTRAWindow6_ShowHunters|
CTRAWindow6_ShowIncomingHeals|CTRAWindow6_ShowMages|CTRAWindow6_ShowMelee|CTRAWindow6_ShowMonks|
CTRAWindow6_ShowMyself|CTRAWindow6_ShowPaladins|CTRAWindow6_ShowPets|CTRAWindow6_ShowPriests|CTRAWindow6_ShowRange|
CTRAWindow6_ShowReverseCooldown|CTRAWindow6_ShowRogues|CTRAWindow6_ShowShamans|CTRAWindow6_ShowTanks|
CTRAWindow6_ShowTotalAbsorbs|CTRAWindow6_ShowWarlocks|CTRAWindow6_ShowWarriors|CTRAWindow6_TargetHealth|
CTRAWindow6_TargetPower|CTRAWindow6_VerticalSpacing|CTRAWindow6_WrapAfter|CTRAWindow7_AuraFilterCombat|
CTRAWindow7_AuraFilterNoCombat|CTRAWindow7_BorderThickness|CTRAWindow7_ColorBackground|
CTRAWindow7_ColorBackgroundClass|CTRAWindow7_ColorBackgroundDeadOrGhost|CTRAWindow7_ColorBorder|
CTRAWindow7_ColorBorderBeyondRange|CTRAWindow7_ColorBorderClass|CTRAWindow7_ColorReadyCheckNotReady|
CTRAWindow7_ColorReadyCheckWaiting|CTRAWindow7_ColorUnitFullHealthCombat|CTRAWindow7_ColorUnitFullHealthNoCombat|
CTRAWindow7_ColorUnitZeroHealthCombat|CTRAWindow7_ColorUnitZeroHealthNoCombat|CTRAWindow7_EnablePowerBar|
CTRAWindow7_EnableTargetFrame|CTRAWindow7_GrowLeft|CTRAWindow7_GrowUpward|CTRAWindow7_HealthBarAsBackground|
CTRAWindow7_HorizontalSpacing|CTRAWindow7_Orientation|CTRAWindow7_PlayerFrameScale|CTRAWindow7_RemovableDebuffColor|
CTRAWindow7_ShowBossAuras|CTRAWindow7_ShowDeathKnights|CTRAWindow7_ShowDemonHunters|CTRAWindow7_ShowDruids|
CTRAWindow7_ShowDuplicatesOnceOnly|CTRAWindow7_ShowGroup1|CTRAWindow7_ShowGroup2|CTRAWindow7_ShowGroup3|
CTRAWindow7_ShowGroup4|CTRAWindow7_ShowGroup5|CTRAWindow7_ShowGroup6|CTRAWindow7_ShowGroup7|CTRAWindow7_ShowGroup8|
CTRAWindow7_ShowGroupLabels|CTRAWindow7_ShowHeals|CTRAWindow7_ShowHealthText|CTRAWindow7_ShowHunters|
CTRAWindow7_ShowIncomingHeals|CTRAWindow7_ShowMages|CTRAWindow7_ShowMelee|CTRAWindow7_ShowMonks|
CTRAWindow7_ShowMyself|CTRAWindow7_ShowPaladins|CTRAWindow7_ShowPets|CTRAWindow7_ShowPriests|CTRAWindow7_ShowRange|
CTRAWindow7_ShowReverseCooldown|CTRAWindow7_ShowRogues|CTRAWindow7_ShowShamans|CTRAWindow7_ShowTanks|
CTRAWindow7_ShowTotalAbsorbs|CTRAWindow7_ShowWarlocks|CTRAWindow7_ShowWarriors|CTRAWindow7_TargetHealth|
CTRAWindow7_TargetPower|CTRAWindow7_VerticalSpacing|CTRAWindow7_WrapAfter|CTRAWindow8_AuraFilterCombat|
CTRAWindow8_AuraFilterNoCombat|CTRAWindow8_BorderThickness|CTRAWindow8_ColorBackground|
CTRAWindow8_ColorBackgroundClass|CTRAWindow8_ColorBackgroundDeadOrGhost|CTRAWindow8_ColorBorder|
CTRAWindow8_ColorBorderBeyondRange|CTRAWindow8_ColorBorderClass|CTRAWindow8_ColorReadyCheckNotReady|
CTRAWindow8_ColorReadyCheckWaiting|CTRAWindow8_ColorUnitFullHealthCombat|CTRAWindow8_ColorUnitFullHealthNoCombat|
CTRAWindow8_ColorUnitZeroHealthCombat|CTRAWindow8_ColorUnitZeroHealthNoCombat|CTRAWindow8_EnablePowerBar|
CTRAWindow8_EnableTargetFrame|CTRAWindow8_GrowLeft|CTRAWindow8_GrowUpward|CTRAWindow8_HealthBarAsBackground|
CTRAWindow8_HorizontalSpacing|CTRAWindow8_Orientation|CTRAWindow8_PlayerFrameScale|CTRAWindow8_RemovableDebuffColor|
CTRAWindow8_ShowBossAuras|CTRAWindow8_ShowDeathKnights|CTRAWindow8_ShowDemonHunters|CTRAWindow8_ShowDruids|
CTRAWindow8_ShowDuplicatesOnceOnly|CTRAWindow8_ShowGroup1|CTRAWindow8_ShowGroup2|CTRAWindow8_ShowGroup3|
CTRAWindow8_ShowGroup4|CTRAWindow8_ShowGroup5|CTRAWindow8_ShowGroup6|CTRAWindow8_ShowGroup7|CTRAWindow8_ShowGroup8|
CTRAWindow8_ShowGroupLabels|CTRAWindow8_ShowHeals|CTRAWindow8_ShowHealthText|CTRAWindow8_ShowHunters|
CTRAWindow8_ShowIncomingHeals|CTRAWindow8_ShowMages|CTRAWindow8_ShowMelee|CTRAWindow8_ShowMonks|
CTRAWindow8_ShowMyself|CTRAWindow8_ShowPaladins|CTRAWindow8_ShowPets|CTRAWindow8_ShowPriests|CTRAWindow8_ShowRange|
CTRAWindow8_ShowReverseCooldown|CTRAWindow8_ShowRogues|CTRAWindow8_ShowShamans|CTRAWindow8_ShowTanks|
CTRAWindow8_ShowTotalAbsorbs|CTRAWindow8_ShowWarlocks|CTRAWindow8_ShowWarriors|CTRAWindow8_TargetHealth|
CTRAWindow8_TargetPower|CTRAWindow8_VerticalSpacing|CTRAWindow8_WrapAfter|CTRA_ClickCast_Target|
CTRA_ClickCast_ToggleMenu|CTRA_ExtendReadyChecks|CTRA_MonitorDurability|CTRA_ShareDurability|MOVABLE-CTRAWindow1|
MOVABLE-CTRAWindow2|MOVABLE-CTRAWindow3|MOVABLE-CTRAWindow4|MOVABLE-CTRAWindow5|MOVABLE-CTRAWindow6|
MOVABLE-CTRAWindow7|MOVABLE-CTRAWindow8|
]=],
		CT_Timer = [=[
hideBG|position|showSeconds|showTimer|
]=],
		CT_Viewport = [=[
CTVP_SuppressLoadingMessage|color|savedViewport|
]=],
	};
	-- Values are restricted to the shape used by the actual option, not just
	-- filtered for likely names. No user-supplied keys or free text are copied.
	local function set(list)
		local out = {};
		for token in list:gmatch("[^|\r\n]+") do out[token] = true; end
		return out;
	end
	local fields = {};
	for addon, declaration in pairs(declarations) do fields[addon] = set(declaration); end
	fields.CT_Core["MOVABLE-PowerBarAltAnchor"] = true;
	fields.CT_BuffMod.visWindow = true;
	for i = 1, 144 do fields.CT_BarMod["flyoutDirection" .. i] = true; end
	local points = set("TOP|TOPLEFT|TOPRIGHT|BOTTOM|BOTTOMLEFT|BOTTOMRIGHT|LEFT|RIGHT|CENTER");
	local anchors = set("UIParent|WorldFrame|Minimap|MiniMapCluster|UIParentManagedFrameContainer");
	local units = set("player|vehicle|pet|target|focus");
	local colors = set("cooldownFontColor|backgroundColor|bgColorAURA|bgColorBUFF|bgColorCONSOLIDATED|bgColorDEBUFF|bgColorITEM|consolidatedColor|windowBackgroundColor|tooltipBgColor|watchframeBackground|watchframeModernBackdrop|watchframeModernBackdropColor|logColor|color");
	local background = set("Default|Solid|Blizzard Tooltip|Blizzard Dialog|Blizzard Parchment");
	local bar = set("Default|Solid|Blizzard|Blizzard Character Skills Bar|Blizzard Raid Bar");
	local gradient = set("Default|Gradient|Custom Gradient");
	local collapse = set("Default|Grow / Shrink|Keep Height");
	local sound = set("Off|kit:IG_MAINMENU_OPTION_CHECKBOX_ON|kit:IG_QUEST_LIST_COMPLETE|kit:READY_CHECK|kit:UI_QUEST_COMPLETE|kit:UI_QUEST_OBJECTIVES_COMPLETE|lsm:More work?|lsm:Peon Ready|lsm:Quest Added|lsm:Quest Completed|lsm:Quest Failed|lsm:Work complete!");
	-- Only shipped, fixed native audio identifiers are shareable.
	for name in pairs(set("file:567400|file:567439|file:567459|file:558132|file:558137|file:558141|file:558134|file:558143|file:558135|file:558136|file:558147|file:558140|file:558145|file:558133|file:558144|file:558142|file:558146|file:556000|file:555997|file:555992|file:556006|file:555998|file:556003|file:556004|file:556005|file:555999|file:555996|file:555994|file:555993|file:556002|file:556001|kit:IG_MAINMENU_OPTION_CHECKBOX_ON|kit:IG_QUEST_LIST_SELECT|kit:IG_QUEST_LIST_COMPLETE|kit:UI_AUTO_QUEST_COMPLETE|kit:UI_WORLDQUEST_COMPLETE|kit:READY_CHECK|kit:7194|kit:7195|kit:7516|kit:7514|kit:416|kit:417|kit:418|kit:420|kit:414|kit:23615|kit:348529|kit:6199|kit:6195|kit:6291|kit:UI_QUEST_OBJECTIVES_COMPLETE|kit:UI_QUEST_COMPLETE")) do sound[name] = true; end
	local font = set("Friz Quadrata TT|Arial Narrow|Morpheus|Skurri|Fonts\\FRIZQT__.TTF|Fonts\\ARIALN.TTF|Fonts\\MORPHEUS.TTF|Fonts\\SKURRI.TTF");
	local fontStyle = set("None|NONE|OUTLINE|THICKOUTLINE|MONOCHROME|MONOCHROME,OUTLINE|MONOCHROME,THICKOUTLINE|normal|outline|thickoutline");
	fontStyle[""] = true;
	local stringValues = {
		CT_Core = {
			tooltipBg = background, watchframeModernBackground = background, tooltipBar = bar,
			watchframeObjectiveBulletGradient = gradient, watchframeProgressBarGradient = gradient, watchframeQuestLevelGradient = gradient,
			watchframeCollapseResizeMode = collapse, watchframeSoundObjectiveChanged = sound,
			watchframeSoundObjectiveComplete = sound, watchframeSoundQuestComplete = sound, watchframeSoundQuestStarter = sound,
		},
		CT_BarMod = { cooldownFontTypeName = font, cooldownFontStyleName = fontStyle, skinID = set("standard|alternate") },
		CT_MapMod = { CT_MapMod_MapButton_Anchor = points },
	};
	stringValues.CT_Tracker = stringValues.CT_Core;
	local directions = set("UP|DOWN|LEFT|RIGHT");
	local trackerNumbers = set("watchframeModernWidth|watchframeModernHeight|watchframeModernBackdropOpacity|watchframeQuestItemSide|watchframeObjectiveBulletSize|watchframeQuestTextPadding|watchframeQuestTitleTextSize|watchframeObjectiveTextSize|watchframeZoneTextSize|CTCore_WatchFrameScale|watchHeight|watchWidth");
	local orientations = set("HORIZONTAL|VERTICAL|ACROSS|DOWN");
	local function number(v, lo, hi)
		return type(v) == "number" and v == v and v >= lo and v <= hi;
	end
	local function tupleColor(v)
		if type(v) ~= "table" then return; end
		local r, g, b, a;
		if v[1] ~= nil then r, g, b, a = v[1], v[2], v[3], v[4];
		else r, g, b, a = v.r, v.g, v.b, v.a; end
		if not number(r, 0, 1) or not number(g, 0, 1) or not number(b, 0, 1) then return; end
		if a ~= nil and not number(a, 0, 1) then return; end
		return {r, g, b, a or 1};
	end
	local function position(v, shape)
		if type(v) ~= "table" or type(v[1]) ~= "string" or not points[v[1]] or type(v[3]) ~= "string" or not points[v[3]] then return; end
		if v[2] ~= nil and (type(v[2]) ~= "string" or not anchors[v[2]]) then return; end
		if not number(v[4], -20000, 20000) or not number(v[5], -20000, 20000) then return; end
		local out = { v[1], v[2], v[3], v[4], v[5] };
		if shape == "buff" then
			if v[6] ~= nil then if not number(v[6], 0, 20000) then return; end; out[6] = v[6]; end
			if v[7] ~= nil then if not number(v[7], 0, 20000) then return; end; out[7] = v[7]; end
		elseif shape == "movable" and v[6] ~= nil then
			if not number(v[6], 0.05, 10) then return; end; out[6] = v[6];
		end
		return out;
	end
	local function scalar(addon, k, v)
		if colors[k] or ((addon == "CT_Core" or addon == "CT_Tracker") and k:match("^watchframe%a+CustomColor[1-4]?$"))
			or (addon == "CT_RaidAssist" and k:match("^CTRAWindow%d+_Color") and not k:match("Class$")) then
			return tupleColor(v);
		end
		if k:match("^MOVABLE%-") then return position(v, "movable"); end
		if k == "position" then return position(v, addon == "CT_BuffMod" and "buff" or "timer"); end
		if addon == "CT_Viewport" and k == "savedViewport" then
			if type(v) ~= "table" then return; end
			local out = {};
			for i = 1, 4 do if not number(v[i], 0, 20000) then return; end; out[i] = v[i]; end
			return out;
		end
		-- Never move a user-defined conditional expression, or its mode flag.
		if k == "visAdvanced" or k == "pageAdvanced" or k == "visBasic" or k == "pageBasic" then return; end
		if k:match("^barVisibility%d*$") or k:match("^barPaging%d*$") then if v == 1 then return v; end; return; end
		if k == "visWindow" then if v == 1 or v == 2 then return v; end; return; end
		local whitelist = stringValues[addon] and stringValues[addon][k];
		if addon == "CT_BarMod" and k:match("^flyoutDirection%d*$") then whitelist = directions; end
		if (addon == "CT_BarMod" or addon == "CT_BottomBar" or addon == "CT_RaidAssist") and (k:match("^orientation") or k:match("_Orientation$")) then whitelist = orientations; end
		if type(v) == "string" then
			if whitelist and whitelist[v] then
				if whitelist == gradient then
					if v == "Default" then return false; elseif v == "Gradient" then return true; end
				end
				return v;
			end
			return;
		end
		if whitelist and k ~= "watchframeObjectiveBulletGradient" and k ~= "watchframeProgressBarGradient" and k ~= "watchframeQuestLevelGradient"
			and not k:match("^orientation") and not k:match("_Orientation$") then return; end
		if k == "watchframeObjectiveBulletGradient" or k == "watchframeProgressBarGradient" or k == "watchframeQuestLevelGradient" then
			if type(v) == "boolean" then return v; end; return;
		end
		if (addon == "CT_Core" or addon == "CT_Tracker") and trackerNumbers[k] then
			if number(v, 0, 20000) then return v; end; return;
		end
		if type(v) == "boolean" or number(v, -100000, 100000) then return v; end
	end
	local function buffWindows(source)
		if type(source) ~= "table" then return; end
		local out = {};
		for id = 1, 64 do
			local w = source[id];
			if type(w) == "table" then
				local clean = {};
				if type(w.unitId) == "string" and units[w.unitId] then clean.unitId = w.unitId; end
				local p = type(w.primaryOptionsList) == "table" and w.primaryOptionsList[1];
				if type(p) == "table" then
					local primary = {};
					for k in pairs(fields.CT_BuffMod) do
						local value = p[k];
						if k ~= "windowOptionsList" and value ~= nil then
							primary[k] = scalar("CT_BuffMod", k, value);
						end
					end
					primary.position = position(p.position, "buff");
					if next(primary) then clean.primaryOptionsList = { [1] = primary }; end
				end
				if next(clean) then out[id] = clean; end
			end
		end
		if next(out) then return out; end
	end
	function lib:copyShareableProfile(source, addon)
		local out = {};
		if type(source) ~= "table" or not fields[addon] then return out; end
		-- Visit only declared keys, and validate only values that are present.
		-- False is a saved setting, not an absent one.
		for k in pairs(fields[addon]) do
			local value = source[k];
			if value ~= nil then
				if addon == "CT_BuffMod" and k == "windowOptionsList" then
					out[k] = buffWindows(value);
				else
					out[k] = scalar(addon, k, value);
				end
			end
		end
		return out;
	end
	-- Overlay only approved settings. Replace color/position tuples atomically,
	-- never overwrite the recipient's private records or custom condition text.
	function lib:mergeShareableProfile(source, destination, addon)
		local incoming = self:copyShareableProfile(source, addon);
		if not next(incoming) then return; end
		local result = self:copyTable(destination);
		for k, v in pairs(incoming) do
			if addon == "CT_BuffMod" and k == "windowOptionsList" then
				if type(result[k]) ~= "table" then result[k] = {}; end
				for id, window in pairs(v) do
					local target = result[k][id];
					if type(target) ~= "table" then target = {}; result[k][id] = target; end
					if window.unitId then target.unitId = window.unitId; end
					if window.primaryOptionsList then
						if type(target.primaryOptionsList) ~= "table" then target.primaryOptionsList = {}; end
						if type(target.primaryOptionsList[1]) ~= "table" then target.primaryOptionsList[1] = {}; end
						for option, value in pairs(window.primaryOptionsList[1]) do target.primaryOptionsList[1][option] = value; end
					end
				end
			else result[k] = v; end
		end
		return result;
	end
end

-----------------------------------------------
-- Frame Creation

	local numberSeparator = "#";
	local colonSeparator = ":";
	local commaSeparator = ",";
	local pipeSeparator = "|";

	local numberMatch = "^(.-)"..numberSeparator.."(.*)$";
	local colonMatch = "^(.-)"..colonSeparator.."(.*)$";
	local pipeMatch = "^(.-)"..pipeSeparator.."(.*)$";

	local function splitNext(re, body)
	    if (body) then
		local pre, post = match(body, re);
		if (pre) then return post, pre; end
		return false, body;
	    end
	end
	local function iterator(str, match) return splitNext, match, str; end

local function splitString(str, match)
	if ( str and match ) then return match:split(str); end
	return str;
end

frameCache = { };

local points = {
	tl = "TOPLEFT", tr = "TOPRIGHT", bl = "BOTTOMLEFT", br = "BOTTOMRIGHT",
	l = "LEFT", r = "RIGHT", t = "TOP", b = "BOTTOM", mid = "CENTER", all = "all"
};

local objectHandlers = { };

objectHandlers.frame = function(self, parent, name, virtual, option)
	return CreateFrame("Frame", name, parent, virtual)
end

do
	local function collapse(self)
		if (#self.movedSiblings == 0) then
			local top, bottom, parent = self:GetTop(), self:GetBottom(), self:GetParent()
			local height = max(self.button and top-bottom-20 or top-bottom, 0)
			if (self.button) then
				self.button:SetNormalAtlas("UI-QuestTrackerButton-Expand-Section")
				self.button:SetPushedAtlas("UI-QuestTrackerButton-Expand-Section-Pressed")
				self.button.text:Show()
			end
			while (parent) do
				for i=1, parent:GetNumChildren() do
					local sibling = select(i, parent:GetChildren())
					if (sibling:GetTop() < top and sibling ~= self) then
						sibling:AdjustPointsOffset(0, height)
						tinsert(self.movedSiblings, sibling)
					end
				end
				for i=1, parent:GetNumRegions() do
					local sibling = select(i, parent:GetRegions())
					if (sibling:GetTop() < top) then
						sibling:AdjustPointsOffset(0, height)
						tinsert(self.movedSiblings, sibling)
					end
				end
				if (parent.collapsiblePassthrough) then
					local point, relativeTo, relativePoint, ofsx, ofsy = parent:GetPoint(2)
					parent:SetPoint(point, relativeTo, relativePoint, ofsx, ofsy + height)
					tinsert(self.shrunkParents, parent)
					parent = parent:GetParent()
				elseif (parent.collapsibleChildrenMayShrink) then
					local point, relativeTo, relativePoint, ofsx, ofsy = parent:GetPoint(2)
					parent:SetPoint(point, relativeTo, relativePoint, ofsx, ofsy + height)
					tinsert(self.shrunkParents, parent)					
					parent = nil
				else
					parent = nil
				end
			end
			self:Hide()
		end
	end

	local function expand(self)
		if (#self.movedSiblings > 0) then
			self:Show()
			local top, bottom = self:GetTop(), self:GetBottom()
			local height = max(self.button and top-bottom-20 or top-bottom, 0)
			if (self.button) then
				self.button:SetNormalAtlas("UI-QuestTrackerButton-Collapse-Section")
				self.button:SetPushedAtlas("UI-QuestTrackerButton-Collapse-Section-Pressed")
				self.button.text:Hide()
			end
			for __, sibling in ipairs(self.movedSiblings) do
				sibling:AdjustPointsOffset(0, -height)
			end
			wipe(self.movedSiblings)
			for __, parent in ipairs(self.shrunkParents) do
				local point, relativeTo, relativePoint, ofsx, ofsy = parent:GetPoint(2)	
				parent:SetPoint(point, relativeTo, relativePoint, ofsx, ofsy - height)
			end
			wipe(self.shrunkParents)
		end
	end
		
	local function toggle(self)
		if (self.frame:IsShown()) then self.frame:Collapse() else self.frame:Expand() end
	end
	
	local function autoCollapse(frame, value)
		if (frame.invertAutoCollapse ~= not not value) then frame:Expand() else frame:Collapse() end
	end

	objectHandlers.collapsible = function(self, parent, name, virtual, option, header)
		local frame = CreateFrame("Frame", name, parent, virtual)
		frame.movedSiblings = {}
		frame.shrunkParents = {}
		frame.Collapse = collapse
		frame.Expand = expand
		if (header) then
			local title, align = header:match("(.*):([lr])")
			title = title or header
			local button = CreateFrame("Button", name and name .. "Minimize", parent)
			button:SetPoint(align ~= "r" and "TOPLEFT" or "TOPRIGHT", frame)
			button:SetSize(15,15)
			button:SetNormalAtlas("UI-QuestTrackerButton-Collapse-Section")
			button:SetPushedAtlas("UI-QuestTrackerButton-Collapse-Section-Pressed")
			button:SetHighlightAtlas("UI-QuestTrackerButton-Highlight")
			button:SetScript("OnClick", toggle)
			frame.button = button
			button.frame = frame
			button.text = button:CreateFontString(nil, "ARTWORK", "GameFontNormal")
			button.text:SetText(title)
			button.text:SetPoint(align ~= "r" and "LEFT" or "RIGHT", button, align ~= "r" and "RIGHT" or "LEFT", 2, 0)
			button.text:Hide()
		end
		
		if (option) then
			if (option:sub(1,1) == "~") then
				frame.invertAutoCollapse = true
				option = option:sub(2)
			else
				frame.invertAutoCollapse = false
			end
			self:registerSetOptionCallback(option, function(value) autoCollapse(frame, value) end)
			C_Timer.After(0, function() autoCollapse(frame, self:getDisplayValue(option)) end)
		end
		return frame
	end
end

objectHandlers.button = function(self, parent, name, virtual, option, text)
	local button = CreateFrame("Button", name, parent, virtual);
	if ( text ) then
		local str = self:getText(text)
		button:SetText(type(str) == "string" and str or text)
	end
	return button;
end

local function checkbuttonOnClick(self)
	local checked = self:GetChecked() or false;
	local option = self.option;
	if ( option ) then self.object:setOption(option, checked); end
	if ( checked ) then PlaySound(856); else PlaySound(857); end
end

objectHandlers.checkbutton = function(self, parent, name, virtual, option, text, data)
	local checkbutton = CreateFrame("CheckButton", name, parent, virtual or "InterfaceOptionsBaseCheckButtonTemplate");
	local r, g, b, justify, maxwidth;
	local a, b, c, d, e = splitString(data, colonSeparator);
	if ( tonumber(a) and tonumber(b) and tonumber(c) ) then
		r, g, b = tonumber(a), tonumber(b), tonumber(c);
		justify, maxwidth = d, tonumber(e);
	else
		justify, maxwidth = a, tonumber(b);
	end

	local textObj = checkbutton:CreateFontString(nil, "ARTWORK", "ChatFontNormal");
	textObj:SetPoint("LEFT", checkbutton, "RIGHT", 4, 0);
	checkbutton.text = textObj;
	
	if ( r and g and b ) then textObj:SetTextColor(tonumber(r) or 1, tonumber(g) or 1, tonumber(b) or 1); end
	
	if ( justify ) then
		local h = match(justify, "[lLrRcC]");
		local v = match(justify, "[tTbBmM]");
		if ( h == "l" ) then textObj:SetJustifyH("LEFT") elseif ( h == "r" ) then textObj:SetJustifyH("RIGHT") elseif ( h == "c" ) then textObj:SetJustifyH("CENTER") end
		if ( v == "t" ) then textObj:SetJustifyV("TOP") elseif ( v == "b" ) then textObj:SetJustifyV("BOTTOM") elseif ( v == "m") then textObj:SetJustifyV("MIDDLE") end
	end

	if (maxwidth and maxwidth > 1) then
		lib:blockOverflowText(textObj, maxwidth);
		textObj:SetWidth(maxwidth);
	end

	if ( text ) then textObj:SetText(text) end
	if ( not virtual or not checkbutton:GetScript("OnClick") ) then checkbutton:SetScript("OnClick", checkbuttonOnClick); end
	checkbutton:SetChecked(self:getDisplayValue(option) or false);

	return checkbutton;
end

local dialogBackdrop = {
	bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
	edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
	tile = true, tileSize = 32, edgeSize = 32,
	insets = { left = 11, right = 12, top = 12, bottom = 11 }
};
local tooltipBackdrop = {
	bgFile="Interface\\Tooltips\\UI-Tooltip-Background",
	edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
	tile = true, tileSize = 16, edgeSize = 16,
	insets = { left = 4, right = 4, top = 4, bottom = 4 }
};
objectHandlers.backdrop = function(self, parent, name, virtual, option, backdropType, bgColor, borderColor)
	Mixin(parent, BackdropTemplateMixin or { });
	if ( backdropType == "dialog" ) then parent:SetBackdrop(dialogBackdrop) elseif ( backdropType == "tooltip" ) then parent:SetBackdrop(tooltipBackdrop) end
	local r, g, b, a;
	if ( bgColor ) then r, g, b, a = splitString(bgColor, colonSeparator) end
	parent:SetBackdropColor(tonumber(r) or 0, tonumber(g) or 0, tonumber(b) or 0, tonumber(a) or 0.25);
	if ( borderColor ) then
		r, g, b, a = splitString(borderColor, colonSeparator);
		parent:SetBackdropBorderColor(tonumber(r) or 1, tonumber(g) or 1, tonumber(b) or 1, tonumber(a) or 1);
	end
end

objectHandlers.font = function(self, parent, name, virtual, option, text, data, layer)
	local r, g, b, justify, maxwidth;
	local a, b, c, d, e = splitString(data, colonSeparator);
	if ( tonumber(a) and tonumber(b) and tonumber(c) ) then
		r, g, b = tonumber(a), tonumber(b), tonumber(c);
		justify, maxwidth = d, tonumber(e);
	else
		justify, maxwidth = a, tonumber(b);
	end

	local fontString = parent:CreateFontString(name, layer or "ARTWORK", virtual or "GameFontNormal");
	if ( justify ) then
		local h = match(justify, "[lLrRcC]");
		local v = match(justify, "[tTbBmM]");
		if ( h == "l" ) then fontString:SetJustifyH("LEFT") elseif ( h == "r" ) then fontString:SetJustifyH("RIGHT") elseif ( h == "c" ) then fontString:SetJustifyH("CENTER") end
		if ( v == "t" ) then fontString:SetJustifyV("TOP") elseif ( v == "b" ) then fontString:SetJustifyV("BOTTOM") elseif ( v == "m") then fontString:SetJustifyV("MIDDLE") end
	end
	if (maxwidth and maxwidth > 0) then lib:blockOverflowText(fontString, maxwidth); end
	if ( r and g and b ) then fontString:SetTextColor(tonumber(r) or 1, tonumber(g) or 1, tonumber(b) or 1); end
	fontString:SetText(self:getText(text) or text)
	return fontString;
end

objectHandlers.texture = function(self, parent, name, virtual, option, texture, layer)
	local r, g, b, a = splitString(texture, colonSeparator);
	local tex = parent:CreateTexture(name, layer or "ARTWORK", virtual);
	if ( r and g and b ) then tex:SetColorTexture(tonumber(r) or 1, tonumber(g) or 1, tonumber(b) or 1, tonumber(a) or 1) else tex:SetTexture(texture) end
	return tex;
end

objectHandlers.editbox = function(self, parent, name, virtual, option, font, bdtype, multiline, multilinewidth, multilineheight)
	local frame;
	local backdrop;
	if (multiline) then
		frame = lib:createMultiLineEditBox(name,multilinewidth,multilineheight,parent,bdtype, font);
		if (option) then frame.editBox:SetText(self:getDisplayValue(option) or ""); end
	else
		if (tonumber(bdtype) == 1) then
			backdrop = {
				bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
				tile = true, tileSize = 16, edgeSize = 16, insets = { left = 5, right = 5, top = 5, bottom = 5 },
			};
		elseif (tonumber(bdtype) == 2) then
			backdrop = {
				bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
				tile = true, tileSize = 32, edgeSize = 32, insets = { left = 5, right = 5, top = 5, bottom = 5 },
			};
		end
		if (backdrop) then
			frame = CreateFrame("EditBox", name, parent, virtual, BackdropTemplateMixin and "BackdropTemplate");
			frame:SetBackdrop(backdrop);
			frame:SetBackdropBorderColor(0.4, 0.4, 0.4);
			frame:SetBackdropColor(0, 0, 0);
		else
			frame = CreateFrame("EditBox", name, parent, virtual);
		end
		if (font) then frame:SetFontObject(font) end
		if (option) then frame:SetText(self:getDisplayValue(option) or ""); end
	end
	return frame;
end

local optionFrameOnMouseUp = function(self) self:GetParent():StopMovingOrSizing(); end
local optionFrameOnEnter = function(self) lib:displayPredefinedTooltip(self, "DRAG"); end
local optionFrameOnMouseDown = function(self, button)
	if ( button == "LeftButton" ) then self:GetParent():StartMoving() elseif ( button == "RightButton" ) then local parent = self:GetParent(); parent:ClearAllPoints(); parent:SetPoint("CENTER", "UIParent", "CENTER") end
end

objectHandlers.optionframe = function(self, parent, name, virtual, option, headerName)
	local frame = CreateFrame("Frame", name, parent, virtual);
	frame:SetBackdrop(dialogBackdrop);
	frame:SetMovable(true);
	frame:SetToplevel(true);
	frame:SetFrameStrata("DIALOG");

	local dragFrame = CreateFrame("Button", nil, frame);
	dragFrame:SetWidth(150); dragFrame:SetHeight(32);
	dragFrame:SetPoint("TOP", -12, 12);
	dragFrame:SetScript("OnMouseDown", optionFrameOnMouseDown);
	dragFrame:SetScript("OnMouseUp", optionFrameOnMouseUp);
	dragFrame:SetScript("OnEnter", optionFrameOnEnter);
	dragFrame:SetScript("OnLeave", optionFrameOnLeave);

	local headerTexture = frame:CreateTexture(nil, "ARTWORK");
	headerTexture:SetTexture("Interface\\DialogFrame\\UI-DialogBox-Header");
	headerTexture:SetWidth(256); headerTexture:SetHeight(64);
	headerTexture:SetPoint("TOP", 0, 12);

	local headerText = frame:CreateFontString(nil, "ARTWORK", "GameFontNormal");
	headerText:SetText(headerName);
	headerText:SetPoint("TOP", headerTexture, 0, -14);

	return frame;
end

local function dropdownSetWidth(self, width)
	self.SetWidth = self.oldSetWidth;
	UIDropDownMenu_SetWidth(self, width);
	self.SetWidth = dropdownSetWidth;
end

local function dropdownClick(self, arg1, arg2, checked)
	local dropdown = UIDROPDOWNMENU_OPEN_MENU or UIDROPDOWNMENU_INIT_MENU;
	if ( dropdown ) then
		local value;
		local option;
		if (arg1) then value = not checked; option = arg1; else value = self.value; option = dropdown.option; UIDropDownMenu_SetSelectedValue(dropdown, value); end
		if ( option ) then dropdown.object:setOption(option, value); end
	end
end

-- FALLBACK PATCH FOR MODERN WOW DROPDOWNS
objectHandlers.dropdown = function(self, parent, name, virtual, option, ...)
	local frame = CreateFrame("Frame", name, parent, virtual or "UIDropDownMenuTemplate");
	if frame.Left then
		frame.oldSetWidth = frame.SetWidth; frame.SetWidth = dropdownSetWidth; frame.ctDropdownClick = dropdownClick;
		local left, right, mid, btn = frame.Left, frame.Middle, frame.Right, frame.Button;
		btn:SetPoint("TOPRIGHT", right, "TOPRIGHT", 12, -12);
		left:SetHeight(50); right:SetHeight(50); mid:SetHeight(50);
	end
	local entries = { ... };
	if UIDropDownMenu_Initialize then
		UIDropDownMenu_Initialize(frame, function()
			local dropdownEntry = {};
			for i = 1, #entries, 1 do
				dropdownEntry.text = entries[i]; dropdownEntry.value = i; dropdownEntry.checked = nil; dropdownEntry.func = dropdownClick;
				UIDropDownMenu_AddButton(dropdownEntry);
			end
		end);
		UIDropDownMenu_SetSelectedValue(frame, self:getDisplayValue(option) or 1);
		UIDropDownMenu_JustifyText(frame, "LEFT");
	end
	return frame;
end

objectHandlers.multidropdown = function(self, parent, name, virtual, option, ...)
	local frame = CreateFrame("Frame", name, parent, virtual or "UIDropDownMenuTemplate");
	if frame.Left then
		frame.oldSetWidth = frame.SetWidth; frame.SetWidth = dropdownSetWidth; frame.ctDropdownClick = dropdownClick;
	end
	local entries = { ... };
	if UIDropDownMenu_Initialize then
		UIDropDownMenu_Initialize(frame, function()
			local dropdownEntry = {};
			for i = 1, #entries, 2 do
				dropdownEntry.text = entries[i]; dropdownEntry.value = (i+1)/2; dropdownEntry.isNotRadio = true; dropdownEntry.checked = self:getDisplayValue(entries[i+1]); dropdownEntry.func = dropdownClick; dropdownEntry.arg1 = entries[i+1];
				UIDropDownMenu_AddButton(dropdownEntry);
			end
		end);
		UIDropDownMenu_JustifyText(frame, "LEFT");
	end
	return frame;
end

local function updateSliderText(slider, value)
	slider.title:SetText(gsub(slider.titleText, "<value>", floor( ( value or slider:GetValue() )*100+0.5)/100));
end

local function updateSliderValue(self, value)
	local valueStep = self:GetValueStep()
	value = floor(value / valueStep  + 0.5) * valueStep
	-- Compare the rounded step, not the raw mouse position. Keep explicit
	-- setOption calls and callbacks unchanged outside interactive controls.
	if self.ctLastSliderLabel ~= value then
		self.ctLastSliderLabel = value;
		updateSliderText(self, value);
	end
	local option = self.option;
	if option and self.object:getOption(option) ~= value then
		self.object:setOption(option, value, true, true);
	end
end

objectHandlers.slider = function(self, parent, name, virtual, option, text, values)
	local slider = CreateFrame("Slider", name, parent, virtual or "OptionsSliderTemplate");
	local title, low, high = slider.Text, slider.Low, slider.High;
	local titleText, lowText, highText = splitString(text, colonSeparator);
	local minValue, maxValue, step = splitString(values, colonSeparator);

	minValue, maxValue, step = tonumber(minValue), tonumber(maxValue), tonumber(step);
	slider.title, slider.titleText, slider.object, slider.option = title, titleText, self, option;
	low:SetText(lowText or minValue); high:SetText(highText or maxValue);
	slider:SetMinMaxValues(minValue, maxValue); slider:SetValueStep(step);
	slider:SetValue(self:getDisplayValue(option) or (maxValue-minValue)/2);
	slider:SetScript("OnValueChanged", updateSliderValue);
	updateSliderText(slider);
	return slider;
end

-- MODERNIZED COLOR PICKER FOR DRAGONFLIGHT/THE WAR WITHIN
local function colorSwatchCancel()
	local self = ColorPickerFrame.object;
	if not self then return end
	local r, g, b = self.r or 1, self.g or 1, self.b or 1;
	local a = self.opacity or 1;
	local object, option = self.object, self.option;
	if (type(option) == "function") then option = option(); end
	local colors = object:getDisplayValue(option);
	if colors and colors[1] == r and colors[2] == g and colors[3] == b and colors[4] == a then return end
	if (colors) then colors[1], colors[2], colors[3] = r, g, b; colors[4] = a; end
	object:setOption(option, colors, true, true);
	if self.normalTexture then self.normalTexture:SetVertexColor(r, g, b); end
end

local function colorSwatchColor(customR, customG, customB)
	local self = ColorPickerFrame.object;
	if not self then return end
	local r, g, b = ColorPickerFrame:GetColorRGB();
	if customR then r, g, b = customR, customG, customB end
	local object, option = self.object, self.option;
	if (type(option) == "function") then option = option(); end
	local colors = object:getDisplayValue(option);
	if colors and colors[1] == r and colors[2] == g and colors[3] == b then return end
	if (colors) then colors[1], colors[2], colors[3] = r, g, b; else colors = {r, g, b, 1} end
	object:setOption(option, colors, true, true);
	if self.normalTexture then self.normalTexture:SetVertexColor(r, g, b); end
end

local function colorSwatchOpacity(customA)
	local self = ColorPickerFrame.object;
	if not self then return end
	-- OpacitySliderFrame was removed in modern WoW. Prefer the passed alpha; otherwise read it from
	-- ColorPickerFrame directly (modern), falling back to OpacitySliderFrame only where it still exists
	-- (Classic), else fully opaque.
	local a = customA;
	if (a == nil) then
		if (ColorPickerFrame.GetColorAlpha) then
			a = ColorPickerFrame:GetColorAlpha();
		elseif (OpacitySliderFrame) then
			a = OpacitySliderFrame:GetValue();
		else
			a = 1;
		end
	end
	local object, option = self.object, self.option;
	if (type(option) == "function") then option = option(); end
	local colors = object:getDisplayValue(option) or {self.r, self.g, self.b};
	if colors[4] == a then return end
	colors[4] = a;
	object:setOption(option, colors, true, true);
end

local function colorSwatchShow(self)
	local r, g, b, a;
	local object, option = self.object, self.option;
	if (type(option) == "function") then option = option(); end
	local color = object:getDisplayValue(option);
	if ( color ) then r, g, b, a = unpack(color); elseif (self:GetNormalTexture()) then r, g, b, a = self:GetNormalTexture():GetVertexColor(); else r, g, b, a = 1, 1, 1, 1; end

	self.r, self.g, self.b, self.opacity = r, g, b, a or 1;
	ColorPickerFrame.object = self;
	
	-- NEW UPDATED API FOR COLOR PICKER
	if ColorPickerFrame.SetupColorPickerAndShow then
		ColorPickerFrame:SetupColorPickerAndShow({
			-- Modern ColorPickerFrame semantics: info.opacity and GetColorAlpha() are the ALPHA directly
			-- (1 = opaque), NOT the inverted value the old (now-removed) OpacitySliderFrame used.
			r = r, g = g, b = b, hasOpacity = self.hasAlpha, opacity = (a or 1),
			swatchFunc = function() local r,g,b = ColorPickerFrame:GetColorRGB(); colorSwatchColor(r,g,b) end,
			cancelFunc = colorSwatchCancel,
			opacityFunc = function() colorSwatchOpacity(ColorPickerFrame:GetColorAlpha()) end
		});
	else
		self.opacityFunc = colorSwatchOpacity; self.swatchFunc = colorSwatchColor; self.cancelFunc = colorSwatchCancel; self.hasOpacity = self.hasAlpha;
		UIDropDownMenuButton_OpenColorPicker(self);
	end
	ColorPickerFrame:SetFrameStrata("TOOLTIP"); ColorPickerFrame:Raise();
end

local function colorSwatchOnClick(self) CloseMenus(); colorSwatchShow(self); end
local function colorSwatchOnEnter(self) self.bg:SetVertexColor(1, 0.82, 0); end
local function colorSwatchOnLeave(self) self.bg:SetVertexColor(1, 1, 1); end

objectHandlers.colorswatch = function(self, parent, name, virtual, option, alpha)
	local swatch = CreateFrame("Button", name, parent, virtual);
	local bg = swatch:CreateTexture(nil, "BACKGROUND");
	local normalTexture = swatch:CreateTexture(nil, "ARTWORK");
	normalTexture:SetTexture("Interface\\ChatFrame\\ChatFrameColorSwatch"); normalTexture:SetAllPoints(swatch); swatch:SetNormalTexture(normalTexture);
	bg:SetColorTexture(1, 1, 1); bg:SetPoint("TOPLEFT", swatch, 1, -1); bg:SetPoint("BOTTOMRIGHT", swatch, 0, 1);
	local color = self:getDisplayValue(option);
	-- Check the contents, not just the table: a saved value in some other shape
	-- (an older module's {r=,g=,b=}, say) would otherwise pass nil to
	-- SetVertexColor and abort the whole options panel build.
	if ( color and type(color[1]) == "number" ) then normalTexture:SetVertexColor(color[1], color[2] or 0, color[3] or 0); end
	swatch.bg, swatch.normalTexture = bg, normalTexture; swatch.object, swatch.option, swatch.hasAlpha = self, option, alpha;
	swatch:SetScript("OnLeave", colorSwatchOnLeave); swatch:SetScript("OnEnter", colorSwatchOnEnter); swatch:SetScript("OnClick", colorSwatchOnClick);
	return swatch;
end

local function setAnchor(frame, str)
	local rel, pt, xoff, yoff, relpt = "";
	local tmpVal, found;
	for key, value in iterator(str, colonMatch) do
		if ( not yoff ) then tmpVal = tonumber(value); if ( tmpVal ) then if ( xoff ) then yoff = tmpVal else xoff = tmpVal end; found = true; end end
		if ( not found and not relpt ) then tmpVal = points[value]; if ( tmpVal ) then if ( not pt ) then pt = tmpVal else relpt = tmpVal end; found = true; end end
		if ( not found ) then rel = value; end
		found = nil;
	end
	if ( not relpt ) then relpt = pt; end
	local parent = frame:GetParent();
	if ( pt == "all" ) then frame:SetAllPoints( ( parent and parent[rel] ) or _G[rel] or parent) else frame:SetPoint(pt, ( parent and parent[rel] ) or _G[rel] or parent, relpt, xoff, yoff); end
end

local function setAttributes(self, parent, frame, identifier, option, global, strata, width, height, movable, clamped, hidden, anch1, anch2, anch3, anch4)
	frame.object = self; frame.parent = parent;
	if ( identifier ) then if ( parent ) then parent[identifier] = frame; end; if ( tonumber(identifier) ) then local setID = frame.SetID; if ( setID ) then setID(frame, identifier); end end end
	frame.option = option; frame.global = global;
	if ( strata ) then frame:SetFrameStrata(strata); end
	if ( width ) then frame:SetWidth(width); frame:SetHeight(height); end
	if ( movable ) then frame:SetMovable(true); if frame.SetIsUnrestricted then frame:SetIsUnrestricted(true) end end
	if ( clamped ) then frame:SetClampedToScreen(true); end
	if ( hidden ) then frame:Hide(); end
	if ( anch1 ) then frame:ClearAllPoints(); setAnchor(frame, anch1); if ( anch2 ) then setAnchor(frame, anch2); if ( anch3 ) then setAnchor(frame, anch3); if ( anch4 ) then setAnchor(frame, anch4); end end end end
end

local getConversionTable;
local function convertValue(str)
	if ( not str ) then return elseif ( str == "true" ) then return true elseif ( str == "false" ) then return false elseif ( strlen(str) > 0 ) then local tmp = tonumber(str); if ( not tmp ) then return getConversionTable(splitString(str, commaSeparator)); end; return tmp; else return ""; end
end

getConversionTable = function(...)
	local num = select('#', ...);
	if ( num > 1 ) then local tbl = { }; for i = 1, num, 1 do tinsert(tbl, convertValue(select(i, ...))); end; return tbl; end
	return ...;
end

local specialAttributes = { };
local function generalObjectHandler(self, specializedHandler, str, parent, initialValue, overrideName)
	if ( frameCache[str] ) then return frameCache[str](); end
	lib:clearTable(specialAttributes);
	local identifier, name, explicitParent, option, defaultValue, strata, width, height, movable, clamped, hidden, cache, virtual, localInherit;
	local anch1, anch2, anch3, anch4, specFound; local found;
	for key, value in iterator(str, numberMatch) do
		if ( value == "movable" ) then movable = true elseif ( value == "clamped" ) then clamped = true elseif ( value == "hidden" ) then hidden = true elseif ( value == "cache" ) then cache = true else
			if ( not found and not identifier ) then local i, id = splitString(value, colonSeparator); if ( i == "i" and id ) then identifier = id; found = true; end end
			if ( not found and not option ) then local o, opt, def, glb = splitString(value, colonSeparator); if ( o == "o" and opt ) then option = opt; if ( def ) then defaultValue = convertValue(def); end; found = true; end end
			if ( not found and not strata ) then local st, strta = splitString(value, colonSeparator); if ( st == "st" and strta ) then strata = strta; found = true; end end
			if ( not found and not virtual ) then local v, inherit = splitString(value, colonSeparator); if ( v == "v" and inherit ) then virtual = inherit; found = true; end end
			if ( not found and not localInherit ) then local li, inherit = splitString(value, colonSeparator); if ( li == "li" and inherit ) then localInherit = inherit; found = true; end end
			if ( not found and not name ) then local n, frameName = splitString(value, colonSeparator); if ( n == "n" and frameName ) then name = frameName; found = true; end end
			if ( not found and not explicitParent ) then local p, parentName = splitString(value, colonSeparator); if ( p == "p" and parentName ) then if ( parentName == "nil" ) then explicitParent = "nil" else explicitParent = _G[parentName] end; found = true; end end
			if ( not found and not width ) then local s, w, h = splitString(value, colonSeparator); w, h = tonumber(w), tonumber(h); if ( s == "s" and w and h ) then width, height = w, h; found = true; end end
			if ( not found and not anch4 and not specFound ) then local a = splitString(value, colonSeparator) or value; if ( points[a] ) then if ( not anch1 ) then anch1 = value elseif ( not anch2 ) then anch2 = value elseif ( not anch3 ) then anch3 = value elseif ( not anch4 ) then anch4 = value end; found = true; end end
			if ( not found ) then tinsert(specialAttributes, value); specFound = true; end
		end
		found = nil;
	end
	if ( explicitParent == "nil" ) then parent = nil else parent = explicitParent or parent or UIParent; end
	if (overrideName or name) then name = overrideName or name; end
	anch1 = anch1 or "mid";
	if ( option and defaultValue ) then defaultDisplayValues[self][option] = defaultValue; end
	local frame = specializedHandler(self, parent, name, virtual, option, unpack(specialAttributes));
	if ( localInherit ) then lib:getFrame(initialValue[localInherit], frame); end
	if ( not frame ) then return; elseif ( cache ) then
		local cacheAttributes = {}; for k, v in ipairs(specialAttributes) do tinsert(cacheAttributes, v); end
		local cacheFunc = function()
			local frame = specializedHandler(self, parent, name, virtual, option, unpack(cacheAttributes));
			if ( localInherit ) then lib:getFrame(initialValue[localInherit], frame); end
			setAttributes(self, parent, frame, identifier, option, global, strata, width, height, movable, clamped, hidden, anch1, anch2, anch3, anch4);
			return frame;
		end
		frameCache[str] = cacheFunc;
	end
	setAttributes(self, parent, frame, identifier, option, global, strata, width, height, movable, clamped, hidden, anch1, anch2, anch3, anch4);
	return frame;
end

local function parseStringAttributes(self, str, parent, initialValue, overrideName)
	local objectType, remStr = strmatch(str, numberMatch);
	local handler = objectHandlers[objectType or str];
	if ( handler ) then return generalObjectHandler(self, handler, remStr, parent, initialValue, overrideName); end
end

local function getFrame(self, value, origParent, initialValue, overrideName)
	local parent = origParent; local valueType = type(value);
	if ( valueType == "function" ) then
		local key, val = value(); parent = parseStringAttributes(self, key, parent, val, overrideName);
		if ( parent ) then getFrame(self, val, parent, val); end; return parent;
	elseif ( valueType == "table" ) then
		local lower;
		for key, value in pairs(value) do
			lower = strlower(key);
			if ( lower == "postclick" or lower == "preclick" or match(key, "^on") ) then
				if ( parent ) then parent:SetScript(key, value); if ( lower == "onload" ) then parent.execOnLoad = true; end end
			elseif (lower == "ctonoptionset" ) then
				if ( parent and parent.option and type(value) == "function") then self:registerOptionCallback(parent.option, value) end
			else
				local parent = parent; if ( tonumber(key) == nil ) then parent = parseStringAttributes(self, key, parent, initialValue, overrideName); end
				getFrame(self, value, parent, initialValue);
			end
		end
	elseif ( valueType == "string" ) then
		local found;
		for key, val in iterator(value, pipeMatch) do found = true; parseStringAttributes(self, val, parent, initialValue, overrideName); end
		if ( not found ) then parseStringAttributes(self, value, parent, initialValue, overrideName); end; return parent;
	end
	if ( parent ) then
		local getScript = parent.GetScript;
		if ( getScript ) then
			local onLoad = getScript(parent, "OnLoad"); if ( parent.execOnLoad and type(onLoad) == "function" ) then onLoad(parent); end
			if ( parent:IsVisible() ) then local onShow = getScript(parent, "OnShow"); if ( type(onShow) == "function" ) then onShow(parent); end end
		end
		parent.execOnLoad = nil;
	end
	return parent;
end

function lib:getFrame(value, parent, name) return getFrame(self, value, parent, value, name); end

function lib:framesInit()
	local framesList = {}; local frame = {}; frame.offset = 0; frame.size = 0; frame.details = ""; frame.yoffset = 0; frame.top = 0; frame.data = {};
	tinsert(framesList, frame); return framesList;
end

function lib:framesGetData(framesList)
	if (#framesList > 1) then print(self.name .. ": framesEndFrame missing."); end
	local frame = framesList[#framesList]; return frame.data;
end

function lib:framesAddFrame(framesList, offset, size, details, data) self:framesBeginFrame(framesList, offset, size, details, data); self:framesEndFrame(framesList); end

function lib:framesAddObject(framesList, offset, size, details)
	local frame = framesList[#framesList]; local yoffset = frame.yoffset + offset;
	details = gsub(details, "%%y", yoffset); details = gsub(details, "%%b", yoffset - size); details = gsub(details, "%%s", size);
	tinsert(frame.data, details); frame.yoffset = yoffset - size;
end

function lib:framesAddScript(framesList, name, func) local frame = framesList[#framesList]; frame.data[name] = func; end

function lib:framesBeginFrame(framesList, offset, size, details, data)
	local yoffset; local prevFrame = framesList[#framesList];
	if (prevFrame) then yoffset = prevFrame.yoffset else yoffset = 0 end; yoffset = yoffset + offset;
	local frame = {}; frame.offset = offset; frame.size = size; frame.details = details; frame.yoffset = 0; frame.top = yoffset; frame.data = data or {};
	tinsert(framesList, frame);
end

function lib:framesEndFrame(framesList)
	if (#framesList <= 1) then print(self.name .. ": framesEndFrame found with no matching framesBeginFrame."); return; end
	local frame = tremove(framesList); local size = frame.size; local top = frame.top; local below;
	if (size == 0) then below = top + frame.yoffset; size = top - below; else below = top - size; end
	local details = frame.details; details = gsub(details, "%%y", top); details = gsub(details, "%%b", below); details = gsub(details, "%%s", size);
	local prevFrame = framesList[#framesList]; prevFrame.yoffset = below; prevFrame.data[details] = frame.data;
end

function lib:framesGetYOffset(framesList) local frame = framesList[#framesList]; return frame.yoffset; end

local frameTemplates = {}

function lib:framesAddFromTemplate(framesList, offset, size, details, template, ...)
	local children = self:framesInit()
	frameTemplates[template](self, children, ...)
	local child = children[#children]
	self:framesBeginFrame(framesList, offset, size ~= 0 and size or -child.yoffset, details, child.data)
	self:framesEndFrame(framesList)
end

function frameTemplates.ResetTemplate(self, framesList)
	self:framesAddObject(framesList, 0, 17, "font#tl:5%y#v:GameFontNormalLarge#" .. L["CT_Library/Frames/ResetOptionsTemplate/Heading"])
	self:framesBeginFrame(framesList, -5, 26, "checkbutton#tl:10:%y#i:resetAll#" .. L["CT_Library/Frames/ResetOptionsTemplate/ResetAllCheckbox"])
		self:framesAddScript(framesList, "onclick", function(btn) if (btn:GetChecked()) then btn.text:SetTextColor(1, 0.5, 0.5) else btn.text:SetTextColor(1, 1, 1) end end)
	self:framesEndFrame(framesList)
	self:framesBeginFrame(framesList, 0, 30, "button#t:0:%y#s:120:%s#v:UIPanelButtonTemplate#" .. L["CT_Library/Frames/ResetOptionsTemplate/Button"])
		self:framesAddScript(framesList, "onclick", function(btn) self:resetOptions(btn:GetParent().resetAll:GetChecked()) end)
		self:framesAddScript(framesList, "onenter", function(btn) self:displayTooltip(btn, {L["CT_Library/Frames/ResetOptionsTemplate/Heading"], L["CT_Library/Frames/ResetOptionsTemplate/Line1"]}, "CT_ABOVEBELOW", 0, 0, CTCONTROLPANEL) end)
	self:framesEndFrame(framesList)
	self:framesAddObject(framesList, 0, 3*13, "font#t:0:%y#s:0:%s#l#r#" .. L["CT_Library/Frames/ResetOptionsTemplate/Line1"] .. "#0.9:0.9:0.9")
end

--------------------------------------------
-- AddOn Conflict Resolution

local addOnConflictResolutions = {}
local addOnConflictRequests = {}

function lib:registerConflictResolution(conflict, version, func)
	addOnConflictResolutions[conflict] = addOnConflictResolutions[conflict] or {}; addOnConflictResolutions[conflict][version] = addOnConflictResolutions[conflict][version] or {};
	tinsert(addOnConflictResolutions[conflict][version], func);
	if (addOnConflictRequests[conflict] and addOnConflictRequests[conflict][version]) then func(unpack(addOnConflictRequests[conflict][version])); end
end

function libPublic:requestAddOnConflictResolution(conflict, version, ...)
	assert(type(conflict) == "string", "An AddOn asked CTMod to resolve a conflict, but did not provide a string as the name of the conflict")
	assert(version, "An AddOn asked CTMod to resolve a conflict, but did not provide a version number to ensure future-proofing of this AddOn conflict resolution")
	if (addOnConflictResolutions[conflict] and addOnConflictResolutions[conflict][version]) then for __, func in ipairs(addOnConflictResolutions[conflict][version]) do func(...); end end
	addOnConflictRequests[conflict] = addOnConflictRequests[conflict] or {}; addOnConflictRequests[conflict][version] = {...}
end

-----------------------------------------------
-- Control Panel

local controlPanelFrame; local selectedModule; local previousModule; local minWidth, minHeight, maxWidth, maxHeight = 300, 30, 680, 495; local resizeMaxWidth, resizeMaxHeight = 1100, 900;

local function applyControlPanelLayout(frame)
	if not frame then return end
	local width, height = frame:GetWidth() or maxWidth, frame:GetHeight() or maxHeight;
	local listing, options = frame.listing, frame.options;
	if listing and frame.ctLayoutListing ~= listing then
		listing:ClearAllPoints(); listing:SetPoint("TOPLEFT", frame, "TOPLEFT", 15, -30); listing:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 15, 15); listing:SetWidth(300);
		frame.ctLayoutListing = listing;
	end
	if options then
		if frame.ctLayoutOptions ~= options then
			options:ClearAllPoints(); options:SetPoint("TOPLEFT", frame, "TOPLEFT", 320, -30); options:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -15, 15);
			frame.ctLayoutOptions = options;
		end
		local changed = frame.width ~= width or frame.height ~= height;
		local child = options.scrollchild;
		if child then
			local w, h = max(300, width - 360), max(450, height - 45, options.ctHelpContentHeight or 0);
			if child:GetWidth() ~= w then child:SetWidth(w); changed = true; end
			if child:GetHeight() ~= h then child:SetHeight(h); changed = true; end
		end
		local scroll = options.scroll;
		if scroll then
			if frame.ctLayoutScroll ~= scroll then
				scroll:ClearAllPoints(); scroll:SetPoint("TOPLEFT", options, 0, 4); scroll:SetPoint("BOTTOMRIGHT", options, -26, -10);
				frame.ctLayoutScroll = scroll; changed = true;
			end
			if changed then scroll:UpdateScrollChildRect(); end
		end
	end
	-- Keep the resize grip clear of the scrollbar.
	if frame.ctResizeGrip and frame.ctLayoutGrip ~= frame.ctResizeGrip then
		frame.ctResizeGrip:ClearAllPoints(); frame.ctResizeGrip:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -3, 3);
		frame.ctLayoutGrip = frame.ctResizeGrip;
	end
	frame.width, frame.height = width, height;
	-- Keep the grip clear of the options scrollbar. UIPanelScrollFrameTemplate
	-- puts its down button at the bottom of the bar, which lands roughly 23 to
	-- 41 points in from the panel's right edge; a grip anchored further in than
	-- that covers the button and swallows the click.
	if ( frame.ctResizeGrip ) then frame.ctResizeGrip:ClearAllPoints(); frame.ctResizeGrip:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -3, 3); end
	frame.width = width; frame.height = height;
end

local function installControlPanelResizer(frame)
	if ( not frame or frame.ctResizableInstalled ) then return end
	frame.ctResizableInstalled = true; frame:SetResizable(true);
	if frame.SetResizeBounds then frame:SetResizeBounds(maxWidth, maxHeight, resizeMaxWidth, resizeMaxHeight); elseif frame.SetMinResize and frame.SetMaxResize then frame:SetMinResize(maxWidth, maxHeight); frame:SetMaxResize(resizeMaxWidth, resizeMaxHeight); end
	local grip = CreateFrame("Button", nil, frame); grip:SetSize(16, 16); grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up"); grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight"); grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down");
	grip:SetScript("OnMouseDown", function() frame:StartSizing("BOTTOMRIGHT"); end); grip:SetScript("OnMouseUp", function() frame:StopMovingOrSizing(); applyControlPanelLayout(frame); end);
	-- Zero hit insets: negative values EXPAND the clickable area, and the old
	-- -8 on every side pushed it back over the scrollbar that the smaller grip
	-- and its corner anchor now avoid.
	grip:EnableMouse(true); grip:SetFrameStrata("DIALOG"); grip:SetFrameLevel(frame:GetFrameLevel() + 20); grip:SetHitRectInsets(0, 0, 0, 0);
	grip:SetScript("OnEnter", function(self) GameTooltip:SetOwner(self, "ANCHOR_LEFT"); GameTooltip:SetText("Resize", 1, 0.82, 0, 1, true); GameTooltip:AddLine("Drag to resize the CT control panel.", 1, 1, 1, true); GameTooltip:Show(); end);
	grip:SetScript("OnLeave", function() GameTooltip:Hide(); end); frame.ctResizeGrip = grip;
	frame:HookScript("OnSizeChanged", function(self) applyControlPanelLayout(self); end); applyControlPanelLayout(frame);
end

local function resizer(self, elapsed)
	if (self.height > minHeight and self.isMinimized) then local newHeight = max(self.height + (minHeight-maxHeight)/0.4*elapsed, minHeight); self:SetHeight(newHeight); self.height = newHeight;
	elseif (self.height < maxHeight and not self.isMinimized) then local newHeight = min(self.height + (maxHeight-minHeight)/0.4*elapsed, maxHeight); self:SetHeight(newHeight); self.height = newHeight;		
	elseif (self.options and self.options:IsShown() and self.width < maxWidth) then local newWidth = min(self.width + (maxWidth-minWidth)/0.4*elapsed, maxWidth); self:SetWidth(newWidth); self.width = newWidth;
	elseif (self.options and self.options:IsShown() and self.alpha < 1 and not self.isMinimized) then local newAlpha = min(self.alpha + 5 * elapsed, 1); self.options:SetAlpha(newAlpha); self.alpha = newAlpha;
	else self:SetScript("OnUpdate", nil); end
end

local function selectControlPanelModule(self)
	local parent = self.parent;
	local row = self:GetID() - 700;
	local newModule, module, visible = nil, nil, 0;
	for i, value in ipairs(modules) do
		if (value.frame) then
			visible = visible + 1;
			if (visible == row) then newModule, module = i, value; break; end
		end
	end
	if (not module or not module.frame) then return; end
	local optionsFrame, isExternal = module.frame, module.external;
	PlaySound(1115);
	if ( not isExternal ) then
		self.bullet:SetVertexColor(1, 0, 0); local obj; local num = 700;
		for key, value in ipairs(modules) do if ( value.frame ) then num = num + 1; obj = parent[tostring(num)]; if ( obj and obj ~= self ) then if ( value.external ) then obj.bullet:SetVertexColor(1, 0.41, 0) else obj.bullet:SetVertexColor(1, 0.82, 0) end end end end
	end
	local frameType = type(optionsFrame); local options = controlPanelFrame.options;
	if ( frameType == "function" ) then
		if ( not isExternal ) then optionsFrame = module:getFrame(optionsFrame, options.scrollchild); options.scroll:UpdateScrollChildRect(); module.frame = optionsFrame; if ( selectedModule ) then optionsFrame:Hide(); end else optionsFrame = module:getFrame(optionsFrame, UIParent); module.frame = optionsFrame; end
	elseif ( frameType == "string" ) then optionsFrame = _G[optionsFrame]; end
	if (not optionsFrame) then return; end
	parent = parent.parent; local title = module.displayName or module.name;
	if ( not selectedModule ) then
		if ( not isExternal ) then parent.width = 300; parent.alpha = 0; parent:SetScript("OnUpdate", resizer); local options = parent.options; options:SetAlpha(0); options:Show(); options.title:SetText(title); end
	elseif ( not isExternal ) then parent.options.title:SetText(title); local frame = parent.selectedModuleFrame; if ( frame ) then frame:Hide(); end end
	optionsFrame:Show();
	if ( not isExternal ) then
		parent.selectedModuleFrame = optionsFrame; selectedModule = newModule;
		-- Help can extend below the default scroll child. Keep its full height
		-- reachable, then restore the normal height for every other module.
		options.ctHelpContentHeight = module.helpContentHeight;
		if (options.scrollchild) then
			options.scrollchild:SetHeight(max(450, (parent.height or maxHeight) - 45, options.ctHelpContentHeight or 0));
		end
		options.scroll:UpdateScrollChildRect();
		if (previousModule ~= selectedModule) then local scrollbar = _G[options.scroll:GetName().."ScrollBar"]; scrollbar:SetValue(0); previousModule = selectedModule; end
	else optionsFrame:Raise(); controlPanelFrame:Hide(); end
end

local function controlPanelSkeleton()
	local modListButtonTemplate = {
		"font#i:text#v:ChatFontNormal#l:16:0", "font#i:version#l:r:-57:0##0.65:0.65:0.65", "texture#i:bullet#l:2:-1#s:7:7#1:1:1",
		["onload"] = function(self) self.bullet:SetVertexColor(1, 0.82, 0); self:SetFontString(self.text); end,
		["onenter"] = function(self) local hover = self.parent.hover; hover:ClearAllPoints(); hover:SetPoint("RIGHT", self); hover:Show(); end,
		["onleave"] = function(self) self.parent.hover:Hide(); end, ["onclick"] = selectControlPanelModule,
	};
	return "frame#st:DIALOG#n:CTCONTROLPANEL#clamped#movable#t:mid:0:400#s:300:495", {
		"backdrop#tooltip#0:0:0:0.80",
		["onshow"] = function(self)
			local module, obj; selectedModule = nil; self:SetWidth(300); self.options:Hide(); self.selectedModuleFrame = nil; local listing = self.listing; local num = 700; local version;
			for i = 1, #modules, 1 do
				module = modules[i];
				if ( module.frame ) then
					num = num + 1; version = module.version; obj = listing[tostring(num)]; obj:SetID(num); obj:Show(); obj:SetText(module.displayName or module.name);
					if ( version and version ~= "" ) then obj.version:SetText("|c007F7F7Fv|r"..module.version); end
					if ( module.external ) then obj.bullet:SetVertexColor(1, 0.41, 0) else obj.bullet:SetVertexColor(1, 0.82, 0) end
					if ( num == 715 ) then break end
				end
			end
			for i = num + 1, 715, 1 do listing[tostring(i)]:Hide(); end; PlaySound(1115); eventHandler(lib, "CONTROL_PANEL_VISIBILITY", true);
		end,
		["onhide"] = function(self) PlaySound(1115); local selectedModuleFrame = self.selectedModuleFrame; if ( selectedModuleFrame ) then selectedModuleFrame:Hide(); end; eventHandler(lib, "CONTROL_PANEL_VISIBILITY"); end,
		["button#tl:4:-5#br:tr:-4:-25"] = {
			"font#tl#br:bl:296:0#CTMod Midnight Port", "texture#i:bg#all#1:1:1:0.25#BACKGROUND",
			["button#tr:3:6#s:32:32#"] = {
				["onload"] = function(button) button:SetNormalTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Up"); button:SetDisabledTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Up"); button:SetPushedTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Down"); button:SetHighlightTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Highlight"); end,
				["onclick"] = function() PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON); CTCONTROLPANEL:Hide(); end,
			},
			["button#tr:-18:6#s:32:32#n:CTControlPanelMinimizeButton"] = {
				["onload"] = function(button) button:SetNormalTexture("Interface\\Buttons\\UI-Panel-SmallerButton-Up"); button:SetDisabledTexture("Interface\\Buttons\\UI-Panel-SmallerButton-Up"); button:SetPushedTexture("Interface\\Buttons\\UI-Panel-SmallerButton-Down"); button:SetHighlightTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Highlight"); end,
				["onclick"] = function(button) PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON); lib:toggleMinimizeControlPanel(); end,
			},
			["onenter"] = function(self) lib:displayPredefinedTooltip(self, "DRAG"); self.bg:SetVertexColor(1, 0.9, 0.5); end, ["onleave"] = function(self) self.bg:SetVertexColor(1, 1, 1); end,
			["onmousedown"] = function(self, button) if ( button == "LeftButton" ) then self.parent:StartMoving(); end end,
			["onmouseup"] = function(self, button) if ( button == "LeftButton" ) then self.parent:StopMovingOrSizing() elseif ( button == "RightButton" ) then local parent = self.parent; parent:ClearAllPoints(); parent:SetPoint("CENTER", UIParent); end end,
		},
		["frame#s:300:0#tl:15:-30#b:0:15#i:listing"] = {
			"font#tl:-5:0#s:285:64#" .. L["CT_Library/Introduction"] .. "#t", "texture#tl:0:-64#br:tr:-25:-65#1:1:1", "font#tl:-3:-69#v:GameFontNormalLarge#" .. L["CT_Library/ModListing"], "texture#i:hover#l:5:0#s:290:25#hidden#1:1:1:0.125", "texture#i:select#l:5:0#s:290:25#hidden#1:1:1:0.25",
			["button#i:703#hidden#s:263:25#tl:17:-85"] = modListButtonTemplate, ["button#i:704#hidden#s:263:25#tl:17:-110"] = modListButtonTemplate, ["button#i:705#hidden#s:263:25#tl:17:-135"] = modListButtonTemplate, ["button#i:706#hidden#s:263:25#tl:17:-160"] = modListButtonTemplate, ["button#i:707#hidden#s:263:25#tl:17:-185"] = modListButtonTemplate, ["button#i:708#hidden#s:263:25#tl:17:-210"] = modListButtonTemplate, ["button#i:709#hidden#s:263:25#tl:17:-235"] = modListButtonTemplate, ["button#i:710#hidden#s:263:25#tl:17:-260"] = modListButtonTemplate, ["button#i:711#hidden#s:263:25#tl:17:-285"] = modListButtonTemplate, ["button#i:712#hidden#s:263:25#tl:17:-310"] = modListButtonTemplate, ["button#i:713#hidden#s:263:25#tl:17:-335"] = modListButtonTemplate, ["button#i:714#hidden#s:263:25#tl:17:-360"] = modListButtonTemplate, ["button#i:715#hidden#s:263:25#tl:17:-385"] = modListButtonTemplate, ["button#i:701#hidden#s:263:25#tl:17:-410"] = modListButtonTemplate, ["button#i:702#hidden#s:263:25#tl:17:-435"] = modListButtonTemplate,
		},
		["frame#s:315:0#tr:-15:-30#b:t:15:-480#i:options#hidden"] = {
			["onload"] = function(self)
				local child = CreateFrame("Frame", nil, self); child:SetPoint("TOPLEFT", self); child:SetWidth(300); child:SetHeight(450); self.scrollchild = child;
				local scroll = CreateFrame("ScrollFrame", "CT_LibraryOptionsScrollFrame", self, "UIPanelScrollFrameTemplate"); scroll:SetPoint("TOPLEFT", self, 0, 4); scroll:SetPoint("BOTTOMRIGHT", self, -12, -10); scroll:SetScrollChild(child); self.scroll = scroll;
				local tex = scroll:CreateTexture(scroll:GetName() .. "Track", "BACKGROUND"); tex:SetColorTexture(0, 0, 0, 0.3); tex:ClearAllPoints(); tex:SetPoint("TOPLEFT", _G[scroll:GetName().."ScrollBar"], -1, 17); tex:SetPoint("BOTTOMRIGHT", _G[scroll:GetName().."ScrollBar"], 0, -17);
			end,
			"texture#tl:-5:0#br:bl:-4:0#1:1:1", "font#t:0:20#i:title",
		},
	};
end

local function maximizeControlPanel()
	controlPanelFrame.isMinimized = nil; controlPanelFrame:SetScript("OnUpdate", resizer);
	CTControlPanelMinimizeButton:SetNormalTexture("Interface\\Buttons\\UI-Panel-SmallerButton-Up"); CTControlPanelMinimizeButton:SetDisabledTexture("Interface\\Buttons\\UI-Panel-SmallerButton-Up"); CTControlPanelMinimizeButton:SetPushedTexture("Interface\\Buttons\\UI-Panel-SmallerButton-Down");
	if CT_LibraryOptionsScrollFrameScrollBar then CT_LibraryOptionsScrollFrameScrollBar:Show(); end; CTCONTROLPANEL.listing:Show(); CT_LibraryOptionsScrollFrame:SetScale(1); CT_LibraryOptionsScrollFrame:SetAlpha(1);
end

local function minimizeControlPanel()
	controlPanelFrame.isMinimized = true; controlPanelFrame:SetScript("OnUpdate", resizer); controlPanelFrame:SetClipsChildren(true);
	CTControlPanelMinimizeButton:SetNormalTexture("Interface\\Buttons\\UI-Panel-BiggerButton-Up"); CTControlPanelMinimizeButton:SetDisabledTexture("Interface\\Buttons\\UI-Panel-BiggerButton-Up"); CTControlPanelMinimizeButton:SetPushedTexture("Interface\\Buttons\\UI-Panel-BiggerButton-Down");
	if CT_LibraryOptionsScrollFrameScrollBar then CT_LibraryOptionsScrollFrameScrollBar:Hide(); end; CTCONTROLPANEL.listing:Hide(); CT_LibraryOptionsScrollFrame:SetScale(0.00001); CT_LibraryOptionsScrollFrame:SetAlpha(0);
end

local function displayControlPanel()
	if ( not controlPanelFrame ) then controlPanelFrame = lib:getFrame(controlPanelSkeleton); tinsert(UISpecialFrames, controlPanelFrame:GetName()); controlPanelFrame.height = maxHeight; controlPanelFrame.width = minWidth; controlPanelFrame.alpha = 0; installControlPanelResizer(controlPanelFrame); else installControlPanelResizer(controlPanelFrame); end
	maximizeControlPanel(); applyControlPanelLayout(controlPanelFrame); controlPanelFrame:Show();
end

function libPublic:showControlPanel(show)
	if ( show == "toggle" ) then if ( controlPanelFrame and controlPanelFrame:IsVisible() ) then show = false end end
	if ( show ~= false ) then displayControlPanel() elseif ( controlPanelFrame) then controlPanelFrame:Hide() end
end

function CTMod_OnAddonCompartmentClick(__, button)
	if button == "RightButton" and AddonCompartmentFrame and UIDropDownMenu_Initialize and ToggleDropDownMenu then
		if not CT_AddonCompartmentDropdown then
			CreateFrame("Frame", "CT_AddonCompartmentDropdown", AddonCompartmentFrame, "UIDropDownMenuTemplate")
			UIDropDownMenu_Initialize(CT_AddonCompartmentDropdown, function()
				if (UIDROPDOWNMENU_MENU_LEVEL == 1) then
					for i, mod in lib:iterateModules() do
						if (i>2) then
							local info = {}; info.text = mod.name; info.notCheckable = 1;
							if (mod.externalDropDown_Initialize) then info.hasArrow = 1; info.value = mod.name else info.func = mod.customOpenFunction or function() mod:showModuleOptions() end end
							UIDropDownMenu_AddButton(info)
						end
					end
				elseif (_G[UIDROPDOWNMENU_MENU_VALUE] and _G[UIDROPDOWNMENU_MENU_VALUE].externalDropDown_Initialize) then _G[UIDROPDOWNMENU_MENU_VALUE]:externalDropDown_Initialize(UIDROPDOWNMENU_MENU_LEVEL) end
			end, "MENU")
		end
		ToggleDropDownMenu(1, nil, CT_AddonCompartmentDropdown, AddonCompartmentFrame, -300, 0)
	else lib:showControlPanel("toggle") end
end

function CTMod_OnAddonCompartmentEnter(__, frame) GameTooltip:SetOwner(frame,"ANCHOR_LEFT"); GameTooltip:AddDoubleLine("CTMod", lib:getLibVersion()); GameTooltip:AddLine("Left-click: full options", .8, .8, .8); GameTooltip:AddLine("Right-click: quick menu", .8, .8, .8); GameTooltip:Show(); end
function CTMod_OnAddonCompartmentLeave() GameTooltip:Hide() end

function libPublic:toggleMinimizeControlPanel()
	if (controlPanelFrame) then if (controlPanelFrame.isMinimized) then maximizeControlPanel() else minimizeControlPanel() end end
end

function libPublic:showModuleOptions(useCustomFunction)
	self:showControlPanel(true); if (not lib:IsControlPanelShown()) then return end
	local listing = CTCONTROLPANEL.listing; local button; local num = 700;
	if (useCustomFunction and self.customOpenFunction) then self:showControlPanel(false); self:customOpenFunction() else
		for i, v in ipairs(modules) do if (v.frame) then num = num + 1; if (self == v) then button = listing[tostring(num)]; break end end end
		if (button) then button:Click() end
	end
end

function libPublic:IsControlPanelShown() return controlPanelFrame and controlPanelFrame:IsVisible() end
function lib:isModuleOptionTabSelected() return controlPanelFrame and controlPanelFrame:IsVisible() and modules[selectedModule] == self end
function lib:getControlPanelSelectedModule() return modules[selectedModule] end

lib:updateSlashCmd(displayControlPanel, "/ct", "/ctmod");

-----------------------------------------------
-- Settings Import (1)

local module = { }
module.name = "Settings Import"; module.version = ""; registerPseudoModule(module, 1)
module:regEvent("PLAYER_LOGIN", function() module.displayName = "|cFFFFFFCC" .. L["CT_Library/SettingsImport/Heading"]; end)

local optionsFrame, addonsFrame, checkAllButton, fromChar, clipboardPanel
local importRealm, importSetPlayer, importRealm2, importPlayerCount
local IMPORT_PROFILE_KEY = "CHAR-Unknown- Import String";
-- These are session-local only; never store decoded data in module options.
local validatedText, validatedProfile, validationTimer, pendingText;

local function resetActionConfirmations()
	local actions = optionsFrame.actions;
	module:setOption("canImport", nil);
	module:setOption("canDelete", nil);
	module:setOption("canExport", nil);
	actions.confirmImport:SetChecked(false);
	actions.confirmDelete:SetChecked(false);
	actions.confirmExport:SetChecked(false);
end

local function populateAddonsList(char)
	local num = 0;
	for _, addon in ipairs(modules) do
		local profile = addon.options and addon.options[char];
		if addon ~= module and type(profile) == "table" and next(profile) then
			num = num + 1;
			local row = addonsFrame[tostring(num)];
			row:Show();
			row:SetChecked(false);
			row.text:SetText(addon.name);
		end
	end
	local actions = optionsFrame.actions;
	actions:ClearAllPoints();
	actions:SetPoint("TOPLEFT", optionsFrame, "TOPLEFT", 0, -180 - 20 * (num + 1));
	actions:SetWidth(300);
	actions:SetHeight(185);
	actions:Show();
	local index = num + 1;
	while addonsFrame[tostring(index)] do
		addonsFrame[tostring(index)]:Hide();
		index = index + 1;
	end
	fromChar = char;
	addonsFrame:Show();
	resetActionConfirmations();
	if char == module.getCharKey() then
		actions.confirmImport:Hide(); actions.importNote:Hide(); actions.importButton:Hide();
		actions.confirmExport:Show(); actions.exportNote:Show(); actions.exportButton:Show();
		actions.deleteNote:SetText(L["CT_Library/SettingsImport/Actions/DeleteSelfNote"]);
	else
		actions.confirmImport:Show(); actions.importNote:Show(); actions.importButton:Show();
		actions.confirmExport:Hide(); actions.exportNote:Hide(); actions.exportButton:Hide();
		actions.deleteNote:SetText(L["CT_Library/SettingsImport/Actions/DeleteOtherNote"]);
	end
	checkAllButton:SetChecked(false);
	if CT_LibraryOptionsScrollFrame and CT_LibraryOptionsScrollFrame.UpdateScrollChildRect then
		CT_LibraryOptionsScrollFrame:UpdateScrollChildRect();
	end
	return num;
end

-- Visit each character key once, even when it exists in several modules.
-- The short-lived set is rebuilt when a dropdown opens, so deletes and
-- imports are reflected immediately without keeping a second profile index.
local function visitCharacterProfiles(visit)
	local seen = {};
	for _, addon in ipairs(modules) do
		if type(addon.options) == "table" then
			for key in pairs(addon.options) do
				if type(key) == "string" and not seen[key] then
					seen[key] = true;
					local name, realm = key:match("^CHAR%-([^-]+)%-(.+)$");
					if name then visit(key, name, realm); end
				end
			end
		end
	end
end

local function populateCharDropdownInit()
	local players = {};
	visitCharacterProfiles(function(key, name, realm)
		if realm == importRealm then players[#players + 1] = key; end
	end);
	sort(players);
	importPlayerCount = #players;
	local entry = {func = dropdownClick};
	local charKey = module.getCharKey();
	for _, key in ipairs(players) do
		local name = key:match("^CHAR%-([^-]+)%-");
		entry.text = key == charKey and "|cffffff00" .. name or name;
		entry.value = key;
		if UIDropDownMenu_AddButton then UIDropDownMenu_AddButton(entry); end
	end
	if importSetPlayer and importRealm then
		local value = players[1];
		if CT_LibraryDropdown1 and UIDropDownMenu_SetSelectedValue then UIDropDownMenu_SetSelectedValue(CT_LibraryDropdown1, value); end
		populateAddonsList(value);
	end
	if CT_LibraryDropdown1 then
		if importPlayerCount == 0 then CT_LibraryDropdown1:Hide(); CT_LibraryDropdown1Label:SetText("No characters found.");
		else CT_LibraryDropdown1:Show(); CT_LibraryDropdown1Label:SetText("Character:"); end
	end
end

local function populateCharDropdown()
	if UIDropDownMenu_Initialize and CT_LibraryDropdown1 then UIDropDownMenu_Initialize(CT_LibraryDropdown1, populateCharDropdownInit); end
end

local function populateServerDropdownInit()
	local servers, serverNames = {}, {};
	visitCharacterProfiles(function(key, name, realm)
		if not servers[realm] then serverNames[#serverNames + 1] = realm; end
		servers[realm] = (servers[realm] or 0) + 1;
	end);
	sort(serverNames);
	local entry = {func = dropdownClick};
	for _, realm in ipairs(serverNames) do
		entry.text = realm .. " (" .. servers[realm] .. ")";
		entry.value = realm;
		if UIDropDownMenu_AddButton then UIDropDownMenu_AddButton(entry); end
	end
	importPlayerCount = 0;
	if not importRealm then
		local value = importRealm2 or serverNames[1];
		if CT_LibraryDropdown0 and UIDropDownMenu_SetSelectedValue then UIDropDownMenu_SetSelectedValue(CT_LibraryDropdown0, value); end
		module:update("char", value);
	end
	if CT_LibraryDropdown0 then
		if #serverNames == 0 then CT_LibraryDropdown0:Hide(); CT_LibraryDropdown0Label:SetText("No servers found.");
		else CT_LibraryDropdown0:Show(); CT_LibraryDropdown0Label:SetText("Server:"); end
	end
end

local function populateServerDropdown()
	if UIDropDownMenu_Initialize and CT_LibraryDropdown0 then UIDropDownMenu_Initialize(CT_LibraryDropdown0, populateServerDropdownInit); end
end

local function hideAddonsList()
	optionsFrame.actions:Hide(); local num = 1; local obj;
	while ( true ) do obj = addonsFrame[tostring(num)]; if ( not obj ) then break end; obj:Hide(); num = num + 1; end; addonsFrame:Hide();
end

-- Read the selection once per action, rather than searching the rows for
-- every module. Hidden rows may still contain the previous character's names.
local function selectedAddons()
	local selected = {};
	local index = 1;
	while true do
		local row = addonsFrame[tostring(index)];
		if not row or not row:IsVisible() then break; end
		if row:GetChecked() then selected[row.text:GetText()] = true; end
		index = index + 1;
	end
	return selected;
end

-- Reloading the UI needs a hardware event that originates from a SECURE
-- (Blizzard-owned) frame.  The execution context may be tainted -- that part
-- does not matter -- but the click itself must land on a frame an addon did
-- not create.  The "Import Settings" and "Delete Settings" buttons below are
-- built by CT_Library, so calling C_UI.Reload() straight from their onclick
-- handlers is refused with
--     ADDON_ACTION_BLOCKED  CT_Library  Reload()
-- and the reload silently never happens: no Lua error, just the red
-- "Interface action failed because of an AddOn" line.  Measured on retail
-- 12.1.7 on 2026-12-27, where /run C_UI.Reload() typed into Blizzard's own
-- chat box reloads fine, from code that is tainted far more strongly than
-- ours -- which is what rules taint out as the cause.
--
-- Routing it through a StaticPopup fixes it because StaticPopup1 belongs to
-- Blizzard's FrameXML, so the player's click on it is a secure hardware
-- event.  CT_BuffMod already relies on this, and so do the CT_RESETOPTIONS
-- popups earlier in this file -- which is why profile RESET was never
-- affected, only import and delete.
--
-- The options table is written before the popup is shown, so dismissing it
-- loses nothing: any later /reload still completes the change.  No timeout,
-- so the prompt cannot vanish on its own and strand the player on settings
-- that are saved but not yet applied.
--
-- Reported by raineday (issue #8), who diagnosed this and supplied a fix
-- built around a SecureActionButtonTemplate button; the popup reaches the
-- same secure path without adding a frame of our own.
StaticPopupDialogs["CT_LIBRARY_RELOADUI"] = {
	text = "",	-- set by showReloadPrompt(); see below
	button1 = RELOADUI or ACCEPT,
	button2 = CANCEL,
	OnAccept = function() C_UI.Reload(); end,
	timeout = 0,
	whileDead = true,
	hideOnEscape = true,
};

-- localization.lua is listed AFTER this file in every .toc, so at the point
-- the table above is built L is an empty table and L[key] would return the
-- "[Not Found: ...]" placeholder -- and that placeholder would be baked into
-- the popup for the rest of the session.  (This is why the CT_RESETOPTIONS
-- popups earlier in this file hardcode English, and why the options panel
-- gets away with L[...] -- module.frame() does not run until the player
-- opens it.)  Resolve the text when the popup is shown instead.
local function showReloadPrompt()
	StaticPopupDialogs["CT_LIBRARY_RELOADUI"].text = L["CT_Library/SettingsImport/Actions/ReloadPrompt"];
	StaticPopup_Show("CT_LIBRARY_RELOADUI");
end

local function import()
	if not fromChar or InCombatLockdown() or not module:getOption("canImport") then return; end
	local charKey = module.getCharKey();
	local selected = selectedAddons();
	local success;
	for _, addon in ipairs(modules) do
		local options = addon.options;
		local source = options and options[fromChar];
		if addon ~= module and source and selected[addon.name] then
			local replacement;
			if fromChar == IMPORT_PROFILE_KEY then
				-- Recheck staged settings at application time. Preserve local private data.
				replacement = lib:mergeShareableProfile(source, options[charKey], addon.name);
			else
				-- Same-account character/backup transfers keep their original behavior.
				replacement = lib:copyTable(source);
			end
			if replacement then
				options["CHAR-Unknown- Interim Backup"] = fromChar ~= "CHAR-Unknown- Temporary Backup" and options[charKey] or nil;
				options[charKey] = replacement;
				success = true;
			end
		end
	end
	module:setOption("canImport", nil);
	if success then showReloadPrompt(); else print(L["CT_Library/SettingsImport/NoAddonsSelected"]); end
end

local function delete()
	if not fromChar or InCombatLockdown() or not module:getOption("canDelete") then return; end
	local selected = selectedAddons();
	local ownProfile = fromChar == module.getCharKey();
	local success;
	for _, addon in ipairs(modules) do
		local options = addon.options;
		local source = options and options[fromChar];
		if addon ~= module and source and selected[addon.name] then
			if ownProfile then options["CHAR-Unknown- Interim Backup"] = source; end
			options[fromChar] = nil;
			success = true;
		end
	end
	module:setOption("canDelete", nil);
	if not success then print(L["CT_Library/SettingsImport/NoAddonsSelected"]); return; end
	if ownProfile then showReloadPrompt(); end
	if populateAddonsList(fromChar) == 0 then
		importRealm = nil;
		if CT_LibraryDropdown0 and UIDropDownMenu_GetSelectedValue then importRealm2 = UIDropDownMenu_GetSelectedValue(CT_LibraryDropdown0); end
		populateServerDropdown();
		importRealm2 = nil;
		if importPlayerCount == 0 then importRealm = nil; populateServerDropdown(); end
	end
end

local function cancelClipboardValidation()
	if validationTimer then validationTimer:Cancel(); validationTimer = nil; end
	pendingText = nil;
end

local function clearClipboardValidation()
	cancelClipboardValidation();
	validatedText, validatedProfile = nil, nil;
end

local function closeClipboardPanel()
	clipboardPanel.editBox:ClearFocus();
	clipboardPanel:Hide();
end

local function validateClipboard()
	if not clipboardPanel.ctImportMode then return; end
	cancelClipboardValidation();
	local text = clipboardPanel.editBox:GetText();
	if text == validatedText then return validatedProfile; end
	validatedText, validatedProfile = text, nil;
	local ok, importTable, reason, expected, actual;
	if text == "" then ok, reason = true, "empty";
	else ok, importTable, reason, expected, actual = pcall(lib.decodeProfileString, lib, text); end
	if not ok then importTable, reason = nil, "invalid"; end
	if not importTable then
		clipboardPanel.acceptButton:Disable();
		if reason == "empty" then clipboardPanel.warning:SetText("");
		elseif reason == "length" and expected and actual then
			if actual < expected then
				clipboardPanel.warning:SetText(("Incomplete export: %d of %d payload characters."):format(actual, expected));
			else
				clipboardPanel.warning:SetText(("Extra text: %d payload characters (expected %d)."):format(actual, expected));
			end
			clipboardPanel.warning:SetTextColor(0.9, 0.4, 0.4);
		elseif reason == "checksum" or reason == "length" then
			clipboardPanel.warning:SetText(L["CT_Library/SettingsImport/Clipboard/ChecksumAlert"]);
			clipboardPanel.warning:SetTextColor(0.9, 0.4, 0.4);
		else
			clipboardPanel.warning:SetText(L["CT_Library/SettingsImport/Clipboard/FailureAlert"]);
			clipboardPanel.warning:SetTextColor(0.9, 0.4, 0.4);
		end
		return;
	end
	-- Decode first to retain the old integrity checks, then build a new
	-- settings-only table. Never stage arbitrary decoded module data.
	local clean, warn = {};
	local tracker = lib:getModule("CT_Tracker");
	local legacyTracker;
	if tracker and tracker.options and tracker.trackerInit and type(importTable.CT_Core) == "table" then
		legacyTracker = lib:copyShareableProfile(importTable.CT_Core, "CT_Tracker");
		if not next(legacyTracker) then legacyTracker = nil; end
	end
	if importTable.exportGameVersion ~= lib:getGameVersion(true) then
		warn = L["CT_Library/SettingsImport/Clipboard/GameVersionWarning"];
	end
	for _, addon in ipairs(modules) do
		if addon ~= module and addon.name and addon.options then
			local source = importTable[addon.name];
			local profile = type(source) == "table" and lib:copyShareableProfile(source, addon.name) or nil;
			if legacyTracker then
				if addon.name == "CT_Tracker" then
					-- Explicit standalone values win, including false.
					profile = profile or {};
					for key, value in pairs(legacyTracker) do
						if profile[key] == nil then profile[key] = value; end
					end
					if type(source) ~= "table" then source = importTable.CT_Core; end
				elseif addon.name == "CT_Core" and profile then
					for key in pairs(legacyTracker) do profile[key] = nil; end
				end
			end
			if profile and next(profile) then
				clean[addon.name] = profile;
				if (type(source) ~= "table" or source.exportVersion ~= addon.version) and not warn then
					warn = L["CT_Library/SettingsImport/Clipboard/AddOnVersionWarning"];
				end
			end
		end
	end
	if next(clean) then
		clipboardPanel.warning:SetText(warn or "Valid settings. Private/unsupported data ignored.");
		if warn then clipboardPanel.warning:SetTextColor(0.7, 0.7, 0.3); else clipboardPanel.warning:SetTextColor(0.4, 0.9, 0.4); end
		validatedProfile = clean;
		clipboardPanel.acceptButton:Enable();
		return validatedProfile;
	end
	clipboardPanel.warning:SetText("No shareable CTMod settings found.");
	clipboardPanel.warning:SetTextColor(0.9, 0.4, 0.4);
	clipboardPanel.acceptButton:Disable();
end

-- Coalesce edit/paste bursts. Old clients without cancellable timers
-- validate synchronously. Enter always validates the exact current text.
local function queueClipboardValidation(box)
	if not clipboardPanel.ctImportMode then return; end
	local text = box:GetText();
	if text == validatedText or (validationTimer and text == pendingText) then return; end
	clearClipboardValidation();
	clipboardPanel.acceptButton:Disable();
	if text == "" or not C_Timer or not C_Timer.NewTimer then
		validateClipboard();
		return;
	end
	clipboardPanel.warning:SetText("Validating settings...");
	clipboardPanel.warning:SetTextColor(0.7, 0.7, 0.7);
	local timer;
	timer = C_Timer.NewTimer(0.15, function()
		if validationTimer ~= timer or not clipboardPanel.ctImportMode then return; end
		validationTimer, pendingText = nil, nil;
		validateClipboard();
	end);
	validationTimer, pendingText = timer, text;
end

local function copyFromClipboard()
	local profile = validateClipboard();
	if not profile then return; end
	-- Only the private, already-sanitized snapshot is staged; no raw
	-- decoded tables survive. Import Settings filters again before applying.
	for _, addon in ipairs(modules) do
		if addon.options and addon.name then
			addon.options[IMPORT_PROFILE_KEY] = profile[addon.name];
		end
	end
	importRealm = " Import String";
	module:setOption("char", IMPORT_PROFILE_KEY);
	if UIDropDownMenu_SetText then
		UIDropDownMenu_SetText(CT_LibraryDropdown0, " Import String (1)");
		UIDropDownMenu_SetText(CT_LibraryDropdown1, "Unknown");
	end
	closeClipboardPanel();
end

local function openClipboardPanel(text)
	if (not clipboardPanel) then
		clipboardPanel = CreateFrame("Frame", nil, CTCONTROLPANEL, "UIPanelDialogTemplate"); clipboardPanel:SetFrameLevel(10); clipboardPanel:SetSize(400, 200); clipboardPanel:SetPoint("CENTER", UIParent); clipboardPanel:EnableMouse(true);
		clipboardPanel.label = clipboardPanel:CreateFontString(nil, "ARTWORK", "ChatFontNormal"); clipboardPanel.label:SetPoint("TOP", 0, -40); clipboardPanel.label:SetWidth(370);
		clipboardPanel.modeTitle = clipboardPanel:CreateFontString(nil, "ARTWORK", "GameFontNormal"); clipboardPanel.modeTitle:SetPoint("TOP", 0, -15);
		clipboardPanel.warning = clipboardPanel:CreateFontString(nil, "ARTWORK", "ChatFontNormal"); clipboardPanel.warning:SetPoint("BOTTOM", 0, 60); clipboardPanel.warning:SetWidth(370);
		clipboardPanel.acceptButton = CreateFrame("Button", nil, clipboardPanel, "UIPanelButtonTemplate"); clipboardPanel.acceptButton:SetText(CONTINUE); clipboardPanel.acceptButton:SetSize(120, 30); clipboardPanel.acceptButton:SetPoint("BOTTOMRIGHT", clipboardPanel, "BOTTOM", -27, 20); clipboardPanel.acceptButton:HookScript("OnClick", copyFromClipboard);
		clipboardPanel.acceptButton:HookScript("OnEnter", function() lib:displayTooltip(clipboardPanel.acceptButton, {CONTINUE, L["CT_Library/SettingsImport/Clipboard/AcceptTip"]}, "CT_ABOVEBELOW", 0, 0, clipboardPanel); end);
		clipboardPanel.cancelButton = CreateFrame("Button", nil, clipboardPanel, "UIPanelButtonTemplate"); clipboardPanel.cancelButton:SetText(CANCEL); clipboardPanel.cancelButton:SetSize(120, 30); clipboardPanel.cancelButton:SetPoint("BOTTOMLEFT", clipboardPanel, "BOTTOM", 27, 20); clipboardPanel.cancelButton:HookScript("OnClick", closeClipboardPanel);
		clipboardPanel.editBox = CreateFrame("EditBox", nil, clipboardPanel, "InputBoxTemplate"); clipboardPanel.editBox:SetSize(340, 50); clipboardPanel.editBox:SetPoint("CENTER"); clipboardPanel.editBox:SetScript("OnEscapePressed", closeClipboardPanel); clipboardPanel.editBox:SetAutoFocus(false);
		-- InputBoxTemplate limits must not truncate a full multi-addon profile.
		if clipboardPanel.editBox.SetMaxLetters then clipboardPanel.editBox:SetMaxLetters(0); end
		if clipboardPanel.editBox.SetMaxBytes then clipboardPanel.editBox:SetMaxBytes(0); end
		clipboardPanel:HookScript("OnHide", function(panel)
			panel.ctImportMode = false;
			clearClipboardValidation();
			local box = panel.editBox;
			box:ClearFocus(); box:SetScript("OnTextChanged", nil); box.ctExportText = nil; box:SetText("");
		end);
	end
	clearClipboardValidation();
	clipboardPanel.editBox:SetScript("OnTextChanged", nil);
	clipboardPanel.ctImportMode = type(text) ~= "string";
	clipboardPanel:Show();
	resetActionConfirmations();
	if not clipboardPanel.ctImportMode then
		clipboardPanel.modeTitle:SetText("Export String");
		clipboardPanel.editBox:SetScript("OnTextChanged", nil); clipboardPanel.editBox:SetScript("OnEnterPressed", closeClipboardPanel);
		clipboardPanel.editBox.ctExportText = text;
		clipboardPanel.editBox:SetText(text);
		clipboardPanel.acceptButton:Hide(); clipboardPanel.warning:Show();
		-- Detect a real client-side editbox limit or mutation before offering
		-- the user a broken export. Never silently present a truncated string.
		if clipboardPanel.editBox:GetText() ~= text then
			clipboardPanel.warning:SetText("Export field truncated the string; copy is unsafe.");
			clipboardPanel.warning:SetTextColor(0.9, 0.4, 0.4);
			clipboardPanel.editBox:SetText("");
		else
			clipboardPanel.warning:SetText(("%d characters - copy the entire string"):format(#text));
			clipboardPanel.warning:SetTextColor(0.4, 0.9, 0.4);
			clipboardPanel.editBox:SetFocus(); clipboardPanel.editBox:HighlightText(0, #text);
			clipboardPanel.editBox:SetScript("OnTextChanged", function(box, userInput)
				-- Keep the generated output intact if a player accidentally types
				-- or pastes over the selection. Ctrl+C remains available.
				if userInput and box.ctExportText and box:GetText() ~= box.ctExportText then
					box:SetText(box.ctExportText); box:HighlightText(0, #box.ctExportText);
				end
			end);
		end
		clipboardPanel.label:SetText("Copy the entire string below (Ctrl+C).|n|cffffff00Settings only. Mail, history and personal data excluded.");
		clipboardPanel.cancelButton:SetText("Close"); clipboardPanel.cancelButton:ClearAllPoints(); clipboardPanel.cancelButton:SetPoint("BOTTOM", clipboardPanel, "BOTTOM", 0, 20);
	else
		clipboardPanel.modeTitle:SetText("Import String");
		clipboardPanel.editBox.ctExportText = nil;
		clipboardPanel.editBox:SetScript("OnEnterPressed", copyFromClipboard);
		clipboardPanel.editBox:SetText("");
		clipboardPanel.editBox:SetScript("OnTextChanged", queueClipboardValidation);
		clipboardPanel.acceptButton:Show(); clipboardPanel.warning:Show();
		clipboardPanel.label:SetText("Paste the entire string below (Ctrl+V).|n|cffffff00Imports approved settings only, not private records.");
		clipboardPanel.cancelButton:SetText("Cancel"); clipboardPanel.cancelButton:ClearAllPoints(); clipboardPanel.cancelButton:SetPoint("BOTTOMLEFT", clipboardPanel, "BOTTOM", 27, 20);
		clipboardPanel.editBox:SetFocus(); validateClipboard();
	end
end

local function export()
	if not fromChar or not module:getOption("canExport") then return; end
	local selected = selectedAddons();
	local exportOptions = {exportGameVersion = lib:getGameVersion(true)};
	local success;
	for _, addon in ipairs(modules) do
		local source = addon.options and addon.options[fromChar];
		if addon ~= module and selected[addon.name] and type(source) == "table" then
			local profile = lib:copyShareableProfile(source, addon.name);
			if next(profile) then
				-- Fixed release metadata, never a value from the saved profile.
				profile.exportVersion = "12.2.1";
				exportOptions[addon.name] = profile;
				success = true;
			end
		end
	end
	module:setOption("canExport", nil);
	if not success then print("CTMod: No shareable settings selected."); return; end
	local ok, text = pcall(lib.encodeProfileString, lib, exportOptions);
	-- Keep the round-trip check: never display an invalid or truncated export.
	if ok and text then
		local verified, profile = pcall(lib.decodeProfileString, lib, text);
		if verified and profile then openClipboardPanel(text); return; end
	end
	print("CTMod could not generate a valid export string.");
end

local numBackupsFound = 0
module:regEvent("ADDON_LOADED", function(__, name)
	if (name == LIBRARY_NAME) then StaticPopupDialogs["CT_RECOVEROPTIONS"] = { text = "Did you recently change %s settings?|nA temporary backup is available until you relog.", button2 = OKAY, button3 = SETTINGS, timeout = 60, OnAlt = function() module:showModuleOptions() end, hideOnEscape = true, enterClicksFirstButton = true, whileDead = true, } else
		local addon = module:getModule(name)
		if (addon) then local options = addon.options or _G[addon.name .. "Options"]; if ( options ) then options[IMPORT_PROFILE_KEY] = nil; options["CHAR-Unknown- Temporary Backup"] = options["CHAR-Unknown- Interim Backup"]; options["CHAR-Unknown- Interim Backup"] = nil; if (options["CHAR-Unknown- Temporary Backup"]) then numBackupsFound = numBackupsFound + 1; StaticPopup_Show("CT_RECOVEROPTIONS", numBackupsFound == 1 and name or "CTMod") end end end
	end
end)

function module:update(type, value)
	if ( type == "char" and value ) then local name, realm = value:match("^CHAR%-([^-]+)%-(.+)$"); if (name and realm) then self:setOption("char", nil); populateAddonsList(value) else importRealm = value; hideAddonsList(); self:setOption("char", nil); importSetPlayer = 1; populateCharDropdown(); importSetPlayer = nil; CT_LibraryDropdown1Label:Show(); CT_LibraryDropdown1:Show(); end
	elseif (type == "canDelete") then local actions = optionsFrame.actions; if (value) then actions.deleteButton:Enable(); actions.confirmImport:SetChecked(false); actions.confirmExport:SetChecked(false); module:setOption("canImport", nil); module:setOption("canExport", nil) else actions.deleteButton:Disable() end; actions.confirmDelete:SetChecked(value);
	elseif (type == "canImport") then local actions = optionsFrame.actions; if (value) then actions.importButton:Enable(); actions.confirmDelete:SetChecked(false); actions.confirmExport:SetChecked(false); module:setOption("canDelete", nil); module:setOption("canExport", nil) else actions.importButton:Disable() end; actions.confirmImport:SetChecked(value);
	elseif (type == "canExport") then local actions = optionsFrame.actions; if (value) then actions.exportButton:Enable(); actions.confirmImport:SetChecked(false); actions.confirmDelete:SetChecked(false); module:setOption("canImport", nil); module:setOption("canDelete", nil) else actions.exportButton:Disable() end; actions.confirmExport:SetChecked(value);
	end
end

function module.frame()
	local addonsTable = { };
	local optionsTable = {
		"font#tl:5:-5#v:GameFontNormalLarge#" .. L["CT_Library/SettingsImport/Profiles/Heading"],
		"font#tl:20:-30#v:GameFontNormal#" .. L["CT_Library/SettingsImport/Profiles/InternalSubHeading"],
		"font#tl:40:-50#n:CT_LibraryDropdown0Label#v:ChatFontNormal#" .. L["CT_Library/SettingsImport/Profiles/InternalServerLabel"],
		"dropdown#s:155:20#tl:100:-51#o:char#n:CT_LibraryDropdown0#i:serverDropdown",
		"font#tl:40:-75#n:CT_LibraryDropdown1Label#v:ChatFontNormal#" .. L["CT_Library/SettingsImport/Profiles/InternalCharacterLabel"],
		"dropdown#s:155:20#tl:100:-76#o:char#n:CT_LibraryDropdown1#i:charDropdown",
		"font#tl:20:-100#v:GameFontNormal#" .. L["CT_Library/SettingsImport/Profiles/ExternalSubHeading"],
		["button#t:0:-120#s:150:20#v:UIPanelButtonTemplate#" .. L["CT_Library/SettingsImport/Profiles/ExternalButton"]] = {
			["onclick"] = openClipboardPanel, ["onenter"] = function(button) lib:displayTooltip(button, {L["CT_Library/SettingsImport/Profiles/ExternalButton"],L["CT_Library/SettingsImport/Profiles/ExternalButtonTip"] .. "#0.9:0.9:0.9"},"CT_ABOVEBELOW", 0, 0, CTCONTROLPANEL); end,
		},
		["onload"] = function(self) optionsFrame, addonsFrame = self, self.addons; populateServerDropdown(); populateCharDropdown(); module:setOption("canImport", nil); module:setOption("canDelete", nil); module:setOption("canExport", nil); end,
		["checkbutton#tl:24:-170#s:18:18#i:checkAllButton#Select all"] = {
			["onclick"] = function(button) local num = 1; while (addonsFrame[tostring(num)]) do if (addonsFrame[tostring(num)]:IsShown()) then addonsFrame[tostring(num)]:SetChecked(button:GetChecked()) end; num = num + 1 end end,
			["onload"] = function(button) checkAllButton = button; button:SetAlpha(0.75); button.text:SetFontObject(GameFontNormalSmall) end,
		},
		["frame#tl:0:-150#r#i:addons#hidden"] = addonsTable,
		["frame#i:actions#hidden"] = {
			"font#tl:5:0#i:title#v:GameFontNormalLarge#" .. L["CT_Library/SettingsImport/Actions/Heading"],
			"checkbutton#tl:20:-25#i:confirmImport#s:25:25#o:canImport#I want to IMPORT the selected settings.",
			"font#t:0:-45#i:importNote#s:0:20#l#r#" .. L["CT_Library/SettingsImport/Actions/ImportNote"] .. "#0.5:0.5:0.5",
			["button#t:0:-65#s:155:30#i:importButton#v:UIPanelButtonTemplate#Import Settings"] = { ["onclick"] = import, ["onenter"] = function(self) self:GetParent().importNote:SetTextColor(0.7, 0.7, 0.3) end, ["onleave"] = function(self) self:GetParent().importNote:SetTextColor(0.5, 0.5, 0.5) end },
			"checkbutton#tl:20:-105#i:confirmDelete#s:25:25#o:canDelete#I want to DELETE the selected settings.",
			"font#t:0:-125#i:deleteNote#s:0:20#l#r##0.5:0.5:0.5",
			["button#t:0:-145#s:155:30#i:deleteButton#v:UIPanelButtonTemplate#Delete Settings"] = { ["onclick"] = delete, ["onenter"] = function(self) self:GetParent().deleteNote:SetTextColor(0.9, 0.4, 0.4) end, ["onleave"] = function(self) self:GetParent().deleteNote:SetTextColor(0.5, 0.5, 0.5) end },
			"checkbutton#tl:20:-25#i:confirmExport#s:25:25#o:canExport#I want to EXPORT the selected settings.#hidden",
			"font#t:0:-45#i:exportNote#s:0:20#l#r#" .. L["CT_Library/SettingsImport/Actions/ExportNote"] .. "#0.5:0.5:0.5#hidden",
			["button#t:0:-65#s:155:30#i:exportButton#v:UIPanelButtonTemplate#Export String#hidden"] = { ["onclick"] = export, ["onenter"] = function(self) self:GetParent().exportNote:SetTextColor(0.7, 0.7, 0.3) end, ["onleave"] = function(self) self:GetParent().exportNote:SetTextColor(0.5, 0.5, 0.5) end },
		},
	};
	tinsert(addonsTable, "font#tl:5:0#v:GameFontNormalLarge#" .. L["CT_Library/SettingsImport/AddOns/Heading"]);
	local num = 0;
	for key, value in ipairs(modules) do if ( value ~= module and value.options ) then num = num + 1; tinsert(addonsTable, "checkbutton#i:"..num.."#tl:20:-"..(num * 20 + 20)); end end
	return "frame#all", optionsTable;
end

-----------------------------------------------
-- Help (2)

local module = { }; module.name = "Help"; module.version = LIBRARY_VERSION; registerPseudoModule(module, 2);
module:regEvent("PLAYER_LOGIN", function() module.displayName = "|cFFFFFFCC" .. L["CT_Library/Help/Heading"]; end);

function module.frame()
	local optionsFrameList = module:framesInit()
	local function helpGetData() return module:framesGetData(optionsFrameList); end
	local function helpAddObject(offset, size, details) module:framesAddObject(optionsFrameList, offset, size, details); end
	local function helpBeginFrame(offset, size, details, data) module:framesBeginFrame(optionsFrameList, offset, size, details, data); end
	local function helpEndFrame() module:framesEndFrame(optionsFrameList); end

	local textColor0, textColor1, textColor2, textColor3 = "1.0:1.0:1.0", "0.9:0.9:0.9", "0.7:0.7:0.7", "1.0:0.4:0.4"
		
	helpBeginFrame(-5, 0, "frame#tl:0:%y#r");
		helpAddObject(  0,   17, "font#tl:5:%y#v:GameFontNormalLarge#" .. L["CT_Library/Help/About/Heading"]);
		helpAddObject( -5, 3*14, "font#tl:10:%y#s:0:%s#l:13:0#r#" .. L["CT_Library/Help/About/Credits"] .. "#" .. textColor1 .. ":l");
		helpAddObject(-15,   14, "font#tl:10:%y#s:0:%s#l:13:0#r#" .. L["CT_Library/Help/About/Updates"] .. "#" .. textColor1 .. ":l");
		helpAddObject( -5,   14, "font#tl:30:%y#s:0:%s#l:13:0#Original CTMod - CurseForge# " .. textColor0 .. ":l");
		helpAddObject( -5,   14, "font#tl:45:%y#s:0:%s#l:13:0#CurseForge.com/WoW/Addons/CTMod# " .. textColor0 .. ":l:265");
		helpAddObject( -5,   14, "font#tl:30:%y#s:0:%s#l:13:0#Original CTMod - GitHub# " .. textColor0 .. ":l");
		helpAddObject( -5,   14, "font#tl:45:%y#s:0:%s#l:13:0#GitHub.com/DDCorkum/CTMod# " .. textColor0 .. ":l:265");
		helpAddObject( -5,   14, "font#tl:30:%y#s:0:%s#l:13:0#Original CTMod - WoWInterface# " .. textColor0 .. ":l");
		helpAddObject( -5,   14, "font#tl:45:%y#s:0:%s#l:13:0#WoWInterface.com/downloads/info3826-CTMod.html# " .. textColor0 .. ":l:265");
	helpEndFrame();
	
	helpBeginFrame(-20, 0, "frame#tl:0:%y#br:tr:0:%b");
		local sNotInstalled = L["CT_Library/Help/WhatIs/NotInstalled"];
		helpAddObject(  0,   17, "font#tl:5:%y#v:GameFontNormalLarge#" .. L["CT_Library/Help/WhatIs/Heading"]);
		helpAddObject( -5,   14, "font#tl:10:%y#s:0:%s#r#" .. L["CT_Library/Help/WhatIs/Line1"] .. "#" .. textColor1 .. ":l");
		-- Always list Tracker, independently of whether its addon is installed
		-- or enabled. A saved option or stale global is not a loaded module.
		local trackerAvailable = modules["CT_Tracker"] ~= nil;
		local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded;
		if (trackerAvailable and type(isLoaded) == "function") then
			local ok, loaded = pcall(isLoaded, "CT_Tracker");
			if (ok) then trackerAvailable = loaded == true or loaded == 1; end
		end
		-- Keep the same single red "not installed" row as the original
		-- BarMod/BottomBar listing; include Tracker only when unavailable.
		-- CTMod's existing text-fit helper (265) keeps the combined label
		-- within the default options panel width without wrapping.
		if (not trackerAvailable) then
			local unavailable = "Tracker";
			if (not CT_BarMod and not CT_BottomBar) then
				unavailable = "BarMod, BottomBar and Tracker";
			elseif (not CT_BarMod) then
				unavailable = "BarMod and Tracker";
			elseif (not CT_BottomBar) then
				unavailable = "BottomBar and Tracker";
			end
			helpAddObject(-10, 14, "font#tl:30:%y#s:0:%s#r#" .. unavailable .. " (" .. sNotInstalled .. ")#" .. textColor3 .. ":l:265");
		end
		if (CT_BarMod and CT_BottomBar) then
			helpAddObject(-10, 14, "font#tl:30:%y#s:0:%s#r#BarMod (/ctbar) and BottomBar (/ctbb)#" .. textColor0 .. ":l");
			helpAddObject(5, 5*14, "font#tl:30:%y#s:0:%s#r#Changes the appearance of action bars and other UI elements.#" .. textColor2 .. ":l");
		elseif (CT_BarMod) then
			helpAddObject(-10, 14, "font#tl:30:%y#s:0:%s#r#BarMod (/ctbar)#" .. textColor0 .. ":l");
			helpAddObject(5, 3*14, "font#tl:30:%y#s:0:%s#r#Changes action bars.#" .. textColor2 .. ":l");
			if (trackerAvailable) then
				helpAddObject(-10, 14, "font#tl:30:%y#s:0:%s#r#BottomBar (" .. sNotInstalled .. ")#" .. textColor3 .. ":l");
			end
		elseif (CT_BottomBar) then
			if (trackerAvailable) then
				helpAddObject(-10, 14, "font#tl:30:%y#s:0:%s#r#BarMod (" .. sNotInstalled .. ")#" .. textColor3 .. ":l");
			end
			helpAddObject(-10, 14, "font#tl:30:%y#s:0:%s#r#BottomBar (/ctbb)#" .. textColor0 .. ":l");
		elseif (trackerAvailable) then
			helpAddObject(-10, 14, "font#tl:30:%y#s:0:%s#r#BarMod and BottomBar (" .. sNotInstalled .. ")#" .. textColor3 .. ":l");
		end
		if (CT_BuffMod) then helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#BuffMod (/ctbuff)#" .. textColor0 .. ":l") else helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#BuffMod (" .. sNotInstalled .. ")#" .. textColor3 .. ":l") end
		if (CT_Core) then
			helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#Core (/ctcore)#" .. textColor0 .. ":l")
		else
			helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#Core (" .. sNotInstalled .. ")#" .. textColor3 .. ":l")
		end
		if (CT_ExpenseHistory) then helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#ExpenseHistory (/cteh)#" .. textColor0 .. ":l") else helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#ExpenseHistory (" .. sNotInstalled .. ")#" .. textColor3 .. ":l") end
		if (CT_MailMod) then helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#MailMod (/ctmail)#" .. textColor0 .. ":l") else helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#MailMod (" .. sNotInstalled .. ")#" .. textColor3 .. ":l") end
		if (CT_MapMod) then helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#MapMod (/ctmap)#" .. textColor0 .. ":l") else helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#MapMod (" .. sNotInstalled .. ")#" .. textColor3 .. ":l") end
		if (CT_PartyBuffs and CT_UnitFrames) then helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#PartyBuffs and UnitFrames#" .. textColor0 .. ":l")
		elseif (CT_PartyBuffs) then helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#PartyBuffs (/ctparty)#" .. textColor0 .. ":l")
		elseif (CT_UnitFrames) then helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#UnitFrames (/ctuf)#" .. textColor0 .. ":l")
		else helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#PartyBuffs and UnitFrames (" .. sNotInstalled .. ")#" .. textColor3 .. ":l") end
		if (CT_RaidAssist) then helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#RaidAssist (/ctra)#" .. textColor0 .. ":l") else helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#RaidAssist (" .. sNotInstalled .. ")#" .. textColor3 .. ":l") end
		if (trackerAvailable) then
			helpAddObject(-10, 14, "font#tl:30:%y#s:0:%s#r#Tracker (/cttrack)#" .. textColor0 .. ":l");
		end
		if (CT_Viewport) then helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#Viewport (/ctvp)#" .. textColor0 .. ":l") else helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#Viewport (" .. sNotInstalled .. ")#" .. textColor3 .. ":l") end		
	helpEndFrame();
	
	-- Give the Help panel a real content height even when the options
	-- viewport is shorter, so Tracker and Viewport cannot be clipped off.
	module.helpContentHeight = -module:framesGetYOffset(optionsFrameList) + 10;
	return "frame#tl:0:0#br:tr:0:-" .. module.helpContentHeight, helpGetData();
end