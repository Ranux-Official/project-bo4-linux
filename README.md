# Project BO4 (Shield Client) — Automated Linux Setup

Automated, modular Bash setup suite for running **Call of Duty: Black Ops 4** with the **Project BO4 Shield Launcher** on Linux via **umu-run** and **GE-Proton / Steam Proton**.

> **Credits & Motivation:** Without **[NotNierPea/shield-launcher](https://github.com/NotNierPea/shield-launcher)**, getting *Call of Duty: Black Ops 4* running in this setup simply wouldn't be possible. That repository directly inspired me to build this project with the help of AI so that anyone can get *Black Ops 4* up and running on Linux quickly and effortlessly.

> **Disclaimer:** This project only provides Linux automation scripts for prefix provisioning and launcher configuration. You must own a legitimate copy of *Call of Duty: Black Ops 4*.

## Features

- **System & Vulkan Check:** Verifies required utilities (`curl`, `unzip`, `python3`, `vulkaninfo`, `umu-run`/`wine`) and provides distro-specific driver instructions.
- **Dynamic Shield Launcher Fetch:** Automatically fetches and stages the latest release from [`NotNierPea/shield-launcher`](https://github.com/NotNierPea/shield-launcher) (with local `.zip` / folder fallback).
- **Non-Destructive File Isolation:** Moves conflicting legacy files (`d3d11.dll`, `BlackOps4_boot.exe`, `REV.Runtime.dll`, etc.) into `old_data_backup/`.
- **Automated Wine/Proton Prefix Provisioning:**
  - Configures required Battle.net platform registry entries so `XInput9_1_0.dll` passes initialization cleanly.
  - Installs **Microsoft Edge WebView2 Runtime** (using the temporary `win7` registry workaround) and **Visual C++ 2015–2022 Redistributable (x64)**.
- **Desktop Integration & Launcher Script:** Generates `start-bo4.sh` with `WINEDLLOVERRIDES="xinput9_1_0=n,b"`, registers a `.desktop` application shortcut, and writes `INFO.md`.
- **Self-Healing Prefix Repair Tool:** `scripts/Repair_Setup.sh` diagnoses prefix health, repairs runtimes and registry keys in-place, or safely resets a corrupted prefix back into `scripts/Setup.sh`.

## Prerequisites

- A valid **Call of Duty: Black Ops 4** game folder containing `BlackOps4.exe`
- **Vulkan-capable GPU drivers** (Mesa RADV/ANV or proprietary NVIDIA Vulkan drivers)
- **GE-Proton** (or Steam Proton / CachyOS-Proton) and **`umu-run`** (included with Lutris or installable via your distro)

## Quick Start

1. Download the latest archive from the **Releases** page (`.tar.gz`, `.tar.xz`, or `.tar.zst`) or clone this repository:
   ```bash
   git clone [https://github.com/Ranux-Official/project-bo4-linux.git](https://github.com/Ranux-Official/project-bo4-linux.git)
   cd project-bo4-linux
   ```
2. Make the scripts executable and run `Setup.sh`:
   ```bash
   chmod +x scripts/*.sh
   ./scripts/Setup.sh
   ```
3. Follow the on-screen prompts (supports drag-and-drop paths for your game directory and prefix).
4. When the **Shield Launcher** opens during `Setup_Forward.sh`:
   - Wait for the content download to finish.
   - Click **VERIFY FILES** and wait for verification to complete.
   - Close the launcher window so `Setup_Forward.sh` can extract the patched `BlackOps4.exe` and invoke `Finish_Setup.sh`.

## Scripts Overview

| Script | Purpose |
| :--- | :--- |
| `scripts/Setup.sh` | Checks system prerequisites, validates game/prefix paths, auto-detects Proton & `umu-run`, downloads the Shield Launcher, and writes `scripts/config.json`. |
| `scripts/Setup_Forward.sh` | Isolates legacy files to `old_data_backup/`, adds Battle.net registry keys, installs WebView2 + VC++ 2022, runs initial launcher verification, and extracts `exe.zip`. |
| `scripts/Finish_Setup.sh` | Creates `start-bo4.sh`, registers a desktop application entry (`Project-BO4.desktop`), and generates `INFO.md` inside the game folder. |
| `scripts/Repair_Setup.sh` | Stops hanging Wine processes, diagnoses prefix integrity, repairs registry/runtimes in-place, or wipes a broken prefix (after user confirmation) and restarts `scripts/Setup.sh`. |

## Launching the Game

- **Application Menu:** Search for **Call of Duty: Black Ops 4 (Project BO4)** in your desktop launcher.
- **Terminal / File Manager:** Run `./start-bo4.sh` inside your *Call of Duty Black Ops 4* directory.
- **Lutris / Heroic / Bottles:** Point your runner to `Launch Project BO4.exe` using the configured prefix and set the environment variable `WINEDLLOVERRIDES=xinput9_1_0=n,b` (see `INFO.md` generated in your game folder).

## Troubleshooting

Having issues? Check [ISSUE.md](ISSUE.md) for instructions on how to run `scripts/Repair_Setup.sh` and report logs.
