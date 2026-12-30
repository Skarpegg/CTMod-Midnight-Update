# Changelog

All notable changes for the CTMod Midnight community port.

> **Note on version numbers.** The headings below are *CTMod* releases. They happen to
> resemble WoW patch numbers but are not the same thing — CTMod 12.1.6, for example, is
> the release that fixed a bug introduced by *WoW* patch 12.1.7.

## [12.2.1] — 2026-12-28

### CT_BarMod
- **Fixed: a Lua error at login.** `MainMenuBar` no longer exists in 12.0 (Midnight) —
  it was renamed `MainActionBar`, and its buttons moved into
  `MainActionBarButtonContainer<n>` children. CT_BarMod dereferenced the old global
  unguarded, so anyone with "Disable the default main action bar" ticked got
  `attempt to perform indexed assignment on global 'MainMenuBar' (a nil value)` on every
  login. The bar is now resolved through a single helper that accepts either name, and
  the attribute driver is applied to the parent frame, since bar 1 spans more than one
  container.
- The same stale global was dereferenced in `hideExtraBar()`. That path would have
  thrown the moment an extra bar was un-hidden. A missing `MainMenuBar` is now treated
  as "bar state satisfied", leaving the `SHOW_MULTI_ACTIONBAR_*` flags to decide alone —
  `MainActionBar` is deliberately *not* substituted there, as it has no `.state` field
  and every bar would stay hidden.
- **Behaviour change: "Disable the default main action bar" is now conditional.** It is
  ignored unless CT_BarMod's bar 1 or bar 12 is enabled. Because the option was inert on
  Midnight for as long as the global was missing, the combination "option ticked, every
  replacement bar disabled" sat harmlessly in saved settings — and fixing the error
  above would otherwise have sprung it on upgrade, dropping players into the world with
  no action bar at all and no obvious connection to a CTMod update. The options panel
  states the dependency under the checkbox, and toggling bar 1 or bar 12 now
  re-evaluates it immediately.
- The three duplicated copies of the hide/restore driver logic were collapsed into one
  `updateDefaultActionBarVisibility()`, so the login path and the live-toggle path
  cannot drift apart.

### CT_Library
- **Fixed: the options scroll-down button could not be clicked.** The control panel's
  resize grip was 24×24 anchored 6 points in from the bottom-right corner, with
  `SetHitRectInsets(-8, -8, -8, -8)` — negative insets *expand* the clickable area, so
  it accepted clicks roughly 38 points in from the right edge and 38 up from the
  bottom, on strata `DIALOG` above everything. `UIPanelScrollFrameTemplate` puts its
  down button around 23 to 41 points in from the right edge, entirely inside that
  area. This affected every module's settings panel, not just CT_Core's. The grip is
  now 16×16 anchored 3 points in with no hit expansion, which costs no panel width or
  height.
- Documented the asymmetric anchor conversion in `stopMovable`: it only runs on the
  second and later moves of a frame, and its x term mixes frame and UIParent
  coordinate spaces. Behaviour is unchanged — the note exists so the next person to
  look does not have to re-derive it.

### Known issues
- CT_BottomBar has the same `MainMenuBar` assumption throughout, including at file scope
  in `CT_BottomBar_MainMenu.lua`. It is untouched here: every file is commented out of
  `CT_BottomBar.toc` and the module does not load on retail, so a partial fix would be
  untested dead code. It needs doing as a whole whenever that module is revived.

## [12.2.0] — 2026-12-27

