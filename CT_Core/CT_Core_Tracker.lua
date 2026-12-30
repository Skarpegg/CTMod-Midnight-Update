------------------------------------------------
-- CT_Core_Tracker.lua
-- CT_Core custom objective tracker (12.2.1)
-- Owns tracker rendering, saved option dispatch,
-- option controls, gradients and quest sounds.
------------------------------------------------
local module = CT_Core;
local _G = getfenv(0);

-- Leave Classic's native/legacy objective controls intact, and do not hide
-- the native modern tracker if its required quest APIs are not available.
if not (module and EditModeManagerFrame and C_QuestLog
    and type(C_QuestLog.GetNumQuestLogEntries) == "function"
    and type(C_QuestLog.GetInfo) == "function"
    and type(C_QuestLog.GetQuestObjectives) == "function") then return end

local function registerTrackerEvent(frame, event)
    if C_EventUtils and C_EventUtils.IsEventValid then
        local ok, valid = pcall(C_EventUtils.IsEventValid, event);
        if ok and not valid then return false end
    end
    return pcall(frame.RegisterEvent, frame, event);
end

-- The CT_Core media resolver is shared with tooltips, but the tracker has
-- its own saved tint and opacity (Default / Solid are independent of tooltip).
module.resolveModernTrackerBackground = function(name)
    local solid = "Interface\\Buttons\\WHITE8X8";
    local key = type(name) == "string" and name:lower():gsub("%s+", "") or "";
    if key == "" or key == "default" or key == "none" or key == "solid" then return solid, true end
    local path, r, g, b = module:resolveBackgroundMedia(name);
    if not path then return solid, true end
    return path, false, r, g, b;
end

do
-- Midnight / modern Retail: CT_Core owns a replacement objectives tracker.
-- Blizzard's ObjectiveTrackerFrame remains untouched internally, but is hidden.
local displayLevels = false;
local trackerReady = false;
local modernTrackerWidth = 300;
local modernTrackerHeight = 420;
local growModernTrackerUpward = false;
local sortModernQuestsByZone = true;
local pinModernTrackedQuest = true;
local autoTrackMostRecentAcceptedQuest = true;
local modernPinnedQuestID; -- quest actually pinned by the last completed layout
local modernZonePin; -- bounded native waypoint recovery
local modernSelection = {}; -- durable selected quest, recent pre-zone intent, and explicit selection/release hints
local modernObservedTrackingZone;
local modernLastZoneKey;
-- Stored separately from font and bullet size; 1 preserves Fix70 spacing.
module._modernQuestTextPadding = 1;
module._modernZoneTextSize = 12;
module._modernQuestTitleTextSize = 12;
module._modernObjectiveTextSize = 11;
local modernObjectiveBulletSize = 24; -- points; preserves the Fix20 appearance.
local modernObjectiveBulletGradient = true; -- legacy compatibility flag.
local modernProgressBarGradient = true; -- legacy compatibility flag.
module._modernObjectiveBulletColorMode = "Gradient"; -- preserve the original red-yellow-green gradient.
module._modernProgressBarColorMode = "Gradient"; -- independent from bullet color, including during combat.
module._modernQuestLevelColorMode = "Default"; -- retain the original five difficulty tiers by default.
module._modernQuestLevelCustomColors = {
	{189/255, 235/255, 255/255}, {121/255, 200/255, 242/255},
	{56/255, 139/255, 203/255}, {18/255, 59/255, 120/255},
};
module._modernObjectiveBulletCustomColors = {
	{189/255, 235/255, 255/255}, {121/255, 200/255, 242/255},
	{56/255, 139/255, 203/255}, {18/255, 59/255, 120/255},
};
module._modernProgressBarCustomColors = {
	{189/255, 235/255, 255/255}, {121/255, 200/255, 242/255},
	{56/255, 139/255, 203/255}, {18/255, 59/255, 120/255},
};
-- Match the tooltip's neutral gray starting point rather than opening
-- the picker at pure black, where changing only hue may look unchanged.
local modernTrackerBackdrop = { 0.25, 0.25, 0.25, 0.72 };
local modernTrackerBackgroundName = "Default";
local hideModernTrackerBorder = false;
local hideTrackerInCombat = true; -- enabled by default on the Midnight replacement tracker
local pendingHideTrackerInCombat; -- keep the combat visibility policy consistent with the prebound item layer
local modernTrackerLocked = true;
local modernTrackerClamped = false;
local modernQuestItemSide = 2; -- 1 = left, 2 = right
local showModernQuestDisclosure = true;
local showModernCollapseQuests = true;
-- Default preserves the existing direction-specific height policy.
module._modernCollapseResizeMode = "Default";
local showModernTrackerToggle = true;
local showModernQuestControlTooltip = true;
local trackerWasShownBeforeCombat = false;
local combatVisibilityCaptured = false;
local modernTrackerInitialized = false;
local modernCombatActive;
local suppressedBlizzardTracker;
local playerLevelFromEvent;

local function isModernCombatActive()
	if modernCombatActive ~= nil then return modernCombatActive end
	return InCombatLockdown and InCombatLockdown() and true or false;
end
local modernTracker;
local modernTrackerRows = {}; -- active rows only
-- WoW UI objects cannot be destroyed. Keep detached-from-layout rows
-- parented to the content frame and reuse them by role/font template.
local modernTrackerRowPool = { free = {} };
local modernQuestTitleRows = {}; -- questID -> current quest-title button
local modernTrackedQuestButton;
local QUEST_TRACK_ARROW_SIZE = 14;
local QUEST_TRACK_ARROW_GAP = 3;
local QUEST_TRACK_ARROW_TEXTURE = "Interface\\AddOns\\CT_Core\\Images\\TrackerNavigationArrow.tga";
local modernProgressBars = {};
local modernProgressBarCount = 0;
local combatProgressDock;
local combatProgressBars, combatProgressEntries = {}, {};
local modernTrackerCollapsed = false;
local modernQuestCollapsed = {}; -- keyed by questID; preserves each quest's individual state across refreshes
local modernTrackerEvents = CreateFrame("Frame");

local function getModernObjectiveTracker()
	return _G.ObjectiveTrackerFrame;
end

local function suppressBlizzardTracker()
	local blizzard = getModernObjectiveTracker();
	if not blizzard then return end
	if suppressedBlizzardTracker ~= blizzard then
		suppressedBlizzardTracker = blizzard;
		if blizzard.HookScript then
			blizzard:HookScript("OnShow", function(self)
				if not (self.IsProtected and self:IsProtected() and isModernCombatActive()) then
					self:Hide();
				end
			end);
		end
	end
	if not (blizzard.IsProtected and blizzard:IsProtected() and isModernCombatActive()) then
		blizzard:Hide();
	end
end

local function isPublicValue(value)
	return not (issecretvalue and issecretvalue(value));
end

-- Public tables may still be inaccessible (including nested quest records).
-- Never index or iterate a restricted table, even after a successful pcall.
local function trackerReadableTable(value)
	return isPublicValue(value) and type(value) == "table"
		and (not canaccesstable or canaccesstable(value));
end

-- One defensive read path for APIs that expose live quest/map/atlas data.
-- Individual fields can be secret even when the returned table is readable.
local function trackerAPIValue(func, ...)
	if type(func) ~= "function" then return nil end
	local ok, result = pcall(func, ...);
	if not ok or not isPublicValue(result) then return nil end
	if type(result) == "table" and not trackerReadableTable(result) then return nil end
	return result;
end

-- Some objectives have no usable numeric progress (e.g. speak to an NPC).
-- Reject missing, restricted, non-finite, or negative counts before
-- performing arithmetic or adding them to the objective label.
local function validObjectiveCount(value)
	return isPublicValue(value) and type(value) == "number" and value >= 0 and value < math.huge;
end

local function trackerMapID(value)
	if isPublicValue(value) and type(value) == "number" and value > 0 and value < math.huge then return value end
end

local function getQuestInfo(index)
	local info = trackerAPIValue(C_QuestLog and C_QuestLog.GetInfo, index);
	if type(info) == "table" and isPublicValue(info.isHeader)
		and not info.isHeader and trackerMapID(info.questID) then return info end
end

local updateModernTracker;
local syncModernTrackedQuest;

-- Secure item buttons must not be children of, or anchored to, the
-- ordinary tracker: either relationship could make it combat-protected.
-- Two independent secure item layers are bound before combat: one at
-- each quest row, the other in a compact dock at the tracker's own anchor.
-- Combat state drivers switch visibility without moving/rebinding
-- protected controls in lockdown.
local QUEST_ITEM_SIZE, QUEST_ITEM_INSET = 30, 38;
local questItemRows, questItemVisuals, questItemButtons = {}, {}, {};
local questItemOverlay;
local questItemCombatOverlay;
local questItemCombatButtons = {};
local questItemCombatDockExtent = 0;
-- Snapshot the actual growth edge in UIParent coordinates, without
-- creating a protected anchor relationship with the ordinary tracker.
local combatDockLayout;
local function captureCombatDockLayout(frame)
	if not frame or not UIParent then return combatDockLayout end
	local up = frame.ctTrackerGrowsUp == true;
	local right = frame:GetRight();
	local edge = up and frame:GetBottom() or frame:GetTop();
	if not right or not edge then return combatDockLayout end
	local scale = frame:GetEffectiveScale() / UIParent:GetEffectiveScale();
	combatDockLayout = {
		right = right * scale - (UIParent:GetLeft() or 0),
		edge = edge * scale - (UIParent:GetBottom() or 0),
		width = math.max(1, math.min(frame:GetWidth() * scale, UIParent:GetWidth() or frame:GetWidth() * scale)),
		scale = scale,
		upward = up,
	};
	return combatDockLayout;
end
local questItemOverlayReady = false;
local questItemOverlayAttempted = false;
local questItemOverlayCondition;

local function questItemInCombat()
	return isModernCombatActive() or (InCombatLockdown and InCombatLockdown());
end

local function getGameSuperTrackedQuestID()
	local getter = C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID or GetSuperTrackedQuestID;
	if type(getter) ~= "function" then return nil, false end
	local ok, id = pcall(getter);
	if not ok or not isPublicValue(id) then return nil, false end
	if type(id) == "number" and id > 0 and id < math.huge then return id, true end
	return nil, true; -- the API explicitly reports no active quest
end

local function trackingTime()
	return GetTime and GetTime() or 0;
end

local function isModernQuestStillWatched(questID)
	if not C_QuestLog or not C_QuestLog.GetNumQuestWatches or not C_QuestLog.GetQuestIDForQuestWatch then return nil end
	local ok, count = pcall(C_QuestLog.GetNumQuestWatches);
	if not ok or not isPublicValue(count) or type(count) ~= "number" or count < 0 or count >= math.huge then return nil end
	local incomplete = false;
	for i = 1, count do
		local success, id = pcall(C_QuestLog.GetQuestIDForQuestWatch, i);
		if success and isPublicValue(id) and type(id) == "number" and id > 0 then
			if id == questID then return true end
		else incomplete = true; end
	end
	if incomplete then return nil end
	return false;
end

local function zonePinGuardActive()
	return modernZonePin and (trackingTime() <= modernZonePin.deadline or modernZonePin.combatDeferred);
end

