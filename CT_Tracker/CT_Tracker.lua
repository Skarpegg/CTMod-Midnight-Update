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

local version = trackerAPIValue(C_AddOns and C_AddOns.GetAddOnMetadata, module.name, "version");
if type(version) ~= "string" then version = trackerAPIValue(GetAddOnMetadata, module.name, "version"); end
module.version = type(version) == "string" and strmatch(version, "^([%d.]+)") or "12.3.0";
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
module._modernNativeIconSize = 18;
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
    -- Six fixed section states, not an unbounded table of quest/zone IDs.
    sectionBits = {scenario=1, recipes=2, world=4, campaign=8, quests=16, achievements=32},
    sectionMask = 0,
    textColors = {},
    worldCollapsed = {},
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
	-- Visible extents include screen clamping. Hidden native bounds can
	-- be stale after Edit Mode or a layout switch, so prefer each actual
	-- reference point then. Never attach CT or secure items to that frame.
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
		-- On Edit Mode exit the native frame may still be visible but its
		-- bounds may not yet reflect the newly saved anchor pair.
		useReferences=(editLayout.paused and not editLayout.isEditing()) or trackerAPIValue(native.IsShown, native) == false,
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
	local oldHeight = frame.ctEditModeHeight or editLayout.height(frame);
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
	if trackerReady and nativeSuppression.canApply() then modernTrackerEvents:Show(); end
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
	if selection and type(selection.IsIgnoringParentAlpha) == "function"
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
	if editLayout.isEditing() then return editLayout.hideNativeContent(frame) end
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

local function suppressBlizzardTracker()
	local blizzard = getModernObjectiveTracker();
	if not blizzard then return end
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
						and editLayout.isEditing() and nativeSuppression.canChange() then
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
		nativeSuppression.request();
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
local function captureCombatDockLayout(frame)
	if not frame or not UIParent then return combatDockLayout end
	local up = frame.ctTrackerGrowsUp == true;
	local right = frame:GetRight();
	local edge = up and frame:GetBottom() or frame:GetTop();
	if not right or not edge then return combatDockLayout end
	local scale = frame:GetEffectiveScale() / UIParent:GetEffectiveScale();
	local x, y = right * scale - (UIParent:GetLeft() or 0), edge * scale - (UIParent:GetBottom() or 0);
	local width = math.max(1, math.min(frame:GetWidth() * scale, UIParent:GetWidth() or frame:GetWidth() * scale));
	if not combatDockLayout or combatDockLayout.right ~= x or combatDockLayout.edge ~= y
		or combatDockLayout.width ~= width or combatDockLayout.scale ~= scale or combatDockLayout.upward ~= up then
		combatDockLayout = {right=x, edge=y, width=width, scale=scale, upward=up};
	end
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
	if row ~= modernTrackedQuestButton then
		arrow:ClearAllPoints();
		if row then
			arrow:SetPoint("TOPLEFT", row, "TOPLEFT", row.ctTrackerArrowOffset, -(row.ctTrackerArrowY or 3));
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
	-- Geographic polling is a pin-recovery fallback, not needed for the
	-- independent arrow when pinning is off. Zone events still sort quests.
	if pinModernTrackedQuest then
		observeModernTrackingZone();
		maintainModernZonePin();
	end
	-- Rebuild once when the visible tracked quest changes. Only that
	-- row reserves space for the navigation marker; idle ticks do not
	-- rebuild or re-read the quest log.
	local questID = not modernTrackerCollapsed and getModernSuperTrackedQuestID() or nil;
	local frame = modernTracker;
	if not frame then return end
	if pinModernTrackedQuest and not modernTrackerCollapsed then
		local desired = questID and modernQuestTitleRows[questID] and questID or nil;
		if desired ~= modernPinnedQuestID and updateModernTracker then
			-- A restricted log can prevent a pin relayout. Do not retry the
			-- same failed request at navigation polling frequency.
			local requested, now = questID or false, trackingTime();
			if frame.ctPinLayoutRequest ~= requested or now >= (frame.ctPinRetryAt or 0) then
				frame.ctPinLayoutRequest, frame.ctPinRetryAt = requested, now + 0.5;
				updateModernTracker(true);
			end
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
		return;
	end
	frame.ctArrowLayoutRequest = desired or false;
	refreshModernTrackedQuestArrow(desired);
end