### CT_Core
- **New: tooltip appearance options.** Opacity, background texture, solid background
  colour, status-bar texture, and a Bottom/Top position for the health bar. Originally
  contributed by **raineday** in
  [issue #9](https://github.com/Skarpegg/CTMod-Midnight-Update/issues/9), reworked
  before merging. LibSharedMedia is used when another addon supplies it, but is not
  required and not bundled: without it the built-in textures are offered.
- The built-in media tables are now the single source of truth for both the dropdown
  contents and the path lookup, so the list offered and the paths resolvable cannot
  drift apart. They previously could, which made "Blizzard Parchment" silently resolve
  to nothing for anyone without LibSharedMedia.
- `Interface\Tooltips\UI-Tooltip-Background` is a near-white *tintable* tile; drawn
  untinted it gives a pale grey box rather than a tooltip. Backgrounds that need a tint
  now get one, preferring the game's own `TOOLTIP_DEFAULT_BACKGROUND_COLOR`.
- The background is applied by re-texturing Blizzard's own `NineSlice.Center` fill and
  restoring the original on Default, rather than hiding it and drawing a replacement
  underneath — which sat below the `BORDER` pieces and was never visible.
- `SharedTooltip_SetBackdropStyle` is **not** tooltip-only; anything using the shared
  tooltip backdrop calls it, micro-menu buttons included. Re-skinning is now limited to
  frames CT_Core hooked itself, and `applyTooltipAlpha` refuses to paint an unmarked
  frame at all.
- The solid-background colour uses CT_Library's own `colorswatch` object rather than a
  hand-built button, and its default is a mid grey rather than near-black.
  `ColorPickerFrame` opens at the current colour's HSV *value*, so the original
  near-black default pinned brightness at 9% and every hue the player picked came back
  looking black — which is why picking a solid colour appeared to do nothing.
- The tooltip mouse-offset in `CT_Core_Other.lua` now follows the health-bar position
  instead of assuming the bar hangs below, and pushes the correction to the anchor
  immediately. It was previously applied one tooltip late, and in "On Mouse
  (stationary)" mode — which has no ticker to catch up — never corrected at all.

### CT_Library
- **Fixed: a malformed saved colour could abort the whole options panel build.** The
  `colorswatch` handler tested only that the stored value was a table, so a value in
  some other shape passed `nil` to `SetVertexColor` and took down every option below
  it. It now checks the contents.

## [12.1.8] — 2026-12-27

### CT_Library
- **Fixed: "Import Settings" / "Delete Settings" did nothing visible.** Reloading the
  UI requires a hardware event originating from a *secure* (Blizzard-owned) frame —
  the taint of the calling code is irrelevant. Because those two buttons are frames
  CTMod creates, the reload was refused with `ADDON_ACTION_BLOCKED  CT_Library
  Reload()` and silently never happened; the settings had in fact been copied, so the
  import looked broken when it was not. Both paths now go through a `StaticPopup`,
  whose frame is Blizzard's, so the player's click is a secure hardware event. The
  prompt text is resolved on show rather than at file scope, because `localization.lua`
  loads *after* `CT_Library.lua` and an early lookup would bake in the
  `[Not Found: …]` placeholder for the session. Reported and diagnosed by **raineday**
  in [issue #8](https://github.com/Skarpegg/CTMod-Midnight-Update/issues/8). Verified on
  retail 12.1.7 and WoW Forever.

### CT_BuffMod
- AuraContainer's login catch-up now retries on a widening schedule (~80 s) until a
  window is built, instead of giving up after three fixed passes at 3 s. `getWindows()`
  stays empty until the window list and each `primaryObject` exist, which can finish
  well after `PLAYER_LOGIN` on a cold start; nothing then retriggered a build. The
  first three passes still always run — they also cover a window created by a path
  that fires no notify. *Written while chasing a report of the player buff window not
  appearing at login on Forever; that symptom could not be reproduced afterwards, so
  this is **not** a confirmed fix for it, but it does close a real unretried race.*
- Record `ctAnchoredToAnchor` when a container is positioned. A container's own
  `GetPoint()` returns secret values on Midnight — the point name and `relativeTo`,
  not just coordinates — so this plain flag is the only way to tell afterwards whether
  a container follows its anchor frame or the UIParent fallback. Measured as true for
  every window, confirming drag works by ordinary frame anchoring.

## [12.1.7] — 2026-12-11

### CT_Core
- **Fixed: right-clicking an item in a bag silently stopped working on retail 12.1.7.**
  The patch added a new *first* line to `ContainerFrameItemButtonMixin:OnClick` that
  reads `self.isExtended` — a field written during `Initialize`, which runs when a bag
  is opened. An addon-initiated `OpenBackpack()` / `OpenAllBags()` therefore wrote that
  field tainted, and every later click read it first, so the game refused the protected
  `UseContainerItem` with no Lua error until a `/reload`. `securecall()` does not help
  (it stops taint leaving a callee, not entering it) and the taint does not heal when
  the player reopens the bags by hand. Measured in game with
  `issecurevariable(button, "isExtended")`: `CloseAllBags()` stays clean,
  `OpenBackpack()` and `OpenAllBags()` taint it.
  - **Removed on affected clients:** "Open all bags", "Backpack only", and the bank-slot
    option. **Kept:** all six "close bags when the window closes" options, and
    "Leave bags shut" — which works *by* closing, and is now deferred a frame so it
    lands after the game's own open regardless of event order (it did not take effect
    reliably before).
  - Gated on `ContainerFrameItemButtonMixin.UpdateExtended` — the method that writes
    the field — not on a client version, so Classic (and Forever, should it lack the
    method) are untouched.
  - The options panel now says so, with a notice, greyed-out labels and per-setting
    tooltips, all keyed off the same capability test.
- Diagnosed from a user report whose probe returned `4 false CT_Core`. Invisible to
  anyone running a bag replacement addon, since those never execute Blizzard's
  `OnClick` — which is why two earlier rounds of local testing came back clean.

### CT_MailMod
- **Fixed a second, independent route to the same "items unusable from bags" failure.**
  A `PLAYER_LOGIN` handler assigned `nop` over Blizzard's
  `ContainerFrameItemButtonMixin:SetBagID`, commented as taint prevention for WoW
  10.0.0 — but raw-overwriting a Blizzard mixin method is what *creates* taint, and
  12.1.7 punishes it via the same `isExtended` path. Worse, the old block only fired
  when CT_Core's "Disable bag automation" option was ticked — exactly the setting
  handed out as the workaround for bag problems. Its fallback loop was dead code
  besides: 12.1.7 pools container item buttons anonymously, so
  `_G["ContainerFrame1Item1"]` no longer resolves. Verified with `issecurevariable`:
  `false CT_MailMod` before, `true nil` after.

## [12.1.6] — 2026-12-02

### CT_MailMod
- **Fixed: blank open-mail frame on retail 12.1.7.** The patch migrated the mail UI's
  global API to mixin methods (`OpenMail_Update` → `OpenMailFrame:Update()`,
  `InboxFrame_Update` → `InboxFrame:Update()`). CT's replacement of the still-global
  `InboxFrame_OnClick` continued to run but could no longer populate the frame, giving
  an empty mail with no Lua error. The gate that leaves Blizzard's native handlers in
  place already existed for Forever, but it tested for the *client* rather than for the
  *API it needs* — so a Forever-only gate became a retail bug one patch later. It now
  tests for `OpenMail_Update`'s absence, covering Forever and retail 12.1.7+ while
  retail ≤ 12.1.6 and every Classic flavour keep CT's handlers.
- Cost on affected clients, as on Forever: CT's inbox modifier-click shortcuts
  (Alt/Shift quick-retrieve, Ctrl quick-return).
- **Known collateral of the same migration, not addressed:** CT's inbox count text,
  selection highlight and quick-action buttons no longer refresh, page jumps do not
  redraw, and the inbox row stays checked after closing a mail.

## [12.1.5] — 2026-12-02

### CT_Core
- **Fixed: Questie's tracker throwing "attempt to call a nil value" on WoW Forever**
  (reported 133× in a single session). Forever reports game version 1, so CT_Core took
  its Classic Era branch and overwrote Blizzard's working `QuestWatch_Update` /
  `QuestLog_Update` with implementations built on quest APIs Forever does not have.
  Gated with the `EditModeManagerFrame` probe so the block stays Classic Era only;
  Forever falls through to the retail path, where CT installs no replacement.
- Ships on root-cause analysis rather than an in-game test (no Questie install locally).

## [12.1.4] — 2026-11-17

### CT_BarMod
- Forever's mouse clicks never cast. `setClickDirection`'s modern branch was gated on
  `WOW_PROJECT_MAINLINE`, which is false on Forever (its `WOW_PROJECT_ID` is 18), so
  buttons fell to the classic "AnyUp" path on a down-cast client. Keybinds, routed
  through `Button31Down`, had kept working and masked it. Now gated on the
  `EditModeManagerFrame` capability probe.
- Fixed a keybindings crash on secret spell names in combat: `getSpellName` compared a
  name against `""`, throwing *"attempt to compare local 'spellName' (a secret string
  value …)"* when the list refreshed. It is display-only, so it now falls back to a
  neutral `…` placeholder.

