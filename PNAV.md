# Testing a local navigation mesh

## In-game panel

Click the compact `[PN]` button or use `//pn gui` to open PlayerNav's
panel. Drag the PlayerNav title to move it. Click the separate Minimize
button to collapse the panel, or use `//pn gui hide` to hide it entirely
and `//pn gui show` to reopen it. The compact PN button can also be dragged.
The default font size is 18 points. Use the title bar's - and + buttons
or the Smaller and Larger buttons in Settings. You can also type
`//pn gui size 22` (any whole number from 10 to 32), or
`//pn gui size reset` to return to 18. Both size and position persist
in `data/gui-position.tsv`. The panel adapts to the game window and
provides Up/Down controls and mouse-wheel scrolling on longer views.
If the requested size cannot fit the window width, the font is reduced
to fit, without changing your saved preference. Use `//pn gui reset` to
restore both the position and font size if needed. The panel uses fixed
rectangle controls, so the whole button is clickable and text measurement
does not affect layout. Changes to a view redraw only the affected controls.

- Marks: browse named destinations, select one to see its coordinates,
  preview its route or visit it. Choose New mark to save your current
  position, Rename for the selected destination, or Delete and confirm
  to remove it. The session mark is shown separately when available.
  New mark captures your position when clicked. New mark and Rename open
  native FFXI chat input with `//pn editname ` prefilled when the chat-open API confirms it is closed. Old buffer text does not block editing.
  Type the name and press Enter. If the input does not open, type
  `//pn editname Your Name` manually. Letters, digits, spaces, hyphens and
  underscores are accepted (up to 80 characters). Cancel closes the dialog;
  Escape closes the game's chat input. No global keyboard block or game
  movement key interception is used. The delete confirmation remains in
  the overlay. Existing `//pn mark` and `//pn rename` commands work.
  Select a mark and choose Copy location code to share it. Friends opens
  the independent friend list and location request controls.
- Travel: current zone, mesh status and the existing walking travel commands.
- Journey: navigation status, planning stage, remaining route points when
  available, stop button and latest journey log path in chat.
- Settings: adjust panel font size, enable or disable journey logging while idle, or hide the panel.

The panel can be opened while walking. Starting another route, editing
marks or changing logging requires the current task to finish or be stopped.
No mesh rebake or AutoAttack changes are required.

## Locations and travel

A session mark lasts until logout, addon reload or replacement. Named marks
created with `//pn mark <name>` persist in `data/destinations.tsv`. Check `//pn status`
for zone, coordinates and map ID when available. Zoning clears the trail.
Within a zone, `//pn return` can cross connected map boundaries.

### Shareable marks (0.9.0)

- `//pn export Fishing Spot` prints its location code and copies it to the
  Windows clipboard when the Windower clipboard API is available.
- `//pn import CODE` saves it under a unique zone-based name.
- `//pn import CODE Fishing Spot` uses the supplied name. Existing marks
  are not overwritten. Rename or delete via Marks if needed.
- Codes are 20 case-insensitive Base32 characters (optional hyphens), with
  a version, zone, signed XYZ to 0.01 yalm, optional map ID, and checksum.
  Supported coordinate range per axis is -5242.88 to +5242.87 yalms.
  A code is a location, not a secret/password or proof of identity.
  No player name is encoded. Import does not require a mesh; previewing
  or visiting still requires the normal local navigation data.

### Friend location snapshots

On first load only, if `data/friends.tsv` is missing, PlayerNav reads the
literal `local party = { friends = { ... } }` table from an available local
AutoAttack `aa_config.lua` (addon root, data, or modules). Only character
names are read; it never evaluates the file, modifies AutoAttack, or
requires it to run. With no matching configuration, it creates an empty
list. An existing list, even intentionally empty, is never repopulated.