function modernSelection.pollInterval(timer)
	if modernSelection.eventTracking and not modernZonePin and not modernSelection.hint then return timer and 1 or 0.5 end
	return 0.15;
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
	local active = frame.ctTrackerTickActive and not editLayout.active and not editLayout.paused;
	local visible = active and frame:IsVisible();
	local interval;
	if visible and type(ticker) == "function" and not frame.ctWatchdogFailed and not editLayout.drag then
		interval = modernSelection.pollInterval(true);
		if #questItemRows > 0 and not isModernCombatActive() then interval = math.min(interval, 0.25); end
	end
	if frame.ctWatchdogTimer and frame.ctWatchdogInterval ~= interval then modernSelection.stopWatchdog(frame); end
	if interval and not frame.ctWatchdogTimer then
		local timer = trackerAPIValue(ticker, interval, function()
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

local function getQuestSpecialItem(index, info)
	local getter = GetQuestLogSpecialItemInfo;
	if not getter then return nil, true end
	local ok, link, icon, charges, showWhenComplete = pcall(getter, index);
	if not ok or not isPublicValue(link) or not isPublicValue(icon) then return nil, false end
	if type(link) ~= "string" or link == "" or (type(icon) ~= "number" and type(icon) ~= "string") then return nil, true end
	local itemID = tonumber(link:match("item:(%d+)"));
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
	return { link = link, icon = icon, charges = charges, itemID = itemID }, readable;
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
	if not visual or visual.ctArtShown == shown then return end
	visual.ctArtShown = shown;
	if shown then visual.icon:Show(); visual.count:Show();
	else visual.icon:Hide(); visual.count:Hide(); end
end

local function hideTrackerQuestItemButtons()
	if modernTracker then modernTracker.ctItemGeometry = nil; end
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
	local hiddenItems = modernTracker and modernTracker.ctSectionCombatItems;
	local count = hideTrackerInCombat and (hiddenItems and #hiddenItems or #questItemRows) or 0;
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
	if editLayout.isEditing() then return end
	local frame = modernTracker;
	-- Progress-only quests need the same position snapshot, even when no
	-- secure item buttons exist. Never change it during combat.
	if frame and frame:IsVisible() then captureCombatDockLayout(frame); end
	if not frame or not frame:IsVisible() or modernTrackerCollapsed or not frame.scroll:IsVisible() then
		hideQuestItemButtons();
		return;
	end
	if #questItemRows == 0 then
		if frame.ctSectionCombatItems and #frame.ctSectionCombatItems > 0 and hideTrackerInCombat and ensureQuestItemOverlay() then
			hideTrackerQuestItemButtons();
			syncQuestItemCombatButtons();
		else hideQuestItemButtons(); end
		return;
	end
	if not ensureQuestItemOverlay() then hideQuestItemButtons(); return end
	local scroll = frame.scroll;
	local left, top, bottom, right = scroll:GetLeft(), scroll:GetTop(), scroll:GetBottom(), scroll:GetRight();
	if not left or not top or not bottom or not right then
		syncQuestItemCombatButtons();
		hideTrackerQuestItemButtons(); return;
	end
	local scrollOffset = scroll:GetVerticalScroll() or 0;
	local scale = scroll:GetEffectiveScale() / UIParent:GetEffectiveScale();
	local parentLeft, parentBottom = UIParent:GetLeft() or 0, UIParent:GetBottom() or 0;
	local contentWidth, padding = frame.content:GetWidth(), frame.ctTrackerContentTopPadding or 0;
	local g = frame.ctItemGeometry;
	-- The inexpensive geometry check supports dragging, scrolling and external
	-- scale/anchor changes. Rebind only on a changed snapshot or row rebuild.
	if g and g.left == left and g.top == top and g.bottom == bottom and g.right == right
		and g.offset == scrollOffset and g.scale == scale and g.parentLeft == parentLeft
		and g.parentBottom == parentBottom and g.width == contentWidth and g.padding == padding
		and g.dock == combatDockLayout and g.hideInCombat == hideTrackerInCombat then return end
	frame.ctItemGeometry = {left=left, top=top, bottom=bottom, right=right, offset=scrollOffset,
		scale=scale, parentLeft=parentLeft, parentBottom=parentBottom, width=contentWidth,
		padding=padding, dock=combatDockLayout, hideInCombat=hideTrackerInCombat};
	syncQuestItemCombatButtons();
	for i, row in ipairs(questItemRows) do
		local itemLeft = row.side == 1 and (left + 4) or (left + contentWidth - QUEST_ITEM_SIZE - 4);
		-- In upward mode a short list is bottom-aligned in the viewport.
		-- Keep the independent secure click target on the visible item art.
		local itemTop = top + scrollOffset - row.y - padding;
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
	if modernTrackerLocked or not editLayout.canApply() then return end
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
	modernTracker = frame;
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
	applyModernTrackerBackdrop();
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
			modernSelection.updateWatchdog(self);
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
		if editLayout.isEditing() or not showModernTrackerToggle then return end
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
		if editLayout.isEditing() then self:SetChecked(not self:GetChecked()); return end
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
	frame:HookScript("OnHide", function(self)
		modernSelection.stopWatchdog(self);
		editLayout.cancelDrag();
		hideQuestItemButtons();
		modernTrackerEvents:Show(); -- Wake hidden pin polling if needed.
	end);
	scroll:HookScript("OnVerticalScroll", syncQuestItemButtons);
	local itemSyncElapsed = 0;
	local trackedQuestElapsed = 0;
	frame.ctTrackerTick = function(self, elapsed)
		-- Editing is a visual preview of the last rendered quest rows.
		-- Suspend gameplay polling until the editor closes.
		if editLayout.active or editLayout.paused then return end
		-- Check the game's active quest, including selections made in the
		-- map/quest log. Only a changed pin needs a quest-row rebuild.
		trackedQuestElapsed = trackedQuestElapsed + elapsed;
		if self.ctTrackerHasWatched ~= false or modernZonePin or (autoTrackMostRecentAcceptedQuest and modernSelection.pendingAutoTrackQuestID) then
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
			if itemSyncElapsed >= (editLayout.drag and 0.05 or 0.20) then
				itemSyncElapsed = 0;
				-- The sync itself checks lockdown and editor state.
				syncQuestItemButtons();
			end
		else
			itemSyncElapsed = 0;
		end
		if self.ctTrackerHasWatched == false and #questItemRows == 0 and not modernZonePin
			and not (autoTrackMostRecentAcceptedQuest and modernSelection.pendingAutoTrackQuestID) then
			self.ctTrackerTickActive = false;
			modernSelection.updateWatchdog(self);
		end
	end;
	frame.ctTrackerTickActive = true;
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
		local owner = GameTooltip and GameTooltip.GetOwner and GameTooltip:GetOwner();
		if owner and owner.ctQuestControlTooltip then GameTooltip:Hide(); end
	end
end

function modernTrackerRowPool.take(key)
	local slots = modernTrackerRowPool.slots;
	local bucket = slots[key];
	if not bucket then
		bucket = {used = 0, active = 0, key = key};
		slots[key] = bucket;
	end
	bucket.used = bucket.used + 1;
	return bucket[bucket.used], bucket;
end

function modernTrackerRowPool.store(bucket, row)
	bucket[bucket.used] = row;
	row.ctTrackerPoolKey = bucket.key;
	return row;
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

-- Keep the original per-row color so a default swatch restores native
-- emphasis. Color-only edits repaint active FontStrings, not quest geometry.
function modernTrackerRowPool.paintTextRole(region)
    local color = modernTrackerRowPool.textColors[region.ctTrackerTextRole];
    if color then
        modernTrackerRowPool.setColor(region, color[1], color[2], color[3]);
    else
        modernTrackerRowPool.setColor(region, region.ctTrackerDefaultR, region.ctTrackerDefaultG, region.ctTrackerDefaultB);
    end
end

function modernTrackerRowPool.setTextRole(region, role, r, g, b)
    region.ctTrackerTextRole = role;
    if role then
        region.ctTrackerDefaultR, region.ctTrackerDefaultG, region.ctTrackerDefaultB = r, g, b;
        modernTrackerRowPool.paintTextRole(region);
    elseif r then
        modernTrackerRowPool.setColor(region, r, g, b);
    end
end

function modernTrackerRowPool.refreshTextRole(role)
    for key, bucket in pairs(modernTrackerRowPool.slots) do
        if (key == "quest" and role == "title") or key:find("text:", 1, true) then
            for i = 1, bucket.active do
                local row = bucket[i];
                local region = key == "quest" and row.header or row;
                if region.ctTrackerTextRole == role then modernTrackerRowPool.paintTextRole(region); end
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
	if row.ctTrackerLeft == left and row.ctTrackerRight == right and row.ctTrackerY == y then return end
	row:ClearAllPoints();
	row:SetPoint("TOPLEFT", parent, "TOPLEFT", left, -y);
	if right ~= nil then row:SetPoint("TOPRIGHT", parent, "TOPRIGHT", right, -y); end
	row.ctTrackerLeft, row.ctTrackerRight, row.ctTrackerY = left, right, y;
end

function modernTrackerRowPool.text(parent, key, font)
	-- Section fonts retain a permanent parent, just like ordinary quest rows.
	local poolKey = parent.ctTrackerSectionKey and (parent.ctTrackerSectionKey .. ":" .. key) or key;
	local fs, bucket = modernTrackerRowPool.take(poolKey);
	if not fs then
		bucket.section = parent.ctTrackerSectionKey;
		fs = modernTrackerRowPool.store(bucket, parent:CreateFontString(nil, "OVERLAY", font));
		fs:SetJustifyH(key == "bullet" and "CENTER" or "LEFT");
		fs:SetJustifyV("TOP");
		fs:SetWordWrap(key ~= "bullet");
	end
	return fs;
end

-- Native atlases are resolved once per session. Older clients may omit
-- a type; omit unavailable artwork rather than guessing at atlas names.
modernTrackerRowPool.iconSpecs = {
    campaign = {"Quest-Campaign-Available"},
    world = {"worldquest-icon"},
    incomplete = {"Quest-In-Progress-Icon-yellow", "QuestObjective"},
    complete = {"UI-QuestPoi-QuestBangTurnIn", "QuestTurnin"},
    done = {"common-icon-checkmark", nil, "Interface\\Buttons\\UI-CheckBox-Check"},
    Dungeon = {"Dungeon"},
    Raid = {"Raid"},
    Delve = {"delves-regular"},
    ["Mythic+"] = {nil, nil, 525134},
};
modernTrackerRowPool.iconCache = {};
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
    if not spec then return end
    local getter = C_Texture and C_Texture.GetAtlasInfo or GetAtlasInfo;
    for i = 1, 2 do
        local atlas = spec[i];
        if atlas and trackerAPIValue(getter, atlas) then
            modernTrackerRowPool.iconCache[key] = atlas;
            return atlas;
        end
    end
    local file = spec[3];
    modernTrackerRowPool.iconCache[key] = file and spec or false;
    return file and spec or nil;
end

function modernTrackerRowPool.hideIcon(owner, field)
    local icon = owner[field];
    if icon and icon:IsShown() then icon:Hide(); end
end

-- A texture is owned by its permanent row (or the permanent section panel
-- when the row itself is a FontString). Never allocate one on a rebuild.
function modernTrackerRowPool.placeIcon(owner, parent, field, key, x, y, pointSize, size)
    local source = modernTrackerRowPool.resolveIcon(key);
    if not source then modernTrackerRowPool.hideIcon(owner, field); return 0 end
    local icon = owner[field];
    if not icon then
        icon = parent:CreateTexture(nil, "OVERLAY");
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
            icon:Hide();
            return 0;
        end
        icon.ctNativeIcon = source;
        -- A new atlas may restore its intrinsic dimensions.
        icon.ctNativeIconSize = nil;
    end
    size = size or module._modernNativeIconSize;
    local top = y + (modernTrackerRowPool.iconRowHeight(size, pointSize) - size) / 2;
    -- Both corners define the actual rendered dimensions, rather than
    -- depending on the atlas's intrinsic size or a cached SetSize call.
    -- Only re-anchor when the dimensions or position really change.
    if icon.ctNativeIconSize ~= size or icon.ctTrackerLeft ~= x or icon.ctTrackerY ~= top
        or icon:GetWidth() ~= size or icon:GetHeight() ~= size then
        icon:ClearAllPoints();
        icon:SetSize(size, size);
        icon:SetPoint("TOPLEFT", parent, "TOPLEFT", x, -top);
        icon:SetPoint("BOTTOMRIGHT", parent, "TOPLEFT", x + size, -(top + size));
        icon.ctNativeIconSize, icon.ctTrackerLeft, icon.ctTrackerY = size, x, top;
    end
    if not icon:IsShown() then icon:Show(); end
    return size;
end

function modernTrackerRowPool.iconWidth(key, size)
    return modernTrackerRowPool.resolveIcon(key) and (size or module._modernNativeIconSize) or 0;
end

function modernTrackerRowPool.statusIcon(complete, world)
    if complete == true then return world and "done" or "complete" end
    if complete == false then return "incomplete" end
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
			row:ClearAllPoints();
			row.ctTrackerLeft, row.ctTrackerRight, row.ctTrackerY = nil, nil, nil;
            modernTrackerRowPool.hideIcon(row, "ctTypeIcon");
            modernTrackerRowPool.hideIcon(row, "ctStatusIcon");
            if row.ctWorldDisclosure then
                row.ctWorldDisclosure:Hide();
                row.ctWorldDisclosure.ctQuestID = nil;
            end
			if key == "quest" then
				row.ctQuestID, row.ctTrackerArrowOffset, row.ctTrackerArrowY = nil, nil, nil;
				modernTrackerRowPool.setText(row.header, "");
				row.header:Hide();
				if row.disclosure then
					row.disclosure:Hide();
					modernTrackerRowPool.setText(row.disclosure.label, "");
				end
			else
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
	local label = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
	label:SetPoint("CENTER", bar, "CENTER", 0, 0);
	label:SetTextColor(1, 1, 1);
	if label.SetShadowColor then label:SetShadowColor(0, 0, 0, 1); end
	if label.SetShadowOffset then label:SetShadowOffset(1, -1); end
	bar.progressLabel = label;
	bar:HookScript("OnSizeChanged", function(self)
		if self.ctProgressPainted then module.setTrackerProgressPreviewPercent(self, self.ctProgressPercent); end
	end);
	return bar;
end

local function setTrackerProgressBarPercent(bar, percent)
	local width = bar:GetWidth() or 0;
	local mode = module._modernProgressBarColorMode;
	local paletteVersion = module._progressPaletteVersion or 0;
	if bar.ctProgressPainted and bar.ctProgressPercent == percent and bar.ctProgressWidth == width
		and bar.ctProgressMode == mode and bar.ctProgressPaletteVersion == paletteVersion then return end
	bar.ctProgressPainted, bar.ctProgressPercent, bar.ctProgressWidth = true, percent, width;
	bar.ctProgressMode, bar.ctProgressPaletteVersion = mode, paletteVersion;
	local fraction = percent and math.max(0, math.min(1, percent / 100)) or 0;
	local statusTexture = bar.GetStatusBarTexture and bar:GetStatusBarTexture();
	local custom = module._modernProgressBarColorMode == "Custom Gradient";
	if custom and not bar.customGradientSegments then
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
	end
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
	bar.progressLabel:SetText(percent ~= nil and (math.floor(percent) .. "%") or "-");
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
	modernTrackerRowPool.position(bar, parent, 2 + (leftInset or 0) + trackerBulletWidth(), -4 - (rightInset or 0), y + topInset);
	setTrackerProgressBarPercent(bar, percent);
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
	local marker = modernTrackerRowPool.text(parent, "bullet", objectiveFont);
	modernTrackerRowPool.setText(marker, "\226\128\162");
	local font, _, flags = marker:GetFont();
	local metric = marker.ctBulletMetric;
	local normalSize, measureWidth = module._modernObjectiveTextSize, math.max(bulletWidth, module._modernObjectiveTextSize);
	local scale = parent:GetEffectiveScale();
	if not metric or metric.font ~= font or metric.flags ~= flags or metric.normalSize ~= normalSize
		or metric.bulletSize ~= modernObjectiveBulletSize or metric.width ~= measureWidth or metric.scale ~= scale then
		-- Only widen the marker for a fresh metric measurement.
		marker:SetWidth(measureWidth);
		module.setTrackerFontSize(marker, normalSize);
		metric = {font=font, flags=flags, normalSize=normalSize, bulletSize=modernObjectiveBulletSize,
			width=measureWidth, scale=scale, normal=marker:GetStringHeight()};
		marker.ctBulletMetric = metric;
	end
	local normalHeight = metric.normal;
	if marker:GetWidth() ~= bulletWidth then marker:SetWidth(bulletWidth); end
	module.styleTrackerObjectiveBullet(marker, finished, progress);
	if not metric.marker then metric.marker = marker:GetStringHeight(); end
	-- Center the first line of body text beside the larger bullet.
	-- Include the text offset in the row height so wrapped objectives
	-- and neighboring bullets never overlap.
	local markerHeight = metric.marker;
	local textOffset = math.max(0, (markerHeight - normalHeight) / 2);
	local markerOffset = math.max(0, (normalHeight - markerHeight) / 2);
	modernTrackerRowPool.position(marker, parent, 2 + (leftInset or 0), nil, y + markerOffset);
	local line = addTrackerText(parent, text, y + textOffset, objectiveFont, 1, yellow and 0.82 or 1, yellow and 0 or 1, (leftInset or 0) + bulletWidth, rightInset, module._modernObjectiveTextSize, "objective");
	if not marker:IsShown() then marker:Show(); end
	local padding = module._modernQuestTextPadding;
	return math.max(14, markerOffset + markerHeight + padding, textOffset + line:GetStringHeight() + padding);
end

local function trackerZoneName(value)
	if isPublicValue(value) and type(value) == "string" and value ~= "" then return value end
end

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
		if cached then cache[mapID] = cached; return cached.id, cached.name end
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
	local watchedQuestIDs;
	local watchAt = C_QuestLog and (C_QuestLog.GetQuestIDForQuestWatchIndex or C_QuestLog.GetQuestIDForQuestWatch);
	if C_QuestLog and C_QuestLog.GetNumQuestWatches and watchAt then
		local count = trackerAPIValue(C_QuestLog.GetNumQuestWatches);
		if validLogCount(count) then
			watchedQuestIDs = {};
			for index = 1, count do
				local questID = trackerAPIValue(watchAt, index);
				if trackerMapID(questID) then
					watchedQuestIDs[questID] = true;
				else
					return nil, false;
				end
			end
		else
			return nil, false;
		end
	end
	return watchedQuestIDs, true;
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
	if trackerMapID(campaignID) then
		-- Older clients may omit the normal-sort flag from log records.
		if normal == nil and trackerAPIValue(C_CampaignInfo and C_CampaignInfo.SortAsNormalQuest, campaignID) == true then return false end
		return true;
	end
	-- The modern metadata is normally sufficient. Consult the native
	-- fallback only when neither a usable classification nor ID is present.
	if not isPublicValue(classification) or not isPublicValue(campaignID) then return false end
	if classification ~= nil or campaignID ~= nil then return false end
	return trackerAPIValue(C_CampaignInfo and C_CampaignInfo.IsCampaignQuest, info.questID) == true;
end

local function collectTrackerQuests(numEntries, watchedQuestIDs, skipVisualOrder, playerMap, realZoneName)
	local entries, campaignEntries, complete = {}, {}, true;
	if modernSelection.id and watchedQuestIDs and not watchedQuestIDs[modernSelection.id]
		and not zonePinGuardActive() then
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
	local heldQuestID = zonePinGuardActive() and modernZonePin.id or nil;
	-- A complete, empty watch list needs no quest-log scan or zone map
	-- traversal. Retain the temporary zone pin exception.
	if watchedQuestIDs and not heldQuestID and not next(watchedQuestIDs) then return entries, nil, nil, true end
	local pinnedEntry;
	local cache, zoneIDsByName = {}, {};
	local currentID, currentName;
	if sortModernQuestsByZone and not skipVisualOrder then
		local now = trackingTime();
		if not modernTrackerRowPool.zoneMetadata or now >= (modernTrackerRowPool.zoneMetadataExpiry or 0) then
			modernTrackerRowPool.zoneMetadata = {};
			modernTrackerRowPool.zoneMetadataCount = 0;
			modernTrackerRowPool.zoneMetadataExpiry = now + 30;
		end
	end
	if sortModernQuestsByZone and not skipVisualOrder then
		playerMap = playerMap or trackerMapID(trackerAPIValue(C_Map and C_Map.GetBestMapForUnit, "player"));
		currentID, currentName = resolveTrackerZone(playerMap, cache);
		currentName = currentName or realZoneName or trackerZoneName(trackerAPIValue(GetRealZoneText))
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
	local function makeEntry(index, info, header)
		local entry = {index=index, info=info, header=header};
		entry.campaign = not skipVisualOrder and module.isTrackerCampaignQuest(info);
		if sortModernQuestsByZone and not skipVisualOrder and not entry.campaign then
			local id = info.questID;
			local mapID = trackerMapID(trackerAPIValue(GetQuestUiMapID, id, true));
			if not mapID then mapID = trackerMapID(trackerAPIValue(C_QuestLog.GetQuestUiMapID, id, true)); end
			if not mapID then mapID = trackerMapID(trackerAPIValue(C_TaskQuest and C_TaskQuest.GetQuestZoneID, id)); end
			entry.zoneID, entry.zoneName = resolveTrackerZone(mapID, cache);
		end
		return entry;
	end
	local function append(entry)
		-- A world quest rendered in its own section must not duplicate a
		-- quest-log entry. Only filter IDs we actually collected.
		if module.TrackerSections and module.TrackerSections.worldIDs[entry.info.questID] then return end
		rememberZone(entry.zoneID, entry.zoneName);
		if activeQuestID and entry.info.questID == activeQuestID then
			pinnedEntry = pinnedEntry or entry;
		elseif entry.campaign then
			campaignEntries[#campaignEntries+1] = entry;
		else
			entries[#entries + 1] = entry;
		end
	end
	-- Resolve only watched log indices when the API supplies a complete
	-- watch list. Fall back to the sequential scan for missing indices,
	-- inaccessible records, or quests needing their original zone header.
	local indexed, logReads;
	local function readLogEntry(index, remember)
		local info = logReads and logReads[index];
		if info == nil then
			info = module.readTrackerQuestData("info", index);
			if remember then logReads[index] = info; end
		end
		return info;
	end
	if watchedQuestIDs then
		indexed, logReads = {}, {};
		local function appendIndexed(id)
			local index = trackerAPIValue(C_QuestLog.GetLogIndexForQuestID, id);
			if not trackerMapID(index) or index > numEntries then return false end
			local info = readLogEntry(index, true);
			if type(info) ~= "table" or not isPublicValue(info.isHeader)
				or info.isHeader or not trackerMapID(info.questID) or info.questID ~= id then return false end
			local entry = makeEntry(index, info);
			if sortModernQuestsByZone and not skipVisualOrder and not entry.campaign and not entry.zoneName then return false end
			indexed[#indexed+1] = entry;
			return true;
		end
		-- Avoid cloning the watch set simply to add a held quest.
		for id in pairs(watchedQuestIDs) do
			if not appendIndexed(id) then indexed = nil; break end
		end
		if indexed and heldQuestID and not watchedQuestIDs[heldQuestID] and not appendIndexed(heldQuestID) then indexed = nil end
	end
	if indexed then
		table.sort(indexed, function(a,b) return a.index < b.index end);
		for _, entry in ipairs(indexed) do append(entry); end
	else
		local header;
		for index = 1, numEntries do
			local info = readLogEntry(index);
			if type(info) == "table" and isPublicValue(info.isHeader) then
				if info.isHeader then
					header = trackerZoneName(info.title);
				elseif trackerMapID(info.questID)
					and (not watchedQuestIDs or watchedQuestIDs[info.questID]
						or info.questID == heldQuestID) then
					append(makeEntry(index, info, header));
				elseif not trackerMapID(info.questID) then complete = false; end
			else complete = false; end
		end
	end
	local ordered = {};
	if pinnedEntry then
		pinnedEntry.zoneHeading = "Tracked Quest";
		pinnedEntry.pinned = true;
		table.insert(ordered, pinnedEntry);
	end
	local pinnedID = pinnedEntry and pinnedEntry.info.questID or nil;
	-- The campaign always follows the pin, even when the user disables
	-- geographical sorting. A pinned campaign quest appears only once.
	for i, entry in ipairs(campaignEntries) do
		if i == 1 then entry.zoneHeading = "Campaign"; end
		ordered[#ordered+1] = entry;
	end
	if not sortModernQuestsByZone or skipVisualOrder then
		-- Keep ordinary quests in log order. Mark the section boundary
		-- for reversed growth even when there are no zone headings.
		if entries[1] then entries[1].zoneHeading = "Quests"; end
		for _, entry in ipairs(entries) do table.insert(ordered, entry); end
		return ordered, nil, pinnedID, complete;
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
			group = { name=name or (isCurrent and "Current zone" or "Other quests"),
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
	-- mistaken for part of the Tracked Quest heading.
	local showHeadings = pinnedEntry ~= nil or #campaignEntries > 0 or #groups > 1 or (#groups == 1 and not groups[1].unknown);
	for _, group in ipairs(groups) do
		for n, entry in ipairs(group.entries) do
			if n == 1 and showHeadings then
				entry.zoneHeading = group.name;
				entry.currentZone = group.current;
			end
			table.insert(ordered, entry);
		end
	end
	return ordered, currentKey, pinnedID, complete;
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
	frame:SetScript("OnUpdate", nil);
end

function module.startTrackerClock(frame, interval, update, fallback)
	if frame.ctActivityClock then return end
	local create = C_Timer and C_Timer.NewTicker;
	if type(create) == "function" and not frame.ctActivityClockFailed then
		local timer = trackerAPIValue(create, interval, function()
			if frame:IsVisible() then update(frame, interval);
			else module.stopTrackerClock(frame); end
		end);
		if timer and type(timer.Cancel) == "function" then
			frame.ctActivityClock = timer;
			frame:SetScript("OnUpdate", nil);
			return;
		end
		frame.ctActivityClockFailed = true;
	end
	frame:SetScript("OnUpdate", fallback);
end

local function hideCombatProgressDock()
	if combatProgressDock then
		if combatProgressDock:IsShown() then combatProgressDock:Hide(); end
		combatProgressDock.ctLayoutSnapshot = nil;
	end
	wipe(combatProgressEntries);
end

local function updateCombatProgressValues(cache)
	if not combatProgressDock or not combatProgressDock:IsShown() then return end
	cache = cache or {};
	local percentCache = {};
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
		local ordered = collectTrackerQuests(numEntries, watched);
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
			if elapsedTotal >= 0.25 then elapsedTotal = 0; updateCombatProgressValues(); end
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
		bar.questTitle:SetText(entry.title);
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
	for i = #entries + 1, #combatProgressBars do combatProgressBars[i]:Hide(); end
	combatProgressDock:Show();
	updateCombatProgressValues(objectiveCache);
end

-- Each quest slot owns its title and optional disclosure. Click handlers
-- are installed once and always read the current quest ID from the slot.
function modernTrackerRowPool.quest(parent)
	local questButton, bucket = modernTrackerRowPool.take("quest");
	if questButton then return questButton end
	questButton = CreateFrame("Button", nil, parent);
	questButton:SetHeight(18);
	questButton:SetHitRectInsets(0, 0, 0, 0);
	questButton:RegisterForClicks("LeftButtonUp", "RightButtonUp");
	local header = questButton:CreateFontString(nil, "OVERLAY", "GameFontNormal");
	header:SetJustifyH("LEFT");
	header:SetJustifyV("TOP");
	header:SetWordWrap(true);
	header:SetTextColor(1, 0.82, 0);
	questButton.header = header;
	questButton:SetScript("OnClick", function(self, button)
		local questID = self.ctQuestID;
		if editLayout.isEditing() or not questID then return end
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
		if editLayout.isEditing() or not questID or not showModernQuestControlTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT");
		GameTooltip:SetText("Quest controls");
		if getModernSuperTrackedQuestID() == questID then
			if modernZonePin and getGameSuperTrackedQuestID() ~= questID then
				GameTooltip:AddLine("Pinned quest (navigation temporarily unavailable)", 1, 0.84, 0);
			else
				GameTooltip:AddLine("Tracked Quest", 1, 0.84, 0);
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
	return modernTrackerRowPool.store(bucket, questButton);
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
		if editLayout.isEditing() or not questID or not showModernQuestDisclosure then return end
		modernQuestCollapsed[questID] = not modernQuestCollapsed[questID] or nil;
		updateModernTracker();
	end);
	questButton.disclosure = disclosure;
	return disclosure;
end

-- Keep model preparation and rendering in small, separate functions to
-- stay within WoW's local/upvalue limits.
-- Store only the scalars actually rendered, including the resolved title
-- color, objective text/percent and item shortcut. This is safe to compare
-- across events and avoids a second objective API read during rendering.
function modernTrackerRowPool.prepare(entry, playerLevel, percentCache)
	local index, info = entry.index, entry.info;
	local id = info.questID;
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
	local item, itemReadable = getQuestSpecialItem(index, info);
	local reliable = itemReadable and rawTitle ~= nil;
	if displayLevels and (not isPublicValue(info.level) or not isPublicValue(info.difficultyLevel)) then reliable = false; end
	local model = {id=id, title=name, rawTitle=baseTitle,
		heading=entry.zoneHeading, current=entry.currentZone, pinned=entry.pinned, campaign=not not entry.campaign,
		collapsed=not not modernQuestCollapsed[id], item=item, objectives={},
        complete=module.readTrackerQuestCompletion(id, info)};
	if not model.collapsed then
		local objectives = module.readTrackerQuestData("objectives", id);
		if type(objectives) == "table" then
			for i, objective in ipairs(objectives) do
				if not trackerReadableTable(objective) then
					reliable = false;
				else
					if reliable then
						for _, field in ipairs(questReadFields.objectives) do
							if not isPublicValue(objective[field]) then reliable = false; break; end
						end
					end
					-- Validate the nested record once; restricted fields still
					-- go through the scalar guards before comparisons or arithmetic.
					local text = trackerZoneName(objective.text) or "";
					local bar = isProgressBarType(objective.type) or isProgressBarType(objective.objectiveType);
					if text ~= "" or bar then
						local finished = isPublicValue(objective.finished) and objective.finished == true;
						local required, fulfilled = objective.numRequired, objective.numFulfilled;
						local progress, percent;
						if bar then
							percent = getTrackerProgressPercent(id, finished, required, fulfilled, percentCache);
							if percent ~= nil then progress = percent / 100 end
							if text == "" then text = "Progress" end
						elseif validObjectiveCount(required) and required > 0 and validObjectiveCount(fulfilled) then
							text = text .. " (" .. fulfilled .. "/" .. required .. ")";
							progress = math.min(1, fulfilled / required);
						end
						model.objectives[#model.objectives+1] = {index=i, text=text, bar=bar,
							finished=finished, progress=progress, percent=percent};
					end
				end
			end
		else reliable = false; end
	end
	return model, reliable;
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

local function renderModernTrackerQuest(frame, entry, y)
	local name, objectives, questItem = entry.title, entry.objectives, entry.item;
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
	questButton.ctQuestID = entry.id;
	modernTrackerRowPool.position(questButton, frame.content, titleLeftInset, -4 - titleRightInset, y);
	local disclosure;
	if showModernQuestDisclosure then
		disclosure = modernTrackerRowPool.disclosure(questButton);
		modernTrackerRowPool.setText(disclosure.label, entry.collapsed and "+" or "-");
		if not disclosure:IsShown() then disclosure:Show(); end
	elseif questButton.disclosure and questButton.disclosure:IsShown() then
		questButton.disclosure:Hide();
	end
	-- The active arrow precedes the native icons so the final icon stays
	-- adjacent to the title. Only that quest reserves the arrow's width.
	local tracked = frame.ctLayoutTrackedQuestID == entry.id;
	local arrowWidth = tracked and QUEST_TRACK_ARROW_SIZE or 0;
	local arrowOffset = disclosure and disclosure:GetWidth() or 2;
	local iconStart = arrowOffset + arrowWidth;
	local typeKey = entry.campaign and "campaign";
	local statusKey = modernTrackerRowPool.statusIcon(entry.complete);
	local iconEnd = iconStart + modernTrackerRowPool.placeIcon(questButton, questButton, "ctTypeIcon", typeKey, iconStart, 0);
	iconEnd = iconEnd + modernTrackerRowPool.placeIcon(questButton, questButton, "ctStatusIcon", statusKey, iconEnd, 0);
	local hasIcon = iconEnd > iconStart;
	local rowHeight = modernTrackerRowPool.iconRowHeight(hasIcon and module._modernNativeIconSize);
	local controlOffset = (rowHeight - 18) / 2;
	if disclosure then modernTrackerRowPool.position(disclosure, questButton, 0, nil, controlOffset); end
	questButton.ctTrackerArrowOffset, questButton.ctTrackerArrowY = arrowOffset, 3 + controlOffset;
	modernQuestTitleRows[entry.id] = questButton;
	local header = questButton.header;
	local textInset = iconEnd + ((hasIcon or tracked) and QUEST_TITLE_ICON_GAP or 0);
	local textY = modernTrackerRowPool.iconTextOffset(rowHeight, module._modernQuestTitleTextSize);
	-- Keep a readable full-width title when the controls and a collapsed
	-- quest's item shortcut leave too little space at very narrow widths.
	local available = frame.content:GetWidth() - titleLeftInset - titleRightInset - 4;
	if (hasIcon or tracked) and available - 2 - textInset < 56 then
		local moveArrow = tracked and iconEnd > available;
		if moveArrow then
			-- Reclaim the arrow slot before wrapping the icon line.
			local x = arrowOffset + modernTrackerRowPool.placeIcon(questButton, questButton, "ctTypeIcon", typeKey, arrowOffset, 0);
			iconEnd = x + modernTrackerRowPool.placeIcon(questButton, questButton, "ctStatusIcon", statusKey, x, 0);
		end
		if iconEnd > available and typeKey and statusKey then
			-- At 48px a collapsed campaign with an item may need two
			-- icon lines. Keep both at full size, clear of the item.
			modernTrackerRowPool.placeIcon(questButton, questButton, "ctStatusIcon", statusKey, 2, rowHeight);
			rowHeight = rowHeight * 2;
		end
		textInset, textY = 2, rowHeight;
		if moveArrow then
			questButton.ctTrackerArrowOffset, questButton.ctTrackerArrowY = 2, rowHeight + 2;
			textInset = 2 + arrowWidth + QUEST_TITLE_ICON_GAP;
			rowHeight = rowHeight + 18;
		end
	end
	modernTrackerRowPool.position(header, questButton, textInset, -2, textY);
	module.setTrackerFontSize(header, module._modernQuestTitleTextSize);
	modernTrackerRowPool.setTextRole(header, "title", 1, 0.82, 0);
	modernTrackerRowPool.setText(header, name);
	if not header:IsShown() then header:Show(); end
	local headerHeight = math.max(itemBesideTitle and QUEST_ITEM_SIZE or 18, rowHeight, textY + header:GetStringHeight() + 1);
	if questButton:GetHeight() ~= headerHeight then questButton:SetHeight(headerHeight); end
	if not questButton:IsShown() then questButton:Show(); end
	y = y + headerHeight + module._modernQuestTextPadding;
	local itemY = y;
	if questItem and not modernTrackerCollapsed then
		addQuestItemVisual(frame, questItem, itemBesideTitle and headerY or itemY);
	end
	for _, objective in ipairs(objectives) do
		y = y + addTrackerObjective(frame.content, objective.text, y, objective.finished, objectiveLeftInset, objectiveRightInset, objective.progress, entry.campaign);
		if objective.bar then
			y = y + addTrackerProgressBar(frame.content, y, objective.percent, objectiveLeftInset, objectiveRightInset, entry.id, entry.rawTitle, objective.index);
		end
	end
	if questItem and not itemBesideTitle then y = math.max(y, itemY + QUEST_ITEM_SIZE + module._modernQuestTextPadding); end
	-- Keep a small separator between quests without adding blank rows.
	y = y + 4;
	return y;
end

function modernTrackerRowPool.retireSections(models, combatOnly)
	local sections = module.TrackerSections;
	if not sections then return end
	for key, panel in pairs(sections.frames) do
		local visible;
		for _, model in ipairs(models or {}) do
			if model.key == key then visible = true; break end
		end
		if not visible and (not combatOnly or sections.isCombatContent(key)) then
			if sections.hideMythicTimer then sections.hideMythicTimer(panel); end
			if panel:IsShown() then panel:Hide(); end
			panel.ctRenderedModel = nil;
		end
	end
end

function modernTrackerRowPool.retainSectionRows(panel)
	-- A section's FontStrings keep their permanent parent. Unchanged
	-- content can move as one frame instead of remeasuring every row.
	for _, bucket in pairs(modernTrackerRowPool.slots) do
		if bucket.section == panel.ctTrackerSectionKey then bucket.used = bucket.active end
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

function modernTrackerRowPool.toggleSection(button)
	local key = button.ctSectionKey;
	local bit = modernTrackerRowPool.sectionBits[key];
	-- Secure quest-item targets cannot be repositioned during combat.
	if not bit or not button.ctSectionLine or not button:IsVisible() or questItemInCombat() or editLayout.isEditing() then return end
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
			button:RegisterForClicks("LeftButtonUp");
			button:SetScript("OnClick", modernTrackerRowPool.toggleSection);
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
		for _, segment in ipairs(line.ctDividerSegments or {}) do segment:Hide(); end
		line.ctDividerMode = nil; -- re-show the pooled segments on reuse.
	end
	pool.active = pool.used;
end

function modernTrackerRowPool.isPrioritySection(model)
	return model.key == "scenario" or model.key == "recipes" or model.key == "world";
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

function modernTrackerRowPool.worldTitle(panel, entry, y, width, combat)
    local collapsed = showModernQuestDisclosure and not not modernTrackerRowPool.worldCollapsed[entry.questID];
    local status = modernTrackerRowPool.statusIcon(entry.complete, true);
    local disclosureShown = showModernQuestDisclosure and not combat;
    local start = disclosureShown and 18 or 0;
    local size = modernTrackerRowPool.fixedActivityIconSize;
    local iconWidth = modernTrackerRowPool.iconWidth("world", size) + modernTrackerRowPool.iconWidth(status, size);
    local rowHeight = modernTrackerRowPool.iconRowHeight(iconWidth > 0 and size);
    local textY = modernTrackerRowPool.iconTextOffset(rowHeight, module._modernQuestTitleTextSize);
    local textInset = start + iconWidth + (iconWidth > 0 and QUEST_TITLE_ICON_GAP or 0);
    if iconWidth > 0 and width - 6 - textInset < 56 then
        textInset, textY = 0, rowHeight;
    end
    local title = addTrackerText(panel, entry.title, y + textY, "GameFontNormal", 1, 0.82, 0,
        textInset,
        nil, module._modernQuestTitleTextSize, "title", ":worldTitle");
    local button = title.ctWorldDisclosure;
    if disclosureShown then
        if not button then
            button = CreateFrame("Button", nil, panel);
            button:SetSize(18, 18);
            button:RegisterForClicks("LeftButtonUp");
            button.label = button:CreateFontString(nil, "OVERLAY", "GameFontNormal");
            button.label:SetAllPoints();
            button.label:SetJustifyH("CENTER");
            button:SetScript("OnClick", function(self)
                if editLayout.isEditing() or not showModernQuestDisclosure or not self.ctQuestID then return end
                local states = modernTrackerRowPool.worldCollapsed;
                states[self.ctQuestID] = not states[self.ctQuestID] or nil;
                updateModernTracker();
            end);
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
    x = x + modernTrackerRowPool.placeIcon(title, panel, "ctTypeIcon", "world", x, y, nil, size);
    modernTrackerRowPool.placeIcon(title, panel, "ctStatusIcon", status, x, y, nil, size);
    return title, collapsed, math.max(rowHeight, textY + title:GetStringHeight() + 1);
end

function modernTrackerRowPool.renderSections(frame, models, y, upward, reuseRows, priority, combat)
	local sections = module.TrackerSections;
	if not sections or not models then return y end
	local parent = frame.content;
	for i = 1, #models do
		local model = models[upward and (#models + 1 - i) or i];
		local panel = sections.frames[model.key];
		if modernTrackerRowPool.isPrioritySection(model) == priority
			and (not combat or (sections.isCombatContent(model.key)
				and not (panel and panel.IsProtected and panel:IsProtected()))) then
			local collapsed = modernTrackerRowPool.sectionCollapsed(model.key);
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
				local rowY = 0;
				local yellow = model.key == "achievements" or model.key == "world";
				if model.title ~= "" then
					if yellow or model.key == "scenario" then
						local activityIcon = model.key == "scenario" and model.title or nil;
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
					else rowY = addTrackerZoneHeading(panel, model.title, 0, false, false, true); end
				end
				if model.key == "scenario" and (collapsed or not (model.entries[1] and model.entries[1].mythic)) then sections.hideMythicTimer(panel); end
				local usedBars = 0;
				if not collapsed and model.stale then
					local note = addTrackerText(panel, #model.entries > 0 and "Unable to refresh - last available data" or "Data temporarily unavailable", rowY, "GameFontDisableSmall", 0.5, 0.5, 0.5);
					rowY = rowY + note:GetStringHeight() + 3;
				end
				if not collapsed then
					for _, entry in ipairs(model.entries) do
						local title, entryCollapsed, titleHeight;
						if model.key == "world" then
							title, entryCollapsed, titleHeight = modernTrackerRowPool.worldTitle(panel, entry, rowY, parent:GetWidth(), combat);
						else
							title = addTrackerText(panel, entry.title, rowY, "GameFontNormal", 1, 0.82, 0, nil, nil, module._modernQuestTitleTextSize, "title");
						end
						rowY = rowY + (titleHeight or math.max(18, title:GetStringHeight()+1)) + module._modernQuestTextPadding;
						if not entryCollapsed then
							if entry.mythic then
								rowY = sections.renderMythicTimer(panel, entry.mythic, rowY);
								local affixes = addTrackerText(panel, "Affixes: " .. entry.mythic.affixes, rowY, "GameFontHighlightSmall", 1, 0.82, 0, nil, nil, module._modernObjectiveTextSize, "objective");
								rowY = rowY + affixes:GetStringHeight() + 4;
							end
							if entry.note then
								local note = addTrackerText(panel, entry.note, rowY, "GameFontDisableSmall", yellow and 1 or 0.5, yellow and 0.82 or 0.5, yellow and 0 or 0.5, nil, nil, module._modernObjectiveTextSize, "objective");
								rowY = rowY + note:GetStringHeight() + module._modernQuestTextPadding;
							end
							for _, objective in ipairs(entry.objectives) do
								rowY = rowY + addTrackerObjective(panel, objective.text, rowY, objective.finished, 0, 0, objective.progress, yellow);
								if objective.percent ~= nil then
									usedBars = usedBars + 1;
									local bar = panel.bars[usedBars];
									if not bar then bar = createTrackerProgressBar(panel); panel.bars[usedBars] = bar end
									modernTrackerRowPool.position(bar, panel, 2 + trackerBulletWidth(), -4, rowY + 1);
									setTrackerProgressBarPercent(bar, objective.percent);
									if not bar:IsShown() then bar:Show(); end
									rowY = rowY + 18 + module._modernQuestTextPadding;
								end
							end
						end -- individual world quest collapse
						rowY = rowY + 4;
					end
				end
				for j = usedBars + 1, (panel.usedBars or 0) do panel.bars[j]:Hide(); end
				panel.usedBars = usedBars;
				panel.ctRenderedModel, panel.ctRenderedCollapsed = model, collapsed;
				if rowY > 0 then
					if panel:GetHeight() ~= rowY then panel:SetHeight(rowY); end
					if not panel:IsShown() then panel:Show(); end
					y = y + rowY + 3;
				elseif panel:IsShown() then panel:Hide(); end
			end
		end
	end
	return y;
end

-- Keep the activity dock independent of both secure item layers and
-- Blizzard's tracker. Position it after the existing item and progress
-- docks using the same pre-combat UIParent anchor and growth direction.
function modernTrackerRowPool.hideCombatActivities()
	local dock = modernTrackerRowPool.combatActivityDock;
	if not dock or not dock.ctModels then return end
	if dock:IsShown() then dock:Hide(); end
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
			end
		end
	end
	dock.ctModels = nil;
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
		dock:EnableMouse(false);
		dock:SetFrameStrata("MEDIUM");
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
		and dock.ctDividerSize == module._modernDividerSize and dock:IsShown() then return end
	-- Advance only the activity pools. Other section rows and ordinary
	-- quest rows are hidden with the tracker and remain untouched.
	modernTrackerRowPool.beginLayout(true);
	for key, panel in pairs(sections.frames) do
		if not sections.isCombatContent(key) then modernTrackerRowPool.retainSectionRows(panel); end
	end
	modernTrackerRowPool.retireSections(models, true);
	if dock.ctTrackerSeparators then dock.ctTrackerSeparators.used = 0; end
	local height = modernTrackerRowPool.renderSections(dock, models, 3, layout.upward,
		reuseRows and not widthChanged, true, true);
	modernTrackerRowPool.finishSeparators(dock);
	modernTrackerRowPool.finishLayout();
	if dock:GetHeight() ~= height then dock:SetHeight(height); end
	dock.ctModels, dock.ctUpward, dock.ctDividerSize = models, layout.upward, module._modernDividerSize;
	if height > 3 then
		if not dock:IsShown() then dock:Show(); end
	elseif dock:IsShown() then dock:Hide(); end
end

function modernTrackerRowPool.refreshCombatDocks(activitiesOnly, reuseRows)
	if not hideTrackerInCombat or not isModernCombatActive() or editLayout.isEditing()
		or not trackerWasShownBeforeCombat or modernTrackerCollapsed then
		hideCombatProgressDock();
		modernTrackerRowPool.hideCombatActivities();
		return;
	end
	-- Read only the visible activity feeds, before collecting ordinary
	-- progress bars, so watched world quests cannot appear twice.
	local sections = module.TrackerSections;
	local models = sections and sections.collect(true);
	if not activitiesOnly then refreshCombatProgressDock(); end
	modernTrackerRowPool.refreshCombatActivities(models, reuseRows);
end

function modernTrackerRowPool.questSection(entry)
	if entry.pinned then return nil end
	return entry.campaign and "campaign" or "quests";
end

function modernTrackerRowPool.renderQuestRange(frame, models, first, last, y)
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
			end
		end
		i = ending + 1;
	end
	return y, collapsed;
end

function editLayout.pause(frame)
	if not nativeSuppression.canChange() then return end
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
	if editLayout.active and editLayout.paused then return end
	editLayout.cancelDrag();
	editLayout.cancelHeightGesture();
	editLayout.active = true;
	editLayout.dirty = true;
	if not trackerReady or isModernCombatActive() then return end
	nativeSuppression.restore();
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
	-- In Edit Mode preview the full native height, not the saved 1600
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
	if modernTrackerEvents.ctDataWake then
		modernTrackerEvents.ctDataWake:Cancel();
		modernTrackerEvents.ctDataWake = nil;
	end
	-- An ordinary event or forced layout always wins over a content-only
	-- request. Keep the two dirty flags independent until consumed.
	sectionsOnly = sectionsOnly and onlyIfChanged and not modernTrackerEvents.ctTrackerDirty
		and not modernTrackerEvents.ctTrackerForceLayout and not modernTrackerEvents.ctSelectionDirty
		and not module.ctQuestSoundPending;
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
	if editLayout.isEditing() then
		suppressBlizzardTracker();
		if not frame.ctEditorPreview then
			editLayout.pause(frame);
			editLayout.request();
		end
		return;
	end
	-- Read the native frame before hiding it, especially immediately after
	-- it was visible in Edit Mode. Hidden frames may not yet have a rect.
	local editHeightChanged = editLayout.refresh(frame);
	suppressBlizzardTracker();
	if editHeightChanged then onlyIfChanged = false; end
	if hideTrackerInCombat and isModernCombatActive() then
		-- Scenario/world events refresh the activity dock without scanning
		-- ordinary quests. Recipe and achievement feeds stay deferred.
		local activitiesOnly = sectionsOnly and combatVisibilityCaptured;
		if not combatVisibilityCaptured then
			trackerWasShownBeforeCombat = frame:IsShown();
			combatVisibilityCaptured = true;
		end
		frame.ctTrackerRenderSnapshot = nil;
		if frame:IsShown() then frame:Hide(); end
		modernTrackerRowPool.refreshCombatDocks(activitiesOnly, onlyIfChanged);
		return;
	end
	editLayout.resume(frame);
	hideCombatProgressDock();
	modernTrackerRowPool.hideCombatActivities();
	local sections = module.TrackerSections;
	local sectionModels = sections and sections.collect() or nil;
	local previous = frame.ctTrackerRenderSnapshot;
	local worldIDs = sections and sections.worldIDs;
    if not showModernQuestDisclosure then
        wipe(modernTrackerRowPool.worldCollapsed);
    elseif sections and sections.cache.world and not sections.cache.world.stale then
        for id in pairs(modernTrackerRowPool.worldCollapsed) do
            if not worldIDs[id] then modernTrackerRowPool.worldCollapsed[id] = nil; end
        end
    end
	local models, currentZoneKey, pinnedQuestID, allCollapsed, reliable;
	local reuseQuests = sectionsOnly and onlyIfChanged and previous
		and previous.collapsed == modernTrackerCollapsed and previous.upward == growModernTrackerUpward
		and previous.worldIDs == worldIDs and not modernZonePin and not modernSelection.hint and not modernSelection.pendingAutoTrackQuestID;
	if reuseQuests then
		models, currentZoneKey, pinnedQuestID, allCollapsed = previous.quests, previous.zone, previous.pin, previous.allCollapsed;
		reliable = true;
	else
		if sectionsOnly then playerMap, realZoneName = observeModernTrackingZone(); end
		local numEntries = trackerAPIValue(C_QuestLog and C_QuestLog.GetNumQuestLogEntries);
		local watchedQuestIDs, watchListReadable;
		if validLogCount(numEntries) then watchedQuestIDs, watchListReadable = getTrackerWatchedQuestIDs(); end
		if watchListReadable then
			local orderedQuests;
			orderedQuests, currentZoneKey, pinnedQuestID, reliable = collectTrackerQuests(numEntries, watchedQuestIDs, modernTrackerCollapsed, playerMap, realZoneName);
			frame.ctTrackerHasWatched = #orderedQuests > 0 or (watchedQuestIDs and next(watchedQuestIDs) ~= nil) or false;
			models = {};
			if modernTrackerCollapsed then
				allCollapsed = #orderedQuests > 0;
				for _, entry in ipairs(orderedQuests) do
					if not modernQuestCollapsed[entry.info.questID] then allCollapsed = false; break end
				end
			else
				if growModernTrackerUpward then orderedQuests = reverseModernTrackerOrder(orderedQuests); end
				local playerLevel = displayLevels and getModernPlayerLevel() or nil;
				local percentCache = {};
				for i, entry in ipairs(orderedQuests) do
					local model, readable = modernTrackerRowPool.prepare(entry, playerLevel, percentCache);
					models[i] = model;
					reliable = reliable and readable;
				end
			end
		else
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
			currentZoneKey = last and last.zone;
			pinnedQuestID = last and last.pin;
			allCollapsed = last and last.allCollapsed;
			reliable = false;
		end
	end
	if pinModernTrackedQuest and not frame:IsVisible() and not questItemInCombat() and (frame.ctTrackerHasWatched or modernZonePin) then
		modernTrackerEvents:Show();
	end
	local needsTick = frame.ctTrackerHasWatched or modernZonePin or modernSelection.pendingAutoTrackQuestID;
	frame.ctTrackerTickActive = not not needsTick;
	modernSelection.updateWatchdog(frame);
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
		end
	end
	frame.ctArrowLayoutRequest = activeQuestID or false;
	local snapshot = {quests=models, sections=sectionModels, zone=currentZoneKey, pin=pinnedQuestID, activeQuest=activeQuestID, scale=frame:GetEffectiveScale(),
		collapsed=modernTrackerCollapsed, allCollapsed=allCollapsed, upward=growModernTrackerUpward, worldIDs=worldIDs, sectionMask=modernTrackerRowPool.sectionMask,
		dividerSize=module._modernDividerSize, titleSize=module._modernQuestTitleTextSize, iconSize=module._modernNativeIconSize};
	local reuseSectionRows = onlyIfChanged and previous and previous.scale == snapshot.scale
        and previous.titleSize == snapshot.titleSize;
	frame.ctLastSectionModels = sectionModels;
	if onlyIfChanged and reliable and modernTrackerCollapsed == frame.ctTrackerWasCollapsed
		and modernTrackerRowPool.sameModel(snapshot, frame.ctTrackerRenderSnapshot) then
		refreshModernTrackedQuestArrow(activeQuestID);
		if #questItemRows > 0 or (frame.ctSectionCombatItems and #frame.ctSectionCombatItems > 0) then
			syncQuestItemButtons();
		end
		modernSelection.updateWatchdog(frame);
		return;
	end
	-- The no-change return above keeps the last reliable quest records
	-- shared with the rendered snapshot. Only replace them on a real
	-- change; reuse this small fallback wrapper instead of recreating it.
	if reliable then
		local last = frame.ctLastQuestModels;
		if not last then last = {}; frame.ctLastQuestModels = last; end
		last.quests, last.zone, last.pin, last.allCollapsed = models, currentZoneKey, pinnedQuestID, allCollapsed;
	end
	frame.ctTrackerRenderSnapshot = nil;
	local width = math.max(180, math.min(600, tonumber(modernTrackerWidth) or 300));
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
	-- Priority content sits between the pin and ordinary quests. Keep the
	-- measured prefix only when those panels are unchanged; otherwise the
	-- following quest rows may need new anchors. The underlying quest data
	-- is still reused for a section-only update.
	local retainOrdinary = reuseQuests and reuseSectionRows and previous.iconSize == snapshot.iconSize and not growModernTrackerUpward
		and not modernTrackerCollapsed and #models > 0 and frame.ctOrdinaryEndY ~= nil
		-- The achievements control is outside the retained prefix.
		and previous.sectionMask % 32 == snapshot.sectionMask % 32
		and previous.dividerSize == snapshot.dividerSize and previous.activeQuest == snapshot.activeQuest
		and modernTrackerRowPool.samePrioritySections(previous.sections, sectionModels);
	if frame.ctTrackerSeparators then
		frame.ctTrackerSeparators.used = retainOrdinary and (frame.ctOrdinarySeparatorCount or 0) or 0;
	end
	frame.ctLayoutTrackedQuestID = activeQuestID;
	modernTrackerRowPool.beginLayout(retainOrdinary);
	modernTrackerRowPool.retireSections(not modernTrackerCollapsed and sectionModels or nil);
	local previousBars, previousItems = modernProgressBarCount, #questItemRows;
	if not retainOrdinary then
		frame.activeQuestArrow:Hide();
		frame.activeQuestArrow:ClearAllPoints();
		modernTrackedQuestButton = nil;
		wipe(modernQuestTitleRows);
		modernProgressBarCount = 0;
		wipe(questItemRows);
		-- Invalidate positions, not the secure buttons themselves. The
		-- completed layout synchronizes or retires each target once.
		frame.ctItemGeometry = nil;
	end

	local y = 2;
	local shownQuests = 0;
	local collapsedShownQuests = 0;
	if modernTrackerCollapsed then
		hideQuestItemButtons();
		frame.ctOrdinaryEndY = nil;
		frame.ctOrdinarySeparatorCount = nil;
		if frame.ctSectionCombatItemBuffer then wipe(frame.ctSectionCombatItemBuffer); end
		frame.ctSectionCombatItems = nil;
		modernTrackerRowPool.finishSeparators(frame);
		modernTrackerRowPool.retireVisuals(previousBars, previousItems);
		modernTrackerRowPool.finishLayout();
		frame.collapseAllCheck:SetChecked(allCollapsed);
		if reliable then frame.ctTrackerRenderSnapshot = snapshot; end
		frame.ctTrackerWasCollapsed = true;
		frame.ctCollapsedDirectionChanged = directionChanged;
		if not modernTrackerInitialized then frame:Show(); modernTrackerInitialized = true; end
		return;
	end
	if retainOrdinary then
		-- The previously rendered prefix includes the unchanged priority
		-- panels and their separator textures, not just ordinary quest rows.
		y = frame.ctOrdinaryEndY;
		shownQuests = #models;
		collapsedShownQuests = frame.ctTrackerAllCollapsed and shownQuests or 0;
		for _, model in ipairs(sectionModels or {}) do
			if modernTrackerRowPool.isPrioritySection(model) then modernTrackerRowPool.retainSectionRows(sections.frames[model.key]); end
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
				y, collapsed = modernTrackerRowPool.renderQuestRange(frame, models, 1, 1, y);
				collapsedShownQuests = collapsed;
				first = 2;
			end
			y = modernTrackerRowPool.renderSections(frame, sectionModels, y, false, reuseSectionRows, true);
			y, collapsed = modernTrackerRowPool.renderQuestRange(frame, models, first, #models, y);
			collapsedShownQuests = collapsedShownQuests + collapsed;
		end
	end
	frame.ctOrdinaryEndY = not growModernTrackerUpward and y or nil;
	frame.ctOrdinarySeparatorCount = not growModernTrackerUpward and (frame.ctTrackerSeparators and frame.ctTrackerSeparators.used or 0) or nil;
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
		local needsHiddenItems = modernTrackerRowPool.sectionCollapsed("campaign") or modernTrackerRowPool.sectionCollapsed("quests");
		if needsHiddenItems then
			local items = frame.ctSectionCombatItemBuffer;
			if not items then items = {}; frame.ctSectionCombatItemBuffer = items; else wipe(items); end
			for _, model in ipairs(models) do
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
	-- Do not call Show() on every refresh: doing so can undo a hide that
	-- happened earlier (including a hide performed by combat visibility).
	-- Show only on the first successful initialization; after that, visibility
	-- is controlled by the combat transition handlers below.
	if not modernTrackerInitialized then
		frame:Show();
		modernTrackerInitialized = true;
	end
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
	return math.max(160, math.min(1600, math.floor(value/10+0.5)*10));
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

-- The native edit range stays authoritative for native writes; a CT-only
-- height uses the independent, unscaled 160..1600 slider range.
function editLayout.controlHeight(value, frame, native)
	if native then
		local spec, scale = editLayout.heightSpec(), editLayout.heightScale(frame);
		if spec and scale and value <= spec.high*scale + 0.001 then
			return editLayout.requestedHeight(value, frame, spec, scale), false;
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
	local minValue, maxValue = 160, 1600;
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
			minValue, maxValue = spec.low*scale, math.max(1600, spec.high*scale);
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
	editLayout.heightLabel(slider, value);
	local enabled = not editing and not isModernCombatActive()
		and not (InCombatLockdown and InCombatLockdown());
	if enabled ~= slider.ctHeightEnabled then
		slider.ctHeightEnabled = enabled;
		if enabled and slider.Enable then slider:Enable();
		elseif not enabled and slider.Disable then slider:Disable(); end
	end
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
	slider:SetValueStep(10);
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
	module.setModernTrackerTextSize("_modernNativeIconSize", value, 18, 18, 48);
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
        if old then old[1], old[2], old[3] = r, g, b;
        else modernTrackerRowPool.textColors[role] = {r, g, b}; end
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
		and (modernTracker.ctTrackerHasWatched ~= false or modernZonePin or modernSelection.pendingAutoTrackQuestID);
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
	frame.ctNextDataRefresh = now + ((hideTrackerInCombat and isModernCombatActive()) and 0.35 or 0.25);
	return true;
end

-- During a sustained burst the only work may be waiting for the next
-- allowed refresh. A one-shot engine timer wakes the event frame once;
-- do not execute the entire scheduler on every rendered frame in between.
function modernTrackerRowPool.sleepForData(frame)
	if frame.ctDataWake then return true end
	if frame.ctImmediateData or frame.ctTrackerForceLayout or not frame.ctNextDataRefresh
		or not C_Timer or type(C_Timer.NewTicker) ~= "function" or type(C_Timer.NewTimer) ~= "function" then return false end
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

modernTrackerEvents:SetScript("OnUpdate", function(self, elapsed)
	if not trackerReady then self:Hide(); return end
	nativeSuppression.apply();
	if editLayout.heightCommit then editLayout.commitHeightControl(); end
	if editLayout.editorDirty and not editLayout.hasEditorSampler() then editLayout.refreshEditor(); end
	modernSelection.processPendingAutoTrackQuest(elapsed);
	if modernSelection.needsHiddenPoll() then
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
		updateModernTracker(true, not self.ctTrackerDirty);
		updateModernCombatVisibility();
	end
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
		and not modernSelection.needsHiddenPoll() then
		if (not self.ctTrackerDirty and not self.ctSectionDirty) or modernTrackerRowPool.sleepForData(self) then self:Hide(); end
	end
end);
modernTrackerEvents:Hide(); -- Hidden event receivers still receive WoW events.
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
	if event == "PLAYER_ENTERING_WORLD" then nativeSuppression.worldReady = true; end
	if not trackerReady then return end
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
				-- Task/quest data events may also update ordinary quest rows.
				-- Keep a full read for those; other content events reuse them.
				module.queueTrackerSectionsUpdate(event == "TASK_PROGRESS_UPDATE" or event == "QUEST_DATA_LOAD_RESULT"
					or event == "QUEST_POI_UPDATE" or event == "QUESTTASK_UPDATE" or event == "WORLD_QUEST_COMPLETED_BY_SPELL");
			end
			return;
		end
	end
	if event == "ADDON_LOADED" and (not isPublicValue(addonName) or addonName ~= "Blizzard_ObjectiveTracker") then return end
	if event == "EDIT_MODE_LAYOUTS_UPDATED" or event == "UI_SCALE_CHANGED" or event == "DISPLAY_SIZE_CHANGED" then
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
	if event == "QUEST_ACCEPTED" then
		nativeSuppression.handleQuestEvent(event, addonName);
		autoTrackAcceptedQuest(addonName);
	elseif event == "ZONE_CHANGED" or event == "ZONE_CHANGED_NEW_AREA" then
		nativeSuppression.handleQuestEvent(event);
	end
	module.ctQuestReadBatch = nil;
	if event == "QUEST_LOG_UPDATE" or event == "BAG_UPDATE_DELAYED" or event == "QUEST_WATCH_UPDATE" then
		self.ctTrackerDirty = true;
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
			-- The common refresh below lays out the newly pinned quest once.
		end
	end
	if event == "PLAYER_REGEN_DISABLED" then
		-- The event is authoritative, even if InCombatLockdown has not yet
		-- changed at this callback boundary.
		modernCombatActive = true;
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
		-- The standalone module already performs one initial layout after
		-- loading all settings. Login/world-load notifications often carry
		-- exactly the same quests. Still refresh on unreadable/changed data.
		local lifecycle = event == "PLAYER_LOGIN" or event == "PLAYER_ENTERING_WORLD" or event == "ADDON_LOADED";
		if lifecycle then self.ctBackdropDirty = true; end
		updateModernTracker(lifecycle);
		updateModernCombatVisibility();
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
local extraMigrationKeys = {
    "watchframeModernBackdrop", -- retained for old profile migration
    "watchframeSoundObjectiveChanged", "watchframeSoundObjectiveComplete",
    "watchframeSoundQuestComplete", "watchframeSoundQuestStarter",
};
function module:migrateCoreTrackerOptions()
    local source, destination = _G.CT_CoreOptions, self.options;
    if type(source) ~= "table" or type(destination) ~= "table" then return end
    for key, oldProfile in pairs(source) do
        if type(key) == "string" and key:match("^CHAR%-") and type(oldProfile) == "table" then
            local migrated = false;
            local function move(option)
                local value = oldProfile[option];
                if value ~= nil then
                    local profile = destination[key];
                    if type(profile) ~= "table" then profile = {}; destination[key] = profile; end
                    if profile[option] == nil then profile[option] = value; end
                    oldProfile[option] = nil;
                    migrated = true;
                end
            end
            for option in pairs(trackerOptions) do
                if option ~= "questLevels" then move(option); end
            end
            for _, option in ipairs(extraMigrationKeys) do move(option); end
            if migrated and destination[key].questLevels == nil then
                destination[key].questLevels = oldProfile.questLevels;
            end
        end
    end
end

function module:init()
    self:migrateCoreTrackerOptions();
    -- Before this option existed, zone size controlled both heading types.
    -- Seed missing subsection sizes in existing profiles without overwriting
    -- explicit values. Seed the current profile even at the default so later
    -- changes to zone size remain independent across reloads.
    for key, profile in pairs(self.options or {}) do
        if type(key) == "string" and key:match("^CHAR%-") and type(profile) == "table" then
            -- Preserve the look of previously linked layouts on upgrade.
            -- An already saved independent preference always takes priority.
            local iconSize = profile.watchframeNativeIconSize;
            if iconSize == nil then iconSize = profile.watchframeQuestTitleTextSize; end
            profile.watchframeNativeIconSize = module.normalizeTrackerElementSize(iconSize, 18, 18, 48);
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
    self:trackerInit();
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
    self.migrateModernTrackerBackdrop();
    local mask = self:getOption("sectionCollapseMask");
    if type(mask) == "number" and mask >= 0 and mask <= 63 and mask == math.floor(mask) then
        modernTrackerRowPool.sectionMask = mask;
    end
    for option, setter in pairs(trackerOptions) do
        local value = self:getOption(option);
        editLayout.recordOption(option, value);
        setter(value);
    end
    trackerReady = true;
    if trackerAPIValue(IsLoggedIn) == true then nativeSuppression.worldReady = true; end
    editLayout.install();
    updateModernTracker();
    nativeSuppression.request();
end

function module:trackerUpdate(option, value, interactive)
    local setter = trackerOptions[option];
    if setter and trackerReady then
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
		"Adjust the window width to give quest titles and",
		"objectives more or less room before wrapping." };
	watchframeModernHeight = { "Tracker height#1:0.82:0",
		"Adjust how much tracker content is visible before scrolling.",
		"Heights beyond Edit Mode's limit apply only to CT_Tracker." };
	watchframeQuestTextPadding = { "Quest text padding#1:0.82:0",
		"Adjust vertical spacing between quest titles and objective lines." };
	watchframeZoneTextSize = { "Zone text size#1:0.82:0",
		"Adjust the text size of zone headings that group quests by area." };
	watchframeSubsectionHeaderTextSize = { "Subsection header text size#1:0.82:0",
		"Adjust the heading size of campaign, world quest,",
		"instance and achievement subsections." };
	watchframeQuestTitleTextSize = { "Quest title text size#1:0.82:0",
		"Change quest title text size independently of icons",
		"and objective text." };
	watchframeNativeIconSize = { "Quest icon size#1:0.82:0",
		"Resize regular quest and campaign icons independently of text.",
		"Dungeon, raid, delve, Mythic+ and world quest icons stay at 28 px." };
	watchframeObjectiveTextSize = { "Objective text size#1:0.82:0",
		"Adjust the text size of quest objectives and progress details." };
	watchframeObjectiveBulletSize = { "Objective bullet size#1:0.82:0",
		"Adjust the size of the circular markers beside objective text." };
	watchframeObjectiveBulletGradient = { "Objective bullet color#1:0.82:0",
		"Choose standard colors, a red-to-green completion gradient,",
		"or a custom gradient based on objective progress." };
	watchframeProgressBarGradient = { "Progress bar color#1:0.82:0",
		"Choose standard colors, a red-to-green gradient,",
		"or a custom gradient that blends smoothly from left to right." };
	watchframeDividerSize = { "Subsection divider size#1:0.82:0",
		"Adjust the thickness of the bars separating subsections.",
		"Collapse buttons grow with dividers above 18 px." };
	watchframeDividerGradient = { "Subsection divider color#1:0.82:0",
		"Choose a solid default divider color, a red-to-green gradient,",
		"or a custom horizontal gradient." };
	watchframeModernBackground = { "Tracker background#1:0.82:0",
		"Choose a background style for the tracker window.",
		"Solid uses the custom background color." };
	watchframeModernBackdropOpacity = { "Backdrop opacity#1:0.82:0",
		"Adjust background transparency without fading text,",
		"icons, objectives or buttons." };
	watchframeModernHideBorder = { "Tracker border#1:0.82:0",
		"Hide the tracker border while keeping its background visible." };
	watchframeGrowUpward = { "Tracker direction#1:0.82:0",
		"Choose whether content grows up or down from the tracker anchor." };
	watchframeQuestItemSide = { "Quest item position#1:0.82:0",
		"Place required quest item buttons on the left or right",
		"of their associated quest." };
	watchframeShowQuestDisclosure = { "Individual quest expand/collapse buttons#1:0.82:0",
		"Show a button beside each quest to expand or collapse",
		"its objectives without affecting other quests." };
	watchframeShowCollapseQuests = { "Collapse quests checkbox#1:0.82:0",
		"Show the checkbox that expands or collapses all watched",
		"quest objectives at once." };
	watchframeCollapseResizeMode = { "Collapsed tracker height#1:0.82:0",
		"Grow / Shrink fits the remaining content when collapsed.",
		"Keep Height preserves the window height.",
		"Default follows the normal tracker height behavior." };
	watchframeShowTrackerToggle = { "Whole-tracker expand/collapse button#1:0.82:0",
		"Show a title-bar button that hides or restores all tracker",
		"content while leaving the window title accessible." };
	watchframeShowQuestControlTooltip = { "Quest control tooltip#1:0.82:0",
		"Show mouseover instructions for left-click tracking",
		"and right-click opening the quest on the world map." };
	watchframeSortByZone = { "Sort by zone#1:0.82:0",
		"Prioritize quests in your current zone, followed by remaining",
		"zones in alphabetical order. Disable to retain quest log order." };
	watchframePinTrackedQuest = { "Tracked quest first (nearest title bar)#1:0.82:0",
		"Keep the actively tracked quest nearest the title bar,",
		"even when moving between zones or changing growth direction." };
	watchframeAutoTrackNewestAcceptedQuest = { "Auto-track most recently accepted quest#1:0.82:0",
		"Automatically select the most recently accepted quest",
		"as your active tracked quest." };
	watchframeModernLocked = { "Tracker movement#1:0.82:0",
		"Unlock the tracker to drag it to a new position.",
		"Lock it to prevent accidental movement." };
	watchframeModernClamped = { "Tracker screen clamping#1:0.82:0",
		"Keep the entire tracker within the screen.",
		"Disable to allow the window to extend off-screen." };
	watchframeSoundObjectiveChanged = { "Objective changed sound#1:0.82:0",
		"Choose a sound when objective progress increases,",
		"such as collecting an item or defeating an enemy." };
	watchframeSoundObjectiveComplete = { "Objective complete sound#1:0.82:0",
		"Choose a sound when an individual quest objective",
		"reaches its required amount or is completed." };
	watchframeSoundQuestComplete = { "Quest completion sound#1:0.82:0",
		"Choose a sound when a quest becomes ready to turn in",
		"or is completed." };
	watchframeSoundQuestStarter = { "Quest-starting item sound#1:0.82:0",
		"Choose a sound when you obtain an item that starts a quest." };
	watchframeHideInCombat = { "Tracker during combat#1:0.82:0",
		"Hide the tracker during combat and restore it afterward.",
		"Available quest items and progress bars, dungeon/raid/delve,",
		"scenario, Mythic+ and world quests stay at the tracker anchor." };
	questLevels = { "Quest levels (difficulty color)#1:0.82:0",
		"Display quest levels beside quest titles, using colors",
		"that indicate difficulty relative to your character level." };
	watchframeQuestLevelGradient = { "Quest level color#1:0.82:0",
		"Choose original difficulty colors, a green-to-red gradient,",
		"or a custom gradient based on relative quest difficulty." };
};

-- Hook rather than replace the native control scripts. For example, a
-- color swatch still highlights and opens the normal CT_Library picker.
local function hideTrackerOptionTooltip(self)
	if module._trackerOptionTooltipOwner == self then
		module._trackerOptionTooltipOwner = nil;
		if GameTooltip then GameTooltip:Hide(); end
	end
end
local function showTrackerOptionTooltip(self)
	if not module.displayTooltip then return end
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

local function addTrackerSlider(offset, height, details, optionName)
	local tip = tips[optionName];
	optionsAddFrame(offset, height, details, {
		onload = function(slider)
			attachTrackerOptionTooltip(slider, tip);
			addRegionHoverFrame(slider, slider.Text or slider.title, "ctTrackerSliderTitleHover", tip);
			addRegionHoverFrame(slider, slider.Low, "ctTrackerSliderLowHover", tip);
			addRegionHoverFrame(slider, slider.High, "ctTrackerSliderHighHover", tip);
			if optionName == "watchframeModernHeight" then module.bindTrackerHeightSlider(slider); end
		end,
	});
end

-- Use the same RGB-only swatch as the tracker backdrop. Neither the
-- control nor its caption receives a hover tooltip.
local function addTrackerTextColorSwatch(optionName, label, role)
    local color = module._trackerTextColorDefaults[role];
    local encoded = string.format("%.4f,%.4f,%.4f,1", color[1], color[2], color[3]);
    optionsBeginFrame(-6, 20, "frame#tl:39:%y#s:240:%s");
        optionsAddFrame(0, 16, "colorswatch#tl:0:0#s:16:16#o:" .. optionName .. ":" .. encoded, {
            onload = function(swatch)
                if swatch.ctTrackerTextColorReset then return end
                swatch.ctTrackerTextColorReset = true;
                local click = swatch:GetScript("OnClick");
                swatch:RegisterForClicks("LeftButtonUp", "RightButtonUp");
                swatch:SetScript("OnClick", function(self, button, ...)
                    if button == "RightButton" then
                        module:setOption(optionName, {color[1], color[2], color[3], 1}, true, true);
                        if self.normalTexture then self.normalTexture:SetVertexColor(color[1], color[2], color[3]); end
                    elseif click then click(self, button, ...); end
                end);
            end,
        });
        optionsAddObject(0, 15, "font#tl:25:-1#v:ChatFontNormal#" .. label);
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

local function addTrackerDividerGradientPreview()
	optionsAddObject(-8, 15, "font#tl:39:%y#v:ChatFontNormal#Divider preview:");
	optionsBeginFrame(-4, 30, "frame#tl:39:%y#s:240:%s");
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
	addTrackerHoverLabel(-10, 15, label .. ":", tips[optionName]);
	optionsBeginFrame(-6, 24, "frame#tl:55:%y#s:235:%s");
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
		optionsAddObject(-10, 17, "font#tl:5:%y#v:GameFontNormalLarge#General");
		addTrackerSlider( -14,  24, "slider#tl:55:%y#s:165:15#o:watchframeModernWidth:300#Tracker width = <value>#180:600:10", "watchframeModernWidth")
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#n:CTTrackerHeightSlider#Tracker height = <value>#160:1600:10", "watchframeModernHeight")
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#n:CTCore_QuestTextPaddingSlider#o:watchframeQuestTextPadding:1#Quest text padding = <value>#0:16:1", "watchframeQuestTextPadding")
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#n:CTCore_ZoneTextSizeSlider#o:watchframeZoneTextSize:12#Zone text size = <value> pt#8:32:1", "watchframeZoneTextSize")
		addTrackerTextColorSwatch("watchframeZoneTextColor", "Zone text color", "zone");
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#n:CTTrackerSubsectionHeaderTextSizeSlider#o:watchframeSubsectionHeaderTextSize:12#Subsection header text size = <value> pt#8:32:1", "watchframeSubsectionHeaderTextSize")
		addTrackerTextColorSwatch("watchframeSubsectionHeaderTextColor", "Subsection header text color", "subsection");
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#n:CTCore_QuestTitleTextSizeSlider#o:watchframeQuestTitleTextSize:12#Quest title text size = <value> pt#8:32:1", "watchframeQuestTitleTextSize")
		addTrackerTextColorSwatch("watchframeQuestTitleTextColor", "Quest title text color", "title");
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#n:CTTrackerNativeIconSizeSlider#o:watchframeNativeIconSize:18#Quest icon size = <value> px#18:48:1", "watchframeNativeIconSize")
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#n:CTCore_ObjectiveTextSizeSlider#o:watchframeObjectiveTextSize:11#Objective text size = <value> pt#8:32:1", "watchframeObjectiveTextSize")
		addTrackerTextColorSwatch("watchframeObjectiveTextColor", "Objective text color", "objective");
		addTrackerSlider( -10,  24, "slider#tl:55:%y#s:165:15#n:CTCore_ObjectiveBulletSizeSlider#o:watchframeObjectiveBulletSize:24#Objective bullet size = <value> pt#8:32:1", "watchframeObjectiveBulletSize")
		local customGradientDefaults = defaultGradientColors();
		addTrackerColorModeDropdown("watchframeObjectiveBulletGradient", "Objective bullet color", true);
		addTrackerCustomGradientSwatches("watchframeObjectiveBulletCustomColor", "Custom bullet gradient colors:", customGradientDefaults);
		addTrackerBulletGradientPreview();
		addTrackerColorModeDropdown("watchframeProgressBarGradient", "Progress bar color", true);
		addTrackerCustomGradientSwatches("watchframeProgressBarCustomColor", "Custom progress bar gradient colors:", customGradientDefaults);
		addTrackerProgressGradientPreview();
		addTrackerSlider(-10, 24, "slider#tl:55:%y#s:165:15#n:CTTrackerDividerSizeSlider#o:watchframeDividerSize:8#Subsection divider size = <value> px#1:24:1", "watchframeDividerSize");
		addTrackerColorModeDropdown("watchframeDividerGradient", "Subsection divider color", false);
		addTrackerCustomGradientSwatches("watchframeDividerCustomColor", "Custom divider gradient colors:", customGradientDefaults);
		addTrackerDividerGradientPreview();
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
		addTrackerHoverLabel(-10, 15, "Collapsed tracker height:", tips.watchframeCollapseResizeMode);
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

		optionsAddObject(-20, 1*13, "font#tl:15:%y#Quest Log");
		addTrackerBooleanDropdown("questLevels", "Quest levels (difficulty color)", "Show", "Hide", true, false, "QuestLogHeading");
		addTrackerColorModeDropdown("watchframeQuestLevelGradient", "Quest level color", false);
		addTrackerCustomGradientSwatches("watchframeQuestLevelCustomColor", "Custom quest level gradient colors:", customGradientDefaults);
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
-- Optional sound notifications for the modern CT_Tracker objectives tracker.
-- Independent of rendering, visibility and protected quest-item controls.

local CHANGED, OBJECTIVE, QUEST, ITEM =
    "watchframeSoundObjectiveChanged", "watchframeSoundObjectiveComplete",
    "watchframeSoundQuestComplete", "watchframeSoundQuestStarter";
-- Native effects are addressed by FileDataID, never a shared-media alias.
-- The numeric IDs are the values used by the in-game PlaySoundFile API.
local nativeFiles = {
    {"Quest Added",      567400, "sound/interface/iquestactivate.ogg", label="Quest accepted", name="Quest Added (iQuestActivate.ogg)", description="Quest accepted notification."},
    {"Quest Completed",  567439, "sound/interface/iquestcomplete.ogg", label="Quest completed", name="Quest Completed (iQuestComplete.ogg)", description="Quest completion / turn-in fanfare."},
    {"Quest Failed",     567459, "sound/interface/igquestfailed.ogg", label="Quest failed", name="Quest Failed (igQuestFailed.ogg)", description="Quest failure notification."},
    -- Individual voice files from the supplied Peon and Murloc catalogue.
    {"PeonBuildingComplete1", 558132, "sound/creature/peon/peonbuildingcomplete1.ogg", label="Peon: Work complete!", name="PeonBuildingComplete1", description="\"Work complete!\" (Also SoundKitID: 6199)"},
    {"PeonReady1", 558137, "sound/creature/peon/peonready1.ogg", label="Peon: Ready to work.", name="PeonReady1", description="\"Ready to work.\""},
    {"PeonWhat1", 558141, label="Peon: Yes?", name="PeonWhat1", description="\"Yes?\""},
    {"PeonWhat2", 558134, label="Peon: Hmm?", name="PeonWhat2", description="\"Hmm?\""},
    {"PeonWhat3", 558143, "sound/creature/peon/peonwhat3.ogg", label="Peon: What you want?", name="PeonWhat3", description="\"What you want?\" (Also SoundKitID: 6195)"},
    {"PeonWhat4", 558135, label="Peon: Something need doing?", name="PeonWhat4", description="\"Something need doing?\""},
    {"PeonYes1", 558136, label="Peon: I can do that.", name="PeonYes1", description="\"I can do that.\""},
    {"PeonYes3", 558147, label="Peon: Work, work.", name="PeonYes3", description="\"Work, work.\""},
    {"PeonYes4", 558140, label="Peon: Okey dokey.", name="PeonYes4", description="\"Okey dokey.\""},
    {"PeonYesAttack1", 558145, label="Peon: Kill 'em!", name="PeonYesAttack1", description="\"Kill 'em!\""},
    {"PeonPissed1", 558133, label="Peon: Whaaat?", name="PeonPissed1", description="\"Whaaat?\""},
    {"PeonPissed2", 558144, label="Peon: Me busy. Leave me alone!", name="PeonPissed2", description="\"Me busy. Leave me alone!\""},
    {"PeonPissed3", 558142, label="Peon: No time for play.", name="PeonPissed3", description="\"No time for play.\""},
    {"PeonPissed4", 558146, label="Peon: Me not that kind of orc!", name="PeonPissed4", description="\"Me not that kind of orc!\" (Also SoundKitID: 6291)"},
    {"mMurlocAggroOld", 556000, label="Murloc: Original aggro gurgle", name="mMurlocAggroOld", description="Classic original Murloc aggro gurgle"},
    {"mMurlocAggroA", 555997, label="Murloc: Aggro A", name="mMurlocAggroA", description="Murloc aggro vocalization variation A"},
    {"mMurlocAggroB", 555992, label="Murloc: Aggro B", name="mMurlocAggroB", description="Murloc aggro vocalization variation B"},
    {"mMurlocAggroC", 556006, label="Murloc: Aggro C", name="mMurlocAggroC", description="Murloc aggro vocalization variation C"},
    {"mMurlocPreAggroA", 555998, label="Murloc: Pre-aggro warning", name="mMurlocPreAggroA", description="Murloc pre-aggro warning gurgle"},
    {"mMurlocAttackA", 556003, label="Murloc: Attack A", name="mMurlocAttackA", description="Murloc melee attack sound variation A"},
    {"mMurlocAttackB", 556004, label="Murloc: Attack B", name="mMurlocAttackB", description="Murloc melee attack sound variation B"},
    {"mMurlocAttackC", 556005, label="Murloc: Attack C", name="mMurlocAttackC", description="Murloc melee attack sound variation C"},
    {"mMurlocWoundA", 555999, label="Murloc: Wound A", name="mMurlocWoundA", description="Murloc hit/wound sound variation A"},
    {"mMurlocWoundB", 555996, label="Murloc: Wound B", name="mMurlocWoundB", description="Murloc hit/wound sound variation B"},
    {"mMurlocWoundC", 555994, label="Murloc: Wound C", name="mMurlocWoundC", description="Murloc hit/wound sound variation C"},
    {"mMurlocFidget2a", 555993, label="Murloc: Idle gurgle 2A", name="mMurlocFidget2a", description="Murloc idle fidget gurgle 2A"},
    {"mMurlocFidget2b", 556002, label="Murloc: Idle gurgle 2B", name="mMurlocFidget2b", description="Murloc idle fidget gurgle 2B"},
    {"mMurlocFidget3a", 556001, label="Murloc: Idle gurgle 3A", name="mMurlocFidget3a", description="Murloc idle fidget gurgle 3A"},
};
local fileNames, fileIDs = {}, {};
for _, entry in ipairs(nativeFiles) do
    fileNames[entry[1]] = entry[2]; fileIDs[entry[2]] = true;
end
-- Preserve the three original labels used by older saved profiles.
fileNames["Work complete!"] = 558132;
fileNames["Peon Ready"] = 558137;
fileNames["More work?"] = 558143;

-- Sound kits are not file IDs. Use the supplied fixed numeric kit IDs,
-- consulting the client constant only for legacy choices without a fixed ID.
local kits = {
    {"Soft click",            "IG_MAINMENU_OPTION_CHECKBOX_ON", 856, label="Checkbox activation", name="Soft click (IG_MAINMENU_OPTION_CHECKBOX_ON)", description="Interface checkbox activation."},
    {"Quest select",          "IG_QUEST_LIST_SELECT", 877, label="Quest list selection", name="Quest select (IG_QUEST_LIST_SELECT)", description="Quest list selection sound."},
    {"Quest turn-in",         "IG_QUEST_LIST_COMPLETE", 878, label="Quest turn-in", name="Quest turn-in (IG_QUEST_LIST_COMPLETE)", description="Quest list completion sound."},
    {"Auto-quest complete",   "UI_AUTO_QUEST_COMPLETE", 23404, label="Auto-quest complete", name="Auto-quest complete (UI_AUTO_QUEST_COMPLETE)", description="Automatic quest completion alert."},
    {"World quest complete",  "UI_WORLDQUEST_COMPLETE", 73277, label="World quest complete", name="World quest complete (UI_WORLDQUEST_COMPLETE)", description="World quest completion alert."},
    {"Ready check",           "READY_CHECK", 8960, label="Ready check", name="Ready check (READY_CHECK)", description="Group ready-check alert."},
    -- Numeric sound kit pools and alternate kit IDs from the supplied catalogue.
    {"Peon Greetings Pool", "7194", 7194, label="Peon: Greetings (random)", name="Peon Greetings Pool", description="Plays one of the 4 classic Peon greeting lines (What1-What4) at random"},
    {"Peon Pissed Pool", "7195", 7195, label="Peon: Annoyed (random)", name="Peon Pissed Pool", description="Plays one of the 4 classic annoyed Peon lines (Pissed1-Pissed4) at random"},
    {"Peon Greetings2 Pool", "7516", 7516, label="Peon: Greetings and annoyed (random)", name="Peon Greetings2 Pool", description="Plays a random mix of Lazy Peon greeting and pissed lines"},
    {"Peon Back To Work Pool", "7514", 7514, label="Peon: Back to work (random)", name="Peon Back To Work Pool", description="Plays PeonYes1, PeonYes4, or PeonYesAttack1 at random"},
    {"Classic Murloc Aggro", "416", 416, label="Murloc: Classic aggro gurgle", name="Classic Murloc Aggro", description="Iconic classic Murloc aggro gurgle (\"Mrglglglgl!\")"},
    {"Classic Murloc Attack Pool", "417", 417, label="Murloc: Attack (random)", name="Classic Murloc Attack Pool", description="Plays one of the 3 classic Murloc attack sounds at random"},
    {"Classic Murloc Wound Pool", "418", 418, label="Murloc: Wound (random)", name="Classic Murloc Wound Pool", description="Plays one of the 3 classic Murloc hit/wound sounds at random"},
    {"Classic Murloc Death", "420", 420, label="Murloc: Classic death", name="Classic Murloc Death", description="Classic Murloc death sound effect"},
    {"Classic Murloc Fidget2 Pool", "414", 414, label="Murloc: Idle Fidget 2 (random)", name="Classic Murloc Fidget2 Pool", description="Plays classic idle Murloc gurgles (mMurlocFidget2a / 2b) at random"},
    {"Murloc Greeting Pool", "23615", 23615, label="Murloc: Greeting (random)", name="Murloc Greeting Pool", description="Plays one of the 3 Murloc greeting/fidget clips at random"},
    {"Murloc Aggro A Expanded Pool", "348529", 348529, label="Murloc: Expanded aggro (random)", name="Murloc Aggro A Expanded Pool", description="Expanded pool containing classic & deep-sea Murloc vocalizations"},
    {"PeonBuildingComplete1 (SoundKit)", "6199", 6199, label="Peon: Work complete! (kit)", name="PeonBuildingComplete1 (SoundKit)", description="\"Work complete!\""},
    {"PeonWhat3 (SoundKit)", "6195", 6195, label="Peon: What you want? (kit)", name="PeonWhat3 (SoundKit)", description="\"What you want?\""},
    {"PeonPissed4 (SoundKit)", "6291", 6291, label="Peon: Me not that kind of orc! (kit)", name="PeonPissed4 (SoundKit)", description="\"Me not that kind of orc!\""},
    -- Some older clients expose these names; retain their saved choices
    -- only if the running client supplies the corresponding numeric ID.
    {"Quest objective",       "UI_QUEST_OBJECTIVES_COMPLETE"},
    {"Quest complete",        "UI_QUEST_COMPLETE"},
};
local kitKeys, kitDescriptions = {}, {};
for _, entry in ipairs(kits) do
    kitKeys[entry[2]] = entry;
    if entry[3] then kitDescriptions[entry[3]] = entry; end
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
    local entry = kitKeys[key];
    if not entry then return nil end
    if number(entry[3]) and entry[3] > 0 then return entry[3] end
    local id = SOUNDKIT and SOUNDKIT[key];
    if number(id) and id > 0 then return id end
    return nil;
end

-- Existing selections may use shared-media labels for native files.
-- Convert those exact labels to direct file IDs for consistent playback.
function module:normalizeTrackerSoundChoice(value)
    if type(value) ~= "string" then return "Off" end
    local name = value:match("^lsm:(.+)$");
    if name and fileNames[name] then return "file:" .. fileNames[name] end
    return value;
end

function module:migrateNativeSoundChoices()
    for key, profile in pairs(self.options or {}) do
        if type(key) == "string" and key:match("^CHAR%-") and type(profile) == "table" then
            for _, option in ipairs({CHANGED, OBJECTIVE, QUEST, ITEM}) do
                if type(profile[option]) == "string" then profile[option] = self:normalizeTrackerSoundChoice(profile[option]); end
            end
        end
    end
end

function module:getNativeTrackerSoundChoices()
    local choices = {};
    if type(PlaySoundFile) == "function" then
        for _, entry in ipairs(nativeFiles) do
            choices[#choices+1] = {text=entry.label or entry[1], value="file:" .. entry[2], native=true,
                originalName=entry.name or entry[1], description=entry.description,
                command='/run PlaySoundFile(' .. entry[2] .. ', "Master")', path=entry[3]};
        end
    end
    if type(PlaySound) == "function" then
        for _, entry in ipairs(kits) do
            local id = kitID(entry[2]);
            if number(id) and id > 0 then
                local meta = kitDescriptions[id];
                choices[#choices+1] = {text=meta and meta.label or entry[1], value="kit:" .. entry[2], native=true,
                    originalName=meta and meta.name or entry[1], description=meta and meta.description,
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
    return selected(key) ~= "Off";
end
local function play(key)
    local choice = selected(key);
    local kit = choice:match("^kit:(.+)$");
    local fileID = tonumber(choice:match("^file:(%d+)$"));
    local name = choice:match("^lsm:(.+)$");
    local fn, sound;
    if fileID and fileIDs[fileID] then fn, sound = PlaySoundFile, fileID;
    elseif kit and kitKeys[kit] then fn, sound = PlaySound, kitID(kit);
    elseif name then fn, sound = PlaySoundFile, fetchSound(name); end
    if not sound or type(fn) ~= "function" then return false end
    local ok, started = pcall(fn, sound, "Master");
    return ok and public(started) and started ~= false;
end

local questState, bagState;
local bagSnapshots, dirtyBags = nil, {};
local fullBagScan, bagAwaitingDelay = true, false;
-- One detached state per quest ID replaces two overlapping boolean sets.
-- Keep the same session-long deduplication until QUEST_ACCEPTED resets an ID;
-- removal and delayed/replayed turn-ins may arrive in either order.
local completionHistory = {};
local function announceReady(id)
    local state = completionHistory[id];
    if state == "ready" or state == "complete" then return false end
    completionHistory[id] = state == "turnedIn" and "complete" or "ready";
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
    local isBar = type(kind) == "string" and kind:lower():gsub("[%s_%-]", "") == "progressbar"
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
    return {kind=kind, done=completed, progress=progress, count=count, required=required}, changed, becameComplete;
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
    return updated or old or {}, changed, completed;
end

local function scanQuests(silent)
    if not anyQuestSound() then questState = nil; wipe(pendingTurnIns); return end
    if not C_QuestLog then return end
    local n = read(C_QuestLog.GetNumQuestLogEntries);
    if not number(n) or n % 1 ~= 0 then return end
    local previous = questState or {};
    local new = {};
    local changed, completed, questComplete = false, false, false;
    local full = true;
    local baseline = silent or questState == nil;
    local percentCache = {};
    for i=1,n do
        local cache = module.ctQuestReadBatch;
        local info = cache and cache.info[i];
        local valid = info ~= nil;
        if not valid then info, valid = read(C_QuestLog.GetInfo, i); end
        if not valid or type(info) ~= "table" or not public(info.isHeader) then full = false;
        elseif not info.isHeader then
            local id = info.questID;
            if not number(id) or id == 0 or id % 1 ~= 0 then full = false;
            else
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
                    new[id] = {ready=ready, objectives=objectives or {}};
                end
            end
        end
    end
    if not full then
        for id,q in pairs(previous) do if not new[id] then new[id] = q end end
    end
    questState = new;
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

local function resetBags()
    bagState, bagSnapshots = nil, nil;
    wipe(dirtyBags);
    wipe(pendingStarters);
    fullBagScan, bagAwaitingDelay = true, false;
end

local function scanBags(silent)
    if not enabled(ITEM) then resetBags(); return end
    local container = C_Container;
    if not container or not container.GetContainerNumSlots or not container.GetContainerItemInfo
        or not container.GetContainerItemQuestInfo then return end
    local old = bagState;
    local baseline = silent or not old;
    local lastBag = Enum and Enum.BagIndex and Enum.BagIndex.ReagentBag or 5;
    if not number(lastBag) or lastBag > 5 then lastBag = 5 end
    local snapshots = {};
    local scanAll = baseline or fullBagScan or not bagSnapshots;
    -- Do not commit a partially readable inventory. Retry all bags next
    -- time if any read fails, preserving the last complete baseline.
    fullBagScan = true;
    for bag=0,lastBag do
        local snapshot = not scanAll and not dirtyBags[bag] and bagSnapshots[bag];
        if not snapshot then
            local slots, valid = read(container.GetContainerNumSlots, bag);
            if not valid or not number(slots) or slots % 1 ~= 0 then return end
            snapshot = {counts={}, slots={}};
            for slot=1,slots do
                local info, ok = read(container.GetContainerItemInfo, bag, slot);
                if not ok then return end
                if info then
                    if type(info) ~= "table" or not number(info.itemID) or not number(info.stackCount) then return end
                    local id = info.itemID;
                    snapshot.counts[id] = (snapshot.counts[id] or 0) + info.stackCount;
                    snapshot.slots[slot] = id;
                end
            end
        end
        snapshots[bag] = snapshot;
    end
    -- Reconcile totals across ALL personal bags before detecting gains.
    -- A move or split between dirty bags must never sound like a pickup.
    local counts = {};
    for _, snapshot in pairs(snapshots) do
        for id, count in pairs(snapshot.counts) do counts[id] = (counts[id] or 0) + count end
    end
    bagState, bagSnapshots = counts, snapshots;
    wipe(dirtyBags);
    fullBagScan = false;
    if baseline then wipe(pendingStarters); return end
    local found, timestamp = false, now();
    for id,count in pairs(counts) do
        if count > (old[id] or 0) then pendingStarters[id] = timestamp + 2 end
    end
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

local function flush()
    scheduled = false;
    local q,b,sq,sb = questDirty,bagDirty,silentQuests,silentBags;
    questDirty,bagDirty,silentQuests,silentBags = false,false,false,false;
    if q then scanQuests(sq) end
    module.ctQuestReadBatch, module.ctQuestSoundPending = nil, nil;
    if b then
        if not bagAwaitingDelay then scanBags(sb);
        elseif sb then silentBags = true; end
    end
end
local function queue(q,b,silent)
    if q and not anyQuestSound() then
        questState = nil; wipe(pendingTurnIns); q = false;
    end
    if b and not enabled(ITEM) then
        resetBags(); b = false;
    end
    if not q and not b then return end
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
        if number(id) then
            if questState then questState[id] = nil end
            completionHistory[id], pendingTurnIns[id] = nil, nil;
        end
        queue(true,false,false);
    elseif event == "QUEST_TURNED_IN" then
        if number(id) then
            local state = completionHistory[id];
            if state ~= "turnedIn" and state ~= "complete" then
                completionHistory[id] = state == "ready" and "complete" or "turnedIn";
                pendingTurnIns[id] = true;
            end
        end
        queue(true,false,false);
    else
        queue(true,false,false);
    end
end);

end
