# installer.ps1: installs the SNMAS mods for Swords 'n Magic and Stuff.
#
# How to run: double-click install.cmd next to this file.
# How to undo: double-click uninstall.cmd.
#
# What it does, in order. Each step prints its name as it runs.
#   1. Checks that the game is closed.
#   2. Finds the game through Steam, or asks you to pick the game folder.
#   3. Checks that the mods are not installed already.
#   4. Decides whether UE4SS (the mod loader) is needed, and asks about one optional change: the Engine.ini
#      settings.
#   5. Checks that Windows allows changes to the game folder. It never asks for admin rights.
#   6. Backs up every file it is about to change into a dated folder inside the game folder, then copies
#      UE4SS if needed and the mods. Every change goes into a record, so uninstaller.ps1 can undo exactly those.
#   7. Only if you said yes: adds faster loading and texture settings to the game's Engine.ini.
#      The quest limit pak is built in step 6 and installed switched off, as .pak.off.
# It downloads nothing and changes nothing outside the game folder and Engine.ini.

# Optional settings for testing. Players do not need any of them.
param(
    # The game folder, to skip the search through Steam.
    [string]$GameFolder = "",
    # Steam's folder, used instead of the one in the Windows registry.
    [string]$SteamPath = "",
    # The folder Windows calls %LOCALAPPDATA%, where the game keeps Engine.ini.
    [string]$LocalAppData = $env:LOCALAPPDATA,
    # "yes" or "no" answers the Engine.ini question without asking.
    [string]$EngineIni = "",
    # Skips the "press Enter to close" pause at the end.
    [switch]$NoPause,
    # Skips the "press Enter to install" question at the start.
    [switch]$Yes
)

# sha256 of the UE4SS_v4.0.0.zip that ships next to this script, from the official GitHub release.
$Ue4ssSha256 = "251ad0d1381a241750e036f5918cbf2b5d7ec58ebc608cb2dd09d459d0c81e45"

# Stop at the first error instead of carrying on with a half-finished install.
$ErrorActionPreference = "Stop"

# Prints a line on screen.
function Say([string]$text, [string]$ForegroundColor = "") {
    if ($ForegroundColor) { Write-Host $text -ForegroundColor $ForegroundColor } else { Write-Host $text }
}

# Waits for Enter before the window closes, so the messages stay readable.
function Finish([int]$code) {
    if (-not $NoPause) { Read-Host "Press Enter to close this window" | Out-Null }
    exit $code
}

# Prints a problem in red and stops. Used only before anything has been changed, or with a note on what was.
function Stop-Install([string]$text) {
    Write-Host ""
    Write-Host $text -ForegroundColor Red
    Finish 1
}

# Joins folder names into one path, for example Join-Folder "C:\Games" "SNM2020" "Binaries".
function Join-Folder {
    $path = $args[0]
    foreach ($part in $args[1..($args.Count - 1)]) { $path = Join-Path $path $part }
    return $path
}

Say "Swords 'n Magic and Stuff mods installer"
Say "========================================="
Say ""
Say "This adds mods to Swords 'n Magic and Stuff:"
Say "  Performance, loadout wheel, loadout scroll fix, UI scale, quest tracker, benchmark."
Say "It copies them into the game's folder, with UE4SS, the mod loader they need."
Say "It changes nothing outside the game folder, except the game's settings file if you say yes to an optional step."
Say "It backs up every file it replaces."
Say "uninstall.cmd undoes it."
if (-not $Yes) {
    Say ""
    Read-Host "Press Enter to install, or close this window to cancel" | Out-Null
}

# This script sits inside the "snmas-mods" folder, next to the mod files.
$Payload = $PSScriptRoot
if (-not (Test-Path -LiteralPath (Join-Path $Payload "Win64"))) {
    Stop-Install "The folder 'snmas-mods' is missing next to install.cmd. Extract the whole zip, then run install.cmd again."
}

# --- Step 1: check that the game is closed -------------------------------------------------------

Say ""
Say "Step 1: checking that the game is closed."
# Looks for the game's running program. Changing files while the game runs could break the game.
$running = Get-Process -Name "SNMAS-Win64-Shipping", "SNMAS" -ErrorAction SilentlyContinue
if ($running) {
    Stop-Install "The game is running. Close it, then run install.cmd again. Nothing was changed."
}
Say "  The game is closed."

