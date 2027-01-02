------------------------------------------------
--              CT_Library_Modern             --
--  CTMod 12.3.0 extensions and corrections.  --
--  Loaded before CT_Library.lua. Installers  --
--  are private to this addon's namespace.    --
--  Original credits/license: CT_Library.lua  --
------------------------------------------------
local _, namespace = ...;
local modern = {};
namespace._ctLibraryModern = modern;

-- Match the original library's cached API references.
local floor, ipairs, math, min = floor, ipairs, math, min;
local pairs, print, select, sort = pairs, print, select, sort;
local strupper, tinsert, tonumber, tostring = strupper, tinsert, tonumber, tostring;
local type, unpack = type, unpack;

-- Default options frame builder.
function modern.installDefaultFrame(lib)
	function lib.frame()
		-- constructs them module's panel; defaults to an empty window
		-- once called, replaced with a reference to the actual frame itself
		local optionsFrameList = lib:framesInit()
		return "frame#all", lib:framesGetData(optionsFrameList)
	end
end

-- Shared loaded-module check for optional Tracker.
function modern.installTrackerLookup(lib, modules)
	-- A disabled addon is not a registered, loaded module. Use the same test
	-- for Core's original options, Help, and legacy profile migration.
	function lib:getLoadedTracker()
		local tracker = modules.CT_Tracker;
		if not tracker then return end;
		local isLoaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded;
		if type(isLoaded) == "function" then
			local ok, loaded = pcall(isLoaded, "CT_Tracker");
			if ok and loaded ~= true and loaded ~= 1 then return end;
		end
		return tracker;
	end
end