### CT_BuffMod
- **Retired the Legacy engine wherever Midnight 12.1 removed `SecureAuraHeaderTemplate`**
  (retail Midnight and Forever). Its forced unsecure fallback sorted buffs wrongly,
  blanked icons and dropped some auras entirely. AuraContainer's `isActive()` now forces
  the container there regardless of the saved `buffEngine`, and the engine dropdown is
  hidden where no real choice exists. Earlier Classic variants keep Legacy unchanged.
- Fixed two real Legacy sort bugs still live on Classic variants: the comparator
  returned true for equal elements (breaking strict weak ordering), and the time sort
  compared a nonexistent `.expires` field instead of `.expirationTime`.
- AuraContainer duration text now renders on Forever, which has no built-in default
  duration formatter — one is supplied explicitly.
- New per-window **Expiring highlight** option: Off / Last 25% / Under 90 s.
- Added `/ctbuffac dump`, a secret-value-safe support command.

### CT_MailMod
- **Fixed: mail body not rendering on WoW Forever.** There, `GetInboxText` returns `""`
  to addon code while the untainted native path still gets it; CT's replacement of the
  global `InboxFrame_OnClick` tainted the open/render chain and blanked the body. CT now
  leaves Blizzard's handlers in place on that client.
- Follow-up: that left `initOpenMail()` unrun, so `module.openMail` stayed nil and the
  open-mail money and attachment buttons silently did nothing. Rebuilt via a
  `hooksecurefunc` post-hook, which preserves the original's security context so the
  body still renders. Money collection and body rendering confirmed in game.

