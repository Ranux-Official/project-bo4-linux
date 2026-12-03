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

read_cfg() {
    python3 - "$CONFIG_FILE" "$1" <<'PYEOF'
import json, sys
with open(sys.argv[1], "r", encoding="utf-8") as f:
    print(json.load(f).get(sys.argv[2], ""))
PYEOF
}

GAME_DIR="$(read_cfg game_dir)"
PREFIX_DIR="$(read_cfg prefix_dir)"
PROTON_DIR="$(read_cfg proton_dir)"
UMU_BIN="$(read_cfg umu_bin)"

LAUNCHER_SCRIPT="$GAME_DIR/start-bo4.sh"
DESKTOP_FILE_LOCAL="$GAME_DIR/Project-BO4.desktop"
APPS_DIR="$HOME/.local/share/applications"
DESKTOP_FILE_APPS="$APPS_DIR/Project-BO4.desktop"
INFO_FILE="$GAME_DIR/INFO.md"

ICON_PATH="$GAME_DIR/project-bo4/launcher/images/launcher.png"
[[ -f "$ICON_PATH" ]] || ICON_PATH="applications-games"

# 1. Generate lean, efficient GE-Proton launcher script in the game directory
python3 - "$LAUNCHER_SCRIPT" "$GAME_DIR" "$PREFIX_DIR" "$PROTON_DIR" "$UMU_BIN" <<'PYEOF'
import sys
from pathlib import Path

launcher_path, game_dir, prefix_dir, proton_dir, umu_bin = sys.argv[1:6]

def dq(val: str) -> str:
    return val.replace("\\", "\\\\").replace('"', '\\"').replace("$", "\\$").replace("`", "\\`")

lines = [
    "#!/usr/bin/env bash",
    "# Project BO4 Launcher for Linux (GE-Proton)",
    "set -euo pipefail",
    "",
    f'GAME_DIR="{dq(game_dir)}"',
    'cd "$GAME_DIR" || exit 1',
    "",
    "# ==============================================================================",
    "# CONFIGURATION (Edit these paths to change GE-Proton or Wine prefix)",
    "# ==============================================================================",
    f'export WINEPREFIX="{dq(prefix_dir)}"',
    f'export PROTONPATH="{dq(proton_dir)}"',
    'export WINEDLLOVERRIDES="xinput9_1_0=n,b"',
    "",
    f'UMU_BIN="{dq(umu_bin)}"',
    "# ==============================================================================",
    "",
    'if [[ -n "$UMU_BIN" && -x "$UMU_BIN" ]]; then',
    '    exec "$UMU_BIN" "./Launch Project BO4.exe" "$@"',
    'elif [[ -x "$PROTONPATH/files/bin/wine" ]]; then',
    '    WINE_ROOT="$WINEPREFIX"',
    '    [[ -d "$WINEPREFIX/pfx" ]] && WINE_ROOT="$WINEPREFIX/pfx"',
    '    export WINEPREFIX="$WINE_ROOT"',
    '    exec "$PROTONPATH/files/bin/wine" "./Launch Project BO4.exe" "$@"',
    'elif [[ -x "$PROTONPATH/dist/bin/wine" ]]; then',
    '    WINE_ROOT="$WINEPREFIX"',
    '    [[ -d "$WINEPREFIX/pfx" ]] && WINE_ROOT="$WINEPREFIX/pfx"',
    '    export WINEPREFIX="$WINE_ROOT"',
    '    exec "$PROTONPATH/dist/bin/wine" "./Launch Project BO4.exe" "$@"',
    'else',
    '    echo "[ERROR] Neither umu-run nor a valid GE-Proton Wine binary under \'$PROTONPATH\' was found." >&2',
    '    exit 1',
    'fi',
]

Path(launcher_path).write_text("\n".join(lines) + "\n", encoding="utf-8")
PYEOF

chmod +x "$LAUNCHER_SCRIPT"

# 2. Generate .desktop entry (game folder & ~/.local/share/applications)
mkdir -p "$APPS_DIR"
EXEC_ESCAPED=$(python3 - "$LAUNCHER_SCRIPT" <<'PYEOF'
import sys
s = sys.argv[1].replace("\\", "\\\\").replace('"', '\\"').replace("$", "\\$").replace("`", "\\`").replace("%", "%%")
print(f'"{s}"')
PYEOF
)

cat <<EOF > "$DESKTOP_FILE_LOCAL"
[Desktop Entry]
Type=Application
Name=Call of Duty: Black Ops 4 (Project BO4)
Comment=Launch Project BO4 Shield Client via GE-Proton
Exec=$EXEC_ESCAPED
Path=$GAME_DIR
Icon=$ICON_PATH
Terminal=false
Categories=Game;ActionGame;
StartupNotify=true
EOF

chmod +x "$DESKTOP_FILE_LOCAL"
cp "$DESKTOP_FILE_LOCAL" "$DESKTOP_FILE_APPS"
chmod +x "$DESKTOP_FILE_APPS"

