#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="$SCRIPT_DIR/config.json"

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BLUE='\033[0;34m'
NC='\033[0m'

echo -e "${BLUE}================================================================${NC}"
echo -e "${BLUE}   Project BO4 - Finish_Setup [3/3] (Launcher & INFO.md)        ${NC}"
echo -e "${BLUE}================================================================${NC}\n"

if [[ ! -f "$CONFIG_FILE" ]]; then
    echo -e "${RED}[ERROR] config.json not found! Please run ./Setup.sh first.${NC}"
    exit 1
fi

GAME_DIR=$(python3 -c "import json; print(json.load(open('$CONFIG_FILE'))['game_dir'])")
PREFIX_DIR=$(python3 -c "import json; print(json.load(open('$CONFIG_FILE'))['prefix_dir'])")
PROTON_DIR=$(python3 -c "import json; print(json.load(open('$CONFIG_FILE'))['proton_dir'])")
UMU_BIN=$(python3 -c "import json; print(json.load(open('$CONFIG_FILE'))['umu_bin'])")

LAUNCHER_SCRIPT="$GAME_DIR/start-bo4.sh"
DESKTOP_FILE_LOCAL="$GAME_DIR/Project-BO4.desktop"
APPS_DIR="$HOME/.local/share/applications"
DESKTOP_FILE_APPS="$APPS_DIR/Project-BO4.desktop"
INFO_FILE="$GAME_DIR/INFO.md"

# Locate launcher icon shipped with Project BO4 Launcher
ICON_PATH="$GAME_DIR/project-bo4/launcher/images/launcher.png"
if [[ ! -f "$ICON_PATH" ]]; then
    ICON_PATH="applications-games"
fi

# 1. Generate universal game launcher script in the game directory
cat <<EOF > "$LAUNCHER_SCRIPT"
#!/usr/bin/env bash
# Universal Project BO4 Launcher for Linux (GE-Proton / Steam Proton / CachyOS-Proton)
set -euo pipefail

GAME_DIR="$GAME_DIR"
cd "\$GAME_DIR" || exit 1

# ==============================================================================
# CONFIGURATION (Edit these paths to switch Proton versions or Wine prefixes)
# ==============================================================================
export WINEPREFIX="$PREFIX_DIR"
export PROTONPATH="$PROTON_DIR"
export WINEDLLOVERRIDES="xinput9_1_0=n,b"

UMU_BIN="$UMU_BIN"
# ==============================================================================

if [[ -n "\$UMU_BIN" && -x "\$UMU_BIN" ]]; then
    exec "\$UMU_BIN" "./Launch Project BO4.exe" "\$@"
else
    exec "\$PROTONPATH/files/bin/wine" "./Launch Project BO4.exe" "\$@"
fi
EOF

chmod +x "$LAUNCHER_SCRIPT"

# 2. Generate .desktop entry (stored in game folder and ~/.local/share/applications for desktop environments)
mkdir -p "$APPS_DIR"
cat <<EOF > "$DESKTOP_FILE_LOCAL"
[Desktop Entry]
Type=Application
Name=Call of Duty: Black Ops 4 (Project BO4)
Comment=Launch Project BO4 Shield Client via Linux Launcher Script
Exec="$LAUNCHER_SCRIPT"
Path=$GAME_DIR
Icon=$ICON_PATH
Terminal=false
Categories=Game;ActionGame;
StartupNotify=true
EOF

chmod +x "$DESKTOP_FILE_LOCAL"
cp "$DESKTOP_FILE_LOCAL" "$DESKTOP_FILE_APPS"
if command -v update-desktop-database &>/dev/null; then
    update-desktop-database "$APPS_DIR" >/dev/null 2>&1 || true
fi

# 3. Generate comprehensive INFO.md documentation
cat <<EOF > "$INFO_FILE"
# Project BO4 (Shield Client) – Linux Launcher & Integration Guide

Your setup is complete and ready to play.

