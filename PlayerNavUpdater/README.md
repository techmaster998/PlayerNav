# PlayerNavUpdater 0.3.0

This development build uses the signed-in GitHub CLI for techmaster998/PlayerNav.
Use one client at a time. Stop any movement before updating. Close other clients
using the same addon directory. Do not reload the updater during a job.

## Mouse controls

Click [PNU] to open the panel. Drag the launcher or title to move it during
this session. Click the title to minimize it. Use `//pnu hide` to hide the
launcher and `//pnu gui` to bring the panel back. The developer profile's
Feature-Testing button Update now starts the same job as `//pnu update`.
Check connection only tests access. Other updates and all rollbacks show
Confirm and Cancel for 30 seconds. Closing the panel never cancels a running job.
Long messages also appear in chat.

## One-time installation

Unload PlayerNavUpdater if present. In the Feature-Testing checkout run
`& .\tools\Install-PlayerNavUpdater.ps1` in Windows PowerShell. The default
root is `C:\Program Files (x86)\Windower`. Use -WindowerRoot to override.
The installer backs up the previous updater and copies the Lua modules and
PowerShell tools. The standard profile requires reinstalling for changes to the updater itself.
It leaves PlayerNav and its data alone. The live folder must be writable.
Run `gh auth status` if needed. Windows must allow local PowerShell scripts.

## Private developer profile

Install once with `& .\tools\Install-PlayerNavUpdater.ps1 -Developer`.
This writes a local developer.txt marker. The updater starts on Feature-Testing.
Use `//pnu check` to test the connection, then type `//pnu update` to install
the latest testing commit directly. No separate confirmation or local Git pull
is needed for later tests. This trusts code on the private Feature-Testing branch,
including PowerShell tools. Keep write access limited to trusted developers.
The Lua updater, launcher and PowerShell tools are staged with PlayerNav from
the same commit. After installation the worker requests reload of both addons.
A matching installed commit and updater stamp skip the swap to preserve rollback.
Rollback restores only PlayerNav, keeping the newer updater available.
Rollback and explicitly selected Stable still require confirmation.
Running the installer without -Developer removes the marker. Never distribute
a live developer folder or credentials. This is a private development workflow.

## Standard profile

1. Run `//lua load PlayerNavUpdater`, then `//pnu check`. Wait for success.
   Check starts the same worker and queries the private branch without swapping files.
2. Select `//pnu branch Feature-Testing` or `//pnu branch Stable` (latest release).
   The selection resets to Stable when the updater loads.
3. Run `//pnu update` then `//pnu confirm` within 30 seconds. The GUI
   (`//pnu gui`) supports clickable confirmation. Type `//pnu cancel` to clear
   a pending confirmation. Once confirmed, wait for completion.
4. Check `//pnu status` for the installed ref and commit, then `//pn status`
   to confirm the loaded addon responds. To swap back use `//pnu rollback`
   then `//pnu confirm`. The previous installation is retained for one swap.

The launcher starts a fixed local script. The worker checks prerequisites, signals
ready, then waits for the updater to request unload and allow two seconds for it.
Windower unload and load commands are requests, not proof of success. PowerShell
stages and verifies the selected files, swaps folders under a lock and checks
installed metadata on downloads. The standard profile updates only PlayerNav. On an error
after unload, inspect the reported status, the worker output and any retained
.playernav-stage-* folder before loading the addon again. A timeout does not
terminate a running PowerShell process. Do not start a second job while one runs.

## Waypoint smoke test

In a flat open area, use `//pn mark`, walk 10-15 yalms, then `//pn return`.
Use `//pn stop` to cancel. The mark lasts until zoning, logout or unloading.
Outside zone 190, walk a reversible path around a corner or along a ramp.
Start the return within 30 horizontal yalms of the mark. The addon retraces
observed steps in reverse and stops on a gap, a full trail (600 points), or a
stall. It cannot identify one-way drops or discover a new route around blockers.
Use `//pn status` to check the trail. Local arrival tolerances are 0.65 horizontal
and under 0.75 vertical yalms. In zone 190, use mapped floors only. No entrance
interaction, player lookup, protection spells or farm handoff is requested.
Tomb arrival tolerances are 1.6 horizontal and under 1.5 vertical yalms.
Run `lua tests/waypoints.lua` and `lua tests/updater.lua` from the repo root
for mocked regression tests. Neither test runs PowerShell or requires FFXI.