In Marks > Friends, choose a character, then Request location. Both players
must use compatible PlayerNav versions, have each other in their own friend
lists, and the responding player must explicitly enable location sharing.
Sharing defaults **off** per character and persists locally. The responder
sends a single coordinate snapshot at request time via an ordinary in-game
tell. No server, periodic broadcasting, or remote commands are involved.
PlayerNav saves the reply as a new named mark (e.g. `Alice snapshot`, with
numeric suffixes to avoid overwriting). Preview or visit that mark normally;
it does not move when the friend moves. A reply is not authenticated beyond
the game's tell sender and matching short-lived request ID. No reply after
15 seconds means unavailable, not necessarily offline.

Commands:
- `//pn friends` — list character names and current sharing status.
- `//pn friends add NAME` / `//pn friends remove NAME` — manage locally.
- `//pn friends share on` / `//pn friends share off` — opt in/out.
- `//pn friend NAME` — request a snapshot.
- `//pn friends cancel` — discard the pending request.

No native PlayOnline friend list API is assumed. The 0.8-era legacy
AutoAttack-assisted `find`/farm commands are unchanged; new friend marks
use only PlayerNav peers. The tells may be visible in chat.

### Native travel

Run `//pn route 231` to preview a region-connected zone sequence and validate its first exit,
then `//pn travel 231`
to walk there and stop on arrival. Exact English zone names also work.
To reach a saved position, use `//pn mark`, leave the zone, then
`//pn route` and `//pn return`. The alias `//pn return travel` also uses
native walking. Cancel with `//pn stop`. Only `//pn return aa` explicitly
delegates the zone portion of a return to AutoAttack.

The bundled zone-line catalog contains directed walking candidates. It
matches reciprocal zone lines to landing points and excludes same-zone
transfers, unpaired lines and unusually short or long approaches. These
are possible connections, not verification that an exit is open. The
supplemental catalog restores reciprocal connections with approaches up to
32 yalms, including Jugner Forest–La Theine Plateau. Every long gate still
requires the same mesh-floor/trajectory validation and bounded crossing. There is
no automatic door, event, warp or ferry interaction.

The planner considers installed zones only. PlayerNavManager's world audit
writes `data/world-index.tsv` (PNWORLD2), including catalog and mesh
fingerprints, validated directional gate pairs, and unique-floor corrections.
PlayerNav prefers these offline results. It checks fingerprints only for
zones on candidate routes, and uses the loaded mesh bytes directly for the
player and destination. A matching audit's rejected pairs are not re-scanned
at runtime. Missing/stale index data and locally learned gates instead use
live connectivity and crossing checks. A stale zone does not invalidate
matching indexes for other zones. Original PNAV files and existing PNWORLD2
indexes do not need to be regenerated for this behavior. The supplemental
catalog has a separate fingerprint: old indexes still certify legacy gates,
while newly added gates are validated live until you next run the Manager
world audit. A new audit uses the existing exported meshes (no rebake).

The planner checks the actual starting floor and requested destination floor,
supports parallel gates and re-entering a zone through a different entrance,
and minimizes zone changes with estimated walking distance as a tie breaker.
Compact region sets are reused within the planning task; only the player's
full mesh is kept in the normal cache. A five-minute planning budget and
`//pn stop` bound the search.

A verified rejection means the offline audit found no usable connection
between those specific gates on the installed mesh; it does not establish
that the physical in-game road is impassable. PlayerNav won't invent a
connection across separate baked regions. The journey trace records
`WORLD_INDEX` fingerprint results, `WORLD_CANDIDATE` proposed routes,
`WORLD_REJECT` rejected gate pairs, `WORLD_GATE` live crossing failures, and
`WORLD_STATS` counts of fingerprints checked, live zones inspected, indexed
pairs used, rejections and stale zones. New journey traces and their rotation
index are written to `PlayerNav/diagnostics/`, as is the optional chat diagnostic; the Manager world audit save
dialog defaults to the same folder. The installed `data/world-index.tsv`
is navigation data, not a log. Old traces in `data/` are preserved, and
`//pn log last` finds them until a new journey is recorded.

