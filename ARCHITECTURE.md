# PlayerNav architecture (planning)

PlayerNav is a **Windower 4 / Final Fantasy XI** addon. The initial repository contains no implementation yet; this document records our proposed structure, not functionality already delivered.

## Boundaries

- **Bootstrap (`PlayerNav.lua`)**: Owns startup/shutdown, event registration, and module lifecycle. Keep it small.
- **Config (`config/`)**: Settings and safe defaults; do not hard-code player-specific configuration.
- **Core (`core/`)**: Shared state, logging, error isolation, and command dispatch.
- **Modules (`modules/`)**: Independent, opt-in features with explicit interfaces:
  - `quiet`: coordinates suppression of addon chat/status output as needed, without hiding errors silently.
  - `target`: resolves player names and tracks a target; does not move the player.
  - `navigation`: computes and follows geometry-aware paths; depends on a validated navigation backend.
  - `party`: party-specific coordination and state; does not own navigation.
  - `autoattack`: integration adapter, used only when AutoAttack is installed and its interface is known.
- **Data (`data/`)**: Zone/geometry/nav data and its provenance/version, not mixed with business logic.
- **Tests (`tests/`)**: Offline sanity checks for state transitions, route planning, and adapters.

## Suggested dependency flow

`PlayerNav.lua` → core/config → independent modules → optional integration adapters.

No direct cyclic imports between modules. Each module should expose `init(context)` and `shutdown()` (or the final Windower-compatible equivalent); the context supplies shared services rather than globals. Only the bootstrap should directly coordinate module lifecycle.

## Implementation phases

1. Validate Windower 4 APIs and existing AutoAttack integration; document exact behavior and constraints.
2. Add a minimal **loadable scaffold** (`PlayerNav.lua`, `.xml`, config and core) with safe event lifecycle and no movement automation.
3. Implement the **quiet** subsystem and its commands/settings independently.
4. Implement player lookup and target selection with graceful handling of missing/out-of-zone players.
5. Add zone/geometry-based navigation with path validity checks and abort/safety controls.
6. Add party coordination and optional AutoAttack adapter; test failures, reloads and addon absence.
7. Package with Windower-compatible update distribution. GitHub hosting alone does not guarantee automatic updates through every addon manager.

## Safety and reliability

- Keep navigation opt-in, cancellable and bounded by explicit player intent.
- Fail closed on missing geometry, stale targets, unknown zones, and missing dependencies.
- Do not equate quiet output with suppressed diagnostics: errors remain diagnosable.
- Avoid silently invoking AutoAttack when it is not available or when an API contract has not been verified.
- Favor small, reviewable patches and preserve a working baseline at each step.

## Journey preview and route history (0.8.9-test.3)

- **Marks > Preview route** opens Journey and computes the selected itinerary,
  including any missing intermediate corridors and the destination. It does not
  move the player. Choose **Begin journey** to start, or **Cancel preview**.
  Chat: `//pn route <mark or zone>`, `//pn begin`, `//pn cancel`.
- Begin requires the same departure zone and approximately the same position
  (0.75 horizontal / 0.45 vertical yalms). The cached corridor is verified
  against the live mesh and expected endpoints; live movement and recovery
  remain authoritative. A shifted position or changed mesh may require a new
  preview or live replanning. No Manager rebuild is needed for this release.
- **Journey > Show saved routes** opens earlier previews for display only.
  Archives store route tiles, points, and estimates in `data/route-history/`.
  Previously rendered whole-journey atlas images and archive local views are
  stored alongside the preview. Render modes that have never been viewed are
  generated on first use from the saved route, without rerunning A*.
- **Settings > Saved routes** keeps the most recent 20 previews by default.
  Set retention to 0–100 using `//pn history keep N`; 0 disables saving.
  `//pn history` lists IDs; `//pn history open ID` reviews one;
  `//pn history clear confirm` deletes the saved previews and their images.
  Imported game maps, baked meshes and Manager's gate-route data are untouched.
- Display work keeps up to eight current rendered modes/textures and 24
  imported base tiles in memory; changing tabs does not reload unchanged
  views. A changed route revision or zone legitimately updates the map.
