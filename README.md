# Discord with Vencord Portable

This launcher installs or repairs Vencord and opens the official Discord desktop app. Run it again if a Discord update removes Vencord. You can keep your existing Discord installation.

[Download the latest release](https://github.com/feifeiFrank/Vencord-Discord-Launcher/releases/latest) · [Changelog](CHANGELOG.md)

## macOS

Use `Discord.with.Vencord.Portable.macOS-arm64.zip` on Apple Silicon with macOS 12 or later.

1. Install Discord in Applications. Open it once and let any updates finish.
2. Extract the ZIP, move **Discord with Vencord Portable** to Applications, and open it.
3. If macOS asks you to choose a folder, confirm the suggested `install-state` or `app-<version>` folder with **Use This Folder**.
4. Follow the progress window. The final message tells you whether the launcher updated Vencord, applied the patch, and started Discord.

Discord may restart when the launcher installs an update or repairs the patch. Finish any calls first.

Recent versions of Discord keep the client under `~/Library/Application Support/discord/app-*/Discord.app`. The launcher checks Discord’s selected version before patching and starts Discord through `/Applications/Discord.app`. It also supports older installations that keep `app.asar` directly in the Applications bundle. The original archive stays beside the patch as `_app.asar`.

The launcher checks for Vencord updates at most once an hour unless you set `VENCORD_FORCE_UPDATE=1`. It verifies the size and SHA-256 digest of each download before replacing the files in `~/Library/Application Support/Vencord/dist`. If a download fails, it can reuse a complete cache. The first run requires internet access.

The macOS build is ad hoc signed and is not notarized by Apple. If macOS blocks changes to Discord, check **System Settings → Privacy & Security → App Management**. For other errors, check `/tmp/vencord-portable-install.log`.

## Windows

Install the official Discord desktop app. Extract `Discord.with.Vencord.Portable.Windows.zip` and double-click **VencordLauncher.cmd**. Windows PowerShell and internet access are required.

The launcher checks Stable, PTB, and Canary in that order. It closes the selected client, runs the official Vencord installer, checks the patch, and starts Discord.

On a fresh download, the launcher reads the installer’s size and SHA-256 digest from GitHub release metadata. It verifies the download and checks the cached installer’s hash before each run. The standalone launcher stores its cache in `%LOCALAPPDATA%\DiscordWithVencordPortable\cache`.

If setup fails, check `%TEMP%\vencord-portable-install.log`. If files are locked, quit Discord and try again.

## Build and test

From the repository on an Apple Silicon Mac with the Command Line Tools installed, run any of the following commands.

| Command | Purpose |
| --- | --- |
| `./run.command` | Build and open the macOS launcher |
| `./scripts/check.sh` | Build and verify the app, ZIP, and isolated test installations |
| `./scripts/smoke-test-macos.sh --download` | Test live Vencord downloads with an isolated client fixture |
| `./scripts/build-release.sh` | Create both ZIPs and `SHA256SUMS.txt` in `output/` |

On Windows, run `windows\run.cmd` for console output or `windows\run.vbs` for a hidden console. After editing `windows/run.ps1`, regenerate the standalone file with `./scripts/generate-windows-launcher.sh --write` on macOS.

The Windows integration test runs on a disposable GitHub-hosted runner. It uses an official Discord Stable package and a fresh profile. No Discord login is required.

This independent project does not bundle Discord. [Vencord’s official installer](https://vencord.dev/download/) is available separately.
