------------------------------------------------
-- CT_Tracker_Other.lua
-- Standalone tracker background media and Edit Mode layout utilities (12.3.0)
-- Loaded after CT_Tracker.lua; no runtime Core dependency.
------------------------------------------------
local module = CT_Tracker;
if not module or not module.trackerInit then return end; -- unsupported clients

local solidTexture = "Interface\\Buttons\\WHITE8X8";
local tooltipTexture = "Interface\\Tooltips\\UI-Tooltip-Background";
local backgrounds = {
    {"Blizzard Tooltip", tooltipTexture},
    {"Blizzard Dialog", "Interface\\DialogFrame\\UI-DialogBox-Background"},
    {"Blizzard Parchment", "Interface\\AchievementFrame\\UI-Achievement-Parchment-Horizontal"},
    {"Solid", solidTexture},
};
local mediaTypes = {"background", "statusbar"};
local function mediaKey(name)
    return type(name) == "string" and (name:lower():gsub("%s+", "")) or "";
end

-- Built-ins are fixed. Normalize their names once, not on every fallback.
local builtinPaths = {};
for _, entry in ipairs(backgrounds) do
    entry.key = mediaKey(entry[1]);
    builtinPaths[entry.key] = entry[2];
end

local function getProvider()
    return LibStub and LibStub("LibSharedMedia-3.0", true);
end

local function findBackgroundPath(name, key, shared)
    if shared then
        local path = shared:Fetch("background", name, true);
        if not path then
            local trimmed = strtrim(name);
            if trimmed ~= name then path = shared:Fetch("background", trimmed, true); end
        end
        path = path or shared:Fetch("statusbar", name, true);
        if path and path ~= "" and path ~= "None" then return path; end
        for _, mediaType in ipairs(mediaTypes) do
            local entries = shared:HashTable(mediaType);
            if entries then
                for k, v in pairs(entries) do
                    if v and v ~= "" and v ~= "None" and mediaKey(k) == key then return v; end
                end
            end
        end
    end
    return builtinPaths[key];
end

-- One selected path, including a missing result. No permanent media index,
-- no polling, and no callbacks until a custom texture is actually resolved.
local cache = { cacheable = true };
local function invalidate(_, mediaType)
    if mediaType == nil or mediaType == "background" or mediaType == "statusbar" then
        cache.name, cache.key, cache.path = nil, nil, nil;
    end
end

local function updateProvider(shared)
    local register = shared and shared.RegisterCallback;
    local fetch = shared and shared.Fetch;
    local hash = shared and shared.HashTable;
    if cache.provider == shared and cache.register == register
        and cache.fetch == fetch and cache.hash == hash then return end

    local previous = cache.provider;
    if previous and type(previous.UnregisterCallback) == "function" then
        pcall(previous.UnregisterCallback, cache, "LibSharedMedia_Registered");
        pcall(previous.UnregisterCallback, cache, "LibSharedMedia_SetGlobal");
    end
    invalidate();
    cache.provider, cache.register, cache.fetch, cache.hash = shared, register, fetch, hash;
    cache.cacheable = not shared;
    if type(register) == "function" then
        local okRegistered, registered = pcall(register, cache, "LibSharedMedia_Registered", invalidate);
        local okGlobal, global = pcall(register, cache, "LibSharedMedia_SetGlobal", invalidate);
        -- Without functional notifications, use live lookups rather than
        -- retain an incorrect cached positive or negative result.
        cache.cacheable = okRegistered and registered ~= false and okGlobal and global ~= false;
    end
end

local function selectedKey(name)
    -- Cache exact aliases independently; equal loose keys can have different
    -- exact media paths. Reuse the normalized key for stable selections.
    return cache.name == name and cache.key or mediaKey(name);
end

local function resolvePath(name, key)
    local shared = getProvider();
    updateProvider(shared);
    if cache.cacheable and cache.name == name then return cache.path; end
    local path = findBackgroundPath(name, key, shared);
    if cache.cacheable then cache.name, cache.key, cache.path = name, key, path; end
    return path;
end

local function textureTint(key)
    -- Solid backgrounds are colored by the tracker's own backdrop setting.
    -- A pictorial texture keeps its native color; only Blizzard's white
    -- tooltip background needs the client's normal tooltip tint.
    if key == "blizzardtooltip" then
        local color = TOOLTIP_DEFAULT_BACKGROUND_COLOR;
        if color and type(color.GetRGB) == "function" then
            local ok, r, g, b = pcall(color.GetRGB, color);
            if ok and not (issecretvalue and (issecretvalue(r) or issecretvalue(g) or issecretvalue(b)))
                and type(r) == "number" and type(g) == "number" and type(b) == "number" then
                return r, g, b;
            end
        end
        return 0.09, 0.09, 0.19;
    end
    return 1, 1, 1;
end