local function noteModernNativeSelection(id)
	-- Observe explicit API calls (including the game's map/log controls)
	-- without replacing the API. Internal automatic changes may not invoke
	-- these hooks, so an unexplained nil is never treated as user intent.
	if modernSelection.internal or not isPublicValue(id) then return end
	if type(id) == "number" and id > 0 and id < math.huge then
		modernSelection.hint = {id=id, time=trackingTime()};
	elseif id == nil or id == 0 then
		modernSelection.hint = {time=trackingTime()};
	end
end
if hooksecurefunc then
	if C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID then
		pcall(hooksecurefunc, C_SuperTrack, "SetSuperTrackedQuestID", noteModernNativeSelection);
	elseif SetSuperTrackedQuestID then
		pcall(hooksecurefunc, "SetSuperTrackedQuestID", noteModernNativeSelection);
	end
	if C_SuperTrack and C_SuperTrack.ClearAllSuperTracked then
		pcall(hooksecurefunc, C_SuperTrack, "ClearAllSuperTracked", function() noteModernNativeSelection(nil); end);
	end
end

local function releaseModernSelection(id, explicit)
	if modernSelection.id == id then modernSelection.id = nil; end
	if modernSelection.recent and modernSelection.recent.id == id then modernSelection.recent = nil; end
	if modernZonePin and modernZonePin.id == id then modernZonePin = nil; end
	if explicit then modernSelection.released = id; end
end

local function beginModernZonePinHold(wanted)
	if not pinModernTrackedQuest then return end
	local now = trackingTime();
	local live = getGameSuperTrackedQuestID();
	local id = wanted or (modernZonePin and modernZonePin.id) or modernSelection.id;
	-- A native auto-selection can happen before either the real-zone
	-- text or the zone event changes. Keep the previous selection in
	-- reserve for that brief ordering gap.
	local recent = modernSelection.recent;
	local hint = modernSelection.hint;
	if not wanted and not modernZonePin then
		if hint and hint.id and hint.id == live and now - hint.time <= 2 and isModernQuestStillWatched(hint.id) ~= false then
			id = hint.id;
		elseif recent and now - recent.time <= 2
			and recent.id ~= modernSelection.released and isModernQuestStillWatched(recent.id) ~= false then
			id = recent.id;
		end
	end
	if not id or id == modernSelection.released then return end
	modernSelection.id = id;
	modernSelection.recent, modernSelection.hint = nil, nil;
	-- Keep a longer zone-settling marker even if the first native
	-- restore succeeds; delayed automatic resets can arrive later.
	if not wanted then modernSelection.zoneUntil = now + 15; end
	modernZonePin = {
		id=id, deadline=now + 6, retryUntil=now + 15, lastLive=live,
		attempts=0, nextRetry=now + 0.15,
		combatDeferred=questItemInCombat() and true or false,
	};
end

local function observeModernTrackingZone()
	-- Watch both real-zone name and map ID, including portals between
	-- same-named areas. Ignore unavailable reads rather than erasing
	-- a previously known zone signature.
	local name, mapID;
	if GetRealZoneText then
		local ok, value = pcall(GetRealZoneText);
		if ok and isPublicValue(value) and type(value) == "string" and value ~= "" then name = string.lower(value); end
	end
	if C_Map and C_Map.GetBestMapForUnit then
		local ok, value = pcall(C_Map.GetBestMapForUnit, "player");
		if ok and isPublicValue(value) and type(value) == "number" and value > 0 then mapID = value; end
	end
	local old = modernObservedTrackingZone;
	if old and ((name and old.name and name ~= old.name) or (mapID and old.map and mapID ~= old.map)) then
		beginModernZonePinHold();
	end
	if name or mapID then modernObservedTrackingZone = {name=name or (old and old.name), map=mapID or (old and old.map)}; end
end

local function getModernSuperTrackedQuestID()
	local live, readable = getGameSuperTrackedQuestID();
	if not pinModernTrackedQuest then return live end
	if modernSelection.released then
		if readable and live ~= modernSelection.released then modernSelection.released = nil;
		elseif live == modernSelection.released then return nil end
	end
	local held = modernZonePin;
	local now = trackingTime();
	local hint = modernSelection.hint;
	local explicit = readable and hint and now - hint.time <= 2 and hint.id == live;
	if hint and (explicit or now - hint.time > 2) then modernSelection.hint = nil; end
	local zoneSettling = modernSelection.zoneUntil and now <= modernSelection.zoneUntil;
	-- The client can issue its own clear-API call late in the loading
	-- sequence. Prefer the chosen quest for the extended zone window.
	if zoneSettling and not live then explicit = false; end
	if held then
		if zonePinGuardActive() then
			if readable then
				if live == held.id then
					held.recovered = true;
				elseif held.recovered then
					held.recovered = false;
					held.attempts, held.nextRetry, held.retryUntil = 0, now + 0.15, now + 15;
				end
				held.lastLive = live;
			end
			return held.id;
		end
		-- A delayed native clear must not silently release a remembered
		-- quest. Once stable, accept a different positive selection or
		-- explicit clear; otherwise retain the existing pin.
		if readable and live == held.id then
			modernZonePin = nil;
			modernSelection.id = live;
			return live;
		elseif readable and (explicit or (not zoneSettling and live and live ~= held.lastLive)) then
			modernZonePin = nil;
		else
			if readable and held.recovered and (not live or zoneSettling) then
				beginModernZonePinHold(held.id);
			elseif readable and zoneSettling then
				held.lastLive = live;
			end
			return held.id;
		end
	end
	local remembered = modernSelection.id;
	if not readable or not live then
		if explicit then
			if remembered then modernSelection.recent = {id=remembered, time=now}; end
			modernSelection.id = nil;
			return nil;
		end
		if remembered then
			beginModernZonePinHold(remembered);
			return remembered;
		end
		return nil;
	end
	if live ~= remembered then
		if remembered and zoneSettling and not explicit then
			beginModernZonePinHold(remembered);
			return remembered;
		end
		if explicit then modernSelection.recent = nil;
		elseif remembered and (not modernSelection.recent or now - modernSelection.recent.time > 2) then
			modernSelection.recent = {id=remembered, time=now};
		end
		modernSelection.id = isModernQuestStillWatched(live) ~= false and live or nil;
	end
	return live;
end

local function setNativeTrackedQuest(id)
	local setter = C_SuperTrack and C_SuperTrack.SetSuperTrackedQuestID or SetSuperTrackedQuestID;
	if type(setter) ~= "function" then return end
	modernSelection.internal = true;
	pcall(setter, id);
	modernSelection.internal = nil;
end

-- Keep the native Quest Log / World Map selection in sync with the
-- replacement tracker. SetSelectedQuest updates the map's quest details
-- context; SetSuperTrackedQuestID updates the map's active tracked quest
-- and navigation POI through Blizzard's normal event flow.
modernSelection.selectQuestForMap = function(questID)
	if not isPublicValue(questID) or type(questID) ~= "number" or questID <= 0 or questID >= math.huge then return end
	if C_QuestLog and type(C_QuestLog.SetSelectedQuest) == "function" then
		pcall(C_QuestLog.SetSelectedQuest, questID);
	elseif type(SelectQuestLogEntry) == "function" then
		local index = trackerAPIValue(C_QuestLog and C_QuestLog.GetLogIndexForQuestID, questID);
		if isPublicValue(index) and type(index) == "number" and index > 0 then pcall(SelectQuestLogEntry, index); end
	end
	setNativeTrackedQuest(questID);
end

modernSelection.isAcceptedQuestInLog = function(questID)
	if not C_QuestLog then return false end
	if type(C_QuestLog.GetLogIndexForQuestID) == "function" then
		local index = trackerAPIValue(C_QuestLog.GetLogIndexForQuestID, questID);
		if validObjectiveCount(index) then return index > 0 end
	end
	if type(C_QuestLog.GetNumQuestLogEntries) == "function" and type(C_QuestLog.GetInfo) == "function" then
		local count = trackerAPIValue(C_QuestLog.GetNumQuestLogEntries);
		if validObjectiveCount(count) then
			for index = 1, count do
				local info = getQuestInfo(index);
				if info and info.questID == questID then return true end
			end
		end
	end
	return false;
end

modernSelection.finishAutoTrackAcceptedQuest = function(questID)
	if not modernSelection.isAcceptedQuestInLog(questID) then return false end
	-- The replacement tracker only renders watched quests. Add the new
	-- quest after it has appeared in the quest log, then wait until the
	-- watch-list snapshot confirms it before selecting and pinning it.
	local watched = isModernQuestStillWatched(questID);
	if watched == false then
		if not C_QuestLog or type(C_QuestLog.AddQuestWatch) ~= "function" then return false end
		pcall(C_QuestLog.AddQuestWatch, questID);
		watched = isModernQuestStillWatched(questID);
	end
	if watched == false then return false end
	modernZonePin = nil;
	modernSelection.id = questID;
	modernSelection.recent = nil;
	modernSelection.hint = nil;
	modernSelection.released = nil;
	modernSelection.zoneUntil = nil;
	modernSelection.selectQuestForMap(questID);
	if updateModernTracker then updateModernTracker(); end
	if pinModernTrackedQuest then syncModernTrackedQuest(); end
	return true;
end

local function autoTrackAcceptedQuest(questID)
	if not autoTrackMostRecentAcceptedQuest or not isPublicValue(questID)
		or type(questID) ~= "number" or questID <= 0 or questID >= math.huge then return end
	-- QUEST_ACCEPTED can arrive before the quest is visible in C_QuestLog.
	-- Queue the newest accepted quest and retry on subsequent frames and
	-- QUEST_LOG_UPDATE instead of silently dropping the one early attempt.
	modernSelection.pendingAutoTrackQuestID = questID;
	modernSelection.pendingAutoTrackElapsed = 0;
	modernSelection.pendingAutoTrackAttempts = 0;
end

modernSelection.processPendingAutoTrackQuest = function(elapsed)
	if not modernSelection.pendingAutoTrackQuestID or not autoTrackMostRecentAcceptedQuest then return end
	modernSelection.pendingAutoTrackElapsed = (modernSelection.pendingAutoTrackElapsed or 0) + (elapsed or 0);
	if modernSelection.pendingAutoTrackElapsed < 0.20 then return end
	modernSelection.pendingAutoTrackElapsed = 0;
	modernSelection.pendingAutoTrackAttempts = (modernSelection.pendingAutoTrackAttempts or 0) + 1;
	local questID = modernSelection.pendingAutoTrackQuestID;
	if modernSelection.finishAutoTrackAcceptedQuest(questID) then
		modernSelection.pendingAutoTrackQuestID, modernSelection.pendingAutoTrackAttempts = nil, nil;
	elseif modernSelection.pendingAutoTrackAttempts >= 50 then
		-- Stop retrying after ten seconds. A full watch list or an
		-- unavailable quest-log entry must not cause an infinite retry.
		modernSelection.pendingAutoTrackQuestID, modernSelection.pendingAutoTrackAttempts = nil, nil;
	end
end

local function maintainModernZonePin()
	local held = modernZonePin;
	if not held or not pinModernTrackedQuest or questItemInCombat() then return end
	local now = trackingTime();
	if now > held.deadline and not held.checkedWatch then
		local watched = isModernQuestStillWatched(held.id);
		if watched == false then releaseModernSelection(held.id); return end
		held.checkedWatch = watched ~= nil;
	end
	-- Six spaced retries over a longer loading window. Do not keep
	-- invoking a rejected waypoint indefinitely, or act during combat.
	if now > held.retryUntil or held.attempts >= 6 or now < held.nextRetry then return end
	local live, readable = getGameSuperTrackedQuestID();
	if not readable or live == held.id then return end
	if not zonePinGuardActive() then
		local hint = modernSelection.hint;
		if (hint and now - hint.time <= 2 and hint.id == live) or (live and live ~= held.lastLive) then return end
	end
	if isModernQuestStillWatched(held.id) == false then return end
	held.attempts = held.attempts + 1;
	held.nextRetry = now + math.min(4, 0.45 * 2 ^ (held.attempts - 1));
	setNativeTrackedQuest(held.id);
end

local function refreshModernTrackedQuestArrow()
	local frame = modernTracker;
	if not frame or not frame.activeQuestArrow then return end
	local arrow = frame.activeQuestArrow;
	local questID = not modernTrackerCollapsed and getModernSuperTrackedQuestID() or nil;
	local row = questID and modernQuestTitleRows[questID] or nil;
	-- A single reusable texture moves to the active quest's current row.
	-- It is in the scrolling content, not an independent clickable frame.
	if row ~= modernTrackedQuestButton then
		arrow:ClearAllPoints();
		if row then
			arrow:SetPoint("TOPLEFT", row, "TOPLEFT", row.ctTrackerArrowOffset, -3);
		end
		modernTrackedQuestButton = row;
	end
	if row then
		if not arrow:IsShown() then arrow:Show(); end
	elseif arrow:IsShown() then
		arrow:Hide();
	end
end

syncModernTrackedQuest = function()
	observeModernTrackingZone();
	maintainModernZonePin();
	-- Rebuild the list only when a different visible quest needs to be
	-- pinned (or the previous pin was cleared). Otherwise just move the
	-- reusable navigation marker; never rebuild on every polling tick.
	if pinModernTrackedQuest and not modernTrackerCollapsed then
		local questID = getModernSuperTrackedQuestID();
		local desired = questID and modernQuestTitleRows[questID] and questID or nil;
		if desired ~= modernPinnedQuestID and updateModernTracker then
			updateModernTracker();
			return;
		end
	end
	refreshModernTrackedQuestArrow();
end

local function validQuestLevel(value)
	return isPublicValue(value) and type(value) == "number" and value > 0 and value < math.huge;
end

local function getModernQuestLevels(info)
	local level = validQuestLevel(info.level) and info.level or nil;
	local difficultyLevel = validQuestLevel(info.difficultyLevel) and info.difficultyLevel or nil;
	if not difficultyLevel and C_QuestLog and C_QuestLog.GetQuestDifficultyLevel then
		local ok, value = pcall(C_QuestLog.GetQuestDifficultyLevel, info.questID);
		if ok and validQuestLevel(value) then difficultyLevel = value; end
	end
	return level or difficultyLevel, difficultyLevel or level;
end

-- Original WoW five-tier quest difficulty colors (RGB), not the
-- quest title's normal gold. Midpoint rounding is used for 8-bit RGB.
local legacyDifficultyColors = {
	red = "|cffff1a1a",
	orange = "|cffff8040",
	yellow = "|cffffff00",
	green = "|cff40bf40",
	gray = "|cff808080",
};

local function getModernPlayerLevel()
	local liveLevel;
	if UnitLevel then
		local ok, value = pcall(UnitLevel, "player");
		if ok and validQuestLevel(value) then liveLevel = value; end
	end
	-- PLAYER_LEVEL_UP may reach addon code before UnitLevel changes.
	if playerLevelFromEvent then
		if not liveLevel or liveLevel < playerLevelFromEvent then return playerLevelFromEvent; end
		playerLevelFromEvent = nil;
	end
	return liveLevel;
end

local function getNativeDifficultyColorCode(level)
	if not GetQuestDifficultyColor then return nil end
	local ok, color = pcall(GetQuestDifficultyColor, level);
	if not ok or not trackerReadableTable(color) then return nil end
	local r, g, b = color.r, color.g, color.b;
	if not (isPublicValue(r) and isPublicValue(g) and isPublicValue(b) and type(r) == "number" and type(g) == "number" and type(b) == "number") then return nil end
	local function byte(v)
		if v ~= v then return 0 end
		return math.floor(math.max(0, math.min(1, v)) * 255 + 0.5);
	end
	return string.format("|cff%02x%02x%02x", byte(r), byte(g), byte(b));
end

-- Use the same trivial boundary as the original difficulty tiers.
-- The older green range is inclusive; the newer trivial range is not.
-- If neither API is available, use a symmetric five-level preview span.
module.getTrackerQuestLevelGradientRange = function()
	if GetQuestGreenRange then
		local ok, range = pcall(GetQuestGreenRange);
		if ok and validQuestLevel(range) then return range + 1 end
	end
	if UnitQuestTrivialLevelRange then
		local ok, range = pcall(UnitQuestTrivialLevelRange, "player");
		if ok and validQuestLevel(range) then return range end
	end
	return 5;
end

local function getModernQuestDifficultyCode(level, playerLevel)
	if not validQuestLevel(level) then return nil end
	if not validQuestLevel(playerLevel) then return getNativeDifficultyColorCode(level); end
	local difference = level - playerLevel;
	local mode = module._modernQuestLevelColorMode;
	if mode == "Gradient" or mode == "Custom Gradient" then
		-- The difficulty palette is NOT quest completion: trivial is
		-- the first stop, equal is the midpoint, +5 or higher is last.
		local range = difference < 0 and module.getTrackerQuestLevelGradientRange() or 5;
		local fraction = math.max(0, math.min(1, 0.5 + difference / (2 * range)));
		local color;
		if mode == "Custom Gradient" then
			color = module.trackerCustomGradientColor(module._modernQuestLevelCustomColors, fraction);
		else
			-- Easy green -> equal yellow -> hard red.
			color = { math.min(1, 2 * fraction), math.min(1, 2 * (1 - fraction)), 0 };
		end
		return string.format("|cff%02x%02x%02x",
			math.floor(color[1] * 255 + 0.5), math.floor(color[2] * 255 + 0.5), math.floor(color[3] * 255 + 0.5));
	end
	-- Preserve the original relative-level thresholds independently of
	-- modern content scaling: +5 red, +3/+4 orange, -2..+2 yellow.
	if difference >= 5 then return legacyDifficultyColors.red end
	if difference >= 3 then return legacyDifficultyColors.orange end
	if difference >= -2 then return legacyDifficultyColors.yellow end
	-- The green/gray boundary varies with character level. Prefer the
	-- client-provided cutoff (legacy or current fixed-level quest API).
	if GetQuestGreenRange then
		local ok, range = pcall(GetQuestGreenRange);
		if ok and validQuestLevel(range) then
			return -difference <= range and legacyDifficultyColors.green or legacyDifficultyColors.gray;
		end
	end
	if UnitQuestTrivialLevelRange then
		local ok, range = pcall(UnitQuestTrivialLevelRange, "player");
		if ok and validQuestLevel(range) then
			return -difference < range and legacyDifficultyColors.green or legacyDifficultyColors.gray;
		end
	end
	-- If a client exposes neither range, use its native difficulty color
	-- rather than inventing a gray cutoff.
	return getNativeDifficultyColorCode(level);
end

-- The options preview uses the real tag renderer, including scaled
-- difficulty and the current character's level. No quest data is changed.
module.getTrackerQuestLevelPreview = function()
	local level = getModernPlayerLevel() or 80;
	local range = module.getTrackerQuestLevelGradientRange();
	local values = { math.max(1, level - range), math.max(1, level - 3), level, level + 3, level + 5 };
	local labels = {};
	for i, value in ipairs(values) do
		local tag = "[" .. value .. "]";
		local code = getModernQuestDifficultyCode(value, level);
		labels[i] = code and (code .. tag .. "|r") or tag;
	end
	return labels;
end

local function getQuestSpecialItem(index, info)
	local getter = GetQuestLogSpecialItemInfo;
	if not getter then return nil end
	local ok, link, icon, charges, showWhenComplete = pcall(getter, index);
	if not ok or not isPublicValue(link) or not isPublicValue(icon) then return nil end
	if type(link) ~= "string" or link == "" or not icon then return nil end
	local itemID = tonumber(link:match("item:(%d+)"));
	if not itemID or itemID <= 0 then return nil end
	-- Finished quests only keep a shortcut when the client explicitly says
	-- to keep it for the turn-in. Do not infer a collectible item from text.
	local complete = false;
	if C_QuestLog and C_QuestLog.IsComplete then
		local success, value = pcall(C_QuestLog.IsComplete, info.questID);
		complete = success and isPublicValue(value) and value == true;
	elseif isPublicValue(info.isComplete) then
		complete = info.isComplete == true or info.isComplete == 1;
	end
	if complete and not (isPublicValue(showWhenComplete) and showWhenComplete == true) then return nil end
	if not isPublicValue(charges) or type(charges) ~= "number" then charges = 0 end
	return { link = link, icon = icon, charges = charges, itemID = itemID };
end

local function showQuestItemTooltip(self)
	local item = self.questItem;
	if not item then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
	if GameTooltip.SetHyperlink then
		GameTooltip:SetHyperlink(item.link);
	else
		GameTooltip:SetText(item.link);
	end
	if GameTooltip.AddLine then
		if self.boundItemID and self:IsVisible() then
			GameTooltip:AddLine("Left-click to use quest item.", 0.85, 0.85, 0.85, true);
		elseif questItemInCombat() then
			GameTooltip:AddLine("Use from your bags or action bar during combat.", 1, 0.82, 0, true);
		else
			GameTooltip:AddLine("Use this item from your bags.", 1, 0.82, 0, true);
		end
	end
	GameTooltip:Show();
end

local function ensureQuestItemOverlay()
	if questItemInCombat() then return questItemOverlayReady end
	if not questItemOverlayAttempted then
		questItemOverlayAttempted = true;
		if not (RegisterAttributeDriver or RegisterStateDriver) then return false end
		questItemOverlay = CreateFrame("Frame", "CT_Core_MidnightQuestItemOverlay", UIParent, "SecureHandlerStateTemplate");
		questItemOverlay:SetAllPoints(UIParent);
		questItemOverlay:EnableMouse(false);
		questItemOverlay:SetFrameStrata("MEDIUM");
		questItemOverlay:SetFrameLevel(modernTracker:GetFrameLevel() + 8);
		questItemCombatOverlay = CreateFrame("Frame", "CT_Core_MidnightCombatQuestItemOverlay", UIParent, "SecureHandlerStateTemplate");
		questItemCombatOverlay:SetAllPoints(UIParent);
		questItemCombatOverlay:EnableMouse(false);
		questItemCombatOverlay:SetFrameStrata("MEDIUM");
		questItemCombatOverlay:SetFrameLevel(modernTracker:GetFrameLevel() + 8);
		questItemCombatOverlay:Hide();
	end
	if not questItemOverlay or not questItemCombatOverlay then return false end
	-- The row layer always hides in combat. The dock appears only
	-- when the tracker itself is configured to hide during combat.
	local condition = hideTrackerInCombat and "[combat] show; hide" or "hide";
	if questItemOverlayReady and questItemOverlayCondition == condition then return true end
	local ok, dockOK;
	if RegisterAttributeDriver then
		ok = pcall(RegisterAttributeDriver, questItemOverlay, "state-visibility", "[combat] hide; show");
		dockOK = pcall(RegisterAttributeDriver, questItemCombatOverlay, "state-visibility", condition);
	elseif RegisterStateDriver then
		ok = pcall(RegisterStateDriver, questItemOverlay, "visibility", "[combat] hide; show");
		dockOK = pcall(RegisterStateDriver, questItemCombatOverlay, "visibility", condition);
	end
	if not ok or not dockOK then
		questItemOverlayReady = false;
		questItemOverlay:Hide();
		questItemCombatOverlay:Hide();
		return false;
	end
	questItemOverlayCondition = condition;
	questItemOverlayReady = true;
	return true;
end

local function acquireQuestItemButton(index, combatDock)
	local pool = combatDock and questItemCombatButtons or questItemButtons;
	local parent = combatDock and questItemCombatOverlay or questItemOverlay;
	local button = pool[index];
	if not button then
		button = CreateFrame("Button", nil, parent, "SecureActionButtonTemplate");
		button:RegisterForClicks("LeftButtonDown", "LeftButtonUp");
		button:SetAttribute("type1", "item");
		button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD");
		button.icon = button:CreateTexture(nil, "ARTWORK");
		button.icon:SetAllPoints(button);
		button.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93);
		button.count = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
		button.count:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -2, 2);
		button:SetScript("OnEnter", showQuestItemTooltip);
		button:SetScript("OnLeave", function() GameTooltip:Hide(); end);
		-- No insecure OnClick handler: only the secure template performs use.
		pool[index] = button;
	end
	return button;
end

local function bindQuestItemButton(button, item)
	if button.boundItemID ~= item.itemID then
		button:SetAttribute("item1", "item:" .. item.itemID);
		button.boundItemID = item.itemID;
	end
	button.questItem = item;
	if button.displayIcon ~= item.icon then
		button.icon:SetTexture(item.icon);
		button.displayIcon = item.icon;
	end
	if button.displayCharges ~= item.charges then
		button.count:SetText(item.charges > 0 and tostring(item.charges) or "");
		button.displayCharges = item.charges;
	end
end

local function setQuestItemButtonHidden(button)
	if button:IsShown() then button:Hide(); end
end

local function setQuestItemRowArtVisible(index, shown)
	local visual = questItemVisuals[index];
	if not visual then return end
	if shown then visual.icon:Show(); visual.count:Show();
	else visual.icon:Hide(); visual.count:Hide(); end
end

local function hideTrackerQuestItemButtons()
	for i, button in ipairs(questItemButtons) do
		setQuestItemButtonHidden(button);
		setQuestItemRowArtVisible(i, true);
	end
end

local function hideQuestItemButtons()
	if questItemInCombat() then return end
	hideTrackerQuestItemButtons();
	for _, button in ipairs(questItemCombatButtons) do setQuestItemButtonHidden(button); end
	questItemCombatDockExtent = 0;
end

local function syncQuestItemCombatButtons()
	-- Every watched quest-item shortcut is prebound, even when its
	-- row is currently outside the scroll viewport. The dock follows
	-- logical quest priority, including the upward tracker layout.
	local count = hideTrackerInCombat and #questItemRows or 0;
	local layout = combatDockLayout;
	if not layout then count = 0; end
	local scale = layout and layout.scale or 1;
	local size, gap = QUEST_ITEM_SIZE * scale, 6 * scale;
	local width = layout and layout.width or size;
	local columns = math.max(1, math.floor((width + gap) / (size + gap)));
	local point = layout and layout.upward and "BOTTOM" or "TOP";
	questItemCombatDockExtent = count > 0 and (math.ceil(count / columns) * (size + gap) - gap) or 0;
	for i = 1, count do
		local source = growModernTrackerUpward and count - i + 1 or i;
		local button = acquireQuestItemButton(i, true);
		bindQuestItemButton(button, questItemRows[source].item);
		local rowIndex = math.floor((i - 1) / columns);
		local column = (i - 1) % columns;
		local rowCount = math.min(columns, count - rowIndex * columns);
		local x = layout.right - width / 2 + (column - (rowCount - 1) / 2) * (size + gap);
		local y = layout.edge + (layout.upward and 1 or -1) * rowIndex * (size + gap);
		if button.overlayX ~= x or button.overlayY ~= y or button.overlaySize ~= size or button.overlayPoint ~= point then
			button:SetSize(size, size);
			button:ClearAllPoints();
			button:SetPoint(point, UIParent, "BOTTOMLEFT", x, y);
			button.overlayX, button.overlayY, button.overlaySize, button.overlayPoint = x, y, size, point;
		end
		if not button:IsShown() then button:Show(); end
	end
	for i = count + 1, #questItemCombatButtons do
		local button = questItemCombatButtons[i];
		setQuestItemButtonHidden(button);
		if button.boundItemID then
			button:SetAttribute("item1", nil);
			button.boundItemID, button.questItem = nil, nil;
		end
	end
end

local function syncQuestItemButtons()
	-- Protected positions, attributes and visibility never change from
	-- ordinary Lua during lockdown, including option edits and scrolling.
	if questItemInCombat() then return end
	local frame = modernTracker;
	-- Progress-only quests need the same position snapshot, even when no
	-- secure item buttons exist. Never change it during combat.
	if frame and frame:IsVisible() then captureCombatDockLayout(frame); end
	if not frame or not frame:IsVisible() or modernTrackerCollapsed or not frame.scroll:IsVisible() or #questItemRows == 0 then
		hideQuestItemButtons();
		return;
	end
	if not ensureQuestItemOverlay() then hideQuestItemButtons(); return end
	syncQuestItemCombatButtons();
	local scroll = frame.scroll;
	local left, top, bottom, right = scroll:GetLeft(), scroll:GetTop(), scroll:GetBottom(), scroll:GetRight();
	if not left or not top or not bottom or not right then hideTrackerQuestItemButtons(); return end
	local scrollOffset = scroll:GetVerticalScroll() or 0;
	local scale = scroll:GetEffectiveScale() / UIParent:GetEffectiveScale();
	local parentLeft, parentBottom = UIParent:GetLeft() or 0, UIParent:GetBottom() or 0;
	for i, row in ipairs(questItemRows) do
		local itemLeft = row.side == 1 and (left + 4) or (left + frame.content:GetWidth() - QUEST_ITEM_SIZE - 4);
		-- In upward mode a short list is bottom-aligned in the viewport.
		-- Keep the independent secure click target on the visible item art.
		local itemTop = top + scrollOffset - row.y - (frame.ctTrackerContentTopPadding or 0);
		local button = acquireQuestItemButton(i);
		-- Don't leave invisible click targets over the header, outside the
		-- scroll viewport or on another quest when the list is scrolled.
		if itemTop <= top + 0.5 and itemTop - QUEST_ITEM_SIZE >= bottom - 0.5 and itemLeft >= left - 0.5 and itemLeft + QUEST_ITEM_SIZE <= right + 0.5 then
			local x, y, size = itemLeft * scale - parentLeft, itemTop * scale - parentBottom, QUEST_ITEM_SIZE * scale;
			bindQuestItemButton(button, row.item);
			if button.overlayX ~= x or button.overlayY ~= y or button.overlaySize ~= size then
				button:SetSize(size, size);
				button:ClearAllPoints();
				button:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x, y);
				button.overlayX, button.overlayY, button.overlaySize = x, y, size;
			end
			if not button:IsShown() then button:Show(); end
			-- Only one copy of the art is rendered for a fully visible row.
			setQuestItemRowArtVisible(i, false);
		elseif button then
			setQuestItemButtonHidden(button);
			setQuestItemRowArtVisible(i, true);
		end
	end
	for i = #questItemRows + 1, #questItemButtons do
		local button = questItemButtons[i];
		setQuestItemButtonHidden(button);
		if button.boundItemID then
			button:SetAttribute("item1", nil);
			button.boundItemID, button.questItem = nil, nil;
		end
	end
