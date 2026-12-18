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
 [string]$AddonPath
)
$ErrorActionPreference='Stop'
$repo='techmaster998/PlayerNav'
function Invoke-GitHubCli([string[]]$Arguments) {
 $output = & gh.exe @Arguments
 if ($LASTEXITCODE -ne 0) { throw "GitHub CLI failed ($LASTEXITCODE)." }
 return $output
}
function LatestTag {
 $tag=Invoke-GitHubCli @('api',"repos/$repo/releases/latest",'--jq','.tag_name')
 if (!$tag) { throw 'No stable release published.' }
 return [string]$tag
}
if ($List) {
 Invoke-GitHubCli @('api','--paginate',"repos/$repo/tags",'--jq','.[].name')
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
if (!(Test-Path (Join-Path $live 'PlayerNav.lua'))) { throw 'Existing PlayerNav installation required.' }
if ((Read-Host 'Unload PlayerNav in Windower first. Type YES to continue') -cne 'YES') { return }
$work=Join-Path $parent ('.playernav-stage-'+[guid]::NewGuid().ToString('N'))
$old=Join-Path $work 'old'
$stage=Join-Path $work 'new'
New-Item -ItemType Directory -Path $work | Out-Null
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
 if ($Rollback) {
  if (!(Test-Path (Join-Path $backup 'PlayerNav.lua'))) { throw 'No rollback installation found.' }
  Copy-Item -LiteralPath $backup -Destination $stage -Recurse
 } else {
  if ($Latest) { $ref=LatestTag; $kind='tags' }
  elseif ($Version) { $ref=$Version; $kind='tags' }
  else { $ref=$Branch; $kind='heads' }
  $encoded=[uri]::EscapeDataString($ref)
  $sha=Invoke-GitHubCli @('api',"repos/$repo/commits/$kind/$encoded",'--jq','.sha')
  if ($sha -notmatch '^[0-9a-f]{40}$') { throw 'Invalid commit SHA.' }
  $tree=Invoke-GitHubCli @('api',"repos/$repo/git/trees/$($sha)?recursive=1") | Out-String | ConvertFrom-Json
  if ($tree.truncated) { throw 'Repository tree truncated.' }
  New-Item -ItemType Directory -Path $stage | Out-Null
  $files=@($tree.tree | Where-Object { $_.type -eq 'blob' -and ($_.path -match '^(PlayerNav\.lua|geometry\.lua|INSTALL\.txt|README\.md|ARCHITECTURE\.md|modules/[a-zA-Z0-9_/-]+\.lua|data/(geometry190|tomb_entry)\.txt)$') })
  foreach ($file in $files) {
   $target=Join-Path $stage $file.path
   New-Item -ItemType Directory -Force -Path (Split-Path $target -Parent) | Out-Null
   $blob=Invoke-GitHubCli @('api',"repos/$repo/git/blobs/$($file.sha)") | Out-String | ConvertFrom-Json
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
 Get-ChildItem -LiteralPath $live -Recurse -File -Force | ForEach-Object {
  $relative=$_.FullName.Substring($live.Length+1).Replace('\','/')
  if ($relative -notmatch '^(PlayerNav\.lua|geometry\.lua|INSTALL\.txt|README\.md|ARCHITECTURE\.md|modules/.*\.lua|data/(geometry190|tomb_entry)\.txt|\.playernav-version\.json)$') {
   $dest=Join-Path $stage $relative
   New-Item -ItemType Directory -Force -Path (Split-Path $dest -Parent) | Out-Null
   Copy-Item -LiteralPath $_.FullName -Destination $dest -Force
  }
 }
 PreserveLocal $live $stage
 Move-Item -LiteralPath $live -Destination $old
 try { Move-Item -LiteralPath $stage -Destination $live }
 catch { Move-Item -LiteralPath $old -Destination $live; throw }
 # Keep the immediately previous installation, including when rolling back.
 if (Test-Path $backup) { Move-Item -LiteralPath $backup -Destination (Join-Path $work 'previous-backup') }
 Move-Item -LiteralPath $old -Destination $backup
 Write-Output 'Installation complete. Reload PlayerNav manually when ready.'
} finally {
 # Never delete the only remaining copy of an installation.
 if (!(Test-Path $old) -and (Test-Path $live)) { Remove-Item -LiteralPath $work -Recurse -Force }
 else { Write-Warning "Recovery files retained at $work" }
}
