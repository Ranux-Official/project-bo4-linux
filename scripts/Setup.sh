#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="$SCRIPT_DIR/config.json"
COMPAT_TOOLS_DIR="$HOME/.local/share/Steam/compatibilitytools.d"

GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BLUE='\033[0;34m'
NC='\033[0m'

# Sanitize drag-and-drop paths (quotes, spaces, backslash escapes, file:// URIs, tilde)
clean_path() {
    local p="$1"
    python3 - "$p" <<'PYEOF'
import os, sys
from urllib.parse import unquote, urlparse

s = sys.argv[1].strip()
if len(s) >= 2 and ((s[0] == "'" and s[-1] == "'") or (s[0] == '"' and s[-1] == '"')):
    s = s[1:-1]
elif not os.path.exists(s):
    for ch in (" ", "(", ")", "'", '"', "&", ";", "$", "[", "]"):
        s = s.replace("\\" + ch, ch)

if s.startswith("file://"):
    parsed = urlparse(s)
    if parsed.scheme == "file" and parsed.netloc in ("", "localhost"):
        s = unquote(parsed.path)

s = s.rstrip("/") or ("/" if s.startswith("/") else "")
if s.startswith("~"):
    s = os.path.expanduser(s)
print(s, end="")
PYEOF
}

# Portable non-clobbering copy (avoids GNU coreutils 9.2-9.4 `cp -n` exit=1 bug)
copy_dir_no_clobber() {
    local src_dir="$1"
    local dst_dir="$2"
    python3 - "$src_dir" "$dst_dir" <<'PYEOF'
import os, shutil, sys

src_root, dst_root = sys.argv[1], sys.argv[2]
for root, _, files in os.walk(src_root):
    rel = os.path.relpath(root, src_root)
    target_dir = dst_root if rel == "." else os.path.join(dst_root, rel)
    os.makedirs(target_dir, exist_ok=True)
    for name in files:
        s_file = os.path.join(root, name)
        d_file = os.path.join(target_dir, name)
        if not os.path.exists(d_file):
            shutil.copy2(s_file, d_file)
PYEOF
}

# Y or Enter = Yes, N = No (EOF returns 1)
prompt_yn_default_yes() {
    local prompt_text="$1"
    local reply=""
    while true; do
        if ! read -r -p "$prompt_text [Y/n]: " reply; then
            echo ""
            return 1
        fi
        reply="${reply,,}"
        if [[ -z "$reply" || "$reply" == "y" || "$reply" == "yes" ]]; then
            return 0
        elif [[ "$reply" == "n" || "$reply" == "no" ]]; then
            return 1
        else
            echo -e "${YELLOW}Please press [Enter] or type 'Y' for Yes, or type 'N' for No.${NC}"
        fi
    done
}

# Strictly verify that a directory is a valid GE-Proton build
is_ge_proton_dir() {
    local dir="$1"
    [[ -n "$dir" && -d "$dir" && -f "$dir/proton" ]] || return 1
    local bname ver_content=""
    bname="$(basename "$dir")"
    if [[ "${bname,,}" == *"ge-proton"* ]]; then
        return 0
    fi
    if [[ -f "$dir/version" ]]; then
        ver_content="$(tr -d '\r\n' < "$dir/version" 2>/dev/null || true)"
        [[ "${ver_content,,}" == *"ge-proton"* ]] && return 0
    fi
    return 1
}

# Return the shortest valid path equivalent to a given GE-Proton directory
shortest_proton_path() {
    local input_path="$1"
    python3 - "$input_path" <<'PYEOF'
import os, sys

target = sys.argv[1]
if not target:
    sys.exit(0)

target_real = os.path.realpath(target)
bname = os.path.basename(target)
candidates = [target]

search_bases = [
    os.path.expanduser("~/.steam/root/compatibilitytools.d"),
    os.path.expanduser("~/.steam/steam/compatibilitytools.d"),
    os.path.expanduser("~/.local/share/Steam/compatibilitytools.d"),
    os.path.expanduser("~/.var/app/com.valvesoftware.Steam/data/Steam/compatibilitytools.d"),
    os.path.expanduser("~/.local/share/lutris/runners/proton"),
    "/usr/share/steam/compatibilitytools.d",
]

for base in search_bases:
    if os.path.isdir(base):
        cand = os.path.join(base, bname)
        if os.path.isdir(cand) and os.path.realpath(cand) == target_real:
            candidates.append(cand)
        try:
            for entry in os.listdir(base):
                full = os.path.join(base, entry)
                if os.path.isdir(full) and os.path.realpath(full) == target_real:
                    candidates.append(full)
        except OSError:
            pass

print(min(candidates, key=lambda p: (len(p), p)), end="")
PYEOF
}

