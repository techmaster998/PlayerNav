# Testing a local navigation mesh

Use PlayerNavManager to export a PNAV v1 mesh to the live PlayerNav data folder.
Name the file by numeric FFXI zone ID, e.g. 231.pnav for Northern San d'Oria or
190.pnav for King Ranperre's Tomb. Check the zone with `//pn pos`. PNAV v1 has
no embedded zone ID, so the filename must match. Maps stay local.

* Stand on open ground and run `//pn mesh` to load or refresh the current file
  and check the player floor. The cache clears on zoning, logout or reload.
* Use `//pn mark`, walk away, and stand still for `//pn route` to preview A*
  without moving. A missing floor match or disconnected mesh stops the attempt.
* Use `//pn return` to walk the route. With no file at mark time or return,
  the existing trail or Tomb grid applies. Check for the PNAV A* message.
* `//pn goto X Y Z` walks to an explicit FFXI coordinate on the current mesh.
* `//pn stop` cancels planning or movement. Avoid other movement tools during tests.

The experimental follower aims at shared edge midpoints, stops on a stall or
route departure and times out after 120 seconds. Watch the first runs. Geometry
can disagree with live doors, drops and obstacles. No special interactions,
AutoAttack, player search or farm changes are included in this test.

For offline tests run `lua tests/pnav.lua demo.pnav tomb.pnav` from the repo root
using default Manager exports. The second file is optional.

### Floor diagnostics and manual recovery

`//pn route` prints Here and Goal with live XYZ, interpolated mesh Z, polygon,
and region (polygon count). Different regions lack a baked connection.
Only near-identical overlapping surfaces at the exact XY can substitute for
one another. Endpoints still require a height error below 1.25 yalms.
If a bake misses part of the road, `//pn retrace` explicitly follows your
recorded walk back to the mark outside zone 190. This is a separate test,
limited to a continuous trail of up to 600 points and a start within 120 yalms.
PNAV never automatically switches to the trail after a planning failure.

Optional third test argument is the Northern San d'Oria 13,459 polygon bake.

### Corner starts and destinations

When there is no polygon at the starting XY, the addon can enter a single
nearby boundary polygon within 0.55 horizontal and 0.45 vertical yalms.
It first plans the full route. Preview never runs, and a blocked entry stops
after one second. For return, route and goto, a destination just beyond the
edge uses the same horizontal and vertical limits. The endpoint is slightly
inside the single eligible polygon. The original mark is preserved. Arrival
reports horizontal distance to the requested point. This cannot prove
that the small gap is free of live obstacles. Use //pn stop to cancel.
The fourth test argument is the filtered 2,180 polygon Northern San d'Oria bake.
