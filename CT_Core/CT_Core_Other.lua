------------------------------------------------
--                  CT_Core                   --
--                                            --
-- Core addon for doing basic and popular     --
-- things in an intuitive way.                --
-- Please do not modify or otherwise          --
-- redistribute this without the consent of   --
-- the CTMod Team. Thank you.                 --
------------------------------------------------

local _G = getfenv(0);
local module = _G.CT_Core;
local NUM_CHAT_WINDOWS = NUM_CHAT_WINDOWS;
local WatchFrame = ObjectiveTrackerFrame or QuestWatchFrame or WatchFrame;  -- QuestWatchFrame in WoW Classic


--------------------------------------------
-- Quest Levels

local displayLevels = false;
local refreshModernTracker;

local questLogPrefixes = {
	[GROUP] = "+",
	[RAID] = "R",
	[RAID .. " (25)"] = "R",
	[RAID .. " (10)"] = "R",
	[PVP] = "P",
	[LFG_TYPE_DUNGEON] = "D",
};

local function toggleDisplayLevels(enable)
	-- defaults to true only prior to Legion, when level scaling was first introduced
	displayLevels = enable or (not EditModeManagerFrame and module:getGameVersion() < 7 and enable == nil)
	if refreshModernTracker then refreshModernTracker(); end
end

