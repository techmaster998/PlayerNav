# 0.9.0-test.8 transportation release candidate

Experimental only. Feature-Testing; no Main merge. Existing marks, friends,
mounts, walking routes, previews and their caches retain the existing command
behavior. The transport features are explicit opt-in through Travel or the
`transport` command. The normal walking follower owns every walking segment.

## Sources and validation

- SuperWarp, Akaden (BSD-3-clause notice retained in modules):
  https://github.com/AkadenTK/superwarp/blob/master/map/homepoints.lua
  blob 24c087b7a2499a4d2cf8713367eb08921b857e97;
  https://github.com/AkadenTK/superwarp/blob/master/map/survivalguides.lua
  blob 6d8a3626fc8c4b1f05756609a95997d35aa7fabe.
  121 Home Points (index 67 is deliberately absent), 98 Survival Guides.
  Home Point unlock bit offset 32, SG offset 96 plus per-guide unlock offset.
- Missing HP candidate landing coordinates and fee-group facts checked against
  https://github.com/LandSandBoat/server/blob/base/scripts/globals/homepoint.lua
  blob addd9c7258ba4c250562b9b793efbd55124effac. SG candidate landings cross-checked
  by index AND zone against
  https://github.com/project-topaz/topaz/blob/master/scripts/globals/survival_guide_map.lua
  blob f1c724f284c33b67ee490577c421b1700128817e.
  These are factual candidate coordinates, not imported server implementations.
  Server XYZ was normalized to PNAV X-Y-horizontal, Z-height. All must pass
  actual baked mesh floor validation; NPC presence, identity, and reach must
  also be checked in-game. Candidate landing is not necessarily the NPC itself.
- Windower packet field definitions:
  https://github.com/Windower/Lua/blob/dev/addons/libs/packets/fields.lua
  blob 770d84081df549099c403ffee3c73945793c9f60.
  0x034 menu packet, 32-byte parameters, NPC ID/index/zone/menu identity.
  Home Point menus 8700–8704; Survival Guide 8500/8501. No packets injected.
  Rhapsody in White key item ID 2884 verified against Windower Resources.
- Fee estimates: same-city HP may be free; other HP 500/1000 gil; SG
  1000 gil or 50 tabs; Rhapsody in White reduces fees by 80%; SG menu
  8501 indicates Thrifty Transit. Actual game menu is authoritative.
  https://ffxi.gamerescape.com/wiki/Survival_Guide
  https://ffxi.gamerescape.com/wiki/Rhapsody_in_White
  https://wiki.zenithxi.com/index.php/Home_Point

## Setup and initial test

1. Update PlayerNav and PlayerNavManager from Feature-Testing. Open Manager,
   Transportation, then Build transportation graph, pointing to the existing
   mesh folder. No PNAV or world-index rebuild necessary. The separate graph
   is `data/transport-network.tsv`; audit failures in diagnostics.
2. Reload PlayerNav. In game, visit/open any Home Point and any Survival Guide
   normally. Close each menu normally. This automatically learns each
   network's unlock state, persists locally by character, and observes tabs.
   Unobserved entries are never eligible for a warp. No guessing based on
   storyline progress or requirement for another addon.
3. `//pn transport status`, then Travel tab or
   `//pn transport search Northern San`. U/L/? means unlocked/locked/unknown.
   Use `//pn transport goto sg:0` for a physical walking destination.
4. Set explicit trip limits with `//pn transport gil 2000`,
   `//pn transport tabs 50`. Defaults 5000 gil, 50 tabs; Balanced values 200
   gil/minute and 20 gil/tab. Cheapest minimizes equivalent currency cost then
   travel time; Fastest minimizes time under both caps; Balanced combines them.
5. `//pn transport preview Church` (replace with your saved mark) or preview a
   location by ID. Marks tab includes a transportation preview button.
   Travel shows all alternatives, areas, and warp transitions. Begin from
   the same position; the addon validates landing mesh and live NPC before
   asking for a warp.
