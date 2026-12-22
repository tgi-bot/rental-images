# True Gamers launcher design: everything the page needs on a PC besides the five basic files.
# The RentalGames Utility runs this from GitHub after Installation and after Update design.
#
# Test from an unpacked folder, without GitHub:
#   powershell -ExecutionPolicy Bypass -File .\setup.ps1 -Base C:\RentalGames -Source .
param(
    [Parameter(Mandatory = $true)][string]$Base,
    [string]$Raw = 'https://raw.githubusercontent.com/tgi-bot/rental-images/main/design',
    [string]$Source = ''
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

    # 4. Scheduled scan for whoever is signed in, not only for the admin who runs the utility.
    #    C: = every 2 minutes. Another drive can be shared by the whole club = every 10 minutes.
    $minutes = if ($Base -like 'C:*') { 2 } else { 10 }
    $vbs = Join-Path $Base 'ScanHidden.vbs'
    try {
        $action  = New-ScheduledTaskAction -Execute 'wscript.exe' -Argument "`"$vbs`""
        $repeat  = New-ScheduledTaskTrigger -Once -At (Get-Date) -RepetitionInterval (New-TimeSpan -Minutes $minutes)
        $trigger = New-ScheduledTaskTrigger -AtLogOn
        $trigger.Repetition = $repeat.Repetition
        $who     = New-ScheduledTaskPrincipal -GroupId 'S-1-5-32-545' -RunLevel Limited     # Users
        $set     = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 5)
        Register-ScheduledTask -TaskName $TaskName -Action $action -Trigger @($trigger, $repeat) -Principal $who -Settings $set -Force | Out-Null
        Write-Output "Automatic scan is on: every $minutes minutes, for any Windows user."
    } catch {
        # Not an administrator: at least set it up for the current user
        & schtasks.exe /Create /TN $TaskName /SC MINUTE /MO $minutes /TR "wscript.exe \`"$vbs\`"" /F | Out-Null
        if ($LASTEXITCODE -ne 0) { throw 'Could not create the automatic scan. Run the utility as administrator.' }
        Write-Output "[WARN] Automatic scan is on only for $env:USERNAME. Run the utility as administrator to cover every user."
    }
    exit 0
}
catch {
    Write-Output "[ERROR] $($_.Exception.Message)"
    exit 1
}