-- Classic Era only. WoW Forever ALSO reports game version 1, but runs the modern UI (Edit Mode,
-- C_QuestLog, ObjectiveTrackerFrame) and has none of the classic quest APIs the replacements below
-- rely on (GetNumQuestWatches, GetQuestIndexForWatch, GetNumQuestLeaderBoards, GetQuestLogTitle,
-- GetQuestLogLeaderBoard). Installing them there overwrites Blizzard's working QuestWatch_Update /
-- QuestLog_Update globals with versions that throw "attempt to call a nil value" every time
-- anything calls them (e.g. Questie's tracker), so exclude Forever via the Edit Mode probe and let
-- it fall through to the modern UI path, where CT_Core uses C_QuestLog for
-- its own objectives tracker without overwriting the classic quest globals.
if (module:getGameVersion() == 1 and not EditModeManagerFrame) then

	QuestLog_Update = function(self)
		local numEntries, numQuests = GetNumQuestLogEntries();
		if ( numEntries == 0 ) then
			EmptyQuestLogFrame:Show();
			QuestLogFrameAbandonButton:Disable();
			QuestLogFrame.hasTimer = nil;
			QuestLogDetailScrollFrame:Hide();
			QuestLogExpandButtonFrame:Hide();
		else
			EmptyQuestLogFrame:Hide();
			QuestLogFrameAbandonButton:Enable();
			QuestLogDetailScrollFrame:Show();
			QuestLogExpandButtonFrame:Show();
		end

		-- Update Quest Count
		QuestLogQuestCount:SetText(format(QUEST_LOG_COUNT_TEMPLATE, numQuests, MAX_QUESTLOG_QUESTS));
		QuestLogCountMiddle:SetWidth(QuestLogQuestCount:GetWidth());

		-- ScrollFrame update
		FauxScrollFrame_Update(QuestLogListScrollFrame, numEntries, QUESTS_DISPLAYED, QUESTLOG_QUEST_HEIGHT, nil, nil, nil, QuestLogHighlightFrame, 293, 316 )

		-- Update the quest listing
		QuestLogHighlightFrame:Hide();

		local questIndex, questLogTitle, questTitleTag, questNumGroupMates, questNormalText, questHighlight, questCheck;
		local questLogTitleText, level, questTag, isHeader, isCollapsed, isComplete, color;
		local numPartyMembers, partyMembersOnQuest, tempWidth, textWidth;
		for i=1, QUESTS_DISPLAYED, 1 do
			questIndex = i + FauxScrollFrame_GetOffset(QuestLogListScrollFrame);
			questLogTitle = _G["QuestLogTitle"..i];
			questTitleTag = _G["QuestLogTitle"..i.."Tag"];
			questNumGroupMates = _G["QuestLogTitle"..i.."GroupMates"];
			questCheck = _G["QuestLogTitle"..i.."Check"];
			questNormalText = _G["QuestLogTitle"..i.."NormalText"];
			questHighlight = _G["QuestLogTitle"..i.."Highlight"];
			if ( questIndex <= numEntries ) then
-- CT_CORE CLASSIC ERA QUEST LOG MODIFICATION STARTS HERE
				questLogTitleText, level, questTag, isHeader, isCollapsed, isComplete, frequency, questID, startEvent, displayQuestID, isOnMap, hasLocalPOI, isTask, isBounty, isStory, isHidden, isScaling = GetQuestLogTitle(questIndex);
				if (displayLevels and questLogTitleText and level and level > 0) then
					if (questTag) then
						questLogTitleText = "[" .. level .. "+] " .. questLogTitleText;
					else
						questLogTitleText = "[" .. level .. "] " .. questLogTitleText;
					end
				end
-- CT_CORE CLASSIC ERA QUEST LOG MODIFICATION ENDS HERE
				if ( isHeader ) then
					if ( questLogTitleText ) then
						questLogTitle:SetText(questLogTitleText);
					else
						questLogTitle:SetText("");
					end

					if ( isCollapsed ) then
						questLogTitle:SetNormalTexture("Interface\\Buttons\\UI-PlusButton-Up");
					else
						questLogTitle:SetNormalTexture("Interface\\Buttons\\UI-MinusButton-Up"); 
					end
					questHighlight:SetTexture("Interface\\Buttons\\UI-PlusButton-Hilight");
					questNumGroupMates:SetText("");
					questCheck:Hide();
				else
					questLogTitle:SetText("  "..questLogTitleText);
					--Set Dummy text to get text width *SUPER HACK*
					QuestLogDummyText:SetText("  "..questLogTitleText);

					questLogTitle:ClearNormalTexture();
					questHighlight:SetTexture("");

					-- If not a header see if any nearby group mates are on this quest
					partyMembersOnQuest = 0;
					for j=1, GetNumSubgroupMembers() do
						if ( IsUnitOnQuest(questIndex, "party"..j) ) then
							partyMembersOnQuest = partyMembersOnQuest + 1;
						end
					end
					if ( partyMembersOnQuest > 0 ) then
						questNumGroupMates:SetText("["..partyMembersOnQuest.."]");
					else
						questNumGroupMates:SetText("");
					end
				end
				-- Save if its a header or not
				questLogTitle.isHeader = isHeader;

				-- Set the quest tag
				if ( isComplete and isComplete < 0 ) then
					questTag = FAILED;
				elseif ( isComplete and isComplete > 0 ) then
					questTag = COMPLETE;
				end
				if ( questTag ) then
					questTitleTag:SetText("("..questTag..")");
					-- Shrink text to accomdate quest tags without wrapping
					tempWidth = 275 - 15 - questTitleTag:GetWidth();

					if ( QuestLogDummyText:GetWidth() > tempWidth ) then
						textWidth = tempWidth;
					else
						textWidth = QuestLogDummyText:GetWidth();
					end

					questNormalText:SetWidth(tempWidth);

					-- If there's quest tag position check accordingly
					questCheck:Hide();
					if ( IsQuestWatched(questIndex) ) then
						if ( questNormalText:GetWidth() + 24 < 275 ) then
							questCheck:SetPoint("LEFT", questLogTitle, "LEFT", textWidth+24, 0);
						else
							questCheck:SetPoint("LEFT", questLogTitle, "LEFT", textWidth+10, 0);
						end
						questCheck:Show();
					end
				else
					questTitleTag:SetText("");
					-- Reset to max text width
					if ( questNormalText:GetWidth() > 275 ) then
						questNormalText:SetWidth(260);
					end

					-- Show check if quest is being watched
					questCheck:Hide();
					if ( IsQuestWatched(questIndex) ) then
						if ( questNormalText:GetWidth() + 24 < 275 ) then
							questCheck:SetPoint("LEFT", questLogTitle, "LEFT", QuestLogDummyText:GetWidth()+24, 0);
						else
							questCheck:SetPoint("LEFT", questNormalText, "LEFT", questNormalText:GetWidth(), 0);
						end
						questCheck:Show();
					end
				end

				-- Color the quest title and highlight according to the difficulty level
				local playerLevel = UnitLevel("player");
				if ( isHeader ) then
					color = QuestDifficultyColors["header"];
				else
					color = GetQuestDifficultyColor(level);
				end
				questLogTitle:SetNormalFontObject(color.font);
				questTitleTag:SetTextColor(color.r, color.g, color.b);
				questNumGroupMates:SetTextColor(color.r, color.g, color.b);
				questLogTitle.r = color.r;
				questLogTitle.g = color.g;
				questLogTitle.b = color.b;
				questLogTitle:Show();

				-- Place the highlight and lock the highlight state
				if ( QuestLogFrame.selectedButtonID and GetQuestLogSelection() == questIndex ) then
					QuestLogSkillHighlight:SetVertexColor(questLogTitle.r, questLogTitle.g, questLogTitle.b);
					QuestLogHighlightFrame:SetPoint("TOPLEFT", "QuestLogTitle"..i, "TOPLEFT", 0, 0);
					QuestLogHighlightFrame:Show();
					questTitleTag:SetTextColor(HIGHLIGHT_FONT_COLOR.r, HIGHLIGHT_FONT_COLOR.g, HIGHLIGHT_FONT_COLOR.b);
					questNumGroupMates:SetTextColor(HIGHLIGHT_FONT_COLOR.r, HIGHLIGHT_FONT_COLOR.g, HIGHLIGHT_FONT_COLOR.b);
					questLogTitle:LockHighlight();
				else
					questLogTitle:UnlockHighlight();
				end

			else
				questLogTitle:Hide();
			end
		end

		-- Set the expand/collapse all button texture
		local numHeaders = 0;
		local notExpanded = 0;
		-- Somewhat redundant loop, but cleaner than the alternatives
		for i=1, numEntries, 1 do
			local index = i;
			local questLogTitleText, level, questTag, isHeader, isCollapsed = GetQuestLogTitle(i);
			if ( questLogTitleText and isHeader ) then
				numHeaders = numHeaders + 1;
				if ( isCollapsed ) then
					notExpanded = notExpanded + 1;
				end
			end
		end
		-- If all headers are not expanded then show collapse button, otherwise show the expand button
		if ( notExpanded ~= numHeaders ) then
			QuestLogCollapseAllButton.collapsed = nil;
			QuestLogCollapseAllButton:SetNormalTexture("Interface\\Buttons\\UI-MinusButton-Up");
		else
			QuestLogCollapseAllButton.collapsed = 1;
			QuestLogCollapseAllButton:SetNormalTexture("Interface\\Buttons\\UI-PlusButton-Up");
		end

		-- Update Quest Count
		QuestLogQuestCount:SetText(format(QUEST_LOG_COUNT_TEMPLATE, numQuests, MAX_QUESTLOG_QUESTS));
		QuestLogCountMiddle:SetWidth(QuestLogQuestCount:GetWidth());

		-- If no selection then set it to the first available quest
		if ( GetQuestLogSelection() == 0 ) then
			QuestLog_SetFirstValidSelection();
		end

		-- Determine whether the selected quest is pushable or not
		if ( numEntries == 0 ) then
			QuestFramePushQuestButton:Disable();
		elseif ( GetQuestLogPushable() and IsInGroup() ) then
			QuestFramePushQuestButton:Enable();
		else
			QuestFramePushQuestButton:Disable();
		end
	end
	
	
	
	QuestWatch_Update = function()
		local numObjectives;
		local questWatchMaxWidth = 0;
		local tempWidth;
		local watchText;
		local text, type, finished;
		local questTitle
		local watchTextIndex = 1;
		local questIndex;
		local objectivesCompleted;
	
		for i=1, GetNumQuestWatches() do
			questIndex = GetQuestIndexForWatch(i);
			if ( questIndex ) then
				numObjectives = GetNumQuestLeaderBoards(questIndex);
			
				--If there are objectives set the title
				if ( numObjectives > 0 ) then
					-- Set title
					watchText = _G["QuestWatchLine"..watchTextIndex];
-- CT_CORE CLASSIC ERA OBJECTIVES TRACKER MODIFICATION STARTS HERE
					-- watchText:SetText(GetQuestLogTitle(questIndex));
					local questLogTitleText, level, questTag = GetQuestLogTitle(questIndex);
					if (displayLevels and questLogTitleText and level and level > 0) then
						if (questTag) then
							questLogTitleText = "[" .. level .. "+] " .. questLogTitleText;
						else
							questLogTitleText = "[" .. level .. "] " .. questLogTitleText;
						end
					end
					watchText:SetText(questLogTitleText);
-- CT_CORE CLASSIC ERA OBJECTIVES TRACKER MODIFICATION ENDS HERE
					tempWidth = watchText:GetWidth();
					-- Set the anchor of the title line a little lower
					if ( watchTextIndex > 1 ) then
						watchText:SetPoint("TOPLEFT", "QuestWatchLine"..(watchTextIndex - 1), "BOTTOMLEFT", 0, -4);
					end
					watchText:Show();
					if ( tempWidth > questWatchMaxWidth ) then
						questWatchMaxWidth = tempWidth;
					end
					watchTextIndex = watchTextIndex + 1;
					objectivesCompleted = 0;
					for j=1, numObjectives do
						text, type, finished = GetQuestLogLeaderBoard(j, questIndex);

						watchText = _G["QuestWatchLine"..watchTextIndex];
						-- Set Objective text
						watchText:SetText(" - "..text);
						-- Color the objectives
						if ( finished ) then
							watchText:SetTextColor(HIGHLIGHT_FONT_COLOR.r, HIGHLIGHT_FONT_COLOR.g, HIGHLIGHT_FONT_COLOR.b);
							objectivesCompleted = objectivesCompleted + 1;
						else
							watchText:SetTextColor(0.8, 0.8, 0.8);
						end
						tempWidth = watchText:GetWidth();
						if ( tempWidth > questWatchMaxWidth ) then
							questWatchMaxWidth = tempWidth;
						end
						watchText:SetPoint("TOPLEFT", "QuestWatchLine"..(watchTextIndex - 1), "BOTTOMLEFT", 0, 0);
						watchText:Show();
						watchTextIndex = watchTextIndex + 1;
					end
					-- Brighten the quest title if all the quest objectives were met
					watchText = _G["QuestWatchLine"..watchTextIndex-numObjectives-1];
					if ( objectivesCompleted == numObjectives ) then
						watchText:SetTextColor(NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b);
					else
						watchText:SetTextColor(0.75, 0.61, 0);
					end
				end
			end
		end
	
		-- Set tracking indicator
		if ( GetNumQuestWatches() > 0 ) then
			QuestLogTrackTracking:SetVertexColor(0, 1.0, 0);
		else
			QuestLogTrackTracking:SetVertexColor(1.0, 0, 0);
		end
		
		-- If no watch lines used then hide the frame and return
		if ( watchTextIndex == 1 ) then
			QuestWatchFrame:Hide();
			return;
		else
			QuestWatchFrame:Show();
			QuestWatchFrame:SetHeight(watchTextIndex * 13);
			QuestWatchFrame:SetWidth(questWatchMaxWidth + 10);
		end
	
		-- Hide unused watch lines
		for i=watchTextIndex, MAX_QUESTWATCH_LINES do
			_G["QuestWatchLine"..i]:Hide();
		end
	
		UIParent_ManageFramePositions();
	end

elseif (module:getGameVersion() == 2) then

	hooksecurefunc("QuestLog_Update", function(self)
		local numEntries, numQuests = GetNumQuestLogEntries();
		if ( numEntries == 0 ) then
			EmptyQuestLogFrame:Show();
			QuestLogFrameAbandonButton:Disable();
			QuestLogFrame.hasTimer = nil;
			QuestLogDetailScrollFrame:Hide();
			QuestLogExpandButtonFrame:Hide();
		else
			EmptyQuestLogFrame:Hide();
			QuestLogFrameAbandonButton:Enable();
			QuestLogDetailScrollFrame:Show();
			QuestLogExpandButtonFrame:Show();
		end

		-- Update Quest Count
		QuestLogUpdateQuestCount(numQuests);

		-- ScrollFrame update
		FauxScrollFrame_Update(QuestLogListScrollFrame, numEntries, QUESTS_DISPLAYED, QUESTLOG_QUEST_HEIGHT, nil, nil, nil, QuestLogHighlightFrame, 293, 316 )

		-- Update the quest listing
		QuestLogHighlightFrame:Hide();

		local questIndex, questLogTitle, questTitleTag, questNumGroupMates, questNormalText, questHighlight, questCheck;
		local questLogTitleText, level, questTag, isHeader, isCollapsed, isComplete, color;
-- CT_CORE TBC CLASSIC QUEST LOG MODIFICATION STARTS HERE
		local frequency, questID, startEvent, displayQuestID, isOnMap, hasLocalPOI, isTask, isBounty, isStory, isHidden, isScaling;
		local numPartyMembers, partyMembersOnQuest, tempWidth, textWidth;
		for i=1, QUESTS_DISPLAYED, 1 do
			questIndex = i + FauxScrollFrame_GetOffset(QuestLogListScrollFrame);
			questLogTitle = _G["QuestLogTitle"..i];
			questTitleTag = _G["QuestLogTitle"..i.."Tag"];
			questNumGroupMates = _G["QuestLogTitle"..i.."GroupMates"];
			questCheck = _G["QuestLogTitle"..i.."Check"];
			questNormalText = _G["QuestLogTitle"..i.."NormalText"];
			questHighlight = _G["QuestLogTitle"..i.."Highlight"];
			if ( questIndex <= numEntries ) then
				questLogTitleText, level, questTag, isHeader, isCollapsed, isComplete, frequency, questID, startEvent, displayQuestID, isOnMap, hasLocalPOI, isTask, isBounty, isStory, isHidden, isScaling = GetQuestLogTitle(questIndex);

				if (displayLevels and questLogTitleText and level and level > 0) then
					if (questTag) then
						questLogTitleText = "[" .. level .. "+] " .. questLogTitleText;
					else
						questLogTitleText = "[" .. level .. "] " .. questLogTitleText;
					end
				end
-- CT_CORE TBC CLASSIC QUEST LOG MODIFICATION ENDS HERE
				if ( isHeader ) then
					if ( questLogTitleText ) then
						questLogTitle:SetText(questLogTitleText);
					else
						questLogTitle:SetText("");
					end

					if ( isCollapsed ) then
						questLogTitle:SetNormalTexture("Interface\\Buttons\\UI-PlusButton-Up");
					else
						questLogTitle:SetNormalTexture("Interface\\Buttons\\UI-MinusButton-Up"); 
					end
					questHighlight:SetTexture("Interface\\Buttons\\UI-PlusButton-Hilight");
					questNumGroupMates:SetText("");
					questCheck:Hide();
				else
					questLogTitle:SetText("  "..questLogTitleText);
					--Set Dummy text to get text width *SUPER HACK*
					QuestLogDummyText:SetText("  "..questLogTitleText);

					questLogTitle:SetNormalTexture("");
					questHighlight:SetTexture("");

					-- If not a header see if any nearby group mates are on this quest
					partyMembersOnQuest = 0;
					for j=1, GetNumSubgroupMembers() do
						if ( IsUnitOnQuest(questIndex, "party"..j) ) then
							partyMembersOnQuest = partyMembersOnQuest + 1;
						end
					end
					if ( partyMembersOnQuest > 0 ) then
						questNumGroupMates:SetText("["..partyMembersOnQuest.."]");
					else
						questNumGroupMates:SetText("");
					end
				end
				-- Save if its a header or not
				questLogTitle.isHeader = isHeader;

				-- Set the quest tag
				if ( isComplete and isComplete < 0 ) then
					questTag = FAILED;
				elseif ( isComplete and isComplete > 0 ) then
					questTag = COMPLETE;
				end
				if ( questTag ) then
					questTitleTag:SetText("("..questTag..")");
					-- Shrink text to accomdate quest tags without wrapping
					tempWidth = 275 - 15 - questTitleTag:GetWidth();

					if ( QuestLogDummyText:GetWidth() > tempWidth ) then
						textWidth = tempWidth;
					else
						textWidth = QuestLogDummyText:GetWidth();
					end

					questNormalText:SetWidth(tempWidth);

					-- If there's quest tag position check accordingly
					questCheck:Hide();
					if ( IsQuestWatched(questIndex) ) then
						if ( questNormalText:GetWidth() + 24 < 275 ) then
							questCheck:SetPoint("LEFT", questLogTitle, "LEFT", textWidth+24, 0);
						else
							questCheck:SetPoint("LEFT", questLogTitle, "LEFT", textWidth+10, 0);
						end
						questCheck:Show();
					end
				else
					questTitleTag:SetText("");
					-- Reset to max text width
					if ( questNormalText:GetWidth() > 275 ) then
						questNormalText:SetWidth(260);
					end

					-- Show check if quest is being watched
					questCheck:Hide();
					if ( IsQuestWatched(questIndex) ) then
						if ( questNormalText:GetWidth() + 24 < 275 ) then
							questCheck:SetPoint("LEFT", questLogTitle, "LEFT", QuestLogDummyText:GetWidth()+24, 0);
						else
							questCheck:SetPoint("LEFT", questNormalText, "LEFT", questNormalText:GetWidth(), 0);
						end
						questCheck:Show();
					end
				end

				-- Color the quest title and highlight according to the difficulty level
				if ( isHeader ) then
					color = QuestDifficultyColors["header"];
				else
					color = GetQuestDifficultyColor(level);
				end
				questLogTitle:SetNormalFontObject(color.font);
				questTitleTag:SetTextColor(color.r, color.g, color.b);
				questNumGroupMates:SetTextColor(color.r, color.g, color.b);
				questLogTitle.r = color.r;
				questLogTitle.g = color.g;
				questLogTitle.b = color.b;
				questLogTitle:Show();

				-- Place the highlight and lock the highlight state
				if ( QuestLogFrame.selectedButtonID and GetQuestLogSelection() == questIndex ) then
					QuestLogSkillHighlight:SetVertexColor(questLogTitle.r, questLogTitle.g, questLogTitle.b);
					QuestLogHighlightFrame:SetPoint("TOPLEFT", "QuestLogTitle"..i, "TOPLEFT", 0, 0);
					QuestLogHighlightFrame:Show();
					questTitleTag:SetTextColor(HIGHLIGHT_FONT_COLOR.r, HIGHLIGHT_FONT_COLOR.g, HIGHLIGHT_FONT_COLOR.b);
					questNumGroupMates:SetTextColor(HIGHLIGHT_FONT_COLOR.r, HIGHLIGHT_FONT_COLOR.g, HIGHLIGHT_FONT_COLOR.b);
					questLogTitle:LockHighlight();
				else
					questLogTitle:UnlockHighlight();
				end

			else
				questLogTitle:Hide();
			end
		end

		-- Set the expand/collapse all button texture
		local numHeaders = 0;
		local notExpanded = 0;
		-- Somewhat redundant loop, but cleaner than the alternatives
		for i=1, numEntries, 1 do
			local index = i;
			local questLogTitleText, level, questTag, isHeader, isCollapsed = GetQuestLogTitle(i);
			if ( questLogTitleText and isHeader ) then
				numHeaders = numHeaders + 1;
				if ( isCollapsed ) then
					notExpanded = notExpanded + 1;
				end
			end
		end
		-- If all headers are not expanded then show collapse button, otherwise show the expand button
		if ( notExpanded ~= numHeaders ) then
			QuestLogCollapseAllButton.collapsed = nil;
			QuestLogCollapseAllButton:SetNormalTexture("Interface\\Buttons\\UI-MinusButton-Up");
		else
			QuestLogCollapseAllButton.collapsed = 1;
			QuestLogCollapseAllButton:SetNormalTexture("Interface\\Buttons\\UI-PlusButton-Up");
		end

		-- Update Quest Count
		QuestLogQuestCount:SetText(format(QUEST_LOG_COUNT_TEMPLATE, numQuests, MAX_QUESTLOG_QUESTS));

		-- If no selection then set it to the first available quest
		if ( GetQuestLogSelection() == 0 ) then
			QuestLog_SetFirstValidSelection();
		end

		-- Determine whether the selected quest is pushable or not
		if ( numEntries == 0 ) then
			QuestFramePushQuestButton:Disable();
		elseif ( GetQuestLogPushable() and IsInGroup() ) then
			QuestFramePushQuestButton:Enable();
		else
			QuestFramePushQuestButton:Disable();
		end
	end); -- end posthook of QuestLog_Update
	
	hooksecurefunc("QuestWatch_Update", function(self)
		local numObjectives;
		local questWatchMaxWidth = 0;
		local tempWidth;
		local watchText;
		local text, type, finished;
		local questTitle
		local watchTextIndex = 1;
		local questIndex;
		local objectivesCompleted;

		for i=1, GetNumQuestWatches() do
			questIndex = GetQuestIndexForWatch(i);
			if ( questIndex ) then
				numObjectives = GetNumQuestLeaderBoards(questIndex);

				--If there are objectives set the title
				if ( numObjectives > 0 ) then
					-- Set title
					watchText = _G["QuestWatchLine"..watchTextIndex];
-- CT_CORE TBC CLASSIC OBJECTIVES TRACKER MODIFICATION STARTS HERE
					-- watchText:SetText(GetQuestLogTitle(questIndex));
					local questLogTitleText, level, questTag = GetQuestLogTitle(questIndex);
					if (displayLevels and questLogTitleText and level and level > 0) then
						if (questTag) then
							questLogTitleText = "[" .. level .. "+] " .. questLogTitleText;
						else
							questLogTitleText = "[" .. level .. "] " .. questLogTitleText;
						end
					end
					watchText:SetText(questLogTitleText);
-- CT_CORE TBC CLASSIC OBJECTIVES TRACKER MODIFICATION ENDS HERE
					tempWidth = watchText:GetWidth();
					-- Set the anchor of the title line a little lower
					if ( watchTextIndex > 1 ) then
						watchText:SetPoint("TOPLEFT", "QuestWatchLine"..(watchTextIndex - 1), "BOTTOMLEFT", 0, -4);
					end
					watchText:Show();
					if ( tempWidth > questWatchMaxWidth ) then
						questWatchMaxWidth = tempWidth;
					end
					watchTextIndex = watchTextIndex + 1;
					objectivesCompleted = 0;
					for j=1, numObjectives do
						text, type, finished = GetQuestLogLeaderBoard(j, questIndex);
						watchText = _G["QuestWatchLine"..watchTextIndex];
						-- Set Objective text
						watchText:SetText(" - "..text);
						-- Color the objectives
						if ( finished ) then
							watchText:SetTextColor(HIGHLIGHT_FONT_COLOR.r, HIGHLIGHT_FONT_COLOR.g, HIGHLIGHT_FONT_COLOR.b);
							objectivesCompleted = objectivesCompleted + 1;
						else
							watchText:SetTextColor(0.8, 0.8, 0.8);
						end
						tempWidth = watchText:GetWidth();
						if ( tempWidth > questWatchMaxWidth ) then
							questWatchMaxWidth = tempWidth;
						end
						watchText:SetPoint("TOPLEFT", "QuestWatchLine"..(watchTextIndex - 1), "BOTTOMLEFT", 0, 0);
						watchText:Show();
						watchTextIndex = watchTextIndex + 1;
					end
					-- Brighten the quest title if all the quest objectives were met
					watchText = _G["QuestWatchLine"..watchTextIndex-numObjectives-1];
					if ( objectivesCompleted == numObjectives ) then
						watchText:SetTextColor(NORMAL_FONT_COLOR.r, NORMAL_FONT_COLOR.g, NORMAL_FONT_COLOR.b);
					else
						watchText:SetTextColor(0.75, 0.61, 0);
					end
				end
			end
		end

		-- Set tracking indicator
		if ( GetNumQuestWatches() > 0 ) then
			QuestLogTrackTracking:SetVertexColor(0, 1.0, 0);
		else
			QuestLogTrackTracking:SetVertexColor(1.0, 0, 0);
		end

		-- If no watch lines used then hide the frame and return
		if ( watchTextIndex == 1 ) then
			QuestWatchFrame:Hide();
			return;
		else
			QuestWatchFrame:Show();
			QuestWatchFrame:SetHeight(watchTextIndex * 13);
			QuestWatchFrame:SetWidth(questWatchMaxWidth + 10);
		end

		-- Hide unused watch lines
		for i=watchTextIndex, MAX_QUESTWATCH_LINES do
			_G["QuestWatchLine"..i]:Hide();
		end

		UIParent_ManageFramePositions();
	end); -- end post-hook of QuestWatch_Update()
	
elseif (module:getGameVersion() == 3 or module:getGameVersion() == 4) then

	local dummySetText = CreateFrame("Button").SetText
	for __, btn in pairs(QuestLogListScrollFrame.buttons) do
		hooksecurefunc(btn, "SetText", function(self, text)
			if text:sub(1,1) ~= "[" then
				__, level = GetQuestLogTitle(self:GetID())
				if displayLevels and level and level > 0 then
					dummySetText(self, "[" .. level .. "]" .. text:sub(2))
				end
			else
				dummySetText(self, text)
			end
		end)
	end

elseif module:getGameVersion() == 9 then
	
	local dummySetText = CreateFrame("Frame"):CreateFontString(nil, "ARTWORK").SetText;	-- prevents an infinite loop by the hook below

	-- we want to hook each font string as they are created
	hooksecurefunc(QuestScrollFrame.titleFramePool, "resetterFunc", function(__, obj)
		if obj.ct == nil then
			obj.ct = 1
			hooksecurefunc(obj.Text, "SetText", function(fontString, text)
				local info = C_QuestLog.GetInfo(obj.questLogIndex)
				if (displayLevels and info and info.level and info.level > 0) then
					dummySetText(fontString, "[" .. info.level .. (info.suggestedGroup > 0 and "+] " or "] ") .. text)
				end
			end)
		end
	end)
	
	local info
	hooksecurefunc(QUEST_TRACKER_MODULE, "GetBlock", function(__, id)
		if type(id) == "string" then
			id = string.gsub(id, "%D+","") -- Sometimes the function is passed a string like "12345OFFER"
			id = tonumber(id)
		end
		if id then
			local questLogIndex = C_QuestLog.GetLogIndexForQuestID(id)
			if questLogIndex then
				info = C_QuestLog.GetInfo(questLogIndex)
			end
		end
	end)
	
	hooksecurefunc("QuestObjective_SetupHeader", function(block)
		if block.HeaderText and block.ct == nil then
			block.ct = 1
			hooksecurefunc(block.HeaderText, "SetText", function(fontString, text)
				if (displayLevels and info and info.level and info.level > 0) then
					dummySetText(fontString, "[" .. info.level .. (info.suggestedGroup > 0 and "+] " or "] ") .. text)
				end
				info = nil
			end)
		end
	end)
end

--------------------------------------------
-- Block trades when bank or guild bank is open

do
	local blockOption;
	local blockOriginal;
	local blockcvar = "blockTrades";

	local function restoreBlockState()
		-- Restore blocking to its original state, which could be disabled or enabled.
		if (blockOriginal) then
			SetCVar(blockcvar, blockOriginal);
			blockOriginal = nil;
		end
	end

	local function enableBlockState()
		-- Change blocking state to enabled.
		if (blockOriginal == nil) then
			-- Save the original blocking state before we change it.
			blockOriginal = GetCVar(blockcvar);
		end
		-- Blocking is now enabled.
		SetCVar(blockcvar, "1");
	end

	-- If leaving the world, or the window is being closed, then restore
	-- blocking to its original state.
	module:regEvent("PLAYER_LEAVING_WORLD", restoreBlockState);
	module:regEvent("BANKFRAME_CLOSED", restoreBlockState);
	if (GuildBankFrame_LoadUI) then
		module:regEvent("GUILDBANKFRAME_CLOSED", restoreBlockState);
	end

	-- If the bank frame has just opened, and the user wants to block while
	-- at the bank, then start blocking.
	module:regEvent("BANKFRAME_OPENED", function()
		if (blockOption) then
			enableBlockState();
		end
	end);

	-- If the guild bank frame has just opened, and the user wants to block while
	-- at the guild bank, then start blocking.
	if (GuildBankFrame_LoadUI) then
		module:regEvent("GUILDBANKFRAME_OPENED", function()
			if (blockOption) then
				enableBlockState();
			end
		end);
	end
	
	-- Configure blocking option.
	module.configureBlockTradesBank = function(block)
		blockOption = block; -- Save the option's value in a local variable
		if (blockOption) then
			-- User wants to block trades while at this window.
			-- If the frame is currently shown, then start blocking.
			if ( (BankFrame and BankFrame:IsShown()) or (GuildBankFrame and GuildBankFrame:IsShown()) ) then
				enableBlockState();
			end
		else
			-- User does not want to block trades while at this window.
			-- If we are currently blocking trades (ie. if we have the original
			-- blocking state saved), then restore to the original blocking state.
			if (blockOriginal) then
				restoreBlockState();
			end
		end
	end
end



--------------------------------------------
-- Tooltip Reanchoring

local tooltipFixedAnchor = CreateFrame("Frame", nil, UIParent);
tooltipFixedAnchor:SetSize(10,10);
tooltipFixedAnchor:SetPoint("CENTER", UIParent, "CENTER", 0, 0);
if tooltipFixedAnchor.SetIsUnrestricted then tooltipFixedAnchor:SetIsUnrestricted(true) end
tooltipFixedAnchor.texture = tooltipFixedAnchor:CreateTexture(nil, "BACKGROUND");
tooltipFixedAnchor.texture:SetAllPoints();
tooltipFixedAnchor.texture:SetColorTexture(1,1,0.8,0.5);
tooltipFixedAnchor:RegisterEvent("ADDON_LOADED");
tooltipFixedAnchor:SetScript("OnEvent",
	function (self, event, args)
		if event == "ADDON_LOADED" then
			self:UnregisterEvent("ADDON_LOADED");
			module:registerMovable("TOOLTIPANCHOR", tooltipFixedAnchor, true, 50);
		end
	end
);

tooltipFixedAnchor:SetScript("OnMouseDown",
	function(self, button)
		if (button == "LeftButton") then
			module:moveMovable("TOOLTIPANCHOR");
		elseif (button == "RightButton") then
			local anchorSetting = 1 + (module:getOption("tooltipAnchor") or 5);
			if (anchorSetting > 6) then
				anchorSetting = 1;
			end
			module:setOption("tooltipAnchor", anchorSetting);
			local direction = "NONE";
			if anchorSetting == 1 then
				direction = "TOPLEFT"
			elseif anchorSetting == 2 then
				direction = "TOPRIGHT"
			elseif anchorSetting == 3 then
				direction = "BOTTOMRIGHT"
			elseif anchorSetting == 4 then
				direction = "BOTTOMLEFT"
			elseif anchorSetting == 5 then
				direction = "TOP";
			elseif anchorSetting == 6 then
				direction = "BOTTOM"
			end
			GameTooltip:Hide();
			GameTooltip:SetOwner(tooltipFixedAnchor,"ANCHOR_" .. direction);
			GameTooltip:SetText("Left-click to drag the tooltip");
			GameTooltip:AddLine("Right-click to change the direction");
			GameTooltip:Show();
		end
	end
);
tooltipFixedAnchor:SetScript("OnMouseUp",
	function()
		module:stopMovable("TOOLTIPANCHOR");
	end
);
tooltipFixedAnchor:SetScript("OnEnter",
	function()
		local anchorSetting = module:getOption("tooltipAnchor") or 5;
		local direction = "NONE";
		if anchorSetting == 1 then
			direction = "TOPLEFT"
		elseif anchorSetting == 2 then
			direction = "TOPRIGHT"
		elseif anchorSetting == 3 then
			direction = "BOTTOMRIGHT"
		elseif anchorSetting == 4 then
			direction = "BOTTOMLEFT"
		elseif anchorSetting == 5 then
			direction = "TOP";
		elseif anchorSetting == 6 then
			direction = "BOTTOM"
		end
		GameTooltip:SetOwner(tooltipFixedAnchor,"ANCHOR_" .. direction);
		GameTooltip:SetText("Left-click to drag the tooltip");
		GameTooltip:AddLine("Right-click to change the direction");
		GameTooltip:Show();
	end
);
tooltipFixedAnchor:SetScript("OnLeave",
	function()
		GameTooltip:Hide();
	end
);


-- show the anchor when appropriate
tooltipFixedAnchor:Hide();
local function tooltip_toggleAnchor()
	if (module:getOption("tooltipAnchorUnlock") and module:getOption("tooltipRelocation") == 3) then
		tooltipFixedAnchor:Show();
	else
		tooltipFixedAnchor:Hide();
	end
end

local tooltipMouseAnchor = CreateFrame("Frame", nil, UIParent);
tooltipMouseAnchor:SetSize(0.00001, 0.00001);
tooltipMouseAnchor:SetIgnoreParentScale(true);

local mouseUnitOffset = 0;
local function updateMousePosition()
	local cx, cy = GetCursorPosition();
	if (cy) then
		tooltipMouseAnchor:SetPoint("BOTTOMLEFT", cx, cy + mouseUnitOffset);
	end
end

-- The unit health bar is not inside the tooltip frame: it hangs off one edge of
-- it -- below by default, above when CT_Core.lua's "Health bar" option is set to
-- Top.  Whichever edge it is on, it covers the cursor when the tooltip opens on
-- that same side, so shift the anchor to keep the cursor clear of it.
--
-- The offset has to be pushed to the anchor straight away: updateMousePosition()
-- has already run by the time we get here, so leaving the new value for the next
-- call would apply it one tooltip late (and in "On Mouse (stationary)" mode,
-- where there is no ticker to catch up, never correct it at all).
local function setMouseUnitOffset(tooltipIsAboveCursor)
	if (module:getOption("tooltipBarPosition") == 2) then
		mouseUnitOffset = tooltipIsAboveCursor and 0 or -10;
	else
		mouseUnitOffset = tooltipIsAboveCursor and 10 or 0;
	end
	updateMousePosition();
end

-- position the tooltip when it is not owned by something else
hooksecurefunc("GameTooltip_SetDefaultAnchor",
	function (tooltip, text, x, y, wrap)
		local option = module:getOption("tooltipRelocation");
		if (option == 2 or option == 4) then
			--on mouse (stationary) and on mouse (following)
			
			-- update the mouse anchor's position, and cause it to keep updating rapidly if option == 4
			updateMousePosition();
			if (option == 4) then
				tooltip.ctTicker = tooltip.ctTicker or C_Timer.NewTicker(0.03, updateMousePosition);
			end
			
			-- where is the mouse cursor, anyways?
			local uiScale, cx, cy = UIParent:GetEffectiveScale(), GetCursorPosition();		
			if (not uiScale or not cx or not cy) then
				return;
			end

			-- adds hooks once to each GameTooltip only (there could be several if addons use their own versions)
			if (not tooltip.ctIsHooked) then
				tooltip.ctIsHooked = true;
				tooltip:HookScript("OnShow",
					function() 
						-- This information isn't known until the tooltip has appeared.
						-- No unit means no health bar, so no offset is needed; push
						-- the correction to the anchor now rather than next time.
						if (not tooltip:GetUnit()) then
							mouseUnitOffset = 0;
							updateMousePosition();
						end
					end
				);
				tooltip:HookScript("OnHide",
					function() 
						if (tooltip.ctTicker) then
							tooltip.ctTicker:Cancel();
							tooltip.ctTicker = nil;
						end
					end
				);
			end
						
			-- anchor the tooltip itself, because it has to be done now and no later to avoid taint (if it is the GameTooltip)
			if (cx/uiScale > UIParent:GetWidth()/2) then
				if (cy/uiScale > UIParent:GetHeight()/2) then			-- mouse is in top-right quadrant
					tooltip:SetOwner(
						tooltipMouseAnchor,
						"ANCHOR_BOTTOMLEFT",
						-(module:getOption("tooltipDistance") or 0),
						-(module:getOption("tooltipDistance") or 0)
					);
					setMouseUnitOffset(false);
				else								-- mouse is in bottom-right quadrant.
					tooltip:SetOwner(
						tooltipMouseAnchor,
						"ANCHOR_TOPRIGHT",
						-(module:getOption("tooltipDistance") or 0),
						(module:getOption("tooltipDistance") or 0) 
					);
					setMouseUnitOffset(true);
				end
			else
				if (cy/uiScale > UIParent:GetHeight()/2) then			-- mouse is in top-left quadrant
					tooltip:SetOwner(
						tooltipMouseAnchor,
						"ANCHOR_BOTTOMRIGHT",
						 20 + (module:getOption("tooltipDistance") or 0),
						-20 - (module:getOption("tooltipDistance") or 0)
					);
					setMouseUnitOffset(false);
				else								-- mouse is in bottom-left quadrant
					tooltip:SetOwner(
						tooltipMouseAnchor,
						"ANCHOR_TOPLEFT",
						(module:getOption("tooltipDistance") or 0),
						(module:getOption("tooltipDistance") or 0)
					);
					setMouseUnitOffset(true);
				end
			end
		elseif (option == 3) then
			--on anchor
			local direction = "NONE";
			local anchorSetting = module:getOption("tooltipAnchor") or 5;
			if (anchorSetting == 1) then
				direction = "TOPLEFT";
			elseif (anchorSetting == 2) then
				direction = "TOPRIGHT";
			elseif (anchorSetting == 3) then
				direction = "BOTTOMRIGHT";
			elseif (anchorSetting == 4) then
				direction = "BOTTOMLEFT";
			elseif (anchorSetting == 5) then
				direction = "TOP";
			elseif (anchorSetting == 6) then
				direction = "BOTTOM";
			end	
			tooltip:SetOwner(tooltipFixedAnchor, "ANCHOR_" .. direction);
		end
	end
);



do
	-- Control whether the tooltip should fade out or disappear immediately
	
	local tooltipFadeTicker;

	local function accelerateFade()
		if (GameTooltip:GetAlpha() < 1) then
			GameTooltip:Hide();
		end
	end

	GameTooltip:HookScript("OnShow", function()
		if (module:getOption("tooltipDisableFade")) then
			tooltipFadeTicker = tooltipFadeTicker or C_Timer.NewTicker(0.1, accelerateFade);
		end
	end);
	GameTooltip:HookScript("OnHide", function()
		if (tooltipFadeTicker) then
			tooltipFadeTicker:Cancel();
			tooltipFadeTicker = nil;
		end
	end);

end
--------------------------------------------
-- Tick Mod

local tickFrame;
local tickDisplayType = 1;

local tickFormatHealth_1 = "Health: %d";
local tickFormatHealth_2 = "HP/Tick: %d";
local tickFormatHealth_3 = "HP: %d";
local tickFormatMana_1 = "Mana: %d";
local tickFormatMana_2 = "MP/Tick: %d";
local tickFormatMana_3 = "MP: %d";

local tickFrameWidth;
local tickFadeFunc, tickFading;
local lastTickHealth, lastTickMana;

local healthString, manaString

local tickFrameLocked, tickFrameLockedMessageSent;

local function fadeObject(self)
	local alpha = self.alpha;
	if ( alpha and alpha > 0.25 ) then
		alpha = alpha - 0.036;
		self.alpha = alpha;
		self:SetAlpha(alpha);
		return true;
	end
end

local fadeTicks;
function fadeTicks()
	local fadedHealth = fadeObject(healthString);
	local fadedMana = fadeObject(manaString);
	if (fadedHealth or fadedMana ) then
		tickFading = true;
		C_Timer.After(0.06, fadeTicks);
	else
		tickFading = false;
	end
end

local function updateTickDisplay(obj, diff)
	obj:SetText(format(obj.strFormat, diff));
	obj:SetAlpha(1);
	obj.alpha = 1;

	if ( tickFrameWidth ) then
		tickFrame:SetWidth(tickFrameWidth);
	end

	if (not tickFading) then
		tickFading = true;
		C_Timer.After(0.06, fadeTicks);
	end
end

local function tickFrameSkeleton()
	return "button#tl:mid:350:-200#s:90:40", {
		"backdrop#tooltip",
		"font#i:health#t:0:-8",
		"font#i:mana#b:0:8",
		["onload"] = function(self)
			self:RegisterEvent("UNIT_HEALTH");
			self:RegisterEvent("UNIT_POWER_UPDATE");
			self:SetBackdropColor(0, 0, 0, 0.75);
			module:registerMovable("TICKMOD", self, true);
		end,
		["onevent"] = function(self, event, unit, arg2)
			if ( unit == "player" ) then
				if ( event == "UNIT_HEALTH" ) then
					local health = UnitHealth("player");
					local diff = health-lastTickHealth;
					if ( diff > 0 ) then
						updateTickDisplay(healthString, diff);
					end
					lastTickHealth = health;
				elseif ( event == "UNIT_POWER_UPDATE" and arg2 == "MANA" ) then
					local mana = UnitPower("player");
					local diff = mana-lastTickMana;
					if ( diff > 0 ) then
						updateTickDisplay(manaString, diff);
					end
					lastTickMana = mana;
				end
			end
		end,
		["onenter"] = function(self)
			if (not tickFrameLocked) then
				module:displayPredefinedTooltip(self, "DRAG");
			end
		end,
		["onmousedown"] = function(self, button)
			if (tickFrameLocked) then
				if (not tickFrameLockedMessageSent) then
					print("Type /ctcore to unlock and configure the regen tracker");
					tickFrameLockedMessageSent = true;
				end
			else
				if ( button == "LeftButton" ) then
					module:moveMovable("TICKMOD");
				end
			end
		end,
		["onmouseup"] = function(self, button)
			if (not tickFrameLocked) then
				if ( button == "LeftButton" ) then
					module:stopMovable("TICKMOD");
				elseif ( button == "RightButton" ) then
					module:resetMovable("TICKMOD");
					self:ClearAllPoints();
					self:SetPoint("CENTER", UIParent);
				end
			end
		end
	};
end

local function updateTickFrameOptions()
	if ( not tickFrame ) then
		return;
	end

	-- Height
	local _, class = UnitClass("player");
	if ( UnitPowerType("player") == 0 or class == "DRUID" ) then
		tickFrame:SetHeight(40);
	else
		tickFrame:SetHeight(30);
	end

	-- Width & Format
	if ( not tickDisplayType or tickDisplayType == 1 ) then
		tickFrameWidth = 90;
		tickFrame.health.strFormat = tickFormatHealth_1;
		tickFrame.mana.strFormat = tickFormatMana_1;
	elseif ( tickDisplayType == 2 ) then
		tickFrameWidth = 100;
		tickFrame.health.strFormat = tickFormatHealth_2;
		tickFrame.mana.strFormat = tickFormatMana_2;
	elseif ( tickDisplayType == 3 ) then
		tickFrameWidth = 80;
		tickFrame.health.strFormat = tickFormatHealth_3;
		tickFrame.mana.strFormat = tickFormatMana_3;
	end
end

local function toggleTick(enable)
	if ( enable ) then
		if ( not tickFrame ) then
			tickFrame = module:getFrame(tickFrameSkeleton);
			healthString = tickFrame["health"]
			manaString = tickFrame["mana"]
		end
		tickFrame:Show();
		updateTickFrameOptions();
		lastTickHealth, lastTickMana = UnitHealth("player"), UnitPower("player");

	elseif ( tickFrame ) then
		tickFrame:Hide();
	end
end

local function setTickDisplayType(mode)
	tickDisplayType = mode;
	updateTickFrameOptions();
end

local function setTickLocked(enable)
	tickFrameLocked = enable;
end

--------------------------------------------
-- Casting Bar Timer

local displayTimers;
local castingBarFrames = { "CastingBarFrame", "PlayerCastingBarFrame", "TargetFrameSpellBar", "FocusFrameSpellBar", "CT_CastingBarFrame" };

local function castingtimer_createFS(castBarFrame)
	local countDownText = castBarFrame:CreateFontString(nil, "ARTWORK", "GameFontHighlight");
	castBarFrame.countDownText = countDownText;
	castBarFrame.ctTickerFunc = castBarFrame.ctTickerFunc or function()
		-- Fetch raw data
		local maxVal = castBarFrame.maxValue or 0;
		local curVal = castBarFrame.value or 0;

		-- We need to update
		if ( castBarFrame.casting ) then
			-- COMBAT SAFEGUARD FOR RETAIL:
			-- Vi flyttar ut matematiken och math.max till en pcall. 
			-- This forces the game engine to perform the calculation on the hidden "secret numbers"
			-- and return the result to us as a clean, sanitized text string.
			local displayTime = "0.0s";
			local success, result = pcall(function()
				local rawTime = tonumber(maxVal) or 0;
				local rawCur = tonumber(curVal) or 0;
				return format("%0.1fs", math.max(rawTime - rawCur, 0));
			end);
			
			if success and result then
				displayTime = result;
			end
			countDownText:SetText(displayTime);

		elseif ( castBarFrame.channeling ) then
			-- Same thing for channeling
			local displayTime = "0.0s";
			local success, result = pcall(function()
				local rawCur = tonumber(curVal) or 0;
				return format("%0.1fs", math.max(rawCur, 0));
			end);
			
			if success and result then
				displayTime = result;
			end
			countDownText:SetText(displayTime);
		else
			countDownText:SetText("");
		end
	end
	castBarFrame:HookScript("OnShow", function()
		if(displayTimers) then
			castBarFrame.ctTickerHandle = castBarFrame.ctTickerHandle or C_Timer.NewTicker(0.1, castBarFrame.ctTickerFunc);
		end
	end);
	castBarFrame:HookScript("OnHide", function()
		if(castBarFrame.ctTickerHandle) then
			castBarFrame.ctTickerHandle:Cancel();
			castBarFrame.ctTickerHandle = nil;
		end
	end);	
end

for i, frameName in ipairs(castingBarFrames) do
	local frame = _G[frameName];
	if (frame) then
		castingtimer_createFS(frame)
	end
end

local function castingtimer_configure(castBarFrame)
	
	local castingBarText = castBarFrame.Text
	local countDownText = castBarFrame.countDownText

	if displayTimers then

		if (not countDownText) then
			castingtimer_createFS(castBarFrame)
			countDownText = castBarFrame.countDownText
		end

		countDownText:ClearAllPoints()
		castingBarText:ClearAllPoints()
		countDownText:SetFontObject(castingBarText:GetFontObject())

		if ((castBarFrame:GetWidth() or 0) > 190) then
			-- CLASSIC look
			countDownText:SetPoint("TOPRIGHT", 0, CastingBarMixin and -12 or 3)
			castingBarText:SetPoint("TOPLEFT", 3, CastingBarMixin and -10 or 5)
			castingBarText:SetPoint("RIGHT", countDownText, "LEFT", 10, 0)
		else
			-- UNITFRAME look
			countDownText:SetPoint("TOPRIGHT", 0, CastingBarMixin and 1 or 2)
			castingBarText:SetPoint("TOPLEFT", 5, CastingBarMixin and 3 or 4)
			castingBarText:SetPoint("RIGHT", countDownText, "LEFT", 10, 0)
		end

		countDownText:Show()
	
	elseif countDownText then
	
		countDownText:Hide()

		-- See CastingBarFrame_SetLook() in CastingBarFrame.lua.
		if ((castBarFrame:GetWidth() or 0) > 190) then
			-- CLASSIC look
			castingBarText:ClearAllPoints()
			castingBarText:SetWidth(185)
			castingBarText:SetHeight(16)
			castingBarText:SetPoint("TOP", 0, CastingBarMixin and -10 or 5)	 -- WoW 10.0 vs Classic
		else
			-- UNITFRAME look
			castingBarText:ClearAllPoints()
			castingBarText:SetWidth(0)
			castingBarText:SetHeight(16)
			castingBarText:SetPoint("TOPLEFT", 0, CastingBarMixin and 3 or 4)
			castingBarText:SetPoint("TOPRIGHT", 0, CastingBarMixin and 3 or 4)
		end
		
	end
end

local function castingtimer_PlayerFrame_DetachCastBar()
	-- hooksecurefunc of PlayerFrame_DetachCastBar in PlayerFrame.lua.
	castingtimer_configure(CastingBarFrame or PlayerCastingBarFrame);
end

local function castingtimer_PlayerFrame_AttachCastBar()
	-- hooksecurefunc of PlayerFrame_AttachCastBar in PlayerFrame.lua.
	castingtimer_configure(CastingBarFrame or PlayerCastingBarFrame);
end

hooksecurefunc("PlayerFrame_DetachCastBar", castingtimer_PlayerFrame_DetachCastBar);
hooksecurefunc("PlayerFrame_AttachCastBar", castingtimer_PlayerFrame_AttachCastBar);

local function toggleCastingTimers(enable)
	displayTimers = enable;

	if enable then
		for i, frameName in ipairs(castingBarFrames) do
			local frame = _G[frameName];
			if (frame) then
				castingtimer_configure(frame);
			end
		end
	end
end

local function addCastingBarFrame(name)
	local frame = _G[name];
	if (frame) then
		tinsert(castingBarFrames,name)
		if displayTimers then
			castingtimer_configure(frame)
		end
	end
end

module.addCastingBarFrame = addCastingBarFrame;

--------------------------------------------
-- Alt+Right-Click to buy full stack

local function CT_Core_MerchantItemButton_OnModifiedClick(self, ...)
	local merchantAltClickItem = module:getOption("merchantAltClickItem") ~= false;  -- if option is nil then default to true
	if (merchantAltClickItem and IsAltKeyDown()) then
		local id = self:GetID();
		local maxStack = GetMerchantItemMaxStack(id);
		local money = GetMoney();
		local _, _, price, quantity = GetMerchantItemInfo(id);

		if ( maxStack == 1 and quantity > 1 ) then
			-- We need to check max stack count
			local _, _, _, _, _, _, _, stackCount = GetItemInfo(GetMerchantItemLink(id));
			if ( stackCount and stackCount > 1 ) then
				if (quantity == 0) then
					maxStack = 0;
				else
					maxStack = floor(stackCount/quantity);
				end
			end
		end

		if ( maxStack*price > money ) then
			if (price == 0) then
				maxStack = 0;
			else
				maxStack = floor(money/price);
			end
		end

		BuyMerchantItem(id, maxStack);
	end
end

hooksecurefunc("MerchantItemButton_OnModifiedClick", CT_Core_MerchantItemButton_OnModifiedClick);

--------------------------------------------
-- Alt Left Click to add item to auctions frame.

local function CT_Core_AddToAuctions(self, button)
	if (button == "LeftButton" and IsAltKeyDown()) then
		if (AuctionFrame:IsShown()) then
			local auctionAltClickItem = module:getOption("auctionAltClickItem");
			if (auctionAltClickItem and
				not CursorHasItem()
			) then
				if (not AuctionFrameAuctions:IsVisible()) then
					-- Switch to the "auctions" tab.
					AuctionFrameTab_OnClick(AuctionFrameTab3, 3);
				end
				-- Pickup and place item in the auction sell button.
				local bag, item = self:GetParent():GetID(), self:GetID()
				if C_Container and C_Container.PickupContainerItem then
					C_Container.PickupContainerItem(bag, item)
				end
				ClickAuctionSellItemButton(AuctionsItemButton, "LeftButton")
				AuctionsFrameAuctions_ValidateAuction()
				return true;
			end
		end
	end
	return false;
end

--------------------------------------------
-- Alt Left Click to initiate trade or add item to trade window.

local CT_Core_AddToTrade;

do
	local prepareTrade;
	local addItemToTrade;

	do
		local prepBag, prepItem, prepPlayer;
		local function clearTrade()
			prepBag, prepItem, prepPlayer = nil;
		end

		prepareTrade = function(bag, item, player) -- Local
			prepBag, prepItem, prepPlayer = bag, item, player;
			C_Timer.After(3, clearTrade);
		end

		addItemToTrade = function(bag, item)
			local slot = TradeFrame_GetAvailableSlot()
			if (slot) then
				if C_Container and C_Container.PickupContainerItem then
					C_Container.PickupContainerItem(bag, item)
				end
				ClickTradeButton(slot)
			end
		end

		module:regEvent("TRADE_SHOW", function()
			if ( prepBag and prepItem and UnitName("target") == prepPlayer ) then
				addItemToTrade(prepBag, prepItem);
			end
			clearTrade();
		end);
	end

	CT_Core_AddToTrade = function(self, button)
		if (button == "LeftButton" and IsAltKeyDown()) then
			if (TradeFrame) then
				if (not TradeFrame:IsShown()) then
					local tradeAltClickOpen = module:getOption("tradeAltClickOpen");
					if (tradeAltClickOpen and
						not CursorHasItem() and
						UnitExists("target") and
						CheckInteractDistance("target", 2) and
						UnitIsFriend("player", "target") and
						UnitIsPlayer("target")
					) then
						-- Initiate a trade and in a few seconds pickup and add the item to the trade window.
						local bag, item = self:GetParent():GetID(), self:GetID();
						InitiateTrade("target");
						prepareTrade(bag, item, UnitName("target"));
						return true;
					end
				else
					local tradeAltClickAdd = module:getOption("tradeAltClickAdd");
					if (tradeAltClickAdd and
						not CursorHasItem()
					) then
						-- Pickup and add an item to the trade window.
						local bag, item = self:GetParent():GetID(), self:GetID();
						addItemToTrade(bag, item);
						return true;
					end
				end
			end
		end
		return false;
	end
end

--------------------------------------------
-- Handle clicks on item in a container frame.
-- Currently used by CT_Core and CT_MailMod.

local cfibomcTable = {};

function CT_Core.ContainerFrameItemButton_OnModifiedClick_Register(func)
	cfibomcTable[func] = true
end

function CT_Core.ContainerFrameItemButton_OnModifiedClick_Unregister(func)
	cfibomcTable[func] = nil
end

local function CT_Core_ContainerFrameItemButton_OnModifiedClick(self, button)
	-- Test registered functions
	for func, value in pairs(cfibomcTable) do
		if func(self, button) then
			return
		end
	end
	-- Test for the Add To Trade function last, since this one
	-- doesn't require a particular frame to be open (unless you're
	-- adding to an open trade frame).
	CT_Core_AddToTrade(self, button)