end

local function addQuestItemVisual(frame, item, y)
	local index = #questItemRows + 1;
	local iconFrame = questItemVisuals[index];
	if not iconFrame then
		iconFrame = CreateFrame("Frame", nil, frame.content);
		iconFrame:SetSize(QUEST_ITEM_SIZE, QUEST_ITEM_SIZE);
		iconFrame:EnableMouse(true);
		iconFrame.icon = iconFrame:CreateTexture(nil, "ARTWORK");
		iconFrame.icon:SetAllPoints(iconFrame);
		iconFrame.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93);
		iconFrame.count = iconFrame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
		iconFrame.count:SetPoint("BOTTOMRIGHT", iconFrame, "BOTTOMRIGHT", -2, 2);
		iconFrame:SetScript("OnEnter", showQuestItemTooltip);
		iconFrame:SetScript("OnLeave", function() GameTooltip:Hide(); end);
		questItemVisuals[index] = iconFrame;
	end
	iconFrame.questItem = item;
	iconFrame:ClearAllPoints();
	if modernQuestItemSide == 1 then
		iconFrame:SetPoint("TOPLEFT", frame.content, "TOPLEFT", 4, -y);
	else
		iconFrame:SetPoint("TOPRIGHT", frame.content, "TOPRIGHT", -4, -y);
	end
	iconFrame.icon:SetTexture(item.icon);
	iconFrame.count:SetText(item.charges > 0 and tostring(item.charges) or "");
	iconFrame.icon:SetDesaturated(questItemInCombat() and true or false);
	setQuestItemRowArtVisible(index, true);
	iconFrame:Show();
	questItemRows[index] = { item = item, y = y, side = modernQuestItemSide };
end

local function applyModernTrackerBorder()
	local frame = modernTracker;
	if not frame then return end
	-- Defer native frame styling until combat ends.
	if isModernCombatActive() then return end
	frame:SetBackdropBorderColor(0.45, 0.45, 0.45, hideModernTrackerBorder and 0 or 0.9);
end

local function applyModernTrackerBackdrop()
	local frame = modernTracker;
	local texture = frame and frame.backgroundTexture;
	if not texture then return end
	applyModernTrackerBorder();
	local path, useSolidColor, r, g, b = "Interface\\Buttons\\WHITE8X8", true;
	if module.resolveModernTrackerBackground then
		path, useSolidColor, r, g, b = module.resolveModernTrackerBackground(modernTrackerBackgroundName);
	end
	-- Fall back safely if the saved shared-media provider is not loaded.
	if not path then
		path, useSolidColor = "Interface\\Buttons\\WHITE8X8", true;
	end
	if frame.ctTrackerBackgroundPath ~= path then
		if type(path) == "string" and texture.SetAtlas
			and type(trackerAPIValue(C_Texture and C_Texture.GetAtlasInfo, path)) == "table" then
			texture:SetAtlas(path, false);
		else
			texture:SetTexture(path);
			texture:SetTexCoord(0, 1, 0, 1);
		end
		if texture.SetHorizTile then texture:SetHorizTile(false); end
		if texture.SetVertTile then texture:SetVertTile(false); end
		frame.ctTrackerBackgroundPath = path;
	end
	if useSolidColor then
		r, g, b = modernTrackerBackdrop[1], modernTrackerBackdrop[2], modernTrackerBackdrop[3];
	end
	texture:SetVertexColor(r or 1, g or 1, b or 1, modernTrackerBackdrop[4]);
end

-- Capture the actual screen edge before changing the growth anchor.
-- Both modes keep the same rectangle on switching direction if possible;
-- subsequent height changes, collapse and expansion keep that edge fixed.
local function setModernTrackerGrowthAnchor(frame, upward)
	local right = frame:GetRight();
	local edge;
	if upward then edge = frame:GetBottom(); else edge = frame:GetTop(); end
	if right and edge then
		local scale = frame:GetEffectiveScale() / UIParent:GetEffectiveScale();
		local x = right * scale - (UIParent:GetLeft() or 0);
		local y = edge * scale - (UIParent:GetBottom() or 0);
		frame:ClearAllPoints();
		frame:SetPoint(upward and "BOTTOMRIGHT" or "TOPRIGHT", UIParent, "BOTTOMLEFT", x, y);
	else
		-- Geometry may not be available on the very first login frame.
		-- Preserve the default position rather than moving to the corner.
		local h = frame:GetHeight() or modernTrackerHeight;
		frame:ClearAllPoints();
		frame:SetPoint(upward and "BOTTOMRIGHT" or "TOPRIGHT", UIParent, "TOPRIGHT", -45, -180 - (upward and h or 0));
	end
end

local function applyModernTrackerGrowth(frame)
	if frame.ctTrackerGrowsUp == growModernTrackerUpward then return false end
	local up = growModernTrackerUpward;
	setModernTrackerGrowthAnchor(frame, up);
	frame.ctTrackerGrowsUp = up;
	frame.title:ClearAllPoints();
	frame.collapseAllCheck:ClearAllPoints();
	frame.scroll:ClearAllPoints();
	frame.content:ClearAllPoints();
	if up then
		frame.title:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 12, 10);
		frame.collapseAllCheck:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -8, 7);
		frame.scroll:SetPoint("BOTTOMLEFT", frame.title, "TOPLEFT", 0, 8);
		frame.scroll:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -28, -10);
		frame.content:SetPoint("BOTTOMLEFT", frame.scrollContent, "BOTTOMLEFT", 0, 0);
	else
		frame.title:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -10);
		frame.collapseAllCheck:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -7);
		frame.scroll:SetPoint("TOPLEFT", frame.title, "BOTTOMLEFT", 0, -8);
		frame.scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -28, 10);
		frame.content:SetPoint("TOPLEFT", frame.scrollContent, "TOPLEFT", 0, 0);
	end
	return true;
end

local function createModernTracker()
	if modernTracker or not UIParent then return modernTracker end
	local blizzard = getModernObjectiveTracker();
	local frame = CreateFrame("Frame", "CT_Core_MidnightObjectivesTracker", UIParent, "BackdropTemplate");
	modernTracker = frame;
	frame.ctTrackerGrowsUp = false;
	-- Establish geometry before converting the default anchor, including
	-- a fresh login where the upward option is already saved.
	frame:SetSize(math.max(180, math.min(600, tonumber(modernTrackerWidth) or 300)),
		math.max(160, math.min(1600, tonumber(modernTrackerHeight) or 420)));
	frame:SetFrameStrata("MEDIUM");
	-- The tracker can be unlocked and dragged freely.  Screen clamping is
	-- deliberately off by default so users can place it partly or fully
	-- beyond the screen edges if desired.
	frame:SetClampedToScreen(modernTrackerClamped);
	frame:SetMovable(true);
	frame:EnableMouse(not modernTrackerLocked);
	frame:RegisterForDrag("LeftButton");
	frame:SetScript("OnDragStart", function(self)
		if not modernTrackerLocked then self:StartMoving(); end
	end);
	frame:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing();
		-- WoW chooses a new anchor after dragging. Restore the correct
		-- growth edge without changing the window's new position.
		setModernTrackerGrowthAnchor(self, self.ctTrackerGrowsUp);
		syncQuestItemButtons();
	end);
	frame:SetBackdrop({
		edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
		edgeSize = 12,
		insets = { left = 3, right = 3, top = 3, bottom = 3 },
	});
	local background = frame:CreateTexture(nil, "BACKGROUND", nil, -1);
	background:SetPoint("TOPLEFT", frame, "TOPLEFT", 3, -3);
	background:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -3, 3);
	frame.backgroundTexture = background;
	applyModernTrackerBackdrop();
	-- Other addon code and quest refreshes may try to show the frame while the
	-- combat-hide option is active. Enforce the visibility rule at the frame
	-- itself, not only in the refresh routine.
	frame:SetScript("OnShow", function(self)
		if hideTrackerInCombat and isModernCombatActive() then
			if not combatVisibilityCaptured then
				trackerWasShownBeforeCombat = true;
				combatVisibilityCaptured = true;
			end
			self:Hide();
		end
	end);

	local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge");
	title:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -10);
	title:SetText("Objectives");
	frame.title = title;

	-- Tracker-wide disclosure, independent of quest collapse states.
	local trackerToggle = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate");
	trackerToggle:SetSize(24, 22);
	trackerToggle:SetPoint("LEFT", title, "RIGHT", 8, 0);
	trackerToggle:SetText("-");
	trackerToggle:SetScript("OnClick", function()
		if not showModernTrackerToggle then return end
		modernTrackerCollapsed = not modernTrackerCollapsed;
		updateModernTracker();
	end);
	trackerToggle:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
		GameTooltip:SetText(modernTrackerCollapsed and "Expand tracker" or "Collapse tracker");
		GameTooltip:Show();
	end);
	trackerToggle:SetScript("OnLeave", function() GameTooltip:Hide(); end);
	frame.trackerToggle = trackerToggle;

	-- Title-bar checkbox controls every quest at once: unchecked expands all,
	-- checked collapses all. Individual quest disclosure buttons remain available.
	local collapseAllCheck = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate");
	collapseAllCheck:SetSize(22, 22);
	collapseAllCheck:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -7);
	local collapseAllLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
	collapseAllLabel:SetPoint("RIGHT", collapseAllCheck, "LEFT", -2, 0);
	collapseAllLabel:SetText("Collapse quests");
	collapseAllCheck:SetScript("OnClick", function(self)
		if not showModernCollapseQuests then return end
		local collapse = self:GetChecked() and true or false;
		local numEntries = trackerAPIValue(C_QuestLog and C_QuestLog.GetNumQuestLogEntries);
		if not validObjectiveCount(numEntries) then
			-- The checkbox toggled before its callback. Keep the last
			-- displayed state when we cannot read the log safely.
			self:SetChecked(not collapse);
			return;
		end
		if not collapse then
			-- Expand all even if a formerly collapsed quest is temporarily
			-- absent or restricted in the current quest-log snapshot.
			wipe(modernQuestCollapsed);
		else
			for questID in pairs(modernQuestTitleRows) do modernQuestCollapsed[questID] = true; end
			for questIndex = 1, numEntries do
				local info = getQuestInfo(questIndex);
				if info then modernQuestCollapsed[info.questID] = true; end
			end
		end
		updateModernTracker();
	end);
	collapseAllCheck:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
		GameTooltip:SetText(self:GetChecked() and "Expand quests" or "Collapse quests");
		GameTooltip:Show();
	end);
	collapseAllCheck:SetScript("OnLeave", function() GameTooltip:Hide(); end);
	frame.collapseAllCheck = collapseAllCheck;
	frame.collapseAllLabel = collapseAllLabel;

	local scroll = CreateFrame("ScrollFrame", "CT_Core_MidnightObjectivesScroll", frame, "UIPanelScrollFrameTemplate");
	scroll:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8);
	scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -28, 10);
	-- A scroll-child wrapper lets a short upward list align to the
	-- bottom without changing any quest text or item anchor within it.
	local scrollContent = CreateFrame("Frame", nil, scroll);
	scrollContent:SetSize(1, 1);
	scroll:SetScrollChild(scrollContent);
	local content = CreateFrame("Frame", nil, scrollContent);
	content:SetSize(1, 1);
	content:SetPoint("TOPLEFT", scrollContent, "TOPLEFT", 0, 0);
	frame.scroll = scroll;
	frame.scrollContent = scrollContent;
	frame.content = content;
	local activeQuestArrow = content:CreateTexture(nil, "OVERLAY");
	activeQuestArrow:SetSize(QUEST_TRACK_ARROW_SIZE, QUEST_TRACK_ARROW_SIZE);
	activeQuestArrow:SetTexture(QUEST_TRACK_ARROW_TEXTURE);
	activeQuestArrow:Hide();
	frame.activeQuestArrow = activeQuestArrow;

	-- Follow the movable tracker and its scroll position without ever
	-- anchoring secure controls to these ordinary frames.
	frame:HookScript("OnHide", hideQuestItemButtons);
	scroll:HookScript("OnVerticalScroll", syncQuestItemButtons);
	local itemSyncElapsed = 0;
	local trackedQuestElapsed = 0;
	frame:SetScript("OnUpdate", function(self, elapsed)
		-- Check the game's active quest, including selections made in the
		-- map/quest log. Only a changed pin needs a quest-row rebuild.
		trackedQuestElapsed = trackedQuestElapsed + elapsed;
		if trackedQuestElapsed >= 0.15 then
			trackedQuestElapsed = 0;
			syncModernTrackedQuest();
		end
		-- No item rows means there are no secure click targets to reposition.
		if #questItemRows > 0 then
			itemSyncElapsed = itemSyncElapsed + elapsed;
			if itemSyncElapsed >= 0.05 then
				itemSyncElapsed = 0;
				syncQuestItemButtons();
			end
		else
			itemSyncElapsed = 0;
		end
	end);

	if blizzard then
		local point, relativeTo, relativePoint, x, y = blizzard:GetPoint(1);
		if point then
			if relativeTo == blizzard then relativeTo = UIParent end
			frame:SetPoint(point, relativeTo or UIParent, relativePoint or point, x or 0, y or 0);
		else
			frame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -45, -180);
		end
		suppressBlizzardTracker();
	else
		frame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -45, -180);
	end
	return frame;
end

-- Set only this FontString, preserving its inherited font face and flags.
-- Do not change shared GameFont objects used by other addons or the UI.
module.setTrackerFontSize = function(region, pointSize)
	if not pointSize or not region.GetFont or not region.SetFont then return end
	local font, size, flags = region:GetFont();
	if type(font) == "string" and type(size) == "number" and size > 0 and size ~= pointSize then
		region:SetFont(font, pointSize, flags or "");
	end
end

-- The free lists are bounded by the largest simultaneously rendered
-- set of each row type, rather than the number of tracker refreshes.
function modernTrackerRowPool.take(key)
	local free = modernTrackerRowPool.free[key];
	if free and #free > 0 then return table.remove(free) end
end

function modernTrackerRowPool.activate(row, key)
	row.ctTrackerPoolKey = key;
	modernTrackerRows[#modernTrackerRows + 1] = row;
	return row;
end

function modernTrackerRowPool.text(parent, key, font)
	local fs = modernTrackerRowPool.take(key);
	if not fs then fs = parent:CreateFontString(nil, "OVERLAY", font); end
	return modernTrackerRowPool.activate(fs, key);
end

function modernTrackerRowPool.releaseAll()
	-- Release in reverse render order so the next LIFO acquire normally
	-- returns the same slot for an unchanged list.
	for i = #modernTrackerRows, 1, -1 do
		local row = modernTrackerRows[i];
		if row.ctTrackerPoolKey == "quest" then
			-- A reused title may represent a different quest next time.
			-- Dismiss only this row's tooltip and invalidate click data.
			if GameTooltip.GetOwner and GameTooltip:GetOwner() == row then GameTooltip:Hide(); end
			row.ctQuestID = nil;
			row.ctTrackerArrowOffset = nil;
			row.header:SetText("");
			row.header:Hide();
			if row.disclosure then
				row.disclosure:Hide();
				row.disclosure.label:SetText("");
			end
		else
			row:SetText("");
		end
		row:Hide();
		row:ClearAllPoints();
		local key = row.ctTrackerPoolKey;
		local free = modernTrackerRowPool.free[key];
		if not free then
			free = {};
			modernTrackerRowPool.free[key] = free;
		end
		free[#free + 1] = row;
	end
	wipe(modernTrackerRows);
end

local function addTrackerText(parent, text, y, font, r, g, b, leftInset, rightInset, pointSize)
	font = font or "GameFontHighlightSmall";
	-- Text templates are separate pools: body, zone and empty-state
	-- labels cannot inherit one another's color or font sizing.
	local fs = modernTrackerRowPool.text(parent, "text:" .. font, font);
	fs:SetPoint("TOPLEFT", parent, "TOPLEFT", 2 + (leftInset or 0), -y);
	fs:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -4 - (rightInset or 0), -y);
	fs:SetJustifyH("LEFT");
	fs:SetJustifyV("TOP");
	fs:SetWordWrap(true);
	module.setTrackerFontSize(fs, pointSize);
	fs:SetText(text or "");
	if r then fs:SetTextColor(r, g, b); end
	fs:Show();
	return fs;
end

-- WoW exposes progress-bar quests as a distinct objective type. Do not
-- add bars to ordinary collection/kill objectives just because they have
-- numeric counts. Support both the string and newer enum form.
local function isProgressBarType(value)
	if not isPublicValue(value) then return false end
	if type(value) == "string" then
		return string.lower(value):gsub("[%s_%-]", "") == "progressbar";
	end
	local objectiveTypes = Enum and Enum.QuestObjectiveType;
	local progressType = objectiveTypes and (objectiveTypes.ProgressBar or objectiveTypes.Progressbar);
	return type(value) == "number" and progressType ~= nil and value == progressType;
end

local function isProgressBarObjective(objective)
	return trackerReadableTable(objective)
		and (isProgressBarType(objective.type) or isProgressBarType(objective.objectiveType));
end

local function trackerObjectiveText(objective)
	if not trackerReadableTable(objective) then return "" end
	local text = objective.text;
	if isPublicValue(text) and type(text) == "string" then return text end
	return "";
end

local function getTrackerProgressPercent(questID, finished, required, fulfilled)
	if finished then return 100 end
	-- The game's dedicated API is authoritative: a bar objective can
	-- report 0/1 in the objective list even while its bar is partially full.
	local getPercent = GetQuestProgressBarPercent or (C_QuestLog and C_QuestLog.GetQuestProgressBarPercent);
	if type(getPercent) == "function" then
		local ok, percent = pcall(getPercent, questID);
		if ok and validObjectiveCount(percent) then return math.min(100, percent) end
	end
	-- Use public counts only when they actually express progress, not
	-- the binary unfinished 0/1 flag. Missing/restricted data is unknown.
	if validObjectiveCount(required) and required > 0 and validObjectiveCount(fulfilled)
		and (required > 1 or fulfilled >= required) then
		return math.min(1, fulfilled / required) * 100;
	end
end

-- One continuous, piecewise-linear RGB palette for both custom modes.
-- A bullet samples the same point that the progress bar's leading edge
-- would reach at that completion percentage (with independent swatches).
module.trackerCustomGradientColor = function(colors, fraction)
	local t = math.max(0, math.min(1, tonumber(fraction) or 0)) * 3;
	local index = math.min(3, math.floor(t) + 1);
	local blend = t - (index - 1);
	local first, second = colors[index], colors[index + 1];
	return {
		first[1] + (second[1] - first[1]) * blend,
		first[2] + (second[2] - first[2]) * blend,
		first[3] + (second[3] - first[3]) * blend,
	};
end

local function trackerBulletWidth()
	return math.max(14, math.ceil(modernObjectiveBulletSize * 22 / 24));
end

-- Both the tracker and the independent combat dock share the same
-- native StatusBar artwork, percentage label and completion colors.
local function createTrackerProgressBar(parent)
	local bar = CreateFrame("StatusBar", nil, parent);
	bar:SetHeight(16);
	bar:SetMinMaxValues(0, 100);
	bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8");
	bar:EnableMouse(false);
	local track = bar:CreateTexture(nil, "BACKGROUND", nil, -1);
	track:SetPoint("TOPLEFT", bar, "TOPLEFT", -1, 1);
	track:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 1, -1);
	track:SetColorTexture(0.10, 0.11, 0.12, 0.95);
	-- Three adjacent linear-gradient textures provide four smooth color
	-- stops. Their visible widths are clipped mathematically to quest progress.
	bar.customGradientSegments = {};
	for i = 1, 3 do
		local segment = bar:CreateTexture(nil, "ARTWORK", nil, 1);
		-- A white texture lets the native gradient tint every pixel, not
		-- just the region as a single averaged color.
		segment:SetTexture("Interface\\Buttons\\WHITE8X8");
		if segment.SetSnapToPixelGrid then segment:SetSnapToPixelGrid(false); end
		if segment.SetTexelSnappingBias then segment:SetTexelSnappingBias(0); end
		segment:Hide();
		bar.customGradientSegments[i] = segment;
	end
	local label = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
	label:SetPoint("CENTER", bar, "CENTER", 0, 0);
	label:SetTextColor(1, 1, 1);
	if label.SetShadowColor then label:SetShadowColor(0, 0, 0, 1); end
	if label.SetShadowOffset then label:SetShadowOffset(1, -1); end
	bar.progressLabel = label;
	return bar;
