[CmdletBinding()]
param([string]$WindowerRoot=(Join-Path ${env:ProgramFiles(x86)} 'Windower'), [switch]$Developer)
$ErrorActionPreference='Stop'
$addons=Join-Path $WindowerRoot 'addons'
$dest=Join-Path $addons 'PlayerNavUpdater'
$source=Join-Path (Split-Path $PSScriptRoot -Parent) 'PlayerNavUpdater'
if (!(Test-Path -LiteralPath (Join-Path $addons 'PlayerNav\PlayerNav.lua') -PathType Leaf)) { throw 'Pass -WindowerRoot pointing to the live Windower directory.' }
if (!(Test-Path -LiteralPath "$source\modules\worker.lua")) { throw 'Check out Feature-Testing first.' }
if (Test-Path -LiteralPath $dest) {
 $backup=$dest+'.backup-'+(Get-Date -Format 'yyyyMMdd-HHmmss')
 Copy-Item -LiteralPath $dest -Destination $backup -Recurse -ErrorAction Stop
 Write-Output "Previous updater saved in $backup"
}
foreach ($dir in @($dest,"$dest\modules","$dest\tools")) { New-Item -Path $dir -ItemType Directory -Force | Out-Null }
foreach ($name in @('PlayerNavUpdater.lua','Start-Update.cmd','Invoke-Update.ps1')) {
 Copy-Item -LiteralPath (Join-Path $source $name) -Destination $dest -Force
}
Get-ChildItem -LiteralPath "$source\modules" -File -Filter '*.lua' | Copy-Item -Destination "$dest\modules" -Force
foreach ($name in @('Update-PlayerNav.ps1','GitHubTransport.ps1')) {
 Copy-Item -LiteralPath (Join-Path $PSScriptRoot $name) -Destination "$dest\tools" -Force
}
$profilePath=Join-Path $dest 'developer.txt'
if ($Developer) {
 Set-Content -LiteralPath $profilePath -Encoding ASCII -Value 'Feature-Testing'
} elseif (Test-Path -LiteralPath $profilePath) {
 Remove-Item -LiteralPath $profilePath
}
Write-Output "Installed updater in $dest. Use //lua load PlayerNavUpdater"
