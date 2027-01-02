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
-- Load-time bridge only; no second library instance or public installer.
local modern = assert(lib._ctLibraryModern, "CT_Library_Modern.lua must load before CT_Library.lua");
lib._ctLibraryModern = nil;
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
local movables;
local localizations, tableList;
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

modern.installDefaultFrame(lib);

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

modern.installTrackerLookup(lib, modules);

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

modern.installTooltip(lib);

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

modern.installSlashCommands(lib);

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

local eventHandler = modern.installEvents(lib);

modern.installTimers(lib);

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

modern.installCombatQueue(lib);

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

	modern.installSetOption(lib);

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
			modern.saveSettingsBackup(optionsToReset, getCharKey(), optionsToReset[getCharKey()])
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

modern.installFirstLoadHook(lib);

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
modern.installProfileSharing(lib);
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

local updateSliderValue = modern.createSliderUpdate(updateSliderText);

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
local colorSwatchCancel, colorSwatchColor, colorSwatchOpacity = modern.createColorCallbacks();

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

modern.installControlPanel(lib, libPublic, modules, L, eventHandler);

-----------------------------------------------
-- Settings Import (1)

modern.installSettingsImport(lib, modules, L, LIBRARY_NAME, registerPseudoModule);

-----------------------------------------------
-- Help (2)

modern.installHelp(lib, L, LIBRARY_VERSION, registerPseudoModule);