# Fetch latest concrete GE-Proton release metadata (API + redirect fallback)
fetch_latest_ge_proton_info() {
    local api_url="https://api.github.com/repos/GloriousEggroll/proton-ge-custom/releases/latest"
    local json_resp=""
    json_resp=$(curl -fsSL --connect-timeout 15 -H "Accept: application/vnd.github+json" "$api_url" 2>/dev/null || true)
    if [[ -z "$json_resp" ]]; then
        local effective_url="" tag="" arch="" tar_name="" tar_url=""
        effective_url=$(curl -fsSLI --connect-timeout 15 -o /dev/null -w '%{url_effective}' "https://github.com/GloriousEggroll/proton-ge-custom/releases/latest" 2>/dev/null || true)
        tag="${effective_url##*/}"
        if [[ -n "$tag" && "$tag" == GE-Proton* ]]; then
            arch="$(uname -m)"
            if [[ "$arch" == "aarch64" || "$arch" == "arm64" ]]; then
                tar_name="${tag}-aarch64.tar.gz"
            else
                tar_name="${tag}-x86_64.tar.gz"
            fi
            tar_url="https://github.com/GloriousEggroll/proton-ge-custom/releases/download/${tag}/${tar_name}"
            if curl -fsSLI --connect-timeout 10 "$tar_url" >/dev/null 2>&1; then
                printf '%s|%s|%s\n' "$tag" "$tar_name" "$tar_url"
                return 0
            fi
            tar_name="${tag}.tar.gz"
            tar_url="https://github.com/GloriousEggroll/proton-ge-custom/releases/download/${tag}/${tar_name}"
            if curl -fsSLI --connect-timeout 10 "$tar_url" >/dev/null 2>&1; then
                printf '%s|%s|%s\n' "$tag" "$tar_name" "$tar_url"
                return 0
            fi
        fi
        return 1
    fi

    printf '%s' "$json_resp" | python3 -c "
import sys, json, platform
try:
    data = json.load(sys.stdin)
    tag = data.get('tag_name', '').strip()
    assets = data.get('assets', [])
    arch = platform.machine().lower()
    arch_suffix = '-aarch64.tar.gz' if arch in ('aarch64', 'arm64') else '-x86_64.tar.gz'
    tar_url, tar_name = '', ''
    for a in assets:
        name, url = a.get('name', ''), a.get('browser_download_url', '')
        if name.endswith(arch_suffix) and not name.endswith('.sha512sum'):
            tar_url, tar_name = url, name
            break
    if not tar_url:
        for a in assets:
            name, url = a.get('name', ''), a.get('browser_download_url', '')
            if name.endswith('.tar.gz') and not name.endswith('.sha512sum'):
                tar_url, tar_name = url, name
                break
    if tag and tar_url and tar_name:
        print(f'{tag}|{tar_name}|{tar_url}')
        sys.exit(0)
except Exception:
    pass
sys.exit(1)
"
}

version_is_older() {
    python3 - "$1" "$2" <<'EOF'
import re, sys

def parse_ver(s):
    s = re.sub(r'-(x86_64|aarch64|arm64)$', '', s, flags=re.IGNORECASE)
    nums = [int(x) for x in re.findall(r'\d+', s)]
    return nums if nums else [0]

cur, lat = parse_ver(sys.argv[1]), parse_ver(sys.argv[2])
length = max(len(cur), len(lat))
cur += [0] * (length - len(cur))
lat += [0] * (length - len(lat))
sys.exit(0 if cur < lat else 1)
EOF
}

