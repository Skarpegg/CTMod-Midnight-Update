------------------------------------------------
-- CT_Library_TrackerProfiles.lua
-- Option-driven preset setup; existing custom layouts need no setup.
-- No tracker frame, hooks into the Core options, or idle ticker.
------------------------------------------------
local types = Enum and Enum.EditModeLayoutType;
if not CT_Library or not types or types.Preset == nil or types.Account == nil or types.Character == nil
    or not C_EditMode or type(C_EditMode.GetLayouts) ~= "function" or type(C_EditMode.SetActiveLayout) ~= "function"
    or not C_QuestLog or type(C_QuestLog.GetNumQuestLogEntries) ~= "function"
    or type(C_QuestLog.GetInfo) ~= "function" or type(C_QuestLog.GetQuestObjectives) ~= "function" then return end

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

-- Store only stable layout identities, not list positions, character names
-- or any layout data. A separate per-character saved variable is loaded
-- by CT_Library even when the tracker is disabled.
local function same(a, b)
    return a and b and a.name == b.name and a.kind == b.kind and a.style == b.style;
end

local function normal(id)
    return type(id) == "table" and (id.kind == types.Preset or id.kind == types.Account or id.kind == types.Character);
end

local function custom(id)
    return type(id) == "table" and type(id.name) == "string" and (id.kind == types.Account or id.kind == types.Character);
end

local function trackerName(id)
    return custom(id) and (id.name:lower() == "ct_mod" or id.name:lower():match("^ct_mod %d+$"));
end

local function state()
    if type(CT_LibraryTrackerProfiles) == "table" then return CT_LibraryTrackerProfiles end
end

-- Read identity metadata only. The API's saved layouts normally exclude
-- presets while its active index includes them. Validate the native
-- manager's merged list if the preset service is unavailable.
-- During an accepted copy, the native manager's merged cache may lag
-- behind GetLayouts until OnLayoutAdded. Keep only the verified preset
-- prefix for that transaction, then release it after activation.
local pendingPresets;
local function layouts()
    return CT_Tracker.getTrackerEditModeLayouts(pendingPresets);
end

local function find(data, target)
    if not normal(target) or type(target.name) ~= "string" then return end
    local found, compatible, ambiguous;
    for i, id in ipairs(data.entries) do
        if same(id, target) then
            if found then return end
            found = i;
        elseif id.name == target.name and id.kind == target.kind and (id.style == nil or target.style == nil) then
            if compatible then ambiguous = true end
            compatible = i;
        end
    end
    return found or (not ambiguous and compatible or nil);
end

