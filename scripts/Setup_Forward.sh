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
echo -e "${BLUE}   Project BO4 - Setup_Forward [2/3] (Runtimes & Backup)        ${NC}"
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

WINE_ROOT="$PREFIX_DIR"
[[ -d "$PREFIX_DIR/pfx" ]] && WINE_ROOT="$PREFIX_DIR/pfx"

resolve_proton_wine() {
    if [[ -x "$PROTON_DIR/files/bin/wine" ]]; then
        printf '%s' "$PROTON_DIR/files/bin/wine"
    elif [[ -x "$PROTON_DIR/dist/bin/wine" ]]; then
        printf '%s' "$PROTON_DIR/dist/bin/wine"
    fi
}

run_in_prefix() {
    if [[ -n "$UMU_BIN" && -x "$UMU_BIN" ]]; then
        WINEPREFIX="$PREFIX_DIR" PROTONPATH="$PROTON_DIR" "$UMU_BIN" "$@"
    else
        local wine_bin=""
        wine_bin="$(resolve_proton_wine || true)"
        if [[ -z "$wine_bin" ]]; then
            echo -e "${RED}[ERROR] Neither umu-run nor Proton wine binary found under '$PROTON_DIR'.${NC}" >&2
            return 1
        fi
        WINEPREFIX="$WINE_ROOT" "$wine_bin" "$@"
    fi
}

TMP_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/project-bo4-runtimes"
mkdir -p "$TMP_DIR"
SETUP_LOG="$TMP_DIR/setup_forward.log"
: > "$SETUP_LOG"

run_with_timer() {
    local label="$1"
    shift
    echo "=== $label ===" >> "$SETUP_LOG"
    "$@" >>"$SETUP_LOG" 2>&1 &
    local pid=$!
    local elapsed=0
    while kill -0 "$pid" 2>/dev/null; do
        printf "\r  -> %s (please wait, running in background... %ds)" "$label" "$elapsed"
        sleep 1
        elapsed=$((elapsed + 1))
    done
    local rc=0
    wait "$pid" || rc=$?
    if [[ "$rc" -eq 0 ]]; then
        printf "\r  -> %s [done in %ds]                                      \n" "$label" "$elapsed"
    else
        printf "\r  -> %s [exited with code %d after %ds]                    \n" "$label" "$rc" "$elapsed"
    fi
    return "$rc"
}

download_if_missing() {
    local url="$1"
    local dest="$2"
    [[ -s "$dest" ]] && return 0
    rm -f "${dest}.part"
    curl -fL --connect-timeout 15 --progress-bar "$url" -o "${dest}.part"
    mv "${dest}.part" "$dest"
}

webview2_is_present() {
    local root="$PREFIX_DIR"
    [[ -d "$PREFIX_DIR/pfx" ]] && root="$PREFIX_DIR/pfx"
    if [[ -d "$root/drive_c" ]]; then
        local found=""
        found=$(find "$root/drive_c" -maxdepth 6 -iname "msedgewebview2.exe" -print -quit 2>/dev/null || true)
        [[ -n "$found" ]] && return 0
    fi
    return 1
}

# 1. Back up conflicting legacy files to old_data_backup (NEVER move REV.Runtime.dll!)
echo -e "${YELLOW}[1/4] Backing up conflicting legacy files to 'old_data_backup'...${NC}"
BACKUP_DIR="$GAME_DIR/old_data_backup"
mkdir -p "$BACKUP_DIR"

if [[ ! -f "$GAME_DIR/REV.Runtime.dll" && -f "$BACKUP_DIR/REV.Runtime.dll" ]]; then
    echo -e "  ${YELLOW}[INFO] Found 'REV.Runtime.dll' in the wrong location ($BACKUP_DIR). Moving it back into the game directory...${NC}"
    mv "$BACKUP_DIR/REV.Runtime.dll" "$GAME_DIR/REV.Runtime.dll"
    echo -e "  -> ${GREEN}[OK] Moved 'REV.Runtime.dll' to: $GAME_DIR/REV.Runtime.dll${NC}"
fi

CONFLICT_FILES=(
    "d3d11.dll"
    "BlackOps4_boot.exe"
    "d3dcompiler_46.dll"
    "dbghelp.dll"
    "Start BO4 (English).exe"
    "Start BO4 (Russian).exe"
)

for file in "${CONFLICT_FILES[@]}"; do
    if [[ -f "$GAME_DIR/$file" ]]; then
        mv "$GAME_DIR/$file" "$BACKUP_DIR/"
        echo "  -> Moved to old_data_backup: $file"
    fi
done

# 2. Initialize prefix, configure Battle.net registry keys & install required runtimes
echo -e "\n${YELLOW}[2/4] Configuring prefix, Battle.net registry keys, WebView2 & VC++ 2015-2022...${NC}"

WV2_EXE="$TMP_DIR/MicrosoftEdgeWebview2Setup.exe"
VCRUN_EXE="$TMP_DIR/vc_redist.x64.exe"

download_if_missing "https://go.microsoft.com/fwlink/p/?LinkId=2124703" "$WV2_EXE"
download_if_missing "https://aka.ms/vs/17/release/vc_redist.x64.exe" "$VCRUN_EXE"