end

local function setTrackerProgressBarPercent(bar, percent)
	local fraction = percent and math.max(0, math.min(1, percent / 100)) or 0;
	local statusTexture = bar.GetStatusBarTexture and bar:GetStatusBarTexture();
	local custom = module._modernProgressBarColorMode == "Custom Gradient";
	local firstSegment = bar.customGradientSegments and bar.customGradientSegments[1];
	-- Midnight uses Texture:SetGradient(direction, ColorMixin, ColorMixin).
	-- SetGradientAlpha was merged into that API; keep it only for older
	-- clients. Never substitute three flat blocks for a smooth gradient.
	local nativeGradient = firstSegment and type(firstSegment.SetGradient) == "function" and type(CreateColor) == "function";
	local legacyGradient = firstSegment and type(firstSegment.SetGradientAlpha) == "function";
	if custom and (nativeGradient or legacyGradient) then
		if statusTexture then statusTexture:SetAlpha(0); end
		local width = bar:GetWidth() or 0;
		for i = 1, 3 do
			local segment = bar.customGradientSegments and bar.customGradientSegments[i];
			local segmentStart, segmentEnd = (i - 1) / 3, i / 3;
			local visibleEnd = math.min(fraction, segmentEnd);
			if segment and width > 0 and visibleEnd > segmentStart then
				local first = module.trackerCustomGradientColor(module._modernProgressBarCustomColors, segmentStart);
				local last = module.trackerCustomGradientColor(module._modernProgressBarCustomColors, visibleEnd);
				segment:ClearAllPoints();
				segment:SetPoint("TOPLEFT", bar, "TOPLEFT", width * segmentStart, 0);
				-- Adjacent segments share their exact boundary coordinate so
				-- resizing or partial progress cannot introduce a visible seam.
				segment:SetPoint("BOTTOMRIGHT", bar, "BOTTOMLEFT", width * visibleEnd, 0);
				if nativeGradient then
					segment:SetGradient("HORIZONTAL",
						CreateColor(first[1], first[2], first[3], 1),
						CreateColor(last[1], last[2], last[3], 1));
				else
					segment:SetGradientAlpha("HORIZONTAL", first[1], first[2], first[3], 1, last[1], last[2], last[3], 1);
				end
				segment:Show();
			elseif segment then
				segment:Hide();
			end
		end
	else
		if statusTexture then statusTexture:SetAlpha(1); end
		for i = 1, 3 do
			local segment = bar.customGradientSegments and bar.customGradientSegments[i];
			if segment then segment:Hide(); end
		end
		if custom then
			-- Defensive fallback only for clients exposing neither gradient
			-- API: keep a readable native bar in the chosen palette.
			local color = module.trackerCustomGradientColor(module._modernProgressBarCustomColors, fraction);
			bar:SetStatusBarColor(color[1], color[2], color[3], 1);
		elseif fraction >= 1 then
			bar:SetStatusBarColor(0, 1, 0, 1);
		elseif module._modernProgressBarColorMode == "Gradient" then
			-- Preserve the original red -> yellow -> green gradient exactly.
			bar:SetStatusBarColor(math.min(1, 2 * (1 - fraction)), math.min(1, 2 * fraction), 0, 1);
		else
			-- Default uses a single gold fill until the objective is complete.
			bar:SetStatusBarColor(1, 0.82, 0, 1);
		end
	end
	bar:SetValue(percent or 0);
	bar.progressLabel:SetText(percent ~= nil and (math.floor(percent) .. "%") or "—");
end

-- Reuse the real StatusBar renderer for options sample bars without
-- inserting them into the tracker or combat dock's live quest pools.
module.createTrackerProgressPreviewBar = createTrackerProgressBar;
module.setTrackerProgressPreviewPercent = setTrackerProgressBarPercent;

local function addTrackerProgressBar(parent, y, percent, leftInset, rightInset, questID, questTitle, objectiveIndex)
	modernProgressBarCount = modernProgressBarCount + 1;
	local bar = modernProgressBars[modernProgressBarCount];
	if not bar then
		bar = createTrackerProgressBar(parent);
		modernProgressBars[modernProgressBarCount] = bar;
	end
	bar.ctQuestID, bar.ctQuestTitle, bar.ctObjectiveIndex = questID, questTitle, objectiveIndex;
	local padding = module._modernQuestTextPadding;
	-- At zero padding, reserve one point for the bar outline above the fill.
	local topInset = math.max(0, 1 - padding);
	bar:ClearAllPoints();
	bar:SetPoint("TOPLEFT", parent, "TOPLEFT", 2 + (leftInset or 0) + trackerBulletWidth(), -y - topInset);
	bar:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -4 - (rightInset or 0), -y - topInset);
	setTrackerProgressBarPercent(bar, percent);
	bar:Show();
	-- Keep the full 16-point bar and reserve its outline at every setting.
	return 16 + topInset + math.max(2, 1 + padding);
end

-- Options previews use exactly the same font size and color calculation
-- as the tracker. The caller resets reused preview markers to white.
module.styleTrackerObjectiveBullet = function(marker, finished, progress)
	module.setTrackerFontSize(marker, modernObjectiveBulletSize);
	if module._modernObjectiveBulletColorMode == "Custom Gradient" then
		-- A bullet is a FontString (not a bar texture), so sample the
		-- native bar's exact linear color curve and tint the whole dot.
		-- Completion always samples the last stop; unknown progress
		-- keeps the normal white font instead of assuming 0%.
		if finished or progress ~= nil then
			local color = module.trackerCustomGradientColor(module._modernObjectiveBulletCustomColors, finished and 1 or progress);
			marker:SetTextColor(color[1], color[2], color[3]);
		end
	elseif finished or (progress ~= nil and progress >= 1) then
		marker:SetTextColor(0, 1, 0);
	elseif progress ~= nil and module._modernObjectiveBulletColorMode == "Gradient" then
		-- Preserve the original red -> yellow -> green gradient exactly.
		local fraction = math.max(0, math.min(1, progress));
		marker:SetTextColor(math.min(1, 2 * (1 - fraction)), math.min(1, 2 * fraction), 0);
	end
	-- Default mode leaves incomplete markers in their normal white font
	-- color. Unknown progress also stays white until completion in either mode.
end

local function addTrackerObjective(parent, text, y, finished, leftInset, rightInset, progress)
	-- Reserve horizontal space for the independently sized marker and
	-- preserve the quest-item insets.
	local bulletWidth = trackerBulletWidth();
	local objectiveFont = "GameFontHighlightSmall";
	local marker = modernTrackerRowPool.text(parent, "bullet", objectiveFont);
	-- Completed/gradient bullets previously used different colors. Reset
	-- before applying current progress so an incomplete/unknown row is white.
	marker:SetTextColor(1, 1, 1);
	marker:SetPoint("TOPLEFT", parent, "TOPLEFT", 2 + (leftInset or 0), -y);
	-- Temporarily allow enough width to measure the objective line font
	-- even when the actual marker is much smaller than the text.
	marker:SetWidth(math.max(bulletWidth, module._modernObjectiveTextSize));
	marker:SetJustifyH("CENTER");
	marker:SetJustifyV("TOP");
	marker:SetWordWrap(false);
	marker:SetText("•");
	module.setTrackerFontSize(marker, module._modernObjectiveTextSize);
	local normalHeight = marker:GetStringHeight();
	marker:SetWidth(bulletWidth);
	module.styleTrackerObjectiveBullet(marker, finished, progress);
	-- Center the first line of body text beside the larger bullet.
	-- Include the text offset in the row height so wrapped objectives
	-- and neighboring bullets never overlap.
	local markerHeight = marker:GetStringHeight();
	local textOffset = math.max(0, (markerHeight - normalHeight) / 2);
	local markerOffset = math.max(0, (normalHeight - markerHeight) / 2);
	if markerOffset > 0 then
		marker:ClearAllPoints();
		marker:SetPoint("TOPLEFT", parent, "TOPLEFT", 2 + (leftInset or 0), -y - markerOffset);
	end
	local line = addTrackerText(parent, text, y + textOffset, objectiveFont, nil, nil, nil, (leftInset or 0) + bulletWidth, rightInset, module._modernObjectiveTextSize);
	marker:Show();
	local padding = module._modernQuestTextPadding;
	return math.max(14, markerOffset + markerHeight + padding, textOffset + line:GetStringHeight() + padding);
end

local function trackerZoneName(value)
	if isPublicValue(value) and type(value) == "string" and value ~= "" then return value end
end

-- Resolve local micro/dungeon maps to their enclosing zone where possible.
-- Do not use the continent/world parent as if all its quests were local.
-- Cache results only for this refresh, so phasing and newly loaded maps
-- are handled without retaining stale quest locations.
local function resolveTrackerZone(mapID, cache)
	if not mapID then return nil, nil end
	local cached = cache[mapID];
	if cached then return cached.id, cached.name end
	local originalName, originalType;
	local zoneType = (Enum and Enum.UIMapType and Enum.UIMapType.Zone) or 3;
	local seen = {};
	local cursor = mapID;
	for depth = 1, 20 do
		if not cursor or seen[cursor] then break end
		seen[cursor] = true;
		local info = trackerAPIValue(C_Map and C_Map.GetMapInfo, cursor);
		if type(info) ~= "table" then break end
		local mapType = isPublicValue(info.mapType) and type(info.mapType) == "number" and info.mapType or nil;
		local name = trackerZoneName(info.name);
		if depth == 1 then originalName, originalType = name, mapType end
		if mapType == zoneType then
			cache[mapID] = { id=cursor, name=name };
			return cursor, name;
		end
		if mapType and mapType < zoneType then break end
		cursor = trackerMapID(info.parentMapID);
	end
	if originalType and originalType < zoneType then
		cache[mapID] = {};
		return nil, nil;
	end
	-- Standalone instance maps or unavailable metadata: exact map ID
	-- remains useful, but only a known name/header can label other groups.
	cache[mapID] = { id=mapID, name=originalName };
	return mapID, originalName;
end

local function getTrackerWatchedQuestIDs(requireComplete)
	local watchedQuestIDs;
	if C_QuestLog and C_QuestLog.GetNumQuestWatches and C_QuestLog.GetQuestIDForQuestWatch then
		local count = trackerAPIValue(C_QuestLog.GetNumQuestWatches);
		if validObjectiveCount(count) then
			watchedQuestIDs = {};
			for index = 1, count do
				local questID = trackerAPIValue(C_QuestLog.GetQuestIDForQuestWatch, index);
				if trackerMapID(questID) then
					watchedQuestIDs[questID] = true;
				elseif requireComplete then
					return nil, false;
				end
			end
		elseif requireComplete then
			return nil, false;
		end
	end
	return watchedQuestIDs, true;
end

local function collectTrackerQuests(numEntries, watchedQuestIDs)
	local entries = {};
	if modernSelection.id and watchedQuestIDs and not watchedQuestIDs[modernSelection.id]
		and not zonePinGuardActive() and isModernQuestStillWatched(modernSelection.id) == false then
		local live, readable = getGameSuperTrackedQuestID();
		if not modernZonePin and (not readable or not live) then
			-- Both native navigation and the watch snapshot can disappear
			-- before the zone event. Give the still-in-log quest a chance
			-- to recover; explicit unwatch/remove events bypass this hold.
			beginModernZonePinHold(modernSelection.id);
		else
			releaseModernSelection(modernSelection.id);
		end
	end
	local activeQuestID = pinModernTrackedQuest and getModernSuperTrackedQuestID() or nil;
	local pinnedEntry;
	local cache, zoneIDsByName = {}, {};
	local currentID, currentName;
	if sortModernQuestsByZone then
		local playerMap = trackerMapID(trackerAPIValue(C_Map and C_Map.GetBestMapForUnit, "player"));
		currentID, currentName = resolveTrackerZone(playerMap, cache);
		currentName = currentName or trackerZoneName(trackerAPIValue(GetRealZoneText))
			or trackerZoneName(trackerAPIValue(GetZoneText));
	end
	local currentNameKey = currentName and string.lower(currentName);
	local currentKey = currentID and ("map:" .. currentID) or (currentNameKey and ("name:" .. currentNameKey));
	local function rememberZone(id, name)
		if id and name then
			local key = string.lower(name);
			if zoneIDsByName[key] == nil then zoneIDsByName[key] = id;
			elseif zoneIDsByName[key] ~= id then zoneIDsByName[key] = false; end
		end
	end
	rememberZone(currentID, currentName);
	local header;
	for index = 1, numEntries do
		-- Keep the original quest log index attached to the quest, even
		-- when its display order changes. The item shortcut API needs it.
		local info = trackerAPIValue(C_QuestLog and C_QuestLog.GetInfo, index);
		if type(info) == "table" and isPublicValue(info.isHeader) then
			if info.isHeader then
				header = trackerZoneName(info.title);
			elseif trackerMapID(info.questID)
				and (not watchedQuestIDs or watchedQuestIDs[info.questID]
					or (zonePinGuardActive() and info.questID == modernZonePin.id)) then
				local entry = { index=index, info=info, header=header };
				if sortModernQuestsByZone then
					local mapID = trackerMapID(trackerAPIValue(GetQuestUiMapID, info.questID, true));
					if not mapID then mapID = trackerMapID(trackerAPIValue(C_QuestLog and C_QuestLog.GetQuestUiMapID, info.questID, true)); end
					if not mapID then mapID = trackerMapID(trackerAPIValue(C_TaskQuest and C_TaskQuest.GetQuestZoneID, info.questID)); end
					entry.zoneID, entry.zoneName = resolveTrackerZone(mapID, cache);
					rememberZone(entry.zoneID, entry.zoneName);
				end
				-- Pull the active watched quest out before grouping the other
				-- quests. Keep its original index and never duplicate it.
				if activeQuestID and info.questID == activeQuestID then
					pinnedEntry = pinnedEntry or entry;
				else
					table.insert(entries, entry);
				end
			end
		end
	end
	local ordered = {};
	if pinnedEntry then
		pinnedEntry.zoneHeading = "Currently tracked";
		pinnedEntry.pinned = true;
		table.insert(ordered, pinnedEntry);
	end
	local pinnedID = pinnedEntry and pinnedEntry.info.questID or nil;
	if not sortModernQuestsByZone then
		-- Pinning is independent of zone sorting. Keep the remainder in
		-- quest-log order, with a separator so it is not labelled tracked.
		if pinnedEntry and entries[1] then entries[1].zoneHeading = "Other quests"; end
		for _, entry in ipairs(entries) do table.insert(ordered, entry); end
		return ordered, nil, pinnedID;
	end
	local groups, byKey = {}, {};
	for _, entry in ipairs(entries) do
		local name = entry.zoneName or entry.header;
		local nameKey = name and string.lower(name);
		local id = entry.zoneID or (nameKey and zoneIDsByName[nameKey] or nil);
		local isCurrent = (currentID and id and currentID == id)
			or (currentNameKey and nameKey == currentNameKey and (not currentID or not id));
		if isCurrent and currentName then name = currentName; nameKey = currentNameKey; end
		local unknown = not name and not isCurrent;
		local key = unknown and "other" or (id and ("map:" .. id) or (nameKey and ("name:" .. nameKey) or "current"));
		local group = byKey[key];
		if not group then
			group = { key=key, name=name or (isCurrent and "Current zone" or "Other quests"),
				current=not not isCurrent, unknown=unknown, entries={}, firstIndex=entry.index };
			byKey[key] = group;
			table.insert(groups, group);
		end
		table.insert(group.entries, entry);
	end
	table.sort(groups, function(a, b)
		if a.current ~= b.current then return a.current end
		if a.unknown ~= b.unknown then return not a.unknown end
		local an, bn = string.lower(a.name), string.lower(b.name);
		if an ~= bn then return an < bn end
		return a.firstIndex < b.firstIndex;
	end);
	-- A pinned quest gets its own section; remaining zones are never
	-- mistaken for part of the Currently tracked heading.
	local showHeadings = pinnedEntry ~= nil or #groups > 1 or (#groups == 1 and not groups[1].unknown);
	for _, group in ipairs(groups) do
		for n, entry in ipairs(group.entries) do
			if n == 1 and showHeadings then
				entry.zoneHeading = group.name;
				entry.currentZone = group.current;
			end
			table.insert(ordered, entry);
		end
	end
	return ordered, currentKey, pinnedID;
end

-- Reverse section and quest order, not the text inside a quest.
-- Transfer each heading to the visual top of its own reversed group.
-- The first logical section (the pinned quest, or the current zone)
-- ends up nearest the bottom Objectives title bar.
local function reverseModernTrackerOrder(ordered)
	local groups, group = {}, nil;
	for _, entry in ipairs(ordered) do
		if not group or entry.zoneHeading then
			group = { heading=entry.zoneHeading, current=entry.currentZone, pinned=entry.pinned, entries={} };
			table.insert(groups, group);
		end
		table.insert(group.entries, entry);
	end
	local reversed = {};
	for i = #groups, 1, -1 do
		group = groups[i];
		for j = #group.entries, 1, -1 do
			local entry = group.entries[j];
			local first = j == #group.entries;
			entry.zoneHeading = first and group.heading or nil;
			entry.currentZone = first and group.current or nil;
			entry.pinned = first and group.pinned or nil;
			table.insert(reversed, entry);
		end
	end
	return reversed;
end

local function addTrackerZoneHeading(parent, heading, y, current, pinned)
	local label = heading;
	if current and heading ~= "Current zone" then label = heading .. " (current zone)" end
	local r, g, b = 0.78, 0.78, 0.78;
	if current or pinned then r, g, b = 0.95, 0.82, 0.35; end
	local fs = addTrackerText(parent, label, y, "GameFontNormal", r, g, b, nil, nil, module._modernZoneTextSize);
	return math.max(18, fs:GetStringHeight() + 4);
end

local function hideCombatProgressDock()
	if combatProgressDock then combatProgressDock:Hide(); end
	wipe(combatProgressEntries);
end

local function updateCombatProgressValues()
	if not combatProgressDock or not combatProgressDock:IsShown() then return end
	local cache = {};
	for i, entry in ipairs(combatProgressEntries) do
		if cache[entry.id] == nil then
			local objectives = trackerAPIValue(C_QuestLog and C_QuestLog.GetQuestObjectives, entry.id);
			cache[entry.id] = type(objectives) == "table" and objectives or false;
		end
		local objectives = cache[entry.id];
		local objective = objectives and objectives[entry.index];
		local percent;
		if isProgressBarObjective(objective) then
			local finished = isPublicValue(objective.finished) and objective.finished == true;
			percent = getTrackerProgressPercent(entry.id, finished, objective.numRequired, objective.numFulfilled);
		else
			-- If the objective details are temporarily restricted, try
			-- only the authoritative game percentage. Never invent one.
			percent = getTrackerProgressPercent(entry.id, false);
		end
		setTrackerProgressBarPercent(combatProgressBars[i], percent);
	end
end

