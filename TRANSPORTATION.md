# 0.9.0-test.13 transportation release candidate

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

## Manager catalog ownership

PlayerNavManager v0.3.21 now owns the HP/SG source registry at
`Catalogs/transport-locations.tsv`. The initial file preserves the existing 219
candidate entries and PNLOC1 stable IDs. Manager validates and fingerprints
that source when building the graph, then exports the exact catalog to
PlayerNav's existing `modules/transport-locations.tsv` runtime location.
Character-specific unlock observations remain in PlayerNav and are not
overwritten by Manager.

This is the first ownership step, not the full NPC/transport-provider
expansion. The current PNLOC1 contract still describes HP/SG only; additional
provider types need a versioned catalog and corresponding runtime planner
support. Mesh attachment does not prove that a provider NPC is live or
interactable.

## Setup and initial test

1. Update PlayerNav and PlayerNavManager from Feature-Testing. In Manager's
   Transportation tab, the checked-in Manager catalog is now the source of
   truth. Use **Import addon catalog** only if intentionally importing a newer
   PlayerNav registry, then **Build transportation graph** with the existing
   mesh folder. The build publishes the validated catalog back to
   PlayerNav's modules directory and writes the separate graph to
   `data/transport-network.tsv`. No PNAV or world-index rebuild is necessary;
   audit failures remain in diagnostics.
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


## 0.9.0-test.8: integrated Navigation (automatic payment superseded)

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

The test.8 packet-driven automatic purchase experiment caused live menu
interaction problems and is superseded; do not use it. The native-menu
replacement below is the current supported behavior.

With Journey logging on, a `diagnostics/transport-journey-*.tsv` file now
records the full multimodal timeline alongside existing detailed walking
leg logs. The separate opt-in transport probe retains raw menu evidence.

## 0.9.0-test.9: native interaction and manual purchase

No transport packet injection, suppression or mutation. Packet callbacks
only observe original game events for unlocks, diagnostics and arrival.
The former automated packet sender has been replaced by a native opener.
Explicitly opt in per character via Navigation > Auto open or
`//pn transport openmenu on`. Default is off; old auto flags are ignored.
The opener checks the character, exact nearby NPC, focus, closed chat and
menu, normal player status and destination mesh. If mounted, it issues
the regular /dismount command once. It then targets the provider once,
checks its actual ID and index again, waits, and issues one Enter press
and release. Any uncertain state or timeout falls back to manual control;
no automated menu option, confirmation, forced cancel, or retry.

Once the provider opens, the destination, relevant city group where known,
HP number and expected currency/fee are shown as guidance. The shipped
registry provides 121 HP and 98 SG; available locations come from the
character's observed unlock flags, not all possible destinations.
`//pn transport menu hp` or `//pn transport menu sg` lists unlocked
candidates (up to 20; use searchable Navigation to see all). Lists are not
native cursor order. HP menus can be configured by expansion or region.
The available Windower API documents chat_open/menu_open but does not
expose the visible option labels or selected row. Consequently automated
payment is intentionally disabled pending an independently verified
native menu reader. No automatic purchase on guessed keypress counts.
References:
https://github.com/Windower/Lua/blob/dev/definitions/windower.lua
https://docs.windower.net/commands/input/
https://forum.square-enix.com/ffxi/threads/49065

Manual confirmation is user-controlled: the selected preview and refreshed
unlock/fund checks guide the trip, but a manual purchase cannot be blocked
or reversed by PlayerNav. Cross-zone auto-resume now requires a native
matching destination/currency selection and confirmation as well as the
usual correct zone and stable landing. Same-zone HP retains its native
request/completion check. Injected outgoing events are ignored. Cancelling
a trip does not close or manipulate the game menu.

**Release candidate validation (Feature-Testing only):**
1. Update PlayerNav and confirm test.9. No Manager, mesh, or transport
   graph rebuild. If the earlier packet-based build left a stuck event,
   finish/exit it normally before testing; relog if necessary.
2. Open any HP and SG once manually to refresh unlocks. Turn on
   `//pn transport probe on` if recording a supervised test.
