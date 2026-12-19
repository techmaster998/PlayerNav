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
 [switch]$Confirmed,
 [string]$AddonPath
)
$ErrorActionPreference='Stop'
$repo='techmaster998/PlayerNav'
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
$hadLive=Test-Path -LiteralPath $live
if ($hadLive -and !(Test-Path (Join-Path $live 'PlayerNav.lua') -PathType Leaf)) { throw 'Incomplete live installation; recover it before updating.' }
if ($Rollback -and !$hadLive) { throw 'Rollback requires a live installation.' }
if (!(Test-Path -LiteralPath $parent -PathType Container)) { throw 'Addon parent directory does not exist.' }
if (!$Confirmed -and (Read-Host 'Unload PlayerNav in Windower first. Type YES to continue') -cne 'YES') { return }
$work=Join-Path $parent ('.playernav-stage-'+[guid]::NewGuid().ToString('N'))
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
  $files=@($tree.tree | Where-Object { $_.type -eq 'blob' -and ($_.path -match '^(PlayerNav\.lua|geometry\.lua|INSTALL\.txt|README\.md|ARCHITECTURE\.md|modules/[a-zA-Z0-9_/-]+\.lua|data/(geometry190|tomb_entry)\.txt)$') })
  foreach ($file in $files) {
   $target=Join-Path $stage $file.path
   New-Item -ItemType Directory -Force -Path (Split-Path $target -Parent) | Out-Null
   $blob=Get-PlayerNavGitHub "repos/$repo/git/blobs/$($file.sha)"
   $bytes=[Convert]::FromBase64String($blob.content)
   $header=[Text.Encoding]::ASCII.GetBytes("blob $($bytes.Length)"+[char]0)
   $hash=[BitConverter]::ToString([Security.Cryptography.SHA1]::Create().ComputeHash([byte[]]($header+$bytes))).Replace('-','').ToLowerInvariant()
   if ($hash -ne $file.sha) { throw "Integrity check failed: $($file.path)" }
   [IO.File]::WriteAllBytes($target,$bytes)
  }
  @{ref=$ref;commit=$sha;installed=(Get-Date).ToString('o')} | ConvertTo-Json | Set-Content (Join-Path $stage '.playernav-version.json') -Encoding UTF8
 }
 foreach ($required in @('PlayerNav.lua','geometry.lua','data/geometry190.txt','data/tomb_entry.txt')) {
  if (!(Test-Path (Join-Path $stage $required))) { throw "Missing $required" }
 }
 if ((Select-String -LiteralPath (Join-Path $stage 'PlayerNav.lua') -SimpleMatch 'modules/quiet.lua' -Quiet) -and !(Test-Path (Join-Path $stage 'modules/quiet.lua'))) { throw 'Missing quiet module.' }
 # Retain unknown local files, but never carry obsolete managed Lua or geometry into the new version.
 if ($hadLive) {
 Get-ChildItem -LiteralPath $live -Recurse -File -Force | ForEach-Object {
  $relative=$_.FullName.Substring($live.Length+1).Replace('\','/')
  if ($relative -notmatch '(^|/)\.git(/|$)' -and $relative -notmatch '^(PlayerNav\.lua|geometry\.lua|INSTALL\.txt|README\.md|ARCHITECTURE\.md|modules/.*\.lua|data/(geometry190|tomb_entry)\.txt|\.playernav-version\.json)$') {
   $dest=Join-Path $stage $relative
   New-Item -ItemType Directory -Force -Path (Split-Path $dest -Parent) | Out-Null
   Copy-Item -LiteralPath $_.FullName -Destination $dest -Force
  }
 }
 PreserveLocal $live $stage
 }
 # Probe same-volume rename permissions without touching live files.
 $probe=Join-Path $work 'probe'
 $probeMoved=Join-Path $parent ('.playernav-probe-'+[guid]::NewGuid().ToString('N'))
 New-Item -ItemType Directory -Path $probe | Out-Null
 RenameDirectory $probe $probeMoved
 RenameDirectory $probeMoved $probe
 $liveMoved=$false
 $newMoved=$false
 $backupMoved=$false
 $oldPromoted=$false
 try {
  if ($hadLive) {
   RenameDirectory $live $old
   $liveMoved=$true
  }
  RenameDirectory $stage $live
  $newMoved=$true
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
  $committed=$true
 } catch {
  $failure=$_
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
