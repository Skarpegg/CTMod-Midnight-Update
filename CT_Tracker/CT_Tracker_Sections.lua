------------------------------------------------
-- Independent content feeds for the modern CT tracker.
-- All models contain public scalar values only, never native UI frames.
------------------------------------------------
local module = CT_Tracker;
if not module or not module.trackerInit or type(module.registerTrackerSectionEvents) ~= "function" then return end;
local sections = {dirty={}, cache={}, worldIDs={}, frames={}};
module.TrackerSections = sections;

local function public(value)
    return not (issecretvalue and issecretvalue(value));
end
local function readable(value)
    return public(value) and type(value) == "table" and (not canaccesstable or canaccesstable(value));
end
local function call(fn, ...)
    if type(fn) ~= "function" then return nil, false end
    local ok, value = pcall(fn, ...);
    if not ok or not public(value) or (type(value) == "table" and not readable(value)) then return nil, false end
    return value, true;
end
local function field(record, key)
    if not readable(record) then return nil end
    local value = record[key];
    if public(value) then return value end
end
local function number(value)
    if public(value) and type(value) == "number" and value >= 0 and value < math.huge then return value end
end
local function id(value)
    local n = number(value);
    if n and n > 0 and n == math.floor(n) then return n end
end
local function str(value)
    if public(value) and type(value) == "string" and value ~= "" then return value end
end
local function row(title)
    return {title=title, objectives={}};