3. Preview a cheap free city HP to another zone; Begin with Auto open OFF,
   interact manually, choose the exact destination and accept the shown
   fee. Verify arrival and resumed walking.
4. Turn Auto open ON. Repeat a same-zone HP and a cross-zone HP (e.g.
   Whitegate if unlocked). The addon should open the native provider,
   then wait for your destination selection and payment. Verify no
   unexpected input after selecting Stop.
5. Try an SG trip while mounted, with a small gil/tab cap. Verify
   dismount, opening, correct fee and native arrival; then a mixed trip
   (Escha - Zi'Tah, if the planner can reach it). If a provider cannot
   be opened, interact manually; no retry or payment is sent.
6. Test cancellation and a locked or unverified destination. Verify
   no menu interference and ordinary FFXI interaction still works.
7. `//pn transport probe off`. Send newly written transport-journey and
   transport-probe logs from diagnostics if any step fails.

The 17 rejected transport locations (12 HP, five SG) remain excluded
where the graph found no exact floor. No mesh, Manager, or Main changes.
Full automatic menu navigation/payment and retail validation remain open.

## 0.9.0-test.10: experimental regional menu navigation and opt-in payment

This build adds native Up/Down/Enter inputs, not a packet transport. It
keeps the test.9 verified NPC opener, destination mesh/funds checks and
verified arrival handoff. Original menu exchanges are observed read-only;
no event packets are generated, modified, blocked, or replayed.

- In Navigation > Trip options, **Auto menus** (or
  `//pn transport menunav on`) opens the provider and attempts to navigate
  its regional menu. This assumes regional sorting for both networks,
  initial cancel rows and filtered unlocked destinations. Turn off if the
  live layout differs, or if using expansion sorting.
- **Auto pay** (or `//pn transport nativepay on`) is independent, per
  character, and defaults to OFF. Historical packet-era auto settings do
  not migrate. The controller waits for a matching native destination
  selection and reply, checks the planned trip cap, live gil, last observed
  tabs, and available fare. HP additionally requires a matching English
  native price/destination dialog. SG uses the known normal fare schedule
  and the tabs-cost word in the captured retail selection reply as
  corroboration; free-event SG payment remains manual. The actual SG
  gil text is in the native menu and is not available via the supported
  Windower text API; price verification for SG is not equivalent to OCR.
- Confirmation defaults were confirmed by the user: HP starts on the
  negative bottom row, one Up to Yes; SG starts on the negative bottom
  row, two Up for gil or one Up for tabs. There is a deliberate pause
  between individual keys and after each Enter, no queued multi-key
  confirmation macro. Focus, chat input, native event status, NPC identity,
  timeouts, unexpected actions and manual keyboard input guard execution.
  After a wrong destination or unknown payment state, use the native menu
  manually or stop; the controller never sends an escape/release packet.
- `transport_menu_catalog.lua` groups all 219 registered locations using
  the geographic information in the public Home Point and Survival Guide
  lists (Gamer Escape, VanaDB). User screenshots establish the opening,
  top-level prefixes, several local rows and the confirmation layout.
  Full retail cursor ordering, whether unavailable regions/areas/points
  are suppressed, and per-account settings are **not yet verified**.
  The catalog is an experimental candidate; actual destination evidence
  is mandatory before any automatic payment. A real client test of both
  families, including a locked destination and a different account, is
  required before release. No rebake or Manager update is required.
  Sources: https://ffxi.gamerescape.com/wiki/Survival_Guide ,
  https://vanadb.com/warps.html and
  https://wiki.zenithxi.com/index.php/Home_Point .

### First live test

1. Update Feature-Testing and reload, check 0.9.0-test.13. Set HP and SG
   menus to regional sorting. Turn on journey logging and transport probe.
2. `//pn transport menunav on`, `//pn transport nativepay off`.
   Preview a known unlocked HP in San d'Oria, then begin Fastest.
   Verify cursor navigation stops at the intended confirmation. Confirm
   manually. Try an unlocked Survival Guide (e.g. Bastok Mines).
3. If correct, turn on `//pn transport nativepay on`. Repeat with a
   low gil cap and a nearby HP; then a paid HP and a normal Survival Guide.
   Verify selected currency, actual balance change and landing.
4. For the tabs path, set gil cap 0 and tab cap 10 or 50 depending on
   discount. Preview a route that uses a Survival Guide, review the
   preview and begin. Verify it selects tabs.
5. On failure, stop with `//pn stop`, close the native menu manually,
   turn off the probe and provide transport-journey/transport-probe logs
   in diagnostics plus the screenshot of the first incorrect menu.


## Manager general-provider catalog checkpoint

PlayerNav's current runtime transport registry and graph remain HP/SG-only. Manager 0.3.22 now defines a separate `PNPROV1` provider catalog and `PNOBS1` timestamped NPC-observation import store. These Manager-side files are metadata/evidence only at this checkpoint: PlayerNav does not yet load them, build provider edges from them, or plan additional transportation methods.

Do not copy candidate provider records into `PNLOC1` or assume that a catalog coordinate proves a live NPC is spawned, targetable, unlocked, or offers a route. Future runtime support must validate provider edge types and requirements, preserve character-specific unlock/resource constraints in the Pareto planner, and perform live provider identity checks before interaction. Existing HP/SG graph and planning behavior is unchanged.


## Automatic HP/SG journey interaction

Native Home Point and Survival Guide opening, menu navigation, and fare confirmation are enabled by default for new profiles. Existing PNUNLOCK1 profiles retain unlock observations, route mode and spending limits while migrating the three automation flags to ON. Explicit OFF preferences are stored in PNUNLOCK2 and remain respected. Use `//pn transport openmenu off`, `menunav off`, or `nativepay off` to disable individual stages. Payment remains bounded by the selected route, configured gil/tab caps, current balances, exact destination selection and retail fare evidence.

All interaction is through ordinary game targeting and native key input. PlayerNav does not inject, construct, block, or rewrite transportation packets. Before each native action it checks login, focus, chat/menu state and player event status; the menu controller also verifies the exact provider entity, zone and event. Losing focus or the verified event aborts immediately and clears queued keys. Timeouts, unexpected actions, destination mismatches and revoked fare authorization fail closed. A stopped unexpected event may leave the game's visible menu open for manual closure; PlayerNav will not guess an escape/cancel packet or send an unverified key to clear it.

Incoming menu replies are accepted by the automation controller only when their provider ID, entity index, zone and menu ID match the exact opening menu. A verified warp landing is still required before PlayerNav advances to the next route leg. Automatic menu navigation requires the provider's regional sorting; if PlayerNav cannot build a verified menu path, it stops before sending cursor input rather than falling back to manual or guessing positions.


## 0.9.0-test.12: automatic HP/SG route execution

- Native Home Point / Survival Guide opening, regional menu navigation and bounded fare confirmation are enabled by default. PNUNLOCK1 character profiles preserve unlocks and route budgets while migrating automation defaults; PNUNLOCK2 stores explicit preferences.
- Targeting, dismounting and menu input are issued only through ordinary Windower commands/native key input. No transportation packet is generated, injected, modified, blocked or replayed.
- Native inputs require current login, game focus, closed chat, correct menu-open state and player event status. Each menu reply must match the exact provider entity ID/index, zone and menu ID.
- Focus loss, unexpected event/provider, wrong selection, unexpected fare, invalid reply, revoked budget or timeout stops the journey and clears PlayerNav's active transport task. PlayerNav deliberately does not guess an Escape/cancel action to close an unexpected native event; close the visible game menu normally before retrying.
- Automatic payment is restricted to the selected route's planned fare, configured gil/tab caps, current balances, and existing HP/SG retail evidence. Verified landing is still required before the next route leg starts.
- CI: Lua 5.1/LuaJIT regression and syntax suite plus Windows updater recovery suite passed for the preceding implementation checkpoint. The version bump itself is documentation/metadata only; retail interaction still requires supervised in-game testing.


## 0.9.0-test.13: bounded provider-target retry

- The native opener now allows up to three ordinary Windower targeting attempts when the live target has not yet settled on the provider.
- Every attempt revalidates the current provider NPC; Enter is still sent only after the target's exact entity ID and index match the provider selected from the live zone scan.
- Persistent mismatches stop with expected and actual target names, IDs and indexes in the diagnostic message. No menu input or payment follows a mismatch.
- This addresses delayed/failed native target acquisition without weakening provider identity checks. Supervised retail testing is still required to confirm whether the retry resolves the reported client behavior.


## 0.9.0-test.14: exact entity packet targeting

- Provider targeting now uses the live entity's exact ID and index through
  incoming 0x058, matching AutoAttack's direct target-update method. This
  avoids relying on display-name commands for numbered Home Points.
- Before injection, PlayerNav rechecks login, focus, closed chat/menu,
  normal player status, provider name, live entity ID/index and targetability.
  Failed or stale lookups abort without interaction.
- The bounded retry and exact target verification remain in place. Enter is
  sent only after the live target matches the provider ID/index. Destination
  selection and fare confirmation remain separate stages.
- This changes targeting only; supervised retail-client testing is still
  required to confirm target update and subsequent native menu opening.


## 0.9.0-test.16: hidden Home Point exchange (select_reply timeout)

- Reported failure: `Home Point packet exchange timed out (select_reply)`. The
  destination packet was sent but no 0x05C reply was seen before the timeout.
- PlayerNav already sent the same packets as AutoAttack/SuperWarp, but left the
  opening 0x034 visible, so the game client ran its own Home Point menu while
  packets were injected into the same event. AutoAttack and SuperWarp hide that
  menu. PlayerNav now does too, for automatic cross-zone Home Points only.
- After the final packet, completion is now the zone change itself. Earlier
  builds waited for another 0x05C, which neither reference addon expects, and
  would have rejected the arrival as an unverified warp.
- A stopped, cancelled, interrupted or timed-out hidden exchange now ends the
  event on the server (cancel answer plus client release), because there is no
  visible menu left to close by hand.
- The hidden exchange checks login, character, zone and the live Home Point. It
  no longer needs an open menu, closed chat or window focus. Opening the Home
  Point still needs focus. Any key press before the final packet cancels.
- With `nativepay off`, cross-zone Home Points use the visible game menu so the
  fare can be approved by hand. Survival Guides and same-zone Home Points are
  unchanged and still use native keys.
- This supersedes the earlier "no packets are injected or blocked" statements
  for cross-zone Home Points.
- Tests: end-to-end coordinator run against a simulated server, plus repairs to
  transport, transport_automation, transport_packet_driver and navigation_gui
  tests that were already failing. Not yet verified in the retail client.


## 0.9.0-test.17: match AutoAttack's opening step (chapter_reply timeout)

- Reported failure on the hidden exchange: timeout at `chapter_reply`, the first
  reply. Packet fields and order already match AutoAttack; the remaining
  differences were how the Home Point is opened and a 0.2s gap after the update.
- For hidden cross-zone Home Point warps, PlayerNav now opens the Home Point with
  the 0x01A talk packet instead of a real Enter key, which left the client
  waiting for the menu being hidden. Other providers still use Enter.
- The update and chapter packets are now sent together.
- A repeated opening packet for the same menu stays hidden and no longer
  restarts the sequence.
- A failed exchange prints one `HP diagnostic` line: how the menu was opened,
  packets sent, replies received and any packets the client sent itself.
- Not yet verified in the retail client.


## 0.9.0-test.18: AutoAttack warp method replaces menu automation

- Automatic Home Point and Survival Guide warps now use a port of AutoAttack's
  "aa nav" runner (itself a port of SuperWarp): talk to the NPC by packet, hide
  the menu, answer it by packet, wait for the zone change. This covers Home
  Points to another zone, same-zone Home Points with known landing data, and
  Survival Guides paid with gil or tabs. New file: `modules/transport_warp.lua`.
- Removed: Enter-key opener, cursor-key menu driver, the test.16/17 packet driver
  and the regional menu-order catalog (`transport_automation.lua`,
  `transport_menu_driver.lua`, `transport_packet_driver.lua`,
  `transport_menu_catalog.lua`). Regional menu sorting no longer matters.
- Packet steps are scheduled the way AutoAttack does it, with its 3s reply limit
  and one automatic retry. There is never a retry after the paying packet.
- Unlock, source and fare are checked when the menu opens, before any choice.
  The fare and trip limits are checked again right before paying.
- No keys are pressed during a warp, so window focus, chat and key presses no
  longer affect it. `//pn stop` cancels and closes the event.
- `openmenu`, `menunav` and `nativepay` are replaced by
  `//pn transport auto on|off` (one Auto warp button). It is on when menunav and
  nativepay were both on. Off means you use the visible game menu yourself;
  key presses no longer cancel a manual warp.
- Same-zone Home Points without landing data still use the visible menu.
- A failed warp prints a `WARP diagnostic:` line listing every step.
- Supersedes the native-input and no-injection statements above. Not yet
  verified in the retail client.


## 0.9.0-test.19: Unity, Escha and Adoulin Waypoints

- test.18 Home Point warps were confirmed working in the retail client.
- New warp types, using the same hidden-menu runner and SuperWarp/AutoAttack
  packets: Unity NPCs (49 zones, 100 accolades), Undulating Confluences and
  Dimensional Portals into Escha - Zi'Tah, Escha - Ru'Aun and Reisenjima, the
  confluences back out, Etched Rock to and from Reisenjima Sanctorium, Eschan
  Portals / Ethereal Ingresses (silt), and Waypoints (kinetic units).
- The planner mixes them with walking, Home Points and Survival Guides. Previews
  list the extra currency. Gil and tab caps do not apply to these currencies.
- Switches: `//pn transport unity|escha|waypoint on|off`, also under Trip
  options. They need Auto warp ON. Search has Unity, Escha and Waypoints filters.
- Unlocks are learned by opening one Waypoint, Eschan Portal or Unity NPC. Unity
  zones without an unlock flag and Escha entrances are offered before that.
- No Manager rebuild: `modules/transport_extra_data.lua` holds points placed on
  the walk meshes and measured distances to zone lines, HP and SG.
- Unity and Escha landings are accepted anywhere in the right zone; walking then
  continues from the actual position.
- Not included: leaving Reisenjima by its Dimensional Portal (destination not
  known), Enigmatic Devices, rune waypoints and Proto-Waypoints. La Theine and
  Konschtat portals are not reachable on foot in the current meshes, so routes
  into Reisenjima use Tahrongi Canyon.
- Costs shown are estimates (portal discounts are not modelled). The new types
  are not yet verified in the retail client.


## 0.9.0-test.20: Proto-Waypoints, Enigmatic Devices, Runic Portals, Abyssea, NPC search

- Proto-Waypoints: from Ru'Lude Gardens, Selbina, Mhaura, Rabao and Norg to each
  other and to the Geomagnetic Founts (kinetic units). One way for the fields.
- Waypoints now include Lower Jeuno and the four one-way Enigmatic Devices (Rala
  Waterways, Cirdas Caverns, Yorcia Weald, Outer Ra'Kaznar; 150 kinetic units).
- Runic Portals: Whitegate to the six staging points (200 imperial standing, free
  for captains) and back. The walk mesh does not join the stairs below the
  Whitegate portal, so PlayerNav runs the last 8 yalms straight up them. With
  assault orders active the portal opens another menu and the trip stops.
- Abyssea: city NPCs to the field maws (200 cruor), maws in and out, and
  confluxes inside the nine zones. Entry still needs the game's own requirements.
  Empyreal Paradox is not included.
- Search finds NPCs in every zone: about 4,200 in 242 zones, from
  `modules/npc_directory.lua`. Select one to travel to it like a mark, or use
  `//pn transport preview <NPC name>`. Doors, `???` spots and NPCs that cannot be
  reached on the mesh are left out. Positions are server data, not live sightings.
- Switches: `//pn transport unity|escha|waypoint|proto|runic|abyssea on|off`.
- Currency amounts in previews are estimates; conflux and portal discounts are
  not modelled. The new types are not yet verified in the retail client.
