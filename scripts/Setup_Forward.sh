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

GAME_DIR=$(python3 -c "import json; print(json.load(open('$CONFIG_FILE'))['game_dir'])")
PREFIX_DIR=$(python3 -c "import json; print(json.load(open('$CONFIG_FILE'))['prefix_dir'])")
PROTON_DIR=$(python3 -c "import json; print(json.load(open('$CONFIG_FILE'))['proton_dir'])")
UMU_BIN=$(python3 -c "import json; print(json.load(open('$CONFIG_FILE'))['umu_bin'])")

run_in_prefix() {
    if [[ -n "$UMU_BIN" && -x "$UMU_BIN" ]]; then
        WINEPREFIX="$PREFIX_DIR" PROTONPATH="$PROTON_DIR" "$UMU_BIN" "$@"
    else
        WINEPREFIX="$PREFIX_DIR" "$PROTON_DIR/files/bin/wine" "$@"
    fi
}

# Run a Wine/umu command while showing a live elapsed timer so the user knows it's not frozen
run_with_timer() {
    local label="$1"
    shift
    "$@" >/dev/null 2>&1 &
    local pid=$!
    local elapsed=0
    while kill -0 "$pid" 2>/dev/null; do
        printf "\r  -> %s (please wait, running in background... %ds)" "$label" "$elapsed"
        sleep 1
        elapsed=$((elapsed + 1))
    done
    wait "$pid" || true
    printf "\r  -> %s [done in %ds]                                      \n" "$label" "$elapsed"
}

# 1. Move conflicting legacy files to old_data_backup
echo -e "${YELLOW}[1/4] Backing up conflicting legacy files to 'old_data_backup'...${NC}"
BACKUP_DIR="$GAME_DIR/old_data_backup"
mkdir -p "$BACKUP_DIR"

CONFLICT_FILES=(
    "d3d11.dll"
    "BlackOps4_boot.exe"
    "d3dcompiler_46.dll"
    "dbghelp.dll"
    "REV.Runtime.dll"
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
TMP_DIR="/tmp/project_bo4_runtimes"
mkdir -p "$TMP_DIR"

WV2_EXE="$TMP_DIR/MicrosoftEdgeWebview2Setup.exe"
VCRUN_EXE="$TMP_DIR/vc_redist.x64.exe"

[[ -f "$WV2_EXE" ]] || curl -fL "https://go.microsoft.com/fwlink/p/?LinkId=2124703" -o "$WV2_EXE"
[[ -f "$VCRUN_EXE" ]] || curl -fL "https://aka.ms/vs/17/release/vc_redist.x64.exe" -o "$VCRUN_EXE"

run_with_timer "Initializing Wine/Proton prefix" run_in_prefix wineboot -u

echo "  -> Adding required Battle.net platform registry keys for Shield Client..."
run_in_prefix reg add "HKLM\\SOFTWARE\\WOW6432Node\\Blizzard Entertainment\\Battle.net\\Capabilities" /v "ApplicationName" /t REG_SZ /d "Battle.net" /f >/dev/null
run_in_prefix reg add "HKCU\\Software\\Blizzard Entertainment\\Battle.net\\Launch Options\\VIPR" /v "CONNECTION_STRING" /t REG_SZ /d "eu.actual.battle.net" /f >/dev/null

echo "  -> Temporarily setting Windows version to 'win7' for WebView2 installer..."
run_in_prefix reg add "HKCU\\Software\\Wine" /v Version /t REG_SZ /d win7 /f >/dev/null

echo -e "  ${RED}PLEASE WAIT: Microsoft Edge WebView2 installs silently without extra terminal output (often 30-90s).${NC}"
run_with_timer "Installing Microsoft Edge WebView2 Runtime" run_in_prefix "$WV2_EXE" /silent /install

echo "  -> Reverting Windows version back to 'win10'..."
run_in_prefix reg add "HKCU\\Software\\Wine" /v Version /t REG_SZ /d win10 /f >/dev/null

run_with_timer "Installing Visual C++ 2015-2022 Redistributable (x64)" run_in_prefix "$VCRUN_EXE" /install /quiet /norestart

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
read -p "Press [Enter] to start the Shield Launcher..."

cd "$GAME_DIR"
WINEDLLOVERRIDES="xinput9_1_0=n,b" run_in_prefix "./Launch Project BO4.exe"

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