### CT_UnitFrames
- Focus and Assist frames gated `UnitFrame_Initialize` on `getGameVersion() >= 10`,
  false on Forever despite its modern UI — so they took the classic argument layout,
  shifting every argument by one and mis-wiring the health/mana bars and portrait.
  Switched all four sites to the Edit Mode discriminator.

## [12.1.3] — 2026-11-07

First release with **WoW Forever** support.

### Suite-wide
- Added interface **16001** (WoW Forever) and **120105** (retail patch 12.1.5) to every
  module's base retail TOC. The `-Cata` / `-Classic` variants are untouched.
- **Established the detection rule used from here on.** Forever runs the modern mainline
  UI but reports game version 1.x, so CTMod's `getGameVersion()` branches routed it down
  the Classic path while the modern UI lacks the frames, globals and templates that path
  assumes. Fixes probe for the actual template or global rather than trusting a version
  number.

### Launch-day compatibility fixes (1.60.1)
- **CT_ExpenseHistory** — pick the character-frame tab template by probing; skip tabs and
  guard all `PanelTemplates` calls if the machinery disagrees, so the window always loads.
  Forever uses `PanelTabButtonTemplate`.
- **CT_MailMod** — guard the `InboxFrame_Update` hook (retry on `MAIL_SHOW`) and the
  inbox paging-button block, absent on Forever.
- **CT_BarMod_Shift** — guard the whole classic bar-shift subsystem, including the
  `<= 7` "classic" block that Forever also satisfies.
- **CT_Core / CT_BottomBar** — existence-guard the remaining
  `UIParent_ManageFramePositions`, `ReputationWatchBar_Update`, `PossessBar_Update` and
  `StanceBar_Update` hooks.

### CT_BuffMod (unrelated to Forever)
- AuraContainer: per-window **icon position** (icon at the left or right end of the row,
  with the coloured track and depletion bar filling the opposite side) and **show name** /
  **show time remaining** toggles. All three write the same per-window options the legacy
  Style 1 controls use, so the two engines stay consistent.
- The depletion sweep now follows the icon side, so the countdown always runs *toward*
  the icon. Previously the overlay always ate from the right, which with the icon on the
  right meant the bar depleted away from it.