At the start of each leg PlayerNav still checks the actual player floor,
validates the approach and samples the crossing. The selected gate is kept
rather than substituting an unverified parallel arrival that could strand
the rest of the trip. It stops if the connection fails these checks,
travel stalls, or the wrong zone loads. Gate-region connectivity is not a
guarantee that an exit is open in-game. A* handles the local walk and
final mark. Existing PNAV files work without modification and no online
lookup is needed.

### Optional manual override

If a link is missing or inaccurate, stand 4–8 yalms before a walking
exit, run `//pn learn`, and walk straight through within one minute.
The most recent recording in `data/crossings.tsv` overrides that direction
only. Avoid warps, menus and drops. No training is needed for catalog
links that pass the checks. A learned gate with no matching catalog landing
can still be used to travel directly into its destination zone. To avoid
unverified routes, it cannot be used for onward walking or a named mark
until its landing is known.

### Data provenance

`modules/zone_lines.lua` is an adapted data table generated with
`tools/build_zone_lines.py` from Xenonsmurf/FFXI-DATS, Info/Zone Lines.json,
revision 20fc53f44e86a4cf1b533e1e75858447ad591955, blob
2cdb751547d99df84d58ba7c78b2093eb43d6409. The source link is in the table.
See THIRD_PARTY/FFXI-DATS-LICENSE for the GPL v3 text.

### Local approaches

Target a nearby NPC and run `//pn npc`, or specify its exact name after npc.
The approach does not interact. With a detected player and a zone mesh,
normal follow and search prefer mesh routes. Discovery and special travel
still use existing routines.

While idle, `//pn snapshot` replaces data/<zone>.points.tsv with your
position, any local mark and nearby targetable NPCs. Load it in Manager
0.3.1 or later. This is local and records one instant.

## Mesh setup

Use PlayerNavManager to export a PNAV v1 mesh to the live PlayerNav data folder.
The addon preloads the current zone while idle after loading or zoning.
It prefers the English Windower name followed by a space, hyphen, space and ID
(e.g. `Northern San d'Oria - 231.pnav`), then tries `231.pnav`. Check
`//pn status` for the selected file. No rename is needed for existing meshes.

* Use `//pn mesh` only for diagnostics or to refresh after replacing a file
  while still in the zone.
* Optional `//pn maps` asks Windower for the internal map ID at each polygon
  center. Remain in the zone until it finishes. Reopen the PNAV in Manager
  to see the map list. Keep the small .pnav.maps index alongside it. Reindex
  after rebaking. Navigation always retains the full graph across maps.
* Use `//pn mark`, walk away, and stand still for `//pn route` to preview A*
  without moving. A missing floor match or disconnected mesh stops the attempt.
* Use `//pn return` to walk the route. With no file at mark time or return,
  the existing trail or Tomb grid applies. Check for the PNAV A* message.
* `//pn goto X Y Z` walks to an explicit FFXI coordinate on the current mesh.
* `//pn stop` cancels planning or movement. Avoid other movement tools during tests.

The experimental follower prefers a stable forward target through up to six verified shared edges (12 yalms), falls back to portal midpoints when the straight segment is not safe, and may replan on a
confirmed blocked crossing, and stops if it cannot recover. Watch the first runs. Geometry
can disagree with live doors, drops and obstacles. No special interactions,
AutoAttack, player search or farm changes are included in this test.

For offline tests run `lua tests/pnav.lua demo.pnav tomb.pnav` from the repo root
using default Manager exports. The second file is optional.

### Floor diagnostics and manual recovery