local function refreshCombatProgressDock()
	if not hideTrackerInCombat or not isModernCombatActive()
		or not trackerWasShownBeforeCombat or modernTrackerCollapsed then
		hideCombatProgressDock();
		return;
	end
	local previous = {};
	-- Preserve descriptors from the ordinary bars for temporarily
	-- restricted quest-log reads at the moment combat starts.
	for i = 1, modernProgressBarCount do
		local bar = modernProgressBars[i];
		local id = bar.ctQuestID;
		if id then
			previous[id] = previous[id] or {};
			table.insert(previous[id], {id=id, title=bar.ctQuestTitle, index=bar.ctObjectiveIndex});
		end
	end
	local latest = {};
	for _, entry in ipairs(combatProgressEntries) do
		if not latest[entry.id] then
			latest[entry.id] = {};
			-- Prefer the latest live descriptors over the pre-combat
			-- snapshot if a quest gained or lost progress objectives.
			previous[entry.id] = latest[entry.id];
		end
		table.insert(latest[entry.id], entry);
	end
	local entries = {};
	local numEntries = trackerAPIValue(C_QuestLog and C_QuestLog.GetNumQuestLogEntries);
	local watched, complete = getTrackerWatchedQuestIDs(true);
	if validObjectiveCount(numEntries) and complete then
		-- Use the normal logical quest ordering, so the super-tracked
		-- quest stays first even when the tracker grows upward.
		local ordered = collectTrackerQuests(numEntries, watched);
		for _, quest in ipairs(ordered) do
			local info = quest.info;
			local id = info.questID;
			if type(id) == "number" and not modernQuestCollapsed[id] then
				local title = trackerZoneName(info.title) or ("Quest " .. id);
				local objectives = trackerAPIValue(C_QuestLog and C_QuestLog.GetQuestObjectives, id);
				if type(objectives) == "table" then
					local found = {};
					for index, objective in ipairs(objectives) do
						if isProgressBarObjective(objective) then
							table.insert(found, {id=id, title=title, index=index, objectiveText=trackerObjectiveText(objective)});
						end
					end
					for n, entry in ipairs(found) do
						if #found > 1 then entry.title = title .. " · " .. (entry.objectiveText ~= "" and entry.objectiveText or ("Progress " .. n)); end
						table.insert(entries, entry);
					end
				elseif previous[id] then
					for _, entry in ipairs(previous[id]) do table.insert(entries, entry); end
				end
			end
		end
	elseif #combatProgressEntries > 0 then
		entries = combatProgressEntries;
	else
		-- When the complete log cannot be read, use the pre-combat
		-- progress bars only, in logical rather than physical order.
		local seen = {};
		for i = 1, modernProgressBarCount do
			local n = growModernTrackerUpward and modernProgressBarCount - i + 1 or i;
			local id = modernProgressBars[n].ctQuestID;
			if id and not seen[id] and previous[id] then
				seen[id] = true;
				for _, entry in ipairs(previous[id]) do table.insert(entries, entry); end
			end
		end
	end
	if #entries == 0 then hideCombatProgressDock(); return end
	combatProgressEntries = entries;
	if not combatProgressDock then
		-- Deliberately not parented or anchored to either secure item
		-- layer. Progress bars are ordinary, live-updating art.
		combatProgressDock = CreateFrame("Frame", "CT_Core_MidnightCombatProgressDock", UIParent);
		combatProgressDock:EnableMouse(false);
		combatProgressDock:SetFrameStrata("MEDIUM");
		local elapsedTotal = 0;
		combatProgressDock:SetScript("OnUpdate", function(self, elapsed)
			elapsedTotal = elapsedTotal + elapsed;
			if elapsedTotal >= 0.25 then elapsedTotal = 0; updateCombatProgressValues(); end
		end);
	end
	-- Use exactly the pre-combat item dock snapshot. In upward mode the
	-- bars grow above the item rows; otherwise they grow below them.
	local layout = combatDockLayout or captureCombatDockLayout(modernTracker);
	if not layout then hideCombatProgressDock(); return end
	local offset = questItemCombatDockExtent > 0 and questItemCombatDockExtent + 8 * layout.scale or 0;
	local edge = layout.edge + (layout.upward and offset or -offset);
	combatProgressDock:ClearAllPoints();
	combatProgressDock:SetPoint(layout.upward and "BOTTOMRIGHT" or "TOPRIGHT", UIParent, "BOTTOMLEFT", layout.right, edge);
	-- Measure each wrapped quest name before placing bars. Keep the old
	-- 38-unit minimum row, but allow larger title fonts to grow the dock
	-- away from its combat item anchor instead of overlapping other rows.
	local dockHeight = 0;
	for i, entry in ipairs(entries) do
		local bar = combatProgressBars[i];
		if not bar then
			bar = createTrackerProgressBar(combatProgressDock);
			local title = bar:CreateFontString(nil, "OVERLAY", "GameFontNormal");
			title:SetPoint("BOTTOM", bar, "TOP", 0, 2);
			title:SetJustifyH("CENTER");
			title:SetWordWrap(true);
			bar.questTitle = title;
			combatProgressBars[i] = bar;
		end
		bar:SetWidth(layout.width);
		bar.questTitle:SetWidth(layout.width);
		module.setTrackerFontSize(bar.questTitle, module._modernQuestTitleTextSize);
		bar.questTitle:SetText(entry.title);
		bar.ctTitleSpace = math.max(16, bar.questTitle:GetStringHeight() + 2);
		bar.ctRowHeight = bar.ctTitleSpace + 22;
		dockHeight = dockHeight + bar.ctRowHeight;
		bar.ctQuestID = entry.id;
	end
	combatProgressDock:SetSize(layout.width, dockHeight);
	local cursor = layout.upward and dockHeight or 0;
	for i = 1, #entries do
		local bar = combatProgressBars[i];
		if layout.upward then cursor = cursor - bar.ctRowHeight; end
		local y = cursor + bar.ctTitleSpace;
		bar:ClearAllPoints();
		bar:SetPoint("TOPLEFT", combatProgressDock, "TOPLEFT", 0, -y);
		bar:SetPoint("TOPRIGHT", combatProgressDock, "TOPRIGHT", 0, -y);
		bar:Show();
		if not layout.upward then cursor = cursor + bar.ctRowHeight; end
	end
	for i = #entries + 1, #combatProgressBars do combatProgressBars[i]:Hide(); end
	combatProgressDock:Show();
	updateCombatProgressValues();
end

-- Each quest slot owns its title and optional disclosure. Click handlers
-- are installed once and always read the current quest ID from the slot.
function modernTrackerRowPool.quest(parent)
	local questButton = modernTrackerRowPool.take("quest");
	if questButton then return modernTrackerRowPool.activate(questButton, "quest") end
	questButton = CreateFrame("Button", nil, parent);
	questButton:SetHitRectInsets(0, 0, 0, 0);
	questButton:RegisterForClicks("LeftButtonUp", "RightButtonUp");
	local header = questButton:CreateFontString(nil, "OVERLAY", "GameFontNormal");
	header:SetJustifyH("LEFT");
	header:SetJustifyV("TOP");
	header:SetWordWrap(true);
	questButton.header = header;
	questButton:SetScript("OnClick", function(self, button)
		local questID = self.ctQuestID;
		if not questID then return end
		if button == "LeftButton" then
			-- An explicit tracker click always supersedes a saved
			-- zone-transition selection, even during its grace period.
			modernZonePin = nil;
			modernSelection.recent, modernSelection.hint, modernSelection.released = nil, nil, nil;
			modernSelection.zoneUntil = nil;
			if pinModernTrackedQuest then modernSelection.id = questID; end
			modernSelection.selectQuestForMap(questID);
			local live, readable = getGameSuperTrackedQuestID();
			if pinModernTrackedQuest and (not readable or live ~= questID) then beginModernZonePinHold(questID); end
			syncModernTrackedQuest();
		elseif button == "RightButton" then
			if QuestMapFrame_OpenToQuestDetails then
				if WorldMapFrame and not WorldMapFrame:IsShown() then ShowUIPanel(WorldMapFrame); end
				QuestMapFrame_OpenToQuestDetails(questID);
			elseif WorldMapFrame and ShowUIPanel then
				if not WorldMapFrame:IsShown() then ShowUIPanel(WorldMapFrame); end
			elseif ToggleWorldMap then
				ToggleWorldMap();
			end
		end
	end);
	-- Keep this preference separate from quest-item and other UI
	-- tooltips. Existing quest rows honor changes without rebuilding.
	questButton.ctQuestControlTooltip = true;
	questButton:SetScript("OnEnter", function(self)
		local questID = self.ctQuestID;
		if not questID or not showModernQuestControlTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
		GameTooltip:SetText("Quest controls");
		if getModernSuperTrackedQuestID() == questID then
			if modernZonePin and getGameSuperTrackedQuestID() ~= questID then
				GameTooltip:AddLine("Pinned quest (navigation temporarily unavailable)", 1, 0.84, 0);
			else
				GameTooltip:AddLine("Currently tracked", 1, 0.84, 0);
			end
		end
		GameTooltip:AddLine("Left-click: Track this quest", 1, 1, 1);
		GameTooltip:AddLine("Right-click: Open quest on map", 1, 1, 1);
		GameTooltip:Show();
	end);
	questButton:SetScript("OnLeave", function(self)
		if GameTooltip.GetOwner then
			if GameTooltip:GetOwner() == self then GameTooltip:Hide(); end
		elseif showModernQuestControlTooltip then
			GameTooltip:Hide();
		end
	end);
	return modernTrackerRowPool.activate(questButton, "quest");
end

function modernTrackerRowPool.disclosure(questButton)
	local disclosure = questButton.disclosure;
	if disclosure then return disclosure end
	disclosure = CreateFrame("Button", nil, questButton);
	disclosure:SetSize(18, 18);
	disclosure:SetPoint("TOPLEFT", questButton, "TOPLEFT", 0, 0);
	disclosure:RegisterForClicks("LeftButtonUp");
	local label = disclosure:CreateFontString(nil, "OVERLAY", "GameFontNormal");
	label:SetAllPoints();
	label:SetJustifyH("CENTER");
	disclosure.label = label;
	disclosure.ctQuestButton = questButton;
	disclosure:SetScript("OnClick", function(self)
		local questID = self.ctQuestButton.ctQuestID;
		if not questID or not showModernQuestDisclosure then return end
		modernQuestCollapsed[questID] = not modernQuestCollapsed[questID];
		updateModernTracker();
	end);
	questButton.disclosure = disclosure;
	return disclosure;
end

-- Render one quest in its own closure. Apart from keeping the refresh
-- routine smaller, this is required by WoW's 60-upvalue limit (the
-- quest callbacks, styling and progress logic capture many locals).
local function renderModernTrackerQuest(frame, entry, y, playerLevel)
	local index, info = entry.index, entry.info;
	local name = trackerZoneName(info.title) or ("Quest " .. tostring(info.questID));
	if displayLevels then
		local questLevel, difficultyLevel = getModernQuestLevels(info);
		if questLevel then
			local levelLabel = "[" .. questLevel .. "]";
			local difficultyColor = getModernQuestDifficultyCode(difficultyLevel, playerLevel);
			if difficultyColor then levelLabel = difficultyColor .. levelLabel .. "|r"; end
			name = levelLabel .. " " .. name;
		end
	end
	local objectives = trackerAPIValue(C_QuestLog and C_QuestLog.GetQuestObjectives, info.questID);
	if type(objectives) ~= "table" then objectives = nil; end
	local questItem = getQuestSpecialItem(index, info);
	local hasObjectiveText = false;
	if not modernQuestCollapsed[info.questID] and objectives then
		for _, objective in ipairs(objectives) do
			if trackerObjectiveText(objective) ~= "" or isProgressBarObjective(objective) then hasObjectiveText = true; break end
		end
	end
	-- Keep the item accessible beside the title if this individual
	-- quest is collapsed or has no visible objective line.
	local itemBesideTitle = questItem and not hasObjectiveText;
	local titleLeftInset = itemBesideTitle and modernQuestItemSide == 1 and QUEST_ITEM_INSET or 0;
	local titleRightInset = itemBesideTitle and modernQuestItemSide == 2 and QUEST_ITEM_INSET or 0;
	local objectiveLeftInset = questItem and not itemBesideTitle and modernQuestItemSide == 1 and QUEST_ITEM_INSET or 0;
	local objectiveRightInset = questItem and not itemBesideTitle and modernQuestItemSide == 2 and QUEST_ITEM_INSET or 0;
	local headerY = y;
	-- Each quest gets its own disclosure button. The tracker-wide button
	-- above remains independent and still collapses the entire list.
	local questButton = modernTrackerRowPool.quest(frame.content);
	questButton.ctQuestID = info.questID;
	questButton:SetPoint("TOPLEFT", frame.content, "TOPLEFT", titleLeftInset, -y);
	questButton:SetPoint("TOPRIGHT", frame.content, "TOPRIGHT", -4 - titleRightInset, -y);
	questButton:SetHeight(18);
	local disclosure;
	if showModernQuestDisclosure then
		disclosure = modernTrackerRowPool.disclosure(questButton);
		disclosure.label:SetText(modernQuestCollapsed[info.questID] and "+" or "-");
		disclosure:Show();
	elseif questButton.disclosure then
		questButton.disclosure:Hide();
	end
	-- Reserve the same compact arrow column for every quest so
	-- titles never jump or re-wrap when the active quest changes.
	-- Quest item insets and the disclosure button stay independent.
	local arrowOffset = disclosure and (disclosure:GetWidth() + QUEST_TRACK_ARROW_GAP) or 2;
	questButton.ctTrackerArrowOffset = arrowOffset;
	modernQuestTitleRows[info.questID] = questButton;
	local header = questButton.header;
	header:ClearAllPoints();
	header:SetPoint("TOPLEFT", questButton, "TOPLEFT", arrowOffset + QUEST_TRACK_ARROW_SIZE + QUEST_TRACK_ARROW_GAP, 0);
	header:SetPoint("TOPRIGHT", questButton, "TOPRIGHT", -2, 0);
	module.setTrackerFontSize(header, module._modernQuestTitleTextSize);
	header:SetText(name);
	header:SetTextColor(1, 0.82, 0);
	header:Show();
	local headerHeight = math.max(itemBesideTitle and QUEST_ITEM_SIZE or 18, header:GetStringHeight() + 1);
	questButton:SetHeight(headerHeight);
	questButton:Show();
	y = y + headerHeight + module._modernQuestTextPadding;
	local itemY = y;
	if questItem and not modernTrackerCollapsed then
		addQuestItemVisual(frame, questItem, itemBesideTitle and headerY or itemY);
	end
	if not modernQuestCollapsed[info.questID] and objectives then
		for objectiveIndex, objective in ipairs(objectives) do
			local text = trackerObjectiveText(objective);
			local progressBar = isProgressBarObjective(objective);
			if text ~= "" or progressBar then
				local finished = isPublicValue(objective.finished) and objective.finished == true;
				local required, fulfilled = objective.numRequired, objective.numFulfilled;
				local progress;
				local percent;
				if progressBar then
					percent = getTrackerProgressPercent(info.questID, finished, required, fulfilled);
					if percent ~= nil then progress = percent / 100 end
					if text == "" then text = "Progress" end
				elseif validObjectiveCount(required) and required > 0 and validObjectiveCount(fulfilled) then
					text = text .. " (" .. fulfilled .. "/" .. required .. ")";
					progress = math.min(1, fulfilled / required);
				end
				y = y + addTrackerObjective(frame.content, text, y, finished, objectiveLeftInset, objectiveRightInset, progress);
				if progressBar then
					y = y + addTrackerProgressBar(frame.content, y, percent, objectiveLeftInset, objectiveRightInset, info.questID, trackerZoneName(info.title) or ("Quest " .. info.questID), objectiveIndex);
				end
			end
		end
	end
	if questItem and not itemBesideTitle then y = math.max(y, itemY + QUEST_ITEM_SIZE + module._modernQuestTextPadding); end
	-- Keep a small separator between quests without adding blank rows.
	y = y + 4;
	return y;
end

