@echo off
setlocal DisableDelayedExpansion
set "VENCORD_LAUNCHER_SOURCE=%~f0"
powershell -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -Command "$source = Get-Content -LiteralPath $env:VENCORD_LAUNCHER_SOURCE -Raw; $marker = '# POWERSHELL-BEGIN'; $index = $source.LastIndexOf($marker); if ($index -lt 0) { throw 'Launcher payload missing.' }; $payload = $source.Substring($index + $marker.Length); $tmp = Join-Path $env:TEMP ('vencord-launcher-' + [guid]::NewGuid().ToString() + '.ps1'); try { Set-Content -LiteralPath $tmp -Value $payload -Encoding UTF8; & $tmp -Silent -Standalone; exit $LASTEXITCODE } finally { Remove-Item -LiteralPath $tmp -Force -ErrorAction SilentlyContinue }"
exit /b %ERRORLEVEL%
# POWERSHELL-BEGIN
[CmdletBinding()]
param(
    [switch]$ForceDownload,
    [switch]$Silent,
    [switch]$Standalone
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

$installerFileName = "VencordInstallerCli.exe"
$checksumsFileName = "checksums.sha256"

if ($Standalone) {
    $cacheDir = Join-Path $env:LOCALAPPDATA "DiscordWithVencordPortable\cache"
}
else {
    $rootDir = Split-Path -Parent $PSScriptRoot
    $cacheDir = Join-Path $rootDir ".cache\windows"
}

$runtimeDir = Join-Path $env:APPDATA "DiscordWithVencordPortable"
$installerCli = Join-Path $cacheDir $installerFileName
$checksumsFile = Join-Path $cacheDir $checksumsFileName
$logFile = Join-Path $env:TEMP "vencord-portable-install.log"
$installerReleaseApi = "https://api.github.com/repos/Vencord/Installer/releases"

$discordLaunchers = @(
    @{
        Name = "Discord"
        Branch = "stable"
        UpdateExe = Join-Path $env:LOCALAPPDATA "Discord\Update.exe"
        ProcessName = "Discord"
        ExecutableName = "Discord.exe"
    },
    @{
        Name = "Discord PTB"
        Branch = "ptb"
        UpdateExe = Join-Path $env:LOCALAPPDATA "DiscordPTB\Update.exe"
        ProcessName = "DiscordPTB"
        ExecutableName = "DiscordPTB.exe"
    },
    @{
        Name = "Discord Canary"
        Branch = "canary"
        UpdateExe = Join-Path $env:LOCALAPPDATA "DiscordCanary\Update.exe"
        ProcessName = "DiscordCanary"
        ExecutableName = "DiscordCanary.exe"
    }
)

function Write-Info {
    param([string]$Message)
    if (-not $Silent) {
        Write-Host "[info] $Message"
    }
}

function Show-LauncherMessage {
    param(
        [string]$Title,
        [string]$Message,
        [ValidateSet("Info", "Error")]
        [string]$Kind = "Info"
    )

    Add-Type -AssemblyName PresentationFramework

    $image = [System.Windows.MessageBoxImage]::Information
    if ($Kind -eq "Error") {
        $image = [System.Windows.MessageBoxImage]::Error
    }

    [System.Windows.MessageBox]::Show(
        $Message,
        $Title,
        [System.Windows.MessageBoxButton]::OK,
        $image
    ) | Out-Null
}

function Ensure-Directory {
    param([string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) {
        New-Item -ItemType Directory -Path $Path | Out-Null
    }
}

function Get-DiscordInstall {
    foreach ($launcher in $discordLaunchers) {
        if (-not (Test-Path -LiteralPath $launcher.UpdateExe -PathType Leaf)) {
            continue
        }

        # Match the Windows installer's choice of the last app-* directory with resources.
        $root = Split-Path -Parent $launcher.UpdateExe
        $versions = Get-ChildItem -LiteralPath $root -Directory -Filter "app-*" | Sort-Object Name -Descending
        foreach ($version in $versions) {
            $resources = Join-Path $version.FullName "resources"
            if (Test-Path -LiteralPath $resources -PathType Container) {
                if (Test-Path -LiteralPath (Join-Path $resources "app.asar") -PathType Leaf) {
                    $launcher.Resources = $resources
                    return $launcher
                }
                break
            }
        }
    }

    throw "No complete Discord installation was found under $env:LOCALAPPDATA. Install or update the official desktop app first."
}

function Assert-DiscordPatched {
    param([string]$Resources, [string]$Dist)

    # Some installer versions return success even if a runtime download failed.
    foreach ($name in @("patcher.js", "preload.js", "renderer.js", "renderer.css")) {
        $file = Join-Path $Dist $name
        if (-not (Test-Path -LiteralPath $file -PathType Leaf) -or (Get-Item -LiteralPath $file).Length -eq 0) {
            throw "The Vencord installer did not finish downloading $name."
        }
    }

    $backup = Join-Path $Resources "_app.asar"
    $wrapper = Join-Path $Resources "app.asar"
    if (-not (Test-Path -LiteralPath $backup -PathType Leaf) -or (Get-Item -LiteralPath $backup).Length -eq 0 -or
        -not (Test-Path -LiteralPath $wrapper -PathType Leaf) -or (Get-Item -LiteralPath $wrapper).Length -gt 1MB) {
        throw "Vencord could not be verified in $Resources."
    }

    # The official wrapper contains require() with a JSON-encoded Windows path.
    $entry = [regex]::Match([IO.File]::ReadAllText($wrapper), 'require\(("(?:\\.|[^"\\])*")\)')
    if (-not $entry.Success -or ($entry.Groups[1].Value | ConvertFrom-Json) -ne (Join-Path $Dist "patcher.js")) {
        throw "The Discord patch does not point to the installed Vencord files."
    }
}

function Stop-DiscordProcesses {
    param(
        [string[]]$ProcessNames
    )

    foreach ($name in $ProcessNames) {
        Get-Process -Name $name -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    }

    Start-Sleep -Seconds 2
}

function Get-ExpectedInstallerHash {
    param(
        [string]$ChecksumsPath,
        [string]$InstallerName
    )

    if (-not (Test-Path -LiteralPath $ChecksumsPath -PathType Leaf)) {
        throw "Checksum file not found: $ChecksumsPath"
    }

    $expectedHashes = @()
    $checksumPattern = '^(?<Hash>[0-9A-Fa-f]{64})[ \t]+\*?(?<Name>.+?)\s*$'

    foreach ($line in Get-Content -LiteralPath $ChecksumsPath) {
        $match = [regex]::Match($line, $checksumPattern)
        if ($match.Success -and $match.Groups["Name"].Value.Trim() -ceq $InstallerName) {
            $expectedHashes += $match.Groups["Hash"].Value.ToLowerInvariant()
        }
    }

    if ($expectedHashes.Count -ne 1) {
        throw "Expected exactly one SHA-256 entry for $InstallerName in $ChecksumsPath; found $($expectedHashes.Count)."
    }

    return $expectedHashes[0]
}

function Assert-InstallerChecksum {
    param(
        [string]$CliPath,
        [string]$ChecksumsPath,
        [string]$InstallerName
    )

    if (-not (Test-Path -LiteralPath $CliPath -PathType Leaf) -or (Get-Item -LiteralPath $CliPath).Length -eq 0) {
        throw "Installer CLI not found: $CliPath"
    }

    $expectedHash = Get-ExpectedInstallerHash -ChecksumsPath $ChecksumsPath -InstallerName $InstallerName
    $actualHash = (Get-FileHash -LiteralPath $CliPath -Algorithm SHA256).Hash.ToLowerInvariant()

    if (-not [string]::Equals($actualHash, $expectedHash, [System.StringComparison]::OrdinalIgnoreCase)) {
        throw "SHA-256 verification failed for $InstallerName. Expected $expectedHash but got $actualHash."
    }
}

function Test-InstallerChecksum {
    param(
        [string]$CliPath,
        [string]$ChecksumsPath,
        [string]$InstallerName
    )

    try {
        Assert-InstallerChecksum -CliPath $CliPath -ChecksumsPath $ChecksumsPath -InstallerName $InstallerName
        return $true
    }
    catch {
        Write-Info "Cached installer verification failed: $($_.Exception.Message)"
        return $false
    }
}

function Get-InstallerAsset {
    param([string]$InstallerName)

    $release = Invoke-RestMethod -UseBasicParsing -Uri "$installerReleaseApi/latest" `
        -Headers @{ Accept = "application/vnd.github+json" } -TimeoutSec 30
    $assets = @($release.assets | Where-Object { $_.name -ceq $InstallerName })
    if ($assets.Count -ne 1) {
        throw "Expected one $InstallerName asset in the latest Vencord Installer release."
    }

    $asset = $assets[0]
    if ($asset.state -cne "uploaded" -or
        [string]$asset.id -notmatch '\A[1-9][0-9]*\z' -or
        [string]$asset.size -notmatch '\A[1-9][0-9]*\z' -or
        $asset.digest -isnot [string] -or
        $asset.digest -cnotmatch '\Asha256:[0-9a-fA-F]{64}\z') {
        throw "GitHub did not provide valid download details and a SHA-256 digest for $InstallerName."
    }

    # Pin the download to the asset that supplied the size and digest, even if latest changes.
    return @{
        Url = "$installerReleaseApi/assets/$($asset.id)"
        Size = [long]$asset.size
        Hash = $asset.digest.Substring(7).ToLowerInvariant()
    }
}

function Download-InstallerCli {
    param(
        [string]$Destination,
        [string]$ChecksumsDestination,
        [string]$InstallerName
    )

    $downloadId = [guid]::NewGuid().ToString("N")
    $destinationDir = Split-Path -Parent $Destination
    $tmpFile = Join-Path $destinationDir "$InstallerName.$downloadId.download"
    $tmpChecksumsFile = Join-Path $destinationDir "checksums.$downloadId.download"

    try {
        Write-Info "Downloading the official Vencord Installer CLI"
        $ProgressPreference = "SilentlyContinue"
        $asset = Get-InstallerAsset -InstallerName $InstallerName
        Invoke-WebRequest -UseBasicParsing -Uri $asset.Url -OutFile $tmpFile `
            -Headers @{ Accept = "application/octet-stream" } -TimeoutSec 120
        if ((Get-Item -LiteralPath $tmpFile).Length -ne $asset.Size) {
            throw "The size of $InstallerName does not match the GitHub release."
        }

        # Keep the existing cache format. New releases publish the digest on the asset itself.
        Set-Content -LiteralPath $tmpChecksumsFile -Encoding ASCII -Value "$($asset.Hash)  $InstallerName"
        Assert-InstallerChecksum -CliPath $tmpFile -ChecksumsPath $tmpChecksumsFile -InstallerName $InstallerName

        Move-Item -LiteralPath $tmpChecksumsFile -Destination $ChecksumsDestination -Force
        Move-Item -LiteralPath $tmpFile -Destination $Destination -Force

        Assert-InstallerChecksum -CliPath $Destination -ChecksumsPath $ChecksumsDestination -InstallerName $InstallerName
        Write-Info "Verified the size and SHA-256 digest of $InstallerName"
    }
    finally {
        Remove-Item -LiteralPath $tmpFile -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $tmpChecksumsFile -Force -ErrorAction SilentlyContinue
    }
}

function Invoke-InstallerCli {
    param(
        [string]$CliPath,
        [string]$Branch,
        [string]$LogPath,
        [string]$ChecksumsPath,
        [string]$InstallerName
    )

    Assert-InstallerChecksum -CliPath $CliPath -ChecksumsPath $ChecksumsPath -InstallerName $InstallerName

    $stdoutPath = "$LogPath.stdout"
    $stderrPath = "$LogPath.stderr"

    Remove-Item -LiteralPath $stdoutPath -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $stderrPath -Force -ErrorAction SilentlyContinue

    try {
        $process = Start-Process -FilePath $CliPath `
            -ArgumentList "--install", "--branch", $Branch `
            -NoNewWindow `
            -Wait `
            -PassThru `
            -RedirectStandardOutput $stdoutPath `
            -RedirectStandardError $stderrPath

        $stdout = @()
        $stderr = @()

        if (Test-Path -LiteralPath $stdoutPath) {
            $stdout = Get-Content -LiteralPath $stdoutPath
        }

        if (Test-Path -LiteralPath $stderrPath) {
            $stderr = Get-Content -LiteralPath $stderrPath
        }

        $combined = @($stdout) + @($stderr)
        Set-Content -LiteralPath $LogPath -Value $combined

        if (-not $Silent) {
            foreach ($line in $combined) {
                Write-Host $line
            }
        }

        if ($process.ExitCode -eq 0) {
            Assert-DiscordPatched -Resources $discordInstall.Resources -Dist (Join-Path $runtimeDir "dist")
        }
        return $process.ExitCode
    }
    finally {
        Remove-Item -LiteralPath $stdoutPath -Force -ErrorAction SilentlyContinue
        Remove-Item -LiteralPath $stderrPath -Force -ErrorAction SilentlyContinue
    }
}

try {
    Set-Content -LiteralPath $logFile -Value "Starting Vencord setup"
    Ensure-Directory -Path $cacheDir
    Ensure-Directory -Path $runtimeDir

    $discordInstall = Get-DiscordInstall

    $cachedInstallerIsValid = Test-InstallerChecksum `
        -CliPath $installerCli `
        -ChecksumsPath $checksumsFile `
        -InstallerName $installerFileName

    if ($ForceDownload -or -not $cachedInstallerIsValid) {
        Download-InstallerCli `
            -Destination $installerCli `
            -ChecksumsDestination $checksumsFile `
            -InstallerName $installerFileName
    }

    Assert-InstallerChecksum -CliPath $installerCli -ChecksumsPath $checksumsFile -InstallerName $installerFileName

    Write-Info "Using $($discordInstall.Name)"
    Write-Info "Closing Discord if it is already running"
    Stop-DiscordProcesses -ProcessNames @($discordInstall.ProcessName)
    Write-Info "Installing or updating Vencord"

    $originalEnv = @{
        VENCORD_USER_DATA_DIR = [Environment]::GetEnvironmentVariable("VENCORD_USER_DATA_DIR", "Process")
    }

    try {
        [Environment]::SetEnvironmentVariable("VENCORD_USER_DATA_DIR", $runtimeDir, "Process")

        $exitCode = Invoke-InstallerCli `
            -CliPath $installerCli `
            -Branch $discordInstall.Branch `
            -LogPath $logFile `
            -ChecksumsPath $checksumsFile `
            -InstallerName $installerFileName

        if ($exitCode -ne 0) {
            throw "Vencord install failed. See $logFile"
        }
    }
    catch {
        if ($cachedInstallerIsValid -and -not $ForceDownload) {
            if (-not $Silent) {
                Write-Warning "Installer execution failed. Retrying once with a fresh CLI download."
            }
            Download-InstallerCli `
                -Destination $installerCli `
                -ChecksumsDestination $checksumsFile `
                -InstallerName $installerFileName

            $exitCode = Invoke-InstallerCli `
                -CliPath $installerCli `
                -Branch $discordInstall.Branch `
                -LogPath $logFile `
                -ChecksumsPath $checksumsFile `
                -InstallerName $installerFileName

            if ($exitCode -ne 0) {
                throw "Vencord install failed after retry. See $logFile"
            }
        }
        else {
            throw
        }
    }
    finally {
        [Environment]::SetEnvironmentVariable("VENCORD_USER_DATA_DIR", $originalEnv.VENCORD_USER_DATA_DIR, "Process")
    }

    Write-Info "Launching $($discordInstall.Name)"
    Start-Process -FilePath $discordInstall.UpdateExe -ArgumentList "--processStart", $discordInstall.ExecutableName | Out-Null
}
catch {
    $message = $_.Exception.Message
    if (Test-Path -LiteralPath $logFile) {
        $logContent = Get-Content -LiteralPath $logFile -Raw
        Add-Content -LiteralPath $logFile -Value $message -ErrorAction SilentlyContinue
        if ($logContent -match "files are used by a different process") {
            $message = "Discord is still running or another process is locking Discord files. Close Discord completely and try again.`n`nSee log:`n$logFile"
        }
    }

    if ($message -notmatch [regex]::Escape($logFile)) {
        $message = "$message`n`nSee log:`n$logFile"
    }

    if ($Silent) {
        Show-LauncherMessage -Title "Vencord launcher failed" -Message $message -Kind Error
    }
    else {
        Write-Error $message
    }

    exit 1
}
