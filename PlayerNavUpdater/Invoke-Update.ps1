# One process per explicit in-game request. Never run text supplied by chat.
$ErrorActionPreference = 'Stop'
$request = Join-Path $PSScriptRoot 'request.txt'
$line = [IO.File]::ReadAllText($request)
if ($line -cmatch '^([0-9]{10,24}) (Stable|Feature-Testing|Rollback|Check)$') {
 $id = $Matches[1]
 $action = $Matches[2]
} else { throw 'Invalid request' }
$job = Join-Path $PSScriptRoot "job-$id"
$live = Join-Path (Split-Path $PSScriptRoot -Parent) 'PlayerNav'
$backend = Join-Path $PSScriptRoot 'tools\Update-PlayerNav.ps1'
$ascii = [Text.Encoding]::ASCII
function Report([string]$Message) {
 [IO.File]::WriteAllText("$job.tmp",$Message,$ascii)
 [IO.File]::Move("$job.tmp","$job.result")
}
$guard = [IO.File]::Open((Join-Path $PSScriptRoot 'worker.lock'),'OpenOrCreate','ReadWrite','None')
try {
 if ((Test-Path "$job.ready") -or (Test-Path "$job.result") -or (Test-Path "$job.go")) { return }
 if (((Get-Date) - (Get-Item $request).LastWriteTime).TotalSeconds -gt 30) { return }
 if (!(Test-Path -LiteralPath $backend -PathType Leaf) -or !(Test-Path -LiteralPath "$PSScriptRoot\tools\GitHubTransport.ps1" -PathType Leaf)) { throw 'Updater backend missing.' }
 if (!(Test-Path -LiteralPath (Join-Path $live 'PlayerNav.lua') -PathType Leaf)) { throw 'PlayerNav not installed.' }
 $options = @{AddonPath=$live; Confirmed=$true; Transport='Development'}
 if ($action -eq 'Rollback') {
  if (!(Test-Path -LiteralPath "$live.rollback\PlayerNav.lua" -PathType Leaf)) { throw 'No backup available.' }
  $options.Rollback=$true
 } else {
  if (!(Get-Command gh.exe -CommandType Application -ErrorAction SilentlyContinue)) { throw 'Install GitHub CLI and restart Windower.' }
  $remote = & gh.exe api --hostname github.com repos/techmaster998/PlayerNav/branches/Feature-Testing --jq '.commit.sha'
  if ($LASTEXITCODE -ne 0) { throw 'Check gh auth login for github.com.' }
  if ($remote -notmatch '^[a-f0-9]{40}$') { throw 'Invalid branch response.' }
  if ($action -eq 'Check') { Report 'CHECKED'; return }
  if ($action -eq 'Stable') { $options.Latest=$true } else {
   $options.Branch='Feature-Testing'
   $profilePath=Join-Path $PSScriptRoot 'developer.txt'
   if ((Test-Path -LiteralPath $profilePath) -and ([IO.File]::ReadAllText($profilePath).Trim() -ceq 'Feature-Testing')) {
    $options.IncludeUpdater=$true
    $meta=Join-Path $live '.playernav-version.json'
    $stamp=Join-Path $PSScriptRoot 'installed-sha.txt'
    if ((Test-Path -LiteralPath $meta) -and (Test-Path -LiteralPath $stamp)) {
     $current=$null
     try { $current=Get-Content -LiteralPath $meta -Raw | ConvertFrom-Json } catch { $current=$null }
     # An older updater could install this commit's Lua and refresh itself
     # while skipping the catalog and attribution. Allow the second update
     # to repair those required assets even if the commit is already current.
     $transportComplete=$true
     if (Test-Path -LiteralPath (Join-Path $live 'modules/transport_service.lua') -PathType Leaf) {
      foreach ($required in @('modules/transport-locations.tsv','modules/transport-SuperWarp-LICENSE.txt')) {
       if (!(Test-Path -LiteralPath (Join-Path $live $required) -PathType Leaf)) { $transportComplete=$false }
      }
     }
     if ($transportComplete -and $current.ref -ceq 'Feature-Testing' -and $current.commit -ceq $remote -and [IO.File]::ReadAllText($stamp).Trim() -ceq $remote) {
      Report 'CURRENT'
      return
     }
    }
   }
  }
 }
 [IO.File]::WriteAllText("$job.ready",'READY',$ascii)
 $until=[DateTime]::UtcNow.AddSeconds(30)
 while (!(Test-Path -LiteralPath "$job.go")) {
  if ([DateTime]::UtcNow -gt $until) { throw 'No acknowledgement. Installation unchanged.' }
  Start-Sleep -Milliseconds 200
 }
 if ([IO.File]::ReadAllText($request) -cne $line) { throw 'Request changed. Cancelled.' }
 & $backend @options
 if (!(Test-Path -LiteralPath "$live\PlayerNav.lua" -PathType Leaf)) { throw 'Installation missing after swap.' }
 if ($options.IncludeUpdater) { Report 'UPDATED' } else { Report 'OK' }
} catch {
 $message=($_.Exception.Message -replace '[\r\n]+',' ')
 Write-Warning $message
 Report ("ERROR "+$message.Substring(0,[Math]::Min(180,$message.Length)))
} finally {
 $guard.Dispose()
 Get-ChildItem -LiteralPath $PSScriptRoot -File -Filter 'job-*' -ErrorAction SilentlyContinue |
  Where-Object { $_.Name -match '^job-[0-9]{10,24}\.(go|ready|result|tmp)$' -and $_.LastWriteTime -lt (Get-Date).AddDays(-1) } |
  Remove-Item -ErrorAction SilentlyContinue
}