6. **Assisted warp in this checkpoint**: open the indicated NPC normally,
   check the destination and fee in the retail menu, then select manually.
   Do not accept a higher fee than the preview. The addon observes the menu,
   verifies known unlock and available balance, confirms the target zone and
   landing point (including same-zone HP), waits for stable movement, then
   resumes walking automatically. Wrong or unverified arrival, timeout, stale
   mesh, failed walking, stop, and logout abort. Resume by previewing again.
   The addon never initiates a currency payment or synthesizes an NPC response.
7. Offline simulator: with Lua5.1 or LuaJIT installed, from addon root run
   `lua tools/transport-simulator.lua hp:0 hp:3 5000 50 discounted`.
   Use all/none/discounted or a local PNUNLOCK1 profile path. This uses the
   runtime solver and reports CPU time separately from graph loading.

## Resume checklist

- [x] Source identities, bit offsets, fee model and coordinate axis verification;
      full stable registry (219 candidate coordinates).
- [x] Manager separate incremental transport graph, floor/component/reciprocal-link checks,
      cancellation, provenance, visual inspection, Windows CI executable.
- [x] Runtime profile, passive menu observations, search and direct physical
      transportation-location destinations.
- [x] Pareto multiresource route solver, source/destination live attachments,
      three modes, independent caps, optional mount speed estimate.
- [x] Assisted handoff, real destination payload recheck, same-zone arrival
      confirmation, live walking continuation, Travel preview/controls.
- [x] Offline simulators (Manager GUI and Lua) and synthetic regressions. Actual performance on real
      full-world graph has not been measured.
- [ ] Retail testing: confirm candidate coverage, live 0x034 decoding on
      HP/SG, expansion masks, city/dungeon pricing, free events, mount/dismount,
      differing character progress, same-zone warp arrival and failure cases.
- [ ] Capture real menu exchanges / quote evidence and implement opt-in
      automatic warp execution with fresh price validation and cancellation.
      Do not automate payment based solely on a guessed fee or old packet.
- [ ] Extend multimodal visualization into full Journey map atlas with per-leg
      cached corridor geometry; this checkpoint shows the full typed route
      in Travel and the actual currently executing walking segment in Journey.
- [ ] Optional offline import of prior AutoAttack menu-cache data if its exact
      schema and provenance can be validated; current passive detection is
      self-contained.
- [ ] Performance: benchmark the real world graph and optimize repeated preview
      endpoint attachments / graph caching. Goal <2–3s for warm full preview;
      target, not yet verified.
- [ ] Release only after live validation and user approval.

## 0.9.0-test.3 / Manager 0.3.20 follow-up

- Windows CRLF graph compatibility regression added; graph is fingerprinted in
  binary mode and record line endings normalized.
- Manager reuses unchanged zones on repeated transportation builds and now has
  an integrated offline simulator.
- Runtime route search uses shared Pareto hub frontiers with same-zone
  exceptions; validated against exhaustive reference search on randomized
  graphs. Local synthetic 999-node graph, all 219 transport locations, all
  unlocked with discount: median ~58 ms for three searches on LuaTeX 5.3
  versus ~748 ms before hub optimization (excludes IO and mesh attachment).
- **Test next:** enable `//pn transport probe on`, interact with one Home Point
  and one Survival Guide, perform a normal warp with each, and if possible
  a same-zone Home Point hop. Run `//pn transport probe off` and send the
  resulting `diagnostics/transport-probe-*.tsv`. It records transport menu
  exchanges only, no chat or player names. This is necessary to verify the
  actual retail menu sequence before implementing automated payment.

### Actual uploaded mesh cross-check
Northern San d'Oria archive: all 4 Home Points sampled within 0.28 y of the
mesh; the #3 position additionally agrees with the uploaded live NPC snapshot.
Jugner Forest SG sampled within 0.29 y. Northern San d'Oria SG source had
height -4 versus unique mesh floor +3.8 at the same XY. Manager 0.3.21
PNTRANS2 permits this narrowly checked mirror correction for server candidates
only. Current source location IDs and source data remain unchanged.