- Live steering attempts up to ten reciprocal portals / 18 yalms, maintaining
  sampled surface heights and portal clearance. The follower and recovery
  checks remain in force; shortcuts are never accepted solely by XY distance.

## Planning latency (0.8.9-test.4)

- For compressed future-zone meshes, use a complete Manager-certified
  intermediate corridor from the matching catalog/index as a provisional
  plan. Do not decompress the full zone just to calculate an already-known
  fingerprint. Missing/negative/stale known data still takes the strict
  validation path. The live follower checks the actual mesh fingerprint,
  endpoint polygons, reciprocal portals and crossing before it moves in
  that zone. Preview estimates are not a guarantee of connectivity.
- Resolve candidate departure/destination A* lazily and rerun the cost
  search after refining candidate endpoint costs rather than planning every
  possible entrance and exit before the first search.
- Spatially index polygon bounds; retain the full-scan fallback for very
  large meshes. Cache decoded payloads by exact encoded file bytes (up to
  five, 24 MiB aggregate); retain at most two parsed meshes under byte and
  polygon limits. Changed mesh files are never served from the cache.
- Preload the next zone cooperatively during walking; never replace the
  current live mesh. FFI output buffers accelerate both compression profiles
  when LuaJIT exposes FFI; the stock Lua decoder remains available.

## Planning, recovery and display caches (0.8.9-test.5)

- Treat sub-cell serialized arrival precision (0.015y horizontal, 0.05y
  vertical) as unchanged for preview reuse. A genuinely changed arrival
  still invalidates/recomputes its preview, and actual movement always
  verifies the live start, goal and reciprocal topology.
- Warm the next mesh and route fingerprint in one cooperative worker.
  Transfer incomplete or completed warm work across the expected zone
  boundary, then reread and compare the real payload before using it.
  Back off after long background slices; avoid running display and mesh
  workers together while following. Stopped planning uses 6ms world / 4ms
  local time slices; expensive OS/GC operations can exceed those targets.
- Capture future route points without eagerly rasterizing unused mesh
  tiles. Share verified live map projections between the atlas and local
  overlay. Prepare the alternate view after the visible view; a future
  leg's revision does not invalidate an unchanged current-zone texture.
- For observed same-floor catch-up, check nearby detailed surface samples
  on the same genuine reciprocal edge when the closest point is missing
  detailed coverage. Continue to require exact observed floor/route ID.
  A stalled long shortcut gets a bounded verified single-portal retry before
  an edge is excluded. Recovery allows three detours in a local cluster
  (40y from its anchor), max twelve per leg; excluded edges stay excluded.
- PLAN_TIMING, ROUTE_STALL and ROUTE_SHORT_RETRY events distinguish local
  costs/recovery, and PERF includes the separate GUI callback. No changed
  Manager formats, additional native dependency or mesh rebake required.

## Fast destination preview and mounts (0.8.10-test.1)

- Manager **Validate All Zones** with precomputation enabled produces
  `data/endpoint-routes/` for compressed v2 meshes in addition to the gate
  routes. No rebake. Per-entry Dijkstra trees store 14 bytes per polygon
  (parent ID + portal point); a sparse 32-yalm locator stores bounds and
  detail offsets. It reads/checks only the original compressed blocks
  containing the target, not an entire future zone. Encoded block header
  identity, catalog/mesh fingerprints and exact floor are required.
- Each selected endpoint corridor is provisional until the actual arrival
  is verified on the full live mesh. Missing/changed data, ambiguous
  floors, off-edge goals, unaudited gates or unusable trees fall back to
  normal planning. Current-zone cold loads, map/history generation and
  full fallbacks can still exceed the 2–3 second target.
- Mounts tab: On by default, Chocobo preferred, select an owned mount or
  random owned mount. Uses normal /mount and /dismount text commands and
  waits for status confirmation. Conservative field allowlist; one attempt
  per leg with a 60-second cooldown, six-second timeout, walk on failure.
  Preview never summons; no automatic mounting for NPC approaches. Outdoor
  destination arrival retains the mount. Settings in data/mounts.txt.