## [12.1.2] — 2026-09-13

### CT_BuffMod
- AuraContainer: colour the depletion overlay (from `bgColorBUFF`, blue by default) so
  timed buffs read apart from permanent ones. The secure container cannot tell them
  apart in Lua, but Blizzard draws the elapsed-time overlay only on timed auras —
  permanent auras stay a solid bar, timed buffs show the depletion colour growing in as
  they run down. *Caveat, inherent to the API: a freshly cast long buff looks permanent
  until it starts depleting.*

## [12.1.1] — 2026-09-13

### CT_BuffMod — AuraContainer migration
Replaces the removed `SecureAuraHeaderTemplate` display with a new Blizzard-secure
**AuraContainer** path, so buffs display and update **in combat** again. AuraContainer is
the default engine on capable clients; Classic / Cata keep the legacy header, and users
could opt back via the "Buff display engine" option.

- Full display path: per-window secure containers, weapon enchants, dispel-type debuff
  borders, in-combat updates, original Style-1 timer bars and the old-style vertical row
  layout.
- Every per-window option mapped or intentionally hidden in AC mode — colours (+ reset),
  sizes, font size, grouping/sort, own/others split, visibility conditions,
  position/lock/clamp/reset, title bar — plus AC extras: row spacing, max-per-type and
  dispellable-only.
- Click-to-cancel is supported via `SetCancelAuraButtons` (out of combat only — parity
  with before, not a regression).

### CT_Library
- Fixed a colour-picker crash on Midnight (`OpacitySliderFrame` removed).

### CT_UnitFrames
- Guarded target/focus relationship queries against secret units.

### Cleanup
- Removed the `CT_AuraSpike` proof-of-concept, trimmed `/ctbuffac` to a debug
  diagnostic, and fixed the legacy-display flash at login.

## [12.1.0] — 2026-08-25

Declares client support for WoW 12.1.0 (interface `120100`).