end

if ContainerFrameItemButtonMixin and hooksecurefunc then
    hooksecurefunc(ContainerFrameItemButtonMixin, "OnModifiedClick", CT_Core_ContainerFrameItemButton_OnModifiedClick)
end

if AuctionFrame then
	-- before WoW 10.x
	CT_Core.ContainerFrameItemButton_OnModifiedClick_Register(CT_Core_AddToAuctions)
end

--------------------------------------------
-- Hides the gryphons if the user does not have CT_BottomBar installed
-- val is true should the gryphons be hidden, or false should they remain visible
local function hide_gryphons(val)
	if (CT_BottomBar) then return; end
	
	-- Safe handling for modern WoW (Retail / Dragonflight / The War Within)
	if MainMenuBar and MainMenuBar.EndCaps then
		if (val) then
			if MainMenuBar.EndCaps.LeftEndCap then MainMenuBar.EndCaps.LeftEndCap:Hide() end
			if MainMenuBar.EndCaps.RightEndCap then MainMenuBar.EndCaps.RightEndCap:Hide() end
		else
			if MainMenuBar.EndCaps.LeftEndCap then MainMenuBar.EndCaps.LeftEndCap:Show() end
			if MainMenuBar.EndCaps.RightEndCap then MainMenuBar.EndCaps.RightEndCap:Show() end
		end
		return;
	end

	-- Fallback for older expansions / Classic clients
	if (val) then
		if _G["MainMenuBarArtFrame"] and _G["MainMenuBarArtFrame"].LeftEndCap then
			_G["MainMenuBarArtFrame"].LeftEndCap:Hide()
			_G["MainMenuBarArtFrame"].RightEndCap:Hide()
		elseif _G["MainMenuBarLeftEndCap"] then
			_G["MainMenuBarLeftEndCap"]:Hide()
			_G["MainMenuBarRightEndCap"]:Hide()
		end
	else
		if _G["MainMenuBarArtFrame"] and _G["MainMenuBarArtFrame"].LeftEndCap then
			_G["MainMenuBarArtFrame"].LeftEndCap:Show()
			_G["MainMenuBarArtFrame"].RightEndCap:Show()
		elseif _G["MainMenuBarLeftEndCap"] then
			_G["MainMenuBarLeftEndCap"]:Show()
			_G["MainMenuBarRightEndCap"]:Show()
		end
	end
