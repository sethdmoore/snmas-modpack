# uninstaller.ps1: undoes what installer.ps1 did for the SNMAS mods.
#
# How to run: double-click uninstall.cmd next to this file.
#
# What it does, in order. Each step prints its name as it runs.
#   1. Checks that the game is closed.
#   2. Finds the game, the same way installer.ps1 does.
#   3. Checks that Windows allows changes to the game folder. It never asks for admin rights.
#      Then it reads the record installer.ps1 left in the game folder, and undoes each change in it:
#      removes the files it added, puts back the files it replaced, removes its lines from mods.txt,
#      and sets the Engine.ini settings back to what they were.
#      Last, it deletes the backup folder, since everything in it is back in place.
# It never touches the game's own pak file or your saves.

# Optional settings for testing. Players do not need any of them.
param(
    # The game folder, to skip the search through Steam.
    [string]$GameFolder = "",
    # Steam's folder, used instead of the one in the Windows registry.
    [string]$SteamPath = "",
    # Skips the "press Enter to close" pause at the end.
    [switch]$NoPause,
    # Skips the "press Enter to uninstall" question at the start.
    [switch]$Yes
)

# Stop at the first error instead of carrying on with a half-finished uninstall.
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

# Prints a problem in red and stops.
function Stop-Uninstall([string]$text) {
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

Say "Swords 'n Magic and Stuff mods uninstaller"
Say "==========================================="
Say ""
Say "This removes the mods that install.cmd added, and puts back every file it replaced."
if (-not $Yes) {
    Say ""
    Read-Host "Press Enter to uninstall, or close this window to cancel" | Out-Null
}

# --- Step 1: check that the game is closed -------------------------------------------------------

Say ""
Say "Step 1: checking that the game is closed."
# Changing files while the game runs could break the game.
$running = Get-Process -Name "SNMAS-Win64-Shipping", "SNMAS" -ErrorAction SilentlyContinue
if ($running) {
    Stop-Uninstall "The game is running. Close it, then run uninstall.cmd again. Nothing was changed."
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
    Stop-Uninstall "The -GameFolder folder does not contain the game (SNM2020\Binaries\Win64\SNMAS-Win64-Shipping.exe). Nothing was changed."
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
    # Steam's file libraryfolders.vdf lists every Steam library folder.
    $libraries = @($SteamPath)
    $libraryFile = Join-Folder $SteamPath "steamapps" "libraryfolders.vdf"
    if (Test-Path -LiteralPath $libraryFile) {
        foreach ($match in [regex]::Matches((Get-Content -LiteralPath $libraryFile -Raw), '"path"\s+"([^"]+)"')) {
            # The file doubles every backslash, so turn "\\" back into "\".
            $libraries += $match.Groups[1].Value.Replace("\\", "\")
        }
    }
    foreach ($library in $libraries) {
        # 810040 is this game's Steam app id. Steam's file for it names the game folder.
        $gameRecord = Join-Folder $library "steamapps" "appmanifest_810040.acf"
        if (-not (Test-Path -LiteralPath $gameRecord)) { continue }
        $found = [regex]::Match((Get-Content -LiteralPath $gameRecord -Raw), '"installdir"\s+"([^"]+)"')
        if (-not $found.Success) { continue }
        $candidate = Join-Folder $library "steamapps" "common" $found.Groups[1].Value
        if (Test-GameFolder $candidate) { $GameFolder = $candidate; break }
    }
}

# If Steam did not lead to the game, ask the player to pick the folder.
if (-not (Test-GameFolder $GameFolder)) {
    Say "  The game was not found through Steam. Pick the game folder in the window that opens."
    try {
        Add-Type -AssemblyName System.Windows.Forms
        $picker = New-Object System.Windows.Forms.FolderBrowserDialog
        $picker.Description = "Select the Swords 'n Magic and Stuff game folder (it contains SNM2020)"
        if ($picker.ShowDialog() -eq [System.Windows.Forms.DialogResult]::OK) { $GameFolder = $picker.SelectedPath }
    } catch {
        $GameFolder = Read-Host "  Type the game folder path"
    }
}
if (-not (Test-GameFolder $GameFolder)) {
    Stop-Uninstall "That folder does not contain the game. Nothing was changed."
}
Say "  Found the game in $GameFolder"

$Win64 = Join-Folder $GameFolder "SNM2020" "Binaries" "Win64"
$BackupRoot = Join-Path $Win64 "snmas-mods-backup"

# --- Step 3: find the install record ---------------------------------------------------------------

Say ""
Say "Step 3: reading the install record."
$records = @()
if (Test-Path -LiteralPath $BackupRoot) {
    # Each install keeps its record in a dated folder. Undo the newest first.
    $records = @(Get-ChildItem -LiteralPath $BackupRoot -Directory |
        Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName "install-record.json") } |
        Sort-Object Name -Descending)
}
if ($records.Count -eq 0) {
    Say "  No install record found. There is nothing to undo."
    Finish 0
}