if ! run_with_timer "Initializing Wine/Proton prefix" run_in_prefix wineboot -u; then
    echo -e "${RED}[ERROR] Prefix initialization (wineboot -u) failed! Check log: $SETUP_LOG${NC}"
    exit 1
fi

[[ -d "$PREFIX_DIR/pfx" ]] && WINE_ROOT="$PREFIX_DIR/pfx"

echo "  -> Adding required Battle.net platform registry keys for Shield Client..."
run_in_prefix reg add "HKLM\\SOFTWARE\\WOW6432Node\\Blizzard Entertainment\\Battle.net\\Capabilities" /v "ApplicationName" /t REG_SZ /d "Battle.net" /f >/dev/null
run_in_prefix reg add "HKCU\\Software\\Blizzard Entertainment\\Battle.net\\Launch Options\\VIPR" /v "CONNECTION_STRING" /t REG_SZ /d "eu.actual.battle.net" /f >/dev/null

echo "  -> Temporarily setting Windows version to 'win7' for WebView2 installer..."
run_in_prefix reg add "HKCU\\Software\\Wine" /v Version /t REG_SZ /d win7 /f >/dev/null

echo -e "  ${RED}PLEASE WAIT: Microsoft Edge WebView2 installs silently without extra terminal output (often 30-90s).${NC}"
WV2_RC=0
run_with_timer "Installing Microsoft Edge WebView2 Runtime" run_in_prefix "$WV2_EXE" /silent /install || WV2_RC=$?

echo "  -> Reverting Windows version back to 'win10'..."
run_in_prefix reg add "HKCU\\Software\\Wine" /v Version /t REG_SZ /d win10 /f >/dev/null

if ! webview2_is_present; then
    echo -e "${RED}[ERROR] Microsoft Edge WebView2 Runtime was NOT installed (installer exited with code $WV2_RC)!${NC}"
    echo -e "${YELLOW}Please ensure you are using GE-Proton and re-run ./Setup.sh or ./Repair_Setup.sh. Log: $SETUP_LOG${NC}"
    exit 1
fi

VC_RC=0
run_with_timer "Installing Visual C++ 2015-2022 Redistributable (x64)" run_in_prefix "$VCRUN_EXE" /install /quiet /norestart || VC_RC=$?
if [[ "$VC_RC" -ne 0 && "$VC_RC" -ne 1638 && "$VC_RC" -ne 3010 ]]; then
    echo -e "${RED}[ERROR] Visual C++ 2015-2022 installation failed (exit code $VC_RC). Check log: $SETUP_LOG${NC}"
    exit 1
fi

# 3. Launch Shield Launcher for initial content download & file verification
echo -e "\n${YELLOW}[3/4] Starting Shield Launcher for initial content download...${NC}"
echo -e "${RED}================================================================${NC}"
echo -e "${RED} CRITICAL INSTRUCTIONS - READ BEFORE CONTINUING:                ${NC}"
echo -e "${RED} 1. Wait inside the launcher until the download completes.        ${NC}"
echo -e "${RED} 2. Click 'VERIFY FILES' in the launcher and wait until it      ${NC}"
echo -e "${RED}    finishes so all game/client files are verified intact.      ${NC}"
echo -e "${RED} 3. DO NOT CLICK PLAY YET! Close the launcher window ONLY AFTER  ${NC}"
echo -e "${RED}    the download and Verify Files have completed.                ${NC}"
echo -e "${RED}================================================================${NC}"
read -r -p "Press [Enter] to start the Shield Launcher..."

cd "$GAME_DIR"
if ! WINEDLLOVERRIDES="xinput9_1_0=n,b" run_in_prefix "./Launch Project BO4.exe"; then
    echo -e "${YELLOW}[INFO] Shield Launcher closed with non-zero status ($?). Continuing setup...${NC}"
fi

# 4. Extract patched BlackOps4.exe from exe.zip
echo -e "\n${YELLOW}[4/4] Extracting patched BlackOps4.exe from exe.zip...${NC}"
EXE_ZIP="$GAME_DIR/project-bo4/launcher/exe.zip"
if [[ -f "$EXE_ZIP" ]]; then
    if [[ -f "$GAME_DIR/BlackOps4.exe" && ! -f "$BACKUP_DIR/BlackOps4.exe" ]]; then
        cp "$GAME_DIR/BlackOps4.exe" "$BACKUP_DIR/BlackOps4.exe"
    fi
    unzip -o "$EXE_ZIP" -d "$GAME_DIR/"
    echo -e "${GREEN}[OK] Patched BlackOps4.exe successfully extracted to game directory.${NC}"
else
    echo -e "${RED}[WARNING] $EXE_ZIP was not found yet! Make sure you let the launcher download finish and ran Verify Files before closing it.${NC}"
fi

echo -e "\n${BLUE}Automatically launching Finish_Setup.sh...${NC}\n"
chmod +x "$SCRIPT_DIR/Finish_Setup.sh"
exec "$SCRIPT_DIR/Finish_Setup.sh"