# --- Step 2: find the game -------------------------------------------------------------------------

Say ""
Say "Step 2: finding the game."

# A game folder is the right one when it contains the game's program file.
function Test-GameFolder([string]$folder) {
    if (-not $folder) { return $false }
    return (Test-Path -LiteralPath (Join-Folder $folder "SNM2020" "Binaries" "Win64" "SNMAS-Win64-Shipping.exe"))
}

# A folder given with -GameFolder is never replaced by a guess.
if ($GameFolder -and -not (Test-GameFolder $GameFolder)) {
    Stop-Install "The -GameFolder folder does not contain the game (SNM2020\Binaries\Win64\SNMAS-Win64-Shipping.exe). Nothing was changed."
}

# Steam writes its own folder into the Windows registry. Reading it changes nothing.
if (-not $SteamPath) {
    try {
        $SteamPath = (Get-ItemProperty -Path "HKCU:\Software\Valve\Steam" -Name "SteamPath").SteamPath
    } catch {
        $SteamPath = ""
    }
}

if (-not $GameFolder -and $SteamPath) {
    Say "  Steam is in $SteamPath"
    # Steam can keep games on several drives. Its file libraryfolders.vdf lists every library folder.
    $libraries = @($SteamPath)
    $libraryFile = Join-Folder $SteamPath "steamapps" "libraryfolders.vdf"
    if (Test-Path -LiteralPath $libraryFile) {
        $libraryText = Get-Content -LiteralPath $libraryFile -Raw
        # Each library appears as a line like:  "path"  "D:\\SteamLibrary"
        foreach ($match in [regex]::Matches($libraryText, '"path"\s+"([^"]+)"')) {
            # The file doubles every backslash, so turn "\\" back into "\".
            $libraries += $match.Groups[1].Value.Replace("\\", "\")
        }
    }
    foreach ($library in $libraries) {
        # Steam keeps a small file per installed game. 810040 is this game's Steam app id.
        $gameRecord = Join-Folder $library "steamapps" "appmanifest_810040.acf"
        if (-not (Test-Path -LiteralPath $gameRecord)) { continue }
        # That file names the game's folder, as in:  "installdir"  "SwordsNMagicAndStuff_PreAlpha"
        $found = [regex]::Match((Get-Content -LiteralPath $gameRecord -Raw), '"installdir"\s+"([^"]+)"')
        if (-not $found.Success) { continue }
        $candidate = Join-Folder $library "steamapps" "common" $found.Groups[1].Value
        if (Test-GameFolder $candidate) { $GameFolder = $candidate; break }
    }
}

# If Steam did not lead to the game, ask the player to pick the folder.
if (-not (Test-GameFolder $GameFolder)) {
    Say "  The game was not found through Steam."
    Say "  Pick the game folder (named SwordsNMagicAndStuff_PreAlpha, it contains SNM2020) in the window that opens."
    try {
        # Opens the standard Windows "choose a folder" window.
        Add-Type -AssemblyName System.Windows.Forms
        $picker = New-Object System.Windows.Forms.FolderBrowserDialog
        $picker.Description = "Select the Swords 'n Magic and Stuff game folder (it contains SNM2020)"
        if ($picker.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { $GameFolder = $picker.SelectedPath }
    } catch {
        # Without that window, ask for the path as text instead.
        $GameFolder = Read-Host "  Type the game folder path"
    }
}
if (-not (Test-GameFolder $GameFolder)) {
    Stop-Install "That folder does not contain the game (SNM2020\Binaries\Win64\SNMAS-Win64-Shipping.exe). Nothing was changed."
}
Say "  Found the game in $GameFolder"

# The folders this installer writes to.
$Win64 = Join-Folder $GameFolder "SNM2020" "Binaries" "Win64"
$ModsFolder = Join-Folder $Win64 "ue4ss" "Mods"
$ModsList = Join-Path $ModsFolder "mods.txt"
$PakFolder = Join-Folder $GameFolder "SNM2020" "Content" "Paks"
$EngineIniFile = Join-Folder $LocalAppData "SNM2020" "Saved" "Config" "WindowsNoEditor" "Engine.ini"
$BackupRoot = Join-Path $Win64 "snmas-mods-backup"

# --- Step 3: check for an earlier install ---------------------------------------------------------

Say ""
Say "Step 3: checking for an earlier install."
# Every install leaves a record. Installing twice would mix two records, so undo the first one first.
$earlier = @()
if (Test-Path -LiteralPath $BackupRoot) {
    $earlier = @(Get-ChildItem -LiteralPath $BackupRoot -Directory | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName "install-record.json") })
}
if ($earlier.Count -gt 0) {
    Stop-Install "The mods are already installed. Run uninstall.cmd first, then run install.cmd again. Nothing was changed."
}
Say "  No earlier install."

