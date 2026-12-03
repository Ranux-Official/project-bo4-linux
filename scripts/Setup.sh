#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="$SCRIPT_DIR/config.json"

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BLUE='\033[0;34m'
NC='\033[0m'

# Helper function: sanitize drag-and-drop paths (quotes, leading/trailing spaces, tilde)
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
echo -e "${BLUE}   Project BO4 (Shield Client) - Setup [1/3] (Base & Paths)     ${NC}"
echo -e "${BLUE}================================================================${NC}\n"

echo -e "${YELLOW}Overview of the complete 3-stage automated setup:${NC}"
echo "  1. Setup.sh (this script): Checks system/GPU/Vulkan tools, verifies your"
echo "     BO4 installation & prefix, fetches/stages the Shield Launcher, saves"
echo "     config.json, and automatically starts Setup_Forward.sh."
echo "  2. Setup_Forward.sh: Backs up conflicting legacy files to 'old_data_backup'"
echo "     (including REV.Runtime.dll), sets required Battle.net registry keys,"
echo "     installs WebView2 & VC++ 2022 into the prefix, runs the launcher"
echo "     download/verify step, and extracts the patched BlackOps4.exe."
echo "  3. Finish_Setup.sh: Generates 'start-bo4.sh', creates a .desktop entry"
echo "     (in the game folder and ~/.local/share/applications), and writes"
echo "     INFO.md with Proton switching and Lutris/Heroic/Bottles guides."
echo ""

# 1. Check system prerequisites, GPU, and Vulkan
echo -e "${YELLOW}[Step 1] Checking system tools, GPU, and Vulkan support...${NC}"
MISSING_TOOLS=()
for tool in curl unzip python3; do
    command -v "$tool" &>/dev/null || MISSING_TOOLS+=("$tool")
done

HAS_VULKAN=false
command -v vulkaninfo &>/dev/null && HAS_VULKAN=true

HAS_WINE=false
(command -v wine &>/dev/null || command -v umu-run &>/dev/null) && HAS_WINE=true