## Configured Paths & Shortcuts
- **Game Directory:** \`$GAME_DIR\`
- **Launcher Script:** \`$LAUNCHER_SCRIPT\`
- **Desktop Entry (Game Folder):** \`$DESKTOP_FILE_LOCAL\`
- **Desktop Entry (App Menu):** \`$DESKTOP_FILE_APPS\`
- **Icon Path:** \`$ICON_PATH\`
- **Wine / Proton Prefix:** \`$PREFIX_DIR\`
- **Active Proton Build:** \`$PROTON_DIR\`

---

## 1. Launching the Game Directly
You can launch Project BO4 anytime from your application menu (KDE, GNOME, XFCE, etc. via \`~/.local/share/applications\`), double-click \`Project-BO4.desktop\` / \`start-bo4.sh\`, or run from a terminal:
\`\`\`bash
"$LAUNCHER_SCRIPT"
\`\`\`
Once the Shield Launcher opens, click **PLAY CLIENT** to start the game.

---

## 2. Switching Proton Versions (GE-Proton, Official Proton, CachyOS-Proton)
If you want to switch to a different Proton build (such as **Proton Experimental**, **Proton-CachyOS**, or another **GE-Proton** release), open:
\`$LAUNCHER_SCRIPT\`

Update the \`export PROTONPATH="..."\` line to point to your desired Proton folder:

- **GE-Proton (Default):**
  \`export PROTONPATH="$HOME/.local/share/Steam/compatibilitytools.d/GE-Proton11-16-x86_64"\`
- **Proton-CachyOS:**
  \`export PROTONPATH="/usr/share/steam/compatibilitytools.d/proton-cachyos"\`
- **Official Steam Proton (e.g., Experimental):**
  \`export PROTONPATH="$HOME/.local/share/Steam/steamapps/common/Proton - Experimental"\`

---

## 3. Integrating into Game Launchers (Lutris, Heroic, Bottles)

> **Important:** The Shield Client requires the DLL override \`xinput9_1_0=n,b\` to hook into the game. Because launchers like Lutris inject their own \`WINEDLLOVERRIDES\` when using the Wine runner, the most reliable method is to add \`start-bo4.sh\` directly as a native Linux executable.

### A) Lutris (Recommended via Linux Runner)
1. In Lutris, click **+** (top left) -> **Add locally installed game**.
2. **Game info tab:**
  - **Name:** \`Call of Duty: Black Ops 4 (Project BO4)\`
  - **Runner:** \`Linux (runs native games)\` *(Do not select Wine, as the script handles Proton/umu directly and prevents Lutris from overriding \`WINEDLLOVERRIDES\`)*
3. **Game options tab:**
  - **Executable:** \`$LAUNCHER_SCRIPT\`
  - **Working directory:** \`$GAME_DIR\`
4. Click **Save** and launch the game.

### B) Heroic Games Launcher
1. Open Heroic -> **Library** -> **Add Game**.
2. Set the title to \`Call of Duty: Black Ops 4\`.
3. Select **Linux** as the platform and set the executable path to:
   \`$LAUNCHER_SCRIPT\`
4. *(Alternative Windows configuration in Heroic: Point the Wine prefix to \`$PREFIX_DIR\`, select your GE-Proton version, and add \`WINEDLLOVERRIDES\` = \`xinput9_1_0=n,b\` under Advanced -> Environment Variables.)*

### C) Bottles
1. Open your gaming bottle (or create a new **Gaming** bottle).
2. Go to **Programs -> Add Shortcut** and select:
   \`$GAME_DIR/Launch Project BO4.exe\`
3. Navigate to **Settings -> DLL Overrides** inside the bottle and add:
- **Name:** \`xinput9_1_0\`
  - **Type:** \`Native, then Builtin (n,b)\`
4. Make sure \`vcredist2022\` and \`webview2\` are installed under **Dependencies** if you are using a fresh bottle instead of \`$PREFIX_DIR\`.

---

## 4. Troubleshooting & Tips
- **Black Screen / Alt+Tab Freeze (Wayland / NVIDIA):** In the in-game graphics settings, switch **Display Mode** from Fullscreen to **Fullscreen (Borderless)**.
- **Force-Close on Freeze:**
  \`\`\`bash
  WINEPREFIX="$PREFIX_DIR" "$PROTON_DIR/files/bin/wineserver" -k
  \`\`\`
- **Legacy File Backup:** Conflicting files were safely moved to \`$GAME_DIR/old_data_backup\` and can be restored anytime if needed.
EOF

echo -e "${GREEN}================================================================${NC}"
echo -e "${GREEN}   ALL SETUP STEPS COMPLETED SUCCESSFULLY!                      ${NC}"
echo -e "${GREEN}================================================================${NC}\n"
echo -e "1. Your game launcher script has been created at:"
echo -e "   ${BLUE}$LAUNCHER_SCRIPT${NC}"
echo -e "\n2. A .desktop entry has been created and installed:"
echo -e "   - Game folder: ${BLUE}$DESKTOP_FILE_LOCAL${NC}"
echo -e "   - App menu:   ${BLUE}$DESKTOP_FILE_APPS${NC}"
echo -e "   - Icon:       ${BLUE}$ICON_PATH${NC}"
echo -e "\n3. Please read ${YELLOW}INFO.md${NC} located at:"
echo -e "   ${BLUE}$INFO_FILE${NC}"
echo -e "   It contains full instructions for launching, switching Proton builds, and adding the game to Lutris, Heroic, or Bottles!"