end

--------------------------------------------
-- Hide World Map Minimap Button

local function toggleWorldMap(hide)
	if ( hide ) then
		MiniMapWorldMapButton:Hide();
	else
		MiniMapWorldMapButton:Show();
	end
end

--------------------------------------------
-- Movable casting bar

local castingbar_ToggleHelper, castingbar_Update	-- defined within the code block below

if not CastingBarMixin then

	local movableCastingBar, movableCastingBarHelper, enableMovableCastingBar, unlockMovableCastingBar

	-- start by creating a helper that can be moved around
	movableCastingBarHelper = CreateFrame("StatusBar", nil, UIParent, "CastingBarFrameTemplate");
	movableCastingBarHelper:SetWidth(195);
	movableCastingBarHelper:SetHeight(13);
	movableCastingBarHelper:SetPoint("CENTER", UIParent, "CENTER", 0, 0);
	movableCastingBarHelper:SetFrameStrata("BACKGROUND");
	movableCastingBarHelper:SetScript("OnEvent", nil);
	movableCastingBarHelper:SetScript("OnUpdate", nil);
	movableCastingBarHelper:SetScript("OnShow", nil);

	function castingbar_ToggleHelper(showHelper) -- local
		unlockMovableCastingBar = showHelper
		movableCastingBarHelper:SetShown(enableMovableCastingBar and unlockMovableCastingBar)
	end

	castingbar_ToggleHelper(module:getOption("castingbarMovable"));
	-- deferred until ADDON_LOADED -- module:registerMovable("CASTINGBARHELPER",movableCastingBarHelper,true);
	movableCastingBarHelper:SetScript("OnMouseDown",
		function(self, button)
			module:moveMovable("CASTINGBARANCHOR2")
		end
	);
	movableCastingBarHelper:SetScript("OnMouseUp",
		function(self, button)
			module:stopMovable("CASTINGBARANCHOR2")
		end
	);


	-- create the actual bar and attach it to the helper's current position
	local movableCastingBar = CreateFrame("StatusBar", "CT_CastingBarFrame", UIParent, "CastingBarFrameTemplate");
	movableCastingBar:SetPoint("CENTER", movableCastingBarHelper);
	movableCastingBar:SetWidth(195);
	movableCastingBar:SetHeight(13);
	movableCastingBar:Hide();
	movableCastingBar:SetFrameStrata("HIGH");

	local movableCastingBarIsLoaded = nil;

	local frameIsAttached = nil;
	function castingbar_Update(enable)
		if (not movableCastingBarIsLoaded) then
			return;
		end
		if (enable and not frameIsAttached) then
			if CastingBarFrame_OnLoad then
				-- prior to WoW 10.x
				CastingBarFrame_OnLoad(movableCastingBar, "player", true, false)
				CastingBarFrame_OnLoad(CastingBarFrame, nil, true, false)
			else
				-- WoW 10.x
				PlayerCastingBarFrame.OnLoad(movableCastingBar, "player", true, false)
				PlayerCastingBarFrame.showCastbar = false --:OnLoad(nil, true, false)
			end
		else
			if CastingBarFrame_OnLoad then
				-- prior to WoW 10.x
				CastingBarFrame_OnLoad(movableCastingBar, nil, true, false)
				CastingBarFrame_OnLoad(CastingBarFrame, "player", true, false)
			else
				-- WoW 10.x
				movableCastingBar.showCastbar = false
				PlayerCastingBarFrame.showCastbar = true   --:OnLoad("player", true, false)
			end
		end
		enableMovableCastingBar = enable
		movableCastingBarHelper:SetShown(enableMovableCastingBar and unlockMovableCastingBar)
	end

	movableCastingBar:RegisterEvent("ADDON_LOADED")
	movableCastingBar:HookScript("OnEvent",
		function(self, event, ...)
			if (event == "ADDON_LOADED" and not movableCastingBarIsLoaded) then
				module:registerMovable("CASTINGBARANCHOR2",movableCastingBarHelper,true);
				movableCastingBar.Icon:Hide();
				movableCastingBarIsLoaded = true;
				castingbar_Update(module:getOption("castingbarEnabled"))
			end
		end	
	);

	local function castingbar_PlayerFrame_DetachCastBar()
		frameIsAttached = nil;
		castingbar_Update(module:getOption("castingbarEnabled"))  -- use our bar IF APPROPRIATE
	end

	local function castingbar_PlayerFrame_AttachCastBar()
		frameIsAttached = true;
		castingbar_Update(false); -- no matter what, stop using our bar
	end

	hooksecurefunc("PlayerFrame_DetachCastBar", castingbar_PlayerFrame_DetachCastBar);
	hooksecurefunc("PlayerFrame_AttachCastBar", castingbar_PlayerFrame_AttachCastBar);

end

--------------------------------------------
-- Movable LossOfControlFrame

local movableLoC_UpdateVisibility, movableLoC_UpdatePosition, movableLoC_UpdateDragging

if (LossOfControlFrame) then

	-- STEP 1: Create a helper that can be moved around
	-- STEP 2: Create a mock background that will appear only when dragging the frame
	-- STEP 3: Attach the LossOfControlFrame and hook its OnShow/Hide to avoid duplicating the mock background
	-- STEP 4: Configure functions to implement setting changes

	local isMovable;
	local isDragging;

	-- STEP 1:
	
	local movableFrame = CreateFrame("Frame", nil, UIParent)
	movableFrame:SetSize(256, 112)
	movableFrame:SetPoint("CENTER")
	if movableFrame.SetIsUnrestricted then movableFrame:SetIsUnrestricted(true) end	
	movableFrame:SetClampedToScreen(true)
	module:regEvent("PLAYER_LOGIN", function()
		module:registerMovable("movableLossOfControlFrame", movableFrame, true)
	end)
	movableFrame:SetScript("OnMouseDown", function()
		module:moveMovable("movableLossOfControlFrame")
	end)
	movableFrame:SetScript("OnMouseUp", function()
		module:stopMovable("movableLossOfControlFrame")
	end)
	movableFrame:EnableMouse(false)	-- the previous OnMouseDown/OnMouseUp will automatically enable it; but we only want it to respond when necessary
	
	-- STEP 2:
	
	movableFrame:DisableDrawLayer("BACKGROUND")	-- only enabled when required
	
	movableFrame.blackBg = movableFrame:CreateTexture(nil, "BACKGROUND")
	movableFrame.blackBg:SetSize(256, 58)
	movableFrame.blackBg:SetPoint("CENTER")
	movableFrame.blackBg:SetVertexColor(1.0, 1.0, 1.0, 0.6)
	movableFrame.blackBg:SetTexture("Interface\\Cooldown\\LoC-ShadowBG")
	
	movableFrame.RedLineTop = movableFrame:CreateTexture(nil, "BACKGROUND")
	movableFrame.RedLineTop:SetSize(236, 27)
	movableFrame.RedLineTop:SetPoint("TOP")
	movableFrame.RedLineTop:SetTexture("Interface\\Cooldown\\Loc-RedLine")
	
	movableFrame.RedLineBottom = movableFrame:CreateTexture(nil, "BACKGROUND")
	movableFrame.RedLineBottom:SetSize(236, 27)
	movableFrame.RedLineBottom:SetPoint("BOTTOM")
	movableFrame.RedLineBottom:SetTexture("Interface\\Cooldown\\Loc-RedLine")
	movableFrame.RedLineBottom:SetTexCoord(0, 1, 1, 0)
	
	-- STEP 3:
	
	LossOfControlFrame:SetParent(movableFrame)
	LossOfControlFrame:HookScript("OnHide", function()
		if (isMovable and isDragging) then
			movableFrame:EnableDrawLayer("BACKGROUND")
		end
	end)
	LossOfControlFrame:HookScript("OnShow", function()
		movableFrame:DisableDrawLayer("BACKGROUND")
	end)

	-- STEP 4:

	function movableLoC_UpdateVisibility(show)
		movableFrame:SetShown(show ~= false)
	end
	
	function movableLoC_UpdatePosition(enable)
		if (enable) then
			isMovable = true
			LossOfControlFrame:SetPoint("CENTER", movableFrame)
			if (isDragging) then
				movableFrame:EnableMouse(true)
				if (not LossOfControlFrame:IsShown()) then
					movableFrame:EnableDrawLayer("BACKGROUND")
				end
			end
		elseif (isMovable) then
			isMovable = false
			LossOfControlFrame:SetPoint("CENTER", UIParent)
			movableFrame:EnableMouse(false)
			movableFrame:DisableDrawLayer("BACKGROUND")
		end
	end
	
	function movableLoC_UpdateDragging(drag)
		if (drag) then
			isDragging = true
			if (isMovable) then
				movableFrame:EnableMouse(true)
				if (not LossOfControlFrame:IsShown()) then
					movableFrame:EnableDrawLayer("BACKGROUND")
				end
			end
		elseif (isDragging) then
			isDragging = false
			movableFrame:EnableMouse(false)
			movableFrame:DisableDrawLayer("BACKGROUND")
		end
	end
end

