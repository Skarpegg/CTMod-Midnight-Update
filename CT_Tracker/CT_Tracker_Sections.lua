------------------------------------------------
-- Independent content feeds for the modern CT tracker.
-- All models contain public scalar values only, never native UI frames.
------------------------------------------------
local module = CT_Tracker;
if not module or not module.trackerInit or type(module.registerTrackerSectionEvents) ~= "function" then return end;
-- Reuse the tracker's immutable empty list; keep task indexes private.
local public, readable, call, id, str, empty = unpack(module._trackerReaders);
module._trackerReaders = nil;
local sections = {dirty={}, cache={}, worldIDs=empty, frames={}};
module.TrackerSections = sections;
local worldIndex, bonusIndex = {}, {};
local function field(record, key)
    if not readable(record) then return nil end
    local value = record[key];
    if public(value) then return value end
end
local function finite(value)
    return public(value) and type(value) == "number" and value > -math.huge and value < math.huge;
end
local function number(value)
    if finite(value) and value >= 0 then return value end
end
local function row(title)
    return {title=title, objectives={}};
end
local function objective(entry, text, completed, quantity, required, percent, formatted, barLabel)
    text = str(text);
    if not text and percent == nil then return end
    text = text or "Progress";
    quantity, required = number(quantity), number(required);
    local fraction;
    if required and required > 0 and quantity then
        fraction = math.min(1, quantity / required);
        if not formatted then text = module.formatTrackerObjectiveCount(text, quantity, required) end
    end
    percent = number(percent);
    if percent then percent = math.min(100, percent); fraction = percent/100 end
    entry.objectives[#entry.objectives+1] = {text=text, finished=completed == true, progress=fraction, percent=percent, barLabel=str(barLabel)};
end
local function getQuestTitle(questID)
    return str(call(C_QuestLog.GetTitleForQuestID, questID))
        or str(call(C_TaskQuest and C_TaskQuest.GetQuestInfoByQuestID, questID))
        or ("Quest " .. questID);
end
local function timerText(seconds)
    if seconds < 60 then return "Less than 1 minute remaining" end
    local minutes = math.floor(seconds / 60);
    local hours = math.floor(minutes / 60);
    if hours > 0 then return string.format("%dh %dm remaining", hours, minutes % 60) end
    return minutes .. "m remaining";
end

local function worldNote(entry, seconds)
    local note = seconds and timerText(seconds);
    if entry.detailUnavailable then
        local unavailable = "Objective details temporarily unavailable";
        return note and (note .. " - " .. unavailable) or unavailable;
    end
    return note or (#entry.objectives == 0 and "No objective details available" or nil);
end

-- Watch lists are independent from ordinary quest watches. Include active
-- in-area task quests as well when the client provides the task table.
local function addWorldID(seen, questID)
    if not seen then seen = {}; end
    if not seen[questID] then
        seen[questID] = true;
        worldIndex[#worldIndex+1] = questID;
    end
    return seen;
end

local function worldQuests()
    sections.taskListReadable = false;
    local entries, bonuses, seen;
    local countAPI, indexAPI = C_QuestLog.GetNumWorldQuestWatches, C_QuestLog.GetQuestIDForWorldQuestWatchIndex;
    local count = 0;
    local watchListReadable = type(countAPI) == "function" and type(indexAPI) == "function";
    if watchListReadable then count = number(call(countAPI)) end
    if not count or count ~= math.floor(count) then return nil, false end
    for index=1,count do
        local questID = id(call(indexAPI, index));
        if not questID then return nil, false end
        seen = addWorldID(seen, questID);
    end
    -- One task scan supplies both feeds. Only in-area active tasks belong
    -- here; ordinary map POIs and unwatched distant tasks do not.
    local tasks, tasksOK = call(GetTasksTable);
    if type(GetTasksTable) == "function" and not tasksOK then return nil, false end
    if tasksOK and tasks ~= nil and not readable(tasks) then return nil, false end
    local taskListReadable = readable(tasks);
    if taskListReadable then
        for _, value in ipairs(tasks) do
            local questID = id(value);
            if not questID then
                taskListReadable = false;
            elseif not seen or not seen[questID] then
                local inArea, areaKnown = call(GetTaskInfo, questID);
                if not areaKnown or type(inArea) ~= "boolean" then taskListReadable = false end
                if inArea == true then
                    local world, known = call(C_QuestLog.IsWorldQuest, questID);
                    local active, activeKnown = call(C_TaskQuest and C_TaskQuest.IsActive, questID);
                    if not known or type(world) ~= "boolean" or not activeKnown or type(active) ~= "boolean" then
                        taskListReadable = false;
                    end
                    if known and (world == true or world == false) and (active == true or not activeKnown) then
                        seen = addWorldID(seen, questID);
                        if not world then bonusIndex[questID] = true end
                    end
                end
            end
        end
    end
    sections.taskListReadable = watchListReadable and taskListReadable;
    local timed;
    local previous;
    for _, questID in ipairs(worldIndex) do
        local entry = row(getQuestTitle(questID));
        entry.questID = questID;
        entry.bonus = bonusIndex[questID] or nil;
        local tag = sections.questTag(questID, true);
        entry.tagIcon = tag and tag.icon or (entry.bonus and "questtag:Bonus-Objective-Star");
        entry.scopeIcon = tag and tag.scopeIcon;
        entry.complete = module.readTrackerQuestCompletion(questID);
        local objectives;
        if module.ctQuestReadBatch then
            -- Share the detached public objective record with the pending
            -- sound scan, but retain the task-specific progress API.
            objectives = module.readTrackerQuestData("objectives", questID);
        else
            objectives = call(C_QuestLog.GetQuestObjectives, questID);
        end
        local detailUnavailable = not readable(objectives);
        local progressPercent, progressRead;
        for _, info in ipairs(not detailUnavailable and objectives or empty) do
            if not readable(info) then detailUnavailable = true; break end
            local text = str(field(info, "text"));
            local completed = field(info, "finished") == true;
            local required, fulfilled = field(info, "numRequired"), field(info, "numFulfilled");
            local kind = field(info, "type") or field(info, "objectiveType");
            local types = Enum and Enum.QuestObjectiveType;
            local bar = type(kind) == "string" and module.isTrackerProgressBarString(kind)
                or (types and (types.ProgressBar or types.Progressbar) ~= nil and kind == (types.ProgressBar or types.Progressbar));
            local percent;
            if bar then
                if completed then percent = 100;
                else
                    if not progressRead then
                        progressPercent = number(call(C_TaskQuest and C_TaskQuest.GetQuestProgressBarInfo, questID));
                        if not progressPercent or progressPercent > 100 then
                            progressPercent = number(call(GetQuestProgressBarPercent or C_QuestLog.GetQuestProgressBarPercent, questID));
                        end
                        if progressPercent and progressPercent > 100 then progressPercent = nil end
                        progressRead = true;
                    end
                    percent = progressPercent;
                end
            end
            objective(entry, text, completed, fulfilled, required, percent);
        end
        local remaining = number(call(C_TaskQuest and C_TaskQuest.GetQuestTimeLeftSeconds, questID));
        if remaining and remaining > 0 then entry.timed = true; timed = true end
        if detailUnavailable then
            if not previous then
                previous = {};
                for _, key in ipairs({"world", "bonus"}) do
                    local cached = sections.cache[key];
                    if cached then
                        for _, old in ipairs(cached.entries) do
                            if old.questID then previous[old.questID] = old end
                        end
                    end
                end
            end
            entry.objectives = previous[questID] and previous[questID].objectives or empty;
            entry.detailUnavailable = true;
        end
        entry.note = worldNote(entry, entry.timed and remaining or nil);
        if bonusIndex[questID] then
            if not bonuses then bonuses = {}; end
            bonuses[#bonuses+1] = entry;
        else
            if not entries then entries = {}; end
            entries[#entries+1] = entry;
        end
    end
    return entries or empty, true, seen or empty, timed, bonuses or empty;
end

-- Read only scalar, explicitly visible scenario-widget types. Never
-- reparent Blizzard widget frames or inspect restricted bar values.
local function appendWidgets(entry, setID, statusOnly)
    local api, types = C_UIWidgetManager, Enum and Enum.UIWidgetVisualizationType;
    if not (setID and api and types) then return end
    local widgets = call(api.GetAllWidgetsBySetID, setID);
    if not readable(widgets) then return end
    for _, widget in ipairs(widgets) do
        local widgetID, kind = id(field(widget, "widgetID")), field(widget, "widgetType");
        local getter;
        if kind ~= nil and kind == types.StatusBar then getter = api.GetStatusBarWidgetVisualizationInfo;
        elseif kind ~= nil and kind == types.TextWithState then getter = api.GetTextWithStateWidgetVisualizationInfo;
        elseif kind ~= nil and kind == types.IconAndText then getter = api.GetIconAndTextWidgetVisualizationInfo;
        elseif kind ~= nil and kind == types.BulletTextList then getter = api.GetBulletTextListWidgetVisualizationInfo end
        local data = widgetID and (not statusOnly or kind == types.StatusBar) and call(getter, widgetID);
        if widgetID and getter and not statusOnly then sections.scenarioWidgetIDs[widgetID] = true end
        if readable(data) and field(data, "shownState") == (Enum.WidgetShownState and Enum.WidgetShownState.Shown or 1)
            and (not statusOnly or not sections.scenarioWidgetIDs[widgetID]) then
            local text = str(field(data, "text"));
            if kind == types.StatusBar then
                local min, max, value = field(data, "barMin"), field(data, "barMax"), field(data, "barValue");
                -- A widget can have a signed range, unlike quest counts.
                if finite(min) and finite(max) and finite(value) and max > min then
                    local percent = math.max(0, math.min(100, (value-min)*100/(max-min)));
                    objective(entry, text or "Progress", percent >= 100, nil, nil, percent, nil, field(data, "overrideBarText"));
                elseif text then objective(entry, text, false) end
            elseif kind == types.BulletTextList then
                local lines = field(data, "lines");
                if readable(lines) then for _, line in ipairs(lines) do objective(entry, line, false) end end
            elseif text then objective(entry, text, false) end
        end
    end
end

local function appendScenarioCriteria(entry, step, stepID)
    local count = number(field(step, "numCriteria"));
    if not count then return false end
    for i=1,count do
        local criteria, ok;
        if stepID then criteria, ok = call(C_ScenarioInfo.GetCriteriaInfoByStep, stepID, i);
        else criteria, ok = call(C_ScenarioInfo.GetCriteriaInfo, i) end
        if not ok or not readable(criteria) then return false end
        local text = str(field(criteria, "description"));
        local quantity, required = field(criteria, "quantity"), field(criteria, "totalQuantity");
        local formatted = str(field(criteria, "quantityString"));
        local weighted = field(criteria, "isWeightedProgress") == true;
        local progress = weighted and number(quantity);
        if progress and number(required) and required > 0 then progress = 100 * quantity / required end
        if formatted and text and not weighted then text = text .. " (" .. formatted .. ")" end
        if text and field(criteria, "failed") == true then text = text .. " - Failed" end
        objective(entry, text, field(criteria, "completed") == true, quantity, required, progress or nil, formatted ~= nil);
    end
    local weighted = number(field(step, "weightedProgress"));
    if weighted then
        local hasBar;
        for _, item in ipairs(entry.objectives) do if item.percent ~= nil then hasBar = true; break end end
        if not hasBar then objective(entry, "Progress", weighted >= 100, nil, nil, weighted) end
    end
    local setID = id(field(step, "widgetSetID"));
    if setID then
        sections.scenarioWidgetSets[setID] = true;
        appendWidgets(entry, setID);
    end
    if #entry.objectives == 0 then
        local desc = str(field(step, "description"));
        if desc then objective(entry, desc, false) end
    end
    return true;
end

-- Two reusable widget-index buffers: stage a new read without losing
-- the last reliable subscriptions if a scenario API is restricted.
local scenarioScratchSets, scenarioScratchIDs = {}, {};
local function scenarioStages()
    local entries = {};
    sections.scenarioWidgetSets, sections.scenarioWidgetIDs = scenarioScratchSets, scenarioScratchIDs;
    if not C_ScenarioInfo or type(C_ScenarioInfo.GetScenarioInfo) ~= "function" then return entries, true end
    local info, ok = call(C_ScenarioInfo.GetScenarioInfo);
    if not ok then return nil, false end
    if info == nil then return entries, true end
    if not readable(info) then return nil, false end
    local stage, total = number(field(info, "currentStage")), number(field(info, "numStages"));
    if not stage or not total then return nil, false end
    if stage == 0 or total == 0 then return entries, true end
    local entry = row(str(field(info, "name")) or "Scenario");
    entry.note = string.format("Stage %d of %d", stage, total);
    if field(info, "isComplete") == true then entry.note = entry.note .. " - Complete" end
    local step, stepOK = call(C_ScenarioInfo.GetScenarioStepInfo);
    if not stepOK then return nil, false end
    if readable(step) then
        local title = str(field(step, "title"));
        if title then entry.note = entry.note .. " - " .. title end
        if not appendScenarioCriteria(entry, step) then return nil, false end
    end
    entries[1] = entry;
    -- Native scenario bonus steps can exist alongside the main stage.
    local bonusSteps, bonusOK = call(C_Scenario and C_Scenario.GetBonusSteps);
    if bonusOK and bonusSteps ~= nil then
        if not readable(bonusSteps) then return nil, false end
        for _, value in ipairs(bonusSteps) do
            local stepID = id(value);
            if stepID then
                local bonus, ok = call(C_ScenarioInfo.GetScenarioStepInfo, stepID);
                if not ok then return nil, false end
                if readable(bonus) and field(bonus, "shouldShowBonusObjective") == true then
                    local extra = row(str(field(bonus, "title")) or "Bonus Objective");
                    extra.stepID = stepID;
                    if field(bonus, "stepFailed") == true then extra.note = "Failed" end
                    if not appendScenarioCriteria(extra, bonus, stepID) then return nil, false end
                    entries[#entries+1] = extra;
                end
            end
        end
    end
    return entries, true;
end

-- Instance encounter tracking is scoped to the current visit. Never use
-- the Encounter Journal's selected instance, or change its difficulty/UI.
local function instanceVisit()
    if type(GetInstanceInfo) ~= "function" then return nil, true end
    local ok, name, kind, difficulty, difficultyName, _, _, _, mapID, _, _, _, serverID = pcall(GetInstanceInfo);
    if not ok or not public(kind) or type(kind) ~= "string" then return nil, false end
    difficulty, mapID = id(difficulty), id(mapID);
    if kind ~= "party" and kind ~= "raid" then
        sections.visit = nil;
        -- Return the public context even though these instance types do
        -- not use the dungeon/raid encounter cache.
        return nil, true, kind, difficulty, mapID;
    end
    name, difficultyName = str(name), str(difficultyName);
    serverID = str(serverID) or id(serverID);
    if not name and not mapID then return nil, false, kind, difficulty, mapID end
    local key = kind .. ":" .. tostring(mapID or name) .. ":" .. tostring(difficulty or difficultyName or "")
        .. ":" .. tostring(serverID or "");
    local visit = sections.visit;
    if not visit or visit.key ~= key then
        visit = {key=key, name=name or (kind == "raid" and "Raid" or "Dungeon"), kind=kind,
            difficulty=difficulty, difficultyName=difficultyName, mapID=mapID, serverID=serverID,
            defeats={}, byID={}, byName={}};
        sections.visit = visit;
    end
    return visit, true, kind, difficulty, mapID;
end

local function encounterEvent(event, encounterID, encounterName, difficulty, _, success)
    local visit = instanceVisit();
    encounterID, encounterName = id(encounterID), str(encounterName);
    if not visit or (not encounterID and not encounterName) then return end
    if id(difficulty) and visit.difficulty and difficulty ~= visit.difficulty then return end
    if event == "ENCOUNTER_START" then
        visit.active = encounterName;
        return;
    end
    visit.active = nil;
    if event ~= "BOSS_KILL" and number(success) ~= 1 then return end
    -- Both encounter events can describe the same kill; store it once.
    if (encounterID and visit.byID[encounterID]) or (encounterName and visit.byName[encounterName]) then
        -- If one notification carried only a name, retain a subsequently
        -- supplied public encounter ID without counting the kill twice.
        if encounterID then visit.byID[encounterID] = true end
        if encounterName then visit.byName[encounterName] = true end
        return;
    end
    local defeat = {name=encounterName or ("Encounter " .. encounterID), id=encounterID};
    visit.defeats[#visit.defeats+1] = defeat;
    if encounterID then visit.byID[encounterID] = true end
    if encounterName then visit.byName[encounterName] = true end
end

local function appendLockout(entry, visit)
    if type(GetInstanceLockTimeRemaining) ~= "function" then return false end
    local ok, _, _, total, completed = pcall(GetInstanceLockTimeRemaining);
    total, completed = number(total), number(completed);
    if not ok or not total or total == 0 or total ~= math.floor(total) then return false end
    local rows, count = {}, 0;
    for i=1,total do
        local read, name, _, killed = pcall(GetInstanceLockTimeRemainingEncounter, i);
        name = str(name);
        if not read or not name or not public(killed) or type(killed) ~= "boolean" then
            -- A public aggregate can still be shown if boss names/status
            -- are restricted. Do not invent false incomplete objectives.
            if completed and completed <= total then
                entry.note = entry.note .. " - Lockout: " .. completed .. "/" .. total .. " bosses";
                return true;
            end
            return false;
        end
        local done = killed or visit.byName[name] == true;
        if done then count = count+1 end
        rows[#rows+1] = {name=name, done=done};
    end
    entry.note = entry.note .. " - Lockout: " .. count .. "/" .. total .. " bosses";
    for _, boss in ipairs(rows) do objective(entry, boss.name, boss.done, boss.done and 1 or 0, 1) end
    return true;
end

local function journalBosses(visit)
    if visit.journal then return visit.journal end
    local journalID = visit.mapID and id(call(C_EncounterJournal and C_EncounterJournal.GetInstanceForGameMap, visit.mapID));
    if not journalID or type(EJ_GetEncounterInfoByIndex) ~= "function" then return nil end
    local bosses = {};
    -- An explicit journal instance avoids modifying global journal state.
    -- Bound enumeration as a defensive guard against a broken API.
    for i=1,128 do
        local ok, name, _, _, _, _, _, encounterID = pcall(EJ_GetEncounterInfoByIndex, i, journalID);
        if not ok or not public(name) then return nil end
        if name == nil then break end
        name = str(name);
        if not name then return nil end
        bosses[#bosses+1] = {name=name, id=id(encounterID)};
    end
    if #bosses == 0 then return nil end
    visit.journal = bosses;
    return bosses;
end

local function appendVisitBosses(entry, visit)
    local bosses = journalBosses(visit);
    -- Journal entries can cover multiple difficulty/raid wings. Mark
    -- observed defeats, not unobserved bosses as definite 0/1 progress.
    entry.note = entry.note .. " - " .. #visit.defeats .. " defeated this visit";
    if bosses then
        for _, boss in ipairs(bosses) do
            local done = boss.id and visit.byID[boss.id] or (not boss.id and visit.byName[boss.name]);
            objective(entry, boss.name, done == true, nil, nil);
        end
        -- Include kills the journal did not list (e.g. a difficulty-specific boss).
        for _, defeat in ipairs(visit.defeats) do
            local found;
            for _, boss in ipairs(bosses) do
                if (boss.id and defeat.id and boss.id == defeat.id) or (not boss.id and boss.name == defeat.name) then found = true; break end
            end
            if not found then objective(entry, defeat.name, true) end
        end
    else
        for _, defeat in ipairs(visit.defeats) do objective(entry, defeat.name, true) end
        if #entry.objectives == 0 then entry.note = entry.note .. " - Boss details unavailable" end
    end
end

-- The keystone metadata and the live clock are deliberately separate.
-- Only public game data is used; the clock never invalidates quest rows.
local function mythicInfo(visit)
    if not visit or visit.kind ~= "party" or not C_ChallengeMode then sections.mythic = nil; return end
    local stored = sections.mythic;
    if stored and stored.key ~= visit.key then stored = nil; sections.mythic = nil end
    local active, known = call(C_ChallengeMode.IsChallengeModeActive);
    if stored and stored.finished then return stored.model, true end
    if not known then return stored and stored.model end
    if active ~= true then sections.mythic = nil; return end
    local ok, level, affixes = pcall(C_ChallengeMode.GetActiveKeystoneInfo);
    level = ok and id(level);
    local map = id(call(C_ChallengeMode.GetActiveChallengeMapID));
    if not level or not map then return stored and stored.model, true end
    if not stored or stored.map ~= map or stored.level ~= level then
        stored = {key=visit.key, map=map, level=level, names={}};
        sections.mythic = stored;
    end
    if not stored.limit then
        local got, name, _, limit = pcall(C_ChallengeMode.GetMapUIInfo, map);
        if got then stored.name, stored.limit = str(name), number(limit) end
        if stored.limit == 0 then stored.limit = nil end
    end
    local affixText;
    if readable(affixes) then
        local labels, seen = {}, {};
        local complete = true;
        for _, value in ipairs(affixes) do
            local affixID = id(value);
            if not affixID then complete = false; break end
            if not seen[affixID] then
                seen[affixID] = true;
                local label = stored.names[affixID];
                if not label then
                    local read, name, _, icon = pcall(C_ChallengeMode.GetAffixInfo, affixID);
                    name, icon = read and str(name), read and id(icon);
                    if name then
                        label = (icon and ("|T" .. icon .. ":14:14|t ") or "") .. name;
                        stored.names[affixID] = label;
                    end
                end
                labels[#labels+1] = label or ("Affix " .. affixID);
            end
        end
        if complete then affixText = #labels > 0 and table.concat(labels, "  ") or "None" end
    end
    affixText = affixText or (stored.model and stored.model.affixes) or "Unavailable";
    local old = stored.model;
    if not old or old.level ~= level or old.name ~= stored.name or old.limit ~= stored.limit or old.affixes ~= affixText then
        stored.model = {level=level, name=stored.name, limit=stored.limit, affixes=affixText};
    end
    return stored.model, true;
end

local function finishMythic()
    local stored = sections.mythic;
    if not stored or not stored.model then return end
    local info = call(C_ChallengeMode and C_ChallengeMode.GetChallengeCompletionInfo);
    local model = {};
    for k, v in pairs(stored.model) do model[k] = v end
    model.finished = true;
    local time = number(field(info, "time"));
    -- Completion API reports milliseconds; reject unrelated completion data.
    if id(field(info, "mapChallengeModeID")) == stored.map and id(field(info, "level")) == stored.level then
        model.elapsed = time and time / 1000;
        if type(field(info, "onTime")) == "boolean" then model.onTime = field(info, "onTime") end
    end
    local ok, deaths, lost = pcall(C_ChallengeMode.GetDeathCount);
    if ok then model.deaths, model.lost = number(deaths), number(lost) end
    stored.finished, stored.model = true, model;
end

local function elapsedForTimer(timerID)
    if not timerID or type(GetWorldElapsedTime) ~= "function" then return end
    local ok, _, elapsed, kind = pcall(GetWorldElapsedTime, timerID);
    local challenge = LE_WORLD_ELAPSED_TIMER_TYPE_CHALLENGE_MODE or (Enum and Enum.WorldElapsedTimerType and Enum.WorldElapsedTimerType.ChallengeMode);
    if ok and public(kind) and challenge ~= nil and kind == challenge then return number(elapsed) end
end

local function readMythicElapsed()
    local elapsed = elapsedForTimer(sections.mythicTimerID);
    if elapsed then return elapsed end
    if type(GetWorldElapsedTimers) == "function" then
        local timers = {pcall(GetWorldElapsedTimers)};
        if timers[1] then
            for i=2,#timers do
                local timerID = id(timers[i]);
                elapsed = elapsedForTimer(timerID);
                if elapsed then sections.mythicTimerID = timerID; return elapsed end
            end
        end
    end
    -- Older clients may expose only the elapsed-time accessor. Still
    -- require the challenge timer type, never use a generic world timer.
    elapsed = elapsedForTimer(1);
    if elapsed then sections.mythicTimerID = 1; return elapsed end
    sections.mythicTimerID = nil;
end

local function clock(seconds)
    seconds = math.floor(seconds);
    return string.format("%d:%02d", math.floor(seconds/60), seconds%60);
end

local function timerLabel(region, text)
    if region.ctText ~= text then region:SetText(text); region.ctText = text end
end

local function refreshMythicClock(widget)
    local model = widget.model;
    if not model then return end
    local elapsed, deaths, lost;
    if model.finished then elapsed, deaths, lost = model.elapsed, model.deaths, model.lost;
    else
        elapsed = readMythicElapsed();
        local ok, d, l = pcall(C_ChallengeMode.GetDeathCount);
        if ok then deaths, lost = number(d), number(l) end
    end
    local limit = model.limit;
    local status = model.finished and "Completed" or "Timer unavailable";
    local color = "neutral";
    if model.finished and model.onTime ~= nil then
        status = model.onTime and "Completed in time" or "Completed overtime";
        color = model.onTime and "onTime" or "over";
    elseif elapsed and limit then
        local left = limit - elapsed;
        if not model.finished then status = left >= 0 and (clock(left) .. " remaining") or (clock(-left) .. " overtime") end
        color = left >= 0 and "onTime" or "over";
    elseif elapsed and not model.finished then status = clock(elapsed) .. " elapsed" end
    timerLabel(widget.status, status);
    timerLabel(widget.bar.label, (elapsed and clock(elapsed) or "--:--") .. " / " .. (limit and clock(limit) or "--:--"));
    timerLabel(widget.deaths, "Deaths: " .. (deaths or "--") .. "   |   Lost: " .. (lost and clock(lost) or "--:--"));
    local value = elapsed and limit and math.min(1, elapsed/limit)*100 or 0;
    if widget.value ~= value then widget.bar:SetValue(value); widget.value = value end
    if widget.color ~= color then
        local r,g,b = 0.48,0.48,0.48;
        if color == "onTime" then r,g,b = 0.32,0.72,0.36 elseif color == "over" then r,g,b = 0.87,0.26,0.22 end
        widget.status:SetTextColor(r,g,b); widget.bar:SetStatusBarColor(r,g,b); widget.color = color;
    end
end

local function mythicTick(self, dt)
    self.elapsed = self.elapsed + dt;
    if self.elapsed < 1 then return end
    self.elapsed = 0;
    -- Completion can arrive while the scenario/quest log is restricted.
    -- Stop the clock even when the last visible objective model is stale.
    local stored = sections.mythic;
    if stored and stored.finished and stored.model.level == self.model.level then
        self.model = stored.model;
        module.stopTrackerClock(self);
    end
    refreshMythicClock(self);
end

function sections.hideMythicTimer(panel)
    local widget = panel and panel.mythicTimer;
    if not widget then return end
    widget.model = nil;
    module.stopTrackerClock(widget);
    widget:Hide();
end

-- Only this small nonsecure widget ticks, once a second, while visible.
-- World/quest/recipe/achievement feeds never run from the countdown.
function sections.renderMythicTimer(panel, model, y)
    if not model then sections.hideMythicTimer(panel); return y end
    local widget = panel.mythicTimer;
    if not widget then
        widget = CreateFrame("Frame", nil, panel); panel.mythicTimer = widget;
        widget.status = widget:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall");
        widget.status:SetPoint("TOPLEFT", widget, "TOPLEFT", 0, 0);
        widget.status:SetPoint("TOPRIGHT", widget, "TOPRIGHT", 0, 0);
        widget.status:SetJustifyH("LEFT");
        widget.bar = CreateFrame("StatusBar", nil, widget);
        widget.bar:SetHeight(16); widget.bar:SetMinMaxValues(0,100);
        widget.bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8");
        widget.bar:SetPoint("TOPLEFT", widget, "TOPLEFT", 0, -16);
        widget.bar:SetPoint("TOPRIGHT", widget, "TOPRIGHT", 0, -16);
        local bg = widget.bar:CreateTexture(nil, "BACKGROUND"); bg:SetAllPoints(widget.bar); bg:SetColorTexture(.13,.13,.13,.95);
        widget.bar.label = widget.bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
        widget.bar.label:SetAllPoints(widget.bar); widget.bar.label:SetJustifyH("CENTER");
        widget.deaths = widget:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall");
        widget.deaths:SetPoint("TOPLEFT", widget, "TOPLEFT", 0, -35);
        widget.deaths:SetPoint("TOPRIGHT", widget, "TOPRIGHT", 0, -35);
        widget.deaths:SetJustifyH("LEFT");
        widget:SetScript("OnShow", function(self)
            if self.model then
                self.elapsed = 0;
                if not self.model.finished then module.startTrackerClock(self, 1, mythicTick, mythicTick) end
                refreshMythicClock(self);
            end
        end);
        widget:SetScript("OnHide", module.stopTrackerClock);
    end
    if widget.ctY ~= y then
        widget:ClearAllPoints(); widget:SetPoint("TOPLEFT", panel, "TOPLEFT", 2, -y); widget:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -4, -y);
        widget:SetHeight(55);
        widget.ctY = y;
    end
    -- Objective updates can change the containing panel many times a
    -- second. Keep the clock's existing cadence and avoid native reads
    -- unless the immutable run metadata actually changes.
    if widget.model ~= model then
        widget.model, widget.elapsed = model, 0;
        if model.finished then module.stopTrackerClock(widget);
        else module.startTrackerClock(widget, 1, mythicTick, mythicTick); end
        refreshMythicClock(widget);
    end
    if not widget:IsShown() then widget:Show(); end
    return y + 55;
end

local function instanceHeading(kind, difficulty, mapID, mythic, keystoneActive)
    -- Mythic Keystone and Delves have distinct game difficulty IDs.
    -- In particular, regular Mythic (23) must stay under Dungeon.
    if kind == "party" and (difficulty == 8 or mythic or keystoneActive) then return "Mythic+" end
    if difficulty == 208 then return "Delve" end
    if kind == "raid" then return "Raid" end
    if kind == "party" then return "Dungeon" end
    if kind == "scenario" then
        -- Delves are scenarios to GetInstanceInfo. The numeric difficulty
        -- also works on relog when active-delve metadata is not ready.
        if call(C_PartyInfo and C_PartyInfo.IsDelveInProgress) == true then return "Delve" end
        local hasDelve = C_DelvesUI and C_DelvesUI.HasActiveDelve;
        local active, known = call(hasDelve);
        -- Before 12.0.5 the native function accepted the instance map ID.
        if not known and mapID then active = call(hasDelve, mapID) end
        if active == true then return "Delve" end
    end
    -- Includes outdoor scenarios and temporarily unavailable metadata.
    return "Scenario";
end

-- General objective-tracker widgets are a separate, documented set.
-- A scenario may already have rendered the same set/widget: show it once.
local function appendTrackerWidgets(entries)
    local api = C_UIWidgetManager;
    local setID = id(call(api and api.GetObjectiveTrackerWidgetSetID));
    if not setID or sections.scenarioWidgetSets[setID] then return end
    sections.scenarioWidgetSets[setID] = true;
    local entry = row("Event Objectives");
    appendWidgets(entry, setID, true);
    if #entry.objectives > 0 then entries[#entries+1] = entry end
end

-- Cache detached native tag/scope metadata per quest ID, including
-- confirmed negatives. Restricted or delayed reads get a throttled retry
-- rather than losing the other readable icon or repeating API calls.
-- Static profession artwork from the native world-quest atlas family.
-- Prefer the client's mapping so newly added skill lines work without
-- changing CT_Tracker. The base skill IDs also cover expansion skill lines
-- through their public parent profession lookup.
local professionAtlases = {
    [129]="worldquest-icon-firstaid", [164]="worldquest-icon-blacksmithing",
    [165]="worldquest-icon-leatherworking", [171]="worldquest-icon-alchemy",
    [182]="worldquest-icon-herbalism", [185]="worldquest-icon-cooking",
    [186]="worldquest-icon-mining", [197]="worldquest-icon-tailoring",
    [202]="worldquest-icon-engineering", [333]="worldquest-icon-enchanting",
    [356]="worldquest-icon-fishing", [393]="worldquest-icon-skinning",
    [755]="worldquest-icon-jewelcrafting", [773]="worldquest-icon-inscription",
    [794]="worldquest-icon-archaeology",
};
-- Native quest tag IDs for profession world quests whose skill-line field
-- is omitted on some clients. Unrecognized tags use the game's own tables.
local professionTagSkills = {
    [114]=129, [116]=164, [117]=165, [118]=171, [119]=182, [120]=186,
    [121]=197, [122]=202, [123]=333, [124]=393, [125]=755,
    [126]=182, [129]=794, [130]=356, [131]=185,
};
local function professionAtlas(skill)
    if not skill then return end
    return str(field(WORLD_QUEST_ICONS_BY_PROFESSION, skill)) or professionAtlases[skill];
end
local function professionQuestAtlas(info, tag)
    local skill = id(field(info, "tradeskillLineID"));
    local atlas = professionAtlas(skill) or professionAtlas(professionTagSkills[tag]);
    if atlas or not skill then return atlas, true end
    local getter = C_TradeSkillUI and C_TradeSkillUI.GetProfessionInfoBySkillLineID;
    if type(getter) ~= "function" then return nil, true end
    local profession, ok = call(getter, skill);
    if not ok or not readable(profession) then return nil, false end
    -- Retail may return either the base or expansion-specific skill ID.
    return professionAtlas(id(field(profession, "parentProfessionID")))
        or professionAtlas(id(field(profession, "professionID"))), true;
end

-- These are semantic quest classifications, distinct from completion and
-- campaign routing. Use the existing log field, not an additional API scan.
function sections.classificationIcon(value)
    if not finite(value) then return end
    local classes = Enum and Enum.QuestClassification;
    if not classes then return end
    if value == classes.Important then return "questtag:UI-QuestPoiImportant-QuestBang";
    elseif value == classes.Legendary then return "questtag:UI-QuestPoiLegendary-QuestBang";
    elseif value == classes.Meta then return "questtag:UI-QuestPoiWrapper-QuestBang";
    elseif value == classes.Recurring then return "questtag:UI-QuestPoiRecurring-QuestBang"; end
end

-- Ask Blizzard for its *static* world-quest type icon (inProgress=false).
-- The helper may return a generic quest marker, already rendered on
-- the left by the tracker. Do not duplicate it as a specialized badge.
local function nativeWorldAtlas(worldType, skill)
    local atlas = str(call(QuestUtil and QuestUtil.GetWorldQuestAtlasInfo, worldType, false, skill));
    if atlas == "worldquest-questmarker-questbang" or atlas == "worldquest-questmarker-questionmark"
        or atlas == "worldquest-icon" then return nil end
    return atlas;
end

local function questTagKind(tag, tags)
    if not tag or not tags then return end
    if tag == tags.Dungeon or tag == tags.Heroic then return "party";
    elseif tag == tags.Raid or tag == tags.Raid10 or tag == tags.Raid25 then return "raid";
    elseif tag == tags.Scenario then return "scenario";
    elseif tag == tags.Delve then return "delve"; end
end

local function nativeQuestTypeIcon(questID, info, tag, tags, kind)
    local types = Enum and Enum.QuestTagType;
    local worldType = number(field(info, "worldQuestType"));
    local skill = id(field(info, "tradeskillLineID"));
    local atlas, known = nil, true;
    local profession = skill or professionTagSkills[tag] or (types and worldType ~= nil and worldType == types.Profession);
    -- Native instance tags take precedence over another category flag.
    if kind then
        atlas = str(field(QUEST_TAG_ATLAS, tag)) or str(field(WORLD_QUEST_TYPE_ATLAS, tag));
    end
    if not atlas and profession and not kind then
        -- Prefer Blizzard's own world-quest helper, then its skill-line
        -- atlas mapping (including a legacy, verified atlas fallback).
        if types and types.Profession ~= nil then
            atlas = nativeWorldAtlas(types.Profession, skill);
        end
        if not atlas then atlas, known = professionQuestAtlas(info, tag) end
    end
    -- The world subtype map is keyed separately from the quest tag ID.
    if not atlas and not kind and types and worldType ~= nil and worldType ~= types.Normal and worldType ~= types.Tag then
        if not (profession and worldType == types.Profession) then
            atlas = nativeWorldAtlas(worldType, skill) or str(field(WORLD_QUEST_TYPE_ATLAS, worldType));
        end
        if not atlas then
            if worldType == types.PvP then atlas = "worldquest-icon-pvp-ffa";
            elseif worldType == types.PetBattle then atlas = "worldquest-icon-petbattle";
            elseif worldType == types.WorldBoss then atlas = "vignettekillboss";
            elseif worldType == types.Dungeon then atlas = "worldquest-icon-dungeon";
            elseif worldType == types.Raid then return "Raid", known end
        end
    end
    -- Account is a separate scope marker. Do not repeat it as a category.
    if not atlas and tag and not (tags and (tag == tags.Account or tag == tags.SideQuest)) then
        atlas = str(field(QUEST_TAG_ATLAS, tag));
        if not atlas and QuestUtil and type(QuestUtil.GetQuestTypeDetails) == "function" then
            local good, tagID, _, nativeAtlas = pcall(QuestUtil.GetQuestTypeDetails, questID);
            if good and id(tagID) == tag then atlas = str(nativeAtlas) end
        end
        if not atlas and tags then
            if tag == tags.PvP then atlas = "worldquest-icon-pvp-ffa";
            elseif tag == tags.Legendary then atlas = "UI-QuestPoiLegendary-QuestBang" end
        end
    end
    return atlas and ("questtag:" .. atlas) or
        (kind == "party" and "Dungeon" or kind == "raid" and "Raid" or kind == "delve" and "Delve" or nil), known;
end

-- Hover-only reads: return public text for the exact marker, not for
-- whatever other classification or account flag the quest may have.
-- No tooltip data is stored in the tag cache or rendered quest models.
function sections.questIconTooltip(questID, key, scope)
    if not id(questID) or not C_QuestLog or not str(key) then return end
    local api, tags = C_QuestLog, Enum and Enum.QuestTag;
    if scope then
        if call(api.IsAccountQuest, questID) == true then
            return "Account-wide Quest", "This is an account-wide quest.";
        end
        local info = call(api.GetQuestTagInfo, questID);
        local tag = id(field(info, "tagID"));
        if tag and tags and tags.Account == tag then
            return "Account-wide Quest", "This is an account-wide quest.";
        end
        if call(api.QuestContainsFirstTimeRepBonusForPlayer, questID) == true then
            return "Warband Reputation", "First-time reputation bonus available.";
        end
        return; -- Missing or changed scope must not be guessed from art.
    end

    local info = call(api.GetQuestTagInfo, questID);
    local tag = id(field(info, "tagID"));
    local kind = questTagKind(tag, tags);
    local resolved = readable(info) and nativeQuestTypeIcon(questID, info, tag, tags, kind);
    if resolved == key then
        local name = str(field(info, "tagName"));
        local types = Enum and Enum.QuestTagType;
        local worldType = number(field(info, "worldQuestType"));
        local skill = id(field(info, "tradeskillLineID")) or professionTagSkills[tag];
        if not kind and (skill or (types and worldType ~= nil and worldType == types.Profession)) then
            local profession = skill and call(C_TradeSkillUI and C_TradeSkillUI.GetProfessionInfoBySkillLineID, skill);
            return "Profession", str(field(profession, "professionName")) or name;
        end
        -- Native labels are localized. Avoid an account/side-quest label
        -- when the actual right-hand marker represents a world subtype.
        if tags and (tag == tags.Account or tag == tags.SideQuest) then name = nil end
        if kind then
            if name then return name end
            if tags and tag == tags.Heroic then return "Heroic Dungeon" end
            return kind == "party" and "Dungeon" or kind == "raid" and "Raid"
                or kind == "delve" and "Delve" or "Scenario";
        end
        -- Native world subtype can differ from the general tag. Prefer
        -- localized text for a matching native tag, otherwise the subtype.
        if types and worldType ~= nil then
            if worldType == types.PvP then return (tags and tag == tags.PvP and name) or str(PVP) or "PvP";
            elseif worldType == types.PetBattle then return (tags and tag == tags.PetBattle and name) or "Pet Battle";
            elseif worldType == types.WorldBoss then return (tags and tag == tags.WorldBoss and name) or "World Boss";
            elseif worldType == types.Dungeon then return str(DUNGEON) or "Dungeon";
            elseif worldType == types.Raid then return str(RAID) or "Raid";
            elseif types.Prey and worldType == types.Prey then return "Prey Hunt"; end
        end
        if name then return name end
    end
    -- Native legend helper can supply a localized tag name when the raw
    -- quest-tag record lacks it. Match the actual atlas before using it.
    if QuestUtil and type(QuestUtil.GetQuestTypeDetails) == "function" then
        local good, nativeTag, label, atlas = pcall(QuestUtil.GetQuestTypeDetails, questID);
        atlas = good and str(atlas);
        label = good and str(label);
        if atlas and label and key == "questtag:" .. atlas
            and (not tags or not tags.Account or id(nativeTag) ~= tags.Account) then return label end
    end
    -- Classification markers can exist without conventional quest tags.
    -- Only display a classification confirmed by the current client.
    local classes = Enum and Enum.QuestClassification;
    if not classes then return end
    local classification = call(C_QuestInfoSystem and C_QuestInfoSystem.GetQuestClassification, questID);
    if not finite(classification) then
        local index = id(call(api.GetLogIndexForQuestID, questID));
        local log = index and call(api.GetInfo, index);
        if id(field(log, "questID")) == questID then classification = field(log, "questClassification") end
    end
    if sections.classificationIcon(classification) ~= key then return end
    if classification == classes.Important then return "Important Quest";
    elseif classification == classes.Legendary then return "Legendary Quest";
    elseif classification == classes.Meta then return "Meta Quest";
    elseif classification == classes.Recurring then return "Recurring Quest"; end
end

sections.questTags = {};
sections.questTagCount = 0;
function sections.questTag(questID, readClassification)
    local cached = sections.questTags[questID];
    if cached == false then return end
    if cached and not cached.retryAt then return cached end
    local now;
    if cached then
        now = number(call(GetTime));
        if now and now < cached.retryAt then return cached end
    end
    local tags = Enum and Enum.QuestTag;
    local api = C_QuestLog;
    if not api then return end
    -- Retain only the independently resolved parts of a partial read.
    -- A restricted scope/reward API must not repeat a known quest-tag
    -- lookup (or vice versa) every time the retry window opens.
    local tagKnown, accountTag, kind, icon;
    local accountKnown, account, bonusKnown, bonus;
    if cached then
        tagKnown, accountTag, kind, icon = cached.tagKnown, cached.accountTag, cached.kind, cached.icon;
        accountKnown, account = cached.accountKnown, cached.account;
        bonusKnown, bonus = cached.bonusKnown, cached.bonus;
    end
    if not tagKnown then
        local tag, info;
        tagKnown = true;
        if type(api.GetQuestTagInfo) == "function" then
            local ok;
            info, ok = call(api.GetQuestTagInfo, questID);
            local value = field(info, "tagID");
            tag = id(value);
            tagKnown = ok and (info == nil or tag ~= nil or value == 0);
        end
        if tagKnown then
            kind = questTagKind(tag, tags);
            accountTag = tag and tags and tag == tags.Account;
            local resolvedIcon, iconKnown;
            if info then
                resolvedIcon, iconKnown = nativeQuestTypeIcon(questID, info, tag, tags, kind);
                -- A partially secret record may still provide a public
                -- dungeon tag. Preserve that marker and retry only this domain.
                tagKnown = iconKnown and public(info.worldQuestType) and public(info.tradeskillLineID);
            else iconKnown = true end
            -- Tasks and older log records may lack a public classification.
            -- Query it only on a cold metadata lookup, never each render.
            if not resolvedIcon and readClassification then
                local classification = call(C_QuestInfoSystem and C_QuestInfoSystem.GetQuestClassification, questID);
                resolvedIcon = sections.classificationIcon(classification);
            end
            if tagKnown or resolvedIcon then icon = resolvedIcon end
        end
    end
    -- Account scope and first-time Warband rewards are separate facts.
    if accountTag then
        accountKnown, account = true, true;
    elseif not accountKnown then
        accountKnown = true;
        if type(api.IsAccountQuest) == "function" then
            local value, ok = call(api.IsAccountQuest, questID);
            accountKnown = ok and type(value) == "boolean";
            account = accountKnown and value;
        end
    end
    if not account and not bonusKnown then
        bonusKnown = true;
        if type(api.QuestContainsFirstTimeRepBonusForPlayer) == "function" then
            local value, ok = call(api.QuestContainsFirstTimeRepBonusForPlayer, questID);
            bonusKnown = ok and type(value) == "boolean";
            bonus = bonusKnown and value;
        end
    end
    local scopeIcon;
    if account then
        local atlas = tags and tags.Account and str(field(QUEST_TAG_ATLAS, tags.Account));
        scopeIcon = atlas and ("questtag:" .. atlas) or "warband";
    elseif bonus then
        scopeIcon = "warband";
    end
    local reliable = tagKnown and accountKnown and (account or bonusKnown);
    local result;
    if kind or icon or scopeIcon or not reliable then
        result = {kind=kind, icon=icon, scopeIcon=scopeIcon};
        if not reliable then
            now = now or number(call(GetTime));
            if now then
                result.retryAt = now + 2;
                result.tagKnown, result.accountTag = tagKnown, accountTag;
                result.accountKnown, result.account = accountKnown, account;
                result.bonusKnown, result.bonus = bonusKnown, bonus;
            end
        end
    end
    -- Do not persist unknown data on a client without a usable clock.
    if not reliable and not now then return result end
    if cached == nil then
        if sections.questTagCount >= 256 then wipe(sections.questTags); sections.questTagCount = 0 end
        sections.questTagCount = sections.questTagCount + 1;
    end
    sections.questTags[questID] = result or false;
    return result;
end

-- GetInstanceInfo returns a *game* map ID, not a UI map ID. Never compare
-- it to quest map IDs or merge quests merely because names/zones match.
-- The active player's UI-map group (floors) and dungeon ancestry provide
-- positive evidence. Missing/restricted data leaves a quest in its normal
-- section until a later quest-data or travel event can resolve it.
function sections.setQuestContext(kind, difficulty, gameMapID, heading, visit)
    local valid = kind == "party" or kind == "raid" or kind == "scenario";
    if not valid then sections.questContext = nil; return end
    local key = visit and visit.key or (kind .. ":" .. tostring(gameMapID or "") .. ":" .. tostring(difficulty or ""));
    local old = sections.questContext;
    if not old or old.key ~= key or old.heading ~= heading then
        sections.questContext = {key=key, kind=kind, heading=heading};
    end
end

function sections.placementContext()
    return sections.questContext or sections.preyContext;
end

-- Native section icons are resolved on demand from Blizzard's own tag
-- table. The quest-in-progress atlas serves as a generic fallback when
-- a client has no dedicated Prey or Scenario atlas.
function sections.activityIcon(heading)
    local tags = Enum and Enum.QuestTag;
    if heading == "Scenario" and tags and tags.Scenario then
        local atlas = str(field(QUEST_TAG_ATLAS, tags.Scenario));
        if atlas then return "questtag:" .. atlas end
        return "incomplete";
    end
    if heading == "Prey Hunt" then
        local context = sections.preyContext;
        if context and context.icon == nil then
            local icon;
            if QuestUtil and type(QuestUtil.GetQuestTypeDetails) == "function" then
                local ok, _, _, atlas = pcall(QuestUtil.GetQuestTypeDetails, context.preyID);
                if ok and str(atlas) then icon = "questtag:" .. atlas end
            end
            context.icon = icon or "incomplete";
        end
        return context and context.icon or "incomplete";
    end
    return heading;
end

function sections.questMap(questID)
    local map = id(call(GetQuestUiMapID, questID, true));
    if not map then map = id(call(C_QuestLog and C_QuestLog.GetQuestUiMapID, questID, true)); end
    return map;
end

local function dungeonMaps(mapID, maps)
    local dungeonType = Enum and Enum.UIMapType and Enum.UIMapType.Dungeon or 4;
    for depth=1,12 do
        if not mapID then break end
        local info = call(C_Map and C_Map.GetMapInfo, mapID);
        local mapType = number(field(info, "mapType"));
        -- No shared outdoor zone, continent, or world is evidence.
        if not mapType then return false end
        if mapType < dungeonType then return true end
        if maps[mapID] then return true end
        maps[mapID] = true;
        local parent = field(info, "parentMapID");
        if not public(parent) then return false end
        mapID = id(parent);
    end
    return mapID == nil;
end

function sections.matchesQuest(tag, questMap, playerMap)
    local context = sections.questContext;
    if not context or not tag or not questMap then return false end
    playerMap = playerMap or context.playerMap;
    if not playerMap then return false end
    local kind = context.heading == "Delve" and "delve" or context.kind;
    if tag.kind ~= kind then return false end
    if context.playerMap ~= playerMap or not context.mapsKnown then
        context.playerMap, context.maps, context.matches, context.matchCount = playerMap, {}, {}, 0;
        context.mapsKnown = dungeonMaps(playerMap, context.maps);
        local group, groupKnown = call(C_Map and C_Map.GetMapGroupID, playerMap);
        context.group, context.groupKnown = id(group), groupKnown;
    end
    local cached = context.matches[questMap];
    if cached ~= nil then return cached end
    local matched = context.maps[questMap] == true;
    local groupKnown = context.groupKnown;
    if not matched and context.group then
        local group, readable = call(C_Map and C_Map.GetMapGroupID, questMap);
        groupKnown = readable;
        matched = id(group) == context.group;
    end
    local questMapsKnown;
    if not matched then
        local maps = {};
        questMapsKnown = dungeonMaps(questMap, maps);
        for map in pairs(maps) do if context.maps[map] then matched = true; break end end
    end
    -- Cache only definitive results; an unavailable map may recover.
    if (matched or (context.mapsKnown and questMapsKnown and (groupKnown or not (C_Map and C_Map.GetMapGroupID))))
        and context.matchCount < 128 then
        context.matches[questMap] = matched;
        context.matchCount = context.matchCount + 1;
    end
    return matched;
end

local function instanceContent()
    local previousSets, previousIDs = sections.scenarioWidgetSets, sections.scenarioWidgetIDs;
    local entries, ok = scenarioStages();
    if not ok then sections.scenarioWidgetSets, sections.scenarioWidgetIDs = previousSets, previousIDs end;
    local visit, instanceOK, kind, difficulty, mapID = instanceVisit();
    local mythic, keystoneActive;
    if instanceOK then mythic, keystoneActive = mythicInfo(visit); end
    local heading = instanceHeading(kind, difficulty, mapID, mythic, keystoneActive);
    if instanceOK then sections.setQuestContext(kind, difficulty, mapID, heading, visit); end
    local outdoor = instanceOK and kind == "none" and heading == "Scenario";
    if ok and #entries > 0 then
        entries[1].source = "scenario";
        entries[1].instanceKey = visit and visit.key;
        entries[1].instanceMapID, entries[1].instanceDifficulty = mapID, difficulty;
        if visit and not mythic then
            local mode = visit.difficultyName;
            if visit.kind == "party" and call(C_LFGInfo and C_LFGInfo.IsInLFGFollowerDungeon) == true then mode = "Follower" end
            if mode then entries[1].note = (entries[1].note and (entries[1].note .. " - ") or "") .. mode end
        end
        if mythic then
            entries[1].mythic = mythic;
            entries[1].title = (mythic.name or visit.name) .. " +" .. mythic.level;
        end
        appendTrackerWidgets(entries);
        return entries, true, heading, outdoor;
    end
    if not instanceOK then return nil, false end
    local last = sections.cache.scenario and sections.cache.scenario.entries[1];
    -- A public non-instance result must not retain a previous Mythic+ widget
    -- merely because the scenario API is temporarily unavailable.
    if not visit and not ok and last and last.mythic then return empty, true, heading end
    if not ok and last and last.source == "scenario" and last.instanceKey == (visit and visit.key) then
        if not mythic and not last.mythic then return nil, false end
        -- Preserve the last public criteria but update run metadata (notably
        -- completion/reset) even if scenario data is temporarily restricted.
        local entry = {};
        for k,v in pairs(last) do entry[k] = v end
        entry.mythic = mythic or nil;
        entry.title = mythic and ((mythic.name or visit.name) .. " +" .. mythic.level) or (visit and visit.name or last.title);
        entry.note = "Objective details temporarily unavailable";
        local previous = sections.cache.scenario.entries;
        local retained = {entry};
        for i=2,#previous do retained[i] = previous[i] end
        return retained, true, heading, outdoor;
    end
    if not visit then
        if ok then appendTrackerWidgets(entries) end
        return entries, ok, heading, outdoor;
    end
    local entry = row(mythic and ((mythic.name or visit.name) .. " +" .. mythic.level) or visit.name);
    entry.mythic = mythic or nil;
    entry.instanceKey, entry.instanceMapID, entry.instanceDifficulty = visit.key, visit.mapID, visit.difficulty;
    local mode = visit.difficultyName;
    if visit.kind == "party" and call(C_LFGInfo and C_LFGInfo.IsInLFGFollowerDungeon) == true then mode = "Follower"; end
    entry.note = (visit.kind == "raid" and "Raid" or "Dungeon") .. (mode and (" - " .. mode) or "");
    if not appendLockout(entry, visit) then appendVisitBosses(entry, visit) end
    if visit.active then entry.note = entry.note .. " - In progress: " .. visit.active end
    entries = {entry};
    if ok then appendTrackerWidgets(entries) end
    return entries, true, heading, outdoor;
end

local preyStageKeys = {"Cold", "Warm", "Hot", "Final"};
local preyWidgetGetters = {"GetObjectiveTrackerWidgetSetID", "GetBelowMinimapWidgetSetID", "GetTopCenterWidgetSetID"};
local function readPreyStage(api, stages, widgetID)
    local info = call(api.GetPreyHuntProgressWidgetVisualizationInfo, widgetID);
    if field(info, "shownState") ~= (Enum.WidgetShownState and Enum.WidgetShownState.Shown or 1) then return end
    local value = field(info, "progressState");
    for i, name in ipairs(preyStageKeys) do
        if stages[name] ~= nil and value == stages[name] then return i end
    end
end
local function prey()
    local api = C_UIWidgetManager;
    local getActive = C_QuestLog and C_QuestLog.GetActivePreyQuest;
    local types = Enum and Enum.UIWidgetVisualizationType;
    local stages = Enum and Enum.PreyHuntProgressState;
    if type(getActive) ~= "function" or not api or not types or types.PreyHuntProgress == nil
        or not stages or type(api.GetPreyHuntProgressWidgetVisualizationInfo) ~= "function" then
        sections.preyQuestID, sections.preyWidgetID, sections.preyWidgetSets, sections.preyContext = nil, nil, nil, nil;
        return empty, true
    end
    local active, ok = call(getActive);
    if not ok then return nil, false end
    local questID = id(active);
    if not questID then
        sections.preyQuestID, sections.preyWidgetID, sections.preyWidgetSets, sections.preyContext = nil, nil, nil, nil;
        return empty, true;
    end
    if sections.preyQuestID ~= questID then
        sections.preyQuestID, sections.preyWidgetID, sections.preyWidgetSets = questID, nil, nil;
    end
    if not sections.preyContext or sections.preyContext.preyID ~= questID then
        sections.preyContext = {key="prey:" .. questID, heading="Prey Hunt", preyID=questID};
    end
    local entry = row(getQuestTitle(questID));
    entry.preyID = questID;
    local tag = sections.questTag(questID, true);
    entry.tagIcon, entry.scopeIcon = tag and tag.icon, tag and tag.scopeIcon;
    local widgetID = sections.preyWidgetID;
    local state = widgetID and readPreyStage(api, stages, widgetID);
    if not state then
        -- Discovery is needed only for a new hunt or a replaced/hidden
        -- widget. Ordinary stage transitions read the cached widget ID.
        sections.preyWidgetID = nil;
        local sets = sections.preyWidgetSets;
        if sets then wipe(sets) else sets = {}; sections.preyWidgetSets = sets end
        for _, getterName in ipairs(preyWidgetGetters) do
            local setID = id(call(api[getterName]));
            if setID and not sets[setID] then
                sets[setID] = true;
                local widgets = not state and call(api.GetAllWidgetsBySetID, setID);
                if readable(widgets) then
                    for _, widget in ipairs(widgets) do
                        if field(widget, "widgetType") == types.PreyHuntProgress then
                            local candidate = id(field(widget, "widgetID"));
                            state = candidate and readPreyStage(api, stages, candidate);
                            if state then sections.preyWidgetID = candidate; break end
                        end
                    end
                end
            end
        end
    end
    if state then
        -- Four display steps (25/50/75/100), not a measurable percentage.
        -- "Final" means final hunt phase, not that the quest is complete.
        objective(entry, "Hunt intensity", false, nil, nil, state * 25, nil, preyStageKeys[state]);
    else
        entry.note = "Hunt progress temporarily unavailable";
    end
    return {entry}, true;
end

local function reagentInfo(cache, itemID, currencyID)
    local key = itemID and ("i" .. itemID) or (currencyID and ("c" .. currencyID));
    if not key then return nil end
    local record = cache[key];
    if not record then
        if itemID then
            record = {
                name=str(call(C_Item and C_Item.GetItemNameByID or GetItemInfo, itemID)) or ("Item " .. itemID),
                count=number(call(C_Item and C_Item.GetItemCount or GetItemCount, itemID, true, false, true, true)),
            };
        else
            local currency = call(C_CurrencyInfo and C_CurrencyInfo.GetCurrencyInfo, currencyID);
            record = {name=str(field(currency, "name")) or ("Currency " .. currencyID), count=number(field(currency, "quantity"))};
        end
        cache[key] = record;
    end
    return record, key;
end

-- Required base reagent slots only. Quality alternatives in a slot are
-- counted once per item ID; optional reagents are not marked mandatory.
local function recipes()
    local entries;
    if not C_TradeSkillUI or type(C_TradeSkillUI.GetRecipesTracked) ~= "function" then return entries or empty, true end
    local basic = Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic or 1;
    local materials;
    for pass=1,2 do
        local recraft = pass == 2;
        local tracked, ok = call(C_TradeSkillUI.GetRecipesTracked, recraft);
        if not ok or not readable(tracked) then return nil, false end
        for _, value in ipairs(tracked) do
            local recipeID = id(value);
            if not recipeID then return nil, false end
            if not materials then materials = {}; end
            local recipe = call(C_TradeSkillUI.GetRecipeInfo, recipeID);
            local schematic, schematicOK = call(C_TradeSkillUI.GetRecipeSchematic, recipeID, recraft);
            if not schematicOK or not readable(schematic) then return nil, false end
            local name = str(field(recipe, "name")) or str(field(schematic, "name")) or ("Recipe " .. recipeID);
            local entry = row(name .. (recraft and " (Recraft)" or ""));
            entry.category = "Professions";
            entry.recipeID, entry.recraft = recipeID, recraft;
            local slots = field(schematic, "reagentSlotSchematics");
            if not readable(slots) then return nil, false end
            for _, slot in ipairs(slots) do
                if not readable(slot) then return nil, false end
                local required = number(field(slot, "quantityRequired"));
                local rt = field(slot, "reagentType");
                local slotInfo = field(slot, "slotInfo");
                local isRequired = field(slot, "required");
                if required and required > 0 and (isRequired == true or rt == basic) then
                    local reagentList = field(slot, "reagents");
                    if not readable(reagentList) then return nil, false end
                    local seen, label, available, known = {}, nil, 0, true;
                    local differentNames;
                    for _, reagent in ipairs(reagentList) do
                        if not readable(reagent) then return nil, false end
                        local material, key = reagentInfo(materials, id(field(reagent, "itemID")), id(field(reagent, "currencyID")));
                        if material and not seen[key] then
                            seen[key] = true;
                            if label and label ~= material.name then differentNames = true end
                            label = label or material.name;
                            if material.count ~= nil then available = available + material.count else known = false end
                        end
                    end
                    if label then
                        if differentNames then label = str(field(slotInfo, "slotText")) or "Reagent alternatives" end
                        -- Midnight can express different costs for individual
                        -- alternatives. Do not sum these as a uniform slot.
                        local variable = field(slot, "variableQuantities");
                        if readable(variable) and #variable > 0 then
                            local shown;
                            for _, option in ipairs(variable) do
                                local reagent = field(option, "reagent");
                                local itemID = id(field(reagent, "itemID"));
                                local need = number(field(option, "quantity"));
                                if itemID and need then
                                    local material = reagentInfo(materials, itemID);
                                    local count = material.count;
                                    objective(entry, "Option: " .. material.name .. (count and "" or (" (need " .. need .. ")")), count and count >= need, count, need);
                                    shown = true;
                                end
                            end
                            if not shown then objective(entry, label .. " (variable cost)", false) end
                        elseif known then objective(entry, label, available >= required, available, required);
                        else objective(entry, label .. " (need " .. required .. ")", false) end
                    end
                end
            end
            if #entry.objectives == 0 then entry.note = "No required reagent details available" end
            if not entries then entries = {}; end
            entries[#entries+1] = entry;
        end
    end
    return entries or empty, true;
end

local function achievements()
    local entries;
    local enum = Enum and Enum.ContentTrackingType;
    if not (C_ContentTracking and enum and enum.Achievement ~= nil and type(C_ContentTracking.GetTrackedIDs) == "function") then return entries or empty, true end
    local ids, ok = call(C_ContentTracking.GetTrackedIDs, enum.Achievement);
    if not ok or not readable(ids) then return nil, false end
    for _, value in ipairs(ids) do
        local achievementID = id(value);
        if not achievementID then return nil, false end
        local success, _, name, _, completed, _, _, _, description = pcall(GetAchievementInfo, achievementID);
        if not success or not public(name) or not public(completed) then return nil, false end
        local entry = row(str(name) or ("Achievement " .. achievementID));
        entry.achievementID = achievementID;
        local count = number(call(GetAchievementNumCriteria, achievementID));
        if not count then return nil, false end
        for index=1,count do
            local read, text, _, done, quantity, required, _, flags, _, formatted = pcall(GetAchievementCriteriaInfo, achievementID, index);
            if not read or not public(text) or not public(done) or not public(quantity) or not public(required) then return nil, false end
            local q, total, bits = number(quantity), number(required), number(flags);
            local flag = number(EVALUATION_TREE_FLAG_PROGRESS_BAR) or 1;
            local bar = flag > 0 and bits and math.floor(bits / flag) % 2 == 1;
            local percent, label;
            if bar and q and total and total > 0 then
                percent = done == true and 100 or math.min(100, q / total * 100);
                label = str(formatted);
                if not label or not label:find("/", 1, true) then label = q .. " / " .. total end
                if not str(text) then text = str(description) end
            end
            objective(entry, text, done == true, quantity, required, percent, false, label);
        end
        if #entry.objectives == 0 then entry.note = completed == true and "Complete" or str(description) end
        if not entries then entries = {}; end
        entries[#entries+1] = entry;
    end
    return entries or empty, true;
end

-- Collectables use a trackable type to get the title, but a distinct
-- target type/ID to get the objective. Never conflate the two enums.
local function collections()
    local entries, api, types = nil, C_ContentTracking, Enum and Enum.ContentTrackingType;
    if not (api and types and type(api.GetTrackedIDs) == "function") then return entries or empty, true end
    if call(api.GetCollectableSourceTrackingEnabled) == false then return entries or empty, true end
    for _, kind in ipairs({"Mount", "Appearance", "Decor"}) do
        local trackType = types[kind];
        if trackType ~= nil then
            local ids, ok = call(api.GetTrackedIDs, trackType);
            if not ok or not readable(ids) then return nil, false end
            for _, value in ipairs(ids) do
                local trackID = id(value);
                if not trackID then return nil, false end
                local title = str(call(api.GetTitle, trackType, trackID));
                local entry = row(title or (kind .. " " .. trackID));
                entry.trackType, entry.trackID = trackType, trackID;
                local good, targetType, targetID;
                if type(api.GetCurrentTrackingTarget) == "function" then
                    good, targetType, targetID = pcall(api.GetCurrentTrackingTarget, trackType, trackID);
                end
                if good and number(targetType) and id(targetID) then
                    entry.targetType, entry.targetID = targetType, targetID;
                    local text = str(call(api.GetObjectiveText, targetType, targetID, false));
                    if text then objective(entry, text, false) end
                end
                if #entry.objectives == 0 then entry.note = "Source details temporarily unavailable" end
                if not entries then entries = {}; end
                entries[#entries+1] = entry;
            end
        end
    end
    return entries or empty, true;
end

-- The client formats requirement strings (including any counts). Do not
-- invent numeric progress from a criteria ID or scan the untracked catalog.
local function trackedActivities(getTracked, getInfo, nameKey, fallback)
    local entries;
    if type(getTracked) ~= "function" or type(getInfo) ~= "function" then return entries or empty, true end
    local tracked, ok = call(getTracked);
    if not ok or not readable(tracked) then return nil, false end
    local ids = field(tracked, "trackedIDs");
    if not readable(ids) then return nil, false end
    for _, value in ipairs(ids) do
        local activityID = id(value);
        if not activityID then return nil, false end
        local info, known = call(getInfo, activityID);
        if not known or not readable(info) then return nil, false end
        local entry = row(str(field(info, nameKey)) or (fallback .. " " .. activityID));
        entry.category = fallback == "Activity" and "Traveler's Log" or "Endeavors";
        entry.activityID = activityID;
        local requirements = field(info, "requirementsList");
        if readable(requirements) then
            for _, requirement in ipairs(requirements) do
                if not readable(requirement) then return nil, false end
                objective(entry, field(requirement, "requirementText"), field(requirement, "completed") == true);
            end
        end
        if #entry.objectives == 0 then
            entry.note = field(info, "completed") == true and "Complete" or str(field(info, "description"));
        end
        if not entries then entries = {}; end
        entries[#entries+1] = entry;
    end
    return entries or empty, true;
end

local function monthly()
    local api = C_PerksActivities;
    return trackedActivities(api and api.GetTrackedPerksActivities, api and api.GetPerksActivityInfo, "activityName", "Activity");
end

local function endeavors()
    local api = C_NeighborhoodInitiative;
    if api and call(api.IsInitiativeEnabled) == false then return empty, true end
    return trackedActivities(api and api.GetTrackedInitiativeTasks, api and api.GetInitiativeTaskInfo, "taskName", "Endeavor");
end

local definitions = {
    {key="scenario", title="Scenario", read=instanceContent},
    {key="prey", title="Prey Hunt", read=prey},
    {key="recipes", title="", read=recipes},
    {key="world", title="World Quests", read=worldQuests},
    {key="achievements", title="Achievements", read=achievements},
    {key="collections", title="Collections", read=collections},
    {key="monthly", title="Traveler's Log", read=monthly},
    {key="endeavors", title="Endeavors", read=endeavors},
};
local eventKeys = {
    QUEST_LOG_UPDATE="world", QUEST_WATCH_UPDATE="world", QUEST_WATCH_LIST_CHANGED="world",
    QUEST_ACCEPTED="world", QUEST_REMOVED="world", QUEST_DATA_LOAD_RESULT="world", TASK_PROGRESS_UPDATE="world",
    QUESTTASK_UPDATE="world", WORLD_QUEST_COMPLETED_BY_SPELL="world", QUEST_POI_UPDATE="world",
    SCENARIO_UPDATE="scenario", SCENARIO_CRITERIA_UPDATE="scenario", SCENARIO_COMPLETED="scenario",
    SCENARIO_CRITERIA_SHOW_STATE_UPDATE="scenario", SCENARIO_BONUS_VISIBILITY_UPDATE="scenario",
    SCENARIO_BONUS_OBJECTIVE_COMPLETE="scenario", UPDATE_UI_WIDGET="scenario", UPDATE_ALL_UI_WIDGETS="scenario",
    ENCOUNTER_START="scenario", ENCOUNTER_END="scenario", BOSS_KILL="scenario", UPDATE_INSTANCE_INFO="scenario",
    CHALLENGE_MODE_START="scenario", CHALLENGE_MODE_COMPLETED="scenario", CHALLENGE_MODE_RESET="scenario",
    CHALLENGE_MODE_DEATH_COUNT_UPDATED="scenario", WORLD_STATE_TIMER_START="scenario", WORLD_STATE_TIMER_STOP="scenario",
    TRACKED_RECIPE_UPDATE="recipes", TRADE_SKILL_LIST_UPDATE="recipes", TRADE_SKILL_DATA_SOURCE_CHANGED="recipes",
    BAG_UPDATE_DELAYED="recipes", GET_ITEM_INFO_RECEIVED="recipes", CURRENCY_DISPLAY_UPDATE="recipes", PLAYERBANKSLOTS_CHANGED="recipes",
    CONTENT_TRACKING_UPDATE="achievements", TRACKED_ACHIEVEMENT_LIST_CHANGED="achievements",
    TRACKED_ACHIEVEMENT_UPDATE="achievements", CRITERIA_UPDATE="achievements", ACHIEVEMENT_EARNED="achievements",
    CONTENT_TRACKING_LIST_UPDATE="collections", CONTENT_TRACKING_IS_ENABLED_UPDATE="collections",
    TRACKABLE_INFO_UPDATE="collections", TRACKING_TARGET_INFO_UPDATE="collections",
};
-- Do not register events for unsupported optional feeds.
if C_PerksActivities and type(C_PerksActivities.GetTrackedPerksActivities) == "function" then
    eventKeys.PERKS_ACTIVITIES_TRACKED_LIST_CHANGED = "monthly";
    eventKeys.PERKS_ACTIVITIES_TRACKED_UPDATED = "monthly";
    eventKeys.PERKS_ACTIVITIES_UPDATED = "monthly";
    eventKeys.PERKS_ACTIVITY_COMPLETED = "monthly";
end
if C_NeighborhoodInitiative and type(C_NeighborhoodInitiative.GetTrackedInitiativeTasks) == "function" then
    eventKeys.INITIATIVE_TASKS_TRACKED_LIST_CHANGED = "endeavors";
    eventKeys.INITIATIVE_TASKS_TRACKED_UPDATED = "endeavors";
    eventKeys.NEIGHBORHOOD_INITIATIVE_UPDATED = "endeavors";
    eventKeys.INITIATIVE_TASK_COMPLETED = "endeavors";
end
-- Keep dirty state for invisible feeds without waking the combat
-- scheduler for every achievement, recipe, currency or bank event.
function sections.isCombatEvent(event)
    local key = eventKeys[event];
    return key == "scenario" or key == "world" or event == "UPDATE_UI_WIDGET" or event == "UPDATE_ALL_UI_WIDGETS";
end
local travelEvents = {PLAYER_LOGIN=true, PLAYER_ENTERING_WORLD=true, PLAYER_REGEN_ENABLED=true};
local zoneEvents = {ZONE_CHANGED=true, ZONE_CHANGED_NEW_AREA=true, ZONE_CHANGED_INDOORS=true};
local emptyFeedEvents = {CRITERIA_UPDATE="achievements", ACHIEVEMENT_EARNED="achievements",
    GET_ITEM_INFO_RECEIVED="recipes", CURRENCY_DISPLAY_UPDATE="recipes", PLAYERBANKSLOTS_CHANGED="recipes"};
local emptyReadAt = {};
local function skipEmptyFeed(event)
    local key = emptyFeedEvents[event];
    if not key or sections.dirty[key] then return false end
    local cached, last = sections.cache[key], emptyReadAt[key];
    if not cached or cached.stale or #cached.entries ~= 0 or last == nil then return false end
    -- If the membership event is unavailable, do not suppress passive
    -- refreshes. Preserve immediate list changes on supported clients.
    local registered = module.ctSectionOnlyEvents;
    if not registered or (key == "recipes" and not registered.TRACKED_RECIPE_UPDATE)
        or (key == "achievements" and not (registered.CONTENT_TRACKING_UPDATE or registered.TRACKED_ACHIEVEMENT_LIST_CHANGED)) then return false end
    local now = number(call(GetTime));
    return now ~= nil and now >= last and now - last < 5;
end
function sections.invalidate(event, payload, ...)
    if event == "QUEST_DATA_LOAD_RESULT" or event == "QUEST_ACCEPTED" or event == "QUEST_REMOVED" then
        local questID = id(payload);
        if questID and sections.questTags[questID] ~= nil then
            sections.questTags[questID] = nil;
            sections.questTagCount = sections.questTagCount - 1;
        end
        if sections.questContext then sections.questContext.playerMap = nil end
    end
    if zoneEvents[event] or event == "PLAYER_ENTERING_WORLD" then
        -- New identity forces the ordinary membership scan, including
        -- when alphabetical sorting is disabled.
        sections.questContext = nil;
    end
    if event == "ENCOUNTER_START" or event == "ENCOUNTER_END" or event == "BOSS_KILL" then
        encounterEvent(event, payload, ...);
    elseif event == "CHALLENGE_MODE_START" or event == "CHALLENGE_MODE_RESET" then
        sections.visit = nil;
        sections.mythic, sections.mythicTimerID = nil, nil;
    elseif event == "CHALLENGE_MODE_COMPLETED" then
        finishMythic();
        sections.mythicTimerID = nil;
    elseif event == "CHALLENGE_MODE_DEATH_COUNT_UPDATED" then
        -- Death counts and penalties are sampled by the independent
        -- one-second clock. No scenario or quest layout is needed.
        return false
    elseif event == "WORLD_STATE_TIMER_START" or event == "WORLD_STATE_TIMER_STOP" then
        if not sections.mythic then return false end
        sections.mythicTimerID = nil;
    elseif event == "PLAYER_ENTERING_WORLD" and sections.visit and not sections.visit.serverID then
        -- Without a public instance server identity, entry is a new visit.
        -- Don't carry previous normal-dungeon kills into an unrelated run.
        sections.visit = nil;
    end
    if event == "PLAYER_ENTERING_WORLD" then
        sections.preyWidgetID = nil;
        sections.mythicTimerID = nil;
        if sections.mythic and sections.mythic.finished then sections.mythic = nil end
    end
    if event == "UPDATE_UI_WIDGET" or event == "UPDATE_ALL_UI_WIDGETS" then
        local sets, preySets = sections.scenarioWidgetSets, sections.preyWidgetSets;
        local setID = event == "UPDATE_UI_WIDGET" and id(field(payload, "widgetSetID"));
        local kind = field(payload, "widgetType");
        local preyType = Enum and Enum.UIWidgetVisualizationType and Enum.UIWidgetVisualizationType.PreyHuntProgress;
        local preyOnly = preyType ~= nil and kind == preyType;
        local scenarioChanged = not preyOnly and sets and next(sets) and (not setID or sets[setID]);
        local preyChanged = preyOnly or (kind == nil and sections.preyQuestID and preySets and (not setID or preySets[setID]));
        if preyOnly and setID and (not preySets or not preySets[setID]) then sections.preyWidgetID = nil end
        if scenarioChanged then sections.dirty.scenario = true end
        if preyChanged then sections.dirty.prey = true end
        return not not (scenarioChanged or preyChanged);
    elseif event == "CONTENT_TRACKING_LIST_UPDATE" then
        sections.dirty.achievements, sections.dirty.collections = true, true;
        return true;
    elseif event == "TRACKABLE_INFO_UPDATE" or event == "TRACKING_TARGET_INFO_UPDATE" then
        -- Only a tracked record can change the visible collection section.
        local cache = sections.cache.collections;
        if not cache or #cache.entries == 0 then return false end
        local targetUpdate = event == "TRACKING_TARGET_INFO_UPDATE";
        local changedID = id((...));
        if number(payload) and changedID then
            local found;
            for _, entry in ipairs(cache.entries) do
                if targetUpdate then
                    -- An unresolved target may have just become available.
                    if not entry.targetID or (entry.targetType == payload and entry.targetID == changedID) then found = true; break end
                elseif entry.trackType == payload and entry.trackID == changedID then found = true; break end
            end
            if not found then return false end
        end
        sections.dirty.collections = true;
        return true;
    elseif event == "CONTENT_TRACKING_UPDATE" then
        local types = Enum and Enum.ContentTrackingType;
        if types and public(payload) and payload ~= nil then
            local key = payload == types.Achievement and "achievements" or "collections";
            sections.dirty[key] = true;
        else
            sections.dirty.achievements, sections.dirty.collections = true, true;
        end
        return true;
    end
    if skipEmptyFeed(event) then return false end
    local key = eventKeys[event];
    if key then
        sections.dirty[key] = true;
        if key == "world" then sections.dirty.prey = true end
        return true;
    end
    if zoneEvents[event] then
        sections.preyWidgetID = nil;
        sections.dirty.world, sections.dirty.scenario, sections.dirty.collections, sections.dirty.prey = true, true, true, true;
        return true;
    end
    if travelEvents[event] then
        for _, definition in ipairs(definitions) do sections.dirty[definition.key] = true end
        return true;
    end
end
local function scheduleWorldRefresh(timed)
    if not timed and sections.worldTimer then sections.worldTimer:Cancel(); sections.worldTimer = nil end
    if timed and not sections.worldTimer and C_Timer and type(C_Timer.NewTimer) == "function" then
        local timer;
        timer = call(C_Timer.NewTimer, 30, function()
            if not timer or sections.worldTimer ~= timer then return end
            sections.worldTimer = nil;
            sections.timerDirty = true;
            module.queueTrackerSectionsUpdate();
        end);
        if timer and type(timer.Cancel) == "function" then sections.worldTimer = timer end
    end
end
-- A countdown only needs a fresh time-left value, not another watch-list
-- scan or objective read. Expiration or an unavailable value triggers the
-- normal world-quest refresh so removed content cannot linger indefinitely.
local function refreshWorldTimers(cached)
    if not cached or cached.stale then return nil end
    local entries, timed;
    for i, entry in ipairs(cached.entries) do
        if entry.timed then
            timed = true;
            local remaining = number(call(C_TaskQuest and C_TaskQuest.GetQuestTimeLeftSeconds, entry.questID));
            if not remaining or remaining <= 0 then return nil end
            local note = worldNote(entry, remaining);
            if note ~= entry.note then
                if not entries then
                    entries = {};
                    for n, old in ipairs(cached.entries) do entries[n] = old end
                end
                local updated = {};
                for key, value in pairs(entry) do updated[key] = value end
                updated.note = note;
                entries[i] = updated;
            end
        end
    end
    return entries and {key=cached.key, title=cached.title, entries=entries} or cached, timed;
end

-- Reuse the prior list and unchanged public records. Only invalidated data
-- sources are queried, and normal countdown ticks never rebuild quest data.
function sections.isCombatContent(key)
    return key == "scenario" or key == "world" or key == "bonus" or key == "prey";
end

local function feedModel(key, title, entries, outdoor)
    entries = entries and #entries > 0 and entries or empty;
    local old = sections.cache[key];
    if old and not old.stale and old.title == title and old.outdoor == outdoor
        and old.entries == empty and entries == empty then return old end
    return {key=key, title=title, entries=entries, outdoor=outdoor};
end

local function storeModel(key, updated)
    if updated and not module.sameTrackerModel(sections.cache[key], updated) then
        sections.cache[key] = updated;
        sections.models = nil;
        if sections.isCombatContent(key) then sections.combatModels = nil end
    end
end

local function present(model)
    return model and (#model.entries > 0 or model.stale);
end
local function appendGroupEntries(entries, model)
    if not model then return end
    for _, entry in ipairs(model.entries) do entries[#entries+1] = entry end
    return model.stale;
end
local function addGroup(result, key, title, a, b, c)
    if not (present(a) or present(b) or present(c)) then
        if sections.groups then sections.groups[key] = nil end
        return;
    end
    local group = sections.groups and sections.groups[key];
    if not group or group.a ~= a or group.b ~= b or group.c ~= c or group.model.title ~= title then
        local entries = {};
        local staleA = appendGroupEntries(entries, a);
        local staleB = appendGroupEntries(entries, b);
        local staleC = appendGroupEntries(entries, c);
        group = {a=a, b=b, c=c, model={key=key, title=title, entries=entries, stale=staleA or staleB or staleC}};
        sections.groups = sections.groups or {};
        sections.groups[key] = group;
    end
    result[#result+1] = group.model;
end

function sections.collect(combatOnly, phase)
    local listKey = combatOnly and "combatModels" or "models";
    -- Bonus objectives are committed by the world feed. Only actual
    -- readers own dirty flags; a clean published list needs no feed scan.
    if not phase and sections[listKey] and not sections.timerDirty and not module.ctStartupYield then
        local dirty = sections.dirty;
        if not next(dirty) or (combatOnly and not (dirty.world or dirty.scenario or dirty.prey)) then
            return sections[listKey];
        end
    end
    for _, definition in ipairs(definitions) do
        local key = definition.key;
        local placement = (combatOnly or phase) and sections.isCombatContent(key);
        if (not combatOnly or placement) and (not phase or (phase == "placement") == placement) then
            if module.ctStartupYield then module.ctStartupYield(key); end
            local cached = sections.cache[key];
            local dirty = sections.dirty[key] or not cached;
            local updated;
            if key == "world" and sections.timerDirty then
                sections.timerDirty = nil;
                if not dirty then
                    local world, worldTimed = refreshWorldTimers(cached);
                    local bonus, bonusTimed = refreshWorldTimers(sections.cache.bonus);
                    if world and bonus then
                        updated = world;
                        storeModel("bonus", bonus);
                        scheduleWorldRefresh(worldTimed or bonusTimed);
                    else dirty = true end
                end
            end
            if dirty then
                sections.dirty[key] = nil;
                local widgetSets = key == "scenario" and sections.scenarioWidgetSets;
                local widgetIDs = key == "scenario" and sections.scenarioWidgetIDs;
                local success, entries, ok, detail, timed, bonuses = pcall(definition.read);
                if key == "world" then
                    -- Never retain partial task indexes, including after a
                    -- thrown or restricted API read. Published sets are separate.
                    wipe(worldIndex); wipe(bonusIndex);
                end
                if key == "scenario" then
                    if not (success and ok) then
                        sections.scenarioWidgetSets, sections.scenarioWidgetIDs = widgetSets, widgetIDs;
                    elseif sections.scenarioWidgetSets ~= widgetSets then
                        scenarioScratchSets, scenarioScratchIDs = widgetSets or {}, widgetIDs or {};
                    end
                    wipe(scenarioScratchSets);
                    wipe(scenarioScratchIDs);
                end
                if success and ok then
                    if key == "recipes" or key == "achievements" then
                        emptyReadAt[key] = #entries == 0 and number(call(GetTime)) or nil;
                    end
                    local title = key == "scenario" and str(detail) or definition.title;
                    updated = feedModel(key, title, entries, key == "scenario" and timed or nil);
                    if key == "world" then
                        if not module.sameTrackerModel(sections.worldIDs, detail) then sections.worldIDs = detail or empty end
                        storeModel("bonus", feedModel("bonus", "Bonus Objectives", bonuses));
                        scheduleWorldRefresh(timed);
                    end
                else
                    emptyReadAt[key] = nil;
                    if key == "world" then sections.taskListReadable = false end
                    local stale = true;
                    if (key == "monthly" or key == "endeavors" or key == "collections" or key == "prey") and (not cached or #cached.entries == 0) then
                        stale = nil;
                    end
                    updated = {key=key, title=cached and cached.title or definition.title, entries=cached and cached.entries or empty, stale=stale, outdoor=cached and cached.outdoor};
                    if key == "world" then
                        local bonus = sections.cache.bonus;
                        if bonus and #bonus.entries > 0 then
                            storeModel("bonus", {key="bonus", title=bonus.title, entries=bonus.entries, stale=true});
                        end
                        scheduleWorldRefresh(false);
                    end
                end
            end
            storeModel(key, updated);
        end
    end
    if phase == "placement" then return end
    if not sections[listKey] then
        local result, cache = {}, sections.cache;
        local scenario = cache.scenario;
        local outdoor = scenario and scenario.outdoor and scenario or nil;
        local instance = not outdoor and scenario or nil;
        -- An active instance keeps its native dynamic heading. Prey alone
        -- supplies the heading; the hunt is appended after any instance
        -- entries so the existing first-row Mythic+ timer remains intact.
        addGroup(result, "scenario", present(instance) and instance.title or "Prey Hunt", instance, cache.prey);
        addGroup(result, "world", "World Quests", cache.world, cache.bonus, outdoor);
        if not combatOnly then
            addGroup(result, "activities", "Activities", cache.monthly, cache.endeavors, cache.recipes);
            if present(cache.achievements) then result[#result+1] = cache.achievements end
            if present(cache.collections) then result[#result+1] = cache.collections end
        end
        sections[listKey] = #result > 0 and result or empty;
    end
    return sections[listKey];
end

module.registerTrackerSectionEvents(eventKeys);