find_ge_proton_builds() {
    local search_paths=(
        "$HOME/.steam/root/compatibilitytools.d"
        "$HOME/.steam/steam/compatibilitytools.d"
        "$HOME/.local/share/Steam/compatibilitytools.d"
        "$HOME/.var/app/com.valvesoftware.Steam/data/Steam/compatibilitytools.d"
        "$HOME/.local/share/lutris/runners/proton"
        "/usr/share/steam/compatibilitytools.d"
    )
    local found_raw=()
    for sp in "${search_paths[@]}"; do
        if [[ -d "$sp" ]]; then
            while IFS= read -r dir; do
                is_ge_proton_dir "$dir" && found_raw+=("$dir")
            done < <(find -L "$sp" -maxdepth 1 -mindepth 1 -type d -iname "*GE-Proton*" 2>/dev/null || true)
        fi
    done

    [[ ${#found_raw[@]} -eq 0 ]] && return 0

    python3 - "${found_raw[@]}" <<'PYEOF'
import os, re, sys

def ver_key(path):
    name = os.path.basename(path)
    cleaned = re.sub(r'-(x86_64|aarch64|arm64)$', '', name, flags=re.IGNORECASE)
    return ([int(x) for x in re.findall(r'\d+', cleaned)], name.lower())

seen = {}
for p in sys.argv[1:]:
    real = os.path.realpath(p)
    if real not in seen or len(p) < len(seen[real]):
        seen[real] = p

for p in sorted(seen.values(), key=ver_key):
    print(p)
PYEOF
}

install_ge_proton_release() {
    local target_dir="${1:-$COMPAT_TOOLS_DIR}"
    local release_info=""
    echo -e "${YELLOW}Fetching latest standalone GE-Proton release information from GitHub...${NC}"
    release_info=$(fetch_latest_ge_proton_info || true)

    if [[ -z "$release_info" ]]; then
        echo -e "${RED}[ERROR] Could not fetch latest GE-Proton release metadata from GitHub.${NC}"
        return 1
    fi

    IFS='|' read -r rel_tag tar_name tar_url <<< "$release_info"
    local tar_stem="${tar_name%.tar.gz}"
    mkdir -p "$target_dir"

    local candidate=""
    for candidate in "$target_dir/$tar_stem" "$target_dir/$rel_tag"; do
        if is_ge_proton_dir "$candidate"; then
            PROTON_DIR="$(shortest_proton_path "$candidate")"
            echo -e "${GREEN}[OK] $rel_tag is already installed at: $PROTON_DIR${NC}"
            return 0
        fi
    done

    local tmp_dir="/tmp/project_bo4_ge_proton"
    mkdir -p "$tmp_dir"
    local archive_path="$tmp_dir/$tar_name"

    echo -e "${YELLOW}Downloading $rel_tag ($tar_name)...${NC}"
    if ! curl -fL --connect-timeout 15 --progress-bar "$tar_url" -o "${archive_path}.part"; then
        echo -e "${RED}[ERROR] Failed to download $tar_name.${NC}"
        rm -f "${archive_path}.part"
        return 1
    fi
    mv "${archive_path}.part" "$archive_path"

    echo -e "${YELLOW}Extracting $tar_name into $target_dir ...${NC}"
    if ! tar -xzf "$archive_path" -C "$target_dir"; then
        echo -e "${RED}[ERROR] Failed to extract $tar_name.${NC}"
        rm -f "$archive_path"
        return 1
    fi
    rm -f "$archive_path"

    local installed_path=""
    for candidate in "$target_dir/$tar_stem" "$target_dir/$rel_tag"; do
        if is_ge_proton_dir "$candidate"; then
            installed_path="$candidate"
            break
        fi
    done
    if [[ -z "$installed_path" ]]; then
        installed_path=$(find -L "$target_dir" -maxdepth 1 -mindepth 1 -type d -iname "*${rel_tag}*" 2>/dev/null | sort -V | tail -n 1 || true)
    fi

    if ! is_ge_proton_dir "$installed_path"; then
        echo -e "${RED}[ERROR] Extracted GE-Proton folder could not be located in $target_dir.${NC}"
        return 1
    fi

    PROTON_DIR="$(shortest_proton_path "$installed_path")"
    echo -e "${GREEN}[OK] Installed GE-Proton release: $PROTON_DIR${NC}"
    return 0
}

echo -e "${BLUE}================================================================${NC}"
echo -e "${BLUE}   Project BO4 (Shield Client) - Setup [1/3] (Base & Paths)     ${NC}"
echo -e "${BLUE}================================================================${NC}\n"

echo -e "${YELLOW}Overview of the complete 3-stage automated setup:${NC}"
echo "  1. Setup.sh (this script): Checks system/GPU/Vulkan tools, enforces"
echo "     GE-Proton (required), verifies your BO4 installation/prefix, stages"
echo "     the Shield Launcher, saves config.json, and runs Setup_Forward.sh."
echo "  2. Setup_Forward.sh: Backs up conflicting legacy files to 'old_data_backup'"
echo "     (while keeping REV.Runtime.dll intact in the game folder), sets"
echo "     Battle.net registry keys, installs WebView2 & VC++ 2022, launches"
echo "     Shield verify, and extracts the patched BlackOps4.exe."
echo "  3. Finish_Setup.sh: Generates 'start-bo4.sh', sets up .desktop entries,"
echo "     and writes INFO.md."
echo ""

# 1. Check system prerequisites, GPU, and Vulkan
echo -e "${YELLOW}[Step 1] Checking system tools, GPU, and Vulkan support...${NC}"
MISSING_TOOLS=()
for tool in curl unzip python3 tar; do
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

    if prompt_yn_default_yes "Would you like to attempt automatic installation of missing packages?"; then
        if command -v pacman &>/dev/null; then
            sudo pacman -S --needed curl unzip python tar vulkan-tools wine
            if ! command -v umu-run &>/dev/null && pacman -Si umu-launcher &>/dev/null 2>&1; then
                sudo pacman -S --needed umu-launcher || true
            fi
        elif command -v apt &>/dev/null; then
            sudo apt update && sudo apt install -y curl unzip python3 tar vulkan-tools wine64
        elif command -v dnf &>/dev/null; then
            sudo dnf install -y curl unzip python3 tar vulkan-tools wine
        else
            echo -e "${RED}Package manager not recognized. Please install curl, unzip, python3, tar, vulkan-tools, and wine/umu-launcher manually.${NC}"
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
        echo "     * NVIDIA: sudo pacman -S nvidia-utils lib32-nvidia-utils vulkan-icd-loader lib32-vulkan-icd-loader wine umu-launcher curl unzip python tar"
        echo "     * AMD:    sudo pacman -S mesa lib32-mesa vulkan-radeon lib32-vulkan-radeon vulkan-icd-loader lib32-vulkan-icd-loader wine umu-launcher curl unzip python tar"
        echo "     * Intel:  sudo pacman -S mesa lib32-mesa vulkan-intel lib32-vulkan-intel vulkan-icd-loader lib32-vulkan-icd-loader wine umu-launcher curl unzip python tar"
        echo "   - Debian / Ubuntu / Mint:"
        echo "     * sudo dpkg --add-architecture i386 && sudo apt update && sudo apt install -y mesa-vulkan-drivers libvulkan1 vulkan-tools wine64 curl unzip python3 tar"
        echo "   - Fedora:"
        echo "     * sudo dnf install -y mesa-vulkan-drivers vulkan-loader vulkan-tools wine curl unzip python3 tar"
        echo -e "\nRun ${BLUE}./Setup.sh${NC} again once your drivers and tools are installed."
        exit 0
    fi
fi

# 2. Verify game installation
echo ""
if ! prompt_yn_default_yes "Is Call of Duty: Black Ops 4 already installed?"; then
    echo -e "${RED}Please install Call of Duty: Black Ops 4 first, then run ./Setup.sh again.${NC}"
    exit 1
fi

while true; do
    read -re -p "Drag & drop your 'Call of Duty Black Ops 4' folder here or enter the path: " RAW_GAME_DIR
    GAME_DIR="$(clean_path "$RAW_GAME_DIR")"

    if [[ -n "$GAME_DIR" && -d "$GAME_DIR" && -f "$GAME_DIR/BlackOps4.exe" ]]; then
        echo -e "${GREEN}[OK] BlackOps4.exe verified in: $GAME_DIR${NC}"
        break
    else
        echo -e "${RED}[ERROR] 'BlackOps4.exe' was not found in '$GAME_DIR'. Please check the directory path.${NC}"
    fi
done

# Inspect existing conflicting legacy files (REV.Runtime.dll MUST stay in the game folder!)
EXTRA_FILES=("BlackOps4_boot.exe" "d3d11.dll" "d3dcompiler_46.dll" "dbghelp.dll" "Start BO4 (English).exe" "Start BO4 (Russian).exe")
FOUND_EXTRAS=()
for f in "${EXTRA_FILES[@]}"; do
    [[ -f "$GAME_DIR/$f" ]] && FOUND_EXTRAS+=("$f")
done

INSTALL_TYPE="clean_or_bnet_copy"
if [[ ${#FOUND_EXTRAS[@]} -gt 0 ]]; then
    INSTALL_TYPE="modified_release"
    echo -e "${YELLOW}[INFO] Additional legacy/client files detected (will be backed up safely): ${FOUND_EXTRAS[*]}${NC}"
else
    echo -e "${GREEN}[INFO] Clean base installation (Battle.net/Windows copy) detected.${NC}"
fi

# 3. Check or create Wine/Proton prefix
echo ""
GAME_DIR_REAL="$(realpath "$GAME_DIR")"
if prompt_yn_default_yes "Do you already have a Wine/Proton prefix for this game?"; then
    while true; do
        read -re -p "Drag & drop your prefix folder here or enter the path: " RAW_PREFIX
        PREFIX_DIR="$(clean_path "$RAW_PREFIX")"
        if [[ -z "$PREFIX_DIR" || ! -d "$PREFIX_DIR" ]]; then
            echo -e "${RED}[ERROR] Directory '$PREFIX_DIR' does not exist.${NC}"
        elif [[ "$(realpath "$PREFIX_DIR")" == "$GAME_DIR_REAL" || -f "$PREFIX_DIR/BlackOps4.exe" ]]; then
            echo -e "${RED}[ERROR] The prefix folder cannot be your game installation folder! Please choose a separate directory.${NC}"
        else
            echo -e "${GREEN}[OK] Prefix directory set: $PREFIX_DIR${NC}"
            break
        fi
    done
else
    DEFAULT_PREFIX="$HOME/Games/Prefixes/Project-BO4"
    echo -e "${YELLOW}Create an empty folder and drag & drop it here, or press [Enter] for default:${NC}"
    echo -e "Default: ${BLUE}$DEFAULT_PREFIX${NC}"
    while true; do
        read -re -p "Target path for the new prefix: " RAW_PREFIX
        PREFIX_DIR="$(clean_path "$RAW_PREFIX")"
        [[ -n "$PREFIX_DIR" ]] || PREFIX_DIR="$DEFAULT_PREFIX"
        if [[ "$PREFIX_DIR" == "$GAME_DIR" || -f "$PREFIX_DIR/BlackOps4.exe" ]]; then
            echo -e "${RED}[ERROR] The prefix folder cannot be your game installation folder! Please choose a separate directory.${NC}"
            continue
        fi
        mkdir -p "$PREFIX_DIR"
        echo -e "${GREEN}[OK] Created prefix directory: $PREFIX_DIR${NC}"
        break
    done
fi

# 4. Auto-detect umu-run & strictly enforce GE-Proton (shortest path)
UMU_BIN=""
for umu_cand in \
    "$(command -v umu-run 2>/dev/null || true)" \
    "$HOME/.local/bin/umu-run" \
    "$HOME/.local/share/lutris/runtime/umu/umu-run" \
    "$HOME/.local/share/faugus-launcher/umu-run" \
    "/usr/bin/umu-run"
do
    if [[ -n "$umu_cand" && -f "$umu_cand" && -x "$umu_cand" ]]; then
        UMU_BIN="$umu_cand"
        break
    fi
done

if [[ -n "$UMU_BIN" ]]; then
    echo -e "${GREEN}[OK] umu-run detected: $UMU_BIN${NC}"
else
    echo -e "${YELLOW}[WARNING] 'umu-run' (umu-launcher) was not found in standard paths.${NC}"
    if command -v pacman &>/dev/null && pacman -Si umu-launcher &>/dev/null 2>&1; then
        if prompt_yn_default_yes "Install 'umu-launcher' via pacman now (strongly recommended for GE-Proton)?"; then
            sudo pacman -S --needed umu-launcher || true
            command -v umu-run &>/dev/null && UMU_BIN="$(command -v umu-run)"
        fi
    fi
    if [[ -z "$UMU_BIN" ]]; then
        echo -e "${YELLOW}Note: Running GE-Proton without umu-run falls back to bare Wine and skips Steam Linux Runtime & DXVK setup.${NC}"
        while true; do
            read -re -p "Enter path to 'umu-run' (or press [Enter] to fallback to GE-Proton's Wine binary): " RAW_UMU
            UMU_BIN="$(clean_path "$RAW_UMU")"
            if [[ -z "$UMU_BIN" ]]; then
                break
            elif [[ -f "$UMU_BIN" && -x "$UMU_BIN" ]]; then
                echo -e "${GREEN}[OK] Using umu-run: $UMU_BIN${NC}"
                break
            else
                echo -e "${RED}[ERROR] '$UMU_BIN' is not an executable file.${NC}"
            fi
        done
    fi
fi

PROTON_DIR=""
mapfile -t GE_CANDIDATES < <(find_ge_proton_builds)

if [[ ${#GE_CANDIDATES[@]} -gt 0 ]]; then
    PROTON_DIR="$(shortest_proton_path "${GE_CANDIDATES[-1]}")"
    FOUND_BASENAME="$(basename "$PROTON_DIR")"
    echo -e "\n${GREEN}[OK] GE-Proton found and automatically selected: $PROTON_DIR${NC}"

    LATEST_GE_INFO="$(fetch_latest_ge_proton_info || true)"
    LATEST_GE_TAG=""
    [[ -n "$LATEST_GE_INFO" ]] && IFS='|' read -r LATEST_GE_TAG _ _ <<< "$LATEST_GE_INFO"

    if [[ -n "$LATEST_GE_TAG" ]] && version_is_older "$FOUND_BASENAME" "$LATEST_GE_TAG"; then
        echo -e "${YELLOW}[INFO] A newer standalone GE-Proton release ($LATEST_GE_TAG) is available compared to '$FOUND_BASENAME'.${NC}"
        if prompt_yn_default_yes "Do you want to download and install $LATEST_GE_TAG now?"; then
            install_ge_proton_release "$COMPAT_TOOLS_DIR" || true
        else
            echo -e "${GREEN}[OK] Keeping selected GE-Proton build: $PROTON_DIR${NC}"
        fi
    elif [[ -n "$LATEST_GE_TAG" ]]; then
        echo -e "${GREEN}[OK] '$FOUND_BASENAME' is already up to date with latest release ($LATEST_GE_TAG).${NC}"
    fi
else
    echo -e "\n${YELLOW}[INFO] No GE-Proton installation was found on your system.${NC}"
    echo -e "${YELLOW}GE-Proton is strictly required for Project BO4 (other builds like CachyOS-Proton can crash WebView2 setup).${NC}"
    if prompt_yn_default_yes "Would you like to download and install the latest standalone GE-Proton now?"; then
        if ! install_ge_proton_release "$COMPAT_TOOLS_DIR"; then
            echo -e "${YELLOW}Please install GE-Proton (e.g. via ProtonPlus / ProtonUp-Qt) and drag & drop your GE-Proton folder below:${NC}"
            while true; do
                read -re -p "Drag & drop your GE-Proton folder here or enter the path: " RAW_PROTON
                PROTON_DIR="$(clean_path "$RAW_PROTON")"
                if is_ge_proton_dir "$PROTON_DIR"; then
                    PROTON_DIR="$(shortest_proton_path "$PROTON_DIR")"
                    break
                fi
                echo -e "${RED}[ERROR] '$PROTON_DIR' is not a valid GE-Proton installation (must be GE-Proton and contain 'proton').${NC}"
            done
        fi
    else
        while true; do
            read -re -p "Enter the path to your existing GE-Proton folder: " RAW_PROTON
            PROTON_DIR="$(clean_path "$RAW_PROTON")"
            if is_ge_proton_dir "$PROTON_DIR"; then
                PROTON_DIR="$(shortest_proton_path "$PROTON_DIR")"
                break
            fi
            echo -e "${RED}[ERROR] '$PROTON_DIR' is not a valid GE-Proton installation. GE-Proton is mandatory for this setup.${NC}"
        done
    fi
fi

# 5. Check or download Shield Launcher
install_launcher_from_dir() {
    local dir="$1"
    if [[ -f "$dir/Launch Project BO4.exe" ]]; then
        echo -e "${GREEN}[OK] 'Launch Project BO4.exe' found in: $dir${NC}"
        if [[ "$(realpath "$dir")" != "$GAME_DIR_REAL" ]]; then
            echo "Copying Shield Launcher files into the game directory..."
            copy_dir_no_clobber "$dir" "$GAME_DIR"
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
    if ! unzip -o "$zip_path" -d "$tmp_extract" >/dev/null; then
        rm -rf "$tmp_extract"
        return 1
    fi
    local found_exe=""
    found_exe=$(find "$tmp_extract" -name "Launch Project BO4.exe" -print -quit || true)
    if [[ -z "$found_exe" ]]; then
        rm -rf "$tmp_extract"
        return 1
    fi
    copy_dir_no_clobber "$(dirname "$found_exe")" "$GAME_DIR"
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
        if json_resp=$(curl -fsSL --connect-timeout 15 -H "Accept: application/vnd.github+json" "$api_url" 2>/dev/null); then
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
if prompt_yn_default_yes "Have you already downloaded the Project BO4 Shield Launcher?"; then
    while true; do
        read -re -p "Drag & drop the extracted launcher folder (containing 'Launch Project BO4.exe') or the .zip file here: " RAW_LAUNCHER_PATH
        LAUNCHER_PATH="$(clean_path "$RAW_LAUNCHER_PATH")"
        if [[ -f "$LAUNCHER_PATH" && "${LAUNCHER_PATH,,}" == *.zip ]]; then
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
        if curl -fL --connect-timeout 15 --progress-bar "$DOWNLOAD_URL" -o "$TMP_ZIP" && install_launcher_from_zip "$TMP_ZIP"; then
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
            read -re -p "Enter .zip URL or drag & drop local launcher folder / .zip file: " RAW_MANUAL
            MANUAL_INPUT="$(clean_path "$RAW_MANUAL")"
            if [[ "$MANUAL_INPUT" =~ ^https?:// ]]; then
                if curl -fL --connect-timeout 15 --progress-bar "$MANUAL_INPUT" -o "$TMP_ZIP" && install_launcher_from_zip "$TMP_ZIP"; then
                    rm -f "$TMP_ZIP"
                    echo -e "${GREEN}[OK] Shield Launcher downloaded and installed into '$GAME_DIR'.${NC}"
                    break
                else
                    rm -f "$TMP_ZIP"
                    echo -e "${RED}[ERROR] Could not download or extract a valid launcher from that URL.${NC}"
                fi
            elif [[ -f "$MANUAL_INPUT" && "${MANUAL_INPUT,,}" == *.zip ]]; then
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

# 6. Export configuration to config.json safely via sys.argv
python3 - "$CONFIG_FILE" "$GAME_DIR" "$PREFIX_DIR" "$PROTON_DIR" "$UMU_BIN" "$INSTALL_TYPE" "$SCRIPT_DIR" <<'PYEOF'
import json, sys
cfg_file, game_dir, prefix_dir, proton_dir, umu_bin, install_type, script_dir = sys.argv[1:8]
config = {
    "game_dir": game_dir,
    "prefix_dir": prefix_dir,
    "proton_dir": proton_dir,
    "umu_bin": umu_bin,
    "install_type": install_type,
    "script_dir": script_dir,
}
with open(cfg_file, "w", encoding="utf-8") as f:
    json.dump(config, f, indent=4)
PYEOF

echo -e "\n${GREEN}[OK] Configuration saved to: $CONFIG_FILE${NC}"
echo -e "${BLUE}Automatically launching Setup_Forward.sh...${NC}\n"

chmod +x "$SCRIPT_DIR/Setup_Forward.sh"
exec "$SCRIPT_DIR/Setup_Forward.sh"