command -v update-desktop-database &>/dev/null && update-desktop-database "$APPS_DIR" >/dev/null 2>&1 || true
if command -v kbuildsycoca6 &>/dev/null; then
    kbuildsycoca6 --noincremental >/dev/null 2>&1 || true
elif command -v kbuildsycoca5 &>/dev/null; then
    kbuildsycoca5 --noincremental >/dev/null 2>&1 || true
fi

# 3. Generate comprehensive INFO.md documentation
WINE_ROOT_DOC="$PREFIX_DIR"
[[ -d "$PREFIX_DIR/pfx" ]] && WINE_ROOT_DOC="$PREFIX_DIR/pfx"

cat <<EOF > "$INFO_FILE"
# Project BO4 (Shield Client) - Linux Launcher & Integration Guide

Your setup is complete and ready to play.

## Configured Paths & Shortcuts
- **Game Directory:** \`$GAME_DIR\`
- **Launcher Script:** \`$LAUNCHER_SCRIPT\`
- **Desktop Entry (Game Folder):** \`$DESKTOP_FILE_LOCAL\`
- **Desktop Entry (App Menu):** \`$DESKTOP_FILE_APPS\`
- **Icon Path:** \`$ICON_PATH\`
- **Wine / Proton Prefix:** \`$PREFIX_DIR\`
- **GE-Proton Build:** \`$PROTON_DIR\`

---

## 1. Launching the Game
You can launch Project BO4 anytime from your application menu (KDE, GNOME, XFCE, etc. via \`~/.local/share/applications\`), double-click \`Project-BO4.desktop\` / \`start-bo4.sh\`, or run from a terminal:
\`\`\`bash
"$LAUNCHER_SCRIPT"
\`\`\`
Once the Shield Launcher opens, click **PLAY CLIENT** to start the game.

> **Startup Time Notice:** Launching the game or clicking **PLAY CLIENT** can take around **30 seconds** while Steam Runtime, GE-Proton, and the Shield Client initialize. This is normal - please give it a moment to start.

---

## 2. Changing or Updating Proton (Manual Guide)
This setup is built around **GE-Proton** for reliable WebView2 and Shield Client support.
If you want to update GE-Proton later (or test another build at your own risk), open \`$LAUNCHER_SCRIPT\` and edit \`export PROTONPATH="..."\`:

- **GE-Proton (Recommended / Default):**
  \`export PROTONPATH="$HOME/.steam/root/compatibilitytools.d/GE-Proton11-16"\`
- **Proton-CachyOS (SLR or Native):**
  \`export PROTONPATH="/usr/share/steam/compatibilitytools.d/proton-cachyos-slr"\`
- **Official Steam Proton (e.g. Experimental):**
  \`export PROTONPATH="$HOME/.steam/root/steamapps/common/Proton - Experimental"\`

---

## 3. Integrating into Game Launchers (Lutris, Heroic, Bottles)

> **Important:** The Shield Client requires the DLL override \`xinput9_1_0=n,b\` to hook into the game. Because launchers like Lutris inject their own \`WINEDLLOVERRIDES\` when using the Wine runner, the most reliable method is to add \`start-bo4.sh\` directly as a native Linux executable.

### A) Lutris (Recommended via Linux Runner)
1. In Lutris, click **+** (top left) -> **Add locally installed game**.
2. **Game info tab:**
   - **Name:** \`Call of Duty: Black Ops 4 (Project BO4)\`
   - **Runner:** \`Linux (runs native games)\` *(Do not select Wine, as the script handles GE-Proton/umu directly and prevents Lutris from overriding \`WINEDLLOVERRIDES\`)*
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
- **Startup Takes ~30 Seconds:** Waiting ~30 seconds after launching or clicking **PLAY CLIENT** is normal while Proton and the game initialize.
- **Required Game DLL (\`REV.Runtime.dll\`):** \`REV.Runtime.dll\` must stay inside \`$GAME_DIR\`; the game will not start without it.
- **Black Screen / Alt+Tab Freeze (Wayland / NVIDIA):** In the in-game graphics settings, switch **Display Mode** from Fullscreen to **Fullscreen (Borderless)**.
- **Enable Debug Logs Temporarily:**
  \`\`\`bash
  PROTON_LOG=1 "$LAUNCHER_SCRIPT"
  \`\`\`
- **Force-Close on Freeze:**
  \`\`\`bash
  WINEPREFIX="$WINE_ROOT_DOC" "$PROTON_DIR/files/bin/wineserver" -k
  \`\`\`
- **Legacy File Backup:** Conflicting legacy files were safely moved to \`$GAME_DIR/old_data_backup\` and can be restored anytime if needed.
EOF

echo -e "\n${GREEN}================================================================${NC}"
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
echo -e "\n${BLUE}[INFO] Startup Time Notice:${NC}"
echo -e "${YELLOW}       Launching the game (and clicking PLAY CLIENT) can take around 30 seconds"
echo -e "       to open while Steam Runtime, GE-Proton, and the client initialize."
echo -e "       This is harmless and normal - please give it a moment to start.${NC}"
