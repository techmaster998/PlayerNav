# GitHub transport. No credentials are sent in Public mode.
function Get-PlayerNavGitHub([string]$Endpoint) {
 if ($Endpoint -notmatch '^repos/techmaster998/PlayerNav/') { throw 'Unexpected GitHub endpoint.' }
 if ($Transport -eq 'Development') {
  if (!(Get-Command gh.exe -ErrorAction SilentlyContinue)) { throw 'Development transport requires GitHub CLI.' }
  $output = & gh.exe api $Endpoint
  if ($LASTEXITCODE -ne 0) { throw "GitHub CLI failed ($LASTEXITCODE)." }
  return ($output | Out-String | ConvertFrom-Json)
 }
 try {
  $previousTls=[Net.ServicePointManager]::SecurityProtocol
  try {
   [Net.ServicePointManager]::SecurityProtocol=$previousTls -bor [Net.SecurityProtocolType]::Tls12
   return Invoke-RestMethod -Uri ("https://api.github.com/"+$Endpoint) -Headers @{'User-Agent'='PlayerNavUpdater';Accept='application/vnd.github+json'} -TimeoutSec 60 -ErrorAction Stop
  } finally { [Net.ServicePointManager]::SecurityProtocol=$previousTls }
 } catch { throw "Public GitHub request failed. The repository must be public and reachable; API limits may apply. $($_.Exception.Message)" }
}
function Save-PlayerNavGitHubArchive([string]$Commit,[string]$Destination) {
 if ($Commit -notmatch '^[0-9a-f]{40} {
 for ($page=1; $page -le 100; $page++) {
  $items=@(Get-PlayerNavGitHub "repos/$repo/tags?per_page=100&page=$page")
  foreach ($item in $items) { if ($item.name) { $item.name } }
  if ($items.Count -lt 100) { return }
 }
 throw 'Tag pagination limit exceeded.'
}
) { throw 'Invalid archive commit SHA.' }
 $uri="https://api.github.com/repos/$repo/zipball/$Commit"
 try {
  $previousTls=[Net.ServicePointManager]::SecurityProtocol
  try {
   [Net.ServicePointManager]::SecurityProtocol=$previousTls -bor [Net.SecurityProtocolType]::Tls12
   Invoke-WebRequest -Uri $uri -OutFile $Destination -Headers @{'User-Agent'='PlayerNavUpdater';Accept='application/vnd.github+json'} -TimeoutSec 120 -UseBasicParsing -ErrorAction Stop
  } finally { [Net.ServicePointManager]::SecurityProtocol=$previousTls }
 } catch {
  throw "Public GitHub archive download failed. The repository must be public and reachable. $($_.Exception.Message)"
 }
 if (!(Test-Path -LiteralPath $Destination -PathType Leaf) -or (Get-Item -LiteralPath $Destination).Length -lt 100) {
  throw 'GitHub returned an invalid or empty source archive.'
 }
}
function Save-PlayerNavGitHubArchive([string]$Commit,[string]$Destination) {
 if ($Commit -notmatch '^[0-9a-f]{40}$') { throw 'Invalid archive commit SHA.' }
 $uri="https://api.github.com/repos/$repo/zipball/$Commit"
 try {
  $previousTls=[Net.ServicePointManager]::SecurityProtocol
  try {
   [Net.ServicePointManager]::SecurityProtocol=$previousTls -bor [Net.SecurityProtocolType]::Tls12
   Invoke-WebRequest -Uri $uri -OutFile $Destination -Headers @{'User-Agent'='PlayerNavUpdater';Accept='application/vnd.github+json'} -TimeoutSec 120 -UseBasicParsing -ErrorAction Stop
  } finally { [Net.ServicePointManager]::SecurityProtocol=$previousTls }
 } catch {
  throw "Public GitHub archive download failed. The repository must be public and reachable. $($_.Exception.Message)"
 }
 if (!(Test-Path -LiteralPath $Destination -PathType Leaf) -or (Get-Item -LiteralPath $Destination).Length -lt 100) {
  throw 'GitHub returned an invalid or empty source archive.'
 }
}
function Get-PlayerNavTags {
 for ($page=1; $page -le 100; $page++) {
  $items=@(Get-PlayerNavGitHub "repos/$repo/tags?per_page=100&page=$page")
  foreach ($item in $items) { if ($item.name) { $item.name } }
  if ($items.Count -lt 100) { return }
 }
 throw 'Tag pagination limit exceeded.'
}
