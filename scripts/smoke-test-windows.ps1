# Windows PowerShell 5.1. The client and its profile live only on the disposable runner.
Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

if ($env:GITHUB_ACTIONS -ne "true" -or $env:RUNNER_OS -ne "Windows" -or
    $env:RUNNER_ENVIRONMENT -ne "github-hosted" -or
    $env:GITHUB_REPOSITORY -ne "feifeiFrank/Vencord-Discord-Launcher" -or
    $env:GITHUB_EVENT_NAME -notin @("push", "workflow_dispatch")) {
    throw "This network test requires a GitHub-hosted Windows runner in the launcher repository."
}
if (Get-Process -Name Discord -ErrorAction SilentlyContinue) {
    throw "A Discord instance is already running on the test host."
}

function Assert-DiscordSignature([string]$Path) {
    $signature = Get-AuthenticodeSignature -LiteralPath $Path
    if ($signature.Status -ne "Valid" -or
        $signature.SignerCertificate.GetNameInfo("SimpleName", $false) -ne "Discord Inc.") {
        throw "Invalid Discord publisher signature on $Path."
    }
}

function Expand-DiscordArchive([string]$Archive, [string]$Destination, [string]$Type, [string]$Filter) {
    & 7z.exe x -y "-t$Type" "-o$Destination" $Archive $Filter | Out-Null
    if ($LASTEXITCODE -ne 0) { throw "Could not extract $Archive." }
}

$work = Join-Path $env:RUNNER_TEMP ("discord-" + [guid]::NewGuid().ToString("N").Substring(0, 12))
New-Item -ItemType Directory -Path $work | Out-Null
$env:LOCALAPPDATA = Join-Path $work "Local"
$env:APPDATA = Join-Path $work "Roaming"
$env:TEMP = $env:TMP = Join-Path $work "Temp"
New-Item -ItemType Directory -Path $env:LOCALAPPDATA, $env:APPDATA, $env:TEMP | Out-Null

# Extract Squirrel's signed payload without running setup, registering shortcuts or signing in.
$setup = Join-Path $work "DiscordSetup.exe"
$url = "https://discord.com/api/downloads/distributions/app/installers/latest?arch=x64&channel=stable&platform=win"
& curl.exe --proto "=https" --proto-redir "=https" --fail --silent --show-error --location --retry 2 --max-time 150 --output $setup $url
if ($LASTEXITCODE -ne 0) { throw "The Discord installer download failed." }
Assert-DiscordSignature $setup

$root = Join-Path $env:LOCALAPPDATA "Discord"
$packages = Join-Path $root "packages"
Expand-DiscordArchive $setup $work "PE" ".rsrc\DATA\131"
Expand-DiscordArchive (Join-Path $work ".rsrc\DATA\131") $packages "zip" "*"
$package = @(Get-ChildItem -LiteralPath $packages -Filter "Discord-*-full.nupkg" -File)
if ($package.Count -ne 1 -or $package[0].Name -notmatch '^Discord-(\d+\.\d+\.\d+)-full\.nupkg$') {
    throw "Unexpected Discord package layout."
}
$version = $Matches[1]
Write-Host "Checking Discord Stable $version (x64)"
Expand-DiscordArchive $package[0].FullName $work "zip" "lib\net45\*"
$app = Join-Path $root "app-$version"
Move-Item -LiteralPath (Join-Path $work "lib\net45") -Destination $app
Move-Item -LiteralPath (Join-Path $packages "Update.exe") -Destination $root
$exe = Join-Path $app "Discord.exe"
Assert-DiscordSignature (Join-Path $root "Update.exe")
Assert-DiscordSignature $exe
$original = (Get-FileHash -LiteralPath (Join-Path $app "resources\app.asar") -Algorithm SHA256).Hash

# The installer writes dist in APPDATA. Only the running Vencord JS creates settings
# in this separate profile after the launcher restores VENCORD_USER_DATA_DIR.
$share = New-Item -ItemType Directory -Path (Join-Path $work "Discord with Vencord Portable Windows")
$cmd = Join-Path $share.FullName "VencordLauncher.cmd"
Copy-Item -LiteralPath (Join-Path $PSScriptRoot "..\windows\VencordLauncher.cmd") -Destination $cmd
foreach ($mode in "CMD", "PowerShell") {
    $env:VENCORD_USER_DATA_DIR = Join-Path $work "LaunchProbe-$mode"
    $settings = Join-Path $env:VENCORD_USER_DATA_DIR "settings"
    try {
        Write-Host "Testing $mode"
        if ($mode -eq "CMD") {
            & $cmd
        } else {
            & (Join-Path $PSScriptRoot "..\windows\run.ps1") -Standalone
        }
        if ($LASTEXITCODE -ne 0) { throw "The Windows launcher failed." }
        $backup = (Get-FileHash -LiteralPath (Join-Path $app "resources\_app.asar") -Algorithm SHA256).Hash
        if ($backup -ne $original) { throw "The installer did not preserve the original app.asar." }
        Write-Host "Verified the original Discord archive after patching."

        $deadline = [DateTime]::UtcNow.AddSeconds(60)
        do {
            Start-Sleep -Seconds 1
            $running = Get-Process -Name Discord -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq $exe }
            $loaded = $running -and (Test-Path -LiteralPath $settings -PathType Container)
        } while (-not $loaded -and [DateTime]::UtcNow -lt $deadline)
        if (-not $loaded) {
            throw "Discord or Vencord did not start within 60 seconds. Client running: $([bool]$running)."
        }
        Write-Host "Discord $version started and loaded Vencord in a new profile."
    }
    finally {
        Get-Process -Name Discord -ErrorAction SilentlyContinue |
            Where-Object { $_.Path -eq $exe } |
            Stop-Process -Force -ErrorAction SilentlyContinue
    }
}
