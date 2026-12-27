# CTMod Midnight

An **unofficial community port** of the classic **CTMod** addon suite, updated for
**World of Warcraft "Midnight" (12.x)** and for **WoW Forever**. The base `.toc`
files also retain The War Within (11.x) compatibility, and Classic Era /
Cataclysm Classic TOCs are included.

This port builds on the original CTMod by **Cide, TS, Resike and Dahk Celes**, and
follows the precedent of the
[CTMod Classic Revival](https://www.curseforge.com/wow/addons/ctmod-classic-revival)
fork. All original credits and the upstream license are preserved unchanged — see
[`CT_Library/README.txt`](CT_Library/README.txt).

## Supported clients

| Client | Interface | TOC file |
|---|---|---|
| Midnight (12.0 – 12.1.x) | `120000`, `120100`, `120105` | `CT_*.toc` |
| The War Within (11.1) | `110100` | `CT_*.toc` |
| WoW Forever | `16001` | `CT_*.toc` |
| Cataclysm Classic | `40402` | `CT_*-Cata.toc` |
| Classic Era | `11506` | `CT_*-Classic.toc` |

WoW Forever loads the same TOC as retail Midnight because it runs the modern
Midnight UI (Edit Mode, the current aura/action-bar templates, the restricted
"secret value" rules). Note for contributors: Forever cannot be detected by
version or project id — it reports **game version 1** and `WOW_PROJECT_ID` **18**,
which is neither `WOW_PROJECT_MAINLINE` (1) nor `WOW_PROJECT_CLASSIC` (2). The
code therefore probes for capabilities instead; `EditModeManagerFrame` is the
usual test for "modern UI", since it exists on retail and Forever but on no
Classic flavour.

## Installation

1. Download / clone this repository.
2. Copy the `CT_*` folders into your client's AddOns directory —
   `World of Warcraft\_retail_\Interface\AddOns\` for Midnight, or
   `World of Warcraft\_forever_\Interface\AddOns\` for WoW Forever.
3. Restart the game (or `/reload`) and enable the modules on the character-select / AddOns screen.

`CT_Library` is required by all modules.

## Modules

| Module | Status on Midnight / Forever |
|---|---|
| **CT_Library** | Ported. Shared infrastructure — added `CT_Library.safeValue` (secret-value sanitizer) and `CT_Library.getSpellName`, plus tolerant event registration. |
| **CT_Core** | Ported. |
| **CT_MailMod** | Ported. |
| **CT_MapMod** | Ported (map-pin click/drag reworked for the modern MapCanvas). |
| **CT_BuffMod** | Ported. Combat-safe aura tracking (keyed by `auraInstanceID`). |
| **CT_ExpenseHistory** | Ported (`GetMerchantItemInfo` → `C_MerchantFrame.GetItemInfo`). |
| **CT_Timer** | Ported. |
| **CT_Viewport** | Ported. |
| **CT_PartyBuffs** | Ported. |
| **CT_UnitFrames** | Ported (secret-value guards). Assist/Focus frames remain disabled on retail. |
| **CT_RaidAssist** | Ported (secret-value guards). Raid-combat behavior degrades gracefully rather than erroring. |
| **CT_BarMod** | Ported and crash-free — see limitation below. |
| **CT_BottomBar** | **Disabled on the modern UI** (retail and Forever) — superseded by Blizzard's built-in Edit Mode. Still available on Classic / Cata. |

## Known limitations

- **CT_BarMod** runs crash-free in combat, but does **not** display live cooldown
  swipes, stack counts, charges, or proc glow during combat. In Midnight, that action
  data is a restricted "secret value" to insecure (addon) code; showing it would
  require rebuilding the bars on Blizzard's secure action-button system.
- **CT_BottomBar** is intentionally disabled on the modern UI (retail and Forever).
  Its purpose (splitting the main bar into movable pieces) is now native via Edit Mode.
- **CT_RaidAssist / CT_UnitFrames** skip individual bar updates when a value is
  restricted in combat, rather than crashing.
- **CT_Core's tooltip appearance options** apply to Blizzard's tooltips
  (`GameTooltip` and friends), which is what CTMod's own tooltips use too. They do
  **not** reach two other cases. Addons that substitute their own tooltip frames
  (Armory and RareScanner both do) are governed by their own settings. And buff
  tooltips in CT_BuffMod windows come from Blizzard's restricted aura system: that
  frame is *forbidden*, so it is absent from `_G` and from `EnumerateFrames()`, and
  no addon can style it. If a tooltip appears unaffected by these options, check
  which frame it actually is before assuming a bug.

See [`CHANGELOG.md`](CHANGELOG.md) for the full list of Midnight changes.

## License & credits

CTMod is distributed **"all rights reserved"**; the CTMod team requests that you
contact them before modifying or redistributing. This community port preserves that
notice and all original credits — full text in [`CT_Library/README.txt`](CT_Library/README.txt).

- Original CTMod: **Cide**, **TS**, **Resike**, **Dahk Celes (DDCorkum)** and the CTMod team.
- "World of Warcraft" and related marks are property of Blizzard Entertainment.

This is an unofficial fan port and is not affiliated with or endorsed by the CTMod
team or Blizzard Entertainment.