`//pn route` prints Here and Goal with live XYZ, interpolated mesh Z, polygon,
and region (polygon count). Different regions lack a baked connection. When a moving route stops for a
floor or corridor departure, the journey log includes a ROUTE_EXIT event
with the exact final position, expected and actual polygon, height error
and remaining waypoints. A late game position sample may also be recognized up to six crossings ahead of the cursor when every intervening reciprocal portal is within 2.5 yalms, the portal layers agree, and the full-mesh floor probe identifies the exact upcoming polygon. This records observed progress as `ROUTE_CATCHUP`; it does not authorize an unverified movement shortcut. The follower may look through up to six portals only when the straight segment crosses each actual reciprocal shared edge in order and sampled detail heights remain continuous; a conservative two-portal and midpoint fallback remains available. If it is found on one of the two recently
traversed polygons at a matching floor, it can restore the discarded
waypoint(s) without restarting the journey. `ROUTE_RECOVER` records this
event. Recovery is bounded to two retries per transition and eight per leg;
after the retries are exhausted, a matching recent polygon can identify the
failed directed crossing. A confirmed stall on the current polygon can also
trigger local replanning. The follower stops moving while calculating an
alternate path to the same goal or exit, avoiding only the failed directed
portal for the current leg. Before resuming, the follower waits for the
position to settle and verifies that it is still on the planned start. If a
late position update lands across the failed portal, a verified reverse
crossing is prepended when available; unrelated floors still stop. Up to three
alternate routes per leg are allowed.
`ROUTE_DETOUR`, `ROUTE_DETOUR_READY` and `ROUTE_DETOUR_FAILED` record these
attempts. Unrelated polygons, missing floors, and exhausted or impossible
detours still stop movement. If the player moves onto a directly adjacent
polygon at the matching floor, near the real shared edge, local A* can
rejoin the original goal/exit (three bounded rejoin attempts per leg,
without assuming that a portal was blocked). Neither mesh files nor the
world index change.

`PERF` records aggregate navigation callback timing, observed prerender
intervals and Lua memory every five seconds or on stage changes. These
are not a GPU benchmark or proof that PlayerNav caused low FPS. The
packed loader validates detail vertices without eagerly decoding every
float, and a bounded active-corridor detail cache avoids repeat decoding.
Only near-identical overlapping surfaces at the exact XY can substitute for
one another. Endpoints still require a height error below 1.25 yalms.
If a bake misses part of the road, `//pn retrace` explicitly follows your
recorded walk back to the mark outside zone 190. This is a separate test,
limited to a continuous trail of up to 600 points and a start within 120 yalms.
PNAV never automatically switches to the trail after a planning failure.

Optional third test argument is the Northern San d'Oria 13,459 polygon bake.

### Corner starts and destinations

When there is no polygon at the starting XY, the addon can enter a single
nearby boundary polygon within 0.70 horizontal and 0.45 vertical yalms.
It first plans the full route. Preview never runs, and a blocked entry stops
after one second. For return, route and goto, a destination just beyond the
edge allows 0.55 horizontal and 0.45 vertical yalms. The endpoint is slightly
inside the single eligible polygon. The original mark is preserved. Arrival
reports horizontal distance to the requested point. This cannot prove
that the small gap is free of live obstacles. Use //pn stop to cancel.
The fourth test argument is the filtered 2,180 polygon Northern San d'Oria bake.

### Persistent named destinations (0.8.3-test.1)

- `//pn mark Camp` saves a named coordinate without changing the session mark.
- `//pn marks` lists saved destinations; `//pn return Camp` or `//pn visit Camp` navigates there using PNAV, including across zones.
- `//pn route Camp` previews the route. Named destinations take precedence over zone names for this command; use `//pn travel <zone>` for zone travel.
- `//pn rename Old Camp => New Camp` renames; `//pn unmark New Camp` deletes.
- Names are case-insensitive, shared across characters using this addon installation, and cannot overwrite existing names. Use visit for names such as aa or travel that conflict with legacy return options.
- Local data/destinations.tsv is an append-only journal. Keep it when updating the addon. Named destinations require installed meshes; unnamed marks and trail retracing are unchanged.

### Journey dashboard and route atlas (0.8.8-test.2)

Open **Journey** while previewing or visiting a destination. The ordered area
list includes repeated areas, the current leg, and completed legs with their
actual elapsed time. The header gives remaining ETA, estimated total trip
duration, elapsed time, horizontal distance, progress, movement speed, sampled
stationary time and recovery counters. Completed or stopped trips and route
previews remain visible until a new PNAV journey starts; logging is optional.