# Tries to create and delete an empty file. This uninstaller never asks for admin rights.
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
if (-not (Test-Writable $Win64)) {
    Stop-Uninstall "Windows does not allow changes in:`n  $Win64`nThis uninstaller does not ask for admin rights. Nothing was changed."
}

foreach ($folder in $records) {
    $record = Get-Content -LiteralPath (Join-Path $folder.FullName "install-record.json") -Raw | ConvertFrom-Json
    Say "  Undoing the install from $($record.installedAt)."

    # --- Engine.ini: put each setting back the way it was --------------------------------------------
    # Only the install's own keys change. The game writes its own lines into this file too, even when the
    # install created it, so the file itself stays.
    if ($record.engineIni -and (Test-Path -LiteralPath $record.engineIni.path)) {
        $text = [System.IO.File]::ReadAllText($record.engineIni.path)
        $lineEnd = "`n"
        if ($text.Contains("`r`n")) { $lineEnd = "`r`n" }
        $keys = @($record.engineIni.previous.PSObject.Properties.Name)
        $kept = New-Object System.Collections.Generic.List[string]
        $inSection = $false
        foreach ($line in ($text -split "\r?\n")) {
            # Track whether this line is inside [SystemSettings].
            if ($line.Trim().StartsWith("[")) { $inSection = ($line.Trim() -eq "[SystemSettings]") }
            $key = $line.Split("=")[0].Trim()
            if ($inSection -and $line.Contains("=") -and $keys -contains $key) {
                # A key the install changed: put back the old value, or drop it if it was not there.
                $old = $record.engineIni.previous.$key
                if ($null -ne $old) { $kept.Add("$key=$old") }
                continue
            }
            $kept.Add($line)
        }
        [System.IO.File]::WriteAllText($record.engineIni.path, [string]::Join($lineEnd, $kept))
        Say "  restored the settings in $($record.engineIni.path)"
    }

    # --- mods.txt: remove the lines the install added -------------------------------------------------
    if ($record.modsList -and (Test-Path -LiteralPath $record.modsList.path)) {
        $names = @($record.modsList.added)
        $text = [System.IO.File]::ReadAllText($record.modsList.path)
        $lineEnd = "`n"
        if ($text.Contains("`r`n")) { $lineEnd = "`r`n" }
        $kept = @($text -split "\r?\n" | Where-Object { $names -notcontains $_.Split(":")[0].Trim() })
        [System.IO.File]::WriteAllText($record.modsList.path, [string]::Join($lineEnd, $kept))
        if ($names.Count -gt 0) { Say "  removed from mods.txt: $($names -join ', ')" }
    }

    # --- Files: newest change first ------------------------------------------------------------------
    $files = @($record.files)
    $removed = 0
    [array]::Reverse($files)
    foreach ($entry in $files) {
        if ($entry.action -eq "replaced") {
            # Put the original file back from the backup.
            Copy-Item -LiteralPath $entry.backup -Destination $entry.path -Force
            Say "  restored $($entry.path)"
        } else {
            # The install added this file, so remove it. The Mods page renames the quest limit pak between
            # <name>.pak and <name>.pak.off, so both names go.
            $base = if ($entry.path.EndsWith(".pak.off")) { $entry.path.Substring(0, $entry.path.Length - 4) } else { $entry.path }
            foreach ($path in @($entry.path, $base, ($base + ".off"))) {
                if (($path -eq $entry.path -or $base.EndsWith(".pak")) -and (Test-Path -LiteralPath $path)) {
                    Remove-Item -LiteralPath $path -Force
                    $removed++
                }
            }
        }
    }
    Say "  removed $removed files the install added"

    # --- Folders: remove the ones the install created, if they are empty now --------------------------
    $folders = @($record.folders)
    [array]::Reverse($folders)
    foreach ($created in $folders) {
        if ((Test-Path -LiteralPath $created) -and -not (Get-ChildItem -LiteralPath $created -Force)) {
            Remove-Item -LiteralPath $created -Force
        }
    }

    # Everything from this install is back, so its backup folder is no longer needed.
    Remove-Item -LiteralPath $folder.FullName -Recurse -Force
}

# Remove the backup folder itself once it is empty.
if ((Test-Path -LiteralPath $BackupRoot) -and -not (Get-ChildItem -LiteralPath $BackupRoot -Force)) {
    Remove-Item -LiteralPath $BackupRoot -Force
}

Say ""
Say "Done. The mods are removed and every changed file is back the way it was." -ForegroundColor Green
Finish 0
