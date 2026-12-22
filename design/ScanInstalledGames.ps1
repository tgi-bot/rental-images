# ScanInstalledGames.ps1
# Finds the games that are installed on this PC and writes the list to
#   html_rental_launcher\js\installed_games.js
# The Rental main page (html_rental_launcher\index.html) then shows only those games.
#
# Detects: Steam (all libraries), Epic Games, Riot (VALORANT, LoL, LoR, 2XKO),
#          Battle.net (WoW, WoW Classic, Overwatch 2, Hearthstone, HotS, StarCraft, Warcraft III,
#          Diablo II Resurrected), Ubisoft (R6 Siege), Escape from Tarkov (+Arena),
#          Genshin Impact, World of Tanks.
# Manual fixes: edit installed_games_extra.txt next to this script.
#   +730   always show game 730
#   -730   always hide game 730
# Windows PowerShell 5.1 compatible.

$ErrorActionPreference = 'SilentlyContinue'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$outFile = Join-Path $root 'html_rental_launcher\js\installed_games.js'
$extraFile = Join-Path $root 'installed_games_extra.txt'

$found = New-Object 'System.Collections.Generic.HashSet[string]' ([StringComparer]::OrdinalIgnoreCase)
# Read a file even while Steam or a game has it open.
function Read-Shared([string]$path) {
    try {
        $fs = New-Object System.IO.FileStream($path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]'ReadWrite, Delete')
        $sr = New-Object System.IO.StreamReader($fs)
        $t = $sr.ReadToEnd(); $sr.Close(); $fs.Close()
        return $t
    } catch { return $null }
}
function Add-Game([string]$id, [string]$why) {
    if ($id -and $found.Add($id)) { Write-Host ("  + {0,-36} {1}" -f $id, $why) }
}

# ---------------- Steam ----------------
Write-Host 'Steam...'
$steamRoots = @()
foreach ($k in 'HKCU:\Software\Valve\Steam', 'HKLM:\SOFTWARE\WOW6432Node\Valve\Steam', 'HKLM:\SOFTWARE\Valve\Steam') {
    $p = Get-ItemProperty $k
    if ($p.SteamPath)   { $steamRoots += $p.SteamPath }
    if ($p.InstallPath) { $steamRoots += $p.InstallPath }
}
# Paths seen in the Rental log, plus common defaults
$steamRoots += 'S:\New folder\Steam', 'C:\Program Files (x86)\Steam', 'C:\Program Files\Steam'

