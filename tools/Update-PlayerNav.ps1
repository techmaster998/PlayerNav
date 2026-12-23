# PlayerNav updater. Run from outside the live addon directory.
[CmdletBinding(DefaultParameterSetName='Status')]
param(
 [Parameter(Mandatory=$true,ParameterSetName='Latest')][switch]$Latest,
 [Parameter(Mandatory=$true,ParameterSetName='Version')][string]$Version,
 [Parameter(Mandatory=$true,ParameterSetName='Branch')][string]$Branch,
 [Parameter(Mandatory=$true,ParameterSetName='List')][switch]$List,
 [Parameter(ParameterSetName='Status')][switch]$Status,
 [Parameter(Mandatory=$true,ParameterSetName='Rollback')][switch]$Rollback,
 [Parameter(Mandatory=$true,ParameterSetName='Check')][switch]$Check,
 [ValidateSet('Public','Development')][string]$Transport='Public',
 [Parameter(ParameterSetName='Branch')][switch]$IncludeUpdater,
 [switch]$Confirmed,
 [string]$AddonPath
)
$ErrorActionPreference='Stop'
$repo='techmaster998/PlayerNav'
# Keep one explicit source/installation manifest. Generated graphs, profiles,
# diagnostics, and mesh data are intentionally outside this managed set.
$managedSource='^(PlayerNav\.lua|geometry\.lua|INSTALL\.txt|README\.md|ARCHITECTURE\.md|TRANSPORTATION\.md|modules/([a-zA-Z0-9_/-]+\.lua|transport-locations\.tsv|transport-SuperWarp-LICENSE\.txt)|data/(geometry190|tomb_entry)\.txt)$'
$managed=$managedSource.Substring(0,$managedSource.Length-2)+'|\.playernav-version\.json)$'