function module:getBackgroundMediaChoices(includeBuiltins)
    -- Rebuild on opening the options list so new media appears immediately.
    -- Keep the original list order and case/whitespace deduplication.
    invalidate();
    local shared = getProvider();
    local list, seen = {"Default"}, {default = true};
    if includeBuiltins or not shared then
        for _, entry in ipairs(backgrounds) do
            list[#list + 1] = entry[1]; seen[entry.key] = true;
        end
    end
    if shared then
        for _, name in ipairs(shared:List("background") or {}) do
            local key = mediaKey(name);
            if not seen[key] then list[#list + 1] = name; seen[key] = true; end
        end
    end
    return list;
end

function module:resolveBackgroundMedia(name)
    local key = selectedKey(name);
    if key == "" or key == "default" or key == "none" then return nil, 1, 1, 1; end
    local path = resolvePath(name, key);
    local r, g, b = textureTint(key);
    return path, r, g, b;
end

local function defaultTrackerBackground()
    local r, g, b = textureTint("blizzardtooltip");
    return tooltipTexture, false, r, g, b;
end

function module.resolveModernTrackerBackground(name)
    -- Default uses the native tooltip appearance, independent of the
    -- Solid swatch. Neither common setting needs LibSharedMedia.
    if name == nil or name == "" or name == "Default" then return defaultTrackerBackground(); end
    if name == "Solid" then return solidTexture, true; end
    local key = selectedKey(name);
    if key == "solid" then return solidTexture, true; end
    if key == "" or key == "default" or key == "none" then return defaultTrackerBackground(); end
    local path = resolvePath(name, key);
    if not path then return defaultTrackerBackground(); end
    local r, g, b = textureTint(key);
    return path, false, r, g, b;
end

-- Shared, on-demand Edit Mode layout reader and detached copy helpers.
do
local function public(value)
    return not (issecretvalue and issecretvalue(value));
end

local function readable(value)
    return public(value) and type(value) == "table" and (not canaccesstable or canaccesstable(value));
end

local function api(func, ...)
    if type(func) ~= "function" then return nil, false end
    local ok, value = pcall(func, ...);
    if not ok or not public(value) or (type(value) == "table" and not readable(value)) then return nil, false end
    return value, true;
end

local function identity(layout)
    if not readable(layout) then return end
    local name, kind, style = layout.layoutName, layout.layoutType, layout.interfaceStyle;
    if not public(name) or type(name) ~= "string" or not public(kind) or type(kind) ~= "number"
        or not public(style) or (style ~= nil and type(style) ~= "number") then return end
    return {name=name, kind=kind, style=style};
end

local function same(a, b)
    return a and b and a.name == b.name and a.kind == b.kind and a.style == b.style;
end

function module.getTrackerEditModeLayouts(pendingPresets)
    return api(function()
        local types = Enum and Enum.EditModeLayoutType;
        if not types or types.Preset == nil or types.Account == nil or types.Character == nil then return end
        local raw = C_EditMode.GetLayouts();
        if not readable(raw) or not readable(raw.layouts) or not public(raw.activeLayout)
            or type(raw.activeLayout) ~= "number" or raw.activeLayout % 1 ~= 0 then return end
        local saved = {};
        for _, layout in ipairs(raw.layouts) do
            local id = identity(layout);
            if not id then return end
            saved[#saved+1] = id;
        end
        local entries, all = {}, {};
        if not saved[1] or saved[1].kind ~= types.Preset then
            local manager = EditModePresetLayoutManager;
            local presets = api(manager and manager.GetCopyOfPresetLayouts, manager);
            if not readable(presets) or #presets == 0 then presets = pendingPresets end
            if readable(presets) and #presets > 0 then
                for _, layout in ipairs(presets) do
                    local id = identity(layout);
                    if not id or id.kind ~= types.Preset then return end
                    entries[#entries+1] = id;
                    all[#all+1] = layout;
                end
            else
                local merged = EditModeManagerFrame and EditModeManagerFrame.layoutInfo;
                if not readable(merged) or not readable(merged.layouts) or not public(merged.activeLayout)
                    or merged.activeLayout ~= raw.activeLayout then return end
                local count = #merged.layouts - #saved;
                if count <= 0 then return end
                for i, id in ipairs(saved) do
                    if not same(id, identity(merged.layouts[count+i])) then return end
                end
                for i = 1, count do
                    local id = identity(merged.layouts[i]);
                    if not id or id.kind ~= types.Preset then return end
                    entries[#entries+1] = id;
                    all[#all+1] = merged.layouts[i];
                end
            end
        end
        for i, id in ipairs(saved) do
            entries[#entries+1] = id;
            all[#all+1] = raw.layouts[i];
        end
        local current = entries[raw.activeLayout];
        if not current then return end
        return {entries=entries, current=current, index=raw.activeLayout, raw=raw, all=all};
    end);
end

local function copyValue(value, depth)
    if not public(value) then error("Restricted layout value") end
    local kind = type(value);
    if kind ~= "table" then
        if kind == "nil" or kind == "string" or kind == "boolean" then return value end
        if kind == "number" and value == value and math.abs(value) < math.huge then return value end
        error("Invalid layout value");
    end
    if depth > 12 or not readable(value) then error("Unreadable layout") end
    local out = {};
    for key, child in pairs(value) do
        if not public(key) or (type(key) ~= "string" and type(key) ~= "number") then error("Invalid layout key") end
        out[key] = copyValue(child, depth+1);
    end
    return out;
end

-- Copy the complete payload once; its merged list contains all saved layouts.
-- Preserve non-array metadata when the native list already includes presets.
function module.copyTrackerEditModePayload(data)
    local detached = {};
    for key, child in pairs(data.raw) do
        if not public(key) or (type(key) ~= "string" and type(key) ~= "number") then error("Invalid layout key") end
        if key ~= "layouts" then detached[key] = copyValue(child, 1); end
    end
    local combined = data.entries[1] and data.entries[1].kind == Enum.EditModeLayoutType.Preset
        and #data.raw.layouts == #data.all;
    detached.layouts = copyValue(combined and data.raw.layouts or data.all, 1);
    return detached;
end

module.getTrackerLayoutIdentity = identity;
module.copyTrackerLayoutValue = copyValue;
end
