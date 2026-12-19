## macOS

This fixes the “Discord app.asar not found” error after a Discord update. The launcher finds the version Discord plans to start, checks it again after Discord closes, and applies Vencord to that version. Older installations still work.

Download `Discord.with.Vencord.Portable.macOS-arm64.zip` for Apple Silicon on macOS 12 or later. Unzip it, replace the old launcher in Applications, and open **Discord with Vencord Portable**. If macOS asks you to choose a folder, confirm the suggested `install-state` or `app-<version>` folder with **Use This Folder**. If Discord is still updating, let it finish and run the launcher again.

## Windows

Fresh installs work again after Vencord stopped publishing a separate `checksums.sha256` file. The launcher verifies the installer’s size and SHA-256 digest against its GitHub release, then checks the Vencord files and Discord patch before starting Discord.

Download `Discord.with.Vencord.Portable.Windows.zip`, extract it, and run **VencordLauncher.cmd**.

Both downloads require the official Discord desktop app. Use `SHA256SUMS.txt` to check either archive.