. (Join-Path $PSScriptRoot 'GitHubTransport.ps1')
function LatestTag {
 $release=Get-PlayerNavGitHub "repos/$repo/releases/latest"
 if (!$release.tag_name) { throw 'No stable release published.' }
 return [string]$release.tag_name
}
if ($List) {
 Get-PlayerNavTags
 return
}
if (!$AddonPath) { throw 'Specify -AddonPath pointing to the Windower addons\PlayerNav directory.' }
$live=[IO.Path]::GetFullPath($AddonPath).TrimEnd('\','/')
if ((Split-Path $live -Leaf) -ine 'PlayerNav') { throw 'AddonPath must end in PlayerNav.' }
$parent=Split-Path $live -Parent
$backup=Join-Path $parent 'PlayerNav.rollback'
$metadata=Join-Path $live '.playernav-version.json'
if ($Status) {
 if (Test-Path $metadata) { Get-Content $metadata -Raw } else { Write-Output 'Installed version not recorded.' }
 return
}
if ($Check) {
 Write-Output "Latest stable release: $(LatestTag)"
 if (Test-Path $metadata) { Get-Content $metadata -Raw }
 return
}
if ($IncludeUpdater -and ($Branch -cne 'Feature-Testing' -or $Transport -ne 'Development')) {
 throw 'Updater refresh is only available on the development branch.'
}
$updater=Join-Path $parent 'PlayerNavUpdater'
$hadLive=Test-Path -LiteralPath $live
if ($hadLive -and !(Test-Path (Join-Path $live 'PlayerNav.lua') -PathType Leaf)) { throw 'Incomplete live installation; recover it before updating.' }
if ($Rollback -and !$hadLive) { throw 'Rollback requires a live installation.' }
if (!(Test-Path -LiteralPath $parent -PathType Container)) { throw 'Addon parent directory does not exist.' }
if (!$Confirmed -and (Read-Host 'Unload PlayerNav in Windower first. Type YES to continue') -cne 'YES') { return }
$work=Join-Path $parent ('.playernav-stage-'+[guid]::NewGuid().ToString('N'))
$upStage=Join-Path $work 'updater-new'
$upOld=Join-Path $work 'updater-old'
$changed=New-Object System.Collections.ArrayList
$old=Join-Path $work 'old'
$stage=Join-Path $work 'new'
$lockPath=Join-Path $parent '.playernav-update.lock'
$lock=[IO.File]::Open($lockPath,[IO.FileMode]::OpenOrCreate,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
$previous=Join-Path $work 'previous-backup'
$committed=$false
$recoveryFailed=$false
function RenameDirectory($source,$destination) {
 [IO.Directory]::Move($source,$destination)
}
function CopyWithoutGit($source,$destination) {
 New-Item -ItemType Directory -Force -Path $destination | Out-Null
 foreach ($item in Get-ChildItem -LiteralPath $source -Force) {
  if ($item.Name -ieq '.git') { continue }
  if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Unsupported reparse point: $($item.FullName)" }
  $target=Join-Path $destination $item.Name
  if ($item.PSIsContainer) { CopyWithoutGit $item.FullName $target }
  else { Copy-Item -LiteralPath $item.FullName -Destination $target -Force }
 }
}
function CopyManagedFiles($source,$destination) {
 # Scan only updater-owned locations. Do not recurse through large local mesh,
 # navigation, profile, or diagnostic data trees when preparing rollback.
 New-Item -ItemType Directory -Force -Path $destination | Out-Null
 $items=@(Get-ChildItem -LiteralPath $source -File -Force)
 $modules=Join-Path $source 'modules'
 if (Test-Path -LiteralPath $modules -PathType Container) {
  $items+=@(Get-ChildItem -LiteralPath $modules -File -Recurse -Force)
 }
 $data=Join-Path $source 'data'
 if (Test-Path -LiteralPath $data -PathType Container) {
  foreach ($name in @('geometry190.txt','tomb_entry.txt')) {
   $candidate=Join-Path $data $name
   if (Test-Path -LiteralPath $candidate -PathType Leaf) { $items+=Get-Item -LiteralPath $candidate -Force }
  }
 }
 foreach ($item in $items) {
  if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Unsupported reparse point: $($item.FullName)" }
  $relative=$item.FullName.Substring($source.Length+1).Replace('\','/')
  if ($relative -notmatch $managed) { continue }
  $target=Join-Path $destination $relative
  New-Item -ItemType Directory -Force -Path (Split-Path $target -Parent) | Out-Null
  Copy-Item -LiteralPath $item.FullName -Destination $target -Force
 }
}
# Windower can keep the addon directory open after Lua unload. Leave it
# in place during in-game installs. Keep both a full snapshot and an undo log.
function InstallManagedFiles {
 $names=@{}
 foreach ($dir in @($stage,$old)) {
  foreach ($entry in Get-ChildItem -LiteralPath $dir -File -Recurse -Force) {
   $rel=$entry.FullName.Substring($dir.Length+1).Replace('\','/')
   if ($rel -match $managed) { $names[$rel]=$true }
  }
 }
 # Publish metadata last. The previous backup stays in place until all edits succeed.
 foreach ($rel in ($names.Keys | Sort-Object { if ($_ -eq '.playernav-version.json') { 2 } elseif ($_ -eq 'PlayerNav.lua') { 1 } else { 0 } })) {
  $src=Join-Path $stage $rel
  $dst=Join-Path $live $rel
  $undo=Join-Path $undoDir $rel
  $exists=Test-Path -LiteralPath $dst -PathType Leaf
  $incoming=Test-Path -LiteralPath $src -PathType Leaf
  if ($exists -and $incoming -and ((Get-FileHash -LiteralPath $src).Hash -eq (Get-FileHash -LiteralPath $dst).Hash)) { continue }
  if ($exists) {
   New-Item -ItemType Directory -Force -Path (Split-Path $undo -Parent) | Out-Null
   if ($incoming) { [IO.File]::Replace($src,$dst,$undo) }
   else { [IO.File]::Move($dst,$undo) }
  } elseif ($incoming) {
   New-Item -ItemType Directory -Force -Path (Split-Path $dst -Parent) | Out-Null
   [IO.File]::Move($src,$dst)
  } else { continue }
  [void]$edits.Add($rel)
 }
}
function GetBlobId([byte[]]$Content) {
 $header=[Text.Encoding]::ASCII.GetBytes("blob $($Content.Length)"+[char]0)
 $algorithm=[Security.Cryptography.SHA1]::Create()
 try {
  [void]$algorithm.TransformBlock($header,0,$header.Length,$header,0)
  [void]$algorithm.TransformFinalBlock($Content,0,$Content.Length)
  return [BitConverter]::ToString($algorithm.Hash).Replace('-','').ToLowerInvariant()
 } finally { $algorithm.Dispose() }
}
function PreserveLocal($source,$destination) {
 # Preserve files not shipped by the selected version, except managed code.
 foreach ($name in @('last_player.txt','chat_debug.txt','settings.xml')) {
  $p=Join-Path $source "data/$name"
  if (Test-Path $p) {
   New-Item -ItemType Directory -Force -Path (Join-Path $destination 'data') | Out-Null
   Copy-Item -LiteralPath $p -Destination (Join-Path $destination "data/$name") -Force
  }
 }
}
try {
 New-Item -ItemType Directory -Path $work | Out-Null
 if ($Rollback) {
  if (!(Test-Path (Join-Path $backup 'PlayerNav.lua'))) { throw 'No rollback installation found.' }
  CopyWithoutGit $backup $stage
 } else {
  if ($Latest) { $ref=LatestTag; $kind='tags' }
  elseif ($Version) { $ref=$Version; $kind='tags' }
  else { $ref=$Branch; $kind='heads' }
  $encoded=[uri]::EscapeDataString($ref)
  $sha=(Get-PlayerNavGitHub "repos/$repo/commits/$kind/$encoded").sha
  if ($sha -notmatch '^[0-9a-f]{40}$') { throw 'Invalid commit SHA.' }
  $tree=Get-PlayerNavGitHub "repos/$repo/git/trees/$($sha)?recursive=1"
  if ($tree.truncated) { throw 'Repository tree truncated.' }
  New-Item -ItemType Directory -Path $stage | Out-Null
  $files=@($tree.tree | Where-Object { $_.type -eq 'blob' -and ($_.path -match $managedSource) })
  # Only application code from the pinned tree. Never replace profile or job files.
  if ($IncludeUpdater) {
   $upFiles=@($tree.tree | Where-Object {
    $_.type -eq 'blob' -and $_.path -cmatch '^(PlayerNavUpdater/(PlayerNavUpdater\.lua|Start-Update\.cmd|Invoke-Update\.ps1|modules/[a-zA-Z0-9_-]+\.lua)|tools/(GitHubTransport|Update-PlayerNav)\.ps1)
  @{ref=$ref;commit=$sha;installed=(Get-Date).ToString('o')} | ConvertTo-Json | Set-Content (Join-Path $stage '.playernav-version.json') -Encoding UTF8
 }
 foreach ($required in @('PlayerNav.lua','geometry.lua','data/geometry190.txt','data/tomb_entry.txt')) {
  if (!(Test-Path (Join-Path $stage $required))) { throw "Missing $required" }
 }
 if ((Select-String -LiteralPath (Join-Path $stage 'PlayerNav.lua') -SimpleMatch 'modules/quiet.lua' -Quiet) -and !(Test-Path (Join-Path $stage 'modules/quiet.lua'))) { throw 'Missing quiet module.' }
 if (Test-Path -LiteralPath (Join-Path $stage 'modules/transport_service.lua') -PathType Leaf) {
  foreach ($required in @('modules/transport-locations.tsv','modules/transport-SuperWarp-LICENSE.txt','modules/npc_search.lua')) {
   if (!(Test-Path -LiteralPath (Join-Path $stage $required) -PathType Leaf)) { throw "Missing $required" }
  }
 }
 # Retain unknown local files, but never carry obsolete managed Lua or geometry into the new version.
 if ($hadLive -and !$Confirmed) {
 # Offline directory swaps need unmanaged local files copied into the new tree.
 # Confirmed in-game installs edit the live tree in place, so copying every mesh,
 # route graph, profile, and diagnostic into staging would be wasted I/O.
 Get-ChildItem -LiteralPath $live -Recurse -File -Force | ForEach-Object {
  $relative=$_.FullName.Substring($live.Length+1).Replace('\','/')
  if ($relative -notmatch '(^|/)\.git(/|$)' -and $relative -notmatch $managed) {
   $dest=Join-Path $stage $relative
   New-Item -ItemType Directory -Force -Path (Split-Path $dest -Parent) | Out-Null
   Copy-Item -LiteralPath $_.FullName -Destination $dest -Force
  }
 }
 PreserveLocal $live $stage
 }
 if ($IncludeUpdater) {
  foreach ($name in @('PlayerNavUpdater.lua','Start-Update.cmd','Invoke-Update.ps1','modules/commands.lua','modules/controller.lua','modules/gui.lua','modules/installation.lua','modules/worker.lua','tools/Update-PlayerNav.ps1','tools/GitHubTransport.ps1')) {
   if (!(Test-Path -LiteralPath (Join-Path $upStage $name) -PathType Leaf)) { throw "Incomplete updater: $name" }
  }
  foreach ($script in Get-ChildItem -LiteralPath $upStage -Filter '*.ps1' -File -Recurse) {
   $tokens=$null
   $parseErrors=$null
   [void][System.Management.Automation.Language.Parser]::ParseFile($script.FullName,[ref]$tokens,[ref]$parseErrors)
   if ($parseErrors.Count) { throw "Invalid staged script: $($script.Name)" }
  }
  [IO.File]::WriteAllText((Join-Path $upStage 'installed-sha.txt'),$sha)
 }
 # Probe same-volume rename permissions without touching live files.
 $probe=Join-Path $work 'probe'
 $probeMoved=Join-Path $parent ('.playernav-probe-'+[guid]::NewGuid().ToString('N'))
 New-Item -ItemType Directory -Path $probe | Out-Null
 RenameDirectory $probe $probeMoved
 RenameDirectory $probeMoved $probe
 $edits=New-Object System.Collections.ArrayList
 $undoDir=Join-Path $work 'undo'
 $liveMoved=$false
 $newMoved=$false
 $backupMoved=$false
 $oldPromoted=$false
 try {
  if ($hadLive -and $Confirmed) {
   # In-game updates leave the live addon directory in place. Snapshot only
   # managed files for rollback; large local data directories are not copied.
   CopyManagedFiles $live $old
   InstallManagedFiles
  } else {
   if ($hadLive) {
    RenameDirectory $live $old
    $liveMoved=$true
   }
   RenameDirectory $stage $live
   $newMoved=$true
  }
  if ($hadLive) {
   if (Test-Path -LiteralPath $backup) {
    RenameDirectory $backup $previous
    $backupMoved=$true
   }
   RenameDirectory $old $backup
   $oldPromoted=$true
  }
  # Check the installed copy while failure can still reverse the swap.
  if (!(Test-Path -LiteralPath (Join-Path $live 'PlayerNav.lua') -PathType Leaf)) { throw 'Installed entry point missing.' }
  if (!$Rollback) {
   $installed=Get-Content -LiteralPath $metadata -Raw | ConvertFrom-Json
   if ($installed.commit -cne $sha -or $installed.ref -cne $ref) { throw 'Installed metadata mismatch.' }
  }
  if ($IncludeUpdater) {
   foreach ($item in Get-ChildItem -LiteralPath $upStage -Recurse -File) {
    $relative=$item.FullName.Substring($upStage.Length+1)
    $dest=Join-Path $updater $relative
    $saved=Join-Path $upOld $relative
    if (Test-Path -LiteralPath $dest -PathType Leaf) {
     if ((Get-FileHash -LiteralPath $dest).Hash -eq (Get-FileHash -LiteralPath $item.FullName).Hash) { continue }
     New-Item -ItemType Directory -Force -Path (Split-Path $saved -Parent) | Out-Null
     [IO.File]::Replace($item.FullName,$dest,$saved)
    } else {
     [IO.File]::Move($item.FullName,$dest)
    }
    [void]$changed.Add($relative)
   }
  }
  $committed=$true
 } catch {
  $failure=$_
  for ($i=$edits.Count-1; $i -ge 0; $i--) {
   $rel=$edits[$i]
   try {
    $dst=Join-Path $live $rel
    $undo=Join-Path $undoDir $rel
    if (!(Test-Path -LiteralPath $undo)) { [IO.File]::Delete($dst) }
    elseif (Test-Path -LiteralPath $dst) { [IO.File]::Replace($undo,$dst,(Join-Path $stage $rel)) }
    else { [IO.File]::Move($undo,$dst) }
   } catch {
    $recoveryFailed=$true
    Write-Warning "Restore $rel manually from $undoDir : $_"
   }
  }
  foreach ($relative in $changed) {
   try {
    $dest=Join-Path $updater $relative
    $saved=Join-Path $upOld $relative
    if (Test-Path -LiteralPath $saved) { [IO.File]::Replace($saved,$dest,(Join-Path $upStage $relative)) }
    else { [IO.File]::Delete($dest) }
   } catch {
    $recoveryFailed=$true
    Write-Warning "Restore $relative manually from $upOld : $_"
   }
  }
  try {
   if ($oldPromoted) { RenameDirectory $backup $old }
   if ($backupMoved) { RenameDirectory $previous $backup }
   if ($newMoved) { RenameDirectory $live $stage }
   if ($liveMoved) { RenameDirectory $old $live }
  } catch {
   $recoveryFailed=$true
   Write-Warning "Automatic recovery failed: $_"
  }
  throw $failure
 }
 if (!$Confirmed) { Write-Output 'Installation complete. Reload PlayerNav manually when ready.' }
} finally {
 try {
  if (Test-Path -LiteralPath $work) {
   if (!$committed -or $recoveryFailed) { Write-Warning "Recovery files retained at $work" }
   else {
    try { Remove-Item -LiteralPath $work -Recurse -Force }
    catch { Write-Warning "Installation succeeded; cleanup incomplete at $work" }
   }
  }
 } finally { $lock.Dispose() }
}

   })
   $files+=$upFiles
  }
  # Fetch one archive for the pinned commit instead of making a separate GitHub
  # API request for every managed blob. Each selected file is still SHA-1
  # verified against the recursive Git tree before it enters the staging area.
  $archive=Join-Path $work 'source.zip'
  $archiveRoot=Join-Path $work 'source'
  Save-PlayerNavGitHubArchive $sha $archive
  Expand-Archive -LiteralPath $archive -DestinationPath $archiveRoot -Force
  $roots=@(Get-ChildItem -LiteralPath $archiveRoot -Directory -Force)
  if ($roots.Count -ne 1) { throw 'Unexpected GitHub source archive layout.' }
  $sourceRoot=$roots[0].FullName
  foreach ($file in $files) {
   if ($file.path -cmatch '^(PlayerNavUpdater/|tools/)') {
    $rel=$file.path -creplace '^PlayerNavUpdater/',''
    $target=Join-Path $upStage $rel
   } else {
    $target=Join-Path $stage $file.path
   }
   $sourceFile=Join-Path $sourceRoot $file.path
   if (!(Test-Path -LiteralPath $sourceFile -PathType Leaf)) { throw "Archive is missing: $($file.path)" }
   $bytes=[IO.File]::ReadAllBytes($sourceFile)
   if ((GetBlobId $bytes) -ne $file.sha) { throw "Integrity check failed: $($file.path)" }
   New-Item -ItemType Directory -Force -Path (Split-Path $target -Parent) | Out-Null
   [IO.File]::WriteAllBytes($target,$bytes)
  }
  @{ref=$ref;commit=$sha;installed=(Get-Date).ToString('o')} | ConvertTo-Json | Set-Content (Join-Path $stage '.playernav-version.json') -Encoding UTF8
 }
 foreach ($required in @('PlayerNav.lua','geometry.lua','data/geometry190.txt','data/tomb_entry.txt')) {
  if (!(Test-Path (Join-Path $stage $required))) { throw "Missing $required" }
 }
 if ((Select-String -LiteralPath (Join-Path $stage 'PlayerNav.lua') -SimpleMatch 'modules/quiet.lua' -Quiet) -and !(Test-Path (Join-Path $stage 'modules/quiet.lua'))) { throw 'Missing quiet module.' }
 if (Test-Path -LiteralPath (Join-Path $stage 'modules/transport_service.lua') -PathType Leaf) {
  foreach ($required in @('modules/transport-locations.tsv','modules/transport-SuperWarp-LICENSE.txt','modules/npc_search.lua')) {
   if (!(Test-Path -LiteralPath (Join-Path $stage $required) -PathType Leaf)) { throw "Missing $required" }
  }
 }
 # Retain unknown local files, but never carry obsolete managed Lua or geometry into the new version.
 if ($hadLive) {
 Get-ChildItem -LiteralPath $live -Recurse -File -Force | ForEach-Object {
  $relative=$_.FullName.Substring($live.Length+1).Replace('\','/')
  if ($relative -notmatch '(^|/)\.git(/|$)' -and $relative -notmatch $managed) {
   $dest=Join-Path $stage $relative
   New-Item -ItemType Directory -Force -Path (Split-Path $dest -Parent) | Out-Null
   Copy-Item -LiteralPath $_.FullName -Destination $dest -Force
  }
 }
 PreserveLocal $live $stage
 }
 if ($IncludeUpdater) {
  foreach ($name in @('PlayerNavUpdater.lua','Start-Update.cmd','Invoke-Update.ps1','modules/commands.lua','modules/controller.lua','modules/gui.lua','modules/installation.lua','modules/worker.lua','tools/Update-PlayerNav.ps1','tools/GitHubTransport.ps1')) {
   if (!(Test-Path -LiteralPath (Join-Path $upStage $name) -PathType Leaf)) { throw "Incomplete updater: $name" }
  }
  foreach ($script in Get-ChildItem -LiteralPath $upStage -Filter '*.ps1' -File -Recurse) {
   $tokens=$null
   $parseErrors=$null
   [void][System.Management.Automation.Language.Parser]::ParseFile($script.FullName,[ref]$tokens,[ref]$parseErrors)
   if ($parseErrors.Count) { throw "Invalid staged script: $($script.Name)" }
  }
  [IO.File]::WriteAllText((Join-Path $upStage 'installed-sha.txt'),$sha)
 }
 # Probe same-volume rename permissions without touching live files.
 $probe=Join-Path $work 'probe'
 $probeMoved=Join-Path $parent ('.playernav-probe-'+[guid]::NewGuid().ToString('N'))
 New-Item -ItemType Directory -Path $probe | Out-Null
 RenameDirectory $probe $probeMoved
 RenameDirectory $probeMoved $probe
 $edits=New-Object System.Collections.ArrayList
 $undoDir=Join-Path $work 'undo'
 $liveMoved=$false
 $newMoved=$false
 $backupMoved=$false
 $oldPromoted=$false
 try {
  if ($hadLive -and $Confirmed) {
   # In-game updates leave the live addon directory in place. Snapshot only
   # managed files for rollback; large local data directories are not copied.
   CopyManagedFiles $live $old
   InstallManagedFiles
  } else {
   if ($hadLive) {
    RenameDirectory $live $old
    $liveMoved=$true
   }
   RenameDirectory $stage $live
   $newMoved=$true
  }
  if ($hadLive) {
   if (Test-Path -LiteralPath $backup) {
    RenameDirectory $backup $previous
    $backupMoved=$true
   }
   RenameDirectory $old $backup
   $oldPromoted=$true
  }
  # Check the installed copy while failure can still reverse the swap.
  if (!(Test-Path -LiteralPath (Join-Path $live 'PlayerNav.lua') -PathType Leaf)) { throw 'Installed entry point missing.' }
  if (!$Rollback) {
   $installed=Get-Content -LiteralPath $metadata -Raw | ConvertFrom-Json
   if ($installed.commit -cne $sha -or $installed.ref -cne $ref) { throw 'Installed metadata mismatch.' }
  }
  if ($IncludeUpdater) {
   foreach ($item in Get-ChildItem -LiteralPath $upStage -Recurse -File) {
    $relative=$item.FullName.Substring($upStage.Length+1)
    $dest=Join-Path $updater $relative
    $saved=Join-Path $upOld $relative
    if (Test-Path -LiteralPath $dest -PathType Leaf) {
     if ((Get-FileHash -LiteralPath $dest).Hash -eq (Get-FileHash -LiteralPath $item.FullName).Hash) { continue }
     New-Item -ItemType Directory -Force -Path (Split-Path $saved -Parent) | Out-Null
     [IO.File]::Replace($item.FullName,$dest,$saved)
    } else {
     [IO.File]::Move($item.FullName,$dest)
    }
    [void]$changed.Add($relative)
   }
  }
  $committed=$true
 } catch {
  $failure=$_
  for ($i=$edits.Count-1; $i -ge 0; $i--) {
   $rel=$edits[$i]
   try {
    $dst=Join-Path $live $rel
    $undo=Join-Path $undoDir $rel
    if (!(Test-Path -LiteralPath $undo)) { [IO.File]::Delete($dst) }
    elseif (Test-Path -LiteralPath $dst) { [IO.File]::Replace($undo,$dst,(Join-Path $stage $rel)) }
    else { [IO.File]::Move($undo,$dst) }
   } catch {
    $recoveryFailed=$true
    Write-Warning "Restore $rel manually from $undoDir : $_"
   }
  }
  foreach ($relative in $changed) {
   try {
    $dest=Join-Path $updater $relative
    $saved=Join-Path $upOld $relative
    if (Test-Path -LiteralPath $saved) { [IO.File]::Replace($saved,$dest,(Join-Path $upStage $relative)) }
    else { [IO.File]::Delete($dest) }
   } catch {
    $recoveryFailed=$true
    Write-Warning "Restore $relative manually from $upOld : $_"
   }
  }
  try {
   if ($oldPromoted) { RenameDirectory $backup $old }
   if ($backupMoved) { RenameDirectory $previous $backup }
   if ($newMoved) { RenameDirectory $live $stage }
   if ($liveMoved) { RenameDirectory $old $live }
  } catch {
   $recoveryFailed=$true
   Write-Warning "Automatic recovery failed: $_"
  }
  throw $failure
 }
 if (!$Confirmed) { Write-Output 'Installation complete. Reload PlayerNav manually when ready.' }
} finally {
 try {
  if (Test-Path -LiteralPath $work) {
   if (!$committed -or $recoveryFailed) { Write-Warning "Recovery files retained at $work" }
   else {
    try { Remove-Item -LiteralPath $work -Recurse -Force }
    catch { Write-Warning "Installation succeeded; cleanup incomplete at $work" }
   }
  }
 } finally { $lock.Dispose() }
}