# --- Step 4: decide what to install ---------------------------------------------------------------

Say ""
Say "Step 4: deciding what to install."
# UE4SS is the mod loader. It counts as installed when both of its main files are present.
$ue4ssInstalled = (Test-Path -LiteralPath (Join-Path $Win64 "dwmapi.dll")) -and (Test-Path -LiteralPath (Join-Folder $Win64 "ue4ss" "UE4SS.dll"))
$Ue4ssZip = Join-Path $Payload "UE4SS_v4.0.0.zip"
$ue4ssBundled = Test-Path -LiteralPath $Ue4ssZip
# UE4SS 3.x kept UE4SS.dll directly in Win64. Two copies of UE4SS would both load and conflict.
if (Test-Path -LiteralPath (Join-Path $Win64 "UE4SS.dll")) {
    Stop-Install "An older UE4SS (version 3) is installed in $Win64. Remove it first, then run install.cmd again. Nothing was changed."
}
if ($ue4ssInstalled) {
    Say "  UE4SS is already installed. Keeping your copy and its settings."
} elseif ($ue4ssBundled) {
    # The zip is the official release, unmodified. Anything else is not installed.
    $actualHash = (Get-FileHash -LiteralPath $Ue4ssZip -Algorithm SHA256).Hash.ToLower()
    if ($actualHash -ne $Ue4ssSha256) {
        Stop-Install "UE4SS_v4.0.0.zip does not match the official release (sha256 $actualHash, expected $Ue4ssSha256). The download may be damaged or changed. Nothing was changed."
    }
    Say "  UE4SS is not installed yet. Installing the official UE4SS v4.0.0 that came in this zip (sha256 checked)."
} else {
    Stop-Install "UE4SS is not installed, and this zip does not include it. Get UE4SS v4.0.0 from https://github.com/UE4SS-RE/RE-UE4SS/releases first. Nothing was changed."
}

# Ask about Engine.ini before changing anything, so the rest runs without stopping.
Say ""
Say "  Optional: faster loading and sharper textures."
Say "  This adds a few lines to the game's settings file:"
Say "    $EngineIniFile"
if ($EngineIni -eq "") {
    $EngineIni = Read-Host "  Add them? Type y and press Enter for yes, or just press Enter for no"
}
$changeEngineIni = $EngineIni.Trim().ToLower().StartsWith("y")


# --- Step 5: check that the folders can be written -------------------------------------------------

Say ""
Say "Step 5: checking that Windows allows changes to the game folders."
# Tries to create and delete an empty file. This installer never asks for admin rights, so a folder it
# may not write to stops the install before anything changes.
function Test-Writable([string]$folder) {
    $probe = Join-Path $folder "snmas-write-test.tmp"
    try {
        [System.IO.File]::WriteAllText($probe, "")
        Remove-Item -LiteralPath $probe -Force
        return $true
    } catch {
        return $false
    }
}
$mustWrite = @($Win64, $PakFolder)
if ($changeEngineIni -and (Test-Path -LiteralPath (Split-Path $EngineIniFile))) { $mustWrite += (Split-Path $EngineIniFile) }
foreach ($folder in $mustWrite) {
    if (-not (Test-Writable $folder)) {
        Stop-Install ("Windows does not allow changes in:`n  $folder`n" +
            "This happens when the Steam library is under Program Files. This installer does not ask for admin rights.`n" +
            "Move the game to another Steam library (Steam > game Properties > Installed Files > Move install folder), then run install.cmd again. Nothing was changed.")
    }
}
Say "  Allowed."

