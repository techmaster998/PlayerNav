# PlayerNavUpdater 0.2.0

This development build uses the signed-in GitHub CLI for techmaster998/PlayerNav.
Use one client at a time. Stop any movement before updating. Close other clients
using the same addon directory. Do not reload the updater during a job.

## One-time installation

Unload PlayerNavUpdater if present. In the Feature-Testing checkout run
`& .\tools\Install-PlayerNavUpdater.ps1` in Windows PowerShell. The default
root is `C:\Program Files (x86)\Windower`. Use -WindowerRoot to override.
The installer backs up the previous updater and copies the Lua modules and
PowerShell tools. Run it again for changes to the updater itself.
It leaves PlayerNav and its data alone. The live folder must be writable.
Run `gh auth status` if needed. Windows must allow local PowerShell scripts.

## In game

1. Run `//lua load PlayerNavUpdater`, then `//pnu check`. Wait for success.
   Check starts the same worker and queries the private branch without swapping files.
2. Select `//pnu branch Feature-Testing` or `//pnu branch Stable` (latest release).
   The selection resets to Stable when the updater loads.
3. Run `//pnu update` then `//pnu confirm` within 30 seconds. The GUI
   (`//pnu gui`) also queues Install or Rollback. Type `//pnu cancel` to clear
   a pending confirmation. Once confirmed, wait for completion.
4. Check `//pnu status` for the installed ref and commit, then `//pn status`
   to confirm the loaded addon responds. To swap back use `//pnu rollback`
   then `//pnu confirm`. The previous installation is retained for one swap.

The launcher starts a fixed local script. The worker checks prerequisites, signals
ready, then waits for the updater to request unload and allow two seconds for it.
Windower unload and load commands are requests, not proof of success. PowerShell
stages and verifies the selected files, swaps folders under a lock and checks
installed metadata on downloads. The worker never updates itself. On an error
after unload, inspect the reported status, the worker output and any retained
.playernav-stage-* folder before loading the addon again. A timeout does not
terminate a running PowerShell process. Do not start a second job while one runs.

## Waypoint smoke test

In a flat open area, use `//pn mark`, walk 10-15 yalms, then `//pn return`.
Use `//pn stop` to cancel. The mark lasts until zoning, logout or unloading.
Outside zone 190, returns are straight-line only, limited to 30 yalms with
no wall or ledge detection. In zone 190, use mapped floors only. No entrance
interaction, player lookup, protection spells or farm handoff is requested.
Arrival tolerances are 1.6 horizontal and under 1.5 vertical yalms.
Run `lua tests/waypoints.lua` and `lua tests/updater.lua` from the repo root
for mocked regression tests. Neither test runs PowerShell or requires FFXI.