-- Keep an existing remembered layout. Otherwise prefer CT_Mod itself,
-- then a unique older numbered copy. Never overwrite or arbitrarily pick
-- between duplicate names.
local function chooseTracker(data, remembered)
    local index = custom(remembered) and find(data, remembered);
    if index then return index end
    if trackerName(data.current) then return data.index end
    local exact, legacy = {}, {};
    for i, id in ipairs(data.entries) do
        if trackerName(id) then
            local candidates = id.name:lower() == "ct_mod" and exact or legacy;
            candidates[#candidates+1] = i;
        end
    end
    local candidates = #exact > 0 and exact or legacy;
    if #candidates == 1 then return candidates[1] end
    if #candidates > 1 then return nil, true end
end

local function safeToSwitch()
    local mgr = EditModeManagerFrame;
    if not mgr then return false end
    local locked, readableLocked = api(InCombatLockdown);
    if not readableLocked or locked then return false end
    local active, readableActive = api(mgr.IsEditModeActive, mgr);
    if not readableActive or active then return false end
    if type(mgr.IsInitialized) == "function" and api(mgr.IsInitialized, mgr) ~= true then return false end
    if type(mgr.HasActiveChanges) == "function" then
        local changes, ok = api(mgr.HasActiveChanges, mgr);
        if not ok or changes then return false end
    end
    return true;
end

-- Only a loaded, supported CT_Tracker can start an option-driven check.
-- A disabled module has no such requests and does not inspect layouts.
local function running()
    local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded;
    if type(isLoaded) ~= "function" then return false end
    local ok, loaded, finished = pcall(isLoaded, "CT_Tracker");
    return ok and public(loaded) and public(finished)
        and (loaded == true or loaded == 1) and finished ~= false and finished ~= 0
        and CT_Tracker and type(CT_Tracker.trackerInit) == "function"
        and type(CT_Tracker.getTrackerEditModeLayouts) == "function"
        and type(CT_Tracker.copyTrackerEditModePayload) == "function"
        and type(CT_Tracker.copyTrackerLayoutValue) == "function";
end

local bridge = {};
CT_Library.TrackerProfiles = bridge;
local settled, attempted, worldReady, popupShown, copyApproved, copyAttempted;
local requested, verified, readyCallback, manual, chosenTarget;
local activeCustom, inspectPrompt;
local promptEntries, promptSource, promptTarget, chooser, chooserData;
local pendingActivation, pendingCopy;
local notices = {};
local frame = CreateFrame("Frame");
frame:Hide();

function bridge.Request()
    if worldReady and requested and not settled then frame:Show() end
end

local function message(text)
    if notices[text] then return end
    notices[text] = true;
    if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
        DEFAULT_CHAT_FRAME:AddMessage("|cffffd200CT_Tracker:|r " .. text);
    elseif print then print("CT_Tracker: " .. text) end
end

-- Saved flags from old versions are informational only. The layouts read
-- on an option request decide whether setup is complete.
local function remember(s)
    s.wasEnabled, s.setupComplete, s.setupDismissed = true, true, nil;
    CT_LibraryTrackerProfiles = s;
    CT_TrackerEditModeSetup = true;
end

-- Use the same dialog template, parent and fonts as CT_Library's
-- Import/Export window. No global game popup is needed.
local function trackerControlPanel()
    local panel = _G.CTCONTROLPANEL;
    if not panel or not panel:IsVisible() or panel.isMinimized
        or (CT_Library.getControlPanelSelectedModule and CT_Library:getControlPanelSelectedModule() ~= CT_Tracker) then
        api(CT_Tracker and CT_Tracker.showModuleOptions, CT_Tracker);
        panel = _G.CTCONTROLPANEL;
    end
    if panel and panel:IsVisible() and not panel.isMinimized then return panel end
end

local function createProfileDialog(panel, name, height)
    local f = CreateFrame("Frame", name, panel, "UIPanelDialogTemplate");
    f:Hide();
    f:SetSize(420, height);
    f:SetPoint("CENTER", panel, "CENTER");
    f:SetFrameStrata("DIALOG");
    f:SetFrameLevel(panel:GetFrameLevel() + 10);
    f:SetClampedToScreen(true);
    f:EnableMouse(true);
    local title = f:CreateFontString(nil, "ARTWORK", "GameFontNormal");
    title:SetPoint("TOP", 0, -15);
    title:SetText("CT_Mod - Edit Mode Profile");
    if f.CloseButton then f.CloseButton:SetScript("OnClick", function() f:Hide(); end); end
    panel:HookScript("OnSizeChanged", function(self)
        if self.isMinimized and f:IsShown() then f:Hide(); end
    end);
    if type(UISpecialFrames) == "table" then
        UISpecialFrames[#UISpecialFrames+1] = name;
    end
    return f;
end

-- Ask for confirmation and show the completion notice in the same
-- lazily-created CT dialog. The active request owns its callbacks only
-- until a button is pressed, the panel closes, or the user presses Escape.
local profileDialog, profileDialogData;
local function showProfileDialog(text, actions, onCancel)
    local panel = trackerControlPanel();
    if not panel then return false end
    if not profileDialog then
        local f = createProfileDialog(panel, "CT_TrackerProfilePrompt", 200);
        local label = f:CreateFontString(nil, "ARTWORK", "ChatFontNormal");
        label:SetPoint("TOP", 0, -40);
        label:SetWidth(372);
        label:SetJustifyH("CENTER");
        label:SetWordWrap(true);
        f.label = label;
        f.buttons = {};
        for i = 1, 3 do
            local index = i;
            local button = CreateFrame("Button", nil, f, "UIPanelButtonTemplate");
            button:SetSize(120, 30);
            button:SetScript("OnClick", function()
                local action = profileDialogData and profileDialogData.actions[index];
                if not action then return end
                profileDialogData = nil;
                f:Hide();
                if action.callback then action.callback() end
            end);
            f.buttons[i] = button;
        end
        f:SetScript("OnHide", function()
            if f:IsShown() then f:Hide(); end
            local cancel = profileDialogData and profileDialogData.onCancel;
            profileDialogData = nil;
            label:SetText("");
            if cancel then cancel() end
        end);
        profileDialog = f;
    end
    profileDialogData = {actions=actions, onCancel=onCancel};
    profileDialog.label:SetText(text);
    profileDialog:SetHeight(math.max(200, math.ceil(profileDialog.label:GetStringHeight()) + 105));
    for i, button in ipairs(profileDialog.buttons) do
        local action = actions[i];
        if action then
            button:SetText(action.label);
            button:ClearAllPoints();
            button:SetPoint("BOTTOM", profileDialog, "BOTTOM", (i - (#actions + 1)/2) * 130, 20);
            button:Show();
        else
            button:Hide();
        end
    end
    profileDialog:Show();
    return true;
end

local function notifyCreated()
    local text = "In order to save changes to tracker from using tracker options a custom profile has been created. Use edit mode to change back to your original profile.";
    showProfileDialog(text, {{label=OKAY or "OK"}});
end

local function clearPrompt()
    promptEntries, promptSource, promptTarget = nil, nil, nil;
end

local function cancelSetup()
    local s = state() or {};
    -- Dismiss only this request. A later deliberate edit may try again;
    -- setup is complete only after a layout is confirmed.
    s.setupDismissed = nil;
    CT_LibraryTrackerProfiles = s;
    copyApproved, requested, readyCallback, chosenTarget, manual = nil, nil, nil, nil, nil;
    settled = true;
    clearPrompt();
    if chooserData then
        chooserData = nil;
        chooser:Hide();
    end
end

-- Match CT_Library's Import/Export clipboard dialog: the selector is
-- owned by CTCONTROLPANEL, not UIParent. Open the Tracker panel if a
-- profile request was initiated outside the control panel (e.g. a drag).
-- Keep the dialog lazy and its controls independent of dropdown bounds.
local function showChooser(entries, source)
    if not (UIDropDownMenu_Initialize and UIDropDownMenu_AddButton
        and UIDropDownMenu_SetText and UIDropDownMenu_SetWidth) then
        message("The layout chooser is not available. Use Edit Mode to create a CT_Mod layout, then /cttrack profile.");
        cancelSetup();
        return;
    end
    local panel = trackerControlPanel();
    if not panel then
        cancelSetup();
        return;
    end
    if not chooser then
        local f = createProfileDialog(panel, "CT_TrackerProfileChooser", 270);
        local existing = f:CreateFontString(nil, "ARTWORK", "ChatFontNormal");
        existing:SetPoint("TOPLEFT", 24, -43);
        existing:SetText("Select an existing custom layout");

        local dropdown = CreateFrame("Frame", "CT_TrackerProfileLayoutDropdown", f, "UIDropDownMenuTemplate");
        dropdown:SetPoint("TOPLEFT", f, "TOPLEFT", 8, -62);
        UIDropDownMenu_SetWidth(dropdown, 224);
        if UIDropDownMenu_JustifyText then UIDropDownMenu_JustifyText(dropdown, "LEFT"); end
        f.dropdown = dropdown;

        local use = CreateFrame("Button", nil, f, "UIPanelButtonTemplate");
        use:SetSize(120, 30);
        use:SetPoint("TOPRIGHT", f, "TOPRIGHT", -20, -63);
        use:SetText("Use Layout");
        f.use = use;

        local label = f:CreateFontString(nil, "ARTWORK", "ChatFontNormal");
        label:SetPoint("TOPLEFT", 24, -113);
        label:SetText("Or create a copy of your current layout");
        local input = CreateFrame("EditBox", nil, f, "InputBoxTemplate");
        input:SetSize(236, 30);
        input:SetPoint("TOPLEFT", f, "TOPLEFT", 24, -137);
        input:SetAutoFocus(false);
        f.input = input;

        local create = CreateFrame("Button", nil, f, "UIPanelButtonTemplate");
        create:SetSize(120, 30);
        create:SetPoint("TOPRIGHT", f, "TOPRIGHT", -20, -137);
        create:SetText("Create Copy");

        local hint = f:CreateFontString(nil, "ARTWORK", "ChatFontNormal");
        hint:SetPoint("TOP", 0, -184);
        hint:SetWidth(372);
        hint:SetJustifyH("CENTER");
        hint:SetWordWrap(true);
        local description = "A new copy preserves your original layout.";
        local function showHint(text)
            hint:SetTextColor(1, text and 0.82 or 1, text and 0.2 or 1);
            hint:SetText(text or description);
        end
        showHint();

        local cancel = CreateFrame("Button", nil, f, "UIPanelButtonTemplate");
        cancel:SetSize(120, 30);
        cancel:SetPoint("BOTTOM", f, "BOTTOM", 0, 20);
        cancel:SetText(CANCEL or "Cancel");
        cancel:SetScript("OnClick", function() f:Hide(); end);

        local function selectLayout(_, id, text)
            if not chooserData or not custom(id) then return end
            chooserData.selected = id;
            UIDropDownMenu_SetText(dropdown, text);
            use:Enable();
            showHint();
        end
        f.initializeDropdown = function(_, level)
            if not chooserData or (level and level ~= 1) then return end
            for _, id in ipairs(chooserData.entries) do
                if custom(id) then
                    local text = id.name .. (id.kind == types.Account and " (Account)" or " (Character)");
                    UIDropDownMenu_AddButton({
                        text=text, checked=not not same(id, chooserData.selected),
                        func=selectLayout, arg1=id, arg2=text,
                    }, level or 1);
                end
            end
        end;
        use:SetScript("OnClick", function()
            if not chooserData or not chooserData.selected then return end
            chosenTarget = chooserData.selected;
            chooserData = nil;
            f:Hide();
            bridge.Request();
        end);

        local function newName()
            return input:GetText():match("^%s*(.-)%s*$");
        end
        local function createCopy()
            if not chooserData then return end
            local name = newName();
            if name == "" then showHint("Enter a name for the new layout."); return end
            for _, id in ipairs(chooserData.entries) do
                if id.name:lower() == name:lower() then
                    showHint("That name already exists. Select it above or enter another name.");
                    return;
                end
            end
            if type(C_EditMode.IsValidLayoutName) == "function" and api(C_EditMode.IsValidLayoutName, name) ~= true then
                showHint("WoW rejected the layout name. Enter a different name.");
                return;
            end
            copyApproved = {name=name, source=chooserData.source};
            chooserData = nil;
            f:Hide();
            bridge.Request();
        end
        create:SetScript("OnClick", createCopy);
        input:SetScript("OnTextChanged", function()
            if newName() == "" then create:Disable(); else create:Enable(); end
            showHint();
        end);
        input:SetScript("OnEnterPressed", createCopy);
        input:SetScript("OnEscapePressed", function() f:Hide(); end);
        create:Disable();

        f:SetScript("OnHide", function()
            -- Hiding the parent also fires OnHide without changing the
            -- child's shown flag. Explicitly close it so reopening the
            -- panel cannot reveal a stale profile request.
            if f:IsShown() then f:Hide(); end
            if UIDROPDOWNMENU_OPEN_MENU == dropdown and CloseDropDownMenus then CloseDropDownMenus(); end
            input:ClearFocus();
            input:SetText("");
            use:Disable();
            create:Disable();
            UIDropDownMenu_SetText(dropdown, "Select layout");
            showHint();
            if chooserData then chooserData = nil; cancelSetup(); end
        end);
        chooser = f;
    end
    chooserData = {entries=entries, source=source};
    chooser.input:SetText("");
    chooser.use:Disable();
    -- Initialize after supplying the entries; the first dropdown open
    -- must not inherit an empty list from its initial construction.
    UIDropDownMenu_Initialize(chooser.dropdown, chooser.initializeDropdown);
    UIDropDownMenu_SetText(chooser.dropdown, "Select layout");
    chooser:Show();
end

local function promptCopy(data, target, ambiguous, reason)
    if popupShown then return end
    popupShown = true;
    promptEntries, promptSource, promptTarget = data.entries, data.current, target;
    local text;
    if data.current.kind == types.Preset then
        text = "You are using the " .. data.current.name .. " Edit Mode preset. To save tracker layout changes, copy your current layout to a new editable profile. Your preset will remain unchanged.";
        if target then text = text .. " You can also use the existing " .. target.name .. " layout."; end
    else
        text = target and "Choose the Edit Mode layout to use for tracker changes."
            or "CT_Mod has no confirmed Edit Mode layout. Copy your current layout to CT_Mod, or select or create a custom layout to save tracker changes.";
    end
    if reason then text = reason .. "|n|n" .. text end
    local function customLayout()
        if not requested or not promptEntries then return end
        local entries, source = promptEntries, promptSource;
        clearPrompt();
        showChooser(entries, source);
    end
    local function accept()
        if not requested or not promptEntries then return end
        if ambiguous then customLayout(); return end
        if promptTarget then chosenTarget = promptTarget;
        else copyApproved = {name="CT_Mod", source=promptSource}; end
        clearPrompt();
        bridge.Request();
    end
    local actions = {
        {label=target and ("Use " .. target.name) or (ambiguous and "Choose Layout" or "Create CT_Mod"), callback=accept},
        {label="Custom Layout", callback=customLayout},
        {label=CANCEL or "Cancel", callback=cancelSetup},
    };
    if not showProfileDialog(text, actions, cancelSetup) then
        -- The panel could not be opened. Keep setup incomplete so the
        -- next deliberate change can offer it again.
        cancelSetup();
    end
end

-- The native SaveLayouts API takes the merged preset + custom list.
-- Copy only on explicit confirmation; leave every existing layout intact.
local function createCopy(data, s)
    if copyAttempted or pendingCopy then return end
    local approval = copyApproved;
    if not approval or not normal(data.current) then return end
    if not same(data.current, approval.source) then
        copyApproved, popupShown = nil, nil;
        promptCopy(data, nil, nil, "The active Edit Mode layout changed. Choose the layout again.");
        return;
    end
    local name = approval.name;
    local count = 0;
    for _, id in ipairs(data.entries) do
        if id.kind == types.Character then count = count+1 end
        if id.name:lower() == name:lower() then
            copyApproved, popupShown = nil, nil;
            promptCopy(data, nil, true, "That layout name already exists. Select the existing layout or choose another name.");
            return;
        end
    end
    local limit = Constants and Constants.EditModeConsts and Constants.EditModeConsts.EditModeMaxLayoutsPerType;
    if type(limit) ~= "number" or limit <= 0 then limit = 5 end
    if count >= limit then
        copyAttempted = true;
        message("No free character-specific Edit Mode slots. Free a slot and use /cttrack profile.");
        return;
    end
    if type(C_EditMode.IsValidLayoutName) == "function" and api(C_EditMode.IsValidLayoutName, name) ~= true then
        copyAttempted = true;
        message("WoW rejected the layout name. Use /cttrack profile to choose a different name.");
        return;
    end
    local payload = api(function()
        local detached = CT_Tracker.copyTrackerEditModePayload(data);
        local source = detached.layouts[data.index];
        if type(source.systems) ~= "table" then return end
        local objective = Enum.EditModeSystem and Enum.EditModeSystem.ObjectiveTracker;
        if objective == nil then return end
        local found;
        for _, system in ipairs(source.systems) do
            if system.system == objective then
                if found or type(system.anchorInfo) ~= "table" or type(system.settings) ~= "table" then return end
                found = true;
            end
        end
        if not found then return end
        local clone = CT_Tracker.copyTrackerLayoutValue(source, 0);
        clone.layoutName, clone.layoutType, clone.layoutIndex = name, types.Character, nil;
        detached.layouts[#detached.layouts+1] = clone;
        return detached;
    end);
    if not payload then
        copyAttempted = true;
        message("The current layout could not be copied safely. Create a layout using the Edit Mode layout menu.");
        return;
    end
    copyAttempted, copyApproved = true, nil;
    s.original = data.current;
    s.pending = true;
    CT_LibraryTrackerProfiles = s;
    local result, ok = api(C_EditMode.SaveLayouts, payload);
    if not ok or result == false then
        s.pending = nil;
        message("WoW refused to copy the current layout. Use /cttrack profile to retry or create the layout in Edit Mode.");
        return;
    end
    pendingCopy = {target={name=name, kind=types.Character, style=data.current.style}};
    pendingPresets = {};
    for _, entry in ipairs(payload.layouts) do
        if entry.layoutType ~= types.Preset then break end
        pendingPresets[#pendingPresets+1] = entry;
    end
    -- A synchronous save may have fired its event before returning.
    bridge.Request();
end

local function finish(s, data, useActive)
    if useActive then
        -- The player's editable layout is already selected. Authorize it
        -- for this session without replacing a previously approved CT_Mod
        -- profile, switching layouts, copying, or creating saved flags.
        activeCustom = data.current;
        if promptEntries and profileDialog then
            profileDialogData = nil;
            profileDialog:Hide();
        end
        if chooserData then
            chooserData = nil;
            chooser:Hide();
        end
        copyApproved, copyAttempted = nil, nil;
        -- Respect a custom layout selected while a preset copy or
        -- activation was pending. Never force the earlier destination.
        if pendingCopy then s.pending = nil end
        pendingCopy, pendingPresets = nil, nil;
    else
        activeCustom = nil;
        s.tracker, s.pending = data.current, nil;
        remember(s);
    end
    pendingActivation, requested, manual, chosenTarget = nil, nil, nil, nil;
    inspectPrompt = nil;
    clearPrompt();
    settled, verified = true, true;
    local afterReady = readyCallback;
    readyCallback = nil;
    if pendingCopy then
        pendingCopy, pendingPresets = nil, nil;
        notifyCreated();
    end
    if afterReady then afterReady() end
end

local function switchTo(data, index, s)
    -- A remembered profile is only a suggestion. Activation requires
    -- an explicit selection or creation accepted in the current dialog.
    if not chosenTarget and not pendingCopy then return end
    local target = data.entries[index];
    if data.index == index then finish(s, data); return end
    if pendingActivation and same(pendingActivation, target) then return end
    if attempted then return end
    attempted, pendingActivation = true, target;
    local result, ok = api(C_EditMode.SetActiveLayout, index);
    local updated = layouts();
    if updated and same(updated.current, target) then
        finish(s, updated);
    elseif not ok or result == false then
        message("WoW could not activate the selected layout. Select '" .. target.name .. "' in Edit Mode.");
    else
        -- The native EDIT_MODE_LAYOUTS_UPDATED event confirms async
        -- application. Do not repeatedly attempt a restricted API.
        message("WoW has not confirmed the layout switch. If needed, select '" .. target.name .. "' in Edit Mode.");
    end
end

-- Only write an editable, verified active layout. Preserve the previous
-- explicitly approved profile for later preset setup or manual selection.
function bridge.CanSave(layout)
    local s = state();
    local id = CT_Tracker and CT_Tracker.getTrackerLayoutIdentity and CT_Tracker.getTrackerLayoutIdentity(layout);
    return not requested and custom(id) and (same(id, activeCustom) or (s ~= nil and same(id, s.tracker)));
end

local function reconcile()
    frame:Hide();
    if not requested or settled then return end
    local dialogOpen = chooserData or promptEntries;
    if dialogOpen and not inspectPrompt then return end
    if not safeToSwitch() or not running() then return end
    local data = layouts();
    if not data or not normal(data.current) then return end
    inspectPrompt = nil;
    local s = state() or {};
    -- Blizzard identifies Modern/Classic by layout type, not by their
    -- localized names. Any account/character layout is already editable.
    -- Only an explicit profile command or an approved native transaction
    -- may continue the setup flow while a custom layout is active.
    if not manual and custom(data.current) then
        local approved = pendingCopy and pendingCopy.target or chosenTarget;
        if not approved or find(data, approved) ~= data.index then
            finish(s, data, true);
            return;
        end
    end
    if dialogOpen then return end
    local index, ambiguous;
    if pendingCopy then
        index = find(data, pendingCopy.target);
        if not index then
            message("Waiting for WoW to confirm the new layout. Use /cttrack profile if it does not appear.");
            return;
        end
    elseif chosenTarget then
        index = find(data, chosenTarget);
        if not index then
            chosenTarget, popupShown = nil, nil;
            promptCopy(data, nil, nil, "The selected layout is unavailable. Choose another layout.");
            return;
        end
    elseif copyApproved then
        createCopy(data, s);
        return;
    elseif copyAttempted then
        return;
    else
        -- Only presets reach this path during an option change. Never
        -- activate a saved profile automatically, even if setup was
        -- previously completed. The existing profile is a dialog choice.
        index, ambiguous = chooseTracker(data, s.tracker);
        promptCopy(data, index and data.entries[index], ambiguous);
        return;
    end

    local target = data.entries[index];
    local original = find(data, s.original);
    if original and same(data.entries[original], target) then original = nil; s.original = nil end
    if not same(data.current, target) and not same(data.current, s.tracker) then
        if not original or s.wasEnabled == false or manual then
            s.original = data.current;
        end
    end
    CT_LibraryTrackerProfiles = s;
    if pendingCopy then
        -- Notify the native manager of the new saved slot once, without
        -- requesting a second activation. Never notify for an old layout.
        if not pendingCopy.notified then
            pendingCopy.notified = true;
            api(C_EditMode.OnLayoutAdded, index, false, false);
        end
    end
    switchTo(data, index, s);
end

-- Check once after login or a native layout change, on the next actual
-- tracker option edit. No layout reads at idle/login. Further edits use
-- the verified layout until the game reports an Edit Mode change.
function bridge.OptionChanged(afterReady)
    local s = state();
    if verified and not manual then
        if afterReady then afterReady() end
        return;
    end
    if not requested and not manual then
        -- Saved setup flags cannot describe the currently active layout.
        -- Also clear a persisted dismissal from the older build.
        if s then s.setupDismissed = nil end
    end
    if afterReady then readyCallback = afterReady end
    if not requested then
        requested = true;
        settled, attempted, popupShown, copyApproved, copyAttempted, chosenTarget = nil, nil, nil, nil, nil, nil;
        pendingActivation, inspectPrompt = nil, nil;
        notices = {};
    end
    bridge.Request();
end

-- An explicit attempt to move the tracker can reveal a missing or
-- inactive profile even when no options panel is open. Do not replace a
-- queued height callback with a no-op or start polling the native editor.
function bridge.EnsureLayout()
    verified = nil;
    bridge.OptionChanged();
end

function bridge.Retry()
    -- Explicit recovery may also change a previously chosen profile.
    if promptEntries or chooserData then return end
    if pendingCopy then
        attempted, pendingActivation = nil, nil;
        bridge.Request();
        return;
    end
    clearPrompt();
    local s = state();
    if s then s.setupDismissed = nil end
    verified, requested, pendingCopy = nil, nil, nil;
    manual = true;
    bridge.OptionChanged();
end

frame:SetScript("OnUpdate", reconcile);
frame:SetScript("OnEvent", function(_, event, addonName)
    if event == "PLAYER_ENTERING_WORLD" or event == "EDIT_MODE_LAYOUTS_UPDATED" then
        if event == "PLAYER_ENTERING_WORLD" then worldReady = true end
        verified = nil;
        -- If the user selected a custom layout while a preset dialog was
        -- open, dismiss the now-unnecessary dialog on the next safe pass.
        if not manual and (promptEntries or chooserData) then inspectPrompt = true end
    elseif event == "ADDON_LOADED" and addonName ~= "CT_Tracker" and addonName ~= "Blizzard_EditMode" then return end
    -- Continue only an option-triggered request waiting for the editor,
    -- a layout confirmation, or combat to finish.
    bridge.Request();
end);
for _, event in ipairs({"PLAYER_ENTERING_WORLD", "EDIT_MODE_LAYOUTS_UPDATED", "PLAYER_REGEN_ENABLED", "ADDON_LOADED"}) do
    pcall(frame.RegisterEvent, frame, event);
end
if EventRegistry and EventRegistry.RegisterCallback then
    EventRegistry:RegisterCallback("EditMode.Exit", function()
        verified = nil;
        if not manual and (promptEntries or chooserData) then inspectPrompt = true end
        bridge.Request();
    end, bridge);
end
if api(IsLoggedIn) == true then worldReady = true end
