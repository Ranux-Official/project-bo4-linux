#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="$SCRIPT_DIR/config.json"

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BLUE='\033[0;34m'
NC='\033[0m'

clean_path() {
    local p="$1"
    p="${p#"${p%%[![:space:]]*}"}"
    p="${p%"${p##*[![:space:]]}"}"
    p="${p#\'}"
    p="${p%\'}"
    p="${p#\"}"
    p="${p%\"}"
    p="${p%/}"
    p="${p/#\~/$HOME}"
    printf '%s' "$p"
}

echo -e "${BLUE}================================================================${NC}"
echo -e "${BLUE}   Project BO4 (Shield Client) - Prefix & Setup Repair Tool     ${NC}"
echo -e "${BLUE}================================================================${NC}\n"

# 1. Load configuration from config.json or prompt user
GAME_DIR=""
PREFIX_DIR=""
PROTON_DIR=""
UMU_BIN=""

if [[ -f "$CONFIG_FILE" ]]; then
    echo -e "${GREEN}[OK] Found config.json at: $CONFIG_FILE${NC}"
    GAME_DIR=$(python3 -c "import json; print(json.load(open('$CONFIG_FILE')).get('game_dir', ''))")
    PREFIX_DIR=$(python3 -c "import json; print(json.load(open('$CONFIG_FILE')).get('prefix_dir', ''))")
    PROTON_DIR=$(python3 -c "import json; print(json.load(open('$CONFIG_FILE')).get('proton_dir', ''))")
    UMU_BIN=$(python3 -c "import json; print(json.load(open('$CONFIG_FILE')).get('umu_bin', ''))")
else
    echo -e "${YELLOW}[INFO] No config.json found in $SCRIPT_DIR.${NC}"
    read -e -p "Drag & drop your Wine/Proton prefix folder to inspect/repair: " RAW_PREFIX
    PREFIX_DIR="$(clean_path "$RAW_PREFIX")"
    read -e -p "Drag & drop your 'Call of Duty Black Ops 4' folder: " RAW_GAME
    GAME_DIR="$(clean_path "$RAW_GAME")"
    read -e -p "Drag & drop your Proton/GE-Proton folder: " RAW_PROTON
    PROTON_DIR="$(clean_path "$RAW_PROTON")"

    if command -v umu-run &>/dev/null; then
        UMU_BIN="$(command -v umu-run)"
    elif [[ -x "$HOME/.local/share/lutris/runtime/umu/umu-run" ]]; then
        UMU_BIN="$HOME/.local/share/lutris/runtime/umu/umu-run"
    fi
fi

echo -e "\nTarget configuration:"
echo "  Game Directory : ${GAME_DIR:-<not set>}"
echo "  Prefix Path    : ${PREFIX_DIR:-<not set>}"
echo "  Proton Build   : ${PROTON_DIR:-<not set>}"
echo "  umu-run        : ${UMU_BIN:-<fallback to wine>}"
echo ""

run_in_prefix() {
    if [[ -n "$UMU_BIN" && -x "$UMU_BIN" ]]; then
        WINEPREFIX="$PREFIX_DIR" PROTONPATH="$PROTON_DIR" "$UMU_BIN" "$@"
    else
        WINEPREFIX="$PREFIX_DIR" "$PROTON_DIR/files/bin/wine" "$@"
    fi
}

run_with_timer() {
    local label="$1"
    shift
    "$@" >/dev/null 2>&1 &
    local pid=$!
    local elapsed=0
    while kill -0 "$pid" 2>/dev/null; do
        printf "\r  -> %s (please wait... %ds)" "$label" "$elapsed"
        sleep 1
        elapsed=$((elapsed + 1))
    done
    wait "$pid" || return 1
    printf "\r  -> %s [done in %ds]                       \n" "$label" "$elapsed"
}

trigger_full_reset() {
    local reason="$1"
    echo -e "\n${RED}================================================================${NC}"
    echo -e "${RED} CRITICAL: Prefix is completely corrupted or unusable!          ${NC}"
    echo -e "${RED} Reason: $reason${NC}"
    echo -e "${RED}================================================================${NC}"
    echo -e "${YELLOW}This prefix cannot be repaired in-place.${NC}"
    echo "To resolve this cleanly, the broken prefix directory must be wiped"
    echo "and rebuilt from scratch via Setup.sh (your game files will NOT be touched)."
    echo ""
    read -p "Do you approve deleting the broken prefix '$PREFIX_DIR' and launching Setup.sh? [Y/N]: " CONFIRM_WIPE

    if [[ "$CONFIRM_WIPE" =~ ^[yY]$ ]]; then
        if [[ -n "$PREFIX_DIR" && "$PREFIX_DIR" != "/" && "$PREFIX_DIR" != "$HOME" && -d "$PREFIX_DIR" ]]; then
            echo -e "${YELLOW}Removing broken prefix: $PREFIX_DIR ...${NC}"
            rm -rf "$PREFIX_DIR"
        fi
        if [[ -f "$CONFIG_FILE" ]]; then
            echo -e "${YELLOW}Removing stale config.json...${NC}"
            rm -f "$CONFIG_FILE"
        fi
        echo -e "${GREEN}[OK] Cleanup complete. Launching Setup.sh now...${NC}\n"
        chmod +x "$SCRIPT_DIR/Setup.sh"
        exec "$SCRIPT_DIR/Setup.sh"
    else
        echo -e "${RED}Cleanup aborted by user. No files were deleted.${NC}"
        exit 1
    fi
}

# 2. Stop any hanging wineserver / game processes inside this prefix
echo -e "${YELLOW}[1/4] Stopping any hanging Wine/Proton processes in prefix...${NC}"
if [[ -n "$PREFIX_DIR" && -d "$PREFIX_DIR" ]]; then
    if [[ -x "$PROTON_DIR/files/bin/wineserver" ]]; then
        WINEPREFIX="$PREFIX_DIR" "$PROTON_DIR/files/bin/wineserver" -k >/dev/null 2>&1 || true
    fi
    pkill -f "BlackOps4.exe|Shield_Launcher.exe" >/dev/null 2>&1 || true
    echo -e "  -> Done."
fi

# 3. Diagnose prefix health & structure
echo -e "\n${YELLOW}[2/4] Diagnosing Wine/Proton prefix health...${NC}"

if [[ -z "$PREFIX_DIR" || ! -d "$PREFIX_DIR" ]]; then
    trigger_full_reset "Prefix directory '$PREFIX_DIR' does not exist."
fi

if [[ -z "$PROTON_DIR" || ! -d "$PROTON_DIR" ]]; then
    echo -e "${RED}[ERROR] Proton directory '$PROTON_DIR' was not found!${NC}"
    echo "Please update 'proton_dir' in config.json or run Setup.sh to select a valid Proton build."
    exit 1
fi

WINE_ROOT="$PREFIX_DIR"
[[ -d "$PREFIX_DIR/pfx" ]] && WINE_ROOT="$PREFIX_DIR/pfx"

if [[ ! -f "$WINE_ROOT/system.reg" || ! -f "$WINE_ROOT/user.reg" || ! -d "$WINE_ROOT/drive_c/windows/system32" ]]; then
    trigger_full_reset "Missing core Wine registry or system32 files inside '$WINE_ROOT'."
fi

if [[ ! -s "$WINE_ROOT/system.reg" || ! -s "$WINE_ROOT/user.reg" ]]; then
    trigger_full_reset "Wine registry files (system.reg / user.reg) are empty or corrupted."
fi

echo "  -> Running live prefix responsiveness check..."
if ! run_with_timer "Testing wineboot & registry access" run_in_prefix wineboot -u; then
    trigger_full_reset "wineboot failed to initialize or update the existing prefix."
fi

if ! run_in_prefix reg query "HKCU\\Software\\Wine" >/dev/null 2>&1; then
    trigger_full_reset "Registry query failed — Wine registry hive is unreadable."
fi

echo -e "${GREEN}[OK] Prefix core structure is intact and repairable!${NC}"

# 4. Repair Battle.net registry keys & runtimes in-place
echo -e "\n${YELLOW}[3/4] Repairing Battle.net registry keys, WebView2 & VC++ 2022...${NC}"
TMP_DIR="/tmp/project_bo4_runtimes"
mkdir -p "$TMP_DIR"

WV2_EXE="$TMP_DIR/MicrosoftEdgeWebview2Setup.exe"
VCRUN_EXE="$TMP_DIR/vc_redist.x64.exe"

[[ -f "$WV2_EXE" ]] || curl -fL "https://go.microsoft.com/fwlink/p/?LinkId=2124703" -o "$WV2_EXE"
[[ -f "$VCRUN_EXE" ]] || curl -fL "https://aka.ms/vs/17/release/vc_redist.x64.exe" -o "$VCRUN_EXE"

echo "  -> Restoring Battle.net platform registry keys..."
run_in_prefix reg add "HKLM\\SOFTWARE\\WOW6432Node\\Blizzard Entertainment\\Battle.net\\Capabilities" /v "ApplicationName" /t REG_SZ /d "Battle.net" /f >/dev/null
run_in_prefix reg add "HKCU\\Software\\Blizzard Entertainment\\Battle.net\\Launch Options\\VIPR" /v "CONNECTION_STRING" /t REG_SZ /d "eu.actual.battle.net" /f >/dev/null

echo "  -> Setting temporary Windows version to 'win7' for WebView2 repair..."
run_in_prefix reg add "HKCU\\Software\\Wine" /v Version /t REG_SZ /d win7 /f >/dev/null

echo -e "  ${RED}PLEASE WAIT: Repairing Microsoft Edge WebView2 Runtime silently (30-90s)...${NC}"
if ! run_with_timer "Repairing Microsoft Edge WebView2 Runtime" run_in_prefix "$WV2_EXE" /silent /install; then
    trigger_full_reset "WebView2 Runtime installer crashed inside the prefix."
fi

echo "  -> Reverting Windows version to 'win10'..."
run_in_prefix reg add "HKCU\\Software\\Wine" /v Version /t REG_SZ /d win10 /f >/dev/null

if ! run_with_timer "Repairing Visual C++ 2015-2022 Redistributable (x64)" run_in_prefix "$VCRUN_EXE" /install /quiet /norestart; then
    trigger_full_reset "Visual C++ 2015-2022 installer failed inside the prefix."
fi

# 5. Verify game directory files & launcher script
echo -e "\n${YELLOW}[4/4] Verifying game files, DLLs, and launcher script...${NC}"
if [[ -n "$GAME_DIR" && -d "$GAME_DIR" ]]; then
    BACKUP_DIR="$GAME_DIR/old_data_backup"
    mkdir -p "$BACKUP_DIR"

    for file in "d3d11.dll" "BlackOps4_boot.exe" "d3dcompiler_46.dll" "dbghelp.dll" "REV.Runtime.dll" "Start BO4 (English).exe" "Start BO4 (Russian).exe"; do
        if [[ -f "$GAME_DIR/$file" ]]; then
            mv "$GAME_DIR/$file" "$BACKUP_DIR/"
            echo "  -> Isolated conflicting legacy file to old_data_backup: $file"
        fi
    done

    EXE_ZIP="$GAME_DIR/project-bo4/launcher/exe.zip"
    if [[ -f "$EXE_ZIP" ]]; then
        unzip -o "$EXE_ZIP" -d "$GAME_DIR/" >/dev/null
        echo "  -> Verified & refreshed patched BlackOps4.exe from exe.zip."
    fi

    if [[ -f "$SCRIPT_DIR/Finish_Setup.sh" && -f "$CONFIG_FILE" ]]; then
        echo -e "\n${BLUE}Refreshing launcher script and desktop shortcut via Finish_Setup.sh...${NC}"
        chmod +x "$SCRIPT_DIR/Finish_Setup.sh"
        exec "$SCRIPT_DIR/Finish_Setup.sh"
    fi
fi

echo -e "\n${GREEN}================================================================${NC}"
echo -e "${GREEN}   PREFIX REPAIR COMPLETED SUCCESSFULLY!                        ${NC}"
echo -e "${GREEN}================================================================${NC}"