updateModernTracker = function()
	if not trackerReady then return end
	-- Any immediate refresh already consumes queued quest/bag changes.
	-- Clear before reading live state so a new event during the layout
	-- can mark the tracker dirty again for the following frame.
	modernTrackerEvents.ctTrackerDirty = false;
	observeModernTrackingZone();
	-- A collapsed tracker must always have a way back to its full window.
	-- Likewise, if both kinds of quest controls are hidden, display all
	-- objectives rather than leaving some permanently collapsed.
	if not showModernTrackerToggle then modernTrackerCollapsed = false; end
	if not showModernCollapseQuests and not showModernQuestDisclosure then
		wipe(modernQuestCollapsed);
	end
	local frame = createModernTracker();
	if not frame then return end
	suppressBlizzardTracker();
	if hideTrackerInCombat and isModernCombatActive() then
		if not combatVisibilityCaptured then
			trackerWasShownBeforeCombat = frame:IsShown();
			combatVisibilityCaptured = true;
		end
		frame:Hide();
		refreshCombatProgressDock();
		return;
	end
	hideCombatProgressDock();
	local numEntries = trackerAPIValue(C_QuestLog and C_QuestLog.GetNumQuestLogEntries);
	if not validObjectiveCount(numEntries) then return end
	local watchedQuestIDs, watchListReadable = getTrackerWatchedQuestIDs(true);
	if not watchListReadable then return end
	local width = math.max(180, math.min(600, tonumber(modernTrackerWidth) or 300));
	local height = math.max(160, math.min(1600, tonumber(modernTrackerHeight) or 420));
	local oldScroll = frame.scroll:GetVerticalScroll() or 0;
	local oldRange = frame.ctTrackerScrollRange or 0;
	local fromAnchor = frame.ctTrackerGrowsUp and math.max(0, oldRange - oldScroll) or oldScroll;
	local directionChanged = applyModernTrackerGrowth(frame);
	local expandedTracker = frame.ctTrackerWasCollapsed and not modernTrackerCollapsed;
	frame:SetWidth(width);
	-- Measure the content before setting the final expanded height.
	-- Avoid briefly growing a fitted window to its maximum on every refresh.
	if modernTrackerCollapsed then frame:SetHeight(40); end
	frame.content:SetWidth(width - 42);
	frame.scrollContent:SetWidth(width - 42);
	applyModernTrackerBackdrop();
	if frame.scroll then
		if modernTrackerCollapsed then frame.scroll:Hide() else frame.scroll:Show() end
	end
	if frame.trackerToggle then
		frame.trackerToggle:SetText(modernTrackerCollapsed and "+" or "-");
		if showModernTrackerToggle then frame.trackerToggle:Show(); else frame.trackerToggle:Hide(); end
	end
	if frame.collapseAllCheck then
		if showModernCollapseQuests then
			frame.collapseAllCheck:Show();
			frame.collapseAllLabel:Show();
		else
			frame.collapseAllCheck:Hide();
			frame.collapseAllLabel:Hide();
		end
	end
	-- The previous row anchors are going away. Detach the one arrow
	-- before releasing them and attach it to the current pooled title.
	frame.activeQuestArrow:Hide();
	frame.activeQuestArrow:ClearAllPoints();
	modernTrackedQuestButton = nil;
	wipe(modernQuestTitleRows);
	modernTrackerRowPool.releaseAll();
	for _, bar in ipairs(modernProgressBars) do bar:Hide(); end
	modernProgressBarCount = 0;
	for _, visual in ipairs(questItemVisuals) do visual:Hide(); end
	wipe(questItemRows);
	hideQuestItemButtons();

	local y = 2;
	local shownQuests = 0;
	local collapsedShownQuests = 0;
	local playerLevel = displayLevels and getModernPlayerLevel() or nil;
	local orderedQuests, currentZoneKey, pinnedQuestID = collectTrackerQuests(numEntries, watchedQuestIDs);
	if growModernTrackerUpward then orderedQuests = reverseModernTrackerOrder(orderedQuests); end
	for _, entry in ipairs(orderedQuests) do
		local info = entry.info;
		if info then
			if entry.zoneHeading then
				y = y + addTrackerZoneHeading(frame.content, entry.zoneHeading, y, entry.currentZone, entry.pinned);
			end
			shownQuests = shownQuests + 1;
			if modernQuestCollapsed[info.questID] then collapsedShownQuests = collapsedShownQuests + 1 end
			y = renderModernTrackerQuest(frame, entry, y, playerLevel);
		end
	end
	local allCollapsed = shownQuests > 0 and collapsedShownQuests == shownQuests;
	if frame.collapseAllCheck then
		frame.collapseAllCheck:SetChecked(allCollapsed);
	end
	if shownQuests == 0 then
		local empty = addTrackerText(frame.content, "No quests are currently being tracked.", y, "GameFontDisableSmall");
		y = y + 22;
	end
	local contentHeight = math.max(y + 4, 1);
	frame.content:SetHeight(contentHeight);
	local titleHeight = frame.title:GetStringHeight() or 16;
	local headerPadding = math.max(14, titleHeight) + 28;
	local collapseActive = showModernCollapseQuests and allCollapsed;
	local resizeMode = module._modernCollapseResizeMode;
	if not modernTrackerCollapsed then
		local targetHeight = height;
		if collapseActive and resizeMode == "Keep Height" then
			-- In upward mode retain the last expanded height, respecting
			-- the current slider cap. Downward mode already has a fixed height.
			if growModernTrackerUpward then
				targetHeight = math.min(height, math.max(40, frame.ctTrackerLastExpandedHeight or height));
			end
		elseif growModernTrackerUpward or (collapseActive and resizeMode == "Grow / Shrink") then
			-- Include zone headers, wrapped titles and any quest item
			-- still visible beside a collapsed quest; keep overflow scrollable.
			targetHeight = math.min(height, math.max(40, math.ceil(contentHeight + headerPadding)));
		end
		if not allCollapsed then frame.ctTrackerLastExpandedHeight = targetHeight; end
		if frame:GetHeight() ~= targetHeight then frame:SetHeight(targetHeight); end
	end
	local viewportHeight = frame.scroll:GetHeight();
	if not viewportHeight or viewportHeight <= 0 then
		viewportHeight = math.max(1, frame:GetHeight() - headerPadding);
	end
	local scrollContentHeight = growModernTrackerUpward and math.max(contentHeight, viewportHeight) or contentHeight;
	frame.ctTrackerContentTopPadding = growModernTrackerUpward and (scrollContentHeight - contentHeight) or 0;
	frame.scrollContent:SetHeight(scrollContentHeight);
	if frame.scroll.UpdateScrollChildRect then frame.scroll:UpdateScrollChildRect(); end
	local scrollRange = math.max(0, scrollContentHeight - viewportHeight);
	frame.ctTrackerScrollRange = scrollRange;
	refreshModernTrackedQuestArrow();
	-- In either direction, return to the anchor for a new tracked quest
	-- or current zone. Otherwise preserve the viewer's distance from it,
	-- including when new objectives grow the upward list.
	local changedPin = pinnedQuestID and pinnedQuestID ~= modernPinnedQuestID;
	local changedZone = currentZoneKey and modernLastZoneKey and currentZoneKey ~= modernLastZoneKey;
	local collapseResized = resizeMode == "Grow / Shrink" and (collapseActive ~= frame.ctTrackerCollapseActive or (expandedTracker and collapseActive));
	local resetScroll = directionChanged or changedPin or changedZone or (growModernTrackerUpward and expandedTracker) or collapseResized;
	if not modernTrackerCollapsed and frame.scroll.SetVerticalScroll then
		if growModernTrackerUpward then
			frame.scroll:SetVerticalScroll(math.max(0, scrollRange - (resetScroll and 0 or fromAnchor)));
		elseif resetScroll then
			frame.scroll:SetVerticalScroll(0);
		elseif oldScroll > scrollRange then
			frame.scroll:SetVerticalScroll(scrollRange);
		end
	end
	frame.ctTrackerCollapseActive = collapseActive;
	frame.ctTrackerWasCollapsed = modernTrackerCollapsed;
	modernPinnedQuestID = pinnedQuestID;
	modernLastZoneKey = currentZoneKey;
	-- Do not call Show() on every refresh: doing so can undo a hide that
	-- happened earlier (including a hide performed by combat visibility).
	-- Show only on the first successful initialization; after that, visibility
	-- is controlled by the combat transition handlers below.
	if not modernTrackerInitialized then
		frame:Show();
		modernTrackerInitialized = true;
	end
	syncQuestItemButtons();
end;

-- CT_Core dispatches the saved quest-level option through trackerUpdate.
local function setQuestLevels(value)
    displayLevels = value == true;
    updateModernTracker();
end

local function updateModernCombatVisibility()
	if not trackerReady then return end
	local frame = modernTracker or createModernTracker();
	if not frame or not hideTrackerInCombat then return end
	if isModernCombatActive() then
		if not combatVisibilityCaptured then
			trackerWasShownBeforeCombat = frame:IsShown();
			combatVisibilityCaptured = true;
		end
		frame:Hide();
	end
end

module.watchframeModernWidth = function(value)
	modernTrackerWidth = tonumber(value) or 300;
	updateModernTracker();
end
module.watchframeModernHeight = function(value)
	modernTrackerHeight = tonumber(value) or 420;
	updateModernTracker();
end
module.watchframeQuestTextPadding = function(value)
	local padding = tonumber(value);
	if not padding or padding ~= padding then padding = 1 end
	padding = math.floor(math.max(0, math.min(16, padding)) + 0.5);
	if padding ~= module._modernQuestTextPadding then
		module._modernQuestTextPadding = padding;
		updateModernTracker();
	end
end
-- All three sizes use independent saved values and rebuild measured rows.
module.setModernTrackerTextSize = function(field, value, defaultSize)
	local size = tonumber(value);
	if not size or size ~= size then size = defaultSize end
	size = math.floor(math.max(8, math.min(32, size)) + 0.5);
	if size ~= module[field] then
		module[field] = size;
		updateModernTracker();
	end
end
module.watchframeZoneTextSize = function(value)
	module.setModernTrackerTextSize("_modernZoneTextSize", value, 12);
end
module.watchframeQuestTitleTextSize = function(value)
	module.setModernTrackerTextSize("_modernQuestTitleTextSize", value, 12);
end
module.watchframeObjectiveTextSize = function(value)
	module.setModernTrackerTextSize("_modernObjectiveTextSize", value, 11);
end
module.watchframeObjectiveBulletSize = function(value)
	local size = tonumber(value);
	if not size or size ~= size then size = 24 end
	size = math.floor(math.max(8, math.min(32, size)) + 0.5);
	if size ~= modernObjectiveBulletSize then
		modernObjectiveBulletSize = size;
		updateModernTracker();
		if module.refreshObjectiveBulletGradientPreview then module.refreshObjectiveBulletGradientPreview(); end
	end
end
module.watchframeObjectiveBulletGradient = function(value)
	local mode = type(value) == "string" and value or (value == false and "Default" or "Gradient");
	if mode ~= "Default" and mode ~= "Gradient" and mode ~= "Custom Gradient" then mode = "Gradient"; end
	module._modernObjectiveBulletColorMode = mode;
	modernObjectiveBulletGradient = mode == "Gradient"; -- retain legacy flag for compatibility.
	updateModernTracker();
	if module.refreshObjectiveBulletGradientPreview then module.refreshObjectiveBulletGradientPreview(); end
end
module.watchframeProgressBarGradient = function(value)
	local mode = type(value) == "string" and value or (value == false and "Default" or "Gradient");
	if mode ~= "Default" and mode ~= "Gradient" and mode ~= "Custom Gradient" then mode = "Gradient"; end
	module._modernProgressBarColorMode = mode;
	modernProgressBarGradient = mode == "Gradient"; -- retain legacy flag for compatibility.
	-- This refreshes the live combat dock too when the tracker is hidden.
	updateModernTracker();
	if module.refreshProgressBarGradientPreview then module.refreshProgressBarGradientPreview(); end
end
module.watchframeQuestLevelGradient = function(value)
	local mode = type(value) == "string" and value or (value == true and "Gradient" or "Default");
	if mode ~= "Default" and mode ~= "Gradient" and mode ~= "Custom Gradient" then mode = "Default" end
	module._modernQuestLevelColorMode = mode;
	updateModernTracker();
	if module.refreshQuestLevelGradientPreview then module.refreshQuestLevelGradientPreview(); end
end
local function clampTrackerColorComponent(value, fallback, maximum)
	local n = tonumber(value);
	if not n or n ~= n then return fallback end
	return math.max(0, math.min(maximum, n));
end

local function normalizeTrackerBackdropColor(value)
	local c = type(value) == "table" and value or {};
	return {
		clampTrackerColorComponent(c[1] or c.r, 0.25, 1),
		clampTrackerColorComponent(c[2] or c.g, 0.25, 1),
		clampTrackerColorComponent(c[3] or c.b, 0.25, 1),
		1, -- CT_Library's RGB swatch keeps an RGBA-shaped value; alpha is separate.
	};
end

module.setModernCustomGradientColor = function(colors, index, value)
	if type(value) == "table" then
		local color = normalizeTrackerBackdropColor(value);
		colors[index] = { color[1], color[2], color[3] };
		updateModernTracker();
	end
end
for i = 1, 4 do
	local index = i;
	module["watchframeObjectiveBulletCustomColor" .. index] = function(value)
		module.setModernCustomGradientColor(module._modernObjectiveBulletCustomColors, index, value);
		if module.refreshObjectiveBulletGradientPreview then module.refreshObjectiveBulletGradientPreview(); end
	end
	module["watchframeProgressBarCustomColor" .. index] = function(value)
		module.setModernCustomGradientColor(module._modernProgressBarCustomColors, index, value);
		if module.refreshProgressBarGradientPreview then module.refreshProgressBarGradientPreview(); end
	end
	module["watchframeQuestLevelCustomColor" .. index] = function(value)
		module.setModernCustomGradientColor(module._modernQuestLevelCustomColors, index, value);
		if module.refreshQuestLevelGradientPreview then module.refreshQuestLevelGradientPreview(); end
	end
end

-- The original color selector stored both RGB and alpha in one setting.
-- Copy that saved preference into the independent new settings if needed.
-- Keep the legacy option for compatibility with existing settings exports.
module.migrateModernTrackerBackdrop = function()
	local old = module:getOption("watchframeModernBackdrop");
	local color = module:getOption("watchframeModernBackdropColor");
	local opacity = module:getOption("watchframeModernBackdropOpacity");
	if color ~= nil or type(old) == "table" then
		module:setOption("watchframeModernBackdropColor", normalizeTrackerBackdropColor(color or old), false);
	end
	if opacity ~= nil then
		module:setOption("watchframeModernBackdropOpacity", clampTrackerColorComponent(opacity, 72, 100), false);
	elseif type(old) == "table" then
		module:setOption("watchframeModernBackdropOpacity", clampTrackerColorComponent(old[4] or old.a, 0.72, 1) * 100, false);
	end
end

module.watchframeModernHideBorder = function(value)
	hideModernTrackerBorder = not not value;
	applyModernTrackerBorder();
end

module.watchframeModernBackground = function(value)
	modernTrackerBackgroundName = type(value) == "string" and value or "Default";
	applyModernTrackerBackdrop();
end

module.watchframeModernBackdropColor = function(value)
	local color = normalizeTrackerBackdropColor(value);
	modernTrackerBackdrop[1], modernTrackerBackdrop[2], modernTrackerBackdrop[3] = color[1], color[2], color[3];
	applyModernTrackerBackdrop();
end
module.watchframeModernBackdropOpacity = function(value)
	modernTrackerBackdrop[4] = clampTrackerColorComponent(value, 72, 100) / 100;
	applyModernTrackerBackdrop();
end
module.watchframeQuestItemSide = function(value)
	modernQuestItemSide = tonumber(value) == 1 and 1 or 2;
	updateModernTracker();
end
module.watchframeShowQuestDisclosure = function(value)
	showModernQuestDisclosure = (value ~= false);
	-- Only hide the individual widgets. Do not discard the saved-per-session
	-- quest states or change the behavior of the Collapse quests checkbox.
	updateModernTracker();
end
module.watchframeShowCollapseQuests = function(value)
	showModernCollapseQuests = (value ~= false);
	updateModernTracker();
end
module.watchframeCollapseResizeMode = function(value)
	if value ~= "Grow / Shrink" and value ~= "Keep Height" then value = "Default" end
	module._modernCollapseResizeMode = value;
	updateModernTracker();
end
module.watchframeShowTrackerToggle = function(value)
	showModernTrackerToggle = (value ~= false);
	updateModernTracker();
end
module.watchframeShowQuestControlTooltip = function(value)
	showModernQuestControlTooltip = (value ~= false);
	if not showModernQuestControlTooltip and GameTooltip and GameTooltip.GetOwner then
		local owner = GameTooltip:GetOwner();
		if owner and owner.ctQuestControlTooltip then GameTooltip:Hide(); end
	end
end
module.watchframeGrowUpward = function(value)
	local enabled = not not value;
	if enabled ~= growModernTrackerUpward then
		growModernTrackerUpward = enabled;
		updateModernTracker();
	end
end
module.watchframePinTrackedQuest = function(value)
	local enabled = value ~= false;
	if enabled ~= pinModernTrackedQuest then
		pinModernTrackedQuest = enabled;
		if not enabled then
            modernZonePin = nil;
            -- This table contains both runtime selection state and callback
            -- functions. Never wipe the callback functions when unpinning.
            modernSelection.id, modernSelection.recent, modernSelection.hint = nil, nil, nil;
            modernSelection.released, modernSelection.zoneUntil = nil, nil;
        end
		updateModernTracker();
	end
end
module.watchframeAutoTrackNewestAcceptedQuest = function(value)
	autoTrackMostRecentAcceptedQuest = value ~= false;
    if not autoTrackMostRecentAcceptedQuest then
        modernSelection.pendingAutoTrackQuestID = nil;
        modernSelection.pendingAutoTrackElapsed = nil;
        modernSelection.pendingAutoTrackAttempts = nil;
    end
end
module.watchframeSortByZone = function(value)
	local enabled = value ~= false;
	if enabled ~= sortModernQuestsByZone then
		sortModernQuestsByZone = enabled;
		modernLastZoneKey = nil;
		updateModernTracker();
	end
end
module.watchframeModernLocked = function(value)
	modernTrackerLocked = (value ~= false);
	if modernTracker then modernTracker:EnableMouse(not modernTrackerLocked); end
end
module.watchframeModernClamped = function(value)
	modernTrackerClamped = not not value;
	if modernTracker then
		modernTracker:SetClampedToScreen(modernTrackerClamped);
		syncQuestItemButtons();
	end
end
module.watchframeHideInCombat = function(value)
	if not trackerReady then hideTrackerInCombat = value ~= false; return end
	-- A combat-time preference change must not expose frozen secure
	-- click targets over a newly visible, reordering tracker.
	if questItemInCombat() and questItemOverlayReady then
		pendingHideTrackerInCombat = (value ~= false);
		return;
	end
	hideTrackerInCombat = (value ~= false);
	if questItemOverlay then ensureQuestItemOverlay(); end
	if hideTrackerInCombat then
		updateModernCombatVisibility();
		if isModernCombatActive() then refreshCombatProgressDock(); end
		syncQuestItemButtons();
	else
		if modernTracker and trackerWasShownBeforeCombat then modernTracker:Show(); end
		trackerWasShownBeforeCombat = false;
		combatVisibilityCaptured = false;
		if modernTracker then updateModernTracker(); end
	end
end

local hiddenTrackingElapsed = 0;
modernTrackerEvents:SetScript("OnUpdate", function(self, elapsed)
	if not trackerReady then return end
	modernSelection.processPendingAutoTrackQuest(elapsed);
	if pinModernTrackedQuest and modernTracker and not modernTracker:IsVisible() and not questItemInCombat() then
		hiddenTrackingElapsed = hiddenTrackingElapsed + elapsed;
		if hiddenTrackingElapsed >= 0.15 then hiddenTrackingElapsed = 0; syncModernTrackedQuest(); end
	else hiddenTrackingElapsed = 0; end
	-- Coalesce quest-log and bag bursts into one layout on this UI frame.
	-- Run after pending auto-track and hidden pin checks: either can
	-- perform an immediate refresh and consume the same dirty flag.
	if self.ctTrackerDirty then
		updateModernTracker();
		updateModernCombatVisibility();
	end
end);
registerTrackerEvent(modernTrackerEvents, "PLAYER_LOGIN");
registerTrackerEvent(modernTrackerEvents, "PLAYER_ENTERING_WORLD");
registerTrackerEvent(modernTrackerEvents, "ZONE_CHANGED");
registerTrackerEvent(modernTrackerEvents, "ZONE_CHANGED_NEW_AREA");
registerTrackerEvent(modernTrackerEvents, "ZONE_CHANGED_INDOORS");
registerTrackerEvent(modernTrackerEvents, "PLAYER_LEVEL_UP");
registerTrackerEvent(modernTrackerEvents, "ADDON_LOADED");
registerTrackerEvent(modernTrackerEvents, "QUEST_LOG_UPDATE");
registerTrackerEvent(modernTrackerEvents, "QUEST_WATCH_LIST_CHANGED");
registerTrackerEvent(modernTrackerEvents, "QUEST_WATCH_UPDATE");
registerTrackerEvent(modernTrackerEvents, "QUEST_ACCEPTED");
registerTrackerEvent(modernTrackerEvents, "QUEST_REMOVED");
registerTrackerEvent(modernTrackerEvents, "BAG_UPDATE_DELAYED");
	registerTrackerEvent(modernTrackerEvents, "PLAYER_REGEN_DISABLED");
registerTrackerEvent(modernTrackerEvents, "PLAYER_REGEN_ENABLED");
modernTrackerEvents:SetScript("OnEvent", function(self, event, addonName, watchAdded)
	if not trackerReady then return end
	if event == "ADDON_LOADED" and addonName ~= "Blizzard_ObjectiveTracker" then return end
	if event == "QUEST_ACCEPTED" then autoTrackAcceptedQuest(addonName); end
	if event == "QUEST_LOG_UPDATE" or event == "BAG_UPDATE_DELAYED" then
		self.ctTrackerDirty = true;
		-- A quest-log update can make an accepted quest available early.
		-- Request an immediate retry on the next existing OnUpdate,
		-- not once per event in the burst.
		if event == "QUEST_LOG_UPDATE" and modernSelection.pendingAutoTrackQuestID then
			modernSelection.pendingAutoTrackElapsed = 0.20;
		end
		return;
	end
	local zoneEvent = event == "ZONE_CHANGED" or event == "ZONE_CHANGED_NEW_AREA" or event == "ZONE_CHANGED_INDOORS";
	if zoneEvent then
		observeModernTrackingZone();
		if event == "ZONE_CHANGED_NEW_AREA" then beginModernZonePinHold(); end
		if not sortModernQuestsByZone then
			if pinModernTrackedQuest and modernTracker and not isModernCombatActive() then syncModernTrackedQuest(); end
			return;
		end
	elseif event == "PLAYER_ENTERING_WORLD" and modernTrackerInitialized then
		beginModernZonePinHold();
	elseif isPublicValue(addonName) and type(addonName) == "number" then
		if event == "QUEST_REMOVED" or (event == "QUEST_WATCH_LIST_CHANGED" and isPublicValue(watchAdded) and watchAdded == false) then
			if addonName == modernSelection.id or (modernSelection.recent and addonName == modernSelection.recent.id)
				or (modernZonePin and addonName == modernZonePin.id) then releaseModernSelection(addonName, true); end
		elseif event == "QUEST_WATCH_LIST_CHANGED" and isPublicValue(watchAdded) and watchAdded == true then
			-- Clicking Track on the World Map / Quest Log adds a quest watch.
			-- Treat that explicit watch action as the user's tracked-quest
			-- choice so the replacement tracker pins the same quest.
			modernSelection.released = nil;
			modernZonePin = nil;
			modernSelection.id = addonName;
			modernSelection.recent = nil;
			modernSelection.hint = nil;
			modernSelection.zoneUntil = nil;
			modernSelection.selectQuestForMap(addonName);
			if updateModernTracker then updateModernTracker(); end
			if pinModernTrackedQuest then syncModernTrackedQuest(); end
		end
	end
	if event == "PLAYER_REGEN_DISABLED" then
		-- The event is authoritative, even if InCombatLockdown has not yet
		-- changed at this callback boundary.
		modernCombatActive = true;
		if modernZonePin and trackingTime() <= modernZonePin.retryUntil then modernZonePin.combatDeferred = true; end
		for i = 1, #questItemRows do
			questItemVisuals[i].icon:SetDesaturated(true);
			-- The ordinary art is needed when its secure overlay hides.
			if not hideTrackerInCombat then setQuestItemRowArtVisible(i, true); end
		end
		if hideTrackerInCombat then
			local frame = modernTracker or createModernTracker();
			if frame then
				if not combatVisibilityCaptured then
					trackerWasShownBeforeCombat = frame:IsShown();
					combatVisibilityCaptured = true;
				end
				-- A progress-only tracker has no item ticker to maintain its snapshot.
				-- Read its ordinary frame geometry once before hiding it; this
				-- does not move/rebind any protected quest-item button.
				if #questItemRows == 0 and frame:IsVisible() then
					captureCombatDockLayout(frame);
				end
				frame:Hide();
				refreshCombatProgressDock();
			end
		end
	elseif event == "PLAYER_REGEN_ENABLED" then
		modernCombatActive = false;
		hideCombatProgressDock();
		if pendingHideTrackerInCombat ~= nil then
			hideTrackerInCombat = pendingHideTrackerInCombat;
			pendingHideTrackerInCombat = nil;
		end
		if questItemOverlay then ensureQuestItemOverlay(); end
		if modernZonePin and modernZonePin.combatDeferred then
			modernZonePin.combatDeferred = false;
			modernZonePin.deadline = trackingTime() + 6;
			modernZonePin.retryUntil = trackingTime() + 15;
			modernZonePin.nextRetry = trackingTime();
			modernZonePin.attempts = 0;
		end
		if modernTracker and trackerWasShownBeforeCombat then
			modernTracker:Show();
			modernTrackerInitialized = true;
		end
		trackerWasShownBeforeCombat = false;
		combatVisibilityCaptured = false;
		updateModernTracker();
	else
		if event == "PLAYER_ENTERING_WORLD" then
			modernCombatActive = nil;
			playerLevelFromEvent = nil;
		elseif event == "PLAYER_LEVEL_UP" and validQuestLevel(addonName) then
			playerLevelFromEvent = addonName;
			if module.refreshQuestLevelGradientPreview then module.refreshQuestLevelGradientPreview(); end
		end
		updateModernTracker();
		updateModernCombatVisibility();
	end
end);