--------------------------------------------
-- Open/close bags
do
	-- As of WoW 4.1:
	--
	-- NUM_BAG_FRAMES          4
	-- NUM_CONTAINER_FRAMES   13
	-- NUM_BAG_SLOTS           4
	-- NUM_BANKBAGSLOTS        7
	--
	-- 0 == Backpack
	-- 1 == Bag 1 (1st bag to the left of backpack)
	-- 2 == Bag 2 (2nd bag to the left of backpack)
	-- 3 == Bag 3 (3rd bag to the left of backpack)
	-- 4 == Bag 4 (4th bag to the left of backpack)
	-- 5 == Bank bag 1
	-- 6 == Bank bag 2
	-- 7 == Bank bag 3
	-- 8 == Bank bag 4
	-- 9 == Bank bag 5
	-- 10 == Bank bag 6
	-- 11 == Bank bag 7
	--
	-- FrameXML/ContainerFrame.lua
	--	OpenAllBags(frame)
	--		- If at least one of first 5 bags (bag 0 == backpack, bags 1 to 4) is open, then do nothing. return.
	--		- If frame specified and frame name is not already saved then save frame name.
	--		- Call OpenBackPack()
	--		- Open bags 1 to 4.
	-- 	CloseAllBags(frame)
	--		- If frame specified and frame name == saved frame name then close bags 0 to 4. return.
	--		- If frame specified and frame name != saved frame name then do nothing. return.
	--		- If frame not specified then close bags 0 to 4.
	--
	-- AddOns/Blizzard_AuctionUI
	--	Does not open or close any bags.
	--
	-- AddOns/Blizzard_GuildBankUI
	--	Does not open or close any bags.
	--
	-- FrameXML/BankFrame.lua
	--	BankFrame_OnShow(self)
	--		- Calls OpenAllBags(self)
	--	BankFrame_OnHide(self)
	--		- Calls CloseAllBags(self)
	--		- Calls CloseBankBagFrames()
	--	CloseBankBagFrames()
	--		- Calls CloseBag(i) for each bank bag slot.
	--
	-- FrameXML/MerchantFrame.lua
	--	MerchantFrame_OnShow(self)
	--		- Calls OpenAllBags(self)
	--	MerchantFrame_OnHide(self)
	--		- Calls CloseAllBags(self)
	--
	-- FrameXML/TradeFrame.lua
	--	Does not open or close any bags.

	local events = {
		["BANKFRAME_OPENED"]      = {openAll = "bankOpenBags", backpack = "bankOpenBackpack", nobags = "bankOpenNoBags", bank = "bankOpenBankBags"},
		["BANKFRAME_CLOSED"]      = {close = "bankCloseBags"},

		["GUILDBANKFRAME_OPENED"] = GuildBankFrame_LoadUI and {openAll = "gbankOpenBags", backpack = "gbankOpenBackpack", nobags = "gbankOpenNoBags"},
		["GUILDBANKFRAME_CLOSED"] = GuildBankFrame_LoadUI and {close = "gbankCloseBags"},

		["MERCHANT_SHOW"]         = {openAll = "merchantOpenBags", backpack = "merchantOpenBackpack", nobags = "merchantOpenNoBags"},
		["MERCHANT_CLOSED"]       = {close = "merchantCloseBags"},

		["AUCTION_HOUSE_SHOW"]    = {openAll = "auctionOpenBags", backpack = "auctionOpenBackpack", nobags = "auctionOpenNoBags"},
		["AUCTION_HOUSE_CLOSED"]  = {close = "auctionCloseBags"},

		["TRADE_SHOW"]            = {openAll = "tradeOpenBags", backpack = "tradeOpenBackpack", nobags = "tradeOpenNoBags"},
		["TRADE_CLOSED"]          = {close = "tradeCloseBags"},

		["VOID_STORAGE_OPEN"]     = VoidStorageFrame_LoadUI and {openAll = "voidOpenBags", backpack = "voidOpenBackpack", nobags = "voidOpenNoBags"},
		["VOID_STORAGE_CLOSE"]    = VoidStorageFrame_LoadUI and {close = "voidCloseBags"},

		--["OBLITERUM_FORGE_SHOW"]     = ObliterumForgeFrame_LoadUI and {openAll = "obliterumOpenBags", backpack = "obliterumOpenBackpack", nobags = "obliterumOpenNoBags"},
		--["OBLITERUM_FORGE_CLOSE"]    = ObliterumForgeFrame_LoadUI and {close = "obliterumCloseBags"},
		
		--["SCRAPPING_MACHINE_SHOW"]     = ScrappingMachineFrame_LoadUI and {openAll = "scrappingOpenBags", backpack = "scrappingOpenBackpack", nobags = "scrappingOpenNoBags"},
		--["SCRAPPING_MACHINE_CLOSE"]    = ScrappingMachineFrame_LoadUI and {close = "scrappingCloseBags"},

	};

	-- Retail 12.1.7 made it unsafe for an addon to OPEN bags. 12.1.7 added a new FIRST line to
	-- ContainerFrameItemButtonMixin:OnClick --
	--     if self:IsExtended() and InputUtil.IsGamepadUIEnabled() then
	-- where IsExtended() reads self.isExtended, which is written by SetIsExtended <- UpdateExtended <-
	-- Initialize. Opening a bag initializes its buttons, so an addon-initiated OpenBackpack() or
	-- OpenAllBags() has Initialize run inside our tainted execution and writes isExtended tainted. From
	-- then on EVERY click on those buttons reads a tainted value before anything else, and the game
	-- refuses the protected UseContainerItem: right-clicking the item silently does nothing, with no
	-- Lua error, until a /reload. Blizzard guards bagID via SetAttribute("bagid"); isExtended has no
	-- such guard. Before 12.1.7 OnClick did not read it, which is why this code was fine for years.
	--
	-- Measured in game on 12.1.7 with issecurevariable(button, "isExtended"), one call per /reload:
	--     CloseAllBags()  -> buttons stay clean   (closing initializes nothing)
	--     OpenBackpack()  -> isExtended tainted
	--     OpenAllBags()   -> isExtended tainted
	-- securecall() does NOT help (it stops taint leaving the callee, not entering it), and the taint
	-- does not heal when the player closes and reopens the bags by hand.
	--
	-- So where that write path exists, skip the two opening calls and keep everything else. Keyed on the
	-- mixin method that writes isExtended rather than on a client version, so Classic -- and Forever,
	-- should it lack the method -- keep working untouched. Tested with a bag replacement addon
	-- (Baganator) DISABLED: those never run Blizzard's OnClick, so they hide this entirely.
	--
	-- Note this test is deliberately conservative, NOT self-healing. Blizzard fixed this very bug once
	-- before -- WoWUIBugs #310, "OpenAllBags() taints all bag contents", closed as fixed in 10.2.7 by
	-- making SetBagID assign through an attribute instead of writing a field on the button -- and 12.1.7
	-- reintroduced it through a new unguarded field. If they guard isExtended the same way, UpdateExtended
	-- will most likely still exist, so this stays false and the opening stays disabled until someone
	-- deliberately revisits it. That is the right default: there is more than one unguarded field in this
	-- area (MelloUI hit the same failure through BankFrame.BankPanel.bankType), so "the write path is
	-- gone" is a far safer signal than "the field we know about got guarded".
	local function bagOpeningTaintsItemUse()
		return type(ContainerFrameItemButtonMixin) == "table"
			and type(ContainerFrameItemButtonMixin.UpdateExtended) == "function";
	end

	local function onEvent(event)
		local data = events[event];

		if (
			module:getOption("disableBagAutomation")
			or C_CVar.GetCVarBool("combinedBags")
			or not data
		) then
			return;
		end
		
		
		if (data.openAll) then
			-- This is an open event.
			local openAllBags = module:getOption(data.openAll) ~= false
			local openBackpack = data.backpack and module:getOption(data.backpack)
			local openNoBags = data.nobags and module:getOption(data.nobags)
			local openBankBags = data.bank and module:getOption(data.bank) ~= false
			local cannotOpenBags = bagOpeningTaintsItemUse();

			if (cannotOpenBags) then
				-- See bagOpeningTaintsItemUse() above: opening bags from here would break
				-- right-click-to-use on those bag slots for the rest of the session.
				--
				-- Only the "open no bags" choice still works, and it works BY closing: the game opens
				-- the bags itself when a merchant or bank window is shown, and CloseAllBags() is
				-- taint-free. The "open all bags" and "open backpack" choices are skipped entirely --
				-- closing the player's bags and then not opening anything would be worse than leaving
				-- them alone, so the preparatory CloseAllBags() below is skipped with them.
				if (openNoBags) then
					-- Deferred by one frame on purpose, because this has to close bags that the GAME
					-- opens itself when the merchant/bank window is shown, and the order of that
					-- relative to this event handler is not something we control. Running on the next
					-- frame is correct either way: if the game opens the bags after us, an immediate
					-- CloseAllBags() here would close nothing and they would end up open anyway; if it
					-- opens them before us, closing a frame later is equally fine. (Verified working
					-- on retail 12.1.7; which ordering actually applies was not pinned down.)
					-- Safe to defer because CloseAllBags() does not taint the bag buttons -- measured
					-- on 12.1.7, it initializes nothing, so it never writes isExtended.
					C_Timer.After(0, function() CloseAllBags(); end);
				end
			elseif (openAllBags or openBackpack or openNoBags) then
				-- First, close all bags.
				-- This also ensures that no bags are open if we need to call OpenAllBags()
				-- since that function will do nothing if at least one bag is already open.
				CloseAllBags();
				if (openBackpack) then
					-- Open just the backpack
					OpenBackpack();
				elseif (openAllBags) then
					-- Open all bags
					OpenAllBags();
				end
			end

			-- Midnight (12.1.0) removed NUM_BANKBAGSLOTS (and the per-bank-bag model) with the reworked
			-- tabbed bank, so guard the legacy loop: run it where the constants exist (e.g. Classic),
			-- and skip it otherwise -- the modern bank UI shows its own contents.
			-- OpenBag() opens bags, so it carries the same 12.1.7 taint risk as OpenAllBags(); the
			-- constants guard already keeps this off modern retail, but gate it explicitly too.
			if (openBankBags and not cannotOpenBags and BACKPACK_CONTAINER and ITEM_INVENTORY_BANK_BAG_OFFSET and NUM_BANKBAGSLOTS) then
				-- Open all bank bags.
				-- The game closes these when the bank closes.
				for i = BACKPACK_CONTAINER+ITEM_INVENTORY_BANK_BAG_OFFSET+1, BACKPACK_CONTAINER+ITEM_INVENTORY_BANK_BAG_OFFSET+NUM_BANKBAGSLOTS, 1 do
				--for i = NUM_BAG_FRAMES + 1, NUM_CONTAINER_FRAMES, 1 do
					OpenBag(i);
				end
			end
		else
			-- This is a close event.
			if (data.close and module:getOption(data.close) ~= false) then
				-- Close all bags.
				CloseAllBags();
			end
		end
	end

	for event, data in pairs(events) do
		-- register all events, or just the ones that are in WoW Classic
		module:regEvent(event, onEvent);
	end
end

local function uncheckBagOption(optName)
	local value = false;
	module:setOption(optName, value, CT_SKIP_UPDATE_FUNC);
	if (type(module.frame) == "table") then
		local cb = module.frame.bagAutomationCollapsible[optName];
		cb:SetChecked(value);
	end
end

local function setBagOption(value, optName)
	if (not value) then
		return;
	end

	-- Bank
	if (optName == "bankOpenNoBags") then
		uncheckBagOption("bankOpenBackpack");
		uncheckBagOption("bankOpenBags");

	elseif (optName == "bankOpenBackpack") then
		uncheckBagOption("bankOpenNoBags");
		uncheckBagOption("bankOpenBags");

	elseif (optName == "bankOpenBags") then
		uncheckBagOption("bankOpenNoBags");
		uncheckBagOption("bankOpenBackpack");

	-- Guild bank
	elseif (optName == "gbankOpenNoBags") then
		uncheckBagOption("gbankOpenBackpack");
		uncheckBagOption("gbankOpenBags");

	elseif (optName == "gbankOpenBackpack") then
		uncheckBagOption("gbankOpenNoBags");
		uncheckBagOption("gbankOpenBags");

	elseif (optName == "gbankOpenBags") then
		uncheckBagOption("gbankOpenNoBags");
		uncheckBagOption("gbankOpenBackpack");

	-- Merchant
	elseif (optName == "merchantOpenNoBags") then
		uncheckBagOption("merchantOpenBackpack");
		uncheckBagOption("merchantOpenBags");

	elseif (optName == "merchantOpenBackpack") then
		uncheckBagOption("merchantOpenNoBags");
		uncheckBagOption("merchantOpenBags");

	elseif (optName == "merchantOpenBags") then
		uncheckBagOption("merchantOpenNoBags");
		uncheckBagOption("merchantOpenBackpack");

	-- Trade
	elseif (optName == "tradeOpenNoBags") then
		uncheckBagOption("tradeOpenBackpack");
		uncheckBagOption("tradeOpenBags");

	elseif (optName == "tradeOpenBackpack") then
		uncheckBagOption("tradeOpenNoBags");
		uncheckBagOption("tradeOpenBags");

	elseif (optName == "tradeOpenBags") then
		uncheckBagOption("tradeOpenNoBags");
		uncheckBagOption("tradeOpenBackpack");

	-- Auction
	elseif (optName == "auctionOpenNoBags") then
		uncheckBagOption("auctionOpenBackpack");
		uncheckBagOption("auctionOpenBags");

	elseif (optName == "auctionOpenBackpack") then
		uncheckBagOption("auctionOpenNoBags");
		uncheckBagOption("auctionOpenBags");

	elseif (optName == "auctionOpenBags") then
		uncheckBagOption("auctionOpenBackpack");
		uncheckBagOption("auctionOpenNoBags");

	-- Void
	elseif (optName == "voidOpenNoBags") then
		uncheckBagOption("voidOpenBackpack");
		uncheckBagOption("voidOpenBags");

	elseif (optName == "voidOpenBackpack") then
		uncheckBagOption("voidOpenNoBags");
		uncheckBagOption("voidOpenBags");

	elseif (optName == "voidOpenBags") then
		uncheckBagOption("voidOpenNoBags");
		uncheckBagOption("voidOpenBackpack");

	-- Obliterum
	elseif (optName == "obliterumOpenNoBags") then
		uncheckBagOption("obliterumOpenBackpack");
		uncheckBagOption("obliterumOpenBags");

	elseif (optName == "obliterumOpenBackpack") then
		uncheckBagOption("obliterumOpenNoBags");
		uncheckBagOption("obliterumOpenBags");

	elseif (optName == "obliterumOpenBags") then
		uncheckBagOption("obliterumOpenNoBags");
		uncheckBagOption("obliterumOpenBackpack");
		
	-- Scrapping Machine
	elseif (optName == "scrappingOpenNoBags") then
		uncheckBagOption("scrappingOpenBackpack");
		uncheckBagOption("scrappingOpenBags");

	elseif (optName == "scrappingOpenBackpack") then
		uncheckBagOption("scrappingOpenNoBags");
		uncheckBagOption("scrappingOpenBags");

	elseif (optName == "scrappingOpenBags") then
		uncheckBagOption("scrappingOpenNoBags");
		uncheckBagOption("scrappingOpenBackpack");
	end
end

--~ if ContainerFrameMixin then
--~ 	-- To prevent taint in WoW 10.0.0
--~ 	
--~ 	-- Remove ContainerFrameItemButtonMixin:SetBagID() before it ever gets called, but only when the user is not combining bags
--~ 	module:regEvent("PLAYER_LOGIN", function()
--~ 		if not (module:getOption("disableBagAutomation") or C_CVar.GetCVarBool("combinedBags")) then
--~ 			for i=1, NUM_CONTAINER_FRAMES do
--~ 				for j=1, 36 do
--~ 					local frame = _G["ContainerFrame"..i.."Item"..j]
--~ 					if frame then
--~ 						frame.SetBagID = nop
--~ 					end
--~ 				end
--~ 			end
--~ 		end
--~ 	end)
--~ 	
--~ 	-- Encouraging the user to reload the UI after turning combined bags on and off.
--~ 	local needButton = true
--~ 	EventRegistry:RegisterFrameEventAndCallback("USE_COMBINED_BAGS_CHANGED", function()
--~ 		if needButton then
--~ 			needButton = false
--~ 			local btn = CreateFrame("Button", nil, SettingsPanel, "SecureActionButtonTemplate, UIPanelButtonTemplate")
--~ 			btn:RegisterForClicks("AnyDown", "AnyUp")
--~ 			btn:SetAttribute("type", "macro")
--~ 			btn:SetAttribute("macrotext", "/reload")
--~ 			btn:SetSize(SettingsPanel.CloseButton:GetSize())
--~ 			btn:SetPoint("RIGHT", SettingsPanel.CloseButton, "LEFT", -5, 0)
--~ 			btn:SetText(RELOADUI)
--~ 			btn.tooltipText = "CT_Core: Reload required for addon compatibility"
--~ 		end
--~ 	end)
--~ end
	
--------------------------------------------
-- Block duel requests

local duelsBlocked;

local function duelRequested(event, player)
	if (duelsBlocked) then
		if (module:getOption("blockDuelsMessage")) then
			print(format("Blocked duel request from %s.", tostring(player or UNKNOWN)));
		end
		CancelDuel();
		StaticPopup_Hide("DUEL_REQUESTED");
	end
end

module:regEvent("DUEL_REQUESTED", duelRequested);

local function configureDuelBlockOption(value)
	if (value) then
		duelsBlocked = true;
		UIParent:UnregisterEvent("DUEL_REQUESTED");
	else
		if (duelsBlocked) then
			duelsBlocked = false;
			UIParent:RegisterEvent("DUEL_REQUESTED");
		end
	end
end

--------------------------------------------
-- Objectives window