### 0.9.0-test.4 safety follow-up
Explicit transportation cancel now stops an active walking leg as well as a
preview or handoff. Regression covers walk-only start and cancellation.
Legacy fixture-only tests pnav, locations, zone_mesh require original practice
room/tomb exports; world.lua assumes immediate travel, and its old assertion
also fails on 0.8.10-test.7 and .9 due to their preview-first changes.

### 0.9.0-test.5 installation repair
Older updater allowlists omitted the shipped TSV and attribution file. Update
Feature-Testing, allow the updater to refresh, and run `//pnu update` a
second time if needed to install those assets. The current-commit shortcut
now checks for missing required transportation files. No mesh, graph,
profiles, marks or diagnostics are managed by this new allowlist. The opt-in
probe also records unmatched menus if the registry cannot load.

### 0.9.0-test.6 mark editor
Use the documented chat-open boolean rather than treating nonempty chat
buffer text as focus. Native prefill is suppressed if the chat status cannot
be determined; manual editing remains available.


### 0.9.0-test.7: retail unlock and assisted handoff repair

Two actual Ru'Lude Gardens Home Point menus showed a +2 shift in the
live NPC entity index relative to the static catalog. Their event parameter
8 (low 16 bits, bytes 29–30 of the 32-byte parameters) independently
identified the correct stable Home Point IDs, 29 and 30. Identity now
requires matching the actual menu packet's NPC ID/index, current zone,
stable origin and live NPC name. Survival Guides continue to require a
unique matching live NPC name in the current zone. Passive unlock learning
does not require a mesh attachment; assisted travel still requires a
matching, nearby NPC and a validated graph anchor, including the narrow
Manager height correction for SG candidates.

The captured menus are replayed offline in tests/transport_retail.lua
with synthetic entity IDs: 98 unlocked / 23 locked HP and 66 unlocked /
32 locked SG, 164 unlocked / 55 locked total, with correct separation of
the two networks. The captured values are a replay baseline, not a
substitute for verifying the character's actual in-game menu. Malformed
identity, incorrect origin, wrong zone/name, unknown source and missing
source unlock bit must not change the saved profile.

The same capture showed two same-zone HP selections (native option 2 plus
the destination index), a matching outgoing 0x05C request and native
option 3 completion. Same-zone assisted travel now requires that sequence
for the intended destination plus the existing stable landing check.
An unrelated, rejected or cancelled menu invalidates prior verification.
Cross-zone assisted travel still requires a verified menu and actual
zone transition. All event handling remains read-only. Neither automatic
menu selection nor packet injection nor automatic spending is enabled.

**Update and retest (no graph or mesh rebuild):**
1. Update the addon to test.7 and reload. If prompted about missing
   managed assets, update again with the repaired updater.
2. Open a normal Home Point and close it. Repeat at a Survival Guide.
   Run `//pn transport status`: it now lists HP and SG counts separately.
   Compare a few known unlocked/locked entries using `//pn transport search`.
3. Preview a saved mark, compare route modes and walk-only fallback.
   During assisted travel, select and approve the displayed destination
   manually, only at the expected fee. Verify navigation resumes after
   landing. Stop if any identity, price or position is unexpected.
4. If a menu fails, enable the transport probe and reopen it once. The
   diagnostics TSV now includes an UNMATCHED_REASON record. Send that
   and the existing transport-audit.tsv for any unattached Manager nodes.

No catalog coordinates, graph format, fingerprint, Manager build or updater
changes in this checkpoint. The 17 reported unattached graph locations
need their actual per-location audit rows before any geometry correction;
do not guess or force-attach them. Automated payment and full multimodal
map visualization remain deferred pending live validation.


## 0.9.0-test.8: integrated Navigation + automatic transportation

The separate Travel and Journey tabs are replaced by Navigation. Search is
docked on the side when there is room, scoped by All / Zones / Marks / HP /
SG, and has an explicit walking-only option. Native chat owns typing; use
the Search button or `//pn transport filter Jugner`. Use
`//pn gui search` to open the search panel. A named zone or numeric zone ID
resolves to the least-cost attached arrival appropriate to the selected
mode, not a guessed zone center. Select a specific mark or facility if you
need an exact destination. Existing IDs and commands remain supported.
If a zone/facility has no usable transportation graph, the existing
walking-only zone/mark preview remains usable.

