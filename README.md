# Project BO4 (Shield Client) — Automated Linux Setup

Automated, modular Bash setup suite for running **Call of Duty: Black Ops 4** with the **Project BO4 Shield Launcher** on Linux via **umu-run** and **GE-Proton**.

> **Credits & Motivation:** Without **[NotNierPea/shield-launcher](https://github.com/NotNierPea/shield-launcher)**, getting *Call of Duty: Black Ops 4* running in this setup simply wouldn't be possible. That repository directly inspired me to build this project with the help of AI so that anyone can get *Black Ops 4* up and running on Linux quickly and effortlessly.

> **Disclaimer:** This project only provides Linux automation scripts for prefix provisioning and launcher configuration. You must own a legitimate copy of *Call of Duty: Black Ops 4*.

## Features

- **System & Vulkan Check:** Verifies required utilities (`curl`, `unzip`, `python3`, `tar`, `vulkaninfo`, `umu-run`/`wine`) and provides distro-specific driver instructions.
- **Strict GE-Proton Enforcement:** Automatically detects installed **GE-Proton** builds (using the shortest valid path) or downloads the latest standalone release from [`GloriousEggroll/proton-ge-custom`](https://github.com/GloriousEggroll/proton-ge-custom) so prefix and WebView2 initialization run reliably.
- **Dynamic Shield Launcher Fetch:** Automatically fetches and stages the latest release from [`NotNierPea/shield-launcher`](https://github.com/NotNierPea/shield-launcher) (with local `.zip` / folder fallback).
- **Non-Destructive File Isolation & Recovery:** Moves conflicting legacy files (`d3d11.dll`, `BlackOps4_boot.exe`, `d3dcompiler_46.dll`, `dbghelp.dll`, etc.) into `old_data_backup/` while keeping required official files (`REV.Runtime.dll`) intact—and automatically restores `REV.Runtime.dll` if an older setup moved it.
- **Automated Wine/Proton Prefix Provisioning:**
  - Configures required Battle.net platform registry entries so `XInput9_1_0.dll` passes initialization cleanly.
  - Installs **Microsoft Edge WebView2 Runtime** (using the temporary `win7` registry workaround) and **Visual C++ 2015–2022 Redistributable (x64)**.
- **Desktop Integration & Launcher Script:** Generates a lean `start-bo4.sh` with `WINEDLLOVERRIDES="xinput9_1_0=n,b"`, registers a `.desktop` application shortcut, and writes `INFO.md`.
- **Self-Healing Prefix Repair Tool:** `scripts/Repair_Setup.sh` enforces GE-Proton, verifies `REV.Runtime.dll`, diagnoses prefix health, repairs runtimes and registry keys in-place, or safely resets a corrupted prefix back into `scripts/Setup.sh`.

## Prerequisites

- A valid **Call of Duty: Black Ops 4** game folder containing `BlackOps4.exe` and `REV.Runtime.dll`
- **Vulkan-capable GPU drivers** (Mesa RADV/ANV or proprietary NVIDIA Vulkan drivers)
- **GE-Proton** *(strictly required; `Setup.sh` can automatically download and install the latest standalone release)* and **`umu-run`** (included with Lutris / `umu-launcher`, with Proton Wine fallback)

## Quick Start

1. Download the latest archive from the **Releases** page (`.tar.gz`, `.tar.xz`, or `.tar.zst`) or clone this repository:
   ```bash
   git clone https://github.com/Ranux-Official/project-bo4-linux.git
   cd project-bo4-linux
   ```
2. Make the scripts executable and run `Setup.sh`:
   ```bash
   chmod +x scripts/*.sh
   ./scripts/Setup.sh
   ```
3. Follow the on-screen prompts (supports drag-and-drop paths for your game directory, prefix, and GE-Proton).
4. When the **Shield Launcher** opens during `Setup_Forward.sh`:
   - Wait for the content download to finish.
   - Click **VERIFY FILES** and wait for verification to complete.
   - Close the launcher window so `Setup_Forward.sh` can extract the patched `BlackOps4.exe` and invoke `Finish_Setup.sh`.

## Scripts Overview

| Script | Purpose |
| :--- | :--- |
| `scripts/Setup.sh` | Checks system prerequisites, validates game/prefix paths, enforces GE-Proton (shortest path), detects `umu-run`, stages the Shield Launcher, and writes `scripts/config.json`. |
| `scripts/Setup_Forward.sh` | Restores `REV.Runtime.dll` if misplaced in `old_data_backup/`, isolates conflicting legacy files, adds Battle.net registry keys, installs & verifies WebView2 + VC++ 2022, runs initial launcher verification, and extracts `exe.zip`. |
| `scripts/Finish_Setup.sh` | Creates `start-bo4.sh`, registers a desktop application entry (`Project-BO4.desktop`), generates `INFO.md` inside the game folder, and notifies about normal startup time. |
| `scripts/Repair_Setup.sh` | Stops hanging Wine processes, enforces GE-Proton, ensures `REV.Runtime.dll` is in the game directory, diagnoses prefix integrity, repairs registry/runtimes in-place, or wipes a broken prefix (after `[y/N]` confirmation) and restarts `scripts/Setup.sh`. |

## Launching the Game

- **Application Menu:** Search for **Call of Duty: Black Ops 4 (Project BO4)** in your desktop launcher.
- **Terminal / File Manager:** Run `./start-bo4.sh` inside your *Call of Duty Black Ops 4* directory.
- **Lutris / Heroic / Bottles:** Add `start-bo4.sh` directly as a Linux executable (recommended), or point your runner to `Launch Project BO4.exe` using the configured prefix and set `WINEDLLOVERRIDES=xinput9_1_0=n,b` (see `INFO.md` generated in your game folder).

> **Note on Startup Time:** Launching the game or clicking **PLAY CLIENT** can take around **30 seconds** while Steam Runtime, GE-Proton, and the Shield Client initialize. This is normal—please give it a moment before assuming it froze.

## Troubleshooting

Having issues? Check [ISSUE.md](ISSUE.md) for instructions on how to run `scripts/Repair_Setup.sh` and report logs.

---

## Legal & Non-Affiliation Notice

- **Independent Community Project:** This repository is an independent, unofficial, community-created automation project consisting solely of Linux shell scripts for environment configuration.
- **No Affiliation or Endorsement:** This project is **not** affiliated with, endorsed by, sponsored by, or officially connected in any way to **Activision Publishing, Inc.**, **Treyarch**, **Blizzard Entertainment, Inc.**, **Microsoft Corporation**, **Valve Corporation**, **GloriousEggroll (`proton-ge-custom`)**, **`NotNierPea` (`shield-launcher`)**, or any other third-party software author, publisher, or rights holder.
- **Trademarks:** All product names, logos, brands, and trademarks (including *Call of Duty*, *Call of Duty: Black Ops 4*, *Battle.net*, and *Windows*) are the property of their respective owners and are referenced solely for identification and compatibility purposes.
- **No Copyrighted Content Distributed:** This repository does **not** host, distribute, bundle, or modify any copyrighted game files, game binaries, cracks, or third-party launchers. Users are solely responsible for owning a legitimate copy of *Call of Duty: Black Ops 4* and complying with all applicable end-user license agreements (EULAs), Terms of Service, and local laws.
- **No Warranty / Limitation of Liability:** All scripts and instructions are provided **"AS IS"**, without warranty of any kind, express or implied. You use this project entirely at your own risk; the author(s) assume no responsibility or liability for data loss, account actions, system issues, or damages arising from the use of these scripts or third-party tools.