-- Own tracker settings and initialization separately from CT_Core_Other.
-- The option names are unchanged, so existing CT_CoreOptions are reused.
local trackerOptions = {
    ["questLevels"] = setQuestLevels,
    ["watchframeModernWidth"] = module.watchframeModernWidth,
    ["watchframeModernHeight"] = module.watchframeModernHeight,
    ["watchframeQuestTextPadding"] = module.watchframeQuestTextPadding,
    ["watchframeZoneTextSize"] = module.watchframeZoneTextSize,
    ["watchframeQuestTitleTextSize"] = module.watchframeQuestTitleTextSize,
    ["watchframeObjectiveTextSize"] = module.watchframeObjectiveTextSize,
    ["watchframeObjectiveBulletSize"] = module.watchframeObjectiveBulletSize,
    ["watchframeObjectiveBulletGradient"] = module.watchframeObjectiveBulletGradient,
    ["watchframeProgressBarGradient"] = module.watchframeProgressBarGradient,
    ["watchframeQuestLevelGradient"] = module.watchframeQuestLevelGradient,
    ["watchframeQuestLevelCustomColor1"] = module.watchframeQuestLevelCustomColor1,
    ["watchframeQuestLevelCustomColor2"] = module.watchframeQuestLevelCustomColor2,
    ["watchframeQuestLevelCustomColor3"] = module.watchframeQuestLevelCustomColor3,
    ["watchframeQuestLevelCustomColor4"] = module.watchframeQuestLevelCustomColor4,
    ["watchframeObjectiveBulletCustomColor1"] = module.watchframeObjectiveBulletCustomColor1,
    ["watchframeObjectiveBulletCustomColor2"] = module.watchframeObjectiveBulletCustomColor2,
    ["watchframeObjectiveBulletCustomColor3"] = module.watchframeObjectiveBulletCustomColor3,
    ["watchframeObjectiveBulletCustomColor4"] = module.watchframeObjectiveBulletCustomColor4,
    ["watchframeProgressBarCustomColor1"] = module.watchframeProgressBarCustomColor1,
    ["watchframeProgressBarCustomColor2"] = module.watchframeProgressBarCustomColor2,
    ["watchframeProgressBarCustomColor3"] = module.watchframeProgressBarCustomColor3,
    ["watchframeProgressBarCustomColor4"] = module.watchframeProgressBarCustomColor4,
    ["watchframeModernBackground"] = module.watchframeModernBackground,
    ["watchframeModernHideBorder"] = module.watchframeModernHideBorder,
    ["watchframeModernBackdropColor"] = module.watchframeModernBackdropColor,
    ["watchframeModernBackdropOpacity"] = module.watchframeModernBackdropOpacity,
    ["watchframeQuestItemSide"] = module.watchframeQuestItemSide,
    ["watchframeShowQuestDisclosure"] = module.watchframeShowQuestDisclosure,
    ["watchframeShowCollapseQuests"] = module.watchframeShowCollapseQuests,
    ["watchframeCollapseResizeMode"] = module.watchframeCollapseResizeMode,
    ["watchframeShowTrackerToggle"] = module.watchframeShowTrackerToggle,
    ["watchframeShowQuestControlTooltip"] = module.watchframeShowQuestControlTooltip,
    ["watchframeSortByZone"] = module.watchframeSortByZone,
    ["watchframePinTrackedQuest"] = module.watchframePinTrackedQuest,
    ["watchframeAutoTrackNewestAcceptedQuest"] = module.watchframeAutoTrackNewestAcceptedQuest,
    ["watchframeGrowUpward"] = module.watchframeGrowUpward,
    ["watchframeModernLocked"] = module.watchframeModernLocked,
    ["watchframeModernClamped"] = module.watchframeModernClamped,
    ["watchframeHideInCombat"] = module.watchframeHideInCombat,
};

function module:trackerInit()
    if trackerReady then return end
    self.migrateModernTrackerBackdrop();
    for option, setter in pairs(trackerOptions) do
        setter(self:getOption(option));
    end
    trackerReady = true;
    updateModernTracker();
end

function module:trackerUpdate(option, value)
    local setter = trackerOptions[option];
    if setter and trackerReady then setter(value); end
end
end

-- Options are built with the same CT_Library frame builder as CT_Core.
-- No descriptive scrollbox or guide-resize code is installed.
function module:buildTrackerOptions(ui)
    local optionsAddFrame = ui.addFrame;
    local optionsAddObject = ui.addObject;
    local optionsAddScript = ui.addScript;
    local optionsBeginFrame = ui.beginFrame;
    local optionsEndFrame = ui.endFrame;

-- Reuse CT_Library's standard option tooltip (the same style and
-- control-panel anchor as the original Tracker during combat tooltip).
-- Text is short and split into readable lines, not a separate guide.
local tips = {
	watchframeModernWidth = {"Tracker width", "Sets the tracker width from 180 to 600 pixels.", "Wider rows allow more objective text on one line."},
	watchframeModernHeight = {"Tracker height", "Sets the height from 160 to 1600 pixels.", "In Upward mode, this is the maximum expanded height."},
	watchframeQuestTextPadding = {"Quest text padding", "Adjusts vertical spacing between quest titles and objectives.", "0 gives compact rows; 16 adds more breathing room."},
	watchframeZoneTextSize = {"Zone text size", "Changes only the zone heading font (8-32 pt)."},
	watchframeQuestTitleTextSize = {"Quest title text size", "Changes only quest title lettering (8-32 pt)."},
	watchframeObjectiveTextSize = {"Objective text size", "Changes the objective description font (8-32 pt).", "Bullet markers have their own size option."},
	watchframeObjectiveBulletSize = {"Objective bullet size", "Changes objective bullet marker size (8-32 pt).", "Text and marker alignment adjust independently."},
	watchframeObjectiveBulletGradient = {"Objective bullet color", "Default: white until complete, then green.", "Gradient: red to yellow to green with completion.", "Custom Gradient: uses the four selected colors."},
	watchframeProgressBarGradient = {"Progress bar color", "Default: gold, green when complete.", "Gradient: red to yellow to green with progress.", "Custom Gradient: smooth left-to-right fill colors."},
	watchframeModernBackground = {"Tracker background", "Selects the backdrop texture or shared-media background.", "Choose Default or Solid to use the custom solid color."},
	watchframeModernBackdropOpacity = {"Backdrop opacity", "Controls background transparency independently of text.", "0% = transparent; 100% = fully opaque."},
	watchframeModernHideBorder = {"Tracker border", "Shown displays the tracker outline.", "Hidden removes the outline without hiding the background."},
	watchframeGrowUpward = {"Tracker direction", "Downward: title bar at the top.", "Upward: title bar at the bottom; grows toward the top.", "The height slider limits the expanded size."},
	watchframeQuestItemSide = {"Quest item position", "Choose Left or Right of the quest objectives.", "A collapsed quest keeps its required item beside its title."},
	watchframeShowQuestDisclosure = {"Individual quest expand/collapse buttons", "Shows or hides the + / - control for each quest.", "Collapse a single quest without affecting other quests."},
	watchframeShowCollapseQuests = {"Collapse quests checkbox", "Shows or hides the checkbox in the Objectives title bar.", "Checked collapses all quests; unchecked expands all."},
	watchframeCollapseResizeMode = {"Collapse quests window height", "Default: follows the current tracker direction.", "Grow / Shrink: fits collapsed quest titles.", "Keep Height: retains the expanded window height."},
	watchframeShowTrackerToggle = {"Whole-tracker expand/collapse button", "Shows or hides the title bar + / - button.", "Collapses the entire tracker to its title bar."},
	watchframeShowQuestControlTooltip = {"Quest control tooltip", "Shows or hides help when hovering over a quest title.", "Left-click tracks it; right-click opens its map details.", "This does not affect these options tooltips."},
	watchframeSortByZone = {"Sort quests by zone (current zone first)", "Groups watched quests by zone with your current zone first.", "Disabled keeps quest-log order apart from the tracked pin."},
	watchframePinTrackedQuest = {"Tracked quest first (nearest title bar)", "Pins the actively tracked quest closest to the title bar.", "The navigation arrow marks the pinned active quest."},
	watchframeAutoTrackNewestAcceptedQuest = {"Auto-track most recently accepted quest", "Automatically watches and selects a newly accepted quest.", "With Tracked quest first enabled, it moves to the pin.", "Previously watched quests stay in the tracker."},
	watchframeModernLocked = {"Tracker lock", "Locked prevents moving the tracker accidentally.", "Unlocked lets you drag the tracker with the left mouse button."},
	watchframeModernClamped = {"Tracker screen clamping", "Enabled keeps the tracker inside the screen edges.", "Disabled allows it to be moved partly or fully offscreen."},
	watchframeSoundObjectiveChanged = {"Objective changed sound", "Plays when objective counts or progress increase or change.", "Select Off to disable; use the speaker to preview."},
	watchframeSoundObjectiveComplete = {"Objective complete sound", "Plays when an individual quest objective is completed.", "Select Off to disable; use the speaker to preview."},
	watchframeSoundQuestComplete = {"Quest completion sound", "Plays when a quest becomes ready for completion or is turned in.", "Select Off to disable; use the speaker to preview."},
	watchframeSoundQuestStarter = {"Quest-starting item sound", "Plays when a new quest-starting item is picked up.", "Select Off to disable; use the speaker to preview."},
	watchframeHideInCombat = {"Tracker during combat", "Hide: hides the ordinary tracker during combat.", "Required quest items and progress bars remain at its anchor.", "Show: keeps the ordinary tracker visible in combat."},
	questLevels = {"Quest levels (difficulty color)", "Shows or hides difficulty-colored level tags on quest titles."},
	watchframeQuestLevelGradient = {"Quest level color", "Default: original five difficulty colors.", "Gradient: easy green to equal yellow to hard red.", "Custom Gradient: uses your four difficulty colors."},

};

-- Hook rather than replace the native control scripts. For example, a
-- color swatch still highlights and opens the normal CT_Library picker.
local function attachTrackerOptionTooltip(frame, tip)
	if not frame or not frame.HookScript or not tip then return end
	frame.ctTrackerOptionTooltip = tip;
	if frame.ctTrackerOptionTooltipHooked then return end
	frame.ctTrackerOptionTooltipHooked = true;
	if frame.EnableMouse then frame:EnableMouse(true); end
	local function hideTooltip(self)
		if module._trackerOptionTooltipOwner == self then
			module._trackerOptionTooltipOwner = nil;
			if GameTooltip then GameTooltip:Hide(); end
		end
	end
	frame:HookScript("OnEnter", function(self)
		if not module.displayTooltip then return end
		local text = self.ctTrackerOptionTooltip;
		if type(text) == "function" then text = text(); end
		module._trackerOptionTooltipOwner = self;
		module:displayTooltip(self, text, "CT_ABOVEBELOW", 0, 0, CTCONTROLPANEL);
	end);
	frame:HookScript("OnLeave", hideTooltip);
	frame:HookScript("OnHide", hideTooltip);
end

-- FontStrings cannot reliably receive mouse scripts on their own.
-- Use a reusable, mouse-enabled frame exactly over a label, never
-- over the slider thumb, swatch, dropdown arrow or other click target.
local function addRegionHoverFrame(parent, region, key, tip)
	if not region then return end
	local hover = parent[key];
	if not hover then
		hover = CreateFrame("Frame", nil, parent);
		parent[key] = hover;
	end
	hover:ClearAllPoints();
	hover:SetAllPoints(region);
	attachTrackerOptionTooltip(hover, tip);
	hover:Show();
end

-- Same offsets and heights as the previous bare label. Its container
-- enables mouseover while preserving the existing bookmark identifier.
local function addTrackerHoverLabel(offset, height, text, tip, labelId, x)
	x = x or 39;
	optionsBeginFrame(offset, height, "frame#tl:" .. x .. ":%y#s:300:%s" .. (labelId and ("#i:" .. labelId) or ""));
		optionsAddObject(0, height, "font#tl:0:0#v:ChatFontNormal#" .. text .. "#i:ctTrackerHoverCaption");
		optionsAddScript("onload", function(frame)
			local label = frame.ctTrackerHoverCaption;
			if label and label.GetStringWidth then
				local width = label:GetStringWidth();
				if width and width > 0 then frame:SetWidth(math.ceil(width) + 2); end
			end
			attachTrackerOptionTooltip(frame, tip);
		end);
	optionsEndFrame();
end

local function addTrackerSlider(offset, height, details, optionName)
	local tip = tips[optionName];
	optionsAddFrame(offset, height, details, {
		onload = function(slider)
			attachTrackerOptionTooltip(slider, tip);
			addRegionHoverFrame(slider, slider.Text or slider.title, "ctTrackerSliderTitleHover", tip);
			addRegionHoverFrame(slider, slider.Low, "ctTrackerSliderLowHover", tip);
			addRegionHoverFrame(slider, slider.High, "ctTrackerSliderHighHover", tip);
		end,
	});
end

local function createOptionsDropdown(frame, frameName, tip, skipWrapperTooltip)
	-- Reuse the frame if onload runs again, rather than orphaning it.
	local dd = _G[frameName] or CreateFrame("Frame", frameName, frame, "UIDropDownMenuTemplate");
	dd:SetParent(frame);
	dd:ClearAllPoints();
	dd:SetPoint("TOPLEFT", frame, "TOPLEFT", -16, 2);
	if (UIDropDownMenu_SetWidth) then
		UIDropDownMenu_SetWidth(dd, 150);
	end
	-- Native dropdown arrows are separate buttons, so the wrapper alone
	-- cannot reliably cover the complete control's mouseover area.
	-- Sound rows include a separate speaker. Keep their wrapper
	-- tooltip-free so even a disabled speaker does not inherit it.
	if not skipWrapperTooltip then attachTrackerOptionTooltip(frame, tip); end
	attachTrackerOptionTooltip(dd, tip);
	attachTrackerOptionTooltip(dd.Button or _G[frameName .. "Button"], tip);
	return dd;
end

-- Reuse CT_Core's tooltip background media catalogue and names.
local function addTrackerBackgroundDropdown()
    optionsAddScript("onload", function(frame)
        local dd = createOptionsDropdown(frame, "CTCoreDropdownTrackerBg", tips.watchframeModernBackground);
        if UIDropDownMenu_Initialize then
            UIDropDownMenu_Initialize(dd, function(self, level)
                local current = module:getOption("watchframeModernBackground") or "Default";
                for _, name in ipairs(module:getBackgroundMediaChoices(true)) do
                    local chosenName = name;
                    local info = UIDropDownMenu_CreateInfo and UIDropDownMenu_CreateInfo() or {};
                    info.text, info.value, info.checked = name, name, current == name;
                    info.func = function()
                        module:setOption("watchframeModernBackground", chosenName);
                        if UIDropDownMenu_SetText then UIDropDownMenu_SetText(dd, chosenName); end
                    end;
                    UIDropDownMenu_AddButton(info, level);
                end
            end);
        end
        if UIDropDownMenu_SetText then UIDropDownMenu_SetText(dd, module:getOption("watchframeModernBackground") or "Default"); end
    end);
end

-- Fixed-choice settings use the same native frame as the background
-- picker, with the same width, anchoring, menu checks and frame reuse.
local function addOptionsChoiceDropdown(frameName, choices, getSelected, setSelected, tip)
	optionsAddScript("onload", function(frame)
		local dd = createOptionsDropdown(frame, frameName, tip);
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
		function(value) module:setOption("watchframeQuestItemSide", value); end, tips.watchframeQuestItemSide);
end

local function addTrackerDirectionDropdown()
	-- Keep the original checkbox's boolean option so existing saved
	-- preferences and the combat-safe growth callback work unchanged.
	addOptionsChoiceDropdown("CTCoreDropdownTrackerDirection", { "Downward", "Upward" },
		function() return module:getOption("watchframeGrowUpward") and 2 or 1; end,
		function(value) module:setOption("watchframeGrowUpward", value == 2); end, tips.watchframeGrowUpward);
end


-- Boolean tracker settings retain the original saved true/false values.
-- Use the same labeled 165-by-24 wrapper and native menu as the other
-- tracker dropdowns. A false default must not be mistaken for nil.
local function addTrackerBooleanDropdown(optionName, label, firstLabel, secondLabel, firstValue, defaultValue, labelId)
	local tip = tips[optionName];
	addTrackerHoverLabel(-10, 15, label .. ":", tip, labelId);
	optionsBeginFrame(-6, 24, "frame#tl:55:%y#s:165:%s");
		addOptionsChoiceDropdown("CTCoreDropdown_" .. optionName, { firstLabel, secondLabel },
			function()
				local value = module:getOption(optionName);
				if value == nil then value = defaultValue; end
				return ((value == true) == firstValue) and 1 or 2;
			end,
			function(value) module:setOption(optionName, (value == 1) == firstValue); end, tip);
	optionsEndFrame();
end

