------------------------------------------------
--                 CT_MailMod                 --
--                                            --
-- Mail several items at once with almost no  --
-- effort at all. Also takes care of opening  --
-- several mail items at once, reducing the   --
-- time spent on maintaining the inbox for    --
-- bank mules and such.                       --
-- Please do not modify or otherwise          --
-- redistribute this without the consent of   --
-- the CTMod Team. Thank you.                 --
------------------------------------------------

local _G = getfenv(0);
local module = _G["CT_MailMod"];

--------------------------------------------
-- Utility Functions

function module:getTimeFromOffset(dayOffset)
	local seconds = math.floor(dayOffset*(24*3600)+0.5);
	local tbl = date("*t");
	tbl.sec = tbl.sec + seconds;
	return time(tbl);
end

function module:getPlayerName(name)
	name = name or UnitName("player");
	return ("%s @ %s"):format(name, GetRealmName());
end

function module:filterName(str)
	local name, realm = str:match("^(.-) @ (.+)$");
	if ( realm == GetRealmName() ) then
		return name;
	else
		return str;
	end
end

--------------------------------------------
-- Custom Events

do
	local events = { };
	
	function module:regCustomEvent(event, func)
		local tbl = events[event] or { };
		tinsert(tbl, func);
		events[event] = tbl;
	end
	
	function module:raiseCustomEvent(event, ...)
		local tbl = events[event];
		if ( tbl ) then
			for key, value in ipairs(tbl) do
				value(module, event, ...);
			end
		end
	end
end

--------------------------------------------
-- Block trades when mailbox is open

do
	local blockOption;
	local blockOriginal;
	local blockcvar = "blockTrades";

	local function restoreBlockState()
		-- Restore blocking to its original state, which could be disabled or enabled.
		if (blockOriginal) then
			if C_CVar and C_CVar.SetCVar then
				C_CVar.SetCVar(blockcvar, blockOriginal);
			else
				SetCVar(blockcvar, blockOriginal);
			end
			blockOriginal = nil;
		end
	end

	local function enableBlockState()
		-- Change blocking state to enabled.
		if (blockOriginal == nil) then
			-- Save the original blocking state before we change it.
			if C_CVar and C_CVar.GetCVar then
				blockOriginal = C_CVar.GetCVar(blockcvar);
			else
				blockOriginal = GetCVar(blockcvar);
			end
		end
		-- Blocking is now enabled.
		if C_CVar and C_CVar.SetCVar then
			C_CVar.SetCVar(blockcvar, "1");
		else
			SetCVar(blockcvar, "1");
		end
	end

	-- If leaving the world, or the window is being closed, then restore
	-- blocking to its original state.
	module:regEvent("PLAYER_LEAVING_WORLD", restoreBlockState);
	module:regEvent("MAIL_CLOSED", restoreBlockState);

	-- If the mailbox frame has just opened, and the user wants to block while
	-- at the mailbox, then start blocking.
	module:regEvent("MAIL_SHOW", function()
		if (blockOption) then
			enableBlockState();
		end
	end);

	-- Configure blocking option.
	module.configureBlockTradesMail = function(block)
		blockOption = block; -- Save the option's value in a local variable
		if (blockOption) then
			-- User wants to block trades while at this window.
			-- If the frame is currently shown, then start blocking.
			if ( (MailFrame and MailFrame:IsShown()) ) then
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
-- Open/close bags

do
	-- Blizzard's code in MailFrame.lua...
	--   The backpack opens when the mail frame is shown.
	--   Clicking the mail frame's upper right close button does not close the backpack.
	--   Pressing ESC to close the mail frame does close the backpack.

	-- REMOVED (2026-12-06): a PLAYER_LOGIN handler here used to overwrite Blizzard's
	-- ContainerFrameItemButtonMixin:SetBagID with nop (and, in its fallback branch, the same field on
	-- every ContainerFrame<i>Item<j> button), commented as "to prevent taint in WoW 10.0.0". That is
	-- backwards: raw-overwriting a Blizzard mixin method is what CREATES taint, and retail 12.1.7 now
	-- punishes it. 12.1.7 added a new first line to ContainerFrameItemButtonMixin:OnClick --
	-- "if self:IsExtended() and InputUtil.IsGamepadUIEnabled() then" -- where IsExtended() reads
	-- self.isExtended, written by SetIsExtended <- UpdateExtended <- Initialize. Initialize also calls
	-- self:SetBagID(), so once that field is ours, Initialize runs tainted, isExtended is written
	-- tainted, and from then on EVERY click reads it before anything else and the game refuses
	-- UseContainerItem: right-clicking an item in a bag silently stops working until a /reload.
	-- Reproduced locally and confirmed fixed by this removal.
	--
	-- It was also the worst possible trigger condition: the old guard only fired when CT_Core's
	-- "Disable bag automation" option was TICKED, i.e. exactly when a user was trying to avoid bag
	-- trouble -- and that option is what we hand out as the workaround for bag problems. Its fallback
	-- loop was dead code too: 12.1.7 pools container item buttons anonymously, so
	-- _G["ContainerFrame1Item1"] no longer resolves (verified in game: GetName() returns nil).
	--
	-- Do not reintroduce this. If a Blizzard mixin method ever needs intercepting, post-hook it with
	-- hooksecurefunc (verified not to taint the field: issecurevariable reported OnModifiedClick clean
	-- even with CT_Core's hook installed) -- never assign over it.

	local function mailboxOpened()
		local openAllBags = module.opt.openAllBags;
		local openBackpack = module.opt.openBackpack;
		local openNoBags = module.opt.openNoBags;
		
		if (openAllBags or openBackpack or openNoBags) and not C_CVar.GetCVarBool("combinedBags") then
			-- First, close all bags.
			-- This also ensures that no bags are open when we call OpenAllBags()
			-- since that function will do nothing if at least one bag is already open.
			CloseAllBags();
			if (openBackpack) then
				-- Open just the backpack
				OpenBackpack();
			elseif (openAllBags) then
				-- Open all the bags
				OpenAllBags();
			end
		end
	end

	local function mailboxClosed()
		if (module.opt.closeAllBags) then
			-- Close all bags.
			CloseAllBags();
		end
	end

	module:regEvent("MAIL_SHOW", mailboxOpened);
	module:regEvent("MAIL_CLOSED", mailboxClosed);
end

--------------------------------------------
-- Convert money into a string.

function module:convertMoneyToString(copper)
	local amount3 = module.text["CT_MailMod/SEND_MAIL_MONEY_SUBJECT_GOLD"];
	local amount2 = module.text["CT_MailMod/SEND_MAIL_MONEY_SUBJECT_SILVER"];
	local amount1 = module.text["CT_MailMod/SEND_MAIL_MONEY_SUBJECT_COPPER"];
	local gold, silver, mult;
	if (copper < 0) then
		copper = -copper;
		mult = -1;
	else
		mult = 1;
	end
	gold = floor(copper / 10000);
	copper = copper - gold * 10000;
	silver = floor(copper / 100);
	copper = copper - silver * 100;
	if (gold > 0) then
		return amount3:format(mult * gold, mult * silver, mult * copper);
	elseif (silver > 0) then
		return amount2:format(mult * silver, mult * copper);
	else
		return amount1:format(mult * copper);
	end
end