if not EditModeManagerFrame then

	-- prior to WoW 10.x

	local initDone;
	local watchFrame;
	local playerLoggedIn;
	local resizedWidth;
	local resizedHeight;
	local hookedFunctions;
	local isResizing;
	local isEnabled;
	local anchorTopLeft;

	local frameSetPoint;
	local frameSetParent;
	local frameClearAllPoints;
	local frameSetAllPoints;

	-- Blizzard values (refer to WatchFrame.lua)
	local blizzard_ExpandedWidth1 = 204;

	local blizzard_ExpandedWidth2 = 306;

	-- Space on left and right sides of the game's WatchFrame (between us and them)
	local spacingLeft1 = 31; -- when showing objectives (need room for objective button)
	local spacingLeft2 = 7;  -- when not showing objectives

	-- Size of our frame when collapsed
	local collapsedHeight = 27;
	local collapsedWidth = 0 + 7;

	-- Local copies of option values
	local opt_watchframeEnabled;
	local opt_watchframeLocked;
	local opt_watchframeShowBorder;
	local opt_watchframeBackground;
	local opt_watchframeClamped;
	local opt_watchframeChangeWidth;
	local opt_watchframeScale;
	local opt_watchframeAddMinimizeButton;

	-- set to true when the player presses a custom minimize button in classic (mimicking retail functionality)
	local classicIsMinimized = false;

	local function getBlizzardExpandedWidth()
		local width;
		if (module:getGameVersion() >= 8) then
			width = 235;
		else
			width = 195.4;
		end
		return width;
	end

	local function getInnerWidth(ignoreChangeOption)
		local width;
		if (not opt_watchframeChangeWidth or ignoreChangeOption) then
			width = getBlizzardExpandedWidth();
		else
			width = resizedWidth;
			if (WatchFrame.showObjectives) then
				width = width - spacingLeft1;
			else
				width = width - spacingLeft2;
			end
		end
		return width;
	end

	local function getOuterWidth()
		local width;
		if (not opt_watchframeChangeWidth) then
			width = getInnerWidth();
			if (WatchFrame.showObjectives) then
				width = width + spacingLeft1;
			else
				width = width + spacingLeft2;
			end
		else
			width = resizedWidth;
		end
		return width;
	end

	local function updateClamping()
		if (opt_watchframeShowBorder) then
			-- Clear the insets so that border can touch edge of screen.
			watchFrame:SetClampRectInsets(0, 0, 0, 0);
		else
			-- Change insets so that borderless window can be dragged right to the edge of the screen.
			watchFrame:SetClampRectInsets(5, -5, -5, 5);
		end
		watchFrame:SetClampedToScreen(opt_watchframeClamped);
		WatchFrame:SetClampedToScreen(false);
	end

	local function updateBorder()
		-- Should call udpateClamping() after calling this.
		local alpha;
		if (opt_watchframeShowBorder) then
			alpha = 1;
		else
			alpha = 0;
		end
		watchFrame:SetBackdropBorderColor(1, 1, 1, alpha);
	end

	local function updateBackground()
		watchFrame:SetBackdropColor(unpack(opt_watchframeBackground));
	end

	local function updateLocked()
		-- Show/hide the resize button
		if (opt_watchframeLocked) then
			watchFrame.resizeBL:Hide();
			watchFrame.resizeBR:Hide();
		else
			if ( WatchFrame.collapsed and WatchFrame.userCollapsed ) then
				watchFrame.resizeBL:Hide();
				watchFrame.resizeBR:Hide();
			else
				watchFrame.resizeBL:Show();
				watchFrame.resizeBR:Show();
			end
		end
		watchFrame:EnableMouse(not opt_watchframeLocked);
	end
	
	local function updateScale()
		-- make the font bigger or smaller
		if (opt_watchframeEnabled and opt_watchframeScale) then
			watchFrame:SetScale(opt_watchframeScale / 100);
		else
			watchFrame:SetScale(1);
		end
	end
		
	local function updateVisibility()
		-- Show our watchFrame if there is at least one thing being tracked (which is the case
		-- when the WatchFrameHeader is shown.
		-- Also show our watchFrame if at least one auto quest pop up frame is shown, even if
		-- there are no objectives being tracked. These pop up frames have a height of 82.
		if ((not opt_watchframeAddMinimizeButton or not classicIsMinimized) and (WatchFrame:IsShown() or ((GetNumAutoQuestPopUps and GetNumAutoQuestPopUps()) or 0) > 0)) then	-- nil check because there are no auto-popups in Classic
			watchFrame:Show();
		else
			-- Blizzard hid their WatchFrame so hide ours also; or the player pressed a custom minimize button on classic (mimicking retail functionality)
			watchFrame:Hide();
		end
	end
				
	local function watchFrame_Update()
		if (opt_watchframeEnabled) then
			local width, height;
			local bwidth;

			frameSetParent(WatchFrame, CT_WatchFrame);
			frameClearAllPoints(WatchFrame);
			frameSetPoint(WatchFrame, "TOPRIGHT", CT_WatchFrame, "TOPRIGHT", 0, 0);
			frameSetPoint(WatchFrame, "BOTTOMRIGHT", CT_WatchFrame, "BOTTOMRIGHT", 0, 0);

			if (WatchFrame.collapsed) then
				if (isResizing) then
					width = resizedWidth;
					height = resizedHeight;
					bwidth = getInnerWidth();
				else
					if ( WatchFrame.collapsed and not WatchFrame.userCollapsed ) then
						width = getOuterWidth();
						height = resizedHeight;
						bwidth = getInnerWidth();
					else
						width = collapsedWidth;
						height = collapsedHeight;
						bwidth = WATCHFRAME_COLLAPSEDWIDTH;
					end
				end
			else
				width = getOuterWidth();
				height = resizedHeight;
				bwidth = getInnerWidth();
			end

			WatchFrame:SetWidth(bwidth);

			watchFrame:SetWidth(width);
			watchFrame:SetHeight(height);

			if (CT_Core_MinimizeWatchFrameButton) then
				if (opt_watchframeAddMinimizeButton) then
					CT_Core_MinimizeWatchFrameButton:Show();	-- adds a custom minimize button on classic only, mimicking retail behaviour
				else
					CT_Core_MinimizeWatchFrameButton:Hide();
				end
			end

			updateVisibility();
			updateBackground();
			updateBorder();
			updateClamping();
			updateLocked();
			updateScale();
		end
	end

	local function resizeUpdate(self, elapsed)
		-- OnUpdate routine called while resizing
		self.time = ( self.time or 0 ) - elapsed;
		if ( self.time > 0 ) then
			return;
		else
			self.time = 0.02;
		end

		local height, width;
		local x, y = GetCursorPosition();

		local xvalue, yvalue;
		if (self.scale == 0) then
			xvalue = 0;
			yvalue = 0;
		else
			xvalue = x / self.scale;
			yvalue = y / self.scale;
		end
		if (anchorTopLeft) then
			width = xvalue - self.left + self.xoff;  -- when using a bottom right resize button
		else
			width = self.right - xvalue + self.xoff;  -- when using a bottom left resize button
		end
		height = self.top - yvalue + self.yoff;

		local minHeight = collapsedHeight;
		local minWidth = collapsedWidth;

		if (WatchFrame.showObjectives) then
			minWidth = minWidth + 20;
		end

		if (opt_watchframeChangeWidth) then
			if (width < minWidth) then
				width = minWidth;
			end
		else
			width = getOuterWidth();
		end

		if ( height < minHeight ) then
			height = minHeight;
		end

		resizedWidth = width;
		resizedHeight = height;

		watchFrame_Update();
	end

	local function startResizing(self)
		-- Begin resizing the frame
		if (isResizing) then
			return;
		end

		local x, y = GetCursorPosition();
		local scale = UIParent:GetScale();

		if (anchorTopLeft) then
			self.left = self.parent:GetLeft();  -- when using a bottom right resize button
		else
			self.right = self.parent:GetRight();  -- when using a bottom left resize button
		end
		self.centerX, self.centerY = self.parent:GetCenter();
		self.top = self.parent:GetTop();
		self.bottom = self.parent:GetBottom();

		local xvalue, yvalue;
		if (scale == 0) then
			xvalue = 0;
			yvalue = 0;
		else
			xvalue = x / scale;
			yvalue = y / scale;
		end
		self.yoff = yvalue - self.parent:GetBottom();
		if (anchorTopLeft) then
			self.xoff = self.parent:GetRight() - xvalue;  -- when using a bottom right resize button
		else
			self.xoff = xvalue - self.parent:GetLeft();  -- when using a bottom left resize button
		end

		self.scale = scale;
		self:SetScript("OnUpdate", resizeUpdate);
		self.background:SetVertexColor(1, 1, 1);

		resizedWidth = self.parent:GetWidth();
		resizedHeight = self.parent:GetHeight();

		isResizing = 1;

		GameTooltip:Hide();
	end

	local function stopResizing(self)
		-- Stop resizing the frame
		if (not isResizing) then
			return;
		end

		resizeUpdate(self, 1);

		local height = self.parent:GetHeight();
		local width = self.parent:GetWidth();

		module:setOption("watchWidth", width);
		module:setOption("watchHeight", height);

		resizedWidth = width;
		resizedHeight = height;

		self.center = nil;
		self.scale = nil;
		self:SetScript("OnUpdate", nil);
		self.background:SetVertexColor(1, 0.82, 0);

		if ( self:IsMouseOver() ) then
			self:GetScript("OnEnter")(self);
		else
			self:GetScript("OnLeave")(self);
		end

		isResizing = nil;

		watchFrame_Update();
	end

	local function hookStuff()
		if (hookedFunctions) then
			return;
		end

		hooksecurefunc(WatchFrame, "SetPoint", function(frame, ...)
			if (opt_watchframeEnabled) then
				watchFrame_Update();
			end
		end);

		hooksecurefunc(WatchFrame, "SetAllPoints", function(frame, ...)
			if (opt_watchframeEnabled) then
				watchFrame_Update();
			end
		end);

		hookedFunctions = true;
	end

	local function updateEnabled()
		if (opt_watchframeEnabled) then
			-- Enable our frame
			isEnabled = true;
			hookStuff();
			watchFrame_Update();
		else
			if (isEnabled) then
				watchFrame:Hide();
				if (CT_Core_MinimizeWatchFrameButton) then
					CT_Core_MinimizeWatchFrameButton:Hide();	-- hides the custom minimize button on classic only
				end
				-- Restore Blizzard's WatchFrame
				if (module:getGameVersion() >= 3) then
					WatchFrame:SetWidth(getBlizzardExpandedWidth());
				else
					QuestWatch_Update();
				end
				frameSetParent(WatchFrame, UIParent);
				WatchFrame:ClearAllPoints();
				WatchFrame:SetPoint("TOPRIGHT", MiniMapCluster, "BOTTOMRIGHT", ((MultiBarRight:IsShown() and -52) and MultiBarLeft:IsShown() and -95) or 0);	-- this is probably not even required because of UIParent_ManageFramePositions()
				WatchFrame:SetClampedToScreen(true);
				UIParent_ManageFramePositions();
			end
		end
	end

	local pointText = {"BOTTOMLEFT", "BOTTOMRIGHT", "TOPLEFT", "TOPRIGHT", "LEFT"};

	local function anchorOurFrame(topLeft, noSave)
	
		-- Set the anchor point of our frame
		local frame = CT_WatchFrame;
		local oldScale = frame:GetScale() or 1;
		local xOffset, yOffset;
		local anchorX, anchorY, anchorP;
		local relativeP;
		local centerX, centerY = UIParent:GetCenter();

		anchorTopLeft = topLeft;

		if (topLeft) then
			-- Anchor the top left corner of our frame to UIParent
			anchorY = frame:GetTop() or 0;
			anchorP = 3;  -- TOPLEFT
			anchorX = frame:GetLeft() or 0;
		else
			-- Anchor the top right corner of our frame to UIParent
			anchorY = frame:GetTop() or 0;
			anchorP = 4;  -- TOPRIGHT
			anchorX = frame:GetRight() or 0;
		end

		local centervalue, uiparentvalue;

		if (oldScale == 0) then
			centervalue = 0;
			uiparentvalue = 0;
		else
			centervalue = centerY / oldScale;
			uiparentvalue = UIParent:GetTop() / oldScale;
		end
		if (anchorY <= centervalue) then
			yOffset = anchorY;
			relativeP = 1;
		else
			yOffset = anchorY - uiparentvalue;
			relativeP = 3;
		end

		if (oldScale == 0) then
			centervalue = 0;
			uiparentvalue = 0;
		else
			centervalue = centerX / oldScale;
			uiparentvalue = UIParent:GetRight() / oldScale;
		end
		if (anchorX <= centervalue) then
			xOffset = anchorX;
		else
			xOffset = anchorX - uiparentvalue;
			relativeP = relativeP + 1;
		end
		
		frame:ClearAllPoints();
		frame:SetPoint(pointText[anchorP], "UIParent", pointText[relativeP], xOffset, yOffset);
		if (not noSave) then
			-- setting the scale to 1 during the save is a hack to change how CT_Library behaves
			frame:SetScale(1);
			module:stopMovable("WATCHFRAME");  -- stops moving and saves the current anchor point; except when noSave flag is set which only happens when starting up the game
			frame:SetScale((module:getOption("CTCore_WatchFrameScale") or 100)/100);
		end
	end

	module.resetWatchFramePosition = function()
		if (not opt_watchframeEnabled) then
			return;
		end
		local width = watchFrame:GetWidth() or frameWidth;
		local height = watchFrame:GetHeight() or frameHeight;
		module:resetMovable("WATCHFRAME");
		watchFrame:ClearAllPoints();
		watchFrame:SetPoint("TOPRIGHT", UIParent, "CENTER", width/2, height/2);
		anchorOurFrame();  -- change the anchor point and save it
	end;

	-- Create the frame
	local function watchFrameSkeleton()
		return "frame#r:0:75#st:LOW", {
			"backdrop#tooltip",

			["button#s:16:16#i:resizeBL#bl"] = {
				"texture#s:18:18#br:0:5#i:background#n:CT_Core_QuestFrame_resizeBL#Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up",
				["onenter"] = function(self)
					if ( isResizing ) then return; end
					if (module:getOption("watchframeShowTooltip") ~= false) then
						module:displayPredefinedTooltip(self, "RESIZE");
					end
					self.background:SetTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight");
					self.background:SetVertexColor(1,1,1);
				end,
				["onleave"] = function(self)
					if ( isResizing ) then return; end
					self.background:SetTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up");
					self.background:SetVertexColor(1,1,1);
				end,
				["onload"] = function(self)
					self:SetFrameLevel(self:GetFrameLevel() + 2);
					SetClampedTextureRotation(self.background, 90);
					self.background:SetVertexColor(1,1,1);
				end,
				["onmousedown"] = function(self)
					anchorOurFrame(false, true);
					startResizing(self);
					self.background:SetTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down");
					self.background:SetVertexColor(1,1,1);
				end,
				["onmouseup"] = function(self)
					stopResizing(self);
					anchorOurFrame(false);
					self.background:SetTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up");
					self.background:SetVertexColor(1,1,1);
				end,
			},

			["button#s:16:16#i:resizeBR#br"] = {
				"texture#s:18:18#br:-5:5#i:background#Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up",
				["onenter"] = function(self)
					if ( isResizing ) then return; end
					if (module:getOption("watchframeShowTooltip") ~= false) then
						module:displayPredefinedTooltip(self, "RESIZE");
					end
					self.background:SetTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight");
					self.background:SetVertexColor(1,1,1);
				end,
				["onleave"] = function(self)
					if ( isResizing ) then return; end
					self.background:SetVertexColor(1, 1, 1);
					self.background:SetTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up");
					self.background:SetVertexColor(1,1,1);
				end,
				["onload"] = function(self)
					self:SetFrameLevel(self:GetFrameLevel() + 2);
					self.background:SetVertexColor(1, 1, 1);
				end,
				["onmousedown"] = function(self)
					anchorOurFrame(true, true);
					startResizing(self);
					self.background:SetVertexColor(1, 1, 1);
					self.background:SetTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down");
				end,
				["onmouseup"] = function(self)
					stopResizing(self);
					anchorOurFrame(false);
					self.background:SetVertexColor(1, 1, 1);
					self.background:SetTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up");
				end,
			},

			["onload"] = function(self)
				if (WatchFrame == QuestWatchFrame) then	-- classic
					module:getFrame(
					{
						["button#s:16:16#n:CT_Core_MinimizeWatchFrameButton#tl:tr:CT_WatchFrame"] = 
						{
							["onload"] = function(button)
								button:SetNormalTexture("Interface\\Buttons\\UI-Panel-QuestHideButton");
								button:GetNormalTexture():SetTexCoord(0.0, 0.5, 0.5, 1.0);
								button:SetPushedTexture("Interface\\Buttons\\UI-Panel-QuestHideButton");
								button:GetPushedTexture():SetTexCoord(0.5, 1.0, 0.5, 1.0);
								button:SetHighlightTexture("Interface\\Buttons\\UI-Panel-MinimizeButton-Highlight");
								button:GetHighlightTexture():SetBlendMode("ADD");
								button:SetDisabledTexture("Interface\\Buttons\\UI-Panel-QuestHideButton-disabled");
								button:Hide();
								button.fs = button:CreateFontString(nil, "BACKGROUND", "GameFontNormalSmall");
								button.fs:SetPoint("RIGHT", button, "LEFT", -2, 0);
								button.fs:SetText(OBJECTIVES_TRACKER_LABEL);
								button.fs:Hide();
							end;
							["onclick"] = function(button)
								if (CT_WatchFrame:IsShown()) then
									classicIsMinimized = true;
									button:GetNormalTexture():SetTexCoord(0.0, 0.5, 0.0, 0.5);
									button:GetPushedTexture():SetTexCoord(0.5, 1.0, 0.0, 0.5);
									button.fs:Show();
								else
									classicIsMinimized = false;
									button:GetNormalTexture():SetTexCoord(0.0, 0.5, 0.5, 1.0);
									button:GetPushedTexture():SetTexCoord(0.5, 1.0, 0.5, 1.0);
									button.fs:Hide();
								end
								updateVisibility();
								PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON);
							end
						},
					},
					UIParent);
				end
			end,

			["onenter"] = function(self)
				if ( isResizing ) then return; end
				if (module:getOption("watchframeShowTooltip") ~= false) then
					module:displayTooltip(self, "Left-click to drag.");
				end
			end,

			["onmousedown"] = function(self, button)
				if ( button == "LeftButton" ) then
					module:moveMovable("WATCHFRAME");
					GameTooltip:Hide();
				end
			end,

			["onmouseup"] = function(self, button)
				if ( button == "LeftButton" ) then
					self:StopMovingOrSizing();  -- Stops moving and lets the game assign an anchor point
					anchorOurFrame();  -- Change the anchor point and save it
					if ( self:IsMouseOver() ) then
						self:GetScript("OnEnter")(self);
					else
						self:GetScript("OnLeave")(self);
					end
				end
			end,

			["onevent"] = function(self, event)
				if (event == "PLAYER_ENTERING_WORLD") then
					playerLoggedIn = 1;
					-- We've delayed the enabling of the options until PLAYER_LOGIN time
					-- to allow enough time for the UIParent scale to be set by Blizzard,
					-- since it will be needed in anchorOurFrame(). If the scale isn't set
					-- then we will have problems restoring the saved frame position properly.
					opt_watchframeEnabled = module:getOption("watchframeEnabled");
					if (opt_watchframeEnabled) then
						module.watchframeInit();
					end
					updateEnabled();
				end
			end,
		};
	end

	watchFrame = module:getFrame(watchFrameSkeleton, nil, "CT_WatchFrame");
	module.watchFrame = watchFrame;

	opt_watchframeBackground = {0, 0, 0, 0};
	watchFrame:SetBackdropColor(unpack(opt_watchframeBackground));

	-- Save methods to be used when we position the WatchFrame.
	-- This prevents other addons from trying to block repositioning
	-- of the frame via hooks to :SetPoint().
	frameSetPoint = watchFrame.SetPoint;
	frameSetParent = watchFrame.SetParent;
	frameClearAllPoints = watchFrame.ClearAllPoints;
	frameSetAllPoints = watchFrame.SetAllPoints;

	watchFrame:RegisterEvent("PLAYER_LOGIN");
	watchFrame:RegisterEvent("PLAYER_ENTERING_WORLD");

	-- Initialize
	module.watchframeInit = function()
		if (initDone) then
			return;
		end
		initDone = true;

		local top = WatchFrame:GetTop();
		local bottom = WatchFrame:GetBottom();
		local left = WatchFrame:GetLeft();
		local right = WatchFrame:GetRight();
		local scale = WatchFrame:GetEffectiveScale();

		resizedWidth = module:getOption("watchWidth");
		if (not resizedWidth or not opt_watchframeChangeWidth) then
			resizedWidth = getOuterWidth();
			if (not resizedWidth) then
				if (GetCVar("watchFrameWidth") == "1") then
					resizedWidth = 306;
				else
					resizedWidth = 204;
				end
			end
		end

		resizedHeight = module:getOption("watchHeight");
		if (not resizedHeight) then
			if (top and bot) then
				resizedHeight = top - bot;
			end
			if (not resizedHeight or resizedHeight < 50) then
				resizedHeight = 400;
			end
		end

		-- Position the frame before we make the frame movable.
		watchFrame:ClearAllPoints();
		watchFrame:SetPoint("TOPRIGHT", UIParent, "BOTTOMLEFT", right or UIParent:GetRight(), top or UIParent:GetTop());
		watchFrame:SetWidth(resizedWidth);
		watchFrame:SetHeight(resizedHeight);
		watchFrame:Show();

		-- Make frame movable.
		module:registerMovable("WATCHFRAME", watchFrame, true);
		
		-- Ensure our frame is anchored using a top right anchor point.
		anchorOurFrame(false, true);

		resizedWidth = watchFrame:GetWidth();
		resizedHeight = watchFrame:GetHeight();
	end

	-- Option functions
	module.watchframeEnabled = function(value)
		if (not playerLoggedIn) then
			return;
		else
			-- User clicked checkbox
			opt_watchframeEnabled = value;
			if (opt_watchframeEnabled) then
				module.watchframeInit();
			end
			updateEnabled();
		end
	end

	module.watchframeLocked = function(value)
		-- When unlocked, user can drag and resize the frame.
		opt_watchframeLocked = (value ~= false);
		if (not opt_watchframeEnabled) then
			return;
		end
		updateLocked();
	end

	module.watchframeShowBorder = function(value)
		-- Show/hide the frame's border
		opt_watchframeShowBorder = value;
		if (not opt_watchframeEnabled) then
			return;
		end
		updateBorder();
	end

	module.watchframeClamped = function(value)
		-- Allow or prevent user dragging frame off screen.
		opt_watchframeClamped = (value ~= false);
		if (not opt_watchframeEnabled) then
			return;
		end
		updateClamping();
		updateBorder();
	end

	module.watchframeBackground = function(value)
		if (not value) then
			value = {0, 0, 0, 0};
		end
		opt_watchframeBackground = value;
		if (not opt_watchframeEnabled) then
			return;
		end
		updateBackground();
	end

	module.watchframeChangeWidth = function(value)
		local oldValue = opt_watchframeChangeWidth;
		opt_watchframeChangeWidth = value;
		if (not opt_watchframeEnabled) then
			return;
		end
		watchFrame_Update();
	end
	
	module.watchframeChangeScale = function(value)
		if (not value) then
			value = 100
		end
		opt_watchframeScale = value;
		-- do this even when not enabled!
		updateScale();
	end
	
	module.watchframeAddMinimizeButton = function(value)
		opt_watchframeAddMinimizeButton = (value ~= false);
		if (not opt_watchframeEnabled) then
			return;
		end
		watchFrame_Update();
	end