Select **Show route map** to display the full journey atlas. Every area has its
own numbered mesh panel, connected in traversal order (including re-entry into
the same zone). Cyan marks the current route, green completed legs, gray
future mesh previews, and gold dashed lines estimated future paths. The white
marker is the player's live position. **Current zone** shows a single
local map; **Entire journey** restores the full overview. Scroll within the
Journey tab to see additional analytics; Stop Navigation remains accessible.

Zones have independent coordinate systems. These panels are schematics of
the existing coarse mesh corridor and neighbors, not a single geographically
registered world map or the official FFXI map. Stacked floors can overlap.
Future sections initially use known arrival/exit coordinates or an unknown
path indicator. A cooperative coroutine loads and calculates one missing
future leg at a time, outside the live zone cache, with a small per-tick
budget. As of 0.8.10-test.6 it saves the actual route in the active itinerary,
as well as the map and distance. Balanced/Low impact background preload
also fills gaps when the panel is closed or Current zone is selected.
Off disables this extra background planning, but Entire journey can still
request previews. It never starts movement or changes the selected zone
sequence; live planning and zoning take priority. Predicted arrivals and
exits remain estimates until the live route is validated; completed compact
tiles remain.
No mesh rebaking, Manager changes, map assets or world-index regeneration
are required. Four rotating atlas BMP files in `PlayerNav/cache/` are
separate from meshes and diagnostics. No per-frame rasterization occurs.

Current-leg ETA uses live mesh waypoints; future ETA uses the calculated
preview distance where available and otherwise a rough direct distance.
Missing coordinates are shown as unknown. Estimates include an adaptive zone
transition allowance and observed (or initially assumed) speed. Combat, doors,
live obstacles and detours may change the actual travel time.

### Optional game map images (0.8.8-test.5)

PlayerNavManager 0.3.14 adds **Game maps**. It reads the local FFXI
installation's file tables and map textures, producing full-size PNGs in
`PlayerNav/data/map-images/`. No game assets are distributed with the addon,
no game files are written, and no mesh rebake or world-index update is needed.
The importer uses 640 known zone/map file IDs; zones without a catalog entry
or with an unsupported DAT format remain on the fallback mesh view.

1. In Manager, confirm the PlayerNav installation on **Installation**, then
   open **Game maps**. Auto-detect FFXI or browse to the folder containing
   `FTABLE.DAT` and `VTABLE.DAT`.