$libraries = @()
foreach ($r in $steamRoots) {
    $r = $r -replace '/', '\'
    $apps = Join-Path $r 'steamapps'
    if (-not (Test-Path $apps)) { continue }
    $libraries += $apps
    $vdf = Join-Path $apps 'libraryfolders.vdf'
    if (Test-Path $vdf) {
        foreach ($m in [regex]::Matches((Get-Content $vdf -Raw), '"path"\s+"([^"]+)"')) {
            $lib = Join-Path ($m.Groups[1].Value -replace '\\\\', '\') 'steamapps'
            if (Test-Path $lib) { $libraries += $lib }
        }
    }
}
# Also look for a steamapps folder at the top of every local drive
foreach ($d in (Get-PSDrive -PSProvider FileSystem)) {
    foreach ($sub in 'SteamLibrary\steamapps', 'Steam\steamapps', 'Games\SteamLibrary\steamapps') {
        $lib = Join-Path $d.Root $sub
        if (Test-Path $lib) { $libraries += $lib }
    }
}
$libraries = $libraries | ForEach-Object { (Resolve-Path $_).Path.TrimEnd('\') } | Sort-Object -Unique

# Remember where each Steam game lives, so a game is not hidden just because
# Steam was rewriting its manifest file at the moment of the scan.
$knownFile = Join-Path $root 'installed_games_known.txt'
$knownDirs = @{}
if (Test-Path $knownFile) {
    foreach ($l in (Get-Content $knownFile)) {
        $parts = $l -split '\|', 2
        if ($parts.Count -eq 2) { $knownDirs[$parts[0]] = $parts[1] }
    }
}
foreach ($lib in $libraries) {
    Write-Host "  library: $lib"
    foreach ($acf in (Get-ChildItem -Path $lib -Filter 'appmanifest_*.acf')) {
        $txt = Read-Shared $acf.FullName
        $fileId = [regex]::Match($acf.Name, 'appmanifest_(\d+)\.acf').Groups[1].Value
        if (-not $txt) {
            # Steam is busy with this file (game running or updating): trust that it exists.
            if ($fileId) { Add-Game $fileId "Steam: manifest busy" }
            continue
        }
        $appid = [regex]::Match($txt, '"appid"\s+"(\d+)"').Groups[1].Value
        if (-not $appid) { $appid = $fileId }
        $dir   = [regex]::Match($txt, '"installdir"\s+"([^"]+)"').Groups[1].Value
        $flags = [regex]::Match($txt, '"StateFlags"\s+"(\d+)"').Groups[1].Value
        if (-not $appid) { continue }
        $gameDir = Join-Path (Join-Path $lib 'common') $dir
        # StateFlags bit 4 = fully installed. Accept the game if that bit is set, or if its folder exists.
        $ok = ($flags -and (([int]$flags -band 4) -ne 0)) -or ($dir -and (Test-Path $gameDir))
        if ($ok) {
            Add-Game $appid "Steam: $dir"
            if ($dir) { $knownDirs[$appid] = $gameDir }
            # Installed DLC / sub-games (e.g. Black Ops 6, Warzone inside Call of Duty HQ)
            $dlcs = @([regex]::Matches($txt, '"dlcappid"\s+"(\d+)"') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
            foreach ($dlc in $dlcs) { Add-Game $dlc "Steam: part of $dir" }
            # Call of Duty HQ: Rental lists each CoD game under its own id. If Steam did not
            # say which parts are installed, show all CoD HQ games.
            if ($appid -eq '1938090') {
                $codIds = '1962663', '2933620', '3606480', '3595230', '3595270', '4435490'
                $anyCod = $false
                foreach ($c in $codIds) { if ($dlcs -contains $c) { $anyCod = $true } }
                if (-not $anyCod) { foreach ($c in $codIds) { Add-Game $c 'Steam: Call of Duty HQ' } }
            }
        }
    }
}

# Games seen before whose folder is still there
foreach ($id in @($knownDirs.Keys)) {
    if (-not $found.Contains($id)) {
        if (Test-Path $knownDirs[$id]) { Add-Game $id "Steam folder: $($knownDirs[$id])" }
        else { $knownDirs.Remove($id) }
    }
}
# Counter-Strike 2 by its game file, in every library
foreach ($lib in $libraries) {
    if (Test-Path (Join-Path $lib 'common\Counter-Strike Global Offensive\game\bin\win64\cs2.exe')) { Add-Game '730' 'Steam: cs2.exe' }
}
# Write only when something changed: S: can be shared by every PC in the club.
$knownNew = @($knownDirs.Keys | Sort-Object | ForEach-Object { "$_|$($knownDirs[$_])" })
$knownOld = @(if (Test-Path $knownFile) { Get-Content $knownFile })
if (($knownNew -join "`n") -ne ($knownOld -join "`n")) { $knownNew | Set-Content -Path $knownFile -Encoding UTF8 }

# ---------------- Epic Games (Fortnite, Rocket League = Sugar, Fall Guys) ----------------
Write-Host 'Epic Games...'
# 1) Epic launcher manifests (the manifest folder can be moved, so also read it from the registry)
$epicDirs = @(Join-Path $env:ProgramData 'Epic\EpicGamesLauncher\Data\Manifests', 'C:\ProgramData\Epic\EpicGamesLauncher\Data\Manifests')
foreach ($k in 'HKLM:\SOFTWARE\WOW6432Node\Epic Games\EpicGamesLauncher', 'HKLM:\SOFTWARE\Epic Games\EpicGamesLauncher') {
    $p = Get-ItemProperty $k
    if ($p.AppDataPath) { $epicDirs += (Join-Path $p.AppDataPath 'Manifests') }
}
foreach ($dir in ($epicDirs | Sort-Object -Unique)) {
    foreach ($item in (Get-ChildItem -Path $dir -Filter '*.item')) {
        $j = Get-Content $item.FullName -Raw | ConvertFrom-Json
        if ($j.InstallLocation -and (Test-Path $j.InstallLocation)) {
            Add-Game $j.AppName "Epic: $($j.DisplayName)"
            if ($j.MainGameAppName) { Add-Game $j.MainGameAppName "Epic: $($j.DisplayName)" }
            if ($j.CatalogItemId)   { Add-Game $j.CatalogItemId "Epic: $($j.DisplayName)" }
        }
    }
}
# 2) Epic's own installed list
$dat = Join-Path $env:ProgramData 'Epic\UnrealEngineLauncher\LauncherInstalled.dat'
if (Test-Path $dat) {
    $j = Get-Content $dat -Raw | ConvertFrom-Json
    foreach ($e in $j.InstallationList) {
        if ($e.InstallLocation -and (Test-Path $e.InstallLocation)) { Add-Game $e.AppName "Epic list: $($e.InstallLocation)" }
    }
}
# 3) Game files on disk (for games copied to the PC without the Epic launcher)
$epicGames = [ordered]@{
    'Fortnite' = 'FortniteGame\Binaries\Win64\FortniteClient-Win64-Shipping.exe', 'FortniteGame\Binaries\Win64\FortniteLauncher.exe'
    'Sugar'    = 'Binaries\Win64\RocketLeague.exe', 'Binaries\Win32\RocketLeague.exe'
    '0a2d9f6403244d12969e11da6713137b' = 'FallGuys_client_game.exe', 'FallGuys_client.exe'
}
$epicFolders = @{ 'Fortnite' = 'Fortnite'; 'Sugar' = 'rocketleague', 'Rocket League', 'RocketLeague'; '0a2d9f6403244d12969e11da6713137b' = 'FallGuys', 'Fall Guys' }
$parents = @()
foreach ($d in (Get-PSDrive -PSProvider FileSystem | Where-Object { $_.Free -ne $null })) {
    foreach ($sub in '', 'Program Files\Epic Games', 'Program Files (x86)\Epic Games', 'Epic Games', 'Games', 'Games\Epic Games', 'EpicGames', 'Program Files', 'New folder', 'New folder\Epic Games') {
        $p = Join-Path $d.Root $sub
        if (Test-Path $p) { $parents += $p }
    }
}
foreach ($id in $epicGames.Keys) {
    if ($found.Contains($id)) { continue }
    :search foreach ($par in $parents) {
        foreach ($folder in $epicFolders[$id]) {
            foreach ($exe in $epicGames[$id]) {
                $f = Join-Path (Join-Path $par $folder) $exe
                if (Test-Path $f) { Add-Game $id "Epic files: $f"; break search }
            }
        }
    }
}

# ---------------- Riot (valorant, league_of_legends, bacon = LoR, lion = 2XKO) ----------------
Write-Host 'Riot...'
$riotMeta = Join-Path $env:ProgramData 'Riot Games\Metadata'
foreach ($prod in 'valorant', 'league_of_legends', 'bacon', 'lion') {
    $yaml = Join-Path $riotMeta "$prod.live\$prod.live.product_settings.yaml"
    if (Test-Path $yaml) {
        $path = [regex]::Match((Get-Content $yaml -Raw), 'product_install_full_path:\s*"?([^"\r\n]+)"?').Groups[1].Value
        if ((-not $path) -or (Test-Path $path)) { Add-Game $prod "Riot: $path" }
    }
}

# ---------------- Uninstall registry (Battle.net, Riot fallback) ----------------
Write-Host 'Installed programs...'
$uninstall = @()
foreach ($k in 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
               'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
               'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\*') {
    $uninstall += Get-ItemProperty $k | Where-Object { $_.DisplayName }
}
function Test-Program([string]$pattern) {
    foreach ($u in $uninstall) {
        if ($u.DisplayName -match $pattern) {
            if (-not $u.InstallLocation -or (Test-Path $u.InstallLocation)) { return $true }
        }
    }
    return $false
}
$byName = [ordered]@{
    'prometheus'        = '^Overwatch'
    'hs_beta'           = '^Hearthstone$'
    'heroes'            = '^Heroes of the Storm$'
    's1'                = '^StarCraft$'
    's1r'               = '^StarCraft( Remastered)?$'
    's2'                = '^StarCraft II$'
    'valorant'          = '^VALORANT$'
    'league_of_legends' = '^League of Legends$'
    'bacon'             = '^Legends of Runeterra$'
    'lion'              = '^2XKO$'
    'osi'               = '^Diablo II.*Resurrected'
    'w3'                = '^Warcraft III'
    'eft'               = '^(Escape from Tarkov|EscapeFromTarkov)$'
    'efta'              = '^(Escape from Tarkov Arena|EscapeFromTarkovArena)'
    'hk4e_global'       = '^Genshin Impact'
    'wot'               = '^World of Tanks'
}
foreach ($id in $byName.Keys) {
    if (Test-Program $byName[$id]) { Add-Game $id 'installed program' }
}

# ---------------- Game files on disk (Battle.net, Tarkov, Genshin, World of Tanks) ----------------
Write-Host 'Game folders...'
$probeParents = @()
foreach ($d in (Get-PSDrive -PSProvider FileSystem | Where-Object { $_.Free -ne $null })) {
    foreach ($sub in '', 'Program Files', 'Program Files (x86)', 'Games', 'New folder', 'Battle.net', 'Blizzard', 'Blizzard Games',
                     'Battlestate Games', 'Program Files\HoYoPlay\games', 'HoYoPlay\games', 'Program Files\Genshin Impact',
                     'Wargaming.net', 'Games\Wargaming.net', 'New folder\Battle.net', 'New folder\Games') {
        $p = Join-Path $d.Root $sub
        if (Test-Path $p) { $probeParents += $p }
    }
}
$probeParents = $probeParents | Sort-Object -Unique
$probes = [ordered]@{
    'wow'         = 'World of Warcraft\_retail_\Wow.exe'
    'wow_classic' = 'World of Warcraft\_classic_\WowClassic.exe', 'World of Warcraft\_classic_era_\WowClassic.exe', 'World of Warcraft\_anniversary_\WowClassic.exe'
    'w3'          = 'Warcraft III\_retail_\x86_64\Warcraft III.exe', 'Warcraft III\Warcraft III.exe'
    'osi'         = 'Diablo II Resurrected\D2R.exe'
    's2'          = 'StarCraft II\StarCraft II.exe'
    's1r'         = 'StarCraft\x86_64\StarCraft.exe', 'StarCraft\StarCraft.exe'
    's1'          = 'StarCraft\x86_64\StarCraft.exe', 'StarCraft\StarCraft.exe'
    'heroes'      = 'Heroes of the Storm\Heroes of the Storm.exe'
    'hs_beta'     = 'Hearthstone\Hearthstone.exe'
    'prometheus'  = 'Overwatch\_retail_\Overwatch.exe', 'Overwatch\Overwatch Launcher.exe'
    'eft'         = 'EFT\EscapeFromTarkov.exe', 'Escape from Tarkov\EscapeFromTarkov.exe', 'EscapeFromTarkov\EscapeFromTarkov.exe'
    'efta'        = 'EFT Arena\EscapeFromTarkovArena.exe', 'Escape from Tarkov Arena\EscapeFromTarkovArena.exe', 'EscapeFromTarkovArena\EscapeFromTarkovArena.exe'
    'hk4e_global' = 'Genshin Impact\Genshin Impact game\GenshinImpact.exe', 'Genshin Impact game\GenshinImpact.exe', 'GenshinImpact\GenshinImpact.exe'
    'wot'         = 'World_of_Tanks\WorldOfTanks.exe', 'World of Tanks\WorldOfTanks.exe', 'World_of_Tanks_EU\WorldOfTanks.exe', 'World_of_Tanks_NA\WorldOfTanks.exe', 'World_of_Tanks_ASIA\WorldOfTanks.exe', 'Tanki\WorldOfTanks.exe'
}
foreach ($id in $probes.Keys) {
    if ($found.Contains($id)) { continue }
    :probe foreach ($par in $probeParents) {
        foreach ($rel in $probes[$id]) {
            $f = Join-Path $par $rel
            if (Test-Path $f) { Add-Game $id "file: $f"; break probe }
        }
    }
}
# World of Warcraft installed through Battle.net in another folder: check its sub-folders
foreach ($u in $uninstall) {
    if ($u.DisplayName -match '^World of Warcraft' -and $u.InstallLocation -and (Test-Path $u.InstallLocation)) {
        if (Test-Path (Join-Path $u.InstallLocation '_retail_')) { Add-Game 'wow' 'WoW retail' }
        foreach ($c in '_classic_', '_classic_era_', '_anniversary_') {
            if (Test-Path (Join-Path $u.InstallLocation $c)) { Add-Game 'wow_classic' 'WoW classic' }
        }
    }
}

# ---------------- Ubisoft Connect (635/0 = Rainbow Six Siege) ----------------
Write-Host 'Ubisoft...'
foreach ($k in 'HKLM:\SOFTWARE\WOW6432Node\Ubisoft\Launcher\Installs\635', 'HKLM:\SOFTWARE\Ubisoft\Launcher\Installs\635') {
    $p = Get-ItemProperty $k
    if ($p.InstallDir -and (Test-Path $p.InstallDir)) { Add-Game '635/0' "Ubisoft: $($p.InstallDir)" }
}

# ---------------- Manual fixes ----------------
if (-not (Test-Path $extraFile)) {
    @(
        '# One game per line. Use the game id from the Rental list.',
        '# +id  = always show this game     -id = always hide this game',
        '# Example:',
        '# +730',
        '# -570'
    ) | Set-Content -Path $extraFile -Encoding UTF8
}
foreach ($line in (Get-Content $extraFile)) {
    $l = $line.Trim()
    if ($l.StartsWith('+')) { Add-Game $l.Substring(1).Trim() 'manual' }
    elseif ($l.StartsWith('-')) { [void]$found.Remove($l.Substring(1).Trim()); Write-Host "  - $($l.Substring(1).Trim())  manual" }
}

# ---------------- Missing covers ----------------
# With our own page Rental's launcher does not download covers of new games, so do it here.
# Game ids come from the page Rental saved at its last start. Order: our GitHub (own covers),
# Rental's server, Steam. Existing covers are never touched.
$coversDir  = Join-Path $root 'launcher_game_images'
$savedPage  = Join-Path $root 'Cache\RentalLauncher\indexpage'
$retryFile  = Join-Path $root 'covers_retry.txt'
function Save-Cover([string]$url, [string]$file) {
    try {
        $req = [System.Net.HttpWebRequest]::Create($url)
        $req.Timeout = 10000; $req.ReadWriteTimeout = 10000; $req.UserAgent = 'TG-Rental-Covers'
        $resp = $req.GetResponse()
        $ms = New-Object System.IO.MemoryStream
        $st = $resp.GetResponseStream(); $st.CopyTo($ms); $st.Close(); $resp.Close()
        $b = $ms.ToArray()
        # Accept only real JPEG or PNG pictures, not an error page
        if ($b.Length -lt 1000) { return $false }
        $jpg = ($b[0] -eq 0xFF -and $b[1] -eq 0xD8)
        $png = ($b[0] -eq 0x89 -and $b[1] -eq 0x50)
        if (-not ($jpg -or $png)) { return $false }
        [void](New-Item -ItemType Directory -Force -Path (Split-Path $file))
        [System.IO.File]::WriteAllBytes("$file.tmp", $b)
        Move-Item -LiteralPath "$file.tmp" -Destination $file -Force
        return $true
    } catch { return $false }
}
$pageText = $null
if (Test-Path $savedPage) { $pageText = Read-Shared $savedPage }
if ($pageText) {
    [System.Net.ServicePointManager]::SecurityProtocol = [System.Net.ServicePointManager]::SecurityProtocol -bor [System.Net.SecurityProtocolType]::Tls12
    # Covers found nowhere are tried again after an hour, not every 2 minutes
    $retry = @{}
    if (Test-Path $retryFile) {
        foreach ($l in (Get-Content $retryFile)) {
            $parts = $l -split '\|', 2
            if ($parts.Count -eq 2) { $retry[$parts[0]] = [long]$parts[1] }
        }
    }
    $now = (Get-Date).Ticks
    $hour = [TimeSpan]::FromHours(1).Ticks
    $tried = 0; $retryChanged = $false
    $coverIds = @([regex]::Matches($pageText, '"RentalId":"([A-Za-z0-9_\-]+)"') | ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique)
    foreach ($id in $coverIds) {
        $file = Join-Path $coversDir "$id\header.jpg"
        if (Test-Path $file) { continue }
        if ($retry.ContainsKey($id) -and ($now - $retry[$id]) -lt $hour) { continue }
        if ($tried -ge 25) { break }     # the rest at the next scan
        $tried++
        $urls = @(
            "https://raw.githubusercontent.com/tgi-bot/rental-images/main/launcher_game_images/$id/header.jpg",
            "http://download.rentalgames.ru/images/games/$id/header.jpg"
        )
        if ($id -match '^(\d+)') { $urls += "https://shared.cloudflare.steamstatic.com/store_item_assets/steam/apps/$($Matches[1])/header.jpg" }
        $saved = $false
        foreach ($u in $urls) {
            if (Save-Cover $u $file) { Write-Host "  cover saved: $id  ($u)"; $saved = $true; break }
        }
        if ($saved) { if ($retry.ContainsKey($id)) { $retry.Remove($id); $retryChanged = $true } }
        else { Write-Host "  cover not found: $id"; $retry[$id] = $now; $retryChanged = $true }
    }
    if ($retryChanged) { @($retry.Keys | ForEach-Object { "$_|$($retry[$_])" }) | Set-Content -Path $retryFile -Encoding UTF8 }
}

# ---------------- Page update check ----------------
# Rental keeps a cached copy of the page. When index.html changes (new version of
# this page), delete that cache so Rental shows the new page.
$indexFile = Join-Path $root 'html_rental_launcher\index.html'
$hashFile  = Join-Path $root 'html_rental_launcher\js\page_version.txt'
if (Test-Path $indexFile) {
    $md5 = [System.Security.Cryptography.MD5]::Create()
    $hash = [System.BitConverter]::ToString($md5.ComputeHash([System.IO.File]::ReadAllBytes($indexFile)))
    $oldHash = ''
    if (Test-Path $hashFile) { $oldHash = (Get-Content $hashFile -Raw).Trim() }
    if ($hash -ne $oldHash) {
        Remove-Item -Force -ErrorAction SilentlyContinue (Join-Path $root 'Cache\RentalLauncher\indexpage')
        [System.IO.File]::WriteAllText($hashFile, $hash)
        Write-Host 'New page version found: cleared the Rental page cache.'
    }
}

# ---------------- Write the list ----------------
$ids = @($found) | Sort-Object
$json = ($ids | ForEach-Object { '"' + ($_ -replace '\\', '\\' -replace '"', '\"') + '"' }) -join ','
$js = "// Generated by ScanInstalledGames.ps1 on $(Get-Date -Format 'yyyy-MM-dd HH:mm')`r`n" +
      "// Re-run the scan after installing or removing games.`r`n" +
      "var installedGames = [$json];`r`n" +
      "var installedGamesTime = `"$(Get-Date -Format 'yyyy-MM-dd HH:mm')`";`r`n"
New-Item -ItemType Directory -Force -Path (Split-Path $outFile) | Out-Null
# Only rewrite the file when the list changed.
$oldList = ''
if (Test-Path $outFile) { $oldList = [regex]::Match((Get-Content $outFile -Raw), 'var installedGames = .*;').Value }
$newList = "var installedGames = [$json];"
if ($oldList -ne $newList) {
    [System.IO.File]::WriteAllText($outFile, $js, (New-Object System.Text.UTF8Encoding($false)))
    Write-Host 'Game list changed and was saved.'
} else {
    Write-Host 'No change since the last scan.'
}

Write-Host ''
Write-Host "Found $($ids.Count) installed games. Saved to $outFile"
