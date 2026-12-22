# True Gamers launcher design: everything the page needs on a PC besides the five basic files.
# The RentalGames Utility runs this from GitHub after Installation and after Update design.
#
# Test from an unpacked folder, without GitHub:
#   powershell -ExecutionPolicy Bypass -File .\setup.ps1 -Base C:\RentalGames -Source .
param(
    [Parameter(Mandatory = $true)][string]$Base,
    [string]$Raw = 'https://raw.githubusercontent.com/tgi-bot/rental-images/main/design',
    [string]$Source = '',
    [switch]$TaskOnly          # used by the script itself when it asks for administrator rights
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$TaskName = 'RentalGames Installed Games Scan'
$Base = $Base.TrimEnd('\')

# Source file -> place on the PC
$files = [ordered]@{
    'index.html'             = 'html_rental_launcher\index.html'
    'css/style.css'          = 'html_rental_launcher\css\style.css'
    'js/script.js'           = 'html_rental_launcher\js\script.js'
    'js/custom_games.js'     = 'html_rental_launcher\js\custom_games.js'
    'images/bg_arena.jpg'    = 'html_rental_launcher\images\bg_arena.jpg'
    'images/logo.png'        = 'html_rental_launcher\images\logo.png'
    'ScanInstalledGames.ps1' = 'ScanInstalledGames.ps1'
    'ScanHidden.vbs'         = 'ScanHidden.vbs'
}

# C: = every 2 minutes. Another drive can be shared by the whole club = every 10 minutes.
$minutes = if ($Base -like 'C:*') { 2 } else { 10 }
$vbs     = "$Base\ScanHidden.vbs"      # not Join-Path: an administrator may not see a network drive
$scanOn  = "Automatic scan is on: every $minutes minutes, for any Windows user."
function Test-Scan {
    $t = Get-ScheduledTask -TaskName $TaskName -ErrorAction SilentlyContinue
    return [bool]($t -and "$($t.Actions.Arguments)" -like "*$vbs*" -and $t.Principal.GroupId)
}
# Runs for whoever is signed in, not only for the admin who runs the utility
function Register-Scan {
    $action  = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument "`"$vbs`""
    $repeat  = New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes $minutes)
    $trigger = New-ScheduledTaskTrigger -AtLogOn
    $trigger.Repetition = $repeat.Repetition
    $who     = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Limited     # Users
    $set     = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
    Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger @($trigger, $repeat) -Principal $who -Settings $set -Force | Out-Null
}
if ($TaskOnly) {
    try { Register-Scan; exit 0 } catch { exit 1 }
}

try {
    # html_rental_launcher itself may be missing: after a clean installation the stock page is inside
    # the launcher. It is created below together with the files.
    if (-not (Test-Path (Join-Path $Base 'RentalLauncher.exe'))) { throw "RentalGames is not installed in $Base" }

    # 1. Fetch everything first. Nothing on the PC changes unless every file arrived.
    $tmp = Join-Path $env:TEMP ('tg_design_' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Force -Path $tmp | Out-Null
    foreach ($f in $files.Keys) {
        $dest = Join-Path $tmp ($f -replace '/', '\')
        New-Item -ItemType Directory -Force -Path (Split-Path $dest) | Out-Null
        if ($Source) { Copy-Item -LiteralPath (Join-Path $Source ($f -replace '/', '\')) -Destination $dest }
        else { Invoke-WebRequest -Uri "$Raw/$f`?nc=$(Get-Random)" -OutFile $dest -UseBasicParsing -TimeoutSec 60 }
        if ((Get-Item $dest).Length -eq 0) { throw "Empty file: $f" }
    }
    if ((Get-Content (Join-Path $tmp 'index.html') -Raw) -notmatch 'GAME-LIST-ARR') { throw 'index.html is damaged' }
    foreach ($f in $files.Keys) {
        $dest = Join-Path $Base $files[$f]
        New-Item -ItemType Directory -Force -Path (Split-Path $dest) | Out-Null
        Copy-Item -LiteralPath (Join-Path $tmp ($f -replace '/', '\')) -Destination $dest -Force
    }
    Remove-Item $tmp -Recurse -Force -ErrorAction SilentlyContinue
    Write-Output 'Page and scan files installed.'

    # 2. First scan. Runs before the cache is cleared: it reads the game list from there for covers.
    & powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $Base 'ScanInstalledGames.ps1') | Select-Object -Last 1

    # 3. Page cache, otherwise the launcher keeps showing the old page
    Remove-Item -LiteralPath (Join-Path $Base 'Cache\RentalLauncher\indexpage') -Force -ErrorAction SilentlyContinue
    Write-Output 'Page cache cleared.'

    # 4. Scheduled scan. Only this step needs an administrator, so only it asks for the rights.
    #    Without them the design still works; the list of installed games just stops updating by itself.
    $admin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if ($admin) { Register-Scan; Write-Output $scanOn }
    elseif (Test-Scan) { Write-Output 'Automatic scan is already on.' }
    else {
        Write-Output 'Asking for administrator rights to turn on the automatic scan...'
        try {
            $p = Start-Process -FilePath 'powershell.exe' -Verb RunAs -WindowStyle Hidden -Wait -PassThru -ArgumentList `
                "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Base `"$Base`" -TaskOnly"
            if ($p.ExitCode -ne 0) { throw "code $($p.ExitCode)" }
            Write-Output $scanOn
        } catch {
            Write-Output '[WARN] Automatic scan is NOT on: administrator rights were not given. Press Update design again and choose Yes.'
        }
    }
    exit 0
}
catch {
    Write-Output "[ERROR] $($_.Exception.Message)"
    exit 1
}