### Suite-wide (CT_Library)
- **Handle secret auras in combat.** Midnight makes auras "secret" in combat and
  encounters; reading them from tainted code *throws* ("Auras cannot be accessed when
  secret while tainted"), spamming errors tens of thousands of times and blocking the
  buff modules outright. Added shared wrappers `safeGetAuraDataByIndex`, `safeUnitBuff`
  and `safeUnitDebuff`, and routed CT_BuffMod, CT_PartyBuffs, CT_RaidAssist and
  CT_UnitFrames through them. Displays freeze during combat and resync when it ends —
  only secure code can read secret auras, which is what the AuraContainer migration
  went on to address.

### CT_UnitFrames
- **Restored on-bar health/mana text.** Current health and power became secret values, so
  CTMod's own FontStrings could no longer draw the numbers and the text simply went
  blank. The on-bar text now piggybacks on Blizzard's *secure* status text: new
  `ApplyStatusTextMode()` / `ApplyBlizzardBarText()` helpers set the `statusText` CVars
  and restyle only the secure `TextString`. CTMod never writes bar fields or calls
  `TextStatusBar_UpdateTextString` itself — both taint the bar and make Blizzard's secure
  code fail on the secret value. Also fixed a latent taint bug where `CT_FocusFrame` and
  the Assist frame called Blizzard's `UnitFrameHealthBar_Update` from insecure code.
- Added a global **Bar text** dropdown (Numbers / Percent / Both / None). Format is
  necessarily global — per-bar overrides taint the bar — but each frame, each health and
  mana bar, and friendly/enemy on target and focus can independently show or hide.
- Collapsed the now-dead per-frame style controls to Hide/Show, hid the beside-bar rows
  and spacing sliders (beside-bar text has no secure equivalent), and added an info line
  explaining the global format. Reversible via `CT_UNITFRAMES_LEGACY_STYLE_OPTIONS`.
- Fixed a colour-swatch crash on the modern `ColorPickerFrame` (the standalone
  `OpacitySliderFrame` no longer exists).

### CT_BuffMod
- Auto-fall back to unsecure buff buttons when `SecureAuraHeaderTemplate` is missing,
  rather than showing a blank box until the user found the option by hand.
- De-duplicated the aura list by `auraInstanceID`: the `CANCELABLE` and `NOT_CANCELABLE`
  filters now both return every helpful aura, so grouping by cancelable showed each buff
  twice.
- Guarded the last unguarded `GetWeaponEnchantInfo` call site (removed in 12.1.0).

### CT_Core
- Guarded the bank-bag auto-open loop against the removed `NUM_BANKBAGSLOTS` (Midnight
  reworked the bank into the tabbed account/character bank).

### CT_MailMod
- Pinned the send-mail autocomplete filter arrow to the name row; it had drifted down
  over the subject field on the Midnight UI.

### TOCs
- Bumped every module to 12.1.0 and fixed `CT_BottomBar.toc`'s placeholder
  `## Interface: #######`.

## [12.0.0] — 2026-06-25 — Midnight (WoW 12.0) port

First release targeting World of Warcraft "Midnight" (interface `120000`). Base TOCs
also keep The War Within (11.x) compatibility; Classic Era and Cataclysm Classic TOCs
are retained.

### Suite-wide (CT_Library)
- Added `CT_Library.safeValue(v, default)` — a shared sanitizer for Midnight "secret
  values". In combat, insecure addon code cannot compare, do arithmetic on, or index
  tables with restricted unit/aura/action data; this probes a value and returns it
  only when usable. Consolidated four per-module copies into this one helper.
- Added `CT_Library.safeBool(v, default)` — the boolean counterpart, for restricted
  "secret booleans" (e.g. `UnitInRange`) that throw on a boolean test.
- Added `CT_Library.getSpellName(idOrName)` — resolves spell names across
  `C_Spell.GetSpellInfo` (retail) and `GetSpellInfo` (classic); also a spell-exists
  check. Replaced scattered fallbacks across modules.
- `regEvent` now skips events that don't exist on the current client instead of
  erroring (fixes init crash from the removed `LEARNED_SPELL_IN_TAB`).
- Fixed `SetIsUnrestricted` guard and a `GameTooltip:SetText` alpha-argument bug.
- Converted two German localization files (`CT_PartyBuffs`, `CT_UnitFrames`) from
  Windows-1252 to UTF-8.

### CT_BarMod
- Migrated removed globals: `IsSpellOverlayed` → `C_SpellActivationOverlay`,
  guarded `StartChargeCooldown`, `GetSpellInfo` → shared helper, removed proc-glow
  template, and the removed main-bar page-number frame.
- `GetActionCooldown` / `GetSpellCooldown` now return `enable` as a boolean — fixed
  the `enable > 0` comparisons.
- Sanitized all in-combat action-data reads (cooldown/count/charges) so the addon is
  crash-free in combat. **Note:** live cooldown/count/proc-glow do not display during
  combat (a secret-value/taint limitation of insecure action bars).

### CT_BuffMod
- Re-keyed aura tracking from `spellId` to `auraInstanceID` (spellId is a secret value
  in combat), fixing duplicate buttons piling up during combat.
- Sanitized aura name/duration/expiration/applications and caster class lookups.

### CT_ExpenseHistory
- `GetMerchantItemInfo` (removed) → `C_MerchantFrame.GetItemInfo` adapter.

### CT_MapMod
- Reworked map-pin click / drag handling for the modern MapCanvas pin system.

### CT_UnitFrames
- Guarded health/power bar text against secret values; stopped calling Blizzard's
  secure health-bar update from insecure code (taint fix). Assist/Focus frames remain
  disabled on retail.

### CT_RaidAssist
- Guarded health/power reads against secret values; wired `SPELLS_CHANGED` in place of
  the removed `LEARNED_SPELL_IN_TAB`.

### CT_PartyBuffs
- Added a `DebuffTypeColor` fallback table (the global is nil in Midnight).

### CT_Core, CT_MailMod, CT_Timer, CT_Viewport
- TOC bumps and minor compatibility fixes; verified working on Midnight.

### CT_BottomBar
- Left **disabled on retail** (superseded by Blizzard's Edit Mode). Classic / Cata
  builds unaffected.