-- Three-mode color selectors preserve the legacy boolean values for Default
-- and the original red-yellow-green Gradient. Custom Gradient is stored as a
-- string in the same option so existing character settings migrate naturally.
local function addTrackerColorModeDropdown(optionName, label, defaultGradient)
	local tip = tips[optionName];
	addTrackerHoverLabel(-10, 15, label .. ":", tip);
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
			end, tip);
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
	addTrackerHoverLabel(-10, 15, label .. ":", tips[optionName]);
	optionsBeginFrame(-6, 24, "frame#tl:55:%y#s:235:%s");
		optionsAddScript("onload", function(frame)
			local dd = createOptionsDropdown(frame, "CTCoreDropdown_" .. optionName, tips[optionName], true);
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

		addTrackerSlider( -14,  24, "slider#tl:55:%y#s:165:15#o:watchframeModernWidth:300#Tracker width = <value>#180:600:10", "watchframeModernWidth")
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#o:watchframeModernHeight:420#Tracker height = <value>#160:1600:20", "watchframeModernHeight")
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#n:CTCore_QuestTextPaddingSlider#o:watchframeQuestTextPadding:1#Quest text padding = <value>#0:16:1", "watchframeQuestTextPadding")
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#n:CTCore_ZoneTextSizeSlider#o:watchframeZoneTextSize:12#Zone text size = <value> pt#8:32:1", "watchframeZoneTextSize")
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#n:CTCore_QuestTitleTextSizeSlider#o:watchframeQuestTitleTextSize:12#Quest title text size = <value> pt#8:32:1", "watchframeQuestTitleTextSize")
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#n:CTCore_ObjectiveTextSizeSlider#o:watchframeObjectiveTextSize:11#Objective text size = <value> pt#8:32:1", "watchframeObjectiveTextSize")
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#n:CTCore_ObjectiveBulletSizeSlider#o:watchframeObjectiveBulletSize:24#Objective bullet size = <value> pt#8:32:1", "watchframeObjectiveBulletSize")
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
		addTrackerHoverLabel(-18, 15, "Tracker background:", tips.watchframeModernBackground)
		optionsBeginFrame(-6,   24, "frame#tl:55:%y#s:165:%s");
			addTrackerBackgroundDropdown();
		optionsEndFrame();
		-- Match the tooltip's RGB-only CT_Library color swatch, with a
		-- separate opacity slider so brightness and transparency are independent.
		optionsAddObject(-10,   16, "colorswatch#tl:39:%y#s:16:16#o:watchframeModernBackdropColor:0.25,0.25,0.25,1")
		optionsAddObject( 14,   15, "font#tl:64:%y#v:ChatFontNormal#Solid background color")
		addTrackerSlider(-18,   24, "slider#tl:55:%y#s:165:15#o:watchframeModernBackdropOpacity:72#Backdrop opacity = <value>%:0%:100%#0:100:1", "watchframeModernBackdropOpacity")
		addTrackerBooleanDropdown("watchframeModernHideBorder", "Tracker border", "Shown", "Hidden", false, false);
		addTrackerHoverLabel(-10, 15, "Tracker direction:", tips.watchframeGrowUpward)
		optionsBeginFrame(-6,   24, "frame#tl:55:%y#s:165:%s");
			addTrackerDirectionDropdown();
		optionsEndFrame();
		addTrackerHoverLabel(-10, 15, "Quest item position:", tips.watchframeQuestItemSide)
		optionsBeginFrame(-6,   24, "frame#tl:55:%y#s:165:%s");
			addQuestItemPositionDropdown();
		optionsEndFrame();
		addTrackerBooleanDropdown("watchframeShowQuestDisclosure", "Individual quest expand/collapse buttons", "Shown", "Hidden", true, true);
		addTrackerBooleanDropdown("watchframeShowCollapseQuests", "Collapse quests checkbox", "Shown", "Hidden", true, true);
		addTrackerHoverLabel(-10, 15, "Collapse quests window height:", tips.watchframeCollapseResizeMode);
		optionsBeginFrame(-6, 24, "frame#tl:55:%y#s:165:%s");
			addOptionsChoiceDropdown("CTCoreDropdown_watchframeCollapseResizeMode", { "Default", "Grow / Shrink", "Keep Height" },
				function()
					local mode = module:getOption("watchframeCollapseResizeMode");
					return mode == "Grow / Shrink" and 2 or (mode == "Keep Height" and 3 or 1);
				end,
				function(index)
					module:setOption("watchframeCollapseResizeMode", index == 2 and "Grow / Shrink" or (index == 3 and "Keep Height" or "Default"));
				end, tips.watchframeCollapseResizeMode);
		optionsEndFrame();
		addTrackerBooleanDropdown("watchframeShowTrackerToggle", "Whole-tracker expand/collapse button", "Shown", "Hidden", true, true);
		addTrackerBooleanDropdown("watchframeShowQuestControlTooltip", "Quest control tooltip", "Show", "Hide", true, true);
		addTrackerBooleanDropdown("watchframeSortByZone", "Sort quests by zone (current zone first)", "Enabled", "Disabled", true, true);
		addTrackerBooleanDropdown("watchframePinTrackedQuest", "Tracked quest first (nearest title bar)", "Enabled", "Disabled", true, true);
		addTrackerBooleanDropdown("watchframeAutoTrackNewestAcceptedQuest", "Auto-track most recently accepted quest", "Enabled", "Disabled", true, true);
		addTrackerBooleanDropdown("watchframeModernLocked", "Tracker lock", "Locked", "Unlocked", true, true);
		addTrackerBooleanDropdown("watchframeModernClamped", "Tracker screen clamping", "Enabled", "Disabled", true, false);
		addTrackerSoundDropdown("watchframeSoundObjectiveChanged", "Objective changed sound");
		addTrackerSoundDropdown("watchframeSoundObjectiveComplete", "Objective complete sound");
		addTrackerSoundDropdown("watchframeSoundQuestComplete", "Quest completion sound");
		addTrackerSoundDropdown("watchframeSoundQuestStarter", "Quest-starting item sound");
		addTrackerBooleanDropdown("watchframeHideInCombat", "Tracker during combat", "Hide", "Show", true, true);

		optionsAddObject(-20, 1*13, "font#tl:15:%y#Quest Log");
		addTrackerBooleanDropdown("questLevels", "Quest levels (difficulty color)", "Show", "Hide", true, false, "QuestLogHeading");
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
end

do
-- Optional sound notifications for the modern CT_Core objectives tracker.
-- Independent of rendering, visibility and protected quest-item controls.

local CHANGED, OBJECTIVE, QUEST, ITEM =
    "watchframeSoundObjectiveChanged", "watchframeSoundObjectiveComplete",
    "watchframeSoundQuestComplete", "watchframeSoundQuestStarter";
local kits = {
    {"Game: Soft click", "IG_MAINMENU_OPTION_CHECKBOX_ON"},
    {"Game: Quest objective", "UI_QUEST_OBJECTIVES_COMPLETE"},
    {"Game: Quest complete", "UI_QUEST_COMPLETE"},
    {"Game: Quest turn-in", "IG_QUEST_LIST_COMPLETE"},
    {"Game: Ready check", "READY_CHECK"},
};
local kitKeys = {};
for _, entry in ipairs(kits) do kitKeys[entry[2]] = true end

-- Quest alert media referenced by SorhaQuestLog/Core.lua. These are
-- native WoW FileDataIDs (not SOUNDKIT IDs and not external audio files).
-- Keep the original shared-media names so existing LSM selections work.
local sorhaSounds = {
    {"Peon Ready", 558137},
    {"More work?", 558143},
    {"Work complete!", 558132},
    {"Quest Added", 567400},
    {"Quest Completed", 567439},
    {"Quest Failed", 567459},
};
local sorhaSoundIDs = {};
for _, entry in ipairs(sorhaSounds) do sorhaSoundIDs[entry[1]] = entry[2] end
local registeredSoundLibrary;

local function public(v)
    return not (issecretvalue and issecretvalue(v));
end
local function read(fn, ...)
    if type(fn) ~= "function" then return nil, false end
    local ok, value = pcall(fn, ...);
    if not ok or not public(value) then return nil, false end
    if type(value) == "table" and canaccesstable and not canaccesstable(value) then return nil, false end
    return value, true;
end
local function number(v)
    return public(v) and type(v) == "number" and v >= 0 and v < math.huge;
end
local function getLSM()
    if not LibStub then return nil end
    local ok, lib = pcall(function() return LibStub("LibSharedMedia-3.0", true); end);
    return ok and lib or nil;
end
-- Register once for each available LSM instance. Registration never
-- overwrites existing media and may also be done after a late addon load.
local function registerSorhaQuestSounds()
    local lib = getLSM();
    if lib and lib ~= registeredSoundLibrary and type(lib.Register) == "function" then
        -- Mark the instance before callbacks can re-enter the sound menu.
        registeredSoundLibrary = lib;
        local okAll = true;
        for _, entry in ipairs(sorhaSounds) do
            local ok = pcall(lib.Register, lib, "sound", entry[1], entry[2]);
            if not ok then okAll = false end
        end
        if not okAll then registeredSoundLibrary = nil end
    end
    return lib;
end
local function fetchSound(name)
    if name == "" or name == "None" or name == "Off" then return nil end
    local lib = getLSM();
    -- Resolve the actual selected name. Never silently substitute the
    -- library's default sound or its shared-media global override.
    local path;
    if lib and lib.HashTable then
        local ok, media = pcall(lib.HashTable, lib, "sound");
        if ok and type(media) == "table" then path = media[name]; end
    elseif lib and lib.Fetch then
        local ok, value = pcall(lib.Fetch, lib, "sound", name, true);
        if ok then path = value end
    end
    if type(path) == "string" and path ~= "" then return path end
    if number(path) and path > 1 then return path end
    -- The same six choices are playable without SorhaQuestLog,
    -- LibSharedMedia, or an additional sound pack.
    return sorhaSoundIDs[name];
end

registerSorhaQuestSounds();

function module:getTrackerSoundChoices()
    local choices = {{text="Off", value="Off"}};
    for _, entry in ipairs(kits) do
        local id = SOUNDKIT and SOUNDKIT[entry[2]];
        if number(id) and id > 0 and type(PlaySound) == "function" then
            choices[#choices+1] = {text=entry[1], value="kit:" .. entry[2]};
        end
    end
    local lib = registerSorhaQuestSounds();
    local seen = {};
    if type(PlaySoundFile) == "function" then
        for _, entry in ipairs(sorhaSounds) do
            local name = entry[1];
            seen[name] = true;
            choices[#choices+1] = {text=name, value="lsm:" .. name, native=true};
        end
    end
    if lib and lib.List then
        local ok, names = pcall(lib.List, lib, "sound");
        if ok and type(names) == "table" then
            for _, name in ipairs(names) do
                if type(name) == "string" and not seen[name] and fetchSound(name) then
                    seen[name] = true;
                    choices[#choices+1] = {text=name, value="lsm:" .. name};
                end
            end
        end
    end
    return choices;
end

local function selected(key)
    local value = module:getOption(key);
    return type(value) == "string" and value or "Off";
end
local function enabled(key)
    return selected(key) ~= "Off";
end
local function play(key)
    local choice = selected(key);
    local kit = choice:match("^kit:(.+)$");
    local name = choice:match("^lsm:(.+)$");
    local fn, sound;
    if kit and kitKeys[kit] then fn, sound = PlaySound, SOUNDKIT and SOUNDKIT[kit];
    elseif name then fn, sound = PlaySoundFile, fetchSound(name); end
    if not sound or type(fn) ~= "function" then return false end
    local ok, started = pcall(fn, sound, "Master");
    return ok and started ~= false;
end

local questState, bagState;
local readyAnnounced, turnedIn = {}, {};
local pendingTurnIns = {};
local pendingStarters = {};
local questDirty, bagDirty, scheduled = false, false, false;
local silentQuests, silentBags = false, false;
local function now()
    return GetTime and GetTime() or 0;
end
local function anyQuestSound()
    return enabled(CHANGED) or enabled(OBJECTIVE) or enabled(QUEST);
end
local function questReady(id, info)
    local value = read(C_QuestLog.ReadyForTurnIn, id);
    if type(value) == "boolean" then return value end
    value = read(C_QuestLog.IsComplete, id);
    if type(value) == "boolean" then return value end
    value = info.isComplete;
    if public(value) then
        if type(value) == "boolean" then return value end
        if type(value) == "number" then
            if value == 1 then return true elseif value == 0 then return false end
        end
    end
end
local function objectiveSnapshot(id, o)
    if not public(o) or type(o) ~= "table" or (canaccesstable and not canaccesstable(o)) then return nil end
    local kind = public(o.type) and o.type or nil;
    local enum = public(o.objectiveType) and o.objectiveType or nil;
    local progressEnum = Enum and Enum.QuestObjectiveType and Enum.QuestObjectiveType.ProgressBar;
    local isBar = type(kind) == "string" and kind:lower():gsub("[%s_%-]", "") == "progressbar"
        or progressEnum ~= nil and enum == progressEnum;
    local count, required, done = o.numFulfilled, o.numRequired, o.finished;
    local knownCount = number(count) and number(required) and required > 0;
    local progress;
    if isBar then
        local getter = GetQuestProgressBarPercent or C_QuestLog.GetQuestProgressBarPercent;
        local percent = read(getter, id);
        if number(percent) then progress = math.min(100, percent); end
    end
    local completed;
    if public(done) and type(done) == "boolean" then completed = done end
    if knownCount and count >= required or progress ~= nil and progress >= 100 then completed = true end
    -- Bar percentages are authoritative; 0/1 pseudo-counts are not.
    return { kind=kind or enum, done=completed, progress=progress,
        count=knownCount and not isBar and count or nil,
        required=knownCount and not isBar and required or nil };
end
local function scanQuests(silent)
    if not anyQuestSound() then questState = nil; wipe(pendingTurnIns); return end
    if not C_QuestLog then return end
    local n = read(C_QuestLog.GetNumQuestLogEntries);
    if not number(n) then return end
    local previous = questState or {};
    local new = {};
    local changed, completed, questComplete = false, false, false;
    local full = true;
    local baseline = silent or questState == nil;
    for i=1,n do
        local info, valid = read(C_QuestLog.GetInfo, i);
        if not valid or type(info) ~= "table" or not public(info.isHeader) then full = false;
        elseif not info.isHeader then
            local id = info.questID;
            if not number(id) or id == 0 then full = false;
            else
                local old = previous[id];
                local q = {ready=questReady(id, info), objectives={}};
                if q.ready == nil and old then q.ready = old.ready end
                if old and not baseline and old.ready == false and q.ready == true then
                    if not readyAnnounced[id] then questComplete = true end
                    readyAnnounced[id] = true;
                end
                local objs = read(C_QuestLog.GetQuestObjectives, id);
                if type(objs) == "table" and #objs > 0 then
                    for j,o in ipairs(objs) do
                        local p = objectiveSnapshot(id, o);
                        local before = old and old.objectives[j];
                        if p then
                            -- A changed requirement/type is a new stage, not a
                            -- numeric gain on the previous stage.
                            local same = before and p.kind == before.kind
                                and (p.required == nil or before.required == nil or p.required == before.required);
                            if same then
                                if not baseline then
                                    if before.done == false and p.done == true then
                                        completed = true; changed = true;
                                    elseif p.count ~= nil and before.count ~= nil and p.count ~= before.count
                                        or p.progress ~= nil and before.progress ~= nil and p.progress ~= before.progress then
                                        changed = true;
                                    end
                                end
                                if p.done == nil then p.done = before.done end
                                if p.count == nil then p.count = before.count; p.required = before.required end
                                if p.progress == nil then p.progress = before.progress end
                            end
                            q.objectives[j] = p;
                        elseif before then q.objectives[j] = before end
                    end
                elseif old then
                    -- The client can return no objectives while loading.
                    q.objectives = old.objectives;
                end
                new[id] = q;
            end
        end
    end
    if not full then
        for id,q in pairs(previous) do if not new[id] then new[id] = q end end
    end
    questState = new;
    for id in pairs(pendingTurnIns) do
        if not baseline and not readyAnnounced[id] then questComplete = true end
        readyAnnounced[id] = true;
    end
    wipe(pendingTurnIns);
    if baseline then return end
    -- One quest alert per update batch. If a higher-priority sound is
    -- disabled/unavailable, allow the next matching selected sound.
    if questComplete and play(QUEST) then return end
    if completed and play(OBJECTIVE) then return end
    if changed then play(CHANGED) end
end

local function scanBags(silent)
    if not enabled(ITEM) then bagState = nil; wipe(pendingStarters); return end
    local container = C_Container;
    if not container or not container.GetContainerNumSlots or not container.GetContainerItemInfo
        or not container.GetContainerItemQuestInfo then return end
    local counts, starters = {}, {};
    local lastBag = Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag or 5;
    if not number(lastBag) or lastBag > 5 then lastBag = 5 end
    -- Personal inventory only. Count totals rather than slot positions:
    -- moving/splitting/stacking an item never looks like a fresh pickup.
    for bag=0,lastBag do
        local slots, valid = read(container.GetContainerNumSlots, bag);
        if not valid or not number(slots) then return end
        for slot=1,slots do
            local info, ok = read(container.GetContainerItemInfo, bag, slot);
            if not ok then return end
            if info then
                if type(info) ~= "table" or not number(info.itemID) or not number(info.stackCount) then return end
                local id = info.itemID;
                counts[id] = (counts[id] or 0) + info.stackCount;
                local q = read(container.GetContainerItemQuestInfo, bag, slot);
                if type(q) == "table" and number(q.questID) and q.questID > 0
                    and public(q.isActive) and q.isActive == false then
                    starters[id] = true;
                end
            end
        end
    end
    local old = bagState;
    bagState = counts;
    if silent or not old then wipe(pendingStarters); return end
    local found = false;
    for id,count in pairs(counts) do
        if count > (old[id] or 0) then pendingStarters[id] = now() + 2 end
        if pendingStarters[id] and now() <= pendingStarters[id] and starters[id] then
            found = true; pendingStarters[id] = nil;
        end
    end
    for id,expires in pairs(pendingStarters) do
        if not counts[id] or now() > expires then pendingStarters[id] = nil end
    end
    if found then play(ITEM) end
end

local function flush()
    scheduled = false;
    local q,b,sq,sb = questDirty,bagDirty,silentQuests,silentBags;
    questDirty,bagDirty,silentQuests,silentBags = false,false,false,false;
    if q then scanQuests(sq) end
    if b then scanBags(sb) end
end
local function queue(q,b,silent)
    questDirty = questDirty or q;
    bagDirty = bagDirty or b;
    if silent then silentQuests = silentQuests or q; silentBags = silentBags or b end
    if not scheduled then
        scheduled = true;
        if C_Timer and C_Timer.After then C_Timer.After(.12, flush); else flush(); end
    end
end

-- Called by the sound dropdown after a real selection. Baseline silently
-- before the first enabled alert, without playing a preview.
function module:trackerSoundSelected(key)
    if key == ITEM then
        if not bagState or not enabled(ITEM) then scanBags(true) end
    elseif not questState or not anyQuestSound() then
        scanQuests(true);
    end
end

-- Preview playback is an explicit user action. It never changes options,
-- updates quest/bag snapshots, or consumes a pending notification.
function module:previewTrackerSound(key)
    if key ~= CHANGED and key ~= OBJECTIVE and key ~= QUEST and key ~= ITEM then return false end
    return play(key);
end

local events = CreateFrame("Frame");
for _,event in ipairs({"ADDON_LOADED","PLAYER_LOGIN","PLAYER_ENTERING_WORLD","QUEST_LOG_UPDATE",
    "QUEST_WATCH_UPDATE","QUEST_ACCEPTED","QUEST_REMOVED","QUEST_TURNED_IN",
    "BAG_UPDATE_DELAYED","GET_ITEM_INFO_RECEIVED"}) do
    registerTrackerEvent(events, event);
end
events:SetScript("OnEvent", function(self,event,id)
    if event == "ADDON_LOADED" then
        registerSorhaQuestSounds();
        return;
    elseif event == "PLAYER_LOGIN" or event == "PLAYER_ENTERING_WORLD" then
        registerSorhaQuestSounds();
        queue(true,true,true);
    elseif event == "BAG_UPDATE_DELAYED" then
        queue(false,true,false);
        -- Some item metadata becomes available shortly after the bag event.
        if enabled(ITEM) and C_Timer and C_Timer.After then
            C_Timer.After(.45,function() if next(pendingStarters) then queue(false,true,false) end end);
        end
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        if number(id) and pendingStarters[id] then queue(false,true,false) end
    elseif event == "QUEST_ACCEPTED" then
        if number(id) then
            if questState then questState[id] = nil end
            readyAnnounced[id],turnedIn[id],pendingTurnIns[id] = nil,nil,nil;
        end
        queue(true,false,false);
    elseif event == "QUEST_TURNED_IN" then
        if number(id) and not turnedIn[id] then
            turnedIn[id] = true; pendingTurnIns[id] = true;
        end
        queue(true,false,false);
    else
        queue(true,false,false);
    end
end);

end
