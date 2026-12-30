# project-bo4-linux

Linux setup and management script for running **Call of Duty: Black Ops 4** with the [Shield Launcher](https://github.com/NotNierPea/shield-launcher) through `umu-run` and Proton.

Everything runs from a single script (`scripts/Setup.sh`) with a simple terminal menu for installing, repairing, updating Proton, reinstalling the prefix, and checking logs.

## Features

- Checks basic tools and Vulkan drivers (`curl`, `unzip`, `python3`, `tar`, `vulkaninfo`, `umu-run` or `wine`).
- Finds installed Proton builds and can download the latest stable GE-Proton.
- Downloads and copies the Shield Launcher into your game folder.
- Moves conflicting legacy files.
- Sets up the Wine-prefix with Battle.net registry keys, Microsoft Edge WebView2 Runtime (Evergreen Standalone x64), and Visual C++ 2015-2022 (x64).
- Creates `start-bo4.sh`, a `.desktop` menu entry, and an `INFO.md` file inside your game folder.
- Includes repair, prefix reset, and diagnostics options in the menu.

## Installation

### Prerequisites

- A legitimate copy of **Call of Duty: Black Ops 4**.
- Working Vulkan drivers for your GPU.
- `umu-run` (from `umu-launcher` or Lutris; Wine fallback exists).
- Proton (GE-Proton is recommended and can be downloaded by the script).

### Guide

1. Clone the repository (or grab an archive from Releases):

   ```bash
   git clone https://github.com/Ranux-Official/project-bo4-linux.git
   cd project-bo4-linux
   ```

2. Make the script executable and start it:

   ```bash
   chmod +x scripts/Setup.sh
   ./scripts/Setup.sh
   ```

3. Select option `1` (**Install / Fresh Setup**) and follow the prompts.

4. Before downloading WebView2, the script shows a short notice with a link to Microsoft's [WebView2 download page](https://developer.microsoft.com/en-us/microsoft-edge/webview2/) and asks for confirmation.

   NOTE: If you prefer to accept and download `MicrosoftEdgeWebView2RuntimeInstallerX64.exe` yourself, place it in `scripts/` or `~/.cache/project-bo4-runtimes/` and the script will pick it up automatically.

5. When the Shield Launcher opens during setup:
   - Wait until the download finishes.
   - Click **VERIFY FILES** and wait until it completes.
   - Close the launcher without clicking Play yet. The script will then extract the patched `BlackOps4.exe` and create `start-bo4.sh`.

## Launching the game

You can start the game from your application menu (**Call of Duty: Black Ops 4 (Project BO4)**) or run `start-bo4.sh` inside your game folder.

For Lutris, Heroic, or Bottles, add `start-bo4.sh` as a native Linux executable so the required `WINEDLLOVERRIDES="xinput9_1_0=n,b"` override is preserved. More details are written to `INFO.md` inside your game directory after setup.

NOTE: Starting the game or clicking **PLAY CLIENT** can take around 30 seconds while Steam Runtime, Proton, and the client initialize.

## Command line options

You can skip the interactive menu and run actions directly:

```bash
./scripts/Setup.sh --install
./scripts/Setup.sh --repair
./scripts/Setup.sh --reinstall
./scripts/Setup.sh --proton
./scripts/Setup.sh --finish
./scripts/Setup.sh --diagnostics
```

Two optional environment variables are available for troubleshooting:

- `BO4_WV2_WIN7=1`: sets `win7` compatibility only for `msedgewebview2.exe`
- `BO4_NO_NTSYNC=1`: disables NTSync during runtime installation and setup commands

Example:

```bash
BO4_WV2_WIN7=1 ./scripts/Setup.sh --repair
```

## Troubleshooting

Run the built-in repair and diagnostics first:

```bash
./scripts/Setup.sh --repair
./scripts/Setup.sh --diagnostics
```

If the Shield Launcher shows a blank or black window, try `BO4_WV2_WIN7=1 ./scripts/Setup.sh --repair` or switch to the latest GE-Proton via menu option `4`.

If you want to report a bug, see [bug-report.md](.github/ISSUE_TEMPLATE/bug-report.md) for the logs to include.

## Credits and links

- [NotNierPea/shield-launcher](https://github.com/NotNierPea/shield-launcher) (without this launcher, this setup would not exist; it inspired this repository, which was built with the help of AI)
- [GloriousEggroll/proton-ge-custom](https://github.com/GloriousEggroll/proton-ge-custom)
- [Microsoft Edge WebView2](https://developer.microsoft.com/en-us/microsoft-edge/webview2/)

## Legal and Non-Affiliation Notice

This repository is an independent, unofficial community project that only contains Linux shell scripts to automate local setup and configuration.

It is not affiliated with, endorsed by, sponsored by, or connected to Activision Publishing, Inc., Treyarch, Blizzard Entertainment, Inc., Microsoft Corporation, Valve Corporation, GloriousEggroll (`proton-ge-custom`), NotNierPea (`shield-launcher`), or any other rights holder. All trademarks and product names (including *Call of Duty*, *Call of Duty: Black Ops 4*, *Battle.net*, and *Windows*) belong to their respective owners.

No copyrighted game files, binaries, cracks, or third-party launchers are hosted or distributed here. You must own a legitimate copy of *Call of Duty: Black Ops 4* and follow all applicable licenses, terms of service, and local laws.

Everything in this repository is provided "as is", without warranty of any kind. You use these scripts at your own risk.
