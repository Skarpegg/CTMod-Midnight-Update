-- Optional sound notifications for the modern CT_Core objectives tracker.
-- Independent of rendering, visibility and protected quest-item controls.
local module = CT_Core;
if not EditModeManagerFrame then return end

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
    if not public(o) or type(o) ~= "table" then return nil end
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
    events:RegisterEvent(event);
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