end
local function objective(entry, text, completed, quantity, required, percent, formatted)
    text = str(text);
    if not text and percent == nil then return end
    text = text or "Progress";
    quantity, required = number(quantity), number(required);
    local fraction;
    if required and required > 0 and quantity then
        fraction = math.min(1, quantity / required);
        if not formatted then text = text .. " (" .. quantity .. "/" .. required .. ")" end
    end
    percent = number(percent);
    if percent then percent = math.min(100, percent); fraction = percent/100 end
    entry.objectives[#entry.objectives+1] = {text=text, finished=completed == true, progress=fraction, percent=percent};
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
local function worldQuests()
    local entries, seen, ids = {}, {}, {};
    local countAPI, indexAPI = C_QuestLog.GetNumWorldQuestWatches, C_QuestLog.GetQuestIDForWorldQuestWatchIndex;
    if type(countAPI) ~= "function" or type(indexAPI) ~= "function" then return entries, true, seen end
    local count = number(call(countAPI));
    if not count or count ~= math.floor(count) then return nil, false end
    local function add(questID)
        if not seen[questID] then seen[questID] = true; ids[#ids+1] = questID end
    end
    for index=1,count do
        local questID = id(call(indexAPI, index));
        if not questID then return nil, false end
        add(questID);
    end
    -- The task list may include bonus objectives: only active world quests
    -- are placed under World Quests. Do not track every map POI.
    local tasks = call(GetTasksTable);
    if readable(tasks) then
        for _, value in ipairs(tasks) do
            local questID = id(value);
            if questID and not seen[questID] and call(C_QuestLog.IsWorldQuest, questID) == true
                and call(C_TaskQuest and C_TaskQuest.IsActive, questID) == true
                and call(GetTaskInfo, questID) == true then add(questID) end
        end
    end
    local timed;
    local previous;
    local cached = sections.cache.world;
    for _, questID in ipairs(ids) do
        local entry = row(getQuestTitle(questID));
        entry.questID = questID;
        entry.complete = module.readTrackerQuestCompletion(questID);
        local objectives, ok = call(C_QuestLog.GetQuestObjectives, questID);
        local detailUnavailable = not ok or not readable(objectives);
        local progressPercent, progressRead;
        for _, info in ipairs(not detailUnavailable and objectives or {}) do
            if not readable(info) then detailUnavailable = true; break end
            local text = str(field(info, "text"));
            local completed = field(info, "finished") == true;
            local required, fulfilled = field(info, "numRequired"), field(info, "numFulfilled");
            local kind = field(info, "type") or field(info, "objectiveType");
            local types = Enum and Enum.QuestObjectiveType;
            local bar = type(kind) == "string" and kind:lower():gsub("[%s_%-]", "") == "progressbar"
                or (types and (types.ProgressBar or types.Progressbar) ~= nil and kind == (types.ProgressBar or types.Progressbar));
            local percent;
            if bar then
                if completed then percent = 100;
                else
                    if not progressRead then
                        progressPercent = number(call(GetQuestProgressBarPercent or C_QuestLog.GetQuestProgressBarPercent, questID));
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
                if cached then
                    for _, old in ipairs(cached.entries) do
                        if old.questID then previous[old.questID] = old end
                    end
                end
            end
            entry.objectives = previous[questID] and previous[questID].objectives or {};
            entry.detailUnavailable = true;
        end
        entry.note = worldNote(entry, entry.timed and remaining or nil);
        entries[#entries+1] = entry;
    end
    return entries, true, seen, timed;
end

local function scenarioStages()
    local entries = {};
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
        local count = number(field(step, "numCriteria"));
        if not count then return nil, false end
        for i=1,count do
            local criteria, criteriaOK = call(C_ScenarioInfo.GetCriteriaInfo, i);
            if not criteriaOK or not readable(criteria) then return nil, false end
            local text = str(field(criteria, "description"));
            local quantity, required = field(criteria, "quantity"), field(criteria, "totalQuantity");
            local formatted = str(field(criteria, "quantityString"));
            local weighted = field(criteria, "isWeightedProgress") == true;
            local progress = weighted and number(quantity);
            if progress and number(required) and required > 0 then progress = 100 * quantity / required end
            if formatted and text and not weighted then text = text .. " (" .. formatted .. ")" end
            objective(entry, text, field(criteria, "completed") == true, quantity, required, progress or nil, formatted ~= nil);
        end
        local weighted = number(field(step, "weightedProgress"));
        if weighted then
            local hasBar;
            for _, item in ipairs(entry.objectives) do if item.percent ~= nil then hasBar = true; break end end
            if not hasBar then objective(entry, "Progress", weighted >= 100, nil, nil, weighted) end
        end
        if #entry.objectives == 0 then
            local desc = str(field(step, "description"));
            if desc then objective(entry, desc, false) end
        end
    end
    entries[1] = entry;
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

local function instanceContent()
    local entries, ok = scenarioStages();
    local visit, instanceOK, kind, difficulty, mapID = instanceVisit();
    local mythic, keystoneActive;
    if instanceOK then mythic, keystoneActive = mythicInfo(visit); end
    local heading = instanceHeading(kind, difficulty, mapID, mythic, keystoneActive);
    if ok and #entries > 0 then
        entries[1].source = "scenario";
        entries[1].instanceKey = visit and visit.key;
        if mythic then
            entries[1].mythic = mythic;
            entries[1].title = (mythic.name or visit.name) .. " +" .. mythic.level;
        end
        return entries, true, heading;
    end
    if not instanceOK then return nil, false end
    local last = sections.cache.scenario and sections.cache.scenario.entries[1];
    -- A public non-instance result must not retain a previous Mythic+ widget
    -- merely because the scenario API is temporarily unavailable.
    if not visit and not ok and last and last.mythic then return {}, true, heading end
    if not ok and last and last.source == "scenario" and last.instanceKey == (visit and visit.key) then
        if not mythic and not last.mythic then return nil, false end
        -- Preserve the last public criteria but update run metadata (notably
        -- completion/reset) even if scenario data is temporarily restricted.
        local entry = {};
        for k,v in pairs(last) do entry[k] = v end
        entry.mythic = mythic or nil;
        entry.title = mythic and ((mythic.name or visit.name) .. " +" .. mythic.level) or (visit and visit.name or last.title);
        entry.note = "Objective details temporarily unavailable";
        return {entry}, true, heading;
    end
    if not visit then return entries, ok, heading end
    local entry = row(mythic and ((mythic.name or visit.name) .. " +" .. mythic.level) or visit.name);
    entry.mythic = mythic or nil;
    entry.note = (visit.kind == "raid" and "Raid" or "Dungeon") .. (visit.difficultyName and (" - " .. visit.difficultyName) or "");
    if not appendLockout(entry, visit) then appendVisitBosses(entry, visit) end
    if visit.active then entry.note = entry.note .. " - In progress: " .. visit.active end
    return {entry}, true, heading;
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
    local entries = {};
    if not C_TradeSkillUI or type(C_TradeSkillUI.GetRecipesTracked) ~= "function" then return entries, true end
    local basic = Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic or 1;
    local materials = {};
    for pass=1,2 do
        local recraft = pass == 2;
        local tracked, ok = call(C_TradeSkillUI.GetRecipesTracked, recraft);
        if not ok or not readable(tracked) then return nil, false end
        for _, value in ipairs(tracked) do
            local recipeID = id(value);
            if not recipeID then return nil, false end
            local recipe = call(C_TradeSkillUI.GetRecipeInfo, recipeID);
            local schematic, schematicOK = call(C_TradeSkillUI.GetRecipeSchematic, recipeID, recraft);
            if not schematicOK or not readable(schematic) then return nil, false end
            local name = str(field(recipe, "name")) or str(field(schematic, "name")) or ("Recipe " .. recipeID);
            local entry = row(name .. (recraft and " (Recraft)" or ""));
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
            entries[#entries+1] = entry;
        end
    end
    return entries, true;
end

local function achievements()
    local entries = {};
    local enum = Enum and Enum.ContentTrackingType;
    if not (C_ContentTracking and enum and enum.Achievement ~= nil and type(C_ContentTracking.GetTrackedIDs) == "function") then return entries, true end
    local ids, ok = call(C_ContentTracking.GetTrackedIDs, enum.Achievement);
    if not ok or not readable(ids) then return nil, false end
    for _, value in ipairs(ids) do
        local achievementID = id(value);
        if not achievementID then return nil, false end
        local success, _, name, _, completed, _, _, _, description = pcall(GetAchievementInfo, achievementID);
        if not success or not public(name) or not public(completed) then return nil, false end
        local entry = row(str(name) or ("Achievement " .. achievementID));
        local count = number(call(GetAchievementNumCriteria, achievementID));
        if not count then return nil, false end
        for index=1,count do
            local read, text, _, done, quantity, required = pcall(GetAchievementCriteriaInfo, achievementID, index);
            if not read or not public(text) or not public(done) or not public(quantity) or not public(required) then return nil, false end
            objective(entry, text, done == true, quantity, required);
        end
        if #entry.objectives == 0 then entry.note = completed == true and "Complete" or str(description) end
        entries[#entries+1] = entry;
    end
    return entries, true;
end

local definitions = {
    {key="scenario", title="Scenario", read=instanceContent},
    {key="recipes", title="", read=recipes},
    {key="world", title="World Quests", read=worldQuests},
    {key="achievements", title="Achievements", read=achievements},
};
local eventKeys = {
    QUEST_LOG_UPDATE="world", QUEST_WATCH_UPDATE="world", QUEST_WATCH_LIST_CHANGED="world",
    QUEST_ACCEPTED="world", QUEST_REMOVED="world", QUEST_DATA_LOAD_RESULT="world", TASK_PROGRESS_UPDATE="world",
    QUESTTASK_UPDATE="world", WORLD_QUEST_COMPLETED_BY_SPELL="world", QUEST_POI_UPDATE="world",
    SCENARIO_UPDATE="scenario", SCENARIO_CRITERIA_UPDATE="scenario", SCENARIO_COMPLETED="scenario",
    SCENARIO_CRITERIA_SHOW_STATE_UPDATE="scenario", SCENARIO_BONUS_VISIBILITY_UPDATE="scenario",
    ENCOUNTER_START="scenario", ENCOUNTER_END="scenario", BOSS_KILL="scenario", UPDATE_INSTANCE_INFO="scenario",
    CHALLENGE_MODE_START="scenario", CHALLENGE_MODE_COMPLETED="scenario", CHALLENGE_MODE_RESET="scenario",
    CHALLENGE_MODE_DEATH_COUNT_UPDATED="scenario", WORLD_STATE_TIMER_START="scenario", WORLD_STATE_TIMER_STOP="scenario",
    TRACKED_RECIPE_UPDATE="recipes", TRADE_SKILL_LIST_UPDATE="recipes", TRADE_SKILL_DATA_SOURCE_CHANGED="recipes",
    BAG_UPDATE_DELAYED="recipes", GET_ITEM_INFO_RECEIVED="recipes", CURRENCY_DISPLAY_UPDATE="recipes", PLAYERBANKSLOTS_CHANGED="recipes",
    CONTENT_TRACKING_UPDATE="achievements", TRACKED_ACHIEVEMENT_LIST_CHANGED="achievements",
    TRACKED_ACHIEVEMENT_UPDATE="achievements", CRITERIA_UPDATE="achievements", ACHIEVEMENT_EARNED="achievements",
};
-- Keep dirty state for invisible feeds without waking the combat
-- scheduler for every achievement, recipe, currency or bank event.
function sections.isCombatEvent(event)
    local key = eventKeys[event];
    return key == "scenario" or key == "world";
end
local travelEvents = {PLAYER_LOGIN=true, PLAYER_ENTERING_WORLD=true, PLAYER_REGEN_ENABLED=true};
local zoneEvents = {ZONE_CHANGED=true, ZONE_CHANGED_NEW_AREA=true, ZONE_CHANGED_INDOORS=true};
function sections.invalidate(event, payload, ...)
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
        sections.mythicTimerID = nil;
        if sections.mythic and sections.mythic.finished then sections.mythic = nil end
    end
    if event == "CONTENT_TRACKING_UPDATE" and public(payload) and payload ~= nil
        and Enum and Enum.ContentTrackingType and payload ~= Enum.ContentTrackingType.Achievement then return false end
    local key = eventKeys[event];
    if key then sections.dirty[key] = true; return true end
    if zoneEvents[event] then
        sections.dirty.world, sections.dirty.scenario = true, true;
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
        sections.worldTimer = C_Timer.NewTimer(30, function()
            sections.worldTimer = nil;
            sections.timerDirty = true;
            module.queueTrackerSectionsUpdate();
        end);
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
    scheduleWorldRefresh(timed);
    return entries and {key=cached.key, title=cached.title, entries=entries} or cached;
end

-- Reuse the prior list and unchanged public records. Only invalidated data
-- sources are queried, and normal countdown ticks never rebuild quest data.
function sections.isCombatContent(key)
    return key == "scenario" or key == "world";
end

function sections.collect(combatOnly)
    local listKey = combatOnly and "combatModels" or "models";
    for _, definition in ipairs(definitions) do
        local key = definition.key;
        if not combatOnly or sections.isCombatContent(key) then
            local cached = sections.cache[key];
            local dirty = sections.dirty[key] or not cached;
            local updated;
            if key == "world" and sections.timerDirty then
                sections.timerDirty = nil;
                if not dirty then
                    updated = refreshWorldTimers(cached);
                    dirty = not updated;
                end
            end
            if dirty then
                sections.dirty[key] = nil;
                local success, entries, ok, detail, timed = pcall(definition.read);
                if success and ok then
                    -- Only the shared instance feed supplies a dynamic header.
                    -- World quests use the third return for their ID set.
                    local title = key == "scenario" and str(detail) or definition.title;
                    updated = {key=key, title=title, entries=entries};
                    if key == "world" then
                        if not module.sameTrackerModel(sections.worldIDs, detail) then sections.worldIDs = detail or {} end
                        scheduleWorldRefresh(timed);
                    end
                else
                    updated = {key=key, title=cached and cached.title or definition.title, entries=cached and cached.entries or {}, stale=true};
                    if key == "world" then scheduleWorldRefresh(false) end
                end
            end
            if updated and not module.sameTrackerModel(cached, updated) then
                sections.cache[key] = updated;
                sections.models = nil;
                if sections.isCombatContent(key) then sections.combatModels = nil; end
            end
        end
    end
    if not sections[listKey] then
        local result = {};
        for _, definition in ipairs(definitions) do
            local cached = sections.cache[definition.key];
            if cached and (not combatOnly or sections.isCombatContent(definition.key))
                and (#cached.entries > 0 or cached.stale) then result[#result+1] = cached end
        end
        sections[listKey] = result;
    end
    return sections[listKey];
end

module.registerTrackerSectionEvents(eventKeys);