-- Shared tooltip parser and cleanup.
function modern.installTooltip(lib)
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
	
		-- All owners use the same cleanup; do not allocate a closure per control.
		local function hideTooltip()
			tooltip:Hide();
			for i in pairs(lineHeight) do
				left[i]:SetScale(1);
				if right[i] then right[i]:SetScale(1); end
			end
			wipe(lineHeight);
		end

		function lib:displayTooltip(obj, text, anchor, offx, offy, owner)
			if not obj or not tooltip then return; end

			if not obj.ct_displayTooltip_Hooked then
				obj:HookScript("OnLeave", hideTooltip);
				obj.ct_displayTooltip_Hooked = true;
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
					-- Plain descriptions need neither delimiter split nor temporary tables.
					if type(row) == "string" and row ~= "" and row ~= "w" and not row:find("#", 1, true) and not row:find(":", 1, true) then
						GameTooltip:AddLine(row, 0.9, 0.9, 0.9, nil, nil);
					else
						local splitrow = {strsplit("#", row)}
						local leftR,leftG,leftB,rightR,rightG,rightB
						local alpha,wrap,leftText,rightText
						for j=1, #splitrow do
							local pieces = {strsplit(":", splitrow[j])}
							local isAllNums = true
							for k, piece in ipairs(pieces) do
								local value = tonumber(piece);
								if not value or value < 0 or value > 1 then
									isAllNums = false;
									break;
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
							elseif (#pieces == 2 and pieces[1] == "s") then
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
end

-- Slash command registration and alias replacement.
function modern.installSlashCommands(lib)
	local numSlashCmds = 0;
	while _G["SLASH_CT_SLASHCMD" .. (numSlashCmds + 1) .. "1"] do
		numSlashCmds = numSlashCmds + 1;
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
end

-- Native and internal event dispatch with copy-on-mutation.
function modern.installEvents(lib)
	local frame, eventTable = CreateFrame("Frame"), {};

	function lib:regEvent(event, func)
		event = strupper(event);
		if (type(func) ~= "function") then return; end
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
		event = strupper(event);
		local eventFuncs = eventTable[event];
		if (not eventFuncs) then return; end

		if (type(eventFuncs) == "table") then
			-- A missing callback cannot identify which shared listener to remove.
			if (not func) then return; end
			local removed;
			for i, callback in ipairs(eventFuncs) do
				if callback == func then removed = i; break; end
			end
			if not removed then return; end
			local count = #eventFuncs;
			if count == 2 then
				eventTable[event] = eventFuncs[3 - removed];
			else
				local updated = {};
				for i = 1, removed - 1 do updated[i] = eventFuncs[i]; end
				for i = removed + 1, count do updated[i - 1] = eventFuncs[i]; end
				eventTable[event] = updated;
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
		local eventFuncs = eventTable[event];
		if (type(eventFuncs) == "table") then
			-- Copy-on-mutation keeps this ordered snapshot stable. Registration
			-- changes take effect on the next dispatch (including nested events),
			-- not the one already in progress.
			for _, callback in ipairs(eventFuncs) do
				callback(event, ...);
			end
		elseif (eventFuncs) then
			eventFuncs(event, ...);
		end
	end

	frame:SetScript("OnEvent", eventHandler);

	return eventHandler;
end

-- Scheduled and repeating callbacks.
function modern.installTimers(lib)
	local timerRepeatingFuncs, timerFuncs = {}, {};
	function lib:schedule(time, func, repeatFunc)
		if ( not time or not func or ( type(func) ~= "function" and not repeatFunc ) ) then
			return;
		end

		if ( repeatFunc ) then
			local previous = timerRepeatingFuncs[repeatFunc];
			if previous then previous:Cancel(); end
			timerRepeatingFuncs[repeatFunc] = C_Timer.NewTicker(time, repeatFunc);
		else
			local previous = timerFuncs[func];
			if previous then previous:Cancel(); end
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
		if not func then return; end
		local timers = isRepeat and timerRepeatingFuncs or timerFuncs;
		local timer = timers[func];
		if timer then
			timer:Cancel();
			timers[func] = nil;
		end
	end
end

-- One-shot post-combat actions with nil argument preservation.
function modern.installCombatQueue(lib)
	local queueDuringCombat;
	local errorFreeAfterCombat = true

	function lib:afterCombat(func, ...)
		if InCombatLockdown() then
			local entry = {func, ...};
			entry.n = 1 + select("#", ...);
			queueDuringCombat = queueDuringCombat or {};
			tinsert(queueDuringCombat, entry)
		else
			func(...)
		end
	end

	lib:regEvent("PLAYER_REGEN_ENABLED", function()
		local pending = queueDuringCombat;
		if not pending then return; end
		queueDuringCombat = nil;
		for __, funcAndArgs in ipairs(pending) do
			local retOK, msg = pcall(unpack(funcAndArgs, 1, funcAndArgs.n))
			if not retOK and msg and errorFreeAfterCombat then
				print("CTMod caught an error when combat ended.")
				print(msg)
				errorFreeAfterCombat = false
			end
		end
	end)
end

-- Propagate interactive option changes to module callbacks.
function modern.installSetOption(lib)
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
end

-- One-shot hook for frames created later.
function modern.installFirstLoadHook(lib)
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
end

-- Versioned profile codec and privacy-preserving settings schema.
function modern.installProfileSharing(lib)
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
			-- Both codecs use printable ASCII. Skip four normalization passes
			-- for the usual intact clipboard string.
			if text:find("[^!-~]") then
				text = text:gsub("%s+", ""):gsub("\194\160", ""):gsub("\226\128\139", ""):gsub("^\239\187\191", "");
			end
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

	local function atMostKeys(source, limit)
		local key = next(source);
		for i = 1, limit do
			if key == nil then return true; end
			key = next(source, key);
		end
		return key == nil;
	end

	-- Strict settings-only sharing schema for CTMod 12.3.0.
	-- Export never scans profile/alt lists or copies arbitrary keys or text.
	-- Defer all schema tables until the first sharing operation.
	local getFields, scalar, buffWindows;
	local function initializeSchema()
		local declarations = {
			CT_BarMod = [=[
backdropShow|barColumns|barFaded|barFadedCombat|barFlipHorizontal|barFlipVertical|barHideInCombat|
barHideInOverride|barHideInPetBattle|barHideInVehicle|barHideNotCombat|barMouseover|barNumToShow|
barOpacity|barPaging|barScale|barSpacing|barVisibility|buttonLock|buttonLockKey|clampFrames|
clickDirection|clickIncluded|colorLack|cooldownFontColor|cooldownFontSize|cooldownFontStyleName|
cooldownFontStyleNum|cooldownFontTypeName|cooldownFontTypeNum|defbarHideTooltip|defbarSetUnitAttributes|
defbarShowActionText|defbarShowBindings|defbarShowCooldown|defbarShowRange|defbarShowRecharge|
disableDefaultActionBar|disableDragonflightActionBar|disableIconIntro|displayActionText|displayBindings|
displayCount|displayRangeDot|displayRecharge|dragHideTooltip|dragOnTop|dragTransparent|flyoutDirection|
hideExtraBar3|hideExtraBar4|hideExtraBar5|hideExtraBar6|hideGlow|hideGrid|hideTooltip|
minimumCooldownToBling|newZoneAbilities|onMouseDown|orientation|pageAdvanced|pageAltKey|pageBasic|
pageCtrlKey|pageShiftKey|pullForwardChallengeMode|pullForwardCovenantSanctum|shiftFocus|shiftFocusOffset|
shiftMultiCast|shiftParty|shiftPartyOffset|shiftPet|shiftPetOffset|shiftPossess|shiftShapeshift|
showCTBottomBar|showGroup|skinID|skinMasque|skinNumber|unitAttribute1|unitAttribute2|unitAttribute3|
useNonEmptyNormal|vehicleHideOther|visAdvanced|visBasic|
]=],
			CT_BottomBar = [=[
bagsBarHideBags|bagsBarSpacing|barOpacity|barScale|barSpacing|clampFrames|customStatusBarHideArtifact|
customStatusBarHideAzerite|customStatusBarHideExp|customStatusBarHideHonor|customStatusBarHideReputation|
customStatusBarWidth|disableDefaultActionBar|disableDragonflightActionBar|
disableDragonflightActionBarInVehicle|disableDragonflightActionBarWhileDragonriding|dragHideTooltip|
enable|expBarHideAtMaxLevel|expBarHideBorder|expBarHideDivisions|expBarNumDivisions|expBarShowMaxLevelBar|
expBarWidth|exprepAltBorder|exprepAltDivisions|extraBarScale|extraBarTexture|hideGryphons|
hideMenuAndBagsBackground|hideTexturesBackground|microButtonSpacing|orientation|petBarOpacity|petBarScale|
petBarSpacing|petbattleHideEnabledBars|repBarCoverExpBar|repBarHideBorder|repBarHideDivisions|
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
watchframeAddMinimizeButton|watchframeBackground|watchframeChangeWidth|watchframeClamped|
watchframeEnabled|watchframeLocked|watchframeShowBorder|watchframeShowTooltip|
]=],
			CT_Tracker = [=[
questLevels|watchframeAutoTrackNewestAcceptedQuest|watchframeCollapseResizeMode|watchframeGrowUpward|
watchframeHideInCombat|watchframeModernBackdrop|watchframeModernBackdropColor|
watchframeModernBackdropOpacity|watchframeModernBackground|watchframeModernClamped|watchframeModernHeight|watchframeModernHeightOverride|
watchframeModernHideBorder|watchframeModernLocked|watchframeModernWidth|watchframeObjectiveBulletGradient|
watchframeNativeIconSize|watchframeObjectiveBulletSize|watchframeObjectiveTextSize|watchframePinTrackedQuest|
watchframeProgressBarGradient|watchframeQuestItemSide|watchframeQuestLevelGradient|watchframeDividerGradient|watchframeDividerSize|
watchframeQuestTextPadding|watchframeQuestTitleTextSize|watchframeShowCollapseQuests|
watchframeShowQuestControlTooltip|watchframeShowQuestDisclosure|watchframeShowTrackerToggle|
watchframeSortByZone|watchframeSoundObjectiveChanged|watchframeSoundObjectiveComplete|
watchframeSoundQuestComplete|watchframeSoundQuestStarter|watchframeZoneTextSize|watchframeSubsectionHeaderTextSize|
watchframeZoneTextColor|watchframeSubsectionHeaderTextColor|watchframeQuestTitleTextColor|watchframeObjectiveTextColor|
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
CTRA_ClickCast_Target|CTRA_ClickCast_ToggleMenu|CTRA_ExtendReadyChecks|CTRA_MonitorDurability|
CTRA_ShareDurability|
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
		-- Fixed ranges are expanded only when that module is actually shared.
		-- Never derive valid option names from imported keys or arbitrary patterns.
		local fields = {};
		local function addIndexed(out, prefix, count, suffix)
			for i = 1, count do out[prefix .. i .. (suffix or "")] = true; end
		end
		local function buildFields(addon, out)
			if addon == "CT_BarMod" then
				addIndexed(out, "MOVABLE-", 144);
				addIndexed(out, "MOVABLE-GROUP", 12);
				addIndexed(out, "flyoutDirection", 144);
				for prefix in ([=[
barColumns|barFaded|barFadedCombat|barFlipHorizontal|barFlipVertical|barHideInCombat|barHideInOverride|
barHideInPetBattle|barHideInVehicle|barHideNotCombat|barMouseover|barNumToShow|barOpacity|barPaging|
barScale|barSpacing|barVisibility|orientation|pageAltKey|pageCtrlKey|pageShiftKey|showGroup|
]=]):gmatch("[^|\r\n]+") do addIndexed(out, prefix, 12); end
			elseif addon == "CT_RaidAssist" then
				addIndexed(out, "MOVABLE-CTRAWindow", 8);
				for suffix in ([=[
AuraFilterCombat|AuraFilterNoCombat|BorderThickness|ColorBackground|ColorBackgroundClass|
ColorBackgroundDeadOrGhost|ColorBorder|ColorBorderBeyondRange|ColorBorderClass|ColorReadyCheckNotReady|
ColorReadyCheckWaiting|ColorUnitFullHealthCombat|ColorUnitFullHealthNoCombat|ColorUnitZeroHealthCombat|
ColorUnitZeroHealthNoCombat|EnablePowerBar|EnableTargetFrame|GrowLeft|GrowUpward|HealthBarAsBackground|
HorizontalSpacing|Orientation|PlayerFrameScale|RemovableDebuffColor|ShowBossAuras|ShowDeathKnights|
ShowDemonHunters|ShowDruids|ShowDuplicatesOnceOnly|ShowGroup1|ShowGroup2|ShowGroup3|ShowGroup4|ShowGroup5|
ShowGroup6|ShowGroup7|ShowGroup8|ShowGroupLabels|ShowHeals|ShowHealthText|ShowHunters|ShowIncomingHeals|
ShowMages|ShowMelee|ShowMonks|ShowMyself|ShowPaladins|ShowPets|ShowPriests|ShowRange|ShowReverseCooldown|
ShowRogues|ShowShamans|ShowTanks|ShowTotalAbsorbs|ShowWarlocks|ShowWarriors|TargetHealth|TargetPower|
VerticalSpacing|WrapAfter|
]=]):gmatch("[^|\r\n]+") do addIndexed(out, "CTRAWindow", 8, "_" .. suffix); end
			elseif addon == "CT_BottomBar" then
				for name in ([=[
Action Bar Arrows|Bags Bar|Class Bar|Classic Key Ring Button|Classic Performance Bar|Experience Bar|
Extra Bar|Flight Bar|Framerate Bar|Menu Bar|MultiCastBar|Pet Bar|Possess Bar|Reputation Bar|Stance Bar|
Status Bar|Talking Head|Vehicle Bar|Zone Ability Button|
]=]):gmatch("[^|\r\n]+") do
					out["MOVABLE-" .. name], out["enable" .. name], out["orientation" .. name] = true, true, true;
				end
			elseif addon == "CT_Tracker" then
				for _, prefix in ipairs({"QuestLevel", "ObjectiveBullet", "ProgressBar", "Divider"}) do
					addIndexed(out, "watchframe" .. prefix .. "CustomColor", 4);
				end
			elseif addon == "CT_Core" then out["MOVABLE-PowerBarAltAnchor"] = true;
			elseif addon == "CT_BuffMod" then out.visWindow = true;
			end
		end
		local points = set("TOP|TOPLEFT|TOPRIGHT|BOTTOM|BOTTOMLEFT|BOTTOMRIGHT|LEFT|RIGHT|CENTER");
		local anchors = set("UIParent|WorldFrame|Minimap|MiniMapCluster|UIParentManagedFrameContainer");
		local units = set("player|vehicle|pet|target|focus");
		local colors = set("cooldownFontColor|backgroundColor|bgColorAURA|bgColorBUFF|bgColorCONSOLIDATED|bgColorDEBUFF|bgColorITEM|consolidatedColor|windowBackgroundColor|tooltipBgColor|watchframeBackground|watchframeModernBackdrop|watchframeModernBackdropColor|watchframeZoneTextColor|watchframeSubsectionHeaderTextColor|watchframeQuestTitleTextColor|watchframeObjectiveTextColor|logColor|color");
		local background = set("Default|Solid|Blizzard Tooltip|Blizzard Dialog|Blizzard Parchment");
		local bar = set("Default|Solid|Blizzard|Blizzard Character Skills Bar|Blizzard Raid Bar");
		local gradient = set("Default|Gradient|Custom Gradient");
		local collapse = set("Default|Grow / Shrink|Keep Height");
		-- Only shipped, fixed native audio identifiers and approved media names.
		local sound = set("Off|kit:IG_MAINMENU_OPTION_CHECKBOX_ON|kit:IG_QUEST_LIST_COMPLETE|kit:READY_CHECK|kit:UI_QUEST_COMPLETE|kit:UI_QUEST_OBJECTIVES_COMPLETE|lsm:More work?|lsm:Peon Ready|lsm:Quest Added|lsm:Quest Completed|lsm:Quest Failed|lsm:Work complete!|file:567400|file:567439|file:567459|file:558132|file:558137|file:558141|file:558134|file:558143|file:558135|file:558136|file:558147|file:558140|file:558145|file:558133|file:558144|file:558142|file:558146|file:556000|file:555997|file:555992|file:556006|file:555998|file:556003|file:556004|file:556005|file:555999|file:555996|file:555994|file:555993|file:556002|file:556001|kit:IG_QUEST_LIST_SELECT|kit:UI_AUTO_QUEST_COMPLETE|kit:UI_WORLDQUEST_COMPLETE|kit:7194|kit:7195|kit:7516|kit:7514|kit:416|kit:417|kit:418|kit:420|kit:414|kit:23615|kit:348529|kit:6199|kit:6195|kit:6291");
		local font = set("Friz Quadrata TT|Arial Narrow|Morpheus|Skurri|Fonts\\FRIZQT__.TTF|Fonts\\ARIALN.TTF|Fonts\\MORPHEUS.TTF|Fonts\\SKURRI.TTF");
		local fontStyle = set("None|NONE|OUTLINE|THICKOUTLINE|MONOCHROME|MONOCHROME,OUTLINE|MONOCHROME,THICKOUTLINE|normal|outline|thickoutline");
		fontStyle[""] = true;
		local stringValues = {
			CT_Core = { tooltipBg = background, tooltipBar = bar },
			CT_Tracker = {
				watchframeModernBackground = background,
				watchframeObjectiveBulletGradient = gradient, watchframeProgressBarGradient = gradient, watchframeQuestLevelGradient = gradient, watchframeDividerGradient = gradient,
				watchframeCollapseResizeMode = collapse, watchframeSoundObjectiveChanged = sound,
				watchframeSoundObjectiveComplete = sound, watchframeSoundQuestComplete = sound, watchframeSoundQuestStarter = sound,
			},
			CT_BarMod = { cooldownFontTypeName = font, cooldownFontStyleName = fontStyle, skinID = set("standard|alternate") },
			CT_MapMod = { CT_MapMod_MapButton_Anchor = points },
		};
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
			local sixth, seventh;
			if shape == "buff" then
				sixth, seventh = v[6], v[7];
				if sixth ~= nil and not number(sixth, 0, 20000) then return; end
				if seventh ~= nil and not number(seventh, 0, 20000) then return; end
			elseif shape == "movable" then
				sixth = v[6];
				if sixth ~= nil and not number(sixth, 0.05, 10) then return; end
			end
			local out = {v[1], v[2], v[3], v[4], v[5]};
			if sixth ~= nil then out[6] = sixth; end
			if seventh ~= nil then out[7] = seventh; end
			return out;
		end
		-- Classify special settings once, when the module's allowlist expands.
		-- True means an ordinary boolean/number; other rules replace that
		-- marker in the same table. The set of accepted keys is unchanged.
		local function classify(addon, k)
			if colors[k] or (addon == "CT_Tracker" and k:match("^watchframe%a+CustomColor[1-4]?$"))
				or (addon == "CT_RaidAssist" and k:match("^CTRAWindow%d+_Color") and not k:match("Class$")) then
				return "color";
			end
			if k:match("^MOVABLE%-") then return "movable"; end
			if k == "position" then return addon == "CT_BuffMod" and "buff" or "timer"; end
			if addon == "CT_Viewport" and k == "savedViewport" then return "viewport"; end
			-- Never share user-defined conditional expressions or their mode flags.
			if k == "visAdvanced" or k == "pageAdvanced" or k == "visBasic" or k == "pageBasic" then return "blocked"; end
			if k:match("^barVisibility%d*$") or k:match("^barPaging%d*$") then return "one"; end
			if k == "visWindow" then return "visibility"; end
			if addon == "CT_BarMod" and k:match("^flyoutDirection%d*$") then return directions; end
			if (addon == "CT_BarMod" or addon == "CT_BottomBar" or addon == "CT_RaidAssist") and (k:match("^orientation") or k:match("_Orientation$")) then return orientations; end
			local whitelist = stringValues[addon] and stringValues[addon][k];
			if whitelist then return whitelist; end
			if addon == "CT_Tracker" then
				if k == "watchframeModernHeightOverride" then return "height"; end
				if k == "watchframeDividerSize" then return "divider"; end
				if k == "watchframeSubsectionHeaderTextSize" then return "size8To32"; end
				if k == "watchframeNativeIconSize" then return "questIconSize"; end
			end
			if (addon == "CT_Core" or addon == "CT_Tracker") and trackerNumbers[k] then return "trackerNumber"; end
			return true;
		end

		local function getFields(addon)
			local out = fields[addon];
			if out or not declarations or not declarations[addon] then return out; end
			out = set(declarations[addon]);
			buildFields(addon, out);
			for k in pairs(out) do out[k] = classify(addon, k); end
			fields[addon] = out;
			declarations[addon] = nil;
			if not next(declarations) then declarations, buildFields, classify = nil, nil, nil; end
			return out;
		end

		local function scalar(rule, v)
			if rule == true then
				if type(v) == "boolean" or number(v, -100000, 100000) then return v; end
			elseif rule == "color" then
				return tupleColor(v);
			elseif rule == "movable" or rule == "buff" or rule == "timer" then
				return position(v, rule);
			elseif rule == "viewport" then
				if type(v) ~= "table" then return; end
				local out = {};
				for i = 1, 4 do if not number(v[i], 0, 20000) then return; end; out[i] = v[i]; end
				return out;
			elseif rule == "one" then
				if v == 1 then return v; end
			elseif rule == "visibility" then
				if v == 1 or v == 2 then return v; end
			elseif rule == "height" then
				-- Explicit false resets the local override without touching native geometry.
				if v == false or (number(v, 160, 2160) and v % 1 == 0) then return v; end
			elseif rule == "divider" then
				if number(v, 1, 24) and v == math.floor(v) then return v; end
			elseif rule == "size8To32" then
				if number(v, 8, 32) and v == math.floor(v) then return v; end
			elseif rule == "questIconSize" then
				-- Older shared profiles allowed 8-17px; migrate those to
				-- the new minimum rather than silently losing the preference.
				if number(v, 8, 48) and v == math.floor(v) then return math.max(18, v); end
			elseif rule == "trackerNumber" then
				if number(v, 0, 20000) then return v; end
			elseif type(rule) == "table" then
				if type(v) == "string" then
					if not rule[v] then return; end
					if rule == gradient then
						if v == "Default" then return false; elseif v == "Gradient" then return true; end
					end
					return v;
				elseif rule == gradient then
					if type(v) == "boolean" then return v; end
				elseif rule == orientations then
					if type(v) == "boolean" or number(v, -100000, 100000) then return v; end
				end
			end
		end
		local function buffWindows(source)
			if type(source) ~= "table" then return; end
			local out;
			for id = 1, 64 do
				local w = source[id];
				if type(w) == "table" then
					local unitId = type(w.unitId) == "string" and units[w.unitId] and w.unitId or nil;
					local primary;
					local p = type(w.primaryOptionsList) == "table" and w.primaryOptionsList[1];
					if type(p) == "table" then
						local allowed = fields.CT_BuffMod;
						-- Most saved windows have only a few overrides. A smaller
						-- probe keeps dense and metatable-backed profiles cheap.
						local sparse = getmetatable(p) == nil and atMostKeys(p, 12);
						for k in pairs(sparse and p or allowed) do
							if not sparse or allowed[k] then
								local value = p[k];
								if k ~= "windowOptionsList" and value ~= nil then
									local approved = scalar(allowed[k], value);
									if approved ~= nil then
										primary = primary or {};
										primary[k] = approved;
									end
								end
							end
						end
						local pos = position(p.position, "buff");
						if pos then primary = primary or {}; primary.position = pos; end
					end
					if unitId or primary then
						out = out or {};
						out[id] = {unitId = unitId, primaryOptionsList = primary and {[1] = primary} or nil};
					end
				end
			end
			return out;
		end
		return getFields, scalar, buffWindows;
	end

	function lib:copyShareableProfile(source, addon, forExport)
		local out = {};
		if type(source) ~= "table" then return out; end
		if initializeSchema then
			getFields, scalar, buffWindows = initializeSchema();
			initializeSchema = nil;
		end
		local allowed = getFields(addon);
		if not allowed then return out; end
		-- BarMod and RaidAssist have large indexed allowlists. For small
		-- plain profiles, visit only existing keys and read values only
		-- for explicit allowlist matches. Bound this probe, retaining
		-- the original fixed-schema traversal for larger profiles.
		if (addon == "CT_BarMod" or addon == "CT_RaidAssist") and not getmetatable(source) and atMostKeys(source, 32) then
			for k in pairs(source) do
				local rule = allowed[k];
				if rule then out[k] = scalar(rule, source[k]); end
			end
			return out;
		end
		-- Visit only declared keys; false is a saved setting, not absent.
		for k, rule in pairs(allowed) do
			local value = source[k];
			if value ~= nil then
				if addon == "CT_BuffMod" and k == "windowOptionsList" then
					out[k] = buffWindows(value);
				else
					out[k] = scalar(rule, value);
				end
			end
		end
		-- New exports from an ordinary-height tracker include an explicit reset.
		-- Older partial import strings remain non-destructive: an omitted key
		-- must not silently change the recipient's existing height preference.
		if forExport and addon == "CT_Tracker" and source.watchframeModernHeightOverride == nil and next(out) then
			out.watchframeModernHeightOverride = false;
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

-- Rounded slider changes and duplicate update suppression.
function modern.createSliderUpdate(updateSliderText)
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

	return updateSliderValue;
end

-- Color and opacity callbacks with interactive change detection.
function modern.createColorCallbacks()
	local function swatchOption(self)
		local object, option = self.object, self.option;
		if type(option) == "function" then option = option(); end
		return object, option, object:getDisplayValue(option);
	end
	local function colorSwatchCancel()
		local self = ColorPickerFrame.object;
		if not self then return end
		local r, g, b = self.r or 1, self.g or 1, self.b or 1;
		local a = self.opacity or 1;
		local object, option, colors = swatchOption(self);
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
		local object, option, colors = swatchOption(self);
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
		local object, option, colors = swatchOption(self);
		colors = colors or {self.r, self.g, self.b};
		if colors[4] == a then return end
		colors[4] = a;
		object:setOption(option, colors, true, true);
	end

	return colorSwatchCancel, colorSwatchColor, colorSwatchOpacity;
end

-- Control panel layout, module selection, resizing, and listing limits.
function modern.installControlPanel(lib, libPublic, modules, L, eventHandler)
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
		local listing = {
				"font#tl:-5:0#s:285:64#" .. L["CT_Library/Introduction"] .. "#t", "texture#tl:0:-64#br:tr:-25:-65#1:1:1", "font#tl:-3:-69#v:GameFontNormalLarge#" .. L["CT_Library/ModListing"], "texture#i:hover#l:5:0#s:290:25#hidden#1:1:1:0.125", "texture#i:select#l:5:0#s:290:25#hidden#1:1:1:0.25",
		};
		for row = 1, 15 do
			local slot = row <= 13 and 702 + row or 687 + row;
			listing["button#i:" .. slot .. "#hidden#s:263:25#tl:17:" .. (-60 - row * 25)] = modListButtonTemplate;
		end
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
						-- Fixed listing: 15 slots (701-715), including Settings Import and Help.
						-- Only 13 addon panels fit; extra modules remain unlisted until
						-- the listing is redesigned to support more rows.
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
					["onclick"] = function() PlaySound((SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON) or 1115); CTCONTROLPANEL:Hide(); end,
				},
				["button#tr:-18:6#s:32:32#n:CTControlPanelMinimizeButton"] = {
					["onload"] = function(button) button:SetNormalTexture("Interface\\Buttons\\UI-Panel-SmallerButton-Up"); button:SetDisabledTexture("Interface\\Buttons\\UI-Panel-SmallerButton-Up"); button:SetPushedTexture("Interface\\Buttons\\UI-Panel-SmallerButton-Down"); button:SetHighlightTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Highlight"); end,
					["onclick"] = function(button) PlaySound((SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON) or 1115); lib:toggleMinimizeControlPanel(); end,
				},
				["onenter"] = function(self) lib:displayPredefinedTooltip(self, "DRAG"); self.bg:SetVertexColor(1, 0.9, 0.5); end, ["onleave"] = function(self) self.bg:SetVertexColor(1, 1, 1); end,
				["onmousedown"] = function(self, button) if ( button == "LeftButton" ) then self.parent:StartMoving(); end end,
				["onmouseup"] = function(self, button) if ( button == "LeftButton" ) then self.parent:StopMovingOrSizing() elseif ( button == "RightButton" ) then local parent = self.parent; parent:ClearAllPoints(); parent:SetPoint("CENTER", UIParent); end end,
			},
			["frame#s:300:0#tl:15:-30#b:0:15#i:listing"] = listing,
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

	local function setControlPanelMinimized(minimized)
		controlPanelFrame.isMinimized = minimized and true or nil;
		controlPanelFrame:SetScript("OnUpdate", resizer);
		if minimized then controlPanelFrame:SetClipsChildren(true); end
		local button = CTControlPanelMinimizeButton;
		local texture = minimized and "Interface\\Buttons\\UI-Panel-BiggerButton-" or "Interface\\Buttons\\UI-Panel-SmallerButton-";
		button:SetNormalTexture(texture .. "Up"); button:SetDisabledTexture(texture .. "Up"); button:SetPushedTexture(texture .. "Down");
		local scrollbar, listing = CT_LibraryOptionsScrollFrameScrollBar, CTCONTROLPANEL.listing;
		if minimized then
			if scrollbar then scrollbar:Hide(); end
			listing:Hide();
		else
			if scrollbar then scrollbar:Show(); end
			listing:Show();
		end
		CT_LibraryOptionsScrollFrame:SetScale(minimized and 0.00001 or 1);
		CT_LibraryOptionsScrollFrame:SetAlpha(minimized and 0 or 1);
	end

	local function displayControlPanel()
		if ( not controlPanelFrame ) then controlPanelFrame = lib:getFrame(controlPanelSkeleton); tinsert(UISpecialFrames, controlPanelFrame:GetName()); controlPanelFrame.height = maxHeight; controlPanelFrame.width = minWidth; controlPanelFrame.alpha = 0; installControlPanelResizer(controlPanelFrame); else installControlPanelResizer(controlPanelFrame); end
		setControlPanelMinimized(false); applyControlPanelLayout(controlPanelFrame); controlPanelFrame:Show();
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
		if controlPanelFrame then setControlPanelMinimized(not controlPanelFrame.isMinimized); end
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
end

-- Store each pending recovery snapshot with the module that owns its
-- settings, keyed by the receiving character. This keeps the library free
-- of saved variables and prevents other characters from consuming backups.
local BACKUP_STORE_KEY = "CT_LibraryCharacterBackups";
function modern.saveSettingsBackup(options, charKey, profile)
	if type(options) ~= "table" or type(charKey) ~= "string" then return; end
	local backups = options[BACKUP_STORE_KEY];
	if type(profile) == "table" then
		if type(backups) ~= "table" then
			backups = {};
			options[BACKUP_STORE_KEY] = backups;
		end
		backups[charKey] = profile;
	elseif type(backups) == "table" then
		backups[charKey] = nil;
		if not next(backups) then options[BACKUP_STORE_KEY] = nil; end
	end
end

function modern.takeSettingsBackup(options, charKey)
	if type(options) ~= "table" then return; end
	local backups = options[BACKUP_STORE_KEY];
	if type(backups) ~= "table" then return; end
	local profile = backups[charKey];
	modern.saveSettingsBackup(options, charKey, nil);
	if type(profile) == "table" then return profile; end
end

-- Settings Import and Export pseudo-module and clipboard dialog.
function modern.installSettingsImport(lib, modules, L, LIBRARY_NAME, registerPseudoModule)
	local module = { }
	module.name = "Settings Import"; module.version = ""; registerPseudoModule(module, 1)
	module:regEvent("PLAYER_LOGIN", function() module.displayName = "|cFFFFFFCC" .. L["CT_Library/SettingsImport/Heading"]; end)

	local optionsFrame, addonsFrame, checkAllButton, fromChar, clipboardPanel
	local importRealm, importSetPlayer, importRealm2, importPlayerCount
	local IMPORT_PROFILE_KEY = "CHAR-Unknown- Import String";
	local BACKUP_PROFILE_KEY = "CHAR-Unknown- Temporary Backup";
	local LEGACY_INTERIM_KEY = "CHAR-Unknown- Interim Backup";
	-- Clipboard staging and consumed recovery snapshots are session-local.
	-- Neither is an account-wide profile in any module's saved options.
	local validatedText, validatedProfile, validationTimer, pendingText;
	local stagedProfile, temporaryBackups = nil, {};

	local function sourceProfile(addon, key)
		if key == IMPORT_PROFILE_KEY then
			return stagedProfile and stagedProfile[addon.name];
		elseif key == BACKUP_PROFILE_KEY then
			return temporaryBackups[addon.name];
		elseif key ~= LEGACY_INTERIM_KEY then
			return addon.options and addon.options[key];
		end
	end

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
			local profile = sourceProfile(addon, char);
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
					if type(key) == "string" and not seen[key] and key ~= IMPORT_PROFILE_KEY
						and key ~= BACKUP_PROFILE_KEY and key ~= LEGACY_INTERIM_KEY
                        and key ~= "CHAR-Shared- Account" then
						seen[key] = true;
						local name, realm = key:match("^CHAR%-([^-]+)%-(.+)$");
						if name then visit(key, name, realm); end
					end
				end
			end
		end
		if stagedProfile and next(stagedProfile) then visit(IMPORT_PROFILE_KEY, "Current character", " Import String"); end
		if next(temporaryBackups) then visit(BACKUP_PROFILE_KEY, "Current character", " Temporary Backup"); end
	end

	local function selectProfileDropdown(button, dropdown, value)
		if value == nil then value = button and button.value; end
		if type(value) ~= "string" then return; end
		if dropdown and UIDropDownMenu_SetSelectedValue then UIDropDownMenu_SetSelectedValue(dropdown, value); end
		module:setOption("char", value);
	end

	local function populateCharDropdownInit()
		local players = {};
		visitCharacterProfiles(function(key, name, realm)
			if realm == importRealm then players[#players + 1] = key; end
		end);
		sort(players);
		importPlayerCount = #players;
		local entry = {func = selectProfileDropdown, arg1 = CT_LibraryDropdown1};
		local charKey = module.getCharKey();
		for _, key in ipairs(players) do
			local name = (key == IMPORT_PROFILE_KEY or key == BACKUP_PROFILE_KEY)
				and "Current character" or key:match("^CHAR%-([^-]+)%-");
			entry.text = key == charKey and "|cffffff00" .. name or name;
			entry.value, entry.arg2 = key, key;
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
		local entry = {func = selectProfileDropdown, arg1 = CT_LibraryDropdown0};
		for _, realm in ipairs(serverNames) do
			entry.text = realm .. " (" .. servers[realm] .. ")";
			entry.value, entry.arg2 = realm, realm;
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
		OnAccept = function()
			local reload = (C_UI and C_UI.Reload) or ReloadUI;
			if type(reload) == "function" then reload(); end
		end,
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
		local charKey = module.getCharKey();
		if not fromChar or fromChar == charKey or InCombatLockdown() or not module:getOption("canImport") then return; end
		local selected = selectedAddons();
		local success;
		for _, addon in ipairs(modules) do
			local options = addon.options;
			local source = sourceProfile(addon, fromChar);
			if addon ~= module and options and type(source) == "table" and selected[addon.name] then
				local replacement;
				if fromChar == IMPORT_PROFILE_KEY then
					-- Recheck staged settings at application time. Preserve local private data.
					replacement = lib:mergeShareableProfile(source, options[charKey], addon.name);
				else
					-- Same-account character/backup transfers keep their original behavior.
					replacement = lib:copyTable(source);
				end
				if replacement then
					modern.saveSettingsBackup(options, charKey, fromChar ~= BACKUP_PROFILE_KEY and options[charKey] or nil);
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
			local source = sourceProfile(addon, fromChar);
			if addon ~= module and options and type(source) == "table" and selected[addon.name] then
				if ownProfile then modern.saveSettingsBackup(options, module.getCharKey(), source); end
				if fromChar == IMPORT_PROFILE_KEY then
					stagedProfile[addon.name] = nil;
				elseif fromChar == BACKUP_PROFILE_KEY then
					temporaryBackups[addon.name] = nil;
				else
					options[fromChar] = nil;
				end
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
		local tracker = lib:getLoadedTracker();
		local legacyTracker;
		if tracker and tracker.options and tracker.trackerInit and type(importTable.CT_Core) == "table" then
			local candidate = lib:copyShareableProfile(importTable.CT_Core, "CT_Tracker");
			-- questLevels is also an original Core setting, not by itself
			-- evidence that this is an old combined tracker profile.
			for key in pairs(candidate) do
				if key ~= "questLevels" then legacyTracker = candidate; break; end
			end
		end
		if importTable.exportGameVersion ~= lib:getGameVersion(true) then
			warn = L["CT_Library/SettingsImport/Clipboard/GameVersionWarning"];
		end
		for _, addon in ipairs(modules) do
			if addon ~= module and addon.name and addon.options
				and (addon.name ~= "CT_Tracker" or addon == tracker) then
				local source = importTable[addon.name];
				local profile = type(source) == "table" and lib:copyShareableProfile(source, addon.name) or nil;
				if legacyTracker and addon.name == "CT_Tracker" then
					-- Explicit standalone values win, including false.
					if not profile or not next(profile) then
						profile = legacyTracker;
					else
						for key, value in pairs(legacyTracker) do
							if profile[key] == nil then profile[key] = value; end
						end
					end
					if type(source) ~= "table" then source = importTable.CT_Core; end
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
		-- Retain only the sanitized snapshot in this character's session.
		-- Import Settings filters it again before applying.
		stagedProfile = profile;
		importRealm = " Import String";
		module:setOption("char", IMPORT_PROFILE_KEY);
		if UIDropDownMenu_SetText then
			UIDropDownMenu_SetText(CT_LibraryDropdown0, " Import String (1)");
			UIDropDownMenu_SetText(CT_LibraryDropdown1, "Current character");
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
			clipboardPanel.editBox:SetScript("OnEnterPressed", closeClipboardPanel);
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
		local charKey = module.getCharKey();
		if fromChar ~= charKey or not module:getOption("canExport") then return; end
		local selected = selectedAddons();
		local exportOptions = {exportGameVersion = lib:getGameVersion(true)};
		local tracker = lib:getLoadedTracker();
		local success;
		for _, addon in ipairs(modules) do
			local source = addon.options and addon.options[charKey];
			if addon ~= module and selected[addon.name] and type(source) == "table"
				and (addon.name ~= "CT_Tracker" or addon == tracker) then
				local profile = lib:copyShareableProfile(source, addon.name, true);
				if next(profile) then
					-- Fixed release metadata, never a value from the saved profile.
					profile.exportVersion = "12.3.0";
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
			if addon then
				local options = addon.options or _G[addon.name .. "Options"];
				-- Discard abandoned legacy clipboard staging. Do not adopt old
				-- shared backups: their owning character cannot be determined.
				if options then options[IMPORT_PROFILE_KEY] = nil; end
				local previous = modern.takeSettingsBackup(options, module.getCharKey());
				if type(previous) == "table" then
					temporaryBackups[name] = previous;
					numBackupsFound = numBackupsFound + 1;
					StaticPopup_Show("CT_RECOVEROPTIONS", numBackupsFound == 1 and name or "CTMod");
				end
			end
		end
	end)

	local function updateActionConfirmation(value, button, confirm, other1, other2, option1, option2)
		if value then
			button:Enable();
			other1:SetChecked(false); other2:SetChecked(false);
			module:setOption(option1, nil); module:setOption(option2, nil);
		else button:Disable(); end
		confirm:SetChecked(value);
	end

	function module:update(type, value)
		if ( type == "char" and value ) then local name, realm = value:match("^CHAR%-([^-]+)%-(.+)$"); if (name and realm) then self:setOption("char", nil); populateAddonsList(value) else importRealm = value; hideAddonsList(); self:setOption("char", nil); importSetPlayer = 1; populateCharDropdown(); importSetPlayer = nil; CT_LibraryDropdown1Label:Show(); CT_LibraryDropdown1:Show(); end
		elseif type == "canDelete" or type == "canImport" or type == "canExport" then
			local a = optionsFrame.actions;
			if type == "canDelete" then
				updateActionConfirmation(value, a.deleteButton, a.confirmDelete, a.confirmImport, a.confirmExport, "canImport", "canExport");
			elseif type == "canImport" then
				updateActionConfirmation(value, a.importButton, a.confirmImport, a.confirmDelete, a.confirmExport, "canDelete", "canExport");
			else
				updateActionConfirmation(value, a.exportButton, a.confirmExport, a.confirmImport, a.confirmDelete, "canImport", "canDelete");
			end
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
end

-- Help pseudo-module, Tracker listing, and scrollable content.
function modern.installHelp(lib, L, LIBRARY_VERSION, registerPseudoModule)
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
			local function listModule(name, command, available)
				local label = available and name .. " (/" .. command .. ")" or name .. " (" .. sNotInstalled .. ")";
				helpAddObject(-10, 14, "font#tl:30:%y#s:0:%s#r#" .. label .. "#" .. (available and textColor0 or textColor3) .. ":l");
			end
			helpAddObject(  0,   17, "font#tl:5:%y#v:GameFontNormalLarge#" .. L["CT_Library/Help/WhatIs/Heading"]);
			helpAddObject( -5,   14, "font#tl:10:%y#s:0:%s#r#" .. L["CT_Library/Help/WhatIs/Line1"] .. "#" .. textColor1 .. ":l");
			-- Always list Tracker, independently of whether its addon is installed
			-- or enabled. A saved option or stale global is not a loaded module.
			local trackerAvailable = lib:getLoadedTracker() ~= nil;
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
			listModule("BuffMod", "ctbuff", CT_BuffMod);
			listModule("Core", "ctcore", CT_Core);
			listModule("ExpenseHistory", "cteh", CT_ExpenseHistory);
			listModule("MailMod", "ctmail", CT_MailMod);
			listModule("MapMod", "ctmap", CT_MapMod);
			if (CT_PartyBuffs and CT_UnitFrames) then helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#PartyBuffs and UnitFrames#" .. textColor0 .. ":l")
			elseif (CT_PartyBuffs) then helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#PartyBuffs (/ctparty)#" .. textColor0 .. ":l")
			elseif (CT_UnitFrames) then helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#UnitFrames (/ctuf)#" .. textColor0 .. ":l")
			else helpAddObject(-10,   14, "font#tl:30:%y#s:0:%s#r#PartyBuffs and UnitFrames (" .. sNotInstalled .. ")#" .. textColor3 .. ":l") end
			listModule("RaidAssist", "ctra", CT_RaidAssist);
			if (trackerAvailable) then
				helpAddObject(-10, 14, "font#tl:30:%y#s:0:%s#r#Tracker (/cttrack)#" .. textColor0 .. ":l");
			end
			listModule("Viewport", "ctvp", CT_Viewport);
		helpEndFrame();
	
		-- Give the Help panel a real content height even when the options
		-- viewport is shorter, so Tracker and Viewport cannot be clipped off.
		module.helpContentHeight = -module:framesGetYOffset(optionsFrameList) + 10;
		return "frame#tl:0:0#br:tr:0:-" .. module.helpContentHeight, helpGetData();
	end
end