The new whole-journey map uses dashed endpoint estimates across all areas;
it does not invent precise mesh corridors. Imported game tiles are used
where a single-map projection is valid. Select Walking segment for the live
follower's ordinary exact route and current-zone map. Compact view, image
caching, walking route history, marks, friends, mount and settings remain.
Multimodal travel has a separate cached overview worker, never performing
mesh pathfinding for these display-only estimates.

Automatic transportation is OFF on existing or new profiles until explicitly
authorized. The setting persists per character. Enable it using the
Navigation toggle or `//pn transport auto on`, set the whole-journey
gil/tab caps, preview, and explicitly Begin the chosen route. The selected
route estimate itself is the maximum authorized spend, even if configured
caps are higher. The controller checks the destination mesh fingerprint,
actual nearby NPC, character, fresh unlocks, relevant currency stock and
price rules before taking each menu action. For HP the menu's discount flag
must also agree with the character key item. Actions are separated by
fixed one-second pauses (1.25 seconds before confirmation), bounded
response deadlines and actual menu responses. No automatic retry after a
timeout, interruption, rejected event or confirmation. Stop cancels an
owned unconfirmed menu; it cannot reverse an already-submitted teleport.

Protocol and license: the exact retail HP cross-zone selection/confirmation
sequence was observed on Northern San d'Oria -> Mhaura and Mhaura ->
Port San d'Oria. Same-zone HP and SG menu sequences were additionally
checked against AkadenTK/SuperWarp (BSD-3-Clause; attribution retained):
https://github.com/AkadenTK/superwarp/blob/master/map/homepoints.lua
https://github.com/AkadenTK/superwarp/blob/master/map/survivalguides.lua
and Windower/Lua packet field definitions. Only the 82 same-zone destination
records whose coordinates match the shipped registry have landing metadata.
Same-zone paid or missing-metadata moves deliberately use manual selection
until the retail fare/landing evidence is sufficient. The protocol provides
menu parameters rather than a separately authenticated numeric quote;
estimated prices are verified against known rules and fresh funds, not
represented as server-guaranteed quotes. Observed gil above the expected
amount stops the trip; tab amounts are conservatively accounted for by
the selected fare. Any unsupported menu stays manual. No fabricated incoming
packets, guessed coordinates, or purchase retries.

With Journey logging on, a `diagnostics/transport-journey-*.tsv` file now
records the full multimodal timeline alongside existing detailed walking
leg logs. The separate opt-in transport probe retains raw menu evidence.

**Release candidate validation (Feature-Testing only):**
1. Update and confirm test.8. No Manager, mesh, or transport graph rebuild.
2. Verify ordinary walking preview and map switching: search a saved
   mark with Walking only, Begin, and Stop. Verify search at small UI size.
3. Search Jugner Forest by name or ID 104; compare Fastest, Balanced and
   Cheapest; confirm full route overview, costs and correct zone sequence.
4. Test with automatic payment OFF first. Verify manual HP routing works.
5. Before the paid test, enable the probe (`//pn transport probe on`), set
   a low gil limit, enable automatic payment, and preview a known
   inexpensive HP trip. Begin and stay near the intended departure NPC.
   Verify menu actions occur once, price is within the previewed amount,
   arrival is verified, and walking resumes. Stop if anything unexpected.
6. Verify free same-zone city HP, then SG gil and tabs if available.
   Do not leave the first automatic tests unattended. Repeat cancellation
   before confirmation and a zero-budget preview. Turn off automatic
   payment after the test if desired.
7. Turn off probe and send the new transport-journey and transport-probe
   logs. Live automatic execution still requires validation.

The 17 rejected transport locations (12 HP, five SG) remain excluded, as
their audit reports no exact floor. No forced attachment, no mesh changes,
and no Main merge. Full walking corridors for all future multimodal
segments and live exact native quote decoding are not claimed by this build.