# --- Step 6: back up and copy ---------------------------------------------------------------------

Say ""
Say "Step 6: backing up and copying files."
# Everything replaced goes into a folder named after today's date and time.
$stamp = Get-Date -Format "yyyy-MM-dd_HH-mm-ss"
$BackupFolder = Join-Path $BackupRoot $stamp
New-Item -ItemType Directory -Path $BackupFolder -Force | Out-Null
Say "  Backups go to $BackupFolder"

# The record lists every change, for uninstaller.ps1.
$record = [ordered]@{
    installedAt = $stamp
    gameFolder = $GameFolder
    files = @()
    folders = @()
    modsList = $null
    engineIni = $null
}
$recordFile = Join-Path $BackupFolder "install-record.json"
# Saves the record. Runs after every change, so even a failed install can be undone.
function Save-Record { $record | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath $recordFile -Encoding UTF8 }

# Creates a folder and its parents, noting each new one so uninstaller.ps1 can remove it again.
function New-Folder([string]$folder) {
    if (Test-Path -LiteralPath $folder) { return }
    New-Folder (Split-Path $folder)
    New-Item -ItemType Directory -Path $folder | Out-Null
    $record.folders += $folder
}

# Copies one file into the game. If a file is already there, it is backed up first.
function Install-File([string]$source, [string]$target) {
    $entry = [ordered]@{ path = $target; action = "created"; backup = "" }
    if (Test-Path -LiteralPath $target) {
        # Keep the old file under the same name inside the backup folder.
        $relative = $target.Substring($GameFolder.Length).TrimStart("\", "/")
        $backup = Join-Path (Join-Path $BackupFolder "files") $relative
        New-Item -ItemType Directory -Path (Split-Path $backup) -Force | Out-Null
        Copy-Item -LiteralPath $target -Destination $backup -Force
        $entry.action = "replaced"
        $entry.backup = $backup
    }
    New-Folder (Split-Path $target)
    Copy-Item -LiteralPath $source -Destination $target -Force
    $record.files += $entry
    Save-Record
}

Save-Record
try {
    if (-not $ue4ssInstalled) {
        # Expand-Archive needs an empty folder to write into. Each file then goes through Install-File,
        # so uninstaller.ps1 can undo UE4SS too.
        $extract = Join-Path ([System.IO.Path]::GetTempPath()) ("snmas-ue4ss-" + $stamp)
        Expand-Archive -LiteralPath $Ue4ssZip -DestinationPath $extract -Force
        foreach ($file in (Get-ChildItem -LiteralPath $extract -Recurse -File)) {
            $relative = $file.FullName.Substring($extract.Length).TrimStart("\", "/")
            Install-File $file.FullName (Join-Path $Win64 $relative)
        }
        Remove-Item -LiteralPath $extract -Recurse -Force
        Say "  copied UE4SS v4.0.0"
    }

    $source = Join-Path $Payload "Win64"
    $copied = 0
    # Lists every file the zip brings for the Win64 folder.
    foreach ($file in (Get-ChildItem -LiteralPath $source -Recurse -File)) {
        $relative = $file.FullName.Substring($source.Length).TrimStart("\", "/")
        # Our own mods are the SNMAS_* folders and the shared helper folder SNMASCommon.
        $isOurs = $relative -match '(^|[\\/])(SNMAS_[^\\/]+|SNMASCommon)([\\/]|$)'
        # Only our own files are in this folder. UE4SS comes from its zip above.
        if (-not $isOurs) { continue }
        Install-File $file.FullName (Join-Path $Win64 $relative)
        $copied++
    }
    Say "  copied $copied mod files into $(Join-Path $Win64 'ue4ss\Mods')"

    # mods.txt tells UE4SS which mods to load. Add a line per mod, above UE4SS's Keybinds line,
    # which has to stay last. The file's own line endings are kept.
    $wanted = Get-Content -LiteralPath (Join-Path $Payload "mods.txt.add")
    if (-not (Test-Path -LiteralPath $ModsList)) {
        # An installed UE4SS without a mods.txt. Start an empty one, noted so uninstaller.ps1 removes it.
        [System.IO.File]::WriteAllText($ModsList, "")
        $record.files += [ordered]@{ path = $ModsList; action = "created"; backup = "" }
        Save-Record
    }
    $text = [System.IO.File]::ReadAllText($ModsList)
    $lineEnd = "`n"
    if ($text.Contains("`r`n")) { $lineEnd = "`r`n" }
    $lines = New-Object System.Collections.Generic.List[string]
    $lines.AddRange([string[]]($text -split "\r?\n"))
    $added = @()
    foreach ($line in $wanted) {
        if ($line.Trim() -eq "") { continue }
        # The mod name is the part before the colon, as in "SNMAS_Perf : 1".
        $name = $line.Split(":")[0].Trim()
        $already = $lines | Where-Object { $_.Split(":")[0].Trim() -eq $name }
        if ($already) { continue }
        $at = $lines.Count
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i].StartsWith("; Built-in keybinds")) { $at = $i; break }
        }
        $lines.Insert($at, $line)
        $added += $name
    }
    [System.IO.File]::WriteAllText($ModsList, [string]::Join($lineEnd, $lines))
    $record.modsList = [ordered]@{ path = $ModsList; added = $added }
    Save-Record
    if ($added.Count -gt 0) { Say "  added to mods.txt: $($added -join ', ')" }

    # The quest limit pak is built here, as .pak.off so the game ignores it until the Mods page switches it on, from their own game pak and a delta that holds no game data.
    # Each source region is checked against its sha256 first, and the finished pak against its own, so a
    # game update stops this step and QuestTracker keeps its 3 quests.
    $questDelta = Join-Path $Payload "QuestPak"
    $questManifest = Join-Path $questDelta "SNMAS_QuestLimit_P.manifest"
    if (Test-Path -LiteralPath $questManifest) {
        try {
            $sources = @()
            $edits = @()
            $info = @{}
            foreach ($line in (Get-Content -LiteralPath $questManifest)) {
                $w = $line.Trim() -split '\s+'
                if ($w[0] -eq "source") { $sources += ,@([int64]$w[1], [int]$w[2], $w[3], [int]$w[4]) }
                elseif ($w[0] -eq "edit") { $edits += ,@([int]$w[1], $w[2]) }
                elseif ($w[0]) { $info[$w[0]] = $w[1] }
            }
            $out = [System.IO.File]::ReadAllBytes((Join-Path $questDelta "SNMAS_QuestLimit_P.template"))
            if ($out.Length -ne [int]$info["outsize"]) { throw "the delta is damaged" }
            $sha = [System.Security.Cryptography.SHA256]::Create()
            $gamePak = Join-Path $PakFolder "SNM2020-WindowsNoEditor.pak"
            $stream = [System.IO.File]::Open($gamePak, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            try {
                foreach ($src in $sources) {
                    $buffer = [byte[]]::new($src[1])
                    $null = $stream.Seek($src[0], [System.IO.SeekOrigin]::Begin)
                    $got = 0
                    while ($got -lt $buffer.Length) {
                        $n = $stream.Read($buffer, $got, $buffer.Length - $got)
                        if ($n -le 0) { throw "the game pak is shorter than expected" }
                        $got += $n
                    }
                    $hash = ([System.BitConverter]::ToString($sha.ComputeHash($buffer)) -replace "-", "").ToLower()
                    if ($hash -ne $src[2]) { throw "the game was updated, so its files no longer match" }
                    [System.Buffer]::BlockCopy($buffer, 0, $out, $src[3], $buffer.Length)
                }
            } finally {
                $stream.Dispose()
            }
            foreach ($edit in $edits) {
                for ($i = 0; $i -lt $edit[1].Length / 2; $i++) {
                    $out[$edit[0] + $i] = [System.Convert]::ToByte($edit[1].Substring(2 * $i, 2), 16)
                }
            }
            $outHash = ([System.BitConverter]::ToString($sha.ComputeHash($out)) -replace "-", "").ToLower()
            if ($outHash -ne $info["outsha256"]) { throw "the result does not match the expected checksum" }
            $questTemp = Join-Path ([System.IO.Path]::GetTempPath()) ("snmas-quest-" + $stamp + ".pak")
            [System.IO.File]::WriteAllBytes($questTemp, $out)
            Install-File $questTemp (Join-Folder $PakFolder "~mods" ($info["output"] + ".off"))
            Remove-Item -LiteralPath $questTemp
            Say "  added the quest limit pak in SNM2020\Content\Paks\~mods, switched off"
        } catch {
            Say "  quest limit pak not installed: $($_.Exception.Message). QuestTracker keeps working with 3 quests."
        }
    }

    # --- Step 7: Engine.ini ------------------------------------------------------------------------
    if ($changeEngineIni) {
        Say ""
        Say "Step 7: adding the loading and texture settings to Engine.ini."
        # The settings are "key=value" lines under [SystemSettings] in Engine.ini.override.
        $settings = @()
        foreach ($line in (Get-Content -LiteralPath (Join-Path $Payload "Engine.ini.override"))) {
            if ($line -match '^\s*([^;\[\s][^=]*?)\s*=\s*(.*)$') { $settings += , @($Matches[1], $Matches[2].Trim()) }
        }
        $created = -not (Test-Path -LiteralPath $EngineIniFile)
        if ($created) {
            # The game has not created its settings file yet, so start an empty one.
            New-Folder (Split-Path $EngineIniFile)
            [System.IO.File]::WriteAllText($EngineIniFile, "")
        } else {
            # Keep a copy of the whole file in the backup folder too.
            Copy-Item -LiteralPath $EngineIniFile -Destination (Join-Path $BackupFolder "Engine.ini") -Force
        }
        $text = [System.IO.File]::ReadAllText($EngineIniFile)
        $lineEnd = "`r`n"
        if ($text.Length -gt 0 -and -not $text.Contains("`r`n")) { $lineEnd = "`n" }
        $lines = New-Object System.Collections.Generic.List[string]
        if ($text.Length -gt 0) { $lines.AddRange([string[]]($text.TrimEnd() -split "\r?\n")) }
        # Find the [SystemSettings] section, or add it at the end.
        $start = -1
        for ($i = 0; $i -lt $lines.Count; $i++) { if ($lines[$i].Trim() -eq "[SystemSettings]") { $start = $i; break } }
        if ($start -lt 0) {
            if ($lines.Count -gt 0) { $lines.Add("") }
            $lines.Add("[SystemSettings]")
            $start = $lines.Count - 1
        }
        # The section ends where the next [section] starts.
        $end = $lines.Count
        for ($i = $start + 1; $i -lt $lines.Count; $i++) { if ($lines[$i].Trim().StartsWith("[")) { $end = $i; break } }
        # Change a key that is already there, or add it. Note what each key held before, for uninstaller.ps1.
        $previous = [ordered]@{}
        foreach ($pair in $settings) {
            $key = $pair[0]; $value = $pair[1]
            $previous[$key] = $null
            $done = $false
            for ($i = $start + 1; $i -lt $end; $i++) {
                if ($lines[$i] -match ("^\s*" + [regex]::Escape($key) + "\s*=(.*)$")) {
                    $previous[$key] = $Matches[1].Trim()
                    $lines[$i] = "$key=$value"
                    $done = $true
                    break
                }
            }
            if (-not $done) { $lines.Insert($end, "$key=$value"); $end++ }
            Say "  $key=$value"
        }
        [System.IO.File]::WriteAllText($EngineIniFile, [string]::Join($lineEnd, $lines) + $lineEnd)
        $record.engineIni = [ordered]@{ path = $EngineIniFile; created = $created; previous = $previous }
        Save-Record
    }
} catch {
    # Something failed part way. The record already lists every change made so far.
    Save-Record
    Stop-Install ("The install stopped: $($_.Exception.Message)`n" +
        "Run uninstall.cmd to undo the changes made so far.")
}

Say ""
Say "Done. The mods are installed." -ForegroundColor Green
Say "  Start the game. ""Performance mod ON"" shows at the main menu. F9 turns it on and off."
Say "  Loadout wheel: hold G. UI scale: Options, Video. Benchmark: Options, Video, or the End key."
Say "  Backups and the record of changes: $BackupFolder"
Say "  To undo everything: close the game and double-click uninstall.cmd."
Finish 0