if [[ ${#MISSING_TOOLS[@]} -gt 0 || "$HAS_VULKAN" == false || "$HAS_WINE" == false ]]; then
    echo -e "${YELLOW}The following required components are missing or not detected:${NC}"
    [[ ${#MISSING_TOOLS[@]} -gt 0 ]] && echo "  - Base utilities: ${MISSING_TOOLS[*]}"
    [[ "$HAS_VULKAN" == false ]] && echo "  - Vulkan tools / drivers (vulkan-tools)"
    [[ "$HAS_WINE" == false ]] && echo "  - Wine / umu-launcher"

    read -p "Would you like to attempt automatic installation of missing packages? [Y/N]: " INSTALL_SYS
    if [[ "$INSTALL_SYS" =~ ^[yY]$ ]]; then
        if command -v pacman &>/dev/null; then
            sudo pacman -S --needed curl unzip python vulkan-tools wine
        elif command -v apt &>/dev/null; then
            sudo apt update && sudo apt install -y curl unzip python3 vulkan-tools wine64
        elif command -v dnf &>/dev/null; then
            sudo dnf install -y curl unzip python3 vulkan-tools wine
        else
            echo -e "${RED}Package manager not recognized. Please install curl, unzip, python3, vulkan-tools, and wine manually.${NC}"
            exit 1
        fi
    else
        echo -e "\n${YELLOW}Manual Verification & Installation Guide:${NC}"
        echo "1. Check your GPU hardware using:"
        echo -e "   ${BLUE}lspci -k | grep -A 3 -E '(VGA|3D)'${NC}"
        echo "2. Check Vulkan support using:"
        echo -e "   ${BLUE}vulkaninfo --summary${NC}"
        echo "3. Install the appropriate drivers and tools for your distro/GPU:"
        echo "   - Arch / EndeavourOS / CachyOS:"
        echo "     * NVIDIA: sudo pacman -S nvidia-utils lib32-nvidia-utils vulkan-icd-loader lib32-vulkan-icd-loader wine curl unzip python"
        echo "     * AMD:    sudo pacman -S mesa lib32-mesa vulkan-radeon lib32-vulkan-radeon vulkan-icd-loader lib32-vulkan-icd-loader wine curl unzip python"
        echo "     * Intel:  sudo pacman -S mesa lib32-mesa vulkan-intel lib32-vulkan-intel vulkan-icd-loader lib32-vulkan-icd-loader wine curl unzip python"
        echo "   - Debian / Ubuntu / Mint:"
        echo "     * sudo dpkg --add-architecture i386 && sudo apt update && sudo apt install -y mesa-vulkan-drivers libvulkan1 vulkan-tools wine64 curl unzip python3"
        echo "   - Fedora:"
        echo "     * sudo dnf install -y mesa-vulkan-drivers vulkan-loader vulkan-tools wine curl unzip python3"
        echo -e "\nRun ${BLUE}./Setup.sh${NC} again once your drivers and tools are installed."
        exit 0
    fi
fi

# 2. Verify game installation
echo ""
read -p "Is Call of Duty: Black Ops 4 already installed? [Y/N]: " GAME_INSTALLED
if [[ ! "$GAME_INSTALLED" =~ ^[yY]$ ]]; then
    echo -e "${RED}Please install Call of Duty: Black Ops 4 first, then run ./Setup.sh again.${NC}"
    exit 1
fi

while true; do
    read -e -p "Drag & drop your 'Call of Duty Black Ops 4' folder here or enter the path: " RAW_GAME_DIR
    GAME_DIR="$(clean_path "$RAW_GAME_DIR")"

    if [[ -d "$GAME_DIR" && -f "$GAME_DIR/BlackOps4.exe" ]]; then
        echo -e "${GREEN}[OK] BlackOps4.exe verified in: $GAME_DIR${NC}"
        break
    else
        echo -e "${RED}[ERROR] 'BlackOps4.exe' was not found in '$GAME_DIR'. Please check the directory path.${NC}"
    fi
done

# Inspect existing files
EXTRA_FILES=("BlackOps4_boot.exe" "d3d11.dll" "d3dcompiler_46.dll" "dbghelp.dll" "Start BO4 (English).exe" "Start BO4 (Russian).exe" "REV.Runtime.dll")
FOUND_EXTRAS=()
for f in "${EXTRA_FILES[@]}"; do
    [[ -f "$GAME_DIR/$f" ]] && FOUND_EXTRAS+=("$f")
done

INSTALL_TYPE="clean_or_bnet_copy"
if [[ ${#FOUND_EXTRAS[@]} -gt 0 ]]; then
    INSTALL_TYPE="modified_release"
    echo -e "${YELLOW}[INFO] Additional release/client files detected: ${FOUND_EXTRAS[*]}${NC}"
else
    echo -e "${GREEN}[INFO] Clean base installation (Battle.net/Windows copy) detected.${NC}"
fi

# 3. Check or create Wine/Proton prefix
echo ""
read -p "Do you already have a Wine/Proton prefix for this game? [Y/N]: " HAS_PREFIX
if [[ "$HAS_PREFIX" =~ ^[yY]$ ]]; then
    while true; do
        read -e -p "Drag & drop your prefix folder here or enter the path: " RAW_PREFIX
        PREFIX_DIR="$(clean_path "$RAW_PREFIX")"
        if [[ -d "$PREFIX_DIR" ]]; then
            echo -e "${GREEN}[OK] Prefix directory set: $PREFIX_DIR${NC}"
            break
        else
            echo -e "${RED}[ERROR] Directory '$PREFIX_DIR' does not exist.${NC}"
        fi
    done
else
    DEFAULT_PREFIX="$HOME/Games/Prefixes/Project-BO4"
    echo -e "${YELLOW}Create an empty folder and drag & drop it here, or press [Enter] for default:${NC}"
    echo -e "Default: ${BLUE}$DEFAULT_PREFIX${NC}"
    read -e -p "Target path for the new prefix: " RAW_PREFIX
    if [[ -z "$RAW_PREFIX" ]]; then
        PREFIX_DIR="$DEFAULT_PREFIX"
    else
        PREFIX_DIR="$(clean_path "$RAW_PREFIX")"
    fi
    mkdir -p "$PREFIX_DIR"
    echo -e "${GREEN}[OK] Created prefix directory: $PREFIX_DIR${NC}"
fi

# 4. Auto-detect umu-run & Proton
UMU_BIN=""
if command -v umu-run &>/dev/null; then
    UMU_BIN="$(command -v umu-run)"
elif [[ -x "$HOME/.local/share/lutris/runtime/umu/umu-run" ]]; then
    UMU_BIN="$HOME/.local/share/lutris/runtime/umu/umu-run"
else
    echo -e "${YELLOW}'umu-run' was not found in standard paths.${NC}"
    read -e -p "Enter path to 'umu-run' (or leave empty to fallback to standard Wine): " RAW_UMU
    UMU_BIN="$(clean_path "$RAW_UMU")"
fi

PROTON_DIR=""
SEARCH_PATHS=(
    "$HOME/.local/share/Steam/compatibilitytools.d"
    "$HOME/.steam/root/compatibilitytools.d"
    "$HOME/.local/share/lutris/runners/proton"
    "/usr/share/steam/compatibilitytools.d"
)

CANDIDATES=()
for sp in "${SEARCH_PATHS[@]}"; do
    if [[ -d "$sp" ]]; then
        while IFS= read -r dir; do
            CANDIDATES+=("$dir")
        done < <(find "$sp" -maxdepth 1 -mindepth 1 -type d \( -iname "*GE-Proton*" -o -iname "*Proton*" -o -iname "*Cachy*" \) | sort -V)
    fi
done

if [[ ${#CANDIDATES[@]} -gt 0 ]]; then
    PROTON_DIR="${CANDIDATES[-1]}"
    echo -e "\n${GREEN}[OK] Proton automatically detected: $PROTON_DIR${NC}"
    read -p "Do you want to use this Proton version? [Y/N]: " USE_DETECTED_PROTON
    if [[ ! "$USE_DETECTED_PROTON" =~ ^[yY]$ ]]; then
        read -e -p "Drag & drop your preferred Proton folder here or enter the path: " RAW_PROTON
        PROTON_DIR="$(clean_path "$RAW_PROTON")"
    fi
else
    read -e -p "Drag & drop your Proton/GE-Proton folder here or enter the path: " RAW_PROTON
    PROTON_DIR="$(clean_path "$RAW_PROTON")"
fi

# 5. Check or download Shield Launcher
install_launcher_from_dir() {
    local dir="$1"
    if [[ -f "$dir/Launch Project BO4.exe" ]]; then
        echo -e "${GREEN}[OK] 'Launch Project BO4.exe' found in: $dir${NC}"
        if [[ "$dir" != "$GAME_DIR" ]]; then
            echo "Copying Shield Launcher files into the game directory..."
            cp -rn "$dir"/* "$GAME_DIR/"
        fi
        return 0
    fi
    return 1
}

install_launcher_from_zip() {
    local zip_path="$1"
    local tmp_extract="/tmp/project_bo4_launcher_extract"
    rm -rf "$tmp_extract"
    mkdir -p "$tmp_extract"
    unzip -o "$zip_path" -d "$tmp_extract" >/dev/null
    local found_exe
    found_exe=$(find "$tmp_extract" -name "Launch Project BO4.exe" | head -n 1)
    if [[ -z "$found_exe" ]]; then
        rm -rf "$tmp_extract"
        return 1
    fi
    local extracted_root
    extracted_root="$(dirname "$found_exe")"
    cp -rn "$extracted_root"/* "$GAME_DIR/"
    rm -rf "$tmp_extract"
    return 0
}

fetch_github_zip_url() {
    local endpoints=(
        "https://api.github.com/repos/NotNierPea/shield-launcher/releases/tags/Release"
        "https://api.github.com/repos/NotNierPea/shield-launcher/releases/latest"
        "https://api.github.com/repos/NotNierPea/shield-launcher/releases"
    )
    for api_url in "${endpoints[@]}"; do
        local json_resp
        if json_resp=$(curl -fsSL -H "Accept: application/vnd.github+json" "$api_url" 2>/dev/null); then
            local url
            url=$(printf '%s' "$json_resp" | python3 -c "
import sys, json
try:
    data = json.load(sys.stdin)
    releases = [data] if isinstance(data, dict) else data
    for rel in releases:
        for a in rel.get('assets', []):
            name = a.get('name', '')
            if name.lower().endswith('.zip') and 'launcher' in name.lower():
                print(a['browser_download_url'])
                sys.exit(0)
    for rel in releases:
        for a in rel.get('assets', []):
            if a.get('name', '').lower().endswith('.zip'):
                print(a['browser_download_url'])
                sys.exit(0)
except Exception:
    pass
" 2>/dev/null || true)
            if [[ -n "$url" ]]; then
                printf '%s' "$url"
                return 0
            fi
        fi
    done
    return 1
}

echo ""
read -p "Have you already downloaded the Project BO4 Shield Launcher? [Y/N]: " HAS_LAUNCHER
if [[ "$HAS_LAUNCHER" =~ ^[yY]$ ]]; then
    while true; do
        read -e -p "Drag & drop the extracted launcher folder (containing 'Launch Project BO4.exe') or the .zip file here: " RAW_LAUNCHER_PATH
        LAUNCHER_PATH="$(clean_path "$RAW_LAUNCHER_PATH")"
        if [[ -f "$LAUNCHER_PATH" && "$LAUNCHER_PATH" == *.zip ]]; then
            if install_launcher_from_zip "$LAUNCHER_PATH"; then
                echo -e "${GREEN}[OK] Shield Launcher extracted into '$GAME_DIR'.${NC}"
                break
            else
                echo -e "${RED}[ERROR] 'Launch Project BO4.exe' was not found inside '$LAUNCHER_PATH'.${NC}"
            fi
        elif [[ -d "$LAUNCHER_PATH" ]] && install_launcher_from_dir "$LAUNCHER_PATH"; then
            break
        else
            echo -e "${RED}[ERROR] 'Launch Project BO4.exe' was not found in '$LAUNCHER_PATH'. Please provide the exact folder or .zip file.${NC}"
        fi
    done
else
    echo -e "${YELLOW}Fetching latest Shield Launcher release from NotNierPea/shield-launcher...${NC}"
    TMP_ZIP="/tmp/project_bo4_launcher.zip"
    rm -f "$TMP_ZIP"

    DOWNLOAD_URL="$(fetch_github_zip_url || true)"

    if [[ -n "$DOWNLOAD_URL" ]]; then
        echo -e "${GREEN}[OK] Found release asset: $DOWNLOAD_URL${NC}"
        if curl -fL "$DOWNLOAD_URL" -o "$TMP_ZIP" && install_launcher_from_zip "$TMP_ZIP"; then
            rm -f "$TMP_ZIP"
            echo -e "${GREEN}[OK] Shield Launcher successfully installed into '$GAME_DIR'.${NC}"
        else
            rm -f "$TMP_ZIP"
            DOWNLOAD_URL=""
        fi
    fi

    if [[ -z "$DOWNLOAD_URL" ]]; then
        echo -e "${RED}[WARNING] Automatic GitHub download failed (network error or rate limit).${NC}"
        echo -e "${YELLOW}Provide a direct .zip download URL OR drag & drop the downloaded .zip / extracted folder below:${NC}"
        while true; do
            read -e -p "Enter .zip URL or drag & drop local launcher folder / .zip file: " RAW_MANUAL
            MANUAL_INPUT="$(clean_path "$RAW_MANUAL")"
            if [[ "$MANUAL_INPUT" =~ ^https?:// ]]; then
                if curl -fL "$MANUAL_INPUT" -o "$TMP_ZIP" && install_launcher_from_zip "$TMP_ZIP"; then
                    rm -f "$TMP_ZIP"
                    echo -e "${GREEN}[OK] Shield Launcher downloaded and installed into '$GAME_DIR'.${NC}"
                    break
                else
                    rm -f "$TMP_ZIP"
                    echo -e "${RED}[ERROR] Could not download or extract a valid launcher from that URL.${NC}"
                fi
            elif [[ -f "$MANUAL_INPUT" && "$MANUAL_INPUT" == *.zip ]]; then
                if install_launcher_from_zip "$MANUAL_INPUT"; then
                    echo -e "${GREEN}[OK] Shield Launcher extracted into '$GAME_DIR'.${NC}"
                    break
                else
                    echo -e "${RED}[ERROR] 'Launch Project BO4.exe' was not found inside that .zip file.${NC}"
                fi
            elif [[ -d "$MANUAL_INPUT" ]] && install_launcher_from_dir "$MANUAL_INPUT"; then
                break
            else
                echo -e "${RED}[ERROR] Invalid path or URL. Please provide a folder with 'Launch Project BO4.exe', a .zip file, or a direct .zip URL.${NC}"
            fi
        done
    fi
fi

# 6. Export configuration to config.json
python3 - <<EOF
import json
config = {
    "game_dir": "$GAME_DIR",
    "prefix_dir": "$PREFIX_DIR",
    "proton_dir": "$PROTON_DIR",
    "umu_bin": "$UMU_BIN",
    "install_type": "$INSTALL_TYPE",
    "script_dir": "$SCRIPT_DIR"
}
with open("$CONFIG_FILE", "w", encoding="utf-8") as f:
    json.dump(config, f, indent=4)
EOF

echo -e "\n${GREEN}[OK] Configuration saved to: $CONFIG_FILE${NC}"
echo -e "${BLUE}Automatically launching Setup_Forward.sh...${NC}\n"

chmod +x "$SCRIPT_DIR/Setup_Forward.sh"
exec "$SCRIPT_DIR/Setup_Forward.sh"
