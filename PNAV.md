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