else

	-- Midnight / modern Retail: CT_Core owns a replacement objectives tracker.
	-- Blizzard's ObjectiveTrackerFrame remains untouched internally, but is hidden.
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
	local modernTrackerRows = {};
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

	local function getQuestInfo(index)
		if not C_QuestLog or not C_QuestLog.GetInfo then return nil end
		local info = C_QuestLog.GetInfo(index);
		if info and not info.isHeader and info.questID then return info end
	end

	local updateModernTracker;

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

	local function isPublicValue(value)
		return not (issecretvalue and issecretvalue(value));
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
			local index = C_QuestLog and C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(questID);
			if isPublicValue(index) and type(index) == "number" and index > 0 then pcall(SelectQuestLogEntry, index); end
		end
		setNativeTrackedQuest(questID);
	end

	modernSelection.isAcceptedQuestInLog = function(questID)
		if not C_QuestLog then return false end
		if type(C_QuestLog.GetLogIndexForQuestID) == "function" then
			local ok, index = pcall(C_QuestLog.GetLogIndexForQuestID, questID);
			if ok and isPublicValue(index) and type(index) == "number" then
				return index > 0;
			end
		end
		if type(C_QuestLog.GetNumQuestLogEntries) == "function" and type(C_QuestLog.GetInfo) == "function" then
			local ok, count = pcall(C_QuestLog.GetNumQuestLogEntries);
			if ok and isPublicValue(count) and type(count) == "number" then
				for index = 1, count do
					local infoOK, info = pcall(C_QuestLog.GetInfo, index);
					if infoOK and type(info) == "table" and isPublicValue(info.questID)
						and info.questID == questID and not info.isHeader then return true; end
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

	local function syncModernTrackedQuest()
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
		if not ok or not isPublicValue(color) or type(color) ~= "table" then return nil end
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
		-- Keep the preference on the tracker for Skinner's load-order handoff.
		frame.ctTrackerHideBorder = hideModernTrackerBorder;
		-- Defer frame styling until combat ends (the tracker refreshes on regen).
		if isModernCombatActive() then return end
		if frame.ctSkinnerBackdropActive then
			if frame.ctSkinnerApplyBorder then frame.ctSkinnerApplyBorder(); end
		else
			frame:SetBackdropBorderColor(0.45, 0.45, 0.45, hideModernTrackerBorder and 0 or 0.9);
		end
	end

	local function applyModernTrackerBackdrop()
		local frame = modernTracker;
		local texture = frame and frame.backgroundTexture;
		if not texture then return end
		applyModernTrackerBorder();
		-- Skinner's native skin frame replaces the tracker background only.
		-- Keep the CT preferences saved but never repaint over an active skin.
		if frame.ctSkinnerBackdropActive then
			texture:Hide();
			if frame.ctSkinnerApplyBackdrop then frame.ctSkinnerApplyBackdrop(); end
			return;
		end
		local path, useSolidColor, r, g, b = "Interface\\Buttons\\WHITE8X8", true;
		if module.resolveModernTrackerBackground then
			path, useSolidColor, r, g, b = module.resolveModernTrackerBackground(modernTrackerBackgroundName);
		end
		-- Fall back safely if the saved shared-media provider is not loaded.
		if not path then
			path, useSolidColor = "Interface\\Buttons\\WHITE8X8", true;
		end
		if frame.ctTrackerBackgroundPath ~= path then
			if type(path) == "string" and texture.SetAtlas and C_Texture and C_Texture.GetAtlasInfo and C_Texture.GetAtlasInfo(path) then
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
		trackerToggle:SetText("−");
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
			local numEntries = C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetNumQuestLogEntries() or 0;
			for questIndex = 1, numEntries do
				local info = getQuestInfo(questIndex);
				if info and info.questID then
					modernQuestCollapsed[info.questID] = collapse;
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
			itemSyncElapsed = itemSyncElapsed + elapsed;
			if itemSyncElapsed >= 0.05 then
				itemSyncElapsed = 0;
				if hideTrackerInCombat or #questItemRows > 0 then syncQuestItemButtons(); end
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
		-- Let Skinner know when the entire tracker is ready, including when
		-- CT_Core is loaded later or the tracker is created on demand.
		if type(_G.CT_Core_SkinnerTrackerReady) == "function" then
			_G.CT_Core_SkinnerTrackerReady(frame);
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

	local function addTrackerText(parent, text, y, font, r, g, b, leftInset, rightInset, pointSize)
		local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall");
		fs:SetPoint("TOPLEFT", parent, "TOPLEFT", 2 + (leftInset or 0), -y);
		fs:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -4 - (rightInset or 0), -y);
		fs:SetJustifyH("LEFT");
		fs:SetJustifyV("TOP");
		fs:SetWordWrap(true);
		module.setTrackerFontSize(fs, pointSize);
		fs:SetText(text or "");
		if r then fs:SetTextColor(r, g, b); end
		return fs;
	end

	-- Some objectives have no usable numeric progress (e.g. speak to an NPC).
	-- Reject missing, restricted, non-finite, or negative counts before
	-- performing arithmetic or adding them to the objective label.
	local function validObjectiveCount(value)
		return isPublicValue(value) and type(value) == "number" and value >= 0 and value < math.huge;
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
		return isProgressBarType(objective.type) or isProgressBarType(objective.objectiveType);
	end

	local function trackerObjectiveText(objective)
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
		local marker = parent:CreateFontString(nil, "OVERLAY", objectiveFont);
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
		table.insert(modernTrackerRows, marker);
		table.insert(modernTrackerRows, line);
		local padding = module._modernQuestTextPadding;
		return math.max(14, markerOffset + markerHeight + padding, textOffset + line:GetStringHeight() + padding);
	end

	-- Map APIs may be unavailable while loading, zoning, or in a restricted
	-- combat context. Read them defensively and never sort secret values.
	local function trackerAPIValue(func, ...)
		if type(func) ~= "function" then return nil end
		local ok, result = pcall(func, ...);
		if ok and isPublicValue(result) then return result end
	end

	local function trackerMapID(value)
		if isPublicValue(value) and type(value) == "number" and value > 0 and value < math.huge then return value end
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
					if type(questID) == "number" and questID > 0 then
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
				elseif isPublicValue(info.questID) and info.questID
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
		table.insert(modernTrackerRows, fs);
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
			if type(objective) == "table" and isPublicValue(objective) and isProgressBarObjective(objective) then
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
							if isPublicValue(objective) and type(objective) == "table" and isProgressBarObjective(objective) then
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

	-- Render one quest in its own closure. Apart from keeping the refresh
	-- routine smaller, this is required by WoW's 60-upvalue limit (the
	-- quest callbacks, styling and progress logic capture many locals).
	local function renderModernTrackerQuest(frame, entry, y, playerLevel)
		local index, info = entry.index, entry.info;
		local name = info.title or ("Quest " .. tostring(info.questID));
		if displayLevels then
			local questLevel, difficultyLevel = getModernQuestLevels(info);
			if questLevel then
				local levelLabel = "[" .. questLevel .. "]";
				local difficultyColor = getModernQuestDifficultyCode(difficultyLevel, playerLevel);
				if difficultyColor then levelLabel = difficultyColor .. levelLabel .. "|r"; end
				name = levelLabel .. " " .. name;
			end
		end
		local objectives = C_QuestLog.GetQuestObjectives and C_QuestLog.GetQuestObjectives(info.questID);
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
		local questButton = CreateFrame("Button", nil, frame.content);
		questButton:SetPoint("TOPLEFT", frame.content, "TOPLEFT", titleLeftInset, -y);
		questButton:SetPoint("TOPRIGHT", frame.content, "TOPRIGHT", -4 - titleRightInset, -y);
		questButton:SetHeight(18);
		questButton:SetHitRectInsets(0, 0, 0, 0);
		questButton:RegisterForClicks("LeftButtonUp", "RightButtonUp");
		local disclosure;
		if showModernQuestDisclosure then
			disclosure = CreateFrame("Button", nil, questButton);
			disclosure:SetSize(18, 18);
			disclosure:SetPoint("TOPLEFT", questButton, "TOPLEFT", 0, 0);
			local disclosureText = disclosure:CreateFontString(nil, "OVERLAY", "GameFontNormal");
			disclosureText:SetAllPoints();
			disclosureText:SetJustifyH("CENTER");
			disclosureText:SetText(modernQuestCollapsed[info.questID] and "+" or "−");
			disclosure:SetScript("OnClick", function()
				modernQuestCollapsed[info.questID] = not modernQuestCollapsed[info.questID];
				updateModernTracker();
			end);
		end
		-- Reserve the same compact arrow column for every quest so
		-- titles never jump or re-wrap when the active quest changes.
		-- Quest item insets and the disclosure button stay independent.
		local arrowOffset = disclosure and (disclosure:GetWidth() + QUEST_TRACK_ARROW_GAP) or 2;
		questButton.ctTrackerArrowOffset = arrowOffset;
		modernQuestTitleRows[info.questID] = questButton;
		local header = questButton:CreateFontString(nil, "OVERLAY", "GameFontNormal");
		header:SetPoint("TOPLEFT", questButton, "TOPLEFT", arrowOffset + QUEST_TRACK_ARROW_SIZE + QUEST_TRACK_ARROW_GAP, 0);
		header:SetPoint("TOPRIGHT", questButton, "TOPRIGHT", -2, 0);
		header:SetJustifyH("LEFT");
		header:SetJustifyV("TOP");
		header:SetWordWrap(true);
		module.setTrackerFontSize(header, module._modernQuestTitleTextSize);
		header:SetText(name);
		header:SetTextColor(1, 0.82, 0);
		local headerHeight = math.max(itemBesideTitle and QUEST_ITEM_SIZE or 18, header:GetStringHeight() + 1);
		questButton:SetHeight(headerHeight);
		local questID = info.questID;
		questButton:SetScript("OnClick", function(self, button)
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
			if not showModernQuestControlTooltip then return end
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
		table.insert(modernTrackerRows, questButton);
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
			frame.trackerToggle:SetText(modernTrackerCollapsed and "+" or "−");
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
		-- before discarding them and attach it to the newly built title.
		frame.activeQuestArrow:Hide();
		frame.activeQuestArrow:ClearAllPoints();
		modernTrackedQuestButton = nil;
		wipe(modernQuestTitleRows);
		for i = 1, #modernTrackerRows do
			modernTrackerRows[i]:Hide();
			if modernTrackerRows[i].SetParent then modernTrackerRows[i]:SetParent(nil); end;
		end
		wipe(modernTrackerRows);
		for _, bar in ipairs(modernProgressBars) do bar:Hide(); end
		modernProgressBarCount = 0;
		for _, visual in ipairs(questItemVisuals) do visual:Hide(); end
		wipe(questItemRows);
		hideQuestItemButtons();

		local y = 2;
		local numEntries = C_QuestLog and C_QuestLog.GetNumQuestLogEntries and C_QuestLog.GetNumQuestLogEntries() or 0;
		local watchedQuestIDs = getTrackerWatchedQuestIDs();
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
			table.insert(modernTrackerRows, empty);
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

	refreshModernTracker = updateModernTracker;

	local function updateModernCombatVisibility()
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
			if not enabled then modernZonePin = nil; wipe(modernSelection); end
			updateModernTracker();
		end
	end
	module.watchframeAutoTrackNewestAcceptedQuest = function(value)
		autoTrackMostRecentAcceptedQuest = value == true;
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
		modernSelection.processPendingAutoTrackQuest(elapsed);
		if pinModernTrackedQuest and modernTracker and not modernTracker:IsVisible() and not questItemInCombat() then
			hiddenTrackingElapsed = hiddenTrackingElapsed + elapsed;
			if hiddenTrackingElapsed >= 0.15 then hiddenTrackingElapsed = 0; syncModernTrackedQuest(); end
		else hiddenTrackingElapsed = 0; end
	end);
	modernTrackerEvents:RegisterEvent("PLAYER_LOGIN");
	modernTrackerEvents:RegisterEvent("PLAYER_ENTERING_WORLD");
	modernTrackerEvents:RegisterEvent("ZONE_CHANGED");
	modernTrackerEvents:RegisterEvent("ZONE_CHANGED_NEW_AREA");
	modernTrackerEvents:RegisterEvent("ZONE_CHANGED_INDOORS");
	modernTrackerEvents:RegisterEvent("PLAYER_LEVEL_UP");
	modernTrackerEvents:RegisterEvent("ADDON_LOADED");
	modernTrackerEvents:RegisterEvent("QUEST_LOG_UPDATE");
	modernTrackerEvents:RegisterEvent("QUEST_WATCH_LIST_CHANGED");
	modernTrackerEvents:RegisterEvent("QUEST_ACCEPTED");
	modernTrackerEvents:RegisterEvent("QUEST_REMOVED");
	modernTrackerEvents:RegisterEvent("BAG_UPDATE_DELAYED");
		modernTrackerEvents:RegisterEvent("PLAYER_REGEN_DISABLED");
	modernTrackerEvents:RegisterEvent("PLAYER_REGEN_ENABLED");
	modernTrackerEvents:SetScript("OnEvent", function(self, event, addonName, watchAdded)
		if event == "ADDON_LOADED" and addonName ~= "Blizzard_ObjectiveTracker" then return end
		if event == "QUEST_ACCEPTED" then autoTrackAcceptedQuest(addonName); end
		if event == "QUEST_LOG_UPDATE" and modernSelection.pendingAutoTrackQuestID then
			modernSelection.pendingAutoTrackElapsed = 0.20;
			modernSelection.processPendingAutoTrackQuest(0);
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
end

--------------------------------------------
-- Movable alternate power bar

local powerbaraltAnchorFrame;
local powerbaraltEnabled;
local powerbaraltMovable;
local powerbaraltShowAnchor;

local powerbaralt__createAnchorFrame;

local powerbaralt_toggleStatus, powerbaralt_toggleMovable, powerbaralt_toggleAnchor;	-- defined within the conditional chunk below

if PlayerPowerBarAlt and not EncounterBar then
	
	-- this is now essentially permanently disabled; PlayerPowerBarAlt was introduced in WoW 4.0 and then became part of the movable EncounterBar in WoW 10.0
	
	local function powerbaralt_reanchor()
		PlayerPowerBarAlt:ClearAllPoints();
		PlayerPowerBarAlt:SetPoint("CENTER", powerbaraltAnchorFrame, "CENTER", 0, 0);
	end

	local function powerbaralt_resetPosition()
		local self = powerbaraltAnchorFrame;
		self:ClearAllPoints();
		self:SetPoint("BOTTOM", UIParent, "BOTTOM", 0, 150);
	end

	module.powerbaralt_resetPosition = powerbaralt_resetPosition;

	local function powerbaralt_updateAnchorVisibility()
		local self = powerbaraltAnchorFrame;
		if (not self) then
			powerbaralt__createAnchorFrame();
			self = powerbaraltAnchorFrame;
		end
		if (powerbaraltEnabled and powerbaraltMovable) then
			if (PlayerPowerBarAlt:IsShown()) then
				self:Hide();
			else
				if (powerbaraltShowAnchor) then
					self:Show();
				else
					self:Hide();
				end
			end
		else
			self:Hide();
		end
	end

	local function powerbaralt_isModifiedButton()
		local modifier = module:getOption("powerbaraltModifier") or 1;
		local alt = IsAltKeyDown();
		local control = IsControlKeyDown();
		local shift = IsShiftKeyDown();

		if (modifier == 1) then
			return not alt and not control and not shift;
		elseif (modifier == 2 and alt) then
			return not control and not shift;
		elseif (modifier == 3 and control) then
			return not alt and not shift;
		elseif (modifier == 4 and shift) then
			return not alt and not control;
		else
			return false;
		end
	end

	local function powerbaralt_onMouseDown(self, button)
		if (powerbaraltEnabled and powerbaraltMovable) then
			if ( button == "LeftButton" and powerbaralt_isModifiedButton() ) then
				module:moveMovable(self.movable);
			end
		end
	end

	local function powerbaralt_onMouseUp(self, button)
		if (powerbaraltEnabled and powerbaraltMovable) then
			if ( button == "LeftButton" ) then
				module:stopMovable(self.movable);
			elseif ( button == "RightButton" and powerbaralt_isModifiedButton() ) then
				powerbaralt_resetPosition();
				module:stopMovable(self.movable);
			end
		end
	end

	local function powerbaralt_UIParent_ManageFramePositions()
		if (powerbaraltEnabled) then
			powerbaralt_reanchor();
		end
	end

	local function powerbaralt_onEvent(self, event, arg1, ...)
		if (event == "PLAYER_LOGIN") then
			PlayerPowerBarAlt:HookScript("OnMouseDown",
				function(self, button)
					powerbaralt_onMouseDown(powerbaraltAnchorFrame, button);
				end
			);
			PlayerPowerBarAlt:HookScript("OnMouseUp",
				function(self, button)
					powerbaralt_onMouseUp(powerbaraltAnchorFrame, button);
				end
			);
			PlayerPowerBarAlt:HookScript("OnShow",
				function(self)
					powerbaralt_updateAnchorVisibility();
				end
			);
			PlayerPowerBarAlt:HookScript("OnHide",
				function(self)
					powerbaralt_updateAnchorVisibility();
				end
			);

			-- UIParent_ManageFramePositions was removed from modern clients (absent on WoW Forever); only
			-- hook and call it where it exists.
			if (type(UIParent_ManageFramePositions) == "function") then
				hooksecurefunc("UIParent_ManageFramePositions", powerbaralt_UIParent_ManageFramePositions);
				-- By now GetCVar("uiScale") has a value, so if Blizzard_CombatLog is already loaded
				-- then it won't cause an error when it tries to multiply by the uiScale.
				UIParent_ManageFramePositions();
			end
		end
	end
	
	local function powerbaralt_onEnter(self)
		module:displayPredefinedTooltip(self, "DRAG")
	end

	local function powerbaralt_createAnchorFrame()
		local movable = "PowerBarAltAnchor";

		local self = CreateFrame("Button", "CT_Core_PlayerPowerBarAltAnchorFrame", UIParent);

		powerbaraltAnchorFrame = self;

		self:SetWidth(110);
		self:SetHeight(32);
		powerbaralt_resetPosition();

		local fs = self:CreateFontString(nil, "OVERLAY", "GameFontHighlight");
		fs:SetWidth(self:GetWidth());
		fs:SetHeight(self:GetHeight());
		fs:SetPoint("TOPLEFT", self, "TOPLEFT", 0, 0);
		fs:Show();
		fs:SetText("Alternate Power\nBar anchor");

		local tex = self:CreateTexture(nil, "ARTWORK");
		self.tex = tex;
		tex:SetPoint("TOPLEFT", self);
		tex:SetPoint("BOTTOMRIGHT", self);
		tex:Show();
		tex:SetTexture("Interface\\Tooltips\\UI-Tooltip-Background");
		tex:SetVertexColor(0.7, 0.7, 0.7, 0.8);

		self:SetScript("OnMouseDown", powerbaralt_onMouseDown)
		self:SetScript("OnMouseUp", powerbaralt_onMouseUp)
		self:SetScript("OnEvent", powerbaralt_onEvent)
		self:SetScript("OnEnter", powerbaralt_onEnter)

		module:registerMovable(movable, self, true);
		self.movable = movable;

		self:RegisterEvent("PLAYER_LOGIN");
		self:Hide();
	end

	powerbaralt__createAnchorFrame = powerbaralt_createAnchorFrame;

	function powerbaralt_toggleStatus(enable)	-- local
		-- Use custom bar position
		powerbaraltEnabled = enable;
		powerbaralt_updateAnchorVisibility();
		if (powerbaraltEnabled) then
			powerbaralt_reanchor();
		else
			-- When entering the world for the FIRST time after starting the game, GetCVar("uiScale")
			-- returns nil when CT_Core loads (ie. at ADDON_LOADED event time). The game hasn't had
			-- time to update the setting yet. This is also the case for GetCVarBool("scriptErrors").
			--
			-- When the Blizzard_CombatLog addon gets loaded, it hooks the FCF_DockUpdate function
			-- which gets called by the UIParent_ManageFramePositions function in UIParent.lua.
			--
			-- If there is an addon that loads before CT_Core and causes the Blizzard_CombatLog addon
			-- to load, then we want to avoid calling UIParent_ManageFramePositions while GetCVar("uiScale")
			-- is nil. If we do call it when the uiScale is nil, then the Blizzard_CombatLog code will cause an error
			-- when it gets to the Blizzard_CombatLog_AdjustCombatLogHeight() function in Blizzard_CombatLog.lua.
			-- That code tries to multiply by GetCVar("uiScale"), and since it is still nil then there will
			-- be an error.
			--
			-- Blizzard's code won't display the error (see BasicControls.xml) because GetCVarBool("scriptErrors")
			-- is still nil when CT_Core loads. The user won't see the error unless they have an addon that loads
			-- before CT_Core and traps and displays errors.
			--
			-- To avoid this error we will only call UIParent_ManageFramePositions() when the uiScale has
			-- a value. This is the place in this addon where UIParent_ManageFramePositions() may get called
			-- at ADDON_LOADED time by CT_Libary (during the "init" options step).

			PlayerPowerBarAlt:ClearAllPoints();
			if (GetCVar("uiScale") and UIParent_ManageFramePositions) then	-- removed on modern clients (WoW Forever)
				UIParent_ManageFramePositions();
			end
		end
	end

	function powerbaralt_toggleMovable(movable)	-- local
		-- Unlock bar
		powerbaraltMovable = movable;
		powerbaralt_updateAnchorVisibility();
	end

	function powerbaralt_toggleAnchor(show)		-- local
		-- Show anchor when bar is hidden
		powerbaraltShowAnchor = show;
		powerbaralt_updateAnchorVisibility();
	end
end


--------------------------------------------
-- Camera Max Distance (classic only)


if InterfaceOptionsCameraPanelMaxDistanceSlider then
	
	-- bugfix so the CVar doesn't get reduced to 2.0 when the Interface Options initialize
	local slider = InterfaceOptionsCameraPanelMaxDistanceSlider
	if slider then
		oldFunc = slider.SetMinMaxValues
		function slider:SetMinMaxValues(minVal, maxVal)
			oldFunc(slider, minVal, max(maxVal, 2.6)) 
		end
	end

	-- restoring max distance after playing with addons disabled
	local function fixCameraOnAddonLoaded()
		local ctCameraDistance = module:getOption("cameraDistanceMaxZoomFactor")
		local cvarCameraDistance = tonumber(GetCVar("cameraDistanceMaxZoomFactor"))
		if ctCameraDistance and cvarCameraDistance and ctCameraDistance > cvarCameraDistance then
			module:regEvent("PLAYER_LOGIN", function()
				SetCVar("cameraDistanceMaxZoomFactor", ctCameraDistance)
			end)
		elseif cvarCameraDistance and cvarCameraDistance > 2.0 then
			module:setOption("cameraDistanceMaxZoomFactor", cvarCameraDistance)
		end
		module:unregEvent("ADDON_LOADED", fixCameraOnAddonLoaded)
	end
	module:regEvent("ADDON_LOADED", fixCameraOnAddonLoaded)

	-- ensuring this doesn't override behaviour of the original frame
	InterfaceOptionsCameraPanelMaxDistanceSlider:HookScript("OnLeave", function()
		local cvarCameraDistance = tonumber(GetCVar("cameraDistanceMaxZoomFactor"))
		if cvarCameraDistance > 2.0 then
			module:setOption("cameraDistanceMaxZoomFactor", cvarCameraDistance)
		else
			module:setOption("cameraDistanceMaxZoomFactor", nil)
		end
	end)

	-- the rest of the code is inside the options panel, because it just uses a CVar

end


--------------------------------------------
-- WoW 10.x menu and bags bar

local enableCustomBagMenuBars, showCustomBagMenuAnchors

if module:getGameVersionAndPatch() == 10.02 and not CT_BottomBar then
	-- temporary code that was only used in 10.02; replaced by edit mode in 10.05
	
	local ctBagBar = CreateFrame("Frame", nil, MicroButtonAndBagsBar)
	ctBagBar:SetSize(10, 10)
	ctBagBar:SetPoint("TOPRIGHT")
	ctBagBar:SetFrameLevel(54)	-- in front of the bag
	ctBagBar:Hide()
	local tex = ctBagBar:CreateTexture(nil, "ARTWORK")
	tex:SetColorTexture(1,1,0,0.5)
	tex:SetAllPoints()
	
	ctBagBar:EnableMouse(true)
	ctBagBar:RegisterForDrag("LeftButton", "RightButton")
	
	module:regEvent("PLAYER_LOGIN", function()
		module:registerMovable("ctBagBar", ctBagBar, true)
	end)
	
	ctBagBar:SetScript("OnDragStart", function()
		module:moveMovable("ctBagBar")
	end)
	
	ctBagBar:SetScript("OnDragStop", function()
		module:stopMovable("ctBagBar")
	end)
	
	local ctMicroMenuBar = CreateFrame("Frame", nil, MicroButtonAndBagsBar)
	ctMicroMenuBar:SetSize(10, 10)
	ctMicroMenuBar:SetPoint("BOTTOMLEFT")
	ctMicroMenuBar:SetFrameLevel(54)	-- in front of the bag
	ctMicroMenuBar:Hide()
	local tex = ctMicroMenuBar:CreateTexture(nil, "ARTWORK")
	tex:SetColorTexture(1,1,0,0.5)
	tex:SetAllPoints()
	
	ctMicroMenuBar:EnableMouse(true)
	ctMicroMenuBar:RegisterForDrag("LeftButton", "RightButton")
	
	module:regEvent("PLAYER_LOGIN", function()
		module:registerMovable("ctMicroMenuBar", ctMicroMenuBar, true)
	end)
	
	ctMicroMenuBar:SetScript("OnDragStart", function()
		module:moveMovable("ctMicroMenuBar")
	end)
	
	ctMicroMenuBar:SetScript("OnDragStop", function()
		module:stopMovable("ctMicroMenuBar")
	end)
	
	function enableCustomBagMenuBars(enable)
		if ctBagBar.enabled and not enable then
			-- take no action if it was never enabled
			ctBagBar.enabled = false
			MainMenuBarBackpackButton:SetPoint("TOPRIGHT", MicroButtonAndBagsBar, -4, 2)
			CharacterMicroButton:SetPoint("BOTTOMLEFT", MicroButtonAndBagsBar, 7, 2)
		elseif enable then
			ctBagBar.enabled = true
			ctBagBar:SetShown(ctBagBar.shown)
			ctMicroMenuBar:SetShown(ctBagBar.shown)
			MainMenuBarBackpackButton:SetPoint("TOPRIGHT", ctBagBar, -4, 2)
			CharacterMicroButton:SetPoint("BOTTOMLEFT", ctMicroMenuBar, 7, 2)
		end
	end
	
	function showCustomBagMenuAnchors(show)
		ctBagBar.shown = show
		ctBagBar:SetShown(show and ctBagBar.enabled)
		ctMicroMenuBar:SetShown(show and ctBagBar.enabled)
	end
	
end


--------------------------------------------
-- General Initializer

local modInitAndUpdateFuncs =
{
	["castingTimers"] = toggleCastingTimers,
	["questLevels"] = toggleDisplayLevels,
	["blockBankTrades"] = module.configureBlockTradesBank,
	["tickMod"] = toggleTick,
	["tickModFormat"] = setTickDisplayType,
	["tickModLock"] = setTickLocked,
	["tooltipAnchorUnlock"] = tooltip_toggleAnchor,
	["tooltipRelocation"] = tooltip_toggleAnchor,
	["hideWorldMap"] = MiniMapWorldMapButton and toggleWorldMap,	-- removed in WoW 10.x
	["blockDuels"] = configureDuelBlockOption,
	["watchframeEnabled"] = module.watchframeEnabled,
	["watchframeLocked"] = module.watchframeLocked,
	["watchframeShowBorder"] = module.watchframeShowBorder,
	["watchframeClamped"] = module.watchframeClamped,
	["watchframeBackground"] = module.watchframeBackground,
	["watchframeChangeWidth"] = module.watchframeChangeWidth,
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
	["watchframeAddMinimizeButton"] = module.watchframeAddMinimizeButton,
	["CTCore_WatchFrameScale"] = module.watchframeChangeScale,
	["powerbaraltEnabled"] = powerbaralt_toggleStatus,
	["powerbaraltMovable"] = powerbaralt_toggleMovable,
	["powerbaraltShowAnchor"] = powerbaralt_toggleAnchor,
	["hideGryphons"] = hide_gryphons,
	["castingbarEnabled"] = castingbar_Update,
	["castingbarMovable"] = castingbar_ToggleHelper,
	["showLossOfControlFrame"] = movableLoC_UpdateVisibility,
	["moveLossOfControlFrame"] = movableLoC_UpdatePosition,
	["dragLossOfControlFrame"] = movableLoC_UpdateDragging,
	["enableCustomBagMenuBars"] = enableCustomBagMenuBars,
	["showCustomBagMenuAnchors"] = showCustomBagMenuAnchors,
}

local modUpdateFuncs =
{
	["auctionOpenNoBags"] = setBagOption,
	["auctionOpenBackpack"] = setBagOption,
	["auctionOpenBags"] = setBagOption,
	["bankOpenNoBags"] = setBagOption,
	["bankOpenBackpack"] = setBagOption,
	["bankOpenBags"] = setBagOption,
	["gbankOpenNoBags"] = setBagOption,
	["gbankOpenBackpack"] = setBagOption,
	["gbankOpenBags"] = setBagOption,
	["merchantOpenNoBags"] = setBagOption,
	["merchantOpenBackpack"] = setBagOption,
	["merchantOpenBags"] = setBagOption,
	["tradeOpenNoBags"] = setBagOption,
	["tradeOpenBackpack"] = setBagOption,
	["tradeOpenBags"] = setBagOption,
	["voidOpenNoBags"] = setBagOption,
	["voidOpenBackpack"] = setBagOption,
	["voidOpenBags"] = setBagOption,
	["obliterumOpenNoBags"] = setBagOption,
	["obliterumOpenBackpack"] = setBagOption,
	["obliterumOpenBags"] = setBagOption,
	["scrappingOpenNoBags"] = setBagOption,
	["scrappingOpenBackpack"] = setBagOption,
	["scrappingOpenBags"] = setBagOption,
}

setmetatable(modUpdateFuncs, {__index = modInitAndUpdateFuncs})

function module:modinit()
	-- load all the various settings
	for key, value in pairs(modInitAndUpdateFuncs) do
		value(self:getOption(key), key);
	end
end

function module:modupdate(opt, value)
	local func = modUpdateFuncs[opt];
	if ( func ) then
		func(value, opt);
	end
end