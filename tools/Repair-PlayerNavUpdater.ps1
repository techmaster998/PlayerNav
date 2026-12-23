# One-time repair for the original updater that cannot rename a loaded addon.
[CmdletBinding()]
param([string]$WindowerRoot=(Join-Path ${env:ProgramFiles(x86)} 'Windower'),[switch]$TestOnly)
$ErrorActionPreference='Stop'
$backend=Join-Path $PSScriptRoot 'Update-PlayerNav.ps1'
$temp=Join-Path ([IO.Path]::GetTempPath()) ('pn-smoke-'+[guid]::NewGuid().ToString('N'))
$liveTest=Join-Path $temp 'PlayerNav'
$backupTest=Join-Path $temp 'PlayerNav.rollback'
function AssertText($path,$expected) {
 if ([IO.File]::ReadAllText($path) -cne $expected) { throw "Unexpected contents: $path" }
}
New-Item -ItemType Directory -Path $temp | Out-Null
try {
 foreach ($dir in @($liveTest,$backupTest)) {
  New-Item -ItemType Directory -Path "$dir\data" -Force | Out-Null
  foreach ($name in @('geometry.lua','data\geometry190.txt','data\tomb_entry.txt')) {
   [IO.File]::WriteAllText((Join-Path $dir $name),'test')
  }
 }
 [IO.File]::WriteAllText("$liveTest\PlayerNav.lua",'current')
 [IO.File]::WriteAllText("$backupTest\PlayerNav.lua",'previous')
 [IO.File]::WriteAllText("$liveTest\data\last_player.txt",'local')
 [IO.File]::WriteAllText("$liveTest\README.md",'keep')
 [IO.File]::WriteAllText("$backupTest\INSTALL.txt",'add')
 # Regression: a transport-enabled staged version needs both bundled assets.
 # Installing and rolling back them must not touch generated user graph data.
 New-Item -ItemType Directory -Path "$backupTest\modules" -Force | Out-Null
 [IO.File]::WriteAllText("$backupTest\modules\transport_service.lua",'transport')
 [IO.File]::WriteAllText("$backupTest\modules\transport-locations.tsv",'catalog')
 [IO.File]::WriteAllText("$liveTest\data\transport-network.tsv",'generated graph')
 $missingRejected=$false
 try { & $backend -Rollback -Confirmed -AddonPath $liveTest -WarningAction SilentlyContinue } catch {
  if ($_.Exception.Message -notmatch 'Missing modules/transport-SuperWarp-LICENSE.txt') { throw }
  $missingRejected=$true
 }
 if (!$missingRejected) { throw 'Missing transportation attribution was accepted.' }
 AssertText "$liveTest\PlayerNav.lua" 'current'
 [IO.File]::WriteAllText("$backupTest\modules\transport-SuperWarp-LICENSE.txt",'license')
 $missingNpcRejected=$false
 try { & $backend -Rollback -Confirmed -AddonPath $liveTest -WarningAction SilentlyContinue } catch {
  if ($_.Exception.Message -notmatch 'Missing modules/npc_search.lua') { throw }
  $missingNpcRejected=$true
 }
 if (!$missingNpcRejected) { throw 'Missing NPC search module was accepted.' }
 AssertText "$liveTest\PlayerNav.lua" 'current'
 [IO.File]::WriteAllText("$backupTest\modules\npc_search.lua",'NPC search')
 # A locked last file must leave both copies and the saved name intact.
 $handle=[IO.File]::Open("$liveTest\PlayerNav.lua",'Open','Read','Read')
 $failed=$false
 try {
  try { & $backend -Rollback -Confirmed -AddonPath $liveTest -WarningAction SilentlyContinue } catch { $failed=$true }
 } finally { $handle.Dispose() }
 if (!$failed) { throw 'Expected a sharing violation during the test.' }
 AssertText "$liveTest\PlayerNav.lua" 'current'
 AssertText "$liveTest\README.md" 'keep'
 AssertText "$backupTest\PlayerNav.lua" 'previous'
 if (Test-Path "$liveTest\INSTALL.txt") { throw 'Undo did not remove added file.' }
 & $backend -Rollback -Confirmed -AddonPath $liveTest
 AssertText "$liveTest\PlayerNav.lua" 'previous'
 AssertText "$liveTest\INSTALL.txt" 'add'
 AssertText "$liveTest\modules\transport-locations.tsv" 'catalog'
 AssertText "$liveTest\modules\transport-SuperWarp-LICENSE.txt" 'license'
 AssertText "$liveTest\modules\npc_search.lua" 'NPC search'
 AssertText "$liveTest\data\transport-network.tsv" 'generated graph'
 AssertText "$liveTest\data\last_player.txt" 'local'
 AssertText "$backupTest\PlayerNav.lua" 'current'
 & $backend -Rollback -Confirmed -AddonPath $liveTest
 AssertText "$liveTest\PlayerNav.lua" 'current'
 AssertText "$liveTest\README.md" 'keep'
 AssertText "$liveTest\data\last_player.txt" 'local'
 if (Test-Path "$liveTest\modules\transport-locations.tsv") { throw 'Rollback retained old managed transportation catalog.' }
 if (Test-Path "$liveTest\modules\transport-SuperWarp-LICENSE.txt") { throw 'Rollback retained old managed transportation attribution.' }
 if (Test-Path "$liveTest\modules\npc_search.lua") { throw 'Rollback retained old managed NPC search module.' }
 AssertText "$liveTest\data\transport-network.tsv" 'generated graph'
 Write-Output 'Temporary file recovery and rollback tests passed.'
} finally {
 Remove-Item -LiteralPath $temp -Recurse -Force
}
if ($TestOnly) { return }
$dest=Join-Path $WindowerRoot 'addons\PlayerNavUpdater\tools\Update-PlayerNav.ps1'
if (!(Test-Path -LiteralPath $dest -PathType Leaf)) { throw 'Install the developer updater first.' }
$tag=[guid]::NewGuid().ToString('N')
$copy="$dest.$tag.tmp"
$prior="$dest.$tag.bak"
Copy-Item -LiteralPath $backend -Destination $copy
if ((Get-FileHash -LiteralPath $backend).Hash -ne (Get-FileHash -LiteralPath $copy).Hash) { throw 'Backend copy mismatch.' }
[IO.File]::Replace($copy,$dest,$prior)
Write-Output "Backend repaired. Previous script saved at $prior"
Write-Output 'Use //pnu update from Windower.'