2. Import a test zone (the San d'Oria button selects 230, 231, 232) or leave
   the zone filter blank to import all cataloged maps. Existing cache files
   are verified and skipped; Refresh is explicit.
3. Reload PlayerNav. Under **Settings → Zone map images**, choose
   **Enable game maps**. The existing `//pn ffxidb on|off|status` commands and
   preference in `data/ffxidb-map.txt` remain compatible.
4. Start navigation and open **Journey → Show route map → Current zone**.
   `//pn ffxidb status` reports the current zone, map, pixel position and
   resolved image source even before starting a route.

Existing full-square user override images under
`Windower/plugins/FFXIDB/map/maps/` (also `map/`) take precedence over the
local import. The filenames are `<zoneID>_<mapID>.png`, `.jpg`, or `.bmp`.
The game plugin itself is optional. Images are read only; no plugin commands,
injection, or changes to FFXIDB are needed. The generated PNG / override
image is aligned to the 512-pixel map canvas using Windower's
`windower.ffxi.get_map_data(x,y,z)` for the active zone. Different floors
and invalid points break the route line. The live player marker uses that
same coordinate source. If the image or coordinates are missing, the
existing mesh visualization displays automatically. Client-side alignment
and texture rendering still require in-game verification.

### Entire journey with imported maps (0.8.8-test.6)

With Manager 0.3.15 or newer, run **Game maps** once more (no Refresh
needed). Manager backfills compact 192-pixel map tiles and extracts
coordinate transforms from the installed client's map metadata, matching
many independent catalog file IDs before accepting the table. Reload the
addon and select **Journey → Show route map → Entire journey**. Each area
gets its own map panel in travel order; green routes are completed, cyan
routes are planned/current, white marks the player, and gold marks leg
destinations. Upcoming routes fill in as the budgeted preview worker
calculates their mesh paths. No additional mesh bake or world index is needed.

The atlas uses locally imported stock thumbnails; the Current zone view
still supports optional FFXIDB image overrides. The active leg uses live
Windower projections; completed legs retain those when available. Offline
projection is restricted to single-map zones; missing or ambiguous
multi-floor maps fall back to mesh cards. A map count shows how many legs
have actual game maps. The display is an ordered route, not a geographically
stitched world map or an overlay on the native circular FFXIDB minimap.

In 0.8.10-test.5, **Compact view** fits the map to the panel width whenever
the viewport allows it, while keeping the stop button and ETA visible. The
whole-journey atlas uses a wider serpentine grid (seven zones fit in two
rows). Imported maps use their original 192-pixel scanlines for journeys
of up to 18 legs; longer trips use smaller cards. Single-map offline
projections validate route vertices directly; live floor checks are
unchanged. Old saved atlas images are refreshed once, but saved routes
and imported maps are preserved. Journey logs include both
`MAP_TIMING` (composition) and `MAP_TEXTURE_TIMING` (Windower upload).
No Manager update or reimport is required.

Offline map metadata layout reference:
https://github.com/loonsies/boussole/blob/main/src/map.lua

References:
- https://docs.windower.net/plugins/ffxidb/
- https://github.com/Windower/Lua/wiki/FFXI-Functions
- https://github.com/Windower/ResourceExtractor/blob/master/MapDats.json
- https://github.com/Windower/ResourceExtractor/blob/master/MapParser.cs

## Lossless storage envelope (0.8.8-test.4)

PlayerNav can read both normal PNAV v1/v2 and **PNC1** optimized files. The
filename remains `.pnav`; raw and optimized zones may coexist. Use
PlayerNavManager 0.3.13 or later, **Mesh compression**, to convert existing
meshes into a separate folder. No geometry is rebaked or quantized. Keep the
original folder until the new files have been verified and tested in game.
Both profiles preserve the exact original PNAV bytes, so the existing
PNWORLD2 world-index fingerprints remain valid. Keep associated `.pnav.maps`
files, `.points.tsv` files and `world-index.tsv` alongside the meshes.

- **Fast** uses independent LZ4 blocks to reduce decoder work.
- **Compact** uses independent raw DEFLATE blocks for a smaller footprint,
  at greater CPU cost. Neither requires an external Lua DLL.
- Original PNAV is retained when compression would increase the file size.
- Decompression yields cooperatively and bounds output to 64,000,000 bytes
  before parsing. Each block has an Adler-32 corruption check.
- Load performance depends on the zone and runtime. Benchmark in Manager
  for file sizes, then pilot a few zones in game before converting everything.
  Manager timings are native .NET timings, not Windower startup timings.

PNC1 binary envelope: four ASCII bytes `PNC1`, uint32 original byte length,
then consecutive blocks with uint32 raw length (65,536 except final), uint32
stored length with high bit set for LZ4, uint32 Adler-32 of the original block,
and payload. All integer fields are little endian. Equal raw/stored lengths
mean uncompressed bytes (high bit clear). Shorter blocks without the high
bit contain RFC 1951 raw DEFLATE. No trailing bytes or expanding blocks are
allowed. World routing hashes the decoded PNAV, never the container.

## Offline gate routes (0.8.9-test.1)

Manager 0.3.16 adds **World Connectivity → Precompute gate-to-gate routes**
(enabled by default). Validate All Zones reads existing raw or compressed
PNAV meshes; no geometry rebake is required. It exports catalog/mesh-bound
directional corridors under `data/gate-routes/` and cost rows in the
existing `world-index.tsv`. Keep the two together when replacing the data
directory. The old index reader ignores the extra rows.

PlayerNav selects the itinerary live using a weighted graph of incoming
gates. The cost combines stored horizontal corridor distances, current
position-to-exit and estimated arrival-to-destination walking paths computed
from the live mesh, and a zone transition allowance (60 equivalent yalms).
Unknown legs use rough estimates and the original region validation; stale
selected costs are excluded and selection is repeated. This is an estimated
travel cost, not a guarantee of the globally fastest journey in a changing
world.

Chosen cached middle legs supply map waypoints and distance without loading
and searching their full meshes again. The current and final legs are also
planned from actual/predicted positions before departure when a matching
index is present. A cached corridor is reconstructed from the live mesh only
if the fingerprint, actual start/goal polygons and all reciprocal links
match. The usual live crossing checks, movement readiness, stuck recovery,
detours and A* fallback remain in force. Since 0.8.10-test.6, an actual
arrival on a later polygon of the certified corridor can use its remaining
suffix, or attach through one reciprocal portal near its beginning. The
verified corridor proves the route to the exit without a full component
scan; short crossing samples are still verified on the loaded mesh. Stale
hashes, invalid/missing routes and unrelated arrival polygons use normal
planning. The active itinerary is retained in memory across zoning, not
across addon reloads or logout. The usual three-second settle allowance,
mesh verification and movement readiness checks remain; they are not A*.

Journey diagnostics include `ROUTE_CACHE` when a missing future corridor is
stored, and `ROUTE_RESUME` (exact/suffix/adjacent or a fallback reason) when
arriving. Successful reuse prints `PNAV cached` rather than `PNAV A*`.
No Manager update/rebake/reindex is needed. Cache generation and cost-based
routing are independent of the opt-in map image feature.

### Release candidate stabilization (0.8.10-test.7)

- Recheck the current zone and player position after cooperative route planning
  completes, before publishing a movement command. If the origin moved beyond
  the existing tolerance, stop and request a new plan.
- A goal or zone exit must be reached on its verified corridor polygon. A
  transient off-corridor sample cannot issue a new steering command or report
  an arrival solely from XY proximity. The existing recovery/detour budget
  and zone-line validation remain unchanged.
- Give the post-zone movement confirmation its own bounded deadline once
  local planning completes, instead of charging planning time to that check.
- Preserve the ultimate destination in resumed-preview journey logs, include
  the addon version, and exclude discontinuous position samples from walking
  statistics. Finish an active frame capture on logout or addon unload.
- Profile all render phases (including idle and zone settling), guard the
  movement callback, and reject malformed saved preview indexes before GUI
  review. Existing mesh, route-cache, preferences and mark formats are unchanged.

This is a testing-branch candidate, not a stable release. The automated
suite uses synthetic/mocked Windower fixtures; real zone transitions,
mounted travel, GUI responsiveness and navigation recovery require a
supervised in-game acceptance run.

### Release candidate follow-up (0.8.10-test.8)

- Stop steering immediately on a missing corridor sample. After a brief
  debounce, recover only a unique same-height boundary miss of at most
  0.15 yalms that is connected to the next few reciprocal corridor polygons.
  Settle, revalidate and replan before a short bounded entry; at most two
  attempts per leg. Larger gaps and wrong floors still stop. Diagnostics
  include `reason=boundary` and `ROUTE_EDGE_REENTERED`.
- Park cold compressed mesh decoding before it begins in optional preload
  and future-route workers during active navigation. Cached/uncompressed
  preloads still work; the parked next-zone loader resumes on arrival.
  Stationary planning can take longer, and Lua GC/native calls remain
  non-preemptible. No new mesh format or data conversion is required.
- Arrival-only destination cards use a verified single-map offline
  projection or live map lookup and display the actual marker without
  inventing a route. Unknown floors/assets retain the schematic fallback.
- Hover over the Current zone image and scroll up/down for 1x–4x zoom.
  Zoomed views use cached cropped imported atlas tiles (or mesh fallback
  when no suitable imported tile exists), with marker clipping. The
  viewport is fixed at render time; the next leg resets zoom. Entire
  journey and ordinary GUI scrolling are unchanged. At 1x, the existing
  live full-resolution/FFXIDB override image is retained.

Targeted in-game checks: Jugner -> Batallia, arrival maps, local zoom,
cached route and cold preload profiling. Main remains at its existing
release until supervised acceptance passes.

### Release candidate follow-up (0.8.10-test.9)

- Disable current-zone scroll zoom. Current-zone imported full-resolution
  textures and route overlays remain available; the entire-journey atlas
  and ordinary Journey tab scrolling are unchanged. No low-resolution
  zoom tiles are requested.
- Avoid the verified test.8 Jugner terrain crossing 10811 -> 10798 only
  on the matching mesh payload (3,269,333 bytes, fingerprint 976496386).
  The alternative is approximately 1,002.7 yalms versus 970.9 before;
  in-game traversal still needs confirmation.
- Learn modest height misses near a reciprocal outgoing portal only from
  a recent verified movement sample on the same polygon. Stop steering,
  wait briefly for a verified floor, and replan if it returns. A persistent
  mismatch still stops; walk back to verified ground before retrying.
  Up to 128 learned directed exclusions are saved in local
  `data/terrain-avoid.tsv`; they are fingerprint-scoped and applied to A*
  and cached corridors. To reset learned exclusions, unload the addon
  and delete that file. The built-in Jugner exclusion remains.
- Log cold future-zone load stages separately as `MESH_LOAD_TIMING`
  (read/decode/vertices/polygons/detail/cache). Retain cooperative reads,
  exact fingerprints and the moving decode guard; the test.8 cold
  two-zone delay is not yet proven resolved. No rebake required.

Acceptance: repeat Jugner -> Batallia mounted, verify full-resolution
Current zone and Entire journey maps, and check the latest diagnostics
for any remaining stop or long load. Main is unchanged.

## Transportation release candidate (0.9.0-test.9)
See [TRANSPORTATION.md](TRANSPORTATION.md) for the separate Manager graph,
character unlock detection, three route alternatives, budgets, assisted
warps, native interaction opt-in and the offline simulator. Navigation replaces the
separate Travel and Journey tabs. Find destination opens a docked search
panel (full-panel fallback on small windows). The search accepts zone IDs or
names, saved marks, Home Points and Survival Guides. Select Walking only to
preview with walking instead. On a multimodal route the dashed overview
shows graph endpoints; the Walking segment displays the real local route.
Native menu opening is opt-in via `//pn transport openmenu on` or
Navigation > Auto open. The actual destination and payment are always
selected manually in the game menu. No menu packets are generated,
suppressed or modified. Legacy automatic-payment opt-ins are ignored.
Existing walking behavior and commands are preserved.

### Live NPC search (Feature-Testing)

Navigation > Find destination now has an **NPCs** category. It searches
currently loaded, targetable NPC entities in the player's current zone and
supports partial-name matching. The existing `//pn npc <partial name>` approach
command now uses the same exact-first, ambiguity-safe matching behavior. Results carry the live entity ID, index,
zone and coordinates; selecting one creates an ordinary mesh-routed walking
preview to its current position. The entity ID/index is rechecked when the
preview resolves, so a recycled or stale entity index is rejected. This is
discovery and approach only: it does not automatically target or interact
with the NPC, and entities outside the client's loaded range are not listed.

### Transportation test.11 (NPC discovery and native menu controller)

Optional experimental regional cursor navigation and native automatic
payment are separate toggles under Navigation > Trip options.
`//pn transport menunav on|off` and
`//pn transport nativepay on|off` default off per character. They use
native input and passive event checks, not packet injection.
See TRANSPORTATION.md for assumptions, limits, and first-live-test steps.
