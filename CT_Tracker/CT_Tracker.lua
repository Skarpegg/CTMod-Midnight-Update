------------------------------------------------
-- CT_Tracker.lua
-- CT_Tracker standalone objective tracker (12.3.0)
-- Owns tracker rendering, saved option dispatch,
-- option controls, gradients and quest sounds.
-- CT_Tracker_Other.lua supplies the independent background media service.
------------------------------------------------
local module = { name = "CT_Tracker" };
local _G = getfenv(0);

local function isPublicValue(value)
    return not (issecretvalue and issecretvalue(value));
end

-- A public table can still be inaccessible, as can its nested records.
local function trackerReadableTable(value)
    return isPublicValue(value) and type(value) == "table"
        and (not canaccesstable or canaccesstable(value));
end

-- One read boundary for the renderer, sounds and cross-client startup.
-- Keep readable nil distinct from missing/failed/restricted API data.
-- Callers validate individual fields before using returned tables.
local function trackerAPIValue(func, ...)
    if type(func) ~= "function" then return nil, false end
    local ok, value = pcall(func, ...);
    if not ok or not isPublicValue(value) then return nil, false end
    if type(value) == "table" and canaccesstable and not canaccesstable(value) then return nil, false end
    return value, true;
end

-- Active quest readiness, not historical completion. Unknown data must
-- never be treated as an incomplete quest or as ready to turn in.
function module.readTrackerQuestCompletion(id, info)
    if not isPublicValue(id) or type(id) ~= "number" then return nil end
    local batch = module.ctQuestReadBatch;
    local cache = batch and batch.completion;
    if cache and cache[id] ~= nil then return cache[id] end
    local value = trackerAPIValue(C_QuestLog and C_QuestLog.ReadyForTurnIn, id);
    if type(value) ~= "boolean" then value = trackerAPIValue(C_QuestLog and C_QuestLog.IsComplete, id); end
    if type(value) ~= "boolean" and trackerReadableTable(info) then
        local state = info.isComplete;
        if isPublicValue(state) then
            if type(state) == "boolean" then value = state;
            elseif state == 1 or state == 0 then value = state == 1; end
        end
    end
    if type(value) ~= "boolean" then value = trackerAPIValue(IsQuestComplete, id); end
    if type(value) ~= "boolean" then return nil end
    if cache then cache[id] = value end
    return value;
end

-- The ordinary client objective types need no case conversion or pattern
-- substitution. Keep the normalized fallback for every unfamiliar spelling.
function module.isTrackerProgressBarString(value)
    if value == "progressbar" then return true end
    if value == "item" or value == "monster" or value == "object" or value == "event"
        or value == "reputation" or value == "money" or value == "player"
        or value == "spell" or value == "criteria" or value == "faction"
        or value == "kill" or value == "talk" or value == "collect" then return false end
    return string.lower(value):gsub("[%s_%-]", "") == "progressbar";
end

-- Native objective labels often already contain the progress count.
-- Both callers validate public text and finite counts before formatting.
-- Compare the whole numeric pair, rather than mistaking 10/15 for 0/15.
function module.formatTrackerObjectiveCount(text, fulfilled, required)
    if text:find("/", 1, true) then
        local offset = 1;
        while true do
            local first, last, current, total = text:find("(%d+)%s*/%s*(%d+)", offset);
            if not first then break end
            if tonumber(current) == fulfilled and tonumber(total) == required then return text end
            offset = last + 1;
        end
    end
    return text .. " (" .. fulfilled .. "/" .. required .. ")";
end

local version = trackerAPIValue(C_AddOns and C_AddOns.GetAddOnMetadata, module.name, "version");
if type(version) ~= "string" then version = trackerAPIValue(GetAddOnMetadata, module.name, "version"); end
module.version = type(version) == "string" and strmatch(version, "^([%d.]+)") or "12.3.0";
-- Identification for profiling different builds with the same TOC version.
module.rebuildRevision = "12.3.0-startup10ms-r15-unclamped-text-reset-height2160-unit-sliders-tooltips-toggle-counts-badges-compact-options-icon24-left-tips2-opt-iconhover-r15-10ms-vis2";
_G[module.name] = module;
CT_Library:registerModule(module);
module:setSlashCmd(function(msg)
    if type(msg) == "string" and msg:lower():match("^%s*sounds%s*$") and module.printNativeSoundCommands then
        module:printNativeSoundCommands();
    elseif type(msg) == "string" and msg:lower():match("^%s*profile%s*$") and CT_Library.TrackerProfiles and CT_Library.TrackerProfiles.Retry then
        CT_Library.TrackerProfiles.Retry();
    else
        module:showModuleOptions();
    end
end, "/cttracker", "/cttrack");

-- Use the standard CTMod options builder, but in a dedicated module panel.
-- Unsupported clients still have a panel and slash command. Their native
-- quest tracker and CT_Core's original Classic controls remain untouched.
function module.frame()
    local frames = module:framesInit();
    if module.buildTrackerOptions then
        module:buildTrackerOptions({
            addFrame = function(...) module:framesAddFrame(frames, ...); end,
            addObject = function(...) module:framesAddObject(frames, ...); end,
            addScript = function(...) module:framesAddScript(frames, ...); end,
            beginFrame = function(...) module:framesBeginFrame(frames, ...); end,
            endFrame = function() module:framesEndFrame(frames); end,
        });
        module:framesAddFromTemplate(frames, -20, 0,
            "frame#tl:0:%y#br:tr:0:%b#i:ResetFrame", "ResetTemplate");
    else
        module:framesAddObject(frames, -5, 56,
            "font#tl:10:%y#s:0:%s#r#The custom tracker requires modern quest APIs and Edit Mode. Use the game's native tracker on this client.#0.7:0.7:0.7:l");
    end
    return "frame#all", module:framesGetData(frames);
end

if not (EditModeManagerFrame and C_QuestLog
    and type(C_QuestLog.GetNumQuestLogEntries) == "function"
    and type(C_QuestLog.GetInfo) == "function"
    and type(C_QuestLog.GetQuestObjectives) == "function") then return end

local function registerTrackerEvent(frame, event)
    local valid = trackerAPIValue(C_EventUtils and C_EventUtils.IsEventValid, event);
    if valid == false then return false end
    return pcall(frame.RegisterEvent, frame, event);
end

local function defaultGradientColors()
    return {
        {189/255, 235/255, 255/255}, {121/255, 200/255, 242/255},
        {56/255, 139/255, 203/255}, {18/255, 59/255, 120/255},
    };
end

local function normalizeColorMode(value, defaultGradient)
    if value == "Default" or value == "Gradient" or value == "Custom Gradient" then return value end
    if value == true then return "Gradient" end
    if value == false then return "Default" end
    return defaultGradient and "Gradient" or "Default";
end

local function validObjectiveCount(value)
    return isPublicValue(value) and type(value) == "number" and value >= 0 and value < math.huge;
end

-- Shared immutable fallback for renderer and sound snapshots.
local emptyTrackerList = {};

do
-- Midnight / modern Retail: CT_Tracker owns a replacement objectives tracker.
-- Blizzard owns Edit Mode geometry and saved layouts. Its native tracker
-- remains the selectable Objectives system inside Edit Mode.
local displayLevels = false;
local trackerReady = false;
local modernTrackerWidth = 300;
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
module._modernSubsectionHeaderTextSize = 12;
module._modernQuestTitleTextSize = 12;
module._modernNativeIconSize = 28;
module._modernObjectiveTextSize = 11;
-- Default swatch colors restore the original contextual highlights.
-- Keep these constants separate from CT_Library's mutable picker tables.
module._trackerTextColorDefaults = {
    zone = {0.78, 0.78, 0.78},
    subsection = {0.95, 0.82, 0.35},
    title = {1, 0.82, 0},
    objective = {1, 1, 1},
};
local modernObjectiveBulletSize = 24; -- points; preserves the Fix20 appearance.
module._modernObjectiveBulletColorMode = "Gradient"; -- preserve the original red-yellow-green gradient.
module._modernProgressBarColorMode = "Gradient"; -- independent from bullet color, including during combat.
module._modernQuestLevelColorMode = "Default"; -- retain the original five difficulty tiers by default.
module._modernQuestLevelCustomColors = defaultGradientColors();
module._modernObjectiveBulletCustomColors = defaultGradientColors();
module._modernProgressBarCustomColors = defaultGradientColors();
module._modernDividerColorMode = "Default";
module._modernDividerSize = 8;
module._modernDividerCustomColors = defaultGradientColors();
module._modernDividerGradientColors = {{1,0,0}, {1,1,0}, {0,1,0}};
module._dividerPaletteVersion = 0;
-- Match the tooltip's neutral gray starting point rather than opening
-- the picker at pure black, where changing only hue may look unchanged.
local modernTrackerBackdrop = { 0.25, 0.25, 0.25, 0.72 };
local modernTrackerBackgroundName = "Default";
local hideModernTrackerBorder = false;
local hideTrackerInCombat = true; -- enabled by default on the Midnight replacement tracker
local pendingHideTrackerInCombat; -- keep the combat visibility policy consistent with the prebound item layer
local modernTrackerClamped = false;
local modernTrackerLocked = true;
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
local nativeSuppression = {
	Noop = function() end,
	methods = {"AddContainer", "AssignModulesOrder", "SetModuleContainer", "UpdateAll"},
	-- Native Objectives' own OnEvent handles these three content events.
	-- Do not guess registrations for other frames or unregister them.
	events = {"QUEST_ACCEPTED", "ZONE_CHANGED", "ZONE_CHANGED_NEW_AREA"},
	hooked = setmetatable({}, {__mode="k"}),
};
local playerLevelFromEvent;

local function isModernCombatActive()
	if modernCombatActive ~= nil then return modernCombatActive end
	return InCombatLockdown and InCombatLockdown() and true or false;
end
local modernTracker;
-- Keep a stable indexed pool per row role/font template. Only unused
-- slots are retired; active slots stay parented and are updated in place.
local modernTrackerRowPool = {
    slots = {},
    empty = emptyTrackerList, -- read-only fallback for optional model lists
    sectionBuckets = {},
    -- Keep active saved bit assignments; Activities inherits the old monthly bit.
    sectionBits = {scenario=1, world=4, campaign=8, quests=16, achievements=32, collections=128, activities=256},
    sectionMask = 0,
    textColors = {},
    worldCollapsed = {},
    entryCollapsed = {},
};
local modernQuestTitleRows = {}; -- questID -> current quest-title button
local modernTrackedQuestButton;
local QUEST_TRACK_ARROW_SIZE = 14;
local QUEST_TITLE_ICON_GAP = 1;
local QUEST_TRACK_ARROW_TEXTURE = "Interface\\AddOns\\CT_Tracker\\Images\\TrackerNavigationArrow.tga";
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

-- Follow Blizzard's existing Edit Mode system without registering a fake
-- system or parenting protected controls to it. Explicit unlocked drags
-- save the active editable layout through the native Edit Mode API.
-- One dirty bit shares the tracker's existing event-driven layout scheduler.
local editLayout = { dirty = true, localHeight = 420 };
-- Independent tracker height for larger displays; native Edit Mode limits stay authoritative.
module._modernTrackerMaxHeight = 2160;

function editLayout.isEditing()
	if editLayout.active then return true end
	local active = trackerAPIValue(EditModeManagerFrame.IsEditModeActive, EditModeManagerFrame);
	return active == true;
end

function editLayout.canApply()
	return not editLayout.drag and not editLayout.isEditing() and not isModernCombatActive()
		and not (InCombatLockdown and InCombatLockdown());
end

function editLayout.hasEditorSampler()
	return modernTracker and modernTracker.ctEditorPreview and modernTracker:IsVisible();
end

function editLayout.request()
	editLayout.dirty = true;
	if not trackerReady then return end
	local editing = editLayout.isEditing();
	if isModernCombatActive() or (InCombatLockdown and InCombatLockdown()) then return end
	if editing then
		-- The visible editor already samples every UI frame. Wake the
		-- shared scheduler only when that sampler cannot run.
		editLayout.editorDirty = true;
		if not editLayout.hasEditorSampler() then modernTrackerEvents:Show(); end
	elseif not editLayout.drag then
		modernTrackerEvents:Show();
	end
end

function editLayout.readNumber(frame, method, ...)
	local value = trackerAPIValue(frame and frame[method], frame, ...);
	if type(value) == "number" and value == value and math.abs(value) < math.huge then return value end
end

-- Native Height is stored as a slider index, not a pixel count.
-- Prefer the current client's display definition; the Retail/Midnight
-- default is 400..1000 in increments of 10.
function editLayout.heightSpec()
	local setting = Enum and Enum.EditModeObjectiveTrackerSetting and Enum.EditModeObjectiveTrackerSetting.Height;
	if setting == nil then return end
	local system = Enum and Enum.EditModeSystem and Enum.EditModeSystem.ObjectiveTracker;
	local mgr = _G.EditModeSettingDisplayInfoManager;
	local spec = trackerAPIValue(function()
		if not mgr or system == nil or type(mgr.GetSystemSettingDisplayInfoMap) ~= "function" then return end
		local map = mgr:GetSystemSettingDisplayInfoMap(system);
		if not trackerReadableTable(map) then return end
		local info = map[setting];
		if not trackerReadableTable(info) then return end
		local lo, hi, step = info.minValue, info.maxValue, info.stepSize;
		if not isPublicValue(lo) or not isPublicValue(hi) or not isPublicValue(step)
			or type(lo) ~= "number" or type(hi) ~= "number" or type(step) ~= "number"
			or lo ~= lo or hi ~= hi or step ~= step or lo <= 0 or hi <= lo or step <= 0
			or math.abs(hi) == math.huge or math.abs(step) == math.huge
			or (hi-lo)/step > 1000 then return end
		return {setting=setting, low=lo, high=hi, step=step};
	end);
	return spec or {setting=setting, low=400, high=1000, step=10}, spec ~= nil;
end

function editLayout.configuredHeight(native, spec)
	if not native then return end
	spec = spec or editLayout.heightSpec();
	if not spec then return end
	local value = editLayout.readNumber(native, "GetSettingValue", spec.setting, false);
	if value == nil then
		local system = Enum and Enum.EditModeSystem and Enum.EditModeSystem.ObjectiveTracker;
		if system ~= nil then
			value = editLayout.readNumber(EditModeManagerFrame, "GetSettingValue", system, nil, spec.setting, false);
		end
	end
	if not value then return end
	if value >= 0 and value <= (spec.high-spec.low)/spec.step and value % 1 == 0 then
		value = spec.low + spec.step*value;
	end
	if value >= spec.low and value <= spec.high then return value end
end

-- An Edit Mode Objectives system may have independent top and bottom
-- points. Read both, not merely point #1 plus a guessed window height.
-- Each endpoint is expressed in UIParent units; neither CT's growth
-- direction nor its collapsed height can alter the native endpoints.
function editLayout.pointCoordinates(point, left, right, top, bottom)
	local horizontal = point:find("LEFT", 1, true) and "LEFT" or (point:find("RIGHT", 1, true) and "RIGHT" or "");
	local vertical = point:find("TOP", 1, true) and "TOP" or (point:find("BOTTOM", 1, true) and "BOTTOM" or "");
	local x = horizontal == "LEFT" and left or (horizontal == "RIGHT" and right or (left and right and (left + right) / 2));
	local y = vertical == "TOP" and top or (vertical == "BOTTOM" and bottom or (top and bottom and (top + bottom) / 2));
	return x, y, horizontal, vertical;
end

function editLayout.referenceCoordinates(native, relative, relativePoint, offsetX, offsetY, point, rect)
	if not isPublicValue(relative) or not isPublicValue(relativePoint)
		or not isPublicValue(offsetX) or not isPublicValue(offsetY) then return end
	if type(relative) == "string" then relative = _G[relative]; end
	if not relative then relative = trackerAPIValue(native.GetParent, native) or UIParent; end
	if relative == native or not relative or not isPublicValue(relative)
		or (type(relative) == "table" and canaccesstable and not canaccesstable(relative)) then return end
	if type(relative) ~= "table" and type(relative) ~= "userdata" then return end
	if type(relativePoint) ~= "string" then relativePoint = point; end
	if offsetX == nil then offsetX = 0; end
	if offsetY == nil then offsetY = 0; end
	if type(offsetX) ~= "number" or offsetX ~= offsetX or math.abs(offsetX) == math.huge
		or type(offsetY) ~= "number" or offsetY ~= offsetY or math.abs(offsetY) == math.huge then return end
	local relativeScale = editLayout.readNumber(relative, "GetEffectiveScale");
	if not relativeScale or relativeScale <= 0 then return end
	local rx, ry = editLayout.pointCoordinates(relativePoint,
		editLayout.readNumber(relative, "GetLeft"), editLayout.readNumber(relative, "GetRight"),
		editLayout.readNumber(relative, "GetTop"), editLayout.readNumber(relative, "GetBottom"));
	if not rx or not ry then return end
	-- Offsets from GetPoint are in the anchored frame's units.
	return rx * relativeScale / rect.nativeScale + offsetX,
		ry * relativeScale / rect.nativeScale + offsetY;
end

function editLayout.readPoint(native, index, rect)
	if type(native.GetPoint) ~= "function" then return end
	local ok, point, relative, relativePoint, offsetX, offsetY = pcall(native.GetPoint, native, index);
	if not ok or not isPublicValue(point) or type(point) ~= "string" then return end
	local x, y, horizontal, vertical = editLayout.pointCoordinates(point, rect.left, rect.right, rect.top, rect.bottom);
	-- Visible extents include screen clamping. Prefer each raw anchor when
	-- CT is unclamped, or native bounds can be stale after a layout switch.
	-- Never attach CT or secure items to that frame.
	if not x or not y or rect.useReferences then
		local rx, ry = editLayout.referenceCoordinates(native, relative, relativePoint, offsetX, offsetY, point, rect);
		if rx and ry then x, y = rx, ry; end
	end
	if not x or not y then return end
	return {x=x*rect.scale-rect.rootLeft, y=y*rect.scale-rect.rootBottom,
		horizontal=horizontal, vertical=vertical, point=point};
end

function editLayout.read()
	local native = getModernObjectiveTracker();
	if not native or not UIParent then return end
	local rootScale = editLayout.readNumber(UIParent, "GetEffectiveScale");
	local nativeScale = editLayout.readNumber(native, "GetEffectiveScale");
	if not rootScale or rootScale <= 0 or not nativeScale or nativeScale <= 0 then return end
	local rect = {
		nativeScale=nativeScale, scale=nativeScale/rootScale,
		-- Native bounds may already be screen-clamped on reload, when
		-- Blizzard's frame is still shown (but masked). In unclamped
		-- gameplay follow its raw anchors, not that translated rectangle.
		-- On Edit Mode exit the visible bounds can also be stale.
		useReferences=((not modernTrackerClamped or editLayout.paused) and not editLayout.isEditing())
			or trackerAPIValue(native.IsShown, native) == false,
		rootLeft=editLayout.readNumber(UIParent, "GetLeft") or 0,
		rootBottom=editLayout.readNumber(UIParent, "GetBottom") or 0,
		left=editLayout.readNumber(native, "GetLeft"), right=editLayout.readNumber(native, "GetRight"),
		top=editLayout.readNumber(native, "GetTop"), bottom=editLayout.readNumber(native, "GetBottom"),
	};
	if not rect.left or not rect.right or rect.right <= rect.left then rect.left, rect.right = nil, nil; end
	if not rect.top or not rect.bottom or rect.top <= rect.bottom then rect.top, rect.bottom = nil, nil; end
	local first, upper, lower, incomplete;
	local anchors = {};
	local count = editLayout.readNumber(native, "GetNumPoints") or 1;
	for i = 1, math.min(8, math.max(0, math.floor(count))) do
		local anchor = editLayout.readPoint(native, i, rect);
		if anchor then
			anchors[#anchors + 1] = anchor;
			first = first or anchor;
			if anchor.vertical == "TOP" then upper = upper or anchor;
			elseif anchor.vertical == "BOTTOM" then lower = lower or anchor; end
		else
			incomplete = true;
		end
	end
	if not first or (incomplete and editLayout.geometry) then return end

	local height;
	if upper and lower and upper.y > lower.y then
		-- Two explicit native anchors define the actual Edit Mode rectangle.
		-- Do not reconstruct either end from a possibly stale height setting.
		height = upper.y - lower.y;
	else
		-- With a single anchor, native collapse/empty content must not
		-- shrink the full available Edit Mode region. GetSettingValue can
		-- return the slider index (0..60) or its converted pixel height.
		local spec = editLayout.heightSpec();
		local nativeHeight = editLayout.configuredHeight(native, spec);
		if not nativeHeight then
			local actual = editLayout.readNumber(native, "GetHeight");
			if actual and actual > 0 and (not spec or actual >= spec.low) then nativeHeight = actual; end
		end
		height = nativeHeight and nativeHeight * rect.scale or (editLayout.geometry and editLayout.geometry.height);
		-- Do not invent an Edit Mode rectangle from a local height option.
		if not height then return end
		local fullHeight = height;
		if upper then
			lower = {x=upper.x, y=upper.y-fullHeight, horizontal=upper.horizontal};
		elseif lower then
			upper = {x=lower.x, y=lower.y+fullHeight, horizontal=lower.horizontal};
		else
			upper = {x=first.x, y=first.y+fullHeight/2, horizontal=first.horizontal};
			lower = {x=first.x, y=first.y-fullHeight/2, horizontal=first.horizontal};
		end
	end
	return {top=upper, bottom=lower, height=height, anchors=anchors, complete=not incomplete and #anchors == count};
end

function editLayout.nativeHeight(frame, geometry)
	geometry = geometry or editLayout.geometry;
	local scale = frame and editLayout.readNumber(frame, "GetEffectiveScale");
	local rootScale = UIParent and editLayout.readNumber(UIParent, "GetEffectiveScale");
	if geometry and geometry.height and geometry.height > 0 and scale and scale > 0 and rootScale and rootScale > 0 then
		-- The native rectangle is authoritative, including scaled heights.
		return geometry.height * rootScale / scale, true;
	end
	-- The setting can be readable before WoW has resolved the anchor
	-- rectangle (for example immediately after login).
	local native = getModernObjectiveTracker();
	local configured = editLayout.configuredHeight(native);
	local nativeScale = editLayout.readNumber(native, "GetEffectiveScale");
	if configured and nativeScale and nativeScale > 0 and scale and scale > 0 then
		return configured*nativeScale/scale, true;
	end
	return nil, false;
end

-- A CT-only height never changes the native Edit Mode rectangle. Its
-- top/bottom endpoint remains the anchor for the chosen growth direction.
function editLayout.height(frame, geometry)
	local height, native = editLayout.nativeHeight(frame, geometry);
	return editLayout.extendedHeight or height or editLayout.localHeight, native;
end

function editLayout.anchor(frame, upward, preview, scale, rootScale)
	local g = preview or editLayout.geometry;
	if not g then return false end
	if not preview and not editLayout.canApply() then return true end
	scale = scale or editLayout.readNumber(frame, "GetEffectiveScale");
	rootScale = rootScale or editLayout.readNumber(UIParent, "GetEffectiveScale");
	if not scale or scale <= 0 or not rootScale or rootScale <= 0 then return false end
	local edge = upward and g.bottom or g.top;
	if not edge then return false end
	local point = (upward and "BOTTOM" or "TOP") .. edge.horizontal;
	local x = edge.x * rootScale / scale;
	local y = edge.y * rootScale / scale;
	local a = frame.ctEditModeAnchor;
	if not a or a.point ~= point or a.x ~= x or a.y ~= y then
		frame:ClearAllPoints();
		frame:SetPoint(point, UIParent, "BOTTOMLEFT", x, y);
		if preview and a then
			a.point, a.x, a.y = point, x, y;
		else
			frame.ctEditModeAnchor = {point=point, x=x, y=y};
		end
	end
	return true;
end

function editLayout.refresh(frame)
	if not editLayout.dirty or not editLayout.canApply() then return false end
	editLayout.dirty = nil;
	if not frame then return false end
	local oldHeight = frame.ctEditModeHeight; -- an uninitialized height needs the first full layout
	local hadNativeHeight = frame.ctEditModeHasHeight == true;
	local oldAnchor = frame.ctEditModeAnchor;
	local geometry = editLayout.read();
	if editLayout.savedHeight then
		geometry = editLayout.finishHeightApplication(geometry);
	end
	if geometry then editLayout.geometry = geometry; end
	local savedMove = editLayout.savedMove;
	if savedMove then
		editLayout.savedMove = nil;
		if not geometry or math.abs(geometry.top.x - savedMove.x) > 1 or math.abs(geometry.top.y - savedMove.y) > 1 then
			-- Some clients persist the layout without reapplying the active
			-- system immediately. Keep following native geometry until reload.
			editLayout.message("Position saved, but WoW has not applied it yet. /reload to refresh Edit Mode.");
		end
	end
	-- Even if the game temporarily withholds geometry, apply the last
	-- good endpoint for the currently rendered direction.
	editLayout.anchor(frame, frame.ctTrackerGrowsUp);
	frame.ctEditModeHeight, frame.ctEditModeHasHeight = editLayout.height(frame);
	editLayout.syncHeightControl(frame, editLayout.geometry, frame.ctEditModeHeight, frame.ctEditModeHasHeight);
	-- A newly readable native height replaces temporary content sizing.
	return oldHeight ~= frame.ctEditModeHeight or hadNativeHeight ~= frame.ctEditModeHasHeight,
		oldAnchor ~= frame.ctEditModeAnchor;
end

-- Read and detach the native layout using the same validated service as
-- the one-time setup dialog. No native layouts are read during rendering.
function editLayout.layoutList()
    if not C_EditMode or type(C_EditMode.SaveLayouts) ~= "function"
        or not module.getTrackerEditModeLayouts or not EditModeManagerFrame then return end
    if trackerAPIValue(EditModeManagerFrame.HasActiveChanges, EditModeManagerFrame) == true then return end
    local data = module.getTrackerEditModeLayouts();
    if data then return trackerAPIValue(module.copyTrackerEditModePayload, data); end
end

function editLayout.layoutContext()
	return trackerAPIValue(function()
		local data = editLayout.layoutList();
		local layoutTypes = Enum and Enum.EditModeLayoutType;
		local objective = Enum and Enum.EditModeSystem and Enum.EditModeSystem.ObjectiveTracker;
		if not data or objective == nil then return end
		local layout = data.layouts[data.activeLayout];
		if not layout or (layout.layoutType ~= layoutTypes.Account and layout.layoutType ~= layoutTypes.Character)
			or type(layout.layoutName) ~= "string" or type(layout.systems) ~= "table" then return end
		local bridge = CT_Library.TrackerProfiles;
		if bridge and bridge.CanSave and not bridge.CanSave(layout) then return end
		local system;
		for _, entry in ipairs(layout.systems) do
			if entry.system == objective then
				if system then return end -- ambiguous system, do not save
				system = entry;
			end
		end
		if system and type(system.anchorInfo) == "table" and
			(system.anchorInfo2 == nil or type(system.anchorInfo2) == "table") then
			return {data=data, layout=layout, system=system};
		end
	end);
end

function editLayout.sameLayout(a, b)
	return a and b and a.data.activeLayout == b.data.activeLayout
		and a.layout.layoutName == b.layout.layoutName and a.layout.layoutType == b.layout.layoutType
		and a.layout.interfaceStyle == b.layout.interfaceStyle;
end

function editLayout.sameAnchor(a, b, tolerance)
	if a == nil or b == nil then return a == b end
	local function sameOffset(x, y)
		return x == y or (tolerance and type(x) == "number" and type(y) == "number" and math.abs(x-y) <= tolerance);
	end
	return a.point == b.point and a.relativeTo == b.relativeTo and a.relativePoint == b.relativePoint
		and sameOffset(a.offsetX, b.offsetX) and sameOffset(a.offsetY, b.offsetY);
end

function editLayout.message(message)
	if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
		DEFAULT_CHAT_FRAME:AddMessage("|cffffd200CT_Tracker:|r " .. message);
	elseif print then print("CT_Tracker: " .. message); end
end

function editLayout.heightEntry(system, setting)
	if type(system.settings) ~= "table" then return nil, false end
	local found;
	for _, entry in ipairs(system.settings) do
		if type(entry) ~= "table" then return nil, false end
		if entry.setting == setting then
			if found then return nil, false end
			found = entry;
		end
	end
	return found, true;
end

-- Persist a detached copy of the active custom layout using the game's
-- own save API. Verify anchors and, when resizing, the encoded setting.
function editLayout.persist(context, setting, rawHeight)
	local system = context.system;
	local ok, result = pcall(C_EditMode.SaveLayouts, context.data);
	if not ok or not isPublicValue(result) or result == false then
		return nil, "WoW refused the layout save. Make the change in Edit Mode and click Save.";
	end
	local saved = editLayout.layoutContext();
	if not editLayout.sameLayout(context, saved) or not editLayout.sameAnchor(system.anchorInfo, saved.system.anchorInfo, 0.001)
		or not editLayout.sameAnchor(system.anchorInfo2, saved.system.anchorInfo2, 0.001)
		or saved.system.isInDefaultPosition ~= system.isInDefaultPosition then
		return nil, "WoW did not confirm the layout save. Check Edit Mode before trying again.";
	end
	if setting ~= nil then
		local entry = editLayout.heightEntry(saved.system, setting);
		if not entry or entry.value ~= rawHeight then
			return nil, "WoW did not confirm the height save. Check Edit Mode before trying again.";
		end
	end
	return saved;
end

function editLayout.activate(context)
	if type(C_EditMode.SetActiveLayout) == "function" then
		pcall(C_EditMode.SetActiveLayout, context.data.activeLayout);
	end
	editLayout.request();
end

-- Only translate the Objectives system. Preserve both actual native
-- anchor points, its height settings, and every other layout/system.
function editLayout.savePosition(drag, dx, dy)
	local context = editLayout.layoutContext();
	if not editLayout.sameLayout(drag.context, context)
		or not editLayout.sameAnchor(drag.context.system.anchorInfo, context.system.anchorInfo)
		or not editLayout.sameAnchor(drag.context.system.anchorInfo2, context.system.anchorInfo2) then
		return false, "The active Edit Mode layout changed. Drag again.";
	end
	local anchors = drag.geometry.anchors;
	local function anchorInfo(anchor)
		return {point=anchor.point, relativeTo="UIParent", relativePoint="BOTTOMLEFT",
			offsetX=(anchor.x + dx)*drag.saveScale, offsetY=(anchor.y + dy)*drag.saveScale};
	end
	local system = context.system;
	system.anchorInfo = anchorInfo(anchors[1]);
	system.anchorInfo2 = anchors[2] and anchorInfo(anchors[2]) or nil;
	system.isInDefaultPosition = false;
	local saved, failure = editLayout.persist(context);
	if not saved then return false, failure end
	editLayout.savedMove = {x=drag.geometry.top.x + dx, y=drag.geometry.top.y + dy};
	editLayout.activate(context);
	return true;
end

-- Convert native size units to the custom frame's size units.
function editLayout.heightScale(frame, scale, nativeScale)
	nativeScale = nativeScale or editLayout.readNumber(getModernObjectiveTracker(), "GetEffectiveScale");
	scale = scale or editLayout.readNumber(frame, "GetEffectiveScale");
	if nativeScale and nativeScale > 0 and scale and scale > 0 then return nativeScale/scale end
end

function editLayout.requestedHeight(value, frame, spec, scale)
	spec = spec or editLayout.heightSpec();
	scale = scale or editLayout.heightScale(frame);
	if not spec or not scale then return end
	local raw = math.floor((value/scale-spec.low)/spec.step + 0.5);
	raw = math.max(0, math.min(math.floor((spec.high-spec.low)/spec.step), raw));
	return (spec.low + raw*spec.step)*scale, raw, spec.setting;
end

function editLayout.saveHeight(frame, geometry, value)
	if not geometry or not geometry.complete then
		return false, "Native Objectives geometry is unavailable. Resize in Edit Mode.";
	end
	local context = editLayout.layoutContext();
	if not context then
		return false, "Select or create a custom Edit Mode layout before changing the tracker height.";
	end
	local height, raw, setting = editLayout.requestedHeight(value, frame);
	local native = getModernObjectiveTracker();
	local nativeScale = editLayout.readNumber(native, "GetEffectiveScale");
	local localScale = editLayout.readNumber(native, "GetScale");
	local rootScale = editLayout.readNumber(UIParent, "GetEffectiveScale");
	local frameScale = editLayout.readNumber(frame, "GetEffectiveScale");
	if not height or not nativeScale or nativeScale <= 0 or not localScale or localScale <= 0
		or not rootScale or rootScale <= 0 or not frameScale or frameScale <= 0 then
		return false, "Native Objectives height is unavailable. Resize in Edit Mode.";
	end
	local system = context.system;
	local entry, readable = editLayout.heightEntry(system, setting);
	if not readable then return false, "The native Height setting could not be read."; end
	if not entry then
		entry = {setting=setting}; system.settings[#system.settings+1] = entry;
	end
	local upward = growModernTrackerUpward;
	local edge = upward and geometry.bottom or geometry.top;
	local saveScale = rootScale/nativeScale*localScale;
	local nativeHeight = height*frameScale/rootScale;
	-- Explicitly resize the native system. A single vertical anchor lets
	-- Blizzard's own Height slider resize the Objectives box afterwards;
	-- two fixed vertical anchors would constrain SetHeight. Preserve the
	-- current growth edge (including its horizontal alignment).
	system.anchorInfo = {point=(upward and "BOTTOM" or "TOP")..edge.horizontal,
		relativeTo="UIParent", relativePoint="BOTTOMLEFT", offsetX=edge.x*saveScale, offsetY=edge.y*saveScale};
	system.anchorInfo2 = nil;
	system.isInDefaultPosition = false;
	entry.value = raw;
	local saved, failure = editLayout.persist(context, setting, raw);
	if not saved then return false, failure end
	editLayout.savedHeight = {context=saved, setting=setting, raw=raw,
		height=nativeHeight, upward=upward, x=edge.x, y=edge.y};
	editLayout.activate(context);
	return true;
end

function editLayout.heightApplied(expected, geometry)
	if not geometry or not geometry.height then return false end
	local edge = expected.upward and geometry.bottom or geometry.top;
	return math.abs(geometry.height-expected.height) <= 1
		and math.abs(edge.x-expected.x) <= 1 and math.abs(edge.y-expected.y) <= 1;
end

function editLayout.finishHeightApplication(geometry)
	local expected = editLayout.savedHeight;
	editLayout.savedHeight = nil;
	if editLayout.heightApplied(expected, geometry) then return geometry end
	-- Never call the editor's internal UpdateLayoutInfo from addon code.
	-- The saved native layout is authoritative. If the native update has
	-- not arrived, continue waiting for its normal layout event or reload.
	local native = editLayout.layoutContext();
	if native then
		-- A subsequent native layout switch or edit takes precedence.
		if not editLayout.sameLayout(expected.context, native) then return geometry end
		local entry = editLayout.heightEntry(native.system, expected.setting);
		if not entry or entry.value ~= expected.raw
			or not editLayout.sameAnchor(expected.context.system.anchorInfo, native.system.anchorInfo, 0.001)
			or not editLayout.sameAnchor(expected.context.system.anchorInfo2, native.system.anchorInfo2, 0.001) then return geometry end
	end
	if not editLayout.heightApplied(expected, geometry) then
		editLayout.message("Height saved, but WoW has not applied it yet. /reload to refresh Edit Mode.");
	end
	return geometry;
end

-- Apply the native edit box's clamp temporarily, leaving Blizzard's
-- original frame policy intact after leaving the editor.
function editLayout.applyNativeClamp()
	local native = getModernObjectiveTracker();
	if not native or isModernCombatActive() or (InCombatLockdown and InCombatLockdown()) then return end
	if editLayout.nativeClamp and editLayout.nativeClamp.frame ~= native then
		pcall(editLayout.nativeClamp.frame.SetClampedToScreen, editLayout.nativeClamp.frame, editLayout.nativeClamp.value);
		editLayout.nativeClamp = nil;
	end
	if not editLayout.nativeClamp then
		local old = trackerAPIValue(native.IsClampedToScreen, native);
		if type(old) ~= "boolean" or type(native.SetClampedToScreen) ~= "function" then return end
		editLayout.nativeClamp = {frame=native, value=old};
	end
	pcall(native.SetClampedToScreen, native, modernTrackerClamped);
end

function editLayout.restoreNativeClamp()
	local old = editLayout.nativeClamp;
	if not old or isModernCombatActive() or (InCombatLockdown and InCombatLockdown()) then return end
	pcall(old.frame.SetClampedToScreen, old.frame, old.value);
	editLayout.nativeClamp = nil;
end

-- The editor owns the native geometry. Suppress its content manager only
-- after native initialization, and never mutate manager slots in combat.
function nativeSuppression.canChange()
	return not isModernCombatActive() and not (InCombatLockdown and InCombatLockdown());
end

function nativeSuppression.canApply()
	return nativeSuppression.worldReady and nativeSuppression.canChange() and not editLayout.isEditing();
end

function nativeSuppression.request()
	nativeSuppression.pending = true;
	if not trackerReady then return end
	-- Conceal the native content before the staged layout or sound scan.
	-- Leave the frame shown so the first native geometry read is unchanged.
	if nativeSuppression.starting and not editLayout.isEditing() and nativeSuppression.canChange() then
		nativeSuppression.suppress(true);
	end
	if nativeSuppression.canApply() then modernTrackerEvents:Show(); end
end

-- The native Selection frame ignores its parent's alpha. Keep the
-- native system shown and editable, but make its quest content invisible.
-- Restore the original opacity only after hiding the native system on exit.
function editLayout.restoreNativeVisual()
	local old = editLayout.nativeVisual;
	if not old or not nativeSuppression.canChange() then return end
	editLayout.nativeVisual = nil;
	if not pcall(old.frame.SetAlpha, old.frame, old.alpha) then
		editLayout.nativeVisual = old;
		return false;
	end
	return true;
end

function editLayout.hideNativeContent(frame)
	if not frame then return true end
	if not nativeSuppression.canChange() then return false end
	local old = editLayout.nativeVisual;
	if old and old.frame ~= frame then
		if not editLayout.restoreNativeVisual() then return false end
		old = nil;
	end
	-- On older editor templates, do not conceal the user's drag handle.
	local selection = frame.Selection;
	if editLayout.isEditing() and selection and type(selection.IsIgnoringParentAlpha) == "function"
		and trackerAPIValue(selection.IsIgnoringParentAlpha, selection) == false then
		if old then editLayout.restoreNativeVisual(); end
		return false;
	end
	local alpha = editLayout.readNumber(frame, "GetAlpha");
	if alpha == nil or type(frame.SetAlpha) ~= "function" then return false end
	if not old then editLayout.nativeVisual = {frame=frame, alpha=alpha}; end
	if alpha == 0 then return true end
	local ok = pcall(frame.SetAlpha, frame, 0);
	return ok and editLayout.readNumber(frame, "GetAlpha") == 0;
end

function nativeSuppression.hide(frame)
	if frame ~= getModernObjectiveTracker() then return end
	-- SetShown can invoke Show as well. If the native tracker is already
	-- hidden and no editor opacity needs restoring, there is no work.
	local shown = not frame.IsShown or frame:IsShown();
	if not shown and not editLayout.nativeVisual then return end
	if editLayout.isEditing() then
		-- If the editor opens before the CT preview exists, leave Blizzard's
		-- content visible until the normal editor handoff takes place.
		if nativeSuppression.starting and not (modernTracker and modernTracker.ctEditorPreview) then
			return editLayout.restoreNativeVisual();
		end
		return editLayout.hideNativeContent(frame);
	end
	if nativeSuppression.starting then
		if shown then return editLayout.hideNativeContent(frame); end
		return;
	end
	if frame.IsProtected and frame:IsProtected() and not nativeSuppression.canChange() then return end
	if shown then pcall(frame.Hide, frame); end
	editLayout.restoreNativeVisual();
end

-- Only restore our own replacements. Do not overwrite another addon's
-- later change. Known frame registrations are restored for Edit Mode;
-- full native initialization is performed by WoW again on reload.
function nativeSuppression.restore()
	if not nativeSuppression.active or not nativeSuppression.canChange() then return end
	local manager, frame = nativeSuppression.manager, nativeSuppression.frame;
	for name, original in pairs(nativeSuppression.originals) do
		if manager[name] == nativeSuppression.Noop then manager[name] = original; end
	end
	for _, event in ipairs(nativeSuppression.registered) do
		if frame.RegisterEvent then pcall(frame.RegisterEvent, frame, event); end
	end
	nativeSuppression.active = nil;
	nativeSuppression.frame, nativeSuppression.manager = nil, nil;
	nativeSuppression.originals, nativeSuppression.registered = nil, nil;
	nativeSuppression.lastSortMapID = nil;
end

function nativeSuppression.apply()
	if not nativeSuppression.pending or not nativeSuppression.canApply() then return end
	nativeSuppression.pending = nil;
	local frame, manager = getModernObjectiveTracker(), _G.ObjectiveTrackerManager;
	if not frame or not trackerReadableTable(manager) or type(frame.UnregisterAllEvents) ~= "function"
		or type(frame.IsEventRegistered) ~= "function" or type(frame.RegisterEvent) ~= "function" then return end
	-- Wait until the native editor has populated its systems. A late addon
	-- load or world/regen event will retry, not an idle polling loop.
	if type(EditModeManagerFrame.IsInitialized) == "function"
		and trackerAPIValue(EditModeManagerFrame.IsInitialized, EditModeManagerFrame) ~= true then return end
	if nativeSuppression.active then
		if nativeSuppression.frame == frame and nativeSuppression.manager == manager then return end
		nativeSuppression.restore();
	end
	local originals, registered = {}, {};
	for _, name in ipairs(nativeSuppression.methods) do
		local original = manager[name];
		if type(original) ~= "function" then return end -- unsupported client, visual fallback
		originals[name] = original;
	end
	for _, event in ipairs(nativeSuppression.events) do
		local subscribed, readable = trackerAPIValue(frame.IsEventRegistered, frame, event);
		if not readable or type(subscribed) ~= "boolean" then return end
		if subscribed then registered[#registered+1] = event; end
	end
	-- The supplied full suppression: stop all four manager entry points,
	-- disconnect the native Objectives frame and hide it. Apply once per
	-- gameplay interval, not once per quest rebuild or on every frame.
	local ok = pcall(function()
		for _, name in ipairs(nativeSuppression.methods) do manager[name] = nativeSuppression.Noop; end
		frame:UnregisterAllEvents();
	end);
	if not ok then
		for name, original in pairs(originals) do
			if manager[name] == nativeSuppression.Noop then manager[name] = original; end
		end
		for _, event in ipairs(registered) do pcall(frame.RegisterEvent, frame, event); end
		return;
	end
	nativeSuppression.active = true;
	nativeSuppression.frame, nativeSuppression.manager = frame, manager;
	nativeSuppression.originals, nativeSuppression.registered = originals, registered;
	nativeSuppression.hide(frame);
end

function nativeSuppression.suppress(early)
	local blizzard = getModernObjectiveTracker();
	if not blizzard then return end
	-- Only the normal layout path, after reading native geometry, may
	-- replace the temporary opacity mask with full gameplay suppression.
	if not early then nativeSuppression.starting = nil; end
	if not nativeSuppression.hooked[blizzard] then
		nativeSuppression.hooked[blizzard] = true;
		-- Secure visibility post-hooks retain the native editor's selection.
		local showHooked;
		if hooksecurefunc then
			showHooked = pcall(hooksecurefunc, blizzard, "Show", nativeSuppression.hide);
			if type(blizzard.SetShown) == "function" then
				pcall(hooksecurefunc, blizzard, "SetShown", function(self, show)
					if isPublicValue(show) and show then nativeSuppression.hide(self); end
				end);
			end
			if type(blizzard.SetAlpha) == "function" then
				pcall(hooksecurefunc, blizzard, "SetAlpha", function(self, alpha)
					local old = editLayout.nativeVisual;
					if old and old.frame == self and isPublicValue(alpha) and alpha ~= 0
						and (nativeSuppression.starting or editLayout.isEditing()) and nativeSuppression.canChange() then
						pcall(self.SetAlpha, self, 0);
					end
				end);
			end
			-- Existing geometry observers are still needed in the editor.
			for _, method in ipairs({"SetPoint", "SetAllPoints", "SetScale", "UpdateSystem", "UpdateSystemSettingValue"}) do
				if type(blizzard[method]) == "function" then pcall(hooksecurefunc, blizzard, method, editLayout.request); end
			end
		end
		if not showHooked and blizzard.HookScript then
			blizzard:HookScript("OnShow", nativeSuppression.hide); -- older API fallback
		end
		if blizzard.HookScript then blizzard:HookScript("OnSizeChanged", editLayout.request); end
		editLayout.request();
		if not early then nativeSuppression.request(); end
	end
	nativeSuppression.hide(blizzard);
end

-- Some objectives have no usable numeric progress (e.g. speak to an NPC).
-- Reject missing, restricted, non-finite, or negative counts before
-- performing arithmetic or adding them to the objective label.
local function trackerMapID(value)
	if isPublicValue(value) and type(value) == "number" and value > 0 and value < math.huge and value % 1 == 0 then return value end
end

local function validLogCount(value)
	return validObjectiveCount(value) and value % 1 == 0;
end

-- Share public quest fields with a pending sound batch, not live API tables.
-- Any quest/bag/zone/combat event invalidates this short-lived cache.
local questReadFields = {
	info = {"questID", "isHeader", "title", "level", "difficultyLevel", "isComplete",
		"campaignID", "questClassification", "sortAsNormalQuest"},
	objectives = {"type", "objectiveType", "text", "finished", "numRequired", "numFulfilled"},
};
local function copyPublicQuestFields(record, fields)
	if not trackerReadableTable(record) then return nil end
	local copy = {};
	for _, key in ipairs(fields) do
		local value = record[key];
		if not isPublicValue(value) then return nil end
		local kind = type(value);
		if kind ~= "nil" and kind ~= "string" and kind ~= "number" and kind ~= "boolean" then return nil end
		copy[key] = value;
	end
	return copy;
end

function module.readTrackerQuestData(kind, key)
	if not C_QuestLog or not trackerMapID(key) then return nil end
	local getter;
	if kind == "info" then getter = C_QuestLog.GetInfo;
	elseif kind == "objectives" then getter = C_QuestLog.GetQuestObjectives;
	else return nil; end
	local cache = module.ctQuestReadBatch;
	local bucket = cache and cache[kind];
	if bucket and bucket[key] then return bucket[key] end
	local value = trackerAPIValue(getter, key);
	if bucket and trackerReadableTable(value) then
		local copy;
		if kind == "info" then
			copy = copyPublicQuestFields(value, questReadFields.info);
		else
			copy = {};
			for i, objective in ipairs(value) do
				local record = copyPublicQuestFields(objective, questReadFields.objectives);
				if not record then copy = nil; break end
				copy[i] = record;
			end
		end
		bucket[key] = copy;
	end
	return value;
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
local function captureCombatDockLayout(frame, rootScale, rootLeft, rootBottom, rootWidth)
	if not frame or not UIParent then return combatDockLayout end
	local up = frame.ctTrackerGrowsUp == true;
	local right = frame:GetRight();
	local edge = up and frame:GetBottom() or frame:GetTop();
	if not right or not edge then return combatDockLayout end
	local scale = frame:GetEffectiveScale() / (rootScale or UIParent:GetEffectiveScale());
	local x, y = right * scale - (rootLeft or UIParent:GetLeft() or 0), edge * scale - (rootBottom or UIParent:GetBottom() or 0);
	local scaledWidth = frame:GetWidth() * scale;
	local width = math.max(1, math.min(scaledWidth, rootWidth or UIParent:GetWidth() or scaledWidth));
	if not combatDockLayout or combatDockLayout.right ~= x or combatDockLayout.edge ~= y
		or combatDockLayout.width ~= width or combatDockLayout.scale ~= scale or combatDockLayout.upward ~= up then
		combatDockLayout = {right=x, edge=y, width=width, scale=scale, upward=up};
	end
	return combatDockLayout;
end
local questItemOverlayReady = false;
local questItemOverlayCondition;

local function questItemInCombat()
	return isModernCombatActive() or (InCombatLockdown and InCombatLockdown());
end

local function getGameSuperTrackedQuestID()
	local getter = C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID or GetSuperTrackedQuestID;
	local id, readable = trackerAPIValue(getter);
	if not readable then return nil, false end
	if trackerMapID(id) then return id, true end
	if id == nil or id == 0 then return nil, true end -- explicit no active quest
	return nil, false; -- malformed data is not an explicit untrack
end

local function trackingTime()
	return GetTime and GetTime() or 0;
end

local function isModernQuestStillWatched(questID)
	local watchAt = C_QuestLog and (C_QuestLog.GetQuestIDForQuestWatchIndex or C_QuestLog.GetQuestIDForQuestWatch);
	if not C_QuestLog or not C_QuestLog.GetNumQuestWatches or not watchAt then return nil end
	local count = trackerAPIValue(C_QuestLog.GetNumQuestWatches);
	if not validLogCount(count) then return nil end
	local incomplete = false;
	for i = 1, count do
		local id = trackerAPIValue(watchAt, i);
		if trackerMapID(id) then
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
	if trackerMapID(id) then
		modernSelection.hint = {id=id, time=trackingTime()};
	elseif id == nil or id == 0 then
		modernSelection.hint = {time=trackingTime()};
	else return end
	-- Wake the existing scheduler for explicit API selections even if the
	-- native event is missing. Never perform a layout from inside the hook.
	if trackerReady and modernTracker and not questItemInCombat() and not editLayout.isEditing() then
		modernTrackerEvents.ctSelectionDirty = true;
		modernTrackerEvents:Show();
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

-- Store one positive quest ID per character in the tracker's account-wide
-- runtime SavedVariable. Keep it outside CT_Library's exportable options.
function modernSelection.save(id)
	local key = modernSelection.savedKey;
	if not key or modernSelection.startupID or not pinModernTrackedQuest then return end
	local state = CT_TrackerTrackedQuests;
	if type(state) ~= "table" then
		if not id then return end
		state = {};
		CT_TrackerTrackedQuests = state;
	end
	if state[key] ~= id then state[key] = id; end
end

function modernSelection.loadSaved()
	if modernSelection.savedKey then
		if modernSelection.startupID and nativeSuppression.worldReady and not modernSelection.startupDeadline then
			modernSelection.startupDeadline = trackingTime() + 15;
		end
		return;
	end
	local key = trackerAPIValue(UnitGUID, "player");
	if type(key) ~= "string" or key == "" then return end
	modernSelection.savedKey = key;
	local state = CT_TrackerTrackedQuests;
	if modernSelection.clearSavedOnLoad then
		modernSelection.clearSavedOnLoad = nil;
		if type(state) == "table" then state[key] = nil; end
		return;
	end
	local id = type(state) == "table" and trackerMapID(state[key]);
	if pinModernTrackedQuest then
		modernSelection.startupID = id;
		if id and nativeSuppression.worldReady then modernSelection.startupDeadline = trackingTime() + 15; end
	else
		if type(state) == "table" then state[key] = nil; end
	end
end

function modernSelection.startupRetry()
	return modernSelection.startupID and nativeSuppression.worldReady and not modernSelection.startupDormant
		and not questItemInCombat() and not editLayout.isEditing();
end

function modernSelection.cancelStartup()
	modernSelection.startupID, modernSelection.startupDeadline, modernSelection.loginUntil = nil, nil, nil;
	modernSelection.startupDormant, modernSelection.loginWatches = nil, nil;
end

local function releaseModernSelection(id, explicit)
	if modernSelection.startupID == id then modernSelection.cancelStartup(); end
	local state = CT_TrackerTrackedQuests;
	if modernSelection.savedKey and type(state) == "table" and state[modernSelection.savedKey] == id then
		modernSelection.save(nil);
	end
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
	local realName = trackerAPIValue(GetRealZoneText);
	realName = type(realName) == "string" and realName ~= "" and realName or nil;
	local name = realName and string.lower(realName);
	local mapID = trackerMapID(trackerAPIValue(C_Map and C_Map.GetBestMapForUnit, "player"));
	local old = modernObservedTrackingZone;
	if old and ((name and old.name and name ~= old.name) or (mapID and old.map and mapID ~= old.map)) then
		beginModernZonePinHold();
	end
	if old then
		if name then old.name = name; end
		if mapID then old.map = mapID; end
	elseif name or mapID then
		modernObservedTrackingZone = {name=name, map=mapID};
	end
	return mapID, realName;
end

local function getModernSuperTrackedQuestID(live, readable)
	if readable == nil then live, readable = getGameSuperTrackedQuestID(); end
	if not pinModernTrackedQuest then return live end
	if modernSelection.startupID then
		local hint = modernSelection.hint;
		if modernSelection.startupDormant and readable and hint and hint.id == live
			and trackingTime() - hint.time <= 2 then
			modernSelection.cancelStartup();
			if not live then modernSelection.save(nil); end
		else return live; end
	end
	if readable and live == modernSelection.id and not modernZonePin and not modernSelection.hint
		and not modernSelection.released then return live end
	if modernSelection.released then
		local hint = modernSelection.hint;
		if readable and (live ~= modernSelection.released
			or (hint and hint.id == live and trackingTime()-hint.time <= 2)) then
			modernSelection.released = nil;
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
	-- A positive explicit map selection supersedes a recovery hold.
	-- Automatic internal changes and late nil clears still use the guard.
	if held and explicit and live and live ~= held.id then
		modernZonePin, held = nil, nil;
		modernSelection.zoneUntil, modernSelection.loginUntil, modernSelection.loginWatches = nil, nil, nil;
	end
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
			modernSelection.save(nil);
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
		if explicit then
			modernSelection.recent = nil;
			modernSelection.loginUntil, modernSelection.loginWatches = nil, nil;
		elseif remembered and (not modernSelection.recent or now - modernSelection.recent.time > 2) then
			modernSelection.recent = {id=remembered, time=now};
		end
		local watched = isModernQuestStillWatched(live);
		modernSelection.id = watched ~= false and live or nil;
		if watched ~= nil then modernSelection.save(watched and live or nil); end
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

-- Clear only the selected navigation target, never the quest watch.
-- Suppress the hook's external-intent hint for our own explicit action.
function modernSelection.clearNative()
	modernSelection.internal = true;
	local result, readable = trackerAPIValue(C_SuperTrack and C_SuperTrack.ClearAllSuperTracked);
	modernSelection.internal = nil;
	if not readable or result == false then setNativeTrackedQuest(0); end
end

-- The early watch list can be empty or restricted. Restore only after
-- entering the world and confirming that the saved quest is still watched.
-- A short retry window uses the existing scheduler; later log events can
-- still recover restricted data without a permanent startup timer.
function modernSelection.restoreSaved(watched, snapshot)
	local id = modernSelection.startupID;
	if not id or not nativeSuppression.worldReady or not pinModernTrackedQuest
		or questItemInCombat() or editLayout.isEditing() then return false end
	local now = trackingTime();
	modernSelection.startupDeadline = modernSelection.startupDeadline or now + 15;
	if watched == false and now > modernSelection.startupDeadline then
		modernSelection.cancelStartup();
		modernSelection.save(nil);
		return false;
	end
	if watched ~= true then
		if now > modernSelection.startupDeadline then modernSelection.startupDormant = true; end
		return false;
	end
	local live, readable = getGameSuperTrackedQuestID();
	if not readable then
		if now > modernSelection.startupDeadline then modernSelection.startupDormant = true; end
		return false;
	end
	modernSelection.cancelStartup();
	modernZonePin = nil;
	modernSelection.id = id;
	modernSelection.released, modernSelection.recent, modernSelection.hint = nil, nil, nil;
	modernSelection.zoneUntil = now + 15;
	modernSelection.loginUntil, modernSelection.loginWatches = now + 6, snapshot;
	if live ~= id then
		beginModernZonePinHold(id);
		setNativeTrackedQuest(id);
	end
	return true;
end

-- Keep the native Quest Log / World Map selection in sync with the
-- replacement tracker. SetSelectedQuest updates the map's quest details
-- context; SetSuperTrackedQuestID updates the map's active tracked quest
-- and navigation POI through Blizzard's normal event flow.
modernSelection.selectQuestForMap = function(questID)
	if not trackerMapID(questID) then return end
	if C_QuestLog and type(C_QuestLog.SetSelectedQuest) == "function" then
		pcall(C_QuestLog.SetSelectedQuest, questID);
	elseif type(SelectQuestLogEntry) == "function" then
		local index = trackerAPIValue(C_QuestLog and C_QuestLog.GetLogIndexForQuestID, questID);
		if trackerMapID(index) then pcall(SelectQuestLogEntry, index); end
	end
	setNativeTrackedQuest(questID);
end

modernSelection.isAcceptedQuestInLog = function(questID)
	if not C_QuestLog then return false end
	if type(C_QuestLog.GetLogIndexForQuestID) == "function" then
		local index = trackerAPIValue(C_QuestLog.GetLogIndexForQuestID, questID);
		if validLogCount(index) then return index > 0 end
	end
	if type(C_QuestLog.GetNumQuestLogEntries) == "function" and type(C_QuestLog.GetInfo) == "function" then
		local count = trackerAPIValue(C_QuestLog.GetNumQuestLogEntries);
		if validLogCount(count) then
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
	modernSelection.cancelStartup();
	modernZonePin = nil;
	modernSelection.id = questID;
	if watched == true then modernSelection.save(questID); end
	modernSelection.recent = nil;
	modernSelection.hint = nil;
	modernSelection.released = nil;
	modernSelection.zoneUntil = nil;
	modernSelection.selectQuestForMap(questID);
	-- Acceptance, native watch changes and the following log update often
	-- arrive together. Apply the selection now; let the existing scheduler
	-- consume the pending data once in this same OnUpdate.
	modernTrackerEvents.ctTrackerDirty = true;
	modernTrackerEvents.ctImmediateData = true;
	modernTrackerEvents:Show();
	return true;
end

-- UnregisterAllEvents also removes the native frame's automatic watch
-- behavior. Preserve the game's preference when CT's auto-pin is disabled.
-- Do not call any native tracker layout functions to do this.
function nativeSuppression.handleQuestEvent(event, questID)
	if not nativeSuppression.active or not C_QuestLog then return end
	if event == "QUEST_ACCEPTED" then
		if autoTrackMostRecentAcceptedQuest or not trackerMapID(questID) then return end
		local getCVar = (C_CVar and C_CVar.GetCVarBool) or GetCVarBool;
		if trackerAPIValue(getCVar, "autoQuestWatch") ~= true then return end
		local bounty = trackerAPIValue(C_QuestLog.IsQuestBounty, questID);
		local task = trackerAPIValue(C_QuestLog.IsQuestTask, questID);
		if bounty ~= false or task ~= false then return end
		local count = trackerAPIValue(C_QuestLog.GetNumQuestWatches);
		local maximum = Constants and Constants.QuestWatchConsts and Constants.QuestWatchConsts.MAX_QUEST_WATCHES;
		if validLogCount(count) and isPublicValue(maximum) and type(maximum) == "number"
			and count < maximum then trackerAPIValue(C_QuestLog.AddQuestWatch, questID); end
	elseif event == "ZONE_CHANGED_NEW_AREA" then
		trackerAPIValue(C_QuestLog.SortQuestWatches);
	elseif event == "ZONE_CHANGED" then
		local mapID = trackerAPIValue(C_Map and C_Map.GetBestMapForUnit, "player");
		if trackerMapID(mapID) and mapID ~= nativeSuppression.lastSortMapID then
			nativeSuppression.lastSortMapID = mapID;
			trackerAPIValue(C_QuestLog.SortQuestWatches);
		end
	end
end

local function autoTrackAcceptedQuest(questID)
	if not autoTrackMostRecentAcceptedQuest or not trackerMapID(questID) then return end
	-- QUEST_ACCEPTED can arrive before the quest is visible in C_QuestLog.
	-- Queue the newest accepted quest and retry on subsequent frames and
	-- QUEST_LOG_UPDATE instead of silently dropping the one early attempt.
	modernSelection.pendingAutoTrackQuestID = questID;
	modernSelection.pendingAutoTrackElapsed = 0;
	modernSelection.pendingAutoTrackAttempts = 0;
end

function modernSelection.canProcessPendingAutoTrackQuest()
	return modernSelection.pendingAutoTrackQuestID and autoTrackMostRecentAcceptedQuest
		and not questItemInCombat() and not editLayout.isEditing();
end

modernSelection.processPendingAutoTrackQuest = function(elapsed)
	-- Automatic watch/selection writes are not necessary during lockdown
	-- or while Blizzard owns the editor. Keep the latest acceptance for
	-- the next regen/exit wakeup without consuming its retry budget.
	if not modernSelection.canProcessPendingAutoTrackQuest() then return end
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
	if live and modernSelection.hint and modernSelection.hint.id == live
		and now - modernSelection.hint.time <= 2 then return end
	if not zonePinGuardActive() then
		local hint = modernSelection.hint;
		if (hint and now - hint.time <= 2 and hint.id == live) or (live and live ~= held.lastLive) then return end
	end
	if isModernQuestStillWatched(held.id) == false then return end
	held.attempts = held.attempts + 1;
	held.nextRetry = now + math.min(4, 0.45 * 2 ^ (held.attempts - 1));
	setNativeTrackedQuest(held.id);
end

local function refreshModernTrackedQuestArrow(questID)
	local frame = modernTracker;
	if not frame or not frame.activeQuestArrow then return end
	local arrow = frame.activeQuestArrow;
	if modernTrackerCollapsed then questID = nil; end
	local row = questID and modernQuestTitleRows[questID] or nil;
	-- A single reusable texture moves to the active quest's current row.
	-- It is in the scrolling content, not an independent clickable frame.
	local x, y = row and row.ctTrackerArrowOffset, row and (row.ctTrackerArrowY or 3);
	if row ~= modernTrackedQuestButton or arrow.ctAnchorX ~= x or arrow.ctAnchorY ~= y then
		arrow:ClearAllPoints();
		if row then arrow:SetPoint("TOPLEFT", row, "TOPLEFT", x, -y); end
		modernTrackedQuestButton, arrow.ctAnchorX, arrow.ctAnchorY = row, x, y;
	end
	if row then
		if not arrow:IsShown() then arrow:Show(); end
	elseif arrow:IsShown() then
		arrow:Hide();
	end
end

syncModernTrackedQuest = function()
	-- Release the short-lived watch snapshot even when no data event follows.
	if modernSelection.loginUntil and trackingTime() > modernSelection.loginUntil then
		modernSelection.loginUntil, modernSelection.loginWatches = nil, nil;
	end
	-- Active login recovery uses the existing clock, not another ticker.
	if modernSelection.startupRetry() and modernSelection.restoreSaved(isModernQuestStillWatched(modernSelection.startupID)) then
		-- A missed log event can leave even a recovered quest with no row.
		if updateModernTracker then updateModernTracker(true); end
		return;
	end
	local live, readable = getGameSuperTrackedQuestID();
	-- Zone events and data refreshes already update geography. On idle
	-- polls only consult it when native navigation changes or is uncertain.
	-- A missed zone event is still detected before accepting a changed ID.
	if pinModernTrackedQuest and (modernZonePin or not readable or live ~= modernSelection.id) then
		observeModernTrackingZone();
		if modernZonePin then
			maintainModernZonePin();
			live, readable = getGameSuperTrackedQuestID();
		end
	end
	-- Rebuild once when the visible tracked quest changes. Only that
	-- row reserves space for the navigation marker; idle ticks do not
	-- rebuild or re-read the quest log.
	-- Even a collapsed tracker must persist native map changes.
	local selected = getModernSuperTrackedQuestID(live, readable);
	local questID = not modernTrackerCollapsed and selected or nil;
	local frame = modernTracker;
	if not frame then return end
	if pinModernTrackedQuest and not modernTrackerCollapsed then
		local desired = questID and modernQuestTitleRows[questID] and questID or nil;
		if not desired and questID and modernTrackerRowPool.sectionCollapsed("scenario") then
			local snapshot = frame.ctTrackerRenderSnapshot;
			for _, entry in ipairs(snapshot and snapshot.instanceQuests or modernTrackerRowPool.empty) do
				if entry.id == questID then desired = questID; break end
			end
		end
		if desired ~= modernPinnedQuestID and updateModernTracker then
			-- A restricted log can prevent a pin relayout. Do not retry the
			-- same failed request at navigation polling frequency.
			local requested, now = questID or false, trackingTime();
			if frame.ctPinLayoutRequest ~= requested or now >= (frame.ctPinRetryAt or 0) then
				frame.ctPinLayoutRequest, frame.ctPinRetryAt = requested, now + 0.5;
				updateModernTracker(true);
			end
			if frame.ctBadgeSelectedID ~= desired then modernTrackerRowPool.reconcileQuestBadgeSelection(frame, desired); end
			return;
		end
	end
	frame.ctPinLayoutRequest, frame.ctPinRetryAt = nil, nil;
	local desired = questID and modernQuestTitleRows[questID] and questID or nil;
	if desired ~= frame.ctLayoutTrackedQuestID then
		-- Even with pinning disabled, a changed marker can alter a title's
		-- wrapping. Re-layout once rather than overlaying the quest text.
		if frame:IsVisible() and updateModernTracker and frame.ctArrowLayoutRequest ~= (desired or false) then
			frame.ctArrowLayoutRequest = desired or false;
			updateModernTracker(true);
		end
		-- If quest information is restricted or layout is deferred, do
		-- not display an old arrow or retry on every polling tick.
		if frame.ctLayoutTrackedQuestID ~= desired and frame.activeQuestArrow:IsShown() then
			frame.activeQuestArrow:Hide();
		end
		if frame.ctBadgeSelectedID ~= desired then modernTrackerRowPool.reconcileQuestBadgeSelection(frame, desired); end
		return;
	end
	frame.ctArrowLayoutRequest = desired or false;
	if frame.ctBadgeSelectedID ~= desired then modernTrackerRowPool.reconcileQuestBadgeSelection(frame, desired); end
	refreshModernTrackedQuestArrow(desired);
end

function modernSelection.pollInterval(timer)
	if not timer then
		return modernSelection.eventTracking and not modernZonePin and not modernSelection.hint and 0.5 or 0.15;
	end
	local held = modernZonePin;
	if modernSelection.startupRetry() then return 0.5 end
	if modernSelection.hint or (held and held.attempts < 6 and trackingTime() <= held.retryUntil) then return 0.15 end
	-- Idle native selection is event-driven; keep a slow fallback for
	-- missed notifications and a faster one on clients without the event.
	return modernSelection.eventTracking and 2 or 0.5;
end

-- WoW timers sleep in the engine between callbacks. Use the old frame
-- sampler on clients without a working ticker and during active dragging.
function modernSelection.stopWatchdog(frame)
	if frame.ctWatchdogTimer then
		frame.ctWatchdogTimer:Cancel();
		frame.ctWatchdogTimer, frame.ctWatchdogInterval = nil, nil;
	end
end

function modernSelection.updateWatchdog(frame)
	if not frame or not frame.ctTrackerTick or frame.ctEditorPreview then return end
	local ticker = C_Timer and C_Timer.NewTicker;
	local active = frame.ctTrackerTickActive and not frame.ctStartupPreview and not editLayout.active and not editLayout.paused;
	local visible = active and frame:IsVisible();
	local interval;
	if visible and type(ticker) == "function" and not frame.ctWatchdogFailed and not editLayout.drag then
		interval = modernSelection.pollInterval(true);
		if #questItemRows > 0 and not isModernCombatActive() then interval = math.min(interval, 0.5); end
	end
	if frame.ctWatchdogTimer and frame.ctWatchdogInterval ~= interval then modernSelection.stopWatchdog(frame); end
	if interval and not frame.ctWatchdogTimer then
		local timer;
		timer = trackerAPIValue(ticker, interval, function()
			if not timer or frame.ctWatchdogTimer ~= timer then return end
			if not frame:IsVisible() or frame.ctEditorPreview or editLayout.active or editLayout.paused then
				modernSelection.stopWatchdog(frame);
				return;
			end
			frame.ctTrackerTick(frame, interval);
			modernSelection.updateWatchdog(frame);
		end);
		if timer and type(timer.Cancel) == "function" then
			frame.ctWatchdogTimer, frame.ctWatchdogInterval = timer, interval;
		else frame.ctWatchdogFailed = true; end
	end
	local mode = active and not frame.ctWatchdogTimer and "frame" or "sleep";
	if frame.ctWatchdogMode ~= mode then
		frame.ctWatchdogMode = mode;
		frame:SetScript("OnUpdate", mode == "frame" and frame.ctTrackerTick or nil);
	end
end

local function validQuestLevel(value)
	return isPublicValue(value) and type(value) == "number" and value > 0 and value < math.huge;
end

local function getModernQuestLevels(info)
	local level = validQuestLevel(info.level) and info.level or nil;
	local difficultyLevel = validQuestLevel(info.difficultyLevel) and info.difficultyLevel or nil;
	if not difficultyLevel and C_QuestLog and C_QuestLog.GetQuestDifficultyLevel then
		local value = trackerAPIValue(C_QuestLog.GetQuestDifficultyLevel, info.questID);
		if validQuestLevel(value) then difficultyLevel = value; end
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
		local r, g, b;
		if mode == "Custom Gradient" then
			r, g, b = module.trackerCustomGradientRGB(module._modernQuestLevelCustomColors, fraction);
		else
			-- Easy green -> equal yellow -> hard red.
			r, g, b = math.min(1, 2 * fraction), math.min(1, 2 * (1 - fraction)), 0;
		end
		return string.format("|cff%02x%02x%02x",
			math.floor(r * 255 + 0.5), math.floor(g * 255 + 0.5), math.floor(b * 255 + 0.5));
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

local function getQuestSpecialItem(index, info, prior)
	local getter = GetQuestLogSpecialItemInfo;
	if not getter then return nil, true end
	local ok, link, icon, charges, showWhenComplete = pcall(getter, index);
	if not ok or not isPublicValue(link) or not isPublicValue(icon) then return nil, false end
	if type(link) ~= "string" or link == "" or (type(icon) ~= "number" and type(icon) ~= "string") then return nil, true end
	local itemID = prior and prior.link == link and prior.itemID or tonumber(link:match("item:(%d+)"));
	if not itemID or itemID <= 0 then return nil, true end
	-- Finished quests only keep a shortcut when the client explicitly says
	-- to keep it for the turn-in. Do not infer a collectible item from text.
	local complete, readable = false, true;
	if C_QuestLog and C_QuestLog.IsComplete then
		local value, valid = trackerAPIValue(C_QuestLog.IsComplete, info.questID);
		readable = valid and type(value) == "boolean";
		complete = readable and value == true;
	elseif isPublicValue(info.isComplete) then
		complete = info.isComplete == true or info.isComplete == 1;
	else readable = false; end
	if complete and not (isPublicValue(showWhenComplete) and showWhenComplete == true) then return nil, readable and isPublicValue(showWhenComplete) end
	if not isPublicValue(charges) then readable = false; end
	if not validObjectiveCount(charges) then charges = 0 end
	if prior and prior.link == link and prior.icon == icon and prior.charges == charges and prior.itemID == itemID then
		return prior, readable;
	end
	return { link = link, icon = icon, charges = charges, itemID = itemID }, readable;
end

function modernTrackerRowPool.hideTooltip() GameTooltip:Hide(); end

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

local function ensureQuestItemOverlay(staging)
	if questItemInCombat() then return questItemOverlayReady end
	if not (RegisterAttributeDriver or RegisterStateDriver) then return false end
	if not questItemOverlay then
		questItemOverlay = CreateFrame("Frame", "CT_Core_MidnightQuestItemOverlay", UIParent, "SecureHandlerStateTemplate");
		questItemOverlay:SetAllPoints(UIParent);
		questItemOverlay:EnableMouse(false);
		questItemOverlay:SetFrameStrata("MEDIUM");
		questItemOverlay:SetFrameLevel(modernTracker:GetFrameLevel() + 8);
	end
	if not questItemCombatOverlay then
		if staging and module.ctStartupYield then module.ctStartupYield("Combat item overlay"); end
		if questItemInCombat() then return false end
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
	if staging and module.ctStartupYield then module.ctStartupYield("Secure visibility drivers"); end
	if questItemInCombat() then return false end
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

local function acquireQuestItemButton(index, combatDock, staging)
	local pool = combatDock and questItemCombatButtons or questItemButtons;
	local parent = combatDock and questItemCombatOverlay or questItemOverlay;
	local button = pool[index];
	if not button then
		button = CreateFrame("Button", nil, parent, "SecureActionButtonTemplate");
		if staging then button:Hide(); end
		button:RegisterForClicks("LeftButtonDown", "LeftButtonUp");
		button:SetAttribute("type1", "item");
		button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD");
		button.icon = button:CreateTexture(nil, "ARTWORK");
		button.icon:SetAllPoints(button);
		button.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93);
		button.count = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
		button.count:SetPoint("BOTTOMRIGHT", button, "BOTTOMRIGHT", -2, 2);
		button:SetScript("OnEnter", showQuestItemTooltip);
		button:SetScript("OnLeave", modernTrackerRowPool.hideTooltip);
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
	if not visual or visual.ctArtShown == shown then return end
	visual.ctArtShown = shown;
	if shown then visual.icon:Show(); visual.count:Show();
	else visual.icon:Hide(); visual.count:Hide(); end
end

local function hideTrackerQuestItemButtons(retire)
	if modernTracker then modernTracker.ctItemGeometry = nil; end
	for i, button in pairs(questItemButtons) do
		if retire then modernTrackerRowPool.retireItemButton(button); else setQuestItemButtonHidden(button); end
		setQuestItemRowArtVisible(i, true);
	end
end

function modernTrackerRowPool.retireItemButton(button)
	setQuestItemButtonHidden(button);
	if button.boundItemID then
		button:SetAttribute("item1", nil);
		button.boundItemID, button.questItem = nil, nil;
	end
end

local function hideQuestItemButtons()
	if questItemInCombat() then return end
	hideTrackerQuestItemButtons(true);
	for _, button in ipairs(questItemCombatButtons) do modernTrackerRowPool.retireItemButton(button); end
	questItemCombatDockExtent = 0;
end

local function syncQuestItemCombatButtons(staging)
	-- Every watched quest-item shortcut is prebound, even when its
	-- row is currently outside the scroll viewport. The dock follows
	-- logical quest priority, including the upward tracker layout.
	local hiddenItems = modernTracker and modernTracker.ctSectionCombatItems;
	local count = hideTrackerInCombat and (hiddenItems and #hiddenItems or #questItemRows) or 0;
	local layout = combatDockLayout;
	if not layout then count = 0; end
	local scale = layout and layout.scale or 1;
	local size, gap = QUEST_ITEM_SIZE * scale, 6 * scale;
	local width = layout and layout.width or size;
	local columns = math.max(1, math.floor((width + gap) / (size + gap)));
	local point = layout and layout.upward and "BOTTOM" or "TOP";
	if not staging then questItemCombatDockExtent = count > 0 and (math.ceil(count / columns) * (size + gap) - gap) or 0; end
	for i = 1, count do
		if staging then
			if module.ctStartupYield then module.ctStartupYield("Combat quest item"); end
			if questItemInCombat() or editLayout.isEditing() or modernTrackerEvents.ctTrackerDirty then return end
		end
		local source = growModernTrackerUpward and count - i + 1 or i;
		local button = acquireQuestItemButton(i, true, staging);
		bindQuestItemButton(button, hiddenItems and hiddenItems[source] or questItemRows[source].item);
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
		if not staging and not button:IsShown() then button:Show(); end
	end
	if staging then return end
	for i = count + 1, #questItemCombatButtons do
		modernTrackerRowPool.retireItemButton(questItemCombatButtons[i]);
	end
end

local function syncQuestItemButtons(staging)
	-- The scroll hook passes a frame, not the explicit cold-start flag.
	staging = staging == true;
	if not staging and (modernTrackerEvents.ctStartupThread or (modernTracker and modernTracker.ctStartupPreview)) then return end
	-- Protected positions, attributes and visibility never change from
	-- ordinary Lua during lockdown, including option edits and scrolling.
	if questItemInCombat() then return end
	if editLayout.isEditing() then return end
	local frame = modernTracker;
	-- Progress-only quests need the same position snapshot, even when no
	-- secure item buttons exist. Share root coordinates with visible items.
	local visible = frame and (staging or frame:IsVisible());
	local rootScale, parentLeft, parentBottom;
	if visible then
		rootScale = UIParent:GetEffectiveScale();
		parentLeft, parentBottom = UIParent:GetLeft() or 0, UIParent:GetBottom() or 0;
		captureCombatDockLayout(frame, rootScale, parentLeft, parentBottom, UIParent:GetWidth());
	end
	if not visible or modernTrackerCollapsed or not (staging and frame.scroll:IsShown() or frame.scroll:IsVisible()) then
		if not staging then hideQuestItemButtons(); end
		return;
	end
	if #questItemRows == 0 then
		if frame.ctSectionCombatItems and #frame.ctSectionCombatItems > 0 and hideTrackerInCombat and ensureQuestItemOverlay(staging) then
			if not staging then hideTrackerQuestItemButtons(true); end
			syncQuestItemCombatButtons(staging);
		elseif not staging then hideQuestItemButtons(); end
		return;
	end
	if not ensureQuestItemOverlay(staging) then if not staging then hideQuestItemButtons(); end; return end
	local scroll = frame.scroll;
	local left, top, bottom, right = scroll:GetLeft(), scroll:GetTop(), scroll:GetBottom(), scroll:GetRight();
	if not left or not top or not bottom or not right then
		syncQuestItemCombatButtons(staging);
		if not staging then hideTrackerQuestItemButtons(); end; return;
	end
	local scrollOffset = scroll:GetVerticalScroll() or 0;
	local scale = scroll:GetEffectiveScale() / rootScale;
	local contentWidth, padding = frame.content:GetWidth(), frame.ctTrackerContentTopPadding or 0;
	local g = frame.ctItemGeometry;
	-- The inexpensive geometry check supports dragging, scrolling and external
	-- scale/anchor changes. Rebind only on a changed snapshot or row rebuild.
	if g and g.left == left and g.top == top and g.bottom == bottom and g.right == right
		and g.offset == scrollOffset and g.scale == scale and g.parentLeft == parentLeft
		and g.parentBottom == parentBottom and g.width == contentWidth and g.padding == padding
		and g.dock == combatDockLayout and g.hideInCombat == hideTrackerInCombat then return end
	if not staging then
		frame.ctItemGeometry = {left=left, top=top, bottom=bottom, right=right, offset=scrollOffset,
			scale=scale, parentLeft=parentLeft, parentBottom=parentBottom, width=contentWidth,
			padding=padding, dock=combatDockLayout, hideInCombat=hideTrackerInCombat};
	end
	syncQuestItemCombatButtons(staging);
	for i, row in ipairs(questItemRows) do
		if staging then
			if module.ctStartupYield then module.ctStartupYield("Visible quest item"); end
			if questItemInCombat() or editLayout.isEditing() or modernTrackerEvents.ctTrackerDirty then return end
		end
		local itemLeft = row.side == 1 and (left + 4) or (left + contentWidth - QUEST_ITEM_SIZE - 4);
		-- In upward mode a short list is bottom-aligned in the viewport.
		-- Keep the independent secure click target on the visible item art.
		local itemTop = top + scrollOffset - row.y - padding;
		-- Don't create a secure click target until its art fits in the
		-- viewport. The separate combat pool is still fully prebound.
		-- Don't leave invisible click targets over the header, outside the
		-- scroll viewport or on another quest when the list is scrolled.
		if itemTop <= top + 0.5 and itemTop - QUEST_ITEM_SIZE >= bottom - 0.5 and itemLeft >= left - 0.5 and itemLeft + QUEST_ITEM_SIZE <= right + 0.5 then
			local x, y, size = itemLeft * scale - parentLeft, itemTop * scale - parentBottom, QUEST_ITEM_SIZE * scale;
			local button = acquireQuestItemButton(i, false, staging);
			bindQuestItemButton(button, row.item);
			if button.overlayX ~= x or button.overlayY ~= y or button.overlaySize ~= size then
				button:SetSize(size, size);
				button:ClearAllPoints();
				button:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x, y);
				button.overlayX, button.overlayY, button.overlaySize = x, y, size;
			end
			if not staging then
				if not button:IsShown() then button:Show(); end
				-- Only one copy of the art is rendered for a fully visible row.
				setQuestItemRowArtVisible(i, false);
			end
		elseif not staging then
			local button = questItemButtons[i];
			if button then modernTrackerRowPool.retireItemButton(button); end
			setQuestItemRowArtVisible(i, true);
		end
	end
	if staging then return end
	-- On-screen buttons are a sparse index pool; do not use # or ipairs.
	for i, button in pairs(questItemButtons) do
		if i > #questItemRows then modernTrackerRowPool.retireItemButton(button); end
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
		iconFrame:SetScript("OnLeave", modernTrackerRowPool.hideTooltip);
		questItemVisuals[index] = iconFrame;
	end
	iconFrame.questItem = item;
	if iconFrame.ctItemSide ~= modernQuestItemSide or iconFrame.ctItemY ~= y then
		iconFrame:ClearAllPoints();
		if modernQuestItemSide == 1 then
			iconFrame:SetPoint("TOPLEFT", frame.content, "TOPLEFT", 4, -y);
		else
			iconFrame:SetPoint("TOPRIGHT", frame.content, "TOPRIGHT", -4, -y);
		end
		iconFrame.ctItemSide, iconFrame.ctItemY = modernQuestItemSide, y;
	end
	if iconFrame.ctItemIcon ~= item.icon then
		iconFrame.icon:SetTexture(item.icon);
		iconFrame.ctItemIcon = item.icon;
	end
	if iconFrame.ctItemCharges ~= item.charges then
		iconFrame.count:SetText(item.charges > 0 and tostring(item.charges) or "");
		iconFrame.ctItemCharges = item.charges;
	end
	iconFrame.icon:SetDesaturated(questItemInCombat() and true or false);
	setQuestItemRowArtVisible(index, true);
	if not iconFrame:IsShown() then iconFrame:Show(); end
	-- The visual already has a stable pool slot. Reuse its descriptor
	-- rather than allocating a new row table on every layout.
	local row = iconFrame.ctItemRow;
	if not row then row = {}; iconFrame.ctItemRow = row; end
	row.item, row.y, row.side = item, y, modernQuestItemSide;
	questItemRows[index] = row;
end

local function applyModernTrackerBorder()
	local frame = modernTracker;
	if not frame then return end
	-- Defer native frame styling until combat ends.
	if isModernCombatActive() or frame.ctTrackerBorderHidden == hideModernTrackerBorder then return end
	frame:SetBackdropBorderColor(0.45, 0.45, 0.45, hideModernTrackerBorder and 0 or 0.9);
	frame.ctTrackerBorderHidden = hideModernTrackerBorder;
end

local function applyModernTrackerBackdrop()
	local frame = modernTracker;
	local texture = frame and frame.backgroundTexture;
	if not texture then return end
	applyModernTrackerBorder();
	local path, useSolidColor, r, g, b;
	if module.resolveModernTrackerBackground then
		path, useSolidColor, r, g, b = module.resolveModernTrackerBackground(modernTrackerBackgroundName);
	end
	-- Keep the default independent of the Solid swatch, even if the
	-- background resolver is unavailable.
	if not path then
		path, useSolidColor, r, g, b = "Interface\\Tooltips\\UI-Tooltip-Background", false, 0.09, 0.09, 0.19;
	end
	local pathChanged = frame.ctTrackerBackgroundPath ~= path;
	if pathChanged then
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
	r, g, b = r or 1, g or 1, b or 1;
	local a = modernTrackerBackdrop[4];
	if pathChanged or frame.ctBackdropR ~= r or frame.ctBackdropG ~= g or frame.ctBackdropB ~= b or frame.ctBackdropA ~= a then
		texture:SetVertexColor(r, g, b, a);
		frame.ctBackdropR, frame.ctBackdropG, frame.ctBackdropB, frame.ctBackdropA = r, g, b, a;
	end
end

-- Capture the actual screen edge before changing the growth anchor.
-- Both modes keep the same rectangle on switching direction if possible;
-- subsequent height changes, collapse and expansion keep that edge fixed.
local function setModernTrackerGrowthAnchor(frame, upward)
	if editLayout.anchor(frame, upward) then return end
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
		local h = frame:GetHeight() or 40;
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

-- Drag only the ordinary tracker frame, never a protected quest-item
-- overlay. Capture the full native rectangle even when CT is collapsed.
function editLayout.startDrag(frame)
	if modernTrackerLocked or frame.ctStartupPreview or not editLayout.canApply() then return end
	-- A clamp or scale option may have invalidated the anchor this frame.
	local heightChanged = editLayout.refresh(frame);
	if heightChanged then updateModernTracker(); end
	local native = getModernObjectiveTracker();
	local geometry = editLayout.read();
	local context = editLayout.layoutContext();
	local nativeScale = editLayout.readNumber(native, "GetEffectiveScale");
	local localScale = editLayout.readNumber(native, "GetScale");
	local rootScale = editLayout.readNumber(UIParent, "GetEffectiveScale");
	if not context then
		local bridge = CT_Library.TrackerProfiles;
		if bridge and bridge.EnsureLayout then
			bridge.EnsureLayout();
		else
			editLayout.message("Select or create a custom Edit Mode layout before moving the tracker.");
		end
		return;
	end
	if not geometry or not geometry.complete or #geometry.anchors > 2 or not geometry.height
		or not nativeScale or nativeScale <= 0 or not localScale or localScale <= 0
		or not rootScale or rootScale <= 0 or not frame.ctEditModeAnchor then
		editLayout.message("Edit Mode position is unavailable. Try moving Objectives in Edit Mode.");
		return;
	end
	editLayout.drag = {frame=frame, context=context, geometry=geometry, anchor=frame.ctEditModeAnchor,
		saveScale=rootScale/nativeScale*localScale, upward=frame.ctTrackerGrowsUp};
	frame:StartMoving();
	modernSelection.updateWatchdog(frame);
end

function editLayout.finishDrag(frame, cancel)
	local drag = editLayout.drag;
	if not drag or drag.frame ~= frame then return end
	frame:StopMovingOrSizing();
	editLayout.drag = nil;
	local saved, failure;
	if not cancel and not modernTrackerLocked and editLayout.canApply() then
		local scale = editLayout.readNumber(frame, "GetEffectiveScale");
		local rootScale = editLayout.readNumber(UIParent, "GetEffectiveScale");
		local edge = drag.upward and drag.geometry.bottom or drag.geometry.top;
		local x, y = editLayout.pointCoordinates((drag.upward and "BOTTOM" or "TOP") .. edge.horizontal,
			editLayout.readNumber(frame, "GetLeft"), editLayout.readNumber(frame, "GetRight"),
			editLayout.readNumber(frame, "GetTop"), editLayout.readNumber(frame, "GetBottom"));
		if x and y and scale and rootScale and scale > 0 and rootScale > 0 then
			local dx = x*scale/rootScale - (editLayout.readNumber(UIParent, "GetLeft") or 0) - edge.x;
			local dy = y*scale/rootScale - (editLayout.readNumber(UIParent, "GetBottom") or 0) - edge.y;
			if math.abs(dx) >= 0.1 or math.abs(dy) >= 0.1 then
				saved, failure = editLayout.savePosition(drag, dx, dy);
			end
		end
	end
	frame.ctEditModeAnchor = nil;
	if not saved then
		-- A denied/cancelled move must not leave an unsaved position.
		-- This is the ordinary CT frame, so restoring it is combat safe.
		local a = drag.anchor;
		frame:ClearAllPoints();
		frame:SetPoint(a.point, UIParent, "BOTTOMLEFT", a.x, a.y);
		frame.ctEditModeAnchor = a;
		if failure then editLayout.message(failure); end
	end
	if frame.SetUserPlaced then frame:SetUserPlaced(false); end
	editLayout.request();
	if drag.refresh then
		modernTrackerEvents.ctTrackerDirty = true;
		modernTrackerEvents.ctTrackerForceLayout = true;
		modernTrackerEvents:Show();
	end
	syncQuestItemButtons();
	modernSelection.updateWatchdog(frame);
end

function editLayout.cancelDrag()
	if editLayout.drag then editLayout.finishDrag(editLayout.drag.frame, true); end
end

local function createModernTracker()
	if modernTracker or not UIParent then return modernTracker end
	local frame = CreateFrame("Frame", "CT_Core_MidnightObjectivesTracker", UIParent, "BackdropTemplate");
	if modernTrackerEvents.ctStartupThread then frame:Hide(); end
	frame.ctTrackerGrowsUp = false;
	-- Establish geometry before converting the default anchor, including
	-- a fresh login where the upward option is already saved.
	frame:SetSize(math.max(180, math.min(600, tonumber(modernTrackerWidth) or 300)),
		editLayout.height(frame) or 40);
	frame:SetFrameStrata("MEDIUM");
	-- Only the explicit unlocked drag gesture changes native layout data.
	frame:SetClampedToScreen(modernTrackerClamped);
	frame:SetMovable(true);
	frame:EnableMouse(not modernTrackerLocked);
	frame:RegisterForDrag("LeftButton");
	frame:SetScript("OnDragStart", editLayout.startDrag);
	frame:SetScript("OnDragStop", function(self) editLayout.finishDrag(self); end);
	frame:SetBackdrop({
		edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
		edgeSize = 12,
		insets = { left = 3, right = 3, top = 3, bottom = 3 },
	});
	local background = frame:CreateTexture(nil, "BACKGROUND", nil, -1);
	background:SetPoint("TOPLEFT", frame, "TOPLEFT", 3, -3);
	background:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -3, 3);
	frame.backgroundTexture = background;
	if module.ctStartupYield then module.ctStartupYield("Tracker title"); end
	-- Quest refreshes or external UI changes may try to show the frame while the
	-- combat-hide option is active. Enforce the visibility rule at the frame
	-- itself, not only in the refresh routine.
	frame:SetScript("OnShow", function(self)
		if hideTrackerInCombat and isModernCombatActive() then
			if not combatVisibilityCaptured then
				trackerWasShownBeforeCombat = true;
				combatVisibilityCaptured = true;
			end
			self:Hide();
		else
			if modernSelection.scheduleHiddenPoll then modernSelection.scheduleHiddenPoll(modernTrackerEvents, false); end
			modernSelection.updateWatchdog(self);
		end
	end);

	local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge");
	title:SetPoint("TOPLEFT", frame, "TOPLEFT", 12, -10);
	title:SetText("Objectives");
	frame.title = title;
	if module.ctStartupYield then module.ctStartupYield("Tracker toggle"); end

	-- Tracker-wide disclosure, independent of quest collapse states.
	local trackerToggle = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate");
	trackerToggle:SetSize(24, 22);
	trackerToggle:SetPoint("LEFT", title, "RIGHT", 8, 0);
	trackerToggle:SetText("-");
	trackerToggle.ctQuestControlTooltip = true;
	trackerToggle:RegisterForClicks("LeftButtonUp", "RightButtonUp");
	trackerToggle:SetScript("OnClick", function(self, button)
		if frame.ctStartupPreview or editLayout.isEditing() or questItemInCombat() or not showModernTrackerToggle then return end
		if button == "RightButton" then modernTrackerRowPool.toggleAllSections(); return end
		modernTrackerCollapsed = not modernTrackerCollapsed;
		updateModernTracker();
	end);
	trackerToggle:SetScript("OnEnter", function(self)
		if not showModernQuestControlTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
		GameTooltip:SetText(modernTrackerCollapsed and "Expand tracker" or "Collapse tracker");
		GameTooltip:AddLine("Right-click: Expand or collapse all subsections", 1, 1, 1);
		GameTooltip:Show();
	end);
	trackerToggle:SetScript("OnLeave", modernTrackerRowPool.hideTooltip);
	frame.trackerToggle = trackerToggle;
	if module.ctStartupYield then module.ctStartupYield("Tracker checkbox"); end

	-- Title-bar checkbox controls every quest at once: unchecked expands all,
	-- checked collapses all. Individual quest disclosure buttons remain available.
	local collapseAllCheck = CreateFrame("CheckButton", nil, frame, "UICheckButtonTemplate");
	collapseAllCheck:SetSize(22, 22);
	collapseAllCheck:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -8, -7);
	local collapseAllLabel = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
	collapseAllLabel:SetPoint("RIGHT", collapseAllCheck, "LEFT", -2, 0);
	collapseAllLabel:SetText("Collapse quests");
	collapseAllCheck:SetScript("OnClick", function(self)
		if frame.ctStartupPreview or editLayout.isEditing() then self:SetChecked(not self:GetChecked()); return end
		if not showModernCollapseQuests then return end
		local collapse = self:GetChecked() and true or false;
		local numEntries = trackerAPIValue(C_QuestLog and C_QuestLog.GetNumQuestLogEntries);
		if not validLogCount(numEntries) then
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
	collapseAllCheck:SetScript("OnLeave", modernTrackerRowPool.hideTooltip);
	frame.collapseAllCheck = collapseAllCheck;
	frame.collapseAllLabel = collapseAllLabel;
	if module.ctStartupYield then module.ctStartupYield("Tracker scroll frame"); end

	local scroll = CreateFrame("ScrollFrame", "CT_Core_MidnightObjectivesScroll", frame, "UIPanelScrollFrameTemplate");
	scroll:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -8);
	scroll:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -28, 10);
	if module.ctStartupYield then module.ctStartupYield("Tracker content"); end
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
	frame:HookScript("OnHide", function(self)
        modernTrackerRowPool.hideNativeIconTooltip();
		modernSelection.stopWatchdog(self);
		editLayout.cancelDrag();
		hideQuestItemButtons();
		modernTrackerEvents:Show(); -- Wake hidden pin polling if needed.
	end);
	scroll:HookScript("OnVerticalScroll", syncQuestItemButtons);
    scroll:HookScript("OnVerticalScroll", modernTrackerRowPool.closeNativeIconTooltip);
	local itemSyncElapsed = 0;
	local trackedQuestElapsed = 0;
	frame.ctTrackerTick = function(self, elapsed)
		-- Editing is a visual preview of the last rendered quest rows.
		-- Suspend gameplay polling until the editor closes.
		if editLayout.active or editLayout.paused then return end
		-- Check the game's active quest, including selections made in the
		-- map/quest log. Only a changed pin needs a quest-row rebuild.
		trackedQuestElapsed = trackedQuestElapsed + elapsed;
		if self.ctTrackerHasWatched ~= false or modernZonePin or modernSelection.startupRetry() or (autoTrackMostRecentAcceptedQuest and modernSelection.pendingAutoTrackQuestID) then
			if trackedQuestElapsed >= modernSelection.pollInterval(self.ctWatchdogTimer) then
				if editLayout.isEditing() then return end
				trackedQuestElapsed = 0;
				syncModernTrackedQuest();
			end
		else trackedQuestElapsed = 0; end
		-- No item rows means there are no secure click targets to reposition.
		if #questItemRows > 0 and not isModernCombatActive() then
			itemSyncElapsed = itemSyncElapsed + elapsed;
			-- Engine dragging needs frequent sampling. Otherwise scroll,
			-- layout and scale callbacks already update immediately; keep a
			-- low-rate watchdog for unexpected external geometry changes.
			if itemSyncElapsed >= (editLayout.drag and 0.05 or 0.5) then
				itemSyncElapsed = 0;
				-- The sync itself checks lockdown and editor state.
				syncQuestItemButtons();
			end
		else
			itemSyncElapsed = 0;
		end
		if self.ctTrackerHasWatched == false and #questItemRows == 0 and not modernZonePin
			and not modernSelection.startupRetry() and not (autoTrackMostRecentAcceptedQuest and modernSelection.pendingAutoTrackQuestID) then
			self.ctTrackerTickActive = false;
			modernSelection.updateWatchdog(self);
		end
	end;
	frame.ctTrackerTickActive = true;
	modernTracker = frame;
	applyModernTrackerBackdrop();
	modernSelection.updateWatchdog(frame);

	-- A safe default until the hidden native frame has real geometry.
	frame:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -45, -180);

	return frame;
end

-- Set only this FontString, preserving its inherited font face and flags.
-- Do not change shared GameFont objects used by the rest of the UI.
module.setTrackerFontSize = function(region, pointSize)
	if not pointSize or not region.GetFont or not region.SetFont then return end
	local font, size, flags = region:GetFont();
	if type(font) == "string" and type(size) == "number" and size > 0 and size ~= pointSize then
		region:SetFont(font, pointSize, flags or "");
	end
end

-- Each role retains just its high-water mark of simultaneous UI objects.
-- A layout advances the slot cursors; no detach, free-list transfers or
-- hide/show cycle for rows that remain in use.
function modernTrackerRowPool.beginLayout(retainOrdinary)
	for _, bucket in pairs(modernTrackerRowPool.slots) do bucket.used = retainOrdinary and not bucket.section and bucket.active or 0; end
	-- A full quest layout can change the ID under the tooltip. Content-only
	-- updates that retain those rows do not need to close it.
	if not retainOrdinary then
        modernTrackerRowPool.hideNativeIconTooltip();
		local owner = GameTooltip and GameTooltip.GetOwner and GameTooltip:GetOwner();
		if owner and owner.ctQuestControlTooltip then GameTooltip:Hide(); end
	end
end

function modernTrackerRowPool.take(key)
	local slots = modernTrackerRowPool.slots;
	local bucket = slots[key];
	if not bucket then
		bucket = {used = 0, active = 0};
		slots[key] = bucket;
	end
	bucket.used = bucket.used + 1;
	return bucket[bucket.used], bucket;
end

function modernTrackerRowPool.store(bucket, row)
	bucket[bucket.used] = row;
	return row;
end

-- Optional in-game diagnostic: active and allocated role slots (high-water).
-- Called only on demand; no additional counters in the render loop.
function module.getTrackerPoolCounts()
	local active, allocated = 0, 0;
	for _, bucket in pairs(modernTrackerRowPool.slots) do
		active, allocated = active + bucket.active, allocated + #bucket;
	end
	return active, allocated;
end

function modernTrackerRowPool.setText(region, text)
	if region.ctTrackerText ~= text then
		region:SetText(text);
		region.ctTrackerText = text;
	end
end

function modernTrackerRowPool.setColor(region, r, g, b)
	if region.ctTrackerR ~= r or region.ctTrackerG ~= g or region.ctTrackerB ~= b then
		region:SetTextColor(r, g, b);
		region.ctTrackerR, region.ctTrackerG, region.ctTrackerB = r, g, b;
	end
end

-- Share contextual text styles across pooled rows. One reference encodes
-- both the role and its default color; custom picker revisions are tracked
-- only while a custom color is active.
modernTrackerRowPool.defaultTextColors = {
    [1]={1,0.82,0}, white={1,1,1}, [0.95]={0.95,0.82,0.35},
    [0.78]={0.78,0.78,0.78}, [0.5]={0.5,0.5,0.5},
};
modernTrackerRowPool.textStyles = {};
function modernTrackerRowPool.paintTextRole(region, changed)
    local style = region.ctTrackerTextStyle;
    if not style then return end
    local color = modernTrackerRowPool.textColors[style.role] or style.color;
    if changed or region.ctTrackerColorVersion ~= color[4] then
        region:SetTextColor(color[1], color[2], color[3]);
        region.ctTrackerColorVersion = color[4];
    end
end

function modernTrackerRowPool.setTextRole(region, role, r, g, b)
    local prior = region.ctTrackerTextStyle;
    if role then
        local pool = modernTrackerRowPool;
        local style = prior;
        if not (prior and prior.role == role and prior.color[1] == r and prior.color[2] == g and prior.color[3] == b) then
            local defaults = pool.defaultTextColors;
            local color = r == 1 and g == 1 and defaults.white or defaults[r];
            if color and color[2] == g and color[3] == b then
                local styles = pool.textStyles[role];
                if not styles then styles = {}; pool.textStyles[role] = styles; end
                style = styles[color];
                if not style then style = {role=role, color=color}; styles[color] = style; end
            else style = {role=role, color={r,g,b}}; end
        end
        if region.ctTrackerR ~= nil then region.ctTrackerR, region.ctTrackerG, region.ctTrackerB = nil, nil, nil; end
        region.ctTrackerTextStyle = style;
        pool.paintTextRole(region, style ~= prior);
    else
        region.ctTrackerTextStyle, region.ctTrackerColorVersion = nil, nil;
        if r then modernTrackerRowPool.setColor(region, r, g, b); end
    end
end

function modernTrackerRowPool.refreshTextRole(role)
    for key, bucket in pairs(modernTrackerRowPool.slots) do
        if ((key == "quest" or key:match(":quest$")) and role == "title") or key:find("text:", 1, true) then
            for i = 1, bucket.active do
                local row = bucket[i];
                local region = row.header or row;
                if region.ctTrackerTextStyle and region.ctTrackerTextStyle.role == role then modernTrackerRowPool.paintTextRole(region); end
            end
        end
    end
    if role == "title" and combatProgressDock and combatProgressDock:IsShown() then
        for _, bar in ipairs(combatProgressBars) do
            if bar:IsShown() and bar.questTitle then modernTrackerRowPool.paintTextRole(bar.questTitle); end
        end
    end
end

-- All row anchors are relative to the same permanent parent. Keep their
-- measured geometry when the offsets have not changed, including on
-- repeated updates to an objective's count.
function modernTrackerRowPool.position(row, parent, left, right, y)
    local state = row.ctTrackerTextPosition;
    if state then
        if state[1] == left and state[2] == right and state[3] == y then return end
        if state[3] == nil or (state[2] == nil) ~= (right == nil) then row:ClearAllPoints(); end
        state[1], state[2], state[3] = left, right, y;
    else
        if row.ctTrackerLeft == left and row.ctTrackerRight == right and row.ctTrackerY == y then return end
        if row.ctTrackerY == nil or (row.ctTrackerRight == nil) ~= (right == nil) then row:ClearAllPoints(); end
        row.ctTrackerLeft, row.ctTrackerRight, row.ctTrackerY = left, right, y;
    end
    row:SetPoint("TOPLEFT", parent, "TOPLEFT", left, -y);
    if right ~= nil then row:SetPoint("TOPRIGHT", parent, "TOPRIGHT", right, -y); end
end

function modernTrackerRowPool.text(parent, key, font)
	-- Section fonts retain a permanent parent, just like ordinary quest rows.
	local section = parent.ctTrackerSectionKey;
	local poolKey = section and (section .. ":" .. key) or key;
	local fs, bucket = modernTrackerRowPool.take(poolKey);
	if not fs then
		if section and not bucket.section then
			bucket.section = section;
			local buckets = modernTrackerRowPool.sectionBuckets[section];
			if not buckets then buckets = {}; modernTrackerRowPool.sectionBuckets[section] = buckets end
			buckets[#buckets+1] = bucket;
		end
		fs = modernTrackerRowPool.store(bucket, parent:CreateFontString(nil, "OVERLAY", font));
        if key == "bullet" then
            -- The glyph never changes; retain it when this slot retires.
            fs:SetText("\226\128\162");
            bucket.isBullet = true;
        elseif font == "GameFontHighlightSmall" then
            fs.ctTrackerTextPosition = {0,0,nil};
        end
		fs:SetJustifyH(key == "bullet" and "CENTER" or "LEFT");
		fs:SetJustifyV("TOP");
		fs:SetWordWrap(key ~= "bullet");
	end
	return fs, bucket;
end

-- Native atlases are resolved once per session. Older clients may omit
-- a type; omit unavailable artwork rather than guessing at atlas names.
modernTrackerRowPool.iconSpecs = {
    -- The fourth field marks atlases whose intrinsic dimensions are
    -- needed to composite a single, independently sized quest badge.
    questRing = {"UI-QuestPoi-QuestNumber", nil, nil, true},
    questRingTracked = {"UI-QuestPoi-QuestNumber-SuperTracked", "UI-QuestPoi-QuestNumber", nil, true},
    campaignRing = {"UI-QuestPoiCampaign-QuestNumber", nil, nil, true},
    campaignRingTracked = {"UI-QuestPoiCampaign-QuestNumber-SuperTracked", "UI-QuestPoiCampaign-QuestNumber", nil, true},
    world = {"worldquest-icon"},
    warband = {"warbands-icon"},
    incomplete = {"Quest-In-Progress-Icon-yellow", "QuestObjective", nil, true},
    incompleteTracked = {"Quest-In-Progress-Icon-Brown", "Quest-In-Progress-Icon-yellow", nil, true},
    complete = {"UI-QuestIcon-TurnIn-Normal", "QuestTurnin", nil, true},
    campaignComplete = {"UI-QuestPoiCampaign-QuestBangTurnIn", "UI-QuestIcon-TurnIn-Normal", nil, true},
    done = {"common-icon-checkmark", nil, "Interface\\Buttons\\UI-CheckBox-Check"},
    Dungeon = {"Dungeon"},
    Raid = {"Raid"},
    Delve = {"delves-regular"},
    ["Mythic+"] = {nil, nil, 525134},
    trackedQuest = {nil, nil, QUEST_TRACK_ARROW_TEXTURE},
};
modernTrackerRowPool.iconCache = {};
modernTrackerRowPool.badgeDimensions = {};
-- Only the ordinary/campaign badge is sized by the quest icon slider.
-- Right-hand quest classification/scope markers keep the 24px default.
modernTrackerRowPool.fixedQuestTagSize = 24;
modernTrackerRowPool.fixedActivityIconSize = 28;
function modernTrackerRowPool.iconRowHeight(iconSize, pointSize)
    return math.max(18, pointSize or module._modernQuestTitleTextSize, iconSize or 0);
end

-- Center independently sized icons, text and the 18-pixel disclosure
-- within the same first line.
function modernTrackerRowPool.iconTextOffset(height, pointSize)
    return math.max(0, (height - (pointSize or 18)) / 2);
end

function modernTrackerRowPool.resolveIcon(key)
    if not key then return end
    local cached = modernTrackerRowPool.iconCache[key];
    if cached ~= nil then return cached or nil end
    local spec = modernTrackerRowPool.iconSpecs[key];
    local getter = C_Texture and C_Texture.GetAtlasInfo or GetAtlasInfo;
    if not spec then
        local atlas = type(key) == "string" and key:match("^questtag:(.+)$");
        if not atlas then return end
        local source = trackerAPIValue(getter, atlas) and atlas or false;
        local pool = modernTrackerRowPool;
        -- The client can introduce new atlas mappings over time. Keep
        -- dynamically resolved names bounded independently of fixed icons.
        if (pool.dynamicIconCount or 0) >= 256 then
            for name in pairs(pool.iconCache) do
                if name:sub(1,9) == "questtag:" then pool.iconCache[name] = nil end
            end
            pool.dynamicIconCount = 0;
        end
        pool.dynamicIconCount = (pool.dynamicIconCount or 0) + 1;
        pool.iconCache[key] = source;
        return source or nil;
    end
    for i = 1, 2 do
        local atlas = spec[i];
        local info = atlas and trackerAPIValue(getter, atlas);
        if info then
            modernTrackerRowPool.iconCache[key] = atlas;
            if spec[4] and not modernTrackerRowPool.badgeDimensions[atlas] and trackerReadableTable(info) then
                local width, height = info.width, info.height;
                if validObjectiveCount(width) and width > 0 and validObjectiveCount(height) and height > 0 then
                    modernTrackerRowPool.badgeDimensions[atlas] = {width, height};
                end
            end
            return atlas;
        end
    end
    local file = spec[3];
    modernTrackerRowPool.iconCache[key] = file and spec or false;
    return file and spec or nil;
end

-- The right-hand native textures are themselves ScriptRegions. Bind
-- shared hover handlers once, without adding a button/frame to each row.
-- One separate GameTooltip is allocated lazily on the first useful hover.
function modernTrackerRowPool.hideNativeIconTooltip(icon)
    local pool = modernTrackerRowPool;
    if pool.nativeIconTooltipOwner and (not icon or pool.nativeIconTooltipOwner == icon) then
        pool.nativeIconTooltipOwner = nil;
        pool.nativeIconTooltip:Hide();
    end
end

function modernTrackerRowPool.closeNativeIconTooltip()
    modernTrackerRowPool.hideNativeIconTooltip();
end

function modernTrackerRowPool.nativeIconTooltipHidden()
    modernTrackerRowPool.nativeIconTooltipOwner = nil;
end

function modernTrackerRowPool.nativeIconEnter(icon)
    local pool = modernTrackerRowPool;
    local questID = icon.ctNativeTooltipQuestID;
    if not questID or modernTrackerEvents.ctStartupThread or modernTrackerEvents.ctStartupPending
        or (modernTracker and modernTracker.ctStartupPreview) or editLayout.isEditing()
        or (hideTrackerInCombat and questItemInCombat()) or not icon:IsVisible() then return end
    local sections = module.TrackerSections;
    if not sections or not sections.questIconTooltip then return end
    local owner = GameTooltip and GameTooltip.GetOwner and GameTooltip:GetOwner();
    if owner and owner.ctQuestControlTooltip then GameTooltip:Hide(); end
    pool.hideNativeIconTooltip();
    local title, detail = sections.questIconTooltip(questID, icon.ctNativeTooltipKey, icon.ctNativeTooltipScope);
    if not title then return end
    local tip = pool.nativeIconTooltip;
    if not tip then
        tip = CreateFrame("GameTooltip", "CT_TrackerNativeIconTooltip", UIParent, "GameTooltipTemplate");
        tip:SetClampedToScreen(true);
        tip:SetFrameStrata("TOOLTIP");
        tip:EnableMouse(false);
        tip:HookScript("OnHide", pool.nativeIconTooltipHidden);
        pool.nativeIconTooltip = tip;
    end
    -- SetOwner takes a Frame on clients which do not accept textures.
    -- Anchor the independent box to the actual hovered texture instead.
    tip:SetOwner(UIParent, "ANCHOR_NONE");
    tip:ClearAllPoints();
    tip:SetPoint("BOTTOMLEFT", icon, "TOPRIGHT", 4, 0);
    tip:AddLine(title, 1, 0.82, 0, true);
    if detail and detail ~= title then tip:AddLine(detail, 1, 1, 1, true); end
    pool.nativeIconTooltipOwner = icon;
    tip:Show();
end

function modernTrackerRowPool.retireNativeIcon(icon)
    if not icon.ctNativeTooltipQuestID then return end
    modernTrackerRowPool.hideNativeIconTooltip(icon);
    icon.ctNativeTooltipQuestID, icon.ctNativeTooltipKey, icon.ctNativeTooltipScope = nil, nil, nil;
    icon:SetMouseMotionEnabled(false);
end

function modernTrackerRowPool.bindNativeIcon(icon, questID, key, scope)
    -- Called only for an unbound, visible marker. Cache unsupported
    -- capability once per texture instead of probing on every layout.
    if icon.ctNativeTooltipReady == false then return end
    if not icon.ctNativeTooltipReady then
        -- Do not intercept clicks on clients lacking independent motion.
        if not icon.SetScript or not icon.SetMouseClickEnabled or not icon.SetMouseMotionEnabled
            or (icon.HasScript and (not icon:HasScript("OnEnter") or not icon:HasScript("OnLeave"))) then
            icon.ctNativeTooltipReady = false;
            return;
        end
        local pool = modernTrackerRowPool;
        icon:SetScript("OnLeave", pool.hideNativeIconTooltip);
        if not icon.HasScript or icon:HasScript("OnHide") then
            icon:SetScript("OnHide", pool.hideNativeIconTooltip);
        end
        icon:SetScript("OnEnter", pool.nativeIconEnter);
        -- Script registration can enable mouse input. Disable clicks
        -- after installing handlers; do not toggle motion off and back on.
        icon:SetMouseClickEnabled(false);
        if icon.SetPropagateMouseMotion then icon:SetPropagateMouseMotion(false); end
        icon.ctNativeTooltipReady = true;
    end
    icon.ctNativeTooltipQuestID, icon.ctNativeTooltipKey, icon.ctNativeTooltipScope = questID, key, scope;
    icon:SetMouseMotionEnabled(true);
end

function modernTrackerRowPool.nativeIconHovered(row)
    if not row then return false end
    local tag, scope = row.ctQuestTagIcon, row.ctQuestScopeIcon;
    return (tag and tag.ctNativeTooltipQuestID and tag:IsVisible() and tag.IsMouseOver and tag:IsMouseOver())
        or (scope and scope.ctNativeTooltipQuestID and scope:IsVisible() and scope.IsMouseOver and scope:IsMouseOver());
end

function modernTrackerRowPool.hideIcon(owner, field)
    local icon = owner[field];
    if icon then
        if icon.ctNativeTooltipQuestID then modernTrackerRowPool.retireNativeIcon(icon); end
        if icon:IsShown() then icon:Hide(); end
    end
end

-- A texture is owned by its permanent row (or the permanent section panel
-- when the row itself is a FontString). Never allocate one on a rebuild.
function modernTrackerRowPool.placeIcon(owner, parent, field, key, x, y, pointSize, size, height, slotSize, sublevel)
    local source = modernTrackerRowPool.resolveIcon(key);
    if not source then modernTrackerRowPool.hideIcon(owner, field); return 0 end
    local icon = owner[field];
    if not icon then
        icon = parent:CreateTexture(nil, "OVERLAY", nil, sublevel or 0);
        owner[field] = icon;
    end
    if icon.ctNativeIcon ~= source then
        local ok;
        if type(source) == "string" and icon.SetAtlas then ok = pcall(icon.SetAtlas, icon, source, false);
        elseif type(source) == "table" then
            ok = pcall(icon.SetTexture, icon, source[3]);
            if ok and icon.SetTexCoord then icon:SetTexCoord(0, 1, 0, 1); end
        end
        if not ok then
            modernTrackerRowPool.iconCache[key] = false;
            icon.ctNativeIcon = nil;
            modernTrackerRowPool.hideIcon(owner, field);
            return 0;
        end
        icon.ctNativeIcon = source;
        -- A new atlas may restore its intrinsic dimensions.
        icon.ctTrackerLeft = nil;
    end
    size = size or modernTrackerRowPool.fixedQuestTagSize;
    height = height or size;
    local top = y + (modernTrackerRowPool.iconRowHeight(slotSize or size, pointSize) - height) / 2;
    -- Both corners define the actual rendered dimensions, rather than
    -- depending on the atlas's intrinsic size or a cached SetSize call.
    -- Only re-anchor when the dimensions or position really change.
    if icon.ctTrackerLeft ~= x or icon.ctTrackerY ~= top
        or icon:GetWidth() ~= size or icon:GetHeight() ~= height then
        icon:ClearAllPoints();
        icon:SetSize(size, height);
        icon:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -top);
        icon:SetPoint("BOTTOMRIGHT", parent, "TOPLEFT", x + size, -(top + height));
        icon.ctTrackerLeft, icon.ctTrackerY = x, top;
    end
    if not icon:IsShown() then icon:Show(); end
    return size;
end

-- Only the right-side classification/scope slots call this wrapper.
-- Existing atlas geometry, layering and size are preserved unchanged.
function modernTrackerRowPool.placeQuestTagIcon(owner, parent, field, key, x, y, questID, scope)
    local icon = owner[field];
    if icon and icon.ctNativeTooltipQuestID and (icon.ctNativeTooltipQuestID ~= questID
        or icon.ctNativeTooltipKey ~= key or icon.ctNativeTooltipScope ~= scope) then
        modernTrackerRowPool.retireNativeIcon(icon);
    end
    if modernTrackerRowPool.placeIcon(owner, parent, field, key, x, y) > 0 and questID then
        icon = owner[field];
        -- Stable bindings and display-only combat icons need no input setup.
        if not icon.ctNativeTooltipQuestID and icon.ctNativeTooltipReady ~= false then
            modernTrackerRowPool.bindNativeIcon(icon, questID, key, scope);
        end
    end
end

function modernTrackerRowPool.iconWidth(key, size)
    return modernTrackerRowPool.resolveIcon(key) and (size or modernTrackerRowPool.fixedQuestTagSize) or 0;
end

-- Prefer the game's mapped account atlas, with the verified Warband
-- campfire as a fallback when the client lacks that account atlas.
function modernTrackerRowPool.scopeIcon(key)
    if key and modernTrackerRowPool.resolveIcon(key) then return key end
    if key and modernTrackerRowPool.resolveIcon("warband") then return "warband" end
end

function modernTrackerRowPool.statusIcon(complete, world)
    if complete == true then return world and "done" or "complete" end
    if complete == false then return "incomplete" end
end

-- A campaign's background is its classification, not a second badge.
-- Unknown readiness has no glyph; a missing selected ring falls back to
-- normal artwork without switching to the dark selected progress glyph.
function modernTrackerRowPool.questBadgeKeys(complete, campaign, tracked)
    local pool = modernTrackerRowPool;
    if complete == nil and not campaign and not tracked then return end
    local ring = campaign and (tracked and "campaignRingTracked" or "campaignRing")
        or (tracked and "questRingTracked" or "questRing");
    local source = pool.resolveIcon(ring);
    if not source and campaign then
        ring = tracked and "questRingTracked" or "questRing";
        source = pool.resolveIcon(ring);
    end
    if not source then ring = nil end
    local selected = tracked and ring and source == pool.iconSpecs[ring][1];
    local glyph;
    if complete == true then
        glyph = campaign and "campaignComplete" or "complete";
        if not pool.resolveIcon(glyph) then glyph = "complete" end
    elseif complete == false then
        glyph = selected and "incompleteTracked" or "incomplete";
    end
    if glyph and not pool.resolveIcon(glyph) then glyph = nil end
    return ring, glyph;
end

-- One square layout slot. Use the client's intrinsic atlas dimensions
-- for the actual centered ring and glyph rather than enlarging the glyph
-- to fill the ring. Fixed fallback ratios only matter on older clients
-- that provide no usable dimensions. The glyph retains its old size when
-- there is no ring. No new interactive frame or native POI hooks.
function modernTrackerRowPool.placeQuestBadge(row, ring, glyph, x, y)
    local pool, size = modernTrackerRowPool, module._modernNativeIconSize;
    local ringSize = ring and pool.badgeDimensions[pool.resolveIcon(ring)];
    local ringScale = ringSize and size / math.max(ringSize[1], ringSize[2]);
    local rw, rh = ringScale and ringSize[1] * ringScale or size,
        ringScale and ringSize[2] * ringScale or size;
    local width = pool.placeIcon(row, row, "ctQuestRing", ring, x + (size - rw) / 2, y, nil, rw, rh, size, -1);
    if width == 0 and glyph == "incompleteTracked" then glyph = "incomplete" end
    if module.ctStartupYield and glyph then module.ctStartupYield("Quest badge glyph"); end
    local glyphSize = glyph and pool.badgeDimensions[pool.resolveIcon(glyph)];
    local gw, gh = size, size;
    if width > 0 then
        local ratio = (glyph == "incomplete" or glyph == "incompleteTracked") and 0.55 or 0.75;
        if glyphSize then
            local limit = size / math.max(glyphSize[1], glyphSize[2]);
            local scale = math.min(limit, ringScale or limit * ratio);
            gw, gh = glyphSize[1] * scale, glyphSize[2] * scale;
        else
            gw, gh = size * ratio, size * ratio;
        end
    end
    pool.placeIcon(row, row, "ctStatusIcon", glyph, x + (size - gw) / 2, y, nil, gw, gh, size);
end

-- If a log read is temporarily restricted, the last readable row can
-- still update its selection color without moving the arrow or rebuilding.
-- Only the two affected IDs are visited, and no extra model is retained.
function modernTrackerRowPool.repaintQuestBadge(frame, id, selected)
    local pool = modernTrackerRowPool;
    local row = id and modernQuestTitleRows[id];
    local last = frame.ctLastQuestModels;
    if not row or row.ctQuestID ~= id or not last or not row:IsVisible() then return end
    local icon = row.ctQuestRing;
    if not icon or not icon:IsShown() then icon = row.ctStatusIcon end
    if not icon or not icon:IsShown() or icon.ctTrackerLeft == nil then return end
    local model;
    for _, entry in ipairs(last.quests or pool.empty) do if entry.id == id then model = entry; break end end
    if not model then
        for _, entry in ipairs(last.instanceQuests or pool.empty) do if entry.id == id then model = entry; break end end
    end
    if not model then return end
    local ring, glyph = pool.questBadgeKeys(model.complete, model.campaign, selected);
    local x = icon.ctTrackerLeft - (module._modernNativeIconSize - icon:GetWidth()) / 2;
    pool.placeQuestBadge(row, ring, glyph, x, 0);
end

function modernTrackerRowPool.reconcileQuestBadgeSelection(frame, desired)
    local previous = frame.ctBadgeSelectedID;
    if previous == desired then return end
    modernTrackerRowPool.repaintQuestBadge(frame, previous, false);
    modernTrackerRowPool.repaintQuestBadge(frame, desired, true);
    frame.ctBadgeSelectedID = desired;
end

function modernTrackerRowPool.retireVisuals(previousBars, previousItems)
	for i = modernProgressBarCount + 1, previousBars do
		local bar = modernProgressBars[i];
		bar:Hide();
		bar.ctQuestID, bar.ctQuestTitle, bar.ctObjectiveIndex = nil, nil, nil;
	end
	for i = #questItemRows + 1, previousItems do
		local visual = questItemVisuals[i];
		visual:Hide();
		visual.questItem = nil;
		if visual.ctItemRow then visual.ctItemRow.item = nil; end
	end
end

function modernTrackerRowPool.finishLayout()
	for key, bucket in pairs(modernTrackerRowPool.slots) do
		for i = bucket.used + 1, bucket.active do
			local row = bucket[i];
			row:Hide();
            row.ctTimerEnd = nil;
			row:ClearAllPoints();
			if row.ctTrackerTextPosition then row.ctTrackerTextPosition[3] = nil;
			else row.ctTrackerLeft, row.ctTrackerRight, row.ctTrackerY = nil, nil, nil; end
            modernTrackerRowPool.hideIcon(row, "ctTypeIcon");
            modernTrackerRowPool.hideIcon(row, "ctStatusIcon");
            modernTrackerRowPool.hideIcon(row, "ctQuestRing");
            modernTrackerRowPool.hideIcon(row, "ctQuestTagIcon");
            modernTrackerRowPool.hideIcon(row, "ctQuestScopeIcon");
            modernTrackerRowPool.hideIcon(row, "ctCombatArrow");
            modernTrackerRowPool.retireMouse(row);
            if row.ctWorldDisclosure then
                row.ctWorldDisclosure:Hide();
                row.ctWorldDisclosure.ctQuestID = nil;
            end
			if row.header then
				row.ctQuestID, row.ctTrackerArrowOffset, row.ctTrackerArrowY = nil, nil, nil;
				modernTrackerRowPool.setText(row.header, "");
				row.header:Hide();
				if row.disclosure then
					row.disclosure:Hide();
					modernTrackerRowPool.setText(row.disclosure.label, "");
				end
			elseif not bucket.isBullet then
				modernTrackerRowPool.setText(row, "");
			end
		end
		bucket.active = bucket.used;
	end
end

local function addTrackerText(parent, text, y, font, r, g, b, leftInset, rightInset, pointSize, role, poolRole)
	font = font or "GameFontHighlightSmall";
	-- Text templates are separate pools: body, zone and empty-state
	-- labels cannot inherit one another's color or font sizing.
	local fs = modernTrackerRowPool.text(parent, "text:" .. font .. (poolRole or ""), font);
    if module.ctStartupYield then module.ctStartupYield("Text styling and anchors"); end
	modernTrackerRowPool.position(fs, parent, 2 + (leftInset or 0), -4 - (rightInset or 0), y);
	module.setTrackerFontSize(fs, pointSize);
	modernTrackerRowPool.setText(fs, text or "");
	modernTrackerRowPool.setTextRole(fs, role, r, g, b);
	if not fs:IsShown() then fs:Show(); end
	return fs;
end

-- WoW exposes progress-bar quests as a distinct objective type. Do not
-- add bars to ordinary collection/kill objectives just because they have
-- numeric counts. Support both the string and newer enum form.
local function isProgressBarType(value, knownPublic)
	if not knownPublic and not isPublicValue(value) then return false end
	local kind = type(value);
	if kind == "string" then
		return module.isTrackerProgressBarString(value);
	end
	if kind ~= "number" then return false end
	local objectiveTypes = Enum and Enum.QuestObjectiveType;
	local progressType = objectiveTypes and (objectiveTypes.ProgressBar or objectiveTypes.Progressbar);
	return progressType ~= nil and value == progressType;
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

local function getTrackerProgressPercent(questID, finished, required, fulfilled, cache)
	if finished then return 100 end
	-- The game's dedicated API is authoritative: a bar objective can
	-- report 0/1 in the objective list even while its bar is partially full.
	local getPercent = GetQuestProgressBarPercent or (C_QuestLog and C_QuestLog.GetQuestProgressBarPercent);
	local percent = cache and cache[questID];
	if percent == nil then
		local value = trackerAPIValue(getPercent, questID);
		percent = validObjectiveCount(value) and math.min(100, value) or false;
		if cache then cache[questID] = percent; end
	end
	if percent ~= false then return percent end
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
module.trackerCustomGradientRGB = function(colors, fraction)
	local t = math.max(0, math.min(1, tonumber(fraction) or 0)) * 3;
	local index = math.min(3, math.floor(t) + 1);
	local blend = t - (index - 1);
	local first, second = colors[index], colors[index + 1];
	return first[1] + (second[1] - first[1]) * blend,
		first[2] + (second[2] - first[2]) * blend,
		first[3] + (second[3] - first[3]) * blend;
end

module.trackerCustomGradientColor = function(colors, fraction)
	return {module.trackerCustomGradientRGB(colors, fraction)};
end

local function trackerBulletWidth()
	return math.max(14, math.ceil(modernObjectiveBulletSize * 22 / 24));
end

-- Both the tracker and the independent combat dock share the same
-- native StatusBar artwork, percentage label and completion colors.
function modernTrackerRowPool.progressBarSizeChanged(self)
    if self.ctProgressPainted then module.setTrackerProgressPreviewPercent(self, self.ctProgressPercent, self.ctProgressLabel); end
end

local function createTrackerProgressBar(parent, staging)
    local checkpoint = staging and module.ctStartupYield;
    local bar = CreateFrame("StatusBar", nil, parent);
    if checkpoint then checkpoint("Progress bar base"); end
	bar:SetHeight(16);
	bar:SetMinMaxValues(0, 100);
	bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8");
	bar:EnableMouse(false);
	local track = bar:CreateTexture(nil, "BACKGROUND", nil, -1);
	track:SetPoint("TOPLEFT", bar, "TOPLEFT", -1, 1);
	track:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 1, -1);
	track:SetColorTexture(0.10, 0.11, 0.12, 0.95);
	if checkpoint then checkpoint("Progress bar label"); end
	local label = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
	label:SetPoint("CENTER", bar, "CENTER", 0, 0);
	label:SetTextColor(1, 1, 1);
	if label.SetShadowColor then label:SetShadowColor(0, 0, 0, 1); end
	if label.SetShadowOffset then label:SetShadowOffset(1, -1); end
	bar.progressLabel = label;
	bar:HookScript("OnSizeChanged", modernTrackerRowPool.progressBarSizeChanged);
	return bar;
end

local function setTrackerProgressBarPercent(bar, percent, label, staging)
    -- Only a direct cold-layout caller may yield. OnSizeChanged can run
    -- from a native callback, and already painted bars remain atomic.
    local checkpoint = staging and not bar.ctProgressPainted and module.ctStartupYield;
    -- Labels are independent of the fill. A pooled hunt/achievement bar
    -- must revert to a normal percentage when it is reused by a quest.
    if not bar.ctProgressPainted or bar.ctProgressLabel ~= label or bar.ctProgressPercent ~= percent then
        bar.progressLabel:SetText(label or (percent ~= nil and (math.floor(percent) .. "%") or "-"));
        bar.ctProgressLabel = label;
    end
	local width = bar:GetWidth() or 0;
	local mode = module._modernProgressBarColorMode;
	local paletteVersion = module._progressPaletteVersion or 0;
	if bar.ctProgressPainted and bar.ctProgressPercent == percent and bar.ctProgressWidth == width
		and bar.ctProgressMode == mode and bar.ctProgressPaletteVersion == paletteVersion then return end
	local fraction = percent and math.max(0, math.min(1, percent / 100)) or 0;
	local statusTexture = bar.GetStatusBarTexture and bar:GetStatusBarTexture();
	local custom = module._modernProgressBarColorMode == "Custom Gradient";
	if custom and not bar.customGradientSegments then
		-- Three adjacent linear-gradient textures provide four smooth color
		-- stops. Their visible widths are clipped mathematically to quest progress.
		bar.customGradientSegments = {};
		for i = 1, 3 do
            if checkpoint then checkpoint("Progress gradient texture"); end
			local segment = bar:CreateTexture(nil, "ARTWORK", nil, 1);
			-- A white texture lets the native gradient tint every pixel, not
			-- just the region as a single averaged color.
			segment:SetTexture("Interface\\Buttons\\WHITE8X8");
			if segment.SetSnapToPixelGrid then segment:SetSnapToPixelGrid(false); end
			if segment.SetTexelSnappingBias then segment:SetTexelSnappingBias(0); end
			segment:Hide();
			bar.customGradientSegments[i] = segment;
		end
	end
    if checkpoint then
        checkpoint("Progress bar fill");
        -- Width can change between slices; never paint obsolete geometry.
        width = bar:GetWidth() or 0;
    end
    bar.ctProgressPainted, bar.ctProgressPercent, bar.ctProgressWidth = true, percent, width;
    bar.ctProgressMode, bar.ctProgressPaletteVersion = mode, paletteVersion;
	local firstSegment = bar.customGradientSegments and bar.customGradientSegments[1];
	-- Midnight uses Texture:SetGradient(direction, ColorMixin, ColorMixin).
	-- SetGradientAlpha was merged into that API; keep it only for older
	-- clients. Never substitute three flat blocks for a smooth gradient.
	local nativeGradient = firstSegment and type(firstSegment.SetGradient) == "function" and type(CreateColor) == "function";
	local legacyGradient = firstSegment and type(firstSegment.SetGradientAlpha) == "function";
	if custom and (nativeGradient or legacyGradient) then
		if statusTexture then statusTexture:SetAlpha(0); end
		for i = 1, 3 do
			local segment = bar.customGradientSegments and bar.customGradientSegments[i];
			local segmentStart, segmentEnd = (i - 1) / 3, i / 3;
			local visibleEnd = math.min(fraction, segmentEnd);
			if segment and width > 0 and visibleEnd > segmentStart then
				local r1, g1, b1 = module.trackerCustomGradientRGB(module._modernProgressBarCustomColors, segmentStart);
				local r2, g2, b2 = module.trackerCustomGradientRGB(module._modernProgressBarCustomColors, visibleEnd);
				segment:ClearAllPoints();
				segment:SetPoint("TOPLEFT", bar, "TOPLEFT", width * segmentStart, 0);
				-- Adjacent segments share their exact boundary coordinate so
				-- resizing or partial progress cannot introduce a visible seam.
				segment:SetPoint("BOTTOMRIGHT", bar, "BOTTOMLEFT", width * visibleEnd, 0);
				if nativeGradient then
					segment:SetGradient("HORIZONTAL",
						CreateColor(r1, g1, b1, 1),
						CreateColor(r2, g2, b2, 1));
				else
					segment:SetGradientAlpha("HORIZONTAL", r1, g1, b1, 1, r2, g2, b2, 1);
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
			local r, g, b = module.trackerCustomGradientRGB(module._modernProgressBarCustomColors, fraction);
			bar:SetStatusBarColor(r, g, b, 1);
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
end

-- Reuse the real StatusBar renderer for options sample bars without
-- inserting them into the tracker or combat dock's live quest pools.
module.createTrackerProgressPreviewBar = createTrackerProgressBar;
module.setTrackerProgressPreviewPercent = setTrackerProgressBarPercent;

local function addTrackerProgressBar(parent, y, percent, leftInset, rightInset, questID, questTitle, objectiveIndex, barLabel)
    if module.ctStartupYield then module.ctStartupYield("Quest progress bar"); end
	modernProgressBarCount = modernProgressBarCount + 1;
	local bar = modernProgressBars[modernProgressBarCount];
	if not bar then
		bar = createTrackerProgressBar(parent, true);
		modernProgressBars[modernProgressBarCount] = bar;
	end
	bar.ctQuestID, bar.ctQuestTitle, bar.ctObjectiveIndex = questID, questTitle, objectiveIndex;
	local padding = module._modernQuestTextPadding;
	-- At zero padding, reserve one point for the bar outline above the fill.
	local topInset = math.max(0, 1 - padding);
	modernTrackerRowPool.position(bar, parent, 2 + (leftInset or 0) + trackerBulletWidth(), -4 - (rightInset or 0), y + topInset);
	setTrackerProgressBarPercent(bar, percent, barLabel, true);
	if not bar:IsShown() then bar:Show(); end
	-- Keep the full 16-point bar and reserve its outline at every setting.
	return 16 + topInset + math.max(2, 1 + padding);
end

-- Apply one complete color to both pooled bullets and preview markers.
-- Unknown/default incomplete objectives are white; never inherit a
-- previous quest's color. Skip identical writes on subsequent layouts.
module.styleTrackerObjectiveBullet = function(marker, finished, progress)
	module.setTrackerFontSize(marker, modernObjectiveBulletSize);
	local r, g, b = 1, 1, 1;
	local mode = module._modernObjectiveBulletColorMode;
	if mode == "Custom Gradient" then
		if finished or progress ~= nil then
			r, g, b = module.trackerCustomGradientRGB(module._modernObjectiveBulletCustomColors, finished and 1 or progress);
		end
	elseif finished or (progress ~= nil and progress >= 1) then
		r, g, b = 0, 1, 0;
	elseif progress ~= nil and mode == "Gradient" then
		local fraction = math.max(0, math.min(1, progress));
		r, g, b = math.min(1, 2 * (1 - fraction)), math.min(1, 2 * fraction), 0;
	end
	modernTrackerRowPool.setColor(marker, r, g, b);
end

local function addTrackerObjective(parent, text, y, finished, leftInset, rightInset, progress, yellow)
	-- Reserve horizontal space for the independently sized marker and
	-- preserve the quest-item insets.
	local bulletWidth = trackerBulletWidth();
	local objectiveFont = "GameFontHighlightSmall";
	local marker, bucket = modernTrackerRowPool.text(parent, "bullet", objectiveFont);
    local checkpoint = module.ctStartupYield;
    if checkpoint then checkpoint("Objective bullet styling"); end
	local font, _, flags = marker:GetFont();
	-- Every marker in this parent draws the same single glyph without
	-- wrapping. One measurement per font/width/scale signature is enough.
	-- Reuse the existing role pool instead of keeping a table per marker.
	local metric = bucket.bulletMetric;
	local normalSize, measureWidth = module._modernObjectiveTextSize, math.max(bulletWidth, module._modernObjectiveTextSize);
	local scale = parent:GetEffectiveScale();
	if not metric or metric.font ~= font or metric.flags ~= flags or metric.normalSize ~= normalSize
		or metric.bulletSize ~= modernObjectiveBulletSize or metric.width ~= measureWidth or metric.scale ~= scale then
		-- Only widen the marker for a fresh metric measurement.
		marker:SetWidth(measureWidth);
		module.setTrackerFontSize(marker, normalSize);
		metric = {font=font, flags=flags, normalSize=normalSize, bulletSize=modernObjectiveBulletSize,
			width=measureWidth, scale=scale, normal=marker:GetStringHeight()};
	end
	local normalHeight = metric.normal;
	if marker:GetWidth() ~= bulletWidth then marker:SetWidth(bulletWidth); end
	module.styleTrackerObjectiveBullet(marker, finished, progress);
	if not metric.marker then
		metric.marker = marker:GetStringHeight();
		-- A hidden/unlaid-out region can report zero. Do not let that
		-- transient result become the shared metric for the whole pool.
		bucket.bulletMetric = metric.normal > 0 and metric.marker > 0 and metric or nil;
	end
	-- Center the first line of body text beside the larger bullet.
	-- Include the text offset in the row height so wrapped objectives
	-- and neighboring bullets never overlap.
	local markerHeight = metric.marker;
	local textOffset = math.max(0, (markerHeight - normalHeight) / 2);
	local markerOffset = math.max(0, (normalHeight - markerHeight) / 2);
	modernTrackerRowPool.position(marker, parent, 2 + (leftInset or 0), nil, y + markerOffset);
    if checkpoint then checkpoint("Objective text allocation"); end
	local line = addTrackerText(parent, text, y + textOffset, objectiveFont, 1, yellow and 0.82 or 1, yellow and 0 or 1, (leftInset or 0) + bulletWidth, rightInset, module._modernObjectiveTextSize, "objective");
	if not marker:IsShown() then marker:Show(); end
    if checkpoint then checkpoint("Objective text measurement"); end
	local padding = module._modernQuestTextPadding;
	return math.max(14, markerOffset + markerHeight + padding, textOffset + line:GetStringHeight() + padding);
end

local function trackerZoneName(value)
	if isPublicValue(value) and type(value) == "string" and value ~= "" then return value end
end
-- The files loaded next capture the same public-value/API boundary.
-- Sections drops this handoff after capturing the functions.
module._trackerReaders = {isPublicValue, trackerReadableTable, trackerAPIValue, trackerMapID, trackerZoneName, emptyTrackerList};

-- Resolve local micro/dungeon maps to their enclosing zone where possible.
-- Do not use the continent/world parent as if all its quests were local.
-- Keep proven zone metadata in a small bounded cache. The quest's actual
-- map ID is always read live; unknown and partial results are refresh-local.
-- Clear on travel/POI changes and periodically to handle map data updates.
local function resolveTrackerZone(mapID, cache)
	if not mapID then return nil, nil end
	local cached = cache[mapID];
	if cached then return cached.id, cached.name end
	local stable = modernTrackerRowPool.zoneMetadata;
	if stable then
		cached = stable[mapID];
		if cached then return cached.id, cached.name end
	end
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
			local resolved = {id=cursor, name=name};
			cache[mapID] = resolved;
			if name and stable and modernTrackerRowPool.zoneMetadataCount < 128 then
				stable[mapID] = resolved;
				modernTrackerRowPool.zoneMetadataCount = modernTrackerRowPool.zoneMetadataCount + 1;
			end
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

local function getTrackerWatchedQuestIDs()
	local watchAt = C_QuestLog and (C_QuestLog.GetQuestIDForQuestWatchIndex or C_QuestLog.GetQuestIDForQuestWatch);
	if not C_QuestLog or not C_QuestLog.GetNumQuestWatches or not watchAt then return nil, true end
	local count = trackerAPIValue(C_QuestLog.GetNumQuestWatches);
	if not validLogCount(count) then return nil, false end
	local pool = modernTrackerRowPool;
	local prior = pool.watchOrder;
	local order, ids;
	if not prior or #prior ~= count then order, ids = {}, {}; end
	for index = 1, count do
		local id = trackerMapID(trackerAPIValue(watchAt, index));
		if not id then return nil, false end
		if not order and prior[index] ~= id then
			order, ids = {}, {};
			for i = 1, index - 1 do
				local old = prior[i];
				order[i], ids[old] = old, true;
			end
		end
		if order then order[index], ids[id] = id, true end
	end
	-- Only publish a complete readable snapshot. The login guard can keep
	-- the old membership safely; no caller mutates these sets.
	if order then
		pool.watchOrder = order;
		pool.watchSnapshot = ids;
	end
	return pool.watchSnapshot, true;
end

-- Classify from fields already returned by the quest log. Do not infer
-- a campaign from the quest's title, zone, or localized log header.
function module.isTrackerCampaignQuest(info)
	if not trackerReadableTable(info) then return false end
	local normal = info.sortAsNormalQuest;
	if not isPublicValue(normal) or normal == true then return false end
	local classification = info.questClassification;
	local campaign = Enum and Enum.QuestClassification and Enum.QuestClassification.Campaign;
	if isPublicValue(classification) and campaign ~= nil and classification == campaign then return true end
	local campaignID = info.campaignID;
	local reader, key, invert;
	if trackerMapID(campaignID) then
		if normal ~= nil then return true end
		reader, key, invert = C_CampaignInfo and C_CampaignInfo.SortAsNormalQuest, campaignID, true;
	else
		if not isPublicValue(classification) or not isPublicValue(campaignID) then return false end
		if classification ~= nil or campaignID ~= nil then return false end
		reader, key = C_CampaignInfo and C_CampaignInfo.IsCampaignQuest, info.questID;
	end
	local value = trackerAPIValue(reader, key);
	-- The second result is only used by the fallback scan to retry an
	-- unavailable native classification rather than promote it to known.
	return (value == true) ~= (invert == true), reader and type(value) ~= "boolean";
end

function modernTrackerRowPool.logIndexLess(a, b) return a.index < b.index end

function modernTrackerRowPool.zoneLess(a, b)
	if a.current ~= b.current then return a.current end
	if a.unknown ~= b.unknown then return not a.unknown end
	local an, bn = string.lower(a.name), string.lower(b.name);
	if an ~= bn then return an < bn end
	return a.firstIndex < b.firstIndex;
end

local function collectTrackerQuests(numEntries, watchedQuestIDs, skipVisualOrder, playerMap, realZoneName)
	if nativeSuppression.worldReady and not modernSelection.savedKey then modernSelection.loadSaved(); end
	if modernSelection.startupID and watchedQuestIDs then
		modernSelection.restoreSaved(watchedQuestIDs[modernSelection.startupID] == true, watchedQuestIDs);
	elseif modernSelection.loginUntil then
		if trackingTime() > modernSelection.loginUntil then
			modernSelection.loginUntil, modernSelection.loginWatches = nil, nil;
		elseif not modernSelection.loginWatches then modernSelection.loginWatches = watchedQuestIDs; end
	end
	if modernSelection.id and watchedQuestIDs and not watchedQuestIDs[modernSelection.id]
		and not zonePinGuardActive() then
		local live, readable = getGameSuperTrackedQuestID();
		if not modernZonePin and (not readable or not live or live == modernSelection.id) then
			-- The watch snapshot may disappear before the zone event even
			-- while native navigation still reports the quest. Give it a chance
			-- to recover; explicit unwatch/remove events bypass this hold.
			beginModernZonePinHold(modernSelection.id);
		else
			releaseModernSelection(modernSelection.id);
		end
	end
	local activeQuestID = pinModernTrackedQuest and getModernSuperTrackedQuestID() or nil;
    if module.ctStartupYield and not module.startupPinPreviewReason then
        if growModernTrackerUpward or skipVisualOrder then module.startupPinPreviewReason = "Upward or collapsed";
        elseif not pinModernTrackedQuest then module.startupPinPreviewReason = "Pinning disabled";
        elseif not activeQuestID then module.startupPinPreviewReason = "No active pin";
        elseif not watchedQuestIDs or not watchedQuestIDs[activeQuestID] then module.startupPinPreviewReason = "Pin not in readable watch list";
        else module.startupPinPreviewReason = "Pin awaiting classification"; end
    end
	if activeQuestID and activeQuestID == modernSelection.id and watchedQuestIDs and watchedQuestIDs[activeQuestID] then
		modernSelection.save(activeQuestID);
	end
	local heldQuestID = zonePinGuardActive() and modernZonePin.id or nil;
	-- A complete, empty watch list needs no quest-log scan or zone map
	-- traversal. Retain the temporary zone pin exception.
	if watchedQuestIDs and not heldQuestID and not next(watchedQuestIDs) then
		local empty = modernTrackerRowPool.empty;
		return empty, nil, nil, true, empty;
	end
	local entries, campaignEntries, instanceEntries, complete = {}, nil, nil, true;
	local pinnedEntry, instancePin;
	local sections = module.TrackerSections;
	if sections and sections.questContext and not playerMap then
		playerMap = trackerMapID(trackerAPIValue(C_Map and C_Map.GetBestMapForUnit, "player"));
	end
	local cache, zoneIDsByName = {}, nil;
	local currentID, currentName;
	local groupByZone = sortModernQuestsByZone and not skipVisualOrder;
	if groupByZone then
		local now = trackingTime();
		if not modernTrackerRowPool.zoneMetadata or now >= (modernTrackerRowPool.zoneMetadataExpiry or 0) then
			modernTrackerRowPool.zoneMetadata = {};
			modernTrackerRowPool.zoneMetadataCount = 0;
			modernTrackerRowPool.zoneMetadataExpiry = now + 30;
		end
		playerMap = playerMap or trackerMapID(trackerAPIValue(C_Map and C_Map.GetBestMapForUnit, "player"));
		if module.ctStartupYield then currentID = false; -- pending cold-start lookup
		else currentID, currentName = resolveTrackerZone(playerMap, cache); end
	end

	local function makeEntry(index, info, header, preview)
		local entry = {index=index, info=info, header=header};
		if not skipVisualOrder then
			local campaign, retry = module.isTrackerCampaignQuest(info);
			if campaign then entry.campaign = true end
			if retry then entry.retry = true end
		end
		local id, questMap = info.questID;
		if sections and not skipVisualOrder then
			entry.tag = sections.questTag(id, not isPublicValue(info.questClassification) or info.questClassification == nil);
			if entry.tag and (entry.tag.retryAt or sections.questTags[id] ~= entry.tag) then entry.retry = true end
			if sections.preyQuestID == id and sections.preyContext then
				entry.instanceQuest, entry.preyQuest = true, true;
			elseif entry.tag and entry.tag.kind and sections.questContext then
				questMap = sections.questMap(id);
				if sections.matchesQuest(entry.tag, questMap, playerMap) then entry.instanceQuest = true;
				else entry.retry = true end
			end
		end
        if preview then
            if entry.instanceQuest then module.startupPinPreviewReason = "Pin in instance subsection";
            elseif entry.retry then module.startupPinPreviewReason = "Pin classification pending";
            else preview(entry); end
        end
		if groupByZone and not entry.campaign and not entry.instanceQuest then
			local mapID = questMap or trackerMapID(trackerAPIValue(GetQuestUiMapID, id, true));
			if not mapID then mapID = trackerMapID(trackerAPIValue(C_QuestLog.GetQuestUiMapID, id, true)); end
			if not mapID then mapID = trackerMapID(trackerAPIValue(C_TaskQuest and C_TaskQuest.GetQuestZoneID, id)); end
			entry.zoneID, entry.zoneName = resolveTrackerZone(mapID, cache);
		end
		return entry;
	end
	local worldIDs = module.TrackerSections and module.TrackerSections.worldIDs;
	local function append(entry)
		-- World/task IDs are filtered before preparing entries below.
		if entry.instanceQuest then
			if not instanceEntries then instanceEntries = {}; end
			if activeQuestID and entry.info.questID == activeQuestID then
				instancePin = activeQuestID;
				table.insert(instanceEntries, 1, entry);
			else instanceEntries[#instanceEntries+1] = entry; end
		elseif activeQuestID and entry.info.questID == activeQuestID then
			pinnedEntry = pinnedEntry or entry;
		elseif entry.campaign then
			if not campaignEntries then campaignEntries = {}; end
			campaignEntries[#campaignEntries+1] = entry;
		else
			entries[#entries + 1] = entry;
		end
	end
	-- Resolve only watched log indices when the API supplies a complete
	-- watch list. Fall back to the sequential scan for missing indices,
	-- inaccessible records, or quests needing their original zone header.
	local indexed, indexedOK;
	if watchedQuestIDs then
		indexed, indexedOK = {}, true;
		local id = next(watchedQuestIDs);
		local held = heldQuestID and not watchedQuestIDs[heldQuestID] and heldQuestID;
		-- A verified downward pin is the first visible row regardless of
		-- the remaining log order. Read it first only on the cold build.
		local priority = module.ctStartupYield and not modernTrackerInitialized
			and not skipVisualOrder and not growModernTrackerUpward
			and modernTracker and not modernTracker.ctStartupPreview
			and activeQuestID and watchedQuestIDs[activeQuestID]
			and not (worldIDs and worldIDs[activeQuestID]) and activeQuestID or nil;
		if module.ctStartupYield and activeQuestID and worldIDs and worldIDs[activeQuestID]
            and module.startupPinPreviewReason == "Pin awaiting classification" then
            module.startupPinPreviewReason = "World quest pin";
        end
        local first = priority;
		if id == priority and id then id = next(watchedQuestIDs, id); end
		while first or id or held do
			local questID = first or id or held;
			if (first or id) and module.ctStartupYield then module.ctStartupYield("Watched quest classification"); end
			if not (worldIDs and worldIDs[questID]) then
				local index = trackerAPIValue(C_QuestLog.GetLogIndexForQuestID, questID);
				if not trackerMapID(index) or index > numEntries then
                    if first then module.startupPinPreviewReason = "Pin index unavailable"; end
                    indexedOK = false; break
                end
				local info = module.readTrackerQuestData("info", index);
				if type(info) ~= "table" or not isPublicValue(info.isHeader)
					or info.isHeader or not trackerMapID(info.questID) or info.questID ~= questID then
                    if first then module.startupPinPreviewReason = "Pin record unreadable or changed"; end
					-- A failed index may refer to an already-read record.
					-- Keep the first one so the sequential scan can reuse it.
					if info ~= nil then
						local duplicate;
						for _, entry in ipairs(indexed) do if entry.index == index then duplicate = true; break end end
						if not duplicate then indexed[#indexed+1] = {index=index, info=info, retry=true} end
					end
					indexedOK = false; break;
				end
				local entry = makeEntry(index, info, nil, first and modernTrackerRowPool.previewPinned);
				indexed[#indexed+1] = entry;
				if groupByZone and not entry.campaign and not entry.instanceQuest and not entry.zoneName then
					entry.retry = true;
					indexedOK = false; break;
				end
			end
			if first then first = nil;
			elseif id then id = next(watchedQuestIDs, id);
			else held = nil end
			if id and id == priority then id = next(watchedQuestIDs, id); end
		end
	end
	-- Current-zone ordering is needed by the complete list, not the verified pin.
	if groupByZone then
		if currentID == false then currentID, currentName = resolveTrackerZone(playerMap, cache); end
		currentName = currentName or realZoneName or trackerZoneName(trackerAPIValue(GetRealZoneText))
			or trackerZoneName(trackerAPIValue(GetZoneText));
	end
	local currentNameKey = currentName and string.lower(currentName);
	local currentKey = currentID and ("map:" .. currentID) or (currentNameKey and ("name:" .. currentNameKey));
	if not indexedOK then
		if module.ctStartupYield then module.ctStartupYield("Fallback log scan", nil, numEntries); end
		-- Reuse classified entries only within a valid transaction. A
		-- dirty startup discards stale indices before the sequential scan.
		if modernTrackerEvents.ctStartupThread and modernTrackerEvents.ctTrackerDirty then
			local count = trackerAPIValue(C_QuestLog.GetNumQuestLogEntries);
			if validLogCount(count) then numEntries = count; end
			indexed = nil;
		end
	end
	if indexed and #indexed > 1 then table.sort(indexed, modernTrackerRowPool.logIndexLess); end
	if indexedOK then
		for _, entry in ipairs(indexed) do append(entry); end
	else
		-- The sorted prefix also serves as the fallback's read cache.
		-- Only an unresolved classification needs to be prepared again.
		zoneIDsByName = currentID and currentNameKey and {[currentNameKey]=currentID} or {};
		local header, cursor = nil, 1;
		for index = 1, numEntries do
			local entry = indexed and indexed[cursor];
			if entry and entry.index == index then cursor = cursor + 1;
			else entry = nil end
			local info = entry and entry.info;
			if info == nil then info = module.readTrackerQuestData("info", index); end
			if type(info) == "table" and isPublicValue(info.isHeader) then
				if info.isHeader then
					header = trackerZoneName(info.title);
				elseif not trackerMapID(info.questID) then complete = false;
				elseif (not watchedQuestIDs or watchedQuestIDs[info.questID] or info.questID == heldQuestID)
					and not (worldIDs and worldIDs[info.questID]) then
					if not entry or entry.retry then entry = makeEntry(index, info, header);
					else entry.header = header end
					local id, name = entry.zoneID, entry.zoneName;
					if id and name then
						local key = string.lower(name);
						local known = zoneIDsByName[key];
						if known == nil then zoneIDsByName[key] = id;
						elseif known ~= id then zoneIDsByName[key] = false end
					end
					append(entry);
				end
			else complete = false; end
		end
	end
	campaignEntries = campaignEntries or modernTrackerRowPool.empty;
	instanceEntries = instanceEntries or modernTrackerRowPool.empty;
	if not groupByZone and not pinnedEntry and #campaignEntries == 0 then
		if entries[1] then entries[1].zoneHeading = "Quests"; end
		return entries, nil, instancePin, complete, instanceEntries;
	end
	local ordered = {};
	if pinnedEntry then
		pinnedEntry.zoneHeading = "Tracked Quest";
		pinnedEntry.pinned = true;
		table.insert(ordered, pinnedEntry);
	end
	local pinnedID = pinnedEntry and pinnedEntry.info.questID or instancePin;
	-- The campaign always follows the pin, even when the user disables
	-- geographical sorting. A pinned campaign quest appears only once.
	for i, entry in ipairs(campaignEntries) do
		if i == 1 then entry.zoneHeading = "Campaign"; end
		ordered[#ordered+1] = entry;
	end
	if not groupByZone then
		-- Keep ordinary quests in log order. Mark the section boundary
		-- for reversed growth even when there are no zone headings.
		if entries[1] then entries[1].zoneHeading = "Quests"; end
		for _, entry in ipairs(entries) do table.insert(ordered, entry); end
		return ordered, nil, pinnedID, complete, instanceEntries;
	end
	local groups, byKey = {}, {};
	for _, entry in ipairs(entries) do
		local name = entry.zoneName or entry.header;
		local id = entry.zoneID;
		local nameKey = name and (not id or not currentID) and string.lower(name) or nil;
		if not id and zoneIDsByName and nameKey then id = zoneIDsByName[nameKey] or nil; end
		local isCurrent = (currentID and id and currentID == id)
			or (currentNameKey and nameKey == currentNameKey and (not currentID or not id));
		if isCurrent and currentName then name = currentName; nameKey = currentNameKey; end
		local unknown = not name and not isCurrent;
		local key = unknown and "other" or (id or (nameKey and ("name:" .. nameKey) or "current"));
		local group = byKey[key];
		if not group then
			group = { name=name or (isCurrent and "Current zone" or "Other quests"),
				current=not not isCurrent, unknown=unknown, firstIndex=entry.index };
			byKey[key] = group;
			groups[#groups+1] = group;
		end
		group[#group+1] = entry;
	end
	if #groups > 1 then
		table.sort(groups, modernTrackerRowPool.zoneLess);
	end
	-- A pinned quest gets its own section; remaining zones are never
	-- mistaken for part of the Tracked Quest heading.
	local showHeadings = pinnedEntry ~= nil or #campaignEntries > 0 or #groups > 1 or (#groups == 1 and not groups[1].unknown);
	for _, group in ipairs(groups) do
		for n, entry in ipairs(group) do
			if n == 1 and showHeadings then
				entry.zoneHeading = group.name;
				entry.currentZone = group.current;
			end
			table.insert(ordered, entry);
		end
	end
	return ordered, currentKey, pinnedID, complete, instanceEntries;
end

-- Reverse section and quest order, not the text inside a quest.
-- Transfer each heading to the visual top of its own reversed group.
-- The first logical section (the pinned quest, or the current zone)
-- ends up nearest the bottom Objectives title bar.
local function reverseModernTrackerOrder(ordered)
	-- Move headings to the last row of each logical group, then reverse
	-- the existing array. No secondary group tables or reversed array.
	local heading, current, pinned;
	local count = #ordered;
	for i, entry in ipairs(ordered) do
		if i == 1 or entry.zoneHeading then
			heading, current, pinned = entry.zoneHeading, entry.currentZone, entry.pinned;
		end
		if i == count or ordered[i+1].zoneHeading then
			entry.zoneHeading, entry.currentZone, entry.pinned = heading, current or nil, pinned or nil;
		else
			entry.zoneHeading, entry.currentZone, entry.pinned = nil, nil, nil;
		end
	end
	for i = 1, math.floor(count/2) do
		local j = count-i+1;
		ordered[i], ordered[j] = ordered[j], ordered[i];
	end
	return ordered;
end

local function addTrackerZoneHeading(parent, heading, y, current, pinned, subsection)
	local label = heading;
	if current and heading ~= "Current zone" then label = heading .. " (current zone)" end
	local r, g, b = 0.78, 0.78, 0.78;
	if current or pinned or heading == "Campaign" or (subsection and heading == "Quests") then r, g, b = 0.95, 0.82, 0.35; end
	local size = subsection and module._modernSubsectionHeaderTextSize or module._modernZoneTextSize;
	local fs = addTrackerText(parent, label, y, "GameFontNormal", r, g, b, nil, nil, size, subsection and "subsection" or "zone");
	return math.max(18, fs:GetStringHeight() + 4);
end

-- Independent activity clocks never need a callback on every rendered
-- frame. Reuse one engine ticker for each visible clock, with a legacy
-- frame sampler only if the timer API is unavailable.
function module.stopTrackerClock(frame)
	if frame.ctActivityClock then
		frame.ctActivityClock:Cancel();
		frame.ctActivityClock = nil;
	end
	if frame.ctActivityFallback then
		frame.ctActivityFallback = nil;
		frame:SetScript("OnUpdate", nil);
	end
end

function module.startTrackerClock(frame, interval, update, fallback)
	if frame.ctActivityClock then return end
	local create = C_Timer and C_Timer.NewTicker;
	if type(create) == "function" and not frame.ctActivityClockFailed then
		local timer;
		timer = trackerAPIValue(create, interval, function()
			if not timer or frame.ctActivityClock ~= timer then return end
			if frame:IsVisible() then update(frame, interval);
			else module.stopTrackerClock(frame); end
		end);
		if timer and type(timer.Cancel) == "function" then
			frame.ctActivityClock = timer;
			if frame.ctActivityFallback then
				frame.ctActivityFallback = nil;
				frame:SetScript("OnUpdate", nil);
			end
			return;
		end
		frame.ctActivityClockFailed = true;
	end
	if frame.ctActivityFallback ~= fallback then
		frame.ctActivityFallback = fallback;
		frame:SetScript("OnUpdate", fallback);
	end
end

-- Use the newer native timer list to avoid a GetTimeAllowed call for
-- every watched quest. On earlier clients query only rendered quests.
function modernTrackerRowPool.timedQuestIDs()
    if type(C_QuestLog.GetTimeAllowed) ~= "function" then return false end
    local timers, ok = trackerAPIValue(C_QuestLog.GetQuestTimers);
    if not ok or not trackerReadableTable(timers) then return nil end
    if #timers == 0 then return false end
    local ids = {};
    for _, info in ipairs(timers) do
        if not trackerReadableTable(info) or not validObjectiveCount(info.questID) or info.questID == 0 then return nil end
        ids[info.questID] = true;
    end
    return ids;
end

function modernTrackerRowPool.questDeadline(id, timers)
    if timers == false or (timers and not timers[id]) or type(C_QuestLog.GetTimeAllowed) ~= "function" then return end
    local ok, total, elapsed = pcall(C_QuestLog.GetTimeAllowed, id);
    if ok and validObjectiveCount(total) and validObjectiveCount(elapsed) and total > 0 and elapsed < total then
        -- Stable to the second, rather than changing the whole quest model
        -- on every fractional clock sample.
        return math.floor(trackingTime() + total - elapsed + 0.5);
    end
end

function modernTrackerRowPool.questTimerText(deadline, now)
    local left = math.max(0, math.ceil(deadline-now));
    if left == 0 then return "Time expired" end
    local hours = math.floor(left/3600);
    if hours > 0 then return string.format("Time: %d:%02d:%02d", hours, math.floor(left/60)%60, left%60) end
    return string.format("Time: %02d:%02d", math.floor(left/60), left%60);
end

function modernTrackerRowPool.tickQuestTimers(clock, elapsed)
    clock.ctElapsed = (clock.ctElapsed or 0) + elapsed;
    if clock.ctElapsed < 1 then return end
    clock.ctElapsed = 0;
    local bucket = modernTrackerRowPool.slots["text:GameFontHighlightSmall:questTimer"];
    local now, active = trackingTime(), false;
    if bucket then
        for i=1,bucket.active do
            local label = bucket[i];
            if label.ctTimerEnd and label:IsVisible() then
                modernTrackerRowPool.setText(label, modernTrackerRowPool.questTimerText(label.ctTimerEnd, now));
                if label.ctTimerEnd > now then active = true end
            end
        end
    end
    if not active then module.stopTrackerClock(clock) end
end

function modernTrackerRowPool.syncQuestTimers(frame)
    local bucket = modernTrackerRowPool.slots["text:GameFontHighlightSmall:questTimer"];
    local clock = modernTrackerRowPool.questTimerClock;
    local active;
    if bucket and frame:IsVisible() then
        local now = trackingTime();
        for i=1,bucket.active do
            local label = bucket[i];
            if label.ctTimerEnd and label.ctTimerEnd > now and label:IsVisible() then active = true; break end
        end
    end
    if not active then if clock then module.stopTrackerClock(clock) end; return end
    if not clock then
        clock = CreateFrame("Frame", nil, frame);
        clock:SetScript("OnHide", module.stopTrackerClock);
        modernTrackerRowPool.questTimerClock = clock;
    end
    module.startTrackerClock(clock, 1, modernTrackerRowPool.tickQuestTimers, modernTrackerRowPool.tickQuestTimers);
end

function modernTrackerRowPool.retireBar(bar)
	bar:Hide();
	bar.ctQuestID, bar.ctQuestTitle, bar.ctObjectiveIndex = nil, nil, nil;
	if bar.questTitle then modernTrackerRowPool.setText(bar.questTitle, ""); end
end

local function hideCombatProgressDock()
	if combatProgressDock then
		if combatProgressDock:IsShown() then combatProgressDock:Hide(); end
		for i = 1, (combatProgressDock.ctActiveBarCount or 0) do
			modernTrackerRowPool.retireBar(combatProgressBars[i]);
		end
		combatProgressDock.ctActiveBarCount = 0;
		combatProgressDock.ctLayoutSnapshot, combatProgressDock.ctLastSample = nil, nil;
	end
	wipe(combatProgressEntries);
end

local function updateCombatProgressValues(cache)
	if not combatProgressDock or not combatProgressDock:IsShown() then return end
	local pool = modernTrackerRowPool;
	local ownCache = not cache;
	if ownCache then
		cache = pool.combatObjectiveScratch;
		if not cache then cache = {}; pool.combatObjectiveScratch = cache end
	end
	local percentCache = pool.combatPercentScratch;
	if not percentCache then percentCache = {}; pool.combatPercentScratch = percentCache end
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
			percent = getTrackerProgressPercent(entry.id, finished, objective.numRequired, objective.numFulfilled, percentCache);
		else
			-- If the objective details are temporarily restricted, try
			-- only the authoritative game percentage. Never invent one.
			percent = getTrackerProgressPercent(entry.id, false, nil, nil, percentCache);
		end
		setTrackerProgressBarPercent(combatProgressBars[i], percent);
	end
	if ownCache then wipe(cache) end
	wipe(percentCache);
	combatProgressDock.ctLastSample = trackerAPIValue(GetTimePreciseSec);
end

-- Read fallback descriptors only when a live combat query is unavailable.
function modernTrackerRowPool.combatFallback()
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
	return previous;
end

local function refreshCombatProgressDock()
	if not hideTrackerInCombat or not isModernCombatActive()
		or editLayout.isEditing() or not trackerWasShownBeforeCombat or modernTrackerCollapsed then
		hideCombatProgressDock();
		return;
	end
	local previous;
	local entries, objectiveCache = {}, {};
	local numEntries = trackerAPIValue(C_QuestLog and C_QuestLog.GetNumQuestLogEntries);
	local watched, complete = getTrackerWatchedQuestIDs();
	if validLogCount(numEntries) and complete then
		-- Use the normal logical quest ordering, so the super-tracked
		-- quest stays first even when the tracker grows upward.
		local ordered, _, _, reliable, moved = collectTrackerQuests(numEntries, watched);
		local pool = modernTrackerRowPool;
		local context = module.TrackerSections and module.TrackerSections.placementContext();
		if reliable then
			local models = pool.empty;
			if #moved > 0 then
				models = {};
				local level = displayLevels and getModernPlayerLevel() or nil;
				local percentCache = {};
				local timers = pool.timedQuestIDs();
				for i, entry in ipairs(moved) do
					local prior = pool.combatInstanceContext == context and pool.combatInstanceQuests and pool.combatInstanceQuests[i];
					local model, readable = pool.prepare(entry, level, percentCache, timers, prior);
					if not readable and pool.combatInstanceContext == context then
						for _, previousModel in ipairs(pool.combatInstanceQuests or modernTrackerRowPool.empty) do
							if previousModel.id == model.id then model = previousModel; break end
						end
					end
					models[#models+1] = model;
				end
			end
			pool.combatInstanceQuests, pool.combatInstanceContext = models, context;
		end
		for _, quest in ipairs(ordered) do
			local info = quest.info;
			local id = info.questID;
			if type(id) == "number" and not modernQuestCollapsed[id] then
				local title = trackerZoneName(info.title) or ("Quest " .. id);
				local objectives = trackerAPIValue(C_QuestLog and C_QuestLog.GetQuestObjectives, id);
				objectiveCache[id] = type(objectives) == "table" and objectives or false;
				if type(objectives) == "table" then
					local first = #entries + 1;
					for index, objective in ipairs(objectives) do
						if isProgressBarObjective(objective) then
							entries[#entries+1] = {id=id, title=title, index=index, objectiveText=trackerObjectiveText(objective)};
						end
					end
					if #entries > first then
						for n = first, #entries do
							local entry = entries[n];
							entry.title = title .. " - " .. (entry.objectiveText ~= "" and entry.objectiveText or ("Progress " .. (n-first+1)));
						end
					end
				else
					previous = previous or modernTrackerRowPool.combatFallback();
					if previous[id] then
						for _, entry in ipairs(previous[id]) do table.insert(entries, entry); end
					end
				end
			end
		end
	elseif #combatProgressEntries > 0 then
		entries = combatProgressEntries;
	else
		-- When the complete log cannot be read, use the pre-combat
		-- progress bars only, in logical rather than physical order.
		previous = modernTrackerRowPool.combatFallback();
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
	local pool = modernTrackerRowPool;
	local context = module.TrackerSections and module.TrackerSections.placementContext();
	if pool.combatInstanceContext ~= context then pool.combatInstanceQuests = nil end
	-- Fallback progress records may come from before migration. Exclude
	-- them from the ordinary dock when the instance rows own the bars.
	if pool.combatInstanceQuests and #pool.combatInstanceQuests > 0 then
		local excluded = {};
		for _, quest in ipairs(pool.combatInstanceQuests) do excluded[quest.id] = true end
		local filtered;
		for _, entry in ipairs(entries) do
			if not excluded[entry.id] then
				filtered = filtered or {}; filtered[#filtered+1] = entry;
			end
		end
		entries = filtered or {};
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
		local function sample(self, elapsed)
			elapsedTotal = elapsedTotal + elapsed;
			if elapsedTotal >= 0.25 then
				elapsedTotal = 0;
				-- A data event already refreshed the bars this interval.
				-- Preserve the independent 4Hz fallback when no event arrives.
				local now, last = trackerAPIValue(GetTimePreciseSec), self.ctLastSample;
				if not validObjectiveCount(now) or not validObjectiveCount(last)
					or now < last or now - last >= 0.20 then updateCombatProgressValues(); end
				local dock = modernTrackerRowPool.combatActivityDock;
				if dock and dock:IsShown() and dock.ctInstanceNeedsClock then
					modernTrackerRowPool.sampleCombatInstanceBars(dock, 0.25);
				end
			end
		end
		local function start(self)
			module.startTrackerClock(self, 0.25, sample, sample);
		end
		combatProgressDock:SetScript("OnShow", start);
		combatProgressDock:SetScript("OnHide", module.stopTrackerClock);
		start(combatProgressDock);
	end
	-- Use exactly the pre-combat item dock snapshot. In upward mode the
	-- bars grow above the item rows; otherwise they grow below them.
	local layout = combatDockLayout or captureCombatDockLayout(modernTracker);
	if not layout then hideCombatProgressDock(); return end
	local offset = questItemCombatDockExtent > 0 and questItemCombatDockExtent + 8 * layout.scale or 0;
	local edge = layout.edge + (layout.upward and offset or -offset);
	local geometry = {right=layout.right, edge=edge, width=layout.width, upward=layout.upward,
		fontSize=module._modernQuestTitleTextSize, rows={}};
	for i, entry in ipairs(entries) do
		geometry.rows[i] = {id=entry.id, index=entry.index, title=entry.title};
	end
	if combatProgressDock:IsShown() and modernTrackerRowPool.sameModel(geometry, combatProgressDock.ctLayoutSnapshot) then
		updateCombatProgressValues(objectiveCache);
		return;
	end
	combatProgressDock.ctLayoutSnapshot = geometry;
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
		modernTrackerRowPool.setText(bar.questTitle, entry.title);
		modernTrackerRowPool.setTextRole(bar.questTitle, "title", 1, 0.82, 0);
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
	for i = #entries + 1, (combatProgressDock.ctActiveBarCount or 0) do
		modernTrackerRowPool.retireBar(combatProgressBars[i]);
	end
	combatProgressDock.ctActiveBarCount = #entries;
	combatProgressDock:Show();
	updateCombatProgressValues(objectiveCache);
end

-- Mouse actions are event-driven. No per-frame work or saved state.
function modernTrackerRowPool.mouseAllowed(owner)
    return not (modernTracker and modernTracker.ctStartupPreview)
        and not questItemInCombat() and not editLayout.isEditing()
        and (not owner or owner:IsVisible());
end

function modernTrackerRowPool.invoke(func, ...)
    if type(func) ~= "function" then return false end
    local ok, result = pcall(func, ...);
    return ok and isPublicValue(result) and result ~= false;
end

function modernTrackerRowPool.worldWatched(id)
    local api = C_QuestLog;
    local count = trackerAPIValue(api and api.GetNumWorldQuestWatches);
    if not validLogCount(count) then return nil end
    local incomplete;
    for index = 1, count do
        local watched = trackerAPIValue(api.GetQuestIDForWorldQuestWatchIndex, index);
        if watched == id then return true end
        if not trackerMapID(watched) then incomplete = true end
    end
    if not incomplete then return false end
end

function modernTrackerRowPool.trackQuest(id, world)
    if not trackerMapID(id) then return end
    modernSelection.cancelStartup();
    modernZonePin = nil;
    modernSelection.recent, modernSelection.hint, modernSelection.released, modernSelection.zoneUntil = nil, nil, nil, nil;
    if world then
        modernSelection.save(nil);
        -- A world task is not necessarily a regular watched quest.
        modernSelection.id = nil;
        local api = C_QuestLog;
        if api and trackerAPIValue(api.IsWorldQuest, id) == true
            and modernTrackerRowPool.worldWatched(id) == false then
            local manual = Enum and Enum.QuestWatchType and Enum.QuestWatchType.Manual;
            if manual ~= nil then modernTrackerRowPool.invoke(api.AddWorldQuestWatch, id, manual);
            else modernTrackerRowPool.invoke(api.AddWorldQuestWatch, id) end
        end
        setNativeTrackedQuest(id);
    else
        if pinModernTrackedQuest then
            modernSelection.id = id;
            if isModernQuestStillWatched(id) == true then modernSelection.save(id); end
        end
        modernSelection.selectQuestForMap(id);
        local live, readable = getGameSuperTrackedQuestID();
        if pinModernTrackedQuest and (not readable or live ~= id) then beginModernZonePinHold(id) end
    end
    syncModernTrackedQuest();
end

function modernTrackerRowPool.toggleTrackedQuest(id, world)
    if not trackerMapID(id) then return end
    local live = getGameSuperTrackedQuestID();
    -- The visible pin can outlive a transient native navigation reset
    -- during a zone change. Let the user dismiss that pin as well.
    local pinned = pinModernTrackedQuest and modernPinnedQuestID == id
        and (not live or (modernZonePin and modernZonePin.id == id));
    if modernSelection.released ~= id and (live == id or pinned) then
        if not modernSelection.savedKey then
            modernSelection.clearSavedOnLoad = true;
            modernSelection.loadSaved();
        end
        modernSelection.cancelStartup();
        releaseModernSelection(id, true);
        modernSelection.save(nil);
        modernZonePin, modernSelection.id = nil, nil;
        modernSelection.recent, modernSelection.hint, modernSelection.zoneUntil = nil, nil, nil;
        -- A queued acceptance predating this click must not undo it.
        modernSelection.pendingAutoTrackQuestID, modernSelection.pendingAutoTrackElapsed,
            modernSelection.pendingAutoTrackAttempts = nil, nil, nil;
        modernSelection.clearNative();
        syncModernTrackedQuest();
    else
        modernTrackerRowPool.trackQuest(id, world);
    end
end

function modernTrackerRowPool.openMap(questID, mapID)
    local pool = modernTrackerRowPool;
    if WorldMapFrame and ShowUIPanel then
        if not WorldMapFrame:IsShown() then pool.invoke(ShowUIPanel, WorldMapFrame) end
    elseif type(ToggleWorldMap) == "function" then
        pool.invoke(ToggleWorldMap);
    end
    if trackerMapID(questID) and type(QuestMapFrame_OpenToQuestDetails) == "function" then
        pool.invoke(QuestMapFrame_OpenToQuestDetails, questID);
    elseif trackerMapID(mapID) and WorldMapFrame then
        pool.invoke(WorldMapFrame.SetMapID, WorldMapFrame, mapID);
    end
end

function modernTrackerRowPool.linkInChat(link)
    if type(link) ~= "string" or link == "" then return end
    local insert = ChatFrameUtil and ChatFrameUtil.InsertLink or ChatEdit_InsertLink;
    local inserted = trackerAPIValue(insert, link);
    if not inserted then
        modernTrackerRowPool.invoke(ChatFrameUtil and ChatFrameUtil.OpenChat or ChatFrame_OpenChat, link);
    end
end

function modernTrackerRowPool.untrackQuest(id, world)
    local pool, api = modernTrackerRowPool, C_QuestLog;
    if not api then return end
    local remove;
    if world and pool.worldWatched(id) == true then remove = api.RemoveWorldQuestWatch;
    elseif isModernQuestStillWatched(id) == true then remove = api.RemoveQuestWatch;
    else return end -- active, unwatched tasks are not removable.
    if not pool.invoke(remove, id) then return end
    releaseModernSelection(id, true);
    if modernSelection.hint and modernSelection.hint.id == id then modernSelection.hint = nil end
    if getGameSuperTrackedQuestID() == id then setNativeTrackedQuest(0) end
    updateModernTracker();
end

-- Native menus are allocated on demand. A pooled owner may have been
-- rebound before a menu callback runs; never operate on its new target.
function modernTrackerRowPool.openMenu(owner, key, valid, build)
    if not (MenuUtil and type(MenuUtil.CreateContextMenu) == "function") then return end
    local pool = modernTrackerRowPool;
    pool.invoke(MenuUtil.CreateContextMenu, owner, function(_, root)
        local function add(label, action)
            root:CreateButton(label, function()
                if pool.mouseAllowed(owner) and valid(owner, key) then action() end
            end);
        end
        build(root, add);
    end);
end

function modernTrackerRowPool.questMenu(owner, id, world)
    local pool, api = modernTrackerRowPool, C_QuestLog;
    if not api then return end
    local worldWatched = world and pool.worldWatched(id) == true;
    pool.openMenu(owner, id, function(button, target)
        return world and button.ctMouseEntry and (button.ctMouseEntry.questID or button.ctMouseEntry.preyID) == target
            or not world and button.ctQuestID == target;
    end, function(root, add)
        root:CreateTitle("Quest");
        add("Track Quest", function() pool.trackQuest(id, world) end);
        add("Open Map", function() pool.openMap(id) end);
        if not world then add("Open Quest Log", function() pool.openMap(id) end) end
        if trackerAPIValue(C_LFGList and C_LFGList.CanCreateQuestGroup, id) == true and type(LFGListUtil_FindQuestGroup) == "function" then
            add("Find Group", function()
                if trackerAPIValue(C_LFGList and C_LFGList.CanCreateQuestGroup, id) == true then pool.invoke(LFGListUtil_FindQuestGroup, id, false) end
            end);
        end
        -- Sharing/abandoning uses the native quest details: no insecure
        -- selection/abandon API sequence or custom confirmation dialog.
        if not world and trackerAPIValue(api.IsPushableQuest, id) == true and trackerAPIValue(IsInGroup) == true then
            add("Share Quest (Quest Log)", function() pool.openMap(id) end);
        end
        if type(GetQuestLink) == "function" then add("Link in Chat", function() pool.linkInChat(trackerAPIValue(GetQuestLink, id)) end) end
        if (type(api.RemoveQuestWatch) == "function" and isModernQuestStillWatched(id) == true) or (worldWatched and type(api.RemoveWorldQuestWatch) == "function") then
            add("Untrack", function() pool.untrackQuest(id, world) end);
        end
        if not world and trackerAPIValue(api.CanAbandonQuest, id) == true then
            add("Abandon Quest... (Quest Log)", function() pool.openMap(id) end);
        end
    end);
end

function modernTrackerRowPool.questClick(owner, button)
    local pool, id = modernTrackerRowPool, owner.ctQuestID;
    if not id or not pool.mouseAllowed(owner) then return end
    if button == "MiddleButton" then
        if showModernQuestDisclosure then
            modernQuestCollapsed[id] = not modernQuestCollapsed[id] or nil;
            updateModernTracker();
        end
    elseif button == "RightButton" then
        if IsControlKeyDown and IsControlKeyDown() then pool.questMenu(owner, id, false);
        elseif IsShiftKeyDown and IsShiftKeyDown() then pool.untrackQuest(id, false);
        else pool.openMap(id) end
    elseif button == "LeftButton" then
        if IsShiftKeyDown and IsShiftKeyDown() then pool.linkInChat(trackerAPIValue(GetQuestLink, id));
        else pool.toggleTrackedQuest(id, false) end
    end
end

-- Each quest slot owns its title and optional disclosure. Click handlers
-- are installed once and always read the current quest ID from the slot.
function modernTrackerRowPool.questEnter(self)
	local questID = self.ctQuestID;
	if editLayout.isEditing() or not questID or not showModernQuestControlTooltip
        or modernTrackerRowPool.nativeIconHovered(self) then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
	GameTooltip:SetText("Quest controls");
	if getModernSuperTrackedQuestID() == questID then
		if modernZonePin and getGameSuperTrackedQuestID() ~= questID then
			GameTooltip:AddLine("Pinned quest (navigation temporarily unavailable)", 1, 0.84, 0);
		else
			GameTooltip:AddLine("Tracked Quest", 1, 0.84, 0);
		end
	end
	GameTooltip:AddLine("Left-click: Track / clear navigation", 1, 1, 1);
	GameTooltip:AddLine("Right-click: Open quest on map", 1, 1, 1);
	if showModernQuestDisclosure then GameTooltip:AddLine("Middle-click: Expand or collapse objectives", 1, 1, 1); end
	GameTooltip:AddLine("Shift-left: Link in chat", 1, 1, 1);
	GameTooltip:AddLine("Shift-right: Stop watching quest", 1, 1, 1);
	if MenuUtil and MenuUtil.CreateContextMenu then GameTooltip:AddLine("Ctrl-right: Quest menu", 1, 1, 1); end
	GameTooltip:Show();
end

function modernTrackerRowPool.quest(parent)
	local section = parent.ctTrackerSectionKey;
	local questButton, bucket = modernTrackerRowPool.take(section and (section .. ":quest") or "quest");
	if questButton then return questButton end
	if section and not bucket.section then
		bucket.section = section;
		local buckets = modernTrackerRowPool.sectionBuckets[section];
		if not buckets then buckets = {}; modernTrackerRowPool.sectionBuckets[section] = buckets end
		buckets[#buckets+1] = bucket;
	end
	questButton = CreateFrame("Button", nil, parent);
	questButton:SetHeight(18);
	questButton:SetHitRectInsets(0, 0, 0, 0);
	questButton:RegisterForClicks("LeftButtonUp", "RightButtonUp", "MiddleButtonUp");
	local header = questButton:CreateFontString(nil, "OVERLAY", "GameFontNormal");
	header:SetJustifyH("LEFT");
	header:SetJustifyV("TOP");
	header:SetWordWrap(true);
	header:SetTextColor(1, 0.82, 0);
	questButton.header = header;
	questButton:SetScript("OnClick", modernTrackerRowPool.questClick);
	-- Keep this preference separate from quest-item and other UI
	-- tooltips. Existing quest rows honor changes without rebuilding.
	questButton.ctQuestControlTooltip = true;
	questButton:SetScript("OnEnter", modernTrackerRowPool.questEnter);
	questButton:SetScript("OnLeave", modernTrackerRowPool.mouseLeave);
	return modernTrackerRowPool.store(bucket, questButton);
end

function modernTrackerRowPool.disclosureClick(self)
	local questID = self.ctQuestButton.ctQuestID;
	if not modernTrackerRowPool.mouseAllowed(self) or not questID or not showModernQuestDisclosure then return end
	modernQuestCollapsed[questID] = not modernQuestCollapsed[questID] or nil;
	updateModernTracker();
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
	disclosure:SetScript("OnClick", modernTrackerRowPool.disclosureClick);
	questButton.disclosure = disclosure;
	return disclosure;
end

-- Keep model preparation and rendering in small, separate functions to
-- stay within WoW's local/upvalue limits.
-- Store only the scalars actually rendered, including the resolved title
-- color, objective text/percent and item shortcut. This is safe to compare
-- across events and avoids a second objective API read during rendering.
-- Copy on change, keeping old public records immutable. The renderer
-- still samples every objective on a real quest event, but does not
-- allocate or recursively compare identical models on stable refreshes.
function modernTrackerRowPool.prepareObjectives(id, percentCache, old, reliable)
	local objectives = module.readTrackerQuestData("objectives", id);
	if type(objectives) ~= "table" then return modernTrackerRowPool.empty, false end
	local updated, used, secret, hasBar = nil, 0, issecretvalue, nil;
	for i, objective in ipairs(objectives) do
		if not trackerReadableTable(objective) then reliable = false;
		else
			local kind, alternate = objective.type, objective.objectiveType;
			local text, finished, required, fulfilled = objective.text, objective.finished, objective.numRequired, objective.numFulfilled;
			-- Validate the public fields once. If any are restricted, retain
			-- the individually checked path and mark the read unreliable.
			local public = not secret or not (secret(kind) or secret(alternate) or secret(text)
				or secret(finished) or secret(required) or secret(fulfilled));
			if public then
				text = type(text) == "string" and text or "";
			else
				reliable = false;
				text = trackerZoneName(text) or "";
			end
			local bar = (isProgressBarType(kind, public) or isProgressBarType(alternate, public)) and true or nil;
            if bar then hasBar = true; end
			if text ~= "" or bar then
				finished = (public or isPublicValue(finished)) and finished == true;
				local progress, percent;
				if bar then
					percent = getTrackerProgressPercent(id, finished, required, fulfilled, percentCache);
					if percent ~= nil then progress = percent / 100 end
					if text == "" then text = "Progress" end
				elseif (public and type(required) == "number" and required > 0 and required < math.huge
					and type(fulfilled) == "number" and fulfilled >= 0 and fulfilled < math.huge)
					or (not public and validObjectiveCount(required) and required > 0 and validObjectiveCount(fulfilled)) then
					text = module.formatTrackerObjectiveCount(text, fulfilled, required);
					progress = math.min(1, fulfilled / required);
				end
				used = used + 1;
				local before = old and old[used];
				local record = before;
                -- Only a native progress bar needs its quest-objective index
                -- for later live updates. Plain lines carry the displayed
                -- text, completion state and exact fraction, with no empty
                -- bar fields in their retained model.
                local index = bar and i or nil;
                if not before or before.index ~= index or before.text ~= text or before.bar ~= bar
                    or before.finished ~= finished or before.progress ~= progress or before.percent ~= percent then
                    if bar then
                        record = {index=i, text=text, bar=true, finished=finished, progress=progress, percent=percent};
                    else
                        record = {text=text, finished=finished, progress=progress};
                    end
					if not updated then
						updated = {};
						for n = 1, used-1 do updated[n] = old[n]; end
					end
				end
				if updated then updated[used] = record; end
			end
		end
	end
	if not updated and old and used ~= #old then
		updated = {};
		for n = 1, used do updated[n] = old[n]; end
	end
	return updated or old or modernTrackerRowPool.empty, reliable, hasBar;
end

function modernTrackerRowPool.prepare(entry, playerLevel, percentCache, timers, prior)
	local index, info = entry.index, entry.info;
	local id = info.questID;
	if prior and prior.id ~= id then prior = nil; end
	local rawTitle = trackerZoneName(info.title);
	local baseTitle = rawTitle or ("Quest " .. id);
	local name = baseTitle;
	if displayLevels then
		local questLevel, difficultyLevel = getModernQuestLevels(info);
		if questLevel then
			local levelLabel = "[" .. questLevel .. "]";
			local difficultyColor = getModernQuestDifficultyCode(difficultyLevel, playerLevel);
			if difficultyColor then levelLabel = difficultyColor .. levelLabel .. "|r"; end
			name = levelLabel .. " " .. name;
		end
	end
	local item, reliable;
	if modernTrackerEvents.ctStartupThread and GetQuestLogSpecialItemInfo then
		local current = getQuestInfo(index);
		if not current or current.questID ~= id then
			index = trackerMapID(trackerAPIValue(C_QuestLog.GetLogIndexForQuestID, id));
			current = index and getQuestInfo(index);
		end
		if current and current.questID == id then
			item, reliable = getQuestSpecialItem(index, info, prior and prior.item);
		else
			-- Never associate an item at a shifted log index with another
			-- quest. The existing dirty reconciliation will reread it.
			modernTrackerEvents.ctTrackerDirty = true;
			reliable = false;
		end
	else item, reliable = getQuestSpecialItem(index, info, prior and prior.item); end
	reliable = reliable and rawTitle ~= nil;
	if displayLevels and (not isPublicValue(info.level) or not isPublicValue(info.difficultyLevel)) then reliable = false; end
	local tagIcon = entry.tag and entry.tag.icon or (module.TrackerSections and module.TrackerSections.classificationIcon(info.questClassification));
	local scopeIcon = entry.tag and entry.tag.scopeIcon;
	local campaign, collapsed = entry.campaign and true or nil, modernQuestCollapsed[id] and true or nil;
	local complete = module.readTrackerQuestCompletion(id, info);
	local objectives, timerEnd, hasBar = modernTrackerRowPool.empty, nil, nil;
	if not collapsed then
		if complete ~= true then timerEnd = modernTrackerRowPool.questDeadline(id, timers) end
		objectives, reliable, hasBar = modernTrackerRowPool.prepareObjectives(id, percentCache, prior and prior.objectives, reliable);
	end
    -- Only native progress bars use the unadorned title. Normal lines
    -- already keep the complete displayed title; do not duplicate it.
    local progressTitle = (hasBar or entry.preyQuest) and name ~= baseTitle and baseTitle or nil;
	if prior and prior.title == name and prior.rawTitle == progressTitle and prior.heading == entry.zoneHeading
		and prior.current == entry.currentZone and prior.pinned == entry.pinned and prior.campaign == campaign
		and prior.tagIcon == tagIcon and prior.scopeIcon == scopeIcon and prior.preyQuest == entry.preyQuest
		and prior.collapsed == collapsed and prior.item == item and prior.objectives == objectives
		and prior.complete == complete and prior.timerEnd == timerEnd then return prior, reliable end
    -- Most quests have no scope/instance tag, deadline, item or heading.
    -- Avoid reserving hash space for all absent fields in every model.
    local model = {id=id, title=name, objectives=objectives};
    if progressTitle then model.rawTitle = progressTitle end
    if campaign then model.campaign = true end
    if collapsed then model.collapsed = true end
    if entry.zoneHeading ~= nil then model.heading = entry.zoneHeading end
    if entry.currentZone ~= nil then model.current = entry.currentZone end
    if entry.pinned ~= nil then model.pinned = entry.pinned end
    if tagIcon ~= nil then model.tagIcon = tagIcon end
    if scopeIcon ~= nil then model.scopeIcon = scopeIcon end
    if entry.preyQuest ~= nil then model.preyQuest = entry.preyQuest end
    if item ~= nil then model.item = item end
    if complete ~= nil then model.complete = complete end
    if timerEnd ~= nil then model.timerEnd = timerEnd end
    return model, reliable;
end

function modernTrackerRowPool.prepareQuestList(ordered, playerLevel, percentCache, timers, old)
	local result, reliable = nil, true;
	for i, entry in ipairs(ordered) do
		if module.ctStartupYield then module.ctStartupYield("Quest model preparation"); end
		local before = old and old[i];
		local model, readable = modernTrackerRowPool.prepare(entry, playerLevel, percentCache, timers, before);
		if not readable then reliable = false end
		if model ~= before and not result then
			result = {};
			for n = 1, i-1 do result[n] = old[n]; end
		end
		if result then result[i] = model; end
	end
	if not result and old and #old ~= #ordered then
		result = {};
		for n = 1, #ordered do result[n] = old[n]; end
	end
	return result or old or modernTrackerRowPool.empty, reliable;
end

-- These models contain only ordinary Lua tables of public scalar values.
-- Compare exact values rather than concatenating strings or using hashes.
function modernTrackerRowPool.sameModel(a, b)
	if a == b then return true end
	if type(a) ~= "table" or type(b) ~= "table" then return false end
	for k, v in pairs(a) do
		local other = b[k];
		-- The common unchanged scalar/identity case needs no recursive call.
		if v ~= other and (type(v) ~= "table" or not modernTrackerRowPool.sameModel(v, other)) then return false end
	end
	for k in pairs(b) do if a[k] == nil then return false end end
	return true;
end

-- Other content feeds compare the same public, immutable model records.
module.sameTrackerModel = modernTrackerRowPool.sameModel;

local function renderModernTrackerQuest(frame, entry, y, combat)
	if module.ctStartupYield then module.ctStartupYield("Quest title layout"); end
	local name, objectives, questItem = entry.title, entry.objectives, not combat and entry.item;
	local hasObjectiveText = #objectives > 0;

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
	if module.ctStartupYield then module.ctStartupYield("Quest title controls"); end
	questButton.ctQuestID = not combat and entry.id or nil;
	if questButton.ctCombatDisplay ~= combat then
		questButton:EnableMouse(not combat);
		questButton.ctCombatDisplay = combat;
	end
	modernTrackerRowPool.position(questButton, frame.content, titleLeftInset, -4 - titleRightInset, y);
	local disclosure;
	if showModernQuestDisclosure and not combat then
		if not questButton.disclosure and module.ctStartupYield then module.ctStartupYield("Quest disclosure control"); end
		disclosure = modernTrackerRowPool.disclosure(questButton);
		modernTrackerRowPool.setText(disclosure.label, entry.collapsed and "+" or "-");
		if not disclosure:IsShown() then disclosure:Show(); end
	elseif questButton.disclosure and questButton.disclosure:IsShown() then
		questButton.disclosure:Hide();
	end
    if module.ctStartupYield then module.ctStartupYield("Quest title icons"); end
	-- The active arrow precedes the native icons so the final icon stays
	-- adjacent to the title. Only that quest reserves the arrow's width.
	local tracked = frame.ctLayoutTrackedQuestID == entry.id;
	local arrowWidth = tracked and QUEST_TRACK_ARROW_SIZE or 0;
	local arrowOffset = disclosure and disclosure:GetWidth() or 2;
	local iconStart = arrowOffset + arrowWidth;
	local ringKey, statusKey = modernTrackerRowPool.questBadgeKeys(entry.complete, entry.campaign, tracked);
	local hasIcon = ringKey ~= nil or statusKey ~= nil;
	local iconEnd = iconStart + (hasIcon and module._modernNativeIconSize or 0);
	local tagKey = entry.tagIcon;
	local scopeKey = entry.scopeIcon and modernTrackerRowPool.scopeIcon(entry.scopeIcon);
	local tagWidth = modernTrackerRowPool.iconWidth(tagKey);
	-- Scope-only quests reuse the same right-side texture as dungeon
	-- quests. A second texture is allocated only for overlapping types.
    local tagIsScope;
	if tagWidth == 0 and scopeKey then
        tagKey, scopeKey, tagIsScope = scopeKey, nil, true;
        tagWidth = modernTrackerRowPool.iconWidth(tagKey);
    end
	if scopeKey and scopeKey == tagKey then scopeKey, tagIsScope = nil, true end
	local scopeWidth = scopeKey and modernTrackerRowPool.iconWidth(scopeKey) or 0;
	local rightIconsWidth = tagWidth + scopeWidth + (scopeWidth > 0 and QUEST_TITLE_ICON_GAP or 0);
	local textInset = iconEnd + ((hasIcon or tracked) and QUEST_TITLE_ICON_GAP or 0);
	local contentWidth = frame.content:GetWidth();
	local available = contentWidth - titleLeftInset - titleRightInset - 4;
	local tagInset = rightIconsWidth > 0 and rightIconsWidth + QUEST_TITLE_ICON_GAP or 0;
	local wrapsTitle = (hasIcon or tracked or rightIconsWidth > 0) and available - 2 - textInset - tagInset < 56;
	local lineHeight = modernTrackerRowPool.iconRowHeight();
	local leftHeight = hasIcon and module._modernNativeIconSize or 0;
	local rightHeight = math.max(tagWidth, scopeWidth);
	local iconHeight = math.max(lineHeight, leftHeight, rightHeight);
	local leftClear = hasIcon and titleLeftInset + iconEnd + QUEST_TITLE_ICON_GAP - 2 or 0;
	local rightClear = rightIconsWidth > 0 and titleRightInset + rightIconsWidth + 2 + QUEST_TITLE_ICON_GAP or 0;
	-- Expanded quests can borrow space already occupied by objectives.
	-- Preserve the old safe layout for collapsed rows, narrow text
	-- columns and quest items that would intersect an oversized icon.
	local compact = hasObjectiveText and not wrapsTitle and iconHeight > lineHeight
		and not (questItem and ((modernQuestItemSide == 1 and hasIcon and iconStart < 4 + QUEST_ITEM_SIZE)
			or (modernQuestItemSide == 2 and rightIconsWidth > 0)))
		and contentWidth - 6 - trackerBulletWidth() - math.max(objectiveLeftInset, leftClear)
			- math.max(objectiveRightInset, rightClear) >= 56;
	local rowHeight = compact and lineHeight or iconHeight;
	local leftBottom = compact and leftHeight > lineHeight and headerY + leftHeight or 0;
	local rightBottom = compact and rightHeight > lineHeight and headerY + rightHeight or 0;
	local controlOffset = (rowHeight - 18) / 2;
	if disclosure then modernTrackerRowPool.position(disclosure, questButton, 0, nil, controlOffset); end
	questButton.ctTrackerArrowOffset, questButton.ctTrackerArrowY = arrowOffset, 3 + controlOffset;
	if not combat then modernQuestTitleRows[entry.id] = questButton; end
	local header = questButton.header;
	local textY = modernTrackerRowPool.iconTextOffset(rowHeight, module._modernQuestTitleTextSize);
	-- Keep a readable full-width title when controls consume the line.
	local tagY, moveArrow = 0, false;
	if wrapsTitle then
		moveArrow = tracked and iconEnd > available;
		if moveArrow then
			-- The ring and glyph are one badge; move the arrow, not
			-- the individual layers, when title controls must wrap.
			iconStart = arrowOffset;
		end
		textInset, textY = 2, rowHeight;
		tagY = textY;
		if moveArrow then
			questButton.ctTrackerArrowOffset, questButton.ctTrackerArrowY = 2, rowHeight + 2;
			textInset = 2 + arrowWidth + QUEST_TITLE_ICON_GAP;
			rowHeight = rowHeight + 18;
		end
	end
	local scopeY, scopeX = tagY, math.max(0, available - rightIconsWidth - 2);
	if scopeWidth > 0 and available - textInset - tagInset < 44 then
		-- At minimum width and maximum icon size, dedicate a line to
		-- the right-side markers. Stack only if the pair itself cannot fit.
		local line = modernTrackerRowPool.iconRowHeight(modernTrackerRowPool.fixedQuestTagSize);
		tagY = math.max(textY, rowHeight);
		scopeY = tagY;
		if rightIconsWidth > available - 2 then
			scopeY, scopeX = tagY + line, math.max(0, available - scopeWidth - 2);
		end
		textY = scopeY + line;
		tagInset = 0;
		if moveArrow then questButton.ctTrackerArrowY = textY + 2 end
	end
    modernTrackerRowPool.placeQuestBadge(questButton, ringKey, statusKey, iconStart, 0);
    if module.ctStartupYield and (tagKey or scopeKey or (combat and tracked)) then
        module.ctStartupYield("Quest title right icons");
    end
	-- Keep the original instance tag at the right edge. The native
	-- account/Warband marker fits immediately to its left when both apply.
    -- Combat docks keep their existing display-only behavior.
	if tagKey or questButton.ctQuestTagIcon then
        modernTrackerRowPool.placeQuestTagIcon(questButton, questButton, "ctQuestTagIcon", tagKey,
		    math.max(0, available - tagWidth - 2), tagY, not combat and entry.id or nil, tagIsScope);
    end
	if scopeKey or questButton.ctQuestScopeIcon then
		modernTrackerRowPool.placeQuestTagIcon(questButton, questButton, "ctQuestScopeIcon", scopeKey,
            scopeX, scopeY, not combat and entry.id or nil, true);
	end
	if combat and tracked then
		modernTrackerRowPool.placeIcon(questButton, questButton, "ctCombatArrow", "trackedQuest",
			arrowOffset, controlOffset, nil, QUEST_TRACK_ARROW_SIZE);
	else modernTrackerRowPool.hideIcon(questButton, "ctCombatArrow"); end
    if module.ctStartupYield then module.ctStartupYield("Quest title text"); end
	modernTrackerRowPool.position(header, questButton, textInset, -2 - tagInset, textY);
	module.setTrackerFontSize(header, module._modernQuestTitleTextSize);
	modernTrackerRowPool.setTextRole(header, "title", 1, 0.82, 0);
	modernTrackerRowPool.setText(header, name);
	if not header:IsShown() then header:Show(); end
	local headerHeight = math.max(itemBesideTitle and QUEST_ITEM_SIZE or 18, rowHeight,
		compact and 0 or tagY + tagWidth, compact and 0 or scopeY + scopeWidth,
		textY + header:GetStringHeight() + 1);
	if questButton:GetHeight() ~= headerHeight then questButton:SetHeight(headerHeight); end
	if not questButton:IsShown() then questButton:Show(); end
	y = y + headerHeight + module._modernQuestTextPadding;
	local itemY = y;
	if questItem and not modernTrackerCollapsed then
		addQuestItemVisual(frame, questItem, itemBesideTitle and headerY or itemY);
	end
	for _, objective in ipairs(objectives) do
		if module.ctStartupYield then module.ctStartupYield("Quest objective layout"); end
		-- Only lines that start beside the icon need horizontal clearance.
		local left = y < leftBottom and math.max(objectiveLeftInset, leftClear) or objectiveLeftInset;
		local right = y < rightBottom and math.max(objectiveRightInset, rightClear) or objectiveRightInset;
		y = y + addTrackerObjective(frame.content, objective.text, y, objective.finished, left, right, objective.progress, entry.campaign);
		if objective.bar then
			left = y < leftBottom and math.max(objectiveLeftInset, leftClear) or objectiveLeftInset;
			right = y < rightBottom and math.max(objectiveRightInset, rightClear) or objectiveRightInset;
			if combat then
				frame.ctInstanceBarCount = (frame.ctInstanceBarCount or 0) + 1;
				local bars = frame.ctInstanceBars;
				if not bars then bars = {}; frame.ctInstanceBars = bars end
				local bar = bars[frame.ctInstanceBarCount];
				if not bar then bar = createTrackerProgressBar(frame.content); bars[frame.ctInstanceBarCount] = bar end
				modernTrackerRowPool.position(bar, frame.content, 2 + left + trackerBulletWidth(), -4 - right, y + 1);
				bar.ctQuestID, bar.ctObjectiveIndex = not objective.nativeWidget and entry.id or nil, objective.index;
				setTrackerProgressBarPercent(bar, objective.percent, objective.barLabel);
				if not bar:IsShown() then bar:Show() end
				y = y + 18 + module._modernQuestTextPadding;
			else
				y = y + addTrackerProgressBar(frame.content, y, objective.percent, left, right, not objective.nativeWidget and entry.id or nil, entry.rawTitle or entry.title, objective.index, objective.barLabel);
			end
		end
	end
	if entry.timerEnd then
        local left = y < leftBottom and math.max(objectiveLeftInset, leftClear) or objectiveLeftInset;
        local right = y < rightBottom and math.max(objectiveRightInset, rightClear) or objectiveRightInset;
        local label = addTrackerText(frame.content, modernTrackerRowPool.questTimerText(entry.timerEnd, trackingTime()), y,
            "GameFontHighlightSmall", 1, 0.82, 0, left, right,
            module._modernObjectiveTextSize, "objective", ":questTimer");
        label.ctTimerEnd = entry.timerEnd;
        y = y + label:GetStringHeight() + module._modernQuestTextPadding;
    end
	if questItem and not itemBesideTitle then y = math.max(y, itemY + QUEST_ITEM_SIZE + module._modernQuestTextPadding); end
	-- A short quest still needs enough clearance before the next row.
	return math.max(y, leftBottom, rightBottom) + 4;
end

function modernTrackerRowPool.attachInstanceQuests(models, quests, context, cacheKey)
	local pool = modernTrackerRowPool;
	if not quests or #quests == 0 or not context then pool[cacheKey] = nil; return models end
	local cached = pool[cacheKey];
	if cached and cached.base == models and cached.context == context
		and pool.sameModel(cached.quests, quests) then return cached.models end
	local result, found = {}, false;
	for i, model in ipairs(models or modernTrackerRowPool.empty) do
		if model.key == "scenario" then
			local copy = {};
			for key, value in pairs(model) do copy[key] = value end
			copy.instanceQuests = quests;
			if copy.title == "Prey Hunt" then copy.title = context.heading end
			for n, quest in ipairs(quests) do
				if quest.preyQuest then
					for _, activity in ipairs(model.entries) do
						if activity.preyID == quest.id then
							local entries, combined, objectives = {}, {}, {};
							for _, other in ipairs(model.entries) do if other ~= activity then entries[#entries+1] = other end end
							for i, other in ipairs(quests) do combined[i] = other end
							local decorated = {};
							for key, value in pairs(quest) do decorated[key] = value end
							local nativeBar;
							for _, objective in ipairs(activity.objectives) do if objective.percent ~= nil then nativeBar = true; break end end
							for _, objective in ipairs(quest.objectives) do
								if not (nativeBar and objective.bar) then objectives[#objectives+1] = objective end
							end
							for _, objective in ipairs(activity.objectives) do
								objectives[#objectives+1] = {text=objective.text, finished=objective.finished, progress=objective.progress,
									bar=objective.percent ~= nil, percent=objective.percent, barLabel=objective.barLabel, nativeWidget=true};
							end
							if activity.note then objectives[#objectives+1] = {text=activity.note, finished=false} end
							decorated.objectives = objectives;
							combined[n] = decorated;
							copy.entries, copy.instanceQuests = entries, combined;
							break;
						end
					end
					break; -- exactly one active native hunt
				end
			end
			result[i], found = copy, true;
		else result[i] = model end
	end
	if not found then
		table.insert(result, 1, {key="scenario", title=context.heading, entries={}, instanceQuests=quests});
	end
	pool[cacheKey] = {base=models, quests=quests, context=context, models=result};
	return result;
end

function modernTrackerRowPool.retireSections(models, combatOnly)
	local sections = module.TrackerSections;
	if not sections then return end
	for key, panel in pairs(sections.frames) do
		local visible;
		for _, model in ipairs(models or modernTrackerRowPool.empty) do
			if model.key == key then visible = true; break end
		end
		if not visible and (not combatOnly or sections.isCombatContent(key)) then
			if sections.hideMythicTimer then sections.hideMythicTimer(panel); end
			if panel:IsShown() then panel:Hide(); end
			panel.ctRenderedModel = nil;
			for i = 1, (panel.usedBars or 0) do modernTrackerRowPool.retireBar(panel.bars[i]); end
			panel.usedBars = 0;
		end
	end
end

function modernTrackerRowPool.retainSectionRows(panel)
	-- A section's FontStrings keep their permanent parent. Unchanged
	-- content can move as one frame instead of remeasuring every row.
	local buckets = panel and modernTrackerRowPool.sectionBuckets[panel.ctTrackerSectionKey];
	if not buckets then return end
	for i = 1, #buckets do
		local bucket = buckets[i];
		bucket.used = bucket.active;
	end
end

-- Shared style for adjustable subsection dividers and their preview.
-- Lazily create at most three gradient textures per pooled region. The
-- existing one-pixel zone lines never need any gradient textures.
function module.styleTrackerDivider(line, parent, major, width)
	major = not not major;
	local mode = major and module._modernDividerColorMode or "Zone";
	local version = mode == "Custom Gradient" and module._dividerPaletteVersion or 0;
	local colors = mode == "Custom Gradient" and module._modernDividerCustomColors
		or mode == "Gradient" and module._modernDividerGradientColors or nil;
	width = math.max(1, width or 1);
	local modeChanged = line.ctDividerMode ~= mode;
	local paletteChanged = modeChanged or line.ctDividerVersion ~= version;
	local geometryChanged = modeChanged or line.ctDividerWidth ~= width;
	local height = major and module._modernDividerSize or 1;
	if line.ctDividerHeight ~= height then
		line:SetHeight(height);
		line.ctDividerHeight = height;
	end
	if not paletteChanged and (not colors or not geometryChanged) then return end
	local native = type(line.SetGradient) == "function" and type(CreateColor) == "function";
	local legacy = type(line.SetGradientAlpha) == "function";
	local gradient = colors and (native or legacy);
	local segments = line.ctDividerSegments;
	local used = gradient and #colors - 1 or 0;
	if gradient then
		-- The base remains an anchor, not an additional opaque layer.
		if paletteChanged then line:SetColorTexture(0, 0, 0, 0); end
		if not segments then segments = {}; line.ctDividerSegments = segments; end
		for i=1,used do
			local segment = segments[i];
			if not segment then
				segment = parent:CreateTexture(nil, "ARTWORK");
				segment:SetTexture("Interface\\Buttons\\WHITE8X8");
				segments[i] = segment;
			end
			-- Exact adjacent endpoints, no solid blocks or hard transitions.
			if geometryChanged then
				segment:ClearAllPoints();
				segment:SetPoint("TOPLEFT", line, "TOPLEFT", width*(i-1)/used, 0);
				segment:SetPoint("BOTTOMRIGHT", line, "BOTTOMLEFT", width*i/used, 0);
			end
			if paletteChanged then
				local first, last = colors[i], colors[i+1];
				if native then
					segment:SetGradient("HORIZONTAL", CreateColor(first[1],first[2],first[3],0.90), CreateColor(last[1],last[2],last[3],0.90));
				else
					segment:SetGradientAlpha("HORIZONTAL", first[1],first[2],first[3],0.90,last[1],last[2],last[3],0.90);
				end
			end
			if not segment:IsShown() then segment:Show(); end
		end
	elseif colors then
		-- Compatibility fallback only when neither native gradient API exists.
		local r,g,b = 1,1,0;
		if mode == "Custom Gradient" then r,g,b = module.trackerCustomGradientRGB(colors,0.5); end
		line:SetColorTexture(r,g,b,0.90);
	elseif major then line:SetColorTexture(0.94,0.76,0.36,0.90);
	else line:SetColorTexture(0.70,0.58,0.38,0.55); end
	for i=used+1,segments and #segments or 0 do
		if segments[i]:IsShown() then segments[i]:Hide(); end
	end
	line.ctMajorSeparator, line.ctDividerMode = major, mode;
	line.ctDividerVersion, line.ctDividerWidth = version, width;
end

function modernTrackerRowPool.sectionCollapsed(key)
	local bit = modernTrackerRowPool.sectionBits[key];
	return bit ~= nil and math.floor(modernTrackerRowPool.sectionMask / bit) % 2 == 1;
end

-- IDs belong to their own content namespaces; recipe recrafts and
-- collectable types must not share a collapse state.
function modernTrackerRowPool.entryKey(entry)
    if entry.questID then return "quest:" .. entry.questID end
    if entry.preyID then return "prey:" .. entry.preyID end
    if entry.achievementID then return "achievement:" .. entry.achievementID end
    if entry.recipeID then return "recipe:" .. entry.recipeID .. (entry.recraft and ":recraft" or "") end
    if entry.trackID then return "collection:" .. entry.trackType .. ":" .. entry.trackID end
    if entry.activityID then return entry.category .. ":" .. entry.activityID end
    if entry.stepID then return "step:" .. entry.stepID end
    return "instance:" .. (entry.instanceKey or entry.title);
end

function modernTrackerRowPool.entryIsCollapsed(entry)
    if entry.questID then return showModernQuestDisclosure and modernTrackerRowPool.worldCollapsed[entry.questID] end
    local states = modernTrackerRowPool.entryCollapsed;
    return not entry.mythic and next(states) and states[modernTrackerRowPool.entryKey(entry)];
end

function modernTrackerRowPool.setEntryCollapsed(entry, collapsed)
    local pool = modernTrackerRowPool;
    if entry.mythic then return end -- keep the live keystone timer available.
    if entry.questID then
        if showModernQuestDisclosure then pool.worldCollapsed[entry.questID] = collapsed or nil end
    else
        pool.entryCollapsed[pool.entryKey(entry)] = collapsed or nil;
    end
end

function modernTrackerRowPool.toggleSectionEntries(key)
    local pool = modernTrackerRowPool;
    local frame = modernTracker;
    local snapshot = frame and frame.ctTrackerRenderSnapshot;
    if not frame or not snapshot then return end
    if key == "quests" or key == "campaign" then
        if not showModernQuestDisclosure and not showModernCollapseQuests then return end
        local expand = true;
        for _, entry in ipairs(snapshot.quests) do
            if pool.questSection(entry) == key and not modernQuestCollapsed[entry.id] then expand = false; break end
        end
        for _, entry in ipairs(snapshot.quests) do
            if pool.questSection(entry) == key then modernQuestCollapsed[entry.id] = not expand or nil end
        end
    else
        for _, model in ipairs(snapshot.sections or modernTrackerRowPool.empty) do
            if model.key == key then
                local expand = true;
                for _, entry in ipairs(model.entries) do
                    if not entry.mythic and (not entry.questID or showModernQuestDisclosure) and not pool.entryIsCollapsed(entry) then expand = false; break end
                end
                if showModernQuestDisclosure or showModernCollapseQuests then
                    for _, quest in ipairs(model.instanceQuests or modernTrackerRowPool.empty) do if not modernQuestCollapsed[quest.id] then expand = false; break end end
                    for _, quest in ipairs(model.instanceQuests or modernTrackerRowPool.empty) do modernQuestCollapsed[quest.id] = not expand or nil end
                end
                for _, entry in ipairs(model.entries) do pool.setEntryCollapsed(entry, not expand) end
                break;
            end
        end
    end
    if pool.sectionCollapsed(key) then
        pool.sectionMask = pool.sectionMask - pool.sectionBits[key];
        module:setOption("sectionCollapseMask", pool.sectionMask ~= 0 and pool.sectionMask or nil, false);
    end
    updateModernTracker();
end

function modernTrackerRowPool.toggleAllSections()
    local pool = modernTrackerRowPool;
    local frame = modernTracker;
    if not frame then return end
    local snapshot = frame.ctTrackerRenderSnapshot;
    local keys = {};
    for _, entry in ipairs(snapshot and snapshot.quests or modernTrackerRowPool.empty) do
        local key = pool.questSection(entry);
        if key then keys[key] = true end
    end
    for _, model in ipairs(snapshot and snapshot.sections or frame.ctLastSectionModels or modernTrackerRowPool.empty) do
        if pool.sectionBits[model.key] then keys[model.key] = true end
    end
    -- A collapsed tracker has no rendered quest rows. Right-click
    -- restores the window and opens all subsection dividers at once.
    if modernTrackerCollapsed then
        modernTrackerCollapsed = false;
        if pool.sectionMask ~= 0 then
            pool.sectionMask = 0;
            module:setOption("sectionCollapseMask", nil, false);
        end
        updateModernTracker();
        return;
    end
    local expand = true;
    for key in pairs(keys) do if not pool.sectionCollapsed(key) then expand = false; break end end
    local mask = pool.sectionMask;
    for key in pairs(keys) do
        local bit = pool.sectionBits[key];
        if pool.sectionCollapsed(key) ~= (not expand) then mask = mask + (expand and -bit or bit) end
    end
    if mask == pool.sectionMask then return end
    pool.sectionMask = mask;
    module:setOption("sectionCollapseMask", mask ~= 0 and mask or nil, false);
    updateModernTracker(true, true);
end

function modernTrackerRowPool.toggleSection(button, mouseButton)
	local key = button.ctSectionKey;
	local bit = modernTrackerRowPool.sectionBits[key];
	-- Secure quest-item targets cannot be repositioned during combat.
	if not bit or not button.ctSectionLine or not modernTrackerRowPool.mouseAllowed(button) then return end
	if mouseButton == "RightButton" then modernTrackerRowPool.toggleSectionEntries(key); return end
	local mask = modernTrackerRowPool.sectionMask;
	mask = mask + (modernTrackerRowPool.sectionCollapsed(key) and -bit or bit);
	modernTrackerRowPool.sectionMask = mask;
	module:setOption("sectionCollapseMask", mask ~= 0 and mask or nil, false);
	-- A visibility-only change can reuse immutable quest and section models.
	-- Any pending quest event still takes precedence.
	updateModernTracker(true, true);
end

function modernTrackerRowPool.refreshDividerColors(frame)
	local pool = frame and frame.ctTrackerSeparators;
	if not pool then return end
	local parent = frame.content;
	local width = parent:GetWidth();
	for i=1,pool.active do
		local line = pool[i];
		if line.ctMajorSeparator then module.styleTrackerDivider(line, parent, true, width + line.ctTrackerRight - line.ctTrackerLeft); end
	end
end

function module.refreshTrackerDividerColors()
	modernTrackerRowPool.refreshDividerColors(modernTracker);
	local dock = modernTrackerRowPool.combatActivityDock;
	if dock and dock:IsShown() then modernTrackerRowPool.refreshDividerColors(dock); end
	if module.refreshDividerGradientPreview then module.refreshDividerGradientPreview(); end
end

function modernTrackerRowPool.sectionDividerEnter(self)
	if not showModernQuestControlTooltip then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
	GameTooltip:SetText("Subsection controls");
	GameTooltip:AddLine("Left-click: Expand or collapse subsection", 1, 1, 1);
	GameTooltip:AddLine("Right-click: Expand or collapse its objectives", 1, 1, 1);
	GameTooltip:Show();
end

function modernTrackerRowPool.separator(frame, y, major, key)
	if y <= 2 and not key then return y end
	local pool = frame.ctTrackerSeparators;
	if not pool then pool = {used=0, active=0}; frame.ctTrackerSeparators = pool; end
	pool.used = pool.used + 1;
	local line = pool[pool.used];
	if not line then
		line = frame.content:CreateTexture(nil, "ARTWORK");
		pool[pool.used] = line;
	end
	local buttonSize = math.max(18, module._modernDividerSize);
	local button = line.ctSectionButton;
	if button and button.ctSectionKey ~= key then
		if button.ctSectionLine == line then button:Hide(); button.ctSectionLine = nil; end
		line.ctSectionButton = nil;
		button = nil;
	end
	if key then
		local buttons = frame.ctSectionButtons;
		if not buttons then buttons = {}; frame.ctSectionButtons = buttons; end
		button = buttons[key];
		if not button then
			button = CreateFrame("Button", nil, frame.content, "UIPanelButtonTemplate");
			button:SetSize(buttonSize, buttonSize);
			button:RegisterForClicks("LeftButtonUp", "RightButtonUp");
			button.ctQuestControlTooltip = true;
			button:SetScript("OnClick", modernTrackerRowPool.toggleSection);
			button:SetScript("OnEnter", modernTrackerRowPool.sectionDividerEnter);
			button:SetScript("OnLeave", modernTrackerRowPool.mouseLeave);
			buttons[key] = button;
			button.ctSectionKey = key;
		end
		if button:GetWidth() ~= buttonSize or button:GetHeight() ~= buttonSize then button:SetSize(buttonSize, buttonSize); end
		if button.ctSectionLine ~= line then
			-- A section can move to a different divider slot after sorting.
			-- Keep its own button and never allocate another for that key.
			local oldLine = button.ctSectionLine;
			if oldLine and oldLine.ctSectionButton == button then oldLine.ctSectionButton = nil; end
			button:ClearAllPoints();
			button:SetPoint("LEFT", line, "RIGHT", 4, 0);
			button.ctSectionLine = line;
		end
		line.ctSectionButton = button;
		modernTrackerRowPool.setText(button, modernTrackerRowPool.sectionCollapsed(key) and "+" or "-");
		if not button:IsShown() then button:Show(); end
	end
	line.ctSectionKey = key;
	-- Keep the button at least 18px square, growing with a thicker divider.
	-- Untitled/noninteractive major dividers also keep four pixels below.
	local right = key and -(buttonSize + 8) or -4;
	modernTrackerRowPool.position(line, frame.content, 2, right, y + (key and (buttonSize - module._modernDividerSize) / 2 or 2));
	module.styleTrackerDivider(line, frame.content, major, frame.content:GetWidth() + right - 2);
	if not line:IsShown() then line:Show(); end
	return y + (key and buttonSize + 4 or major and module._modernDividerSize + 6 or 7);
end

function modernTrackerRowPool.finishSeparators(frame)
	local pool = frame.ctTrackerSeparators;
	frame.ctTrackerHasCollapsedSections = false;
	if not pool then return end
	for i = 1, pool.used do
		if modernTrackerRowPool.sectionCollapsed(pool[i].ctSectionKey) then frame.ctTrackerHasCollapsedSections = true; end
	end
	for i = pool.used + 1, pool.active do
		local line = pool[i];
		line:Hide();
		if line.ctSectionButton and line.ctSectionButton.ctSectionLine == line then
			line.ctSectionButton:Hide();
			line.ctSectionButton.ctSectionLine = nil;
		end
		line.ctSectionButton = nil;
		line.ctSectionKey = nil;
		for _, segment in ipairs(line.ctDividerSegments or modernTrackerRowPool.empty) do segment:Hide(); end
		line.ctDividerMode = nil; -- re-show the pooled segments on reuse.
	end
	pool.active = pool.used;
end

function modernTrackerRowPool.isPrioritySection(model)
	return model.key == "scenario" or model.key == "world";
end

function modernTrackerRowPool.samePrioritySections(previous, current)
	if previous == current then return true end
	-- The immutable priority panels form the leading portion of both
	-- arrays. Compare that prefix once, without temporary lookup closures.
	local i = 1;
	while true do
		local old, new = previous and previous[i], current and current[i];
		local oldPriority = old and modernTrackerRowPool.isPrioritySection(old);
		local newPriority = new and modernTrackerRowPool.isPrioritySection(new);
		if not oldPriority and not newPriority then return true end
		if old ~= new then return false end
		i = i + 1;
	end
end

function modernTrackerRowPool.mouseLeave(owner)
    if GameTooltip.GetOwner then
        if GameTooltip:GetOwner() == owner then GameTooltip:Hide() end
    elseif showModernQuestControlTooltip then GameTooltip:Hide() end
end

function modernTrackerRowPool.retireMouse(title)
    local button = title.ctMouseButton;
    if not button then return end
    modernTrackerRowPool.mouseLeave(button);
    button.ctMouseEntry = nil;
    if button:IsShown() then button:Hide() end
end

function modernTrackerRowPool.contentMap(entry)
    local api = C_ContentTracking;
    if entry.trackID and api and type(api.GetBestMapForTrackable) == "function" then
        local ok, result, mapID = pcall(api.GetBestMapForTrackable, entry.trackType, entry.trackID);
        if ok and isPublicValue(result) and trackerMapID(mapID) then return mapID end
    elseif entry.instanceMapID or entry.source == "scenario" or entry.stepID then
        return trackerMapID(trackerAPIValue(C_Map and C_Map.GetBestMapForUnit, "player"));
    end
end

function modernTrackerRowPool.openEntry(entry)
    local pool = modernTrackerRowPool;
    if entry.achievementID then
        pool.invoke(ShowAchievementFrameForAchievement or OpenAchievementFrameToAchievement, entry.achievementID);
    elseif entry.recipeID then
        pool.invoke(C_TradeSkillUI and C_TradeSkillUI.OpenRecipe, entry.recipeID);
    elseif entry.instanceMapID then
        local instance = trackerMapID(trackerAPIValue(C_EncounterJournal and C_EncounterJournal.GetInstanceForGameMap, entry.instanceMapID));
        if instance then
            if type(EncounterJournal_OpenJournal) ~= "function" then
                pool.invoke(EncounterJournal_LoadUI or (C_AddOns and C_AddOns.LoadAddOn), "Blizzard_EncounterJournal");
            end
            if pool.invoke(EncounterJournal_OpenJournal, entry.instanceDifficulty, instance) then return end
        end
        local map = pool.contentMap(entry);
        if map then pool.openMap(nil, map) end
    elseif entry.trackID then
        if not pool.invoke(ContentTrackingUtil and ContentTrackingUtil.OpenMapToTrackable, entry.trackType, entry.trackID) then
            local map = pool.contentMap(entry);
            if map then pool.openMap(nil, map) end
        end
    elseif entry.activityID then
        -- The activity menu exposes the native untrack/link actions;
        -- no unverified panel-opening function or hard-coded tab index.
        return;
    else
        local map = pool.contentMap(entry);
        if map then pool.openMap(nil, map) end
    end
end

function modernTrackerRowPool.entryMenu(owner, entry)
    local pool = modernTrackerRowPool;
    pool.openMenu(owner, pool.entryKey(entry), function(button, key)
        return button.ctMouseEntry ~= nil and pool.entryKey(button.ctMouseEntry) == key;
    end, function(root, add)
        root:CreateTitle(entry.title);
        if entry.achievementID and type(ShowAchievementFrameForAchievement or OpenAchievementFrameToAchievement) == "function" then
            add("Open Achievement", function() pool.openEntry(entry) end);
        elseif entry.recipeID and C_TradeSkillUI and type(C_TradeSkillUI.OpenRecipe) == "function" then
            add("Open Recipe", function() pool.openEntry(entry) end);
        elseif entry.instanceMapID then
            add("Open Encounter Journal", function() pool.openEntry(entry) end);
        elseif entry.trackID then
            add("Open Source Map", function() pool.openEntry(entry) end);
        end
        local map = pool.contentMap(entry);
        if map then add("Open Map", function() pool.openMap(nil, map) end) end
        if entry.achievementID or entry.trackID then
            local api, types, stop = C_ContentTracking, Enum and Enum.ContentTrackingType, Enum and Enum.ContentTrackingStopType;
            local kind = entry.trackType or (types and types.Achievement);
            local id = entry.trackID or entry.achievementID;
            if api and type(api.StopTracking) == "function" and kind ~= nil and stop and stop.Manual ~= nil then
                add("Untrack", function() pool.invoke(api.StopTracking, kind, id, stop.Manual) end);
            end
        elseif entry.recipeID and C_TradeSkillUI and type(C_TradeSkillUI.SetRecipeTracked) == "function" then
            add("Untrack", function() pool.invoke(C_TradeSkillUI.SetRecipeTracked, entry.recipeID, false, entry.recraft == true) end);
        elseif entry.activityID then
            local monthly = entry.category == "Traveler's Log";
            local api = monthly and C_PerksActivities or C_NeighborhoodInitiative;
            local remove = api and (monthly and api.RemoveTrackedPerksActivity or api.RemoveTrackedInitiativeTask);
            if type(remove) == "function" then add("Untrack", function() pool.invoke(remove, entry.activityID) end) end
            if monthly and api and type(api.GetPerksActivityChatLink) == "function" then
                add("Link in Chat", function() pool.linkInChat(trackerAPIValue(api.GetPerksActivityChatLink, entry.activityID)) end);
            end
        end
        if not entry.mythic and (not entry.questID or showModernQuestDisclosure) then
            add(pool.entryIsCollapsed(entry) and "Expand Objectives" or "Collapse Objectives", function()
                pool.setEntryCollapsed(entry, not pool.entryIsCollapsed(entry)); updateModernTracker();
            end);
        end
    end);
end

function modernTrackerRowPool.sectionClick(owner, button)
    local pool, entry = modernTrackerRowPool, owner.ctMouseEntry;
    if not entry or not pool.mouseAllowed(owner) then return end
    local id = entry.questID or entry.preyID;
    if button == "MiddleButton" then
        if not entry.mythic then pool.setEntryCollapsed(entry, not pool.entryIsCollapsed(entry)); updateModernTracker() end
    elseif button == "LeftButton" then
        if id then
            if IsShiftKeyDown and IsShiftKeyDown() then pool.linkInChat(trackerAPIValue(GetQuestLink, id));
            else pool.toggleTrackedQuest(id, true) end
        elseif entry.activityID then pool.entryMenu(owner, entry);
        else pool.openEntry(entry) end
    elseif button == "RightButton" then
        if id then
            if IsControlKeyDown and IsControlKeyDown() then pool.questMenu(owner, id, true);
            elseif IsShiftKeyDown and IsShiftKeyDown() then pool.untrackQuest(id, true);
            else pool.openMap(id) end
        elseif entry.instanceMapID or entry.source == "scenario" or entry.stepID or entry.trackID then
            if IsControlKeyDown and IsControlKeyDown() then pool.entryMenu(owner, entry);
            else
                if entry.trackID and ContentTrackingUtil and type(ContentTrackingUtil.OpenMapToTrackable) == "function" then pool.openEntry(entry);
                else local map = pool.contentMap(entry); if map then pool.openMap(nil, map) else pool.entryMenu(owner, entry) end end
            end
        else pool.entryMenu(owner, entry) end
    end
end

function modernTrackerRowPool.sectionEntryEnter(self)
    local pool = modernTrackerRowPool;
    local e = self.ctMouseEntry;
    if not e or not showModernQuestControlTooltip or not pool.mouseAllowed(self)
        or pool.nativeIconHovered(self.ctMouseTitle) then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
    GameTooltip:SetText(e.title);
    if e.questID or e.preyID then
        GameTooltip:AddLine("Left-click: Track / clear navigation", 1, 1, 1);
        GameTooltip:AddLine("Right-click: Open map", 1, 1, 1);
        GameTooltip:AddLine("Shift-left: Link in chat", 1, 1, 1);
        GameTooltip:AddLine("Ctrl-right: Quest menu", 1, 1, 1);
    elseif e.achievementID then GameTooltip:AddLine("Left-click: Open achievement", 1, 1, 1);
    elseif e.recipeID then GameTooltip:AddLine("Left-click: Open recipe", 1, 1, 1);
    elseif e.instanceMapID then GameTooltip:AddLine("Left-click: Open Encounter Journal", 1, 1, 1);
    elseif e.trackID then GameTooltip:AddLine("Left-click: Open source map", 1, 1, 1);
    elseif e.activityID then GameTooltip:AddLine("Left-click: Activity menu", 1, 1, 1) end
    if not e.mythic and (not e.questID or showModernQuestDisclosure) then GameTooltip:AddLine("Middle-click: Expand or collapse objectives", 1, 1, 1) end
    if not (e.questID or e.preyID) then
        GameTooltip:AddLine((e.instanceMapID or e.source == "scenario" or e.stepID or e.trackID) and "Right-click: Open map; Ctrl-right: Menu" or "Right-click: Menu", 1, 1, 1);
    end
    GameTooltip:Show();
end

function modernTrackerRowPool.bindSectionMouse(title, panel, entry, combat)
    local pool = modernTrackerRowPool;
    if combat then pool.retireMouse(title); return end
    local button = title.ctMouseButton;
    if not button then
        button = CreateFrame("Button", nil, panel);
        button:SetAllPoints(title);
        button.ctQuestControlTooltip = true;
        button:RegisterForClicks("LeftButtonUp", "RightButtonUp", "MiddleButtonUp");
        button:SetScript("OnClick", pool.sectionClick);
        button:SetScript("OnLeave", pool.mouseLeave);
        button:SetScript("OnEnter", modernTrackerRowPool.sectionEntryEnter);
        title.ctMouseButton = button;
        button.ctMouseTitle = title;
    end
    if button.ctMouseEntry and button.ctMouseEntry ~= entry
        and GameTooltip.GetOwner and GameTooltip:GetOwner() == button then GameTooltip:Hide() end
    button.ctMouseEntry = entry;
    if not button:IsShown() then button:Show() end
end

function modernTrackerRowPool.worldDisclosureClick(self)
    if not modernTrackerRowPool.mouseAllowed(self) or not showModernQuestDisclosure or not self.ctQuestID then return end
    local states = modernTrackerRowPool.worldCollapsed;
    states[self.ctQuestID] = not states[self.ctQuestID] or nil;
    updateModernTracker();
end

function modernTrackerRowPool.activityQuestTitle(panel, entry, y, width, combat)
    local world = entry.questID ~= nil;
    local collapsed = world and showModernQuestDisclosure and not not modernTrackerRowPool.worldCollapsed[entry.questID]
        or not world and modernTrackerRowPool.entryIsCollapsed(entry);
    local status = world and modernTrackerRowPool.statusIcon(entry.complete, true);
    local typeIcon = world and not entry.bonus and "world" or nil;
    local disclosureShown = world and showModernQuestDisclosure and not combat;
    local start = disclosureShown and 18 or 0;
    local size = modernTrackerRowPool.fixedActivityIconSize;
    local iconWidth = modernTrackerRowPool.iconWidth(typeIcon, size) + modernTrackerRowPool.iconWidth(status, size);
    local tagKey = entry.tagIcon;
    local scopeKey = entry.scopeIcon and modernTrackerRowPool.scopeIcon(entry.scopeIcon);
    if scopeKey == tagKey then tagKey = nil end
    local tagWidth = modernTrackerRowPool.iconWidth(tagKey);
    local scopeWidth = scopeKey and modernTrackerRowPool.iconWidth(scopeKey) or 0;
    local gap = tagWidth > 0 and scopeWidth > 0 and QUEST_TITLE_ICON_GAP or 0;
    local rightWidth = tagWidth + scopeWidth + gap;
    local rightInset = rightWidth > 0 and rightWidth + QUEST_TITLE_ICON_GAP or 0;
    local textInset = start + iconWidth + (iconWidth > 0 and QUEST_TITLE_ICON_GAP or 0);
    local wrapsTitle = (iconWidth > 0 or rightWidth > 0) and width - 6 - textInset - rightInset < 56;
    local lineHeight = modernTrackerRowPool.iconRowHeight(iconWidth > 0 and size or 0);
    local iconHeight = modernTrackerRowPool.iconRowHeight(math.max(iconWidth > 0 and size or 0, tagWidth, scopeWidth));
    local compact = not collapsed and (#entry.objectives > 0 or entry.note) and not wrapsTitle and iconHeight > lineHeight
        and width - 6 - trackerBulletWidth() - rightInset >= 56;
    local rowHeight = compact and lineHeight or iconHeight;
    local rightBottom = compact and y + iconHeight or 0;
    local textY = modernTrackerRowPool.iconTextOffset(rowHeight, module._modernQuestTitleTextSize);
    local tagY, scopeY = 0, 0;
    local scopeX = math.max(2, width - 4 - rightWidth);
    if wrapsTitle then
        textInset, textY = 0, rowHeight;
        tagY, scopeY = textY, textY;
        if width - 6 - rightInset < 56 then
            -- Keep the title readable even at 48px icons/minimum width.
            -- Use a dedicated marker line; stack only if the pair cannot fit.
            local line = modernTrackerRowPool.iconRowHeight(modernTrackerRowPool.fixedQuestTagSize);
            if rightWidth > width - 6 then
                scopeY, scopeX = tagY + line, math.max(2, width - 4 - scopeWidth);
            end
            textY, rightInset = scopeY + line, 0;
        end
    end
    local title = addTrackerText(panel, entry.title, y + textY, "GameFontNormal", 1, 0.82, 0,
        textInset, rightInset, module._modernQuestTitleTextSize, "title", ":worldTitle");
    local button = title.ctWorldDisclosure;
    if disclosureShown then
        if not button then
            button = CreateFrame("Button", nil, panel);
            button:SetSize(18, 18);
            button:RegisterForClicks("LeftButtonUp");
            button.label = button:CreateFontString(nil, "OVERLAY", "GameFontNormal");
            button.label:SetAllPoints();
            button.label:SetJustifyH("CENTER");
            button:SetScript("OnClick", modernTrackerRowPool.worldDisclosureClick);
            title.ctWorldDisclosure = button;
        end
        button.ctQuestID = entry.questID;
        modernTrackerRowPool.position(button, panel, 2, nil, y + (rowHeight - 18) / 2);
        modernTrackerRowPool.setText(button.label, collapsed and "+" or "-");
        if not button:IsShown() then button:Show(); end
    elseif button then
        button.ctQuestID = nil;
        button:Hide();
    end
    local x = 2 + start;
    x = x + modernTrackerRowPool.placeIcon(title, panel, "ctTypeIcon", typeIcon, x, y, nil, size);
    modernTrackerRowPool.placeIcon(title, panel, "ctStatusIcon", status, x, y, nil, size);
    if module.ctStartupYield and (tagKey or scopeKey) then module.ctStartupYield("Quest title right icons"); end
    local hoverQuestID = not combat and (entry.questID or entry.preyID) or nil;
    if tagKey or title.ctQuestTagIcon then
        modernTrackerRowPool.placeQuestTagIcon(title, panel, "ctQuestTagIcon", tagKey,
            math.max(2, width - 4 - tagWidth), y + tagY, hoverQuestID);
    end
    if scopeKey or title.ctQuestScopeIcon then
        modernTrackerRowPool.placeQuestTagIcon(title, panel, "ctQuestScopeIcon", scopeKey,
            scopeX, y + scopeY, hoverQuestID, true);
    end
    return title, collapsed, math.max(rowHeight, compact and 0 or tagY + tagWidth,
        compact and 0 or scopeY + scopeWidth, textY + title:GetStringHeight() + 1),
        rightBottom, rightInset;
end

function modernTrackerRowPool.renderSections(frame, models, y, upward, reuseRows, priority, combat, measuring)
	local sections = module.TrackerSections;
	if not sections or not models then return y end
	local parent = frame.content;
	for i = 1, #models do
		if module.ctStartupYield then module.ctStartupYield("Subsection layout"); end
		local model = models[upward and (#models + 1 - i) or i];
		local panel = sections.frames[model.key];
		if modernTrackerRowPool.isPrioritySection(model) == priority
			and (not combat or (sections.isCombatContent(model.key)
				and not (panel and panel.IsProtected and panel:IsProtected()))) then
			local collapsed = modernTrackerRowPool.sectionCollapsed(model.key);
			if combat and model.instanceQuests then collapsed = false end
			-- The combat dock is display-only: retain dividers without
			-- interactive controls that would change the frozen layout.
			y = modernTrackerRowPool.separator(frame, y, true, not combat and model.key or nil);
			if not panel then
				panel = CreateFrame("Frame", nil, parent);
				panel.ctTrackerSectionKey = "section:" .. model.key;
				panel.ctSectionParent = parent;
				panel.bars = {};
				sections.frames[model.key] = panel;
			elseif panel.ctSectionParent ~= parent then
				-- Only CT-owned, nonsecure section panels move. Their child
				-- rows and timer keep their permanent parents and pool slots.
				panel:ClearAllPoints();
				panel:SetParent(parent);
				panel.ctSectionParent = parent;
				panel.ctTrackerLeft, panel.ctTrackerRight, panel.ctTrackerY = nil, nil, nil;
				panel.ctRenderedModel = nil;
			end
			modernTrackerRowPool.position(panel, parent, 0, 0, y + 3);
			if reuseRows and panel:IsShown() and panel.ctRenderedModel == model and panel.ctRenderedCollapsed == collapsed then
				modernTrackerRowPool.retainSectionRows(panel);
				y = y + panel:GetHeight() + 3;
			else
                local hover = modernTrackerRowPool.nativeIconTooltipOwner;
                if hover and hover:GetParent() == panel then modernTrackerRowPool.hideNativeIconTooltip(hover); end
				local rowY = 0;
				local yellow = model.key ~= "scenario";
				if model.title ~= "" then
					local activityIcon = model.key == "scenario" and sections.activityIcon(model.title) or nil;
                    local size = modernTrackerRowPool.fixedActivityIconSize;
                    local iconWidth = modernTrackerRowPool.iconWidth(activityIcon, size);
                    local iconHeight = modernTrackerRowPool.iconRowHeight(iconWidth, module._modernSubsectionHeaderTextSize);
                    local textY = modernTrackerRowPool.iconTextOffset(iconHeight, module._modernSubsectionHeaderTextSize);
                    local heading = addTrackerText(panel, model.title, textY, "GameFontNormal", 0.95, 0.82, 0.35,
                        iconWidth + (iconWidth > 0 and QUEST_TITLE_ICON_GAP or 0), nil, module._modernSubsectionHeaderTextSize,
                        "subsection", model.key == "scenario" and ":activityHeader" or nil);
                    if model.key == "scenario" then
                        modernTrackerRowPool.placeIcon(heading, panel, "ctTypeIcon", activityIcon, 2, 0, module._modernSubsectionHeaderTextSize, size);
                    end
					rowY = math.max(iconHeight, textY + heading:GetStringHeight() + 4);
				end
				if model.key == "scenario" and (collapsed or not (model.entries[1] and model.entries[1].mythic)) then sections.hideMythicTimer(panel); end
				local usedBars = 0;
				if not collapsed and model.stale then
					local note = addTrackerText(panel, #model.entries > 0 and "Unable to refresh - last available data" or "Data temporarily unavailable", rowY, "GameFontDisableSmall", 0.5, 0.5, 0.5);
					rowY = rowY + note:GetStringHeight() + 3;
				end
				if not collapsed then
                    local category;
					for _, entry in ipairs(model.entries) do
                        if module.ctStartupYield then module.ctStartupYield("Subsection entry layout"); end
                        local nextCategory = entry.category or (entry.preyID and model.title ~= "Prey Hunt" and "Prey Hunt");
                        if nextCategory and nextCategory ~= category then
                            category = nextCategory;
                            rowY = rowY + addTrackerZoneHeading(panel, category, rowY, false, true, true);
                        end
						local title, entryCollapsed, titleHeight;
						local rightBottom, rightClear = 0, 0;
						if (model.key == "world" and entry.questID) or (entry.preyID and (entry.tagIcon or entry.scopeIcon)) then
							title, entryCollapsed, titleHeight, rightBottom, rightClear = modernTrackerRowPool.activityQuestTitle(panel, entry, rowY, parent:GetWidth(), combat);
						else
							title = addTrackerText(panel, entry.title, rowY, "GameFontNormal", 1, 0.82, 0, nil, nil, module._modernQuestTitleTextSize, "title", ":entryTitle");
							entryCollapsed = not entry.mythic and modernTrackerRowPool.entryIsCollapsed(entry);
						end
						modernTrackerRowPool.bindSectionMouse(title, panel, entry, combat);
						rowY = rowY + (titleHeight or math.max(18, title:GetStringHeight()+1)) + module._modernQuestTextPadding;
						if not entryCollapsed then
                            local entryYellow = yellow and entry.category ~= "Professions";
							if entry.mythic then
                                if module.ctStartupYield then module.ctStartupYield("Mythic timer"); end
								rowY = sections.renderMythicTimer(panel, entry.mythic, rowY);
								local affixes = addTrackerText(panel, "Affixes: " .. entry.mythic.affixes, rowY, "GameFontHighlightSmall", 1, 0.82, 0, nil, nil, module._modernObjectiveTextSize, "objective");
								rowY = rowY + affixes:GetStringHeight() + 4;
							end
							if entry.note then
                                if module.ctStartupYield then module.ctStartupYield("Subsection note"); end
								local note = addTrackerText(panel, entry.note, rowY, "GameFontDisableSmall", entryYellow and 1 or 0.5, entryYellow and 0.82 or 0.5, entryYellow and 0 or 0.5, nil, rowY < rightBottom and rightClear or nil, module._modernObjectiveTextSize, "objective");
								rowY = rowY + note:GetStringHeight() + module._modernQuestTextPadding;
							end
							for _, objective in ipairs(entry.objectives) do
								if module.ctStartupYield then module.ctStartupYield("Subsection objective layout"); end
								rowY = rowY + addTrackerObjective(panel, objective.text, rowY, objective.finished, 0, rowY < rightBottom and rightClear or 0, objective.progress, entryYellow);
								if objective.percent ~= nil then
                                    if module.ctStartupYield then module.ctStartupYield("Subsection progress bar"); end
									usedBars = usedBars + 1;
									local bar = panel.bars[usedBars];
									if not bar then bar = createTrackerProgressBar(panel, true); panel.bars[usedBars] = bar end
									modernTrackerRowPool.position(bar, panel, 2 + trackerBulletWidth(), -4 - (rowY < rightBottom and rightClear or 0), rowY + 1);
									setTrackerProgressBarPercent(bar, objective.percent, objective.barLabel, true);
									if not bar:IsShown() then bar:Show(); end
									rowY = rowY + 18 + module._modernQuestTextPadding;
								end
							end
						end -- individual world quest collapse
						rowY = math.max(rowY, rightBottom) + 4;
					end
				end
				for j = usedBars + 1, (panel.usedBars or 0) do modernTrackerRowPool.retireBar(panel.bars[j]); end
				panel.usedBars = usedBars;
				panel.ctRenderedModel, panel.ctRenderedCollapsed = model, collapsed;
				if rowY > 0 then
					if panel:GetHeight() ~= rowY then panel:SetHeight(rowY); end
					if not panel:IsShown() then panel:Show(); end
					y = y + rowY + 3;
				elseif panel:IsShown() then panel:Hide(); end
			end
			if not collapsed and model.instanceQuests then
				if measuring then
					if frame.ctInstanceQuestStartY ~= y or not frame.ctInstanceQuestHeight then
						frame.ctInstanceMeasureValid = false;
					end
					y = y + (frame.ctInstanceQuestHeight or 0);
				else
					local startY = y;
					for _, quest in ipairs(model.instanceQuests) do
						y = renderModernTrackerQuest(frame, quest, y, combat);
					end
					frame.ctInstanceQuestStartY, frame.ctInstanceQuestHeight = startY, y - startY;
				end
			end
		end
	end
	return y;
end

-- Keep the activity dock independent of both secure item layers and
-- Blizzard's tracker. Position it after the existing item and progress
-- docks using the same pre-combat UIParent anchor and growth direction.
function modernTrackerRowPool.sampleCombatInstanceBars(dock, elapsed)
	dock.ctInstanceBarElapsed = (dock.ctInstanceBarElapsed or 0) + elapsed;
	if dock.ctInstanceBarElapsed < 0.25 then return end
	local step = dock.ctInstanceBarElapsed;
	dock.ctInstanceBarElapsed = 0;
	local pool = modernTrackerRowPool;
	local timers = pool.slots["section:combatInstanceQuests:text:GameFontHighlightSmall:questTimer"];
	dock.ctInstanceTimerElapsed = (dock.ctInstanceTimerElapsed or 0) + step;
	if timers and dock.ctInstanceTimerElapsed >= 1 then
		dock.ctInstanceTimerElapsed = 0;
		local now = trackingTime();
		for i=1,timers.active do
			local label = timers[i];
			if label.ctTimerEnd and label:IsVisible() then
				pool.setText(label, pool.questTimerText(label.ctTimerEnd, now));
			end
		end
	end
	local liveBar;
	for i=1,(dock.ctInstanceBarCount or 0) do
		if dock.ctInstanceBars[i].ctQuestID then liveBar = true; break end
	end
	if not liveBar then
		pool.syncCombatInstanceClock(dock);
		return;
	end
	local read = pool.combatObjectiveScratch or {};
	local percent = pool.combatPercentScratch or {};
	pool.combatObjectiveScratch, pool.combatPercentScratch = read, percent;
	for i=1,(dock.ctInstanceBarCount or 0) do
		local bar = dock.ctInstanceBars[i];
		local id = bar.ctQuestID;
		if id then
			if read[id] == nil then
				local objectives = trackerAPIValue(C_QuestLog and C_QuestLog.GetQuestObjectives, id);
				read[id] = type(objectives) == "table" and objectives or false;
			end
			local objective = read[id] and read[id][bar.ctObjectiveIndex];
			local finished = isProgressBarObjective(objective) and isPublicValue(objective.finished) and objective.finished == true;
			local required, fulfilled;
			if isProgressBarObjective(objective) then required, fulfilled = objective.numRequired, objective.numFulfilled end
			setTrackerProgressBarPercent(bar, getTrackerProgressPercent(id, finished, required, fulfilled, percent));
		end
	end
	wipe(read); wipe(percent);
end

function modernTrackerRowPool.syncCombatInstanceClock(dock)
	local bars, timers, active;
	for i=1,(dock.ctInstanceBarCount or 0) do
		if dock.ctInstanceBars[i].ctQuestID then bars = true; break end
	end
	local bucket = modernTrackerRowPool.slots["section:combatInstanceQuests:text:GameFontHighlightSmall:questTimer"];
	if bucket then
		local now = trackingTime();
		for i=1,bucket.active do
			local label = bucket[i];
			if label.ctTimerEnd and label.ctTimerEnd > now and label:IsVisible() then timers = true; break end
		end
	end
	active = dock:IsShown() and (bars or timers);
	dock.ctInstanceNeedsClock = active;
	local interval = active and not (combatProgressDock and combatProgressDock:IsShown()) and (bars and 0.25 or 1) or nil;
	if dock.ctInstanceClockInterval ~= interval then
		module.stopTrackerClock(dock);
		dock.ctInstanceClockInterval = interval;
	end
	if interval then
		module.startTrackerClock(dock, interval, modernTrackerRowPool.sampleCombatInstanceBars, modernTrackerRowPool.sampleCombatInstanceBars);
	end
end

function modernTrackerRowPool.hideCombatActivities()
	local dock = modernTrackerRowPool.combatActivityDock;
	if not dock or not dock.ctModels then return end
	if dock:IsShown() then dock:Hide(); end
	module.stopTrackerClock(dock);
	dock.ctInstanceClockInterval, dock.ctInstanceNeedsClock = nil, nil;
	local sections = module.TrackerSections;
	if sections and modernTracker then
		for key, panel in pairs(sections.frames) do
			if panel.ctSectionParent == dock then
				sections.hideMythicTimer(panel);
				panel:Hide();
				panel:ClearAllPoints();
				panel:SetParent(modernTracker.content);
				panel.ctSectionParent = modernTracker.content;
				panel.ctTrackerLeft, panel.ctTrackerRight, panel.ctTrackerY = nil, nil, nil;
				panel.ctRenderedModel = nil;
				for i = 1, (panel.usedBars or 0) do modernTrackerRowPool.retireBar(panel.bars[i]); end
				panel.usedBars = 0;
			end
		end
	end
	dock.ctModels = nil;
	for i=1,(dock.ctInstanceBarCount or 0) do modernTrackerRowPool.retireBar(dock.ctInstanceBars[i]) end
	dock.ctInstanceBarCount = 0;
end

function modernTrackerRowPool.refreshCombatActivities(models, reuseRows)
	local layout = combatDockLayout;
	local sections = module.TrackerSections;
	if not sections or not layout or not models or #models == 0 then
		modernTrackerRowPool.hideCombatActivities();
		return;
	end
	local dock = modernTrackerRowPool.combatActivityDock;
	if not dock then
		dock = CreateFrame("Frame", "CT_Tracker_CombatActivityDock", UIParent);
		dock.content = dock;
		dock.ctTrackerSectionKey = "section:combatInstanceQuests";
		dock:EnableMouse(false);
		dock:SetFrameStrata("MEDIUM");
		dock:SetScript("OnHide", module.stopTrackerClock);
		modernTrackerRowPool.combatActivityDock = dock;
	end
	local offset = questItemCombatDockExtent > 0 and questItemCombatDockExtent + 8 * layout.scale or 0;
	if combatProgressDock and combatProgressDock:IsShown() then
		offset = offset + combatProgressDock:GetHeight() + 8 * layout.scale;
	end
	local edge = layout.edge + (layout.upward and offset or -offset);
	local point = layout.upward and "BOTTOMRIGHT" or "TOPRIGHT";
	if dock.ctRight ~= layout.right or dock.ctEdge ~= edge or dock.ctPoint ~= point then
		dock:ClearAllPoints();
		dock:SetPoint(point, UIParent, "BOTTOMLEFT", layout.right, edge);
		dock.ctRight, dock.ctEdge, dock.ctPoint = layout.right, edge, point;
	end
	local widthChanged = dock:GetWidth() ~= layout.width;
	if widthChanged then dock:SetWidth(layout.width); end
	if reuseRows and not widthChanged and dock.ctModels == models and dock.ctUpward == layout.upward
		and dock.ctDividerSize == module._modernDividerSize and dock:IsShown() then
		modernTrackerRowPool.syncCombatInstanceClock(dock);
		return;
	end
	-- Advance only the activity pools. Other section rows and ordinary
	-- quest rows are hidden with the tracker and remain untouched.
	modernTrackerRowPool.beginLayout(true);
	for key, panel in pairs(sections.frames) do
		if not sections.isCombatContent(key) then modernTrackerRowPool.retainSectionRows(panel); end
	end
	modernTrackerRowPool.retireSections(models, true);
	if dock.ctTrackerSeparators then dock.ctTrackerSeparators.used = 0; end
	dock.ctLayoutTrackedQuestID = getModernSuperTrackedQuestID();
	local previousBars = dock.ctInstanceBarCount or 0;
	dock.ctInstanceBarCount = 0;
	local height = modernTrackerRowPool.renderSections(dock, models, 3, layout.upward,
		reuseRows and not widthChanged, true, true);
	for i=dock.ctInstanceBarCount+1,previousBars do modernTrackerRowPool.retireBar(dock.ctInstanceBars[i]) end
	modernTrackerRowPool.finishSeparators(dock);
	modernTrackerRowPool.finishLayout();
	if dock:GetHeight() ~= height then dock:SetHeight(height); end
	dock.ctModels, dock.ctUpward, dock.ctDividerSize = models, layout.upward, module._modernDividerSize;
	if height > 3 then
		if not dock:IsShown() then dock:Show(); end
	elseif dock:IsShown() then dock:Hide(); end
	modernTrackerRowPool.syncCombatInstanceClock(dock);
end

function modernTrackerRowPool.refreshCombatDocks(activitiesOnly, reuseRows, taskDirty)
	if not hideTrackerInCombat or not isModernCombatActive() or editLayout.isEditing()
		or not trackerWasShownBeforeCombat or modernTrackerCollapsed then
		hideCombatProgressDock();
		modernTrackerRowPool.hideCombatActivities();
		modernTrackerRowPool.combatWorldIDs = nil;
		modernTrackerRowPool.combatInstanceQuests, modernTrackerRowPool.combatInstanceContext, modernTrackerRowPool.combatInstanceMerge = nil, nil, nil;
		return;
	end
	-- Read only the visible activity feeds, before collecting ordinary
	-- progress bars, so watched world quests cannot appear twice.
	local sections = module.TrackerSections;
	local models = sections and sections.collect(true);
	local worldIDs = sections and sections.worldIDs;
	local pool = modernTrackerRowPool;
	-- Task membership can change which watched quests belong to the
	-- ordinary progress dock. A failed task scan also needs its old fallback.
	local context = sections and sections.placementContext();
	local preyID = sections and sections.preyQuestID;
	if not activitiesOnly or worldIDs ~= pool.combatWorldIDs or pool.combatInstanceContext ~= context or pool.combatPreyID ~= preyID
		or (taskDirty and not (sections and sections.taskListReadable)) then
		refreshCombatProgressDock();
	elseif taskDirty and combatProgressDock and combatProgressDock:IsShown() then
		-- Already displayed ordinary bars can still update immediately;
		-- no need to reread the entire watched quest log for task progress.
		updateCombatProgressValues();
	end
	pool.combatWorldIDs, pool.combatPreyID = worldIDs, preyID;
	models = pool.attachInstanceQuests(models, pool.combatInstanceQuests, context, "combatInstanceMerge");
	pool.refreshCombatActivities(models, reuseRows);
end

function modernTrackerRowPool.questSection(entry)
	if entry.pinned then return nil end
	return entry.campaign and "campaign" or "quests";
end

function modernTrackerRowPool.renderQuestRange(frame, models, first, last, y, previewHeight)
	local collapsed = 0;
	local i = first;
	while i <= last do
		local key = modernTrackerRowPool.questSection(models[i]);
		local ending = i;
		while ending < last and modernTrackerRowPool.questSection(models[ending+1]) == key do
			ending = ending + 1;
		end
		y = modernTrackerRowPool.separator(frame, y, true, key);
		-- Ordinary quests always have one subsection heading, independent
		-- of zone order, growth direction and the collapse state.
		if key == "quests" then
			y = y + addTrackerZoneHeading(frame.content, "Quests", y, false, false, true);
		end
		if modernTrackerRowPool.sectionCollapsed(key) then
			for n = i, ending do
				if models[n].collapsed then collapsed = collapsed + 1; end
			end
			if key == "campaign" then
				y = y + addTrackerZoneHeading(frame.content, "Campaign", y, false, false, true);
			end
		else
			for n = i, ending do
				local entry = models[n];
				-- The unsorted boundary is already represented by Quests.
				-- Sorted zone names are subordinate to the section heading.
				if entry.heading and (key ~= "quests" or (sortModernQuestsByZone and entry.heading ~= "Quests")) then
					if n ~= i then y = modernTrackerRowPool.separator(frame, y, false); end
					y = y + addTrackerZoneHeading(frame.content, entry.heading, y, entry.current, entry.pinned, entry.pinned or entry.campaign);
				end
				if entry.collapsed then collapsed = collapsed + 1; end
				y = renderModernTrackerQuest(frame, entry, y);
                if previewHeight and (not frame.ctStartupPreview or frame.ctStartupRepaint) and module.ctStartupYield
                    and not questItemInCombat() and not editLayout.isEditing() then
                    -- No incomplete row enters the clipped viewport. The
                    -- first completed quest and preceding panels are safe
                    -- to read. Restore the full viewport at normal commit.
                    module.ctStartupYield("First quest preview", true);
                    if module.ctStartupYield and not questItemInCombat() and not editLayout.isEditing()
                        and not modernTrackerEvents.ctTrackerForceLayout
                        and not (frame.ctEarlyPreviewModels and (modernTrackerEvents.ctTrackerDirty or modernTrackerEvents.ctSelectionDirty)) then
                        local fullHeight, viewport = frame:GetHeight(), frame.scroll:GetHeight();
                        if validObjectiveCount(viewport) and viewport > 0
                            and validObjectiveCount(fullHeight) and fullHeight >= viewport then
                            local target = math.min(previewHeight, math.floor(y + fullHeight - viewport));
                            if target >= 40 then
                                frame.ctStartupPreview = true;
                                frame.ctStartupPreviewY = y;
                                frame.ctStartupRepaint = nil;
                                frame.title:SetText("Objectives...");
                                frame.content:SetHeight(y);
                                frame.scrollContent:SetHeight(y);
                                frame:SetHeight(target);
                                if frame.scroll.UpdateScrollChildRect then frame.scroll:UpdateScrollChildRect(); end
                                frame.scroll:SetVerticalScroll(0);
                                frame.content:Show();
                                frame:Show();
                                if modernTrackerEvents.ctStartupStartMS and not module.startupVisibleMS then
                                    module.startupVisibleMS = math.max(0, debugprofilestop() - modernTrackerEvents.ctStartupStartMS);
                                    module.startupVisibleTick = modernTrackerEvents.ctStartupTicks;
                                    module.startupPreviewKind = frame.ctStartupPinAttempted and frame.ctEarlyPreviewModels and "Pinned quest" or "First quest";
                                end
                                if module.ctStartupSoundStep and modernTrackerEvents.ctStartupTicks == 1 then
                                    module.ctStartupYield("First quest published", true);
                                end
                            end
                        end
                    end
                    previewHeight = nil;
                end
			end
		end
		i = ending + 1;
	end
	return y, collapsed;
end

-- Paint a verified first row with the normal pool, not a second tracker.
-- Keep the viewport clipped and all controls read-only until full commit.
-- The full model pass still validates the pin, including its live objectives.
function modernTrackerRowPool.previewPinned(entry)
    local frame = modernTracker;
    if not module.ctStartupYield or modernTrackerInitialized or not frame or frame.ctStartupPreview
        or frame.ctStartupPinAttempted or growModernTrackerUpward or modernTrackerCollapsed
        or entry.instanceQuest or entry.retry or questItemInCombat() or editLayout.isEditing() then return end
    if modernTrackerEvents.ctTrackerForceLayout or modernTrackerEvents.ctSelectionDirty
        or modernTrackerEvents.ctTrackerDirty then
        module.startupPinPreviewReason = "Startup data or layout changed";
        return;
    end
    frame.ctStartupPinAttempted = true;
    entry.pinned, entry.zoneHeading = true, "Tracked Quest";
    module.ctStartupYield("Pinned quest model");
    if not module.ctStartupYield then return end
    local model, reliable = modernTrackerRowPool.prepare(entry,
        displayLevels and getModernPlayerLevel() or nil, {}, modernTrackerRowPool.timedQuestIDs());
    if not reliable or modernTrackerEvents.ctSelectionDirty or modernTrackerEvents.ctTrackerForceLayout
        or questItemInCombat() or editLayout.isEditing() then
        module.startupPinPreviewReason = not reliable and "Pin model unreadable" or "Preview interrupted";
        return;
    end
    local width = frame:GetWidth() - 42;
    frame.content:SetWidth(width);
    frame.scrollContent:SetWidth(width);
    if not showModernTrackerToggle then frame.trackerToggle:Hide(); end
    if not showModernCollapseQuests then frame.collapseAllCheck:Hide(); frame.collapseAllLabel:Hide(); end
    frame.ctLayoutTrackedQuestID, frame.ctBadgeSelectedID = model.id, model.id;
    modernTrackerRowPool.beginLayout(false);
    local models = {model};
    frame.ctEarlyPreviewModels = models;
    modernTrackerRowPool.renderQuestRange(frame, models, 1, 1, 2, editLayout.previewHeight(editLayout.height(frame)));
    modernTrackerRowPool.finishLayout();
    if frame.ctStartupPreview then
        module.startupPinPreviewReason = "Rendered";
        refreshModernTrackedQuestArrow(model.id);
    else
        if not module.ctStartupYield or questItemInCombat() or editLayout.isEditing() then
            module.startupPinPreviewReason = "Preview interrupted";
        elseif modernTrackerEvents.ctTrackerDirty or modernTrackerEvents.ctTrackerForceLayout or modernTrackerEvents.ctSelectionDirty then
            module.startupPinPreviewReason = "Startup data or layout changed";
        else module.startupPinPreviewReason = "Preview viewport unavailable"; end
        frame.ctEarlyPreviewModels = nil;
    end
end

function editLayout.pause(frame)
	if not nativeSuppression.canChange() then return end
    modernTrackerRowPool.hideNativeIconTooltip();
	if not editLayout.paused then
		editLayout.paused = true;
		editLayout.wasShown = frame and frame:IsShown();
		hideQuestItemButtons();
		hideCombatProgressDock();
		modernTrackerRowPool.hideCombatActivities();
	end
	if not frame then return end
	if not frame.ctEditorPreview then
		frame.ctEditorPreview = true;
		modernSelection.stopWatchdog(frame);
		frame.ctWatchdogMode = nil;
		-- Native StartMoving changes the engine rectangle without calling
		-- Lua SetPoint on every mouse movement. Sample only while editing.
		frame:SetScript("OnUpdate", editLayout.editorTick);
	end
	-- If opacity control is unavailable, retain the original native-only
	-- editor rather than drawing two competing trackers.
	if editLayout.hideNativeContent(getModernObjectiveTracker()) then
		if not frame:IsShown() then frame:Show(); end
	else
		if frame:IsShown() then frame:Hide(); end
	end
end

function editLayout.resume(frame)
	if not editLayout.paused or not editLayout.canApply() then return end
	editLayout.paused = nil;
	editLayout.editorGeometry, editLayout.editorDirty, editLayout.editorSample, editLayout.editorHeight = nil, nil, nil, nil;
	editLayout.editorSpec, editLayout.editorSpecNative = nil, nil;
	frame.ctEditorPreview = nil;
	frame.ctWatchdogMode = nil;
	modernSelection.updateWatchdog(frame);
	if editLayout.wasShown then frame:Show();
	elseif modernTrackerInitialized then frame:Hide(); end
	editLayout.wasShown = nil;
end

function editLayout.enter()
	if modernTrackerEvents.ctStartupThread or modernTrackerEvents.ctStartupPending == "reconcile" then modernTrackerRowPool.startupStep(true); end
	if editLayout.active and editLayout.paused then return end
	editLayout.cancelDrag();
	editLayout.cancelHeightGesture();
	editLayout.active = true;
	editLayout.dirty = true;
	if not trackerReady or isModernCombatActive() then return end
	nativeSuppression.restore();
	if nativeSuppression.starting and not modernTracker then editLayout.restoreNativeVisual(); end
	editLayout.pause(modernTracker);
	-- Blizzard's selectable Objectives outline remains the editor. The
	-- underlying content is transparent while CT displays the preview.
	-- Match the CT clamp temporarily, then restore the original.
	editLayout.applyNativeClamp();
	local native = getModernObjectiveTracker();
	if native and native.Show and not (InCombatLockdown and InCombatLockdown()) then
		pcall(native.Show, native);
	end
	editLayout.request();
end

function editLayout.exit()
	editLayout.active = nil;
	editLayout.editorDirty = nil;
	editLayout.restoreNativeClamp();
	nativeSuppression.request();
	editLayout.dirty = true;
	-- A saved/cancelled layout can reset the actual frame position without
	-- changing the cached values. Reconcile the active endpoint on exit.
	if modernTracker then modernTracker.ctEditModeAnchor = nil; end
	-- Callback ordering differs by client. The next UI frame runs after
	-- Blizzard finishes saving, cancelling or switching its layout.
	if trackerReady then modernTrackerEvents:Show(); end
end

function editLayout.install()
	if editLayout.installed then return end
	editLayout.installed = true;
	if EventRegistry and EventRegistry.RegisterCallback then
		EventRegistry:RegisterCallback("EditMode.Enter", editLayout.enter, editLayout);
		EventRegistry:RegisterCallback("EditMode.Exit", editLayout.exit, editLayout);
		EventRegistry:RegisterCallback("EditMode.SavedLayouts", editLayout.request, editLayout);
	end
	if EditModeManagerFrame.HookScript then
		EditModeManagerFrame:HookScript("OnShow", editLayout.enter);
		EditModeManagerFrame:HookScript("OnHide", editLayout.exit);
	end
end

-- Height edits reuse the existing measured quest rows. Resize only the
-- viewport and scroll padding, preserving distance from the growth edge.
function editLayout.resizeViewport(frame, height, hasNativeHeight, contentHeight, allCollapsed, resetScroll, oldScroll, fromAnchor, editor)
	if modernTrackerCollapsed then
		if editor and frame:GetHeight() ~= height then frame:SetHeight(height); end
		return;
	end
	if oldScroll == nil then
		oldScroll = frame.scroll:GetVerticalScroll() or 0;
		fromAnchor = frame.ctTrackerGrowsUp and math.max(0, (frame.ctTrackerScrollRange or 0) - oldScroll) or oldScroll;
	end
	local collapseActive = (showModernCollapseQuests and allCollapsed) or frame.ctTrackerHasCollapsedSections;
	local resizeMode = module._modernCollapseResizeMode;
	local targetHeight = height;
	if not editor then
		local fit = collapseActive and resizeMode == "Grow / Shrink";
		if not fit and not hasNativeHeight and not editLayout.extendedHeight and growModernTrackerUpward then
			if collapseActive and resizeMode == "Keep Height" then
				targetHeight = math.min(height, frame.ctTrackerLastExpandedHeight or height);
			else
				fit = true;
			end
		end
		if fit then
			local headerPadding = math.max(14, frame.title:GetStringHeight() or 16) + 28;
			targetHeight = math.min(height, math.max(40, math.ceil(contentHeight + headerPadding)));
		end
		if not collapseActive then frame.ctTrackerLastExpandedHeight = targetHeight; end
	end
	if frame:GetHeight() ~= targetHeight then frame:SetHeight(targetHeight); end
	local viewportHeight = frame.scroll:GetHeight();
	if not viewportHeight or viewportHeight <= 0 then
		local headerPadding = math.max(14, frame.title:GetStringHeight() or 16) + 28;
		viewportHeight = math.max(1, frame:GetHeight() - headerPadding);
	end
	local upward = (editor and frame.ctTrackerGrowsUp) or (not editor and growModernTrackerUpward);
	local scrollContentHeight = upward and math.max(contentHeight, viewportHeight) or contentHeight;
	frame.ctTrackerContentTopPadding = upward and (scrollContentHeight - contentHeight) or 0;
	if frame.scrollContent:GetHeight() ~= scrollContentHeight then frame.scrollContent:SetHeight(scrollContentHeight); end
	if frame.scroll.UpdateScrollChildRect then frame.scroll:UpdateScrollChildRect(); end
	local scrollRange = math.max(0, scrollContentHeight - viewportHeight);
	frame.ctTrackerScrollRange = scrollRange;
	if frame.scroll.SetVerticalScroll then
		if upward then
			frame.scroll:SetVerticalScroll(math.max(0, scrollRange - (resetScroll and 0 or fromAnchor)));
		elseif resetScroll then
			frame.scroll:SetVerticalScroll(0);
		elseif oldScroll > scrollRange then
			frame.scroll:SetVerticalScroll(scrollRange);
		end
	end
end

-- During editing, the visible selection rectangle is authoritative.
-- Native GetSettingValue describes the saved/slider height, not necessarily
-- the live size while the mouse is moving or the system is resizing.
function editLayout.editorBounds(region)
	if not region then return end
	if type(region.GetRect) == "function" then
		local ok, left, bottom, width, height = pcall(region.GetRect, region);
		if ok and isPublicValue(left) and isPublicValue(bottom) and isPublicValue(width) and isPublicValue(height)
			and type(left) == "number" and type(bottom) == "number" and type(width) == "number" and type(height) == "number"
			and math.abs(left) < math.huge and math.abs(bottom) < math.huge
			and width > 0 and width < math.huge and height > 0 and height < math.huge then
			return left, bottom, left + width, bottom + height, height;
		end
	end
	local left, bottom = editLayout.readNumber(region, "GetLeft"), editLayout.readNumber(region, "GetBottom");
	local right, top = editLayout.readNumber(region, "GetRight"), editLayout.readNumber(region, "GetTop");
	if left and bottom and right and top and right > left and top > bottom then return left, bottom, right, top, top-bottom end
end

-- Read anchor alignment only after a geometry change. The coordinates
-- always come from the live rectangle, even with a single saved anchor.
function editLayout.editorAlignment(native, previous)
	local first, upper, lower;
	local count = editLayout.readNumber(native, "GetNumPoints") or 1;
	for i = 1, math.min(8, math.max(0, math.floor(count))) do
		local point = trackerAPIValue(native.GetPoint, native, i);
		if type(point) == "string" then
			local _, _, horizontal, vertical = editLayout.pointCoordinates(point);
			first = first or horizontal;
			if vertical == "TOP" then upper = upper or horizontal;
			elseif vertical == "BOTTOM" then lower = lower or horizontal; end
		end
	end
	return upper or first or (previous and previous.top.horizontal) or "RIGHT",
		lower or first or (previous and previous.bottom.horizontal) or "RIGHT";
end

function editLayout.editorEdgeX(horizontal, left, right)
	return horizontal == "LEFT" and left or (horizontal == "RIGHT" and right or (left + right)/2);
end

function editLayout.editorUnavailable(frame, dirty)
	-- Hold the last drawn rectangle, but do not label that old measurement
	-- as the current height. Retry the next readable sample.
	local hadHeight = editLayout.editorHeight ~= nil;
	editLayout.editorHeight = nil;
	if editLayout.editorSample then editLayout.editorSample.region = nil; end
	if dirty or hadHeight then editLayout.syncHeightControl(frame); end
end

-- Engine-driven movement may not call SetPoint or OnSizeChanged. This
-- lightweight sampler runs only on the visible CT editor, never in gameplay.
-- Unchanged samples do not allocate, resize, query quests or save layouts.
function editLayout.refreshEditor()
	local dirty = editLayout.editorDirty;
	editLayout.editorDirty = nil;
	if not editLayout.isEditing() or not nativeSuppression.canChange() then return end
	local frame, native = modernTracker, getModernObjectiveTracker();
	if not frame or not native then return end
	if dirty then editLayout.pause(frame); end
	local region = native.Selection;
	local left, bottom, right, top, rawHeight;
	if region and trackerAPIValue(region.IsShown, region) == true then
		left, bottom, right, top, rawHeight = editLayout.editorBounds(region);
	end
	if not left then
		region = native;
		left, bottom, right, top, rawHeight = editLayout.editorBounds(region);
	end
	local scale = left and editLayout.readNumber(region, "GetEffectiveScale");
	if not scale or scale <= 0 then editLayout.editorUnavailable(frame, dirty); return end
	local sample = editLayout.editorSample;
	if not dirty and sample and sample.region == region and sample.left == left and sample.right == right
		and sample.top == top and sample.bottom == bottom and sample.scale == scale and sample.height == rawHeight then return end
	local rootScale = editLayout.readNumber(UIParent, "GetEffectiveScale");
	if not rootScale or rootScale <= 0 then editLayout.editorUnavailable(frame, dirty); return end
	local rootLeft = editLayout.readNumber(UIParent, "GetLeft") or 0;
	local rootBottom = editLayout.readNumber(UIParent, "GetBottom") or 0;
	local frameScale = editLayout.readNumber(frame, "GetEffectiveScale");
	if not frameScale or frameScale <= 0 then editLayout.editorUnavailable(frame, dirty); return end
	if not sample then sample = {}; editLayout.editorSample = sample; end
	sample.region, sample.left, sample.right, sample.top, sample.bottom, sample.scale, sample.height = region, left, right, top, bottom, scale, rawHeight;
	local factor = scale/rootScale;
	left, right = left*factor-rootLeft, right*factor-rootLeft;
	bottom, top = bottom*factor-rootBottom, top*factor-rootBottom;
	local geometry = editLayout.editorGeometry;
	local upper, lower = editLayout.editorAlignment(native, geometry or editLayout.geometry);
	if not geometry then geometry = {top={}, bottom={}}; editLayout.editorGeometry = geometry; end
	geometry.top.x, geometry.top.y, geometry.top.horizontal = editLayout.editorEdgeX(upper,left,right), top, upper;
	geometry.bottom.x, geometry.bottom.y, geometry.bottom.horizontal = editLayout.editorEdgeX(lower,left,right), bottom, lower;
	geometry.height = rawHeight*factor;
	local hadHeight = editLayout.editorHeight;
	local height = rawHeight*scale/frameScale;
	editLayout.editorHeight = height;
	if dirty or hadHeight ~= height then
		editLayout.syncHeightControl(frame, geometry, height, true, frameScale, region == native and scale or nil);
	end
	if not frame:IsShown() then return end
	editLayout.anchor(frame, frame.ctTrackerGrowsUp, geometry, frameScale, rootScale);
	-- In Edit Mode preview the full native height, not the saved CT-only
	-- extension or a collapsed size. Those preferences return on exit.
	if frame:GetHeight() ~= height then
		editLayout.resizeViewport(frame, height, true, frame.content:GetHeight(), frame.ctTrackerAllCollapsed, nil, nil, nil, true);
	end
end

function editLayout.editorTick()
	editLayout.refreshEditor();
end

function editLayout.previewHeight(height)
	local slider = editLayout.heightControl;
	return (slider and slider.ctHeightPending and editLayout.canApply()) and slider.ctHeightPending or height;
end

function editLayout.refreshHeightPreview()
	editLayout.heightPreviewDirty = nil;
	if editLayout.isEditing() then editLayout.request(); return end
	local frame = modernTracker;
	if not frame then return end
	local height, native = editLayout.height(frame);
	frame.ctEditModeHeight, frame.ctEditModeHasHeight = height, native;
	-- Imported/local height changes also refresh an open control; during a
	-- drag syncHeightControl exits immediately without touching the thumb.
	editLayout.syncHeightControl(frame, editLayout.geometry, height, native);
	if modernTrackerCollapsed or frame.ctTrackerAllCollapsed == nil then return end
	editLayout.resizeViewport(frame, editLayout.previewHeight(height), native, frame.content:GetHeight(), frame.ctTrackerAllCollapsed);
	syncQuestItemButtons();
end

updateModernTracker = function(onlyIfChanged, sectionsOnly)
	if not trackerReady then return end
	if (modernTrackerEvents.ctStartupPending or modernTrackerEvents.ctStartupThread)
		and not modernTrackerEvents.ctStartupRunning then
		modernTrackerEvents.ctTrackerDirty = true;
		modernTrackerEvents.ctImmediateData = true;
		if not onlyIfChanged then modernTrackerEvents.ctTrackerForceLayout = true; end
		modernTrackerEvents:Show();
		return;
	end
	if modernTrackerEvents.ctDataWake then
		modernTrackerEvents.ctDataWake:Cancel();
		modernTrackerEvents.ctDataWake = nil;
	end
	-- An ordinary event or forced layout always wins over a content-only
	-- request. Keep the two dirty flags independent until consumed.
	sectionsOnly = sectionsOnly and onlyIfChanged and not modernTrackerEvents.ctTrackerDirty
		and not modernTrackerEvents.ctTrackerForceLayout and not modernTrackerEvents.ctSelectionDirty
		and not module.ctQuestSoundPending;
	local taskDirty = modernTrackerEvents.ctTaskDirty;
	modernTrackerEvents.ctTaskDirty = nil;
	modernTrackerEvents.ctSelectionDirty, modernTrackerEvents.ctImmediateData = nil, nil;
	if editLayout.drag then
		-- Defer quest/layout churn until the one explicit drag finishes.
		editLayout.drag.refresh = true;
		modernTrackerEvents.ctTrackerDirty = false;
		modernTrackerEvents.ctSectionDirty = false;
		modernTrackerEvents.ctTrackerForceLayout = false;
		return;
	end
	-- Any immediate refresh already consumes queued quest/bag changes.
	-- Clear before reading live state so a new event during the layout
	-- can mark the tracker dirty again for the following frame.
	modernTrackerEvents.ctTrackerDirty = false;
	modernTrackerEvents.ctSectionDirty = false;
    modernTrackerEvents.ctStartupPreRead = module.ctStartupYield and not modernTrackerInitialized and not onlyIfChanged or nil;
	module.ctQuestReadBatch = onlyIfChanged and module.ctQuestSoundPending and not questItemInCombat()
		and {info={}, objectives={}, completion={}} or nil;
	if modernTrackerEvents.ctTrackerForceLayout then onlyIfChanged = false; end
	modernTrackerEvents.ctTrackerForceLayout = false;
	local playerMap, realZoneName;
	if not sectionsOnly then playerMap, realZoneName = observeModernTrackingZone(); end
	-- A collapsed tracker must always have a way back to its full window.
	-- Likewise, if both kinds of quest controls are hidden, display all
	-- objectives rather than leaving some permanently collapsed.
	if not showModernTrackerToggle then modernTrackerCollapsed = false; end
	if not showModernCollapseQuests and not showModernQuestDisclosure then
		wipe(modernQuestCollapsed);
	end
	local frame = createModernTracker();
	if not frame then return end
	if module.ctStartupYield then module.ctStartupYield("Native Edit Mode geometry"); end
	if editLayout.isEditing() then
		nativeSuppression.suppress();
		if not frame.ctEditorPreview then
			editLayout.pause(frame);
			editLayout.request();
		end
		return;
	end
	-- Read the native frame before hiding it, especially immediately after
	-- it was visible in Edit Mode. Hidden frames may not yet have a rect.
	local editHeightChanged = editLayout.refresh(frame);
	if module.ctStartupYield then module.ctStartupYield("Native tracker suppression"); end
	nativeSuppression.suppress();
	-- Sample native geometry first, then suppress its layout work even
	-- while the hidden cold tracker is still being built.
	if modernTrackerEvents.ctStartupThread then nativeSuppression.apply(); end
	if module.ctStartupYield then module.ctStartupYield("Section feeds"); end
    modernTrackerEvents.ctStartupPreRead = nil;
	if editHeightChanged then onlyIfChanged = false; end
	if hideTrackerInCombat and isModernCombatActive() then
		-- Scenario/world events refresh the activity dock without scanning
		-- ordinary quests. Recipe and achievement feeds stay deferred.
		local activitiesOnly = sectionsOnly and combatVisibilityCaptured;
		if not combatVisibilityCaptured then
			trackerWasShownBeforeCombat = frame:IsShown();
			combatVisibilityCaptured = true;
		end
		if not activitiesOnly and not modernTrackerRowPool.combatInstanceContext then
			local snapshot = frame.ctTrackerRenderSnapshot;
			if snapshot then
				modernTrackerRowPool.combatInstanceContext = snapshot.instanceContext;
				modernTrackerRowPool.combatInstanceQuests = snapshot.instanceQuests;
			end
		end
		frame.ctTrackerRenderSnapshot = nil;
		if frame:IsShown() then frame:Hide(); end
        if modernTrackerRowPool.questTimerClock then module.stopTrackerClock(modernTrackerRowPool.questTimerClock) end
		modernTrackerRowPool.refreshCombatDocks(activitiesOnly, onlyIfChanged, taskDirty);
		return;
	end
	editLayout.resume(frame);
	hideCombatProgressDock();
	modernTrackerRowPool.hideCombatActivities();
	local sections = module.TrackerSections;
    local deferredFeeds = sections and module.ctStartupYield and not modernTrackerInitialized
        and not onlyIfChanged and not modernTrackerCollapsed and not growModernTrackerUpward
        and pinModernTrackedQuest and not next(modernTrackerRowPool.entryCollapsed);
	local sectionModels = sections and sections.collect(false, deferredFeeds and "placement" or nil) or nil;
	if module.ctStartupYield then module.ctStartupYield("Quest watch snapshot"); end
	modernTrackerRowPool.combatWorldIDs, modernTrackerRowPool.combatPreyID = nil, nil;
	if sections then sections.combatModels = nil end
	modernTrackerRowPool.combatInstanceQuests, modernTrackerRowPool.combatInstanceContext, modernTrackerRowPool.combatInstanceMerge = nil, nil, nil;
	-- On unsupported/restricted clients retain the full quest-log path.
	if taskDirty and not (sections and sections.taskListReadable) then sectionsOnly = false end
	local previous = frame.ctTrackerRenderSnapshot;
	if next(modernTrackerRowPool.entryCollapsed) and sectionModels ~= frame.ctLastSectionModels then
		local active = {};
		for _, model in ipairs(sectionModels or modernTrackerRowPool.empty) do
			for _, entry in ipairs(model.entries) do active[modernTrackerRowPool.entryKey(entry)] = true end
		end
		for key in pairs(modernTrackerRowPool.entryCollapsed) do
			if not active[key] then modernTrackerRowPool.entryCollapsed[key] = nil end
		end
	end
	local worldIDs = sections and sections.worldIDs;
    if not showModernQuestDisclosure then
        wipe(modernTrackerRowPool.worldCollapsed);
        modernTrackerRowPool.prunedWorldIDs = nil;
    elseif sections and sections.cache.world and not sections.cache.world.stale
        and modernTrackerRowPool.prunedWorldIDs ~= worldIDs then
        modernTrackerRowPool.prunedWorldIDs = worldIDs;
        for id in pairs(modernTrackerRowPool.worldCollapsed) do
            if not worldIDs[id] then modernTrackerRowPool.worldCollapsed[id] = nil; end
        end
    end
	local models, currentZoneKey, pinnedQuestID, allCollapsed, reliable, instanceQuests;
	local instanceContext = sections and sections.placementContext();
	local preyID = sections and sections.preyQuestID;
	local reuseQuests = sectionsOnly and onlyIfChanged and previous
		and previous.collapsed == modernTrackerCollapsed and previous.upward == growModernTrackerUpward
		and previous.worldIDs == worldIDs and previous.instanceContext == instanceContext and previous.preyID == preyID and not modernZonePin and not modernSelection.hint and not modernSelection.startupRetry() and not modernSelection.pendingAutoTrackQuestID;
	if reuseQuests then
		models, currentZoneKey, pinnedQuestID, allCollapsed, instanceQuests = previous.quests, previous.zone, previous.pin, previous.allCollapsed, previous.instanceQuests;
		reliable = true;
	else
		if sectionsOnly then playerMap, realZoneName = observeModernTrackingZone(); end
		local numEntries = trackerAPIValue(C_QuestLog and C_QuestLog.GetNumQuestLogEntries);
		if module.ctQuestReadBatch and validLogCount(numEntries) then module.ctQuestReadBatch.numEntries = numEntries end
		local watchedQuestIDs, watchListReadable;
		if validLogCount(numEntries) then watchedQuestIDs, watchListReadable = getTrackerWatchedQuestIDs(); end
		if module.ctStartupYield then module.ctStartupYield("Quest log classification"); end
		if watchListReadable then
			local orderedQuests, moved;
			orderedQuests, currentZoneKey, pinnedQuestID, reliable, moved = collectTrackerQuests(numEntries, watchedQuestIDs, modernTrackerCollapsed, playerMap, realZoneName);
            if deferredFeeds then
                if module.ctStartupYield and reliable and orderedQuests[1] and orderedQuests[1].pinned then
                    modernTrackerRowPool.previewPinned(orderedQuests[1]);
                end
                sectionModels = sections.collect(false, "remaining");
            end
			if module.ctStartupYield then module.ctStartupYield("Quest model preparation"); end
			frame.ctTrackerHasWatched = #orderedQuests > 0 or (moved and #moved > 0) or (watchedQuestIDs and next(watchedQuestIDs) ~= nil) or false;
			if modernTrackerCollapsed then
				models = modernTrackerRowPool.empty;
				allCollapsed = #orderedQuests > 0;
				for _, entry in ipairs(orderedQuests) do
					if not modernQuestCollapsed[entry.info.questID] then allCollapsed = false; break end
				end
			else
				if growModernTrackerUpward then orderedQuests = reverseModernTrackerOrder(orderedQuests); end
				local playerLevel = displayLevels and getModernPlayerLevel() or nil;
				local percentCache = {};
                local timers = (#orderedQuests > 0 or (moved and #moved > 0)) and modernTrackerRowPool.timedQuestIDs();
				local readable;
                -- If the indexed path could not establish the pin (e.g.
                -- a fallback scan), publish it now before preparing the rest.
                if not deferredFeeds and module.ctStartupYield and reliable and orderedQuests[1] and orderedQuests[1].pinned then
                    modernTrackerRowPool.previewPinned(orderedQuests[1]);
                end
				models, readable = modernTrackerRowPool.prepareQuestList(orderedQuests, playerLevel, percentCache, timers,
                    previous and previous.quests or frame.ctEarlyPreviewModels);
				reliable = reliable and readable;
				if moved and #moved > 0 then
					instanceQuests, readable = modernTrackerRowPool.prepareQuestList(moved, playerLevel, percentCache, timers, previous and previous.instanceQuests);
					reliable = reliable and readable;
				end
			end
		else
            if deferredFeeds then sectionModels = sections.collect(false, "remaining"); end
			-- Non-quest content and title/icon resizing can still advance
			-- with a restricted quest log, using the last readable rows.
			local sizeChanged = (frame.ctRenderedTitleSize and frame.ctRenderedTitleSize ~= module._modernQuestTitleTextSize)
				or (frame.ctRenderedNativeIconSize and frame.ctRenderedNativeIconSize ~= module._modernNativeIconSize);
			if not sizeChanged and (not frame.ctLastQuestModels or (frame.ctRenderedSectionMask or 0) == modernTrackerRowPool.sectionMask)
				and (not sectionModels or modernTrackerRowPool.sameModel(sectionModels, frame.ctLastSectionModels)
				or (#sectionModels == 0 and not frame.ctLastSectionModels)) then
				frame.ctTrackerRenderSnapshot = nil;
				return;
			end
			local last = frame.ctLastQuestModels;
			models = last and last.quests or {};
			instanceQuests = last and last.instanceContext == instanceContext and last.instanceQuests or nil;
			if last and last.instanceQuests and not instanceQuests then
				local restored = {};
				for i, model in ipairs(models) do restored[i] = model end
				for _, model in ipairs(last.instanceQuests) do restored[#restored+1] = model end
				models = restored;
			end
			currentZoneKey = last and last.zone;
			pinnedQuestID = last and last.pin;
			allCollapsed = last and last.allCollapsed;
			reliable = false;
		end
	end
	if pinModernTrackedQuest and not frame:IsVisible() and not questItemInCombat() and (frame.ctTrackerHasWatched or modernZonePin or modernSelection.startupRetry()) then
		modernTrackerEvents:Show();
	end
	local needsTick = frame.ctTrackerHasWatched or modernZonePin or modernSelection.startupRetry() or modernSelection.pendingAutoTrackQuestID;
	frame.ctTrackerTickActive = not not needsTick;
	modernSelection.updateWatchdog(frame);
	local baseSectionModels = sectionModels;
	sectionModels = modernTrackerRowPool.attachInstanceQuests(sectionModels, instanceQuests, instanceContext, "instanceMerge");
	local activeQuestID;
	if not modernTrackerCollapsed then
		local selected = pinnedQuestID or getModernSuperTrackedQuestID();
		if selected then
			for _, entry in ipairs(models) do
				if entry.id == selected and not modernTrackerRowPool.sectionCollapsed(modernTrackerRowPool.questSection(entry)) then
					activeQuestID = selected;
					break;
				end
			end
			if not activeQuestID and not modernTrackerRowPool.sectionCollapsed("scenario") then
				for _, entry in ipairs(instanceQuests or modernTrackerRowPool.empty) do if entry.id == selected then activeQuestID = selected; break end end
			end
		end
	end
	if module.ctStartupYield then module.ctStartupYield("Tracker layout"); end
	frame.ctArrowLayoutRequest = activeQuestID or false;
	local scale = frame:GetEffectiveScale();
	local reuseSectionRows = onlyIfChanged and previous and previous.scale == scale
        and previous.titleSize == module._modernQuestTitleTextSize;
	frame.ctLastSectionModels = baseSectionModels;
	-- Compare scalars first, then the immutable content records. A stable
	-- refresh does not need a throwaway render-snapshot table.
	if onlyIfChanged and reliable and previous and previous == frame.ctTrackerRenderSnapshot
		and previous.instanceContext == instanceContext and previous.preyID == preyID
		and previous.zone == currentZoneKey and previous.pin == pinnedQuestID
		and previous.activeQuest == activeQuestID and previous.scale == scale
		and previous.collapsed == modernTrackerCollapsed and previous.allCollapsed == allCollapsed
		and previous.upward == growModernTrackerUpward and previous.sectionMask == modernTrackerRowPool.sectionMask
		and previous.dividerSize == module._modernDividerSize and previous.titleSize == module._modernQuestTitleTextSize
		and previous.iconSize == module._modernNativeIconSize and modernTrackerCollapsed == frame.ctTrackerWasCollapsed
		and modernTrackerRowPool.sameModel(previous.quests, models)
		and modernTrackerRowPool.sameModel(previous.instanceQuests, instanceQuests)
		and modernTrackerRowPool.sameModel(previous.sections, sectionModels)
		and modernTrackerRowPool.sameModel(previous.worldIDs, worldIDs) then
		if frame.ctBadgeSelectedID ~= activeQuestID then modernTrackerRowPool.reconcileQuestBadgeSelection(frame, activeQuestID); end
		refreshModernTrackedQuestArrow(activeQuestID);
		if #questItemRows > 0 or (frame.ctSectionCombatItems and #frame.ctSectionCombatItems > 0) then
			syncQuestItemButtons();
		end
		modernSelection.updateWatchdog(frame);
		return;
	end
	local snapshot = {quests=models, instanceQuests=instanceQuests, instanceContext=instanceContext,
		preyID=preyID, sections=sectionModels, zone=currentZoneKey, pin=pinnedQuestID, activeQuest=activeQuestID, scale=scale,
		collapsed=modernTrackerCollapsed, allCollapsed=allCollapsed, upward=growModernTrackerUpward, worldIDs=worldIDs,
		sectionMask=modernTrackerRowPool.sectionMask, dividerSize=module._modernDividerSize,
		titleSize=module._modernQuestTitleTextSize, iconSize=module._modernNativeIconSize};
	-- The no-change return above keeps the last reliable quest records
	-- shared with the rendered snapshot. Only replace them on a real
	-- change; reuse this small fallback wrapper instead of recreating it.
	if reliable then
		local last = frame.ctLastQuestModels;
		if not last then last = {}; frame.ctLastQuestModels = last; end
		last.quests, last.zone, last.pin, last.allCollapsed = models, currentZoneKey, pinnedQuestID, allCollapsed;
		last.instanceQuests, last.instanceContext = instanceQuests, instanceContext;
	end
	local width = math.max(180, math.min(600, tonumber(modernTrackerWidth) or 300));
    -- Retain the exact already-painted prefix only when the full read
    -- returns the same immutable model and the geometry is unchanged.
    local retainPin = reliable and frame.ctStartupPreviewY and frame.ctEarlyPreviewModels
        and models[1] == frame.ctEarlyPreviewModels[1] and models[1].id == activeQuestID
        and not growModernTrackerUpward and not modernTrackerCollapsed and frame:GetWidth() == width
        and not modernTrackerEvents.ctTrackerForceLayout and not modernTrackerEvents.ctSelectionDirty;
    frame.ctEarlyPreviewModels = nil;
    if frame.ctStartupPreview and not retainPin then
        frame.content:Hide();
        -- An early pin that changed before the full model read can be
        -- republished after its replacement row is measured. Keep the
        -- frame read-only while its previous clipped content is hidden.
        if frame.ctStartupPreviewY then
            frame.ctStartupPreviewY = nil;
            frame.ctStartupRepaint = true;
        end
    end
	frame.ctTrackerRenderSnapshot = nil;
	if frame:GetWidth() ~= width then reuseSectionRows = false; end
	local height, hasNativeHeight = editLayout.height(frame);
	frame.ctEditModeHeight, frame.ctEditModeHasHeight = height, hasNativeHeight;
	height = editLayout.previewHeight(height);
	local oldScroll = frame.scroll:GetVerticalScroll() or 0;
	local oldRange = frame.ctTrackerScrollRange or 0;
	local fromAnchor = frame.ctTrackerGrowsUp and math.max(0, oldRange - oldScroll) or oldScroll;
	local directionChanged = applyModernTrackerGrowth(frame);
	local expandedTracker = frame.ctTrackerWasCollapsed and not modernTrackerCollapsed;
	if frame:GetWidth() ~= width then frame:SetWidth(width); end
	-- Measure content before resizing, so explicitly fitted windows
	-- do not briefly grow to the full Edit Mode height on each refresh.
	if modernTrackerCollapsed and frame:GetHeight() ~= 40 then frame:SetHeight(40); end
	local contentWidth = width - 42;
	if frame.content:GetWidth() ~= contentWidth then frame.content:SetWidth(contentWidth); end
	if frame.scrollContent:GetWidth() ~= contentWidth then frame.scrollContent:SetWidth(contentWidth); end
	modernTrackerEvents.ctBackdropDirty = false;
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
	if modernTrackerCollapsed and frame.ctTrackerWasCollapsed then
		frame.collapseAllCheck:SetChecked(allCollapsed);
		if directionChanged then frame.ctCollapsedDirectionChanged = true; end
		if reliable then frame.ctTrackerRenderSnapshot = snapshot; end
		return;
	end
	-- Priority content sits between the pin and ordinary quests. In the
	-- downward layout its end coordinate determines all later quest anchors.
	-- If only a priority model changed, measure just those panels first:
	-- unchanged extent and divider count let every ordinary row stay put.
	-- Retain moved and ordinary rows together when the priority extent
	-- and the active quest range's exact starting position do not change.
	-- Full quest-log/bag events can also leave every quest record unchanged.
	-- In that case use the same proven retained-prefix path as section-only
	-- events, rather than remeasuring ordinary rows for a reagent update.
	local sameQuestRecords = reuseQuests or (reliable and previous and models == previous.quests
		and instanceQuests == previous.instanceQuests and instanceContext == previous.instanceContext
		and currentZoneKey == previous.zone and pinnedQuestID == previous.pin);
	local canRetain = sameQuestRecords and reuseSectionRows and previous.iconSize == snapshot.iconSize and not growModernTrackerUpward
		and not modernTrackerCollapsed and (#models > 0 or instanceQuests) and frame.ctOrdinaryEndY ~= nil
		and previous.sectionMask % 32 == snapshot.sectionMask % 32
		and previous.dividerSize == snapshot.dividerSize and previous.activeQuest == snapshot.activeQuest;
	local retainOrdinary = canRetain and modernTrackerRowPool.samePrioritySections(previous.sections, sectionModels);
	local measuredPriority;
	if canRetain and not retainOrdinary and frame.ctPriorityStartY and frame.ctPriorityEndY then
		modernTrackerRowPool.beginLayout(true);
		modernTrackerRowPool.retireSections(sectionModels);
		if frame.ctTrackerSeparators then frame.ctTrackerSeparators.used = frame.ctPriorityStartSeparators or 0 end
		frame.ctInstanceMeasureValid = true;
		local endY = modernTrackerRowPool.renderSections(frame, sectionModels, frame.ctPriorityStartY, false, true, true, false, true);
		local endSeparators = frame.ctTrackerSeparators and frame.ctTrackerSeparators.used or 0;
		if frame.ctInstanceMeasureValid and endY == frame.ctPriorityEndY and endSeparators == frame.ctPriorityEndSeparators then
			retainOrdinary, measuredPriority = true, true;
		else
			-- A changed extent must reanchor ordinary rows. No pool has
			-- been finalized yet; invalidate the measured panels so their
			-- new/retired slots are counted correctly on the full pass.
			for _, model in ipairs(sectionModels or modernTrackerRowPool.empty) do
				if modernTrackerRowPool.isPrioritySection(model) then
					local panel = sections.frames[model.key];
					if panel then panel.ctRenderedModel = nil end
				end
			end
		end
	end
	if frame.ctTrackerSeparators then
		frame.ctTrackerSeparators.used = retainOrdinary and (frame.ctOrdinarySeparatorCount or 0) or 0;
	end
	frame.ctLayoutTrackedQuestID, frame.ctBadgeSelectedID = activeQuestID, activeQuestID;
	if not measuredPriority then modernTrackerRowPool.beginLayout(retainOrdinary or retainPin) end
	modernTrackerRowPool.retireSections(not modernTrackerCollapsed and sectionModels or nil);
	local previousBars, previousItems = modernProgressBarCount, #questItemRows;
	if not retainOrdinary and not retainPin then
		-- Keep the existing arrow attachment while pooled rows are rebound.
		-- The final selection refresh validates both row and icon offsets.
		wipe(modernQuestTitleRows);
		modernProgressBarCount = 0;
		wipe(questItemRows);
		-- Invalidate positions, not the secure buttons themselves. The
		-- completed layout synchronizes or retires each target once.
		frame.ctItemGeometry = nil;
	end

	local y = retainPin and frame.ctStartupPreviewY or 2;
	local shownQuests = 0;
	local collapsedShownQuests = 0;
	if modernTrackerCollapsed then
		refreshModernTrackedQuestArrow(nil);
		hideQuestItemButtons();
		frame.ctOrdinaryEndY = nil;
		frame.ctOrdinarySeparatorCount = nil;
		if frame.ctSectionCombatItemBuffer then wipe(frame.ctSectionCombatItemBuffer); end
		frame.ctSectionCombatItems = nil;
		modernTrackerRowPool.finishSeparators(frame);
		modernTrackerRowPool.retireVisuals(previousBars, previousItems);
		modernTrackerRowPool.finishLayout();
        modernTrackerRowPool.syncQuestTimers(frame);
		frame.collapseAllCheck:SetChecked(allCollapsed);
		if reliable then frame.ctTrackerRenderSnapshot = snapshot; end
		frame.ctTrackerWasCollapsed = true;
		frame.ctCollapsedDirectionChanged = directionChanged;
		if not modernTrackerInitialized and not modernTrackerEvents.ctStartupThread then frame:Show(); modernTrackerInitialized = true; end
		return;
	end
	if retainOrdinary then
		-- The previously rendered prefix includes the unchanged priority
		-- panels and their separator textures, not just ordinary quest rows.
		y = frame.ctOrdinaryEndY;
		shownQuests = #models;
		collapsedShownQuests = frame.ctTrackerAllCollapsed and shownQuests or 0;
		if not measuredPriority then
			for _, model in ipairs(sectionModels or modernTrackerRowPool.empty) do
				if modernTrackerRowPool.isPrioritySection(model) then modernTrackerRowPool.retainSectionRows(sections.frames[model.key]); end
			end
		end
	else
		local collapsed;
		shownQuests = #models;
		if growModernTrackerUpward then
			-- Reverse the logical order so the pin remains closest to the
			-- bottom Objectives anchor and priority panels sit immediately above it.
			y = modernTrackerRowPool.renderSections(frame, sectionModels, y, true, reuseSectionRows, false);
			local last = #models;
			local hasPin = models[last] and models[last].pinned;
			y, collapsed = modernTrackerRowPool.renderQuestRange(frame, models, 1, hasPin and last-1 or last, y);
			collapsedShownQuests = collapsed;
			y = modernTrackerRowPool.renderSections(frame, sectionModels, y, true, reuseSectionRows, true);
			if hasPin then
				y, collapsed = modernTrackerRowPool.renderQuestRange(frame, models, last, last, y);
				collapsedShownQuests = collapsedShownQuests + collapsed;
			end
		else
			local first = 1;
			if models[1] and models[1].pinned then
                if retainPin then
                    collapsed = models[1].collapsed and 1 or 0;
                else
				    y, collapsed = modernTrackerRowPool.renderQuestRange(frame, models, 1, 1, y,
                        reliable and not modernTrackerInitialized and (not frame.ctStartupPreview or frame.ctStartupRepaint) and height or nil);
                end
				collapsedShownQuests = collapsed;
				first = 2;
			end
			frame.ctPriorityStartY = y;
			frame.ctPriorityStartSeparators = frame.ctTrackerSeparators and frame.ctTrackerSeparators.used or 0;
			y = modernTrackerRowPool.renderSections(frame, sectionModels, y, false, reuseSectionRows, true);
			frame.ctPriorityEndY = y;
			frame.ctPriorityEndSeparators = frame.ctTrackerSeparators and frame.ctTrackerSeparators.used or 0;
			y, collapsed = modernTrackerRowPool.renderQuestRange(frame, models, first, #models, y,
                reliable and not modernTrackerInitialized and (not frame.ctStartupPreview or frame.ctStartupRepaint) and height or nil);
			collapsedShownQuests = collapsedShownQuests + collapsed;
		end
	end
	frame.ctOrdinaryEndY = not growModernTrackerUpward and y or nil;
	frame.ctOrdinarySeparatorCount = not growModernTrackerUpward and (frame.ctTrackerSeparators and frame.ctTrackerSeparators.used or 0) or nil;
	for _, quest in ipairs(instanceQuests or modernTrackerRowPool.empty) do
		shownQuests = shownQuests + 1;
		if quest.collapsed then collapsedShownQuests = collapsedShownQuests + 1 end
	end
	local allCollapsed = shownQuests > 0 and collapsedShownQuests == shownQuests;
	if frame.collapseAllCheck then frame.collapseAllCheck:SetChecked(allCollapsed); end
	if not growModernTrackerUpward then
		y = modernTrackerRowPool.renderSections(frame, sectionModels, y, false, reuseSectionRows, false);
	end
	modernTrackerRowPool.finishSeparators(frame);
	frame.ctRenderedSectionMask = snapshot.sectionMask;
	-- Preserve all watched quest-item shortcuts in the combat dock even
	-- when their subsection is collapsed. The on-tracker overlay still
	-- uses only the visible rows. Allocate the scratch array lazily.
	if not retainOrdinary then
		local needsHiddenItems = modernTrackerRowPool.sectionCollapsed("campaign") or modernTrackerRowPool.sectionCollapsed("quests")
			or (instanceQuests and modernTrackerRowPool.sectionCollapsed("scenario"));
		if needsHiddenItems then
			local items = frame.ctSectionCombatItemBuffer;
			if not items then items = {}; frame.ctSectionCombatItemBuffer = items; else wipe(items); end
			for _, model in ipairs(models) do
				if model.item then items[#items+1] = model.item; end
			end
			for _, model in ipairs(instanceQuests or modernTrackerRowPool.empty) do
				if model.item then items[#items+1] = model.item; end
			end
			frame.ctSectionCombatItems = items;
		else
			if frame.ctSectionCombatItemBuffer then wipe(frame.ctSectionCombatItemBuffer); end
			frame.ctSectionCombatItems = nil;
		end
	end
	if shownQuests == 0 and (not sectionModels or #sectionModels == 0) then
		addTrackerText(frame.content, "No quests are currently being tracked.", y, "GameFontDisableSmall", 0.5, 0.5, 0.5);
		y = y + 22;
	end
	modernTrackerRowPool.retireVisuals(previousBars, previousItems);
	modernTrackerRowPool.finishLayout();
	local contentHeight = math.max(y + 4, 1);
	if frame.content:GetHeight() ~= contentHeight then frame.content:SetHeight(contentHeight); end
	local collapseActive = showModernCollapseQuests and allCollapsed;
	local changedPin = pinnedQuestID and pinnedQuestID ~= modernPinnedQuestID;
	local changedZone = currentZoneKey and modernLastZoneKey and currentZoneKey ~= modernLastZoneKey;
	local collapseResized = module._modernCollapseResizeMode == "Grow / Shrink"
		and (collapseActive ~= frame.ctTrackerCollapseActive or (expandedTracker and collapseActive));
	local resetScroll = directionChanged or frame.ctCollapsedDirectionChanged or changedPin or changedZone
		or (growModernTrackerUpward and expandedTracker) or collapseResized;
	frame.ctTrackerAllCollapsed = allCollapsed;
	-- This full layout already incorporates the pending height preview.
	editLayout.heightPreviewDirty = nil;
	editLayout.resizeViewport(frame, height, hasNativeHeight, contentHeight, allCollapsed, resetScroll, oldScroll, fromAnchor);
	refreshModernTrackedQuestArrow(activeQuestID);
	frame.ctTrackerCollapseActive = collapseActive;
	frame.ctCollapsedDirectionChanged = nil;
	frame.ctTrackerWasCollapsed = modernTrackerCollapsed;
	frame.ctRenderedTitleSize = module._modernQuestTitleTextSize;
	frame.ctRenderedNativeIconSize = module._modernNativeIconSize;
	modernPinnedQuestID = pinnedQuestID;
	modernLastZoneKey = currentZoneKey;
	if reliable then frame.ctTrackerRenderSnapshot = snapshot; end
    if frame.ctStartupPreview then
        frame.ctStartupPreviewY, frame.ctStartupRepaint = nil, nil;
        if reliable then frame.content:Show(); else frame.content:Hide(); end
    end
	-- Do not call Show() on every refresh: doing so can undo a hide that
	-- happened earlier (including a hide performed by combat visibility).
	-- Show only on the first successful initialization; after that, visibility
	-- is controlled by the combat transition handlers below.
	if modernTrackerEvents.ctStartupThread then return end
	if not modernTrackerInitialized then
		frame:Show();
		modernTrackerInitialized = true;
	end
    modernTrackerRowPool.syncQuestTimers(frame);
	syncQuestItemButtons();
	modernSelection.updateWatchdog(frame);
end;

-- CT_Tracker dispatches the saved quest-level option through trackerUpdate.
local function setQuestLevels(value)
    local enabled = value == true;
    if displayLevels ~= enabled then
        displayLevels = enabled;
        module.requestTrackerOptionLayout();
    end
end

local function updateModernCombatVisibility()
	if not trackerReady then return end
	local frame = modernTracker or createModernTracker();
	if not frame or editLayout.isEditing() or not hideTrackerInCombat then return end
	if isModernCombatActive() then
		if not combatVisibilityCaptured then
			trackerWasShownBeforeCombat = frame:IsShown();
			combatVisibilityCaptured = true;
		end
		if frame:IsShown() then frame:Hide(); end
	end
end

function module.requestTrackerOptionLayout(sectionsOnly)
	if not trackerReady then return end
	if module.ctInteractiveOption then
		modernTrackerEvents.ctImmediateData = true;
		if sectionsOnly then modernTrackerEvents.ctSectionDirty = true;
		else
			modernTrackerEvents.ctTrackerDirty = true;
			modernTrackerEvents.ctTrackerForceLayout = true;
		end
		modernTrackerEvents:Show();
	elseif sectionsOnly then updateModernTracker(true, true);
	else updateModernTracker(); end
end
module.watchframeModernWidth = function(value)
	local width = tonumber(value);
	if not width or width ~= width then width = 300 end
	width = math.max(180, math.min(600, width));
	if modernTrackerWidth ~= width then modernTrackerWidth = width; module.requestTrackerOptionLayout(); end
end
-- Retain the original local fallback. A separate explicit override keeps
-- old saved fallback values from unexpectedly changing valid native layouts.
function editLayout.normalizeLocalHeight(value)
	if not isPublicValue(value) or (type(value) ~= "number" and type(value) ~= "string") then return end
	value = tonumber(value);
	if not value or value ~= value or math.abs(value) == math.huge then return end
	return math.max(160, math.min(module._modernTrackerMaxHeight, math.floor(value+0.5)));
end

function editLayout.queueLocalHeight()
	if trackerReady then
		editLayout.heightPreviewDirty = true;
		modernTrackerEvents:Show();
	end
end

module.watchframeModernHeight = function(value)
	local height = editLayout.normalizeLocalHeight(value) or 420;
	if editLayout.localHeight ~= height then
		editLayout.localHeight = height;
		editLayout.queueLocalHeight();
	end
end

module.watchframeModernHeightOverride = function(value)
	local height = editLayout.normalizeLocalHeight(value);
	if editLayout.extendedHeight ~= height then
		editLayout.extendedHeight = height;
		editLayout.queueLocalHeight();
	end
end

function editLayout.rememberHeight(option, value)
	if module:getOption(option) ~= value then module:setOption(option, value, false); end
	editLayout.recordOption(option, value);
	module[option](value);
end

-- Native layouts accept discrete slider indices. Use the native path only
-- when it can represent the requested height exactly; otherwise retain the
-- one-unit CT-only height without changing the native layout or its anchors.
function editLayout.controlHeight(value, frame, native)
	if native then
		local spec, scale = editLayout.heightSpec(), editLayout.heightScale(frame);
		if spec and scale and value <= spec.high*scale + 0.001 then
			local height = editLayout.requestedHeight(value, frame, spec, scale);
			if height and (math.abs(height-value) < 0.001 or value > module._modernTrackerMaxHeight) then
				return height, false;
			end
		end
	end
	return editLayout.normalizeLocalHeight(value), true;
end

-- These callbacks belong to the dedicated Tracker height control.
function editLayout.heightText(value)
	return (string.format("%.2f", value):gsub("0+$", ""):gsub("%.$", ""));
end

function editLayout.heightLabel(slider, value)
	local title = slider.title or slider.Text;
	local key = value or false;
	if title and slider.ctHeightLabel ~= key then
		slider.ctHeightLabel = key;
		title:SetText("Tracker height = " .. (value and editLayout.heightText(value) or "Unavailable"));
	end
	if slider.ctTrackerNumberSync then
		slider.ctTrackerNumberSync(slider, value, value ~= nil and slider.ctHeightEnabled == true);
	end
end

function editLayout.syncHeightControl(frame, geometry, value, native, frameScale, nativeScale)
	local slider = editLayout.heightControl;
	if not slider or not slider:IsVisible() or slider.ctHeightDragging or slider.ctHeightPending then return end
	local editing = editLayout.isEditing();
	-- The editor sampler owns the live readout. Never fall back to
	-- gameplay height while the user is changing an unsaved layout.
	if editing then
		value, native = editLayout.editorHeight, editLayout.editorHeight ~= nil;
		if not value then
			editLayout.heightLabel(slider, nil);
			if slider.ctHeightEnabled ~= false then
				slider.ctHeightEnabled = false;
				if slider.Disable then slider:Disable(); end
			end
			return;
		end
	elseif value == nil then
		value, native = editLayout.height(frame, geometry);
	end
	local minValue, maxValue = 160, module._modernTrackerMaxHeight;
	if native then
		local spec, authoritative;
		if editing and editLayout.editorSpecNative == getModernObjectiveTracker() then
			spec = editLayout.editorSpec;
		end
		if not spec then
			spec, authoritative = editLayout.heightSpec();
			-- Cache only native display metadata, not the fallback.
			if editing and authoritative then
				editLayout.editorSpec, editLayout.editorSpecNative = spec, getModernObjectiveTracker();
			end
		end
		local scale = editLayout.heightScale(frame, frameScale, nativeScale);
		if spec and scale then
			minValue, maxValue = spec.low*scale, math.max(module._modernTrackerMaxHeight, spec.high*scale);
		end
	end
	-- Handle exact native/scaled sizes outside the usual slider limits.
	minValue, maxValue = math.min(minValue, value), math.max(maxValue, value);
	slider.ctHeightSync = true;
	if slider.ctHeightMin ~= minValue or slider.ctHeightMax ~= maxValue then
		slider:SetMinMaxValues(minValue, maxValue);
		slider.ctHeightMin, slider.ctHeightMax = minValue, maxValue;
		if slider.Low then slider.Low:SetText(editLayout.heightText(minValue)); end
		if slider.High then slider.High:SetText(editLayout.heightText(maxValue)); end
	end
	if slider:GetValue() ~= value then slider:SetValue(value); end
	local enabled = not editing and not isModernCombatActive()
		and not (InCombatLockdown and InCombatLockdown());
	if enabled ~= slider.ctHeightEnabled then
		slider.ctHeightEnabled = enabled;
		if enabled and slider.Enable then slider:Enable();
		elseif not enabled and slider.Disable then slider:Disable(); end
	end
	editLayout.heightLabel(slider, value);
	slider.ctHeightSync = nil;
end

function editLayout.cancelHeightGesture()
	local slider = editLayout.heightControl;
	if slider then
		if slider.ctHeightPending then
			-- Restore the authoritative height if a gesture is interrupted.
			editLayout.heightPreviewDirty = true;
			if trackerReady then modernTrackerEvents:Show(); end
		end
		slider.ctHeightDragging, slider.ctHeightPending = nil, nil;
	end
	editLayout.heightCommit = nil;
end

-- Apply only a validated native value. A failed or deferred save must
-- leave the existing extended CT height intact.
function editLayout.applyNativeHeight(frame, geometry, current, requested)
	if math.abs(requested-current) > 0.01 then
		local ok, failure = editLayout.saveHeight(frame, geometry, requested);
		if not ok then editLayout.message(failure); return false end
	end
	-- False is an explicit reset in exported profiles, unlike a missing key.
	editLayout.rememberHeight("watchframeModernHeightOverride", false);
	return true;
end

function editLayout.commitProfileHeight()
	if not editLayout.profileHeight or not editLayout.canApply() then return end
	local value = editLayout.profileHeight;
	editLayout.profileHeight = nil;
	local frame = modernTracker;
	local geometry = editLayout.read();
	local current, native = editLayout.nativeHeight(frame, geometry);
	local requested = native and editLayout.requestedHeight(value, frame);
	if requested then editLayout.applyNativeHeight(frame, geometry, current, requested); end
	editLayout.request();
	editLayout.syncHeightControl(frame, editLayout.read());
end

function editLayout.commitHeightControl()
	local slider = editLayout.heightControl;
	editLayout.heightCommit = nil;
	if not slider or slider.ctHeightDragging then return end
	local value = slider.ctHeightPending;
	slider.ctHeightPending = nil;
	if not value or not trackerReady then return end
	-- The first thumb change already invalidated any older profile callback.
	editLayout.heightPreviewDirty = true;
	local frame = modernTracker;
	local geometry = editLayout.read();
	local current, native = editLayout.nativeHeight(frame, geometry);
	if not editLayout.canApply() then
		editLayout.syncHeightControl(frame, geometry);
		return;
	end
	local requested, localOnly = editLayout.controlHeight(value, frame, native);
	if not requested then return end
	if localOnly then
		-- The extra height exists only on CT's independent frame. Do not
		-- save unsupported slider indices into Blizzard's layout.
		if native then
			editLayout.rememberHeight("watchframeModernHeightOverride", requested);
		else
			editLayout.rememberHeight("watchframeModernHeight", requested);
			-- Keep an existing explicit extension adjustable even if the
			-- native frame is temporarily unavailable.
			if editLayout.extendedHeight then editLayout.rememberHeight("watchframeModernHeightOverride", requested); end
		end
		editLayout.syncHeightControl(frame, geometry);
		return;
	end
	local bridge = CT_Library.TrackerProfiles;
	if math.abs(requested-current) > 0.01 and bridge and bridge.OptionChanged then
		local intent = editLayout.heightIntent;
		bridge.OptionChanged(function()
			if editLayout.heightIntent ~= intent then return end
			editLayout.profileHeight = requested;
			editLayout.request();
		end);
	else
		editLayout.applyNativeHeight(frame, geometry, current, requested);
	end
	editLayout.request();
	editLayout.syncHeightControl(frame, editLayout.read());
end

function module.bindTrackerHeightSlider(slider)
	if editLayout.heightControl == slider then
		slider.ctHeightLabel = nil;
		editLayout.syncHeightControl(modernTracker, editLayout.read());
		return;
	end
	editLayout.heightControl = slider;
	slider:SetValueStep(1);
	if slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true); end
	-- Replace only this slider's CT_Library option writer. C_EditMode
	-- must not be called once per mouse step, or on SetValue/OnShow.
	slider:SetScript("OnValueChanged", function(self, value)
		if self.ctHeightSync or not trackerReady then return end
		local _, native = editLayout.nativeHeight(modernTracker);
		if not self.ctHeightEnabled or not editLayout.canApply() then
			editLayout.syncHeightControl(modernTracker, editLayout.read());
			return;
		end
		value = editLayout.controlHeight(value, modernTracker, native);
		if not value then return end
		if self.ctHeightPending == value then return end
		-- A new gesture supersedes an older pending profile callback.
		if not self.ctHeightPending then
			editLayout.heightIntent = (editLayout.heightIntent or 0) + 1;
			editLayout.profileHeight = nil;
		end
		self.ctHeightPending = value;
		editLayout.heightLabel(self, value);
		-- Coalesce rapid thumb changes into one viewport resize per UI frame.
		-- Do not save or rebuild quest rows while the mouse is held.
		editLayout.heightPreviewDirty = true;
		modernTrackerEvents:Show();
		if not self.ctHeightDragging then editLayout.heightCommit = true; end
	end);
	slider:HookScript("OnMouseDown", function(self, button)
		if button == "LeftButton" and self.ctHeightEnabled then
			self.ctHeightDragging = true;
			editLayout.heightCommit = nil;
		end
	end);
	slider:HookScript("OnMouseUp", function(self, button)
		if button == "LeftButton" then
			self.ctHeightDragging = nil;
			if self.ctHeightPending then
				editLayout.heightCommit = true;
				modernTrackerEvents:Show();
			end
		end
	end);
	slider:HookScript("OnHide", editLayout.cancelHeightGesture);
	slider:HookScript("OnShow", function(self)
		self.ctHeightLabel = nil;
		editLayout.syncHeightControl(modernTracker, editLayout.read());
	end);
	editLayout.syncHeightControl(modernTracker, editLayout.read());
end

module.watchframeQuestTextPadding = function(value)
	local padding = tonumber(value);
	if not padding or padding ~= padding then padding = 1 end
	padding = math.floor(math.max(0, math.min(16, padding)) + 0.5);
	if padding ~= module._modernQuestTextPadding then
		module._modernQuestTextPadding = padding;
		module.requestTrackerOptionLayout();
	end
end
-- Independent font and quest icon sizes share validation, not bounds.
function module.normalizeTrackerElementSize(value, defaultSize, minimum, maximum)
	local size = isPublicValue(value) and (type(value) == "number" or type(value) == "string") and tonumber(value);
	if not size or size ~= size or math.abs(size) == math.huge then size = defaultSize end
	return math.floor(math.max(minimum or 8, math.min(maximum or 32, size)) + 0.5);
end
module.setModernTrackerTextSize = function(field, value, defaultSize, minimum, maximum)
	local size = module.normalizeTrackerElementSize(value, defaultSize, minimum, maximum);
	if size ~= module[field] then
		module[field] = size;
		-- Title/icon geometry alone does not change watched quest data.
		-- Reuse the existing snapshot and render it on the next UI frame.
		-- A combat-hidden tracker still needs its separate dock refreshed.
		local geometryOnly = (field == "_modernQuestTitleTextSize" or field == "_modernNativeIconSize")
			and not (hideTrackerInCombat and isModernCombatActive());
		module.requestTrackerOptionLayout(geometryOnly);
	end
end
module.watchframeZoneTextSize = function(value)
	module.setModernTrackerTextSize("_modernZoneTextSize", value, 12);
end
module.watchframeSubsectionHeaderTextSize = function(value)
	module.setModernTrackerTextSize("_modernSubsectionHeaderTextSize", value, 12);
end
module.watchframeQuestTitleTextSize = function(value)
	module.setModernTrackerTextSize("_modernQuestTitleTextSize", value, 12);
end
module.watchframeNativeIconSize = function(value)
	module.setModernTrackerTextSize("_modernNativeIconSize", value, 28, 18, 48);
end
module.watchframeObjectiveTextSize = function(value)
	module.setModernTrackerTextSize("_modernObjectiveTextSize", value, 11);
end
function module.setModernTrackerTextColor(role, value)
    local r, g, b;
    if trackerReadableTable(value) then
        r, g, b = value[1] or value.r, value[2] or value.g, value[3] or value.b;
    end
    local default = module._trackerTextColorDefaults[role];
    local valid = isPublicValue(r) and isPublicValue(g) and isPublicValue(b)
        and type(r) == "number" and type(g) == "number" and type(b) == "number"
        and r >= 0 and r <= 1 and g >= 0 and g <= 1 and b >= 0 and b <= 1;
    -- Color pickers may quantize to 8-bit RGB. Treat that same default
    -- shade as the original contextual palette, including after Cancel.
    local custom = valid and (math.abs(r-default[1]) > 0.5/255
        or math.abs(g-default[2]) > 0.5/255 or math.abs(b-default[3]) > 0.5/255);
    local old = modernTrackerRowPool.textColors[role];
    if not custom and not old or custom and old and old[1] == r and old[2] == g and old[3] == b then return end
    if custom then
        -- Retain a separate RGB snapshot, but reuse it across picker changes.
        local pool = modernTrackerRowPool;
        pool.textColorRevision = (pool.textColorRevision or 0) + 1;
        if old then old[1], old[2], old[3], old[4] = r, g, b, pool.textColorRevision;
        else pool.textColors[role] = {r, g, b, pool.textColorRevision}; end
    else modernTrackerRowPool.textColors[role] = nil; end
    if trackerReady then modernTrackerRowPool.refreshTextRole(role); end
end
module.watchframeZoneTextColor = function(value)
    module.setModernTrackerTextColor("zone", value);
end
module.watchframeSubsectionHeaderTextColor = function(value)
    module.setModernTrackerTextColor("subsection", value);
end
module.watchframeQuestTitleTextColor = function(value)
    module.setModernTrackerTextColor("title", value);
end
module.watchframeObjectiveTextColor = function(value)
    module.setModernTrackerTextColor("objective", value);
end
module.watchframeObjectiveBulletSize = function(value)
	local size = tonumber(value);
	if not size or size ~= size then size = 24 end
	size = math.floor(math.max(8, math.min(32, size)) + 0.5);
	if size ~= modernObjectiveBulletSize then
		modernObjectiveBulletSize = size;
		module.requestTrackerOptionLayout();
		if module.refreshObjectiveBulletGradientPreview then module.refreshObjectiveBulletGradientPreview(); end
	end
end
module.watchframeObjectiveBulletGradient = function(value)
	local mode = normalizeColorMode(value, true);
	if module._modernObjectiveBulletColorMode == mode then return end
	module._modernObjectiveBulletColorMode = mode;
	module.requestTrackerOptionLayout();
	if module.refreshObjectiveBulletGradientPreview then module.refreshObjectiveBulletGradientPreview(); end
end
module.watchframeProgressBarGradient = function(value)
	local mode = normalizeColorMode(value, true);
	if module._modernProgressBarColorMode == mode then return end
	module._modernProgressBarColorMode = mode;
	-- This refreshes the live combat dock too when the tracker is hidden.
	module.requestTrackerOptionLayout();
	if module.refreshProgressBarGradientPreview then module.refreshProgressBarGradientPreview(); end
end
module.watchframeDividerSize = function(value)
    local size = tonumber(value);
    if not size or size ~= size then size = 8 end
    size = math.floor(math.max(1, math.min(24, size)) + 0.5);
    if module._modernDividerSize == size then return end
    module._modernDividerSize = size;
    -- Only geometry changes; the render snapshot includes dividerSize.
    module.requestTrackerOptionLayout(true);
    if module.refreshDividerGradientPreview then module.refreshDividerGradientPreview(); end
end
module.watchframeDividerGradient = function(value)
	local mode = normalizeColorMode(value, false);
	if module._modernDividerColorMode == mode then return end
	module._modernDividerColorMode = mode;
	module.refreshTrackerDividerColors();
end
module.watchframeQuestLevelGradient = function(value)
	local mode = normalizeColorMode(value, false);
	if module._modernQuestLevelColorMode == mode then return end
	module._modernQuestLevelColorMode = mode;
	module.requestTrackerOptionLayout();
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
		local old = colors[index];
		if old and old[1] == color[1] and old[2] == color[2] and old[3] == color[3] then return end
		colors[index] = { color[1], color[2], color[3] };
		if colors == module._modernDividerCustomColors then
			module._dividerPaletteVersion = module._dividerPaletteVersion + 1;
			module.refreshTrackerDividerColors();
			return;
		end
		if colors == module._modernProgressBarCustomColors then
			module._progressPaletteVersion = (module._progressPaletteVersion or 0) + 1;
		end
		module.requestTrackerOptionLayout();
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
	module["watchframeDividerCustomColor" .. index] = function(value)
		module.setModernCustomGradientColor(module._modernDividerCustomColors, index, value);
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
        local canonical = type(color) == "table" and color[4] == 1 and #color == 4;
        if canonical then
            local n = 0;
            for k, v in pairs(color) do
                if type(k) ~= "number" or k % 1 ~= 0 or k < 1 or k > 4
                    or type(v) ~= "number" or not (v >= 0 and v <= 1) then canonical = false; break end
                n = n + 1;
            end
            canonical = canonical and n == 4;
        end
        if not canonical then module:setOption("watchframeModernBackdropColor", normalizeTrackerBackdropColor(color or old), false); end
	end
	if opacity ~= nil then
        local normalized = clampTrackerColorComponent(opacity, 72, 100);
        if opacity ~= normalized then module:setOption("watchframeModernBackdropOpacity", normalized, false); end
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

function module.requestTrackerBackdrop()
	if module.ctInteractiveOption and trackerReady then
		modernTrackerEvents.ctBackdropDirty = true;
		modernTrackerEvents:Show();
	else applyModernTrackerBackdrop(); end
end
module.watchframeModernBackdropColor = function(value)
	local color = normalizeTrackerBackdropColor(value);
	modernTrackerBackdrop[1], modernTrackerBackdrop[2], modernTrackerBackdrop[3] = color[1], color[2], color[3];
	module.requestTrackerBackdrop();
end
module.watchframeModernBackdropOpacity = function(value)
	modernTrackerBackdrop[4] = clampTrackerColorComponent(value, 72, 100) / 100;
	module.requestTrackerBackdrop();
end
module.watchframeQuestItemSide = function(value)
	local setting = tonumber(value) == 1 and 1 or 2;
	if modernQuestItemSide == setting then return end
	modernQuestItemSide = setting;
	module.requestTrackerOptionLayout();
end
module.watchframeShowQuestDisclosure = function(value)
	local setting = value ~= false;
	if showModernQuestDisclosure == setting then return end
	showModernQuestDisclosure = setting;
	-- Only hide the individual widgets. Do not discard the saved-per-session
	-- quest states or change the behavior of the Collapse quests checkbox.
	module.requestTrackerOptionLayout();
end
module.watchframeShowCollapseQuests = function(value)
	local setting = value ~= false;
	if showModernCollapseQuests == setting then return end
	showModernCollapseQuests = setting;
	module.requestTrackerOptionLayout();
end
module.watchframeCollapseResizeMode = function(value)
	if value ~= "Grow / Shrink" and value ~= "Keep Height" then value = "Default" end
	if module._modernCollapseResizeMode == value then return end
	module._modernCollapseResizeMode = value;
	module.requestTrackerOptionLayout();
end
module.watchframeShowTrackerToggle = function(value)
	local setting = value ~= false;
	if showModernTrackerToggle == setting then return end
	showModernTrackerToggle = setting;
	module.requestTrackerOptionLayout();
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
	-- Do not turn a visible tracker around underneath combat-locked
	-- quest-item buttons. Apply the most recent preference on combat exit.
	if trackerReady and questItemInCombat() then
		editLayout.pendingUpward = enabled;
		return;
	end
	if enabled ~= growModernTrackerUpward then
		editLayout.cancelDrag();
		growModernTrackerUpward = enabled;
		editLayout.request();
		module.requestTrackerOptionLayout();
	end
end
module.watchframePinTrackedQuest = function(value)
	local enabled = value ~= false;
	if enabled ~= pinModernTrackedQuest then
		if not enabled then
			modernSelection.cancelStartup();
			modernSelection.save(nil);
		end
		pinModernTrackedQuest = enabled;
		if not enabled then
            modernZonePin = nil;
            -- This table contains both runtime selection state and callback
            -- functions. Never wipe the callback functions when unpinning.
            modernSelection.id, modernSelection.recent, modernSelection.hint = nil, nil, nil;
            modernSelection.released, modernSelection.zoneUntil = nil, nil;
        end
		module.requestTrackerOptionLayout();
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
		module.requestTrackerOptionLayout();
	end
end
module.watchframeModernLocked = function(value)
	local locked = value ~= false;
	if locked == modernTrackerLocked then return end
	editLayout.cancelDrag();
	modernTrackerLocked = locked;
	if modernTracker then modernTracker:EnableMouse(not locked); end
end
module.watchframeModernClamped = function(value)
	local enabled = not not value;
	if modernTrackerClamped == enabled then return end
	editLayout.cancelDrag();
	modernTrackerClamped = enabled;
	if editLayout.isEditing() then editLayout.applyNativeClamp(); end
	if modernTracker then
		modernTracker:SetClampedToScreen(modernTrackerClamped);
		modernTracker.ctEditModeAnchor = nil;
		editLayout.request();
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
	local enabled = value ~= false;
	if hideTrackerInCombat == enabled then return end
	hideTrackerInCombat = enabled;
	if questItemOverlay then ensureQuestItemOverlay(); end
	if hideTrackerInCombat then
		updateModernCombatVisibility();
		if isModernCombatActive() then modernTrackerRowPool.refreshCombatDocks(); end
		syncQuestItemButtons();
	else
		if modernTracker and trackerWasShownBeforeCombat then modernTracker:Show(); end
		trackerWasShownBeforeCombat = false;
		combatVisibilityCaptured = false;
		if modernTracker then updateModernTracker(); end
	end
end

local hiddenTrackingElapsed = 0;
function modernSelection.needsHiddenPoll()
	return pinModernTrackedQuest and modernTracker and not modernTracker:IsVisible() and not questItemInCombat()
		and not editLayout.isEditing()
		and (modernTracker.ctTrackerHasWatched ~= false or modernZonePin or modernSelection.startupRetry() or modernSelection.pendingAutoTrackQuestID);
end
-- A hidden tracker has no visible frame clock. Sleep between selection
-- checks instead of leaving the whole data scheduler on every frame.
function modernSelection.scheduleHiddenPoll(frame, needed)
	local interval = needed and modernSelection.pollInterval(true) or nil;
	if frame.ctHiddenWake and frame.ctHiddenInterval ~= interval then
		frame.ctHiddenWake:Cancel();
		frame.ctHiddenWake, frame.ctHiddenInterval = nil, nil;
	end
	if not interval then return false end
	if frame.ctHiddenWake then return true end
	if frame.ctHiddenTimerFailed or not C_Timer or type(C_Timer.NewTimer) ~= "function" then return false end
	local timer;
	timer = trackerAPIValue(C_Timer.NewTimer, interval, function()
		if not timer or frame.ctHiddenWake ~= timer then return end
		frame.ctHiddenWake, frame.ctHiddenInterval = nil, nil;
		if trackerReady and modernSelection.needsHiddenPoll() then
			syncModernTrackedQuest();
			modernSelection.scheduleHiddenPoll(frame, modernSelection.needsHiddenPoll());
		end
	end);
	if not timer or type(timer.Cancel) ~= "function" then
		frame.ctHiddenTimerFailed = true;
		return false;
	end
	frame.ctHiddenWake, frame.ctHiddenInterval = timer, interval;
	return true;
end

-- A burst on one frame is already coalesced; cap sustained passive
-- updates across frames as well. The precise monotonic clock makes the
-- budget stable at any frame rate. Older clients without it retain the
-- original coalescer. Direct clicks, layout edits and lifecycle handlers
-- do not wait for this budget.
function modernTrackerRowPool.canFlushData(frame)
	local now = trackerAPIValue(GetTimePreciseSec);
	if not validObjectiveCount(now) then return true end
	if not frame.ctImmediateData and not frame.ctTrackerForceLayout
		and frame.ctNextDataRefresh and now < frame.ctNextDataRefresh then return false end
	-- Passive bursts do not need to redraw at the same rate as visible
	-- progress bars. The independent live clocks retain their cadence.
	frame.ctNextDataRefresh = now + ((hideTrackerInCombat and isModernCombatActive()) and 0.5 or 0.33);
	return true;
end

-- During a sustained burst the only work may be waiting for the next
-- allowed refresh. A one-shot engine timer wakes the event frame once;
-- do not execute the entire scheduler on every rendered frame in between.
function modernTrackerRowPool.sleepForData(frame)
	if frame.ctDataWake then return true end
	if frame.ctImmediateData or frame.ctTrackerForceLayout or not frame.ctNextDataRefresh
		or not C_Timer or type(C_Timer.NewTimer) ~= "function" then return false end
	local now = trackerAPIValue(GetTimePreciseSec);
	if not validObjectiveCount(now) then return false end
	local delay = frame.ctNextDataRefresh - now;
	if delay <= 0 then return false end
	local timer;
	timer = trackerAPIValue(C_Timer.NewTimer, delay, function()
		if frame.ctDataWake ~= timer then return end
		frame.ctDataWake = nil;
		frame:Show();
	end);
	if not timer or type(timer.Cancel) ~= "function" then return false end
	frame.ctDataWake = timer;
	return true;
end

-- The first layout is cooperative, using the existing event frame and role
-- pools. Only the cold render is sliced; later updates use the same direct path.
-- Native calls remain indivisible. Reserve 1.2 ms for the next native
-- operation and frame scheduling overhead; this is a soft 10 ms target.
function modernTrackerRowPool.startupMeasure(now)
	local events = modernTrackerEvents;
	local start = events.ctStartupUnitTime;
	if start then
		local elapsed = now - start;
        if events.ctStartupPhase == "Objective text measurement" then
            -- The first measurements reserve the observed cold worst case.
            -- Batch only after several consistently cheap native samples.
            -- A slow measurement disables that relaxation for this startup.
            if elapsed > 0.45 then events.ctStartupFastMeasure = -1;
            elseif events.ctStartupFastMeasure ~= -1 then
                events.ctStartupFastMeasure = elapsed <= 0.20 and math.min(4, (events.ctStartupFastMeasure or 0) + 1) or 0;
            end
        end
		if elapsed > (module.startupPeakUnitMS or 0) then
			module.startupPeakUnitMS, module.startupPeakPhase = elapsed, events.ctStartupPhase or "Startup scheduler";
		end
		events.ctStartupUnitTime = now;
	end
end

function modernTrackerRowPool.startupCheckpoint(phase, force, scanCount)
	local events = modernTrackerEvents;
    -- A direct user action may drain a coroutine suspended at a checkpoint.
    -- Its saved local checkpoint references must become no-ops.
    if not events.ctStartupDeadline then return end
	local now = debugprofilestop();
	modernTrackerRowPool.startupMeasure(now);
	events.ctStartupPhase = phase;
    -- Keep cold UI allocation/read phases at the conservative 8.8 ms
    -- cutoff. Split inexpensive control setup from colder native calls
    -- and spend more of the existing budget on those known small steps.
    local deadline = events.ctStartupDeadline;
    if phase == "Objective text measurement" then
        deadline = deadline - (events.ctStartupFastMeasure == 4 and 0.52 or 0.65);
    elseif phase == "Quest title controls" then
        deadline = deadline + 0.15;
    elseif phase == "Quest disclosure control" then
        deadline = deadline - 0.40;
    elseif phase == "Fallback log scan" then
        -- Keep the sequential transaction intact. A large log may need
        -- most of a fresh callback; small logs retain the R15 cutoff.
        local reserve = scanCount and scanCount > 64 and math.min(8.8, scanCount * 0.04) or 0.45;
        deadline = deadline - reserve;
    elseif phase == "Quest title right icons" or phase == "Text styling and anchors" then
        -- A cold styling group or two right-hand icons may include
        -- multiple native textures and ScriptRegion input setup.
        deadline = deadline - 0.85;
    elseif phase == "Progress gradient texture" then
        -- Leave extra room for an expensive first native texture allocation.
        deadline = deadline - 2.0;
    elseif phase == "First quest preview" then
        -- The row is already completely measured. Publish it now only
        -- if the shared callback still has room for the native Show.
        -- Otherwise the original fresh-slice handoff is retained.
        deadline = deadline - 2.0;
        force = false;
    end
	if force or now >= deadline then coroutine.yield(); end
end

-- Startup elapsed time includes time when the client does not dispatch
-- OnUpdate. Record that independently of the actual Lua slice cost.
function modernTrackerRowPool.stopStartupTiming(events)
    if events.ctStartupLoadEvent then
        events:UnregisterEvent("LOADING_SCREEN_DISABLED");
        events.ctStartupLoadEvent = nil;
    end
    events.ctStartupLastTickMS, events.ctStartupLoadEndMS = nil, nil;
end

function modernTrackerRowPool.startupStep(immediate, callbackStart, measuredLayoutStart)
	local events = modernTrackerEvents;
	local thread = events.ctStartupThread;
	if events.ctStartupRunning then return end
	local layoutStart = not immediate and (measuredLayoutStart or debugprofilestop()) or nil;
    local sliceStart = layoutStart and (callbackStart or layoutStart);
	local reconcile = events.ctStartupPending == "reconcile";
	if not thread then
		events.ctStartupPending = nil;
		thread = coroutine.create(function(onlyIfChanged)
			updateModernTracker(onlyIfChanged);
			local frame = modernTracker;
			if module.ctStartupYield and frame and frame.ctTrackerWasCollapsed ~= nil
				and not events.ctTrackerDirty and not events.ctSectionDirty and not events.ctSelectionDirty then
				module.ctStartupYield("Quest item overlays");
				syncQuestItemButtons(true);
			end
			-- Reserve a fresh slice for the atomic first visibility commit.
			if module.ctStartupYield then module.ctStartupYield("Publish tracker", true); end
		end);
		events.ctStartupThread = thread;
		events.ctStartupPhase = "Initial tracker setup";
	end
	events.ctStartupRunning = true;
	if sliceStart then
		events.ctStartupUnitTime = layoutStart;
		events.ctStartupDeadline = sliceStart + 8.8;
		module.ctStartupYield = modernTrackerRowPool.startupCheckpoint;
	end
	if reconcile then events.ctStartupReconciled = (events.ctStartupReconciled or 0) + 1; end
	local ok, err = coroutine.resume(thread, reconcile);
	module.ctStartupYield = nil;
	events.ctStartupDeadline, events.ctStartupRunning = nil, nil;
	if not ok then
        modernTrackerRowPool.stopStartupTiming(events);
        events.ctStartupPreRead, events.ctStartupPreReadDirty = nil, nil;
        events.ctStartupThread = nil;
        events.ctStartupTicks, events.ctStartupSoundTicks, events.ctStartupStartMS = nil, nil, nil;
        if modernTracker then modernTracker.ctEarlyPreviewModels, modernTracker.ctStartupPinAttempted, modernTracker.ctStartupRepaint = nil, nil, nil; end
        if modernTracker and modernTracker.ctStartupPreview then
            modernTracker.ctStartupPreview, modernTracker.ctStartupPreviewY = nil, nil;
            modernTracker.title:SetText("Objectives");
            modernTracker:Hide();
            modernTracker.content:Show();
        end
        error(err, 0);
    end
	if coroutine.status(thread) ~= "dead" then return end
    if events.ctStartupPreReadDirty and not (modernTracker and modernTracker.ctTrackerRenderSnapshot) then
        events.ctTrackerDirty = true;
    end
    events.ctStartupPreRead, events.ctStartupPreReadDirty = nil, nil;
	local dirty = events.ctTrackerDirty or events.ctSectionDirty or events.ctSelectionDirty or events.ctTrackerForceLayout;
    -- Login bursts can arrive during the first reconciliation itself.
    -- Allow one additional sliced pass before publishing, never loop
    -- indefinitely if the client keeps invalidating its data.
    local frame = modernTracker;
    if frame then frame.ctEarlyPreviewModels, frame.ctStartupPinAttempted, frame.ctStartupRepaint = nil, nil, nil; end
	if not immediate and (events.ctStartupReconciled or 0) < 2 and dirty then
        -- Publish the first *complete*, reliable snapshot while later
        -- login events are reconciled. Keep it read-only; secure buttons
        -- and watchdogs still wait for the final atomic commit.
        if frame and frame.ctTrackerRenderSnapshot and frame.ctTrackerWasCollapsed ~= nil
            and not editLayout.isEditing() and not (hideTrackerInCombat and questItemInCombat()) then
            frame.ctStartupPreview = true;
            frame.title:SetText("Objectives...");
            frame.content:Show();
            frame:Show();
            if events.ctStartupStartMS and not module.startupVisibleMS then
                module.startupVisibleMS = math.max(0, debugprofilestop() - events.ctStartupStartMS);
                module.startupVisibleTick, module.startupPreviewKind = events.ctStartupTicks, "Complete snapshot";
            end
        end
		events.ctStartupThread = nil;
		events.ctStartupPending = "reconcile";
		return;
	end
    module.startupReconcilePasses = events.ctStartupReconciled or 0;
	events.ctStartupReconciled = nil;
    if frame and frame.ctStartupPreview then
        frame.ctStartupPreview, frame.ctStartupPreviewY = nil, nil;
        frame.title:SetText("Objectives");
        frame.content:Show();
    end
	if frame and frame.ctTrackerWasCollapsed ~= nil and not editLayout.isEditing()
		and not (hideTrackerInCombat and questItemInCombat()) then
		modernTrackerInitialized = true;
		frame:Show();
        if events.ctStartupStartMS and not module.startupVisibleMS then
            module.startupVisibleMS = math.max(0, debugprofilestop() - events.ctStartupStartMS);
            module.startupVisibleTick, module.startupPreviewKind = events.ctStartupTicks, "Complete snapshot";
        end
		events.ctStartupThread = nil;
		modernTrackerRowPool.syncQuestTimers(frame);
		if not dirty then syncQuestItemButtons(); end
		modernSelection.updateWatchdog(frame);
        if events.ctStartupStartMS then
            module.startupReadyMS = math.max(0, debugprofilestop() - events.ctStartupStartMS);
            module.startupTicks = events.ctStartupTicks;
            module.startupSoundTicks = events.ctStartupSoundTicks or 0;
        end
	elseif frame then
		-- The completed rows may have been built just as the editor or
		-- combat took over. Force a fresh layout when gameplay returns.
		frame.ctTrackerRenderSnapshot = nil;
	end
	events.ctStartupThread = nil;
	if dirty then events.ctTrackerDirty, events.ctImmediateData = true, true; end
	if sliceStart then modernTrackerRowPool.startupMeasure(debugprofilestop()); end
    modernTrackerRowPool.stopStartupTiming(events);
	events.ctStartupUnitTime, events.ctStartupPhase, events.ctStartupFastMeasure, events.ctStartupStartMS = nil, nil, nil, nil;
    events.ctStartupTicks, events.ctStartupSoundTicks = nil, nil;
    events.ctStartupFollowup = true;
	-- Free the startup driver; only scalar diagnostics survive.
	modernTrackerRowPool.startupStep, modernTrackerRowPool.startupCheckpoint, modernTrackerRowPool.startupMeasure = nil, nil, nil;
end

function module.scheduleTrackerStartupSound(step)
    if not trackerReady or type(debugprofilestop) ~= "function" then return false end
    module.ctStartupSoundStep = step;
    modernTrackerEvents:Show();
    return true;
end

modernTrackerEvents:SetScript("OnUpdate", function(self, elapsed)
	if not trackerReady then self:Hide(); return end
    if nativeSuppression.worldReady and (self.ctStartupPending or self.ctStartupThread) then
        local now = debugprofilestop();
        self.ctStartupTicks = (self.ctStartupTicks or 0) + 1;
        if self.ctStartupTicks == 2 and self.ctStartupLastTickMS then
            -- A first-callback Show can precede a long client stall.
            -- Keep that interval observable even after a useful preview.
            module.startupFirstGapMS = now - self.ctStartupLastTickMS;
        end
        if not module.startupVisibleMS then
            if not self.ctStartupStartMS then
                self.ctStartupStartMS = now;
                if self.ctStartupLoadEndMS then
                    module.startupLoadingOffsetMS = self.ctStartupLoadEndMS - now;
                    self.ctStartupLoadEndMS = nil;
                end
            end
            if self.ctStartupLastTickMS then
                local gap = now - self.ctStartupLastTickMS;
                if gap > (module.startupGapMS or 0) then
                    module.startupGapMS, module.startupGapTick = gap, self.ctStartupTicks;
                    module.startupGapPhase = self.ctStartupTicks == 2 and self.ctStartupPhase
                        or module.ctStartupSoundStep and "Sound baseline" or self.ctStartupPhase or "Startup scheduler";
                end
            end
            self.ctStartupLastTickMS = now;
        else
            self.ctStartupLastTickMS = nil;
        end
        if not questItemInCombat() and not editLayout.isEditing() then
            -- First attempt the reliable visual preview. Sound and layout
            -- share the same deadline; finish silent baselines before
            -- resuming the full layout on subsequent callbacks.
            local deadline = now + 8.8;
            local layoutStart = module.ctStartupSoundStep and self.ctStartupTicks == 1 and debugprofilestop();
            local previewFirst = layoutStart and layoutStart < deadline - 1.2;
            if previewFirst then modernTrackerRowPool.startupStep(false, now, layoutStart); end
            if module.ctStartupSoundStep and (not previewFirst or debugprofilestop() < deadline - 0.45) then
                self.ctStartupSoundTicks = (self.ctStartupSoundTicks or 0) + 1;
                local completed = module.ctStartupSoundStep(deadline);
                if completed and module.ctStartupSoundStep and debugprofilestop() < deadline - 0.45 then
                    module.ctStartupSoundStep(deadline);
                end
            end
            -- Reserve time for beginning/resuming the layout before its
            -- first checkpoint. If sound used the budget, wait a frame.
            if not previewFirst and not module.ctStartupSoundStep then
                local layoutStart = debugprofilestop();
                if layoutStart < deadline - 1.2 then modernTrackerRowPool.startupStep(false, now, layoutStart); end
            end
            local spent = debugprofilestop() - now;
            if spent > (module.startupPeakSliceMS or 0) then module.startupPeakSliceMS = spent; end
            return;
        end
    end
    if module.ctStartupSoundStep then
        module.ctStartupSoundStep();
        return;
    end
	if self.ctStartupPending or self.ctStartupThread then
		if not nativeSuppression.worldReady then return end
		-- Finish immediately if a lifecycle transition needs the shared
		-- pools; secure item operations still obey the existing lockdown guards.
		modernTrackerRowPool.startupStep(questItemInCombat() or editLayout.isEditing());
		return;
	end
    local startupFollowup = self.ctStartupFollowup and debugprofilestop();
	-- A lifecycle layout used to run before this suppression pass. Preserve
	-- that order for a queued urgent refresh, so native geometry is sampled
	-- while the newly initialized Objectives frame still has its rectangle.
	local deferNative = nativeSuppression.pending and self.ctImmediateData and self.ctTrackerDirty;
	if not deferNative then nativeSuppression.apply(); end
	if editLayout.heightCommit then editLayout.commitHeightControl(); end
	if editLayout.editorDirty and not editLayout.hasEditorSampler() then editLayout.refreshEditor(); end
	modernSelection.processPendingAutoTrackQuest(elapsed);
	local hiddenPoll = modernSelection.needsHiddenPoll();
	local hiddenSleeping = modernSelection.scheduleHiddenPoll(self, hiddenPoll);
	if hiddenPoll and not hiddenSleeping then
		hiddenTrackingElapsed = hiddenTrackingElapsed + elapsed;
		if hiddenTrackingElapsed >= modernSelection.pollInterval() then hiddenTrackingElapsed = 0; syncModernTrackedQuest(); end
	else hiddenTrackingElapsed = 0; end
	if (editLayout.dirty or editLayout.paused) and editLayout.canApply() then
		local heightChanged, moved = editLayout.refresh(modernTracker);
		if heightChanged or editLayout.paused then
			self.ctTrackerDirty = true;
			self.ctTrackerForceLayout = true;
		elseif moved then
			syncQuestItemButtons();
		end
	end
	if editLayout.profileHeight then editLayout.commitProfileHeight(); end
	if self.ctSelectionDirty then
		self.ctSelectionDirty = nil;
		if not editLayout.isEditing() and not (hideTrackerInCombat and isModernCombatActive()) then
			-- An actual selection change relayouts immediately. Repeated
			-- notifications for the same selection cannot bypass the budget.
			syncModernTrackedQuest();
			modernSelection.updateWatchdog(modernTracker);
		end
	end
	-- Coalesce quest-log and bag bursts into one bounded data refresh.
	-- Run after pending auto-track and hidden pin checks: either can
	-- perform an immediate refresh and consume the same dirty flag.
	if (self.ctTrackerDirty or self.ctSectionDirty) and modernTrackerRowPool.canFlushData(self) then
        self.ctStartupFollowup = nil;
		updateModernTracker(true, not self.ctTrackerDirty);
		updateModernCombatVisibility();
	end
	if deferNative then nativeSuppression.apply(); end
    if not self.ctTrackerDirty and not self.ctSectionDirty then self.ctStartupFollowup = nil; end
	if editLayout.heightPreviewDirty then editLayout.refreshHeightPreview(); end
	if self.ctBackdropDirty then
		self.ctBackdropDirty = false;
		applyModernTrackerBackdrop();
	end
	if not self.ctSelectionDirty and not self.ctBackdropDirty and not modernSelection.canProcessPendingAutoTrackQuest()
		and not ((editLayout.dirty or editLayout.paused) and editLayout.canApply())
		and not editLayout.heightCommit and not (editLayout.editorDirty and not editLayout.hasEditorSampler()) and not editLayout.heightPreviewDirty
		and not (editLayout.profileHeight and editLayout.canApply())
		and not (nativeSuppression.pending and nativeSuppression.canApply())
		and (hiddenSleeping or not modernSelection.needsHiddenPoll()) then
		if (not self.ctTrackerDirty and not self.ctSectionDirty) or modernTrackerRowPool.sleepForData(self) then self:Hide(); end
	end
    if startupFollowup then
        local elapsed = debugprofilestop() - startupFollowup;
        if elapsed > (module.startupFollowupMS or 0) then module.startupFollowupMS = elapsed; end
    end
end);
modernTrackerEvents:Hide(); -- Hidden event receivers still receive WoW events.
registerTrackerEvent(modernTrackerEvents, "PLAYER_LOGIN");
registerTrackerEvent(modernTrackerEvents, "PLAYER_LOGOUT");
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
registerTrackerEvent(modernTrackerEvents, "EDIT_MODE_LAYOUTS_UPDATED");
registerTrackerEvent(modernTrackerEvents, "UI_SCALE_CHANGED");
registerTrackerEvent(modernTrackerEvents, "DISPLAY_SIZE_CHANGED");
-- Register only the confirmed event name, never the obsolete
-- SUPER_TRACKED_QUEST_CHANGED. Unsupported clients keep rapid polling.
if trackerAPIValue(C_EventUtils and C_EventUtils.IsEventValid, "SUPER_TRACKING_CHANGED") == true then
	modernSelection.eventTracking = registerTrackerEvent(modernTrackerEvents, "SUPER_TRACKING_CHANGED");
end
function module.queueTrackerSectionsUpdate(alsoQuests)
	if trackerReady then
		modernTrackerEvents.ctSectionDirty = true;
		if alsoQuests then modernTrackerEvents.ctTrackerDirty = true; end
		if not modernTrackerEvents.ctDataWake then modernTrackerEvents:Show(); end
	end
end

function module.registerTrackerSectionEvents(events)
	module.ctSectionOnlyEvents = {};
	local existing = {QUEST_LOG_UPDATE=true, QUEST_WATCH_UPDATE=true, QUEST_WATCH_LIST_CHANGED=true,
		QUEST_ACCEPTED=true, QUEST_REMOVED=true, BAG_UPDATE_DELAYED=true};
	for event in pairs(events) do
		if not existing[event] then
			module.ctSectionOnlyEvents[event] = registerTrackerEvent(modernTrackerEvents, event);
		end
	end
end

modernTrackerEvents:SetScript("OnEvent", function(self, event, addonName, watchAdded, ...)
    if event == "LOADING_SCREEN_DISABLED" then
        if self.ctStartupLoadEvent then
            local now = debugprofilestop();
            self:UnregisterEvent(event);
            self.ctStartupLoadEvent = nil;
            if self.ctStartupStartMS then module.startupLoadingOffsetMS = now - self.ctStartupStartMS;
            else self.ctStartupLoadEndMS = now; end
        end
        return;
    end
	if event == "PLAYER_ENTERING_WORLD" then nativeSuppression.worldReady = true; end
	if not trackerReady then return end
	if event == "PLAYER_LOGOUT" then
		-- Reconcile a final native selection if logout beats its queued event.
		-- No layout, native setter, or extra timer is used here.
		getModernSuperTrackedQuestID();
		return;
	end
	if event == "PLAYER_ENTERING_WORLD" then modernSelection.loadSaved(); end
	if event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" or event == "ZONE_CHANGED"
		or event == "ZONE_CHANGED_INDOORS" or event == "QUEST_POI_UPDATE" or event == "QUEST_DATA_LOAD_RESULT" then
		modernTrackerRowPool.zoneMetadata = nil;
	end
	if event == "SUPER_TRACKING_CHANGED" then
		-- The next frame observes the actual selection, not event payload.
		-- Hidden combat and Edit Mode will reconcile when gameplay resumes.
		if not (hideTrackerInCombat and isModernCombatActive()) and not editLayout.isEditing() then
			self.ctSelectionDirty = true;
			self:Show();
		end
		return;
	end
	if module.TrackerSections then
		local changed = module.TrackerSections.invalidate(event, addonName, watchAdded, ...);
		if module.ctSectionOnlyEvents and module.ctSectionOnlyEvents[event] then
			if changed and (not (hideTrackerInCombat and isModernCombatActive())
				or module.TrackerSections.isCombatEvent(event)) then
				-- Task progress belongs to the world/bonus feed. Reuse ordinary
				-- quests only after a reliable task read and unchanged membership.
				-- Data loads, POI changes and completion may affect ordinary quests.
				if event == "TASK_PROGRESS_UPDATE" or event == "QUESTTASK_UPDATE" then self.ctTaskDirty = true end
				module.queueTrackerSectionsUpdate(event == "QUEST_DATA_LOAD_RESULT"
					or event == "QUEST_POI_UPDATE" or event == "WORLD_QUEST_COMPLETED_BY_SPELL");
			end
			return;
		end
	end
	if event == "ADDON_LOADED" and (not isPublicValue(addonName) or addonName ~= "Blizzard_ObjectiveTracker") then return end
	if event == "EDIT_MODE_LAYOUTS_UPDATED" or event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
		if self.ctStartupThread or self.ctStartupPending then
			self.ctTrackerDirty, self.ctTrackerForceLayout = true, true;
		end
		editLayout.editorSpec, editLayout.editorSpecNative = nil, nil;
		if event == "EDIT_MODE_LAYOUTS_UPDATED" and not nativeSuppression.active then nativeSuppression.request(); end
		editLayout.cancelHeightGesture();
		editLayout.cancelDrag();
		editLayout.request();
		return;
	end
	if event == "PLAYER_LOGIN" or event == "PLAYER_ENTERING_WORLD" or event == "ADDON_LOADED" then
		nativeSuppression.request();
		editLayout.request();
	end
	if (event == "QUEST_ACCEPTED" or event == "QUEST_REMOVED") and trackerMapID(addonName) then
		modernQuestCollapsed[addonName] = nil;
	end
	if event == "QUEST_ACCEPTED" then
		nativeSuppression.handleQuestEvent(event, addonName);
		autoTrackAcceptedQuest(addonName);
	elseif event == "ZONE_CHANGED" or event == "ZONE_CHANGED_NEW_AREA" then
		nativeSuppression.handleQuestEvent(event);
	end
	module.ctQuestReadBatch = nil;
	if event == "QUEST_LOG_UPDATE" or event == "BAG_UPDATE_DELAYED" or event == "QUEST_WATCH_UPDATE" then
        -- Before the first live data sample these passive notifications
        -- are already covered by that sample. If it is unreadable, the
        -- startup commit promotes the deferred flag to a real retry.
        if self.ctStartupPreRead then self.ctStartupPreReadDirty = true;
        else self.ctTrackerDirty = true; end
		-- A quest-log update can make an accepted quest available early.
		-- Request an immediate retry on the next existing OnUpdate,
		-- not once per event in the burst.
		if event == "QUEST_LOG_UPDATE" and modernSelection.pendingAutoTrackQuestID then
			modernSelection.pendingAutoTrackElapsed = 0.20;
		end
		if not self.ctDataWake or modernSelection.canProcessPendingAutoTrackQuest() then self:Show(); end
		return;
	end
	self:Show();
	local zoneEvent = event == "ZONE_CHANGED" or event == "ZONE_CHANGED_NEW_AREA" or event == "ZONE_CHANGED_INDOORS";
	if zoneEvent then
		observeModernTrackingZone();
		if event == "ZONE_CHANGED_NEW_AREA" then beginModernZonePinHold(); end
		if not sortModernQuestsByZone then
			if pinModernTrackedQuest and modernTracker and not isModernCombatActive() then syncModernTrackedQuest(); end
			if module.TrackerSections then module.queueTrackerSectionsUpdate(); end
			return;
		end
	elseif event == "PLAYER_ENTERING_WORLD" and modernTrackerInitialized then
		beginModernZonePinHold();
	elseif trackerMapID(addonName) then
		if event == "QUEST_REMOVED" or (event == "QUEST_WATCH_LIST_CHANGED" and isPublicValue(watchAdded) and watchAdded == false) then
			if addonName == modernSelection.id or addonName == modernSelection.startupID
				or (modernSelection.recent and addonName == modernSelection.recent.id)
				or (modernZonePin and addonName == modernZonePin.id)
				or (modernSelection.savedKey and type(CT_TrackerTrackedQuests) == "table"
					and CT_TrackerTrackedQuests[modernSelection.savedKey] == addonName) then releaseModernSelection(addonName, true); end
		elseif event == "QUEST_WATCH_LIST_CHANGED" and isPublicValue(watchAdded) and watchAdded == true
			and not modernSelection.startupID
			and not (modernSelection.loginUntil and trackingTime() <= modernSelection.loginUntil
				and (not modernSelection.loginWatches or modernSelection.loginWatches[addonName])) then
			-- Ignore duplicate watch notifications for the restored login
			-- snapshot; a genuinely new watch can still become the pin.
			modernSelection.cancelStartup();
			-- Clicking Track on the World Map / Quest Log adds a quest watch.
			-- Treat that explicit watch action as the user's tracked-quest
			-- choice so the replacement tracker pins the same quest.
			modernSelection.released = nil;
			modernZonePin = nil;
			modernSelection.id = addonName;
			modernSelection.save(addonName);
			modernSelection.recent = nil;
			modernSelection.hint = nil;
			modernSelection.zoneUntil = nil;
			modernSelection.selectQuestForMap(addonName);
			-- The common refresh below lays out the newly pinned quest once.
		end
	end
	if event == "PLAYER_REGEN_DISABLED" then
        modernTrackerRowPool.hideNativeIconTooltip();
		-- The event is authoritative, even if InCombatLockdown has not yet
		-- changed at this callback boundary.
		modernCombatActive = true;
		if hideTrackerInCombat and (self.ctStartupPending or self.ctStartupThread) and not combatVisibilityCaptured then
			-- The cold tracker was deliberately hidden, not user-hidden.
			trackerWasShownBeforeCombat, combatVisibilityCaptured = true, true;
		end
		if self.ctStartupThread or self.ctStartupPending == "reconcile" then modernTrackerRowPool.startupStep(true); end
        modernTrackerRowPool.stopStartupTiming(self);
		self.ctStartupPending, self.ctStartupStartMS = nil, nil;
        self.ctStartupTicks, self.ctStartupSoundTicks = nil, nil;
		modernSelection.scheduleHiddenPoll(self, false);
		editLayout.cancelHeightGesture();
		editLayout.syncHeightControl(modernTracker, editLayout.geometry);
		editLayout.cancelDrag();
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
				modernTrackerRowPool.refreshCombatDocks();
			end
		end
	elseif event == "PLAYER_REGEN_ENABLED" then
		modernCombatActive = false;
		if self.ctStartupThread or self.ctStartupPending == "reconcile" then modernTrackerRowPool.startupStep(true); end
        modernTrackerRowPool.stopStartupTiming(self);
		self.ctStartupPending, self.ctStartupStartMS = nil, nil;
        self.ctStartupTicks, self.ctStartupSoundTicks = nil, nil;
		if editLayout.isEditing() then
			nativeSuppression.restore();
			editLayout.applyNativeClamp();
			editLayout.request();
		else
			editLayout.restoreNativeClamp();
			nativeSuppression.request();
		end
		if editLayout.pendingUpward ~= nil then
			growModernTrackerUpward = editLayout.pendingUpward;
			editLayout.pendingUpward = nil;
		end
		editLayout.request();
		hideCombatProgressDock();
		modernTrackerRowPool.hideCombatActivities();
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
		-- Native selection, watch and zone state above remains synchronous.
		-- Coalesce their visual/log refresh with the existing data flags:
		-- acceptance, watch-list, quest-log and zone notifications commonly
		-- arrive together. Urgent data bypasses the passive refresh budget
		-- and is consumed on the next OnUpdate, never by a new timer.
		local lifecycle = event == "PLAYER_LOGIN" or event == "PLAYER_ENTERING_WORLD" or event == "ADDON_LOADED";
		if lifecycle then self.ctBackdropDirty = true; end
		self.ctTrackerDirty = true;
		self.ctImmediateData = true;
	end
end);


-- Independent CT_Tracker settings and initialization.
-- Keep the option keys to migrate existing profiles without changing values.
local trackerOptions = {
    ["questLevels"] = setQuestLevels,
    ["watchframeModernWidth"] = module.watchframeModernWidth,
    ["watchframeModernHeight"] = module.watchframeModernHeight,
    ["watchframeModernHeightOverride"] = module.watchframeModernHeightOverride,
    ["watchframeQuestTextPadding"] = module.watchframeQuestTextPadding,
    ["watchframeZoneTextSize"] = module.watchframeZoneTextSize,
    ["watchframeSubsectionHeaderTextSize"] = module.watchframeSubsectionHeaderTextSize,
    ["watchframeQuestTitleTextSize"] = module.watchframeQuestTitleTextSize,
    ["watchframeNativeIconSize"] = module.watchframeNativeIconSize,
    ["watchframeObjectiveTextSize"] = module.watchframeObjectiveTextSize,
    ["watchframeZoneTextColor"] = module.watchframeZoneTextColor,
    ["watchframeSubsectionHeaderTextColor"] = module.watchframeSubsectionHeaderTextColor,
    ["watchframeQuestTitleTextColor"] = module.watchframeQuestTitleTextColor,
    ["watchframeObjectiveTextColor"] = module.watchframeObjectiveTextColor,
    ["watchframeObjectiveBulletSize"] = module.watchframeObjectiveBulletSize,
    ["watchframeObjectiveBulletGradient"] = module.watchframeObjectiveBulletGradient,
    ["watchframeProgressBarGradient"] = module.watchframeProgressBarGradient,
    ["watchframeQuestLevelGradient"] = module.watchframeQuestLevelGradient,
    ["watchframeDividerSize"] = module.watchframeDividerSize,
    ["watchframeDividerGradient"] = module.watchframeDividerGradient,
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

for _, prefix in ipairs({"watchframeQuestLevelCustomColor", "watchframeObjectiveBulletCustomColor", "watchframeProgressBarCustomColor", "watchframeDividerCustomColor"}) do
    for i = 1, 4 do
        local key = prefix .. i;
        trackerOptions[key] = module[key];
    end
end

-- Move only modern tracker settings from old combined CT_Core profiles.
-- Core's original questLevels is independent: copy it only when a profile
-- actually has legacy tracker settings, and never consume the Core value.
-- Existing standalone values (including false) always win.
function module:migrateCoreTrackerOptions()
    local source, destination = _G.CT_CoreOptions, self.options;
    if type(source) ~= "table" or type(destination) ~= "table" or source == destination then return end
    -- Build the migration key list once per migration, rather than making
    -- a fresh closure and walking two option tables for every profile.
    local keys = {"watchframeModernBackdrop", "watchframeSoundObjectiveChanged",
        "watchframeSoundObjectiveComplete", "watchframeSoundQuestComplete", "watchframeSoundQuestStarter"};
    for option in pairs(trackerOptions) do
        if option ~= "questLevels" then keys[#keys+1] = option; end
    end
    for key, oldProfile in pairs(source) do
        if type(key) == "string" and key:find("CHAR-", 1, true) == 1 and type(oldProfile) == "table" then
            local profile = destination[key];
            local migrated = false;
            for i = 1, #keys do
                local option = keys[i];
                local value = oldProfile[option];
                if value ~= nil then
                    if type(profile) ~= "table" then profile = {}; destination[key] = profile; end
                    if profile[option] == nil then profile[option] = value; end
                    oldProfile[option] = nil;
                    migrated = true;
                end
            end
            if migrated and profile.questLevels == nil then profile.questLevels = oldProfile.questLevels; end
        end
    end
end

function module:init()
    local started = type(debugprofilestop) == "function" and debugprofilestop();
    self:migrateCoreTrackerOptions();
    -- Before this option existed, zone size controlled both heading types.
    -- Seed missing subsection sizes in existing profiles without overwriting
    -- explicit values. Seed the current profile even at the default so later
    -- changes to zone size remain independent across reloads.
    for key, profile in pairs(self.options or {}) do
        if type(key) == "string" and key:match("^CHAR%-") and type(profile) == "table" then
            -- Preserve saved independent icon preferences. Profiles without
            -- one use the current default, independent of quest title size.
            local iconSize = profile.watchframeNativeIconSize;
            if type(iconSize) ~= "number" or not (iconSize >= 18 and iconSize <= 48 and iconSize % 1 == 0) then
                profile.watchframeNativeIconSize = module.normalizeTrackerElementSize(iconSize, 28, 18, 48);
            end
            if profile.watchframeSubsectionHeaderTextSize == nil then
                local size = tonumber(profile.watchframeZoneTextSize);
                if size or profile == self.charOptions then
                    if not size or size ~= size then size = 12 end
                    profile.watchframeSubsectionHeaderTextSize = math.floor(math.max(8, math.min(32, size)) + 0.5);
                end
            end
        end
    end
    if self.migrateNativeSoundChoices then self:migrateNativeSoundChoices(); end
    if started then self.startupInitMigrationMS = debugprofilestop() - started; end
    self:trackerInit();
    if started then self.startupInitMS = debugprofilestop() - started; end
end

function module:update(option, value, interactive)
    self:trackerUpdate(option, value, interactive);
end

editLayout.optionValues = {};
function editLayout.recordOption(option, value)
    local previous = editLayout.optionValues[option];
    if type(value) == "table" then
        local r, g, b, a = value[1] or value.r, value[2] or value.g, value[3] or value.b, value[4] or value.a;
        if type(previous) == "table" then
            -- The picker mutates its own option table; this is our detached comparison snapshot.
            if previous[1] == r and previous[2] == g and previous[3] == b and previous[4] == a then return false end
            previous[1], previous[2], previous[3], previous[4] = r, g, b, a;
        else editLayout.optionValues[option] = {r, g, b, a}; end
        return true;
    end
    if previous == value then return false end
    editLayout.optionValues[option] = value;
    return true;
end

function module:trackerInit()
    if trackerReady then return end
    local started = type(debugprofilestop) == "function" and debugprofilestop();
    self.migrateModernTrackerBackdrop();
    local mask = self:getOption("sectionCollapseMask");
    if type(mask) == "number" and mask >= 0 and mask <= 1023 and mask == math.floor(mask) then
        -- World and Traveler's Log retain their existing collapse bits.
        -- The merged bonus, recipe and Endeavor controls no longer exist.
        local migrated = mask - math.floor(mask / 2) % 2 * 2
            - math.floor(mask / 64) % 2 * 64 - math.floor(mask / 512) % 2 * 512;
        modernTrackerRowPool.sectionMask = migrated;
        if migrated ~= mask then self:setOption("sectionCollapseMask", migrated ~= 0 and migrated or nil, false); end
    end
    for option, setter in pairs(trackerOptions) do
        local value = self:getOption(option);
        editLayout.recordOption(option, value);
        setter(value);
    end
    if started then self.startupInitOptionsMS = debugprofilestop() - started; end
    trackerReady = true;
    if trackerAPIValue(IsLoggedIn) == true then nativeSuppression.worldReady = true; end
    modernSelection.loadSaved();
    editLayout.install();
    if type(debugprofilestop) == "function" and type(coroutine) == "table"
        and type(coroutine.create) == "function" and type(coroutine.resume) == "function"
        and type(coroutine.yield) == "function" and type(coroutine.status) == "function"
        and (nativeSuppression.worldReady or type(IsLoggedIn) == "function")
        and not questItemInCombat() and not editLayout.isEditing() then
        modernTrackerEvents.ctStartupPending = true;
        if type(modernTrackerEvents.UnregisterEvent) == "function" then
            modernTrackerEvents.ctStartupLoadEvent = registerTrackerEvent(modernTrackerEvents, "LOADING_SCREEN_DISABLED") or nil;
        end
        nativeSuppression.starting = true;
        modernTrackerEvents:Show();
    else
        updateModernTracker();
        modernTrackerRowPool.startupStep, modernTrackerRowPool.startupCheckpoint, modernTrackerRowPool.startupMeasure = nil, nil, nil;
    end
    nativeSuppression.request();
end

function module:trackerUpdate(option, value, interactive)
    local setter = trackerOptions[option];
    if setter and trackerReady then
        -- An explicit edit cannot change geometry or style mid-layout.
        if modernTrackerEvents.ctStartupThread or modernTrackerEvents.ctStartupPending == "reconcile" then modernTrackerRowPool.startupStep(true); end
        local changed = editLayout.recordOption(option, value);
        self.ctInteractiveOption = interactive;
        setter(value);
        self.ctInteractiveOption = nil;
        local bridge = CT_Library.TrackerProfiles;
        if changed and bridge and bridge.OptionChanged then bridge.OptionChanged(); end
    end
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
-- Static descriptions in option order; keep lines readable without a separate guide.
local tips = {
	watchframeModernWidth = { "Tracker width#1:0.82:0",
		"Adjust the width of the tracker from 180 to 600.",
		"Wider settings reduce text wrapping." };
	watchframeModernHeight = { "Tracker height#1:0.82:0",
		"Adjust the tracker's maximum height (up to " .. module._modernTrackerMaxHeight .. ").",
		"Native height steps can be saved to a custom Edit Mode layout.",
		"Other heights apply only to CT_Tracker.",
		"Unavailable while in combat or editing the layout." };
	watchframeQuestTextPadding = { "Quest padding#1:0.82:0",
		"Adjust the spacing between quest titles and objective lines.",
		"Use smaller values for a tighter tracker." };
	watchframeZoneTextSize = { "Zone#1:0.82:0",
		"Adjust the font size of quest zone headings." };
	watchframeSubsectionHeaderTextSize = { "Subsection header#1:0.82:0",
		"Adjust the font size of section headings such as Campaign,",
		"Quests, World Quests and Achievements." };
	watchframeQuestTitleTextSize = { "Quest title#1:0.82:0",
		"Adjust the font size of quest and activity titles.",
		"Objective text and icon sizes are controlled separately." };
	watchframeNativeIconSize = { "Quest icon#1:0.82:0",
		"Adjust the left quest badge from 18 to 48 pixels (default: 28).",
		"Right-side quest markers remain 24 pixels.",
		"World quest and instance type icons remain 28 pixels." };
	watchframeObjectiveTextSize = { "Objective#1:0.82:0",
		"Adjust the font size of objective descriptions and progress text." };
	watchframeObjectiveBulletSize = { "Objective bullet#1:0.82:0",
		"Adjust the size of the round objective progress markers.",
		"Bullet color and objective text size are independent." };
	watchframeObjectiveBulletGradient = { "Objective bullet color#1:0.82:0",
		"Default: White for incomplete objectives, green for completed.",
		"Gradient: Changes from red to yellow to green as progress increases.",
		"Custom Gradient: Blends the four chosen colors by completion." };
	watchframeProgressBarGradient = { "Progress bar color#1:0.82:0",
		"Default: Gold until complete, then green.",
		"Gradient: Changes the entire fill from red to yellow to green.",
		"Custom Gradient: A continuous four-color blend from left to right.",
		"The fill length represents the current amount of progress." };
	watchframeDividerSize = { "Subsection divider#1:0.82:0",
		"Adjust subsection divider thickness from 1 to 24 pixels.",
		"Section expand/collapse buttons increase above 18 pixels." };
	watchframeDividerGradient = { "Subsection divider color#1:0.82:0",
		"Default: Solid gold.",
		"Gradient: Red, yellow and green across the divider.",
		"Custom Gradient: A continuous blend of the four chosen colors.",
		"Thin lines between zones are not affected." };
	watchframeModernBackground = { "Tracker background#1:0.82:0",
		"Choose the texture or style behind the tracker.",
		"Solid uses the selected background color." };
	watchframeModernBackdropOpacity = { "Backdrop opacity#1:0.82:0",
		"Control how transparent the tracker background is.",
		"0% is transparent; 100% is fully opaque.",
		"Quest text, icons and controls are unaffected." };
	watchframeModernHideBorder = { "Tracker border#1:0.82:0",
		"Choose whether the outline around the tracker is visible.",
		"The background remains unchanged." };
	watchframeGrowUpward = { "Tracker direction#1:0.82:0",
		"Downward: Anchor the top and extend the tracker below it.",
		"Upward: Anchor the bottom and extend the tracker above it." };
	watchframeQuestItemSide = { "Quest item position#1:0.82:0",
		"Choose the left or right side for usable quest item buttons." };
	watchframeShowQuestDisclosure = { "Individual quest expand/collapse buttons#1:0.82:0",
		"Display a plus/minus button next to each quest.",
		"Use it to expand or hide that quest's objectives." };
	watchframeShowCollapseQuests = { "Collapse quests checkbox#1:0.82:0",
		"Display the checkbox that collapses all quest objectives.",
		"Clear the checkbox to show the objectives again." };
	watchframeCollapseResizeMode = { "Collapsed tracker height#1:0.82:0",
		"Default: Follow normal tracker height behavior.",
		"Grow / Shrink: Resize to fit visible content when collapsed.",
		"Keep Height: Retain the expanded height when collapsing." };
	watchframeShowTrackerToggle = { "Whole-tracker expand/collapse button#1:0.82:0",
		"Display the plus/minus button beside Objectives.",
		"Left-click to collapse or expand the tracker window.",
		"Right-click to collapse or expand all subsections." };
	watchframeShowQuestControlTooltip = { "Quest control tooltip#1:0.82:0",
		"Show mouse-button instructions when hovering over tracker entries.",
		"Options-panel tooltips remain available." };
	watchframeSortByZone = { "Sort by zone#1:0.82:0",
		"Enabled: Group quests by zone, with your current zone first.",
		"Other zones are sorted alphabetically.",
		"Disabled: Display quests in quest log order." };
	watchframePinTrackedQuest = { "Tracked quest first (nearest title bar)#1:0.82:0",
		"Place the selected navigation quest in the Tracked Quest section.",
		"The position follows the tracker growth direction." };
	watchframeAutoTrackNewestAcceptedQuest = { "Auto-track most recently accepted quest#1:0.82:0",
		"Select newly accepted quests for navigation automatically.",
		"With Tracked quest first enabled, the new quest is pinned." };
	watchframeModernLocked = { "Tracker movement#1:0.82:0",
		"Unlocked: Drag the tracker to a new position.",
		"Locked: Prevent accidental dragging." };
	watchframeModernClamped = { "Tracker screen clamping#1:0.82:0",
		"Enabled: Keep the tracker within the screen edges.",
		"Disabled: Allow the tracker to be moved beyond the screen." };
	watchframeSoundObjectiveChanged = { "Objective changed sound#1:0.82:0",
		"Choose a sound for an increase in objective progress.",
		"Off disables the notification." };
	watchframeSoundObjectiveComplete = { "Objective complete sound#1:0.82:0",
		"Choose a sound for completing an individual objective.",
		"Off disables the notification." };
	watchframeSoundQuestComplete = { "Quest completion sound#1:0.82:0",
		"Choose a sound for a quest becoming ready to turn in or completed.",
		"Off disables the notification." };
	watchframeSoundQuestStarter = { "Quest-starting item sound#1:0.82:0",
		"Choose a sound for obtaining an item that starts a quest.",
		"Off disables the notification." };
	watchframeHideInCombat = { "Tracker during combat#1:0.82:0",
		"Show: Keep the normal tracker visible in combat.",
		"Hide: Hide the window but retain quest items and progress bars.",
		"Active dungeons, raids, delves, scenarios, Mythic+ and Prey,",
		"world quests and bonus objectives also remain at its anchor.",
		"The normal tracker is restored after combat." };
	questLevels = { "Quest levels (difficulty color)#1:0.82:0",
		"Show the quest level before its title.",
		"The level color indicates relative quest difficulty." };
	watchframeQuestLevelGradient = { "Quest level color#1:0.82:0",
		"Default: Original difficulty color tiers.",
		"Gradient: Smooth green-to-yellow-to-red difficulty colors.",
		"Custom Gradient: Four selected colors from easiest to hardest." };
};

-- Attach only to labeled numeric and choice controls. Color swatches,
-- color reset buttons, gradient previews and sound speakers are excluded.
-- Retain native scripts rather than replacing control behavior.
local function hideTrackerOptionTooltip(self)
	if module._trackerOptionTooltipOwner == self then
		module._trackerOptionTooltipOwner = nil;
		if GameTooltip then GameTooltip:Hide(); end
	end
end
local function showTrackerOptionTooltip(self)
	if not module.displayTooltip or (self.ctTrackerNumberText and self:HasFocus()) then return end
	module._trackerOptionTooltipOwner = self;
	module:displayTooltip(self, self.ctTrackerOptionTooltip, "CT_ABOVEBELOW", 0, 0, CTCONTROLPANEL);
end
local function attachTrackerOptionTooltip(frame, tip)
	if not frame or not frame.HookScript or not tip then return end
	frame.ctTrackerOptionTooltip = tip;
	if frame.ctTrackerOptionTooltipHooked then return end
	frame.ctTrackerOptionTooltipHooked = true;
	if frame.EnableMouse then frame:EnableMouse(true); end
	frame:HookScript("OnEnter", showTrackerOptionTooltip);
	frame:HookScript("OnLeave", hideTrackerOptionTooltip);
	frame:HookScript("OnHide", hideTrackerOptionTooltip);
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

-- Every numeric tracker control uses the same inline edit box. The library
-- still owns ordinary option writes, and the dedicated height script still
-- owns native layout/preview/commit handling. Nothing runs while idle.
local function trackerSliderStep(slider, value)
	local low, high = slider:GetMinMaxValues();
	local step = slider:GetValueStep();
	value = math.max(low, math.min(high, value));
	return math.max(low, math.min(high, math.floor(value / step + 0.5) * step));
end

local function restoreSliderNumber(box)
	local value = box.ctTrackerNumberText;
	if value and box:GetText() ~= value then box:SetText(value); end
end

local function syncSliderNumber(slider, value, enabled)
	local box = slider.ctTrackerNumberBox;
	local changed = box.ctTrackerNumberValue ~= value or not box.ctTrackerNumberText;
	if not changed and box.ctTrackerNumberEnabled == enabled then return end
	if changed then
		box.ctTrackerNumberValue = value;
		box.ctTrackerNumberText = value and (string.format("%.2f", value):gsub("0+$", ""):gsub("%.$", "")) or "N/A";
	end
	if box.ctTrackerNumberEnabled ~= enabled then
		box.ctTrackerNumberEnabled = enabled;
		if enabled then
			box:Enable();
		else
			box:ClearFocus();
			box:Disable();
		end
	end
	if not box:HasFocus() then restoreSliderNumber(box); end
end

local function refreshSliderNumber(slider, value)
	syncSliderNumber(slider, trackerSliderStep(slider, value or slider:GetValue()), slider:IsEnabled());
end

local function addTrackerSliderNumber(slider, isHeight)
	local original = slider.title or slider.Text;
	local prefix, suffix = slider.titleText:match("^(.-)<value>(.*)$");
	prefix = prefix:gsub("%s+$", "");
	suffix = suffix:gsub("^%s+", "");
	-- Retain the original text region for the library's normal updates.
	original:Hide();
	local row = CreateFrame("Frame", nil, slider);
	row:EnableMouse(false);
	row:SetPoint("BOTTOM", slider, "TOP", 0, 2);
	row:SetFrameLevel(slider:GetFrameLevel() + 2);
	local caption = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall");
	caption:SetFont(original:GetFont());
	caption:SetText(prefix);
	caption:SetPoint("LEFT", row, "LEFT");
	local box = CreateFrame("EditBox", nil, row, "InputBoxTemplate");
	box:SetSize(56, 18);
	box:SetPoint("LEFT", caption, "RIGHT", 6, 0);
	box:SetFont(original:GetFont());
	box:SetJustifyH("CENTER");
	box:SetAutoFocus(false);
	box:SetMaxLetters(10);
	local width = caption:GetStringWidth() + 62;
	if suffix ~= "" then
		local unit = row:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall");
		unit:SetFont(original:GetFont());
		unit:SetText(suffix);
		unit:SetPoint("LEFT", box, "RIGHT", 6, 0);
		width = width + unit:GetStringWidth() + 6;
	end
	row:SetSize(math.ceil(width), 18);
	slider.ctTrackerNumberBox = box;
	if isHeight then slider.ctTrackerNumberSync = syncSliderNumber; end
	box:SetScript("OnEditFocusGained", function(self)
		self:HighlightText();
		hideTrackerOptionTooltip(self);
		hideTrackerOptionTooltip(slider);
	end);
	box:SetScript("OnEditFocusLost", restoreSliderNumber);
	box:SetScript("OnEscapePressed", function(self)
		self:ClearFocus();
		restoreSliderNumber(self);
	end);
	box:SetScript("OnHide", function(self)
		self:ClearFocus();
		restoreSliderNumber(self);
	end);
	box:SetScript("OnEnterPressed", function(self)
		local value = tonumber(self:GetText());
		self:ClearFocus();
		if not self.ctTrackerNumberEnabled or not slider:IsEnabled()
			or not value or value ~= value or math.abs(value) == math.huge then
			restoreSliderNumber(self);
			return;
		end
		value = trackerSliderStep(slider, value);
		if slider:GetValue() ~= value then
			slider:SetValue(value);
		elseif not isHeight and slider.object:getOption(slider.option) ~= value then
			-- SetValue does not fire for an unchanged thumb position.
			local update = slider:GetScript("OnValueChanged");
			if update then update(slider, value); end
		end
		restoreSliderNumber(self);
	end);
	slider:HookScript("OnMouseDown", function()
		if box:HasFocus() then box:ClearFocus(); end
	end);
	if isHeight then
		syncSliderNumber(slider, slider.ctHeightLabel or nil, slider.ctHeightEnabled == true);
	else
		slider:HookScript("OnValueChanged", refreshSliderNumber);
		slider:HookScript("OnShow", refreshSliderNumber);
		refreshSliderNumber(slider);
	end
	return caption;
end

local function addTrackerSlider(offset, height, details, optionName)
	local tip = tips[optionName];
	tip[#tip+1] = "Drag the slider or enter a whole number, then press Enter.";
	-- Keep the original track and number box dimensions, with extra room
	-- above each slider so its caption clears the previous control.
	optionsAddFrame(offset - 24, height, details, {
		onload = function(slider)
			local isHeight = optionName == "watchframeModernHeight";
			if isHeight then module.bindTrackerHeightSlider(slider);
			elseif slider.SetObeyStepOnDrag then slider:SetObeyStepOnDrag(true); end
			local caption = addTrackerSliderNumber(slider, isHeight);
			attachTrackerOptionTooltip(slider, tip);
			attachTrackerOptionTooltip(slider.ctTrackerNumberBox, tip);
			addRegionHoverFrame(slider, caption, "ctTrackerSliderTitleHover", tip);
			addRegionHoverFrame(slider, slider.Low, "ctTrackerSliderLowHover", tip);
			addRegionHoverFrame(slider, slider.High, "ctTrackerSliderHighHover", tip);
		end,
	});
end

-- Match the CT_Library tracker profile dialog, without depending on its
-- private profile callbacks. Allocate one confirmation only when needed.
local function confirmTextColorReset(swatch, optionName, role, label)
    local panel = _G.CTCONTROLPANEL;
    if not panel or not panel:IsVisible() or panel.isMinimized
        or not swatch or not swatch:IsVisible()
        or (ColorPickerFrame and ColorPickerFrame:IsShown()) then return end
    local dialog = _G.CT_TrackerTextColorResetPrompt;
    if not dialog then
        dialog = CreateFrame("Frame", "CT_TrackerTextColorResetPrompt", panel, "UIPanelDialogTemplate");
        dialog:Hide();
        dialog:SetSize(420, 200);
        dialog:SetPoint("CENTER", panel, "CENTER");
        dialog:SetFrameStrata("DIALOG");
        dialog:SetClampedToScreen(true);
        dialog:EnableMouse(true);
        local title = dialog:CreateFontString(nil, "ARTWORK", "GameFontNormal");
        title:SetPoint("TOP", 0, -15);
        title:SetText("CT_Tracker - Reset Text Color");
        local description = dialog:CreateFontString(nil, "ARTWORK", "ChatFontNormal");
        description:SetPoint("TOP", 0, -40);
        description:SetWidth(372);
        description:SetJustifyH("CENTER");
        description:SetWordWrap(true);
        dialog.label = description;

        local okay = CreateFrame("Button", nil, dialog, "UIPanelButtonTemplate");
        okay:SetSize(120, 30);
        okay:SetPoint("BOTTOM", dialog, "BOTTOM", -65, 20);
        okay:SetText(OKAY or "OK");
        okay:SetScript("OnClick", function()
            local target, option, key = dialog.ctResetSwatch, dialog.ctResetOption, dialog.ctResetRole;
            dialog:Hide();
            if not target or not target:IsVisible() then return end
            local color = module._trackerTextColorDefaults[key];
            -- Use the normal option update path and a fresh RGB table:
            -- default constants never become mutable color-picker data.
            module:setOption(option, {color[1], color[2], color[3], 1}, true, true);
            if target.normalTexture then target.normalTexture:SetVertexColor(color[1], color[2], color[3]); end
        end);
        dialog.okay = okay;

        local cancel = CreateFrame("Button", nil, dialog, "UIPanelButtonTemplate");
        cancel:SetSize(120, 30);
        cancel:SetPoint("BOTTOM", dialog, "BOTTOM", 65, 20);
        cancel:SetText(CANCEL or "Cancel");
        cancel:SetScript("OnClick", function() dialog:Hide(); end);
        dialog.cancel = cancel;
        if dialog.CloseButton then dialog.CloseButton:SetScript("OnClick", function() dialog:Hide(); end); end
        dialog:SetScript("OnHide", function(self)
            self.ctResetSwatch, self.ctResetOption, self.ctResetRole = nil, nil, nil;
            self.label:SetText("");
            if self:IsShown() then self:Hide(); end
        end);
        panel:HookScript("OnSizeChanged", function(self)
            if self.isMinimized and dialog:IsShown() then dialog:Hide(); end
        end);
        if type(UISpecialFrames) == "table" then
            UISpecialFrames[#UISpecialFrames+1] = "CT_TrackerTextColorResetPrompt";
        end
    end
    dialog.ctResetSwatch, dialog.ctResetOption, dialog.ctResetRole = swatch, optionName, role;
    dialog.label:SetText("Reset the " .. label:lower() .. " color to its default value?");
    dialog:SetFrameLevel(panel:GetFrameLevel() + 10);
    dialog:SetHeight(math.max(200, math.ceil(dialog.label:GetStringHeight()) + 105));
    dialog:Show();
end

-- Use the same RGB-only swatches as before, with a visible reset action.
-- Neither the controls nor their captions receive a hover tooltip.
local function addTrackerTextColorSwatch(optionName, label, role)
    local color = module._trackerTextColorDefaults[role];
    local encoded = string.format("%.4f,%.4f,%.4f,1", color[1], color[2], color[3]);
    optionsBeginFrame(-18, 20, "frame#tl:39:%y#s:296:%s");
        optionsAddFrame(0, 16, "colorswatch#tl:0:0#s:16:16#i:ctTrackerColorSwatch#o:" .. optionName .. ":" .. encoded, {
            onload = function(swatch)
                if swatch.ctTrackerTextColorReset then return end
                swatch.ctTrackerTextColorReset = true;
                local click = swatch:GetScript("OnClick");
                swatch:RegisterForClicks("LeftButtonUp", "RightButtonUp");
                swatch:SetScript("OnClick", function(self, button, ...)
                    if button == "RightButton" then
                        confirmTextColorReset(self, optionName, role, label);
                    elseif click then
                        local dialog = _G.CT_TrackerTextColorResetPrompt;
                        if dialog and dialog:IsShown() then dialog:Hide(); end
                        click(self, button, ...);
                    end
                end);
                swatch:HookScript("OnHide", function(self)
                    local dialog = _G.CT_TrackerTextColorResetPrompt;
                    if dialog and dialog.ctResetSwatch == self then dialog:Hide(); end
                end);
            end,
        });
        optionsAddObject(0, 15, "font#tl:25:-1#v:ChatFontNormal#" .. label);
        optionsAddFrame(0, 20, "button#tl:218:1#s:66:20#v:UIPanelButtonTemplate#Reset", {
            onclick = function(self)
                confirmTextColorReset(self:GetParent().ctTrackerColorSwatch, optionName, role, label);
            end,
        });
    optionsEndFrame();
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

-- Use the standalone tracker media catalogue from CT_Tracker_Other.lua.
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
	addTrackerHoverLabel(-22, 15, label .. ":", tip, labelId);
	optionsBeginFrame(-8, 24, "frame#tl:55:%y#s:165:%s");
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
	addTrackerHoverLabel(-22, 15, label .. ":", tip);
	optionsBeginFrame(-8, 24, "frame#tl:55:%y#s:165:%s");
		addOptionsChoiceDropdown("CTCoreDropdown_" .. optionName, { "Default", "Gradient", "Custom Gradient" },
			function()
				local mode = normalizeColorMode(module:getOption(optionName), defaultGradient);
                return mode == "Custom Gradient" and 3 or (mode == "Gradient" and 2 or 1);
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
	optionsAddObject(-22, 15, "font#tl:39:%y#v:ChatFontNormal#" .. heading);
	-- One fixed-height row, with four equally spaced 16x16 swatches and
	-- centered labels underneath. Fixed child anchors keep the controls
	-- horizontal instead of advancing CT_Library's vertical layout cursor.
	optionsBeginFrame(-6, 34, "frame#tl:39:%y#s:240:%s");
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
	optionsAddObject(-20, 15, "font#tl:39:%y#v:ChatFontNormal#Quest bullet preview:");
	optionsBeginFrame(-6, 51, "frame#tl:39:%y#s:240:%s");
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
					marker:SetText("\226\128\162");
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
	optionsAddObject(-20, 15, "font#tl:39:%y#v:ChatFontNormal#Progress bar preview:");
	optionsBeginFrame(-6, 88, "frame#tl:39:%y#s:240:%s");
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

local function addTrackerDividerGradientPreview()
	optionsAddObject(-20, 15, "font#tl:39:%y#v:ChatFontNormal#Divider preview:");
	optionsBeginFrame(-6, 30, "frame#tl:39:%y#s:240:%s");
		optionsAddScript("onload", function(frame)
			if not frame.ctDividerPreview then
				local line = frame:CreateTexture(nil, "ARTWORK");
				line:SetPoint("TOPLEFT", frame, "TOPLEFT", 1, -4);
				line:SetWidth(238);
				frame.ctDividerPreview = line;
			end
			module.refreshDividerGradientPreview = function()
				module.styleTrackerDivider(frame.ctDividerPreview, frame, true, 238);
			end;
			module.refreshDividerGradientPreview();
		end);
		optionsAddScript("onshow", function()
			if module.refreshDividerGradientPreview then module.refreshDividerGradientPreview(); end
		end);
	optionsEndFrame();
end

-- Dynamic sound menu; choices are resolved at open time so late-loading
-- LibSharedMedia sound packs are visible without reloading the interface.
local function addTrackerSoundDropdown(optionName, label)
	addTrackerHoverLabel(-22, 15, label .. ":", tips[optionName]);
	optionsBeginFrame(-8, 24, "frame#tl:55:%y#s:235:%s");
		optionsAddScript("onload", function(frame)
			local dd = createOptionsDropdown(frame, "CTCoreDropdown_" .. optionName, tips[optionName], true);
			local function getChoices()
				return module.getTrackerSoundChoices and module:getTrackerSoundChoices() or {{text="Off",value="Off"}};
			end
			local function current()
				local value = module:getOption(optionName) or "Off";
                return module.normalizeTrackerSoundChoice and module:normalizeTrackerSoundChoice(value) or value;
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
			speaker:SetTexture("Interface\\AddOns\\CT_Tracker\\Images\\TrackerSpeaker.tga");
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
				if value == "Off" then return "Off" end
				for _, entry in ipairs(choices or getChoices()) do if entry.value == value then return entry.text; end end
				return "Unavailable: " .. tostring(value):gsub("^lsm:", ""):gsub("^kit:", ""):gsub("^file:", "");
			end
			local function addEntry(entry, level)
				local chosen = entry;
				local info = UIDropDownMenu_CreateInfo and UIDropDownMenu_CreateInfo() or {};
				info.text, info.value, info.checked = chosen.text, chosen.value, current() == chosen.value;
				if chosen.native and chosen.description then
					info.tooltipOnButton = true;
					info.tooltipTitle = chosen.originalName or chosen.text;
					info.tooltipText = chosen.description;
				end
				info.func = function()
					module:setOption(optionName, chosen.value);
					if UIDropDownMenu_SetText then UIDropDownMenu_SetText(dd, chosen.text); end
					if module.trackerSoundSelected then module:trackerSoundSelected(optionName); end
					updatePreview();
				end;
				UIDropDownMenu_AddButton(info, level);
			end
			local function addPage(label, entries, level, firstIndex)
				if #entries == 0 then return end
				local info = UIDropDownMenu_CreateInfo and UIDropDownMenu_CreateInfo() or {};
				info.text, info.hasArrow, info.notCheckable = label, true, true;
				info.value = {ctTrackerSoundPage=true, entries=entries, firstIndex=firstIndex or 1};
				UIDropDownMenu_AddButton(info, level);
			end
			local function showPage(page, level)
				local entries = page.entries;
				if #entries <= 18 then
					for _, entry in ipairs(entries) do addEntry(entry, level); end
					return;
				end
				-- Keep both native and shared sound lists within a bounded number of rows
				-- at every menu level. No sound is silently truncated.
				local pageSize = 18;
				while math.ceil(#entries / pageSize) > 18 do pageSize = pageSize * 18; end
				for first = 1, #entries, pageSize do
					local last = math.min(#entries, first + pageSize - 1);
					local chunk = {};
					for i = first, last do chunk[#chunk+1] = entries[i]; end
					local offset = page.firstIndex - 1;
					addPage("Sounds " .. (offset + first) .. "-" .. (offset + last), chunk, level, offset + first);
				end
			end
			if UIDropDownMenu_Initialize then
				UIDropDownMenu_Initialize(dd, function(self, level)
					level = level or 1;
					if level > 1 then
						local page = UIDROPDOWNMENU_MENU_VALUE;
						if type(page) == "table" and page.ctTrackerSoundPage then showPage(page, level); end
						return;
					end
					local choices = getChoices();
					updatePreview();
					if UIDropDownMenu_SetText then UIDropDownMenu_SetText(dd, currentText(choices)); end
					local found, game, shared = false, {}, {};
					for _, entry in ipairs(choices) do
						if entry.value == current() then found = true; end
						if entry.value == "Off" then addEntry(entry, level);
						elseif entry.native then game[#game+1] = entry;
						else shared[#shared+1] = entry; end
					end
					addPage("Game Sounds", game, level);
					addPage("Shared Sounds", shared, level);
					if not found then
						local info = UIDropDownMenu_CreateInfo and UIDropDownMenu_CreateInfo() or {};
						info.text, info.checked, info.disabled = currentText(choices), true, true;
						UIDropDownMenu_AddButton(info, level);
					end
				end);
			end
			if UIDropDownMenu_SetText then UIDropDownMenu_SetText(dd, currentText()); end
			updatePreview();
			preview:Show();
		end);
	optionsEndFrame();
end

	-- Tips
	optionsBeginFrame(-5, 0, "frame#tl:0:%y#r");
		optionsAddObject(0, 17, "font#tl:5:%y#v:GameFontNormalLarge#Tips");
		optionsAddObject(-2, 3*14, "font#t:0:%y#s:0:%s#l:13:0#r#You can use /cttrack or /cttracker to open this options window directly.#0.7:0.7:0.7:lt");
		optionsAddObject(-2, 6*14, "font#t:0:%y#s:0:%s#l:13:0#r#For full tracker functionality, a custom Edit Mode layout is required. You can also use Edit Mode for some options. For basic functionality, you can use Blizzard's default Edit Mode layouts.#0.7:0.7:0.7:lt");
		optionsAddObject(-2, 4*14, "font#t:0:%y#s:0:%s#l:13:0#r#You can use /cttrack profile or /cttracker profile to create or select a custom layout without modifying your original layout.#0.7:0.7:0.7:lt");
	optionsEndFrame();

	-- General options
		optionsAddObject(-22, 17, "font#tl:5:%y#v:GameFontNormalLarge#General");
		addTrackerSlider( -14,  24, "slider#tl:55:%y#s:165:15#o:watchframeModernWidth:300#Tracker width = <value>#180:600:1", "watchframeModernWidth")
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#n:CTTrackerHeightSlider#Tracker height = <value>#160:" .. module._modernTrackerMaxHeight .. ":1", "watchframeModernHeight")
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#n:CTCore_QuestTextPaddingSlider#o:watchframeQuestTextPadding:1#Quest padding = <value>#0:16:1", "watchframeQuestTextPadding")
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#n:CTCore_ZoneTextSizeSlider#o:watchframeZoneTextSize:12#Zone = <value> pt#8:32:1", "watchframeZoneTextSize")
		addTrackerTextColorSwatch("watchframeZoneTextColor", "Zone", "zone");
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#n:CTTrackerSubsectionHeaderTextSizeSlider#o:watchframeSubsectionHeaderTextSize:12#Subsection header = <value> pt#8:32:1", "watchframeSubsectionHeaderTextSize")
		addTrackerTextColorSwatch("watchframeSubsectionHeaderTextColor", "Subsection header", "subsection");
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#n:CTCore_QuestTitleTextSizeSlider#o:watchframeQuestTitleTextSize:12#Quest title = <value> pt#8:32:1", "watchframeQuestTitleTextSize")
		addTrackerTextColorSwatch("watchframeQuestTitleTextColor", "Quest title", "title");
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#n:CTTrackerNativeIconSizeSlider#o:watchframeNativeIconSize:28#Quest icon = <value> px#18:48:1", "watchframeNativeIconSize")
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#n:CTCore_ObjectiveTextSizeSlider#o:watchframeObjectiveTextSize:11#Objective = <value> pt#8:32:1", "watchframeObjectiveTextSize")
		addTrackerTextColorSwatch("watchframeObjectiveTextColor", "Objective", "objective");
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#n:CTCore_ObjectiveBulletSizeSlider#o:watchframeObjectiveBulletSize:24#Objective bullet = <value> pt#8:32:1", "watchframeObjectiveBulletSize")
		local customGradientDefaults = defaultGradientColors();
		addTrackerColorModeDropdown("watchframeObjectiveBulletGradient", "Objective bullet color", true);
		addTrackerCustomGradientSwatches("watchframeObjectiveBulletCustomColor", "Custom bullet gradient colors:", customGradientDefaults);
		addTrackerBulletGradientPreview();
		addTrackerColorModeDropdown("watchframeProgressBarGradient", "Progress bar color", true);
		addTrackerCustomGradientSwatches("watchframeProgressBarCustomColor", "Custom progress bar gradient colors:", customGradientDefaults);
		addTrackerProgressGradientPreview();
		addTrackerSlider(-10, 24, "slider#tl:55:%y#s:165:15#n:CTTrackerDividerSizeSlider#o:watchframeDividerSize:8#Subsection divider = <value> px#1:24:1", "watchframeDividerSize");
		addTrackerColorModeDropdown("watchframeDividerGradient", "Subsection divider color", false);
		addTrackerCustomGradientSwatches("watchframeDividerCustomColor", "Custom divider gradient colors:", customGradientDefaults);
		addTrackerDividerGradientPreview();
		addTrackerHoverLabel(-30, 15, "Tracker background:", tips.watchframeModernBackground)
		optionsBeginFrame(-8, 24, "frame#tl:55:%y#s:165:%s");
			addTrackerBackgroundDropdown();
		optionsEndFrame();
		-- Match the tooltip's RGB-only CT_Library color swatch, with a
		-- separate opacity slider so brightness and transparency are independent.
		optionsAddObject(-22,   16, "colorswatch#tl:39:%y#s:16:16#o:watchframeModernBackdropColor:0.25,0.25,0.25,1")
		optionsAddObject( 14,   15, "font#tl:64:%y#v:ChatFontNormal#Solid background color")
		addTrackerSlider(-18,   24, "slider#tl:55:%y#s:165:15#o:watchframeModernBackdropOpacity:72#Backdrop opacity = <value>%:0%:100%#0:100:1", "watchframeModernBackdropOpacity")
		addTrackerBooleanDropdown("watchframeModernHideBorder", "Tracker border", "Shown", "Hidden", false, false);
		addTrackerHoverLabel(-22, 15, "Tracker direction:", tips.watchframeGrowUpward)
		optionsBeginFrame(-8, 24, "frame#tl:55:%y#s:165:%s");
			addTrackerDirectionDropdown();
		optionsEndFrame();
		addTrackerHoverLabel(-22, 15, "Quest item position:", tips.watchframeQuestItemSide)
		optionsBeginFrame(-8, 24, "frame#tl:55:%y#s:165:%s");
			addQuestItemPositionDropdown();
		optionsEndFrame();
		addTrackerBooleanDropdown("watchframeShowQuestDisclosure", "Individual quest expand/collapse buttons", "Shown", "Hidden", true, true);
		addTrackerBooleanDropdown("watchframeShowCollapseQuests", "Collapse quests checkbox", "Shown", "Hidden", true, true);
		addTrackerHoverLabel(-22, 15, "Collapsed tracker height:", tips.watchframeCollapseResizeMode);
		optionsBeginFrame(-8, 24, "frame#tl:55:%y#s:165:%s");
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
		addTrackerBooleanDropdown("watchframeSortByZone", "Sort by zone", "Enabled", "Disabled", true, true);
		addTrackerBooleanDropdown("watchframePinTrackedQuest", "Tracked quest first (nearest title bar)", "Enabled", "Disabled", true, true);
		addTrackerBooleanDropdown("watchframeAutoTrackNewestAcceptedQuest", "Auto-track most recently accepted quest", "Enabled", "Disabled", true, true);
		addTrackerBooleanDropdown("watchframeModernLocked", "Tracker movement", "Locked", "Unlocked", true, true);
		addTrackerBooleanDropdown("watchframeModernClamped", "Tracker screen clamping", "Enabled", "Disabled", true, false);
		addTrackerSoundDropdown("watchframeSoundObjectiveChanged", "Objective changed sound");
		addTrackerSoundDropdown("watchframeSoundObjectiveComplete", "Objective complete sound");
		addTrackerSoundDropdown("watchframeSoundQuestComplete", "Quest completion sound");
		addTrackerSoundDropdown("watchframeSoundQuestStarter", "Quest-starting item sound");
		addTrackerBooleanDropdown("watchframeHideInCombat", "Tracker during combat", "Hide", "Show", true, true);

		optionsAddObject(-32, 1*13, "font#tl:15:%y#Quest Log");
		addTrackerBooleanDropdown("questLevels", "Quest levels (difficulty color)", "Show", "Hide", true, false, "QuestLogHeading");
		addTrackerColorModeDropdown("watchframeQuestLevelGradient", "Quest level color", false);
		addTrackerCustomGradientSwatches("watchframeQuestLevelCustomColor", "Custom quest level gradient colors:", customGradientDefaults);
		optionsAddObject(-20, 15, "font#tl:39:%y#v:ChatFontNormal#Quest level preview:");
		optionsBeginFrame(-6, 31, "frame#tl:39:%y#s:240:%s");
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
-- Optional sound notifications for the modern CT_Tracker objectives tracker.
-- Independent of rendering, visibility and protected quest-item controls.

local CHANGED, OBJECTIVE, QUEST, ITEM =
    "watchframeSoundObjectiveChanged", "watchframeSoundObjectiveComplete",
    "watchframeSoundQuestComplete", "watchframeSoundQuestStarter";
-- Native effects are addressed by FileDataID, never a shared-media alias.
-- The numeric IDs are the values used by the in-game PlaySoundFile API.
-- Keyed by file ID: saved choice, label, description, optional path, optional native name.
local nativeFiles = {
    [567400] = {"Quest Added", "Quest accepted", "Quest accepted notification.", "sound/interface/iquestactivate.ogg", "Quest Added (iQuestActivate.ogg)"},
    [567439] = {"Quest Completed", "Quest completed", "Quest completion / turn-in fanfare.", "sound/interface/iquestcomplete.ogg", "Quest Completed (iQuestComplete.ogg)"},
    [567459] = {"Quest Failed", "Quest failed", "Quest failure notification.", "sound/interface/igquestfailed.ogg", "Quest Failed (igQuestFailed.ogg)"},
    -- Individual voice files from the supplied Peon and Murloc catalogue.
    [558132] = {"PeonBuildingComplete1", "Peon: Work complete!", "\"Work complete!\" (Also SoundKitID: 6199)", "sound/creature/peon/peonbuildingcomplete1.ogg"},
    [558137] = {"PeonReady1", "Peon: Ready to work.", "\"Ready to work.\"", "sound/creature/peon/peonready1.ogg"},
    [558141] = {"PeonWhat1", "Peon: Yes?", "\"Yes?\""},
    [558134] = {"PeonWhat2", "Peon: Hmm?", "\"Hmm?\""},
    [558143] = {"PeonWhat3", "Peon: What you want?", "\"What you want?\" (Also SoundKitID: 6195)", "sound/creature/peon/peonwhat3.ogg"},
    [558135] = {"PeonWhat4", "Peon: Something need doing?", "\"Something need doing?\""},
    [558136] = {"PeonYes1", "Peon: I can do that.", "\"I can do that.\""},
    [558147] = {"PeonYes3", "Peon: Work, work.", "\"Work, work.\""},
    [558140] = {"PeonYes4", "Peon: Okey dokey.", "\"Okey dokey.\""},
    [558145] = {"PeonYesAttack1", "Peon: Kill 'em!", "\"Kill 'em!\""},
    [558133] = {"PeonPissed1", "Peon: Whaaat?", "\"Whaaat?\""},
    [558144] = {"PeonPissed2", "Peon: Me busy. Leave me alone!", "\"Me busy. Leave me alone!\""},
    [558142] = {"PeonPissed3", "Peon: No time for play.", "\"No time for play.\""},
    [558146] = {"PeonPissed4", "Peon: Me not that kind of orc!", "\"Me not that kind of orc!\" (Also SoundKitID: 6291)"},
    [556000] = {"mMurlocAggroOld", "Murloc: Original aggro gurgle", "Classic original Murloc aggro gurgle"},
    [555997] = {"mMurlocAggroA", "Murloc: Aggro A", "Murloc aggro vocalization variation A"},
    [555992] = {"mMurlocAggroB", "Murloc: Aggro B", "Murloc aggro vocalization variation B"},
    [556006] = {"mMurlocAggroC", "Murloc: Aggro C", "Murloc aggro vocalization variation C"},
    [555998] = {"mMurlocPreAggroA", "Murloc: Pre-aggro warning", "Murloc pre-aggro warning gurgle"},
    [556003] = {"mMurlocAttackA", "Murloc: Attack A", "Murloc melee attack sound variation A"},
    [556004] = {"mMurlocAttackB", "Murloc: Attack B", "Murloc melee attack sound variation B"},
    [556005] = {"mMurlocAttackC", "Murloc: Attack C", "Murloc melee attack sound variation C"},
    [555999] = {"mMurlocWoundA", "Murloc: Wound A", "Murloc hit/wound sound variation A"},
    [555996] = {"mMurlocWoundB", "Murloc: Wound B", "Murloc hit/wound sound variation B"},
    [555994] = {"mMurlocWoundC", "Murloc: Wound C", "Murloc hit/wound sound variation C"},
    [555993] = {"mMurlocFidget2a", "Murloc: Idle gurgle 2A", "Murloc idle fidget gurgle 2A"},
    [556002] = {"mMurlocFidget2b", "Murloc: Idle gurgle 2B", "Murloc idle fidget gurgle 2B"},
    [556001] = {"mMurlocFidget3a", "Murloc: Idle gurgle 3A", "Murloc idle fidget gurgle 3A"},
};
-- Canonical saved aliases; the catalogue itself validates file IDs.
local fileNames = {};
for id, entry in pairs(nativeFiles) do fileNames[entry[1]] = id end
-- Preserve the three original labels used by older saved profiles.
fileNames["Work complete!"] = 558132;
fileNames["Peon Ready"] = 558137;
fileNames["More work?"] = 558143;

-- Sound kits are not file IDs. Use the supplied fixed numeric kit IDs,
-- consulting the client constant only for legacy choices without a fixed ID.
-- Keyed by native kit key: saved choice, fixed ID, label, description, optional native name.
local kits = {
    ["IG_MAINMENU_OPTION_CHECKBOX_ON"] = {"Soft click", 856, "Checkbox activation", "Interface checkbox activation.", "Soft click (IG_MAINMENU_OPTION_CHECKBOX_ON)"},
    ["IG_QUEST_LIST_SELECT"] = {"Quest select", 877, "Quest list selection", "Quest list selection sound.", "Quest select (IG_QUEST_LIST_SELECT)"},
    ["IG_QUEST_LIST_COMPLETE"] = {"Quest turn-in", 878, nil, "Quest list completion sound.", "Quest turn-in (IG_QUEST_LIST_COMPLETE)"},
    ["UI_AUTO_QUEST_COMPLETE"] = {"Auto-quest complete", 23404, nil, "Automatic quest completion alert.", "Auto-quest complete (UI_AUTO_QUEST_COMPLETE)"},
    ["UI_WORLDQUEST_COMPLETE"] = {"World quest complete", 73277, nil, "World quest completion alert.", "World quest complete (UI_WORLDQUEST_COMPLETE)"},
    ["READY_CHECK"] = {"Ready check", 8960, nil, "Group ready-check alert.", "Ready check (READY_CHECK)"},
    -- Numeric sound kit pools and alternate kit IDs from the supplied catalogue.
    ["7194"] = {"Peon Greetings Pool", 7194, "Peon: Greetings (random)", "Plays one of the 4 classic Peon greeting lines (What1-What4) at random"},
    ["7195"] = {"Peon Pissed Pool", 7195, "Peon: Annoyed (random)", "Plays one of the 4 classic annoyed Peon lines (Pissed1-Pissed4) at random"},
    ["7516"] = {"Peon Greetings2 Pool", 7516, "Peon: Greetings and annoyed (random)", "Plays a random mix of Lazy Peon greeting and pissed lines"},
    ["7514"] = {"Peon Back To Work Pool", 7514, "Peon: Back to work (random)", "Plays PeonYes1, PeonYes4, or PeonYesAttack1 at random"},
    ["416"] = {"Classic Murloc Aggro", 416, "Murloc: Classic aggro gurgle", "Iconic classic Murloc aggro gurgle (\"Mrglglglgl!\")"},
    ["417"] = {"Classic Murloc Attack Pool", 417, "Murloc: Attack (random)", "Plays one of the 3 classic Murloc attack sounds at random"},
    ["418"] = {"Classic Murloc Wound Pool", 418, "Murloc: Wound (random)", "Plays one of the 3 classic Murloc hit/wound sounds at random"},
    ["420"] = {"Classic Murloc Death", 420, "Murloc: Classic death", "Classic Murloc death sound effect"},
    ["414"] = {"Classic Murloc Fidget2 Pool", 414, "Murloc: Idle Fidget 2 (random)", "Plays classic idle Murloc gurgles (mMurlocFidget2a / 2b) at random"},
    ["23615"] = {"Murloc Greeting Pool", 23615, "Murloc: Greeting (random)", "Plays one of the 3 Murloc greeting/fidget clips at random"},
    ["348529"] = {"Murloc Aggro A Expanded Pool", 348529, "Murloc: Expanded aggro (random)", "Expanded pool containing classic & deep-sea Murloc vocalizations"},
    ["6199"] = {"PeonBuildingComplete1 (SoundKit)", 6199, "Peon: Work complete! (kit)", "\"Work complete!\""},
    ["6195"] = {"PeonWhat3 (SoundKit)", 6195, "Peon: What you want? (kit)", "\"What you want?\""},
    ["6291"] = {"PeonPissed4 (SoundKit)", 6291, "Peon: Me not that kind of orc! (kit)", "\"Me not that kind of orc!\""},
    -- Some older clients expose these names; retain their saved choices
    -- only if the running client supplies the corresponding numeric ID.
    ["UI_QUEST_OBJECTIVES_COMPLETE"] = {"Quest objective"},
    ["UI_QUEST_COMPLETE"] = {"Quest complete"},
};
local kitByID = {};
for _, entry in pairs(kits) do
    if entry[2] then kitByID[entry[2]] = entry; end
end


-- Use the same protected API boundary as the tracker renderer.
local public, read = isPublicValue, trackerAPIValue;
local number = validObjectiveCount;
local function getLSM()
    if not LibStub then return nil end
    local ok, lib = pcall(function() return LibStub("LibSharedMedia-3.0", true); end);
    return ok and lib or nil;
end

local function fetchSound(name)
    if name == "" or name == "None" or name == "Off" then return nil end
    local lib = getLSM();
    -- Resolve the actual selected name. Never silently substitute the
    -- library's default sound or its shared-media global override.
    local path;
    if lib and lib.HashTable then
        local ok, media = pcall(lib.HashTable, lib, "sound");
        if ok and public(media) and type(media) == "table" and (not canaccesstable or canaccesstable(media)) then path = media[name]; end
    elseif lib and lib.Fetch then
        local ok, value = pcall(lib.Fetch, lib, "sound", name, true);
        if ok then path = value end
    end
    if public(path) and type(path) == "string" and path ~= "" and path ~= "None" then return path end
    if number(path) and path > 1 then return path end
    return nil;
end

local function kitID(key)
    local entry = kits[key];
    if not entry then return nil end
    if number(entry[2]) and entry[2] > 0 then return entry[2] end
    local id = SOUNDKIT and SOUNDKIT[key];
    if number(id) and id > 0 then return id end
    return nil;
end

-- Existing selections may use shared-media labels for native files.
-- Convert those exact labels to direct file IDs for consistent playback.
function module:normalizeTrackerSoundChoice(value)
    if type(value) ~= "string" then return "Off" end
    if value:find("lsm:", 1, true) ~= 1 then return value end
    local name = value:match("^lsm:(.+)$");
    if name and fileNames[name] then return "file:" .. fileNames[name] end
    return value;
end

function module:migrateNativeSoundChoices()
    -- One list for the entire migration, not one per character profile.
    local keys = {CHANGED, OBJECTIVE, QUEST, ITEM};
    for key, profile in pairs(self.options or {}) do
        if type(key) == "string" and key:match("^CHAR%-") and type(profile) == "table" then
            for _, option in ipairs(keys) do
                local value = profile[option];
                if type(value) == "string" and value:find("lsm:", 1, true) == 1 then
                    profile[option] = self:normalizeTrackerSoundChoice(value);
                end
            end
        end
    end
end

function module:getNativeTrackerSoundChoices()
    local choices = {};
    if type(PlaySoundFile) == "function" then
        for id, entry in pairs(nativeFiles) do
            choices[#choices+1] = {text=entry[2] or entry[1], value="file:" .. id, native=true,
                originalName=entry[5] or entry[1], description=entry[3],
                command='/run PlaySoundFile(' .. id .. ', "Master")', path=entry[4]};
        end
    end
    if type(PlaySound) == "function" then
        for key, entry in pairs(kits) do
            local id = kitID(key);
            if number(id) and id > 0 then
                local meta = kitByID[id];
                choices[#choices+1] = {text=meta and (meta[3] or meta[1]) or entry[1], value="kit:" .. key, native=true,
                    originalName=meta and (meta[5] or meta[1]) or entry[1], description=meta and meta[4],
                    command='/run PlaySound(' .. id .. ', "Master")'};
            end
        end
    end
    table.sort(choices, function(a, b)
        local left, right = a.text:lower(), b.text:lower();
        if left == right then return a.value < b.value end
        return left < right;
    end);
    return choices;
end

function module:printNativeSoundCommands()
    for _, entry in ipairs(self:getNativeTrackerSoundChoices()) do
        local description = entry.originalName or entry.text;
        if entry.description then description = description .. ": " .. entry.description; end
        self:print(entry.command .. " -- " .. description);
    end
end

function module:getTrackerSoundChoices()
    local choices = {{text="Off", value="Off"}};
    for _, entry in ipairs(self:getNativeTrackerSoundChoices()) do choices[#choices+1] = entry end
    local lib = getLSM();
    if lib and type(lib.List) == "function" and type(PlaySoundFile) == "function" then
        local ok, names = pcall(lib.List, lib, "sound");
        if ok and public(names) and type(names) == "table" and (not canaccesstable or canaccesstable(names)) then
            local shared, seen = {}, {};
            for _, name in ipairs(names) do
                if public(name) and type(name) == "string" and not seen[name] and not fileNames[name] and fetchSound(name) then
                    seen[name] = true;
                    shared[#shared+1] = {text=name, value="lsm:" .. name};
                end
            end
            table.sort(shared, function(a, b) return a.text:lower() < b.text:lower(); end);
            for _, entry in ipairs(shared) do choices[#choices+1] = entry end
        end
    end
    return choices;
end

local function selected(key)
    return module:normalizeTrackerSoundChoice(module:getOption(key));
end
local function enabled(key)
    local value = module:getOption(key);
    -- Normalization changes aliases, not whether a choice is enabled.
    return type(value) == "string" and value ~= "Off";
end
local function play(key)
    local choice = selected(key);
    local kit = choice:match("^kit:(.+)$");
    local fileID = tonumber(choice:match("^file:(%d+)$"));
    local name = choice:match("^lsm:(.+)$");
    local fn, sound;
    if fileID and nativeFiles[fileID] then fn, sound = PlaySoundFile, fileID;
    elseif kit and kits[kit] then fn, sound = PlaySound, kitID(kit);
    elseif name then fn, sound = PlaySoundFile, fetchSound(name); end
    if not sound or type(fn) ~= "function" then return false end
    local ok, started = pcall(fn, sound, "Master");
    return ok and public(started) and started ~= false;
end

local questState, bagState;
local questStateCount = 0;
local questScratch, questPercentScratch = {}, {};
local bagSnapshots, dirtyBags = nil, {};
local bagChanges, bagDeltas, bagSpare = {}, {}, {};
local fullBagScan, bagAwaitingDelay = true, false;
-- Exact two-bit completion history: 24 quest IDs per 48-bit number.
-- Keep arbitrarily delayed turn-in deduplication without one table entry
-- per quest. Empty pages are removed; all arithmetic is exact in Lua doubles.
local completionHistory = {};
local function completionState(id, replacement)
    local page = math.floor(id / 24);
    local shift = 4 ^ (id % 24);
    local packed = completionHistory[page] or 0;
    local state = math.floor(packed / shift) % 4;
    if replacement ~= nil and replacement ~= state then
        packed = packed + (replacement - state) * shift;
        completionHistory[page] = packed ~= 0 and packed or nil;
    end
    return state;
end
local function announceReady(id)
    local state = completionState(id);
    if state == 1 or state == 3 then return false end
    completionState(id, state == 2 and 3 or 1);
    return true;
end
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
    return module.readTrackerQuestCompletion(id, info);
end
local function objectiveSnapshot(id, o, percentCache, before, baseline)
    if not public(o) or type(o) ~= "table" or (canaccesstable and not canaccesstable(o)) then return before end
    local kind = public(o.type) and (type(o.type) == "string" or type(o.type) == "number") and o.type or nil;
    local enum = public(o.objectiveType) and type(o.objectiveType) == "number" and o.objectiveType or nil;
    local progressEnum = Enum and Enum.QuestObjectiveType and Enum.QuestObjectiveType.ProgressBar;
    local isBar = type(kind) == "string" and module.isTrackerProgressBarString(kind)
        or progressEnum ~= nil and enum == progressEnum;
    local count, required, done = o.numFulfilled, o.numRequired, o.finished;
    local knownCount = number(count) and number(required) and required > 0;
    local progress;
    if isBar then
        local getter = GetQuestProgressBarPercent or C_QuestLog.GetQuestProgressBarPercent;
        local percent = percentCache.value;
        if percent == nil then
            local value = read(getter, id);
            percent = number(value) and math.min(100, value) or false;
            percentCache.value = percent;
        end
        if percent ~= false then progress = percent; end
    end
    local completed;
    if public(done) and type(done) == "boolean" then completed = done end
    if knownCount and count >= required or progress ~= nil and progress >= 100 then completed = true end
    -- Bar percentages are authoritative; 0/1 pseudo-counts are not.
    kind = kind or enum;
    count = knownCount and not isBar and count or nil;
    required = knownCount and not isBar and required or nil;
    local changed, becameComplete;
    -- A changed requirement/type is a new stage, not a numeric gain on
    -- the previous stage. Preserve previously readable fields exactly.
    if before and kind == before.kind
        and (required == nil or before.required == nil or required == before.required) then
        if not baseline then
            if before.done == false and completed == true then
                becameComplete, changed = true, true;
            elseif count ~= nil and before.count ~= nil and count ~= before.count
                or progress ~= nil and before.progress ~= nil and progress ~= before.progress then
                changed = true;
            end
        end
        if completed == nil then completed = before.done end
        if count == nil then count, required = before.count, before.required end
        if progress == nil then progress = before.progress end
    end
    -- Records are immutable and contain only public scalar values.
    if before and kind == before.kind and completed == before.done
        and progress == before.progress and count == before.count and required == before.required then
        return before, changed, becameComplete;
    end
    local record = {kind=kind, done=completed};
    if progress ~= nil then record.progress = progress end
    if count ~= nil then record.count = count end
    if required ~= nil then record.required = required end
    return record, changed, becameComplete;
end

-- Copy the objective array only on a real difference, keeping unchanged
-- records shared across scans. Do not mutate old snapshots: a partial log
-- or even a duplicate ID must still compare against the previous batch.
local function scanObjectiveList(id, objs, old, percentCache, baseline)
    local updated, changed, completed;
    local last = 0;
    percentCache.value = nil;
    for j,o in ipairs(objs) do
        last = j;
        local before = old and old[j];
        local p, gain, done = objectiveSnapshot(id, o, percentCache, before, baseline);
        if gain then changed = true end
        if done then completed = true end
        if p ~= before and not updated then
            updated = {};
            if old then
                for index, record in pairs(old) do
                    if index < j then updated[index] = record end
                end
            end
        end
        if updated then updated[j] = p end
    end
    -- The previous list can have sparse entries after a restricted read.
    -- Remove trailing entries without relying on #old for sparse arrays.
    if not updated and old then
        for index in pairs(old) do
            if index > last then
                updated = {};
                for n, record in pairs(old) do
                    if n <= last then updated[n] = record end
                end
                break;
            end
        end
    end
    return updated or old or emptyTrackerList, changed, completed;
end

local function scanQuests(silent, checkpoint)
    if not anyQuestSound() then questState, questStateCount = nil, 0; wipe(questScratch); wipe(pendingTurnIns); return end
    if not C_QuestLog then return end
    local batch = module.ctQuestReadBatch;
    local n = batch and batch.numEntries;
    if n == nil then n = read(C_QuestLog.GetNumQuestLogEntries) end
    if not number(n) or n % 1 ~= 0 then return end
    local previous = questState or {};
    local new = questScratch;
    local changed, completed, questComplete = false, false, false;
    local snapshotChanged, newCount = questState == nil, 0;
    local full = true;
    local baseline = silent or questState == nil;
    local percentCache = questPercentScratch;
    for i=1,n do
        if checkpoint then checkpoint(); end
        local cache = module.ctQuestReadBatch;
        local info = cache and cache.info[i];
        local valid = info ~= nil;
        if not valid then info, valid = read(C_QuestLog.GetInfo, i); end
        if not valid or type(info) ~= "table" or not public(info.isHeader) then full = false;
        elseif not info.isHeader then
            local id = info.questID;
            if not number(id) or id == 0 or id % 1 ~= 0 then full = false;
            else
                if not new[id] then newCount = newCount + 1 end
                local old = previous[id];
                local ready = questReady(id, info);
                if ready == nil and old then ready = old.ready end
                if old and not baseline and old.ready == false and ready == true then
                    if announceReady(id) then questComplete = true end
                end
                local objs = cache and cache.objectives[id];
                if not objs then objs = read(C_QuestLog.GetQuestObjectives, id); end
                local objectives = old and old.objectives;
                if type(objs) == "table" and #objs > 0 then
                    local gain, done;
                    objectives, gain, done = scanObjectiveList(id, objs, objectives, percentCache, baseline);
                    if gain then changed = true end
                    if done then completed = true end
                end
                -- No readable objectives: retain the previous list. Only
                -- replace a quest record if its ready flag or list changed.
                if old and ready == old.ready and objectives == old.objectives then
                    new[id] = old;
                else
                    new[id] = {ready=ready, objectives=objectives or emptyTrackerList};
                    snapshotChanged = true;
                end
            end
        end
    end
    if not full then
        for id,q in pairs(previous) do
            if not new[id] then new[id] = q; newCount = newCount + 1 end
        end
    end
    if snapshotChanged or newCount ~= questStateCount then
        local retired = questState;
        questState, questStateCount, questScratch = new, newCount, retired or {};
        if retired then wipe(retired); end
    else
        wipe(new);
    end
    percentCache.value = nil;
    for id in pairs(pendingTurnIns) do
        local fresh = announceReady(id);
        if not baseline and fresh then questComplete = true end
    end
    wipe(pendingTurnIns);
    if baseline then return end
    -- One quest alert per update batch. If a higher-priority sound is
    -- disabled/unavailable, allow the next matching selected sound.
    if questComplete and play(QUEST) then return end
    if completed and play(OBJECTIVE) then return end
    if changed then play(CHANGED) end
end

local function recycleBag(bag, snapshot)
    wipe(snapshot.counts); wipe(snapshot.slots);
    bagSpare[bag] = snapshot;
end

local function discardBagChanges()
    for bag, snapshot in pairs(bagChanges) do recycleBag(bag, snapshot) end
    wipe(bagChanges);
end

local function sameBagMap(a, b)
    for key, value in pairs(a) do if b[key] ~= value then return false end end
    for key in pairs(b) do if a[key] == nil then return false end end
    return true;
end

local function resetBags()
    if bagState or bagSnapshots or next(dirtyBags) or next(bagChanges)
        or next(bagDeltas) or next(pendingStarters) or next(bagSpare) then
        bagState, bagSnapshots = nil, nil;
        wipe(dirtyBags); wipe(bagChanges); wipe(bagDeltas);
        wipe(pendingStarters); wipe(bagSpare);
    end
    fullBagScan, bagAwaitingDelay = true, false;
end

local function scanBags(silent, checkpoint)
    if not enabled(ITEM) then resetBags(); return end
    local container = C_Container;
    if not container or not container.GetContainerNumSlots or not container.GetContainerItemInfo
        or not container.GetContainerItemQuestInfo then return end
    local old = bagState;
    local baseline = silent or not old;
    local lastBag = Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag or 5;
    if not number(lastBag) or lastBag > 5 then lastBag = 5 end
    local scanAll = baseline or fullBagScan or not bagSnapshots;
    -- Stage only dirty bags. A restricted read cannot mutate the last
    -- complete inventory or keep references to a partially read bag.
    fullBagScan = true;
    for bag=0,lastBag do
        if scanAll or dirtyBags[bag] or not bagSnapshots[bag] then
            local slots, valid = read(container.GetContainerNumSlots, bag);
            if not valid or not number(slots) or slots % 1 ~= 0 then discardBagChanges(); return end
            local snapshot = bagSpare[bag] or {counts={}, slots={}};
            bagSpare[bag] = nil;
            bagChanges[bag] = snapshot;
            for slot=1,slots do
                if checkpoint then checkpoint(); end
                local info, ok = read(container.GetContainerItemInfo, bag, slot);
                if not ok then discardBagChanges(); return end
                if info then
                    if type(info) ~= "table" or not number(info.itemID) or not number(info.stackCount) then
                        discardBagChanges(); return
                    end
                    local id = info.itemID;
                    snapshot.counts[id] = (snapshot.counts[id] or 0) + info.stackCount;
                    snapshot.slots[slot] = id;
                end
            end
        end
    end
    -- Commit only after every dirty bag was read reliably. An unchanged
    -- bag needs neither delta writes nor replacement of its live snapshot.
    -- Slot-only changes still update pending starter metadata locations.
    local counts = old or {};
    local snapshots = bagSnapshots or {};
    for bag, snapshot in pairs(snapshots) do
        if bag > lastBag then
            for id, count in pairs(snapshot.counts) do bagDeltas[id] = (bagDeltas[id] or 0) - count end
            snapshots[bag], bagSpare[bag] = nil, nil;
        end
    end
    for bag in pairs(bagSpare) do if bag > lastBag then bagSpare[bag] = nil end end
    for bag, snapshot in pairs(bagChanges) do
        local before = snapshots[bag];
        local equalCounts = before and sameBagMap(before.counts, snapshot.counts);
        if not equalCounts then
            if before then
                for id, count in pairs(before.counts) do bagDeltas[id] = (bagDeltas[id] or 0) - count end
            end
            for id, count in pairs(snapshot.counts) do bagDeltas[id] = (bagDeltas[id] or 0) + count end
        end
        if equalCounts and sameBagMap(before.slots, snapshot.slots) then
            recycleBag(bag, snapshot);
        else
            snapshots[bag] = snapshot;
            if before then recycleBag(bag, before); end
        end
    end
    local timestamp = not baseline and now();
    for id, delta in pairs(bagDeltas) do
        local count = (counts[id] or 0) + delta;
        counts[id] = count ~= 0 and count or nil;
        if not baseline and delta > 0 then pendingStarters[id] = timestamp + 2 end
    end
    bagState, bagSnapshots = counts, snapshots;
    wipe(bagChanges);
    wipe(bagDeltas);
    wipe(dirtyBags);
    fullBagScan = false;
    if baseline then wipe(pendingStarters); return end
    local found = false;
    for id,expires in pairs(pendingStarters) do
        if not counts[id] or timestamp > expires then pendingStarters[id] = nil end
    end
    if next(pendingStarters) then
        for bag, snapshot in pairs(snapshots) do
            for slot, id in pairs(snapshot.slots) do
                if pendingStarters[id] then
                    -- Metadata can arrive after a move: verify the slot
                    -- before attributing the quest starter to its old ID.
                    local info = read(container.GetContainerItemInfo, bag, slot);
                    if type(info) == "table" and number(info.itemID) and info.itemID == id then
                        local q = read(container.GetContainerItemQuestInfo, bag, slot);
                        if type(q) == "table" and number(q.questID) and q.questID > 0
                            and public(q.isActive) and q.isActive == false then
                            found = true; pendingStarters[id] = nil;
                        end
                    else fullBagScan = true; end
                end
            end
        end
    end
    if found then play(ITEM) end
end

local startupQuest, startupBag, soundThread, soundDomain, soundDeadline;
local function soundCheckpoint()
    if soundDeadline and debugprofilestop() >= soundDeadline then coroutine.yield(); end
end

local function recordSoundSlice(quest, started)
    local elapsed = debugprofilestop() - started;
    local field = quest and "startupSoundQuestMS" or "startupSoundBagMS";
    module[field] = math.max(module[field] or 0, elapsed);
    module.startupSoundMS = math.max(module.startupSoundMS or 0, elapsed);
end

local function completeSoundDomain(quest)
    if quest then
        startupQuest = nil;
        module.ctQuestReadBatch = nil;
        module.ctQuestSoundPending = questDirty or nil;
    else startupBag = nil; end
    if not startupQuest and not startupBag then
        module.ctStartupSoundStep = nil;
        if (questState or not anyQuestSound())
            and (bagState or not enabled(ITEM)) then
            module.scheduleTrackerStartupSound = nil;
        end
    end
end

local function cancelSoundRead(quest)
    if soundThread and soundDomain == quest then
        -- The scan has not committed. Never mix log indices or bag slots
        -- from before and after a mutation event.
        soundThread, soundDomain, soundDeadline = nil, nil, nil;
        if quest then wipe(questScratch); questPercentScratch.value = nil;
        else discardBagChanges(); end
    end
end

local function finishStartupSoundDomain(quest)
    cancelSoundRead(quest);
    local started = debugprofilestop();
    if quest then scanQuests(true);
    elseif not bagAwaitingDelay then scanBags(true);
    else silentBags = true; completeSoundDomain(false); return end
    recordSoundSlice(quest, started);
    completeSoundDomain(quest);
end

local function startupSoundStep(callbackDeadline)
    local quest = startupQuest ~= nil;
    if soundThread then quest = soundDomain; end
    if not quest and not startupBag then module.ctStartupSoundStep = nil; return true end
    if not quest and bagAwaitingDelay then
        cancelSoundRead(false);
        silentBags = true;
        completeSoundDomain(false);
        return true;
    end
    local started = debugprofilestop();
    if not soundThread then
        soundDomain = quest;
        soundThread = coroutine.create(quest and scanQuests or scanBags);
    end
    soundDeadline = callbackDeadline and math.min(callbackDeadline, started + 8.8) or started + 8.8;
    local ok, err = coroutine.resume(soundThread, true, soundCheckpoint);
    soundDeadline = nil;
    recordSoundSlice(quest, started);
    if not ok then
        cancelSoundRead(quest);
        completeSoundDomain(quest);
        error(err, 0);
    end
    if coroutine.status(soundThread) == "dead" then
        soundThread, soundDomain = nil, nil;
        completeSoundDomain(quest);
        return true;
    end
    return false;
end

local function flush()
    scheduled = false;
    -- An ordinary timer can run before the pending startup step at very
    -- low frame rates. Finish the silent snapshot before comparing deltas.
    if startupQuest and questDirty then finishStartupSoundDomain(true); end
    if startupBag and bagDirty and not bagAwaitingDelay then finishStartupSoundDomain(false); end
    local q,b,sq,sb = questDirty,bagDirty,silentQuests,silentBags;
    questDirty,bagDirty,silentQuests,silentBags = false,false,false,false;
    if (q or b) and (not q or sq and questState == nil)
        and (not b or sb and bagState == nil)
        and not startupQuest and not startupBag
        and module.scheduleTrackerStartupSound
        and type(coroutine) == "table" and type(coroutine.create) == "function"
        and type(coroutine.resume) == "function" and type(coroutine.yield) == "function"
        and type(coroutine.status) == "function"
        and module.scheduleTrackerStartupSound(startupSoundStep) then
        startupQuest = q or nil;
        startupBag = b and not bagAwaitingDelay or nil;
        if b and bagAwaitingDelay then silentBags = true; end
        if not startupQuest and not startupBag then module.ctStartupSoundStep = nil; end
        -- Each domain commits atomically before the next begins.
        -- Ordinary sound comparisons never share an incomplete snapshot.
        return;
    end
    local baselineTiming = (sq or sb) and module.startupSoundMS == nil and type(debugprofilestop) == "function" and debugprofilestop();
    if q then scanQuests(sq) end
    module.ctQuestReadBatch, module.ctQuestSoundPending = nil, nil;
    if b then
        if not bagAwaitingDelay then scanBags(sb);
        elseif sb then silentBags = true; end
    end
    if baselineTiming then module.startupSoundMS = debugprofilestop() - baselineTiming; end
end

local function queue(q,b,silent)
    if q and not anyQuestSound() then
        if questState or next(questScratch) or next(pendingTurnIns) then
            questState, questStateCount = nil, 0; wipe(questScratch); wipe(pendingTurnIns);
        end
        q = false;
    end
    if b and not enabled(ITEM) then
        resetBags(); b = false;
    end
    if silent then
        if startupQuest then q = false; end
        if startupBag then b = false; end
    end
    if not q and not b then
        if silent and not startupQuest and not startupBag
            and not anyQuestSound() and not enabled(ITEM) then module.scheduleTrackerStartupSound = nil; end
        return
    end
    questDirty = questDirty or q;
    module.ctQuestSoundPending = questDirty;
    bagDirty = bagDirty or b;
    if silent then silentQuests = silentQuests or q; silentBags = silentBags or b end
    if not scheduled then
        scheduled = true;
        -- If a timer cannot be scheduled, drain the batch instead of
        -- leaving the scheduled flag stuck until the next reload.
        if not (C_Timer and type(C_Timer.After) == "function" and pcall(C_Timer.After, .12, flush)) then
            flush();
        end
    end
end

-- Called by the sound dropdown after a real selection. Baseline silently
-- before the first enabled alert, without playing a preview.
function module:trackerSoundSelected(key)
    if key == ITEM and startupBag then finishStartupSoundDomain(false);
    elseif key ~= ITEM and startupQuest then finishStartupSoundDomain(true); end
    if key == ITEM then
        if not bagState or not enabled(ITEM) then scanBags(true) end
    elseif not questState or not anyQuestSound() then
        module.ctQuestReadBatch = nil;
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
local metadataRetryPending = false;
for _,event in ipairs({"PLAYER_LOGIN","PLAYER_ENTERING_WORLD","QUEST_LOG_UPDATE",
    "QUEST_WATCH_UPDATE","QUEST_ACCEPTED","QUEST_REMOVED","QUEST_TURNED_IN",
    "BAG_UPDATE","BAG_UPDATE_DELAYED","GET_ITEM_INFO_RECEIVED"}) do
    registerTrackerEvent(events, event);
end
events:SetScript("OnEvent", function(self,event,id)
    module.ctQuestReadBatch = nil;
    -- Explicit quest actions and delayed bag commits cannot overtake a
    -- baseline. Ordinary data bursts still coalesce in the existing queue.
    if event == "PLAYER_LOGIN" or event == "PLAYER_ENTERING_WORLD" then
        if startupQuest then cancelSoundRead(true); end
        if startupBag then cancelSoundRead(false); end
    elseif startupQuest and (event == "QUEST_LOG_UPDATE" or event == "QUEST_WATCH_UPDATE"
        or event == "QUEST_ACCEPTED" or event == "QUEST_REMOVED" or event == "QUEST_TURNED_IN") then
        finishStartupSoundDomain(true);
    elseif startupBag and event == "BAG_UPDATE" then
        cancelSoundRead(false);
    elseif startupBag and event == "BAG_UPDATE_DELAYED" then
        finishStartupSoundDomain(false);
    end
    if event == "PLAYER_LOGIN" or event == "PLAYER_ENTERING_WORLD" then
        fullBagScan, bagAwaitingDelay = true, false;
        queue(true,true,true);
    elseif event == "BAG_UPDATE" then
        if enabled(ITEM) then
            bagAwaitingDelay = true;
            if number(id) and id <= 5 and id % 1 == 0 then dirtyBags[id] = true;
            else fullBagScan = true; end
        end
    elseif event == "BAG_UPDATE_DELAYED" then
        -- Some clients or external bag changes provide no usable per-bag
        -- event. Keep the full-scan fallback for those batches.
        bagAwaitingDelay = false;
        if not next(dirtyBags) then fullBagScan = true; end
        queue(false,true,false);
        -- Some item metadata becomes available shortly after the bag event.
        if enabled(ITEM) and not metadataRetryPending and C_Timer and type(C_Timer.After) == "function" then
            metadataRetryPending = true;
            local ok = pcall(C_Timer.After, .45,function()
                metadataRetryPending = false;
                if next(pendingStarters) then queue(false,true,false) end
            end);
            if not ok then metadataRetryPending = false; end
        end
    elseif event == "GET_ITEM_INFO_RECEIVED" then
        if number(id) and pendingStarters[id] then queue(false,true,false) end
    elseif event == "QUEST_ACCEPTED" then
        if number(id) and id > 0 and id % 1 == 0 then
            if questState and questState[id] then
                questState[id] = nil; questStateCount = questStateCount - 1;
            end
            completionState(id, 0);
            pendingTurnIns[id] = nil;
        end
        queue(true,false,false);
    elseif event == "QUEST_TURNED_IN" then
        if number(id) and id > 0 and id % 1 == 0 then
            local state = completionState(id);
            if state ~= 2 and state ~= 3 then
                completionState(id, state == 1 and 3 or 2);
                pendingTurnIns[id] = true;
            end
        end
        queue(true,false,false);
    else
        queue(true,false,false);
    end
end);

end
